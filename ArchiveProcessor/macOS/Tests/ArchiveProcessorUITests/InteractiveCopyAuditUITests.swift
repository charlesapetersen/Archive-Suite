import AppKit
import XCTest

/// W50.beta2-proc-interactive-vm-copy-audit — end-to-end interactive first-time-user copy and
/// state-transition walkthrough across Quick Start (Part 1), Accuracy & Cost Advisor (Part 2),
/// Feature Choices (Part 3), Process Files sidebar, and Settings › Processing.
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

        // MARK: Part 1 — Quick Start
        let saveQuickStart = element("ap.generalInterview.save")
        XCTAssertTrue(saveQuickStart.waitForExistence(timeout: 12), "Quick Start must open on first launch")
        let sheet = app.sheets.firstMatch
        attachScreenshot("audit-01-quickstart-initial")

        // Verify "Higher Accuracy on this Mac" says local models, not hardcoded "Qwen".
        let higherCard = element("ap.quickStart.choice.higherAccuracyMac")
        XCTAssertTrue(higherCard.exists && higherCard.isEnabled)
        let higherCardText = renderedText(of: higherCard)
        XCTAssertTrue(higherCardText.contains("local models"),
                      "Higher Accuracy card must describe local models: \(higherCardText)")
        XCTAssertFalse(higherCardText.localizedCaseInsensitiveContains("qwen"),
                       "Higher Accuracy card must not hardcode Qwen before selection: \(higherCardText)")

        // Toggle Vertical text while on default Fast & Free (Apple Vision) -> concrete warning.
        let verticalToggle = element("ap.quickStart.vertical")
        XCTAssertTrue(verticalToggle.waitForExistence(timeout: 5))
        verticalToggle.click()

        let warning = element("ap.quickStart.warning")
        XCTAssertTrue(warning.waitForExistence(timeout: 5),
                      "Vertical text on Fast & Free must show a warning")
        let warningText = renderedText(of: warning)
        XCTAssertTrue(warningText.contains("Higher Accuracy on this Mac") || warningText.contains("Cloud Reader"),
                      "Vertical warning must give concrete direction: \(warningText)")
        XCTAssertFalse(warningText.localizedCaseInsensitiveContains("try a different reader"),
                       "Vertical warning must not use vague 'Try a different reader': \(warningText)")
        attachScreenshot("audit-02-quickstart-vertical-fastfree")

        // Switch to Higher Accuracy on this Mac -> warning clears immediately!
        higherCard.click()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 3),
                      "Switching to Higher Accuracy on this Mac must clear the vertical warning immediately")
        attachScreenshot("audit-03-quickstart-vertical-higher")

        // Exercise local disk-space GB slider at low & high values.
        let slider = element("ap.quickStart.disk")
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        scrollUntilHittable(slider, in: sheet)
        slider.adjust(toNormalizedSliderPosition: 0.05)
        XCTAssertTrue(waitUntil { !saveQuickStart.isEnabled },
                      "Very low disk space must disable Save when no batch reader fits")
        attachScreenshot("audit-04-quickstart-slider-low")

        slider.adjust(toNormalizedSliderPosition: 0.90)
        XCTAssertTrue(waitUntil { saveQuickStart.isEnabled },
                      "High disk space must enable Save with recommended local models")
        let downloads = element("ap.quickStart.downloads")
        XCTAssertTrue(downloads.waitForExistence(timeout: 5))
        attachScreenshot("audit-05-quickstart-slider-high")

        // Switch to Cloud Readers via AI subscriptions -> warning stays cleared.
        let subscriptionCard = element("ap.quickStart.choice.subscription")
        scrollUntilHittable(subscriptionCard, in: sheet)
        subscriptionCard.click()
        XCTAssertFalse(warning.exists, "Subscription reader must not show stale vertical warning")
        let subPicker = element("ap.quickStart.subscription")
        XCTAssertTrue(subPicker.waitForExistence(timeout: 5))
        scrollUntilHittable(subPicker, in: sheet)
        attachScreenshot("audit-06-quickstart-vertical-subscription")

        // Switch to Cloud AI with an API key -> warning stays cleared.
        let cloudAPICard = element("ap.quickStart.choice.cloudAPI")
        scrollUntilHittable(cloudAPICard, in: sheet)
        cloudAPICard.click()
        XCTAssertFalse(warning.exists, "Cloud API reader must not show stale vertical warning")
        attachScreenshot("audit-07-quickstart-vertical-cloudapi")

        // Switch back to Fast & Free -> warning returns, then back to Subscription -> clears again.
        let fastFreeCard = element("ap.quickStart.choice.fastFree")
        scrollUntilHittable(fastFreeCard, in: sheet)
        fastFreeCard.click()
        XCTAssertTrue(warning.waitForExistence(timeout: 5),
                      "Returning to Fast & Free with vertical text must restore the warning")
        scrollUntilHittable(subscriptionCard, in: sheet)
        subscriptionCard.click()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 3),
                      "Switching back to Subscription must clear the warning again")

        // Exercise global language & script picker (non-European & historical scripts + Other historical script).
        let langButton = element("ap.quickStart.language")
        scrollUntilHittable(langButton, in: sheet)
        langButton.click()
        let langSearch = element("ap.quickStart.language.search")
        XCTAssertTrue(langSearch.waitForExistence(timeout: 5))
        langSearch.typeText("Ottoman")
        let ottoman = element("ap.quickStart.language.ota")
        XCTAssertTrue(ottoman.waitForExistence(timeout: 5), "Global language picker must find Ottoman Turkish")
        ottoman.click()
        attachScreenshot("audit-08-quickstart-lang-picker")
        element("ap.quickStart.language.done").click()
        XCTAssertTrue(langSearch.waitForNonExistence(timeout: 5))

        let scriptButton = element("ap.quickStart.script")
        scrollUntilHittable(scriptButton, in: sheet)
        scriptButton.click()
        let scriptSearch = element("ap.quickStart.script.search")
        XCTAssertTrue(scriptSearch.waitForExistence(timeout: 5))
        scriptSearch.typeText("Persian")
        let persian = element("ap.quickStart.script.persianOttomanUrdu")
        XCTAssertTrue(persian.waitForExistence(timeout: 5), "Global script picker must find Persian / Ottoman / Urdu")
        persian.click()
        scriptSearch.click()
        app.typeKey("a", modifierFlags: .command)
        scriptSearch.typeText("Other historical")
        let otherHist = element("ap.quickStart.script.otherHistorical")
        XCTAssertTrue(otherHist.waitForExistence(timeout: 5), "Global script picker must include Other historical script")
        otherHist.click()
        attachScreenshot("audit-09-quickstart-script-picker")
        element("ap.quickStart.script.done").click()
        XCTAssertTrue(scriptSearch.waitForNonExistence(timeout: 5))

        attachScreenshot("audit-10-quickstart-after-pickers")

        // Save Quick Start and continue to Part 2 (Accuracy & Cost Advisor).
        saveQuickStart.click()

        // MARK: Part 2 — Accuracy & Cost Advisor
        let advisorSheet = element("ap.advisor")
        XCTAssertTrue(advisorSheet.waitForExistence(timeout: 10), "Part 2 Advisor must open after Quick Start")
        attachScreenshot("audit-11-advisor-step1-pages")

        // Step 1: select Handwritten + Printed
        element("ap.advisor.kind.handwritten").click()
        element("ap.advisor.kind.printed").click()
        element("ap.advisor.next").click()

        // Step 2: Writing (verify global picker + carried-over scripts + no stale Apple Vision vertical warning)
        let advisorVertical = element("ap.advisor.verticalText")
        XCTAssertTrue(advisorVertical.waitForExistence(timeout: 8))
        XCTAssertEqual(checkboxValue(advisorVertical), 1, "Vertical text must carry over from Quick Start")
        XCTAssertFalse(element("ap.advisor.verticalWarning").exists,
                       "Advisor must not show stale built-in reader vertical warning after choosing Subscription")
        attachScreenshot("audit-12-advisor-step2-writing")

        // Open script picker inside Advisor to confirm shared global picker
        let advisorScript = element("ap.advisor.script")
        XCTAssertTrue(advisorScript.waitForExistence(timeout: 5))
        advisorScript.click()
        let advisorScriptSearch = element("ap.advisor.script.search")
        XCTAssertTrue(advisorScriptSearch.waitForExistence(timeout: 5))
        advisorScriptSearch.typeText("Japanese")
        let japanese = element("ap.advisor.script.japanese")
        XCTAssertTrue(japanese.waitForExistence(timeout: 5))
        japanese.click()
        attachScreenshot("audit-12b-advisor-script-picker")
        element("ap.advisor.script.done").click()
        XCTAssertTrue(advisorScriptSearch.waitForNonExistence(timeout: 5))

        element("ap.advisor.next").click()

        // Step 3: Limits
        XCTAssertTrue(element("ap.advisor.hours").waitForExistence(timeout: 8))
        attachScreenshot("audit-13-advisor-step3-limits")
        element("ap.advisor.next").click()

        // Step 4: Review
        XCTAssertTrue(element("ap.advisor.comparison").waitForExistence(timeout: 8))
        attachScreenshot("audit-14-advisor-step4-review")

        // Toggle Advanced -> Advisor + Range -> Back to wizard
        element("ap.advisor.advanced").click()
        XCTAssertTrue(element("ap.advisor.inputs").waitForExistence(timeout: 8))
        attachScreenshot("audit-15-advisor-advanced-advisor")

        let rangeTab = app.sheets.firstMatch.radioButtons["Range"]
        XCTAssertTrue(rangeTab.waitForExistence(timeout: 5))
        rangeTab.click()
        XCTAssertTrue(element("ap.sheet.range.reading.chart").waitForExistence(timeout: 8))
        attachScreenshot("audit-16-advisor-advanced-range")

        element("ap.advisor.basic").click()
        XCTAssertTrue(element("ap.advisor.comparison").waitForExistence(timeout: 8))
        attachScreenshot("audit-17-advisor-back-to-wizard")

        // Save answers -> Part 3 (Feature Choices)
        element("ap.advisor.save").click()

        // MARK: Part 3 — Feature Choices
        let finishSetup = element("ap.features.save")
        XCTAssertTrue(finishSetup.waitForExistence(timeout: 10), "Part 3 Feature Choices must open after Advisor")
        attachScreenshot("audit-18-features-initial")

        let grouping = element("ap.features.grouping")
        let tagging = element("ap.features.tagging")
        let rotation = element("ap.features.rotation")
        let naming = element("ap.features.naming")
        XCTAssertTrue(tagging.isEnabled)
        tagging.click()
        XCTAssertEqual(checkboxValue(grouping), 1, "AI tagging must turn on grouping")
        if checkboxValue(rotation) == 0 { rotation.click() }
        if checkboxValue(naming) == 0 { naming.click() }
        attachScreenshot("audit-19-features-toggled")

        finishSetup.click()
        XCTAssertTrue(finishSetup.waitForNonExistence(timeout: 8), "Finish setup must close Feature Choices")

        // MARK: Main window Process Files sidebar + Settings › Processing
        XCTAssertTrue(element("ap.ocr.preset").waitForExistence(timeout: 8))
        XCTAssertTrue(element("ap.ocr.advisor").exists)
        attachScreenshot("audit-20-main-sidebar")

        // Open Settings › Processing
        app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let advisorCard = element("ap.settings.advisorCard")
        XCTAssertTrue(advisorCard.waitForExistence(timeout: 8))
        attachScreenshot("audit-21-settings-processing")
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
        for _ in 0..<8 where !target.isHittable {
            scrollView.scroll(byDeltaX: 0, deltaY: -120)
        }
        for _ in 0..<8 where !target.isHittable {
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
