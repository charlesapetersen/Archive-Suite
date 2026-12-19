#if DEBUG
import ArchiveCore
import Foundation
import ImageIO
import UniformTypeIdentifiers
import PDFKit
import ProcessorCore

extension TextLayerTestDriver {
    static func catalogueRecord(at url: URL?) -> CatalogueRecord? {
        guard let url, let pdf = PDFDocument(url: url),
              let identity = pdf.documentRef.flatMap(CataloguePDFIdentity.identity(in:)),
              let data = try? Data(contentsOf: url.appendingPathExtension("archivesuite.json")),
              let record = try? CatalogueRecord(json: data), record.fileID == identity.fileID,
              record.contentRevision == identity.contentRevision, pdf.pageCount == record.pages.count else { return nil }
        return record
    }

    static func catalogueRecoveryChecks(dir: URL, image: URL, multipagePDF: URL, mode: String?) async {
        guard let scratchState = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_STATE"],
              OCRProcessor.pendingCatalogueURL.deletingLastPathComponent().path == scratchState else {
            check("10 catalogue recovery uses an isolated journal", false)
            return
        }
        do {
            if mode == "mixed-resume" {
                try await mixedCatalogueResume(dir: dir, image: image, pdf: multipagePDF)
                return
            }
            try preservationFilingChecks(dir: dir, jpeg: image, pdf: multipagePDF)
            if mode == "preservation" { return }
            try await copiedSourceFacts(dir: dir, image: image)
            try await cachedCatalogueResume(dir: dir, image: image)
            try await mixedCatalogueResume(dir: dir, image: image, pdf: multipagePDF)
            try await frozenCatalogueResume(dir: dir, images: [image, multipagePDF], fixture: multipagePDF)
            try await damagedCatalogueDismiss(dir: dir, image: image)
            try await batchCatalogueFiling(dir: dir, image: image)
        } catch {
            check("10 catalogue recovery fixtures", false, "\(error)")
        }
    }

    /// Actual PageReader, PDF preparation, merge, source lookup and Improve OCR, on synthetic scratch images.
    static func facingSpreadChecks(in dir: URL, fixtures: URL) async {
        do {
            let fm = FileManager.default
            let names = ["synthetic-spread.png", "synthetic-ambiguous.png", "synthetic-single.png"]
            let sources = try names.map { name in
                let destination = dir.appendingPathComponent(name)
                try fm.copyItem(at: fixtures.appendingPathComponent(name), to: destination)
                return destination
            }
            let bytes = try Data(contentsOf: sources[0])
            let model = LLMModel.appleVisionModels[0]
            for order in FacingSpread.Order.allCases {
                let output = dir.appendingPathComponent(order.rawValue, isDirectory: true)
                try fm.createDirectory(at: output, withIntermediateDirectories: false)
                guard SettingsLayerStore.shared.updateCollection(in: output, { doc in
                    _ = doc.collection.set(.straightenReadingCopy, .bool(true), source: .setByUser(Date()))
                    _ = doc.collection.set(.searchableFor, .strings(order == .rightToLeft ? ["*/*"] : []),
                                           source: .setByUser(Date()))
                }) != nil else { throw CocoaError(.fileWriteUnknown) }
                let processor = OCRProcessor()
                processor.taggingMode = .none
                processor.rotationMode = .off
                processor.rotationReviewMode = .off
                var stopped = false
                if order == .rightToLeft {
                    OCRProcessor.deferredWritePassHook = { processor in
                        guard !stopped else { return }
                        stopped = true
                        processor.cancel()
                    }
                }
                let task = Task {
                    await processor.startProcessing(
                        files: sources, provider: .appleVision, model: model, thinkingLevel: nil, apiKey: "",
                        outputDirectory: output, batchMode: false, enableTagging: false,
                        reviewFreshDocumentSegmentation: false, segmentationContext: .init(), facingSpreadOrder: order)
                }
                processor.processingTask = task
                await task.value
                OCRProcessor.deferredWritePassHook = nil
                let active: OCRProcessor
                if order == .rightToLeft {
                    guard let saved = OCRProcessor.savedCatalogueRun(), let half = saved.spreadPairs.first?.last else {
                        check("spread stop preserves ordered pair", false, processor.statusMessage)
                        return
                    }
                    try fm.removeItem(at: half)
                    try (bytes + Data([0])).write(to: sources[0], options: .atomic)
                    let resumed = OCRProcessor()
                    await resumed.resumeRun(apiKey: "")
                    let visiblePDFs = try fm.contentsOfDirectory(atPath: output.path)
                        .filter { !$0.hasPrefix(".") && $0.hasSuffix(".pdf") }
                    check("spread resume refuses a changed physical source before filing",
                          !fm.fileExists(atPath: half.path) && OCRProcessor.savedCatalogueRun() != nil
                            && visiblePDFs.isEmpty && resumed.statusMessage.contains("could not be verified"),
                          resumed.statusMessage)
                    try bytes.write(to: sources[0], options: .atomic)
                    let obstruction = output.appendingPathComponent(PreservationCopy.directoryName)
                    try Data("reserved by the test".utf8).write(to: obstruction, options: .withoutOverwriting)
                    await resumed.resumeRun(apiKey: "")
                    let prematurelyFiled = try fm.contentsOfDirectory(atPath: output.path)
                        .contains { $0.hasPrefix("synthetic-spread") && $0.hasSuffix(".pdf") }
                    check("spread keeps the prepared pair when Preservation cannot issue a receipt",
                          !prematurelyFiled && OCRProcessor.savedCatalogueRun()?.files != nil, resumed.statusMessage)
                    try fm.removeItem(at: obstruction)
                    await resumed.resumeRun(apiKey: "")
                    // A second Resume must not produce another file.
                    await resumed.resumeRun(apiKey: "")
                    active = resumed
                } else {
                    active = processor
                }
                let outputs = Set(active.outputURLMap.values)
                guard outputs.count == 3, let filed = outputs.first(where: {
                    $0.lastPathComponent.hasPrefix("synthetic-spread")
                }), let document = PDFDocument(url: filed), let record = catalogueRecord(at: filed),
                     let pdfBytes = try? Data(contentsOf: filed),
                     let lookup = ReOCRImageInput.Lookup(root: output, relativePath: filed.lastPathComponent,
                                                         snapshot: pdfBytes) else {
                    check("spread mixed run files one pair and two whole photos", false, active.statusMessage)
                    return
                }
                check("spread has two distinct stable logical page IDs", Set(record.pages.compactMap(\.sourcePageID)).count == 2)
                let roles = PDFPageRole.roles(of: document)
                let imageIndices = roles.indices.filter { roles[$0] != .text }
                let paired = roles == [.image, .text, .image, .text]
                check("spread preserves its two PDF reading roles",
                      paired || (order == .rightToLeft && roles == [.searchable, .searchable]), "\(roles)")
                guard imageIndices.count == 2 else {
                    check("spread PDF has two image pages", false)
                    return
                }
                let sides: [PreservationCopy.FacingPage.Side] = order == .leftToRight ? [.left, .right] : [.right, .left]
                var originals: Set<URL> = []
                var searchableHalves: [URL] = []
                for (index, side) in zip(imageIndices, sides) {
                    let word = side == .left ? "LEFT LEAF" : "RIGHT LEAF"
                    guard case .success(let original) = try lookup.original(physicalPageIndex: index) else {
                        check("spread original link verifies for page \(index)", false)
                        continue
                    }
                    originals.insert(original.fileURL)
                    check("spread original bytes and physical index for \(side)",
                          original.selection.facingPage?.side == side && original.selection.originalPageIndex == 0
                            && PreservationCopy.Fingerprint(bytes: original.bytes) == PreservationCopy.Fingerprint(bytes: bytes))
                    let imageURL = dir.appendingPathComponent("improve-\(order.rawValue)-\(index).jpg")
                    let chosen = try ReOCRImageInput.write(pdfBytes, pageIndex: index, lookup: lookup, to: imageURL)
                    let reread = try await VisionClient(settings: .default).ocr(imageURL: imageURL).text?.uppercased() ?? ""
                    check("Improve OCR reads only \(side) from its verified photograph",
                          chosen == .preservation(name: sources[0].lastPathComponent) && reread.contains(word)
                            && !reread.contains(side == .left ? "RIGHT LEAF" : "LEFT LEAF"), reread)
                    let imagePage = document.page(at: index)
                    let layer = imagePage?.string?.uppercased() ?? ""
                    let text = paired ? document.page(at: index + 1)?.string?.uppercased() ?? "" : ""
                    check("filed \(side) OCR follows the image",
                          paired ? text.contains(word) : layer.contains(word), layer + text)
                    if order == .rightToLeft, let imagePage {
                        // A one-line fixture may be classified as unknown and legitimately keep its
                        // text page. Exercise the same output path with the crop's known printed kind.
                        let search = dir.appendingPathComponent("searchable-\(side).pdf")
                        let reading = OCRResult(text: reread, classification: nil, errorMessage: nil, errorCode: nil)
                        let format = try await PDFGenerator.runWorker {
                            try PDFGenerator().generateOutput(imageURL: imageURL, result: reading, model: model,
                                                              outputURL: search, originalFileName: sources[0].lastPathComponent,
                                                              pageKind: .printed,
                                                              textLayer: .init(searchableFor: ["jpeg/*"])).form
                        }
                        check("known printed \(side) uses searchable output", format == .searchable)
                        searchableHalves.append(search)
                        let matches = document.findString(word, withOptions: [.caseInsensitive])
                        let box = imagePage.bounds(for: .mediaBox)
                        check("searchable \(side) text has selectable bounds on its own image page",
                              matches.contains { selection in
                                  selection.pages.contains(imagePage)
                                    && box.contains(selection.bounds(for: imagePage))
                                    && !selection.bounds(for: imagePage).isEmpty
                              })
                    }
                    if let page = imagePage?.pageRef, let signature = ReOCRImageInput.signatureImage(of: page) {
                        let slope = await PDFGenerator.runWorker { ReadingCopy.lineAngle(of: signature) }
                        check("filed \(side) text is level after deskew", slope.map { abs($0) < 1.0 } == true,
                              "\(String(describing: slope)) degrees")
                        if let data = FacingSpread.png(signature),
                           let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
                            let url = URL(fileURLWithPath: keep).appendingPathComponent("spread-\(order.rawValue)-\(side).png")
                            try data.write(to: url)
                            check("ARTIFACT \(side) \(order.rawValue) \(url.path)", true)
                        }
                    } else {
                        check("filed \(side) image renders headlessly", false)
                    }
                }
                if searchableHalves.count == 2 {
                    let searchable = dir.appendingPathComponent("searchable-facing-pages.pdf")
                    try await PDFGenerator.runWorker { [inputs = searchableHalves] in
                        _ = try PDFGenerator().mergeDocumentPDFs(sourcePDFs: inputs, outputURL: searchable)
                    }
                    let merged = PDFDocument(url: searchable)
                    check("searchable merge keeps both facing-page roles and order",
                          merged.map(PDFPageRole.roles(of:)) == [.searchable, .searchable]
                            && merged?.page(at: 0)?.string?.contains("RIGHT LEAF") == true
                            && merged?.page(at: 1)?.string?.contains("LEFT LEAF") == true)
                }
                check("spread uses one preserved source and leaves intake intact", originals.count == 1
                      && (try? Data(contentsOf: sources[0])) == bytes)
                if let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
                    try fm.copyItem(at: filed, to: URL(fileURLWithPath: keep).appendingPathComponent(order.rawValue + ".pdf"))
                }
            }
            let disabled = dir.appendingPathComponent("off", isDirectory: true)
            try fm.createDirectory(at: disabled, withIntermediateDirectories: false)
            let processor = OCRProcessor()
            processor.taggingMode = .none
            processor.rotationMode = .off
            processor.rotationReviewMode = .off
            await processor.startProcessing(
                files: [sources[0]], provider: .appleVision, model: model, thinkingLevel: nil, apiKey: "",
                outputDirectory: disabled, batchMode: false, enableTagging: false,
                reviewFreshDocumentSegmentation: false, segmentationContext: .init())
            check("spread opt-in off keeps one reading page",
                  processor.outputURLMap[sources[0]].flatMap { catalogueRecord(at: $0) }
                    .map { Set($0.pages.compactMap(\.sourcePageID)).count } == 1, processor.statusMessage)
            try await facingSpreadManualReviewChecks(in: dir, sources: [sources[1], sources[0], sources[2]], model: model)
        } catch {
            check("spread headless mixed run and recovery", false, "\(error)")
        }
    }

    private static func facingSpreadManualReviewChecks(in dir: URL, sources: [URL], model: LLMModel) async throws {
        let unsplit = try Data(contentsOf: sources[1])
        func subjects(in document: CatalogueRecord.Document) -> [String] {
            if case .value(let subjects) = document.fields?.subjects?.current { return subjects }
            return []
        }
        func openReview(_ processor: OCRProcessor, run: @escaping @MainActor () async -> Void) async -> Task<Void, Never> {
            var finished = false
            let task = Task {
                await run()
                finished = true
            }
            processor.processingTask = task
            let deadline = ContinuousClock.now + .seconds(30)
            while processor.manualSegContinuation == nil, !finished, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            return task
        }
        for (index, scenario) in ["first side selected", "both sides selected", "resumed review"].enumerated() {
            let output = dir.appendingPathComponent("manual-spread-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            let fresh = OCRProcessor()
            fresh.taggingMode = .human
            fresh.segmentationApproach = .manual
            fresh.mergeDocuments = true
            fresh.rotationMode = .off
            fresh.rotationReviewMode = .off
            var processor = fresh
            var task = await openReview(fresh) {
                await fresh.startProcessing(
                    files: sources, provider: .appleVision, model: model, thinkingLevel: nil, apiKey: "", visionTextAPIKey: "",
                    outputDirectory: output, batchMode: false, enableTagging: true,
                    segmentationContext: .init(), facingSpreadOrder: .leftToRight, reviewSpread: { _ in .split })
            }
            guard processor.manualSegContinuation != nil, processor.manualSegImages.count == 4,
                  let pair = processor.catalogueRun?.spreadPairs.first else {
                check("S-127 \(scenario): manual review opened with the accepted split", false, processor.statusMessage)
                processor.cancel()
                await task.value
                return
            }

            if index == 2 {
                // Seed the completed review the unpatched run could have saved before filing began.
                let oldCards = zip([[0, 1], [2], [3]], [("1960", "Budget"), ("1958", "Trade"), ("1961", "Elections")])
                    .map { pages, metadata in
                        CompletedManualSegment(indices: pages,
                                               tags: SegmentTagData(year: metadata.0, subjectTags: [metadata.1]))
                    }
                let saved = fresh.persistManualSegmentAndTagProgress(completed: true, segments: oldCards)
                fresh.cancel()
                await task.value
                let resumed = OCRProcessor()
                task = await openReview(resumed) { await resumed.resumeRun(apiKey: "") }
                processor = resumed
                guard saved, resumed.manualSegContinuation != nil, resumed.manualSegCompleted.map(\.indices) == [[3]] else {
                    check("S-127 resume opens the incompatible cards and keeps the other approval", false, resumed.statusMessage)
                    resumed.cancel()
                    await task.value
                    return
                }
                check("S-127 resume opens the incompatible cards and keeps the other approval", true)
            }

            processor.manualSegFocus = index == 1 ? 2 : 1
            check("S-127 \(scenario): review highlights both halves before approval", processor.manualSegPendingRange == 0...2)
            var approved = processor.manualSegCompleted
            let reviewSubjects = ["Budget", "Elections", "Railways"]
            for (index, subject) in reviewSubjects.enumerated() where processor.manualSegRemainingDocCount > 0 {
                processor.manualSegEndAndTag()
                processor.manualSegDraftTags.year = String(1960 + index)
                processor.manualSegDraftTags.subjectTags = [subject]
                if let segment = processor.manualSegCommitPendingSegment() {
                    approved.append(segment)
                    if index == 0 {
                        let undone = processor.manualSegSetSegmentSaved(segment, saved: false)
                        let reopened = processor.manualSegReopenDraft(for: segment.indices)
                        let tags = processor.manualSegDraftTags
                        let redone = processor.manualSegSetSegmentSaved(segment, saved: true)
                        check("S-127 \(scenario): undo and redo restore the exact pair and its tags",
                              undone && reopened && redone && tags.year == "1960" && tags.subjectTags == [subject])
                    }
                }
            }
            if processor.manualSegCanFinish { processor.confirmManualSegTag() } else { processor.cancel() }
            await task.value

            let filed = Set(processor.outputURLMap.values)
            let records = filed.compactMap { catalogueRecord(at: $0) }
            let filedTags = records.flatMap(\.documents).compactMap { document -> String? in
                guard case .value(let date) = document.fields?.documentDate?.current else { return nil }
                return "\(date.date.wireValue) \(subjects(in: document).joined(separator: ", "))"
            }.sorted()
            approved.sort { $0.indices[0] < $1.indices[0] }
            let reviewedTags = approved.map { "\($0.tags.year) \($0.tags.subjectTags.joined(separator: ", "))" }
            check("S-127 \(scenario): every approved date and subject has a filed document",
                  approved.map(\.indices) == [[0, 1, 2], [3]] && filedTags == reviewedTags,
                  "reviewed \(approved.map(\.indices)) \(reviewedTags), filed \(filedTags)")
            guard let pdf = processor.outputURLMap[pair[0]], let record = catalogueRecord(at: pdf),
                  let lookup = ReOCRImageInput.Lookup(root: output, relativePath: pdf.lastPathComponent,
                                                      snapshot: try Data(contentsOf: pdf)) else {
                check("S-127 \(scenario): the pair was filed with a verified companion", false, processor.statusMessage)
                continue
            }
            check("S-127 \(scenario): the reading PDF follows the approved grouping",
                  filed.count == 2 && processor.outputURLMap[sources[0]] == pdf && processor.outputURLMap[pair[1]] == pdf
                    && Set(record.pages.compactMap(\.sourcePageID)).count == 3
                    && record.documents.flatMap { subjects(in: $0) } == ["Budget"],
                  "\(filed.count) filed PDFs, \(record.pages.count) physical pages in the facing-page PDF")

            let images = record.pages.filter { $0.role != "text" }
            guard images.count >= 2, case .success(let first) = try lookup.original(physicalPageIndex: images[images.count - 2].physicalIndex),
                  case .success(let second) = try lookup.original(physicalPageIndex: images[images.count - 1].physicalIndex) else {
                check("S-127 \(scenario): both sides resolve to the same untouched photograph", false)
                continue
            }
            check("S-127 \(scenario): both sides resolve to the same untouched photograph",
                  first.fileURL == second.fileURL && first.bytes == unsplit && second.bytes == unsplit
                    && first.selection.originalPageIndex == 0 && second.selection.originalPageIndex == 0
                    && first.selection.facingPage?.side == .left && second.selection.facingPage?.side == .right
                    && (try? Data(contentsOf: sources[1])) == unsplit)
        }
    }

    private static func preservationFilingChecks(dir: URL, jpeg: URL, pdf: URL) throws {
        let fm = FileManager.default
        let output = dir.appendingPathComponent("preservation filing", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        let source = CGImageSourceCreateWithURL(jpeg as CFURL, nil)
        guard let source, let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func imageFile(_ type: UTType, named name: String) throws -> URL {
            let url = dir.appendingPathComponent(name)
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return url
        }
        let heic = try imageFile(.heic, named: "same.heic")
        let tiff = try imageFile(.tiff, named: "same.tiff")
        let namesakeFolder = dir.appendingPathComponent("different intake", isDirectory: true)
        try fm.createDirectory(at: namesakeFolder, withIntermediateDirectories: false)
        let namesake = namesakeFolder.appendingPathComponent(jpeg.lastPathComponent)
        // A different byte stream with the same image data and intake name.
        try (Data(contentsOf: jpeg) + Data([0])).write(to: namesake)

        let ordered: [(URL, Int)] = [(namesake, 0), (heic, 0), (pdf, 0), (jpeg, 0), (tiff, 0), (pdf, 1)]
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let document = ProcessorCatalogueRecord.Document(id: UUID(), ownerFileID: identity.fileID,
                                                         fields: .init(), enclosedWith: nil)
        let pages = ordered.map { _ in ProcessorCatalogueRecord.SourcePage(roles: ["image", "text"]) }
        let inputs = try ordered.map { input, index in
            ProcessorPreservationFiling.LogicalPage(source: try .init(url: input), originalPageIndex: index)
        }
        let target = output.appendingPathComponent("Reading.pdf")
        let preservation = try ProcessorPreservationFiling(fileID: identity.fileID, pages: pages, inputs: inputs)
            .named(for: target)
        let orderedNames = ["Reading - page 1.jpg", "Reading - page 2.heic", "Reading - page 3.pdf",
                            "Reading - page 4.jpg", "Reading - page 5.tiff", "Reading - page 3.pdf"]
        let catalogue = try ProcessorCatalogueRecord(identity: identity, sourcePages: pages, document: document,
                                                       fileFields: .init(),
                                                       preservationManifestSHA256: preservation.manifest.digest()).encoded()
        let prepared = output.appendingPathComponent("working.derivative")
        try PDFGenerator().mergeDocumentPDFs(sourcePDFs: pages.map { _ in pdf }, outputURL: prepared,
                                             catalogueIdentity: identity)
        let instance = UUID()
        let filing = try ProcessorCatalogueFiling(operationID: identity.fileID, root: output,
                                                   rootInstanceID: instance, destination: target)
        let base = output.appendingPathComponent(PreservationCopy.directoryName)
        try fm.createSymbolicLink(at: base, withDestinationURL: namesakeFolder)
        let receiptURL = output.appendingPathComponent(".archivesuite-pair-\(identity.fileID.uuidString.lowercased()).receipt")
        do {
            _ = try filing.file(preparedPDF: prepared, record: catalogue, preservation: preservation)
            check("10 a linked Preservation directory withholds the filing receipt", false)
        } catch {
            check("10 a linked Preservation directory withholds the filing receipt",
                  !fm.fileExists(atPath: receiptURL.path) && fm.fileExists(atPath: namesake.path)
                    && (try? fm.contentsOfDirectory(atPath: namesakeFolder.path)) == [namesake.lastPathComponent])
        }
        try fm.removeItem(at: base)

        let heicBytes = try Data(contentsOf: heic)
        try Data(repeating: 0, count: heicBytes.count).write(to: heic)
        do {
            _ = try filing.file(preparedPDF: prepared, record: catalogue, preservation: preservation)
            check("10 altered intake after the first staged source withholds the receipt", false)
        } catch {
            check("10 altered intake after the first staged source withholds the receipt", !fm.fileExists(atPath: receiptURL.path))
        }
        try heicBytes.write(to: heic)
        let components = PreservationCopy.folderComponents(documentID: document.id, fileID: identity.fileID)
        let pending = base.appendingPathComponent(components[1])
            .appendingPathComponent(".archivesuite-preservation-" + components[2])
        let collision = pending.appendingPathComponent(orderedNames[1])
        let foreign = Data("occupied Preservation name".utf8)
        try foreign.write(to: collision, options: .withoutOverwriting)
        do {
            _ = try filing.file(preparedPDF: prepared, record: catalogue, preservation: preservation)
            check("10 an occupied PDF-based name withholds the filing receipt", false)
        } catch {
            check("10 an occupied PDF-based name withholds the filing receipt without overwrite",
                  !fm.fileExists(atPath: receiptURL.path) && !fm.fileExists(atPath: target.path)
                    && (try? Data(contentsOf: collision)) == foreign)
        }
        try fm.removeItem(at: collision)
        let held = namesakeFolder.appendingPathComponent("Held.jpg")
        try fm.moveItem(at: namesake, to: held)
        defer {
            if fm.fileExists(atPath: held.path) { try? fm.moveItem(at: held, to: namesake) }
        }

        let receipt = try filing.file(preparedPDF: prepared, record: catalogue, preservation: preservation)
        let reopened = try filing.file(preparedPDF: prepared, record: catalogue, preservation: preservation)
        try fm.moveItem(at: held, to: namesake)
        let reader = try CatalogueReader(grantedRoot: output, rootInstanceID: instance, mode: .adopted,
                                         identifyPDF: CataloguePDFIdentity.identify)
        let occurrence = CatalogueAssociation.Occurrence(rootInstanceID: instance, relativePath: receipt.pdfRelativePath)
        var exact = true
        for (index, input) in ordered.enumerated() {
            let first = try PreservationCopy.open(in: reader, at: occurrence, physicalPageIndex: index * 2)
            let second = try PreservationCopy.open(in: reader, at: occurrence, physicalPageIndex: index * 2 + 1)
            let sourceBytes = try Data(contentsOf: input.0)
            exact = exact && first.bytes == sourceBytes && second.bytes == sourceBytes
                && first.selection.originalPageIndex == input.1
                && first.selection.source.name == input.0.lastPathComponent
                && first.fileURL.lastPathComponent == orderedNames[index]
                && second.fileURL == first.fileURL
        }
        check("10 retry preserves exact JPEG, HEIC, TIFF and whole PDF bytes and correct page order",
              exact && reopened == receipt && preservation.sources.count == 5 && fm.fileExists(atPath: receiptURL.path))
        if let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
            let copy = URL(fileURLWithPath: keep).appendingPathComponent("preservation-reading.pdf")
            try fm.copyItem(at: target, to: copy)
        }
        let renamed = output.appendingPathComponent("Renamed derivative.pdf")
        try fm.moveItem(at: target, to: renamed)
        try fm.moveItem(at: target.appendingPathExtension("archivesuite.json"),
                        to: renamed.appendingPathExtension("archivesuite.json"))
        let renamedOccurrence = CatalogueAssociation.Occurrence(rootInstanceID: instance,
                                                                 relativePath: renamed.lastPathComponent)
        let original = try PreservationCopy.open(in: reader, at: renamedOccurrence, physicalPageIndex: 0,
                                                  expected: identity)
        let originalBytes = try Data(contentsOf: namesake)
        check("10 renaming the PDF and companion preserves lookup by identity and the original filename",
              original.bytes == originalBytes && original.fileURL.lastPathComponent == orderedNames[0])
    }

    private static func copiedSourceFacts(dir: URL, image: URL) async throws {
        let source = dir.appendingPathComponent("copy-source.jpg")
        let output = dir.appendingPathComponent("copied source tags", isDirectory: true)
        try FileManager.default.copyItem(at: image, to: source)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        _ = try MacOSTagger.applyTags(["1978", "Q2", "Scratch Subject", "Read"], to: source, stampUnread: false)
        let processor = OCRProcessor()
        processor.taggingMode = .copySource
        processor.passSourceTags = true
        processor.rotationMode = .off
        await processor.startProcessing(files: [source], provider: .appleVision, model: LLMModel.appleVisionModels[0],
                                        thinkingLevel: nil, apiKey: "", outputDirectory: output,
                                        batchMode: false, enableTagging: true,
                                        segmentationContext: .init())
        let record = catalogueRecord(at: processor.outputURLMap[source])
        if case .value(let date)? = record?.documents.first?.fields?.documentDate?.current,
           case .value(let subjects)? = record?.documents.first?.fields?.subjects?.current,
           case .value(let quality)? = record?.fileFields.quality?.current,
           case .value(let read)? = record?.fileFields.readState?.current {
            check("10 Copy Source Tags imports established fields into the companion with export off",
                  date.date == ArchiveDate(year: 1978) && subjects == ["Scratch Subject"]
                    && quality == 2 && read == "read", processor.statusMessage)
        } else {
            check("10 Copy Source Tags imports established fields into the companion with export off", false,
                  processor.statusMessage)
        }
    }

    private static func cachedCatalogueResume(dir: URL, image: URL) async throws {
        let output = dir.appendingPathComponent("cached resume", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let builder = OCRProcessor()
        builder.taggingMode = .none
        builder.rotationMode = .off
        guard await builder.beginCatalogueRun(outputRoot: output, sources: [image]), let catalogue = builder.catalogueRun else {
            throw CocoaError(.fileWriteUnknown)
        }
        let cachedText = "The resumed PDF keeps this exact cached OCR reading."
        let cached = OCRResult(text: cachedText, classification: .documentStart, errorMessage: nil, errorCode: nil)
        let missing = catalogue.workingRoot.appendingPathComponent("memo.pdf")
        var config = SessionProcessingConfig.fromProcessFilesRunStart()
        config.visionTextLLM = nil
        var run = OCRProcessor.PendingRun(
            provider: .appleVision, model: LLMModel.appleVisionModels[0], thinkingLevel: nil,
            fileURLs: [image], outputDirectory: output, enableTagging: false,
            enableCollectionSegmentation: false, confirmCollectionIDs: false, reviewDocumentSegmentation: false,
            preOCRedInput: false, previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil,
            startedAt: Date(), gatewayConfig: nil, completedResults: ["0": cached], runFingerprint: nil,
            exportOriginals: false, localAgent: nil,
            runtimeConfig: builder.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: config))
        run.completedOutputPaths = ["0": missing.path]
        run.runFingerprint = OCRProcessor.pendingRunFingerprintV2(run)
        guard OCRProcessor.pendingRunIsSelfConsistent(run), OCRProcessor._testWritePendingRun(run, to: OCRProcessor.pendingRunURL) else {
            throw CocoaError(.fileWriteUnknown)
        }
        builder.catalogueRunLease = nil

        let resumed = OCRProcessor()
        await resumed.resumeRun(apiKey: "")
        let filed = resumed.outputURLMap[image]
        check("10 standard resume rebuilds missing working PDF from the cached OCR and files a pair",
              catalogueRecord(at: filed) != nil
                && filed.flatMap { PDFDocument(url: $0)?.string?.contains(cachedText) } == true
                && !OCRProcessor.workingOutputOccupied(OCRProcessor.pendingRunURL) && OCRProcessor.savedCatalogueRun() == nil,
              resumed.statusMessage)
    }

    private static func mixedCatalogueResume(dir: URL, image: URL, pdf: URL) async throws {
        let output = dir.appendingPathComponent("mixed resume", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let files = [image, pdf]
        let originalPDF = try Data(contentsOf: pdf)
        let builder = OCRProcessor()
        builder.taggingMode = .none
        builder.rotationMode = .off
        builder.activeChatGPTWindowRoute = .codexCLI
        let model = LLMModel.appleVisionModels[0]
        var config = SessionProcessingConfig.fromProcessFilesRunStart()
        config.visionTextLLM = nil
        config.rotationMode = .off
        config.taggingMode = .none
        config.datingEnabled = false
        config.keepPreservationCopies = true
        let savedPrompt = "Expected document language(s): French.\nKeep marginal marks."
        let context = SegmentationContext(customPrompt: savedPrompt)
        guard await builder.beginCatalogueRun(outputRoot: output, sources: files, keepPreservationCopies: true),
              let catalogue = builder.catalogueRun,
              builder.beginMixedPDFJournal(originalFiles: files, pdfIndices: [1], outputDirectory: output,
                                           provider: .appleVision, model: model, thinkingLevel: nil, batchMode: false,
                                           enableTagging: false, enableCollectionSegmentation: false,
                                           confirmCollectionIDs: false, reviewDocumentSegmentation: false, segmentationContext: context,
                                           gatewayConfig: nil, localAgent: nil, runConfig: config, reviewWholeRun: false) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let partial = catalogue.workingRoot.appendingPathComponent("jpeg.pdf")
        let corrupt = Data("incomplete privately staged derivative".utf8)
        try corrupt.write(to: partial, options: .withoutOverwriting)
        guard builder.persistMixedPDFMutation({ pending in
            pending.reservedOutputPaths["1"] = partial.path
            for page in 0..<2 {
                pending.pageResults[OCRProcessor.mixedPDFPageKey(index: 1, page: page)] =
                    OCRResult(text: "Saved PDF reading number \(page + 1).", classification: nil,
                              errorMessage: nil, errorCode: nil)
            }
        }) else { throw CocoaError(.fileWriteUnknown) }
        builder.catalogueRunLease = nil
        let journal = OCRProcessor.loadPendingMixedPDF()
        check("10 the mixed PDF journal keeps the selected ChatGPT connection",
              journal?.runtimeConfig.chatGPTWindowRoute == .codexCLI
                && journal.map(OCRProcessor.pendingMixedPDFIsSelfConsistent) == true)

        var collection = CollectionSettingsDocument(name: "Mixed resume", createdAt: Date())
        collection.collection.set(.languages, .strings(["de"]), source: .setByUser(Date()))
        try CollectionSettingsFile.write(collection, in: output)

        let resumed = OCRProcessor()
        resumed.rotationReviewMode = .off
        resumed.checkForPendingBatch()
        check("10 mixed PDF interruption exposes Resume before the image journal exists",
              resumed.pendingMixedPDFInfo != nil && resumed.canResumePendingMixedPDF,
              resumed.statusMessage)
        await resumed.resumeMixedPDF(apiKey: "", keyProvider: .appleVision)
        check("10 S-367 mixed PDF resume keeps the exact saved prompt",
              resumed.activeRunConfig?.customOCRPrompt == savedPrompt,
              resumed.activeRunConfig?.customOCRPrompt ?? "No retry config")
        let rebuilt = resumed.outputURLMap[pdf]
        var exactMixed = false
        if let rebuilt {
            let instance = UUID()
            let reader = try CatalogueReader(grantedRoot: output, rootInstanceID: instance, mode: .adopted,
                                             identifyPDF: CataloguePDFIdentity.identify)
            let occurrence = CatalogueAssociation.Occurrence(rootInstanceID: instance, relativePath: rebuilt.lastPathComponent)
            let first = try PreservationCopy.open(in: reader, at: occurrence, physicalPageIndex: 0)
            let last = try PreservationCopy.open(in: reader, at: occurrence, physicalPageIndex: 3)
            exactMixed = first.bytes == originalPDF && last.bytes == originalPDF
                && first.selection.originalPageIndex == 0 && last.selection.originalPageIndex == 1
                && first.fileURL == last.fileURL
                && first.fileURL.lastPathComponent == rebuilt.deletingPathExtension()
                    .appendingPathExtension(pdf.pathExtension).lastPathComponent
        }
        check("10 actual mixed Process Files resume ties both PDF pages to one exact original", exactMixed)
        let pdfText = rebuilt.flatMap { PDFDocument(url: $0)?.string }
        check("10 mixed resume files both source types and reuses the saved PDF page readings",
              catalogueRecord(at: resumed.outputURLMap[image]) != nil
                && catalogueRecord(at: rebuilt)?.pages.count == 4
                && pdfText?.contains("Saved PDF reading number 1.") == true
                && pdfText?.contains("Saved PDF reading number 2.") == true
                && originalPDF == (try? Data(contentsOf: pdf))
                && OCRProcessor.loadPendingMixedPDF() == nil && !OCRProcessor.workingOutputOccupied(OCRProcessor.pendingRunURL)
                && OCRProcessor.savedCatalogueRun() == nil, resumed.statusMessage)
    }

    private static func frozenCatalogueResume(dir: URL, images: [URL], fixture: URL) async throws {
        let fm = FileManager.default
        let output = dir.appendingPathComponent("frozen resume", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        let builder = OCRProcessor()
        guard await builder.beginCatalogueRun(outputRoot: output, sources: images), var plan = builder.catalogueRun else {
            throw CocoaError(.fileWriteUnknown)
        }

        let workingRoot = plan.workingRoot
        let rootInstance = UUID()
        let sources = images
        let frozen = try await PDFGenerator.runWorker(priority: .utility) {
            try sources.enumerated().map { index, source in
                let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
                let prepared = workingRoot.appendingPathComponent(identity.fileID.uuidString + ".pdf")
                let bytes = try SearchableArchival.catalogueCopy(of: fixture, identity: identity)
                try bytes.write(to: prepared, options: .withoutOverwriting)
                try ProcessorCatalogueRun.flushFileAndParent(prepared)
                let document = ProcessorCatalogueRecord.Document(id: UUID(), ownerFileID: identity.fileID,
                                                                 fields: .init(), enclosedWith: nil)
                let record = ProcessorCatalogueRecord(identity: identity, sourcePages: [.init(roles: ["image", "text"])],
                                                      document: document, fileFields: .init())
                let target = output.appendingPathComponent("\(index + 1).pdf")
                let filing = try ProcessorCatalogueFiling(operationID: identity.fileID, root: output,
                                                          rootInstanceID: rootInstance, destination: target)
                return ProcessorCatalogueRun.File(workingPDF: prepared, prepared: prepared, sources: [source],
                                                  destination: target, record: try record.encoded(), filing: filing, exports: [])
            }
        }
        let model = LLMModel.geminiModels[0]
        let batchID = "batches/known-partial"
        let savedResult = OCRResult(text: "Previously collected scratch OCR", classification: .documentStart,
                                    errorMessage: nil, errorCode: nil)
        let batch = OCRProcessor.PendingBatch(
            batchId: batchID, provider: .gemini, model: model, thinkingLevel: nil, fileURLs: images,
            outputDirectory: output, enableTagging: false, sendPreviousImage: false, submittedAt: Date(),
            taggingMode: TaggingMode.none,
            runFingerprint: OCRProcessor.runFingerprint(files: images, outputDirectory: output, taggingMode: TaggingMode.none,
                                                        enableTagging: false, batchMode: true, preserveInputOrder: true),
            lifecycleVersion: OCRProcessor.PendingBatch.currentLifecycleVersion,
            submittedChunkIds: [batchID], consumedChunkIds: [batchID], submissionComplete: false,
            completedResults: ["0": savedResult, "1": savedResult],
            completedOutputPaths: ["0": frozen[0].prepared.path, "1": frozen[1].prepared.path])
        guard let saved = OCRProcessor.savePendingBatch(batch), OCRProcessor.pendingBatchIsSelfConsistent(saved) else {
            check("10 the partial batch fixture is valid for recovery", false)
            return
        }
        let journalBytes = try Data(contentsOf: OCRProcessor.pendingBatchURL)
        let partialArchive = OCRProcessor.pendingBatchURL.deletingLastPathComponent()
            .appendingPathComponent(plan.workingRoot.lastPathComponent + "-partial-batch.json")
        plan.inputJournalDigests = try builder.catalogueInputJournalDigests(for: plan)
        plan.files = frozen
        try plan.save(to: OCRProcessor.pendingCatalogueURL)
        let reopened = OCRProcessor()
        reopened.dismissPendingRun()
        check("10 a stale Dismiss cannot remove a frozen run while its lease is held",
              OCRProcessor.savedCatalogueRun()?.files?.count == 2)
        builder.catalogueRunLease = nil

        let obstruction = frozen[1].destination.appendingPathExtension("archivesuite.json")
        let foreign = Data("unrelated existing companion".utf8)
        try foreign.write(to: obstruction, options: .withoutOverwriting)
        await reopened.resumeRun(apiKey: "")
        let first = frozen[0].destination
        let before = try? Data(contentsOf: first)
        check("10 an obstructed companion keeps the frozen plan and all working inputs",
              catalogueRecord(at: first) != nil && (try? Data(contentsOf: obstruction)) == foreign
                && OCRProcessor.savedCatalogueRun()?.files?.count == 2
                && (try? Data(contentsOf: OCRProcessor.pendingBatchURL)) == journalBytes
                && frozen.allSatisfy { fm.fileExists(atPath: $0.prepared.path) }, reopened.statusMessage)
        try fm.moveItem(at: obstruction, to: dir.appendingPathComponent("preserved unrelated companion.json"))
        await reopened.resumeRun(apiKey: "")
        await reopened.resumeRun(apiKey: "")
        check("10 local Resume finishes the original plan without renumbering existing pairs",
              frozen.allSatisfy { file in
                  catalogueRecord(at: file.destination) != nil
                      && (try? Data(contentsOf: file.destination.appendingPathExtension("archivesuite.json"))) == file.record
              } && before == (try? Data(contentsOf: first)) && OCRProcessor.savedCatalogueRun() == nil,
              reopened.statusMessage)
        check("10 known results file and the unresolved batch record is archived byte for byte",
              (try? Data(contentsOf: partialArchive)) == journalBytes
                && !OCRProcessor.workingOutputOccupied(OCRProcessor.pendingBatchURL),
              reopened.statusMessage)
    }

    private static func damagedCatalogueDismiss(dir: URL, image: URL) async throws {
        let fm = FileManager.default
        let output = dir.appendingPathComponent("damaged recovery", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        let builder = OCRProcessor()
        guard await builder.beginCatalogueRun(outputRoot: output, sources: [image]), let run = builder.catalogueRun else {
            throw CocoaError(.fileWriteUnknown)
        }
        builder.catalogueRunLease = nil
        let invalidJournal = Data("malformed ordinary OCR journal".utf8)
        try invalidJournal.write(to: OCRProcessor.pendingRunURL, options: .withoutOverwriting)
        let planBefore = try Data(contentsOf: OCRProcessor.pendingCatalogueURL)
        let resumed = OCRProcessor()
        resumed.checkForPendingBatch()
        check("10 malformed scratch journal is visible with a Dismiss action",
              resumed.pendingRunInfo?.contains("Dismiss") == true && resumed.pendingRunBackend == nil)
        resumed.dismissPendingRun()
        let state = OCRProcessor.pendingCatalogueURL.deletingLastPathComponent()
        let archived = try fm.contentsOfDirectory(at: state, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("catalogue-recovery-") }
        check("10 Dismiss preserves a damaged journal and its companion plan together",
              !OCRProcessor.workingOutputOccupied(OCRProcessor.pendingRunURL)
                && OCRProcessor.savedCatalogueRun() == nil && run.hasWorkingDirectory
                && archived.contains { root in
                    (try? Data(contentsOf: root.appendingPathComponent(OCRProcessor.pendingRunURL.lastPathComponent))) == invalidJournal
                        && (try? Data(contentsOf: root.appendingPathComponent(OCRProcessor.pendingCatalogueURL.lastPathComponent))) == planBefore
                }, resumed.statusMessage)
    }

    private actor BatchRequests {
        var methods: [String] = []
        func record(_ method: String) { methods.append(method) }
    }

    private static func batchCatalogueFiling(dir: URL, image: URL) async throws {
        let output = dir.appendingPathComponent("batch filing", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let requests = BatchRequests()
        NetworkSession.testTransport = { request in
            guard let url = request.url, let method = request.httpMethod else { throw URLError(.badURL) }
            await requests.record(method)
            let body: String
            if method == "POST", url.path.hasSuffix(":batchGenerateContent") {
                body = #"{"name":"batches/catalogue-test"}"#
            } else if method == "GET", url.path.hasSuffix("/batches/catalogue-test") {
                body = #"{"metadata":{"state":"JOB_STATE_SUCCEEDED"},"response":{"inlinedResponses":{"inlinedResponses":[{"metadata":{"key":"file-0"},"response":{"candidates":[{"content":{"parts":[{"text":"[document_start]\nThe saved batch reading."}]}}]}}]}}}"#
            } else {
                throw URLError(.unsupportedURL)
            }
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                headerFields: ["Content-Type": "application/json"]) else {
                throw URLError(.badServerResponse)
            }
            return (Data(body.utf8), response)
        }
        defer { NetworkSession.testTransport = nil }
        guard NetworkSession.testTransportIsActive else {
            check("10 batch fixture uses the offline transport", false)
            return
        }
        let processor = OCRProcessor()
        processor.rotationMode = .off
        processor.taggingMode = .none
        let followReview = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                if processor.awaitingRetryDecision { processor.continueWithoutRetry() }
            }
        }
        defer { followReview.cancel() }
        await processor.startProcessing(files: [image], provider: .gemini, model: LLMModel.geminiModels[0],
                                        thinkingLevel: nil, apiKey: "offline-catalogue-fixture", outputDirectory: output,
                                        batchMode: true, enableTagging: false,
                                        segmentationContext: .init())
        let calls = await requests.methods
        let filed = processor.outputURLMap[image]
        check("10 fresh batch completion files its PDF companion before retiring its journal",
              calls == ["POST", "GET"] && catalogueRecord(at: filed) != nil
                && filed.flatMap { PDFDocument(url: $0)?.string?.contains("The saved batch reading.") } == true
                && !OCRProcessor.workingOutputOccupied(OCRProcessor.pendingBatchURL) && OCRProcessor.savedCatalogueRun() == nil,
              "\(calls) \(processor.statusMessage)")
    }
}
#endif
