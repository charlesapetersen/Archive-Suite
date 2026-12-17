import ArchiveCore
import Foundation
import PDFKit
import ProcessorCore

extension OCRProcessor {
    nonisolated static var pendingCatalogueURL: URL {
        pendingRunURL.deletingLastPathComponent().appendingPathComponent("pending_catalogue.json")
    }

    nonisolated static func savedCatalogueRun() -> ProcessorCatalogueRun? {
        try? ProcessorCatalogueRun.load(from: pendingCatalogueURL)
    }

    /// `keepPreservationCopies`: the run's own answer (`ResolvedRunConfig.keepPreservationCopies`); nil reads the
    /// general layer now, for a run that has no config of its own yet.
    func beginCatalogueRun(outputRoot: URL, sources: [URL], resuming: Bool = false,
                           keepPreservationCopies: Bool? = nil,
                           migration: StagedMigrationBatch? = nil,
                           confirmResume: () -> Bool = { true }) async -> Bool {
        guard !catalogueStopUnwinding else { return false }
        do {
            let lease = try ProcessorCatalogueRun.Lease(journal: Self.pendingCatalogueURL)
            guard confirmResume() else {
                checkForPendingBatch()
                statusMessage = "The saved run changed before it could be resumed. Check the interrupted-run controls again."
                return false
            }
            catalogueDocumentFields = [:]
            catalogueMergeInputs = [:]
            catalogueFilingWarning = ""
            if let saved = Self.savedCatalogueRun() {
                let originalPaths = saved.sources.map { $0.standardizedFileURL.path }
                guard resuming, saved.files == nil, saved.outputRoot.path == outputRoot.standardizedFileURL.path,
                      sources.map({ $0.standardizedFileURL.path }) == originalPaths else {
                    checkForPendingBatch()
                    statusMessage = "A Process Files working copy is still saved. Resume it before starting another run."
                    return false
                }
                if let migration = saved.migration {
                    try await PDFGenerator.runWorker(priority: .utility) {
                        for group in migration.groups { try group.record.verifyImages(in: group.folder) }
                    }
                }
                catalogueRun = saved
                catalogueRunLease = lease
                return true
            }
            guard !Self.workingOutputOccupied(Self.pendingCatalogueURL) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if !resuming, [Self.pendingRunURL, Self.pendingBatchURL, Self.pendingMixedPDFURL].contains(where: Self.workingOutputOccupied) {
                checkForPendingBatch()
                statusMessage = "An interrupted run is still saved. Resume it before starting another run."
                return false
            }
            let captureHandoff = captureSession?.handoffPhotoSnapshot(for: sources) ?? [:]
            let intake = keepPreservationCopies ?? SettingsLayerStore.shared.keepsPreservationCopies
                ? try await PDFGenerator.runWorker(priority: .utility) {
                    var verified: [URL: ProcessorPreservationFiling.Intake] = [:]
                    for source in Set(sources) {
                        try Task.checkCancellation()
                        do {
                            verified[source] = try ProcessorPreservationFiling.Intake(url: source, resolveSelectedLink: true)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            throw PreservationIntakeFailure(filename: source.lastPathComponent)
                        }
                    }
                    try Task.checkCancellation()
                    return verified
                } : nil
            catalogueRun = try ProcessorCatalogueRun.create(outputRoot: outputRoot, sources: sources,
                                                            journal: Self.pendingCatalogueURL, preservationIntake: intake,
                                                            captureHandoffPhotos: captureHandoff.isEmpty ? nil : captureHandoff,
                                                            migration: migration)
            catalogueRunLease = lease
            return true
        } catch {
            checkForPendingBatch()
            statusMessage = "Could not save the catalogue filing state: \(error.localizedDescription)"
            return false
        }
    }

    /// Save the pending note pass before a regeneration can install its unlinked working PDF.
    func keepRegeneratedNoteLinkWork(_ outputs: [URL]) throws {
        guard var run = catalogueRun else { return }
        guard catalogueRunLease != nil, run.files == nil, run.hasWorkingDirectory,
              outputs.allSatisfy(run.contains) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let pending = run.regeneratedOutputsAwaitingNoteLinks ?? []
        let updated = pending.union(outputs)
        guard updated != pending else { return }
        run.regeneratedOutputsAwaitingNoteLinks = updated
        try run.save(to: Self.pendingCatalogueURL)
        catalogueRun = run
    }

    private struct PreservationIntakeFailure: LocalizedError {
        let filename: String
        var errorDescription: String? { "Could not verify the full-resolution original for “\(filename)”. Check that the source is available, then try again." }
    }

    func rememberCatalogueFields(_ tags: GeneratedTags, segment: DocumentSegment,
                                 dateIsUserSet: Bool = false, subjectsAreUserSet: Bool = false,
                                 dating: DateRoute.Decision? = nil, itemFields: ItemFieldResult? = nil,
                                 entities: EntityResult? = nil) {
        guard catalogueRun != nil else { return }
        let type: ItemType? = segment.isBox ? .box : segment.isFolder ? .folder : nil
        let fields = ProcessorCatalogueRecord.documentFields(tags: tags, type: type, dateIsUserSet: dateIsUserSet,
                                                             subjectsAreUserSet: subjectsAreUserSet, dating: dating,
                                                             itemFields: itemFields, entities: entities)
        for source in segment.pdfURLs { catalogueDocumentFields[source] = fields }
    }

    /// W49.proc-identity-at-write — the catalogue identity a write to `outputURL` carries: a new one when it is this
    /// run's working PDF, nil otherwise. Each write of a working PDF is new content no one has read, so it gets a new
    /// identity; filing keeps the one the file carries (`catalogueDrafts`) and copies its bytes.
    func catalogueWriteIdentity(for outputURL: URL) -> CataloguePDFIdentity? {
        guard catalogueRun?.contains(outputURL) == true else { return nil }
        return CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
    }

    /// The identity each generated working PDF was written with, read off the main actor. A pre-OCRed run's working
    /// PDFs are copies of the user's own files, whose identity (if any) is not this run's to file: none is read.
    /// An identity two files share is not used for either.
    private func writtenCatalogueIdentities(run: ProcessorCatalogueRun, preOCRed: Bool) async -> [URL: CataloguePDFIdentity] {
        guard !preOCRed else { return [:] }
        let pdfs = Set(outputURLMap.values.filter { run.contains($0) })
        let found: [URL: CataloguePDFIdentity] = await PDFGenerator.runWorker(priority: .utility) {
            var found: [URL: CataloguePDFIdentity] = [:]
            for pdf in pdfs {
                if let identity = CGPDFDocument(pdf as CFURL).flatMap(CataloguePDFIdentity.identity(in:)) {
                    found[pdf] = identity
                }
            }
            return found
        }
        let shared = Dictionary(grouping: found.values.map(\.fileID), by: { $0 }).filter { $0.value.count > 1 }.keys
        return found.filter { !shared.contains($0.value.fileID) }
    }

    private struct CatalogueIdentityMismatch: LocalizedError {
        let filename: String
        var errorDescription: String? {
            "“\(filename)” does not carry the catalogue identity it was to be filed with. Resume the run to file it again."
        }
    }

    private struct DraftFile: Sendable {
        let pdf: URL
        let sources: [URL]
        let destination: URL
        let identity: CataloguePDFIdentity
        let document: ProcessorCatalogueRecord.Document
        let fileFields: ProcessorCatalogueRecord.FileFields
        let exports: [ProcessorCatalogueRun.Export]
        let preOCRed: Bool
        let mergeInputs: [CatalogueMergeInput]?
        let preservationIntake: [URL: ProcessorPreservationFiling.Intake]?
        let facingPages: [URL: (spread: FacingSpreadIntake, crop: PreservationCopy.FacingPage, id: UUID)]
        let pdfSpreadPlans: [URL: PDFSpreadSplitPlan]?
        let migration: MigrationIntake.Sidecar?
    }

    /// Reserve final destinations and prepare derivative copies after review, then freeze the whole plan
    /// before publishing any member. Working PDFs remain usable for a local filing retry.
    func finishCatalogueRun(organizing: Bool, preOCRed: Bool, exportingImages: Bool,
                            stampsUnread: Bool) async -> [URL: URL]? {
        guard var run = catalogueRun else { return [:] }
        do {
            if run.files == nil {
                statusMessage = "Preparing PDFs for filing…"
                if run.facingSpreads != nil {
                    try await PDFGenerator.runWorker(priority: .utility) { [run] in
                        try run.materializeFacingSpreads(repairing: false)
                    }
                }
                let written = await writtenCatalogueIdentities(run: run, preOCRed: preOCRed)
                try Task.checkCancellation()
                run.inputJournalDigests = try catalogueInputJournalDigests(for: run)
                let drafts = try catalogueDrafts(run: run, organizing: organizing, preOCRed: preOCRed,
                                                 exportingImages: exportingImages, stampsUnread: stampsUnread,
                                                 written: written)
                let workingRoot = run.workingRoot
                let outputRoot = run.outputRoot
                let migration = run.migration
                let captureCandidates: [URL: PreservationCopy.Fingerprint] = run.captureHandoffPhotos.map { snapshot in
                    let read = Set(jobs.lazy.filter { $0.status == .succeeded }.map(\.sourceURL))
                    let warnings = Set(placeholderOutputs)
                    return snapshot.filter { read.contains($0.key) && !warnings.contains($0.key.lastPathComponent) }
                } ?? [:]
                let prepared = try await PDFGenerator.runWorker(priority: .utility) {
                    for group in migration?.groups ?? [] { try group.record.verifyImages(in: group.folder) }
                    return try Self.prepareCatalogueFiles(drafts, workingRoot: workingRoot, outputRoot: outputRoot,
                                                          captureSources: Set(captureCandidates.keys))
                }
                run.files = prepared.files
                run.captureHandoffPhotos = captureCandidates.filter { prepared.completedCapture.contains($0.key) }
                if run.captureHandoffPhotos?.isEmpty == true { run.captureHandoffPhotos = nil }
                try run.save(to: Self.pendingCatalogueURL)
                catalogueRun = run
            }
            return try await completeCatalogueRun(run)
        } catch {
            checkForPendingBatch()
            statusMessage = "Catalogue filing needs attention. Working files are kept. \(error.localizedDescription)"
            isProcessing = false
            return nil
        }
    }

    func completeCatalogueRun(_ run: ProcessorCatalogueRun) async throws -> [URL: URL] {
        if let files = run.files, !files.isEmpty {
            statusMessage = files.count == 1 ? "Filing the PDF and its record…"
                : "Filing \(files.count) PDFs and their records…"
        }
        let unfiled = try await PDFGenerator.runWorker(priority: .utility) { try run.fileOutputs() }
        try Task.checkCancellation()
        if let captureHandoff = run.captureHandoffPhotos, !captureHandoff.isEmpty,
           captureSession?.recordCompletedHandoff(captureHandoff) != true {
            throw CaptureHandoffSaveFailure()
        }
        let archivedBatch = try retireCatalogueInputJournals(for: run)
        try FileManager.default.removeItem(at: Self.pendingCatalogueURL)
        activePendingRun = nil
        activePendingBatch = nil
        activePendingMixedPDF = nil
        pendingRunInfo = nil
        pendingRunBackend = nil
        pendingRunTags = false
        pendingRunDates = false
        pendingBatchInfo = nil
        pendingMixedPDFInfo = nil
        let files = run.files ?? []
        let moves = Dictionary(uniqueKeysWithValues: files.map { ($0.workingPDF, $0.destination) })
        completedOCRSourcesByPDF = [:]
        for file in files {
            completedOCRSourcesByPDF[file.destination] = file.sources
            for source in file.sources { outputURLMap[source] = file.destination }
        }
        catalogueFilingWarning = unfiled.isEmpty ? "" : " Optional exports were kept in \(run.workingRoot.path)."
        if let archivedBatch {
            catalogueFilingWarning += " Known batch results were filed. The interrupted submission record is saved at \(archivedBatch.path)."
        }
        if unfiled.isEmpty, run.hasWorkingDirectory { try? FileManager.default.removeItem(at: run.workingRoot) }
        completedFacingSpreads = run.facingSpreadsByOriginal
        catalogueRun = nil
        catalogueDocumentFields = [:]
        return moves
    }

    private struct CaptureHandoffSaveFailure: LocalizedError {
        var errorDescription: String? {
            "The PDFs were filed, but the completed photos could not be marked in the Backup Folder. Resume the run to retry."
        }
    }

    nonisolated static func catalogueWorkingRun(outputRoot: URL, sources: [URL]) -> ProcessorCatalogueRun? {
        guard let run = savedCatalogueRun(), run.outputRoot.path == outputRoot.standardizedFileURL.path else { return nil }
        let originals = Set(run.sources.map { $0.standardizedFileURL.path })
        return sources.allSatisfy { originals.contains($0.standardizedFileURL.path) } ? run : nil
    }

    nonisolated static func workingOutputOccupied(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// Older interrupted runs can still supply derived bytes. Keep their files where they were,
    /// and associate a new private working copy before tagging or replacing anything.
    func catalogueResumeOutput(_ previous: URL, for source: URL, in outputRoot: URL) -> URL {
        guard let run = catalogueRun, !run.contains(previous) else { return previous }
        let filename = previous.deletingPathExtension().lastPathComponent
        let working = uniqueOutputURL(baseName: filename, ext: "pdf", in: outputRoot, for: source)
        if !OutputFileSafety.isSameFile(previous, source), !OutputFileSafety.hasCatalogueIdentity(at: previous) {
            do {
                try run.copyPreOCRSource(previous, to: working)
                guard let copied = PDFDocument(url: working), copied.pageCount > 0 else {
                    try FileManager.default.removeItem(at: working)
                    return working
                }
            } catch {
                NSLog("[ArchiveProcessor] Saved working PDF copy could not be restored: %@", error.localizedDescription)
            }
        }
        return working
    }

    private func catalogueDrafts(run: ProcessorCatalogueRun, organizing: Bool, preOCRed: Bool,
                                 exportingImages: Bool, stampsUnread: Bool,
                                 written: [URL: CataloguePDFIdentity]) throws -> [DraftFile] {
        let allowedSources = Set(run.sources)
        let work = outputURLMap.filter { allowedSources.contains($0.key) && run.contains($0.value) }
        var sourcesByPDF: [URL: [URL]] = [:]
        for job in jobs {
            if let pdf = work[job.sourceURL] { sourcesByPDF[pdf, default: []].append(job.sourceURL) }
        }
        for pair in run.spreadPairs {
            guard let merged = work[pair[0]], merged == work[pair[1]],
                  let contributions = catalogueMergeInputs[merged],
                  let index = contributions.firstIndex(where: { $0.intake == pair[0] }),
                  index + 1 < contributions.count, contributions[index + 1].intake == pair[1],
                  pair.allSatisfy({ source in jobs.contains(where: { $0.sourceURL == source && $0.status == .succeeded }) })
            else { throw FacingSpreadFilingFailure() }
        }
        let facingPages = run.facingPages
        var seen = Set<URL>()
        let distinct = jobs.compactMap { work[$0.sourceURL] }.filter { seen.insert($0).inserted }
        var migrationBySource: [URL: StagedMigrationBatch.Group] = [:]
        for group in run.migration?.groups ?? [] {
            guard let first = group.files.first, let pdf = work[first],
                  sourcesByPDF[pdf] == group.files else { throw StagedMigrationBatch.Failure.incompleteOutput }
            migrationBySource[first] = group
        }
        let finalSegments = segments.isEmpty && run.sources.count == jobs.count
            ? currentSegments(files: jobs.map(\.sourceURL)) : segments
        let jobBySource = Dictionary(jobs.map { ($0.sourceURL, $0) }, uniquingKeysWith: { first, _ in first })
        let jobIndexBySource = Dictionary(jobs.indices.map { (jobs[$0].sourceURL, $0) }, uniquingKeysWith: { first, _ in first })
        var segmentBySource: [URL: Int] = [:]
        for (index, segment) in finalSegments.enumerated() {
            for source in segment.pdfURLs where !reOCRSourceURLs.contains(source) {
                segmentBySource[source] = index
            }
        }
        if savedPostOCRProgress.manualSegmentAndTag?.completed == true {
            for pair in run.spreadPairs {
                guard let first = segmentBySource[pair[0]], segmentBySource[pair[1]] == first else {
                    throw FacingSpreadFilingFailure()
                }
            }
        }
        var planned: [URL: [OutputFileSafety.ArtifactMove]] = [:]
        if organizing && !collectionSegments.isEmpty {
            try CollectionSegmenter().organizeOutput(
                collections: collectionsOutsideTrees, outputDirectory: run.outputRoot, outputURLMap: outputURLMapOutsideTrees,
                moveSiblingImages: exportingImages, exportedImageMap: exportedImageMap
            ) { pdf, artifacts in
                planned[pdf] = artifacts
            }
        }

        // The identity the file was written with (W49.proc-identity-at-write), else a new one its filing copy adds.
        let identities = Dictionary(uniqueKeysWithValues: distinct.map {
            ($0, written[$0] ?? CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID()))
        })
        var owners: [URL: (UUID, UUID)] = [:]
        for pdf in distinct {
            guard let source = sourcesByPDF[pdf]?.first, let fileID = identities[pdf]?.fileID else { continue }
            let key = segmentBySource[source].flatMap { finalSegments[$0].pdfURLs.first } ?? source
            if owners[key] == nil { owners[key] = (UUID(), fileID) }
        }
        var reserved = Set<String>()
        return try distinct.compactMap { pdf in
            guard let sources = sourcesByPDF[pdf], let first = sources.first, let identity = identities[pdf] else {
                return nil
            }
            let segmentIndex = segmentBySource[first]
            let segment = segmentIndex.map { finalSegments[$0] }
            let key = segment?.pdfURLs.first ?? first
            guard let (documentID, ownerID) = owners[key] else { return nil }
            let tags = appliedGeneratedTags[first] ?? GeneratedTags()
            let type: ItemType? = segment?.isBox == true ? .box : segment?.isFolder == true ? .folder : nil
            var fields = catalogueDocumentFields[first]
                ?? ProcessorCatalogueRecord.documentFields(tags: tags, type: type, dateIsUserSet: false,
                                                           subjectsAreUserSet: false, dating: nil, itemFields: nil, entities: nil)
            if taggingMode == .none, type == nil, let index = jobIndexBySource[key],
               let date = captureHistoricalDate(at: index) {
                fields.documentDate = .init(.init(date: date, uncertain: false), origin: "user")
            }
            if let segment {
                fields.itemType = type.map { .init($0.rawValue.lowercased(), origin: "user") }
                if segment.isBox || segment.isFolder {
                    fields.sentWith = nil
                }
            }
            let belongsToOwner = identity.fileID == ownerID
            let cover: ProcessorCatalogueRecord.DocumentReference? = belongsToOwner
                ? segmentIndex.flatMap { effectiveCoverIndex(of: $0, in: finalSegments) }
                    .flatMap { finalSegments[$0].pdfURLs.first }
                    .flatMap { owners[$0] }
                    .map { .init(documentID: $0.0, ownerFileID: $0.1) }
                : nil
            let segmentJobs = sources.compactMap { jobBySource[$0] }
            let manualQuality = (taggingMode == .human || taggingMode == .autoDate) && appliedGeneratedTags[first] != nil
            let quality = manualQuality ? DocumentTags.qualityTag(for: tags.quality) ?? "Q0"
                : catalogueQuality(of: sources, jobIndex: jobIndexBySource, preOCRed: preOCRed)
            let failed = segmentJobs.contains { $0.status == .failed }
            var fileFields = ProcessorCatalogueRecord.fileFields(tags: tags, quality: quality, unread: stampsUnread, failed: failed)
            if passSourceTags {
                let copiedTags = DocumentTags.parse(raw: jobBySource[first]?.appliedTags ?? [], labelNumber: nil)
                ProcessorCatalogueRecord.applySourceTags(copiedTags, document: &fields, file: &fileFields)
            }
            let document = ProcessorCatalogueRecord.Document(id: documentID, ownerFileID: ownerID,
                                                             fields: belongsToOwner ? fields : nil, enclosedWith: cover)
            let destination: URL
            var exports: [ProcessorCatalogueRun.Export]
            if let artifacts = planned[pdf], let target = artifacts.first(where: { $0.source == pdf })?.destination {
                destination = target
                exports = artifacts.filter { $0.source != pdf }.map { .init(prepared: $0.source, destination: $0.destination) }
                reserved.formUnion(artifacts.map { OutputFileSafety.pathKey($0.destination) })
            } else {
                let desired: URL
                if let group = migrationBySource[first] {
                    let folder = group.destination(in: run.outputRoot)
                    try ProcessorCatalogueFiling.prepareDirectory(folder, in: run.outputRoot)
                    let name = folder.lastPathComponent + ".pdf"
                    let companion = CatalogueRecord.companionFilename(forPDFFilename: name)
                    desired = folder.appendingPathComponent(companion.utf8.count <= Int(NAME_MAX) ? name : "Reading.pdf")
                } else {
                    desired = try catalogueOutputFolder(for: first, in: run.outputRoot)
                        .appendingPathComponent(pdf.lastPathComponent)
                }
                destination = OutputFileSafety.reserveUniqueDestination(preferred: desired, reservedPaths: &reserved,
                                                                        reserveCatalogueCompanion: true)
                let images = sources.compactMap { exportedImageMap[$0] }
                let base = destination.deletingPathExtension()
                var optional: [ProcessorCatalogueRun.Export] = []
                for (index, image) in images.enumerated() {
                    let stem = images.count == 1 ? base.lastPathComponent : "\(base.lastPathComponent)-\(index + 1)"
                    let desiredImage = base.deletingLastPathComponent()
                        .appendingPathComponent(stem).appendingPathExtension(image.pathExtension)
                    let target = OutputFileSafety.reserveUniqueDestination(preferred: desiredImage, reservedPaths: &reserved)
                    optional.append(.init(prepared: image, destination: target))
                }
                exports = optional
            }
            // W49.proc-table-csv-verify (S-084): the working PDF's table CSV is filed beside it, as an optional export.
            let csv = TableCSVExporter.csvURL(for: pdf)
            if (try? FileManager.default.attributesOfItem(atPath: csv.path))?[.type] as? FileAttributeType == .typeRegular {
                let target = OutputFileSafety.reserveUniqueDestination(
                    preferred: TableCSVExporter.csvURL(for: destination), reservedPaths: &reserved)
                exports.append(.init(prepared: csv, destination: target))
            }
            guard exports.allSatisfy({ run.contains($0.prepared) }) else { throw CocoaError(.fileWriteInvalidFileName) }
            return DraftFile(pdf: pdf, sources: sources, destination: destination, identity: identity,
                             document: document, fileFields: fileFields, exports: exports, preOCRed: preOCRed,
                             mergeInputs: catalogueMergeInputs[pdf],
                             preservationIntake: activeRunConfig?.keepPreservationCopies != false
                                || sources.contains(where: { facingPages[$0] != nil || run.pdfSpreadPlans?[$0] != nil })
                                ? run.preservationIntake : nil,
                             facingPages: facingPages,
                             pdfSpreadPlans: run.pdfSpreadPlans,
                             migration: migrationBySource[first]?.record)
        }
    }

    /// The rating a non-manual run gives a file, read from the run's own typed fields rather than from the
    /// Finder tag list: the first source, in page order, that has one. A page's phone rating (Live Capture,
    /// or a capture import's `Q` intent) wins over its generated tags, and `Q0` clears that page's rating,
    /// as `applyCaptureQualityTags` does for the Finder copy. A pre-OCRed run applies no phone rating there, so it
    /// carries none here either. No tagging keeps the phone's rating, as Live Capture does (owner, 2026-11-27,
    /// W49.proc-quality-no-tagging). Copy Source Tags still reads the source's own tags afterwards.
    func catalogueQuality(of sources: [URL], jobIndex: [URL: Int]? = nil, preOCRed: Bool = false) -> String? {
        let jobIndex = jobIndex ?? Dictionary(jobs.indices.map { (jobs[$0].sourceURL, $0) },
                                              uniquingKeysWith: { first, _ in first })
        for source in sources {
            if !preOCRed, let index = jobIndex[source], index < preGroupedQualities.count,
               let raw = preGroupedQualities[index]?.trimmingCharacters(in: .whitespaces),
               ["Q0", "Q1", "Q2", "Q3"].contains(raw) {
                if raw != "Q0" { return raw }
                continue
            }
            if let generated = appliedGeneratedTags[source].flatMap({ DocumentTags.qualityTag(for: $0.quality) }) {
                return generated
            }
        }
        return nil
    }

    private func catalogueOutputFolder(for source: URL, in root: URL) throws -> URL {
        let path = source.standardizedFileURL.path
        guard let relative = outputSubfolders[path],
              let components = ContainerTree.components(ofRelativePath: relative) else { return root }
        let target = components.reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
        do {
            try ProcessorCatalogueFiling.prepareDirectory(target, in: root)
            return target
        } catch let error as POSIXError where error.code == .ENOTDIR || error.code == .ELOOP {
            try ProcessorCatalogueFiling.prepareDirectory(root, in: root)
            if !outputsOutsideTheirTree.contains(path) { outputsOutsideTheirTree.append(path) }
            return root
        }
    }

    private struct FacingSpreadFilingFailure: LocalizedError {
        var errorDescription: String? { "Both facing pages must be readable and filed together. Resume to finish the pair." }
    }

    struct CatalogueMergeInput: Sendable {
        let intake: URL
        let derivative: URL
    }

    nonisolated private static func preservationPages(for draft: DraftFile,
                                                       pages: [ProcessorCatalogueRecord.SourcePage],
                                                       intake: [URL: ProcessorPreservationFiling.Intake])
        throws -> [ProcessorPreservationFiling.LogicalPage] {
        func pagesForSource(_ url: URL, range: ArraySlice<ProcessorCatalogueRecord.SourcePage>)
            throws -> [ProcessorPreservationFiling.LogicalPage] {
            if let facing = draft.facingPages[url] {
                guard range.count == 1, range.first?.id == facing.id,
                      let original = intake[facing.spread.original],
                      original.source.fingerprint == facing.spread.sourceFingerprint else {
                    throw PreservationCopy.Failure.unverified
                }
                return [.init(source: original, originalPageIndex: 0, facingPage: facing.crop)]
            }
            guard let original = intake[url] else { throw PreservationCopy.Failure.unverified }
            if let plan = draft.pdfSpreadPlans?[url] {
                let intakeHex = original.source.fingerprint.sha256.map { String(format: "%02x", $0) }.joined()
                guard original.source.format == .pdf, plan.isValid,
                      intakeHex == plan.sourcePDFSHA256, plan.pages.count == range.count else {
                    throw PreservationCopy.Failure.unverified
                }
                return plan.pages.map { mapping in
                    .init(source: original, originalPageIndex: mapping.sourcePageIndex, facingPage: mapping.facingPage)
                }
            }
            var physical = 0
            return range.enumerated().map { index, page in
                let originalIndex = original.source.format != .pdf ? 0 : draft.preOCRed ? physical : index
                physical += page.roles.count
                return .init(source: original, originalPageIndex: originalIndex)
            }
        }

        if let merge = draft.mergeInputs {
            var offset = 0
            let result = try merge.flatMap { contribution in
                guard let part = PDFDocument(url: contribution.derivative) else {
                    throw PDFError.sourceUnreadable(contribution.derivative)
                }
                let count = PDFPageRole.roles(of: part).filter { $0 != .text }.count
                guard count > 0, count <= pages.count - offset else { throw PreservationCopy.Failure.unverified }
                defer { offset += count }
                return try pagesForSource(contribution.intake, range: pages[offset..<(offset + count)])
            }
            guard offset == pages.count else { throw PreservationCopy.Failure.unverified }
            return result
        }
        guard draft.sources.count == 1, let source = draft.sources.first else { throw PreservationCopy.Failure.unverified }
        return try pagesForSource(source, range: pages[...])
    }

    nonisolated private static func prepareCatalogueFiles(_ drafts: [DraftFile], workingRoot: URL, outputRoot: URL,
                                                          captureSources: Set<URL>)
        throws -> (files: [ProcessorCatalogueRun.File], completedCapture: Set<URL>) {
        let rootInstance = UUID()
        var completedCapture = Set<URL>()
        let files = try drafts.map { draft in
            try Task.checkCancellation()
            guard let pdf = PDFDocument(url: draft.pdf), pdf.pageCount > 0 else { throw PDFError.sourceUnreadable(draft.pdf) }
            let captured = captureSources.intersection(draft.sources)
            // A resumed run may have lost its in-memory placeholder warning. Check the actual
            // working PDF, including merged pages, before withdrawing any originals it represents.
            if !captured.isEmpty, !(0..<pdf.pageCount).contains(where: {
                pdf.page(at: $0)?.string?.hasPrefix(PDFGenerator.imagePlaceholderPrefix) == true
            }) {
                completedCapture.formUnion(captured)
            }
            var sourcePages: [ProcessorCatalogueRecord.SourcePage] = []
            let suiteHeader = draft.preOCRed ? PDFHeaderParser.extract(draft.pdf) : nil
            let hasSuiteProvenance = suiteHeader?.textPages.contains { $0.header?.provenance != nil } == true
            if draft.preOCRed && !hasSuiteProvenance {
                sourcePages = (0..<pdf.pageCount).map { _ in .init(roles: ["page"]) }
            } else {
                let roles = PDFPageRole.roles(of: pdf)
                for index in roles.indices where roles[index] != .text {
                    var rolesForSource = [roles[index].rawValue]
                    if roles[index] == .image, roles.indices.contains(index + 1), roles[index + 1] == .text {
                        rolesForSource.append(PDFPageRole.text.rawValue)
                    }
                    sourcePages.append(.init(roles: rolesForSource))
                }
            }
            guard sourcePages.reduce(0, { $0 + $1.roles.count }) == pdf.pageCount else {
                throw PDFError.sourceUnreadable(draft.pdf)
            }
            if let migration = draft.migration {
                guard sourcePages.count == migration.pages.count, !(0..<pdf.pageCount).contains(where: {
                    pdf.page(at: $0)?.string?.hasPrefix(PDFGenerator.imagePlaceholderPrefix) == true
                }) else { throw StagedMigrationBatch.Failure.incompleteOutput }
            }
            if let merge = draft.mergeInputs, merge.contains(where: { draft.facingPages[$0.intake] != nil }) {
                var offset = 0
                for input in merge {
                    guard let part = PDFDocument(url: input.derivative) else { throw FacingSpreadFilingFailure() }
                    let count = PDFPageRole.roles(of: part).filter { $0 != .text }.count
                    guard count > 0, count <= sourcePages.count - offset else { throw FacingSpreadFilingFailure() }
                    if let facing = draft.facingPages[input.intake] {
                        guard count == 1, let scan = part.page(at: 0),
                              scan.string?.hasPrefix(PDFGenerator.imagePlaceholderPrefix) != true else {
                            throw FacingSpreadFilingFailure()
                        }
                        sourcePages[offset] = .init(id: facing.id, roles: sourcePages[offset].roles)
                    }
                    offset += count
                }
                guard offset == sourcePages.count else { throw FacingSpreadFilingFailure() }
            }
            let preservation = try draft.preservationIntake.map { intake in
                let inputs = try Self.preservationPages(for: draft, pages: sourcePages, intake: intake)
                return try ProcessorPreservationFiling(fileID: draft.identity.fileID, pages: sourcePages, inputs: inputs)
                    .named(for: draft.destination)
            }
            var data = try ProcessorCatalogueRecord(identity: draft.identity, sourcePages: sourcePages,
                                                      document: draft.document, fileFields: draft.fileFields,
                                                      preservationManifestSHA256: preservation?.manifest.digest()).encoded()
            if let migration = draft.migration {
                data = try migration.applying(to: CatalogueRecord(json: data)).originalJSON
            }
            let prepared = workingRoot.appendingPathComponent(draft.identity.fileID.uuidString + "-" + UUID().uuidString + ".prepared.pdf")
            // A working PDF written with its identity is filed as it is; any other gets a copy that adds one.
            let carried = try Data(contentsOf: draft.pdf)
            let bytes: Data
            switch CGDataProvider(data: carried as CFData).flatMap(CGPDFDocument.init).map(CataloguePDFIdentity.identity(in:)) {
            case .some(.some(let identity)):
                // Rewritten after its identity was read (the filing then stops, and a resume reads it again), or a
                // pre-OCRed copy of a file that already has one: never filed under an identity it does not carry.
                guard identity == draft.identity else {
                    throw CatalogueIdentityMismatch(filename: draft.pdf.lastPathComponent)
                }
                bytes = carried
            case .some(.none):
                bytes = try SearchableArchival.catalogueCopy(of: draft.pdf, identity: draft.identity)
            case .none:
                throw PDFError.sourceUnreadable(draft.pdf)
            }
            try bytes.write(to: prepared, options: .withoutOverwriting)
            try OutputFileSafety.copyExtendedAttributes(from: draft.pdf, to: prepared)
            try ProcessorCatalogueRun.flushFileAndParent(prepared)
            let filing = try ProcessorCatalogueFiling(operationID: draft.identity.fileID, root: outputRoot,
                                                      rootInstanceID: rootInstance, destination: draft.destination)
            return ProcessorCatalogueRun.File(workingPDF: draft.pdf, prepared: prepared, sources: draft.sources,
                                              destination: draft.destination, record: data, filing: filing, exports: draft.exports,
                                              preservation: preservation)
        }
        return (files, completedCapture)
    }
}
