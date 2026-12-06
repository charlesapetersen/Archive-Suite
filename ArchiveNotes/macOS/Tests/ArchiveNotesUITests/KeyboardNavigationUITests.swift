import XCTest

final class KeyboardNavigationUITests: NotesFixtureUITestCase {
    // The visibility commands need to be able to change the persisted pane settings.
    override var layoutLaunchArguments: [String] { ["-an.layoutMode", Layout.sideBySide.rawValue] }

    func testListEditorSearchAndPaneShortcuts() throws {
        try withFixture {
            XCTAssertTrue(waitForIndexReady(timeout: 30))
            let row = selectItem(uuid: Self.idPlain)
            XCTAssertTrue(pollUntil(timeout: 10) { (self.editor.value as? String)?.contains("A plain note") == true })
            row.click()
            app.typeKey(.return, modifierFlags: [])
            assertFocus("an.editor.text")

            // Native Find stays inside the note. Library Search is a separate field.
            let search = mainWindow.textFields["an.filter.search"]
            app.typeKey("f", modifierFlags: .command)
            let find = mainWindow.searchFields.firstMatch
            XCTAssertTrue(find.waitForExistence(timeout: 5), "Command–F should show the in-note find bar")
            XCTAssertEqual(search.value as? String ?? "", "")
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey("f", modifierFlags: [.command, .option])
            assertFocus("an.filter.search")
            app.typeText("Moore")
            XCTAssertEqual(search.value as? String, "Moore")
            app.typeKey(.escape, modifierFlags: [])
            assertFocus("an.list.table")
            XCTAssertEqual(search.value as? String, "Moore", "Escape should keep the library filter")

            mainWindow.buttons["an.filter.searchClear"].click()
            _ = selectItem(uuid: Self.idPlain)
            app.typeKey("3", modifierFlags: .command)
            assertFocus("an.editor.text")
            app.typeKey(.escape, modifierFlags: [])
            assertFocus("an.list.table")
            let folders = mainWindow.descendants(matching: .any)["an.sidebar.list"].firstMatch
            if folders.exists {
                app.typeKey("s", modifierFlags: [.control, .command])
                XCTAssertTrue(folders.waitForNonExistence(timeout: 5))
            }
            app.typeKey("1", modifierFlags: .command)
            XCTAssertTrue(folders.waitForExistence(timeout: 5))
            XCTAssertTrue(pollUntil(timeout: 5) {
                let focus = self.keyboardFocusDescription()
                return focus.contains("Outline") || focus.contains("Folders") || focus.contains("an.sidebar.list")
            }, "the folder list should have focus: \(keyboardFocusDescription())")
            app.typeKey("2", modifierFlags: .command)
            assertFocus("an.list.table")

            let inspector = mainWindow.descendants(matching: .any)["an.inspector"].firstMatch
            if inspector.exists {
                app.typeKey("i", modifierFlags: [.option, .command])
                XCTAssertTrue(inspector.waitForNonExistence(timeout: 5))
            }
            app.typeKey("4", modifierFlags: .command)
            XCTAssertTrue(inspector.waitForExistence(timeout: 5))
            XCTAssertTrue(pollUntil(timeout: 5) { self.keyboardFocusDescription().contains("an.inspector") },
                          "the inspector should have focus: \(keyboardFocusDescription())")
        }
    }

    func testFolderHistoryAndSteppingFollowTheVisibleList() throws {
        try withFixture {
            XCTAssertTrue(waitForIndexReady(timeout: 30))
            let title = mainWindow.staticTexts["an.detail.title"]
            _ = selectItem(uuid: Self.idZotero)
            XCTAssertTrue(pollUntil(timeout: 10) { title.exists })
            let original = try XCTUnwrap(title.value as? String)

            let go = app.menuBars.menuBarItems["Go"]
            go.click()
            let inbox = go.menuItems["Inbox"]
            XCTAssertTrue(inbox.waitForExistence(timeout: 5))
            inbox.click()
            XCTAssertTrue(pollUntil(timeout: 10) {
                !self.mainWindow.descendants(matching: .any)["an.cell.title.\(Self.idZotero)"].exists
            })
            app.typeKey("[", modifierFlags: .command)
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == original })
            app.typeKey("]", modifierFlags: .command)
            XCTAssertTrue(pollUntil(timeout: 10) {
                !self.mainWindow.descendants(matching: .any)["an.cell.title.\(Self.idZotero)"].exists
            })
            app.typeKey(.leftArrow, modifierFlags: [.option, .command])

            // The fixture's date order places the Zotero note between the Reader note and undated notes.
            _ = selectItem(uuid: Self.idZotero)
            app.typeKey("3", modifierFlags: .command)
            assertFocus("an.editor.text")
            app.typeKey(.upArrow, modifierFlags: [.option, .command])
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String != original && title.exists })
            assertFocus("an.editor.text")
            app.typeKey(.downArrow, modifierFlags: [.option, .command])
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == original })
            assertFocus("an.editor.text")
        }
    }

    private func assertFocus(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(pollUntil(timeout: 8) { self.keyboardFocusDescription().contains("'\(identifier)'") },
                      "expected keyboard focus on \(identifier), found \(keyboardFocusDescription())",
                      file: file, line: line)
    }
}
