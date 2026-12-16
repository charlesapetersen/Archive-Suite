import XCTest

/// W40.e3 — Xcode's accessibility audit (`packages/UITestSupport/Runner/AccessibilityAudit.swift`) over the
/// Processor's main screens: the default Process Files window and the Settings window. One test per appearance,
/// because contrast differs and the appearance is a launch argument. Scratch IN/OUT only, as in
/// `ProcessorUITests`; nothing here processes a file. Findings and their triage:
/// `verification/evidence/core/W40.e3-accessibility-audit.md`.
@MainActor
final class AccessibilityAuditUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!

    override func setUp() async throws {
        continueAfterFailure = true   // an issue on one screen must not hide the next screen's
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-a11y-\(UUID().uuidString)", isDirectory: true)
        for sub in ["IN", "OUT"] {
            try FileManager.default.createDirectory(at: scratchRoot.appendingPathComponent(sub, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    func testMainScreensPassAuditInLightMode() throws {
        try auditMainScreens(appearance: "light", extra: LayoutGuard.lightModeArguments)
    }

    func testMainScreensPassAuditInDarkMode() throws {
        try auditMainScreens(appearance: "dark", extra: LayoutGuard.darkModeArguments)
    }

    // The same sweeps with the mode coming from the Appearance setting rather than the test argument
    // (W48.appearance-processor; plan rule 7: the existing checks run in the new mode as well as the old).
    func testMainScreensPassAuditInLightModeBySetting() throws {
        try auditMainScreens(appearance: "light", extra: LayoutGuard.lightSettingArguments)
    }

    func testMainScreensPassAuditInDarkModeBySetting() throws {
        try auditMainScreens(appearance: "dark", extra: LayoutGuard.darkSettingArguments)
    }

    /// A contrast issue XCTest cannot name is placed by the text its description gives (W49.proc-audit-range-contrast-
    /// intermittent). The wordings below are Xcode's own, copied from the Range tab's audits in the macOS 27.2 guest.
    func testContrastIssueTextIsReadFromXcodesWording() {
        XCTAssertEqual(AccessibilityAudit.contrastSubject("Contrast failed for free"), "free")
        XCTAssertEqual(AccessibilityAudit.contrastSubject(
            "Contrast failed for Red line: you chose to spend nothing, so only free choices fit."),
            "Red line: you chose to spend nothing, so only free choices fit.")
        XCTAssertEqual(AccessibilityAudit.contrastSubject(
            "Contrast is not high enough for 70 unless font size is larger."), "70")
        XCTAssertNil(AccessibilityAudit.contrastSubject("Contrast failed for "))
        XCTAssertNil(AccessibilityAudit.contrastSubject("This element is not an accessibility child of the parent element."))
    }

    private func auditMainScreens(appearance: String, extra: [String]) throws {
        app = .archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestOutputDirectory", scratchRoot.appendingPathComponent("OUT").path,
            // The audit advances through the local-model path, which needs a supported Mac profile.
            "-APUITestManagedOCR",
            // Show the badge without saving a key or contacting a provider: a dummy Gemini key, marked validated
            // (W49.proc-fix-audit-badge-fixture; the headless Keychain reads nothing, so the chip needs the stand-in).
            "-APUITestStandInKey", "Gemini", "-keyValidated_Gemini", "YES",
        ] + extra)
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        app.launch()
        app.activate()

        let main = app.windows.containing(.any, identifier: "ap.ocr.dropZone").firstMatch
        guard main.waitForExistence(timeout: 10) else {
            print("PROCESSOR_UI_NO_WINDOW")   // the gate's VM/keychain-launch marker (see ProcessorUITests)
            XCTFail("the Process Files window should appear within 10 seconds"); return
        }
        let sweep = AccessibilityAudit(app, appearance: appearance, in: self, known: Self.known)
        LayoutGuard.waitUntilSettled(main)
        sweep.audit(main, screen: "process files")

        let settings = app.showSettingsWindow()
        XCTAssertTrue(settings.exists, "Settings should come up")
        // Every panel (W47.settings-panels). Each is a `.grouped` Form, many with TextFields: on macOS 27 each sweep
        // reports SwiftUI's unnamed parent/child orphan there (W40.vm-macos27-processor; the probe is on the exemption).
        for panel in XCUIApplication.settingsPanels {
            XCTAssertTrue(app.showSettingsPanel(panel), "Settings should have a \(panel) panel")
            LayoutGuard.waitUntilSettled(settings)
            if panel == "APIs" { try checkValidatedBadge(in: settings, appearance: appearance) }
            sweep.audit(settings, screen: "settings, \(panel)", exempt: [AccessibilityAudit.groupedFormTextFieldOrphan])
        }
        try auditAdvisor(settings, sweep: sweep, appearance: appearance)
        sweep.finish()
    }

    /// The Advisor sheet (W49.proc-settings-advisor-advanced), both its tabs, from Settings › Processing.
    private func auditAdvisor(_ settings: XCUIElement, sweep: AccessibilityAudit, appearance: String) throws {
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let compare = settings.descendants(matching: .any)["ap.settings.compareRoutes"].firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 5), "Processing should offer the Setup Wizard")
        guard compare.exists else { return }
        compare.click()
        let advisor = app.sheets.firstMatch
        for control in ["verticalText", "measure", "hours", "summary", "storage", "grouping"] {
            if control == "storage" { advisor.buttons["ap.quickStart.choice.higherAccuracyMac"].click() }
            if control != "verticalText" { advisor.buttons["ap.advisor.next"].click() }
            let item: XCUIElement
            switch control {
            case "storage": item = advisor.descendants(matching: .any)["ap.models.budget"]
            case "grouping": item = advisor.descendants(matching: .any)["ap.features.grouping"]
            default: item = advisor.descendants(matching: .any)["ap.advisor.\(control)"]
            }
            XCTAssertTrue(item.waitForExistence(timeout: 10), "Setup Wizard should reach \(control)")
            LayoutGuard.waitUntilSettled(advisor)
            sweep.audit(advisor, screen: "Setup Wizard, \(control)", exempt: [AccessibilityAudit.groupedFormTextFieldOrphan])
            let shot = scratchRoot.appendingPathComponent("uitest-wizard-\(control)-\(appearance).png")
            try advisor.screenshot().pngRepresentation.write(to: shot)
            print("[shot] wizard-\(control)-\(appearance): wrote \(shot.path)")
        }
        app.openAdvancedAdvisor()
        XCTAssertTrue(advisor.descendants(matching: .any)["ap.advisor.stage.reading"].waitForExistence(timeout: 15),
                      "the Advisor should appear with its stage rows")
        guard advisor.exists else { return }
        for tab in ["Advisor", "Range"] {
            let button = advisor.radioButtons[tab]
            if button.exists { button.click() }
            LayoutGuard.waitUntilSettled(advisor)
            sweep.audit(advisor, screen: "advisor, \(tab)", exempt: [AccessibilityAudit.groupedFormTextFieldOrphan])
            let shot = scratchRoot.appendingPathComponent("uitest-advisor-\(tab.lowercased())-\(appearance).png")
            try advisor.screenshot().pngRepresentation.write(to: shot)
            print("[shot] advisor-\(tab.lowercased())-\(appearance): wrote \(shot.path)")
        }
        advisor.buttons["ap.advisor.cancel"].click()
        XCTAssertTrue(advisor.waitForNonExistence(timeout: 5), "Cancel should close the Advisor")
    }

    private func checkValidatedBadge(in settings: XCUIElement, appearance: String) throws {
        let badge = settings.staticTexts["Validated"].firstMatch
        for _ in 0..<12 where !(badge.exists && badge.isHittable) {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200)
        }
        XCTAssertTrue(badge.exists, "The APIs audit should include a Validated badge")
        guard badge.exists else { return }

        let pixels = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()))
        let ratio = try XCTUnwrap(pixels.contrast(under: badge.frame), "The badge must be visible")
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "Validated badge contrast in \(appearance) mode")
        print("[a11y-audit] Validated badge in \(appearance) mode: \(String(format: "%.2f", ratio)):1")

        let shot = scratchRoot.appendingPathComponent("uitest-validated-badge-\(appearance).png")
        try badge.screenshot().pngRepresentation.write(to: shot)
        print("[shot] validated-badge-\(appearance): wrote \(shot.path)")
    }

    // Filed 2026-10-16 from the first VM runs; each fix's session deletes its entry (the audit fails once it
    // stops reproducing). None open: the last, tertiary explanation lines and the drop zone's text under AA,
    // was fixed by W40.fix-processor-a11y-contrast (informational text is primary).
    static let known: [AccessibilityAudit.KnownIssue] = []
}
