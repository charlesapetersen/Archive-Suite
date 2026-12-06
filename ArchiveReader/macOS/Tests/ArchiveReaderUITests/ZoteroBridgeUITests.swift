import XCTest
import AppKit

final class ZoteroBridgeUITests: FixtureUITestCase {
    override var extraLaunchArguments: [String] { ["-ArchiveUITestZoteroExport", "drift"] }

    func testSelectionExportReviewsDriftAndCopiesUpdatedFields() throws {
        clickRow(0)
        addSelection()
        let status = app.staticTexts["ar.status.message"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        let added = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            status.accessibilityText.contains("0 already in Zotero, 1 added")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 10), .completed, status.accessibilityText)

        addSelection()
        let heading = app.staticTexts["zotero.drift.heading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Earlier Zotero Title"].exists)
        XCTAssertTrue(app.buttons["Open in Zotero"].isEnabled)
        _ = captureScreenshot("w52-reader-zotero-drift")
        app.buttons["Copy Updated Fields"].click()
        XCTAssertTrue(app.staticTexts["Copied"].waitForExistence(timeout: 5))
        XCTAssertTrue(NSPasteboard.general.string(forType: .string)?.hasPrefix("Title: ") == true)
        app.buttons["Done"].click()
        XCTAssertFalse(heading.exists)
    }

    private func addSelection() {
        app.menuBars.menuBarItems["Selection"].click()
        let menu = app.menuItems["Export"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.hover()
        let item = menu.menuItems["Add to Zotero"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
    }
}
