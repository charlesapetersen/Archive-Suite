import XCTest

/// W50.beta2-proc-r5-progress-and-skip-stage and W50.beta2-proc-r5-resume-skip-dating: the two buttons on an
/// interrupted run's card.
final class ResumeStageSkipsTests: XCTestCase {
    func testNothingSkippedByDefault() {
        let none = ResumeStageSkips()
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(none.skipsPass(datesOnly: false))
        XCTAssertFalse(none.skipsPass(datesOnly: true))
        XCTAssertFalse(none.dropsDating(datesOnly: false))
    }

    func testSkipTaggingPassesOverOnlyTheTaggingPass() {
        let skips = ResumeStageSkips(tagging: true)
        XCTAssertTrue(skips.skipsPass(datesOnly: false))
        XCTAssertFalse(skips.skipsPass(datesOnly: true))
        XCTAssertFalse(skips.dropsDating(datesOnly: false), "the whole pass goes, so there is nothing to trim")
        XCTAssertEqual(skips.statusMessage(datesOnly: false), "Skipped tagging. Writing PDFs…")
    }

    func testSkipDatingKeepsTaggingButNotItsDating() {
        let skips = ResumeStageSkips(dating: true)
        XCTAssertFalse(skips.skipsPass(datesOnly: false), "tagging still runs")
        XCTAssertTrue(skips.dropsDating(datesOnly: false), "but without dating")
        XCTAssertTrue(skips.skipsPass(datesOnly: true), "a dating-only pass is passed over")
        XCTAssertFalse(skips.dropsDating(datesOnly: true))
        XCTAssertEqual(skips.statusMessage(datesOnly: true), "Skipped dating. Writing PDFs…")
    }

    func testBothSkipsDropEverything() {
        let skips = ResumeStageSkips(tagging: true, dating: true)
        XCTAssertTrue(skips.skipsPass(datesOnly: false))
        XCTAssertTrue(skips.skipsPass(datesOnly: true))
        XCTAssertFalse(skips.dropsDating(datesOnly: false))
    }

    func testConsumeUsesEachRequestUpOnce() {
        var skips = ResumeStageSkips(tagging: true, dating: true)
        XCTAssertEqual(skips.consume(datesOnly: false), "Skipped tagging. Writing PDFs…")
        XCTAssertEqual(skips, ResumeStageSkips(dating: true))
        XCTAssertNil(skips.consume(datesOnly: false), "a second tagging pass is not skipped")
        XCTAssertEqual(skips.consume(datesOnly: true), "Skipped dating. Writing PDFs…")
        XCTAssertTrue(skips.isEmpty)
        var dating = ResumeStageSkips(dating: true)
        XCTAssertNil(dating.consume(datesOnly: false), "Skip Dating leaves a tagging pass to run")
        XCTAssertEqual(dating, ResumeStageSkips(dating: true), "and keeps its request for the dating trim")
    }
}
