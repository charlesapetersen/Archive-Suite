import XCTest

/// W40.fix-reader-columns-in-header: Finder-style column choices from the actual header.
/// Column visibility changes only the app's test defaults; no archive file is written.
final class ColumnHeaderUITests: FixtureUITestCase {
    func testHeaderMenuShowsAndHidesAColumn() throws {
        XCTAssertFalse(app.descendants(matching: .any)["ar.filter.columns"].exists,
                       "column choices now live in the header")
        let header = table.staticTexts["File name"].exists
            ? table.staticTexts["File name"] : table.buttons["File name"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let typeHeader = table.buttons["Type"]
        XCTAssertFalse(typeHeader.exists)
        let rowsBefore = rowCount
        let menu = table.descendants(matching: .any)["ar.table.header"].firstMatch.menus.firstMatch

        func openMenu() {
            header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
            XCTAssertTrue(menu.menuItems["Type"].waitForExistence(timeout: 5))
        }
        openMenu()
        XCTAssertTrue(menu.menuItems["⚑ Flag"].exists)
        let warningItems = menu.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "⚠︎ Needs attention"))
        XCTAssertTrue(warningItems.firstMatch.exists)
        XCTAssertFalse(menu.menuItems["File name"].isEnabled, "the file name is always shown")
        XCTAssertTrue(menu.menuItems["Default Sort (date, then name)"].exists,
                      "sorting remains available beside column choices")
        _ = captureScreenshot("column-header-menu")
        menu.menuItems["Type"].click()
        XCTAssertTrue(typeHeader.waitForExistence(timeout: 5))
        XCTAssertEqual(rowCount, rowsBefore)
        _ = captureScreenshot("column-header-type-shown")

        openMenu()
        menu.menuItems["Type"].click()
        XCTAssertTrue(typeHeader.waitForNonExistence(timeout: 5))
        XCTAssertEqual(rowCount, rowsBefore)
        _ = captureScreenshot("column-header-type-hidden")
    }

    func testIconHeadersShowBothSortDirections() throws {
        let rowsBefore = rowCount
        for (title, name) in [("⚑", "flag"), ("⚠︎", "warning")] {
            let header = table.staticTexts[title].exists ? table.staticTexts[title] : table.buttons[title]
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            var directions: [Data] = []
            for direction in ["ascending", "descending"] {
                header.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                XCTAssertEqual(rowCount, rowsBefore)
                directions.append(header.screenshot().pngRepresentation)
                _ = captureScreenshot("sort-header-\(name)-\(direction)")
            }
            XCTAssertNotEqual(directions[0], directions[1], "the caret must change direction")
            header.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).rightClick()
            XCTAssertTrue(app.menuItems["Default Sort (date, then name)"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.menuItems["Set as Secondary Sort (A→Z)"].exists,
                           "clicking the icon makes it the primary sort")
            app.typeKey(.escape, modifierFlags: [])
        }
    }
}
