#if DEBUG
import CoreGraphics
import CoreText
import XCTest

/// W49.proc-s337-verify: Scanned PDFs mode's run prompts (S-337), "Resume unfinished…" (S-338) and the locked-PDF
/// password (S-339). No OCR runs: the processor's engine is a fake, and the prompt slot is driven the way SwiftUI
/// drives a `.sheet(item:onDismiss:)` (the button sets the item to nil; `onDismiss` fires once the sheet has gone).
@MainActor
final class ScannedPDFInteractionTests: XCTestCase {
    nonisolated(unsafe) private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("scanned-pdf-interaction-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private struct Prompt: Identifiable, Sendable { let id: Int }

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

    /// Lets the main actor run until `condition` holds (the asking task's continuation is set from a later turn).
    private func settle(_ condition: () -> Bool, _ message: String) async {
        for _ in 0..<200 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), message)
    }

    // MARK: - S-337

    /// Two prompts in a row (two facing spreads, or two PDFs with selectable text): a choice in sheet 1 must not let
    /// sheet 1's late `onDismiss` answer prompt 2 with the fallback.
    func testSecondPromptIsNotAnsweredBySheetOnesDismissal() async {
        let slot = ScannedPDFPromptSlot<Prompt, String>(fallback: "fallback")
        var answers: [String] = []
        let loop = Task { @MainActor in
            for id in 1...2 {
                answers.append(await slot.ask(Prompt(id: id)))
            }
        }
        await settle({ slot.item?.id == 1 && slot.isWaiting }, "prompt 1 shows")

        // Sheet 1's button: the choice, then SwiftUI dismisses the sheet and calls onDismiss a moment later.
        slot.choose("split")
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        slot.didDismiss()

        await settle({ slot.item?.id == 2 && slot.isWaiting }, "prompt 2 shows and still waits for the user")
        XCTAssertEqual(answers, ["split"], "sheet 1's dismissal must not answer prompt 2")

        slot.choose("split")
        slot.didDismiss()
        await loop.value
        XCTAssertEqual(answers, ["split", "split"])
        XCTAssertNil(slot.item)
    }

    /// Closing a sheet without a choice (Escape, window close) answers with the fallback.
    func testDismissWithoutChoiceAnswersFallback() async {
        let slot = ScannedPDFPromptSlot<Prompt, String>(fallback: "fallback")
        let asked = Task { @MainActor in await slot.ask(Prompt(id: 1)) }
        await settle({ slot.isWaiting }, "prompt shows")
        slot.item = nil
        slot.didDismiss()
        let answer = await asked.value
        XCTAssertEqual(answer, "fallback")
    }

    /// Cancelling the run while a prompt waits ends the wait (the run's task is cancelled) and hides the sheet.
    func testCancellingTheAskingTaskEndsTheWait() async {
        let slot = ScannedPDFPromptSlot<Prompt, String>(fallback: "fallback")
        let asked = Task { @MainActor in await slot.ask(Prompt(id: 1)) }
        await settle({ slot.isWaiting }, "prompt shows")
        asked.cancel()
        let answer = await asked.value
        XCTAssertEqual(answer, "fallback")
        await settle({ slot.item == nil && !slot.isWaiting }, "sheet hidden once the wait ends")
        // The sheet's late onDismiss is harmless.
        slot.didDismiss()
        XCTAssertFalse(slot.isWaiting)
    }

    /// `cancel()` (the view going away) ends a waiting prompt.
    func testCancelEndsAWaitingPrompt() async {
        let slot = ScannedPDFPromptSlot<Prompt, String>(fallback: "fallback")
        let asked = Task { @MainActor in await slot.ask(Prompt(id: 1)) }
        await settle({ slot.isWaiting }, "prompt shows")
        slot.cancel()
        let answer = await asked.value
        XCTAssertEqual(answer, "fallback")
        XCTAssertNil(slot.item)
    }

    // MARK: - S-338

    /// After a run is cancelled partway, "Resume unfinished…" adds the same file again and starts: the file already in
    /// the list must go back in the queue and run, not be dropped as a duplicate.
    func testReAddingACancelledFileRequeuesItAndRuns() async throws {
        let a = try pdf("resume-me.pdf")
        final class Count: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
            var current: Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let runs = Count()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                runs.next() == 1
                    ? ScannedPDFEngine.Outcome(status: .cancelled, message: "Stopped.")
                    : ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            },
            checkpoints: nil
        )
        processor.add([a])
        processor.start(settings: settings())
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs.map(\.status), [.cancelled])

        // What resumeUnfinishedRuns() does.
        processor.add([a])
        XCTAssertEqual(processor.jobs.count, 1, "no duplicate row")
        XCTAssertEqual(processor.jobs.map(\.status), [.queued], "the cancelled file is queued again")
        processor.start(settings: settings())
        await processor.waitUntilFinished()
        XCTAssertEqual(runs.current, 2)
        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded])
    }

    /// Re-adding a file that needs a password does not clear its password question, and a finished file stays as it is.
    func testReAddingLeavesPasswordAndFinishedFilesAlone() async throws {
        let locked = try pdf("locked.pdf")
        let done = try pdf("done.pdf")
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                req.source.lastPathComponent == "locked.pdf"
                    ? ScannedPDFEngine.Outcome(status: .needsPassword, message: "Locked.")
                    : ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            },
            checkpoints: nil
        )
        processor.add([locked, done])
        processor.start(settings: settings())
        await processor.waitUntilFinished()
        processor.add([locked, done])
        XCTAssertEqual(processor.jobs.map(\.status), [.needsPassword, .succeeded])
        XCTAssertEqual(processor.jobs[0].message, "Locked.")
    }

    // MARK: - S-339

    /// Focusing and leaving an errored password field without typing writes nothing: the file keeps its password
    /// question and its message.
    func testUnchangedOrEmptyPasswordKeepsThePasswordQuestion() async throws {
        let locked = try pdf("ask-password.pdf")
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                req.password == "right"
                    ? ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
                    : ScannedPDFEngine.Outcome(status: .needsPassword, message: "This PDF needs its password.")
            },
            checkpoints: nil
        )
        processor.add([locked])
        let id = processor.jobs[0].id
        processor.start(settings: settings())
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs[0].status, .needsPassword)

        processor.setPassword("", for: id)
        XCTAssertEqual(processor.jobs[0].status, .needsPassword, "an untouched empty field writes nothing")
        XCTAssertEqual(processor.jobs[0].message, "This PDF needs its password.")

        processor.setPassword("wrong", for: id)
        XCTAssertEqual(processor.jobs[0].status, .queued, "a new password queues the file again")
        processor.start(settings: settings())
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs[0].status, .needsPassword)

        processor.setPassword("wrong", for: id)
        XCTAssertEqual(processor.jobs[0].status, .needsPassword, "the same password again writes nothing")
        XCTAssertEqual(processor.jobs[0].message, "This PDF needs its password.")

        processor.setPassword("right", for: id)
        XCTAssertEqual(processor.jobs[0].status, .queued)
        processor.start(settings: settings())
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs[0].status, .succeeded)
    }

    // MARK: - S-368, S-369 (W49.proc-s368-verify)

    /// A born-digital file, so the run asks its selectable-text question.
    private func bornDigital(_ name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 360, height: 288)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let text = "This page was born digital: its words are real text, drawn by a word processor rather than "
            + "photographed, and there are well over one hundred and twenty letters on it."
        for _ in 0..<2 {
            ctx.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(
                CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String):
                        CTFontCreateWithName("Helvetica" as CFString, 14, nil)])),
                CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 36, dy: 36), transform: nil), nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() { lock.lock(); value += 1; lock.unlock() }
        var current: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// S-368: a run waiting on its selectable-text question brings Scanned PDFs forward (`onNeedsAttention`) with that
    /// question's sheet. Arriving there, or coming back by hand, must not open the Setup Wizard over the run, even
    /// though setup was never completed: the wizard would take the question's place and allow settings changes mid-run.
    func testSetupWizardStaysClosedWhileARunWaitsOnItsQuestion() async throws {
        let born = try bornDigital("question.pdf")
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            },
            checkpoints: nil
        )
        let question = ScannedPDFPromptSlot<ScannedPDFJob, ScannedPDFProcessor.DigitalTextChoice>(fallback: .skip)
        processor.digitalTextPrompt = { job in await question.ask(job) }
        processor.add([born])
        var s = settings()
        s.warnDigitalText = true
        XCTAssertTrue(ScannedPDFSetupWizardPolicy.opensOnArrival(hasCompletedSetup: false,
                                                                 isRunning: processor.isRunning),
                      "first use, nothing running: the wizard opens")
        XCTAssertFalse(ScannedPDFSetupWizardPolicy.opensOnArrival(hasCompletedSetup: true, isRunning: false))

        processor.start(settings: s)
        await settle({ question.isWaiting && question.item != nil }, "the run asks its question")
        XCTAssertTrue(processor.isRunning)
        XCTAssertFalse(ScannedPDFSetupWizardPolicy.opensOnArrival(hasCompletedSetup: false,
                                                                  isRunning: processor.isRunning),
                       "a run going in Scanned PDFs keeps the wizard closed")

        question.choose(.proceed)
        question.didDismiss()
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded], "the user's answer, not the fallback, ran the file")
        XCTAssertTrue(ScannedPDFSetupWizardPolicy.opensOnArrival(hasCompletedSetup: false,
                                                                 isRunning: processor.isRunning),
                      "once the run has ended, the next arrival offers setup again")
    }

    /// S-369: a file stopped partway (its journal kept) and then skipped at the selectable-text question in a later run
    /// stays listed as skipped, and the "Unfinished run" notice offers it. "Resume unfinished…" must queue it again and
    /// run it, not leave it skipped and do nothing, or run only another file that happened to be queued.
    func testResumingASkippedUnfinishedFileQueuesItAgainAndRuns() async throws {
        let unfinished = try bornDigital("unfinished.pdf")
        let alsoSkipped = try bornDigital("also-skipped.pdf")
        let other = try pdf("other.pdf")
        let ran = Count()
        let processor = ScannedPDFProcessor(
            resolveRoute: { _ in ScannedPDFRunRoute(name: "Fake", builtIn: false, pageReader: nil) },
            runFile: { req, _, _, _, _ in
                ran.next()
                return ScannedPDFEngine.Outcome(status: .succeeded, output: req.destination, message: "Done.")
            },
            checkpoints: nil
        )
        var answers: [ScannedPDFProcessor.DigitalTextChoice] = [.skip, .skip, .proceed]
        processor.digitalTextPrompt = { _ in answers.isEmpty ? .skip : answers.removeFirst() }
        var s = settings()
        s.warnDigitalText = true
        processor.add([unfinished, alsoSkipped])
        processor.start(settings: s)
        await processor.waitUntilFinished()
        XCTAssertEqual(processor.jobs.map(\.status), [.skipped, .skipped])
        XCTAssertEqual(ran.current, 0)

        // A plain add (a drop, Add…) leaves the user's skip as it is (S-338); another file is waiting in the queue.
        processor.add([unfinished, other])
        XCTAssertEqual(processor.jobs.map(\.status), [.skipped, .skipped, .queued])

        // What resumeUnfinishedRuns() does, for the one file with an unfinished journal.
        let added = await processor.resumeCollecting([unfinished])
        XCTAssertTrue(added)
        XCTAssertEqual(processor.jobs.count, 3, "no duplicate row")
        XCTAssertEqual(processor.jobs.map(\.status), [.queued, .skipped, .queued],
                       "the skipped unfinished file is queued again; a skipped file not being resumed stays skipped")
        XCTAssertEqual(processor.jobs[0].message, "", "its skip message is cleared")
        processor.start(settings: s)
        await processor.waitUntilFinished()
        XCTAssertEqual(ran.current, 2, "the unfinished file runs, not only the other one")
        XCTAssertEqual(processor.jobs.map(\.status), [.succeeded, .skipped, .succeeded])
    }
}
#endif
