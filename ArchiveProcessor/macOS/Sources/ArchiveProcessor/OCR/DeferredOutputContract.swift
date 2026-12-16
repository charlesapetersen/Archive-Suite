#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import AppKit
import ArchiveCore
import Combine
import Foundation
import PDFKit

/// Key-free, no-network contract for W49.proc-unified-pipeline-2. A standard Process Files run journals each reading in
/// `pending_run.json` before its write, so the output PDF waits for the reviews: `handleOCRResult` only maps the
/// reserved path, a rotation or class settled in review and the last tags a review aimed at the file are carried, a page
/// removed in review is never written, and `materializeDeferredOutputs` writes each output once with the page's
/// settled reading. A failed held write maps nothing and fails its row; a route with no journal (a paid batch, a retry
/// after the run) still writes at once; a resume holds back the outputs it is missing and files them.
/// The journal is redirected into a temporary directory the way `RunQuitResumeContract` does it; nothing outside it is
/// read or written.
///
/// Run via `scripts/test-deferred-output.sh`.
@MainActor
enum DeferredOutputContract {
    nonisolated static let envKey = "DEFERRED_OUTPUT_TEST"
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    static func run() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("APDeferredOutput-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        var results: [String] = []
        func check(_ name: String, _ condition: Bool, _ detail: String = "") {
            results.append("\(condition ? "PASS" : "FAIL"): \(name)\(condition || detail.isEmpty ? "" : " — \(detail)")")
        }

        let stateRoot = root.appendingPathComponent("state", isDirectory: true)
        let saved = ["BATCHRESUME_TEST", "ARCHIVEPROC_TEST_STATE_ROOT"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
        setenv("BATCHRESUME_TEST", "1", 1)
        setenv("ARCHIVEPROC_TEST_STATE_ROOT", stateRoot.path, 1)
        defer { for (key, value) in saved { if let value { setenv(key, value, 1) } else { unsetenv(key) } } }
        let manifest = OCRProcessor.pendingRunURL
        guard manifest.deletingLastPathComponent().standardizedFileURL == stateRoot.standardizedFileURL,
              OCRProcessor.pendingCatalogueURL.deletingLastPathComponent().standardizedFileURL
                == stateRoot.standardizedFileURL else {
            finish(["FAIL: the run journals are redirected into scratch — \(manifest.path)"])
            return
        }
        try? fm.createDirectory(at: stateRoot, withIntermediateDirectories: true)

        // Landscape pages, so a quarter turn shows on the written image page.
        let input = root.appendingPathComponent("input", isDirectory: true)
        let pages = (1...4).map { input.appendingPathComponent(String(format: "p%02d.jpg", $0)) }
        guard pages.enumerated().allSatisfy({ makeJPEG($1, shade: 0.2 + 0.15 * Double($0)) }) else {
            finish(["FAIL: fixture JPEGs could not be created"])
            return
        }
        let model = LLMModel.appleVisionModels[0]
        var config = SessionProcessingConfig.fromProcessFilesRunStart()
        config.visionTextLLM = nil
        // Resume the output-only job without importing the operator's independent
        // Dating switch or prompting for a rotation review in this headless test.
        config.savedDatingEnabled = false
        config.rotationReviewMode = .off
        await checkUncertainRotationReview(pages: pages, output: root, model: model, check: check)

        func pendingRun(_ processor: OCRProcessor, files: [URL], output: URL,
                        completed: [String: OCRResult] = [:], paths: [String: String]? = nil,
                        settings: ResolvedSettingsSnapshot? = nil) -> OCRProcessor.PendingRun? {
            var run = OCRProcessor.PendingRun(
                provider: .appleVision, model: model, thinkingLevel: nil, fileURLs: files, outputDirectory: output,
                enableTagging: false, enableCollectionSegmentation: false,
                confirmCollectionIDs: false, reviewDocumentSegmentation: false, preOCRedInput: false,
                previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil, startedAt: Date(),
                gatewayConfig: nil, completedResults: completed, runFingerprint: nil, exportOriginals: false,
                localAgent: nil,
                runtimeConfig: processor.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: config))
            run.completedOutputPaths = paths
            run.resolvedSettings = settings
            run.runFingerprint = OCRProcessor.pendingRunFingerprintV2(run)
            guard OCRProcessor.pendingRunIsSelfConsistent(run),
                  OCRProcessor._testWritePendingRun(run, to: manifest) else { return nil }
            return run
        }
        func reading(_ n: Int) -> OCRResult {
            OCRResult(text: "DEFERRED PAGE \(n) READING", classification: .documentStart, errorMessage: nil, errorCode: nil)
        }
        // Check the drawn pixels so this also verifies that the output visibly took the reviewed turn.
        func landscape(_ url: URL?) -> Bool? {
            guard let url, let document = PDFDocument(url: url), let page = document.page(at: 0),
                  let cg = page.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
                    .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            defer { withExtendedLifetime(document) {} }
            let (w, h) = (cg.width, cg.height)
            var pixels = [UInt8](repeating: 255, count: w * h)
            guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            var (minX, maxX, minY, maxY) = (w, -1, h, -1)
            for y in 0..<h { for x in 0..<w where pixels[y * w + x] < 200 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            } }
            guard maxX > minX, maxY > minY else { return nil }
            return (maxX - minX) > (maxY - minY)
        }

        // 1. A standard run's readings: journaled, mapped, and no PDF yet.
        let output = root.appendingPathComponent("output", isDirectory: true)
        try? fm.createDirectory(at: output, withIntermediateDirectories: true)
        let p = OCRProcessor()
        p.taggingMode = .none
        p.rotationMode = .off
        guard await p.beginCatalogueRun(outputRoot: output, sources: pages), let catalogue = p.catalogueRun,
              let run = pendingRun(p, files: pages, output: output) else {
            finish(results + ["FAIL: the run's catalogue and journal are set up in scratch"])
            return
        }
        p.activePendingRun = run
        p.jobs = pages.map { OCRJob(sourceURL: $0) }
        p.defersOutputWrites = true
        var saved3 = true
        for i in 0..<3 {
            saved3 = await p.handleOCRResult(reading(i), index: i, jobID: p.jobs[i].id, url: pages[i], model: model,
                                             outputDirectory: output, runConfig: config) && saved3
        }
        let outputs = (0..<3).map { p.outputURLMap[pages[$0]] }
        let held = outputs.compactMap { $0 }
        func workingPDFs() -> [String] {
            ((try? fm.subpathsOfDirectory(atPath: catalogue.workingRoot.path)) ?? []).filter { $0.hasSuffix(".pdf") }
        }
        check("a journaled reading reports saved", saved3)
        check("each output's path is reserved and mapped", held.count == 3 && Set(held).count == 3,
              "\(held.map(\.lastPathComponent))")
        check("no PDF is written while the reviews are still to come", workingPDFs().isEmpty, "\(workingPDFs())")
        check("every reading is in the journal", OCRProcessor._testReadPendingRun(from: manifest)?.completedResults.count == 3)
        check("every held output is recorded", p.deferredOutputs.count == 3 && held.allSatisfy { p.deferredOutputs[$0] != nil })

        // 2. The reviews: a quarter turn and a box on page 1, a folder on page 2, page 3 removed.
        p.jobs[0].result = p.jobs[0].result?.with(classification: .boxLabel, rotationDegrees: 90)
        p.jobs[0].classification = .boxLabel
        p.journalHeldRotation(at: 0)
        check("a turn made in review on an unwritten output is journaled for a resume",
              OCRProcessor._testReadPendingRun(from: manifest)?.completedResults["0"]?.rotationDegrees == 90
                && OCRProcessor._testReadPendingRun(from: manifest)?.completedResults["0"]?.text == reading(0).text)
        let held0 = p.tagOutput(["Alpha", "Beta"], at: held[0], source: pages[0], stampUnread: false)
        check("a tag write aimed at an unwritten output is held, not failed",
              held0 && p.untaggedOutputs.isEmpty && p.deferredOutputs[held[0]]?.tags?.tags == ["Alpha", "Beta"]
                && !fm.fileExists(atPath: held[0].path))
        p.updateClassification(at: 1, to: .folderLabel, runConfig: config)
        check("a class edit before the write rewrites nothing and keeps the run's message",
              !fm.fileExists(atPath: held[1].path) && !p.statusMessage.contains("could not be updated"), p.statusMessage)
        let removed = p.discardGeneratedOutput(for: pages[2])
        p.jobs[2].status = .removed
        check("a page removed before the write is dropped", removed && p.deferredOutputs[held[2]] == nil
              && p.outputURLMap[pages[2]] == nil)

        // 3. The one write.
        var writeMessages: [String] = []
        var stages: [String] = []
        let observation = p.$statusMessage.dropFirst().sink { stages.append($0) }
        OCRProcessor.deferredWritePassHook = { writeMessages.append($0.statusMessage) }
        await p.materializeDeferredOutputs()
        OCRProcessor.deferredWritePassHook = nil
        observation.cancel()
        check("writing shows the current file and its position in the queue",
              writeMessages == ["Writing PDF 1 of 2 · p01.jpg", "Writing PDF 2 of 2 · p02.jpg"],
              writeMessages.joined(separator: " | "))
        let expectedStages = ["PDF 1 of 2 · p01.jpg", "PDF 2 of 2 · p02.jpg"].flatMap { file in
            ["Preparing image for \(file)", "Building searchable text for \(file)", "Writing \(file)"]
        }
        check("each remaining PDF shows its image, searchable text and file stages in order",
              stages == expectedStages, stages.joined(separator: " | "))
        check("the outputs are written once the reviews are done", fm.fileExists(atPath: held[0].path)
              && fm.fileExists(atPath: held[1].path) && workingPDFs().count == 2, "\(workingPDFs())")
        check("nothing is left held and later writes go straight through",
              p.deferredOutputs.isEmpty && !p.defersOutputWrites)
        check("the removed page is never written", !fm.fileExists(atPath: held[2].path))
        check("the quarter turn is on the written image page", landscape(held[0]) == false && landscape(held[1]) == true,
              "page 1 landscape \(String(describing: landscape(held[0]))), page 2 \(String(describing: landscape(held[1])))")
        let header0 = PDFHeaderParser.extract(held[0])
        let header1 = PDFHeaderParser.extract(held[1])
        check("each page's settled class is in its header with no rewrite",
              header0?.classification == DocumentClassification.boxLabel.displayName
                && header1?.classification == DocumentClassification.folderLabel.displayName,
              "\(header0?.classification ?? "nil"), \(header1?.classification ?? "nil")")
        check("each written output holds its own reading",
              header0?.fullBody.contains("DEFERRED PAGE 0 READING") == true
                && header1?.fullBody.contains("DEFERRED PAGE 1 READING") == true)
        let tags0 = (try? MacOSTagger.readTags(from: held[0])) ?? []
        check("the held tags are on the written file", tags0.contains("Alpha") && tags0.contains("Beta"), "\(tags0)")
        // W49.proc-identity-at-write — the identity is in the one write, and the working PDF stays the run's to change.
        func identity(_ url: URL) -> CataloguePDFIdentity? {
            CGPDFDocument(url as CFURL).flatMap(CataloguePDFIdentity.identity(in:))
        }
        let written = [identity(held[0]), identity(held[1])]
        check("each written output carries its own catalogue identity from the one write",
              written.allSatisfy { $0 != nil } && written[0]?.fileID != written[1]?.fileID, "\(written)")
        check("an identified working PDF is unfiled, not filed",
              held[0...1].allSatisfy { OutputFileSafety.isUnfiledWorkingPDF($0) && !OutputFileSafety.isFiledCatalogue(at: $0) })
        p.updateClassification(at: 1, to: .documentStart, runConfig: config)
        check("a class edit after the write rewrites page 2 and keeps the file's identity",
              PDFHeaderParser.extract(held[1])?.classification == DocumentClassification.documentStart.displayName
                && identity(held[1]) == written[1], "\(PDFHeaderParser.extract(held[1])?.classification ?? "nil") — \(p.statusMessage)")
        // A filed copy of the same bytes, with its record beside it, is refused as before.
        let filedCopy = root.appendingPathComponent("filed-copy.pdf")
        try? fm.copyItem(at: held[0], to: filedCopy)
        let outsideRefused: Bool
        do { try OutputFileSafety.removeGeneratedOutput(filedCopy, for: pages[0]); outsideRefused = false }
        catch { outsideRefused = (error as? OutputFileSafety.ReplaceError) == .cataloguePDF }
        let recordBeside = held[0].appendingPathExtension("archivesuite.json")
        try? Data("{}".utf8).write(to: recordBeside)
        let recordRefused: Bool
        do { try OutputFileSafety.removeGeneratedOutput(held[0], for: pages[0]); recordRefused = false }
        catch { recordRefused = (error as? OutputFileSafety.ReplaceError) == .cataloguePDF }
        try? fm.removeItem(at: recordBeside)
        check("an identified PDF outside a working folder, or with its record beside it, is never removed",
              outsideRefused && recordRefused && fm.fileExists(atPath: filedCopy.path) && fm.fileExists(atPath: held[0].path))

        // 4. A held write that fails maps nothing and fails its row, with the reading kept.
        let missingFolder = output.appendingPathComponent("gone", isDirectory: true).appendingPathComponent("p04.pdf")
        p.jobs[3].result = reading(3)
        p.jobs[3].status = .succeeded
        p.outputURLMap[pages[3]] = missingFolder
        p.deferredOutputs[missingFolder] = DeferredOutput(request: p.outputWriteRequest(
            imageURL: pages[3], source: pages[3], outputURL: missingFolder, result: reading(3), model: model,
            runConfig: config))
        await p.materializeDeferredOutputs()
        check("a failed held write maps nothing and fails its row with the reading kept",
              p.outputURLMap[pages[3]] == nil && p.jobs[3].status == .failed
                && p.jobs[3].result?.errorCode == "pdf_write_failed" && p.jobs[3].result?.text == reading(3).text,
              "\(p.jobs[3].result?.errorCode ?? "nil")")

        // Filing copies each identified working PDF as it is: the filed bytes are the written ones (no second write).
        let before = held[0...1].map { try? Data(contentsOf: $0) }
        let moves = await p.finishCatalogueRun(organizing: false, preOCRed: false, exportingImages: false, stampsUnread: false)
        let filedPair = held[0...1].map { moves?[$0] }
        check("filing copies each identified working PDF's bytes and keeps its identity",
              before.allSatisfy { $0 != nil } && zip(filedPair, before).allSatisfy { filed, bytes in
                  filed.flatMap { try? Data(contentsOf: $0) } == bytes }
                && filedPair.map { $0.flatMap(identity) } == written
                && filedPair.allSatisfy { $0.map(OutputFileSafety.isFiledCatalogue(at:)) == true },
              "\(filedPair.map { $0?.path ?? "nil" }) — \(p.statusMessage)")
        p.catalogueRunLease = nil
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)

        // 4b. A merged document is a file of its own: its own identity in its one write, and filed as it is.
        let mergeOut = root.appendingPathComponent("merge", isDirectory: true)
        try? fm.createDirectory(at: mergeOut, withIntermediateDirectories: true)
        let m = OCRProcessor()
        m.taggingMode = .none
        m.rotationMode = .off
        let mergePair = Array(pages[2...3])
        guard await m.beginCatalogueRun(outputRoot: mergeOut, sources: mergePair),
              let mergeRun = pendingRun(m, files: mergePair, output: mergeOut) else {
            finish(results + ["FAIL: the merge run is set up in scratch"])
            return
        }
        m.activePendingRun = mergeRun
        m.jobs = mergePair.map { OCRJob(sourceURL: $0) }
        m.defersOutputWrites = true
        for i in 0..<2 {
            let page = OCRResult(text: "MERGED PAGE \(i) READING", classification: i == 0 ? .documentStart : .documentContinuation,
                                 errorMessage: nil, errorCode: nil)
            _ = await m.handleOCRResult(page, index: i, jobID: m.jobs[i].id, url: mergePair[i], model: model,
                                        outputDirectory: mergeOut, runConfig: config)
        }
        await m.materializeDeferredOutputs()
        let parts = mergePair.compactMap { m.outputURLMap[$0] }
        await m.performDocumentMerging(files: mergePair, outputDirectory: mergeOut, runConfig: config)
        let merged = m.outputURLMap[mergePair[0]]
        let mergedIdentity = merged.flatMap(identity)
        check("a merged document is written with an identity of its own",
              parts.count == 2 && merged != nil && merged == m.outputURLMap[mergePair[1]] && !parts.contains { $0 == merged }
                && mergedIdentity != nil
                && parts.allSatisfy { identity($0) != nil && identity($0)?.fileID != mergedIdentity?.fileID },
              "\(parts.map(\.lastPathComponent)) → \(merged?.lastPathComponent ?? "nil") — \(m.statusMessage)")
        let mergedBytes = merged.flatMap { try? Data(contentsOf: $0) }
        let mergeMoves = await m.finishCatalogueRun(organizing: false, preOCRed: false, exportingImages: false,
                                                    stampsUnread: false)
        let filedMerged = merged.flatMap { mergeMoves?[$0] }
        check("the merged document is filed as written, with its identity",
              mergeMoves?.count == 1 && mergedBytes != nil && filedMerged.flatMap { try? Data(contentsOf: $0) } == mergedBytes
                && filedMerged.flatMap(identity) == mergedIdentity,
              "\(String(describing: mergeMoves)) — \(m.statusMessage)")
        m.catalogueRunLease = nil
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)

        // 5. A route with no journal before its write still writes at once.
        let eagerOut = root.appendingPathComponent("eager", isDirectory: true)
        try? fm.createDirectory(at: eagerOut, withIntermediateDirectories: true)
        let e = OCRProcessor()
        e.jobs = [OCRJob(sourceURL: pages[0])]
        e.defersOutputWrites = true   // set, but there is no journal: a paid batch's sweep
        _ = await e.handleOCRResult(reading(0), index: 0, jobID: e.jobs[0].id, url: pages[0], model: model,
                                    outputDirectory: eagerOut, runConfig: config)
        check("a write with no journal before it is made at once",
              e.outputURLMap[pages[0]].map { fm.fileExists(atPath: $0.path) } == true && e.deferredOutputs.isEmpty)

        // A Stop before the write unmaps what it held: no row points at, or takes an edit for, a file never written.
        let stopOut = eagerOut.appendingPathComponent("held-at-stop.pdf")
        let c = OCRProcessor()
        c.jobs = [OCRJob(sourceURL: pages[0])]
        c.defersOutputWrites = true
        c.outputURLMap[pages[0]] = stopOut
        c.deferredOutputs[stopOut] = DeferredOutput(request: c.outputWriteRequest(
            imageURL: pages[0], source: pages[0], outputURL: stopOut, result: reading(0), model: model, runConfig: config))
        c.cancel()
        check("a Stop before the write unmaps the outputs it held",
              c.outputURLMap[pages[0]] == nil && c.deferredOutputs.isEmpty && !c.defersOutputWrites
                && !fm.fileExists(atPath: stopOut.path))

        let stopPage = pages[0]
        let stopReading = reading(0)
        let duringWrite = await PDFGenerator.runWorker {
            var sawLayer = false
            var sawWrite = false
            do {
                _ = try PDFGenerator().generateOutput(imageURL: stopPage, result: stopReading, model: model,
                                                      outputURL: stopOut) { stage in
                    switch stage {
                    case .buildingSearchableText:
                        sawLayer = true
                        withUnsafeCurrentTask { $0?.cancel() }
                    case .writingFile: sawWrite = true
                    }
                }
                return false
            } catch is CancellationError {
                return sawLayer && !sawWrite
            } catch { return false }
        }
        check("a Stop during searchable text placement cancels before writing the PDF",
              duringWrite && !fm.fileExists(atPath: stopOut.path))

        // A retry's own converted page is deleted when the retry returns, so its output is written at once.
        let retryOut = root.appendingPathComponent("retry", isDirectory: true)
        try? fm.createDirectory(at: retryOut, withIntermediateDirectories: true)
        let r = OCRProcessor()
        r.taggingMode = .none
        guard await r.beginCatalogueRun(outputRoot: retryOut, sources: [pages[1]]),
              let retryRun = pendingRun(r, files: [pages[1]], output: retryOut) else {
            finish(results + ["FAIL: the retry's run is set up in scratch"])
            return
        }
        r.activePendingRun = retryRun
        r.jobs = [OCRJob(sourceURL: pages[1])]
        r.defersOutputWrites = true
        let converted = root.appendingPathComponent("retry-page.jpg")
        try? fm.copyItem(at: pages[1], to: converted)
        _ = await r.handleOCRResult(reading(1), index: 0, jobID: r.jobs[0].id, url: converted, model: model,
                                    outputDirectory: retryOut, runConfig: config)
        check("an output read from a short-lived converted page is written at once",
              r.outputURLMap[pages[1]].map { fm.fileExists(atPath: $0.path) } == true && r.deferredOutputs.isEmpty)
        r.catalogueRunLease = nil
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)

        // 6. A resume holds back the outputs it is missing, writes them once and files them.
        let resumeOut = root.appendingPathComponent("resume", isDirectory: true)
        try? fm.createDirectory(at: resumeOut, withIntermediateDirectories: true)
        let builder = OCRProcessor()
        builder.taggingMode = .none
        builder.rotationMode = .off
        let notePage = input.appendingPathComponent("notes.jpg")
        let notesOff = ResolvedSettingsSnapshot(
            runID: UUID(), resolvedAt: Date(), collectionID: nil, projectID: nil, projectName: nil, macMemoryGB: 16,
            values: [SettingsKey.linkPrintedNotes.rawValue: ResolvedSetting(value: .bool(false), layer: .general)])
        guard (try? TextLayerTestDriver.drawPrintedNotes(to: notePage)) != nil else {
            finish(results + ["FAIL: the resume note fixture could not be drawn"])
            return
        }
        let pair = [notePage, pages[1]]
        guard await builder.beginCatalogueRun(outputRoot: resumeOut, sources: pair), let resumeCatalogue = builder.catalogueRun,
              pendingRun(builder, files: pair, output: resumeOut, completed: ["0": reading(10), "1": reading(11)],
                         paths: ["0": resumeCatalogue.workingRoot.appendingPathComponent("p01.pdf").path,
                                 "1": resumeCatalogue.workingRoot.appendingPathComponent("p02.pdf").path],
                         settings: notesOff) != nil else {
            finish(results + ["FAIL: the interrupted run is set up in scratch"])
            return
        }
        builder.catalogueRunLease = nil
        let resumed = OCRProcessor()
        await resumed.resumeRun(apiKey: "")
        let filed = pair.compactMap { resumed.outputURLMap[$0] }
        let filedText = filed.compactMap { PDFHeaderParser.extract($0)?.fullBody }
        check("a resume writes its missing outputs from the saved readings and files them",
              filed.count == 2 && filed.allSatisfy { OutputFileSafety.hasCatalogueIdentity(at: $0) }
                && filedText.contains { $0.contains("DEFERRED PAGE 10 READING") }
                && filedText.contains { $0.contains("DEFERRED PAGE 11 READING") }
                && resumed.deferredOutputs.isEmpty && OCRProcessor.savedCatalogueRun() == nil
                && !fm.fileExists(atPath: manifest.path),
              "\(filed.map(\.path)) — \(resumed.statusMessage)")
        let resumedLinkCount = resumed.outputURLMap[notePage].flatMap {
            try? TextLayerTestDriver.linkAnnotations(in: $0).count
        }
        check("S-088 a deferred resume honors the saved switch-off snapshot",
              resumedLinkCount == 0, "\(String(describing: resumedLinkCount)) /Link annotations")

        // 7. S-056: an output still held after three write passes fails its job and records failedFiles.
        let s56Out = root.appendingPathComponent("s56", isDirectory: true)
        let s56Missing = s56Out.appendingPathComponent("gone", isDirectory: true).appendingPathComponent("s056.pdf")
        let s56 = OCRProcessor()
        s56.jobs = [OCRJob(sourceURL: pages[0])]
        s56.jobs[0].result = reading(0)
        s56.jobs[0].status = .succeeded
        s56.outputURLMap[pages[0]] = s56Missing
        let s56Req = s56.outputWriteRequest(imageURL: pages[0], source: pages[0], outputURL: s56Missing,
                                            result: reading(0), model: model, runConfig: config)
        s56.deferredOutputs[s56Missing] = DeferredOutput(request: s56Req)
        var s56Passes = 0
        OCRProcessor.deferredWritePassHook = { proc in
            s56Passes += 1
            proc.deferredOutputs[s56Missing] = DeferredOutput(request: s56Req)
        }
        await s56.materializeDeferredOutputs()
        OCRProcessor.deferredWritePassHook = nil
        check("S-056: a held output still held after three passes fails its job and records failedFiles",
              s56Passes == 3 && s56.outputURLMap[pages[0]] == nil && s56.deferredOutputs.isEmpty
                && s56.jobs[0].status == .failed && s56.jobs[0].result?.errorCode == "pdf_write_failed"
                && !s56.failedFiles.isEmpty && !fm.fileExists(atPath: s56Missing.path),
              "passes=\(s56Passes) status=\(s56.jobs[0].status) err=\(s56.jobs[0].result?.errorCode ?? "nil") failed=\(s56.failedFiles.count)")

        // 8. S-057: standalone retryOne uses the run's frozen keepPreservationCopies, not the live general layer.
        let s57Page = input.appendingPathComponent("s57-text.jpg")
        let s57ImageOK = makeTextJPEG(s57Page, text: "ARCHIVE SUITE S057 TEST 1954")
        let s57OutOff = root.appendingPathComponent("s57-off", isDirectory: true)
        let s57OutOn = root.appendingPathComponent("s57-on", isDirectory: true)
        try? fm.createDirectory(at: s57OutOff, withIntermediateDirectories: true)
        try? fm.createDirectory(at: s57OutOn, withIntermediateDirectories: true)
        let prevPreservation = SettingsLayerStore.shared.keepsPreservationCopies
        defer { _ = SettingsLayerStore.shared.setGeneral(.keepPreservationCopies, .bool(prevPreservation), source: .setByUser(Date())) }
        // Case A: run had keepPreservationCopies=false, live setting is now true -> no Preservation Copy.
        _ = SettingsLayerStore.shared.setGeneral(.keepPreservationCopies, .bool(true), source: .setByUser(Date()))
        var s57ConfigOff = config
        s57ConfigOff.provider = .appleVision
        s57ConfigOff.model = model
        s57ConfigOff.keepPreservationCopies = false
        let s57Off = OCRProcessor()
        s57Off.taggingMode = .none
        s57Off.rotationMode = .off
        s57Off.jobs = [OCRJob(sourceURL: s57Page)]
        s57Off.activeRunConfig = s57ConfigOff
        let s57OffOK = await s57Off.retryOne(index: 0, outputDirectory: s57OutOff, runConfig: s57ConfigOff)
        let s57OffHasPres = (try? fm.contentsOfDirectory(atPath: s57OutOff.appendingPathComponent("Preservation").path))?.isEmpty == false
        try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
        // Case B: run had keepPreservationCopies=true, live setting is now false -> Preservation Copy written.
        _ = SettingsLayerStore.shared.setGeneral(.keepPreservationCopies, .bool(false), source: .setByUser(Date()))
        var s57ConfigOn = s57ConfigOff
        s57ConfigOn.keepPreservationCopies = true
        let s57On = OCRProcessor()
        s57On.taggingMode = .none
        s57On.rotationMode = .off
        s57On.jobs = [OCRJob(sourceURL: s57Page)]
        s57On.activeRunConfig = s57ConfigOn
        let s57OnOK = await s57On.retryOne(index: 0, outputDirectory: s57OutOn, runConfig: s57ConfigOn)
        let s57OnHasPres = (try? fm.contentsOfDirectory(atPath: s57OutOn.appendingPathComponent("Preservation").path))?.isEmpty == false
        try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
        check("S-057: standalone retryOne honours runConfig.keepPreservationCopies over live general setting",
              s57ImageOK && s57OffOK && !s57OffHasPres && s57OnOK && s57OnHasPres,
              "img=\(s57ImageOK) offOK=\(s57OffOK) offPres=\(s57OffHasPres) onOK=\(s57OnOK) onPres=\(s57OnHasPres)")

        // 9. W49.proc-table-csv-verify (S-084, S-085): with Export tables as CSV on, each filed PDF whose reading holds
        // a table has its CSV beside it in the output folder: on a held write, on a resume rebuild and for a merged
        // document (one CSV, the per-page ones not filed). A failed CSV write is named in the run's summary.
        let csvOn = ResolvedSettingsSnapshot(
            runID: UUID(), resolvedAt: Date(), collectionID: nil, projectID: nil, projectName: nil, macMemoryGB: 16,
            values: [SettingsKey.exportTablesAsCSV.rawValue: ResolvedSetting(
                value: .bool(true), layer: .general, source: nil, layerName: nil)])
        func table(_ n: Int, _ classification: DocumentClassification = .documentStart) -> OCRResult {
            OCRResult(text: "Ledger \(n)\n\n| Item | Amount |\n| --- | --- |\n| Paper \(n) | \(n)0 |\n| Ink \(n) | \(n)5 |",
                      classification: classification, errorMessage: nil, errorCode: nil)
        }
        func csvs(in folder: URL) -> [String] {
            let all = fm.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            return all.filter { $0.pathExtension == "csv" }.map(\.lastPathComponent).sorted()
        }
        func csvText(beside pdf: URL?) -> String? {
            pdf.flatMap { try? String(contentsOf: $0.deletingPathExtension().appendingPathExtension("csv"), encoding: .utf8) }
        }
        func endRun(_ processor: OCRProcessor) {
            processor.catalogueRunLease = nil
            try? fm.removeItem(at: manifest)
            try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
        }

        // A held write, filed: the CSV is filed beside its PDF, not left in the working folder.
        let csvHeldOut = root.appendingPathComponent("csv-held", isDirectory: true)
        try? fm.createDirectory(at: csvHeldOut, withIntermediateDirectories: true)
        let ch = OCRProcessor()
        ch.taggingMode = .none
        ch.rotationMode = .off
        ch.activeResolvedSettings = csvOn
        let csvPages = Array(pages[0...1])
        if await ch.beginCatalogueRun(outputRoot: csvHeldOut, sources: csvPages),
           let csvRun = pendingRun(ch, files: csvPages, output: csvHeldOut, settings: csvOn) {
            ch.activePendingRun = csvRun
            ch.jobs = csvPages.map { OCRJob(sourceURL: $0) }
            ch.defersOutputWrites = true
            for i in 0..<2 {
                _ = await ch.handleOCRResult(table(i + 1), index: i, jobID: ch.jobs[i].id, url: csvPages[i], model: model,
                                             outputDirectory: csvHeldOut, runConfig: config)
            }
            // The second page's CSV cannot be written: a folder holds its name in the working folder.
            let blocked = ch.outputURLMap[csvPages[1]]?.deletingPathExtension().appendingPathExtension("csv")
            if let blocked { try? fm.createDirectory(at: blocked, withIntermediateDirectories: true) }
            await ch.materializeDeferredOutputs()
            let moves = await ch.finishCatalogueRun(organizing: false, preOCRed: false, exportingImages: false,
                                                    stampsUnread: false)
            let filed = moves?.values.first { $0.lastPathComponent == "p01.pdf" }
            check("S-084: a held write's table CSV is filed beside its PDF in the output folder",
                  csvText(beside: filed) == "Item,Amount\nPaper 1,10\nInk 1,15\n" && csvs(in: csvHeldOut) == ["p01.csv"],
                  "\(csvs(in: csvHeldOut)) — \(ch.statusMessage)")
            check("S-085: a table CSV that cannot be written is named in the run's summary, and its PDF is still filed",
                  ch.tableCSVFailures.map(\.name) == ["p02.jpg"] && moves?.count == 2
                    && OCRProcessor.tableCSVSuffix(ch.tableCSVFailures).contains("p02.jpg"),
                  "\(ch.tableCSVFailures) — \(String(describing: moves))")
        } else {
            check("S-084: the CSV run is set up in scratch", false)
        }
        endRun(ch)

        // A resume rebuilds its missing output with its CSV.
        let csvResumeOut = root.appendingPathComponent("csv-resume", isDirectory: true)
        try? fm.createDirectory(at: csvResumeOut, withIntermediateDirectories: true)
        let cb = OCRProcessor()
        cb.taggingMode = .none
        cb.rotationMode = .off
        cb.activeResolvedSettings = csvOn
        if await cb.beginCatalogueRun(outputRoot: csvResumeOut, sources: [pages[2]]),
           let working = cb.catalogueRun?.workingRoot,
           pendingRun(cb, files: [pages[2]], output: csvResumeOut, completed: ["0": table(3)],
                      paths: ["0": working.appendingPathComponent("p03.pdf").path], settings: csvOn) != nil {
            cb.catalogueRunLease = nil
            let cr = OCRProcessor()
            await cr.resumeRun(apiKey: "")
            check("S-085: a resume rebuild writes the table CSV and files it",
                  csvText(beside: cr.outputURLMap[pages[2]]) == "Item,Amount\nPaper 3,30\nInk 3,35\n"
                    && csvs(in: csvResumeOut) == ["p03.csv"],
                  "\(csvs(in: csvResumeOut)) — \(cr.statusMessage)")
        } else {
            check("S-085: the CSV resume is set up in scratch", false)
        }
        endRun(cb)

        // A merged document: one CSV for the filed PDF, holding each page's rows; no per-page CSV is filed.
        let csvMergeOut = root.appendingPathComponent("csv-merge", isDirectory: true)
        try? fm.createDirectory(at: csvMergeOut, withIntermediateDirectories: true)
        let cm = OCRProcessor()
        cm.taggingMode = .none
        cm.rotationMode = .off
        cm.activeResolvedSettings = csvOn
        let csvPair = Array(pages[2...3])
        if await cm.beginCatalogueRun(outputRoot: csvMergeOut, sources: csvPair),
           let csvMergeRun = pendingRun(cm, files: csvPair, output: csvMergeOut, settings: csvOn) {
            cm.activePendingRun = csvMergeRun
            cm.jobs = csvPair.map { OCRJob(sourceURL: $0) }
            cm.defersOutputWrites = true
            for i in 0..<2 {
                _ = await cm.handleOCRResult(table(i + 3, i == 0 ? .documentStart : .documentContinuation), index: i,
                                             jobID: cm.jobs[i].id, url: csvPair[i], model: model,
                                             outputDirectory: csvMergeOut, runConfig: config)
            }
            await cm.materializeDeferredOutputs()
            await cm.performDocumentMerging(files: csvPair, outputDirectory: csvMergeOut, runConfig: config)
            let moves = await cm.finishCatalogueRun(organizing: false, preOCRed: false, exportingImages: false,
                                                    stampsUnread: false)
            check("S-085: a merged document gets one CSV with every page's rows, and no per-page CSV is filed",
                  moves?.count == 1
                    && csvText(beside: moves?.values.first) == "Item,Amount\nPaper 3,30\nInk 3,35\nPaper 4,40\nInk 4,45\n"
                    && csvs(in: csvMergeOut).count == 1,
                  "\(csvs(in: csvMergeOut)) — \(cm.statusMessage)")
        } else {
            check("S-085: the CSV merge is set up in scratch", false)
        }
        endRun(cm)

        // Outside a catalogue run, a merge reads and retires only the CSVs this run wrote: a file of a page CSV's name
        // that was already in the output folder is neither copied into the merged CSV nor removed.
        let csvPlainOut = root.appendingPathComponent("csv-plain", isDirectory: true)
        try? fm.createDirectory(at: csvPlainOut, withIntermediateDirectories: true)
        let userCSV = csvPlainOut.appendingPathComponent("p03.csv")
        try? Data("Mine,Not the app's\n".utf8).write(to: userCSV)
        let cp = OCRProcessor()
        cp.taggingMode = .none
        cp.rotationMode = .off
        cp.activeResolvedSettings = csvOn
        cp.jobs = csvPair.map { OCRJob(sourceURL: $0) }
        let plainReadings = [OCRResult(text: "Ledger 3, no table on this page", classification: .documentStart,
                                       errorMessage: nil, errorCode: nil), table(4, .documentContinuation)]
        for i in 0..<2 {
            _ = await cp.handleOCRResult(plainReadings[i], index: i, jobID: cp.jobs[i].id, url: csvPair[i], model: model,
                                         outputDirectory: csvPlainOut, runConfig: config)
        }
        let plainParts = csvPair.compactMap { cp.outputURLMap[$0] }
        await cp.performDocumentMerging(files: csvPair, outputDirectory: csvPlainOut, runConfig: config)
        let plainMerged = cp.outputURLMap[csvPair[0]]
        check("a merge outside a catalogue run neither reads nor removes a CSV it did not write",
              plainParts.map(\.lastPathComponent) == ["p03.pdf", "p04.pdf"] && plainMerged != nil
                && !plainParts.contains { $0 == plainMerged }
                && (try? String(contentsOf: userCSV, encoding: .utf8)) == "Mine,Not the app's\n"
                && csvText(beside: plainMerged) == "Item,Amount\nPaper 4,40\nInk 4,45\n"
                && csvs(in: csvPlainOut) == ["p03.csv", "p03_merged.csv"],
              "\(plainParts.map(\.lastPathComponent)) → \(plainMerged?.lastPathComponent ?? "nil"); \(csvs(in: csvPlainOut))"
                + " — \(cp.statusMessage)")

        // S-268: Refusing one owned page CSV read during merge must NOT write a partial merged CSV, must NOT delete
        // any component page CSV, and must record the read failure in tableCSVFailures.
        let csvS268FailOut = root.appendingPathComponent("csv-s268-fail", isDirectory: true)
        try? fm.createDirectory(at: csvS268FailOut, withIntermediateDirectories: true)
        let cFail = OCRProcessor()
        cFail.taggingMode = .none
        cFail.rotationMode = .off
        cFail.activeResolvedSettings = csvOn
        cFail.jobs = csvPair.map { OCRJob(sourceURL: $0) }
        for i in 0..<2 {
            _ = await cFail.handleOCRResult(table(i + 3, i == 0 ? .documentStart : .documentContinuation),
                                            index: i, jobID: cFail.jobs[i].id, url: csvPair[i], model: model,
                                            outputDirectory: csvS268FailOut, runConfig: config)
        }
        let s268CSV3 = csvS268FailOut.appendingPathComponent("p03.csv")
        let s268CSV4 = csvS268FailOut.appendingPathComponent("p04.csv")
        let s268CSV3Bytes = try? Data(contentsOf: s268CSV3)
        let s268CSV4Bytes = try? Data(contentsOf: s268CSV4)
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: s268CSV4.path)
        await cFail.performDocumentMerging(files: csvPair, outputDirectory: csvS268FailOut, runConfig: config)
        if fm.fileExists(atPath: s268CSV4.path) {
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: s268CSV4.path)
        }
        let s268MergedPDF = cFail.outputURLMap[csvPair[0]]
        check("S-268: an unreadable page CSV preserves all component CSVs, writes no partial merged CSV, and records failure",
              s268MergedPDF != nil
                && csvText(beside: s268MergedPDF) == nil
                && s268CSV3Bytes != nil && (try? Data(contentsOf: s268CSV3)) == s268CSV3Bytes
                && s268CSV4Bytes != nil && (try? Data(contentsOf: s268CSV4)) == s268CSV4Bytes
                && cFail.tableCSVFailures.map(\.name) == ["p03.jpg"]
                && OCRProcessor.tableCSVSuffix(cFail.tableCSVFailures).contains("p03.jpg"),
              "csvs=\(csvs(in: csvS268FailOut)) failures=\(cFail.tableCSVFailures) merged=\(String(describing: csvText(beside: s268MergedPDF)))")

        // S-268 controls: (1) complete merge outside a catalogue run combines both pages and retires component CSVs;
        // (2) inside a catalogue run, a page that legitimately generated no table does not trigger a read failure.
        let csvS268CompleteOut = root.appendingPathComponent("csv-s268-complete", isDirectory: true)
        try? fm.createDirectory(at: csvS268CompleteOut, withIntermediateDirectories: true)
        let cComplete = OCRProcessor()
        cComplete.taggingMode = .none
        cComplete.rotationMode = .off
        cComplete.activeResolvedSettings = csvOn
        cComplete.jobs = csvPair.map { OCRJob(sourceURL: $0) }
        for i in 0..<2 {
            _ = await cComplete.handleOCRResult(table(i + 3, i == 0 ? .documentStart : .documentContinuation),
                                                index: i, jobID: cComplete.jobs[i].id, url: csvPair[i], model: model,
                                                outputDirectory: csvS268CompleteOut, runConfig: config)
        }
        await cComplete.performDocumentMerging(files: csvPair, outputDirectory: csvS268CompleteOut, runConfig: config)
        let completeMerged = cComplete.outputURLMap[csvPair[0]]
        check("S-268 control: complete merge combines both pages' rows and retires component CSVs cleanly",
              csvText(beside: completeMerged) == "Item,Amount\nPaper 3,30\nInk 3,35\nPaper 4,40\nInk 4,45\n"
                && csvs(in: csvS268CompleteOut) == ["p03_merged.csv"]
                && cComplete.tableCSVFailures.isEmpty,
              "csvs=\(csvs(in: csvS268CompleteOut)) failures=\(cComplete.tableCSVFailures)")

        let csvS268NoTableOut = root.appendingPathComponent("csv-s268-notable", isDirectory: true)
        try? fm.createDirectory(at: csvS268NoTableOut, withIntermediateDirectories: true)
        let cNoTable = OCRProcessor()
        cNoTable.taggingMode = .none
        cNoTable.rotationMode = .off
        cNoTable.activeResolvedSettings = csvOn
        if await cNoTable.beginCatalogueRun(outputRoot: csvS268NoTableOut, sources: csvPair),
           let noTableRun = pendingRun(cNoTable, files: csvPair, output: csvS268NoTableOut, settings: csvOn) {
            cNoTable.activePendingRun = noTableRun
            cNoTable.jobs = csvPair.map { OCRJob(sourceURL: $0) }
            cNoTable.defersOutputWrites = true
            let noTableReadings = [OCRResult(text: "Page 3 has no table.", classification: .documentStart,
                                             errorMessage: nil, errorCode: nil),
                                   table(4, .documentContinuation)]
            for i in 0..<2 {
                _ = await cNoTable.handleOCRResult(noTableReadings[i], index: i, jobID: cNoTable.jobs[i].id,
                                                   url: csvPair[i], model: model, outputDirectory: csvS268NoTableOut,
                                                   runConfig: config)
            }
            await cNoTable.materializeDeferredOutputs()
            await cNoTable.performDocumentMerging(files: csvPair, outputDirectory: csvS268NoTableOut, runConfig: config)
            let moves = await cNoTable.finishCatalogueRun(organizing: false, preOCRed: false, exportingImages: false,
                                                          stampsUnread: false)
            check("S-268 control: catalogue merge with a legitimate no-table page succeeds without false warning",
                  moves?.count == 1
                    && csvText(beside: moves?.values.first) == "Item,Amount\nPaper 4,40\nInk 4,45\n"
                    && cNoTable.tableCSVFailures.isEmpty,
                  "csvs=\(csvs(in: csvS268NoTableOut)) failures=\(cNoTable.tableCSVFailures)")
        } else {
            check("S-268 control: catalogue merge with a legitimate no-table page succeeds without false warning", false)
        }
        endRun(cNoTable)

        // S-116: use real note scans and catalogue filing on both exits that keep components.
        let notePair = [notePage, input.appendingPathComponent("notes-sibling.jpg")]
        do {
            try fm.copyItem(at: notePage, to: notePair[1])
        } catch {
            finish(results + ["FAIL: S-116 could not copy the note fixture — \(error)"])
            return
        }
        let previousLogSetting = UserDefaults.standard.object(forKey: DefaultsKeys.writeLogFile)
        UserDefaults.standard.set(true, forKey: DefaultsKeys.writeLogFile)
        let previousTextLayerTest = ProcessInfo.processInfo.environment["TEXTLAYER_TEST"]
        setenv("TEXTLAYER_TEST", "1", 1)   // Reuse the headless completion-notification guard.
        for (scenario, missingSibling, failTagWrite, linkNotes) in [
            ("merged", false, false, true),
            ("tag throw", false, true, true),
            ("missing sibling", true, false, true),
            ("switch off", true, false, false),
        ] {
            let notesOut = root.appendingPathComponent("s116-\(scenario)", isDirectory: true)
            let processor = OCRProcessor()
            defer { endRun(processor) }
            var notesConfig = config
            notesConfig.mergeDocuments = true
            notesConfig.taggingMode = .none
            processor.activeRunConfig = notesConfig
            processor.mergeDocuments = true
            processor.taggingMode = .none
            processor.rotationMode = .off
            let settings = ResolvedSettingsSnapshot(
                runID: UUID(), resolvedAt: Date(), collectionID: nil, projectID: nil, projectName: nil, macMemoryGB: 16,
                values: [SettingsKey.linkPrintedNotes.rawValue: ResolvedSetting(value: .bool(linkNotes), layer: .general)])
            processor.activeResolvedSettings = settings
            try? fm.createDirectory(at: notesOut, withIntermediateDirectories: true)
            guard await processor.beginCatalogueRun(outputRoot: notesOut, sources: notePair),
                  let run = pendingRun(processor, files: notePair, output: notesOut, settings: settings),
                  let workingRoot = processor.catalogueRun?.workingRoot else {
                check("S-116 \(scenario): catalogue and journal are ready", false, processor.statusMessage)
                continue
            }
            processor.activePendingRun = run
            processor.jobs = notePair.map { OCRJob(sourceURL: $0) }
            processor.defersOutputWrites = true
            let text = TextLayerTestDriver.printedNoteText.joined(separator: "\n")
            for (index, source) in notePair.enumerated() {
                let reading = OCRResult(text: text, classification: index == 0 ? .documentStart : .documentContinuation,
                                        errorMessage: nil, errorCode: nil)
                _ = await processor.handleOCRResult(reading, index: index, jobID: processor.jobs[index].id, url: source,
                                                    model: model, outputDirectory: notesOut, runConfig: notesConfig)
            }
            processor.rebuildSegments(files: notePair)
            guard let sibling = processor.outputURLMap[notePair[1]],
                  let heldSibling = processor.deferredOutputs[sibling],
                  processor.deferredOutputs.count == 2,
                  processor.multiPageSegmentsForMerge(files: notePair).map(\.pdfURLs) == [notePair] else {
                check("S-116 \(scenario): both held pages are in the planned merge", false)
                continue
            }
            if missingSibling {
                // Let the production writer fail and unmap this sibling while the planned segment still has both sources.
                let unavailable = workingRoot.appendingPathComponent("absent-folder/notes-sibling.pdf")
                processor.deferredOutputs[sibling] = nil
                processor.outputURLMap[notePair[1]] = unavailable
                processor.deferredOutputs[unavailable] = DeferredOutput(request: processor.outputWriteRequest(
                    imageURL: notePair[1], source: notePair[1], outputURL: unavailable, result: heldSibling.request.result,
                    model: model, runConfig: notesConfig))
            }
            await processor.materializeDeferredOutputs()
            let componentURLs = notePair.compactMap { processor.outputURLMap[$0] }
            check("S-116 \(scenario): expected components are written before merge",
                  componentURLs.count == (missingSibling ? 1 : 2)
                    && componentURLs.allSatisfy { (try? TextLayerTestDriver.linkAnnotations(in: $0).count) == 0 })
            var tagWriteAttempts = 0
            if failTagWrite { processor.jobs[0].appliedTags = ["Alpha"] }
            await processor.performDocumentMerging(files: notePair, outputDirectory: notesOut, runConfig: notesConfig,
                                                   tagWriter: { _, _ in
                tagWriteAttempts += 1
                throw CocoaError(.fileWriteNoPermission)
            })
            let mergeStatus = processor.statusMessage
            let merged = !missingSibling && !failTagWrite
            check("S-116 \(scenario): merge reaches the intended exit",
                  tagWriteAttempts == (failTagWrite ? 1 : 0)
                    && mergeStatus.hasPrefix(failTagWrite ? "Failed to merge" : merged ? "Merged document" : "Merging"),
                  mergeStatus)

            await processor.completeRun(.init(outputDirectory: notesOut, enableTagging: false,
                                              enableCollectionSegmentation: false, preOCRed: false,
                                              exportingImages: false, stampsUnread: false))
            let filed = notePair.compactMap { processor.outputURLMap[$0] }
            var seen = Set<URL>()
            let distinct = filed.filter { seen.insert($0).inserted }
            let links = distinct.map { try? TextLayerTestDriver.linkAnnotations(in: $0).count }
            let logURL = (try? fm.contentsOfDirectory(at: notesOut, includingPropertiesForKeys: nil))?.first {
                $0.lastPathComponent.hasPrefix("ArchiveProcessor_Log_")
            }
            let log = logURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            let statusWarns = processor.statusMessage.contains("Printed note links")
            let logWarns = log.contains("printed note links")
            let filedNames = distinct.map(\.lastPathComponent)
            let expectedComponents = componentURLs.map(\.lastPathComponent)
            let finalStatus = processor.statusMessage
            let logSummary = log.components(separatedBy: "\n").filter {
                $0.contains("printed note links") || $0.contains("assembled for note linking")
            }
            results.append("INFO: S-116 \(scenario): \(filedNames), links \(links), final status \(finalStatus), log \(logSummary)")
            check("S-116 \(scenario): expected PDFs and their records are filed and the run log exists",
                  !log.isEmpty && distinct.count == (failTagWrite ? 2 : 1)
                    && distinct.allSatisfy { OutputFileSafety.isFiledCatalogue(at: $0) }
                    && (merged ? filed.count == 2 && filedNames.first?.hasSuffix("_merged.pdf") == true
                               : filedNames == expectedComponents))
            if merged {
                let mergedPDF = distinct.first.flatMap { PDFDocument(url: $0) }
                let samePageLinks = mergedPDF.map { document in
                    (0..<document.pageCount).filter { index in
                        document.page(at: index)?.annotations.contains { annotation in
                            let target = annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination
                            return annotation.type == "Link" && target?.page.map(document.index(for:)) == index
                        } == true
                    }.count
                }
                check("S-116 merged: both note-bearing pages contribute links without a warning",
                      samePageLinks == 2 && !statusWarns && !logWarns, "linked scans: \(samePageLinks ?? 0)")
            } else if linkNotes {
                let reportsMissingLinks = statusWarns && logWarns && notePair.prefix(filed.count).allSatisfy {
                    finalStatus.contains($0.lastPathComponent) && log.contains($0.lastPathComponent)
                }
                check("S-116 \(scenario): filed components have links or a final warning in status and run log",
                      links.allSatisfy { ($0 ?? 0) > 0 } || reportsMissingLinks,
                      "links \(links) — \(finalStatus) — log warning: \(logWarns)")
            } else {
                check("S-116 switch off: no links or note-link warning", links == [0] && !statusWarns && !logWarns)
            }
        }
        UserDefaults.standard.set(previousLogSetting, forKey: DefaultsKeys.writeLogFile)
        do {
            results += try await regeneratedNoteLinkChecks(in: root, config: config, model: model)
        } catch {
            results.append("FAIL: S-103 scratch run — \(error.localizedDescription)")
        }
        if let previousTextLayerTest { setenv("TEXTLAYER_TEST", previousTextLayerTest, 1) }
        else { unsetenv("TEXTLAYER_TEST") }
        await LocalPipelineFlowContract.run(check: check)
        finish(results)
    }

    private static func regeneratedNoteLinkChecks(in root: URL, config: SessionProcessingConfig,
                                                  model: LLMModel) async throws -> [String] {
        let fm = FileManager.default
        let work = root.appendingPathComponent("regenerated-links")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let pages = ["body", "chapter", "endnotes"].map { work.appendingPathComponent($0 + ".jpg") }
        let noteIndex = 1
        let texts = [
            ["An unrelated sentence continues the text."],
            ["Chapter One"] + TextLayerTestDriver.printedNoteText,
            ["Endnotes", "Notes to Chapter One",
             "1. Another source for the same reference number.",
             "2. A second competing source in the backmatter."]
        ]
        let baselines = [[680], [940, 840, 760, 680, 215, 165], [930, 830, 725, 675]]
        for (index, page) in pages.enumerated() {
            // Small raised digits give both sides of the link hit box the same fractional offset
            // when qpdf serializes its rectangle to six decimal places.
            _ = try TextLayerTestDriver.drawPrintedNotes(to: page, text: texts[index], baselines: baselines[index],
                                                        bodyFontSize: 44)
        }
        // Scanned note evidence comes from the page image. The saved transcription is deliberately
        // too sparse to place as a searchable image layer, so the comparison isolates link annotations.
        let readings = pages.indices.map { index in
            OCRResult(text: "Fixture transcription for page \(index + 1).",
                      classification: index == 0 ? .documentStart : .documentContinuation,
                      errorMessage: nil, errorCode: nil)
        }
        let settings = ResolvedSettingsSnapshot(
            runID: UUID(), resolvedAt: Date(), collectionID: nil, projectID: nil, projectName: nil, macMemoryGB: 16,
            values: [SettingsKey.linkPrintedNotes.rawValue: ResolvedSetting(value: .bool(true), layer: .general)])
        var config = config
        config.mergeDocuments = true
        config.taggingMode = .none
        config.pdfImageMB = 0
        config.textColumns = 1
        config.outputImageFile = false
        let generator = PDFGenerator()
        var results: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            results.append("\(ok ? "PASS" : "FAIL"): S-103 \(name) \(detail)")
        }
        func destinations(_ url: URL, pages expectedPages: Int) throws -> [String] {
            guard let doc = PDFDocument(url: url), doc.pageCount == expectedPages else {
                throw PDFError.sourceUnreadable(url)
            }
            return (0..<doc.pageCount).flatMap { index in
                (doc.page(at: index)?.annotations ?? []).filter { $0.type == "Link" }.map { annotation in
                    let destination = annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination
                    let target = destination?.page.map(doc.index(for:))
                    return "\(index)->\(target.map(String.init) ?? "missing")"
                }
            }
        }
        let cleanParts = try pages.enumerated().map { index, page in
            let out = work.appendingPathComponent("clean-\(index).pdf")
            _ = try generator.generateOutput(imageURL: page, result: readings[index], model: model, outputURL: out,
                                             textLayer: nil, linkPrintedNotes: false)
            return out
        }
        try check("control parts were never linked", cleanParts.allSatisfy { try destinations($0, pages: 2).isEmpty })
        let control = work.appendingPathComponent("clean-merge.pdf")
        let report = try generator.mergeDocumentPDFs(sourcePDFs: cleanParts, outputURL: control, linkPrintedNotes: true)
        let expected = try destinations(control, pages: 6)
        check("whole-document control abstains on the competing notes", expected.isEmpty && !report.hasWarning,
              "\(expected), \(report)")
        let footnote = work.appendingPathComponent("footnote-only.pdf")
        _ = try generator.generateOutput(imageURL: pages[noteIndex], result: readings[noteIndex], model: model, outputURL: footnote,
                                         textLayer: nil, linkPrintedNotes: true)
        let local = try destinations(footnote, pages: 2)
        check("standalone control links to the local note", !local.isEmpty && local.allSatisfy { $0 == "0->0" }, "\(local)")

        let singleton = work.appendingPathComponent("singleton.jpg")
        try fm.copyItem(at: pages[noteIndex], to: singleton)
        let reviewPages = pages + [singleton]
        for manual in [false, true] {
            let route = manual ? "Segment & Tag rotation" : "rotation review"
            let output = work.appendingPathComponent(manual ? "manual" : "rotation")
            try fm.createDirectory(at: output, withIntermediateDirectories: true)
            let processor = OCRProcessor()
            processor.activeResolvedSettings = settings
            processor.activeRunConfig = config
            processor.currentModel = model
            processor.jobs = zip(reviewPages, readings + [readings[noteIndex]]).enumerated().map { index, pair in
                var job = OCRJob(sourceURL: pair.0)
                job.status = .succeeded
                // Before either review, the classification would make each page its own document.
                // Only after a turn does the user confirm that these pages belong together.
                job.classification = .documentStart
                let turned = index == noteIndex || pair.0 == singleton
                job.result = pair.1.with(classification: .documentStart, rotationDegrees: turned ? 180 : 0)
                return job
            }
            for (index, page) in reviewPages.enumerated() {
                guard let reading = processor.jobs[index].result else { throw PDFError.sourceUnreadable(page) }
                let component = output.appendingPathComponent("part-\(index).pdf")
                _ = try generator.generateOutput(imageURL: page, result: reading, model: model, outputURL: component,
                                                 textLayer: nil, linkPrintedNotes: false)
                processor.outputURLMap[page] = component
            }
            guard let noteOutput = processor.outputURLMap[pages[noteIndex]] else {
                throw PDFError.sourceUnreadable(pages[noteIndex])
            }
            let original = try Data(contentsOf: noteOutput)
            if manual {
                let review = Task {
                    await processor.performManualSegmentAndTag(autoDate: false, provider: .appleVision, model: model,
                                                               thinkingLevel: nil, apiKey: "", outputDirectory: output,
                                                               preOCRed: false, files: reviewPages, runConfig: config)
                }
                while processor.manualSegContinuation == nil { await Task.yield() }
                processor.manualSegImages[noteIndex].rotationDegrees = 0
                processor.manualSegImages[pages.count].rotationDegrees = 0
                processor.manualSegFocus = pages.count - 1
                processor.manualSegEndAndTag()
                let acceptedGroup = processor.manualSegCommitPendingSegment() != nil
                processor.manualSegEndAndTag()
                if acceptedGroup && processor.manualSegCommitPendingSegment() != nil && processor.manualSegCanFinish {
                    processor.confirmManualSegTag()
                } else {
                    review.cancel()
                    processor.manualSegContinuation?.resume()
                    processor.manualSegContinuation = nil
                }
                check("\(route) was accepted", await review.value)
            } else {
                let review = Task { await processor.showRotationReview(files: reviewPages, runConfig: config) }
                while processor.documentReviewContinuation == nil { await Task.yield() }
                processor.documentReviewItems[noteIndex].rotationDegrees = 0
                processor.documentReviewItems[pages.count].rotationDegrees = 0
                processor.confirmDocumentReview()
                await review.value
                for index in 1..<pages.count {
                    processor.updateClassification(at: index, to: .documentContinuation, runConfig: config)
                }
            }
            try check("\(route) regenerated the turned page",
                      processor.jobs[noteIndex].result?.rotationDegrees == 0 && Data(contentsOf: noteOutput) != original)
            let componentLinks = try destinations(noteOutput, pages: 2)
            if let standalone = processor.outputURLMap[singleton] {
                _ = processor.tagOutput(["Scratch Review"], at: standalone, source: singleton, stampUnread: false)
            }
            await processor.performDocumentMerging(files: reviewPages, outputDirectory: output, runConfig: config)
            guard let merged = processor.outputURLMap[pages[0]],
                  pages.allSatisfy({ processor.outputURLMap[$0] == merged }) else {
                check("\(route) assembled all three pages", false, "\(processor.statusMessage), component \(componentLinks)")
                continue
            }
            let actual = try destinations(merged, pages: 6)
            check("\(route) matches the never-linked merge", actual == expected,
                  "component \(componentLinks), merged \(actual), control \(expected)")
            if let standalone = processor.outputURLMap[singleton] {
                let links = try destinations(standalone, pages: 2)
                check("\(route) gives the standalone PDF its local link",
                      !links.isEmpty && links.allSatisfy { $0 == "0->0" }, "\(links)")
                try check("\(route) preserves the standalone PDF's Finder tag",
                          MacOSTagger.readTags(from: standalone).contains("Scratch Review"))
            } else {
                check("\(route) kept a separate output for the singleton", false)
            }
        }

        // Only legacy journals can enter the nondeferred branch. Resume the saved readings without OCR or review.
        let resumeOut = work.appendingPathComponent("resume")
        let state = work.appendingPathComponent("state")
        try fm.createDirectory(at: resumeOut, withIntermediateDirectories: true)
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        let testStateKeys = ["ARCHIVEPROC_TEST_STATE_ROOT", "TEXTLAYER_TEST_STATE"]
        let savedState = testStateKeys.map { ($0, ProcessInfo.processInfo.environment[$0]) }
        for key in testStateKeys { setenv(key, state.path, 1) }
        defer {
            for (key, value) in savedState {
                if let value { setenv(key, value, 1) } else { unsetenv(key) }
            }
        }
        let manifest = OCRProcessor.pendingRunURL
        guard manifest.deletingLastPathComponent().standardizedFileURL == state.standardizedFileURL else {
            return results + ["FAIL: S-103 run journal was not redirected into scratch"]
        }
        let defaults = UserDefaults.standard
        let previousArguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = previousArguments
        arguments[DefaultsKeys.mergeDocuments] = true
        arguments[DefaultsKeys.taggingModeRaw] = TaggingMode.none.rawValue
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previousArguments, forName: UserDefaults.argumentDomain) }
        let builder = OCRProcessor()
        guard await builder.beginCatalogueRun(outputRoot: resumeOut, sources: reviewPages),
              let catalogue = builder.catalogueRun else {
            return results + ["FAIL: S-103 resume catalogue was not set up"]
        }
        let paths = pages.indices.map { catalogue.workingRoot.appendingPathComponent("missing-\($0).pdf") }
        let standalone = catalogue.workingRoot.appendingPathComponent("regenerated-singleton.pdf")
        let standaloneReading = readings[noteIndex].with(classification: .documentStart, rotationDegrees: 0)
        let savedReadings = readings + [standaloneReading]
        let savedPaths = paths + [standalone]
        // A previous process wrote this singleton before Stop. Resume must discover its pending
        // note pass from the catalogue journal, even though the derivative already exists.
        try builder.keepRegeneratedNoteLinkWork([standalone])
        _ = try generator.generateOutput(imageURL: singleton, result: standaloneReading, model: model,
                                         outputURL: standalone, textLayer: nil,
                                         catalogueIdentity: builder.catalogueWriteIdentity(for: standalone),
                                         linkPrintedNotes: true, deferNoteLinks: true)
        try check("saved singleton awaits its note pass",
                  OCRProcessor.savedCatalogueRun()?.regeneratedOutputsAwaitingNoteLinks == [standalone]
                      && destinations(standalone, pages: 2).isEmpty)
        var pending = OCRProcessor.PendingRun(
            provider: .appleVision, model: model, thinkingLevel: nil, fileURLs: reviewPages, outputDirectory: resumeOut,
            enableTagging: false, enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, preOCRedInput: true, previousTextCharCount: 0, sendPreviousImage: false,
            customPrompt: nil, startedAt: Date(), gatewayConfig: nil,
            completedResults: Dictionary(uniqueKeysWithValues: zip(reviewPages.indices.map(String.init), savedReadings)),
            runFingerprint: nil, exportOriginals: false, localAgent: nil, runtimeConfig: nil)
        pending.resolvedSettings = settings
        pending.completedOutputPaths = Dictionary(uniqueKeysWithValues: zip(reviewPages.indices.map(String.init), savedPaths.map(\.path)))
        guard OCRProcessor.pendingRunIsSelfConsistent(pending), OCRProcessor._testWritePendingRun(pending, to: manifest),
              paths.allSatisfy({ !fm.fileExists(atPath: $0.path) }) else {
            return results + ["FAIL: S-103 legacy resume journal or missing-output precondition"]
        }
        builder.catalogueRunLease = nil
        let resumed = OCRProcessor()
        var resumeStages: [String] = []
        let status = resumed.$statusMessage.sink { resumeStages.append($0) }
        await resumed.resumeRun(apiKey: "")
        status.cancel()
        check("nondeferred resume rebuilt the missing PDFs", resumeStages.contains("Rebuilding 3 missing PDFs…"))
        if let merged = resumed.outputURLMap[pages[0]], pages.allSatisfy({ resumed.outputURLMap[$0] == merged }) {
            let actual = try destinations(merged, pages: 6)
            check("nondeferred resume matches the never-linked merge", actual == expected,
                  "merged \(actual), control \(expected)")
        } else {
            check("nondeferred resume assembled all three pages", false, resumeStages.joined(separator: " | "))
        }
        if let restored = resumed.outputURLMap[singleton] {
            let links = try destinations(restored, pages: 2)
            check("nondeferred resume finishes the existing singleton's note pass", links == local, "\(links)")
        } else {
            check("nondeferred resume restored the existing singleton PDF", false)
        }
        return results
    }

    private static func checkUncertainRotationReview(
        pages: [URL], output: URL, model: LLMModel, check: (String, Bool, String) -> Void
    ) async {
        let processor = OCRProcessor()
        let config = SessionProcessingConfig(
            provider: .appleVision, model: model, thinkingLevel: .low, apiKey: "",
            taggingMode: .none, rotationMode: .agreement, mergeDocuments: false,
            outputDirectory: output, customOCRPrompt: "", imageScale: 1, tagVocabulary: [],
            gateway: nil, outputImageFile: false, pdfImageMB: 2, exportedImageMB: 3, textColumns: 1)
        processor.jobs = pages.enumerated().map { index, page in
            var job = OCRJob(sourceURL: page)
            var reading = OCRResult(text: "Page", classification: nil, errorMessage: nil, errorCode: nil)
            reading.rotationUnsure = index == 1 || index == 3 ? true : nil
            job.result = reading
            return job
        }
        let plan = PostOCRPlan(
            origin: .fresh, files: pages, outputDirectory: output, runConfig: config, settings: nil,
            text: .init(provider: .appleVision, model: model, thinkingLevel: nil, apiKey: ""),
            enableTagging: false, enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewWholeRun: false, rotationReviewMode: .uncertainOnly, phoneGroupsApply: false)
        let run = Task { await processor.runPostOCRStages(plan) }
        for _ in 0..<200 where processor.documentReviewContinuation == nil { await Task.yield() }
        check("uncertain-only Process Files shows the flagged pages in their original order",
              processor.awaitingDocumentReview && processor.visibleDocumentReviewIndices == [1, 3], "")
        check("rotation review retains the full page list for later review",
              processor.documentReviewItems.map(\.fileURL) == pages, "")
        processor.confirmDocumentReview()
        _ = await run.value

        for index in processor.jobs.indices { processor.jobs[index].result?.rotationUnsure = nil }
        let completed = await processor.runPostOCRStages(plan)
        check("Process Files continues without pausing when every rotation is settled",
              completed && !processor.awaitingDocumentReview, "")
    }

    private static func makeJPEG(_ url: URL, shade: Double) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 32,
                                            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let pixels = bitmap.bitmapData else { return false }
        memset(pixels, Int32(shade * 255), bitmap.bytesPerRow * bitmap.pixelsHigh)
        guard let data = bitmap.representation(using: .jpeg, properties: [:]) else { return false }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func makeTextJPEG(_ url: URL, text: String) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = NSSize(width: 600, height: 160)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 32, weight: .bold),
            .foregroundColor: NSColor.black
        ]
        (text as NSString).draw(at: NSPoint(x: 24, y: 60), withAttributes: attrs)
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.95]) else { return false }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func finish(_ results: [String]) {
        let passed = !results.isEmpty && !results.contains { $0.hasPrefix("FAIL") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let output = ProcessInfo.processInfo.environment["DEFERRED_OUTPUT_TEST_OUT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("archiveprocessor-deferred-output.txt")
        try? Data(report.utf8).write(to: output, options: .atomic)
        NSLog("%@", report)
        exit(passed ? 0 : 1)
    }

    @MainActor
    private enum LocalPipelineFlowContract {
        static func run(check: (String, Bool, String) -> Void) async {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("LocalPipeline-NoBackup-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                for pass in 0...3 {
                    try await exerciseLocalRun(root: root, pass: pass)
                    let outcomes = [
                        "label photos are read before page OCR and reused through review and filing",
                        "renamed matching photos reuse their label readings across runs",
                        "changing one photo reads only that photo again",
                        "turning label reading off keeps collection naming from the page transcript"
                    ]
                    check(outcomes[pass], true, "")
                }
            } catch {
                check("local pipeline label reuse", false, String(describing: error))
            }
            await ContainerLabelGemma.forget()
        }

        private struct Failure: Error, CustomStringConvertible {
            let description: String
        }

        private static func require(_ passed: Bool, _ message: @autoclosure () -> String) throws {
            guard passed else { throw Failure(description: message()) }
        }

        private static func exerciseLocalRun(root: URL, pass: Int) async throws {
            let reviewAllPages = pass == 1
            let readsLabels = pass != 3
            let expectedKinds = pass == 0 ? ["box label", "folder label", "document page", "document page"]
                : pass == 2 ? ["document page"] : []
            let defaults = UserDefaults.standard
            let defaultsToRestore = [DefaultsKeys.segmentationApproach, DefaultsKeys.readContainerLabels].map {
                ($0, defaults.object(forKey: $0))
            }
            defaults.set(SegmentationApproach.gemini.rawValue, forKey: DefaultsKeys.segmentationApproach)
            defaults.set(readsLabels, forKey: DefaultsKeys.readContainerLabels)
            let variables = ["BATCHRESUME_TEST", "ARCHIVEPROC_TEST_STATE_ROOT", "NETWORKSESSION_TEST"]
            let environment = ProcessInfo.processInfo.environment
            setenv("BATCHRESUME_TEST", "1", 1)
            setenv("ARCHIVEPROC_TEST_STATE_ROOT", root.path, 1)
            setenv("NETWORKSESSION_TEST", "1", 1)
            let originalTransport = NetworkSession.testTransport
            let originalList = ContainerLabelGemma.listModels
            let replies = LocalReplies(kinds: expectedKinds, classifyWithOCR: !readsLabels)
            NetworkSession.testTransport = { try await replies.reply(to: $0) }
            ContainerLabelGemma.listModels = { _ in ["gemma3:12b"] }
            await ContainerLabelGemma.forget()
            defer {
                NetworkSession.testTransport = originalTransport
                ContainerLabelGemma.listModels = originalList
                for (key, value) in defaultsToRestore { defaults.set(value, forKey: key) }
                for key in variables {
                    if let value = environment[key] { setenv(key, value, 1) } else { unsetenv(key) }
                }
            }
            guard OCRProcessor.pendingRunURL.deletingLastPathComponent().path == root.path,
                  NetworkSession.testTransportIsActive else {
                throw Failure(description: "The test must use scratch journals and its in-process model replies")
            }

            let output = root.appendingPathComponent("output-\(pass)")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            let files = try (1...4).map { index in
                let url = root.appendingPathComponent("page-\(pass)-\(index).jpg")
                let shade = pass == 2 && index == 4 ? 0.85 : Double(index) / 6
                try require(DeferredOutputContract.makeJPEG(url, shade: shade), "could not create the scratch photo")
                return url
            }
            let processor = OCRProcessor()
            processor.taggingMode = .human
            processor.rotationMode = .off
            processor.mergeDocuments = false
            processor.windowTransportOverride = replies
            let gateway = GatewayConfig(baseURL: "http://127.0.0.1:19377/v1", modelID: "local-ocr",
                                        displayName: "Test reader", localModel: true)
            var stages: [ProcessingStageProgress] = []
            let observation = processor.$stageProgress.compactMap { $0 }.sink { stages.append($0) }
            defer { observation.cancel() }

            let run = Task {
                await processor.startProcessing(files: files, provider: .openai, model: gateway.asLLMModel(),
                                                thinkingLevel: nil, apiKey: "", outputDirectory: output,
                                                batchMode: false, enableTagging: true, datingEnabled: false,
                                                enableCollectionSegmentation: true, confirmCollectionIDs: true,
                                                reviewFreshDocumentSegmentation: false, segmentationContext: .init(),
                                                gatewayConfig: gateway)
            }
            defer {
                if processor.isProcessing || processor.isWaitingForProcessingReview {
                    run.cancel()
                    processor.cancel()
                }
            }
            try await waitFor(processor) { processor.awaitingBoxFolderConfirmation }
            try require(processor.boxFolderConfirmItems.map(\.classification) == [.boxLabel, .folderLabel]
                        && processor.boxFolderConfirmItems.map(\.fileURL) == Array(files.prefix(2)),
                        "locally detected box and folder are offered before segmentation")
            let upfront = await replies.counts
            try require(upfront.ocr == 4 && upfront.labels == expectedKinds.count
                        && upfront.names == (readsLabels ? 0 : 1) && upfront.windows > 0,
                        "pass \(pass) should name the collection from the available reading, got \(upfront)")
            let imageRequests = await replies.imageRequests
            try require(imageRequests == Array(repeating: "label", count: expectedKinds.count)
                        + Array(repeating: "page", count: files.count), "label model calls precede page OCR: \(imageRequests)")
            try require(processor.outputURLMap.values.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) },
                        "the outputs are held until the review decisions are settled")
            try require(processor.stageProgress == nil, "the bar clears while the operator reviews")

            if pass == 0 {
                // The generated JPEGs are blank. Seed one high-confidence proposal to exercise both sections.
                let high = BoxFolderReviewConfidence(detection: 0.95, kindReader: "gemma3:12b", reading: 1)
                try require(high.section == .high && BoxFolderReviewConfidence(detection: 0.95).section == .low,
                            "high confidence requires both signals")
                processor.boxFolderConfirmItems[0].labelProposal = .init(classification: .boxLabel, confidence: high)
                let original = processor.boxFolderConfirmItems[1]
                var edited = original
                edited.classification = .documentStart
                try require(processor.setRetainedWindowLabel(edited), "save the low-confidence correction")
                let decisions = processor.savedPostOCRProgress.boxFolderConfirmation?.reviewDecisions
                try require(decisions?.map(\.section) == [.high, .low]
                            && decisions?.map(\.proposed) == [.boxLabel, .folderLabel]
                            && decisions?.map(\.final) == [.boxLabel, .documentStart],
                            "record the original section and proposal even when the row stops being a label")
                try require(processor.setRetainedWindowLabel(original), "restore the initial folder decision")
            }
            processor.confirmBoxFolderReview()
            try await waitFor(processor) { processor.awaitingFlaggedReview }
            if pass == 0 {
                let decisions = processor.savedPostOCRProgress.boxFolderConfirmation?.reviewDecisions
                try require(decisions?.map(\.section) == [.high, .low]
                            && decisions?.map(\.final) == [.boxLabel, .folderLabel],
                            "the confirmed journal retains both review sections and replaces reverted edits")
                let journal = try Data(contentsOf: OCRProcessor.pendingRunURL)
                let restored = try JSONDecoder().decode(OCRProcessor.PendingRun.self, from: journal)
                try require(restored.postOCRProgress?.boxFolderConfirmation?.reviewDecisions == decisions,
                            "label review decisions survive a reload")
            }
            try require(processor.flaggedGapItems.map(\.id) == [2], "box and folder photos fix adjacent boundaries")
            for (index, item) in processor.flaggedGapItems.enumerated() {
                try require(processor.setFlaggedGapAnswer(.join, for: item, at: index), "saved the flagged answer")
            }
            processor.confirmFlaggedReview(reviewAllPages: reviewAllPages)
            if reviewAllPages {
                try await waitFor(processor) { processor.awaitingDocumentReview }
                try require(processor.documentReviewItems.map(\.classification) ==
                            [.boxLabel, .folderLabel, .documentStart, .documentContinuation],
                            "the skim starts from the accepted labels and boundary answers")
                processor.confirmDocumentReview()
            }
            try await waitFor(processor) { processor.awaitingManualTagging }
            try require(!processor.awaitingDocumentReview, "full-batch review is optional")
            processor.finishManualTagging()
            try await waitFor(processor) { processor.awaitingCollectionConfirmation }
            try require(processor.collectionReviewItems.map(\.collectionName) == ["Example Papers"],
                        "the prefetched collection name is ready")
            try require(processor.jobs.map(\.classification) == [.boxLabel, .folderLabel, .documentStart, .documentContinuation],
                        "the accepted classifications survive to collection naming")
            processor.confirmCollectionReview()
            try await waitFor(processor) { !processor.isProcessing }
            await run.value
            try require(processor.didCompleteRun, processor.statusMessage)
            let finished = await replies.counts
            try require(finished == upfront, "the reviewed run reuses its model answers when the inputs agree: \(finished)")
            try require(processor.jobs.filter { $0.status == .succeeded }.count == files.count, "all sources were filed")
            try require(files.allSatisfy { source in
                processor.outputURLMap[source].flatMap { PDFDocument(url: $0) } != nil
            }, "every source maps to an output PDF that opens")
            try require(processor.stageProgress == nil, "progress clears at completion")
            if readsLabels, let box = processor.outputURLMap[files[0]] {
                let file = ContainerFileStore.load(directory: box.deletingLastPathComponent()).document
                let title = file?.runs.first(where: { $0.level == .collection })?.fields[.collectionTitle]
                try require(title?.value == "Example Papers, 1940-1955"
                            && title?.reader == ContainerLabelReader.localModelReader,
                            "the filed box metadata keeps the same model reading")
            }
            let writingStart = stages.firstIndex { $0.stage == .writingPDFs }
            try require(!stages.suffix(from: writingStart ?? stages.endIndex).contains { $0.stage == .readingLabels },
                        "filing must reuse labels without a second reading stage")
            let labelPhases: [ProcessingStageProgress.Stage] = [.detectingLabels, .readingLabels]
            let requiredPhases: [ProcessingStageProgress.Stage] = [.readingPages, .proposingBoundaries,
                                                                   .namingCollections, .writingPDFs]
            if !readsLabels {
                try require(!stages.contains { labelPhases.contains($0.stage) }, "label stages must stay off")
            }
            for phase in requiredPhases + (readsLabels ? labelPhases : []) {
                let fractions = stages.filter { $0.stage == phase }.compactMap(\.fraction)
                try require(fractions.contains(0), "\(phase): \(fractions)")
                try require(fractions.contains(1), "\(phase): \(fractions)")
                if phase == .detectingLabels || phase == .readingLabels {
                    try require(fractions == fractions.sorted(), "\(phase) went backwards: \(fractions)")
                }
            }
            let writing = stages.filter { $0.stage == .writingPDFs }.compactMap(\.fraction)
            try require(writing.contains(1.0 / Double(files.count * 3)), "image preparation advances the PDF bar")
            try require(writing.contains(2.0 / Double(files.count * 3)), "searchable-text assembly advances the PDF bar")
        }

        private static func waitFor(_ processor: OCRProcessor, condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(10)
            while !condition(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard condition() else {
                throw Failure(description: "Expected the pipeline to advance. Status: \(processor.statusMessage)")
            }
        }
    }

    private actor LocalReplies: WindowTransport {
        struct Counts: Equatable {
            var ocr = 0
            var labels = 0
            var names = 0
            var windows = 0
        }
        private(set) var counts = Counts()
        private(set) var imageRequests: [String] = []
        private let kinds: [String]
        private let classifyWithOCR: Bool

        init(kinds: [String], classifyWithOCR: Bool) {
            self.kinds = kinds
            self.classifyWithOCR = classifyWithOCR
        }

        func reply(to request: URLRequest) throws -> (Data, URLResponse) {
            guard let body = request.httpBody, let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200,
                                                                        httpVersion: nil, headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            let model = json["model"] as? String
            let text: String
            if model == "gemma3:12b" {
                imageRequests.append("label")
                guard kinds.indices.contains(counts.labels) else { throw URLError(.cannotParseResponse) }
                text = """
                    {"kind":"\(kinds[counts.labels])","collection_title":"Example Papers, 1940-1955","date":"1940-1955"}
                    """
                counts.labels += 1
            } else if String(decoding: body, as: UTF8.self).contains("Extract ONLY the collection") {
                text = "Example Papers"
                counts.names += 1
            } else {
                imageRequests.append("page")
                counts.ocr += 1
                let classification = classifyWithOCR && counts.ocr == 1 ? "box_label"
                    : classifyWithOCR && counts.ocr == 2 ? "folder_label" : "document_start"
                text = "[\(classification)]\nExample page \(counts.ocr), Example Papers"
            }
            let data = try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": text], "finish_reason": "stop"]]
            ])
            return (data, response)
        }

        func send(_ request: WindowRequest) async throws -> String {
            counts.windows += 1
            let pages = request.pageNumbers.map { ["page": $0, "kind": "document"] as [String: Any] }
            let boundaries = request.pageNumbers.dropLast().map {
                ["between": [$0, $0 + 1], "decision": "new", "confidence": 0.5] as [String: Any]
            }
            let reply = try JSONSerialization.data(withJSONObject: ["pages": pages, "boundaries": boundaries])
            return String(decoding: reply, as: UTF8.self)
        }
    }
}
#endif
