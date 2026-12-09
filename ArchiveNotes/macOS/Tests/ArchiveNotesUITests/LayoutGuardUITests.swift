import XCTest
import AppKit   // NSScreen — the narrow-and-tall stacked sweep

/// W40.e9 — the layout guard (`packages/UITestSupport/LayoutGuard.swift`) over Notes' main screens: the note
/// window with a note open in the editor and inspector, and the Extracts window with an extract open (the owner's
/// report of `W40.fix-notes-row-clip` was the Extracts list; its every-cell-fits check is this sweep). Each at its typical and minimum size, on open and
/// once settled; one test per appearance, because the appearance is a launch argument
/// (`-ArchiveUITestAppearance`, read by the app's DEBUG `UITestAppearance`). Read-only: nothing here
/// edits the fixture.
final class LayoutGuardUITests: NotesFixtureUITestCase {

    private var dark = false
    private var restoreWidePanes = false
    /// W48.notes-stacked-layout: the sweeps also run with the list above the note.
    private var layout = Layout.sideBySide
    // The sweep toggles the inspector. Leave its setting writable by the app.
    override var layoutLaunchArguments: [String] {
        ["-an.layoutMode", layout.rawValue] + (layout == .stacked ? ["-an.listHeight", "240"] : [])
    }
    override var extraLaunchArguments: [String] {
        let appearance = dark ? LayoutGuard.darkModeArguments : LayoutGuard.lightModeArguments
        return appearance + (restoreWidePanes ? [
            "-an.windowWidth", "640", "-an.windowHeight", "660",
            "-an.treeWidth", "300", "-an.detailWidth", "420",
        ] : [])
    }

    func testMainScreensLayOutInLightMode() throws {
        try withFixture { sweepMainScreens(appearance: "light") }
    }

    func testMainScreensLayOutInDarkMode() throws {
        dark = true
        try withFixture { sweepMainScreens(appearance: "dark") }
    }

    func testMainScreensLayOutStackedInLightMode() throws {
        layout = .stacked
        try withFixture { sweepMainScreens(appearance: "light-stacked"); sweepNarrowAndTall(appearance: "light-stacked") }
    }

    func testMainScreensLayOutStackedInDarkMode() throws {
        dark = true
        layout = .stacked
        try withFixture { sweepMainScreens(appearance: "dark-stacked"); sweepNarrowAndTall(appearance: "dark-stacked") }
    }

    /// The stacked layout's other extreme: as narrow as the window goes and as tall as the screen allows. The list
    /// and the note then share one column, so the sweep checks neither is squeezed out.
    private func sweepNarrowAndTall(appearance: String) {
        let window = mainWindow
        app.activate()
        // The Extracts window `sweepMainScreens` opened restores where an earlier test left it, and in a whole-suite
        // run that was exactly over the note window (both at (393,264) 767×759; runs 18 and 20): the corner drag below
        // then pressed Extracts, the note window stayed 759 pt tall and the sweep failed, while alone, with Extracts
        // restored offset, the same drag took. This sweep is of the note window alone, so close Extracts first.
        let extracts = app.windows["Extracts"]
        if extracts.exists {
            let close = extracts.buttons[XCUIIdentifierCloseWindow]
            if close.waitForExistence(timeout: 5), close.isHittable { close.click() }
            XCTAssertTrue(extracts.waitForNonExistence(timeout: 8), "the Extracts window should close before the drag")
            LayoutGuard.waitUntilSettled(window)
        }
        // As tall as the screen allows from where the window opened: down to the top of the Dock. The window is not
        // moved up first, because a synthesized title-bar drag never moved it in the VM, fast or slow; checking
        // "100 pt taller" instead made the sweep pass or fail on where an earlier test had left the window
        // (759 → 918 from y 191, 759 → 845 from y 264; W48.appearance-notes).
        let screen = NSScreen.main?.frame.height ?? 1000
        let dockTop = screen - (NSScreen.main?.visibleFrame.minY ?? 0)   // top-left coordinates, as XCUITest's
        let before = window.frame
        LayoutGuard.dragCorner(of: window, to: CGPoint(x: before.maxX, y: screen - 8))
        LayoutGuard.waitUntilSettled(window)
        print("[layout] narrow and tall, \(appearance): window \(before.size) → \(window.frame.size) at y "
              + "\(window.frame.minY), Dock top \(dockTop), screen \(screen)")
        // No shorter (a window an earlier test left reaching the Dock already cannot grow), and down to the Dock.
        XCTAssertGreaterThanOrEqual(window.frame.height, before.height, "the window should not have shrunk")
        XCTAssertGreaterThanOrEqual(window.frame.maxY, dockTop - 8, "the window should reach down to the Dock")
        // The minimum size was swept above; this is one more size, not a resize check.
        LayoutGuard.sweep(window, screen: "note window, narrow and tall, \(appearance)", in: self, resize: false,
                          ignore: isHarness)
        let list = window.tables.firstMatch
        let divider = window.descendants(matching: .any)["an.divider.list"]
        let editor = window.scrollViews.containing(.textView, identifier: "an.editor.text").firstMatch
        XCTAssertTrue(list.exists && divider.exists && editor.exists, "the list, divider and editor should all show")
        XCTAssertLessThanOrEqual(list.frame.maxY, divider.frame.midY, "the list should sit above the divider")
        XCTAssertGreaterThan(editor.frame.height, 150, "the note should keep a usable editor when tall and narrow")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-narrow-tall-\(appearance).png")
        try? window.screenshot().pngRepresentation.write(to: url, options: .atomic)
    }

    func testUndersizedSavedWindowWithWidePanes() throws {
        restoreWidePanes = true
        try withFixture {
            sweepMainScreens(appearance: "restored-wide-panes")
            let extracts = app.windows["Extracts"]
            for state in ["hidden", "shown"] {
                extracts.buttons["an.toggleTree"].firstMatch.click()
                LayoutGuard.waitUntilSettled(extracts)
                XCTAssertEqual(extracts.descendants(matching: .any)["an.sidebar.newFolder"].firstMatch.exists,
                               state == "shown", "the sidebar must actually be \(state)")
                LayoutGuard.sweep(extracts, screen: "wide panes, sidebar \(state)", in: self, ignore: isHarness)
            }
            checkMinimumControls(extracts, name: "sidebar-restored")
        }
    }

    private func sweepMainScreens(appearance: String) {
        continueAfterFailure = true   // a layout failure on one screen must not hide the next screen's
        assertLayout(layout, in: mainWindow)
        open(Self.idPlain, in: mainWindow)
        let inspector = mainWindow.descendants(matching: .any)["an.inspector"].firstMatch
        if !inspector.exists {
            mainWindow.buttons["an.inspector.toggle"].firstMatch.click()
            XCTAssertTrue(inspector.waitForExistence(timeout: 5), "the toolbar should open the inspector")
        }
        LayoutGuard.sweep(mainWindow, screen: "note window, \(appearance)", in: self,
                          ignore: isHarness)
        checkMinimumControls(mainWindow, name: "note-\(appearance)")

        let windowMenu = app.menuBars.menuBarItems["Window"]
        XCTAssertTrue(windowMenu.waitForExistence(timeout: 10), "the Window menu should exist")
        windowMenu.click()
        let item = app.menuItems["Extracts"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Window ▸ Extracts should be offered")
        item.click()
        let extracts = app.windows["Extracts"]
        XCTAssertTrue(extracts.waitForExistence(timeout: 15), "the Extracts window should be open")
        open(Self.idExtract, in: extracts)
        LayoutGuard.sweep(extracts, screen: "extracts window, \(appearance)", in: self,
                          ignore: isHarness)
        checkMinimumControls(extracts, name: "extracts-\(appearance)")
    }

    /// These controls were entirely off-window before W40.fix-notes-narrow-window. Check reachability
    /// as well as the sweep's geometry, and retain the actual minimum-size pixels on green runs too.
    private func checkMinimumControls(_ window: XCUIElement, name: String) {
        checkEditorShare(window, name: "\(name)-typical")
        let frame = window.frame
        LayoutGuard.dragCorner(of: window, to: CGPoint(x: frame.minX + 40, y: frame.minY + 40))
        LayoutGuard.waitUntilSettled(window)
        for id in ["an.sidebar.newFolder", "an.editor.rawToggle"] {
            let control = window.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(control.exists && control.isHittable, "\(id) must be reachable at minimum width")
        }
        let removes = window.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "an.locations.remove."))
        XCTAssertGreaterThan(removes.count, 0, "the selected fixture item has a location")
        for control in removes.allElementsBoundByIndex {
            revealInInspector(control, in: window)
            XCTAssertTrue(control.isHittable, "a location's remove button must be reachable at minimum width")
        }
        checkEditorShare(window, name: name)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-minimum-\(name).png")
        do {
            try window.screenshot().pngRepresentation.write(to: url, options: .atomic)
            print("[shot] minimum-\(name): wrote \(url.path)")
        } catch {
            XCTFail("could not retain minimum-window screenshot: \(error)")
        }
    }

    /// W40.fix-notes-editor-squeezed, then W40.notes-detail-layout: the note's fields are in the inspector at the
    /// window's right, so the editor takes the note pane between its header and the tag bar. It must be usable and
    /// taller than the header and the tag bar together (stacked, the list above takes its own share), the tag bar
    /// under it; closing the inspector (⌥⌘I) must not take the editor away, and ⌥⌘I brings it back.
    private func checkEditorShare(_ window: XCUIElement, name: String) {
        let editor = window.scrollViews.containing(.textView, identifier: "an.editor.text").firstMatch
        let inspector = window.descendants(matching: .any)["an.inspector"]
        let tagBar = window.descendants(matching: .any)["an.tagbar"]
        let header = window.descendants(matching: .any)["an.detail.header"]
        guard editor.exists, inspector.exists, tagBar.exists, header.exists else {
            XCTFail("\(name): the editor, the inspector and the tag bar should all be shown")
            return
        }
        print("[layout] \(name): editor \(Int(editor.frame.height)) pt, tag bar \(Int(tagBar.frame.height)) pt, " +
              "inspector \(Int(inspector.frame.width)) pt wide, window " +
              "\(Int(window.frame.width))×\(Int(window.frame.height)) pt")
        XCTAssertGreaterThan(editor.frame.height, 100, "\(name): the editor should stay usable")
        XCTAssertGreaterThan(editor.frame.height, header.frame.height + tagBar.frame.height,
                             "\(name): the editor should be the larger share of the note pane")
        XCTAssertGreaterThanOrEqual(tagBar.frame.minY, editor.frame.maxY - 1, "\(name): the tag bar should be under the editor")
        XCTAssertGreaterThanOrEqual(inspector.frame.minX, editor.frame.maxX - 1,
                                    "\(name): the inspector should be right of the note")
        app.typeKey("i", modifierFlags: [.command, .option])
        LayoutGuard.waitUntilSettled(window)
        XCTAssertFalse(inspector.exists, "\(name): ⌥⌘I should close the inspector")
        XCTAssertTrue(editor.exists, "\(name): the editor stays with the inspector closed")
        let closedURL = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-minimum-\(name)-noinspector.png")
        try? window.screenshot().pngRepresentation.write(to: closedURL, options: .atomic)
        app.typeKey("i", modifierFlags: [.command, .option])   // the choice is remembered; leave it as later tests expect
        LayoutGuard.waitUntilSettled(window)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "\(name): ⌥⌘I should bring the inspector back")
    }

    /// Scroll the inspector until `control` is inside it: Locations sits below the fields, under the fold in a short
    /// window.
    private func revealInInspector(_ control: XCUIElement, in window: XCUIElement) {
        let scroll = window.descendants(matching: .any)["an.inspector"].firstMatch
        guard scroll.exists else { return }
        for _ in 0..<10 where !(control.frame.minY >= scroll.frame.minY && control.frame.maxY <= scroll.frame.maxY) {
            scroll.scroll(byDeltaX: 0, deltaY: control.frame.maxY > scroll.frame.maxY ? -60 : 60)
        }
    }

    /// UI-test-only harness elements (`ArchiveNotesApp` adds them only under the UITest launch arguments): the
    /// 1-line status probes drawn behind the panes, and the editor's test-button strip. Not product layout.
    private func isHarness(_ node: LayoutNode) -> Bool {
        node.identifier.hasPrefix("an.status.") || node.identifier.hasPrefix("an.editor.test.")
            || node.identifier.hasPrefix("an.sidebar.test.")   // the drop-highlight seam, a 2 pt hidden label
    }

    private func open(_ id: String, in window: XCUIElement) {
        let title = window.descendants(matching: .any)["an.cell.title.\(id)"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the seeded row \(id) should be listed")
        title.click()
    }
}

/// The checker's self-test, outside the fixture class so it runs even where the GUI fixture is absent.
final class LayoutGuardSelfTests: XCTestCase {
    func testLayoutGuardCatchesPlantedDefects() {
        LayoutGuardSelfTest.run()
    }
}
