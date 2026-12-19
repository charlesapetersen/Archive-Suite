#if DEBUG
import CoreGraphics
import VisionOCRKit
import XCTest

/// W49.proc-s340-verify (S-341): a quit while Scanned PDFs works stops the run and waits for it to wind down, and a
/// budgeted child (qpdf writing a split copy) is adopted on the run's control so Cancel stops it at once.
@MainActor
final class ScannedPDFQuitTests: XCTestCase {
    nonisolated(unsafe) private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanned-pdf-quit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func pdf(_ name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 200, height: 300)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    private func settings() -> ScannedPDFSettings {
        var s = ScannedPDFSettings(readerTag: "direct|OpenRouter|some/model")
        s.besideOriginal = true
        s.warnDigitalText = false
        s.splitFacingSpreads = false
        s.openWhenDone = false
        return s
    }

    private func waitFor(_ flag: ReleaseFlag) async throws {
        for _ in 0..<500 where !flag.isSet { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(flag.isSet, "the fake file never started")
    }

    /// The quit gate sees a running list, and stopping it for a quit returns only once the run has ended.
    func testQuitStopsTheRunAndWaitsForItToEnd() async throws {
        let reading = ReleaseFlag()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { _, control, _, _, _ in
                // A file that only stops when cancelled, as a long book does.
                reading.set()
                while !control.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                return ScannedPDFEngine.Outcome(status: .cancelled, message: "Stopped.")
            },
            checkpoints: nil
        )
        processor.add([try pdf("book.pdf")])
        processor.start(settings: settings())
        try await waitFor(reading)
        XCTAssertTrue(ScannedPDFProcessor.running.contains { $0 === processor }, "the quit gate must see the run")

        let stopped = expectation(description: "done after the run ends")
        var runningWhenDone = true
        var allStopped = false
        ScannedPDFProcessor.stopAllForQuit { ended in
            runningWhenDone = processor.isRunning
            allStopped = ended
            stopped.fulfill()
        }
        XCTAssertTrue(ScannedPDFProcessor.isStoppingForQuit, "a second quit meanwhile is not asked again")
        await fulfillment(of: [stopped], timeout: 10)
        XCTAssertFalse(runningWhenDone, "the quit goes ahead only once the run has wound down")
        XCTAssertTrue(allStopped)
        XCTAssertFalse(ScannedPDFProcessor.isStoppingForQuit)
        XCTAssertEqual(processor.jobs.map(\.status), [.cancelled])
        XCTAssertFalse(ScannedPDFProcessor.running.contains { $0 === processor })
    }

    /// A run that will not stop in time still ends the wait, so the quit goes ahead.
    func testQuitGoesAheadWhenARunWillNotStop() async throws {
        let reading = ReleaseFlag()
        let release = ReleaseFlag()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { _, _, _, _, _ in
                reading.set()
                while !release.isSet { try? await Task.sleep(for: .milliseconds(10)) }
                return ScannedPDFEngine.Outcome(status: .cancelled, message: "Stopped.")
            },
            checkpoints: nil
        )
        processor.add([try pdf("stuck.pdf")])
        processor.start(settings: settings())
        try await waitFor(reading)
        let stopped = expectation(description: "done after the timeout")
        var allStopped = true
        ScannedPDFProcessor.stopAllForQuit(timeout: .milliseconds(200)) { ended in
            allStopped = ended
            stopped.fulfill()
        }
        await fulfillment(of: [stopped], timeout: 10)
        XCTAssertFalse(allStopped, "the wait ran out with the run still going")
        XCTAssertFalse(ScannedPDFProcessor.isStoppingForQuit)
        release.set()
        await processor.waitUntilFinished()
    }

    /// qpdf under a budget that never reports a cancel: only adoption on the control can stop it, and Cancel must.
    func testBudgetedChildIsAdoptedSoCancelStopsIt() async throws {
        let control = RunControl()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        let started = Date()
        let finished = Task.detached { () -> Process.TerminationReason in
            let budget = PDFChildBudget(seconds: 60, isCancelled: { false })
            _ = try? budget.capture(process, adoptingOn: control)
            return process.terminationReason
        }
        for _ in 0..<200 where !process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(200))
        control.cancel()
        let reason = await finished.value
        XCTAssertEqual(reason, .uncaughtSignal, "Cancel signals the adopted child")
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "stopped at once, not after its 30 seconds")
    }

    /// W49.proc-s340-residuals (b): quitting while both a Files run and a Scanned PDFs run are active cancels Files
    /// on Quit Now, waits for Scanned PDFs to remove its `.scannedpdf-*` staging folder, and only then terminates.
    func testFilesAndScannedPDFsQuitNowWaitsForStagingCleanup() async throws {
        let reading = ReleaseFlag()
        let staging = scratch.appendingPathComponent(".scannedpdf-quit-test-\(UUID().uuidString)", isDirectory: true)
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { _, control, _, _, _ in
                try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: staging) }
                reading.set()
                while !control.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                // Simulate cleanup delay so an immediate terminate would leave the staging folder behind.
                try? await Task.sleep(for: .milliseconds(80))
                return ScannedPDFEngine.Outcome(status: .cancelled, message: "Stopped.")
            },
            checkpoints: nil
        )
        processor.add([try pdf("book.pdf")])
        processor.start(settings: settings())
        try await waitFor(reading)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.path))

        let coordinator = ProcessorQuitCoordinator()
        var filesRunning = 1
        var filesCancelled = false
        var filesQuitApproved = false
        var notedScannedPDFs = false
        var filesPrompts = 0
        let terminated = expectation(description: "app terminates after staging cleanup")
        var stagingPresentAtTerminate = true
        var followUpReply: ProcessorQuitCoordinator.Reply?

        var makeHooks: (() -> ProcessorQuitCoordinator.Hooks)!
        makeHooks = {
            ProcessorQuitCoordinator.Hooks(
                filesQuitApproved: { filesQuitApproved },
                setFilesQuitApproved: { filesQuitApproved = $0 },
                filesRunningCount: { filesRunning },
                filesAllCanWait: { true },
                beginFilesQuitWhenPagesSaved: { false },
                cancelFilesRuns: { filesCancelled = true },
                scannedPDFsRunning: { !ScannedPDFProcessor.running.isEmpty },
                scannedPDFsStopping: { ScannedPDFProcessor.isStoppingForQuit },
                stopScannedPDFs: { done in ScannedPDFProcessor.stopAllForQuit(done: done) },
                askFilesQuit: { _, alsoScannedPDFs in
                    filesPrompts += 1
                    notedScannedPDFs = alsoScannedPDFs
                    return .quitNow
                },
                askScannedPDFsQuit: { XCTFail("should not ask a second quit alert"); return true },
                askWaitingQueueQuit: { true },
                terminateApp: {
                    stagingPresentAtTerminate = FileManager.default.fileExists(atPath: staging.path)
                    followUpReply = coordinator.shouldTerminate(using: makeHooks())
                    terminated.fulfill()
                }
            )
        }

        let firstReply = coordinator.shouldTerminate(using: makeHooks())
        XCTAssertEqual(firstReply, .terminateCancel, "must wait for Scanned PDFs cleanup before terminating")
        XCTAssertTrue(filesCancelled, "Files run is cancelled immediately")
        XCTAssertTrue(notedScannedPDFs, "Files quit alert is told Scanned PDFs are also running")

        // A second ⌘Q while waiting for cleanup must neither re-prompt nor terminate early.
        let secondReply = coordinator.shouldTerminate(using: makeHooks())
        XCTAssertEqual(secondReply, .terminateCancel)
        XCTAssertEqual(filesPrompts, 1)

        await fulfillment(of: [terminated], timeout: 10)
        XCTAssertFalse(stagingPresentAtTerminate, ".scannedpdf-* staging folder must be removed before terminate")
        XCTAssertEqual(followUpReply, .terminateNow, "follow-up terminate proceeds without re-prompting even if Files is still unwinding")
        XCTAssertFalse(filesQuitApproved, "quit approval is consumed on terminateNow so a cancelled ManualReviewQuit cannot leak it")
        XCTAssertEqual(filesPrompts, 1)
        filesRunning = 0
        makeHooks = nil
    }

    /// W49.proc-s340-residuals (b): after Files finishes draining ("Quit When Pages Are Saved", `quitApproved == true`),
    /// a Scanned PDFs run that was already running when the Files alert appeared is stopped and waited on for cleanup
    /// without a second alert; one started *after* that alert still asks before stopping.
    func testFilesQuitWhenPagesSavedWaitsForScannedPDFsCleanup() async throws {
        let reading = ReleaseFlag()
        let staging = scratch.appendingPathComponent(".scannedpdf-drain-test-\(UUID().uuidString)", isDirectory: true)
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { _, control, _, _, _ in
                try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: staging) }
                reading.set()
                while !control.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                try? await Task.sleep(for: .milliseconds(80))
                return ScannedPDFEngine.Outcome(status: .cancelled, message: "Stopped.")
            },
            checkpoints: nil
        )
        processor.add([try pdf("book.pdf")])
        processor.start(settings: settings())
        try await waitFor(reading)

        let coordinator = ProcessorQuitCoordinator()
        var filesRunning = 1
        var filesQuitApproved = false
        let terminated = expectation(description: "terminates after Scanned PDFs cleanup")
        var stagingPresentAtTerminate = true
        var followUpReply: ProcessorQuitCoordinator.Reply?

        var makeHooks: (() -> ProcessorQuitCoordinator.Hooks)!
        makeHooks = {
            ProcessorQuitCoordinator.Hooks(
                filesQuitApproved: { filesQuitApproved },
                setFilesQuitApproved: { filesQuitApproved = $0 },
                filesRunningCount: { filesRunning },
                filesAllCanWait: { true },
                beginFilesQuitWhenPagesSaved: { true },
                cancelFilesRuns: {},
                scannedPDFsRunning: { !ScannedPDFProcessor.running.isEmpty },
                scannedPDFsStopping: { ScannedPDFProcessor.isStoppingForQuit },
                stopScannedPDFs: { done in ScannedPDFProcessor.stopAllForQuit(done: done) },
                askFilesQuit: { _, alsoScannedPDFs in
                    XCTAssertTrue(alsoScannedPDFs)
                    return .waitForPages
                },
                askScannedPDFsQuit: { XCTFail("no second alert when Scanned PDFs was already warned in the Files alert"); return false },
                askWaitingQueueQuit: { true },
                terminateApp: {
                    stagingPresentAtTerminate = FileManager.default.fileExists(atPath: staging.path)
                    followUpReply = coordinator.shouldTerminate(using: makeHooks())
                    terminated.fulfill()
                }
            )
        }

        // 1. User chooses "Quit When Pages Are Saved" while both are running.
        XCTAssertEqual(coordinator.shouldTerminate(using: makeHooks()), .terminateCancel)
        // 2. Files finishes draining and triggers terminate with quitApproved = true.
        filesRunning = 0
        filesQuitApproved = true
        XCTAssertEqual(coordinator.shouldTerminate(using: makeHooks()), .terminateCancel)
        await fulfillment(of: [terminated], timeout: 10)
        XCTAssertFalse(stagingPresentAtTerminate)
        XCTAssertEqual(followUpReply, .terminateNow)
        XCTAssertFalse(filesQuitApproved)
        makeHooks = nil
    }

    /// W49.proc-s340-residuals (b): if Scanned PDFs starts *after* the user chose "Quit When Pages Are Saved",
    /// completing the Files drain asks before stopping the new Scanned PDFs run, and cancelling clears `quitApproved`.
    func testScannedPDFsStartedDuringFilesDrainStillAsksBeforeStopping() {
        let coordinator = ProcessorQuitCoordinator()
        var filesQuitApproved = true
        var askedScannedPDFs = 0
        let reply = coordinator.shouldTerminate(using: .init(
            filesQuitApproved: { filesQuitApproved },
            setFilesQuitApproved: { filesQuitApproved = $0 },
            filesRunningCount: { 0 },
            filesAllCanWait: { false },
            beginFilesQuitWhenPagesSaved: { false },
            cancelFilesRuns: {},
            scannedPDFsRunning: { true },
            scannedPDFsStopping: { false },
            stopScannedPDFs: { _ in XCTFail("must not stop when user cancels") },
            askFilesQuit: { _, _ in XCTFail("no Files alert"); return .cancel },
            askScannedPDFsQuit: { askedScannedPDFs += 1; return false },
            askWaitingQueueQuit: { true },
            terminateApp: { XCTFail("must not terminate when user cancels") }
        ))
        XCTAssertEqual(reply, .terminateCancel)
        XCTAssertEqual(askedScannedPDFs, 1)
        XCTAssertFalse(filesQuitApproved, "cancelling clears filesQuitApproved")
    }

    /// W49.proc-s340-residuals (c): a run question asked while an Archival Photos sheet is up defers and switches
    /// to Scanned PDFs once the sheet closes (if the question is still waiting), and drops the retry if cancelled
    /// or if the user opens Scanned PDFs first.
    func testAttentionGateDefersWhileSheetIsUpAndRetriesOnceClosed() {
        let gate = ScannedPDFAttentionGate()
        gate.setActive(false)
        var activations = 0

        // 1. Sheet is up in Archival Photos: defer instead of switching now.
        gate.requestAttention(sheetIsUp: true) { activations += 1 }
        XCTAssertEqual(activations, 0)
        XCTAssertTrue(gate.isPending)

        // 2. A chained sheet is still up when the first closes: keep waiting.
        gate.retryIfNeeded(sheetIsUp: true, hasWaitingPrompt: true) { activations += 1 }
        XCTAssertEqual(activations, 0)
        XCTAssertTrue(gate.isPending)

        // 3. All sheets closed and the prompt is still waiting: switch now.
        gate.retryIfNeeded(sheetIsUp: false, hasWaitingPrompt: true) { activations += 1 }
        XCTAssertEqual(activations, 1)
        XCTAssertFalse(gate.isPending)

        // 4. Deferred while sheet is up, but the run was cancelled before the sheet closed: do not switch.
        gate.requestAttention(sheetIsUp: true) { activations += 1 }
        XCTAssertTrue(gate.isPending)
        gate.retryIfNeeded(sheetIsUp: false, hasWaitingPrompt: false) { activations += 1 }
        XCTAssertEqual(activations, 1)
        XCTAssertFalse(gate.isPending)

        // 5. Deferred while sheet is up, then the user switches to Scanned PDFs manually: clears pending.
        gate.requestAttention(sheetIsUp: true) { activations += 1 }
        XCTAssertTrue(gate.isPending)
        gate.setActive(true)
        XCTAssertFalse(gate.isPending)
        gate.retryIfNeeded(sheetIsUp: false, hasWaitingPrompt: true) { activations += 1 }
        XCTAssertEqual(activations, 1)
    }
}

private final class ReleaseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
#endif
