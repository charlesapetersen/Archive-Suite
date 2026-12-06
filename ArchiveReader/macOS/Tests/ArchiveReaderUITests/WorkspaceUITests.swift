import XCTest

@MainActor
final class WorkspaceUITests: XCTestCase {
    func testAddScopeSearchAndRemoveArchive() throws {
        continueAfterFailure = false
        let fixture = URL(fileURLWithPath: FixtureUITestCase.canonicalFixturePath, isDirectory: true)
        let marker = try String(contentsOf: fixture.appendingPathComponent(".archive-suite-root.json"), encoding: .utf8)
        XCTAssertTrue(marker.contains("a4f1c2d8-0e3b-4a71-9c55-6d8e1f2a3b40"))
        XCTAssertEqual(try fixture.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink, false)

        let first = fixture.appendingPathComponent("Election Records", isDirectory: true)
        let second = fixture.appendingPathComponent("Legislative Records", isDirectory: true)
        let original = fixture.appendingPathComponent("Box 2/00011 IMG — Box Two.pdf")
        for root in [first, second] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: original, to: root.appendingPathComponent("00011 Minutes.pdf"))
        }
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        let app = XCUIApplication.archiveUITestApp()
        app.launchArguments += ["-ARUITestRootPath", first.path]
        app.launch()
        defer { app.terminate() }
        let window = app.windows["Archive Reader"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        let table = app.tables["ar.table"]
        XCTAssertTrue(waitFor { table.tableRows.count == 1 })
        XCTAssertFalse(app.buttons["ar.sidebar.addArchive"].exists)

        let fileMenu = app.menuBars.firstMatch.menuBarItems["File"]
        fileMenu.click()
        fileMenu.menuItems["Add Archive Folder…"].firstMatch.click()
        let choose = app.buttons["Add Archive Folder"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(second.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(choose.isEnabled)
        choose.click()

        let sidebarButton = app.buttons["ar.toolbar.sidebar"]
        let allFiles = window.descendants(matching: .any).matching(identifier: "ar.sidebar.allFiles").firstMatch
        if !allFiles.exists { sidebarButton.click() }
        guard waitFor({ table.tableRows.count == 2 }) else {
            captureScreenshot("reader-multi-root-add-failure")
            return XCTFail(window.debugDescription)
        }
        let addButton = window.descendants(matching: .any).matching(identifier: "ar.sidebar.addArchive").firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 8), window.debugDescription)
        let ocr = app.textFields["ar.filter.ocr"]
        if !ocr.exists { app.typeKey("f", modifierFlags: [.command, .option]) }
        XCTAssertTrue(ocr.waitForExistence(timeout: 8))
        ocr.click()
        ocr.typeText("zznonesuchzz")
        XCTAssertTrue(waitFor { table.tableRows.count == 0 })
        ocr.typeKey("a", modifierFlags: .command)
        ocr.typeText("synthetic")
        XCTAssertTrue(waitFor { table.tableRows.count == 2 })
        XCTAssertNotNil(captureScreenshot("reader-multi-root-sidebar-search"))

        let secondaryRow = window.staticTexts.matching(NSPredicate(format: "identifier == %@ AND value == %@",
                                                                  "ar.sidebar.archive", "Legislative Records")).firstMatch
        XCTAssertTrue(secondaryRow.exists)
        secondaryRow.click()
        XCTAssertTrue(waitFor { table.tableRows.count == 1 })
        secondaryRow.rightClick()
        app.menuItems["Remove Archive Folder"].firstMatch.click()
        XCTAssertTrue(addButton.waitForNonExistence(timeout: 8))
        XCTAssertTrue(waitFor { table.tableRows.count == 1 })
    }

    private func waitFor(timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }
}
