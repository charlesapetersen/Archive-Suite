import XCTest

/// W40.reader-back-forward: Go ▸ Back and Forward (⌘[ / ⌘]) through the navigation window's folders, with the
/// toolbar's buttons as in Finder, and through a document window's page jumps, as in Preview. Read-only on the
/// fixture.
final class BackForwardUITests: FixtureUITestCase {

    private func settle(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func isCurrent(_ id: String) -> Bool { (app.buttons[id].value as? String) == "current" }
    private var selectedRows: XCUIElementQuery { table.tableRows.matching(NSPredicate(format: "isSelected == true")) }
    private func goItem(_ title: String) -> XCUIElement { app.menuBars.menuBarItems["Go"].menuItems[title] }
    private func hasFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) == true
            || element.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch.exists
    }

    private func waitForRowCount(_ expected: Int, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while table.tableRows.count != expected, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        return table.tableRows.count == expected
    }

    private func wait(_ what: String, timeout: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), what)
    }

    func testBackAndForwardRetraceTheFoldersWithTheirSelection() throws {
        waitForRows(minimum: 5, timeout: 10)
        let allFiles = app.staticTexts.matching(identifier: "ar.sidebar.allFiles").firstMatch
        if !allFiles.exists { toolbarButton("ar.toolbar.sidebar").click() }
        XCTAssertTrue(allFiles.waitForExistence(timeout: 5))
        allFiles.click()
        settle(1)
        let everything = table.tableRows.count
        XCTAssertGreaterThan(everything, 1)

        let folder = app.descendants(matching: .any).matching(identifier: "ar.sidebar.folder").firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.click()
        XCTAssertTrue(waitForRowCount(1), "Box 2 contains one fixture file")
        clickRow(0)
        wait("the folder's file is selected") { selectedRows.count == 1 }

        let back = toolbarButton("ar.toolbar.back"), forward = toolbarButton("ar.toolbar.forward")
        XCTAssertTrue(back.isEnabled, "the toolbar's Back is live after a move")
        XCTAssertTrue(goItem("Back").isEnabled)
        captureScreenshot("w40-back-forward-toolbar")

        pressKey("[", modifiers: .command)
        XCTAssertTrue(waitForRowCount(everything), "⌘[ returns to All Files")
        wait("Forward is live after going back") { forward.isEnabled }

        pressKey("]", modifiers: .command)
        XCTAssertTrue(waitForRowCount(1), "⌘] returns to the folder")
        wait("with its file selected again, as in Finder") { selectedRows.count == 1 }
        XCTAssertFalse(forward.isEnabled, "Forward stops at the last folder")

        back.click()
        XCTAssertTrue(waitForRowCount(everything), "the toolbar's Back goes back too")
        forward.click()
        XCTAssertTrue(waitForRowCount(1), "and its Forward forward")
    }

    /// W40.reader-show-in-all-files: a row's menu ▸ Show in All Files lists it among its neighbours, still selected,
    /// and ⌘[ goes back to where it was found.
    func testShowInAllFilesFromAFolderSelectsTheRowAmongItsNeighbours() throws {
        waitForRows(minimum: 5, timeout: 10)
        let allFiles = app.staticTexts.matching(identifier: "ar.sidebar.allFiles").firstMatch
        if !allFiles.exists { toolbarButton("ar.toolbar.sidebar").click() }
        XCTAssertTrue(allFiles.waitForExistence(timeout: 5))
        allFiles.click()
        settle(1)
        let everything = table.tableRows.count
        XCTAssertGreaterThan(everything, 1)
        let showItem = app.menuItems["Show in All Files"]
        visiblePoint(of: clickRow(0)).rightClick()
        XCTAssertTrue(app.menuItems["Reveal in Finder"].waitForExistence(timeout: 5), "the row's menu opens")
        XCTAssertFalse(showItem.exists, "All Files with nothing narrowing it does not offer the item")
        app.typeKey(.escape, modifierFlags: [])

        let folder = app.descendants(matching: .any).matching(identifier: "ar.sidebar.folder").firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.click()
        XCTAssertTrue(waitForRowCount(1), "Box 2 contains one fixture file")
        visiblePoint(of: clickRow(0)).rightClick()
        XCTAssertTrue(showItem.waitForExistence(timeout: 5), "the row's menu offers Show in All Files")
        captureScreenshot("w40-show-in-all-files-menu")
        showItem.click()
        XCTAssertTrue(waitForRowCount(everything), "All Files is listed")
        wait("with the file still selected") { selectedRows.count == 1 }
        captureScreenshot("w40-show-in-all-files-shown")

        pressKey("[", modifiers: .command)
        XCTAssertTrue(waitForRowCount(1), "⌘[ returns to the folder")
    }

    func testBackAndForwardRetraceAThumbnailJumpInTheDocumentWindow() throws {
        waitForRows(minimum: 3, timeout: 10)
        clickRow(0)
        settle(0.5)
        app.typeKey(.downArrow, modifierFlags: .shift)
        wait("⇧↓ selects two files") { selectedRows.count == 2 }
        pressKey("o", modifiers: .command)
        settle(2)

        let sidebar = element("ar.doc.thumbnails")
        if !sidebar.exists { pressKey("2", modifiers: [.command, .option]) }
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "the thumbnails are showing")
        wait("the first file is on view") { isCurrent("ar.doc.thumb.1.1") }
        XCTAssertFalse(goItem("Back").isEnabled, "nothing to go back to yet")

        let second = app.buttons["ar.doc.thumb.2.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.click()
        wait("a thumbnail jumps to the second file") { isCurrent("ar.doc.thumb.2.1") }

        pressKey("[", modifiers: .command)
        wait("⌘[ returns to the page the jump left") { isCurrent("ar.doc.thumb.1.1") }
        XCTAssertTrue(goItem("Forward").isEnabled)
        pressKey("]", modifiers: .command)
        wait("⌘] goes to it again") { isCurrent("ar.doc.thumb.2.1") }
        XCTAssertFalse(goItem("Forward").isEnabled, "Forward stops at the last jump")
        captureScreenshot("w40-back-forward-document")

        pressKey("2", modifiers: [.command, .option])   // leave the remembered sidebar as other tests expect
        pressKey("w", modifiers: .command)
        settle(1)
    }

    func testLibraryKeyboardFocusPreviewAndHierarchy() throws {
        let sidebar = app.staticTexts.matching(identifier: "ar.sidebar.allFiles").firstMatch
        if !sidebar.exists { toolbarButton("ar.toolbar.sidebar").click() }
        sidebar.click()
        clickRow(0)
        let view = app.menuBars.menuBarItems["View"]
        XCTAssertTrue(view.menuItems["Focus Sidebar"].isEnabled)
        pressKey("1", modifiers: .command)
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(waitForRowCount(1), "the sidebar received the arrow and entered Box 2")

        pressKey("2", modifiers: .command)
        wait("the list has focus") { self.hasFocus(self.table) }
        app.typeKey(.downArrow, modifierFlags: [])
        wait("the folder's document is selected") { self.selectedRows.count == 1 }

        if !app.buttons["ar.tagEditor.done"].exists { pressKey("i", modifiers: [.command, .option]) }
        wait("the visible Inspector can be focused from View") { view.menuItems["Focus Inspector"].isEnabled }
        pressKey("4", modifiers: .command)
        wait("the open inspector gained focus") { self.hasFocus(self.app.buttons["ar.tagEditor.done"].firstMatch) }
        captureScreenshot("w52-keyboard-inspector")
        pressKey("i", modifiers: [.command, .option])
        wait("closing the inspector returns to the list") { self.hasFocus(self.table) }

        pressKey("3", modifiers: .command)
        let ocr = app.textFields["ar.filter.ocr"]
        wait("the search field has focus") { self.hasFocus(ocr) }
        app.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertTrue(hasFocus(ocr), "the search field owns Command-Down during editing")
        app.typeKey(.escape, modifierFlags: [])
        wait("Escape returns to the list from OCR search") { self.hasFocus(self.table) }
        pressKey("l", modifiers: .command)
        XCTAssertTrue(element("ar.filter.tagField").waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        wait("Escape closes the filter popover and returns to the list") {
            !self.element("ar.filter.tagField").exists && self.hasFocus(self.table)
        }

        app.typeKey(.space, modifierFlags: [])
        let preview = element("ar.preview.content")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        wait("dismissing preview restores the list") { self.hasFocus(self.table) }
        app.typeKey(.downArrow, modifierFlags: .command)
        wait("Command-Down opens the selected document") { self.app.windows.count == 2 }
        pressKey("f", modifiers: .command)
        let find = app.textFields["ar.doc.findField"]
        wait("Find takes focus in the document") { find.exists && self.hasFocus(find) }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(find.waitForNonExistence(timeout: 5))
        pressKey("w", modifiers: .command)
        app.typeKey(.upArrow, modifierFlags: .command)
        wait("Command-Up moves from Box 2 to All Files") { self.table.tableRows.count > 1 }
        pressKey("[", modifiers: .command)
        XCTAssertTrue(waitForRowCount(1), "Back returns to Box 2")
        pressKey("2", modifiers: .command)
        app.typeKey(.return, modifierFlags: [])
        wait("Return also opens the selected document") { self.app.windows.count == 2 }
    }

    func testFilenameEditingKeepsTextKeysAndBackRestoresTheFilter() throws {
        waitForRows(minimum: 5, timeout: 10)
        clickRow(0)
        let name = app.textFields["ar.filter.name"]
        name.click()
        app.typeText("00002 IMG")
        app.typeKey(.upArrow, modifierFlags: .command)
        XCTAssertEqual(name.value as? String, "00002 IMG")
        XCTAssertTrue(hasFocus(name), "space and Command-Up stay in the field")
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertTrue(waitForRowCount(1))
        app.typeKey(.escape, modifierFlags: [])
        wait("Escape leaves the filename intact and focuses the list") { self.hasFocus(self.table) }
        pressKey("[", modifiers: .command)
        wait("Back removes the filename filter") { self.table.tableRows.count >= 5 }
        goItem("Forward").click()
        XCTAssertTrue(waitForRowCount(1))
        XCTAssertEqual(name.value as? String, "00002 IMG")
    }

    func testNativeTabShortcutsSwitchDocumentWindows() throws {
        let windowMenu = app.menuBars.menuBarItems["Window"]
        typeInField("ar.filter.name", text: "00002")
        XCTAssertTrue(waitForRowCount(1))
        clickRow(0)
        pressKey("o", modifiers: .command)
        let first = app.windows.matching(NSPredicate(format: "title CONTAINS %@", "00002")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        windowMenu.menuItems["Archive Reader"].click()
        let name = app.textFields["ar.filter.name"]
        name.click()
        pressKey("a", modifiers: .command)
        app.typeKey(.delete, modifierFlags: [])
        wait("the previous name filter was cleared") { self.table.tableRows.count > 1 }
        name.typeText("00003")
        XCTAssertTrue(waitForRowCount(1))
        clickRow(0)
        pressKey("o", modifiers: .command)
        let second = app.windows.matching(NSPredicate(format: "title CONTAINS %@", "00003")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        let merge = windowMenu.menuItems["Merge All Windows"]
        if merge.isEnabled { merge.click() }
        let next = windowMenu.menuItems.matching(NSPredicate(format: "title IN %@", ["Show Next Tab", "Select Next Tab"])).firstMatch
        wait("AppKit enabled next-tab navigation") { next.exists && next.isEnabled }
        let before = app.windows.element(boundBy: 0).title
        pressKey("[", modifiers: [.command, .shift])
        wait("Shift-Command-[ selects the other document tab") { self.app.windows.element(boundBy: 0).title != before }
        pressKey("]", modifiers: [.command, .shift])
        wait("Shift-Command-] returns to the tab we left") { self.app.windows.element(boundBy: 0).title == before }
        captureScreenshot("w52-document-tabs")
    }
}
