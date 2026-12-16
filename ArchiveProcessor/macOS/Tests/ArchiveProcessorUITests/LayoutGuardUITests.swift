import AppKit
import Darwin
import XCTest

/// W40.e9 — the layout guard (`packages/UITestSupport/LayoutGuard.swift`) over the Processor's main screens: the
/// default Process Files window and the Settings window. Each at its typical and minimum size, on open and once
/// settled; one test per appearance, because the appearance is a launch argument. Scratch IN/OUT only, as in
/// `ProcessorUITests`; nothing here processes a file.
@MainActor
final class LayoutGuardUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!

    override func setUp() async throws {
        continueAfterFailure = true   // a layout failure on one screen must not hide the next screen's
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-layout-\(UUID().uuidString)", isDirectory: true)
        for sub in ["IN", "OUT", "state"] {
            try FileManager.default.createDirectory(at: scratchRoot.appendingPathComponent(sub, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    func testLayoutGuardCatchesPlantedDefects() {
        LayoutGuardSelfTest.run()
    }

    func testMainScreensLayOutInLightMode() throws {
        try sweepMainScreens(appearance: "light", extra: LayoutGuard.lightModeArguments)
    }

    func testMainScreensLayOutInDarkMode() throws {
        try sweepMainScreens(appearance: "dark", extra: LayoutGuard.darkModeArguments)
    }

    func testRunControlsStayVisibleAndPDFProgressKeepsTheFilesPaneStill() throws {
        continueAfterFailure = false
        let stageFile = scratchRoot.appendingPathComponent("progress-stage.txt")
        launch(["-APUITestProgressLayout", stageFile.path])
        let window = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        let start = window.buttons["ap.ocr.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), window.debugDescription)
        let initial = window.frame
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let visible = screen.visibleFrame
        let visibleInScreenCoordinates = CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY,
                                               width: visible.width, height: visible.height)
        XCTAssertTrue(visibleInScreenCoordinates.insetBy(dx: -2, dy: -2).contains(initial),
                      "the opened window must fit the usable display: \(initial) in \(visibleInScreenCoordinates)")
        assertVisible(start, in: window)
        assertVisible(window.buttons["ap.ocr.advisor"], in: window)
        XCTAssertFalse(window.buttons["ap.ocr.preset"].exists)

        // macOS can restore the previous test's minimum frame. Grow it first so the
        // shrink assertion still proves a real resize on consecutive runs.
        let large = initial.height < 630
            ? LayoutGuard.dragCorner(of: window, to: CGPoint(x: initial.maxX, y: initial.minY + 680))
            : initial
        assertVisible(start, in: window)
        let small = LayoutGuard.dragCorner(of: window, to: CGPoint(x: large.minX + 660, y: large.minY + 390))
        XCTAssertLessThan(small.height, large.height - 100, "the window needs a usable smaller size")
        assertVisible(start, in: window)
        try capture(window, "onboarding-sidebar-minimum-window")

        let status = window.staticTexts["ap.ocr.activeStatus"]
        let scroll = window.scrollViews["ap.files.scroll"]
        let cancel = window.buttons["ap.ocr.cancelRun"]
        let progress = window.descendants(matching: .any)["ap.ocr.activeProgress"].firstMatch
        let spinner = window.descendants(matching: .any)["ap.ocr.activeSpinner"].firstMatch
        func show(_ message: String, completed: Int? = nil) throws {
            let count = completed.map { String($0) } ?? "unknown"
            try "\(message)|\(count)".write(to: stageFile, atomically: true, encoding: .utf8)
            XCTAssertTrue(status.waitForExistence(timeout: 8), window.debugDescription)
            let predicate = NSPredicate(format: "label == %@ OR value == %@", message, message)
            let stage = XCTNSPredicateExpectation(predicate: predicate, object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [stage], timeout: 8), .completed, window.debugDescription)
        }

        try show("Reading pages…", completed: 1)
        let filesFrame = scroll.frame
        XCTAssertFalse(filesFrame.isEmpty, scroll.debugDescription)
        XCTAssertEqual(cancel.label, "Cancel")
        assertVisible(cancel, in: window)
        XCTAssertGreaterThan(cancel.frame.minX, progress.frame.minX, "Cancel belongs beside the progress bar")
        XCTAssertLessThan(abs(cancel.frame.midY - status.frame.midY), 26)

        func fraction() -> Double? {
            if let number = progress.value as? NSNumber { return number.doubleValue }
            guard let text = progress.value as? String else { return nil }
            if text.hasSuffix("%"), let percent = Double(text.dropLast()) { return percent / 100 }
            return Double(text)
        }
        XCTAssertEqual(fraction(), 0.25)
        XCTAssertFalse(spinner.exists)

        try show("Proposing document boundaries…")
        XCTAssertTrue(spinner.waitForExistence(timeout: 5))
        XCTAssertFalse(progress.exists)
        XCTAssertEqual(scroll.frame, filesFrame, "Unknown progress keeps the Files viewport still")
        try show("Proposing document boundaries…", completed: 2)
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(fraction(), 0.5)
        XCTAssertFalse(spinner.exists)
        XCTAssertEqual(scroll.frame, filesFrame)

        for stage in ["Identifying box and folder photos…",
                      "Identifying collection names…", "Reading box and folder labels…",
                      "Writing PDFs and searchable text…"] {
            try show(stage, completed: 2)
            XCTAssertEqual(scroll.frame, filesFrame, "A stage change keeps the Files viewport still")
            XCTAssertEqual(fraction(), 0.5)
        }
        try capture(window, "searchable-text-minimum-window")

        cancel.click()
        XCTAssertEqual(cancel.label, "Stop Now")
        XCTAssertTrue(renderedText(status).contains("Stopping once the pages being read now are saved"))
        XCTAssertTrue(spinner.exists)
        XCTAssertFalse(progress.exists)
        assertVisible(cancel, in: window)
        XCTAssertLessThan(abs(cancel.frame.midY - status.frame.midY), 26)
        try capture(window, "stop-now-minimum-window")
        cancel.click()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        assertVisible(start, in: window)
    }

    func testInterruptedManagedReaderNamesThisMacWithoutAskingForAGatewayKey() throws {
        launch(["-APUITestPendingRun", "managed"])
        let resume = app.buttons["ap.ocr.resumeRun"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(resume.isEnabled)
        let caption = app.staticTexts["ap.ocr.pendingRunCaption"]
        XCTAssertTrue(renderedText(caption).contains("model on this Mac"), caption.debugDescription)
        XCTAssertFalse(renderedText(caption).contains("gateway") || renderedText(caption).contains("key"))

        // A separate launch reads an actual scratch journal. Hold its lock as another window would.
        app.terminate()
        let state = scratchRoot.appendingPathComponent("state")
        let journal = state.appendingPathComponent("pending_run.json")
        try Data("incomplete record".utf8).write(to: journal)
        let lock = open(state.appendingPathComponent("catalogue-processing.lock").path, O_CREAT | O_RDWR, 0o600)
        XCTAssertGreaterThanOrEqual(lock, 0)
        guard lock >= 0 else { return }
        defer { close(lock) }
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0)
        launch([])
        let dismiss = app.buttons["ap.ocr.dismissRun"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        dismiss.click()
        let error = app.descendants(matching: .any)["ap.ocr.dismissRunError"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path))
        XCTAssertEqual(flock(lock, LOCK_UN), 0)
        dismiss.click()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
        XCTAssertFalse(error.exists)
    }

    private func capture(_ window: XCUIElement, _ name: String) throws {
        let path = scratchRoot.appendingPathComponent("\(name).png")
        try window.screenshot().pngRepresentation.write(to: path, options: .atomic)
        print("[shot] \(name): wrote \(path.path)")
    }

    private func renderedText(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    private func assertVisible(_ button: XCUIElement, in window: XCUIElement,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.exists, file: file, line: line)
        XCTAssertFalse(button.frame.isEmpty, file: file, line: line)
        XCTAssertTrue(window.frame.contains(button.frame), "\(button.debugDescription) in \(window.frame)",
                      file: file, line: line)
    }

    private func launch(_ extra: [String]) {
        app = .archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestOutputDirectory", scratchRoot.appendingPathComponent("OUT").path,
        ] + extra)
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = scratchRoot.appendingPathComponent("state").path
        app.launch()
        app.activate()
    }

    private func sweepMainScreens(appearance: String, extra: [String]) throws {
        launch(extra)
        let main = app.windows.containing(.any, identifier: "ap.ocr.dropZone").firstMatch
        guard main.waitForExistence(timeout: 10) else {
            print("PROCESSOR_UI_NO_WINDOW")   // the gate's VM/keychain-launch marker (see ProcessorUITests)
            XCTFail("the Process Files window should appear within 10 seconds"); return
        }
        LayoutGuard.sweep(main, screen: "process files, \(appearance)", in: self)

        let settings = app.showSettingsWindow()
        XCTAssertTrue(settings.exists, "Settings should come up")
        // The Settings scene is fixed-size: in the VM it would neither shrink nor grow (2026-10-11). Every panel
        // (W47.settings-panels).
        for panel in XCUIApplication.settingsPanels {
            XCTAssertTrue(app.showSettingsPanel(panel), "Settings should have a \(panel) panel")
            LayoutGuard.sweep(settings, screen: "settings, \(panel), \(appearance)", in: self, resize: false)
        }
    }
}
