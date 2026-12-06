import ArchiveCore
import Foundation
import PDFKit
import ProcessorCore

enum ProcessorManualReviewFiling {
    struct Preview: Identifiable, Codable, Sendable {
        let id: UUID
        let draftID: UUID
        let revision: UInt64
        let createdAt: Date
        let items: [Item]
        let reviewKeys: [UUID: Data]
        fileprivate let operationDirectory: URL
        fileprivate let workspaceProof: ReviewDirectoryProof
        fileprivate let destination: ProcessorManualReviewDestination
        fileprivate let files: [PreparedFile]

        var outputDirectory: URL { destination.url }
        func filingProgress() throws -> (filedKeys: [UUID: Data], complete: Bool) {
            let ledger = try ProcessorManualReviewFiling.persistence(for: self)
            let written = Set(zip(items, files).compactMap { item, file in
                ledger.receipts.contains(file.id) ? item.id : nil
            })
            return (reviewKeys.filter { written.contains($0.key) }, ledger.complete)
        }
        var publicationStarted: Bool {
            FileManager.default.fileExists(atPath: operationDirectory.appendingPathComponent("folder.json").path)
        }
        fileprivate var journal: URL { operationDirectory.appendingPathComponent("preview.json") }
        fileprivate var resultJournal: URL { operationDirectory.appendingPathComponent("result.json") }
    }

    struct Item: Identifiable, Codable, Sendable {
        let id: UUID
        let filename: String
        let fields: ManualReviewDraft.Fields
        let box: String?
        let folder: String?
        let marker: Marker?
        let pages: [PageOrigin]
        var unreadScanPages: [Int] = []
        var noteLinkFailure: NoteLinkReport.Failure? = nil

        var noteLinks: NoteLinkReport { .init(unreadPages: unreadScanPages, failure: noteLinkFailure) }

        var physicalPageCount: Int { pages.count * 2 }
    }

    struct Marker: Codable, Sendable {
        let isBox: Bool
        let name: String

        var itemType: ItemType { isBox ? .box : .folder }
        fileprivate var classification: DocumentClassification { isBox ? .boxLabel : .folderLabel }

        fileprivate func applying(to filename: String) -> ContainerMarker {
            let key: ContainerField = isBox ? .container : .folder
            return ContainerMarker(fileName: filename, type: itemType,
                                   read: ContainerFieldSet([key: ContainerValue(name, source: .user)]),
                                   startedByUser: true)
        }
    }

    struct PageOrigin: Codable, Sendable {
        let relativePath: String
        let physicalIndices: [Int]
        let rotation: Int
        let digest: Data
        let sourcePageID: UUID
        let ocr: ProcessorManualReviewOCR.Reading.Status
        let ocrMessage: String?
    }

    struct FileResult: Identifiable, Codable, Sendable {
        enum Status: String, Codable, Sendable { case filed, alreadyFiled, blocked, retryable }
        let id: UUID
        let filename: String
        let status: Status
        var message: String? = nil
        var unreadScanPages: [Int] = []
        var noteLinkFailure: NoteLinkReport.Failure? = nil

        var noteLinks: NoteLinkReport { .init(unreadPages: unreadScanPages, failure: noteLinkFailure) }
    }

    struct CommitResult: Sendable {
        let files: [FileResult]
        let markerWarning: String?
        var complete: Bool {
            markerWarning == nil && files.allSatisfy { $0.status == .filed || $0.status == .alreadyFiled }
        }
        var noteLinkWarning: String? {
            NoteLinkReport.filingWarning(files.map { ($0.filename, $0.noteLinks) })
        }
    }

    fileprivate struct PreparedFile: Codable, Sendable {
        let id: UUID
        let pdf: ManualReviewSource
        let sources: [ManualReviewSource]
        let record: Data
        let preservation: ProcessorPreservationFiling
    }

    private struct Persistence: Codable {
        var receipts: Set<UUID> = []
        var complete = false
    }

    private struct Group {
        let id: UUID
        let pages: [ManualReviewDraft.Page]
        let fields: ManualReviewDraft.Fields
        var marker: Marker? = nil
    }

    private static let maximumBatchBytes: Int64 = 512 * 1024 * 1024

    static func workspace() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        return support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ArchiveSuite", isDirectory: true)
            .appendingPathComponent("ManualReviewPhotoExports", isDirectory: true)
    }

    /// Preparations stay in the app workspace. This records the exact PDF and companion bytes,
    /// destination name and operation IDs before the user approves publication.
    static func prepare(draft: ManualReviewDraft, groupIDs: Set<UUID>, destination parent: URL,
                        workspace: URL) async throws -> Preview {
        guard draft.kind == .photos else { throw ManualReviewError.invalidCommand }
        let input = URL(fileURLWithPath: draft.rootPath, isDirectory: true)
        try ReviewDirectoryProof.requireDisjoint(input, parent)
        try ProcessorManualReviewJournal.prepareWorkspace(workspace)
        try ReviewDirectoryProof.requireDisjoint(input, workspace)
        try ReviewDirectoryProof.requireDisjoint(parent, workspace)

        let groups = try selectedGroups(draft, groupIDs: groupIDs)
        let sources = Dictionary(draft.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var byteCount: Int64 = 0
        for page in groups.flatMap(\.pages) {
            guard let source = sources[page.sourceID] else { throw ManualReviewError.damagedDraft }
            let size = source.fingerprint.byteCount
            guard size > 0, size <= maximumBatchBytes - byteCount else {
                throw ProcessorManualReviewFailure.exportTooLarge
            }
            byteCount += size
        }

        let policy = try ProcessorManualReviewPolicy.frozen(in: draft)
        let sizing = SessionProcessingConfig.runSizing()
        let resolver = await SettingsLayerStore.shared.resolver(at: parent)
        let settings = resolver.resolveAll()
        let linkNotes = SettingsKey.linksPrintedNotes(settings)
        let linkNavigation = SettingsKey.linksPrintedNavigation(settings)
        var textLayer = PDFGenerator.TextLayerOptions.from(settings)
        // Each reviewed photo keeps its image page and separate text page.
        textLayer.searchableFor = []
        let id = UUID()
        let destination = try ProcessorManualReviewDestination(parent: parent, batchID: id)
        let draftDirectory = workspace.appendingPathComponent(draft.id.uuidString, isDirectory: true)
        let working = draftDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try ProcessorManualReviewJournal.prepareWorkspace(draftDirectory)
        try ProcessorManualReviewJournal.prepareWorkspace(working)
        let workspaceProof = try ReviewDirectoryProof.capture(working)
        var retained = false
        defer {
            if !retained, (try? ReviewDirectoryProof.capture(working)) == workspaceProof {
                try? FileManager.default.removeItem(at: working)
            }
        }

        var items: [Item] = []
        var files: [PreparedFile] = []
        for (offset, group) in groups.enumerated() {
            try Task.checkCancellation()
            guard let first = group.pages.first else { throw ManualReviewError.damagedDraft }
            let context = draft.state.container(at: first.id)
            let name = filename(for: group, ordinal: offset + 1)
            let result = try await prepareGroup(group, filename: name, box: context.box, folder: context.folder,
                                                sources: sources, input: input, workspace: working,
                                                cache: draftDirectory, policy: policy, sizing: sizing,
                                                textLayer: textLayer, linkPrintedNotes: linkNotes,
                                                linkPrintedNavigation: linkNavigation)
            items.append(result.item)
            files.append(result.file)
        }
        let keys = try Dictionary(uniqueKeysWithValues: groupIDs.map { ($0, try draft.filingKey(for: $0)) })
        let preview = Preview(id: id, draftID: draft.id, revision: draft.revision, createdAt: Date(),
                              items: items, reviewKeys: keys, operationDirectory: working, workspaceProof: workspaceProof,
                              destination: destination, files: files)
        try ProcessorManualReviewJournal.save(preview, to: preview.journal, new: true)
        retained = true
        return preview
    }

    static func previews(draftID: UUID, workspace: URL, includingComplete: Bool = false) throws -> [Preview] {
        let directory = workspace.appendingPathComponent(draftID.uuidString, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        try ProcessorManualReviewJournal.checkWorkspace(directory)
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try entries.compactMap { working -> Preview? in
            guard let id = UUID(uuidString: working.lastPathComponent) else { return nil }
            let file = working.appendingPathComponent("preview.json")
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            try ProcessorManualReviewJournal.checkWorkspace(working)
            let preview = try ProcessorManualReviewJournal.load(Preview.self, from: file)
            guard preview.id == id, preview.draftID == draftID,
                  preview.operationDirectory.standardizedFileURL == working.standardizedFileURL,
                  try ReviewDirectoryProof.capture(working) == preview.workspaceProof else {
                throw ProcessorManualReviewFailure.missingPreview
            }
            return try !includingComplete && persistence(for: preview).complete ? nil : preview
        }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The approval must match the current saved draft. Once a batch started publishing, a
    /// separate explicit recovery can retry the frozen operation even if the draft has since moved on.
    static func commit(_ preview: Preview, draft: ManualReviewDraft) throws -> CommitResult {
        guard draft.id == preview.draftID, draft.revision == preview.revision else { throw ManualReviewError.staleDraft }
        return try publish(preview, draft: draft, recovering: false)
    }

    static func recover(_ preview: Preview, draft: ManualReviewDraft) throws -> CommitResult {
        guard draft.id == preview.draftID else { throw ManualReviewError.staleDraft }
        return try publish(preview, draft: draft, recovering: true)
    }

    private static func publish(_ chosen: Preview, draft: ManualReviewDraft, recovering: Bool) throws -> CommitResult {
        try ProcessorManualReviewJournal.checkWorkspace(chosen.operationDirectory)
        let lease = try ProcessorCatalogueRun.Lease(journal: chosen.journal)
        return try withExtendedLifetime(lease) {
            let preview = try ProcessorManualReviewJournal.load(Preview.self, from: chosen.journal)
            guard preview.id == chosen.id, preview.draftID == chosen.draftID,
                  preview.revision == chosen.revision, preview.operationDirectory == chosen.operationDirectory,
                  try ReviewDirectoryProof.capture(preview.operationDirectory) == preview.workspaceProof,
                  preview.destination.directoryName == ProcessorManualReviewDestination.directoryName(for: preview.id),
                  preview.items.count == preview.files.count,
                  zip(preview.items, preview.files).allSatisfy({ item, file in
                      !item.filename.contains("/") && item.filename.hasSuffix(".pdf")
                          && file.pdf.relativePath == file.id.uuidString + ".pdf"
                  }) else {
                throw ProcessorManualReviewFailure.missingPreview
            }
            if recovering, draft.revision != preview.revision {
                guard preview.publicationStarted else { throw ManualReviewError.staleDraft }
            }
            let input = URL(fileURLWithPath: draft.rootPath, isDirectory: true)
            try ReviewDirectoryProof.requireDisjoint(input, preview.destination.parent)
            var ledger = try persistence(for: preview)
            // Approving a completely stale preview must not leave an empty output folder.
            if !preview.publicationStarted {
                let unavailable = try unavailableFiles(preview, input: input)
                if unavailable.count == preview.files.count {
                    return CommitResult(files: unavailable, markerWarning: nil)
                }
            }
            let destination = try preview.destination.claim(in: preview.operationDirectory)
            var results: [FileResult] = []
            for (item, file) in zip(preview.items, preview.files) {
                try Task.checkCancellation()
                let published = ledger.receipts.contains(file.id)
                do {
                    if !published { try file.sources.forEach { try $0.verify(in: input) } }
                    try file.pdf.verify(in: preview.operationDirectory)
                    let receipt = try filePair(file, item: item, preview: preview, destination: destination)
                    guard receipt.operationID == file.id, receipt.pdfRelativePath == item.filename else {
                        throw ProcessorManualReviewFailure.missingPreview
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let failure as ManualReviewError {
                    results.append(.init(id: item.id, filename: item.filename, status: .blocked,
                                         message: failure.localizedDescription))
                    continue
                } catch let failure as CataloguePairFiler.Failure {
                    results.append(.init(id: item.id, filename: item.filename, status: .blocked,
                                         message: filingProblem(failure)))
                    continue
                } catch {
                    results.append(.init(id: item.id, filename: item.filename, status: .retryable,
                                         message: error.localizedDescription))
                    continue
                }
                if !published {
                    ledger.receipts.insert(file.id)
#if DEBUG
                    if ProcessorUITestConfiguration.interruptsManualReviewReceiptSave(
                        input: input, output: preview.destination.parent
                    ) {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC),
                                      userInfo: [NSLocalizedDescriptionKey: "Scratch export result could not be saved."])
                    }
#endif
                    try ProcessorManualReviewJournal.save(ledger, to: preview.resultJournal)
                }
                results.append(.init(id: item.id, filename: item.filename, status: published ? .alreadyFiled : .filed,
                                     message: item.noteLinks.filingNotice,
                                     unreadScanPages: item.unreadScanPages, noteLinkFailure: item.noteLinkFailure))
            }

            var markerWarning: String?
            if results.allSatisfy({ $0.status == .filed || $0.status == .alreadyFiled }) {
                if !ledger.complete { markerWarning = recordMarkers(preview, destination: destination) }
                if markerWarning == nil, !ledger.complete {
                    ledger.complete = true
                    try ProcessorManualReviewJournal.save(ledger, to: preview.resultJournal)
                }
            } else if preview.items.contains(where: { $0.marker != nil }) {
                markerWarning = "Box and folder labels will be saved when all documents in this export have filed."
            }
            return CommitResult(files: results, markerWarning: markerWarning)
        }
    }

    private static func unavailableFiles(_ preview: Preview, input: URL) throws -> [FileResult] {
        try zip(preview.items, preview.files).compactMap { item, file in
            do {
                try file.sources.forEach { try $0.verify(in: input) }
                return nil
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return FileResult(id: item.id, filename: item.filename, status: .blocked,
                                  message: error.localizedDescription)
            }
        }
    }

    private static func filePair(_ file: PreparedFile, item: Item, preview: Preview,
                                 destination: ReviewDirectoryProof) throws -> CataloguePairFiler.Receipt {
        let root = preview.outputDirectory
        return try ReviewDirectoryProof.withDirectory(root, expected: destination) { _, _ in
            let target = root.appendingPathComponent(item.filename)
            let filing = try ProcessorCatalogueFiling(operationID: file.id, root: root,
                                                      rootInstanceID: preview.id, destination: target)
            guard try ReviewDirectoryProof.capture(root) == destination else {
                throw ProcessorManualReviewFailure.destinationChanged
            }
            let prepared = preview.operationDirectory.appendingPathComponent(file.pdf.relativePath)
            return try filing.file(preparedPDF: prepared, record: file.record, preservation: file.preservation)
        }
    }

    private static func filingProblem(_ failure: CataloguePairFiler.Failure) -> String {
        switch failure {
        case .occupied(let name): return "“\(name)” is already present. Its contents were kept."
        case .changed(let name), .missing(let name): return "“\(name)” changed or is unavailable."
        default: return "The output pair could not be verified against this saved export."
        }
    }

    private static func persistence(for preview: Preview) throws -> Persistence {
        guard FileManager.default.fileExists(atPath: preview.resultJournal.path) else { return Persistence() }
        return try ProcessorManualReviewJournal.load(Persistence.self, from: preview.resultJournal)
    }

    private static func recordMarkers(_ preview: Preview, destination: ReviewDirectoryProof) -> String? {
        let markers = preview.items.compactMap { $0.marker?.applying(to: $0.filename) }
        guard !markers.isEmpty else { return nil }
        do {
            return try ReviewDirectoryProof.withDirectory(preview.outputDirectory, expected: destination) { fd, _ in
                let filenames = Set(preview.items.map(\.filename))
                let actual = try FileManager.default.contentsOfDirectory(atPath: preview.outputDirectory.path)
                guard !actual.contains(where: { $0.lowercased().hasSuffix(".pdf") && !filenames.contains($0) }) else {
                    throw ProcessorManualReviewFailure.cannotSaveMarkers
                }
                let artifacts = filenames.union(filenames.map(CatalogueRecord.companionFilename(forPDFFilename:)))
                    .union([PreservationCopy.directoryName])
                switch try ContainerInference.recordMarkers(markers, in: preview.outputDirectory, filedNow: artifacts,
                                                            holdingDirectory: fd) {
                case .wrote(let warnings), .unchanged(let warnings):
                    return ContainerLabelCapture.warningNote(warnings)
                case .leftAlone(let reason): return "The container labels were kept as they were. \(reason)."
                }
            }
        } catch {
            return error.localizedDescription
        }
    }

    private static func selectedGroups(_ draft: ManualReviewDraft, groupIDs: Set<UUID>) throws -> [Group] {
        guard !groupIDs.isEmpty, groupIDs.allSatisfy({ draft.state.documents[$0]?.finished == true }) else {
            throw ProcessorManualReviewFailure.noFinishedGroups
        }
        var groups: [Group] = []
        var seen = Set<UUID>()
        var box: Group?
        var folder: Group?
        for page in draft.state.pages {
            switch page.disposition {
            case .box(let name):
                box = Group(id: page.id, pages: [page], fields: .init(), marker: .init(isBox: true, name: name))
                folder = nil
            case .folder(let name):
                folder = Group(id: page.id, pages: [page], fields: .init(), marker: .init(isBox: false, name: name))
            case .document(let id) where groupIDs.contains(id):
                guard !seen.contains(id), let doc = draft.state.documents[id] else { continue }
                for marker in [box, folder].compactMap({ $0 }) where seen.insert(marker.id).inserted {
                    groups.append(marker)
                }
                seen.insert(id)
                groups.append(Group(id: id, pages: draft.state.pages(in: id), fields: doc.fields))
            default: break
            }
        }
        return groups
    }

    private static func filename(for group: Group, ordinal: Int) -> String {
        let fallback = group.marker.map { $0.isBox ? "Box label" : "Folder label" } ?? "Document"
        let raw = group.marker?.name ?? group.fields.entries[.title]?.value ?? fallback
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        let safe = raw.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Bound the name on volumes that use canonically decomposed UTF-8 as well.
        var remaining = 120
        let title = safe.prefix { character in
            remaining -= String(character).decomposedStringWithCanonicalMapping.utf8.count
            return remaining >= 0
        }
        return String(format: "%05d", ordinal) + " " + (title.isEmpty ? fallback : String(title)) + ".pdf"
    }

    private static func prepareGroup(_ group: Group, filename: String, box: String?, folder: String?,
                                     sources: [UUID: ManualReviewSource], input: URL, workspace: URL,
                                     cache: URL, policy: ProcessorManualReviewPolicy, sizing: SessionProcessingConfig.RunSizing,
                                     textLayer: PDFGenerator.TextLayerOptions, linkPrintedNotes: Bool,
                                     linkPrintedNavigation: Bool) async throws
        -> (item: Item, file: PreparedFile) {
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let prepared = workspace.appendingPathComponent(identity.fileID.uuidString + ".pdf")
        var partURLs: [URL] = []
        var scans: [URL: PDFNoteLinkWriter.Scan] = [:]
        defer { for part in partURLs { try? FileManager.default.removeItem(at: part) } }
        var sourcePages: [ProcessorCatalogueRecord.SourcePage] = []
        var originalCopies: [ProcessorPreservationFiling.LogicalPage] = []
        var provenance: [PageOrigin] = []
        var verifiedSources: [ManualReviewSource] = []
        for page in group.pages {
            try Task.checkCancellation()
            guard let source = sources[page.sourceID], page.physicalIndices == [0] else {
                throw ManualReviewError.damagedDraft
            }
            let originalName = (source.relativePath as NSString).lastPathComponent
            let photoCopy = workspace.appendingPathComponent(page.id.uuidString, isDirectory: true)
                .appendingPathComponent(originalName)
            try ProcessorManualReviewJournal.prepareWorkspace(photoCopy.deletingLastPathComponent())
            try source.bytes(in: input, limit: ProcessorManualReviewIntake.maximumPhotoBytes)
                .write(to: photoCopy, options: .withoutOverwriting)
            try ProcessorCatalogueRun.flushFileAndParent(photoCopy)
            let intake = try ProcessorPreservationFiling.Intake(url: photoCopy)
            guard intake.source.fingerprint == source.fingerprint else {
                throw ManualReviewError.changedInput(source.relativePath)
            }
            let reading = try await ProcessorManualReviewOCR.recordedReading(
                photoCopy, source: source, settings: policy.vision, rotation: page.rotation, workspace: cache,
                allowRead: policy.readDuringExport
            )
            let result = OCRResult(text: reading.text, classification: group.marker?.classification,
                                   rotationDegrees: page.rotation, errorMessage: reading.message, errorCode: nil)
            let part = workspace.appendingPathComponent("part-\(page.id.uuidString).pdf")
            partURLs.append(part)
            let output = try PDFGenerator().generateOutput(
                imageURL: photoCopy, result: result, model: LLMModel.appleVisionModels[0], outputURL: part,
                originalFileName: originalName,
                localAgentDisplayName: reading.status == .notRequested ? "Manual review" : nil,
                localAgentModelName: reading.status == .notRequested ? "OCR not requested" : nil,
                pdfImageMB: sizing.pdfImageMB, textColumns: sizing.textColumns,
                textLayer: reading.status == .read ? textLayer : nil,
                linkPrintedNotes: linkPrintedNotes, linkPrintedNavigation: linkPrintedNavigation,
                deferNoteLinks: true, textPageNotice: reading.status.textPageNotice
            )
            scans[part] = output.noteScan
            guard !output.imagePage.isPlaceholder else { throw ProcessorManualReviewFailure.invalidPhoto(originalName) }
            let sourcePage = ProcessorCatalogueRecord.SourcePage(roles: ["image", "text"])
            sourcePages.append(sourcePage)
            originalCopies.append(.init(source: intake, originalPageIndex: 0))
            provenance.append(.init(relativePath: source.relativePath, physicalIndices: page.physicalIndices,
                                    rotation: page.rotation, digest: source.fingerprint.sha256, sourcePageID: sourcePage.id,
                                    ocr: reading.status, ocrMessage: reading.message))
            verifiedSources.append(source)
        }

        let noteLinks = try PDFGenerator().mergeDocumentPDFs(
            sourcePDFs: partURLs, outputURL: prepared, catalogueIdentity: identity,
            linkPrintedNotes: linkPrintedNotes, linkPrintedNavigation: linkPrintedNavigation, firstPageScans: scans)
        guard let pdf = PDFDocument(url: prepared), pdf.pageCount == sourcePages.count * 2,
              pdf.documentRef.flatMap(CataloguePDFIdentity.identity(in:)) == identity else {
            throw ProcessorManualReviewFailure.invalidPreparedPDF(filename)
        }
        try ProcessorCatalogueRun.flushFileAndParent(prepared)
        let pdfProof = try ManualReviewSource(root: workspace, relativePath: prepared.lastPathComponent)
        let preservation = try ProcessorPreservationFiling(fileID: identity.fileID, pages: sourcePages,
                                                           inputs: originalCopies)
            .named(for: URL(fileURLWithPath: filename))
        let record = try ProcessorManualReviewRecord.make(
            groupID: group.id, fields: group.fields, marker: group.marker, pages: group.pages,
            box: box, folder: folder, sourcePages: sourcePages, provenance: provenance, identity: identity,
            preservation: preservation
        )
        return (Item(id: group.id, filename: filename, fields: group.fields, box: box, folder: folder,
                     marker: group.marker, pages: provenance, unreadScanPages: noteLinks.unreadPages,
                     noteLinkFailure: noteLinks.failure),
                PreparedFile(id: identity.fileID, pdf: pdfProof, sources: verifiedSources,
                             record: record, preservation: preservation))
    }
}
