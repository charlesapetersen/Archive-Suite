import ArchiveCore
import CryptoKit
import Darwin
import Foundation
import PDFKit

private struct LegacyHeader: Codable {
    let title: String?
    let kind: String?
    let classification: String?
    let date: String?
    let sentWith: String?
    let byline: String?
    let publication: String?
    let publicationDate: String?
    let recipientPlace: String?

    init(_ header: PDFPageHeader) {
        title = header.itemFields.title
        kind = header.itemFields.documentKind
        classification = header.classification
        date = header.documentDate
        sentWith = header.sentWith
        byline = header.itemFields.byline
        publication = header.itemFields.publication
        publicationDate = header.itemFields.publicationDate
        recipientPlace = header.itemFields.recipientPlace
    }

    var fields: [String: Any] {
        var result: [String: Any] = [:]
        result["title"] = title
        result["kind"] = kind
        result["classification"] = classification
        result["date"] = date
        result["sentWith"] = sentWith
        result["byline"] = byline
        result["publication"] = publication
        result["publicationDate"] = publicationDate
        result["recipientPlace"] = recipientPlace
        return result
    }
}

private struct PDFText: Codable {
    let body: String
    let header: LegacyHeader?
    let pageCount: Int?
    let health: String

    var isReadFailure: Bool {
        health != "ocr" && health != "missing_ocr"
    }

    static func read(_ data: Data, legacy: Bool) -> Self {
        guard let doc = PDFDocument(data: data), !doc.isLocked else {
            return Self(body: "", header: nil, pageCount: nil, health: "unreadable")
        }
        var header: LegacyHeader?
        if legacy {
            header = PDFHeaderParser.textPageHeaders(doc).lazy.compactMap { $0 }.first.map(LegacyHeader.init)
        }
        var body = ""
        var count = 0
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index), let text = page.string, !text.isEmpty else { continue }
            let cleaned = PDFHeaderParser.stripHeader(from: text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            count += cleaned.utf8.count + 1
            guard count <= 16 * 1024 * 1024 else {
                return Self(body: "", header: header, pageCount: doc.pageCount, health: "text_too_large")
            }
            if !body.isEmpty { body.append("\n") }
            body.append(cleaned)
        }
        return Self(body: body, header: header, pageCount: doc.pageCount, health: body.isEmpty ? "missing_ocr" : "ocr")
    }
}

struct ArchiveOccurrence {
    let ref: String
    let pdf: PDFOccurrence
    let tags: DocumentTags?
    let companion: String
}

private func fieldValue<T>(_ field: CatalogueRecord.Field<T>?) -> T? {
    guard let field, case .value(let value) = field.current else { return nil }
    return value
}

private func fieldStatus<T>(_ field: CatalogueRecord.Field<T>?) -> [String: Any]? {
    guard let field else { return nil }
    var result: [String: Any] = ["checked": field.isChecked]
    switch field.current {
    case .value(let value):
        result["state"] = "value"
        result["value"] = value
    case .cleared: result["state"] = "cleared"
    }
    return result
}

private func dateStatus(_ field: CatalogueRecord.Field<CatalogueRecord.DateValue>?) -> [String: Any]? {
    guard let field else { return nil }
    var result: [String: Any] = ["checked": field.isChecked]
    switch field.current {
    case .value(let value):
        result["state"] = "value"
        result["value"] = value.date.wireValue
        result["uncertain"] = value.uncertain
    case .cleared: result["state"] = "cleared"
    }
    return result
}

private func unavailable(_ failure: ItemFacts.Unavailable) -> String {
    switch failure {
    case .legacy: "legacy"
    case .missing(let kind): "missing_\(kind)"
    case .offline(let kind): "offline_\(kind)"
    case .invalid(let kind): "invalid_\(kind)"
    case .ambiguous(let kind): "ambiguous_\(kind)"
    case .newer: "newer_schema"
    case .incompleteInventory: "incomplete_inventory"
    }
}

struct ArchiveView {
    static let pdfByteLimit = 256 * 1024 * 1024

    let visibility: Visibility
    let configuration: Configuration
    let occurrences: [ArchiveOccurrence]
    private let fingerprints: [(PDFOccurrence, String)]
    let snapshot: CatalogueReader.Snapshot?
    let complete: Bool
    private let fits: @Sendable (Data) throws -> Bool

    init(_ visibility: Visibility, configuration: Configuration, metadata: Bool = true,
         fits: @escaping @Sendable (Data) throws -> Bool = Wire.fitsText,
         storage: Storage? = nil) throws {
        self.visibility = visibility
        self.configuration = configuration
        self.fits = fits
        let inventory = try ArchiveInventory(visibility)
        let adopted = visibility.grant.input.mode == .adopted
        var occurrences: [ArchiveOccurrence] = []
        var fingerprints: [(PDFOccurrence, String)] = []
        for pdf in inventory.pdfs {
            let ref = try Self.reference(pdf, scope: visibility.grant.id, configuration: configuration)
            let tags = !adopted ? try Self.legacyTags(pdf, visibility: visibility) : nil
            let companion: String
            if adopted && metadata {
                let name = pdf.relative + CatalogueRecord.companionSuffix
                companion = Self.companionStamp(name, visibility: visibility)
            } else {
                companion = ""
            }
            fingerprints.append((pdf, companion))
            guard adopted || tags.map({ CorpusWalker.tracksReadState($0.raw) }) == true else { continue }
            occurrences.append(ArchiveOccurrence(ref: ref, pdf: pdf, tags: tags, companion: companion))
        }
        self.fingerprints = fingerprints
        complete = inventory.complete
        self.occurrences = occurrences
        if adopted && metadata {
            let reader = try Self.catalogueReader(visibility)
            let remembered = storage?.catalogueMemory(scope: visibility.grant.id)
            let snapshot = reader.snapshot(
                .init(relativePDFPaths: inventory.pdfs.map(\.relative), isComplete: inventory.complete),
                remembering: remembered
            )
            if let memory = snapshot.memory {
                storage?.saveCatalogueMemory(memory, scope: visibility.grant.id)
            }
            for occurrence in occurrences {
                if let file = try? snapshot.facts(at: occurrence.pdf.relative).file.get(),
                   file.revision.companionSHA256.base64EncodedString() != occurrence.companion {
                    throw ReadFailure.unavailable
                }
            }
            self.snapshot = snapshot
        } else {
            snapshot = nil
        }
    }

    static func catalogueReader(_ visibility: Visibility) throws -> CatalogueReader {
        try CatalogueReader(grantedRoot: URL(fileURLWithPath: visibility.root.path),
                            rootInstanceID: visibility.grant.id, mode: .adopted, staysOnRootVolume: true,
                            identifyPDF: CataloguePDFIdentity.identify)
    }

    static func reference(_ pdf: PDFOccurrence, scope: UUID, configuration: Configuration) throws -> String {
        try Wire.token("archive", [scope.uuidString, pdf.relative, pdf.version.identity], key: configuration.key)
    }

    // File membership and decoding of tag facets follow the shared rules. Read Finder attributes
    // on the authorized descriptor so an alias swap cannot redirect a path-based xattr lookup.
    static func legacyTags(_ pdf: PDFOccurrence, visibility: Visibility) throws -> DocumentTags? {
        do {
            return try visibility.withFile(pdf.relative) { fd, info in
                guard FileVersion(info) == pdf.version else { throw ReadFailure.unavailable }
                let data = try xattr(fd, "com.apple.metadata:_kMDItemUserTags")
                let tags: [String]
                if let data, !data.isEmpty {
                    guard let names = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String]
                    else { throw ReadFailure.unavailable }
                    tags = names.map { $0.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "" }
                } else {
                    tags = []
                }
                let finder = try xattr(fd, "com.apple.FinderInfo")
                let label = finder.flatMap { $0.count >= 10 ? Int(($0[9] & 0x0E) >> 1) : nil }
                return DocumentTags.parse(raw: tags, labelNumber: label)
            }
        } catch ReadFailure.notFound {
            return nil
        }
    }

    private static func xattr(_ fd: Int32, _ name: String) throws -> Data? {
        let count = fgetxattr(fd, name, nil, 0, 0, 0)
        if count < 0 && errno == ENOATTR { return nil }
        guard (0...(1024 * 1024)).contains(count) else { throw ReadFailure.unavailable }
        var data = Data(count: count)
        let read = data.withUnsafeMutableBytes { fgetxattr(fd, name, $0.baseAddress, count, 0, 0) }
        guard read == count else { throw ReadFailure.unavailable }
        return data
    }

    private static func companionStamp(_ relative: String, visibility: Visibility) -> String {
        do {
            let data = try visibility.optionalData(relative, limit: CatalogueRecord.maximumBytes)
            return data.map(Wire.sha) ?? "missing"
        } catch { return "unavailable" }
    }

    func record(_ ref: String) throws -> ArchiveOccurrence {
        guard let occurrence = occurrences.first(where: { $0.ref == ref }) else { throw ReadFailure.notFound }
        return occurrence
    }

    func readPDF(_ occurrence: ArchiveOccurrence) throws -> Data {
        try CorpusWalker.withDatalessMaterializationDisabled {
            try visibility.withFile(occurrence.pdf.relative) { fd, info in
                guard FileVersion(info) == occurrence.pdf.version else { throw ReadFailure.notFound }
                return try LocalFiles.read(fd, limit: Self.pdfByteLimit)
            }
        }
    }

    func liveRevision(checkCompanions: Bool) throws -> String {
        let current = try ArchiveInventory(visibility)
        var hash = SHA256()
        for pdf in current.pdfs {
            let companion = checkCompanions && visibility.grant.input.mode == .adopted
                ? Self.companionStamp(pdf.relative + CatalogueRecord.companionSuffix, visibility: visibility) : ""
            hash.update(data: Data((pdf.relative + "\0" + pdf.version.stamp + "\0" + companion + "\0").utf8))
        }
        hash.update(data: Data([current.complete ? 1 : 0]))
        return Data(hash.finalize()).base64EncodedString()
    }

    func capturedRevision(checkCompanions: Bool = true) -> String {
        var hash = SHA256()
        for (pdf, companion) in fingerprints {
            hash.update(data: Data((pdf.relative + "\0" + pdf.version.stamp + "\0"
                + (checkCompanions ? companion : "") + "\0").utf8))
        }
        hash.update(data: Data([complete ? 1 : 0]))
        return Data(hash.finalize()).base64EncodedString()
    }

    fileprivate func detail(_ occurrence: ArchiveOccurrence, text: PDFText,
                            containers: [String: String], index: Int? = nil) -> ArchiveDetail {
        let name = occurrence.pdf.relative.components(separatedBy: "/").last ?? occurrence.pdf.relative
        if let snapshot {
            let facts = snapshot.facts(at: occurrence.pdf.relative, physicalPageIndex: index)
            var values: [String: Any] = ["mode": "adopted"]
            if let page = facts.page { values["pageRole"] = page.role }
            switch facts.file {
            case .success(let file):
                let fields = file.pair.record.fileFields
                values["file"] = [
                    "readState": fieldStatus(fields.readState), "flagged": fieldStatus(fields.flagged),
                    "colour": fieldStatus(fields.colour), "quality": fieldStatus(fields.quality),
                    "ocrPoor": fieldStatus(fields.ocrPoor), "ocrFailed": fieldStatus(fields.ocrFailed)
                ].compactMapValues { $0 }
            case .failure(let failure):
                values["fileStatus"] = unavailable(failure)
            }
            switch facts.document {
            case .success(let document):
                if let fields = document.document.fields {
                    values["document"] = [
                        "date": dateStatus(fields.documentDate), "sentWith": dateStatus(fields.sentWith),
                        "publicationDate": dateStatus(fields.publicationDate), "kind": fieldStatus(fields.documentKind),
                        "itemType": fieldStatus(fields.itemType), "title": fieldStatus(fields.title),
                        "byline": fieldStatus(fields.byline), "publication": fieldStatus(fields.publication),
                        "senders": fieldStatus(fields.senders), "recipients": fieldStatus(fields.recipients),
                        "sendingPlaces": fieldStatus(fields.sendingPlaces), "recipientPlaces": fieldStatus(fields.recipientPlaces),
                        "subjects": fieldStatus(fields.subjects),
                    ].compactMapValues { $0 }
                    if let enclosure = facts.enclosure {
                        switch enclosure {
                        case .success(let enclosed):
                            values["enclosure"] = [
                                "title": fieldStatus(enclosed.document.fields?.title),
                                "date": dateStatus(enclosed.document.fields?.documentDate),
                            ].compactMapValues { $0 }
                        case .failure(let failure): values["enclosureStatus"] = unavailable(failure)
                        }
                    }
                    return ArchiveDetail(name: name, title: fieldValue(fields.title) ?? name,
                                         tags: fieldValue(fields.subjects) ?? [],
                                         date: fieldValue(fields.documentDate)?.date.wireValue,
                                         containers: containers, facts: values, catalogueAvailable: true)
                }
            case .failure(let failure): values["documentStatus"] = unavailable(failure)
            }
            return ArchiveDetail(name: name, title: name, tags: [], date: nil, containers: containers,
                                 facts: values, catalogueAvailable: false)
        }
        let header = text.header
        let tags = occurrence.tags
        var values: [String: Any] = ["mode": "legacy"]
        values["readState"] = tags?.readState?.rawValue
        values["quality"] = tags?.quality
        values["itemType"] = tags?.itemType?.rawValue
        values["ocrPoor"] = tags?.hasPoorOCR
        values["header"] = header?.fields
        if tags == nil { values["tagStatus"] = "unavailable" }
        let date = tags.flatMap(Self.legacyDate) ?? header?.date
        return ArchiveDetail(name: name, title: header?.title ?? name, tags: tags?.raw ?? [],
                             date: date, containers: containers,
                             facts: values, catalogueAvailable: false)
    }
    private static func legacyDate(_ tags: DocumentTags) -> String? {
        if let year = tags.year {
            var parts = [String(format: "%04d", year)]
            if let month = tags.month {
                parts.append(String(format: "%02d", month.number))
                if let day = tags.day { parts.append(String(format: "%02d", day)) }
            }
            return parts.joined(separator: "-")
        }
        return tags.decade.map { "\($0)s" }
    }

}

private struct ArchiveDetail {
    let name: String
    let title: String
    let tags: [String]
    let date: String?
    let containers: [String: String]
    let facts: [String: Any]
    let catalogueAvailable: Bool

    private var document: [String: [String: Any]] { facts["document"] as? [String: [String: Any]] ?? [:] }
    private var header: [String: Any]? { facts["header"] as? [String: Any] }

    var kinds: [String] {
        [document["kind"]?["value"] as? String, document["itemType"]?["value"] as? String,
         header?["kind"] as? String, facts["itemType"] as? String].compactMap { $0 }
    }

    var people: [String] {
        let catalogue = ["senders", "recipients", "byline"].flatMap { document[$0]?["value"] as? [String] ?? [] }
        return catalogue + [header?["byline"] as? String].compactMap { $0 }
    }

    var lookup: String {
        ([name, title] + tags + [date].compactMap { $0 } + containers.sorted(by: { $0.key < $1.key }).map(\.value)
         + (facts["document"] as? [String: [String: Any]] ?? [:]).sorted(by: { $0.key < $1.key }).flatMap {
            if let list = $0.value["value"] as? [String] { return list }
            return [$0.value["value"] as? String].compactMap { $0 }
         }).joined(separator: "\n")
    }

    func matches(tag: String?, kind: String?, container: String?) -> Bool {
        guard ChronologyFilter.matchesTag(tag, in: tags), ChronologyFilter.matchesTag(kind, in: kinds) else { return false }
        if let container, !containers.values.contains(where: {
            $0.range(of: container, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }) { return false }
        return true
    }
}

extension ArchiveView {
    private func indexedText(_ occurrence: ArchiveOccurrence, index: SearchIndex) throws -> (PDFText, String) {
        let stamp = occurrence.pdf.version.stamp + ":" + occurrence.companion
        if let payload = try index.payload(ref: occurrence.ref, stamp: stamp) {
            guard let decoded = try? JSONDecoder().decode(PDFText.self, from: payload) else { throw IndexFailure() }
            if decoded.health != "unavailable" { return (decoded, stamp) }
        }
        let text = readText(occurrence)
        return (text, text.health == "unavailable" ? stamp + "-retry" : stamp)
    }

    private func readText(_ occurrence: ArchiveOccurrence) -> PDFText {
        autoreleasepool {
            do {
                return try PDFText.read(readPDF(occurrence), legacy: snapshot == nil)
            } catch ReadFailure.tooLarge {
                return PDFText(body: "", header: nil, pageCount: nil, health: "pdf_too_large")
            } catch {
                return PDFText(body: "", header: nil, pageCount: nil, health: "unavailable")
            }
        }
    }

    private func scopeSignature() throws -> String {
        try configuration.cacheSignature(visibility)
    }

    func cacheIsCurrent(_ index: SearchIndex) throws -> Bool {
        try index.signature() == scopeSignature() && index.refs().isSubset(of: Set(occurrences.map(\.ref)))
    }

    func fence(_ storage: Storage) throws {
        try storage.fence(scope: visibility.grant.id, when: cacheIsCurrent)
    }

    private func withIndex<T>(_ storage: Storage, _ body: (SearchIndex) throws -> T) throws -> T {
        let scope = visibility.grant.id
        let visible = Set(occurrences.map(\.ref))
        func attempt() throws -> T {
            let index = try storage.verifiedIndex(scope: scope, signature: scopeSignature(), visible: visible)
            return try body(index)
        }
        do {
            return try attempt()
        } catch is IndexFailure {
            try storage.retire(scope: scope)
            return try attempt()
        }
    }

    func search(query: String, tag: String?, date: String?, container: String?, chronology options: ReadRequest.Chronology,
                kind: String?,
                page: ReadRequest.ListPage, format: ReadFormat, storage: Storage) throws -> Data {
        let query = try Wire.query(query)
        let tag = try tag.map(Wire.query)
        let date = try date.map(Wire.query)
        let container = try container.map(Wire.query)
        let dateRange = try date.map(ChronologyFilter.dateExtent)
        let kind = try kind.map(ChronologyFilter.filterText)
        let chronology = try ChronologyFilter(options)
        let containers = Containers(self)
        return try withIndex(storage) { index in
            var matches: [String: (title: String, date: String?)] = [:]
            var unreadableCount = 0
            try index.transaction {
                for occurrence in occurrences {
                    try autoreleasepool {
                        let (text, stamp) = try indexedText(occurrence, index: index)
                        if text.isReadFailure { unreadableCount += 1 }
                        let detail = detail(occurrence, text: text, containers: containers.shown(occurrence.pdf.relative))
                        try index.store(ref: occurrence.ref, stamp: stamp, payload: try Wire.encode(text),
                                        lookup: detail.lookup, body: text.body)
                        if detail.matches(tag: tag, kind: kind, container: container),
                           chronology.matches(date: detail.date, people: detail.people, exactDate: dateRange) {
                            matches[occurrence.ref] = (detail.title, detail.date)
                        }
                    }
                }
            }
            let hits = try index.hits(query, allowed: Set(matches.keys))
            let ordered = chronology.ordered(hits) { ref in
                matches[ref]?.date.flatMap(AdvancedSearchText.dateKeys)?.lower
            }
            let rows: [[String: Any]] = ordered.compactMap { hit in
                guard let detail = matches[hit.ref] else { return nil }
                var row: [String: Any] = ["ref": hit.ref, "title": detail.title, "snippet": hit.snippet]
                row["date"] = detail.date
                return row
            }
            let encoder = try pageEncoder(format, "archive_search",
                                          [query, tag ?? "", date ?? "", container ?? "", kind ?? ""] + chronology.binding,
                                          revision: containers.revision())
            var metadata: [String: Any] = ["complete": unreadableCount == 0]
            if unreadableCount > 0 { metadata["unreadableCount"] = unreadableCount }
            let result = try encoder.list(rows, page: page, metadata: metadata)
            try verify(containers)
            return result
        }
    }

    func findInDoc(_ ref: String, query rawQuery: String, page: ReadRequest.ListPage,
                   format: ReadFormat, storage: Storage) throws -> Data {
        let query = try ChronologyFilter.filterText(rawQuery)
        try fence(storage)
        let occurrence = try record(ref)
        let rows: [[String: Any]]
        let pageCount: Int
        (rows, pageCount) = try autoreleasepool {
            guard let doc = try PDFDocument(data: readPDF(occurrence)), !doc.isLocked else {
                throw ReadFailure.unavailable
            }
            let index = try SearchIndex()
            let carried = Self.carriedHeaders(doc)
            var bytes = 0
            try index.transaction {
                for pageIndex in 0..<doc.pageCount {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        guard let pdfPage = doc.page(at: pageIndex), let raw = pdfPage.string, !raw.isEmpty else { return }
                        let text = carried?[pageIndex] != nil ? raw : PDFHeaderParser.parse(pdfPage).body
                        bytes += text.utf8.count
                        guard bytes <= 16 * 1024 * 1024 else { throw ReadFailure.tooLarge }
                        try index.indexText(text, at: pageIndex)
                    }
                }
            }
            let hits = try index.hits(query).compactMap { hit in Int(hit.ref).map { ($0, hit.snippet) } }
                .sorted { $0.0 < $1.0 }
            return (hits.map { ["pageIndex": $0.0, "pageNumber": $0.0 + 1, "snippet": $0.1] }, doc.pageCount)
        }
        let encoder = try pageEncoder(format, "archive_find_in_doc", [ref, query], revision: "")
        let result = try encoder.list(rows, page: page,
                                      metadata: ["ref": ref, "pageCount": pageCount, "total": rows.count])
        try verify(nil)
        return result
    }

    static func resolve(root: UUID, relative: String, page: Int?, visibility: Visibility,
                        configuration: Configuration, storage: Storage) throws -> LinkResolution {
        guard let marker = try ReaderLinks.marker(in: visibility) else { return .missing }
        guard marker.guid == root else { return .wrongScope }

        let archive = try ArchiveView(visibility, configuration: configuration, metadata: false)
        try archive.fence(storage)
        let containers = Containers(archive)
        let result: LinkResolution
        if let item = archive.occurrences.first(where: { $0.pdf.relative.utf8.elementsEqual(relative.utf8) }) {
            do {
                var fields: [String: Any] = ["ref": item.ref, "kind": "archive",
                    "name": relative.components(separatedBy: "/").last ?? relative,
                    "container": containers.shown(relative)]
                if let page {
                    guard page > 0 else { throw ReadFailure.notFound }
                    try archive.checkPage(page - 1, in: item)
                    fields["pageIndex"] = page - 1
                    fields["pageNumber"] = page
                }
                result = .resolved(fields)
            } catch ReadFailure.notFound {
                result = .missing
            }
        } else {
            // An unrelated exclusion can make the inventory incomplete. The caller still gets
            // the same result for any target outside the visible occurrences.
            result = .missing
        }
        try archive.verify(containers)
        guard try ReaderLinks.marker(in: visibility)?.guid == root else { throw ReadFailure.unavailable }
        return result
    }

    private static func carriedHeaders(_ doc: PDFDocument) -> [String?]? {
        doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:)).flatMap { $0.count == doc.pageCount ? $0 : nil }
    }

    func stats(breakdown: ReadRequest.Breakdown, page: ReadRequest.ListPage,
               format: ReadFormat, storage: Storage) throws -> Data {
        try withIndex(storage) { index in
            let containers = Containers(self)
            var values: [String: Int] = [:]
            var health: [String: Int] = [:]
            var catalogueAvailable = 0
            var withTags = 0
            var withDates = 0
            var withContainers = 0
            try index.transaction {
                for occurrence in occurrences {
                    try autoreleasepool {
                        let (text, stamp) = try indexedText(occurrence, index: index)
                        let detail = detail(occurrence, text: text, containers: containers.shown(occurrence.pdf.relative))
                        try index.store(ref: occurrence.ref, stamp: stamp, payload: try Wire.encode(text),
                                        lookup: detail.lookup, body: text.body)
                        health[text.health, default: 0] += 1
                        if detail.catalogueAvailable { catalogueAvailable += 1 }
                        if !detail.tags.isEmpty { withTags += 1 }
                        if detail.date != nil { withDates += 1 }
                        if !detail.containers.isEmpty { withContainers += 1 }
                        let groups: [String]
                        switch breakdown {
                        case .tags: groups = detail.tags
                        case .dates: groups = [detail.date].compactMap { $0 }
                        case .containers:
                            groups = detail.containers.map { "\($0.key): \($0.value)" }
                        }
                        for value in Set(groups) { values[value, default: 0] += 1 }
                    }
                }
            }
            let rows: [[String: Any]] = values.keys.sorted().map { ["value": $0, "count": values[$0]!] }
            let metadata: [String: Any] = ["total": occurrences.count, "ocrHealth": health,
                                           "withTags": withTags, "withDates": withDates, "withContainers": withContainers,
                                           "withResolvedCatalogue": catalogueAvailable]
            let encoder = try pageEncoder(format, "archive_stats", [breakdown.rawValue], revision: containers.revision())
            let result = try encoder.list(rows, page: page, metadata: metadata)
            try verify(containers)
            return result
        }
    }

    func get(_ ref: String, page: Int?, cursor: String?, format: ReadFormat, storage: Storage) throws -> Data {
        try fence(storage)
        let occurrence = try record(ref)
        let containers = Containers(self)
        let document: PDFDocument?
        if page != nil {
            document = try PDFDocument(data: readPDF(occurrence))
        } else {
            document = (try? readPDF(occurrence)).flatMap(PDFDocument.init(data:))
        }
        let readable = document.flatMap { $0.isLocked ? nil : $0 }
        var selectedText: String?
        var header: LegacyHeader?
        if let page {
            guard page >= 0 else { throw ReadFailure.invalidRequest }
            guard let readable else { throw ReadFailure.unavailable }
            guard page < readable.pageCount, let selected = readable.page(at: page) else { throw ReadFailure.notFound }
            let parsed = PDFHeaderParser.parse(selected)
            if let rawHeader = Self.carriedHeaders(readable)?[page] {
                header = PDFHeaderParser.parse(rawHeader).header.map(LegacyHeader.init)
                selectedText = selected.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } else {
                header = parsed.header.map(LegacyHeader.init)
                selectedText = parsed.body
            }
        } else if snapshot == nil, let readable {
            header = PDFHeaderParser.textPageHeaders(readable).lazy.compactMap { $0 }.first.map(LegacyHeader.init)
        }
        let text = PDFText(body: "", header: header, pageCount: readable?.pageCount, health: "unavailable")
        let resolved = detail(occurrence, text: text, containers: containers.shown(occurrence.pdf.relative), index: page)
        var metadata: [String: Any] = ["ref": ref, "name": resolved.name, "title": resolved.title,
                                       "facts": resolved.facts, "tags": resolved.tags, "container": resolved.containers]
        metadata["date"] = resolved.date
        metadata["pageCount"] = text.pageCount
        if visibility.grant.input.writeActions?.contains(.cataloguePropose) == true {
            metadata["catalogueBase"] = try? proposalSelection(occurrence, page: page).base
        }
        let links = ReaderLinks(configuration)
        metadata["link"] = links.link(visibility, relative: occurrence.pdf.relative, pageIndex: page)?.absoluteString
        let encoder = try pageEncoder(format, "archive_get", [ref, page.map(String.init) ?? ""],
                                      revision: containers.revision() + links.revision)
        let result: Data
        if let page, let ocr = selectedText {
            metadata["pageIndex"] = page
            metadata["pageNumber"] = page + 1
            metadata["ocrStatus"] = ocr.isEmpty ? "missing" : "stored"
            result = try encoder.chunk(ocr, field: "ocrText", cursor: cursor, metadata: metadata)
        } else {
            guard cursor == nil else { throw ReadFailure.staleCursor }
            result = try encoder.single(metadata)
        }
        try verify(containers)
        try links.revalidate()
        return result
    }

    func render(_ ref: String, page: Int, maxPixels: Int, format: ReadFormat, storage: Storage) throws -> Data {
        guard (1...1024).contains(maxPixels), page >= 0, format != .text else { throw ReadFailure.invalidRequest }
        try fence(storage)
        let occurrence = try record(ref)
        let pdf = try readPDF(occurrence)
        guard let doc = PDFDocument(data: pdf), !doc.isLocked else { throw ReadFailure.unavailable }
        guard page < doc.pageCount else { throw ReadFailure.notFound }
        var edge = maxPixels
        while edge >= 1 {
            guard let png = PDFThumbnailer.boundedPNG(pdf: pdf, pageIndex: page, longestEdge: edge)
            else { throw ReadFailure.unavailable }
            if png.count <= 192 * 1024 {
                let result = format == .png ? png : try Wire.json(["ref": ref, "pageIndex": page, "pageNumber": page + 1,
                    "mimeType": "image/png", "png": png.base64EncodedString()])
                guard result.count <= Wire.imageWireLimit else { throw ReadFailure.tooLarge }
                try verify(nil)
                return result
            }
            edge = edge * 3 / 4
        }
        throw ReadFailure.tooLarge
    }

    private func pageEncoder(_ format: ReadFormat, _ operation: String, _ input: [String],
                             revision: String) throws -> PageEncoder {
        let binding = Wire.sha(try Wire.encode([operation, scopeSignature(), capturedRevision(), revision] + input))
        return PageEncoder(format: format, key: configuration.key, binding: binding, fits: fits)
    }

    func verify(_ containers: Containers?) throws {
        let current = try Visibility(visibility.grant, in: configuration)
        guard current.exclusions == visibility.exclusions,
              try liveRevision(checkCompanions: snapshot != nil) == capturedRevision() else {
            throw ReadFailure.unavailable
        }
        try containers?.revalidate()
    }
}

/// Durable Reader URLs can only be minted for a unique, currently configured marker.
struct ReaderLinks {
    private let configuration: Configuration
    private let states: [UUID: RootMarker]
    private let complete: Bool

    init(_ configuration: Configuration) {
        self.configuration = configuration
        var markers: [UUID: RootMarker] = [:]
        var complete = true
        for grant in configuration.grants where grant.input.kind == .archive {
            do {
                if grant.input.excluded || !configuration.selects(grant) {
                    // A hidden replica must not be accessed to decide whether a visible link is unambiguous.
                    complete = false
                    continue
                }
                let scope = try Visibility(grant, in: configuration)
                markers[grant.id] = try Self.marker(in: scope)
            } catch { complete = false }
        }
        states = markers
        self.complete = complete
    }

    var revision: String {
        states.sorted { $0.key.uuidString < $1.key.uuidString }
            .map { $0.key.uuidString + $0.value.guid.uuidString }.joined() + String(complete)
    }

    static func marker(in visibility: Visibility) throws -> RootMarker? {
        guard let data = try visibility.optionalData(RootMarker.filename, limit: 64 * 1024) else { return nil }
        guard let marker = try? JSONDecoder().decode(RootMarker.self, from: data) else { throw ReadFailure.unavailable }
        return marker.kind == .reader ? marker : nil
    }

    func link(_ visibility: Visibility, relative: String, pageIndex: Int?) -> URL? {
        guard complete, let guid = states[visibility.grant.id]?.guid,
              states.values.filter({ $0.guid == guid }).count == 1 else { return nil }
        let page: Int?
        if let pageIndex {
            guard (0..<Int.max).contains(pageIndex) else { return nil }
            page = pageIndex + 1
        } else {
            page = nil
        }
        return DurableLink.readerReveal(rootGUID: guid, relativePath: relative, page: page).url
    }

    func location(for guid: UUID) -> Visibility? {
        guard complete else { return nil }
        let ids = states.filter { $0.value.guid == guid }.keys
        guard ids.count == 1, let id = ids.first, let grant = try? configuration.grant(id, kind: .archive)
        else { return nil }
        return try? Visibility(grant, in: configuration)
    }

    func visiblePDF(_ relative: String, in scope: Visibility, page: Int?) -> FileVersion? {
        guard ArchiveInventory.admits(relative) else { return nil }
        return try? scope.withFile(relative) { fd, info in
            let expected = scope.root.path + "/" + relative
            guard try LocalFiles.path(fd).utf8.elementsEqual(expected.utf8) else { throw ReadFailure.notFound }
            let version = FileVersion(info)
            if scope.grant.input.mode == .legacy {
                let occurrence = PDFOccurrence(relative: relative, version: version)
                guard let tags = try ArchiveView.legacyTags(occurrence, visibility: scope),
                      CorpusWalker.tracksReadState(tags.raw) else { throw ReadFailure.notFound }
            }
            if let page {
                let data = try LocalFiles.read(fd, limit: ArchiveView.pdfByteLimit)
                guard page > 0, let doc = PDFDocument(data: data), !doc.isLocked, page <= doc.pageCount
                else { throw ReadFailure.notFound }
            }
            return version
        }
    }

    func revalidate() throws {
        guard ReaderLinks(configuration).revision == revision else { throw ReadFailure.unavailable }
    }
}

extension ArchiveView {
    func checkPage(_ page: Int, in occurrence: ArchiveOccurrence) throws {
        let data = try readPDF(occurrence)
        guard let document = PDFDocument(data: data), !document.isLocked else { throw ReadFailure.unavailable }
        guard (0..<document.pageCount).contains(page) else { throw ReadFailure.notFound }
    }
}
