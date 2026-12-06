import ArchiveCore
import Foundation
import PDFKit

enum ReaderManualReviewIntake {
    struct Inventory: Sendable {
        let used: [String]
        let skipped: [String]
    }

    /// A separate read-only inventory which never changes what the Library discovers.
    static func inventory(folder: URL, root: URL) throws -> Inventory {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let base = root.standardizedFileURL.path
        let folder = folder.standardizedFileURL
        guard folder.path == base || ManualReviewSource.relativePath(of: folder, in: root) != nil,
              folder.resolvingSymlinksInPath() == root.resolvingSymlinksInPath()
                || ManualReviewSource.relativePath(of: folder.resolvingSymlinksInPath(),
                                                   in: root.resolvingSymlinksInPath()) != nil else {
            throw ManualReviewError.unavailableInput(folder.path)
        }
        return try CorpusWalker.withDatalessMaterializationDisabled {
            let children = try FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            var skipped: [String] = []
            let picked = try children.compactMap { url -> String? in
                try Task.checkCancellation()
                guard url.pathExtension.lowercased() == "pdf",
                      let path = ManualReviewSource.relativePath(of: url, in: root),
                      !PreservationCopy.isPayloadPath(path) else { return nil }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values?.isRegularFile == true, values?.isSymbolicLink == false else {
                    skipped.append(path)
                    return nil
                }
                return path
            }
            return Inventory(used: picked.sorted(by: naturallyBefore), skipped: skipped.sorted(by: naturallyBefore))
        }
    }

    static func make(root: URL, inventory: Inventory, reader: CatalogueReader?) throws -> ManualReviewDraft {
        guard !inventory.used.isEmpty else { throw ManualReviewError.unavailableInput("No PDFs in this review") }
        guard inventory.used.count <= 500 else { throw ManualReviewError.inputTooLarge("Review selection (500-file limit)") }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let paths = inventory.used.sorted(by: naturallyBefore)
        let snapshot = try snapshot(reader: reader, paths: paths)
        var sources: [ManualReviewSource] = []
        var pages: [ManualReviewDraft.Page] = []
        var observations: [UUID: Data] = [:]
        var skipped = inventory.skipped
        for path in paths {
            try Task.checkCancellation()
            do {
                let facts = snapshot?.facts(at: path)
                let record = (try? facts?.file.get())?.pair.record
                let stamp = record.map { ManualReviewSource.CatalogueStamp(fileID: $0.fileID,
                    contentRevision: $0.contentRevision, recordRevision: $0.revision) }
                let source = try ManualReviewSource(root: root, relativePath: path, catalogue: stamp)
                let data = try source.bytes(in: root, limit: 128 * 1024 * 1024)
                guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
                    throw ManualReviewError.unavailableInput(path)
                }
                let membership = reviewPages(document, record: record, source: source.id)
                let observation: ReaderManualReviewObservation
                if let snapshot {
                    // A recognized PDF with no verified companion can still be reviewed visually.
                    observation = .adopted(membership.flatMap(\.physicalIndices).compactMap { index in
                        ReaderManualReviewObservation.Adopted(index: index,
                            facts: snapshot.facts(at: path, physicalPageIndex: index))
                    })
                } else {
                    let url = root.appendingPathComponent(path)
                    if case .success(let tags, let label) = TagReading.read(url),
                       document.documentRef.flatMap(CataloguePDFIdentity.identity(in:)) == nil {
                        observation = .legacy(tags, label)
                    } else {
                        observation = .unavailable
                    }
                }
                observations[source.id] = try JSONEncoder().encode(observation)
                sources.append(source)
                pages += membership
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped.append("\(path) — \(error.localizedDescription)")
            }
        }
        guard !pages.isEmpty else {
            throw ManualReviewError.unavailableInput(skipped.first ?? "No locally available PDFs")
        }
        guard pages.count <= 1500 else { throw ManualReviewError.inputTooLarge("Review selection (1,500-page limit)") }
        if let reader, let snapshot {
            let pagesBySource = Dictionary(grouping: pages, by: \.sourceID)
            let writer = CatalogueWriter(reader: reader)
            var minted: [ManualReviewSource] = []
            var refused: Set<UUID> = []
            for index in sources.indices {
                try Task.checkCancellation()
                let input = sources[index]
                let path = input.relativePath
                guard snapshot.canCreateCompanion(at: path) else { continue }
                do {
                    let base = try snapshot.editableFacts(at: path).file.get()
                    let receipt = try writer.initializeCompanion(basedOn: base, expectedSHA256: input.fingerprint.sha256)
                    let record = receipt.after.pair.record
                    sources[index] = input.withCatalogue(.init(fileID: record.fileID, contentRevision: record.contentRevision,
                                                                recordRevision: record.revision))
                    minted.append(sources[index])
                } catch {
                    refused.insert(input.id)
                    skipped.append("\(path) — Reader could not verify and save the catalogue companion.")
                }
            }
            if !minted.isEmpty {
                let scope = reader.snapshot(.init(relativePDFPaths: minted.map(\.relativePath), isComplete: false))
                for input in minted {
                    let indices = pagesBySource[input.id, default: []].flatMap(\.physicalIndices)
                    let facts = indices.compactMap { page in
                        ReaderManualReviewObservation.Adopted(index: page,
                            facts: scope.facts(at: input.relativePath, physicalPageIndex: page))
                    }
                    guard facts.count == indices.count else {
                        refused.insert(input.id)
                        skipped.append("\(input.relativePath) — The catalogue changed while starting the review.")
                        continue
                    }
                    observations[input.id] = try JSONEncoder().encode(ReaderManualReviewObservation.adopted(facts))
                }
            }
            if !refused.isEmpty {
                sources.removeAll { refused.contains($0.id) }
                pages.removeAll { refused.contains($0.sourceID) }
                for id in refused { observations[id] = nil }
                guard !pages.isEmpty else {
                    throw ManualReviewError.unavailableInput(skipped.first ?? "No locally available PDFs")
                }
            }
        }
        return ManualReviewDraft(kind: .pdfs, root: root, rootInstanceID: reader?.rootInstanceID, sources: sources,
            pages: pages, skippedInputs: skipped, inputObservations: observations)
    }

    static func refreshedObservations(_ draft: ManualReviewDraft, root: URL, reader: CatalogueReader?) throws
        -> (changes: [UUID: Data], rows: [String]) {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let current = try snapshot(reader: reader, paths: draft.sources.map(\.relativePath))
        let pages = Dictionary(grouping: draft.state.pages, by: \.sourceID)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var changes: [UUID: Data] = [:]
        var rows: [String] = []
        for source in draft.sources {
            try Task.checkCancellation()
            let path = source.relativePath
            guard let bytes = draft.inputObservations?[source.id],
                  let previous = try? decoder.decode(ReaderManualReviewObservation.self, from: bytes),
                  (try? source.verify(in: root)) != nil else {
                rows.append("\(path) — the original is unavailable or changed.")
                continue
            }
            let next: ReaderManualReviewObservation
            var summaries: [String] = []
            switch (previous, current) {
            case (.legacy(let oldTags, let oldLabel), nil):
                let url = root.appendingPathComponent(path)
                guard case .success(let tags, let label) = TagReading.read(url), tags != oldTags || label != oldLabel else {
                    continue
                }
                next = .legacy(tags, label)
                let added = tags.filter { !oldTags.contains($0) }
                let removed = oldTags.filter { !tags.contains($0) }
                summaries = added.map { "added \($0)" } + removed.map { "removed \($0)" }
            case (.adopted(let old), let current?):
                let indices = pages[source.id, default: []].flatMap(\.physicalIndices)
                let facts = indices.compactMap {
                    ReaderManualReviewObservation.Adopted(index: $0, facts: current.facts(at: path, physicalPageIndex: $0))
                }
                let previousByIndex = Dictionary(old.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
                guard !facts.isEmpty, facts.count == old.count, facts.allSatisfy({ fact in
                    guard let before = previousByIndex[fact.index] else { return false }
                    return fact.pageID == before.pageID && fact.ownerProof == before.ownerProof
                        && fact.documentID == before.documentID && fact.ownerGeneration == before.ownerGeneration
                }) else {
                    rows.append("\(path) — page membership or catalogue owner changed. Start a review of the current file.")
                    continue
                }
                guard facts.contains(where: { fact in
                    previousByIndex[fact.index]?.fields != fact.fields || previousByIndex[fact.index]?.rotation != fact.rotation
                }) else { continue }
                next = .adopted(facts)
                summaries = Array(Set(facts.flatMap(\.summary))).sorted()
            default: continue
            }
            changes[source.id] = try encoder.encode(next)
            rows.append("\(path) — " + (summaries.isEmpty ? "reread the filed fields" : summaries.joined(separator: ", ")))
        }
        return (changes, rows)
    }

    private static func snapshot(reader: CatalogueReader?, paths: [String]) throws -> CatalogueReader.Snapshot? {
        guard let reader else { return nil }
        let initial = reader.snapshot(.init(relativePDFPaths: paths, isComplete: false))
        let split = paths.contains { path in
            guard let record = try? initial.facts(at: path).file.get().pair.record else { return false }
            return record.documents.contains { $0.ownerFileID != record.fileID }
        }
        return split ? reader.discover(including: paths, remembering: initial.memory) : initial
    }

    private static func reviewPages(_ pdf: PDFDocument, record: CatalogueRecord?, source: UUID)
        -> [ManualReviewDraft.Page] {
        let fallback = PDFPageRole.roles(of: pdf)
        let recorded = record?.sourcePDFSHA256 == nil
            ? record?.pages.sorted { $0.physicalIndex < $1.physicalIndex } : nil
        var result: [ManualReviewDraft.Page] = []
        var index = 0
        while index < pdf.pageCount {
            var indices = [index]
            if index + 1 < pdf.pageCount {
                let pair: Bool
                if let recorded, recorded.count == pdf.pageCount {
                    let first = recorded[index], second = recorded[index + 1]
                    pair = first.role == "image" && second.role == "text"
                        && first.documentID == second.documentID && first.sourcePageID != nil
                        && first.sourcePageID == second.sourcePageID
                } else {
                    pair = fallback[index] == .image && fallback[index + 1] == .text
                        && pdf.page(at: index + 1).map { PDFHeaderParser.parse($0).header != nil } == true
                }
                if pair { indices.append(index + 1) }
            }
            result.append(.init(sourceID: source, physicalIndices: indices))
            index += indices.count
        }
        return result
    }

    static func naturallyBefore(_ lhs: String, _ rhs: String) -> Bool {
        let result = lhs.localizedStandardCompare(rhs)
        return result == .orderedSame ? lhs.utf8.lexicographicallyPrecedes(rhs.utf8) : result == .orderedAscending
    }
}

enum ReaderManualReviewObservation: Codable {
    case legacy([String], Int?)
    case adopted([Adopted])
    case unavailable

    struct Adopted: Codable {
        let index: Int
        let pageID: UUID
        let rotation: Int?
        let ownerPath: String
        let ownerFileID: UUID
        let ownerGeneration: UUID
        let ownerProof: ItemFacts.FileFacts.OccurrenceProof
        let documentID: UUID
        let fields: [CatalogueEdit.DocumentField: UUID]
        let summary: [String]

        init?(index: Int, facts: ItemFacts) {
            guard let page = facts.page, let document = try? facts.document.get() else { return nil }
            self.index = index
            pageID = page.id
            rotation = page.viewRotation
            ownerPath = document.owner.pair.occurrence.relativePath
            ownerFileID = document.owner.revision.fileID
            ownerGeneration = document.owner.revision.content
            ownerProof = document.owner.occurrenceProof
            documentID = document.document.id
            fields = Self.fieldRevisions(document.document.fields)
            let field = document.document.fields
            var summary: [String] = []
            if case .value(let title) = field?.title?.current { summary.append(title) }
            if case .value(let date) = field?.documentDate?.current { summary.append(date.date.display) }
            if case .value(let subjects) = field?.subjects?.current, !subjects.isEmpty {
                summary.append(subjects.joined(separator: ", "))
            }
            self.summary = summary
        }

        static func fieldRevisions(_ sorted: CatalogueRecord.DocumentFields?) -> [CatalogueEdit.DocumentField: UUID] {
            guard let sorted else { return [:] }
            let revision: [CatalogueEdit.DocumentField: UUID?] = [
                .title: sorted.title?.fieldRevision, .documentDate: sorted.documentDate?.fieldRevision,
                .sentWith: sorted.sentWith?.fieldRevision, .publicationDate: sorted.publicationDate?.fieldRevision,
                .byline: sorted.byline?.fieldRevision, .senders: sorted.senders?.fieldRevision,
                .recipients: sorted.recipients?.fieldRevision, .documentKind: sorted.documentKind?.fieldRevision,
                .subjects: sorted.subjects?.fieldRevision
            ]
            return revision.compactMapValues { $0 }
        }
    }
}
