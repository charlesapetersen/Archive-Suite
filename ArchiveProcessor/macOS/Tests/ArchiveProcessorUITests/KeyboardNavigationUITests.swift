import XCTest

@MainActor
final class KeyboardNavigationUITests: XCTestCase {
    func testFileQueueFilterPreviewRemovalAndModes() throws {
        continueAfterFailure = false
        let scratch = try ReviewFixture(photos: 3, width: 100, height: 150)
        defer { scratch.remove() }
        let app = scratch.launch(["-APUITestInputImages", scratch.input.path])
        defer { app.terminate() }

        let first = row("ap.files.row.01 photo.jpg", in: app)
        let second = row("ap.files.row.02 photo.jpg", in: app)
        let third = row("ap.files.row.03 photo.jpg", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        let filter = app.textFields["navigation.filter"]
        XCTAssertFalse(filter.exists)

        app.typeKey("2", modifierFlags: .command)
        let captured = app.staticTexts["Captured"]
        XCTAssertTrue(captured.waitForExistence(timeout: 5), app.debugDescription)
        app.typeKey(.tab, modifierFlags: .control)
        XCTAssertTrue(first.waitForExistence(timeout: 5), "Switching modes keeps the queue")
        app.typeKey("]", modifierFlags: [.command, .shift])
        XCTAssertTrue(captured.waitForExistence(timeout: 5))
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(second.waitForExistence(timeout: 5))

        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5), app.debugDescription)
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5), app.debugDescription)
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let go = app.menuBars.menuBarItems["Go"]
        XCTAssertTrue(go.exists)
        go.click()
        let next = go.menuItems["Next Item"]
        XCTAssertTrue(next.waitForExistence(timeout: 4))
        next.click()
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey(.space, modifierFlags: [])
        let done = app.sheets.buttons["navigation.preview.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), app.debugDescription)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(second.isSelected)

        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(filter.waitForExistence(timeout: 5), app.debugDescription)
        app.typeText("02 photo")
        XCTAssertEqual(filter.value as? String, "02 photo")
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue(second.exists)
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("processor-keyboard-filter-\(UUID()).png")
        let main = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        try main.screenshot().pngRepresentation.write(to: shot)
        print("[shot] processor-keyboard-filter: wrote \(shot.path)")
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(first.waitForExistence(timeout: 5), "Command-Delete clears the field while editing")
        XCTAssertTrue(second.exists, "Editing never removes the selected file")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5))
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.exists)
        XCTAssertTrue(third.exists)
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey(.downArrow, modifierFlags: .shift)
        XCTAssertTrue(third.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(first.isSelected)
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue(third.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.input.path).sorted(),
                       ["01 photo.jpg", "02 photo.jpg", "03 photo.jpg"])
    }

    func testWaitingBatchCanBeSelectedAndRemovedFromTheKeyboard() throws {
        continueAfterFailure = false
        let scratch = try ReviewFixture(photos: 1, width: 100, height: 150)
        defer { scratch.remove() }
        let photo = scratch.input.appendingPathComponent("01 photo.jpg")
        let app = scratch.launch(["-APUITestQueuedPath", photo.path])
        defer { app.terminate() }
        let batch = row("ap.runQueue.batch.01 photo.jpg", in: app)
        XCTAssertTrue(batch.waitForExistence(timeout: 10), app.debugDescription)
        batch.click()
        XCTAssertTrue(batch.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey("f", modifierFlags: .command)
        let filter = app.textFields["navigation.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5), app.debugDescription)
        app.typeText("no match")
        XCTAssertEqual(filter.value as? String, "no match", app.debugDescription)
        XCTAssertTrue(batch.waitForNonExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(batch.waitForExistence(timeout: 5))
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(batch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))
    }

    func testLiveCaptureNavigatesGroupsAndFiltersByType() throws {
        continueAfterFailure = false
        let scratch = try ReviewFixture(photos: 3, width: 100, height: 150)
        defer { scratch.remove() }
        let app = scratch.launch(["-APUITestInputImages", scratch.input.path, "-APUITestKeyboardCapture"])
        defer { app.terminate() }
        app.typeKey("2", modifierFlags: .command)
        let first = row("live.group.1", in: app)
        let second = row("live.group.2", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey("f", modifierFlags: .command)
        let filter = app.textFields["navigation.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5), app.debugDescription)
        app.typeText("folder")
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
    }

    func testSettingsTabsCycleInsideTheSettingsWindow() {
        continueAfterFailure = false
        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments(["-APUITestMode"])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.showSettingsWindow().exists)
        expectSettings("processing", in: app)
        app.typeKey("[", modifierFlags: [.command, .shift])
        expectSettings("general", in: app)
        app.typeKey(.tab, modifierFlags: [.control, .shift])
        expectSettings("advanced", in: app)
        app.typeKey(.tab, modifierFlags: .control)
        expectSettings("general", in: app)
        app.typeKey("]", modifierFlags: [.command, .shift])
        expectSettings("processing", in: app)
        XCTAssertTrue(app.menuBars.menuItems["Start Processing"].exists)
        XCTAssertTrue(app.menuBars.menuItems["Stop Processing"].exists)
        XCTAssertTrue(app.menuBars.menuItems["Cycle Provider"].exists)
        XCTAssertTrue(app.menuBars.menuItems["Add Files…"].exists)
    }

    func testManualReviewBracketsAndSearchStayInTheReviewWindow() throws {
        continueAfterFailure = false
        let scratch = try ReviewFixture(photos: 3, width: 100, height: 150)
        defer { scratch.remove() }
        let app = scratch.launch(["-APUITestInputImages", scratch.input.path])
        defer { app.terminate() }
        scratch.open(app)
        scratch.begin(app)
        let first = app.buttons["manualReview.page.1"]
        let second = app.buttons["manualReview.page.2"]
        let third = app.buttons["manualReview.page.3"]
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        first.click()
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5), app.debugDescription)
        app.typeKey(.space, modifierFlags: [])
        let done = app.sheets.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        app.typeKey("f", modifierFlags: .command)
        let filter = app.textFields["navigation.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5), app.debugDescription)
        app.typeText("03 photo")
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(third.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5))
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    func testRotationReviewDistinguishesPlainAndCommandBrackets() throws {
        continueAfterFailure = false
        let scratch = try ReviewFixture(photos: 3, width: 100, height: 150)
        defer { scratch.remove() }
        let app = scratch.launch(["-APUITestInputImages", scratch.input.path, "-APUITestKeyboardRotationReview"])
        defer { app.terminate() }
        let review = app.windows.containing(.staticText, identifier: "Review Rotation").firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 8), app.debugDescription)
        let first = row("ap.segmentReview.page.1", in: review)
        let second = row("ap.segmentReview.page.2", in: review)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5), review.debugDescription)
        let keepShown = first.buttons["0°"]
        let halfTurn = first.buttons["180°"]
        XCTAssertTrue(keepShown.isSelected, "the first photo is already corrected by 180°")
        halfTurn.click()
        XCTAssertTrue(review.staticTexts["3 pages"].waitForExistence(timeout: 5),
                      "a half turn from the shown orientation returns to the original")
        keepShown.click()
        XCTAssertTrue(review.staticTexts["3 pages, 1 rotated"].waitForExistence(timeout: 5))
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(review.staticTexts["3 pages, 1 rotated"].exists)
        app.typeKey("]", modifierFlags: [])
        XCTAssertTrue(review.staticTexts["3 pages, 2 rotated"].waitForExistence(timeout: 5))
        app.typeKey("f", modifierFlags: .command)
        let filter = review.textFields["navigation.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5), app.debugDescription)
        app.typeText("03 photo")
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Discard this run?"].exists)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
    }

    private func row(_ id: String, in container: XCUIElement) -> XCUIElement {
        container.descendants(matching: .any)[id].firstMatch
    }

    private func expectSettings(_ id: String, in app: XCUIApplication,
                                file: StaticString = #filePath, line: UInt = #line) {
        let panel = app.settingsWindow.descendants(matching: .any)["ap.settings.panel.\(id)"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5), app.settingsWindow.debugDescription, file: file, line: line)
    }
}
