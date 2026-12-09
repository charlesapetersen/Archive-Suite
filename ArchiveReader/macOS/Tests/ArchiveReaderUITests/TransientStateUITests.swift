import XCTest

/// W40.e13 — transient states between two settled screens (`packages/UITestSupport/Runner/TransientCheck.swift`).
/// The app's DEBUG recorder samples the watched sections after every committed run-loop pass; each transition here
/// must take them from the old settled state to the new one without showing anything else on the way. Read-only:
/// nothing here writes a tag (the quality filter and the panes change only what is shown).
final class TransientStateUITests: FixtureUITestCase {

    /// The file list, the sidebar, the filter bar, the toolbar, the status bar, the tag cloud, the empty states
    /// and the preview sheet, plus every sheet.
    static let sections = ["ar.table", "ar.sidebar", "ar.filter", "ar.toolbar", "ar.status", "ar.tagCloud",
                           "ar.empty", "ar.preview", TransientCheck.sheets]

    func testCommonTransitionsShowNoTransientState() throws {
        relaunch(TransientCheck.launchArguments(sections: Self.sections))
        continueAfterFailure = true   // one flickering transition must not hide the next one's
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)

        TransientCheck.check("next file (click)", in: app, test: self) { clickRow(1) }
        TransientCheck.check("next file (down arrow)", in: app, test: self) {
            app.typeKey(.downArrow, modifierFlags: [])
        }
        TransientCheck.check("previous file (up arrow)", in: app, test: self) {
            app.typeKey(.upArrow, modifierFlags: [])
        }
        // The sidebar's folders come from the rows' paths; the GUI fixture's `Box 2/` holds one PDF for this.
        TransientCheck.check("switch folder (Box 2)", in: app, test: self) {
            let folder = app.descendants(matching: .any).matching(identifier: "ar.sidebar.folder").firstMatch
            XCTAssertTrue(folder.waitForExistence(timeout: 10), "the fixture's Box 2 subfolder should be listed")
            folder.click()
        }
        TransientCheck.check("switch to All Files", in: app, test: self) {
            app.descendants(matching: .any)["ar.sidebar.allFiles"].firstMatch.click()
        }
        app.openReaderFilters()
        TransientCheck.check("filter to Q3", in: app, test: self) {
            app.descendants(matching: .any)["ar.filter.quality.Q3"].firstMatch.click()
        }
        TransientCheck.check("clear the Q3 filter", in: app, test: self) {
            app.descendants(matching: .any)["ar.filter.quality.Q3"].firstMatch.click()
        }
        app.buttons["ar.filter.more"].click()
        clickRow(0)
        TransientCheck.check("open the preview sheet", in: app, test: self, known: Self.previewFillsIn) {
            toolbarButton("ar.toolbar.preview").click()
        }
        TransientCheck.check("close the preview sheet", in: app, test: self) {
            app.buttons["ar.preview.done"].firstMatch.click()
        }
        TransientCheck.check("hide the sidebar", in: app, test: self, known: Self.sidebarSlideOvershoot) {
            toolbarButton("ar.toolbar.sidebar").click()
        }
        TransientCheck.check("show the sidebar", in: app, test: self, known: Self.sidebarSlideOvershoot) {
            toolbarButton("ar.toolbar.sidebar").click()
        }
        TransientCheck.check("toggle the tag cloud", in: app, test: self) {
            toolbarButton("ar.toolbar.tagCloud").click()
        }
        TransientCheck.check("toggle the tag cloud back", in: app, test: self) {
            toolbarButton("ar.toolbar.tagCloud").click()
        }
    }

    /// The recorder must fail on a real flicker before its passes are trusted: with `-ArchiveTransientPlant
    /// blink` the app hides its window's content for one pass during each transition, and that must be reported.
    func testRecorderCatchesAPlantedFlicker() throws {
        relaunch(TransientCheck.launchArguments(sections: Self.sections, plant: true))
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)
        let findings = TransientCheck.check("next file, planted flicker", in: app, test: self,
                                            expectFindings: true) { clickRow(1) }
        XCTAssertTrue(findings.contains { $0.contains(" removed: ") },
                      "the planted blink should be reported as a section leaving and coming back: \(findings)")
    }

    // Two tree-only findings that the W40.e13 screen recording showed are not visible (W50.rc2-uitest-drift-reader;
    // frames 30, 67 and 74 of verification/evidence/core/W50.rc2-reverify-full-vm-suites.md, "Reader W40.e13
    // recording and frame review"). Both are intermittent, and each matcher is kept to that one shape so that any
    // other finding on the same transition still fails.

    /// The preview sheet is built from nothing: one pass before it settles, its texts are still filling in. The video
    /// shows a crossfade over the table that ends on the drawn PDF, with no wrong text on the way.
    static let previewFillsIn = [TransientCheck.KnownIssue(tag: "preview sheet fills in as it appears",
                                                           intermittent: true) { finding in
        (finding.hasPrefix("ar.preview value: step ") || finding.hasPrefix("\(TransientCheck.sheets) value: step "))
            && finding.contains(" (0 before, ")
    }]

    /// While the sidebar slides, a list cell's x lands past its settled position for a pass or two: 3 points in the
    /// recorded run, 20 in the focused rerun (596→576→599). The video shows the same rows redrawing in the space the
    /// sidebar leaves, the selection kept. More than two passes out, or more than 32 points, still fails.
    static let sidebarSlideOvershoot = [TransientCheck.KnownIssue(tag: "list cell overshoots as the sidebar slides",
                                                                  intermittent: true) { finding in
        let prefix = "ar.table geometry: AXTextField x "
        guard finding.hasPrefix(prefix),
              let track = finding.dropFirst(prefix.count).split(separator: ":").first else { return false }
        let xs = track.split(separator: "→").compactMap { Int($0) }
        guard (3...4).contains(xs.count), let first = xs.first, let last = xs.last else { return false }
        let range = min(first, last)...max(first, last)
        return xs.allSatisfy { x in x >= range.lowerBound - 32 && x <= range.upperBound + 32 }
    }]

    /// `FixtureUITestCase.setUp` has already launched with the fixture; relaunch with the recorder switched on.
    private func relaunch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments += arguments
        app.launch()
        app.activate()
        XCTAssertTrue(table.waitForExistence(timeout: 10), "Table should appear after the relaunch")
        waitForRows(minimum: 1, timeout: 15)
    }
}

/// The analysis's self-test, outside the fixture class so it runs even where the GUI fixture is absent.
final class TransientCheckSelfTests: XCTestCase {
    func testTransientAnalysisCatchesPlantedFlickers() {
        TransientCheckSelfTest.run()
    }
}
