import AppKit
import XCTest

/// Exercise the same sheet from first launch, the Process Files sidebar and Settings.
/// All captures and preferences belong to this guest's scratch run.
@MainActor
final class InteractiveCopyAuditUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!
    private var inputDirectory: URL!
    private var outputDirectory: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-copy-audit-\(UUID().uuidString)", isDirectory: true)
        inputDirectory = scratchRoot.appendingPathComponent("IN", isDirectory: true)
        outputDirectory = scratchRoot.appendingPathComponent("OUT", isDirectory: true)
        try FileManager.default.createDirectory(at: inputDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        app = .archiveProcessorUITestApp()
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    func testFirstTimeUserInteractiveCopyAndStateTransitions() throws {
        relaunch(extra: [
            "-APUITestGeneralInterview",
            "-APUITestManagedOCR",
            "-APUITestFreshReader",
            "-ArchiveUITestAppearance", "light"
        ])

        let wizard = element("ap.advisor")
        XCTAssertTrue(wizard.waitForExistence(timeout: 12))
        let sheet = app.sheets.firstMatch
        func click(_ id: String) {
            let control = element(id)
            XCTAssertTrue(control.waitForExistence(timeout: 8), id)
            scrollUntilHittable(control, in: sheet)
            XCTAssertTrue(control.isEnabled && control.isHittable, id)
            control.click()
        }
        func edit(_ id: String, _ value: String) {
            click(id)
            app.typeKey("a", modifierFlags: .command)
            app.typeText(value)
        }
        func step(_ marker: String, _ name: String) {
            XCTAssertTrue(element(marker).waitForExistence(timeout: 10), marker)
            XCTAssertTrue(element("ap.advisor.back").isEnabled)
            LayoutGuard.waitUntilSettled(sheet)
            attachScreenshot(name)
        }

        step("ap.advisor.verticalText", "audit-01-dates-languages-scripts")
        click("ap.advisor.verticalText")
        click("ap.advisor.diplomaticSpelling")
        click("ap.advisor.language")
        let language = element("ap.advisor.language.search")
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        language.typeText("Ottoman")
        let ottoman = element("ap.advisor.language.ota")
        XCTAssertTrue(ottoman.waitForExistence(timeout: 5))
        ottoman.click()
        attachScreenshot("audit-02-language")
        element("ap.advisor.language.done").click()
        XCTAssertTrue(language.waitForNonExistence(timeout: 5))

        click("ap.advisor.script")
        let script = element("ap.advisor.script.search")
        XCTAssertTrue(script.waitForExistence(timeout: 5))
        let typical = element("ap.advisor.script.persianOttomanUrdu")
        XCTAssertTrue(typical.waitForExistence(timeout: 5) && typical.isHittable,
                      "Ottoman Turkish must suggest a typical script without searching")
        XCTAssertTrue(element("ap.advisor.script.others").exists)
        XCTAssertFalse(element("ap.advisor.script.japanese").exists)
        typical.click()
        attachScreenshot("audit-03-typical-scripts")
        script.click()
        script.typeText("Other historical")
        let other = element("ap.advisor.script.otherHistorical")
        XCTAssertTrue(other.waitForExistence(timeout: 5) && other.isEnabled)
        other.click()
        attachScreenshot("audit-04-other-scripts")
        element("ap.advisor.script.done").click()
        XCTAssertTrue(script.waitForNonExistence(timeout: 5))

        click("ap.advisor.next")
        step("ap.advisor.measure", "audit-01-materials")
        click("ap.advisor.kind.handwritten")
        click("ap.advisor.kind.printed")
        edit("ap.advisor.pages", "120")
        click("ap.advisor.next")
        step("ap.advisor.budget", "audit-05-limits")
        edit("ap.advisor.budget", "12")
        let timeSlider = app.sliders["ap.advisor.hoursSlider"]
        XCTAssertTrue(timeSlider.exists)
        scrollUntilHittable(timeSlider, in: sheet)
        // Click the right end of the track rather than `adjust(toNormalizedSliderPosition: 1)`:
        // on macOS 27's 71-step slider, XCUITest's normalized adjustment stops at 70 instead of 72.
        timeSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { self.renderedText(of: self.element("ap.advisor.hours")).contains("72") },
                      "expected 72, got \(renderedText(of: element("ap.advisor.hours")))")
        edit("ap.advisor.hours", "6")
        click("ap.advisor.next")
        step("ap.advisor.summary", "audit-06-recommended")
        let choices = ["fastFree", "higherAccuracyMac", "subscription", "cloudAPI"]
            .map { element("ap.quickStart.choice." + $0) }
        XCTAssertTrue(choices.allSatisfy { $0.exists && $0.isEnabled })
        XCTAssertTrue(choices.contains { $0.label.localizedCaseInsensitiveContains("Recommended") },
                      "The recommended mode must have an accessible label")

        click("ap.quickStart.choice.higherAccuracyMac")
        click("ap.advisor.next")
        let slider = element("ap.models.budget")
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        scrollUntilHittable(slider, in: sheet)
        let download = element("ap.models.download")
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { download.exists && !download.isEnabled })
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { download.isEnabled })
        XCTAssertTrue(element("ap.models.breaks").exists)
        XCTAssertTrue(element("ap.models.folder").exists)
        attachScreenshot("audit-07-local-models")

        click("ap.advisor.back")
        click("ap.quickStart.choice.cloudAPI")
        click("ap.advisor.next")
        attachScreenshot("audit-08-api")
        click("ap.advisor.back")
        click("ap.quickStart.choice.subscription")
        click("ap.advisor.next")
        click("ap.quickStart.subscription")
        XCTAssertTrue(app.menuItems["Antigravity CLI"].exists)
        app.menuItems["ChatGPT (Codex CLI)"].click()
        attachScreenshot("audit-09-subscription")

        app.openAdvancedAdvisor()
        XCTAssertTrue(element("ap.advisor.inputs").waitForExistence(timeout: 8))
        XCTAssertTrue(element("ap.advisor.override.reading").exists)
        attachScreenshot("audit-10-advanced")
        sheet.radioButtons["Range"].click()
        XCTAssertTrue(element("ap.sheet.range.reading.chart").waitForExistence(timeout: 8))
        attachScreenshot("audit-11-range")
        click("ap.advisor.basic")
        step("ap.quickStart.subscription", "audit-12-back-from-advanced")
        click("ap.advisor.next")
        step("ap.features.save", "audit-13-features")
        for id in ["dating", "grouping", "naming"] {
            XCTAssertEqual(checkboxValue(element("ap.features." + id)), 1, id)
        }
        click("ap.features.dating")
        attachScreenshot("audit-14-chosen-features")

        // Walk back through the questions before retracing them and finishing.
        click("ap.advisor.back")
        step("ap.quickStart.subscription", "audit-15-back-to-setup")
        XCTAssertTrue(renderedText(of: element("ap.quickStart.subscription")).contains("Codex"))
        click("ap.advisor.back")
        step("ap.advisor.summary", "audit-15-back-to-recommendation")
        click("ap.advisor.back")
        step("ap.advisor.budget", "audit-16-back-to-limits")
        XCTAssertTrue(renderedText(of: element("ap.advisor.budget")).contains("12"))
        XCTAssertTrue(renderedText(of: element("ap.advisor.hours")).contains("6"))
        click("ap.advisor.back")
        step("ap.advisor.measure", "audit-17-back-to-materials")
        XCTAssertTrue(renderedText(of: element("ap.advisor.pages")).contains("120"))
        click("ap.advisor.back")
        step("ap.advisor.verticalText", "audit-17-back-to-writing")
        XCTAssertEqual(checkboxValue(element("ap.advisor.verticalText")), 1)
        XCTAssertEqual(checkboxValue(element("ap.advisor.diplomaticSpelling")), 1)
        app.showSetupRecommendations()
        click("ap.advisor.next")
        click("ap.advisor.next")
        step("ap.features.save", "audit-18-return-to-features")
        XCTAssertEqual(checkboxValue(element("ap.features.dating")), 0)
        for id in ["grouping", "naming"] {
            XCTAssertEqual(checkboxValue(element("ap.features." + id)), 1, id)
        }
        click("ap.features.save")
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 8))
        XCTAssertTrue(renderedText(of: element("ap.ocr.readerSummary")).contains("Codex"))

        let sidebar = element("ap.ocr.advisor")
        XCTAssertTrue(sidebar.waitForExistence(timeout: 8))
        XCTAssertFalse(element("ap.ocr.preset").exists)
        attachScreenshot("audit-19-sidebar")
        sidebar.click()
        step("ap.advisor.verticalText", "audit-20-from-sidebar")
        click("ap.advisor.back")
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 5))

        app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("General"))
        let setup = element("ap.settings.setupQuestions")
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        XCTAssertFalse(element("ap.settings.featureChoices").exists)
        XCTAssertFalse(element("ap.settings.advisorCard").exists)
        attachScreenshot("audit-21-settings")
        setup.click()
        step("ap.advisor.verticalText", "audit-22-from-settings")
        app.showSetupRecommendations()
        click("ap.quickStart.choice.subscription")
        click("ap.advisor.next")
        click("ap.advisor.next")
        step("ap.features.skip", "audit-23-skip-features")
        click("ap.features.grouping")
        XCTAssertEqual(checkboxValue(element("ap.features.grouping")), 0)
        click("ap.features.skip")
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 8))
        XCTAssertTrue(renderedText(of: element("ap.ocr.taggingMode")).contains("Automatic"))
    }

    // MARK: - Helpers

    private func relaunch(extra: [String]) {
        app.terminate()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestOutputDirectory", outputDirectory.path
        ] + extra)
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": scratchRoot.appendingPathComponent("state").path
        ]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10),
                      "main window must appear on launch")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func renderedText(of element: XCUIElement) -> String {
        guard element.exists else { return "" }
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func checkboxValue(_ element: XCUIElement) -> Int? {
        (element.value as? NSNumber)?.intValue ?? Int(element.value as? String ?? "")
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    private func scrollUntilHittable(_ target: XCUIElement, in container: XCUIElement) {
        let scrollView = container.scrollViews.firstMatch
        guard scrollView.exists else { return }
        let id = target.identifier
        // Accessibility can report a scrolled control as hittable even when the fixed footer covers its center;
        // only scroll controls that live inside the scroll view (leaving fixed header/footer buttons untouched).
        if !id.isEmpty {
            guard scrollView.descendants(matching: .any)[id].exists else { return }
            for _ in 0..<16 {
                let scrollFrame = scrollView.frame
                let targetFrame = target.frame
                if target.isHittable && scrollFrame.contains(targetFrame) { return }
                scrollView.scroll(byDeltaX: 0, deltaY: targetFrame.minY < scrollFrame.minY ? 140 : -140)
            }
            return
        }
        for _ in 0..<16 {
            if target.isHittable { return }
            scrollView.scroll(byDeltaX: 0, deltaY: -120)
        }
        for _ in 0..<16 {
            if target.isHittable { return }
            scrollView.scroll(byDeltaX: 0, deltaY: 160)
        }
    }

    private func attachScreenshot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let path = scratchRoot.appendingPathComponent("\(name).png")
        do {
            try screenshot.pngRepresentation.write(to: path, options: .atomic)
            print("[shot] \(name): wrote \(path.path)")
        } catch {
            XCTFail("could not write UI-test screenshot: \(error)")
        }
    }
}
