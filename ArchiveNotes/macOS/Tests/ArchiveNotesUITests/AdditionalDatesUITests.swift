import XCTest

final class AdditionalDatesUITests: NotesFixtureUITestCase {
    func testAddFilterEditAndRemoveAnAdditionalDate() throws {
        try withFixture {
            try requireCanonicalScratchFixtureForStoreWrites()
            XCTAssertTrue(waitForIndexReady(timeout: 30))
            let datedNote = Self.idReader
            _ = selectItem(uuid: datedNote)
            let primary = mainWindow.textFields["an.detail.date.field"]
            XCTAssertTrue(primary.waitForExistence(timeout: 10))
            let original = try XCTUnwrap(rawMarkdown(inItemDir: datedNote))
            XCTAssertTrue(original.contains("\ndate: 1968"))
            XCTAssertFalse(original.contains("additional_dates:"))
            let dates = mainWindow.textFields.matching(identifier: "an.detail.additionalDate.field")
            let addDate = mainWindow.descendants(matching: .any)["an.detail.date.add"].firstMatch
            XCTAssertTrue(addDate.exists)
            XCTAssertEqual(dates.count, 0, "a single-date note opens without additional fields")
            XCTAssertFalse(mainWindow.textFields["an.detail.sentWith.field"].exists)
            revealInMetadataScroll(addDate)
            shot("multi-date-collapsed")
            addDate.click()
            let choice = app.menuItems["Additional date"].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.click()

            let field = dates.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            revealInMetadataScroll(field)
            field.click()
            field.typeText("2 March 1834\r")
            XCTAssertTrue(pollUntil(timeout: 10) {
                self.rawMarkdown(inItemDir: datedNote)?.contains("- date: 1834-03-02") == true
            })
            let header = mainWindow.descendants(matching: .any)["an.detail.header.additionalDates"].firstMatch
            XCTAssertTrue(header.waitForExistence(timeout: 10))
            XCTAssertTrue(pollUntil(timeout: 5) { dates.count == 1 })
            shot("multi-date-expanded")

            _ = selectItem(uuid: Self.idPlain)
            XCTAssertTrue(pollUntil(timeout: 10) { dates.count == 0 && !header.exists })
            _ = selectItem(uuid: datedNote)
            XCTAssertTrue(pollUntil(timeout: 10) { dates.count == 1 && header.exists })

            let filter = mainWindow.descendants(matching: .any)["an.filter.dates"].firstMatch
            filter.click()
            let from = app.textFields["an.filter.dateFrom"].firstMatch
            XCTAssertTrue(from.waitForExistence(timeout: 5))
            from.click()
            from.typeText("1834")
            let to = app.textFields["an.filter.dateTo"].firstMatch
            to.click()
            to.typeText("1834\r")
            if from.exists { app.typeKey(.escape, modifierFlags: []) }
            let cells = mainWindow.descendants(matching: .any)
            let matches = cells.matching(identifier: "an.cell.title.\(datedNote)")
            XCTAssertTrue(pollUntil(timeout: 10) {
                matches.count == 1 && !cells["an.cell.title.\(Self.idPlain)"].exists
                    && !cells["an.cell.title.\(Self.idZotero)"].exists
            },
                          "the year range matches the additional date and returns the note once")

            mainWindow.descendants(matching: .any)["an.filter.clear"].firstMatch.click()
            _ = selectItem(uuid: datedNote)
            revealInMetadataScroll(field)
            field.click()
            field.typeKey("a", modifierFlags: [.command])
            field.typeText("1835")
            revealInMetadataScroll(primary)
            primary.click()  // Leaving the field applies the edit.
            XCTAssertTrue(pollUntil(timeout: 10) {
                self.rawMarkdown(inItemDir: datedNote)?.contains("- date: 1835") == true
            })
            revealInMetadataScroll(field)
            field.click()
            field.typeKey("a", modifierFlags: [.command])
            field.typeKey(.delete, modifierFlags: [])
            field.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(pollUntil(timeout: 10) { dates.count == 0 && !header.exists })
            let saved = try XCTUnwrap(rawMarkdown(inItemDir: datedNote))
            XCTAssertFalse(saved.contains("additional_dates:"))
            XCTAssertEqual(saved.components(separatedBy: "\n").filter { $0.hasPrefix("date") },
                           original.components(separatedBy: "\n").filter { $0.hasPrefix("date") })
        }
    }

    private func shot(_ name: String) {
        let screenshot = mainWindow.screenshot()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        try? screenshot.pngRepresentation.write(to: url)
        print("[shot] \(name): wrote \(url.path)")
    }
}
