import XCTest

@MainActor
final class CatalogueCloudSyncUITests: XCTestCase {
    func testToolsCatalogueConflictUsesFieldChoiceAndRetainsProviderFile() throws {
        continueAfterFailure = false
        let fixture = try CatalogueCloudSyncFixture()
        defer { fixture.cleanUp() }
        let app = XCUIApplication()
        app.launchArguments = UITestLaunch.arguments(["-APUITestMode"])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["Add Files…"].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        let tools = app.menuBars.menuBarItems["Tools"]
        tools.click()
        let review = tools.menuItems["Review Catalogue Sync Conflicts…"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.click()
        let check = app.buttons["Check Catalogue"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 10), app.debugDescription)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(fixture.root.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(check.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        check.click()
        try fixture.verifySheet(in: app, prefix: "processor")
    }
}
