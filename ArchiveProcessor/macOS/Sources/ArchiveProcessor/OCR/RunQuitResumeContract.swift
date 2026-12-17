#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import AppKit
import Foundation
import PDFKit
import ProcessorCore

/// Key-free, no-network contract for W49.proc-resume-standard-runs. An interrupted standard Files run, resumed through
/// the REAL `resumeRun` over the injected HTTP transport, is asked to quit while pages are being read: it must start no
/// new page, save the pages in flight to the run's manifest, stop with the manifest kept and then quit; a second
/// resume reads only the pages left, and no page is read twice. Also the Interrupted Run box's note for pages missing
/// since the run began, the guard that sends nothing for them, the sleep hold, and a Stop that takes the quit back.
/// W49.proc-stop-saves-inflight: Stop waits the same way (and Stop Now does not), and the mixed-PDF route waits too.
/// W49.proc-quit-waits-batch-submit: a quit or Stop during a paid batch's create request waits for its reply.
/// The journal is redirected into a temporary directory the way `InstitutionalComputeImportTestDriver` does it;
/// nothing outside it is read or written.
///
/// Run via `scripts/test-run-quit-resume.sh`.
@MainActor
enum RunQuitResumeContract {
    nonisolated static let envKey = "RUN_QUIT_RESUME_TEST"
    nonisolated static var isWindowlessLaunch: Bool {
        ProcessInfo.processInfo.environment["ARCHIVEPROC_HEADLESS"] == "1"
            && ProcessInfo.processInfo.environment[envKey] == "1"
    }
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, isWindowlessLaunch else { return }
        didRun = true
        Task { finish(await run()) }
    }

    /// Holds every request until released, and counts them.
    private actor Gate {
        var open = false
        var arrived = 0
        func arrive() { arrived += 1 }
        func isOpen() -> Bool { open }
        func release() { open = true }
        func close() { open = false }
        func count() -> Int { arrived }
    }

    private final class QuitCount { var value = 0 }

    private static func run() async -> [String] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("APRunQuitResume-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        var results: [String] = []
        func check(_ name: String, _ condition: Bool, _ detail: String = "") {
            let line = "\(condition ? "PASS" : "FAIL"): \(name)\(condition || detail.isEmpty ? "" : " — \(detail)")"
            results.append(line)
            NSLog("RUN_QUIT_RESUME %@", line)
        }

        let stateRoot = root.appendingPathComponent("state", isDirectory: true)
        let saved = ["BATCHRESUME_TEST", "ARCHIVEPROC_TEST_STATE_ROOT"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
        setenv("BATCHRESUME_TEST", "1", 1)
        setenv("ARCHIVEPROC_TEST_STATE_ROOT", stateRoot.path, 1)
        defer { for (key, value) in saved { if let value { setenv(key, value, 1) } else { unsetenv(key) } } }
        let manifest = OCRProcessor.pendingRunURL
        guard manifest.deletingLastPathComponent().standardizedFileURL == stateRoot.standardizedFileURL else {
            return ["FAIL: the resume journal is redirected into scratch — \(manifest.path)"]
        }
        try? fm.createDirectory(at: stateRoot, withIntermediateDirectories: true)

        let input = root.appendingPathComponent("input", isDirectory: true)
        let output = root.appendingPathComponent("output", isDirectory: true)
        try? fm.createDirectory(at: output, withIntermediateDirectories: true)
        let pages = (1...8).map { input.appendingPathComponent(String(format: "p%02d.jpg", $0)) }
        guard pages.dropLast().allSatisfy({ makeJPEG($0, shade: 0.1 * Double(pages.firstIndex(of: $0)! + 1)) }) else {
            return ["FAIL: fixture JPEGs could not be created"]
        }

        let gate = Gate()
        NetworkSession.testTransport = { request in
            await gate.arrive()
            while !(await gate.isOpen()) { try await Task.sleep(nanoseconds: 20_000_000) }
            let body = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"[document_start]\nPAGE-TEXT"}]}}]}"#
            let response = HTTPURLResponse(url: request.url ?? URL(string: "https://x.invalid")!, statusCode: 200,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        OCRRefusalFallback.routesOverride = { [] }
        let quits = QuitCount()
        OCRProcessor.quitApp = { quits.value += 1 }
        defer {
            NetworkSession.testTransport = nil
            OCRRefusalFallback.routesOverride = nil
            OCRProcessor.quitApp = nil
            OCRProcessor.quitApproved = false
        }
        guard NetworkSession.testTransportIsActive else {
            return ["FAIL: the injected transport is active — stopping before any request"]
        }

        // The run as it was interrupted: eight pages, none read, no tagging or dating, two workers.
        let model = LLMModel.geminiModels[0]
        let suite = ThrowawayDefaults.name("APRunQuitResume")
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { ThrowawayDefaults.discard(suite) }
        var config = SessionProcessingConfig.fromProcessFilesRunStart(defaults)
        config.ocrWorkerCount = 2
        config.datingEnabled = false
        let builder = OCRProcessor()
        builder.taggingMode = .none
        builder.rotationMode = .off
        let runtime = builder.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: config)
        var run = OCRProcessor.PendingRun(
            provider: .gemini, model: model, thinkingLevel: nil, fileURLs: pages, outputDirectory: output,
            enableTagging: false, enableCollectionSegmentation: false,
            confirmCollectionIDs: false, reviewDocumentSegmentation: false, preOCRedInput: false,
            previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil, startedAt: Date(),
            gatewayConfig: nil, completedResults: [:], runFingerprint: nil, exportOriginals: false,
            localAgent: nil, runtimeConfig: runtime)
        run.runFingerprint = OCRProcessor.pendingRunFingerprintV2(run)
        guard OCRProcessor.pendingRunIsSelfConsistent(run), OCRProcessor._testWritePendingRun(run, to: manifest) else {
            return ["FAIL: the interrupted run's manifest is written and valid"]
        }

        // 1. A page gone since the run began: said before Resume, and sent nowhere.
        let note = OCRProcessor.pendingRunMissingNote(run)
        check("the Interrupted Run box names a page no longer where the run found it",
              note.contains("1 file not yet read is no longer where the run found it"), note)
        let box = OCRProcessor()
        box.checkForPendingBatch()
        check("the note is part of the box's text", box.pendingRunInfo?.hasSuffix(note) == true,
              box.pendingRunInfo ?? "nil")
        // W40.fix-processor-pending-run-caption: the box names the backend that read the run, never the stored
        // provider and model of a Local Agent or gateway run.
        check("a direct run's box names its provider and model once",
              box.pendingRunInfo?.contains("via \(model.displayName).") == true, box.pendingRunInfo ?? "nil")
        func routed(gateway: GatewayConfig?, agent: LocalAgentConfig?, provider: LLMProvider = .gemini) -> String {
            OCRProcessor.pendingRunRouteLabel(of: OCRProcessor.PendingRun(
                provider: provider, model: model, thinkingLevel: nil, fileURLs: pages, outputDirectory: output,
                enableTagging: false, enableCollectionSegmentation: false,
                confirmCollectionIDs: false, reviewDocumentSegmentation: false, preOCRedInput: false,
                previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil, startedAt: Date(),
                gatewayConfig: gateway, completedResults: [:], localAgent: agent))
        }
        let gateway = GatewayConfig(baseURL: "https://gw.invalid/v1", modelID: "m", displayName: "GW Model",
                                    inputCostPer1M: nil, outputCostPer1M: nil)
        var onMac = gateway
        onMac.localModel = true
        let agentLabel = routed(gateway: gateway, agent: LocalAgentConfig(tool: .claude))
        check("a Local Agent run's box names the Local Agent and its CLI, not the stored provider",
              agentLabel == "the Local Agent (Claude Code, CLI default)", agentLabel)
        let gatewayLabel = routed(gateway: gateway, agent: nil)
        check("a gateway run's box names the gateway and its model", gatewayLabel == "the gateway (GW Model)", gatewayLabel)
        let onMacLabel = routed(gateway: onMac, agent: nil)
        check("a local-model run's box names the model on this Mac", onMacLabel == "a model on this Mac (GW Model)", onMacLabel)
        let visionLabel = routed(gateway: nil, agent: nil, provider: .appleVision)
        check("an Apple Vision run's box names Apple Vision", visionLabel == "Apple Vision", visionLabel)
        let missing = await OCRProcessor.performOCRCall(
            imageURL: pages[pages.count - 1], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "test-key",
            previousText: nil, previousImageURL: nil, rotationMode: .off, standardImageMB: 3, cascade: .off)
        let requestsForMissing = await gate.count()
        check("a missing page fails before any request", missing.text == nil && missing.errorCode == "source_missing"
              && requestsForMissing == 0, "\(missing.errorCode ?? "nil"), \(requestsForMissing) requests")
        guard makeJPEG(pages[pages.count - 1], shade: 0.9) else {
            return results + ["FAIL: the missing page is put back"]
        }
        check("with the page back the note is gone", OCRProcessor.pendingRunMissingNote(run).isEmpty)

        // 2. Quit while pages are being read.
        let first = OCRProcessor()
        let firstRun = Task { await first.resumeRun(apiKey: "test-key") }
        first.processingTask = firstRun
        let started = await waitFor { await gate.count() >= 1 }
        try? await Task.sleep(nanoseconds: 300_000_000)   // let the second worker's request arrive too
        let inFlight = await gate.count()
        check("the resumed run reads pages in its main pass", started && first.ocrPhaseActive && first.isProcessing,
              "\(inFlight) requests")
        check("a run reading pages holds off idle sleep", first.runActivity != nil && first.runActivityHoldsSleep)
        check("the running processor is the one a quit asks about",
              OCRProcessor.processorsStillRunning.contains { $0 === first })
        first.beginQuitWhenPagesSaved()
        check("the quit waits for the pages in flight", first.quitWhenPagesSaved
              && first.statusMessage == OCRProcessor.quitWaitMessage, first.statusMessage)
        await gate.release()
        await firstRun.value
        let quit = await waitFor { quits.value == 1 }
        let afterQuit = OCRProcessor._testReadPendingRun(from: manifest)
        let requestsAfterQuit = await gate.count()
        check("no page is started once the quit is asked", requestsAfterQuit == inFlight,
              "\(inFlight) before, \(requestsAfterQuit) after")
        check("every page in flight is saved to the manifest", afterQuit?.completedResults.count == inFlight
              && afterQuit?.completedResults.values.allSatisfy { $0.text != nil } == true,
              "\(afterQuit?.completedResults.count ?? -1) saved of \(inFlight)")
        check("the run stops with its manifest kept, then the app quits once",
              quit && quits.value == 1 && OCRProcessor.quitApproved && !first.isProcessing && afterQuit != nil,
              "quits \(quits.value), processing \(first.isProcessing)")
        check("a stopped run lets the Mac sleep again", first.runActivity == nil)
        let leftAfterQuit = afterQuit.map {
            OCRProcessor.remainingIndices(totalFiles: $0.fileURLs.count, completedResults: $0.completedResults) } ?? []
        check("Resume Run would start from the first page not read", leftAfterQuit == Array(inFlight..<pages.count),
              "\(leftAfterQuit)")
        OCRProcessor.quitApproved = false

        // 3. The next resume reads only the pages left, and none twice.
        await gate.close()
        let second = OCRProcessor()
        let secondRun = Task { await second.resumeRun(apiKey: "test-key") }
        second.processingTask = secondRun
        _ = await waitFor { await gate.count() > inFlight }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let readAgain = await gate.count() - inFlight
        second.beginQuitWhenPagesSaved()
        await gate.release()
        await secondRun.value
        _ = await waitFor { quits.value == 2 }
        let afterSecond = OCRProcessor._testReadPendingRun(from: manifest)
        let firstKeys = Set(afterQuit?.completedResults.keys.map { $0 } ?? [])
        let secondKeys = Set(afterSecond?.completedResults.keys.map { $0 } ?? [])
        check("the second resume reads only pages the first did not", readAgain > 0
              && secondKeys.count == inFlight + readAgain && secondKeys.isSuperset(of: firstKeys),
              "\(readAgain) read, \(secondKeys.sorted()) saved")
        let published = ((try? fm.contentsOfDirectory(atPath: output.path)) ?? []).filter { $0.hasSuffix(".pdf") }
        let working = OCRProcessor.savedCatalogueRun()?.workingRoot
        let staged = working.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) } ?? []
        let pdfs = staged.filter { $0.hasSuffix(".pdf") }
        let recordedPaths = Set(afterSecond?.completedOutputPaths?.values.map {
            URL(fileURLWithPath: $0).lastPathComponent
        } ?? [])
        // W49.proc-unified-pipeline-2: a page's PDF waits for the reviews, so a quit while reading leaves only the
        // journaled readings and their reserved paths; the resume that finishes writes each one once.
        check("each saved page has its reserved path, and a quit writes and exposes no output",
              pdfs.isEmpty && recordedPaths.count == secondKeys.count && published.isEmpty,
              "working \(pdfs.sorted()), published \(published.sorted())")
        OCRProcessor.quitApproved = false

        // 4. Stop pressed while the quit waits takes the quit back.
        await gate.close()
        let third = OCRProcessor()
        let thirdRun = Task { await third.resumeRun(apiKey: "test-key") }
        third.processingTask = thirdRun
        _ = await waitFor { await gate.count() > inFlight + readAgain }
        third.beginQuitWhenPagesSaved()
        third.cancel()
        await gate.release()
        await thirdRun.value
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("Stop takes a waiting quit back", !third.quitWhenPagesSaved && quits.value == 2
              && !OCRProcessor.quitApproved && fm.fileExists(atPath: manifest.path), "quits \(quits.value)")

        // 5. Stop waits for the pages in flight too, and the app stays open (W49.proc-stop-saves-inflight).
        await gate.close()
        let savedBeforeStop = OCRProcessor._testReadPendingRun(from: manifest)?.completedResults.count ?? -1
        let requestsBeforeStop = await gate.count()
        let fourth = OCRProcessor()
        let fourthRun = Task { await fourth.resumeRun(apiKey: "test-key") }
        fourth.processingTask = fourthRun
        _ = await waitFor { await gate.count() > requestsBeforeStop }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let stopInFlight = await gate.count() - requestsBeforeStop
        fourth.requestStop()
        check("Stop in the main pass waits for the pages in flight", fourth.stopWhenPagesSaved && fourth.isProcessing
              && fourth.statusMessage == OCRProcessor.stopWaitMessage, fourth.statusMessage)
        await gate.release()
        await fourthRun.value
        _ = await waitFor { !fourth.isProcessing }
        let afterStop = OCRProcessor._testReadPendingRun(from: manifest)
        let requestsAfterStop = await gate.count()
        check("no page is started once Stop is asked", requestsAfterStop == requestsBeforeStop + stopInFlight,
              "\(stopInFlight) in flight, \(requestsAfterStop - requestsBeforeStop) sent")
        check("every page in flight at Stop is saved to the manifest",
              stopInFlight > 0 && afterStop?.completedResults.count == savedBeforeStop + stopInFlight,
              "\(savedBeforeStop) before, \(afterStop?.completedResults.count ?? -1) after, \(stopInFlight) in flight")
        check("the waited Stop keeps the manifest and does not quit", !fourth.isProcessing && !fourth.drainingPages
              && quits.value == 2 && !OCRProcessor.quitApproved && afterStop != nil
              && fourth.statusMessage.hasSuffix(OCRProcessor.stoppedAfterDrainNote),
              "quits \(quits.value), \(fourth.statusMessage)")

        // 6. Stop Now, the second press, stops at once for a page that hangs.
        await gate.close()
        let requestsBeforeStopNow = await gate.count()
        let fifth = OCRProcessor()
        fifth.scheduleProcessing { await fifth.resumeRun(apiKey: "test-key") }
        let fifthRun = fifth.processingTask
        let scheduledRun = fifth.scheduledProcessingID
        let duplicate = QuitCount()
        fifth.scheduleProcessing { duplicate.value += 1 }
        check("a second launch cannot replace the task that Stop will cancel",
              scheduledRun != nil && fifth.scheduledProcessingID == scheduledRun)
        _ = await waitFor { await gate.count() > requestsBeforeStopNow }
        fifth.requestStop()
        let waiting = fifth.drainingPages
        fifth.requestStop()
        check("Stop Now stops at once while the page is still out", waiting && !fifth.drainingPages
              && !fifth.isProcessing && fm.fileExists(atPath: manifest.path) && quits.value == 2)
        let catalogueJournal = OCRProcessor.pendingCatalogueURL
        let catalogueBeforeDismiss = try? Data(contentsOf: catalogueJournal)
        let runBeforeDismiss = try? Data(contentsOf: manifest)
        // Another window can own the lease. A failed Dismiss must leave both journals and show an error
        // on the card. First prove the other window really acquired the lease while the reader was still out.
        do {
            let otherWindow = try ProcessorCatalogueRun.Lease(journal: catalogueJournal)
            fifth.dismissPendingRun()
            check("a busy Dismiss reports on the card and preserves the recovery files",
                  fifth.pendingRunInfo != nil && fifth.pendingRunDismissError?.contains("still in use") == true
                  && (try? Data(contentsOf: catalogueJournal)) == catalogueBeforeDismiss
                  && (try? Data(contentsOf: manifest)) == runBeforeDismiss)
            withExtendedLifetime(otherWindow) {}
        } catch {
            check("another window can take the lease immediately after Stop Now", false, error.localizedDescription)
        }
        let stoppedStatus = fifth.statusMessage
        fifth.dismissPendingRun()
        let archived = ((try? fm.contentsOfDirectory(at: stateRoot, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("catalogue-recovery-") }
        check("Dismiss succeeds on the same processor before the stopped reader returns",
              catalogueBeforeDismiss != nil && runBeforeDismiss != nil && fifth.pendingRunInfo == nil
              && fifth.pendingRunDismissError == nil && !fm.fileExists(atPath: manifest.path)
              && !fm.fileExists(atPath: catalogueJournal.path))
        check("Dismiss preserves both recovery records without showing their internal path",
              archived.count == 1 && archived.contains { recovery in
                  (try? Data(contentsOf: recovery.appendingPathComponent(catalogueJournal.lastPathComponent))) == catalogueBeforeDismiss
                  && (try? Data(contentsOf: recovery.appendingPathComponent(manifest.lastPathComponent))) == runBeforeDismiss
              } && fifth.statusMessage == stoppedStatus && !fifth.statusMessage.contains("catalogue-recovery-"))
        await gate.release()
        await fifthRun?.value
        _ = await waitFor { !fifth.catalogueStopUnwinding }
        check("the cancelled reader does not resurrect the dismissed run",
              fifth.canScheduleProcessing && duplicate.value == 0 && !fm.fileExists(atPath: manifest.path)
              && !fm.fileExists(atPath: catalogueJournal.path))

        // 7. Outside the main pass there is nothing in flight to wait for.
        let idle = OCRProcessor()
        idle.beginQuitWhenPagesSaved()
        check("a processor not reading pages does not wait", !idle.quitWhenPagesSaved)
        idle.isProcessing = true
        idle.requestStop()
        check("Stop outside the main pass stops at once", !idle.drainingPages && !idle.isProcessing)

        // 8. A run stopped at once that is still unwinding neither unmarks nor stops a newer run's pass.
        let reused = OCRProcessor()
        reused.isProcessing = true
        let stale = reused.beginDrainablePass()
        let current = reused.beginDrainablePass()
        reused.requestStop()
        reused.endDrainablePass(stale)
        check("an older pass ending leaves the newer one waiting", reused.ocrPhaseActive && reused.stopWhenPagesSaved
              && reused.isProcessing)
        reused.endDrainablePass(current)
        check("the newer pass ending finishes its own Stop", !reused.ocrPhaseActive && !reused.drainingPages
              && !reused.isProcessing)

        try? fm.removeItem(at: manifest)
        await queueHoldsAfterStop(root: root) { check($0, $1, $2) }
        await mixedRouteWaits(root: root, gate: gate) { check($0, $1, $2) }
        await unreadablePendingRunPreservedOnStart(root: root, gate: gate) { check($0, $1, $2) }
        await reviewStopConfirmationMatchesRecovery(root: root, gate: gate) { check($0, $1, $2) }
        await batchSubmissionWaits(root: root, quits: quits) { check($0, $1, $2) }
        return results
    }

    /// W49.proc-s278-verify (S-278): `ReviewStopButton` must match the run's actual recovery state.
    /// A fresh `preOCRedInput` run has no `PendingRun` recovery record when it reaches Confirm Box & Folder
    /// Labels, so Stop must NOT promise "Resume Run" or that pages already read are kept; a journalled
    /// ordinary run DOES keep its `PendingRun` and exposes Resume Run. Keep Working leaves both reviews active.
    private static func reviewStopConfirmationMatchesRecovery(
        root: URL, gate: Gate, check report: (String, Bool, String) -> Void
    ) async {
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { report(name, ok, detail) }
        let fm = FileManager.default
        let dir = root.appendingPathComponent("s278", isDirectory: true)
        let preOut = dir.appendingPathComponent("pre-out", isDirectory: true)
        let ordOut = dir.appendingPathComponent("ord-out", isDirectory: true)
        try? fm.createDirectory(at: preOut, withIntermediateDirectories: true)
        try? fm.createDirectory(at: ordOut, withIntermediateDirectories: true)

        let manifest = OCRProcessor.pendingRunURL
        let catalogue = OCRProcessor.pendingCatalogueURL
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: catalogue)
        defer {
            try? fm.removeItem(at: manifest)
            try? fm.removeItem(at: catalogue)
        }

        let boxJPEG = dir.appendingPathComponent("box-photo.jpg")
        let prePDF = dir.appendingPathComponent("box-preocred.pdf")
        guard makeJPEG(boxJPEG, shade: 0.4) else {
            check("S-278 scratch JPEG created", false); return
        }
        let model = LLMModel.geminiModels[0]
        let boxResult = OCRResult(text: "Box 12\nCorrespondence", classification: .boxLabel,
                                  errorMessage: nil, errorCode: nil)
        do {
            _ = try PDFGenerator().generateOutput(imageURL: boxJPEG, result: boxResult, model: model, outputURL: prePDF)
        } catch {
            check("S-278 pre-OCRed searchable PDF generated", false, error.localizedDescription)
            return
        }

        let defaults = UserDefaults.standard
        let previousArguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = previousArguments
        arguments[DefaultsKeys.taggingModeRaw] = TaggingMode.automatic.rawValue
        arguments[DefaultsKeys.segmentationApproach] = SegmentationApproach.manual.rawValue
        arguments[DefaultsKeys.rotationModeRaw] = RotationMode.off.rawValue
        arguments[DefaultsKeys.reviewRotation] = false
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previousArguments, forName: UserDefaults.argumentDomain) }
        let segCtx = SegmentationContext(previousTextCharCount: 0, sendPreviousImage: false,
                                         customPrompt: nil, imageScale: 1)

        // 1. Fresh pre-OCRed run reaching Confirm Box & Folder Labels (no PendingRun created).
        let pre = OCRProcessor()
        pre.taggingMode = .automatic
        pre.rotationMode = .off
        let preTask = Task {
            await pre.startProcessing(
                files: [prePDF], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "test-key",
                outputDirectory: preOut, batchMode: false, enableTagging: true,
                enableCollectionSegmentation: true, confirmCollectionIDs: false,
                reviewDocumentSegmentation: false, reviewFreshDocumentSegmentation: false,
                preOCRedInput: true, segmentationContext: segCtx)
        }
        pre.processingTask = preTask
        let preReachedReview = await waitFor { pre.awaitingBoxFolderConfirmation }
        check("S-278 pre-OCRed run reaches Confirm Box & Folder Labels without PendingRun",
              preReachedReview && pre.activePendingRun == nil && pre.activePendingBatch == nil && pre.activePendingMixedPDF == nil,
              "awaiting=\(pre.awaitingBoxFolderConfirmation), pendingRun=\(pre.activePendingRun != nil)")
        // Keep Working control: not calling cancel() leaves the review waiting.
        try? await Task.sleep(nanoseconds: 100_000_000)
        check("S-278 Keep Working keeps pre-OCRed review open", pre.awaitingBoxFolderConfirmation && pre.isProcessing)

        let preStopText = ReviewStopButton.informativeText(for: pre)
        pre.cancel()
        await preTask.value
        _ = await waitFor { !pre.isProcessing }
        pre.checkForPendingBatch()
        check("S-278 stopping pre-OCRed run leaves no Resume control",
              pre.pendingRunBackend == nil && pre.pendingBatchInfo == nil && pre.pendingMixedPDFInfo == nil,
              "pendingRunBackend=\(String(describing: pre.pendingRunBackend)), pendingRunInfo=\(pre.pendingRunInfo ?? "nil")")
        check("S-278 pre-OCRed Stop confirmation does not promise Resume Run",
              !preStopText.contains("Resume Run carries on") && !preStopText.contains("pages already read are kept")
                  && preStopText.contains("no saved recovery record"),
              "got: \(preStopText)")
        pre.dismissPendingRun()

        // 2. Journalled ordinary run reaching Confirm Box & Folder Labels (PendingRun exists).
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: catalogue)
        let savedTransport = NetworkSession.testTransport
        defer { NetworkSession.testTransport = savedTransport }
        NetworkSession.testTransport = { request in
            let body = #"{"candidates":[{"content":{"parts":[{"text":"[box_label]\nBox 12"}]},"finishReason":"STOP"}]}"#
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
            return (Data(body.utf8), resp)
        }
        let ord = OCRProcessor()
        ord.taggingMode = .automatic
        ord.rotationMode = .off
        let ordTask = Task {
            await ord.startProcessing(
                files: [boxJPEG], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "test-key",
                outputDirectory: ordOut, batchMode: false, enableTagging: true,
                enableCollectionSegmentation: true, confirmCollectionIDs: false,
                reviewDocumentSegmentation: false, reviewFreshDocumentSegmentation: false,
                preOCRedInput: false, segmentationContext: segCtx)
        }
        ord.processingTask = ordTask
        let ordReachedReview = await waitFor { ord.awaitingBoxFolderConfirmation }
        check("S-278 ordinary run reaches Confirm Box & Folder Labels with PendingRun",
              ordReachedReview && ord.activePendingRun != nil,
              "awaiting=\(ord.awaitingBoxFolderConfirmation), pendingRun=\(ord.activePendingRun != nil)")
        // Keep Working control: not calling cancel() leaves the review waiting.
        try? await Task.sleep(nanoseconds: 100_000_000)
        check("S-278 Keep Working keeps ordinary review open", ord.awaitingBoxFolderConfirmation && ord.isProcessing)

        let ordStopText = ReviewStopButton.informativeText(for: ord)
        ord.cancel()
        await ordTask.value
        _ = await waitFor { !ord.isProcessing }
        ord.checkForPendingBatch()
        check("S-278 stopping ordinary run exposes Resume Run",
              ord.pendingRunInfo != nil,
              "pendingRunInfo=\(ord.pendingRunInfo ?? "nil")")
        check("S-278 ordinary Stop confirmation names Resume Run",
              ordStopText.contains("Resume Run") && ordStopText.contains("pages already read are kept"),
              "got: \(ordStopText)")
        ord.dismissPendingRun()
    }

    /// W49.proc-s277-verify (S-277): an unreadable pending_run.json (e.g. a retired pre-1.0 `finder_tag`
    /// `PageKind.Source` value or corrupt journal) must be preserved on disk and block `startProcessing`
    /// until explicitly dismissed via `dismissPendingRun()`, while a valid classifier-sourced journal
    /// still resumes cleanly and a fresh run succeeds after dismissal.
    private static func unreadablePendingRunPreservedOnStart(
        root: URL, gate: Gate, check report: (String, Bool, String) -> Void
    ) async {
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { report(name, ok, detail) }
        let fm = FileManager.default
        let dir = root.appendingPathComponent("s277", isDirectory: true)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        let p1 = dir.appendingPathComponent("s277-p1.jpg")
        let p2 = dir.appendingPathComponent("s277-p2.jpg")
        guard makeJPEG(p1, shade: 0.25), makeJPEG(p2, shade: 0.75) else {
            check("S-277 scratch JPEGs created", false); return
        }
        let manifest = OCRProcessor.pendingRunURL
        let catalogue = OCRProcessor.pendingCatalogueURL
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: catalogue)
        defer {
            try? fm.removeItem(at: manifest)
            try? fm.removeItem(at: catalogue)
        }

        let model = LLMModel.geminiModels[0]
        let suite = ThrowawayDefaults.name("APS277")
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { ThrowawayDefaults.discard(suite) }
        var config = SessionProcessingConfig.fromProcessFilesRunStart(defaults)
        config.ocrWorkerCount = 1
        // A saved run can request date review even with tagging off. This control must read and file unattended.
        config.datingEnabled = false
        config.pageReaders = PageReaderPlan(pages: [
            PageReaderPlan.key(p1): PageReaderPlan.Entry(
                kind: PageKind(kind: .clippings, confidence: 0.91, source: .classifier, readingKind: .printed),
                choice: PageKindRouting.Choice(provider: .gemini, modelID: model.id, reason: .same)),
            PageReaderPlan.key(p2): PageReaderPlan.Entry(
                kind: PageKind(kind: .printed, confidence: 0.95, source: .classifier),
                choice: PageKindRouting.Choice(provider: .gemini, modelID: model.id, reason: .same))
        ])
        let builder = OCRProcessor()
        builder.taggingMode = .none
        builder.rotationMode = .off
        let runtime = builder.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: config)
        let doneResult = OCRResult(text: "S277-SAVED-PAGE-1", classification: nil, errorMessage: nil, errorCode: nil)
        let p1Out = out.appendingPathComponent("s277-p1.pdf").standardizedFileURL.path
        var controlRun = OCRProcessor.PendingRun(
            provider: .gemini, model: model, thinkingLevel: nil, fileURLs: [p1, p2], outputDirectory: out,
            enableTagging: false, enableCollectionSegmentation: false,
            confirmCollectionIDs: false, reviewDocumentSegmentation: false, preOCRedInput: false,
            previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil, startedAt: Date(),
            gatewayConfig: nil, completedResults: ["0": doneResult], runFingerprint: nil, exportOriginals: false,
            localAgent: nil, runtimeConfig: runtime)
        controlRun.completedOutputPaths = ["0": p1Out]
        controlRun.runFingerprint = OCRProcessor.pendingRunFingerprintV2(controlRun)
        guard OCRProcessor._testWritePendingRun(controlRun, to: manifest),
              let validBytes = try? Data(contentsOf: manifest),
              let validJSON = String(data: validBytes, encoding: .utf8),
              validJSON.contains("\"source\":\"classifier\"") else {
            check("S-277 control journal written", false); return
        }

        // 1. Control: a valid classifier-sourced journal offers Resume and reads only the remaining page.
        await gate.release()
        let beforeControl = await gate.count()
        let controlProc = OCRProcessor()
        controlProc.checkForPendingBatch()
        check("S-300: saved run with tagging and dating off hides both Skip Tagging and Skip Dating",
              !controlProc.pendingRunTags && !controlProc.pendingRunDates,
              "tags=\(controlProc.pendingRunTags) dates=\(controlProc.pendingRunDates)")
        let controlReady = controlProc.pendingRunBackend != nil
            && controlProc.pendingRunInfo?.contains("1/2 files") == true
        await controlProc.resumeRun(apiKey: "test-key")
        let controlRequests = await gate.count() - beforeControl
        check("S-277 control: classifier-sourced journal resumes and reads only the pending page",
              controlReady && controlRequests == 1 && !fm.fileExists(atPath: manifest.path),
              "ready=\(controlReady) requests=\(controlRequests) info=\(controlProc.pendingRunInfo ?? "nil")")

        // 2. Unreadable journal (retired `finder_tag` PageKind.Source): preserved by checkForPendingBatch
        //    AND must block startProcessing without overwriting until explicit Dismiss.
        let legacyJSON = validJSON.replacingOccurrences(of: "\"source\":\"classifier\"", with: "\"source\":\"finder_tag\"")
        let legacyBytes = Data(legacyJSON.utf8)
        try? legacyBytes.write(to: manifest, options: .atomic)

        let guarded = OCRProcessor()
        guarded.taggingMode = .none
        guarded.rotationMode = .off
        guarded.checkForPendingBatch()
        let surfacedUnreadable = guarded.pendingRunBackend == nil
            && guarded.pendingRunInfo?.contains("could not be read") == true

        let segCtx = SegmentationContext(previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil, imageScale: 1.0)
        let beforeBlockedStart = await gate.count()
        await guarded.startProcessing(
            files: [p1, p2], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "test-key",
            outputDirectory: out, batchMode: false, enableTagging: false,
            enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, reviewFreshDocumentSegmentation: false,
            preOCRedInput: false, segmentationContext: segCtx)
        let blockedRequests = await gate.count() - beforeBlockedStart
        let preservedBytes = (try? Data(contentsOf: manifest)) == legacyBytes
        check("S-277: Start refuses and preserves an unreadable pending journal until explicit Dismiss",
              surfacedUnreadable && blockedRequests == 0 && preservedBytes
                  && guarded.statusMessage.contains("preserved"),
              "surfaced=\(surfacedUnreadable) requests=\(blockedRequests) preserved=\(preservedBytes) status=\(guarded.statusMessage)")

        // 3. Explicit Dismiss removes the unreadable journal and allows a fresh run under the current rule.
        guarded.dismissPendingRun()
        let dismissed = !fm.fileExists(atPath: manifest.path) && guarded.pendingRunInfo == nil
        let beforeFresh = await gate.count()
        await guarded.startProcessing(
            files: [p1, p2], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "test-key",
            outputDirectory: out, batchMode: false, enableTagging: false,
            enableCollectionSegmentation: false, confirmCollectionIDs: false,
            reviewDocumentSegmentation: false, reviewFreshDocumentSegmentation: false,
            preOCRedInput: false, segmentationContext: segCtx)
        let freshRequests = await gate.count() - beforeFresh
        check("S-277: after explicit Dismiss a fresh run succeeds",
              dismissed && freshRequests == 2 && !fm.fileExists(atPath: manifest.path),
              "dismissed=\(dismissed) freshRequests=\(freshRequests)")
    }

    /// W49.proc-run-queue-verify (S-079, S-080, S-082). Reproduced first on unpatched code with the view's old guard
    /// copied in (both FAIL: the batch was dequeued); this is the fixed decision (`ProcessingRunQueue.advance`).
    private static func queueHoldsAfterStop(root: URL, check report: (String, Bool, String) -> Void) async {
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { report(name, ok, detail) }
        let queued = root.appendingPathComponent("queued.jpg")
        let stopped = OCRProcessor()
        stopped.isProcessing = true
        stopped.runQueue.enqueue([queued])
        check("a waiting batch waits for the run", !stopped.runQueue.canAdvance(stopped.runQueueConditions)
              && stopped.runQueue.wait(stopped.runQueueConditions) == .run)
        stopped.requestStop()
        check("Stop pauses the queue, so its batch waits (S-079)", !stopped.isProcessing
              && stopped.runQueue.pauseReason == .stop && stopped.runQueue.advance(stopped.runQueueConditions) == nil
              && stopped.runQueue.batchCount == 1, "paused \(String(describing: stopped.runQueue.pauseReason))")
        stopped.runQueue.togglePause()
        check("Resume Queue lets the stopped queue go on (S-082)",
              stopped.runQueue.advance(stopped.runQueueConditions)?.urls == [queued] && stopped.runQueue.isEmpty)

        let tagging = OCRProcessor()
        tagging.isProcessing = true
        tagging.runQueue.enqueue([queued])
        tagging.isProcessing = false       // as `OCRProcessor+Tagging` does before the manual tagging sheet
        tagging.awaitingManualTagging = true
        check("a run waiting in manual tagging holds the queue (S-080)",
              tagging.runQueue.advance(tagging.runQueueConditions) == nil && tagging.runQueue.batchCount == 1
              && tagging.runQueue.wait(tagging.runQueueConditions) == .review)
        tagging.awaitingManualTagging = false
        tagging.awaitingManualSegTag = true
        check("a run waiting in manual segmentation and tagging holds the queue (S-080)",
              tagging.runQueue.advance(tagging.runQueueConditions) == nil)
        tagging.awaitingManualSegTag = false
        tagging.pendingRunInfo = "interrupted"
        check("an interrupted run's box holds the queue, as it holds Start",
              tagging.runQueue.wait(tagging.runQueueConditions) == .recovery)
        tagging.pendingRunInfo = nil
        check("the finished run's queue starts its next batch", tagging.runQueue.advance(tagging.runQueueConditions) != nil)
    }

    /// The batch's requests in order, held until released; the create's reply is a job name or, failing, a 500.
    private actor BatchServer {
        var open = false
        var failCreate = false
        var urls: [String] = []
        func arrive(_ url: String) { urls.append(url) }
        func isOpen() -> Bool { open }
        func reset(failCreate: Bool) { open = false; self.failCreate = failCreate; urls = [] }
        func release() { open = true }
        func failing() -> Bool { failCreate }
        func sent() -> [String] { urls }
    }

    /// W49.proc-quit-waits-batch-submit: a quit or Stop asked while a paid batch's create request is out waits for the
    /// reply. A quit then leaves the job running, journaled as submitted, for Resume; Stop cancels it with the provider;
    /// a create that fails drops the wait, so the app stays open on the failure message.
    private static func batchSubmissionWaits(root: URL, quits: QuitCount,
                                             check: (String, Bool, String) -> Void) async {
        let server = BatchServer()
        NetworkSession.testTransport = { request in
            let url = request.url?.absoluteString ?? ""
            await server.arrive(url)
            while !(await server.isOpen()) { try await Task.sleep(nanoseconds: 20_000_000) }
            let failing = await server.failing()
            let failed = url.contains(":batchGenerateContent") && failing
            // Since W49.proc-ledger-track-paid, Stop reads the job back after the cancel and drops the journal only
            // once the provider reports it finished, so the status read answers with a cancelled job.
            let statusRead = request.httpMethod == "GET" && url.contains("batches/quit-test")
            let job = url.contains(":batchGenerateContent") ? #"{"name":"batches/quit-test"}"#
                : statusRead ? #"{"name":"batches/quit-test","metadata":{"state":"BATCH_STATE_CANCELLED"}}"# : "{}"
            let response = HTTPURLResponse(url: request.url ?? URL(string: "https://x.invalid")!,
                                           statusCode: failed ? 500 : 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data((failed ? #"{"error":{"message":"test failure"}}"# : job).utf8), response)
        }
        let image = root.appendingPathComponent("batch-page.jpg")
        let out = root.appendingPathComponent("batch-out", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard makeJPEG(image, shade: 0.4) else { check("the batch fixture is written", false, ""); return }
        let journal = OCRProcessor.pendingBatchURL
        let model = LLMModel.geminiModels[0]

        func submit(_ ask: (OCRProcessor) -> Void, failCreate: Bool = false) async -> (OCRProcessor, Bool, [String]) {
            OCRProcessor.deletePendingBatch()
            await server.reset(failCreate: failCreate)
            let processor = OCRProcessor()
            processor.taggingMode = .none
            processor.jobs = [OCRJob(sourceURL: image)]
            processor.isProcessing = true
            let run = Task {
                await processor.performBatchOCR(
                    fileURLs: [image], originalFiles: [image], provider: .gemini, model: model, thinkingLevel: nil,
                    apiKey: "test-key", outputDirectory: out, sendPreviousImage: false, enableTagging: false)
            }
            processor.processingTask = run
            let sent = await waitFor { await !server.sent().isEmpty }
            let waitable = sent && processor.ocrPhaseActive && processor.drainablePassKind == .batchSubmission
            ask(processor)
            await server.release()
            await run.value
            await processor.batchCancellationTask?.value
            try? await Task.sleep(nanoseconds: 300_000_000)
            return (processor, waitable, await server.sent())
        }

        // A quit: waits for the reply, records the job, quits, and asks the provider for nothing more.
        let quitsBefore = quits.value
        var askedMessage = ""
        let (quitter, quitWaitable, quitSent) = await submit {
            $0.beginQuitWhenPagesSaved()
            askedMessage = $0.statusMessage
        }
        _ = await waitFor { quits.value > quitsBefore }
        let kept = OCRProcessor._testReadPendingBatch(from: journal)
        check("a batch submission counts as a pass a quit can wait on", quitWaitable, quitSent.joined(separator: " "))
        check("the quit says it waits for the batch's reply", askedMessage == OCRProcessor.batchQuitWaitMessage,
              askedMessage)
        check("the quit lands once the job is journaled as submitted", quits.value == quitsBefore + 1
              && OCRProcessor.quitApproved && kept?.submissionComplete == true
              && kept?.submittedChunkIds == ["batches/quit-test"],
              "quits \(quits.value - quitsBefore), journal \(kept.map { "\($0.submittedChunkIds)" } ?? "none")")
        check("a quit neither cancels the job nor polls it", quitSent.count == 1 && !quitter.isProcessing
              && quitter.statusMessage == OCRProcessor.batchQuitRecordedMessage,
              "\(quitSent), \(quitter.statusMessage)")
        OCRProcessor.quitApproved = false

        // Stop: waits for the reply too, then cancels the job it now knows; the app stays open.
        let (stopper, _, stopSent) = await submit { $0.requestStop() }
        check("Stop during a batch submission waits, then cancels the recorded job",
              stopSent.count == 3 && stopSent[1].contains("batches/quit-test:cancel")
              && stopSent[2].contains("batches/quit-test?") && !stopper.isProcessing && !stopper.drainingPages && quits.value == quitsBefore + 1
              && !FileManager.default.fileExists(atPath: journal.path),
              "\(stopSent), journal \(FileManager.default.fileExists(atPath: journal.path) ? "kept" : "gone")")

        // Stop, then a quit: the Stop still cancels the job, and the app quits once that is done.
        let (both, _, bothSent) = await submit {
            $0.requestStop()
            $0.beginQuitWhenPagesSaved()
        }
        _ = await waitFor { quits.value > quitsBefore + 1 }
        check("a quit after Stop still cancels the job, then quits",
              bothSent.count == 3 && bothSent[1].contains("batches/quit-test:cancel")
              && bothSent[2].contains("batches/quit-test?") && quits.value == quitsBefore + 2
              && !both.isProcessing && !FileManager.default.fileExists(atPath: journal.path),
              "\(bothSent), quits \(quits.value - quitsBefore)")
        OCRProcessor.quitApproved = false

        // A create that fails: the run reports it and the quit is dropped, so the message stays on screen.
        let (failed, _, _) = await submit({ $0.beginQuitWhenPagesSaved() }, failCreate: true)
        check("a failed submission drops the waiting quit and keeps its journal", quits.value == quitsBefore + 2
              && !OCRProcessor.quitApproved && !failed.drainingPages && !failed.ocrPhaseActive && !failed.isProcessing
              && FileManager.default.fileExists(atPath: journal.path), failed.statusMessage)
        OCRProcessor.deletePendingBatch()
    }

    /// The mixed-PDF route, whose recovery record keeps each page's reading as it lands: a Stop asked while a page is
    /// read lets it land in the record (not held as "may have been billed") and starts no new page; the record stays.
    private static func mixedRouteWaits(root: URL, gate: Gate,
                                        check: (String, Bool, String) -> Void) async {
        let fm = FileManager.default
        let out = root.appendingPathComponent("mixed-out", isDirectory: true)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        let image = root.appendingPathComponent("mixed-image.jpg")
        let pdf = root.appendingPathComponent("mixed.pdf")
        let document = PDFDocument()
        for i in 0..<3 {
            let page = NSImage(size: NSSize(width: 60, height: 80))
            page.lockFocus()
            NSColor(white: 0.2 + 0.2 * Double(i), alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 60, height: 80).fill()
            page.unlockFocus()
            if let pdfPage = PDFPage(image: page) { document.insert(pdfPage, at: i) }
        }
        guard makeJPEG(image, shade: 0.5), let data = document.dataRepresentation(),
              (try? data.write(to: pdf)) != nil else {
            check("the mixed fixture is written", false, "")
            return
        }
        let files = [image, pdf]
        let model = LLMModel.geminiModels[0]
        let config = SessionProcessingConfig.fromProcessFilesRunStart()
        let mixed = OCRProcessor()
        mixed.taggingMode = .none
        guard mixed.beginMixedPDFJournal(
            originalFiles: files, pdfIndices: [1], outputDirectory: out, provider: .gemini, model: model,
            thinkingLevel: nil, batchMode: false, enableTagging: false,
            enableCollectionSegmentation: false, confirmCollectionIDs: false, reviewDocumentSegmentation: false,
            segmentationContext: SegmentationContext(previousTextCharCount: 0, sendPreviousImage: false,
                                                     customPrompt: nil, imageScale: 1),
            gatewayConfig: nil, localAgent: nil, runConfig: config) else {
            check("the mixed run's recovery record is started", false, "")
            return
        }
        mixed.jobs = files.map { OCRJob(sourceURL: $0) }
        mixed.isProcessing = true
        await gate.close()
        let before = await gate.count()
        let run = Task {
            await mixed.performMultiPagePDFReOCR(
                files: [(jobIndex: 1, url: pdf)], provider: .gemini, model: model, thinkingLevel: nil, apiKey: "",
                outputDirectory: out, runConfig: config, ocrOverride: { _ in
                    await gate.arrive()
                    while !(await gate.isOpen()) { try? await Task.sleep(nanoseconds: 20_000_000) }
                    return OCRResult(text: "MIXED-PAGE", classification: nil, errorMessage: nil, errorCode: nil)
                })
        }
        mixed.processingTask = run
        _ = await waitFor { await gate.count() > before }
        check("the mixed route counts as the pass a quit can wait on", mixed.ocrPhaseActive, "")
        mixed.requestStop()
        check("Stop in the mixed route waits for the page being read", mixed.stopWhenPagesSaved, mixed.statusMessage)
        await gate.release()
        await run.value
        _ = await waitFor { !mixed.isProcessing }
        let record = OCRProcessor.loadPendingMixedPDF()
        let sent = await gate.count() - before
        let firstPage = OCRProcessor.mixedPDFPageKey(index: 1, page: 0)
        check("the mixed route starts no page after Stop and keeps the one read", sent == 1
              && record?.pageResults[firstPage]?.text == "MIXED-PAGE"
              && record?.pageResults.count == 1 && record?.inFlightPage == nil,
              "\(sent) sent, \(record?.pageResults.keys.sorted() ?? []), in flight \(record?.inFlightPage ?? "none")")
        check("the mixed run stops with its record kept", !mixed.isProcessing && !mixed.drainingPages
              && !mixed.ocrPhaseActive && record != nil, "")
        _ = await waitFor { !mixed.mixedPDFCancellationUnwinding }
        check("the mixed run says the page being read was saved",
              mixed.statusMessage.hasSuffix(OCRProcessor.stoppedAfterDrainNote), mixed.statusMessage)
        OCRProcessor.deletePendingMixedPDF()
    }

    private static func waitFor(_ condition: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<3000 {   // 60 s: a loaded Mac can take seconds to send the first page; the checks are on order, not speed
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }

    private static func makeJPEG(_ url: URL, shade: Double) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let pixels = bitmap.bitmapData else { return false }
        memset(pixels, Int32(shade * 255), bitmap.bytesPerRow * bitmap.pixelsHigh)
        guard let data = bitmap.representation(using: .jpeg, properties: [:]) else { return false }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func finish(_ results: [String]) {
        let passed = !results.isEmpty && !results.contains { $0.hasPrefix("FAIL") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let output = ProcessInfo.processInfo.environment["RUN_QUIT_RESUME_TEST_OUT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("archiveprocessor-run-quit-resume.txt")
        try? Data(report.utf8).write(to: output, options: .atomic)
        NSLog("%@", report)
        exit(passed ? 0 : 1)
    }
}

#endif
