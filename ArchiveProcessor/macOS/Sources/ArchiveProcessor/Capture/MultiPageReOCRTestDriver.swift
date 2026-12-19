#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import ArchiveCore
import Combine
import Foundation
import CoreGraphics
import CoreText
import PDFKit

/// Headless, key-free ($0) functional test of the "re-OCR multi-page PDF" mode, gated by
/// `MULTIPAGE_REOCR_TEST=1`. Builds synthetic multi-page PDFs in a temporary directory and injects a
/// fake per-page OCR result (no network), then asserts that the rebuilt output PDF alternates
/// image / OCR-text pages in page order, that the text lands on the right pages, and — the file-safety
/// invariant — that the input PDF is never overwritten even when the output directory coincides with it.
/// Also simulates a mixed-run interruption and fresh-instance recovery of a paid page and output identity.
/// It never opens or modifies the archive corpus or any Finder metadata.
@MainActor
enum MultiPageReOCRTestDriver {
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["MULTIPAGE_REOCR_TEST"] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    /// Hands out sequential page indices so the injected OCR returns deterministic per-page text
    /// (pages are OCR'd strictly in order within one document).
    private actor PageIndexer {
        private var i = 0
        func next() -> Int { defer { i += 1 }; return i }
        func count() -> Int { i }
    }

    static func run() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "APMultiPageReOCR-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        var results: [String] = []
        func check(_ name: String, _ condition: Bool) {
            results.append("\(condition ? "PASS" : "FAIL"): \(name)")
        }

        // A multi-page source PDF with a visible label per page (so each rendered page image is real).
        func writeMultiPagePDF(_ url: URL, pages: Int) -> Bool {
            var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 400)
            guard let consumer = CGDataConsumer(url: url as CFURL),
                  let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return false }
            for p in 0..<pages {
                ctx.beginPDFPage(nil)
                ctx.setFillColor(CGColor(red: 0.92, green: 0.92, blue: 0.92, alpha: 1))
                ctx.fill(CGRect(x: 10, y: 10, width: 280, height: 380))
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
                let attr = NSAttributedString(string: "SOURCE PAGE \(p + 1)", attributes: [.font: font])
                let line = CTLineCreateWithAttributedString(attr)
                ctx.textPosition = CGPoint(x: 40, y: 200)
                CTLineDraw(line, ctx)
                ctx.endPDFPage()
            }
            ctx.closePDF()
            return fm.fileExists(atPath: url.path)
        }
        func isDecodableImage(_ url: URL) -> Bool {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
            return CGImageSourceGetCount(src) > 0
        }
        func makeInjectedOCR() -> @Sendable (URL) async -> OCRResult {
            let indexer = PageIndexer()
            return { _ in
                let idx = await indexer.next()
                return OCRResult(text: "OCRPAGE\(idx)", classification: nil, errorMessage: nil, errorCode: nil)
            }
        }
        // Deterministic PDF output for the assembly path (no image re-encode size games in a synthetic test).
        // Pass it explicitly so the functional path exercises W16.cfg2's immutable run dependency instead
        // of mutating the process globals that this migration is retiring.
        var runConfig = SessionProcessingConfig.fromProcessFilesRunStart()
        runConfig.standardImageMB = 0.5
        runConfig.ocrWorkerCount = 2
        runConfig.pdfImageMB = 0
        runConfig.textColumns = 1

        // ── 1. renderAllPages: count + per-page decodability, and nil on a non-PDF. ─────────────────
        let renderDir = root.appendingPathComponent("render", isDirectory: true)
        try? fm.createDirectory(at: renderDir, withIntermediateDirectories: true)
        let threePage = renderDir.appendingPathComponent("three.pdf")
        _ = writeMultiPagePDF(threePage, pages: 3)
        let rendered = PDFToImageConverter.renderAllPages(of: threePage)
        check("renderAllPages returns one image per page", rendered?.count == 3)
        check("renderAllPages images are all decodable", (rendered ?? []).allSatisfy(isDecodableImage))
        let bogus = renderDir.appendingPathComponent("not-a.pdf")
        try? Data("not a pdf".utf8).write(to: bogus)
        check("renderAllPages returns nil for a non-PDF", PDFToImageConverter.renderAllPages(of: bogus) == nil)
        for u in rendered ?? [] { try? fm.removeItem(at: u) }

        // ── 1b. Per-file route detection: only multi-page PDFs take re-OCR. ───────────────────────
        let singlePage = renderDir.appendingPathComponent("one.pdf")
        _ = writeMultiPagePDF(singlePage, pages: 1)
        let imageInput = PDFToImageConverter.imageURL(for: singlePage)   // a real .jpg temp
        check("isMultiPagePDF: true for a 3-page PDF", PDFToImageConverter.isMultiPagePDF(threePage))
        check("isMultiPagePDF: false for a 1-page PDF", !PDFToImageConverter.isMultiPagePDF(singlePage))
        check("isMultiPagePDF: false for an image file", !PDFToImageConverter.isMultiPagePDF(imageInput))
        check("isMultiPagePDF: false for an unreadable .pdf", !PDFToImageConverter.isMultiPagePDF(bogus))
        func reOCRIndices(_ files: [URL], preOCRed: Bool) -> [Int] {
            preOCRed ? [] : files.indices.filter { PDFToImageConverter.isMultiPagePDF(files[$0]) }
        }
        check("auto-route: multi-page PDF → re-OCR", reOCRIndices([threePage], preOCRed: false) == [0])
        check("auto-route: single-page PDF → standard", reOCRIndices([singlePage], preOCRed: false).isEmpty)
        check("auto-route: image → standard", reOCRIndices([imageInput], preOCRed: false).isEmpty)
        check("auto-route: preOCRedInput wins over a multi-page PDF", reOCRIndices([threePage], preOCRed: true).isEmpty)
        check("auto-route: mixed drop selects only its PDF, retaining original index",
              reOCRIndices([imageInput, threePage], preOCRed: false) == [1])
        try? fm.removeItem(at: imageInput)

        // ── 2. Full pipeline: 3-page PDF → 6-page alternating image/OCR-text PDF, text on odd pages. ─
        let runDir = root.appendingPathComponent("run", isDirectory: true)
        let outDir = root.appendingPathComponent("out", isDirectory: true)
        try? fm.createDirectory(at: runDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        let src = runDir.appendingPathComponent("doc.pdf")
        _ = writeMultiPagePDF(src, pages: 3)

        let processor = OCRProcessor()
        processor.jobs = [OCRJob(sourceURL: src)]
        let model = LLMModel.geminiModels[0]   // only feeds the text-page subheader; OCR is injected
        await processor.performMultiPagePDFReOCR(
            files: [(jobIndex: 0, url: src)], provider: .gemini, model: model, thinkingLevel: nil,
            apiKey: "", outputDirectory: outDir, runConfig: runConfig,
            ocrOverride: makeInjectedOCR())

        let outURL = processor.outputURLMap[src]
        check("output PDF mapped and on disk",
              outURL.map { fm.fileExists(atPath: $0.path) } == true)
        check("job marked succeeded", processor.jobs.first?.status == .succeeded)
        let outDoc = outURL.flatMap { PDFDocument(url: $0) }
        check("output PDF has 2× the source page count (image+text per page)", outDoc?.pageCount == 6)
        func pageText(_ i: Int) -> String { outDoc?.page(at: i)?.string ?? "" }
        check("text pages carry each page's OCR text in order",
              pageText(1).contains("OCRPAGE0") && pageText(3).contains("OCRPAGE1") && pageText(5).contains("OCRPAGE2"))
        check("image pages carry no OCR-text marker (proves alternation)",
              !pageText(0).contains("OCRPAGE") && !pageText(2).contains("OCRPAGE") && !pageText(4).contains("OCRPAGE"))

        processor.writeLogFile(outputDirectory: outDir, enabled: true)
        let log = ((try? fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)) ?? [])
            .first { $0.pathExtension == "txt" }.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        check("the rebuilt PDF has one log row and identifies each source page without an image layer",
              log.components(separatedBy: "  • doc.pdf:").count == 2
              && (1...3).allSatisfy { log.contains("Page \($0): no searchable text on the image:") })

        // ── 3. File-safety: output must NOT overwrite the input when the dir coincides. ─────────────
        let sameDir = root.appendingPathComponent("same", isDirectory: true)
        try? fm.createDirectory(at: sameDir, withIntermediateDirectories: true)
        let inplace = sameDir.appendingPathComponent("doc.pdf")
        _ = writeMultiPagePDF(inplace, pages: 2)               // 2-page ORIGINAL
        let inplaceProc = OCRProcessor()
        inplaceProc.jobs = [OCRJob(sourceURL: inplace)]
        await inplaceProc.performMultiPagePDFReOCR(
            files: [(jobIndex: 0, url: inplace)], provider: .gemini, model: model, thinkingLevel: nil,
            apiKey: "", outputDirectory: sameDir, runConfig: runConfig,
            ocrOverride: makeInjectedOCR())
        let inplaceOut = inplaceProc.outputURLMap[inplace]
        check("output reserved a non-colliding name (doc (2).pdf), not the input's",
              inplaceOut?.lastPathComponent == "doc (2).pdf")
        check("original input PDF still exists, untouched (still 2 pages)",
              fm.fileExists(atPath: inplace.path) && PDFDocument(url: inplace)?.pageCount == 2)
        check("re-OCR output is the 4-page alternating rebuild (2 pages × 2)",
              inplaceOut.flatMap { PDFDocument(url: $0)?.pageCount } == 4)

        // ── 4. Direct-call misuse stays loud; a filtered PDF keeps its ORIGINAL job index. ───────────
        // startProcessing never passes an image to this method. A caller that does must still get a
        // precise failure, while a PDF at index 1 must update only that original job.
        let mixDir = root.appendingPathComponent("mixed", isDirectory: true)
        let mixOut = root.appendingPathComponent("mixedout", isDirectory: true)
        try? fm.createDirectory(at: mixDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: mixOut, withIntermediateDirectories: true)
        let mixPDF = mixDir.appendingPathComponent("doc.pdf")
        _ = writeMultiPagePDF(mixPDF, pages: 2)
        // A genuine .jpg, via the same idiom section 1 uses: render a 1-page PDF's page to a real JPEG.
        // (`mixSingle` is only the source for that render — it is NOT one of the run's inputs.)
        let mixSingle = mixDir.appendingPathComponent("single.pdf")
        _ = writeMultiPagePDF(mixSingle, pages: 1)
        let mixIMG = PDFToImageConverter.imageURL(for: mixSingle)

        let mixProc = OCRProcessor()
        // Job order deliberately puts the IMAGE first, so an index-mapping regression (jobs[index] vs the
        // files array) would show up as the wrong job being marked.
        mixProc.jobs = [OCRJob(sourceURL: mixIMG), OCRJob(sourceURL: mixPDF)]
        await mixProc.performMultiPagePDFReOCR(
            files: [(jobIndex: 0, url: mixIMG), (jobIndex: 1, url: mixPDF)],
            provider: .gemini, model: model, thinkingLevel: nil,
            apiKey: "", outputDirectory: mixOut, runConfig: runConfig,
            ocrOverride: makeInjectedOCR())

        let imgJob = mixProc.jobs.first { $0.sourceURL == mixIMG }
        let pdfJob = mixProc.jobs.first { $0.sourceURL == mixPDF }
        check("mixed: the non-PDF sibling is marked failed", imgJob?.status == .failed)
        check("mixed: the non-PDF sibling now carries an errorMessage (was nil → 'No OCR text')",
              imgJob?.result?.errorMessage?.isEmpty == false)
        check("mixed: its errorCode identifies the ROUTING skip, not an OCR/model fault",
              imgJob?.result?.errorCode == "not_a_pdf_in_reocr_run")
        check("mixed: the reason names the incorrect multi-page transform call",
              imgJob?.result?.errorMessage?.contains("multi-page") == true)
        check("mixed: the non-PDF sibling produced NO output (unchanged, but now explained)",
              mixProc.outputURLMap[mixIMG] == nil)
        check("mixed: the multi-page PDF in the same run still succeeds", pdfJob?.status == .succeeded)
        check("mixed: the PDF's own output landed (index mapping intact, image listed first)",
              mixProc.outputURLMap[mixPDF].map { fm.fileExists(atPath: $0.path) } == true)
        check("mixed: the PDF's output is the 4-page alternating rebuild (2 × 2)",
              mixProc.outputURLMap[mixPDF].flatMap { PDFDocument(url: $0)?.pageCount } == 4)
        check("mixed: the source image is untouched on disk (route only writes output)",
              fm.fileExists(atPath: mixIMG.path))

        let mapped = OCRProcessor()
        mapped.jobs = [OCRJob(sourceURL: mixIMG), OCRJob(sourceURL: mixPDF)]
        await mapped.performMultiPagePDFReOCR(
            files: [(jobIndex: 1, url: mixPDF)], provider: .gemini, model: model, thinkingLevel: nil,
            apiKey: "", outputDirectory: mixOut, runConfig: runConfig,
            ocrOverride: makeInjectedOCR())
        check("filtered PDF updates its original job slot", mapped.jobs[1].status == .succeeded)
        check("filtered PDF leaves image job pending for the standard route", mapped.jobs[0].status == .pending)
        check("filtered PDF output maps to PDF source only",
              mapped.outputURLMap[mixPDF] != nil && mapped.outputURLMap[mixIMG] == nil)

        // ── 5. Crash/relaunch: a saved paid page is reused, and the exact PDF path survives. ──
        // The production journal override is doubly gated. Set it only after all other headless
        // drivers have passed their launch gates, and prove its resolved URL is inside this scratch dir
        // before writing or deleting any journal.
        let stateRoot = root.appendingPathComponent("recovery-state", isDirectory: true)
        setenv("BATCHRESUME_TEST", "1", 1)
        setenv("ARCHIVEPROC_TEST_STATE_ROOT", stateRoot.path, 1)
        defer {
            unsetenv("BATCHRESUME_TEST")
            unsetenv("ARCHIVEPROC_TEST_STATE_ROOT")
        }
        let stateIsScratch = OCRProcessor.pendingMixedPDFURL.deletingLastPathComponent().standardizedFileURL
            == stateRoot.standardizedFileURL
        check("recovery journal is redirected into scratch", stateIsScratch)
        if stateIsScratch {
            let recoveryOut = root.appendingPathComponent("recovery-out", isDirectory: true)
            try? fm.createDirectory(at: recoveryOut, withIntermediateDirectories: true)
            let recoveryPDF = root.appendingPathComponent("recovery.pdf")
            _ = writeMultiPagePDF(recoveryPDF, pages: 2)
            let recoveryImage = PDFToImageConverter.imageURL(for: singlePage)
            let recoveryFiles = [recoveryImage, recoveryPDF]
            let recoveryConfig = SessionProcessingConfig.fromProcessFilesRunStart()
            let context = SegmentationContext(previousTextCharCount: 0,
                                              sendPreviousImage: false, customPrompt: nil,
                                              imageScale: 1)
            let first = OCRProcessor()
            first.taggingMode = .none
            let started = first.beginMixedPDFJournal(
                originalFiles: recoveryFiles, pdfIndices: [1], outputDirectory: recoveryOut,
                provider: .gemini, model: model, thinkingLevel: nil,
                batchMode: false, enableTagging: false,
                enableCollectionSegmentation: false, confirmCollectionIDs: false,
                reviewDocumentSegmentation: false, segmentationContext: context,
                gatewayConfig: nil, localAgent: nil, runConfig: recoveryConfig)
            check("mixed journal exists before the first paid page", started && fm.fileExists(
                atPath: OCRProcessor.pendingMixedPDFURL.path))
            if started {
                let cached = OCRResult(text: "CACHED_PAGE_0", classification: nil,
                                       errorMessage: nil, errorCode: nil)
                let saved = first.persistMixedPDFMutation {
                    $0.pageResults[OCRProcessor.mixedPDFPageKey(index: 1, page: 0)] = cached
                }
                check("returned page result is durable before relaunch", saved)
                let relaunch = OCRProcessor()
                relaunch.jobs = recoveryFiles.map { OCRJob(sourceURL: $0) }
                relaunch.activePendingMixedPDF = OCRProcessor.loadPendingMixedPDF()
                let calls = PageIndexer()
                await relaunch.performMultiPagePDFReOCR(
                    files: [(jobIndex: 1, url: recoveryPDF)], provider: .gemini,
                    model: model, thinkingLevel: nil, apiKey: "", outputDirectory: recoveryOut,
                    runConfig: recoveryConfig, ocrOverride: { _ in
                        _ = await calls.next()
                        return OCRResult(text: "NEW_PAGE_1", classification: nil,
                                         errorMessage: nil, errorCode: nil)
                    })
                let output = relaunch.outputURLMap[recoveryPDF]
                let document = output.flatMap(PDFDocument.init(url:))
                check("relaunch sends only the unsaved page", await calls.count() == 1)
                check("relaunch combines cached and new page text in order",
                      document?.page(at: 1)?.string?.contains("CACHED_PAGE_0") == true
                      && document?.page(at: 3)?.string?.contains("NEW_PAGE_1") == true)
                let completed = OCRProcessor.loadPendingMixedPDF()
                check("completed PDF path and digest persist",
                      completed?.completedOutcomes.first?.outputURL == output
                      && completed?.outputDigests["1"] != nil)
                let secondRelaunch = OCRProcessor()
                secondRelaunch.jobs = recoveryFiles.map { OCRJob(sourceURL: $0) }
                secondRelaunch.activePendingMixedPDF = completed
                let repeatedCalls = PageIndexer()
                await secondRelaunch.performMultiPagePDFReOCR(
                    files: [(jobIndex: 1, url: recoveryPDF)], provider: .gemini,
                    model: model, thinkingLevel: nil, apiKey: "", outputDirectory: recoveryOut,
                    runConfig: recoveryConfig, ocrOverride: { _ in
                        _ = await repeatedCalls.next()
                        return OCRResult(text: "MUST_NOT_RUN", classification: nil,
                                         errorMessage: nil, errorCode: nil)
                    })
                check("second relaunch reuses completed output without a paid call",
                      await repeatedCalls.count() == 0 && secondRelaunch.outputURLMap[recoveryPDF] == output)
                let durableNotes = completed?.completedOutcomes.first?.pdfLayerLogNotes
                check("the completed PDF journal and a fresh resume preserve the same page notes",
                      durableNotes?.count == 2 && secondRelaunch.jobs[1].pdfLayerLogNotes == durableNotes
                      && secondRelaunch.captureMixedPDFOutcomes(indices: [1])?.first?.pdfLayerLogNotes == durableNotes)
                if let outcome = completed?.completedOutcomes.first {
                    let resumedImages = OCRProcessor()
                    resumedImages.jobs = [OCRJob(sourceURL: recoveryImage)]
                    resumedImages.restoreMixedPDFAssociations([outcome])
                    resumedImages.restoreMixedPDFJobs([outcome])
                    check("the image half of a resumed mixed run restores the PDF's notes to its original job",
                          resumedImages.jobs[1].sourceURL == recoveryPDF
                          && resumedImages.jobs[1].pdfLayerLogNotes == durableNotes)
                }
                if let completed {
                    let fingerprint = OCRProcessor.runFingerprint(
                        files: [recoveryImage], outputDirectory: recoveryOut, taggingMode: TaggingMode.none,
                        enableTagging: false, batchMode: true, preserveInputOrder: true)
                    let journal = OCRProcessor.PendingBatch(
                        batchId: "", provider: .gemini, model: model, thinkingLevel: nil,
                        fileURLs: [recoveryImage], outputDirectory: recoveryOut,
                        enableTagging: false, sendPreviousImage: false, submittedAt: Date(),
                        taggingMode: TaggingMode.none, runFingerprint: fingerprint,
                        lifecycleVersion: OCRProcessor.PendingBatch.currentLifecycleVersion,
                        submittedChunkIds: [], submissionComplete: false,
                        mixedPDFOutcomes: completed.completedOutcomes)
                    let savedBatch = OCRProcessor.savePendingBatch(journal)
                    let secondWindow = OCRProcessor()
                    secondWindow.checkForPendingBatch()
                    check("an uncertain first batch create hides mixed Resume but keeps the completed PDF journal",
                          secondWindow.pendingBatchInfo?.hasPrefix("Pending batch from ") == true
                          && secondWindow.pendingMixedPDFInfo == nil
                          && OCRProcessor.loadPendingMixedPDF()?.integrity == completed.integrity)

                    relaunch.activePendingBatch = savedBatch
                    relaunch.reportInterruptedBatchSubmission(
                        refusal: BatchCreateRefusal(statusCode: 401, reason: "Synthetic authorization refusal"),
                        address: OCRProcessor.ClosedPaidBatchJournalAddress(savedBatch))
                    check("an explicit first-create refusal retires only the empty batch journal",
                          relaunch.statusMessage.contains("Batch submission refused")
                          && relaunch.pendingBatchInfo == nil && relaunch.pendingMixedPDFInfo != nil
                          && OCRProcessor.loadPendingMixedPDF()?.integrity == completed.integrity)
                }
                if let output, let completed {
                    try? Data("replaced output".utf8).write(to: output)
                    check("replaced output fails recovery identity check",
                          !OCRProcessor.mixedPDFOutputsMatchJournal(completed))
                }
                first.dismissPendingMixedPDF()
                check("dismiss removes only the scratch recovery journal",
                      !fm.fileExists(atPath: OCRProcessor.pendingMixedPDFURL.path))
                let uncertain = OCRProcessor()
                uncertain.taggingMode = .none
                let uncertainStarted = uncertain.beginMixedPDFJournal(
                    originalFiles: recoveryFiles, pdfIndices: [1], outputDirectory: recoveryOut,
                    provider: .gemini, model: model, thinkingLevel: nil,
                    batchMode: false, enableTagging: false,
                    enableCollectionSegmentation: false, confirmCollectionIDs: false,
                    reviewDocumentSegmentation: false, segmentationContext: context,
                    gatewayConfig: nil, localAgent: nil, runConfig: recoveryConfig)
                let marked = uncertainStarted && uncertain.persistMixedPDFMutation {
                    $0.inFlightPage = OCRProcessor.mixedPDFPageKey(index: 1, page: 0)
                }
                let uncertainRelaunch = OCRProcessor()
                uncertainRelaunch.checkForPendingBatch()
                check("unresolved paid page is visibly held on relaunch",
                      marked && uncertainRelaunch.pendingMixedPDFInfo?.contains("may have been billed") == true
                      && !uncertainRelaunch.canResumePendingMixedPDF)
                uncertain.dismissPendingMixedPDF()
            }
            try? fm.removeItem(at: recoveryImage)
        }

        // S-308: 2-up PDF spread Keep Whole proposal + excluded route skip notice.
        do {
            func drawText(_ text: String, at origin: CGPoint, size: CGFloat, in ctx: CGContext) {
                let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
                let attr = NSAttributedString(string: text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.05, alpha: 1)
                ])
                ctx.saveGState()
                ctx.textPosition = origin
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
                ctx.restoreGState()
            }
            let spreadPDF = root.appendingPathComponent("two-up-s308.pdf")
            var mediaBox = CGRect(x: 0, y: 0, width: 1000, height: 700)
            if let ctx = CGContext(spreadPDF as CFURL, mediaBox: &mediaBox, nil) {
                // Page 1: portrait cover (not a spread)
                let coverBox = CGRect(x: 0, y: 0, width: 612, height: 792)
                ctx.beginPDFPage([kCGPDFContextMediaBox: NSValue(rect: coverBox)] as CFDictionary)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(coverBox)
                drawText("ARCHIVAL COVER PAGE", at: CGPoint(x: 100, y: 650), size: 22, in: ctx)
                drawText("Single portrait page kept whole.", at: CGPoint(x: 100, y: 600), size: 14, in: ctx)
                ctx.endPDFPage()
                // Page 2: landscape 2-up spread with clean white gutter
                ctx.beginPDFPage([kCGPDFContextMediaBox: NSValue(rect: mediaBox)] as CFDictionary)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(mediaBox)
                for row in 0..<14 {
                    let y = CGFloat(580 - row * 34)
                    drawText("Left page line \(row + 1) archival record text", at: CGPoint(x: 70, y: y), size: 15, in: ctx)
                    drawText("Right page line \(row + 1) archival record text", at: CGPoint(x: 560, y: y), size: 15, in: ctx)
                }
                ctx.endPDFPage()
                ctx.closePDF()
            }

            let keepOut = root.appendingPathComponent("s308-keep-whole", isDirectory: true)
            try? fm.createDirectory(at: keepOut, withIntermediateDirectories: true)
            let keepProc = OCRProcessor()
            keepProc.taggingMode = .none
            keepProc.rotationMode = .off
            keepProc.rotationReviewMode = .off
            var proposedNames: [String] = []
            var proposedIsPDF: [Bool] = []
            await keepProc.startProcessing(
                files: [spreadPDF],
                provider: .appleVision,
                model: LLMProvider.appleVision.models[0],
                thinkingLevel: nil,
                apiKey: "",
                outputDirectory: keepOut,
                batchMode: false,
                enableTagging: false,
                reviewFreshDocumentSegmentation: false,
                segmentationContext: .init(),
                facingSpreadOrder: .leftToRight,
                reviewSpread: { proposal in
                    proposedNames.append(proposal.name)
                    proposedIsPDF.append(proposal.isPDFPage)
                    return .keepWhole
                }
            )
            let keptOutput = keepProc.outputURLMap[spreadPDF]
            let keptPageCount = keptOutput.flatMap { url -> Int? in
                let headerCount = PDFHeaderParser.extract(url)?.textPages.count ?? 0
                return headerCount > 0 ? headerCount : PDFDocument(url: url)?.pageCount
            } ?? -1
            check("S-308 2-up PDF spread presents a Keep Whole proposal (proposed=\(proposedNames.count), status=\(keepProc.statusMessage))",
                  proposedNames.count == 1 && proposedIsPDF == [true])
            check("S-308 choosing Keep Whole keeps the 2-up PDF page unsplit (pages=\(keptPageCount))",
                  keptPageCount == 2)
            try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)

            let splitOut = root.appendingPathComponent("s308-split", isDirectory: true)
            try? fm.createDirectory(at: splitOut, withIntermediateDirectories: true)
            let splitProc = OCRProcessor()
            splitProc.taggingMode = .none
            splitProc.rotationMode = .off
            splitProc.rotationReviewMode = .off
            var splitProposals = 0
            await splitProc.startProcessing(
                files: [spreadPDF],
                provider: .appleVision,
                model: LLMProvider.appleVision.models[0],
                thinkingLevel: nil,
                apiKey: "",
                outputDirectory: splitOut,
                batchMode: false,
                enableTagging: false,
                reviewFreshDocumentSegmentation: false,
                segmentationContext: .init(),
                facingSpreadOrder: .leftToRight,
                reviewSpread: { _ in
                    splitProposals += 1
                    return .split
                }
            )
            let splitOutput = splitProc.outputURLMap[spreadPDF]
            let splitPageCount = splitOutput.flatMap { url -> Int? in
                let headerCount = PDFHeaderParser.extract(url)?.textPages.count ?? 0
                return headerCount > 0 ? headerCount : PDFDocument(url: url)?.pageCount
            } ?? -1
            check("S-308 accepting Split Pages splits the 2-up PDF page (proposals=\(splitProposals), pages=\(splitPageCount), status=\(splitProc.statusMessage))",
                  splitProposals == 1 && splitPageCount == 3)
            try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)

            let exclOut = root.appendingPathComponent("s308-excluded", isDirectory: true)
            try? fm.createDirectory(at: exclOut, withIntermediateDirectories: true)
            let exclProc = OCRProcessor()
            exclProc.taggingMode = .none
            exclProc.rotationMode = .off
            exclProc.rotationReviewMode = .off
            exclProc.passSourceTags = true
            var exclProposals = 0
            await exclProc.startProcessing(
                files: [spreadPDF],
                provider: .appleVision,
                model: LLMProvider.appleVision.models[0],
                thinkingLevel: nil,
                apiKey: "",
                outputDirectory: exclOut,
                batchMode: false,
                enableTagging: false,
                reviewFreshDocumentSegmentation: false,
                segmentationContext: .init(),
                facingSpreadOrder: .leftToRight,
                reviewSpread: { _ in
                    exclProposals += 1
                    return .split
                }
            )
            check("S-308 excluded route does not propose/split and explains skip (proposals=\(exclProposals), status=\(exclProc.statusMessage))",
                  exclProposals == 0 && exclProc.statusMessage.localizedCaseInsensitiveContains("split facing pages"))
            check("S-308 batch and pre-OCRed exclusions produce distinct explanations",
                  OCRProcessor.facingSpreadExclusionReason(
                      facingSpreadOrder: .leftToRight, preOCRedInput: true, useBatch: false,
                      resumingMixedPDF: nil, isMigration: false, hasPreGroupedBoundaries: false,
                      hasCaptureHandoff: false, passSourceTags: false, exportOriginals: false
                  )?.contains("already-OCRed") == true
                  && OCRProcessor.facingSpreadExclusionReason(
                      facingSpreadOrder: .leftToRight, preOCRedInput: false, useBatch: true,
                      resumingMixedPDF: nil, isMigration: false, hasPreGroupedBoundaries: false,
                      hasCaptureHandoff: false, passSourceTags: false, exportOriginals: false
                  )?.contains("Batch API") == true
                  && OCRProcessor.facingSpreadExclusionReason(
                      facingSpreadOrder: nil, preOCRedInput: false, useBatch: true,
                      resumingMixedPDF: nil, isMigration: false, hasPreGroupedBoundaries: false,
                      hasCaptureHandoff: false, passSourceTags: false, exportOriginals: false
                  ) == nil)

            // W49.proc-s349-verify (S-349): a journalled run that keeps every spread whole saves its plan, and a run
            // stopped after page 1 resumes with it: no question asked again, and no spread split behind the saved page.
            if stateIsScratch {
                let journalOut = root.appendingPathComponent("s349-keep-whole", isDirectory: true)
                try? fm.createDirectory(at: journalOut, withIntermediateDirectories: true)
                let journalConfig = SessionProcessingConfig.fromProcessFilesRunStart()
                let first = OCRProcessor()
                first.taggingMode = .none
                first.jobs = [OCRJob(sourceURL: spreadPDF)]
                let begun = first.beginMixedPDFJournal(
                    originalFiles: [spreadPDF], pdfIndices: [0], outputDirectory: journalOut,
                    provider: .gemini, model: model, thinkingLevel: nil, batchMode: false, enableTagging: false,
                    enableCollectionSegmentation: false, confirmCollectionIDs: false,
                    reviewDocumentSegmentation: false,
                    segmentationContext: SegmentationContext(previousTextCharCount: 0, sendPreviousImage: false,
                                                             customPrompt: nil, imageScale: 1),
                    gatewayConfig: nil, localAgent: nil, runConfig: journalConfig, facingSpreadOrder: .leftToRight)
                first.isProcessing = true   // as `startProcessing` sets it; the spread review stops a run that is not
                var asked = 0
                let firstPages = PageIndexer()
                await first.performMultiPagePDFReOCR(
                    files: [(jobIndex: 0, url: spreadPDF)], provider: .gemini, model: model, thinkingLevel: nil,
                    apiKey: "", outputDirectory: journalOut, runConfig: journalConfig,
                    facingSpreadOrder: .leftToRight,
                    reviewSpread: { _ in asked += 1; return .keepWhole },
                    ocrOverride: { _ in
                        let n = await firstPages.next()
                        return OCRResult(text: "S349_PAGE_\(n)", classification: nil, errorMessage: nil, errorCode: nil)
                    })
                let saved = OCRProcessor.loadPendingMixedPDF()
                let plan = saved?.pdfSpreadPlans?["0"]
                check("S-349 a Keep Whole run saves its spread plan for resume (begun=\(begun), asked=\(asked), plan=\(plan != nil))",
                      begun && asked == 1 && plan != nil && plan?.hasSplits == false && plan?.pages.count == 2)
                if var stopped = saved, let output = first.outputURLMap[spreadPDF] {
                    // As if stopped after page 1: page 2 unread, nothing finished or reserved.
                    stopped.pageResults = stopped.pageResults.filter { $0.key == OCRProcessor.mixedPDFPageKey(index: 0, page: 0) }
                    stopped.completedOutcomes = []
                    stopped.outputDigests = [:]
                    stopped.reservedOutputPaths = [:]
                    try? fm.removeItem(at: output)
                    for (review, name) in [(false, "unattended"), (true, "interactive")] {
                        let resumed = OCRProcessor()
                        resumed.taggingMode = .none
                        resumed.jobs = [OCRJob(sourceURL: spreadPDF)]
                        resumed.activePendingMixedPDF = stopped
                        resumed.isProcessing = true
                        var reasked = 0
                        let reviewer: (@MainActor (FacingSpreadProposal) async -> FacingSpreadProposal.Choice)? =
                            review ? { @MainActor _ in reasked += 1; return .split } : nil
                        let resumedPages = PageIndexer()
                        await resumed.performMultiPagePDFReOCR(
                            files: [(jobIndex: 0, url: spreadPDF)], provider: .gemini, model: model, thinkingLevel: nil,
                            apiKey: "", outputDirectory: journalOut, runConfig: journalConfig,
                            reviewSpread: reviewer,
                            ocrOverride: { _ in
                                _ = await resumedPages.next()
                                return OCRResult(text: "S349_RESUMED", classification: nil, errorMessage: nil,
                                                 errorCode: nil)
                            })
                        let out = resumed.outputURLMap[spreadPDF].flatMap(PDFDocument.init(url:))
                        let reads = await resumedPages.count()
                        check("S-349 \(name) resume keeps the saved Keep Whole plan (asked=\(reasked), reads=\(reads), pages=\(out?.pageCount ?? -1))",
                              reasked == 0 && reads == 1 && out?.pageCount == 4
                              && out?.page(at: 1)?.string?.contains("S349_PAGE_0") == true
                              && out?.page(at: 3)?.string?.contains("S349_RESUMED") == true)
                        if let made = resumed.outputURLMap[spreadPDF] { try? fm.removeItem(at: made) }
                    }
                }
                try? fm.removeItem(at: OCRProcessor.pendingMixedPDFURL)
                try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
            }
        }

        // ── 7. S-306: two-PDF run keeps .readingPages monotone and never drops to a spinner ──
        do {
            let s306Out = root.appendingPathComponent("s306-out", isDirectory: true)
            try? fm.createDirectory(at: s306Out, withIntermediateDirectories: true)
            let pdfA = root.appendingPathComponent("s306-a.pdf")
            let pdfB = root.appendingPathComponent("s306-b.pdf")
            _ = writeMultiPagePDF(pdfA, pages: 2)
            _ = writeMultiPagePDF(pdfB, pages: 2)

            let s306Proc = OCRProcessor()
            s306Proc.jobs = [OCRJob(sourceURL: pdfA), OCRJob(sourceURL: pdfB)]
            var recorded: [ProcessingStageProgress] = []
            let cancellable = s306Proc.$stageProgress.compactMap { $0 }.sink { recorded.append($0) }
            defer { cancellable.cancel() }

            await s306Proc.performMultiPagePDFReOCR(
                files: [(jobIndex: 0, url: pdfA), (jobIndex: 1, url: pdfB)],
                provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
                outputDirectory: s306Out, runConfig: runConfig,
                ocrOverride: makeInjectedOCR())

            let readingStages = recorded.filter { $0.stage == .readingPages }
            let anyNilFraction = readingStages.contains { $0.fraction == nil }
            let fractions = readingStages.compactMap(\.fraction)
            var decreased = false
            for i in 1..<fractions.count where fractions[i] + 1e-9 < fractions[i - 1] {
                decreased = true
            }
            let reachedEnd = (fractions.last ?? 0) >= 1.0 - 1e-9
            let leftReadingMidRun = zip(recorded, recorded.dropFirst()).contains { a, b in
                a.stage != .readingPages && b.stage == .readingPages
            }
            check("S-306: two-PDF run emits .readingPages without nil spinner (nil=\(anyNilFraction), count=\(readingStages.count))",
                  !readingStages.isEmpty && !anyNilFraction)
            check("S-306: two-PDF .readingPages fractions are monotone to 1.0 (decreased=\(decreased), fractions=\(fractions))",
                  !decreased && reachedEnd)
            check("S-306: two-PDF run never leaves and re-enters .readingPages mid-run (reentered=\(leftReadingMidRun))",
                  !leftReadingMidRun)
        }

        // ── 8. S-326: willAutoFallback is true only when a fallback pass is actually scheduled ──
        do {
            let p = OCRProcessor()
            let sampleImg = root.appendingPathComponent("s326-sample.jpg")
            var failedJob = OCRJob(sourceURL: sampleImg)
            failedJob.status = .failed
            failedJob.result = OCRResult(text: nil, classification: nil,
                                         errorMessage: "Model returned no text", errorCode: "unparsable")
            var nonRetryableJob = OCRJob(sourceURL: sampleImg)
            nonRetryableJob.status = .failed
            nonRetryableJob.result = OCRResult(text: nil, classification: nil,
                                               errorMessage: "Could not render PDF", errorCode: "pdf_render_failed")

            p.isProcessing = true
            p.localFallbackPassPending = false
            check("S-326: cloud/non-fallback route does not show set-aside note mid-run",
                  !p.willAutoFallback(failedJob))

            p.localFallbackPassPending = true
            check("S-326: managed local route with fallback scheduled shows set-aside note for retryable failure",
                  p.willAutoFallback(failedJob))
            check("S-326: non-retryable error does not show set-aside note even when fallback is scheduled",
                  !p.willAutoFallback(nonRetryableJob))

            p.awaitingDocumentReview = true
            check("S-326: review window open suppresses set-aside note",
                  !p.willAutoFallback(failedJob))
            p.awaitingDocumentReview = false

            p.isProcessing = false
            check("S-326: ending processing clears localFallbackPassPending and suppresses set-aside note",
                  !p.localFallbackPassPending && !p.willAutoFallback(failedJob))
        }

        let passed = results.allSatisfy { $0.hasPrefix("PASS") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let output = ProcessInfo.processInfo.environment["MULTIPAGE_REOCR_TEST_OUT"]
            .map { URL(fileURLWithPath: $0) }
            ?? fm.temporaryDirectory.appendingPathComponent("archiveprocessor-multipage-reocr-result.txt")
        try? Data(report.utf8).write(to: output, options: .atomic)
        NSLog("%@", report)
        // Headless test binary: terminate once the report is durable so a runner gets a clean exit code.
        exit(passed ? 0 : 1)
    }
}

#endif
