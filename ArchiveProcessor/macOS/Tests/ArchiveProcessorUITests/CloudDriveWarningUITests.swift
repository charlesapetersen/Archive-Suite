import XCTest

@MainActor
final class CloudDriveWarningUITests: XCTestCase {
    func testFirstLaunchAndCancelCloudInput() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let input = scratch.appendingPathComponent("Cloud fixture", isDirectory: true)
        let output = scratch.appendingPathComponent("Output", isDirectory: true)
        defer { try? fm.removeItem(at: scratch) }
        try fm.createDirectory(at: input, withIntermediateDirectories: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let file = input.appendingPathComponent("scratch-input.png")
        try Data().write(to: file)

        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestOutputDirectory", output.path
        ])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        app.launchEnvironment["ARCHIVE_CLOUD_WARNING_TEST_SUITE"] = "archive-processor-warning-\(UUID())"
        app.launchEnvironment["ARCHIVE_CLOUD_WARNING_TEST_PATH"] = input.path
        app.launch()

        // W52.ux-processor-calm: cold launch never stacks the unconditional local-storage modal;
        // the warning is contextual when the user actually selects files inside a cloud drive.
        let addFiles = app.buttons["Add Files…"].firstMatch
        XCTAssertTrue(addFiles.waitForExistence(timeout: 10), app.debugDescription)
        let launchWarning = app.staticTexts["Keep files for this app stored locally"].firstMatch
        XCTAssertFalse(launchWarning.exists, "Cold launch must not show unconditional cloud-drive warning")

        func pickInput() {
            addFiles.click()
            let open = app.buttons["Open"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            app.typeKey("g", modifierFlags: [.command, .shift])
            app.typeText(input.path)
            app.typeKey(.return, modifierFlags: [])
            // List view puts the fixture on screen even when the panel starts in column view.
            app.typeKey("2", modifierFlags: .command)
            let selectedFile = app.dialogs["open-panel"].descendants(matching: .any)
                .matching(NSPredicate(format: "value == %@ OR label == %@", file.lastPathComponent, file.lastPathComponent))
                .firstMatch
            XCTAssertTrue(selectedFile.waitForExistence(timeout: 10), app.debugDescription)
            selectedFile.click()
            XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 5), app.debugDescription)
            open.click()
        }
        let warning = app.staticTexts["This selection is in a cloud drive"].firstMatch
        let row = app.staticTexts[file.lastPathComponent].firstMatch
        pickInput()
        XCTAssertTrue(warning.waitForExistence(timeout: 10), app.debugDescription)
        let shot = fm.temporaryDirectory.appendingPathComponent("processor-cloud-folder-warning-\(UUID()).png")
        try app.screenshot().pngRepresentation.write(to: shot)
        print("[shot] processor-cloud-folder-warning: wrote \(shot.path)")
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        XCTAssertFalse(row.exists)

        pickInput()
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        app.buttons["Use Anyway"].firstMatch.click()
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
    }
}
