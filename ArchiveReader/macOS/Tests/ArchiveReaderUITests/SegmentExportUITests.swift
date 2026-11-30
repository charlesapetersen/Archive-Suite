import XCTest

final class SegmentExportUITests: FixtureUITestCase {
    func testReviewOrderCancelAndSaveToChosenScratchFolder() throws {
        let rows = table.tableRows
        func row(_ name: String) -> XCUIElement {
            rows.containing(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                                         "ar.cell.name.", "/" + name)).firstMatch
        }
        let first = row("00001 IMG — Brown.pdf")
        let second = row("00002 IMG — Brown.pdf")
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(second.exists)
        // A prior launch can restore this pair as selected. Start from a third row and click
        // left of inline editors so the table, not a cell control, handles the clicks.
        visiblePoint(of: row("00003 IMG — Brown.pdf"), dx: 0.04).click()
        visiblePoint(of: second, dx: 0.04).click()
        XCUIElement.perform(withKeyModifiers: .command) {
            visiblePoint(of: first, dx: 0.04).click()
        }
        let selected = rows.matching(NSPredicate(format: "isSelected == true"))
        let deadline = Date().addingTimeInterval(4)
        while selected.count != 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(selected.count, 2)
        XCTAssertTrue(first.isSelected && second.isSelected)

        let selectionMenu = app.menuBars.menuBarItems["Selection"]
        func previewSelection() {
            selectionMenu.click()
            let item = selectionMenu.menuItems["Save Selected Segments as One PDF…"].firstMatch
            XCTAssertTrue(item.isEnabled, "The two selected PDF segments should enable export.")
            item.click()
            XCTAssertTrue(app.staticTexts["ar.segmentExport.title"].waitForExistence(timeout: 15))
        }
        previewSelection()
        captureScreenshot("reader-combine-segments-preview")
        let firstRange = app.descendants(matching: .any)["ar.segmentExport.range.0"].firstMatch
        let secondRange = app.descendants(matching: .any)["ar.segmentExport.range.2"].firstMatch
        XCTAssertTrue(firstRange.label.contains("00001 IMG — Brown.pdf"), firstRange.debugDescription)
        XCTAssertTrue(firstRange.label.contains("Pages 1–2"), firstRange.debugDescription)
        XCTAssertTrue(secondRange.label.contains("00002 IMG — Brown.pdf"), secondRange.debugDescription)
        XCTAssertTrue(secondRange.label.contains("Pages 3–4"), secondRange.debugDescription)
        let save = app.buttons["ar.segmentExport.save"]
        XCTAssertFalse(save.isEnabled)
        app.buttons["ar.segmentExport.cancel"].click()
        XCTAssertTrue(app.staticTexts["ar.segmentExport.title"].waitForNonExistence(timeout: 5))

        previewSelection()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        // The test-created folder is outside the generated fixture. The panel grants it to Reader.
        app.buttons["ar.segmentExport.choose"].click()
        let open = app.buttons["Choose Export Folder"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(scratch.path)
        app.typeKey(.return, modifierFlags: [])
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(open.isEnabled, "The chosen scratch folder should be available in the panel.")
        open.click()
        XCTAssertTrue(open.waitForNonExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        save.click()
        let title = app.staticTexts["ar.segmentExport.title"]
        XCTAssertTrue(title.waitForNonExistence(timeout: 12), app.staticTexts["ar.segmentExport.status"].label)
        let output = scratch.appendingPathComponent("Combined segments", isDirectory: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path).sorted(),
                       ["Combined segments.pdf", "Combined segments.pdf.archivesuite.json"])
    }
}
