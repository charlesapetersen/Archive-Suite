import ArchiveCore
import CryptoKit
import Darwin
import Foundation
import PDFKit

/// A derived PDF and its independent catalogue record. Preparation reads only; the destination is
/// granted later. Holding the verified bytes makes the preview a snapshot even if a source changes.
enum SegmentPDFExport {
    struct Draft: Identifiable, Sendable {
        let id = UUID()
        let ranges: [PreviewRange]
        let pageCount: Int
        let documentCount: Int
        let pdf: Data
        let companion: Data
        let protection: SegmentExportDestination.Protection
        let warnings: [String]
        private let sourceVerification: (@Sendable () throws -> Void)?

        init(ranges: [PreviewRange], pageCount: Int, documentCount: Int, pdf: Data, companion: Data,
             protection: SegmentExportDestination.Protection, warnings: [String] = [],
             sourceVerification: (@Sendable () throws -> Void)? = nil) {
            self.ranges = ranges
            self.pageCount = pageCount
            self.documentCount = documentCount
            self.pdf = pdf
            self.companion = companion
            self.protection = protection
            self.warnings = warnings
            self.sourceVerification = sourceVerification
        }

        func verifySources() throws {
            try sourceVerification?()
        }
    }

    struct PreviewRange: Identifiable, Sendable {
        /// Half-open, zero-based physical page ranges.
        let output: Range<Int>
        let source: Range<Int>
        let sourcePath: String
        let document: String
        let documentNumber: Int
        var id: Int { output.lowerBound }
    }

    enum Failure: LocalizedError {
        case selection
        case reviewSelection
        case reviewBudget(Int)
        case reviewByteBudget(Int64)
        case unreadable(String)
        case catalogue(String)
        case pageChanged(String, Int)
        case missingLinkTarget(String, Int, Int)
        case invalidOutput
        case invalidName
        case insideArchive
        case destinationExists
        case destinationUnavailable
        case destinationChanged
        case sourceChanged(String)

        var errorDescription: String? {
            switch self {
            case .selection: "Select at least two PDF segments in the archive list."
            case .reviewSelection: "Select finished documents with verified pages to export."
            case .reviewBudget(let pages): "Export up to \(pages) PDF pages at a time. Choose fewer documents."
            case .reviewByteBudget(let bytes):
                "Export from up to \(bytes / (1024 * 1024)) MB of source PDFs at a time. Choose fewer documents."
            case .unreadable(let path): "“\(path)” is unavailable, changed, protected, or could not be read as a PDF."
            case .catalogue(let path): "Reader could not verify the catalogue record or document owner for “\(path)”."
            case .pageChanged(let path, let page): "Reader could not preserve page \(page + 1) of “\(path)”."
            case .missingLinkTarget(let path, let page, let target):
                "Page \(page + 1) of “\(path)” links to source page \(target + 1). Include that page to preserve the link."
            case .invalidOutput: "Reader could not verify the combined PDF and its catalogue record."
            case .invalidName: "Enter a name for the new export folder, without slashes or a leading dot."
            case .insideArchive: "Choose a folder outside the archive."
            case .destinationExists: "An item already has that name in the chosen folder. Choose a new name or folder."
            case .destinationUnavailable: "Reader could not write to the chosen folder. Check access and available space."
            case .destinationChanged: "The chosen export folder or its saved files changed. Confirm the destination again."
            case .sourceChanged(let path):
                "“\(path)” changed after this export was prepared. Nothing was saved. Prepare the export again."
            }
        }
    }

    /// What one export may read and copy. The source bytes are held in memory until the copy is saved.
    struct Budget: Sendable {
        var pages = 1000
        var bytes: Int64 = 256 * 1024 * 1024

        static let standard = Budget()
    }

    private struct Source {
        let row: ArchiveFile
        let path: String
        let pdf: PDFDocument
        let bytes: Data
        let sha256: String
        let record: CatalogueRecord?
        let followsPrevious: Bool
        let corrections: [CheckableField: String]
        let device: dev_t
        let inode: ino_t
        let finderTags: (names: [String], label: Int?)?
    }

    /// What Save checks again before publishing a list export (S-238): the facts the draft was built from.
    private struct SourceCheck: Sendable {
        let row: ArchiveFile
        let path: String
        let device: dev_t
        let inode: ino_t
        let size: Int
        let sha256: String
        let finderTags: (names: [String], label: Int?)?
        let corrections: [CheckableField: String]
        let pageRevisions: [ItemFacts.SelectionRevision]?
    }

    enum DocumentKey: Hashable {
        case catalogue(CatalogueAssociation.Occurrence, UUID)
        case legacy(Int)
        case reviewed(UUID)

        init(_ facts: ItemFacts.DocumentFacts) { self = .catalogue(facts.owner.pair.occurrence, facts.document.id) }
    }

    struct LogicalDocument {
        let id = UUID()
        var label: String
        var record: [String: Any]
        var enclosure: DocumentKey?
        var pageIDs: [UUID: UUID] = [:]
        var ambiguousPageIDs: Set<UUID> = []

        mutating func recordPageID(_ source: UUID, as output: UUID) {
            guard !ambiguousPageIDs.contains(source) else { return }
            if pageIDs.updateValue(output, forKey: source) != nil {
                pageIDs.removeValue(forKey: source)
                ambiguousPageIDs.insert(source)
            }
        }
    }

    struct Page {
        let original: PDFPage
        let sourceBytes: Data
        let sourcePath: String
        let sourceIndex: Int
        let document: DocumentKey
        let header: String?
        var catalogue: [String: Any]
    }

    static func prepare(_ selected: [ArchiveFile], within library: [ArchiveFile], root: URL,
                        adopted: Bool, protectedFolders: [URL], budget: Budget = .standard) throws -> Draft {
        guard selected.count >= 2, selected.allSatisfy({ $0.fileType == "PDF" && $0.tags.itemType == nil }) else {
            throw Failure.selection
        }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        return try CorpusWalker.withDatalessMaterializationDisabled {
            guard let prefix = CorpusWalker.discoveredPathPrefix(for: root) else { throw Failure.selection }
            let ordered = selected.sorted(by: byPath)
            let paths = try ordered.map { row in
                let relative = ReaderCatalogueScan.relativePath(of: row.url, under: prefix)
                    ?? ReaderCatalogueScan.relativePath(of: row.url, under: root.standardizedFileURL.path)
                guard let path = relative, !path.isEmpty else { throw Failure.unreadable(row.name) }
                return path
            }
            guard Set(paths.map { Data($0.utf8) }).count == paths.count else { throw Failure.selection }
            let rootID = UUID()
            let snapshot = try adopted ? catalogueSnapshot(root: root, paths: paths, rootID: rootID) : nil
            let adjacent = adopted ? [] : adjacentSegments(ordered, within: library)
            let corrections = adopted ? [:] : ContentIndexer.userFields(of: ordered)
            var remaining = budget
            let sources = try zip(ordered, paths).map { row, path in
                try Task.checkCancellation()
                let record: CatalogueRecord?
                if let snapshot {
                    guard let facts = try? snapshot.facts(at: path).file.get() else { throw Failure.catalogue(path) }
                    record = facts.pair.record
                } else {
                    record = nil
                }
                return try open(row, path: path, rootPrefix: prefix, record: record,
                                followsPrevious: adjacent.contains(row.path), corrections: corrections[row.path] ?? [:],
                                budget: &remaining, limit: budget)
            }
            let checks = sources.map { source in
                SourceCheck(row: source.row, path: source.path, device: source.device, inode: source.inode,
                            size: source.bytes.count, sha256: source.sha256, finderTags: source.finderTags,
                            corrections: source.corrections,
                            pageRevisions: snapshot.map { snapshot in
                                (0..<source.pdf.pageCount).map {
                                    snapshot.facts(at: source.path, physicalPageIndex: $0).revision
                                }
                            })
            }
            return try assemble(sources, snapshot: snapshot, rootName: root.lastPathComponent,
                                protectedFolders: protectedFolders + [root]) {
                try verifySources(checks, root: root, rootPrefix: prefix, rootID: rootID, adopted: adopted)
            }
        }
    }

    /// Checks again, at Save, that each source still has the bytes, Finder tags, item-field corrections and
    /// catalogue revisions the draft was built from (S-238), as Manual Review's `verifyReviewSources` does.
    /// A change since preparation refuses the export rather than publishing the old facts.
    private static func verifySources(_ checks: [SourceCheck], root: URL, rootPrefix: String, rootID: UUID,
                                      adopted: Bool) throws {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        try CorpusWalker.withDatalessMaterializationDisabled {
            for check in checks {
                try Task.checkCancellation()
                let changed = Failure.sourceChanged(check.path)
                let canonical = check.row.url.resolvingSymlinksInPath()
                guard let canonicalPath = ReaderCatalogueScan.relativePath(of: canonical, under: rootPrefix),
                      canonicalPath.utf8.elementsEqual(check.path.utf8) else { throw changed }
                let descriptor = Darwin.open(canonical.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard descriptor >= 0 else { throw changed }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                defer { try? handle.close() }
                var before = stat()
                guard fstat(descriptor, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
                      before.st_flags & UInt32(SF_DATALESS) == 0, before.st_dev == check.device,
                      before.st_ino == check.inode, before.st_size == check.size else { throw changed }
                var digest = SHA256()
                var read = 0
                while read < check.size {
                    try Task.checkCancellation()
                    guard let bytes = try handle.read(upToCount: min(1 << 20, check.size - read)),
                          !bytes.isEmpty else { throw changed }
                    read += bytes.count
                    digest.update(data: bytes)
                }
                var after = stat()
                guard fstat(descriptor, &after) == 0, after.st_size == before.st_size,
                      after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
                      after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec,
                      Data(digest.finalize()).base64EncodedString() == check.sha256 else { throw changed }
                if let tags = check.finderTags {
                    guard case .success(let names, let label) = TagReading.read(canonical),
                          names == tags.names, label == tags.label else { throw changed }
                }
            }
            let legacy = checks.filter { $0.finderTags != nil }
            let corrections = legacy.isEmpty ? [:] : ContentIndexer.userFields(of: legacy.map(\.row))
            for check in legacy where (corrections[check.row.path] ?? [:]) != check.corrections {
                throw Failure.sourceChanged(check.path)
            }
            let catalogued = checks.filter { $0.pageRevisions != nil }
            guard adopted, !catalogued.isEmpty else { return }
            let snapshot = try catalogueSnapshot(root: root, paths: catalogued.map(\.path), rootID: rootID)
            for check in catalogued {
                for (index, revision) in (check.pageRevisions ?? []).enumerated()
                where snapshot.facts(at: check.path, physicalPageIndex: index).revision != revision {
                    throw Failure.sourceChanged(check.path)
                }
            }
        }
    }

    private static func byPath(_ lhs: ArchiveFile, _ rhs: ArchiveFile) -> Bool {
        let order = lhs.path.localizedStandardCompare(rhs.path)
        return order == .orderedSame ? lhs.path.utf8.lexicographicallyPrecedes(rhs.path.utf8) : order == .orderedAscending
    }

    /// A legacy continuation can only extend a directly preceding selected segment in the same folder.
    private static func adjacentSegments(_ selected: [ArchiveFile], within library: [ArchiveFile]) -> Set<String> {
        let selectedPaths = Set(selected.map(\.path))
        let folders = Set(selected.map { $0.url.deletingLastPathComponent().path })
        let ordered = library.filter { folders.contains($0.url.deletingLastPathComponent().path) }.sorted(by: byPath)
        return Set(zip(ordered, ordered.dropFirst()).compactMap { before, after in
            guard selectedPaths.contains(before.path), selectedPaths.contains(after.path),
                  before.url.deletingLastPathComponent() == after.url.deletingLastPathComponent() else { return nil }
            return after.path
        })
    }

    static func catalogueSnapshot(root: URL, paths: [String], rootID: UUID = UUID()) throws -> CatalogueReader.Snapshot {
        let reader = try CatalogueReader(grantedRoot: root, rootInstanceID: rootID, mode: .adopted,
                                         identifyPDF: CataloguePDFIdentity.identify)
        let selected = reader.snapshot(.init(relativePDFPaths: paths, isComplete: false))
        let needsInventory = paths.contains { path in
            guard let file = try? selected.facts(at: path).file.get() else { return false }
            let record = file.pair.record
            return record.documents.contains { $0.ownerFileID != record.fileID ||
                ($0.enclosedWith.map { $0.ownerFileID != record.fileID } ?? false) }
        }
        // Only split documents or a foreign enclosure need an archive-wide owner lookup.
        return needsInventory ? reader.discover(including: paths, remembering: selected.memory) : selected
    }

    private static func open(_ row: ArchiveFile, path: String, rootPrefix: String, record: CatalogueRecord?,
                             followsPrevious: Bool, corrections: [CheckableField: String],
                             budget remaining: inout Budget, limit: Budget) throws -> Source {
        let unavailable = Failure.unreadable(path)
        let canonical = row.url.resolvingSymlinksInPath()
        guard let canonicalPath = ReaderCatalogueScan.relativePath(of: canonical, under: rootPrefix),
              canonicalPath.utf8.elementsEqual(path.utf8), !row.isDataless else { throw unavailable }
        let descriptor = Darwin.open(canonical.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw unavailable }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat()
        guard fstat(descriptor, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_flags & UInt32(SF_DATALESS) == 0, before.st_size > 0,
              row.contentIdentity.map({ $0.inode == before.st_ino && $0.size == before.st_size }) ?? true
        else { throw unavailable }
        // Check the size before reading, so a large selection cannot exhaust memory.
        guard Int64(before.st_size) <= remaining.bytes else { throw Failure.reviewByteBudget(limit.bytes) }
        remaining.bytes -= Int64(before.st_size)
        var data = Data()
        var digest = SHA256()
        while data.count < before.st_size {
            try Task.checkCancellation()
            guard let bytes = try handle.read(upToCount: min(1 << 20, Int(before.st_size) - data.count)),
                  !bytes.isEmpty else { throw unavailable }
            data.append(bytes)
            digest.update(data: bytes)
        }
        var after = stat()
        guard fstat(descriptor, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              let pdf = PDFDocument(data: data), !pdf.isEncrypted, pdf.allowsCopying, pdf.pageCount > 0,
              let cg = pdf.documentRef, cg.numberOfPages == pdf.pageCount else { throw unavailable }
        guard pdf.pageCount <= remaining.pages else { throw Failure.reviewBudget(limit.pages) }
        remaining.pages -= pdf.pageCount
        let sha256 = Data(digest.finalize())
        let identity = CataloguePDFIdentity.identity(in: cg)
        if let record {
            let matches = record.sourcePDFSHA256.map { identity == nil && $0 == sha256 }
                ?? (identity == CataloguePDFIdentity(fileID: record.fileID, contentRevision: record.contentRevision))
            guard matches, pdf.pageCount == record.pages.count else {
                throw Failure.catalogue(path)
            }
        } else if identity != nil {
            // Never reclassify an already catalogued PDF as a legacy segment.
            throw Failure.catalogue(path)
        }
        var row = row
        var finderTags: (names: [String], label: Int?)?
        if record == nil {
            // A legacy segment's subjects and dates are its Finder tags, which change without touching the
            // bytes checked above: read them from disk now, never from the row discovery listed (S-156).
            // The path must still name the file whose bytes were read.
            var current = stat()
            guard case .success(let names, let label) = TagReading.read(canonical),
                  lstat(canonical.path, &current) == 0, current.st_dev == before.st_dev,
                  current.st_ino == before.st_ino else { throw unavailable }
            let tags = DocumentTags.parse(raw: names, labelNumber: label)
            guard tags.itemType == nil else { throw Failure.selection }
            finderTags = (names, label)
            row = ArchiveFile(url: row.url, name: row.name, fileType: row.fileType, tags: tags,
                              contentModified: row.contentModified, contentIdentity: row.contentIdentity)
        }
        return Source(row: row, path: path, pdf: pdf, bytes: data, sha256: sha256.base64EncodedString(),
                      record: record, followsPrevious: followsPrevious, corrections: corrections,
                      device: before.st_dev, inode: before.st_ino, finderTags: finderTags)
    }

    private static func assemble(_ sources: [Source], snapshot: CatalogueReader.Snapshot?, rootName: String,
                                 protectedFolders: [URL],
                                 sourceVerification: @escaping @Sendable () throws -> Void) throws -> Draft {
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        var pages: [Page] = []
        var documents: [DocumentKey: LogicalDocument] = [:]
        var documentOrder: [DocumentKey] = []
        var legacyKey: DocumentKey?
        var legacyRun = false

        for source in sources {
            try Task.checkCancellation()
            let carried = source.pdf.documentRef.flatMap(PDFHeaderCarrier.pages(of:))
            if let carried, carried.count != source.pdf.pageCount { throw Failure.unreadable(source.path) }
            let roles = PDFPageRole.roles(of: source.pdf)
            let rawPages: [[String: Any]]?
            if let record = source.record {
                guard let object = try JSONSerialization.jsonObject(with: record.originalJSON) as? [String: Any],
                      let entries = object["pages"] as? [[String: Any]] else { throw Failure.catalogue(source.path) }
                rawPages = entries.sorted { ($0["physicalIndex"] as? Int ?? -1) < ($1["physicalIndex"] as? Int ?? -1) }
            } else { rawPages = nil }
            let recorded = source.record?.pages.sorted { $0.physicalIndex < $1.physicalIndex }
            for index in roles.indices {
                try Task.checkCancellation()
                guard let original = source.pdf.page(at: index) else { throw Failure.unreadable(source.path) }
                let membership = recorded?[index]
                let key: DocumentKey
                if let snapshot, let membership, let rawPages {
                    let facts = snapshot.facts(at: source.path, physicalPageIndex: index)
                    guard let owner = try? facts.document.get(), owner.document.id == membership.documentID else {
                        throw Failure.catalogue(source.path)
                    }
                    key = DocumentKey(owner)
                    if documents[key] == nil {
                        documents[key] = try catalogueDocument(owner, enclosure: try? facts.enclosure?.get(),
                                                               name: source.row.name)
                        documentOrder.append(key)
                    }
                    let sourcePage = membership.id
                    var entry = rawPages[index]
                    entry["physicalIndex"] = pages.count
                    let id = UUID()
                    documents[key]?.recordPageID(sourcePage, as: id)
                    entry["id"] = id.uuidString
                    entry["documentID"] = documents[key]?.id.uuidString
                    var origin = provenance(source, index: index, membership: membership)
                    origin["derivedFrom"] = entry["segmentSource"]
                    entry["segmentSource"] = origin
                    pages.append(Page(original: original, sourceBytes: source.bytes,
                                      sourcePath: source.path, sourceIndex: index,
                                      document: key, header: carried?[index], catalogue: entry))
                } else {
                    let header: PDFPageHeader?
                    switch roles[index] {
                    case .image:
                        header = roles.indices.contains(index + 1) && roles[index + 1] == .text
                            ? source.pdf.page(at: index + 1).flatMap { PDFHeaderParser.parse($0).header } : nil
                    case .text: header = nil  // already considered with its image
                    case .searchable: header = carried?[index].flatMap { PDFHeaderParser.parse($0).header }
                    }
                    let classification = header?.classification
                    if DocumentRuns.isMarker(classification) { throw Failure.selection }
                    let continues = legacyRun && DocumentRuns.isContinuation(classification)
                    if legacyKey == nil || (index == 0 && !(source.followsPrevious && continues))
                        || DocumentRuns.isStart(classification) {
                        legacyKey = .legacy(pages.count)
                        let itemFields = header?.itemFields ?? PDFItemFields()
                        let effective = UserItemFields.applied(source.corrections, to: itemFields)
                        let label = effective.title ?? source.row.name
                        let fields = legacyDocumentFields(source.row.tags, itemFields: effective, corrections: source.corrections)
                        documents[legacyKey!] = LogicalDocument(label: label, record: ["fields": fields])
                        documentOrder.append(legacyKey!)
                    }
                    if index == 0 || classification != nil {
                        legacyRun = DocumentRuns.isStart(classification) || continues
                    }
                    key = legacyKey!
                    let role = roles[index] == .searchable && carried?[index] == nil ? "page" : roles[index].rawValue
                    let entry: [String: Any] = [
                        "id": UUID().uuidString, "physicalIndex": pages.count, "documentID": documents[key]!.id.uuidString,
                        "role": role, "segmentSource": provenance(source, index: index, membership: nil),
                    ]
                    pages.append(Page(original: original, sourceBytes: source.bytes,
                                      sourcePath: source.path, sourceIndex: index,
                                      document: key, header: carried?[index], catalogue: entry))
                }
            }
        }

        let records = documentOrder.map { key -> [String: Any] in
            let document = documents[key]!
            var record = document.record
            record["id"] = document.id.uuidString
            record["ownerFileID"] = identity.fileID.uuidString
            record["fields"] = remapEvidence(record["fields"], pageIDs: document.pageIDs)
            if let enclosure = document.enclosure, let target = documents[enclosure] {
                record["enclosedWith"] = ["documentID": target.id.uuidString, "ownerFileID": identity.fileID.uuidString]
            }
            return record
        }
        let companion = try JSONSerialization.data(withJSONObject: [
            "schema": CatalogueRecord.schema, "fileID": identity.fileID.uuidString,
            "contentRevision": identity.contentRevision.uuidString, "revision": UUID().uuidString, "parents": [],
            "fileFields": [:], "documents": records, "pages": pages.map(\.catalogue),
            "segmentExport": ["schema": 1, "rootName": rootName, "createdAt": ISO8601DateFormatter().string(from: Date())],
        ], options: [.sortedKeys])
        let verified = try CatalogueRecord(json: companion)
        let made = try makePDF(pages, identity: identity, companion: verified)
        return Draft(ranges: preview(pages, documents: documents, order: documentOrder), pageCount: pages.count, documentCount: records.count,
                     pdf: made.pdf, companion: companion,
                     protection: SegmentExportDestination.Protection(folders: protectedFolders),
                     warnings: strippedPrintedLinkWarning(made.strippedPrintedLinks).map { [$0] } ?? [],
                     sourceVerification: sourceVerification)
    }
}

extension SegmentPDFExport {
    static func catalogueDocument(_ owner: ItemFacts.DocumentFacts, enclosure: ItemFacts.DocumentFacts?,
                                          name: String) throws -> LogicalDocument {
        let record = owner.owner.pair.record
        guard let raw = try JSONSerialization.jsonObject(with: record.originalJSON) as? [String: Any],
              let records = raw["documents"] as? [[String: Any]],
              var document = records.first(where: { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == owner.document.id })
        else { throw Failure.catalogue(name) }
        var origin: [String: Any] = [
            "path": owner.owner.pair.occurrence.relativePath, "fileID": record.fileID.uuidString,
            "revision": record.revision.uuidString, "documentID": owner.document.id.uuidString,
        ]
        origin["enclosedWith"] = document.removeValue(forKey: "enclosedWith")
        origin["derivedFrom"] = document["segmentSource"]
        document["segmentSource"] = origin
        let label: String
        if let title = owner.document.fields?.title, case .value(let value) = title.current, !value.isEmpty {
            label = value
        } else {
            label = (owner.owner.pair.occurrence.relativePath as NSString).lastPathComponent
        }
        return LogicalDocument(label: label, record: document, enclosure: enclosure.map(DocumentKey.init))
    }

    private static func remapEvidence(_ value: Any?, pageIDs: [UUID: UUID]) -> [String: Any] {
        guard var fields = value as? [String: Any] else { return [:] }
        for key in fields.keys {
            guard var field = fields[key] as? [String: Any],
                  var evidence = field["evidence"] as? [[String: Any]] else { continue }
            for index in evidence.indices {
                if let raw = evidence[index]["pageID"] as? String, let original = UUID(uuidString: raw),
                   let mapped = pageIDs[original] {
                    evidence[index]["pageID"] = mapped.uuidString
                }
            }
            field["evidence"] = evidence
            fields[key] = field
        }
        return fields
    }

    static func legacyDocumentFields(_ tags: DocumentTags, itemFields: PDFItemFields,
                                             corrections: [CheckableField: String]) -> [String: Any] {
        var result: [String: Any] = [:]
        func insert(_ name: String, _ value: Any?, checked: Bool = false, correction: String? = nil) {
            let revision = UUID().uuidString
            let origin = correction == nil ? "imported" : "user"
            var envelope = ["state": correction == "" ? "cleared" : "value", "origin": origin, "fieldRevision": revision]
            if checked { envelope["checkedRevision"] = revision }
            if correction == "" {
                result[name] = envelope
            } else if let value {
                var field: [String: Any] = envelope
                field["value"] = value
                result[name] = field
            }
        }
        func names(_ text: String?) -> [String]? {
            text.map { $0.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        }
        if !tags.subjects.isEmpty { insert("subjects", tags.subjects) }
        // The legacy export kept a decade even when an orphan Month or Day accompanied it.
        let date = tags.ownDate ?? (tags.year == nil ? tags.decade.flatMap(ArchiveDate.init(decade:)) : nil)
        insert("documentDate", date.map { ["date": $0.wireValue, "uncertain": tags.dateUncertain] },
               checked: tags.checkedFields.contains(.date) && !tags.dateIsAmbiguous)
        insert("sentWith", tags.sentWith.map { ["date": $0.wireValue, "uncertain": tags.sentWithUncertain] },
               checked: tags.checkedFields.contains(.sentWith) && !tags.sentWithIsAmbiguous)
        let publicationDate = itemFields.publicationDate.flatMap { text -> ArchiveDate? in
            if case .date(let value, _) = InspectorDateEntry.read(text) { return value }
            return nil
        }
        let fields: [(CheckableField, String, Any?)] = [
            (.documentKind, "documentKind", itemFields.documentKind),
            (.title, "title", itemFields.title),
            (.byline, "byline", names(itemFields.byline)),
            (.publication, "publication", itemFields.publication),
            (.publicationDate, "publicationDate", publicationDate.map { ["date": $0.wireValue, "uncertain": false] }),
            (.recipientPlace, "recipientPlaces", names(itemFields.recipientPlace)),
            (.sender, "senders", names(corrections[.sender])),
            (.recipient, "recipients", names(corrections[.recipient])),
            (.sendingPlace, "sendingPlaces", names(corrections[.sendingPlace])),
        ]
        for (check, key, value) in fields {
            let correction = corrections[check]
            insert(key, value, checked: correction != nil || tags.checkedFields.contains(check), correction: correction)
        }
        return result
    }

    private static func provenance(_ source: Source, index: Int, membership: CatalogueRecord.Page?) -> [String: Any] {
        var provenance: [String: Any] = ["path": source.path, "physicalIndex": index, "sha256": source.sha256]
        if let record = source.record, let membership {
            provenance["fileID"] = record.fileID.uuidString
            provenance["contentRevision"] = record.contentRevision.uuidString
            provenance["revision"] = record.revision.uuidString
            provenance["pageID"] = membership.id.uuidString
            provenance["documentID"] = membership.documentID.uuidString
        } else {
            if !source.row.tags.raw.isEmpty { provenance["finderTags"] = source.row.tags.raw }
            if !source.corrections.isEmpty {
                provenance["itemFieldCorrections"] = Dictionary(uniqueKeysWithValues: source.corrections.compactMap { key, value in
                    key.jsonKey.map { ($0, value) }
                })
            }
        }
        return provenance
    }

    static func preview(_ pages: [Page], documents: [DocumentKey: LogicalDocument],
                                order: [DocumentKey]) -> [PreviewRange] {
        let numbers = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0 + 1) })
        var ranges: [PreviewRange] = []
        for (index, page) in pages.enumerated() {
            let document = documents[page.document]!.label
            if index > 0, let previous = ranges.last, page.sourcePath.utf8.elementsEqual(previous.sourcePath.utf8),
               previous.source.upperBound == page.sourceIndex, page.document == pages[index - 1].document {
                ranges[ranges.count - 1] = PreviewRange(output: previous.output.lowerBound..<(index + 1),
                                                        source: previous.source.lowerBound..<(page.sourceIndex + 1),
                                                        sourcePath: page.sourcePath, document: document,
                                                        documentNumber: numbers[page.document]!)
            } else {
                ranges.append(PreviewRange(output: index..<(index + 1), source: page.sourceIndex..<(page.sourceIndex + 1),
                                           sourcePath: page.sourcePath, document: document,
                                                        documentNumber: numbers[page.document]!))
            }
        }
        return ranges
    }
}
