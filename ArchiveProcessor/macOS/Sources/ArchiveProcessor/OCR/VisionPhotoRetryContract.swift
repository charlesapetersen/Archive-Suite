#if DEBUG
import AppKit
import Foundation
import PDFKit
import ProcessorCore

/// Scratch Process Files run with saved Vision replies and the existing stand-in managed worker.
@MainActor
enum VisionPhotoRetryContract {
    private static let envKey = "VISION_PHOTO_RETRY_TEST"
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1",
              KeychainHelper.isHeadlessTestMode else { return }
        didRun = true
        Task {
            let failures = ProcessInfo.processInfo.environment["VISION_PHOTO_RETRY_TEST_MODE"] == "overlap"
                ? await VisionPhotoRetryOverlapContract.run() : await run()
            let report = failures.isEmpty ? "ALL PASS\n" : failures.joined(separator: "\n") + "\n"
            if let output = ProcessInfo.processInfo.environment["VISION_PHOTO_RETRY_TEST_OUT"] {
                try? Data(report.utf8).write(to: URL(fileURLWithPath: output), options: .atomic)
            }
            NSLog("%@", report)
            exit(failures.isEmpty ? 0 : 1)
        }
    }

    nonisolated static func firstReading(for image: URL) -> OCRResult? {
        let env = ProcessInfo.processInfo.environment
        guard env["VISION_PHOTO_RETRY_TEST"] == "1", env["ARCHIVEPROC_HEADLESS"] == "1",
              let expected = env["VISION_PHOTO_RETRY_TEST_STATE"],
              image.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
                == URL(fileURLWithPath: expected).deletingLastPathComponent().standardizedFileURL else { return nil }
        var reading = OCRResult(text: "Vision: \(image.lastPathComponent)", classification: nil, errorMessage: nil, errorCode: nil)
        reading.visionLineConfidence = 0.99
        return reading
    }

    private static func run() async -> [String] {
        let manifest = OCRProcessor.pendingRunURL
        guard let state = ProcessInfo.processInfo.environment["VISION_PHOTO_RETRY_TEST_STATE"],
              manifest.deletingLastPathComponent().standardizedFileURL == URL(fileURLWithPath: state).standardizedFileURL
        else { return ["Expected the scratch journal"] }
        let root = manifest.deletingLastPathComponent().deletingLastPathComponent()
        let input = root.appendingPathComponent("input")
        let output = root.appendingPathComponent("output")
        let modelRoot = root.appendingPathComponent("runtime")
        let worker = root.appendingPathComponent("worker.py")
        let model = LLMModel.appleVisionModels[0]
        let pages = (0..<9).map { input.appendingPathComponent("photo-\($0).jpg") }
        let processor = OCRProcessor()
        processor.taggingMode = .none
        processor.rotationMode = .off
        var config = SessionProcessingConfig(
            provider: .appleVision, model: model, thinkingLevel: .low, apiKey: "", taggingMode: .none,
            rotationMode: .off, mergeDocuments: false, outputDirectory: output, customOCRPrompt: "", imageScale: 1,
            tagVocabulary: [], gateway: nil, outputImageFile: false, pdfImageMB: 1.5, exportedImageMB: 2, textColumns: 1)
        let ownChoice = PageKindRouting.Choice(provider: .appleVision, modelID: model.id, reason: .same)
        for (index, page) in pages.enumerated() {
            let kind = PageKind(kind: index == 7 ? .handwritten : .typewritten, confidence: 0.94, photographed: index != 8)
            config.pageReaders.pages[PageReaderPlan.key(page)] = .init(kind: kind, choice: ownChoice)
        }

        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }
        do {
            for directory in [input, output, modelRoot.appendingPathComponent("uv-aarch64-apple-darwin")] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let image = NSImage(size: NSSize(width: 64, height: 64))
            image.lockFocus()
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 64, height: 64).fill()
            image.unlockFocus()
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let jpeg = rep.representation(using: .jpeg, properties: [:]) else { return ["Could not create JPEG"] }
            for page in pages { try jpeg.write(to: page) }
            try Data(LocalModelSupervisorContract.stub.utf8).write(to: worker)
            let uv = modelRoot.appendingPathComponent("uv-aarch64-apple-darwin/uv")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: uv)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uv.path)
        } catch { return ["Could not prepare scratch fixtures: \(error)"] }

        let supervisor = LocalModelSupervisor.forTest(root: modelRoot, interpreter: URL(fileURLWithPath: "/usr/bin/python3"),
                                                      script: worker)
        defer { supervisor.stopAll() }
        do { try await supervisor.install(ManagedOCRModel.ovisOCR3.model) { _ in } }
        catch { return ["Could not install stand-in Ovis worker: \(error)"] }
        guard let gateway = GatewayConfig.managed(.ovisOCR3, root: modelRoot) else { return ["Missing stand-in Ovis gateway"] }
        LocalModelSupervisor.testOverride = supervisor
        PageKindRouting.managedGatewayOverride = { $0 == .ovisOCR3 ? gateway : nil }
        defer {
            PageKindRouting.managedGatewayOverride = nil
            LocalModelSupervisor.testOverride = nil
        }
        func attempts() -> Int {
            let log = modelRoot.appendingPathComponent("chat.jsonl")
            return ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").count
        }

        // Simulate failing after the reread reservation but before any OCR result was journaled.
        var pending = OCRProcessor.PendingRun(
            provider: .appleVision, model: model, thinkingLevel: nil, fileURLs: pages, outputDirectory: output,
            enableTagging: false, enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, preOCRedInput: false, previousTextCharCount: 0, sendPreviousImage: false,
            customPrompt: nil, startedAt: Date(), gatewayConfig: nil, completedResults: [:],
            runtimeConfig: processor.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: config),
            reviewWholeRun: false)
        processor.jobs = pages.map { OCRJob(sourceURL: $0) }
        guard let first = firstReading(for: pages[0]) else { return ["Missing fixture Vision reply"] }
        processor.activePendingRun = pending
        let disabled = await processor.rereadVisionPhoto(first, imageURL: pages[0], index: 0, jobID: processor.jobs[0].id)
        check(disabled.text == first.text && attempts() == 0, "Opt-out should keep Vision without starting Ovis")

        pending.visionPhotoRetryIndices = []
        pending.runFingerprint = OCRProcessor.pendingRunFingerprintV2(pending)
        processor.activePendingRun = pending
        guard OCRProcessor.pendingRunIsSelfConsistent(pending), OCRProcessor.savePendingRun(pending)
        else { return ["Could not save scratch run"] }
        var high = first
        high.visionLineConfidence = 0.996
        _ = await processor.rereadVisionPhoto(high, imageURL: pages[0], index: 0, jobID: processor.jobs[0].id)
        for index in [7, 8] {
            _ = await processor.rereadVisionPhoto(first, imageURL: pages[index], index: index, jobID: processor.jobs[index].id)
        }
        check(attempts() == 0 && processor.activePendingRun?.visionPhotoRetryIndices == [],
              "High confidence, handwriting and scans should leave the budget intact")

        var reservedBeforeReading = false
        let readError = CocoaError(.fileReadCorruptFile)
        let failed = await processor.rereadVisionPhoto(first, imageURL: pages[0], index: 0, jobID: processor.jobs[0].id) { _, _ in
            let saved = OCRProcessor._testReadPendingRun(from: manifest)
            reservedBeforeReading = saved?.visionPhotoRetryIndices == [0]
                && saved.map(OCRProcessor.pendingRunIsSelfConsistent) == true
            throw readError
        }
        check(reservedBeforeReading && failed.text == first.text && failed.visionPhotoRetryFailed == true,
              "Failed reread should keep Vision, consume a durable slot, and record visionPhotoRetryFailed")
        let preserved = failed.with(classification: .documentStart, rotationDegrees: 90)
        check(preserved.visionPhotoRetryFailed == true
              && preserved.visionPhotoRetryFailureReason == readError.localizedDescription,
              "The failed-reread flag and original error should survive reclassification and rotation")
        let savedFailure = try? JSONDecoder().decode(OCRResult.self, from: JSONEncoder().encode(preserved))
        check(savedFailure?.visionPhotoRetryFailureReason == readError.localizedDescription,
              "The failed-reread reason should survive the pending result's JSON round trip")
        let historySnapshot = RunHistorySnapshot(
            startedAt: Date(), provider: .appleVision, gatewayConfig: nil, localAgent: nil,
            imageTokenProvider: nil, model: model, visionTextProvider: nil, visionTextModel: nil,
            batchMode: false, enableTagging: false, enableCollectionSegmentation: false,
            preOCRedInput: false, reOCRMultiPagePDF: false, mixedReOCR: false,
            sendPreviousImage: false, contextCharCount: 0, imageScale: 1, rotationMode: .off, fileCount: 1)
        let histRun = historySnapshot.makeRun(succeeded: 1, failedPhotoRereads: 1)
        check(histRun.failedPhotoRereadPages == 1 && historySnapshot.makeRun(succeeded: 1).failedPhotoRereadPages == nil,
              "History record should store failed optional Ovis reread count only when nonzero")
        if var edited = OCRProcessor._testReadPendingRun(from: manifest) {
            edited.visionPhotoRetryIndices = []
            check(!OCRProcessor.pendingRunIsSelfConsistent(edited), "Removing a reservation must invalidate the fingerprint")
        }

        let resumed = OCRProcessor()
        await resumed.resumeRun(apiKey: "")
        let promoted = resumed.jobs.filter { $0.result?.pageReader?.reason == .lowVisionConfidence }
        check(resumed.jobs.allSatisfy { $0.status == .succeeded } && resumed.jobs.count == pages.count,
              "Resume should finish every scratch photograph")
        check(attempts() == VisionPhotoRetry.limit - 1 && promoted.count == VisionPhotoRetry.limit - 1,
              "Resume should use only four of the original five slots. Read \(attempts()), kept \(promoted.count)")
        check(resumed.jobs.first?.result?.text == first.text,
              "Resume should not reserve the interrupted photo again")
        let interrupted = resumed.jobs.first?.result
        check(interrupted?.visionPhotoRetryFailed == true,
              "Resume should report the reserved reread with no completed result as failed; flag: \(String(describing: interrupted?.visionPhotoRetryFailed))")
        check(interrupted?.visionPhotoRetryFailureReason?.contains("stopped before saving") == true,
              "Resume should preserve why the first reread was incomplete")
        check(resumed.runDoneMessage(succeeded: pages.count, failed: 0).contains("reread failed on 1 page"),
              "The completion summary should include the interrupted reread")
        check(promoted.allSatisfy { $0.sourceURL != pages[7] && $0.sourceURL != pages[8] },
              "Handwriting and scans are ineligible")
        check(promoted.allSatisfy { $0.result?.text == "Dear Sir, the stub read this page." },
              "Successful reread should retain the managed worker’s text and provenance")
        check(promoted.allSatisfy { job in
            guard let pdf = resumed.outputURLMap[job.sourceURL],
                  let text = PDFDocument(url: pdf)?.page(at: 1)?.string else { return false }
            return text.contains("OvisOCR3") && text.contains("the stub read this page")
        }, "The saved PDF should credit OvisOCR3 for the rereading")

        let fresh = OCRProcessor()
        fresh.taggingMode = .none
        fresh.rotationMode = .off
        fresh.pageReaders = config.pageReaders
        let beforeFresh = attempts()
        await fresh.startProcessing(
            files: pages, provider: .appleVision, model: model, thinkingLevel: nil, apiKey: "",
            outputDirectory: output, batchMode: false, enableTagging: false, reviewFreshDocumentSegmentation: false,
            segmentationContext: SegmentationContext(previousTextCharCount: 0))
        let enabled = UserDefaults.standard.bool(forKey: DefaultsKeys.visionPhotoRetry)
        let expected = enabled ? VisionPhotoRetry.limit : 0
        check(fresh.jobs.allSatisfy { $0.status == .succeeded } && attempts() - beforeFresh == expected,
              "A fresh run should start exactly \(expected) rereads with opt-in \(enabled). Found \(attempts() - beforeFresh)")
        // S-351: the config retries read and the run's record keep the language hint the first reads were sent with
        // (the settings layers' languages, else the reader setting, which the script sets to Japanese).
        let hint = ReaderLanguageSettings.effectiveCustomPrompt(
            userPrompt: nil,
            languages: ReaderLanguageSettings.runLanguages(fresh.activeResolvedSettings?.values[SettingsKey.languages.rawValue]))
        let live = fresh.activeRunConfig?.customOCRPrompt
        let recorded = fresh.activeResolvedSettings?.run?.customOCRPrompt
        // Nil only when a settings layer answers "no languages"; the script's Japanese is the fallback otherwise.
        check(live == (hint ?? "") && recorded == (hint ?? "")
              && (hint != nil || fresh.activeResolvedSettings?.values[SettingsKey.languages.rawValue]?.layer != nil),
              "Retries and the run record should keep the language hint '\(hint ?? "")'. "
              + "Retry: '\(live ?? "")', record: '\(recorded ?? "")'")
        return failures
    }
}
#endif
