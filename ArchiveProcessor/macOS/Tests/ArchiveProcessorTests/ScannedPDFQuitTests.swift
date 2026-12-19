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
}

private final class ReleaseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
#endif
