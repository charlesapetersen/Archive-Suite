import XCTest

/// W40.notes-detail-layout (owner session notes-1 rows 20, 21, 23, 32): a note's fields and locations are in an
/// inspector panel at the window's right, opened and closed by View ▸ Show/Hide Inspector (⌥⌘I) and a toolbar button,
/// and its tags in a bar under the editor. Scratch fixture only; the inspector is left open and the layout side by
/// side at the end, as later tests expect.
final class InspectorPanelUITests: NotesFixtureUITestCase {

    override var layoutLaunchArguments: [String] { [] }   // the menu decides; an argument would override it

    private var inspector: XCUIElement { mainWindow.descendants(matching: .any)["an.inspector"] }

    /// W52.ux-notes-calm: on a fresh launch the inspector starts closed for a calm 3-pane workspace, the filter bar
    /// hides Save/Clear until a filter is active, and the toolbar button / View menu / ⌥⌘I open and close the
    /// inspector; inside it, Note options and Zotero stay collapsed until needed.
    func testInspectorHoldsTheFieldsFollowsTheSelectionAndToggles() throws {
        try withFixture {
            _ = selectItem(uuid: Self.idPlain)
            XCTAssertFalse(inspector.exists, "the inspector should be closed by default on fresh launch")
            XCTAssertFalse(mainWindow.buttons["an.filter.save"].exists, "Save as Smart Folder stays hidden with no filter")
            XCTAssertFalse(mainWindow.buttons["an.filter.clear"].exists, "Clear All stays hidden with no filter")
            XCTAssertFalse(mainWindow.descendants(matching: .any)["an.cell.instances.\(Self.idPlain)"].exists,
                           "Folders (instances) column is opt-in")
            shot("calm-3pane-default")

            // A toolbar item and its button carry the same identifier.
            let toggle = mainWindow.buttons["an.inspector.toggle"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the toolbar has the inspector button")
            toggle.click()
            XCTAssertTrue(inspector.waitForExistence(timeout: 10), "the toolbar button opens the inspector")
            let inside = inspector.descendants(matching: .any)
            XCTAssertTrue(inside["an.detail.date.field"].waitForExistence(timeout: 5), "the date is in the inspector")
            XCTAssertTrue(inside["an.detail.locations"].exists, "the locations are in the inspector")
            XCTAssertTrue(inside["an.detail.noteOptions.heading"].exists, "Note options disclosure is in the inspector")
            XCTAssertFalse(inside["an.detail.roundup"].exists, "Round-up stays collapsed inside Note options by default")
            XCTAssertTrue(inside["an.zotero.note.showAttach"].exists, "Empty Zotero collapses to + Attach Zotero reference…")
            XCTAssertFalse(inside["an.zotero.note.link"].exists, "Zotero link field stays hidden until + Attach is clicked")
            XCTAssertFalse(inside["an.detail.tags.input"].exists, "the tags are not in the inspector")
            let scroll = mainWindow.descendants(matching: .any)["an.inspector"].firstMatch
            print("[inspector] the inspector is a \(scroll.elementType.rawValue) at \(scroll.frame)")
            XCTAssertTrue(mainWindow.descendants(matching: .any)["an.tagbar"].exists, "the tag bar is under the note")
            XCTAssertFalse(mainWindow.buttons["an.detail.metadataToggle"].exists, "the Details strip is gone")
            let readingRemove = "an.locations.remove.\(Self.folderReading)"
            let ideasRemove = "an.locations.remove.\(Self.folderIdeas)"
            XCTAssertTrue(inside[readingRemove].exists, "the plain note is in Reading")
            XCTAssertFalse(inside[ideasRemove].exists, "the plain note is not in Ideas")
            shot("inspector-plain")

            // Editor chrome: More menu replaces programmer buttons; ⌘/ shows clear Raw Markdown banner.
            XCTAssertTrue(mainWindow.descendants(matching: .any)["an.editor.toolbar.more"].exists,
                          "FormattingToolbar should expose More menu")
            XCTAssertFalse(mainWindow.descendants(matching: .any)["an.editor.toolbar.codeblock"].exists,
                           "Code Block should be folded into More menu")
            let rawToggle = mainWindow.buttons["an.editor.rawToggle"].firstMatch
            XCTAssertTrue(rawToggle.waitForExistence(timeout: 5))
            rawToggle.click()
            XCTAssertTrue(mainWindow.descendants(matching: .any)["an.editor.rawBanner"].waitForExistence(timeout: 5),
                          "Raw Markdown banner should appear when ⌘/ is active")
            shot("calm-raw-banner")
            mainWindow.buttons["an.editor.rawToggle"].firstMatch.click()
            XCTAssertTrue(pollUntil(timeout: 5) {
                !self.mainWindow.descendants(matching: .any)["an.editor.rawBanner"].exists
            }, "Return to Styled should dismiss the Raw Markdown banner")

            // Settings: historian Citation Style preset picker + collapsed Advanced Connection.
            // Note: NotesFixtureUITestCase injects `-notes.zotero.cslStyleID archive-notes-ui-test`,
            // which is a custom style, so Custom CSL Style… reveals the styleID field automatically.
            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows.firstMatch
            XCTAssertTrue(settings.descendants(matching: .any)["an.settings.zotero.stylePreset"].waitForExistence(timeout: 5),
                          "Settings should show the Citation style preset picker")
            XCTAssertTrue(settings.descendants(matching: .any)["an.settings.zotero.styleID"].exists,
                          "Custom CSL style ID field appears when a non-preset style is active")
            // S-217: a button, not SwiftUI's action-less disclosure triangle, so assistive technology can press it.
            let advanced = settings.buttons["an.settings.zotero.advancedConnection"]
            XCTAssertTrue(advanced.exists, "Advanced Connection disclosure should be a button in Settings")
            XCTAssertEqual(advanced.value as? String, "collapsed")
            XCTAssertFalse(settings.descendants(matching: .any)["an.settings.zotero.host"].exists,
                           "Host/Port stay collapsed under Advanced Connection by default")
            let settingsShot = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-calm-settings.png")
            try? settings.screenshot().pngRepresentation.write(to: settingsShot, options: .atomic)
            print("[shot] calm-settings: wrote \(settingsShot.path)")
            advanced.click()
            XCTAssertTrue(settings.descendants(matching: .any)["an.settings.zotero.host"].waitForExistence(timeout: 5),
                          "Advanced Connection opens to Host")
            XCTAssertTrue(settings.descendants(matching: .any)["an.settings.zotero.port"].exists,
                          "Advanced Connection opens to Port")
            XCTAssertEqual(advanced.value as? String, "expanded")
            let openShot = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-settings-advanced.png")
            try? settings.screenshot().pngRepresentation.write(to: openShot, options: .atomic)
            print("[shot] settings-advanced: wrote \(openShot.path)")
            advanced.click()
            XCTAssertTrue(pollUntil(timeout: 5) {
                !settings.descendants(matching: .any)["an.settings.zotero.host"].exists
            }, "Advanced Connection closes again")
            app.typeKey("w", modifierFlags: .command)

            _ = selectItem(uuid: Self.idZotero)   // in Ideas only
            XCTAssertTrue(pollUntil(timeout: 10) { inside[ideasRemove].exists && !inside[readingRemove].exists },
                          "the inspector should follow the selection to the Zotero note's location")

            let header = mainWindow.descendants(matching: .any)["an.detail.header"]
            toggle.click()
            XCTAssertTrue(pollUntil(timeout: 5) { !self.inspector.exists }, "the toolbar button closes the inspector")
            XCTAssertTrue(header.exists, "the note stays open with the inspector closed")
            shot("inspector-closed")
            toggle.click()
            XCTAssertTrue(inspector.waitForExistence(timeout: 5), "the toolbar button opens the inspector")

            clickViewMenuItem("Hide Inspector")
            XCTAssertTrue(pollUntil(timeout: 5) { !self.inspector.exists }, "View ▸ Hide Inspector closes it")
            clickViewMenuItem("Show Inspector")
            XCTAssertTrue(inspector.waitForExistence(timeout: 5), "View ▸ Show Inspector opens it")

            // Leave the inspector closed so subsequent tests in this class see the fresh-launch default.
            app.typeKey("i", modifierFlags: [.command, .option])
            XCTAssertTrue(pollUntil(timeout: 5) { !self.inspector.exists }, "⌥⌘I closes the inspector")
            app.typeKey("i", modifierFlags: [.command, .option])
            XCTAssertTrue(inspector.waitForExistence(timeout: 5), "⌥⌘I opens the inspector")
            toggle.click()
            XCTAssertTrue(pollUntil(timeout: 5) { !self.inspector.exists }, "closing inspector restores calm default")
        }
    }

    /// Stacked, the inspector runs the full height beside the list and the note; at the window's minimum width with
    /// the folder list and the inspector both open, every pane is inside the window.
    func testInspectorRunsFullHeightStackedAndFitsTheMinimumWindow() throws {
        try withFixture {
            defer { chooseLayout("Side by Side") }
            _ = selectItem(uuid: Self.idPlain)
            if !inspector.exists {
                mainWindow.buttons["an.inspector.toggle"].firstMatch.click()
            }
            XCTAssertTrue(inspector.waitForExistence(timeout: 10))
            chooseLayout("List Above Note")
            let list = mainWindow.descendants(matching: .any)["an.list.table"]
            let editor = mainWindow.scrollViews.containing(.textView, identifier: "an.editor.text").firstMatch
            XCTAssertTrue(mainWindow.descendants(matching: .any)["an.divider.list"].waitForExistence(timeout: 5))
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            print("[inspector] stacked: inspector \(inspector.frame), list \(list.frame), editor \(editor.frame)")
            XCTAssertLessThanOrEqual(inspector.frame.minY, list.frame.minY + 1, "the inspector starts beside the list")
            XCTAssertGreaterThanOrEqual(inspector.frame.maxY, editor.frame.maxY - 1, "it runs down beside the note")
            XCTAssertGreaterThanOrEqual(inspector.frame.minX, list.frame.maxX - 1, "it is right of the list")
            shot("inspector-stacked")
            chooseLayout("Side by Side")

            let frame = mainWindow.frame
            LayoutGuard.dragCorner(of: mainWindow, to: CGPoint(x: frame.minX + 40, y: frame.minY + 40))
            LayoutGuard.waitUntilSettled(mainWindow)
            let window = mainWindow.frame
            let tree = mainWindow.descendants(matching: .any)["an.sidebar.newFolder"].firstMatch
            print("[inspector] minimum window \(window), inspector \(inspector.frame), tree button \(tree.frame)")
            XCTAssertTrue(inspector.exists && tree.exists, "the folder list and the inspector are both open")
            XCTAssertLessThanOrEqual(inspector.frame.maxX, window.maxX + 1, "the inspector is inside the window")
            XCTAssertGreaterThanOrEqual(inspector.frame.width, 219, "the inspector keeps its width")
            XCTAssertGreaterThanOrEqual(tree.frame.minX, window.minX - 1, "the folder list is inside the window")
            XCTAssertTrue(editor.exists && editor.frame.width > 200, "the note keeps its editor")
            shot("inspector-minimum")
        }
    }

    /// Row 7: the list's Date and Tags cells edit in place — a double-click or the row's context menu, Return saves,
    /// Escape writes nothing, an emptied Date cell clears the date, and removing the tokens removes the tags.
    func testDateAndTagsEditInTheList() throws {
        try withFixture {
            try requireCanonicalScratchFixtureForStoreWrites()
            let id = Self.idPlain
            _ = selectItem(uuid: id)
            @MainActor func markdown() -> String { rawMarkdown(inItemDir: id) ?? "" }
            @MainActor func saved(_ check: @escaping (String) -> Bool) -> Bool { pollUntil(timeout: 12) { check(markdown()) } }
            let dateCell = mainWindow.descendants(matching: .any)["an.cell.date.\(id)"]
            XCTAssertTrue(dateCell.waitForExistence(timeout: 10), "the list shows the Date column")
            // The plain note starts undated. Seed a real date before checking that an untouched edit keeps it.
            dateCell.doubleClick()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("1968\r")
            XCTAssertTrue(saved { $0.contains("date: 1968") && $0.contains("date_precision: year") })
            let before = markdown()
            let displayedDate = dateCell.value as? String
            XCTAssertEqual(displayedDate, "1968", "the untouched edit must exercise a populated date")

            // W40.fix-notes-date-cell-erase: merely opening a cell and leaving it must write nothing.
            dateCell.doubleClick()
            mainWindow.textViews["an.editor.text"].click()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            XCTAssertEqual(markdown(), before, "an untouched Date cell must preserve the whole note")
            XCTAssertEqual(dateCell.value as? String, displayedDate, "the untouched date stays visible")
            shot("list-date-unchanged")

            dateCell.doubleClick()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("1999")
            app.typeKey(.escape, modifierFlags: [])
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            XCTAssertEqual(markdown(), before, "Escape in the Date cell writes nothing")

            dateCell.doubleClick()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("March 1971\r")
            XCTAssertTrue(saved { $0.contains("date: 1971-03") && $0.contains("date_precision: month") },
                          "a date typed in the list saves at the precision typed")
            shot("list-date-edited")

            // Edit Tags from the row's menu first: at the window's minimum width the list is narrow and the Tags
            // column is scrolled out of view, and the menu's edit scrolls it in (a double-click needs it on screen).
            let tagsCell = mainWindow.descendants(matching: .any)["an.cell.tags.\(id)"]
            let tagsField = mainWindow.descendants(matching: .any)["an.cell.tags.edit.\(id)"]
            mainWindow.descendants(matching: .any)["an.cell.title.\(id)"].rightClick()
            let editTags = app.menuItems["Edit Tags"]
            XCTAssertTrue(editTags.waitForExistence(timeout: 5), "the row's menu offers Edit Tags")
            editTags.click()
            if !tagsField.waitForExistence(timeout: 5) {
                shot("list-tags-not-open")
                let status = mainWindow.descendants(matching: .any)["an.sidebar.status"]
                XCTFail("Edit Tags opens the tags field in the cell; status \(status.exists ? status.label : "none"), "
                        + "focus \(app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch.debugDescription)")
                return
            }
            XCTAssertTrue(before.lowercased().contains("silicon valley") && before.lowercased().contains("intel"),
                          "the fixture note starts with two tags")
            let beforeTags = markdown()
            mainWindow.textViews["an.editor.text"].click()
            XCTAssertTrue(pollUntil(timeout: 5) { !tagsField.exists }, "leaving Tags closes the editor")
            XCTAssertEqual(markdown(), beforeTags, "an untouched Tags cell must preserve the whole note")
            tagsCell.doubleClick()
            XCTAssertTrue(tagsField.waitForExistence(timeout: 5))
            app.typeText("list tag\r")
            XCTAssertTrue(saved { $0.contains("List Tag") }, "a tag typed in the list is added")
            let afterAdd = markdown().lowercased()
            XCTAssertTrue(afterAdd.contains("silicon valley") && afterAdd.contains("intel"),
                          "typing in the cell adds to the note's tags, never replaces them")
            XCTAssertTrue(pollUntil(timeout: 5) { !tagsField.exists }, "Return closes the cell's tags field")
            shot("list-tags-edited")

            tagsCell.doubleClick()   // on screen now
            XCTAssertTrue(tagsField.waitForExistence(timeout: 5), "a double-click on Tags opens its field in the cell")
            app.typeKey("a", modifierFlags: .command)
            app.typeKey(.delete, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(saved { !$0.contains("List Tag") }, "removing the tokens in the list removes the tags")

            tagsCell.rightClick()   // the Date column may be scrolled out of view now; the menu scrolls it in
            let editDate = app.menuItems["Edit Date"]
            XCTAssertTrue(editDate.waitForExistence(timeout: 5), "the row's menu offers Edit Date")
            editDate.click()
            app.typeKey("a", modifierFlags: .command)
            app.typeKey(.delete, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(saved { !$0.contains("date: 1971") }, "an emptied Date cell clears the date")
            XCTAssertEqual(markdown().components(separatedBy: "\n---\n").last,
                           before.components(separatedBy: "\n---\n").last, "the note's body is untouched")
        }
    }

    /// W40.notes-window-panes (owner, notes-2 row 22): View hides the Folders pane, the note's header, its formatting
    /// bar and its tag bar, leaving the filters, the list and the note text; with the tag bar hidden the inspector
    /// edits the tags; the Markdown toggle keeps working with no row of its own. Every part is shown again at the end,
    /// since the choices persist beyond the fixture restore.
    func testEachPartOfTheWindowHidesAndTagsMoveToTheInspector() throws {
        try withFixture {
            let any = mainWindow.descendants(matching: .any)
            let folders = any["an.sidebar.newFolder"], header = any["an.detail.header"]
            let bold = any["an.editor.toolbar.bold"], tagBar = any["an.tagbar"], raw = any["an.editor.rawToggle"]
            defer {
                if inspector.exists {
                    mainWindow.buttons["an.inspector.toggle"].firstMatch.click()
                }
                for (shown, title) in [(folders, "Show Folders"), (header, "Show Note Header"),
                                       (bold, "Show Formatting Bar"), (tagBar, "Show Tag Bar")] where !shown.exists {
                    clickViewMenuItem(title)
                }
            }
            _ = selectItem(uuid: Self.idPlain)
            XCTAssertTrue(header.waitForExistence(timeout: 10) && bold.exists && tagBar.exists && folders.exists,
                          "every part is shown by default")
            XCTAssertEqual(raw.frame.midY, bold.frame.midY, accuracy: 4,
                           "the Markdown toggle shares the formatting bar's row")

            clickViewMenuItem("Hide Folders")
            XCTAssertTrue(pollUntil(timeout: 5) { !folders.exists }, "View ▸ Hide Folders hides the Folders pane")
            clickViewMenuItem("Hide Note Header")
            XCTAssertTrue(pollUntil(timeout: 5) { !header.exists }, "View ▸ Hide Note Header hides the header")
            clickViewMenuItem("Hide Formatting Bar")
            XCTAssertTrue(pollUntil(timeout: 5) { !bold.exists }, "View ▸ Hide Formatting Bar hides it")
            XCTAssertTrue(raw.exists, "the Markdown toggle stays, in the editor's corner")
            clickViewMenuItem("Hide Tag Bar")
            XCTAssertTrue(pollUntil(timeout: 5) { !tagBar.exists }, "View ▸ Hide Tag Bar hides it")
            if !inspector.exists {
                mainWindow.buttons["an.inspector.toggle"].firstMatch.click()
                XCTAssertTrue(inspector.waitForExistence(timeout: 5))
            }
            let inspectorTags = inspector.descendants(matching: .any)["an.inspector.tags"]
            XCTAssertTrue(inspectorTags.waitForExistence(timeout: 5), "with the bar hidden, the inspector edits the tags")
            XCTAssertTrue(inspectorTags.descendants(matching: .any)["an.detail.tags.input"].exists,
                          "the inspector offers the add-tag field")
            XCTAssertTrue(any["an.filter.kind"].exists && editor.exists, "the filters, the list and the note remain")
            shot("window-panes-hidden")

            raw.click()
            XCTAssertTrue(raw.exists, "raw, the toggle is still there to switch back")
            raw.click()

            clickViewMenuItem("Show Tag Bar")
            XCTAssertTrue(tagBar.waitForExistence(timeout: 5), "View ▸ Show Tag Bar brings it back")
            XCTAssertFalse(inspectorTags.exists, "the tags leave the inspector once the bar is back")
        }
    }

    // MARK: - Helpers

    private func clickViewMenuItem(_ title: String) {
        let view = app.menuBars.menuBarItems["View"]
        guard view.waitForExistence(timeout: 10) else { return XCTFail("the View menu should exist") }
        view.click()
        let item = app.menuItems[title]
        guard item.waitForExistence(timeout: 5) else {
            app.typeKey(.escape, modifierFlags: [])
            return XCTFail("View ▸ \(title) should be offered")
        }
        item.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    private func chooseLayout(_ title: String) { clickViewMenuItem(title) }

    private func shot(_ name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-\(name).png")
        try? mainWindow.screenshot().pngRepresentation.write(to: url, options: .atomic)
        print("[shot] \(name): wrote \(url.path)")
    }
}
