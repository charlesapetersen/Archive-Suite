import XCTest

/// W9.e2-search — the search part of the gap-closure runtime sweep (plan E2, record in `SUITE_TODO_DONE.md`): keyword
/// full-text search, each facet filter (quality, tag, date range), and a smart folder saved from them,
/// then selected as the scope. `testW9D9_…` already proves a saved smart folder's badge COUNT; this class
/// proves that selecting one actually narrows the list, and that the live keyword is folded into it.
///
/// Fixture notes: `idPlain` "My First Note" (tags silicon valley, intel); `idReader` "Moore on Intel
/// culture" (1968, quality 3, tags intel, corporate culture; body says "egalitarian"); `idZotero`
/// "Lovelace paper" (computing history). The fixture is restored from its pristine copy before every test,
/// so the smart folders created here do not leak into later checks.
final class NotesE2SearchTests: NotesFixtureUITestCase {

    private var allNotes: Set<String> { [Self.idPlain, Self.idReader, Self.idZotero] }

    func testHistoricalSpellingOptionRerunsSearchWithOriginalExcerpt() throws {
        try withFixture {
            XCTAssertTrue(waitForIndexReady(timeout: 30))
            let search = mainWindow.textFields["an.filter.search"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.click()
            search.typeText("justice")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes().isEmpty })

            let options = mainWindow.buttons["an.search.options"]
            let toggle = app.checkBoxes["an.search.historicalSpelling"]
            XCTAssertFalse(toggle.exists)
            options.click()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.click()
            // The options button takes no focus, so the popover never becomes key: Escape must still close it (S-234).
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            let focus = focused.exists ? "\(focused.elementType.rawValue) \(focused.identifier)" : "none"
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(toggle.waitForNonExistence(timeout: 5),
                          "Escape should close the search options (focus before Escape: \(focus))")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idReader] })
            let excerpt = mainWindow.staticTexts["an.search.excerpt"].firstMatch
            XCTAssertTrue(excerpt.waitForExistence(timeout: 5))
            XCTAssertTrue(excerpt.label.contains("iustice") || (excerpt.value as? String)?.contains("iustice") == true)
            let shot = FileManager.default.temporaryDirectory.appendingPathComponent("w52-notes-historical-search-excerpt.png")
            try mainWindow.screenshot().pngRepresentation.write(to: shot)
            print("[shot] w52-notes-historical-search-excerpt: wrote \(shot.path)")

            options.click()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.click()
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(toggle.waitForNonExistence(timeout: 5), "Escape should close the search options again")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes().isEmpty })
        }
    }

    /// Keyword search plus each facet narrows the list to the expected fixture items, and Clear restores it.
    func testE2_KeywordSearchAndQualityTagDateFiltersNarrowTheList() throws {
        try withFixture {
            XCTAssertTrue(waitForIndexReady(timeout: 30), "the search index should be built")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes })

            // "egalitarian" is in the Reader note's BODY only, so a match proves FTS, not a title substring.
            let search = mainWindow.textFields["an.filter.search"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.click()
            search.typeText("egalitarian")
            XCTAssertTrue(pollUntil(timeout: 15) { self.visibleNotes() == [Self.idReader] },
                          "a body keyword should match only the note that contains it, saw \(visibleNotes())")
            mainWindow.buttons["an.filter.searchClear"].click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes })

            // Q1–Q3 toggle buttons, as the Reader's (W40.suite-reader-notes-consistency).
            let q3 = mainWindow.descendants(matching: .any)["an.filter.quality.3"].firstMatch
            q3.click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idReader] },
                          "Quality 3 should leave only the quality-3 note, saw \(visibleNotes())")
            q3.click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes },
                          "toggling Quality 3 off should restore the list")

            addTagFacet("intel")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idPlain, Self.idReader] },
                          "the intel tag should match the two intel notes, saw \(visibleNotes())")
            clearFilters()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes },
                          "Clear should drop the tag facet")

            // The year range is in the Dates button's popover, as the Reader's (W40.suite-reader-notes-consistency).
            let dates = mainWindow.descendants(matching: .any)["an.filter.dates"].firstMatch
            XCTAssertTrue(dates.waitForExistence(timeout: 5), "the bar has a Dates button")
            dates.click()
            let from = app.textFields["an.filter.dateFrom"].firstMatch
            XCTAssertTrue(from.waitForExistence(timeout: 5), "the Dates popover holds the From year")
            from.click()
            from.typeText("1960")
            let to = app.textFields["an.filter.dateTo"].firstMatch
            to.click()
            to.typeText("1970\r")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idReader] },
                          "1960–1970 should leave only the 1968 note, saw \(visibleNotes())")
            if from.exists { app.typeKey(.escape, modifierFlags: []) }   // Return may have been the field's alone
            XCTAssertTrue(pollUntil(timeout: 5) { !from.exists }, "the popover closes")
            XCTAssertTrue(dates.label.contains("1960"), "the Dates button shows the range, saw \(dates.label)")
            // W40.fix-notes-filter-bar: the date range has its own clear, which keeps other facets.
            addTagFacet("intel")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idReader] })
            dates.click()
            let dateClear = app.buttons["an.filter.dateClear"].firstMatch
            XCTAssertTrue(dateClear.waitForExistence(timeout: 5), "the Dates popover offers its Clear")
            XCTAssertTrue(dateClear.isEnabled, "a set date range can be cleared")
            dateClear.click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idPlain, Self.idReader] },
                          "clearing the date should keep the intel tag, saw \(visibleNotes())")
            XCTAssertEqual(from.value as? String ?? "", "", "the From field should be empty")
            XCTAssertFalse(dateClear.isEnabled, "with no date set there is nothing to clear")
            app.typeKey(.escape, modifierFlags: [])
            clearFilters()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes },
                          "Clear All should drop the tag")
            XCTAssertFalse(mainWindow.descendants(matching: .any)["an.filter.tagCombine"].exists,
                           "the bar has no All/Any; that is Advanced Search's")
        }
    }

    /// Smart folders — a query saved from a facet, and one saved from the live keyword, each persist as a
    /// `.smart` folder in `organization.json` and, once selected in the sidebar, scope the list to exactly
    /// their matches; All Notes then brings every note back.
    func testE2_SmartFolderFromFacetAndKeywordScopesTheList() throws {
        try withFixture {
            try requireCanonicalScratchFixtureForStoreWrites()
            XCTAssertTrue(waitForIndexReady(timeout: 30), "the search index should be built")
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes })

            // Start with a spare character so autocomplete cannot substitute the fixture's
            // stored "intel" spelling as the tag is typed. Remove it before submitting "Intel".
            let tagField = mainWindow.textFields["an.filter.tagInput"]
            XCTAssertTrue(tagField.waitForExistence(timeout: 10))
            tagField.click()
            tagField.typeText("xIntel")
            tagField.typeKey(.leftArrow, modifierFlags: .command)
            tagField.typeKey(.forwardDelete, modifierFlags: [])
            tagField.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idPlain, Self.idReader] })
            saveSmartFolder(named: "E2 Intel")
            clearFilters()

            // A keyword-based one: the live keyword is saved as the full-text rule it is
            // (`NotesAdvancedSearch(filter:keyword:)`, W40.notes-advanced-search).
            let search = mainWindow.textFields["an.filter.search"]
            search.click()
            search.typeText("Lovelace")
            XCTAssertTrue(pollUntil(timeout: 15) { self.visibleNotes() == [Self.idZotero] },
                          "the keyword should find the Lovelace note, saw \(visibleNotes())")
            saveSmartFolder(named: "E2 Lovelace")
            mainWindow.buttons["an.filter.searchClear"].click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes },
                          "with no filters set the list should show every note before a smart folder is picked")

            let intelQuery = try XCTUnwrap(smartQueryJSON(named: "E2 Intel"),
                                           "Save should persist E2 Intel as a smart folder")
            XCTAssertTrue(intelQuery.contains("\"Intel\""), "the saved query should carry the submitted spelling: \(intelQuery)")
            // The mirror is written shortly after the save (W49.notes-org-export-async).
            _ = pollUntil(timeout: 8) { self.smartQueryJSON(named: "E2 Lovelace") != nil }
            let keywordQuery = try XCTUnwrap(smartQueryJSON(named: "E2 Lovelace"),
                                             "Save should persist E2 Lovelace as a smart folder")
            XCTAssertTrue(keywordQuery.contains("Lovelace"),
                          "the saved query should carry the keyword: \(keywordQuery)")

            smartRow(named: "E2 Intel").click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idPlain, Self.idReader] },
                          "selecting E2 Intel should scope the list to the intel notes, saw \(visibleNotes())")

            smartRow(named: "E2 Lovelace").click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == [Self.idZotero] },
                          "selecting E2 Lovelace should scope the list to its keyword match, saw \(visibleNotes())")

            let attachment = XCTAttachment(screenshot: mainWindow.screenshot())
            attachment.name = "W9.e2-search-smart-folder"
            attachment.lifetime = .keepAlways
            XCTContext.runActivity(named: "Capture the smart-folder scope") { $0.add(attachment) }

            let allNotesRow = mainWindow.descendants(matching: .any)
                .matching(identifier: "an.sidebar.allNotes")
                .matching(NSPredicate(format: "value ==[c] %@", "All Notes")).firstMatch
            XCTAssertTrue(allNotesRow.waitForExistence(timeout: 5))
            allNotesRow.click()
            XCTAssertTrue(pollUntil(timeout: 10) { self.visibleNotes() == self.allNotes },
                          "All Notes should drop the smart-folder scope, saw \(visibleNotes())")
        }
    }

    // MARK: - Helpers

    /// Which of the three fixture notes the list currently shows.
    private func visibleNotes() -> Set<String> {
        allNotes.filter { mainWindow.descendants(matching: .any)["an.cell.title.\($0)"].exists }
    }

    private func addTagFacet(_ tag: String) {
        let field = mainWindow.textFields["an.filter.tagInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the tag facet field should exist")
        field.click()
        field.typeText("\(tag)\r")
    }

    private func clearFilters() {
        let clear = mainWindow.descendants(matching: .any)["an.filter.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.click()
    }

    private func saveSmartFolder(named name: String) {
        let save = mainWindow.buttons["an.filter.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.click()
        let sheet = mainWindow.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Save as Smart Folder should ask for a name")
        let field = sheet.textFields.firstMatch
        field.click()
        field.typeText(name)
        sheet.buttons["Save"].click()
        XCTAssertTrue(smartRow(named: name).waitForExistence(timeout: 10),
                      "\(name) should appear under Smart Folders")
    }

    private func smartRow(named name: String) -> XCUIElement {
        mainWindow.descendants(matching: .any).matching(identifier: "an.sidebar.smart")
            .matching(NSPredicate(format: "value == %@", name)).firstMatch
    }

    /// The persisted `queryJSON` of the smart folder called `name` in the scratch `organization.json`.
    private func smartQueryJSON(named name: String) -> String? {
        let path = Self.fixturePath + "/organization.json"
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folders = obj["folders"] as? [[String: Any]] else { return nil }
        let match = folders.first { ($0["name"] as? String) == name && ($0["kind"] as? String) == "smart" }
        return match?["queryJSON"] as? String
    }
}
