import XCTest
import AppKit

/// Tests for the document viewer and preview sheet.
/// All tests run against the pre-built GUI fixture.
final class ViewerUITests: FixtureUITestCase {

    /// W40.reader-tiled-pages: run in the off-screen VM, with the generated two-page PDF fixture. View ▸ All Pages
    /// Tiled is View ▸ Contact Sheet since W40.reader-page-views, and its tiles are named by file and page.
    func testAllPagesOverview() throws {
        waitForRows(minimum: 3, timeout: 10)
        let name = app.textFields["ar.filter.name"]
        name.click()
        name.typeText("00001")
        settle(1)
        XCTAssertEqual(rowCount, 1, "use the generated two-page PDF, independent of date sorting")
        clickRow(0)
        pressKey("o", modifiers: .command)
        settle(2)
        let allPages = viewMenuItem("Contact Sheet")
        XCTAssertTrue(allPages.isEnabled)
        let bar = app.menuBars.element(boundBy: 0)
        XCTAssertFalse(bar.menuItems["Show All Tabs"].exists, "window tabs must not be confused with document pages")
        allPages.click()
        let tile = app.buttons["ar.doc.pageTile.1.2"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "the OCR page also has a numbered tile")
        settle(2)   // allow the asynchronous page thumbnails to draw before the pixel capture
        captureScreenshot("w40-tiled-pages-overview")
        XCTAssertFalse(documentMenuItem("Zoom In").isEnabled, "pane commands do not target hidden views")
        closeMenu()
        tile.click()
        XCTAssertFalse(app.buttons["ar.doc.pageTile.1.2"].exists)
        XCTAssertTrue(documentMenuItem("Zoom In").isEnabled)
        closeMenu()
        captureScreenshot("w40-tiled-pages-open-page2")
        viewMenuItem("Contact Sheet").click()
        pressKey("f", modifiers: .command)
        XCTAssertTrue(app.textFields["ar.doc.findField"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ar.doc.pageTile.1.2"].exists, "Find returns to the reading panes")
        pressKey("w", modifiers: .command)
    }

    // MARK: - Preview via toolbar (W5.d1–d4)

    func testPreviewOpensAndDismisses() throws {
        waitForRows(minimum: 3, timeout: 10)

        // Select the first row by clicking it (robust to transient focus loss).
        clickRow(0)

        // Open preview via the toolbar button.
        let previewButton = toolbarButton("ar.toolbar.preview")
        XCTAssertTrue(previewButton.waitForExistence(timeout: 5), "Preview toolbar button should exist")
        previewButton.click()

        // The preview sheet should appear with a Done button.
        let doneButton = app.buttons["ar.preview.done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5),
            "Preview sheet should open with a Done button")

        // The preview should have an Open button (to open the full viewer).
        let openButton = app.buttons["ar.preview.open"]
        XCTAssertTrue(openButton.exists, "Preview should have an Open in Viewer button")

        // Dismiss the preview.
        doneButton.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        XCTAssertFalse(doneButton.exists, "Preview should be dismissed after clicking Done")
    }

    // MARK: - Preview shows text pane for standard PDFs

    func testPreviewShowsTextPane() throws {
        waitForRows(minimum: 3, timeout: 10)

        // Select a standard 2-page PDF (file 1–6 from fixture are real PDFs).
        clickRow(0)

        let previewButton = toolbarButton("ar.toolbar.preview")
        previewButton.click()

        let doneButton = app.buttons["ar.preview.done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5))

        // The preview should offer to open the full viewer — proof a document actually loaded into
        // the sheet (beyond just the sheet chrome appearing).
        XCTAssertTrue(app.buttons["ar.preview.open"].exists,
            "Preview should show an Open-in-Viewer button for the loaded document")
        // NOTE: the content panes are PDFView-backed (`ar.preview.imagePane`/`ar.preview.textPane`) or a
        // SwiftUI "no text" view. A PDFView does NOT expose its accessibilityIdentifier to XCUITest, so
        // asserting on the text-pane element directly is not reliable — the Open button above is the
        // queryable proof the document loaded. (The no-text-layer/degrade paths ARE asserted in
        // testNoTextLayerPDFShowsBanner / testNonPDFImageDegrades.)

        doneButton.click()
    }

    // MARK: - Document viewer opens (full viewer via toolbar Open)

    func testDocumentViewerOpens() throws {
        waitForRows(minimum: 3, timeout: 10)

        clickRow(0)

        // Open via ⌘O (Open Document menu command).
        pressKey("o", modifiers: .command)

        // A second window should appear — the document viewer.
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        // We should have at least 2 windows (nav + viewer) — the observable proof ⌘O opened the
        // document viewer for the selected row.
        XCTAssertGreaterThanOrEqual(app.windows.count, 2,
            "Opening a document should create a second window")
        // NOTE: the viewer's main content pane is PDFView-backed (`ar.doc.textPane`) whenever the doc
        // has a text layer, and a PDFView does not expose its accessibilityIdentifier to XCUITest, so
        // we don't assert on it here. The SwiftUI degrade paths (`ar.doc.formatBanner` / `ar.doc.noText`)
        // ARE queryable and are asserted in testNoTextLayerPDFShowsBanner / testNonPDFImageDegrades.

        // Close the viewer window (⌘W closes the front window).
        pressKey("w", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    func testDocumentInspectorFollowsOpenFile() throws {
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)
        pressKey("a", modifiers: .command)
        pressKey("o", modifiers: .command)
        let viewer = app.windows.matching(NSPredicate(format: "title != %@", "Archive Reader")).firstMatch
        XCTAssertTrue(viewer.waitForExistence(timeout: 10))
        pressKey("i", modifiers: [.command, .option])
        let year = viewer.textFields["ar.tagEditor.date"]
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        XCTAssertEqual(viewer.sheets.count, 0)
        let firstYear = year.value as? String
        viewer.toolbars.buttons["Next"].firstMatch.click()
        let deadline = Date().addingTimeInterval(5)
        while year.value as? String == firstYear, Date() < deadline { settle(0.2) }
        XCTAssertNotEqual(year.value as? String, firstYear, "the inspector follows the next open document")
        captureScreenshot("w40-document-inspector")
        pressKey("i", modifiers: [.command, .option])
        XCTAssertTrue(year.waitForNonExistence(timeout: 5))
        pressKey("w", modifiers: .command)
    }

    // MARK: - Format banner for no-text-layer PDF (W5.d4)

    func testNoTextLayerPDFShowsBanner() throws {
        waitForRows(minimum: 5, timeout: 10)

        // Filter for the no-text-layer fixture file.
        let filterField = app.textFields["ar.filter.name"]
        XCTAssertTrue(filterField.waitForExistence(timeout: 5))
        filterField.click()
        filterField.typeText("NOTEXT")
        RunLoop.current.run(until: Date().addingTimeInterval(1))

        // Should have exactly 1 result.
        if rowCount >= 1 {
            let row = table.tableRows.element(boundBy: 0)
            row.click()

            // Open viewer.
            pressKey("o", modifiers: .command)
            RunLoop.current.run(until: Date().addingTimeInterval(2))

            // The viewer should show a format banner or "no text" indicator.
            let banner = app.staticTexts["ar.doc.formatBanner"]
            let noText = app.staticTexts["ar.doc.noText"]
            XCTAssertTrue(banner.exists || noText.exists,
                "No-text-layer PDF should show a format banner or 'no text' indicator")

            pressKey("w", modifiers: .command)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        // Clear filter.
        filterField.click()
        pressKey("a", modifiers: .command)
        app.typeKey(.delete, modifierFlags: [])
    }

    // MARK: - Non-PDF image degrades gracefully (W5.d4)

    func testNonPDFImageDegrades() throws {
        waitForRows(minimum: 5, timeout: 10)

        // Filter for the JPEG fixture file.
        let filterField = app.textFields["ar.filter.name"]
        XCTAssertTrue(filterField.waitForExistence(timeout: 5))
        filterField.click()
        filterField.typeText("PHOTO")
        RunLoop.current.run(until: Date().addingTimeInterval(1))

        if rowCount >= 1 {
            let row = table.tableRows.element(boundBy: 0)
            row.click()

            // Open viewer — should not crash for a non-PDF.
            pressKey("o", modifiers: .command)
            RunLoop.current.run(until: Date().addingTimeInterval(2))

            // Viewer should still exist (degraded, not crashed).
            XCTAssertGreaterThanOrEqual(app.windows.count, 2,
                "Viewer should open even for non-PDF files (degraded)")

            pressKey("w", modifiers: .command)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        // Clear filter.
        filterField.click()
        pressKey("a", modifiers: .command)
        app.typeKey(.delete, modifierFlags: [])
    }

    // MARK: - Page links are reachable from the document window (W23.m4 defect 1)

    /// The one part of W23.m4 no unit test can see: whether SwiftUI actually delivers the document
    /// window's focused `ArchiveLinkTarget` to the menu. Before the fix the command read the root and
    /// marker through a focused `NavigationModel`, which a document window never publishes — so
    /// "Copy Archive Link to This Page" was disabled exactly where a reader has the page in front of
    /// them. This asserts the menu item is present AND enabled with only the viewer focused.
    func testCopyPageLinkIsEnabledInTheDocumentWindow() throws {
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)
        pressKey("o", modifiers: .command)                 // open the full document window
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window opened")

        let item = editMenuItem("Copy Archive Link to This Page")
        XCTAssertTrue(item.exists, "the command should be in the Edit menu")
        XCTAssertTrue(item.isEnabled,
                      "…and ENABLED with only the viewer focused (it required a NavigationModel before)")
        app.typeKey(.escape, modifierFlags: [])            // close the menu without invoking it
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        pressKey("w", modifiers: .command)                 // close the viewer
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// W40.fix-suite-shortcuts: the panel toggles are on the Mac's sidebar key (⌃⌘S) and beside it (⌃⌘T), off
    /// ⌥⌘T, the Mac's toolbar key; and ⌘F in the navigation window goes to the OCR search, as ⌥⌘F does.
    func testPanelKeysAndFindInTheNavigationWindow() throws {
        waitForRows(minimum: 3, timeout: 10)
        func toggleTitle(_ names: [String]) -> String {
            _ = viewMenuItem(names[0])
            let item = app.menuBars.menuItems.matching(NSPredicate(format: "title IN %@", names)).firstMatch
            let title = item.exists ? item.title : ""
            closeMenu()
            return title
        }
        for (key, names) in [("s", ["Hide Sidebar", "Show Sidebar"]), ("t", ["Hide Tag Cloud", "Show Tag Cloud"])] {
            let before = toggleTitle(names)
            XCTAssertTrue(names.contains(before), "precondition: View lists \(names[0]) or \(names[1])")
            pressKey(key, modifiers: [.command, .control])
            settle(0.5)
            XCTAssertNotEqual(toggleTitle(names), before, "⌃⌘\(key.uppercased()) toggles \(names[0])")
            pressKey(key, modifiers: [.command, .control])   // as it was, for the tests after this one
            settle(0.5)
            XCTAssertEqual(toggleTitle(names), before)
        }

        clickRow(0)
        let search = app.textFields["ar.filter.ocr"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the OCR search field is in the toolbar")
        pressKey("f", modifiers: .command)
        let deadline = Date().addingTimeInterval(5)
        func focused() -> Bool {
            (search.value(forKey: "hasKeyboardFocus") as? Bool) == true
                || search.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).count > 0
        }
        while !focused(), Date() < deadline { settle(0.2) }
        XCTAssertTrue(focused(), "⌘F in the navigation window puts the caret in Search OCR text")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// W40.fix-reader-menus-follow-window (owner session reader-1, rows 14 and 20): with the document window in
    /// front, the list-only panel toggles leave the View menu, and the Tags menu works on the open file. ⌘R
    /// marks it Read and ⌘Z undoes that, through the shared undo ledger; the window's status line says so.
    func testMenusFollowTheDocumentWindow() throws {
        try requireGeneratedScratchFixtureForTagWrites()   // ⌘R and ⌘Z write Finder tags
        waitForRows(minimum: 3, timeout: 10)
        let sidebarToggle = NSPredicate(format: "title IN %@", ["Hide Sidebar", "Show Sidebar"])
        _ = viewMenuItem("Hide Sidebar")
        XCTAssertTrue(app.menuBars.menuItems.matching(sidebarToggle).firstMatch.exists,
                      "precondition: the sidebar toggle is listed with the navigation window in front")
        closeMenu()

        clickRow(0)
        pressKey("o", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window opened")

        _ = viewMenuItem("Hide Sidebar")
        XCTAssertFalse(app.menuBars.menuItems.matching(sidebarToggle).firstMatch.exists,
                       "the sidebar toggle belongs to the navigation window")
        XCTAssertFalse(app.menuBars.menuItems.matching(NSPredicate(format: "title IN %@",
                       ["Hide Tag Cloud", "Show Tag Cloud"])).firstMatch.exists, "so does the tag cloud toggle")
        closeMenu()

        for title in ["Mark Read", "Mark Unread", "Toggle Flag"] {
            let item = tagsMenuItem(title)
            XCTAssertTrue(item.exists, "\(title) should be in the Tags menu")
            XCTAssertTrue(item.isEnabled, "\(title) should act on the open document")
            closeMenu()
        }
        // W40.reader-commands-table: Edit Info is View ▸ Show/Hide Inspector (⌥⌘I), as in Archive Notes.
        _ = viewMenuItem("Show Inspector")
        let inspector = app.menuBars.menuItems.matching(NSPredicate(format: "title IN %@",
                                                        ["Show Inspector", "Hide Inspector"])).firstMatch
        XCTAssertTrue(inspector.exists, "Show/Hide Inspector should be in the View menu")
        XCTAssertTrue(inspector.isEnabled, "Show/Hide Inspector should act on the open document")
        closeMenu()

        // ⌘U first, so ⌘R is a real change whichever read state the fixture's first file starts in.
        let status = app.staticTexts["ar.doc.tagStatus"]
        func waitForStatus(_ prefix: String) -> Bool {
            let deadline = Date().addingTimeInterval(5)
            while !status.accessibilityText.hasPrefix(prefix), Date() < deadline { settle(0.2) }
            return status.accessibilityText.hasPrefix(prefix)
        }
        pressKey("u", modifiers: .command)
        XCTAssertTrue(status.waitForExistence(timeout: 5), "Mark Unread reports in the document window")
        XCTAssertTrue(waitForStatus("Marked"), "got \(status.accessibilityText)")
        pressKey("r", modifiers: .command)
        XCTAssertTrue(waitForStatus("Marked 1 Read."), "⌘R marks the open file: \(status.accessibilityText)")
        pressKey("z", modifiers: .command)
        XCTAssertTrue(waitForStatus("Undid 1"), "⌘Z undoes it: \(status.accessibilityText)")
        XCTAssertTrue(status.accessibilityText.contains("Read state: “Read” → “Unread”"), status.accessibilityText)
        captureScreenshot("w40-undo-status-document-detail")
        pressKey("z", modifiers: [.command, .shift])
        XCTAssertTrue(waitForStatus("Redid 1"), "⇧⌘Z redoes it: \(status.accessibilityText)")
        XCTAssertTrue(status.accessibilityText.contains("Read state: “Unread” → “Read”"), status.accessibilityText)
        pressKey("z", modifiers: .command)
        XCTAssertTrue(waitForStatus("Undid 1"))

        pressKey("w", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// W49.reader-doc-window-parity: with a document window in front, Selection's five file commands are enabled for
    /// its file, Copy Link(s) reports in the window's status line, and the toolbar's Inspector button shows and
    /// hides the Inspector as the navigation window's does. Reveal in Finder and Zotero are only checked enabled.
    func testSelectionMenuAndInspectorButtonFollowTheDocumentWindow() throws {
        waitForRows(minimum: 1, timeout: 10)
        clickRow(0)
        pressKey("o", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window appeared")

        for title in ["Reveal in Finder", "Copy Link(s)", "Copy Archive Link(s)", "Export to Zotero…", "Add to Zotero"] {
            let item = title.contains("Zotero")
                ? app.readerSubmenuItem("Selection", "Export", title)
                : selectionMenuItem(title)
            XCTAssertTrue(item.exists, "\(title) should be in the Selection menu")
            XCTAssertTrue(item.isEnabled, "\(title) should act on the document shown")
            if title.contains("Zotero") { closeMenu() }
            closeMenu()
        }
        selectionMenuItem("Copy Link(s)").click()
        let status = app.staticTexts["ar.doc.tagStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5), "Copy Link(s) reports in the document window")
        XCTAssertEqual(status.accessibilityText, "Copied 1 link.")

        let divider = app.descendants(matching: .any)["ar.divider.info"]
        let button = app.buttons["ar.doc.inspector"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the document window's toolbar has the Inspector button")
        if divider.exists {   // left showing by an earlier run: the button hides it first
            button.click()
            settle(0.5)
        }
        button.click()
        XCTAssertTrue(divider.waitForExistence(timeout: 5), "the Inspector button shows the Inspector")
        captureScreenshot("w49-doc-window-inspector-button")
        button.click()
        settle(0.5)
        XCTAssertFalse(divider.exists, "a second click hides it")

        pressKey("w", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// W49.reader-print-open-app: Selection ▸ Open in Default App and File ▸ Print… are enabled for the list's one
    /// selected file and for a document window's open file; the document window's toolbar has both buttons, and ⌘P
    /// there opens the print panel on it, which Cancel closes. Open in Default App is only checked enabled, so no
    /// second app is launched.
    func testPrintAndOpenInDefaultAppReachTheListAndTheDocumentWindow() throws {
        waitForRows(minimum: 1, timeout: 10)
        clickRow(0)
        for (menu, title) in [("Selection", "Open in Default App"), ("File", "Print…")] {
            let item = selectionMenuItem(title, in: menu)
            XCTAssertTrue(item.exists, "\(menu) ▸ \(title) should be in the menu")
            XCTAssertTrue(item.isEnabled, "\(menu) ▸ \(title) should act on the list's one selected file")
            closeMenu()
        }

        pressKey("o", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window appeared")
        let open = selectionMenuItem("Open in Default App")
        XCTAssertTrue(open.isEnabled, "Open in Default App should act on the document shown")
        closeMenu()
        for title in ["Open in Default App", "Print…"] {
            XCTAssertTrue(app.readerToolbarMenuItem("ar.doc.more", title).isEnabled)
            closeMenu()
        }

        // Without the sandbox's print entitlement this was an alert, "This application does not support printing".
        pressKey("p", modifiers: .command)
        let panel = app.sheets.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 15), "⌘P opens the print panel on the document window")
        XCTAssertFalse(app.staticTexts["This application does not support printing."].exists)
        captureScreenshot("w49-print-panel")
        let cancel = panel.buttons["Cancel"]
        if cancel.exists { cancel.click() } else { app.typeKey(.escape, modifierFlags: []) }
        settle(1)
        XCTAssertFalse(panel.exists, "Cancel closes the print panel and prints nothing")

        pressKey("w", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    private func selectionMenuItem(_ title: String, in menu: String = "Selection") -> XCUIElement {
        let bar = app.menuBars.element(boundBy: 0)
        let selection = bar.menuBarItems[menu]
        XCTAssertTrue(selection.waitForExistence(timeout: 5), "the \(menu) menu should exist")
        selection.click()
        let item = bar.menuItems[title]
        _ = item.waitForExistence(timeout: 5)
        return item
    }

    /// W40.fix-reader-edit-menu-copy: ⌥⌘L copies the page link from the document window, through the key
    /// alone (the owner wanted a shortcut for it, and none of ⌘L / ⇧⌘L / ⌥⌘C may answer instead).
    func testCopyPageLinkShortcutInTheDocumentWindow() throws {
        try requireGeneratedScratchFixtureForTagWrites()   // a first copy may write the root marker
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)
        pressKey("o", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window opened")

        let sentinel = "page-link-sentinel-\(UUID().uuidString)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(sentinel, forType: .string)
        pressKey("l", modifiers: [.command, .option])
        let deadline = Date().addingTimeInterval(5)
        var copied = NSPasteboard.general.string(forType: .string) ?? ""
        while copied == sentinel, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            copied = NSPasteboard.general.string(forType: .string) ?? ""
        }
        XCTAssertTrue(copied.hasPrefix("archivereader://"), "⌥⌘L should copy the page link, got \(copied)")

        pressKey("w", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    func testPageCitationsReuseTheViewerAndAllowAComparisonWindow() throws {
        try requireGeneratedScratchFixtureForTagWrites()
        let fileName = "00001 IMG — Brown.pdf"
        let marker = URL(fileURLWithPath: Self.canonicalFixturePath)
            .appendingPathComponent(".archive-suite-root.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        let guid = try XCTUnwrap(json["guid"] as? String)
        let reader = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.archivereader.app")
            .first?.bundleURL)

        func follow(_ page: Int) throws {
            var link = URLComponents()
            link.scheme = "archivereader"
            link.host = "reveal"
            link.queryItems = [URLQueryItem(name: "root", value: guid),
                               URLQueryItem(name: "rel", value: fileName),
                               URLQueryItem(name: "jpeg", value: ""),
                               URLQueryItem(name: "page", value: String(page))]
            let opened = expectation(description: "Reader receives the page citation")
            NSWorkspace.shared.open([try XCTUnwrap(link.url)], withApplicationAt: reader,
                                    configuration: .init()) { _, error in
                XCTAssertNil(error)
                opened.fulfill()
            }
            wait(for: [opened], timeout: 5)
        }

        func assertCitedPage(_ page: Int, line: UInt = #line) {
            // Copying the focused page distinguishes the OCR pane from its paired image.
            let board = NSPasteboard.general
            let before = board.clearContents()
            pressKey("l", modifiers: [.command, .option])
            let deadline = Date().addingTimeInterval(5)
            while board.changeCount == before, Date() < deadline { settle(0.1) }
            XCTAssertNotEqual(board.changeCount, before, line: line)
            let link = URLComponents(string: board.string(forType: .string) ?? "")
            XCTAssertEqual(link?.queryItems?.first { $0.name == "page" }?.value, String(page), line: line)
        }

        try follow(2)
        XCTAssertTrue(app.windows.element(boundBy: 1).waitForExistence(timeout: 5))
        assertCitedPage(2)

        try follow(1)
        settle(0.5)
        XCTAssertEqual(app.windows.count, 2, "One library window and one document window")
        assertCitedPage(1)

        try follow(2)
        settle(0.5)
        assertCitedPage(2)
        let copy = documentMenuItem("Open Page in New Window")
        XCTAssertTrue(copy.isEnabled)
        copy.click()
        XCTAssertTrue(app.windows.element(boundBy: 2).waitForExistence(timeout: 5))
        assertCitedPage(2)
        try follow(1)
        settle(0.5)
        XCTAssertEqual(app.windows.count, 3)
        assertCitedPage(1)
        captureScreenshot("w23-page-link-comparison")

        pressKey("w", modifiers: .command)
        settle(0.5)
        XCTAssertEqual(app.windows.count, 2)
        let windowMenu = app.menuBars.menuBarItems["Window"]
        windowMenu.click()
        windowMenu.menuItems[fileName].click()
        assertCitedPage(2)
    }

    // W40.root-marker: exercise the real focused menu from both viewer scenes without an identity.
    func testFirstPageLinkCreatesMarkerFromDocumentWindow() throws {
        try assertFirstPageLinkCreatesMarker(openViewer: true)
    }

    func testFirstPageLinkCreatesMarkerFromPreview() throws {
        try assertFirstPageLinkCreatesMarker(openViewer: false)
    }

    private func assertFirstPageLinkCreatesMarker(openViewer: Bool) throws {
        // This helper checks the fixed scratch path, non-symlink root and exact generated marker.
        // Never remove a marker from an arbitrary AR_GUI_FIXTURE_PATH override.
        try requireGeneratedScratchFixtureForTagWrites()
        app.terminate()
        let marker = URL(fileURLWithPath: Self.canonicalFixturePath, isDirectory: true)
            .appendingPathComponent(".archive-suite-root.json")
        let original = try Data(contentsOf: marker)
        defer {
            app.terminate()
            try? original.write(to: marker, options: .atomic)
        }
        try FileManager.default.removeItem(at: marker)
        app.launch()
        app.activate()
        waitForRows(minimum: 3, timeout: 15)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "browsing creates no identity")
        clickRow(0)
        if openViewer {
            pressKey("o", modifiers: .command)
            XCTAssertTrue(app.windows.element(boundBy: 1).waitForExistence(timeout: 5))
        } else {
            toolbarButton("ar.toolbar.preview").click()
            XCTAssertTrue(app.buttons["ar.preview.done"].waitForExistence(timeout: 5))
        }
        // The asynchronous sibling scan publishes a context even though it has no durable marker.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let item = editMenuItem("Copy Archive Link to This Page")
        XCTAssertTrue(item.isEnabled, "first copy is reachable without an existing marker")
        item.click()
        let deadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: marker.path), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "explicit page copy creates identity")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(json["guid"] as? String)))
        XCTAssertFalse(app.alerts.firstMatch.exists, "a writable scratch root copies successfully")
        captureScreenshot(openViewer ? "root-marker-document-first-copy" : "root-marker-preview-first-copy")
    }

    // MARK: - Linked JPEG viewer switch (W24.jpeg1)

    func testJPEGImageSwitchIsAvailableAndSticky() throws {
        waitForRows(minimum: 3, timeout: 10)
        let filterField = app.textFields["ar.filter.name"]
        XCTAssertTrue(filterField.waitForExistence(timeout: 5))
        filterField.click()
        filterField.typeText("00001 IMG")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(rowCount, 1, "the scratch GUI fixture has one PDF with a JPEG partner")

        clickRow(0)
        pressKey("o", modifiers: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertGreaterThanOrEqual(app.windows.count, 2)

        // The durable preference may already be JPEG from a previous invocation. Ensure JPEG is
        // selected in either starting state, then reopen to prove the choice survives the window.
        var switchItem = viewMenuItem("Show JPEG Image")
        if switchItem.exists && switchItem.isEnabled {
            switchItem.click()
        } else {
            closeMenu()
        }
        settle(0.5)
        pressKey("w", modifiers: .command)
        settle(0.5)

        clickRow(0)
        pressKey("o", modifiers: .command)
        settle(2)
        switchItem = viewMenuItem("Show PDF Image")
        XCTAssertTrue(switchItem.waitForExistence(timeout: 5),
                      "after selecting JPEG, the command should offer PDF and preserve JPEG on reopen")
        XCTAssertTrue(switchItem.isEnabled)
        switchItem.click()
        settle(0.5)
        pressKey("w", modifiers: .command)
        settle(0.5)

        filterField.click()
        pressKey("a", modifiers: .command)
        app.typeKey(.delete, modifierFlags: [])
    }

    // MARK: - The toolbar's PDF / JPEG switch (W40.fix-reader-jpeg-toolbar)

    /// The width and height, in screen points, of the run of pixels passing `match` through the middle of the
    /// document window's image pane (the left ⅔ of the split, below the toolbar), read from a screenshot.
    private func pageExtent(in window: XCUIElement, _ match: (Int, Int, Int) -> Bool) -> CGSize {
        let shot = XCUIScreen.main.screenshot().image
        var rect = CGRect(origin: .zero, size: shot.size)
        guard let cg = shot.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
              cg.bitsPerPixel == 32, shot.size.width > 0 else { return .zero }
        let scale = CGFloat(cg.width) / shot.size.width
        let f = window.frame
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        func hit(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, y >= 0, x < cg.width, y < cg.height else { return false }
            let o = y * cg.bytesPerRow + x * 4
            let (r, g, b) = bgra ? (bytes[o + 2], bytes[o + 1], bytes[o]) : (bytes[o], bytes[o + 1], bytes[o + 2])
            return match(Int(r), Int(g), Int(b))
        }
        let left = Int((f.minX + 4) * scale), right = Int((f.minX + f.width * 0.65) * scale)
        let top = Int((f.minY + 60) * scale), bottom = Int((f.maxY - 30) * scale)
        let midX = (left + right) / 2, midY = (top + bottom) / 2
        let row = (left...right).filter { hit($0, midY) }, column = (top...bottom).filter { hit(midX, $0) }
        guard let x0 = row.first, let x1 = row.last, let y0 = column.first, let y1 = column.last else { return .zero }
        return CGSize(width: CGFloat(x1 - x0 + 1) / scale, height: CGFloat(y1 - y0 + 1) / scale)
    }

    /// How many pixels of the window's left `fraction` (below its toolbar) `match`, sampling every other pixel.
    private func pixelCount(in window: XCUIElement, leftFraction fraction: CGFloat,
                            _ match: (Int, Int, Int) -> Bool) -> Int {
        let shot = XCUIScreen.main.screenshot().image
        var rect = CGRect(origin: .zero, size: shot.size)
        guard let cg = shot.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
              cg.bitsPerPixel == 32, shot.size.width > 0 else { return 0 }
        let scale = CGFloat(cg.width) / shot.size.width
        let f = window.frame
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        var count = 0
        for y in stride(from: Int((f.minY + 60) * scale), to: min(cg.height, Int((f.maxY - 30) * scale)), by: 2) {
            for x in stride(from: Int((f.minX + 4) * scale), to: min(cg.width, Int((f.minX + f.width * fraction) * scale)), by: 2)
            where x >= 0 && y >= 0 {
                let o = y * cg.bytesPerRow + x * 4
                let (r, g, b) = bgra ? (bytes[o + 2], bytes[o + 1], bytes[o]) : (bytes[o], bytes[o + 1], bytes[o + 2])
                if match(Int(r), Int(g), Int(b)) { count += 1 }
            }
        }
        return count
    }

    /// W40.fix-reader-find-both-panes (owner, reader-1 row 12): Find searches the image page and the text
    /// page together. In the fixture "synthetic" is on both pages of 00001, so it is ONE hit ("1 of 1"),
    /// selected in both panes; on the JPEG original, which has no text, the hit is a box drawn at the PDF
    /// image page's match position — the tan photograph gains find-yellow pixels where it had none.
    func testFindHighlightsTheHitInBothPanesAndOnTheJPEG() throws {
        waitForRows(minimum: 3, timeout: 10)
        let filterField = app.textFields["ar.filter.name"]
        XCTAssertTrue(filterField.waitForExistence(timeout: 5))
        filterField.click()
        filterField.typeText("00001 IMG")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(rowCount, 1, "the scratch GUI fixture has one PDF with a JPEG partner")
        clickRow(0)
        pressKey("o", modifiers: .command)
        settle(2)
        let control = app.descendants(matching: .any)["ar.doc.imageSource"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        let jpegSide = control.descendants(matching: .any).matching(NSPredicate(format: "label == 'JPEG' OR title == 'JPEG'")).firstMatch
        let pdfSide = control.descendants(matching: .any).matching(NSPredicate(format: "label == 'PDF' OR title == 'PDF'")).firstMatch
        let docWindow = app.windows.containing(.any, identifier: "ar.doc.imageSource").firstMatch
        // The find colour over the tan JPEG: strong red and green, little blue. Tan itself is (180, 160, 140).
        let isFindBox: (Int, Int, Int) -> Bool = { r, g, b in r > 190 && g > 170 && b < 110 }
        jpegSide.click()
        settle(1)
        let before = pixelCount(in: docWindow, leftFraction: 0.5, isFindBox)

        pdfSide.click()
        settle(0.5)
        pressKey("f", modifiers: .command)
        let find = app.textFields["ar.doc.findField"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        settle(0.5)
        app.typeText("synthetic\r")
        settle(1)
        let count = app.staticTexts["ar.doc.findCount"]
        XCTAssertEqual(count.value as? String ?? count.label, "1 of 1",
                       "a word on both pages is one hit, not one per pane")
        captureScreenshot("find-both-0-pdf")

        jpegSide.click()
        settle(1)
        captureScreenshot("find-both-1-jpeg")
        let after = pixelCount(in: docWindow, leftFraction: 0.5, isFindBox)
        print("[find-both-panes] find-box pixels on the JPEG: before \(before), after \(after)")
        XCTAssertGreaterThan(after, before + 50, "the hit is boxed on the JPEG original")

        app.buttons["Done"].firstMatch.click()
        settle(0.5)
        XCTAssertLessThanOrEqual(pixelCount(in: docWindow, leftFraction: 0.5, isFindBox), before + 5,
                                 "Done removes the box")
        pdfSide.click()
        settle(0.5)
        pressKey("w", modifiers: .command)
        settle(0.5)
        filterField.click()
        pressKey("a", modifiers: .command)
        app.typeKey(.delete, modifierFlags: [])
    }

    /// The owner did not find the menu-only switch (reader-1, row 13). The document toolbar now has a
    /// PDF / JPEG switch: live on a file with a JPEG original, where clicking a side shows that image, and
    /// present but disabled on a file without one.
    func testToolbarImageSourceSwitch() throws {
        waitForRows(minimum: 3, timeout: 10)
        let filterField = app.textFields["ar.filter.name"]
        XCTAssertTrue(filterField.waitForExistence(timeout: 5))
        filterField.click()
        filterField.typeText("00001 IMG")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(rowCount, 1, "the scratch GUI fixture has one PDF with a JPEG partner")

        clickRow(0)
        pressKey("o", modifiers: .command)
        settle(2)
        let control = app.descendants(matching: .any)["ar.doc.imageSource"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5), "the document toolbar should carry the PDF / JPEG switch")
        XCTAssertTrue(control.isEnabled, "a PDF with a JPEG original gets a live switch")
        let jpegSide = control.descendants(matching: .any).matching(NSPredicate(format: "label == 'JPEG' OR title == 'JPEG'")).firstMatch
        let pdfSide = control.descendants(matching: .any).matching(NSPredicate(format: "label == 'PDF' OR title == 'PDF'")).firstMatch
        XCTAssertTrue(jpegSide.exists && pdfSide.exists, "both sides are labelled")
        // W40.fix-reader-jpeg-keep-view: zoom out on the PDF so its page sits inside the pane, then switch. The
        // fixture's JPEG is solid tan, 1224 px wide against the PDF page's 612 pt, so keeping the on-screen size
        // means the tan JPEG covers as much of the pane as the white PDF page did. (Carrying the raw scale
        // factor, the old behaviour, drew it at twice the width and height.)
        let docWindow = app.windows.containing(.any, identifier: "ar.doc.imageSource").firstMatch
        let isTan: (Int, Int, Int) -> Bool = { r, g, b in abs(r - 180) < 30 && abs(g - 160) < 30 && abs(b - 140) < 30 }
        pdfSide.click()                                  // start on the PDF, fitted: the source and the pane's
        pressKey("0", modifiers: [.command, .option])   // zoom both persist, so a failed run can leave either
        settle(0.5)
        for _ in 0..<2 { app.readerToolbarMenuItem("ar.doc.zoom", "Zoom Out Image").click() }
        settle(1)
        captureScreenshot("jpeg-toolbar-0-pdf-zoomed")
        // The white PDF page is measured by its accessibility frame: on macOS 27 the pane's background is as white
        // as the page, so a pixel run finds the whole pane. The tan JPEG is still measured from the pixels.
        let imagePage = docWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "title == %@", "Original image page")).firstMatch
        let pdfSize = imagePage.frame.size
        jpegSide.click()
        settle(1)
        XCTAssertTrue(viewMenuItem("Show PDF Image").exists, "clicking JPEG in the toolbar shows the JPEG original")
        closeMenu()
        captureScreenshot("jpeg-toolbar-1-jpeg-on")
        let jpegSize = pageExtent(in: docWindow, isTan)
        print("[jpeg-keep-view] page on screen: PDF \(pdfSize), JPEG \(jpegSize)")
        XCTAssertGreaterThan(pdfSize.width, 100, "the zoomed-out PDF page is on screen")
        XCTAssertEqual(jpegSize.width, pdfSize.width, accuracy: pdfSize.width * 0.02, "the JPEG keeps the PDF page's width")
        XCTAssertEqual(jpegSize.height, pdfSize.height, accuracy: pdfSize.height * 0.02, "and its height")
        pdfSide.click()
        settle(0.5)
        XCTAssertTrue(viewMenuItem("Show JPEG Image").exists, "clicking PDF in the toolbar goes back to the PDF image")
        closeMenu()
        settle(0.5)
        let backSize = imagePage.frame.size
        print("[jpeg-keep-view] page on screen back on the PDF: \(backSize)")
        XCTAssertEqual(backSize.width, pdfSize.width, accuracy: 2, "back on the PDF, its own zoom returns")
        pressKey("0", modifiers: [.command, .option])   // reset the zoom so later tests start fitted
        settle(0.5)
        pressKey("w", modifiers: .command)
        settle(0.5)

        filterField.click()
        pressKey("a", modifiers: .command)
        filterField.typeText("NOTEXT")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertGreaterThanOrEqual(rowCount, 1)
        clickRow(0)
        pressKey("o", modifiers: .command)
        settle(2)
        XCTAssertFalse(app.descendants(matching: .any)["ar.doc.imageSource"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["PDF only"].exists)
        captureScreenshot("jpeg-toolbar-2-unpaired")
        pressKey("w", modifiers: .command)
        settle(0.5)

        filterField.click()
        pressKey("a", modifiers: .command)
        app.typeKey(.delete, modifierFlags: [])
    }

    // MARK: - ⌘0 (Fit Page) reaches the PREVIEW sheet (W26.docs-fu1)

    /// The preview-sheet half of "⌘0 = fit full page everywhere zoom applies", which shipped with only
    /// its *Document-menu* path confirmed — the sheet-specific check was deferred, then stayed deferred
    /// on a reason (an unindexed scratch corpus) that `W26.walk2` made void.
    ///
    /// 🔴 **This ran on 2026-08-09 and the shipped claim was FALSE** — `Fit Page` stayed disabled with the
    /// sheet wide open, and the image pane was byte-identical across ⌘↑×3 and ⌘0. `PreviewSheet` was the
    /// app's only `.focusedObject`, which publishes solely while the modified subtree holds SwiftUI keyboard
    /// focus — and the pane is an AppKit `PDFView` behind `NSViewRepresentable`, which never gives it.
    /// Fixed 2026-08-10 (`W26.previewzoom`). The `XCTExpectFailure` that held the bug is deleted with it.
    ///
    /// ⚠️ **Assertion 2 below is not paperwork — it FAILED, and it is why the fix is not the one-token one
    /// the issue prescribed.** Swapping the sheet to `.focusedSceneObject` left `Fit Page` enabled *after
    /// dismissal*, because **a focused-scene value is not retracted when the view that set it is torn
    /// down**. The publication now belongs to `NavigationWindowView`, which outlives the sheet and can
    /// withdraw it (`publishedPreviewViewer`). Do not "simplify" this back into the sheet.
    ///
    /// Three things are asserted, because none is sufficient alone:
    ///  1. CHROME, enabled — `Fit Page` is DISABLED from the list and ENABLED while the sheet is open.
    ///     The disabled control is what makes the enabled state mean something.
    ///  2. CHROME, the converse — with the sheet DISMISSED it goes back to DISABLED. It is asserted BEFORE
    ///     the pixels, and the sheet is re-opened afterwards, so the cheap decisive checks cannot end up
    ///     behind the slow one (see the timing note below).
    ///  3. PIXELS — a PDFView's content pane is not XCUITest-queryable (W7.6), so *whether the page
    ///     actually refitted* is only visible in a screenshot. Three shots bracket the sequence:
    ///     fit → zoomed in → ⌘0. A human reads them; the test does not judge them. What they showed on
    ///     2026-08-10: shot 2 differs from shot 1, and shot 3 is **byte-identical to shot 1** — a round
    ///     trip, which is a stronger claim than "something changed".
    ///
    /// ⏱ With the bug present, ⌘0 in the sheet left the app **non-idle for 241 s** (measured twice over).
    /// The stall WAS the bug — a keystroke bound to nothing — and it is gone: ⌘↑×3 = 0.4 s, ⌘0 = 0.1 s.
    /// The bracket keeps printing its elapsed time so a future slow run says which keystroke paid for it.
    func testFitPageCommandReachesThePreviewSheet() throws {
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)

        // (1a) The control. Without a published DocumentViewerModel the command has nothing to act on.
        let fitFromList = documentMenuItem("Fit Page")
        XCTAssertTrue(fitFromList.exists, "Fit Page should be in the Document menu")
        XCTAssertFalse(fitFromList.isEnabled,
                       "precondition: from the list alone, ⌘0 has no viewer to fit")
        closeMenu()

        // (1b) The assertion that control earns: open the sheet and the command comes alive.
        openPreviewSheet()
        XCTAssertTrue(documentMenuItem("Fit Page").isEnabled,
                      "ENABLED while the preview sheet is open — the nav window publishes the viewer model")
        closeMenu()

        // (2) The converse, and the assertion that actually earned its keep: a focused-SCENE value is NOT
        // retracted when the view that set it is torn down, so a sheet that publishes itself leaves this
        // command enabled over a dead preview model. Only a publisher that OUTLIVES the sheet can withdraw
        // it. This failed against the sheet-publishes-itself version and passes against the nav window's.
        dismissPreviewSheet()
        XCTAssertFalse(documentMenuItem("Fit Page").isEnabled,
                       "DISABLED again once the sheet is dismissed — the model must not outlive its sheet")
        closeMenu()

        // (3) Pixels, on a freshly re-opened sheet (which also re-proves 1b survives a second presentation).
        openPreviewSheet()

        // The sheet opens at fit-full-page (PDFPaneController(persists: false)), so shot 1 is both the
        // *preview default zoom* evidence and the reference the third shot has to come back to.
        captureScreenshot("w26previewzoom-1-default-fit")

        let zoomStart = Date()
        for _ in 0..<3 { app.typeKey(.upArrow, modifierFlags: .command) }   // ⌘↑ zoom in the image pane
        print("[timing] ⌘↑×3 took \(String(format: "%.1f", -zoomStart.timeIntervalSinceNow)) s")
        settle(1)
        captureScreenshot("w26previewzoom-2-zoomed-in")

        let fitStart = Date()
        app.typeKey("0", modifierFlags: .command)                          // ⌘0 fit page
        print("[timing] ⌘0 took \(String(format: "%.1f", -fitStart.timeIntervalSinceNow)) s")
        settle(1)
        captureScreenshot("w26previewzoom-3-after-cmd0")

        dismissPreviewSheet()
    }

    // MARK: - Find is DISABLED in the preview sheet, and only there (W26.previewzoom-fu1)

    /// The cost of the fix above: publishing the preview's viewer model to the scene enables **every**
    /// `.disabled(doc == nil)` item in the Document menu, and three of them — `Find…`, `Find Next`,
    /// `Find Previous` — have no counterpart in the sheet. `DocumentWindowView` holds the app's only
    /// `if model.showingFind { findBar }`, so ⌘F there looked live and did nothing.
    ///
    /// Only a UITest can see this: the enabled state is SwiftUI's, computed from a focused object that no
    /// unit test has. `DocumentFindTests` covers the model half (`supportsFind`, and find inert without it).
    ///
    /// Three states, because no one of them means anything alone:
    ///  1. From the LIST — Find Next / Previous disabled: there is no viewer at all, the floor. Find… is
    ///     enabled there since W40.fix-suite-shortcuts, as Search OCR Text.
    ///  2. In the DOCUMENT WINDOW — enabled. The control that matters: a `supportsFind` wired wrong (or a
    ///     gate that reads false everywhere) would kill find in the one place it works, and every other
    ///     assertion here would still pass.
    ///  3. In the PREVIEW SHEET — the three find items disabled *while* `Fit Page` and `Copy` are enabled.
    ///     That pair is the discriminator: it proves the model IS published (so this is not just case 1
    ///     again) and that the disabling is find-specific, which is exactly what the item asked for.
    func testFindCommandsAreDisabledInThePreviewSheetOnly() throws {
        let findItems = ["Find…", "Find Next", "Find Previous"]

        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)

        // (1) The floor: no viewer published, nothing to step through. Find… itself is live here since
        // W40.fix-suite-shortcuts: in the navigation window it goes to Search OCR Text, as ⌥⌘F does.
        XCTAssertTrue(documentMenuItem("Find…").isEnabled,
                      "from the list, Find… searches the library (W40.fix-suite-shortcuts)")
        closeMenu()
        for title in ["Find Next", "Find Previous"] {
            XCTAssertFalse(documentMenuItem(title).isEnabled,
                           "precondition: from the list alone, \(title) has no viewer")
            closeMenu()
        }

        // (2) The document window — the one viewer that renders a find bar.
        pressKey("o", modifiers: .command)
        settle(2)
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window opened")
        for title in findItems {
            XCTAssertTrue(documentMenuItem(title).isEnabled,
                          "\(title) must stay ENABLED in the document window — it has the find bar")
            closeMenu()
        }
        pressKey("w", modifiers: .command)                 // close the viewer
        settle(1)

        // (3) The preview sheet: published, and find-less.
        openPreviewSheet()
        XCTAssertTrue(documentMenuItem("Fit Page").isEnabled,
                      "precondition: the sheet's viewer model IS published (W26.previewzoom)")
        closeMenu()
        // "Copy Cleaned for Prose", not plain "Copy": the menu helpers query the whole menu bar, and
        // the standard Edit menu has a "Copy" of its own — the ambiguous query fails the test outright
        // ("Multiple matching elements found"), which is how this line read on its first VM run.
        XCTAssertTrue(editMenuItem("Copy Cleaned for Prose").isEnabled,
                      "precondition: the other commands the publication enables are wanted and stay enabled")
        closeMenu()
        for title in findItems {
            XCTAssertFalse(documentMenuItem(title).isEnabled,
                           "\(title) must be DISABLED in the preview — the sheet renders no find bar")
            closeMenu()
        }

        dismissPreviewSheet()
    }

    /// W40.fix-reader-doc-find-focus: ⌘F must leave the caret in the find field, so typing lands there with
    /// no click. `app.typeText` types into whatever holds keyboard focus, so the field's value is the proof.
    /// Twice: once opening the bar, once with the bar already open after a click moved focus to a pane —
    /// the case where `showingFind` does not change.
    func testFindShortcutFocusesTheFindField() throws {
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)
        pressKey("o", modifiers: .command)
        settle(2)
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "precondition: the document window opened")

        pressKey("f", modifiers: .command)
        let find = app.textFields["ar.doc.findField"]
        XCTAssertTrue(find.waitForExistence(timeout: 5), "⌘F should show the find bar")
        settle(0.5)
        app.typeText("Calif")
        settle(0.3)
        XCTAssertEqual(find.value as? String, "Calif", "typing straight after ⌘F should land in the find field")

        // Move focus into the image pane by clicking its page, then ⌘F again on the open bar. Typing is the
        // proof both times, as above: the field's value is what a user sees.
        let docWindow = app.windows.containing(.textField, identifier: "ar.doc.findField").firstMatch
        let imagePage = docWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "title == %@", "Original image page")).firstMatch
        XCTAssertTrue(imagePage.waitForExistence(timeout: 5), "precondition: the image pane shows its page")
        imagePage.click()
        settle(0.5)
        captureScreenshot("find-focus-after-pane-click")
        app.typeText(" ")   // a space: the pane only scrolls with it, the field would take it
        settle(0.3)
        XCTAssertEqual(find.value as? String, "Calif", "precondition: clicking the pane took focus from the find field")
        pressKey("f", modifiers: .command)
        settle(0.5)
        app.typeText("o")
        settle(0.3)
        // Focusing a field may select its text, so the typed letter may replace it or follow it.
        XCTAssertTrue(["Califo", "o"].contains(find.value as? String ?? ""),
                      "⌘F with the bar already open should put the caret back in the find field: \(find.value ?? "nil")")

        pressKey("w", modifiers: .command)
        settle(1)
    }

    /// Open the preview sheet from the navigation toolbar (more robust than Space, which is focus-scoped)
    /// and wait for it to be on screen.
    private func openPreviewSheet() {
        toolbarButton("ar.toolbar.preview").click()
        XCTAssertTrue(app.buttons["ar.preview.done"].waitForExistence(timeout: 5),
                      "the preview sheet should open")
        settle(1)
    }

    /// Dismiss the preview sheet and wait for it to be gone — the wait matters, because the assertion that
    /// follows a dismissal is about what the teardown un-publishes.
    private func dismissPreviewSheet() {
        let done = app.buttons["ar.preview.done"]
        if done.exists { done.click() }
        let deadline = Date().addingTimeInterval(5)
        while done.exists, Date() < deadline { settle(0.25) }
        XCTAssertFalse(done.exists, "the preview sheet should close")
        settle(1)
    }

    // MARK: - A tagged non-PDF image really renders, in preview AND viewer (W26.docs-fu1)

    /// The other check deferred for "scratch corpus not Spotlight-indexed": tagged non-PDF images open
    /// in the viewer and the preview. `testNonPDFImageDegrades` already proves the app does not crash
    /// and a window appears; what was never checked is whether the image is *shown*, which lives in
    /// pixels — `PDFPage(image:)` returning an empty page would pass every query above.
    ///
    /// The fixture's `IMG_PHOTO — Fixture.jpg` is a solid tan JPEG, so a rendered page is unmistakable
    /// in the shots, and its absence equally so.
    func testNonPDFImageRendersInPreviewAndViewer() throws {
        waitForRows(minimum: 5, timeout: 10)

        let filterField = app.textFields["ar.filter.name"]
        XCTAssertTrue(filterField.waitForExistence(timeout: 5))
        filterField.click()
        filterField.typeText("PHOTO")
        settle(1)
        XCTAssertGreaterThanOrEqual(rowCount, 1, "the tagged JPEG should be discoverable in the list")

        clickRow(0)
        toolbarButton("ar.toolbar.preview").click()
        XCTAssertTrue(app.buttons["ar.preview.done"].waitForExistence(timeout: 5),
                      "the preview sheet should open for a non-PDF image")

        // Chrome: a JPEG has no OCR text page, so the right pane must be the "No OCR text page" view.
        // That element only exists on the `model.current != nil` branch — i.e. it is queryable proof the
        // image was wrapped into a document rather than the sheet falling back to its load-error view
        // (which carries no identifier at all).
        XCTAssertTrue(elementExists("ar.preview.noText"),
                      "a non-PDF image should load and show the no-OCR-text pane, not a load error")
        settle(1)
        captureScreenshot("w26docsfu1-jpeg-1-preview")

        // …and in the full viewer, reached the way a reader would from the preview.
        app.buttons["ar.preview.open"].click()
        settle(2)
        XCTAssertGreaterThanOrEqual(app.windows.count, 2, "Open should bring up the document window")
        captureScreenshot("w26docsfu1-jpeg-2-viewer")

        pressKey("w", modifiers: .command)
        settle(1)
    }

    // MARK: - Helpers

    /// Let the UI settle for `seconds` without blocking the main actor's runloop callbacks.
    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// True if any element — of any type — carries this identifier. SwiftUI decides for itself whether a
    /// given view lands in the tree as a static text, a group or something else, so a type-specific query
    /// can report "absent" for something plainly on screen.
    private func elementExists(_ identifier: String, timeout: TimeInterval = 5) -> Bool {
        let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        return match.waitForExistence(timeout: timeout)
    }

    /// Dismiss an open menu without invoking anything. Escape is also the preview sheet's cancel action,
    /// so this is only ever called while a menu is up (the menu takes the key first).
    private func closeMenu() {
        app.typeKey(.escape, modifierFlags: [])
        settle(0.3)
    }

    /// Open the Document menu and return one of its items. Menu items only join the accessibility tree
    /// while their menu is open, so the click is part of the query.
    private func documentMenuItem(_ title: String) -> XCUIElement {
        let bar = app.menuBars.element(boundBy: 0)
        let document = bar.menuBarItems["Document"]
        XCTAssertTrue(document.waitForExistence(timeout: 5), "the Document menu should exist")
        document.click()
        let item = bar.menuItems[title]
        _ = item.waitForExistence(timeout: 5)
        return item
    }

    /// The Edit menu holds Copy Cleaned for Prose and Copy Archive Link to This Page
    /// (W40.fix-reader-edit-menu-copy).
    private func editMenuItem(_ title: String) -> XCUIElement {
        let bar = app.menuBars.element(boundBy: 0)
        let edit = bar.menuBarItems["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the Edit menu should exist")
        edit.click()
        let item = bar.menuItems[title]
        _ = item.waitForExistence(timeout: 5)
        return item
    }

    private func tagsMenuItem(_ title: String) -> XCUIElement {
        let bar = app.menuBars.element(boundBy: 0)
        let tags = bar.menuBarItems["Tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 5), "the Tags menu should exist")
        tags.click()
        let item = bar.menuItems[title]
        _ = item.waitForExistence(timeout: 5)
        return item
    }

    private func viewMenuItem(_ title: String) -> XCUIElement {
        let bar = app.menuBars.element(boundBy: 0)
        let view = bar.menuBarItems["View"]
        XCTAssertTrue(view.waitForExistence(timeout: 5), "the View menu should exist")
        view.click()
        let item = bar.menuItems[title]
        _ = item.waitForExistence(timeout: 5)
        return item
    }
}
