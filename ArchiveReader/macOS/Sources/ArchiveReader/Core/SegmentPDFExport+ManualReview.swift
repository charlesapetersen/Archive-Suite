import ArchiveCore
import Foundation
import PDFKit

extension SegmentPDFExport {
    private struct ReviewedSource {
        let occurrence: ManualReviewSource
        let pdf: PDFDocument
        let bytes: Data
        let record: CatalogueRecord?
        let rawPages: [[String: Any]]?
        let headers: [String?]?
        let roles: [PDFPageRole]
        let legacy: LegacyObservation?
        let legacyStarts: [Int]
    }

    private struct LegacyObservation: Equatable, Sendable {
        let names: [String]
        let label: Int?
        let corrections: [CheckableField: String]

        var tags: DocumentTags { DocumentTags.parse(raw: names, labelNumber: label) }
    }

    private struct CatalogueObservation: Sendable {
        let path: String
        let index: Int
        let revision: ItemFacts.SelectionRevision
    }

    private enum OriginID: Hashable {
        case catalogue(DocumentKey)
        case legacy(UUID, Int)
        case unresolvedEnclosure(owner: UUID, document: UUID)
    }

    private struct Origin {
        let fields: [String: Any]
        let sourceRecord: [String: Any]
        let enclosure: OriginID?
    }

    private struct ReviewedGroup {
        let document: ManualReviewDraft.Document
        var output = LogicalDocument(label: "", record: [:])
        var origins: [OriginID] = []
        var evidencePages: [UUID: UUID] = [:]
        var context: [String: Any] = [:]
    }

    private struct ReviewScope {
        var box: ManualReviewDraft.Page?
        var folder: ManualReviewDraft.Page?

        var markers: [ManualReviewDraft.Page] { [box, folder].compactMap { $0 } }
    }

    /// Copy only the requested finished documents, in the approved order. Preserve the source's
    /// physical orientation and record approved view rotation in the new catalogue.
    static func prepare(draft: ManualReviewDraft, selectedDocuments: Set<UUID>, root: URL,
                        protectedFolders: [URL], budget: Budget = .standard) throws -> Draft {
        let documents = draft.state.orderedDocuments.filter { selectedDocuments.contains($0.id) && $0.finished }
        guard draft.kind == .pdfs, !documents.isEmpty, documents.count == selectedDocuments.count else {
            throw Failure.reviewSelection
        }
        let scopes = reviewScopes(in: draft, selected: selectedDocuments)
        let sourceIDs = Set(draft.state.pages.compactMap { page in
            if case .document(let id) = page.disposition, selectedDocuments.contains(id) { return page.sourceID }
            return nil
        })
        let scopeIDs = Set(scopes.values.flatMap(\.markers).map(\.sourceID)).subtracting(sourceIDs)
        let sources = draft.sources.filter { sourceIDs.contains($0.id) }
        let markerSources = draft.sources.filter { scopeIDs.contains($0.id) }
        guard sources.count == sourceIDs.count, markerSources.count == scopeIDs.count,
              Set(sources.map { UTF8Key($0.relativePath) }).count == sources.count else { throw Failure.reviewSelection }
        let pageLimit = budget.pages
        let byteLimit = budget.bytes
        let count = documents.reduce(0) { total, document in
            total + draft.state.pages(in: document.id).reduce(0) { $0 + $1.physicalIndices.count }
        }
        guard (1...pageLimit).contains(count) else { throw Failure.reviewBudget(pageLimit) }
        var remaining = byteLimit
        for source in sources {
            guard source.fingerprint.byteCount > 0, source.fingerprint.byteCount <= remaining else {
                throw Failure.reviewByteBudget(byteLimit)
            }
            remaining -= source.fingerprint.byteCount
        }

        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        return try CorpusWalker.withDatalessMaterializationDisabled {
            let rootID = draft.rootInstanceID ?? UUID()
            let adoptedPaths = sources.filter { $0.catalogue != nil }.map(\.relativePath)
            let snapshot = adoptedPaths.isEmpty ? nil : try catalogueSnapshot(root: root, paths: adoptedPaths, rootID: rootID)
            let legacy = try legacyObservations(sources, in: root)
            var warnings: [String] = []
            var inputs: [UUID: ReviewedSource] = [:]
            for source in sources {
                let input = try reviewedSource(source, in: root, snapshot: snapshot, legacy: legacy[source.id], byteLimit: byteLimit)
                if let observed = source.catalogue?.recordRevision, input.record?.revision != observed {
                    warnings.append("“\(source.relativePath)” has updated catalogue details. The preview uses the current verified record.")
                }
                inputs[source.id] = input
            }
            for marker in markerSources { try marker.verify(in: root) }
            return try assembleReview(draft, documents: documents, scopes: scopes, inputs: inputs,
                                      snapshot: snapshot, root: root, rootID: rootID, sourceProofs: sources + markerSources,
                                      protectedFolders: protectedFolders + [root], warnings: warnings)
        }
    }

    private static func reviewScopes(in draft: ManualReviewDraft, selected: Set<UUID>) -> [UUID: ReviewScope] {
        var result: [UUID: ReviewScope] = [:]
        var scope = ReviewScope()
        for page in draft.state.pages {
            switch page.disposition {
            case .box: scope = ReviewScope(box: page, folder: nil)
            case .folder: scope.folder = page
            case .document(let id) where selected.contains(id) && result[id] == nil: result[id] = scope
            default: break
            }
        }
        return result
    }

    private static func legacyObservations(_ sources: [ManualReviewSource], in root: URL) throws -> [UUID: LegacyObservation] {
        var entries: [(UUID, ArchiveFile, Int?)] = []
        for source in sources where source.catalogue == nil {
            try Task.checkCancellation()
            let url = root.appendingPathComponent(source.relativePath)
            guard case .success(let names, let label) = TagReading.read(url) else { throw Failure.unreadable(source.relativePath) }
            let row = ArchiveFile(url: url, name: url.lastPathComponent, fileType: "PDF",
                                  tags: DocumentTags.parse(raw: names, labelNumber: label), contentModified: nil)
            entries.append((source.id, row, label))
        }
        let corrections = ContentIndexer.userFields(of: entries.map { $0.1 })
        return Dictionary(uniqueKeysWithValues: entries.map { id, row, label in
            (id, LegacyObservation(names: row.tags.raw, label: label, corrections: corrections[row.path] ?? [:]))
        })
    }

    private static func reviewedSource(_ source: ManualReviewSource, in root: URL, snapshot: CatalogueReader.Snapshot?,
                                       legacy: LegacyObservation?, byteLimit: Int64) throws -> ReviewedSource {
        let bytes = try source.bytes(in: root, limit: byteLimit)
        guard let pdf = PDFDocument(data: bytes), !pdf.isEncrypted, pdf.allowsCopying, pdf.pageCount > 0,
              let cg = pdf.documentRef, cg.numberOfPages == pdf.pageCount else { throw Failure.unreadable(source.relativePath) }
        let carried = PDFHeaderCarrier.pages(of: cg)
        guard carried?.count == pdf.pageCount || carried == nil else { throw Failure.unreadable(source.relativePath) }
        let roles = PDFPageRole.roles(of: pdf)
        let identity = CataloguePDFIdentity.identity(in: cg)
        if let stamp = source.catalogue {
            guard let snapshot, let record = try? snapshot.facts(at: source.relativePath).file.get().pair.record,
                  record.fileID == stamp.fileID, record.contentRevision == stamp.contentRevision,
                  record.sourcePDFSHA256.map({ identity == nil && $0 == source.fingerprint.sha256 })
                    ?? (identity == CataloguePDFIdentity(fileID: stamp.fileID, contentRevision: stamp.contentRevision)),
                  record.pages.count == pdf.pageCount,
                  let object = try JSONSerialization.jsonObject(with: record.originalJSON) as? [String: Any],
                  let pages = object["pages"] as? [[String: Any]] else { throw Failure.catalogue(source.relativePath) }
            let ordered = pages.sorted { ($0["physicalIndex"] as? Int ?? -1) < ($1["physicalIndex"] as? Int ?? -1) }
            return ReviewedSource(occurrence: source, pdf: pdf, bytes: bytes, record: record, rawPages: ordered,
                                  headers: carried, roles: roles, legacy: nil, legacyStarts: [])
        }
        guard identity == nil else { throw Failure.catalogue(source.relativePath) }
        var starts: [Int] = []
        var start = 0
        for index in roles.indices {
            let header = legacyHeader(in: pdf, index: index, roles: roles, carried: carried)
            if DocumentRuns.isStart(header?.classification) { start = index }
            starts.append(start)
        }
        return ReviewedSource(occurrence: source, pdf: pdf, bytes: bytes, record: nil, rawPages: nil,
                              headers: carried, roles: roles, legacy: legacy, legacyStarts: starts)
    }

    private static func legacyHeader(in pdf: PDFDocument, index: Int, roles: [PDFPageRole],
                                     carried: [String?]?) -> PDFPageHeader? {
        switch roles[index] {
        case .image:
            guard roles.indices.contains(index + 1), roles[index + 1] == .text else { return nil }
            return pdf.page(at: index + 1).flatMap { PDFHeaderParser.parse($0).header }
        case .text: return nil
        case .searchable: return carried?[index].flatMap { PDFHeaderParser.parse($0).header }
        }
    }

    private static func assembleReview(_ draft: ManualReviewDraft, documents: [ManualReviewDraft.Document],
                                       scopes: [UUID: ReviewScope], inputs: [UUID: ReviewedSource],
                                       snapshot: CatalogueReader.Snapshot?, root: URL, rootID: UUID,
                                       sourceProofs: [ManualReviewSource], protectedFolders: [URL],
                                       warnings initialWarnings: [String]) throws -> Draft {
        var pages: [Page] = []
        var groups: [ReviewedGroup] = []
        var origins: [OriginID: Origin] = [:]
        var adoptedObservations: [CatalogueObservation] = []
        let sourcesByID = Dictionary(uniqueKeysWithValues: sourceProofs.map { ($0.id, $0) })
        var warnings = initialWarnings
        for document in documents {
            var group = ReviewedGroup(document: document)
            if let scope = scopes[document.id], !scope.markers.isEmpty {
                group.context["markers"] = try scope.markers.map { try markerOrigin($0, sources: sourcesByID) }
            }
            for unit in draft.state.pages(in: document.id) {
                guard let source = inputs[unit.sourceID] else { throw Failure.reviewSelection }
                let sourcePageID = UUID()
                for index in unit.physicalIndices {
                    try Task.checkCancellation()
                    guard source.roles.indices.contains(index), let original = source.pdf.page(at: index) else {
                        throw Failure.unreadable(source.occurrence.relativePath)
                    }
                    let id = UUID()
                    let outputPage = try reviewedPage(at: index, source: source, unit: unit, sourcePageID: sourcePageID,
                                                      snapshot: snapshot, origins: &origins, observed: &adoptedObservations)
                    if !group.origins.contains(outputPage.origin) { group.origins.append(outputPage.origin) }
                    if let prior = outputPage.priorID { group.output.recordPageID(prior, as: id) }
                    if group.evidencePages[unit.id] == nil { group.evidencePages[unit.id] = id }
                    var catalogue = outputPage.catalogue
                    catalogue["id"] = id.uuidString
                    catalogue["physicalIndex"] = pages.count
                    catalogue["documentID"] = group.output.id.uuidString
                    pages.append(Page(original: original, sourceBytes: source.bytes,
                                      sourcePath: source.occurrence.relativePath, sourceIndex: index,
                                      document: .reviewed(document.id), header: source.headers?[index], catalogue: catalogue))
                }
            }
            groups.append(group)
        }
        let copiedOrigins = Dictionary(groups.flatMap { group in
            group.origins.map { ($0, Set([group.output.id])) }
        }, uniquingKeysWith: { $0.union($1) })
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        var records: [[String: Any]] = []
        var logicalDocuments: [DocumentKey: LogicalDocument] = [:]
        for group in groups {
            let inputRecords = group.origins.compactMap { origins[$0] }
            let label = documentLabel(group, origins: inputRecords)
            var context = group.context
            context["sourceDocuments"] = inputRecords.map(\.sourceRecord)
            var fields = inheritedFields(inputRecords, pageIDs: group.output.pageIDs, label: label, warnings: &warnings)
            try applyReviewedFields(group.document.fields, to: &fields, evidencePages: group.evidencePages, context: &context)
            var record: [String: Any] = ["id": group.output.id.uuidString, "ownerFileID": identity.fileID.uuidString,
                                         "fields": fields, "manualReview": context]
            let enclosureCandidates = Set(inputRecords.compactMap(\.enclosure))
            if inputRecords.count == 1, let enclosed = enclosureCandidates.first,
               let targets = copiedOrigins[enclosed], targets.count == 1, let target = targets.first, target != group.output.id {
                record["enclosedWith"] = ["documentID": target.uuidString, "ownerFileID": identity.fileID.uuidString]
            } else if !enclosureCandidates.isEmpty {
                warnings.append("“\(label)” has a source enclosure link with no unique target in these groups. Its original reference is recorded as source context.")
            }
            var logical = group.output
            logical.label = label
            logical.record = record
            logicalDocuments[.reviewed(group.document.id)] = logical
            records.append(record)
        }
        if scopes.values.contains(where: { !$0.markers.isEmpty }) {
            warnings.append("Reviewed box and folder labels are recorded as source context in the copy.")
        }
        let companion = try JSONSerialization.data(withJSONObject: [
            "schema": CatalogueRecord.schema, "fileID": identity.fileID.uuidString,
            "contentRevision": identity.contentRevision.uuidString, "revision": UUID().uuidString, "parents": [],
            "fileFields": [:], "documents": records, "pages": pages.map(\.catalogue),
            "manualReview": ["schema": 1, "rootName": root.lastPathComponent, "draftID": draft.id.uuidString,
                             "draftRevision": draft.revision, "unavailableInputCount": draft.skippedInputs.count],
        ], options: [.sortedKeys])
        let verified = try CatalogueRecord(json: companion)
        let made = try makePDF(pages, identity: identity, companion: verified)
        if let notice = strippedPrintedLinkWarning(made.strippedPrintedLinks) { warnings.append(notice) }
        let checks = adoptedObservations
        let legacy = inputs.compactMapValues(\.legacy)
        let order = documents.map { DocumentKey.reviewed($0.id) }
        return Draft(ranges: preview(pages, documents: logicalDocuments, order: order), pageCount: pages.count,
                     documentCount: records.count, pdf: made.pdf, companion: companion,
                     protection: SegmentExportDestination.Protection(folders: protectedFolders), warnings: warnings) {
            try verifyReviewSources(sourceProofs, catalogue: checks, legacy: legacy, root: root, rootID: rootID)
        }
    }

    private static func documentLabel(_ group: ReviewedGroup, origins: [Origin]) -> String {
        let inheritedTitle = (origins.first?.fields["title"] as? [String: Any])?["value"] as? String
        let title = group.document.fields.entries[.title]?.value ?? (origins.count == 1 ? inheritedTitle : nil)
        let source = origins.first?.sourceRecord["path"] as? String ?? "Document"
        return title.flatMap { $0.isEmpty ? nil : $0 } ?? (source as NSString).lastPathComponent
    }

    private static func reviewedPage(at index: Int, source: ReviewedSource, unit: ManualReviewDraft.Page,
                                     sourcePageID: UUID, snapshot: CatalogueReader.Snapshot?,
                                     origins: inout [OriginID: Origin], observed: inout [CatalogueObservation]) throws
        -> (origin: OriginID, priorID: UUID?, catalogue: [String: Any]) {
        let path = source.occurrence.relativePath
        var origin: [String: Any] = ["path": path, "physicalIndex": index,
                                     "sha256": source.occurrence.fingerprint.sha256.base64EncodedString()]
        origin["reviewRotation"] = unit.rotation
        var entry: [String: Any]
        let originID: OriginID
        let priorID: UUID?
        let priorRotation: Int
        if let record = source.record, let rawPages = source.rawPages, let snapshot {
            let facts = snapshot.facts(at: path, physicalPageIndex: index)
            guard let page = facts.page, let owner = try? facts.document.get() else { throw Failure.catalogue(path) }
            let key = DocumentKey(owner)
            originID = .catalogue(key)
            priorID = page.id
            priorRotation = page.viewRotation ?? 0
            observed.append(CatalogueObservation(path: path, index: index, revision: facts.revision))
            if origins[originID] == nil {
                let sourceDocument = try catalogueDocument(owner, enclosure: try? facts.enclosure?.get(), name: path)
                guard let fields = sourceDocument.record["fields"] as? [String: Any],
                      let provenance = sourceDocument.record["segmentSource"] as? [String: Any] else { throw Failure.catalogue(path) }
                let enclosure = owner.document.enclosedWith.map {
                    sourceDocument.enclosure.map(OriginID.catalogue) ?? .unresolvedEnclosure(owner: $0.ownerFileID, document: $0.documentID)
                }
                origins[originID] = Origin(fields: fields, sourceRecord: provenance, enclosure: enclosure)
            }
            entry = rawPages[index]
            origin["fileID"] = record.fileID.uuidString
            origin["contentRevision"] = record.contentRevision.uuidString
            origin["revision"] = record.revision.uuidString
            origin["pageID"] = page.id.uuidString
            origin["documentID"] = page.documentID.uuidString
            origin["sourcePageID"] = page.sourcePageID?.uuidString
            origin["derivedFrom"] = entry["segmentSource"]
        } else {
            guard let legacy = source.legacy else { throw Failure.unreadable(path) }
            priorID = nil
            priorRotation = 0
            let start = source.legacyStarts[index]
            originID = .legacy(source.occurrence.id, start)
            if origins[originID] == nil {
                let header = legacyHeader(in: source.pdf, index: start, roles: source.roles, carried: source.headers)
                let effective = UserItemFields.applied(legacy.corrections, to: header?.itemFields ?? PDFItemFields())
                let fields = legacyDocumentFields(legacy.tags, itemFields: effective, corrections: legacy.corrections)
                origins[originID] = Origin(fields: fields, sourceRecord: ["path": path, "physicalIndex": start], enclosure: nil)
            }
            origin["finderTags"] = legacy.names
            let role = source.roles[index]
            entry = ["role": role == .searchable && source.headers?[index] == nil ? "page" : role.rawValue]
        }
        entry.removeValue(forKey: "viewRotation")
        let rotation = (priorRotation + unit.rotation) % 360
        if rotation != 0 {
            guard let role = entry["role"] as? String, CatalogueRecord.Page.rotatableRoles.contains(role)
            else { throw Failure.pageChanged(path, index) }
            entry["viewRotation"] = rotation
        }
        entry["sourcePageID"] = sourcePageID.uuidString
        entry["segmentSource"] = origin
        return (originID, priorID, entry)
    }

    private static func inheritedFields(_ origins: [Origin], pageIDs: [UUID: UUID], label: String,
                                        warnings: inout [String]) -> [String: Any] {
        guard let first = origins.first else { return [:] }
        var fields: [String: Any] = [:]
        var hasDifferences = false
        var hasMissingEvidence = false
        let keys = Set(origins.flatMap { $0.fields.keys })
        for key in keys {
            guard var envelope = first.fields[key] as? [String: Any], origins.dropFirst().allSatisfy({ origin in
                guard let other = origin.fields[key] as? [String: Any] else { return false }
                let currentValue = envelope.filter { $0.key == "state" || $0.key == "value" }
                let otherValue = other.filter { $0.key == "state" || $0.key == "value" }
                return NSDictionary(dictionary: currentValue).isEqual(NSDictionary(dictionary: otherValue))
            }) else {
                hasDifferences = true
                continue
            }
            if let evidence = envelope["evidence"] as? [[String: Any]] {
                envelope["evidence"] = evidence.compactMap { item -> [String: Any]? in
                    guard let raw = item["pageID"] as? String, let page = UUID(uuidString: raw) else { return item }
                    guard let mapped = pageIDs[page] else { hasMissingEvidence = true; return nil }
                    var mappedItem = item
                    mappedItem["pageID"] = mapped.uuidString
                    return mappedItem
                }
            }
            fields[key] = envelope
        }
        if hasDifferences {
            warnings.append("“\(label)” combines documents with different source fields. The copy carries fields that agree and values entered in review.")
        }
        if hasMissingEvidence {
            warnings.append("“\(label)” has source evidence on pages outside this group. Those references remain in the original catalogue.")
        }
        return fields
    }

    private static func applyReviewedFields(_ review: ManualReviewDraft.Fields, to fields: inout [String: Any],
                                            evidencePages: [UUID: UUID], context: inout [String: Any]) throws {
        for (field, entry) in review.entries {
            let page = entry.evidencePage.flatMap { evidencePages[$0] }
            let value = entry.value
            let isEmpty = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            switch field {
            case .title: fields["title"] = manualEnvelope(isEmpty ? nil : value, page: page)
            case .documentType: fields["documentKind"] = manualEnvelope(isEmpty ? nil : value, page: page)
            case .author: fields["byline"] = manualEnvelope(isEmpty ? nil : reviewedNames(value), page: page)
            case .recipient: fields["recipients"] = manualEnvelope(isEmpty ? nil : reviewedNames(value), page: page)
            case .notes: context["notes"] = manualEnvelope(isEmpty ? nil : value, page: page)
            case .date, .sentWith, .publicationDate:
                let key = field == .date ? "documentDate" : field.rawValue
                let date = try ManualReviewDraft.Fields.date(value)
                let dateValue = date.map { ["date": $0.wireValue, "uncertain": field == .date && review.uncertain == true] as [String: Any] }
                fields[key] = manualEnvelope(dateValue, page: page)
            }
        }
        if let uncertain = review.uncertain, review.entries[.date] == nil,
           let field = fields["documentDate"] as? [String: Any], var date = field["value"] as? [String: Any] {
            date["uncertain"] = uncertain
            fields["documentDate"] = manualEnvelope(date, page: nil)
        }
        if !review.addedSubjects.isEmpty || !review.removedSubjects.isEmpty {
            let existing = (fields["subjects"] as? [String: Any])?["value"] as? [String] ?? []
            let subjects = review.applyingSubjects(to: existing)
            if existing != subjects { fields["subjects"] = manualEnvelope(subjects, page: nil) }
        }
    }

    private static func reviewedNames(_ value: String) -> [String] {
        value.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func manualEnvelope(_ value: Any?, page: UUID?) -> [String: Any] {
        let revision = UUID().uuidString
        var result: [String: Any] = ["state": value == nil ? "cleared" : "value", "origin": "user",
                                     "fieldRevision": revision, "checkedRevision": revision]
        result["value"] = value
        if let page {
            result["evidence"] = [["source": "user", "pageID": page.uuidString, "supportsRevision": revision]]
        }
        return result
    }

    private static func markerOrigin(_ page: ManualReviewDraft.Page, sources: [UUID: ManualReviewSource]) throws -> [String: Any] {
        guard let source = sources[page.sourceID] else { throw Failure.reviewSelection }
        var record: [String: Any] = ["path": source.relativePath, "physicalIndices": page.physicalIndices,
                                     "sha256": source.fingerprint.sha256.base64EncodedString()]
        switch page.disposition {
        case .box(let name): record["box"] = name
        case .folder(let name): record["folder"] = name
        default: throw Failure.reviewSelection
        }
        return record
    }

    private static func verifyReviewSources(_ sources: [ManualReviewSource], catalogue: [CatalogueObservation],
                                            legacy: [UUID: LegacyObservation], root: URL, rootID: UUID) throws {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        try CorpusWalker.withDatalessMaterializationDisabled {
            for source in sources { try source.verify(in: root) }
            let legacySources = sources.filter { legacy[$0.id] != nil }
            let current = try legacyObservations(legacySources, in: root)
            for source in legacySources where legacy[source.id] != current[source.id] {
                throw ManualReviewError.changedInput(source.relativePath)
            }
            let paths = Array(Set(catalogue.map { UTF8Key($0.path) })).map(\.string)
            if !paths.isEmpty {
                let snapshot = try catalogueSnapshot(root: root, paths: paths, rootID: rootID)
                for check in catalogue where snapshot.facts(at: check.path, physicalPageIndex: check.index).revision != check.revision {
                    throw ManualReviewError.changedInput(check.path)
                }
            }
        }
    }
}
