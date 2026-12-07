import XCTest

@MainActor
final class CatalogueCloudSyncUITests: XCTestCase {
    func testCatalogueConflictUsesFieldChoiceAndRetainsProviderFile() throws {
        continueAfterFailure = false
        let fixture = try CatalogueCloudSyncFixture()
        defer { fixture.cleanUp() }
        let app = XCUIApplication.archiveUITestApp()
        app.launchArguments += ["-ARUITestRootPath", fixture.root.path, "-ARUITestCatalogue", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows["Archive Reader"].waitForExistence(timeout: 12))
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        let review = file.menuItems["Review Catalogue Sync Conflicts…"]
        XCTAssertTrue(review.waitForExistence(timeout: 8), app.debugDescription)
        review.click()
        try fixture.verifySheet(in: app, prefix: "reader")
    }
}
