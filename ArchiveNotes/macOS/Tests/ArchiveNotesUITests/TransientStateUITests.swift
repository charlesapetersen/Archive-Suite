import AppKit   // NSPasteboard: the S-233 clipboard link
import XCTest

/// W40.e13 — transient states between two settled screens (`packages/UITestSupport/Runner/TransientCheck.swift`).
/// The app's DEBUG recorder samples the watched sections after every committed run-loop pass; each transition here
/// must take them from the old settled state to the new one without showing anything else on the way. This is the
/// owner's report of the inspector flickering on every note change (`W40.fix-notes-inspector-jitter`), put where a
/// test can see it, with a link holding the inspector's header and the editor's text to the same pass. Read-only: nothing here edits the fixture (the smart-folder sheet is cancelled).
final class TransientStateUITests: NotesFixtureUITestCase {

    /// The panes the transitions below change: the inspector (and its Locations block), the editor, the list,
    /// the sidebar and the filter bar, plus every sheet.
    static let sections = ["an.detail", "an.locations", "an.zotero", "an.editor", "an.list", "an.sidebar",
                           "an.filter", TransientCheck.sheets,
                           "!an.editor.test."]   // the UITest button strip, which reports internals

    /// The inspector's header and the editor's text both show the selected note, so a note change must change them in
    /// the same pass (`W40.fix-notes-inspector-jitter`: the screen video showed the new header over the previous body
    /// for 100–133 ms, which each section alone passes).
    static let links = [TransientLink(first: "an.detail.header", second: "an.editor.text")]

    private var plant = false
    private var pinnedLayout: Layout? = .sideBySide
    override var layoutLaunchArguments: [String] { pinnedLayout.map(Self.layoutArguments) ?? [] }
    override var extraLaunchArguments: [String] {
        TransientCheck.launchArguments(sections: Self.sections, links: Self.links, plant: plant)
    }

    /// W40.fix-notes-inspector-flicker: resizing the note for the inspector must not make it blink or reverse
    /// direction. Exercise the toolbar and the menu/shortcut separately: each used to request its own animation.
    /// Record this test with TRANSIENT_VIDEO=1 to check the rendered text and source chip between settled states.
    func testInspectorTogglesKeepTheNoteStableInBothLayouts() throws {
        pinnedLayout = nil
        try withFixture {
            let window = mainWindow
            _ = selectItem(uuid: Self.idReader)
            let editor = window.textViews["an.editor.text"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            let body = editor.value as? String
            XCTAssertFalse(body?.isEmpty ?? true, "exercise a loaded note with a source chip")
            let inspector = window.descendants(matching: .any)["an.inspector"].firstMatch
            let toggle = window.buttons["an.inspector.toggle"].firstMatch
            @MainActor func menu(_ title: String) {
                app.menuBars.menuBarItems["View"].click()
                app.menuItems[title].click()
            }
            defer { menu("Side by Side") }
            if !inspector.exists { toggle.click() }
            for (layout, title) in [(Layout.sideBySide, "Side by Side"), (.stacked, "List Above Note")] {
                menu(title)
                assertLayout(layout, in: window)
                for route in ["toolbar", "shortcut", "menu"] {
                    for showing in [false, true] {
                        TransientCheck.check("\(layout.rawValue) \(route) \(showing ? "show" : "hide") inspector",
                                             in: app, test: self) {
                            switch route {
                            case "toolbar": toggle.click()
                            case "shortcut": app.typeKey("i", modifierFlags: [.command, .option])
                            default: menu(showing ? "Show Inspector" : "Hide Inspector")
                            }
                        }
                        XCTAssertEqual(inspector.exists, showing)
                        XCTAssertEqual(editor.value as? String, body, "the same note stays loaded")
                    }
                }
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("uitest-inspector-stable-\(layout.rawValue).png")
                try window.screenshot().pngRepresentation.write(to: url)
                print("[shot] inspector-stable-\(layout.rawValue): wrote \(url.path)")
            }
        }
    }

    func testCommonTransitionsShowNoTransientState() throws {
        // S-233: a Zotero link on the clipboard draws the editor's "Zotero link on clipboard" banner (`an.zotero.banner`)
        // on every note that does not carry it. An earlier test in a full run used to leave one there, so the banner's
        // blink on a note change showed on some runs only; put one there on every run. The app reads it at launch.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("zotero://select/library/items/S233BLNK", forType: .string)
        defer { NSPasteboard.general.clearContents() }
        try withFixture {
            continueAfterFailure = true   // one flickering transition must not hide the next one's
            let window = mainWindow
            XCTAssertTrue(window.waitForExistence(timeout: 15))
            row(Self.idPlain, in: window).click()

            TransientCheck.check("next note (click)", in: app, test: self) {
                row(Self.idReader, in: window).click()
            }
            TransientCheck.check("next note (down arrow)", in: app, test: self) {
                app.typeKey(.downArrow, modifierFlags: [])
            }
            TransientCheck.check("previous note (up arrow)", in: app, test: self) {
                app.typeKey(.upArrow, modifierFlags: [])
            }
            TransientCheck.check("switch folder (Reading)", in: app, test: self) {
                folder("Reading", in: window).click()
            }
            TransientCheck.check("switch folder (Ideas)", in: app, test: self) {
                folder("Ideas", in: window).click()
            }
            TransientCheck.check("switch to an empty folder (Inbox)", in: app, test: self) {
                folder("Inbox", in: window).click()
            }
            TransientCheck.check("switch to All Notes", in: app, test: self) {
                window.descendants(matching: .any)["an.sidebar.allNotes"].firstMatch.click()
            }
            TransientCheck.check("filter by kind", in: app, test: self) {
                kindFilter(in: window, to: "Extracts")
            }
            TransientCheck.check("filter back to all kinds", in: app, test: self) {
                kindFilter(in: window, to: "All")
            }
            TransientCheck.check("activate a filter to reveal Save", in: app, test: self) {
                window.descendants(matching: .any)["an.filter.quality.1"].firstMatch.click()
            }
            TransientCheck.check("open the smart-folder sheet", in: app, test: self) {
                window.buttons["an.filter.save"].click()
            }
            TransientCheck.check("close the smart-folder sheet", in: app, test: self) {
                window.sheets.firstMatch.buttons["Cancel"].click()
            }
            TransientCheck.check("clear the filter", in: app, test: self) {
                window.buttons["an.filter.clear"].click()
            }
            TransientCheck.check("hide the folder tree", in: app, test: self) {
                window.descendants(matching: .any)["an.toggleTree"].firstMatch.click()
            }
            // The tree slides in from nothing, so one pass can read its rows before their final text. The
            // recorded frames show the same rows settling in place with no blank or reversal
            // (W50.rc2-reverify-full-vm-suites, W40.e13 frame review). Only that reveal is tolerated: a blank,
            // reversal, structure or geometry finding still fails.
            let treeReveal = TransientCheck.KnownIssue(tag: "W50.rc2-reverify-full-vm-suites tree reveal",
                                                       intermittent: true) {
                $0.hasPrefix("an.sidebar value: ") && $0.contains(" (0 before, ")
            }
            TransientCheck.check("show the folder tree", in: app, test: self, known: [treeReveal]) {
                window.descendants(matching: .any)["an.toggleTree"].firstMatch.click()
            }
        }
    }

    /// The recorder must fail on a real flicker before its passes are trusted: with `-ArchiveTransientPlant
    /// blink` the app hides its window's content for one pass during each transition, and that must be reported.
    func testRecorderCatchesAPlantedFlicker() throws {
        plant = true
        try withFixture {
            let window = mainWindow
            XCTAssertTrue(window.waitForExistence(timeout: 15))
            row(Self.idPlain, in: window).click()
            let findings = TransientCheck.check("next note, planted flicker", in: app, test: self,
                                                expectFindings: true) {
                row(Self.idReader, in: window).click()
            }
            XCTAssertTrue(findings.contains { $0.contains(" removed: ") },
                          "the planted blink should be reported as a section leaving and coming back: \(findings)")
        }
    }

    private func row(_ id: String, in window: XCUIElement) -> XCUIElement {
        let title = window.descendants(matching: .any)["an.cell.title.\(id)"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the seeded row \(id) should be listed")
        return title
    }

    private func folder(_ name: String, in window: XCUIElement) -> XCUIElement {
        let row = window.descendants(matching: .any).matching(identifier: "an.sidebar.folder")
            .matching(NSPredicate(format: "value ==[c] %@ OR label ==[c] %@", name, name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the \(name) folder row should be visible")
        return row
    }

    /// The kind picker is a segmented control; its segments surface as buttons or radio buttons.
    private func kindFilter(in window: XCUIElement, to title: String) {
        let kind = window.descendants(matching: .any)["an.filter.kind"].firstMatch
        XCTAssertTrue(kind.waitForExistence(timeout: 10), "the kind filter should exist")
        let segment = [kind.radioButtons[title], kind.buttons[title]].first { $0.exists }
        XCTAssertNotNil(segment, "the kind filter should offer \(title)")
        segment?.click()
    }
}

/// The analysis's self-test, outside the fixture class so it runs even where the GUI fixture is absent.
final class TransientCheckSelfTests: XCTestCase {
    func testTransientAnalysisCatchesPlantedFlickers() {
        TransientCheckSelfTest.run()
    }
}
