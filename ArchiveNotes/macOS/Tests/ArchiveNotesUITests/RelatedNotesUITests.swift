import XCTest

final class RelatedNotesUITests: NotesFixtureUITestCase {
    func testAddOpenAndRemoveRelatedNote() throws {
        try withFixture {
            try requireCanonicalScratchFixtureForStoreWrites()
            XCTAssertTrue(waitForIndexReady(timeout: 30))
            let source = Self.idPlain
            let target = Self.idReader
            let descendants = mainWindow.descendants(matching: .any)
            let heading = mainWindow.staticTexts["an.detail.related.heading"]
            let link = mainWindow.buttons["an.detail.related.\(target)"]
            let remove = mainWindow.buttons["an.detail.related.remove.\(target)"]
            let title = mainWindow.staticTexts["an.detail.title"]
            let targetBefore = try XCTUnwrap(rawMarkdown(inItemDir: target))
            let sourceBody = noteBody(uuid: source)

            _ = selectItem(uuid: source)
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == "My First Note" })
            XCTAssertFalse(heading.exists)
            XCTAssertFalse(descendants["an.related.search"].exists)
            shot("related-notes-empty")

            let noteMenu = app.menuBars.menuBarItems["Note"]
            noteMenu.click()
            let addCommand = noteMenu.menuItems["Add Related Note…"]
            XCTAssertTrue(addCommand.waitForExistence(timeout: 5))
            addCommand.click()
            let search = mainWindow.textFields["an.related.search"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.click()
            search.typeText("Moore")
            let candidate = descendants["an.related.candidate.\(target)"].firstMatch
            XCTAssertTrue(candidate.waitForExistence(timeout: 8))
            candidate.click()
            let add = mainWindow.buttons["an.related.add"]
            XCTAssertTrue(add.isEnabled)
            add.click()

            XCTAssertTrue(heading.waitForExistence(timeout: 10))
            XCTAssertTrue(pollUntil(timeout: 10) {
                self.rawMarkdown(inItemDir: source)?.contains("\nrelated: [\(target)]\n") == true
            })
            XCTAssertTrue(link.isEnabled)
            XCTAssertTrue(link.label.contains("Moore on Intel culture"))
            XCTAssertTrue(link.label.contains("1968"))
            XCTAssertEqual(rawMarkdown(inItemDir: target), targetBefore)
            XCTAssertEqual(noteBody(uuid: source), sourceBody)
            revealInMetadataScroll(link)
            shot("related-notes-linked")
            link.click()

            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == "Moore on Intel culture" })
            XCTAssertFalse(heading.exists, "Links go only from the source to the target")
            app.typeKey("[", modifierFlags: .command)
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == "My First Note" })
            app.typeKey("]", modifierFlags: .command)
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == "Moore on Intel culture" })
            let targetCell = selectItem(uuid: target)
            targetCell.doubleClick()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("Moore revised")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(pollUntil(timeout: 10) { title.value as? String == "Moore revised" })
            let date = mainWindow.textFields["an.detail.date.field"]
            revealInMetadataScroll(date)
            date.click()
            date.typeKey("a", modifierFlags: .command)
            date.typeText("1969\r")
            XCTAssertTrue(pollUntil(timeout: 10) {
                self.rawMarkdown(inItemDir: target)?.contains("\ndate: 1969\n") == true
            })
            _ = selectItem(uuid: source)
            XCTAssertTrue(pollUntil(timeout: 10) {
                link.exists && link.label.contains("Moore revised") && link.label.contains("1969")
            })

            let row = selectItem(uuid: target)
            row.rightClick()
            let delete = app.menuItems["Delete…"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            delete.click()
            let confirm = app.descendants(matching: .any)["an.dialog.deleteLastInstance.confirm"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 8))
            confirm.click()
            XCTAssertTrue(pollUntil(timeout: 15) { !self.itemDirs().contains(target) })

            _ = selectItem(uuid: source)
            XCTAssertTrue(pollUntil(timeout: 10) {
                link.exists && !link.isEnabled && link.label.contains("Note unavailable")
            })
            XCTAssertTrue(rawMarkdown(inItemDir: source)?.contains("related: [\(target)]") == true)
            revealInMetadataScroll(remove)
            shot("related-notes-missing")
            remove.click()
            XCTAssertTrue(pollUntil(timeout: 10) { !heading.exists && !link.exists })
            XCTAssertFalse(try XCTUnwrap(rawMarkdown(inItemDir: source)).contains("\nrelated:"))
            XCTAssertEqual(noteBody(uuid: source), sourceBody)
        }
    }

    private func shot(_ name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        try? mainWindow.screenshot().pngRepresentation.write(to: url)
        print("[shot] \(name): wrote \(url.path)")
    }
}
