import AppKit
import XCTest

/// W49.proc-settings-redesign-core — the Settings window as tabs in the standard toolbar, in the design's order
/// (`execution-plans/processor-settings-redesign.md` §5, Option B). Each tab is shown by its toolbar button, holds the
/// controls the design gives it at one window size, and is photographed in light and dark for a reader to check by eye
/// (`[shot]` lines, collected by `vm-gui-runner.sh`). A collection's own setting is written to that collection only, an
/// Advanced setting in use is named on Processing, and a preset fills the reader. Scratch IN/OUT only.
@MainActor
final class SettingsTabsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!
    private var keychainReadLog: URL { scratchRoot.appendingPathComponent("OUT/keychain-reads.txt") }

    override func setUp() async throws {
        continueAfterFailure = true
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-settings-tabs-\(UUID().uuidString)", isDirectory: true)
        for sub in ["IN", "OUT"] {
            try FileManager.default.createDirectory(at: scratchRoot.appendingPathComponent(sub, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
        app = .archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestOutputDirectory", scratchRoot.appendingPathComponent("OUT").path,
            "-offerExperimentalRoutes", "NO",
        ])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    private func launch(_ extra: [String] = []) -> XCUIElement? {
        app.launchArguments += extra
        app.launch()
        app.activate()
        guard app.windows.firstMatch.waitForExistence(timeout: 10) else {
            print("PROCESSOR_UI_NO_WINDOW")   // the gate's VM/keychain-launch marker (see ProcessorUITests)
            XCTFail("the main Archive Processor window should appear within 10 seconds")
            return nil
        }
        let settings = app.showSettingsWindow()
        XCTAssertTrue(settings.exists, "Settings must come up on ⌘,")
        return settings
    }

    /// The controls each tab must hold, by identifier.
    private static let marks: [String: [String]] = [
        "General": ["ap.settings.setupQuestions", "ap.settings.scopeDisclosure", "ap.settings.staysOnMac",
                    "ap.settings.preset.fastFree", "ap.settings.appearance"],
        "Processing": ["ap.settings.readerPicker", "ap.settings.taggingMode", "ap.segmentation.picker",
                       "ap.settings.numericDates", "ap.settings.costPane", "ap.settings.compareRoutes"],
        "Output": ["ap.settings.pdfFormat", "ap.settings.pdfImageSize", "ap.settings.rotationMode",
                   "ap.settings.vocabulary.summary"],
        "Capture": ["ap.settings.liveProcessingMode", "ap.settings.readContainerLabels", "ap.settings.driveRelay"],
        "Models": ["ap.settings.localModels"],
        "Subscriptions": ["ap.settings.localAgentToolPicker", "ap.settings.localAgentGuidedSetup", "ap.settings.weeklyPlanLimit"],
        "APIs": ["ap.settings.guidedKeySetup", "ap.settings.keychainNote", "ap.settings.noTraining",
                 "ap.settings.moneyHabit", "ap.settings.batchMode"],
        "Advanced": ["ap.settings.outputImageFile", "ap.settings.offerExperimental", "ap.settings.postCorrection", "ap.settings.cascadeRoute",
                     "ap.sheet.forms.format", "ap.settings.advanced.resetAll",
                     "ap.settings.historicalDates.disclosure", "ap.settings.dateImage"],
    ]

    func testTabsInTheDesignsOrderEachWithItsControls() throws {
        try tour(appearance: "light")
    }

    func testTabsInDarkMode() throws {
        try tour(appearance: "dark")
    }

    func testColdSettingsJourneyUsesEveryTabInBothAppearances() throws {
        continueAfterFailure = false
        app.launchEnvironment["APUITEST_KEYCHAIN_READ_LOG"] = keychainReadLog.path
        let state = scratchRoot.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = state.path
        // The stand-in supplies Keychain presence without a credential. Keep the normal privacy filtering on.
        let settings = try XCTUnwrap(launch(["-APUITestStandInKey", "Gemini", "-APUITestKeepPagesOnMac"]))
        XCTAssertTrue(app.descendants(matching: .any)["ap.ocr.dropZone"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Resume Run"].exists)
        for mode in ["Light", "Dark"] {
            XCTAssertTrue(app.showSettingsPanel("General"))
            let appearance = settings.descendants(matching: .any)["ap.settings.appearance"].firstMatch
            try revealControl(appearance, in: settings)
            appearance.click()
            app.menuItems[mode].click()
            XCTAssertTrue(waitUntil { appearance.value as? String == mode })

            let search = settings.textFields["ap.settings.search"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.click()
            search.typeText("dark mode")
            let result = settings.buttons["ap.settings.search.result.general.Appearance"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            shoot(settings, "cold-settings-search-\(mode.lowercased())")
            result.click()
            XCTAssertTrue(waitUntil { appearance.isHittable }, "Search opens the Appearance picker")

            for title in XCUIApplication.settingsPanels {
                let before = try keychainSecretReads()
                XCTAssertTrue(app.showSettingsPanel(title))
                LayoutGuard.waitUntilSettled(settings)
                if title == "APIs" {
                    let edit = settings.buttons["ap.settings.editKey.Gemini"].firstMatch
                    XCTAssertTrue(edit.waitForExistence(timeout: 5))
                    XCTAssertEqual(edit.label, "Edit Gemini API key", "APIs shows an existing key")
                    XCTAssertEqual(try keychainSecretReads(), before, "Opening APIs must never request a secret")
                }
                if title == "Capture", ProcessInfo.processInfo.physicalMemory < 16 * 1_024 * 1_024 * 1_024 {
                    let labelReader = settings.staticTexts["ap.settings.labelReader"].firstMatch
                    let toggle = settings.descendants(matching: .any)["ap.settings.readContainerLabels"].firstMatch
                    let turnedOn = !labelReader.exists
                    if turnedOn { toggle.click() }
                    defer { if turnedOn { toggle.click() } }
                    XCTAssertTrue(labelReader.waitForExistence(timeout: 5))
                    XCTAssertTrue(text(of: labelReader).contains("Gemma 3 12B download is unavailable"))
                    XCTAssertTrue(text(of: labelReader).contains("Apple Vision can still read label text"))
                    shoot(settings, "cold-settings-\(mode.lowercased())-capture")
                    continue
                }
                if title == "General" {
                    settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 9000)
                    let banner = settings.staticTexts["ap.settings.readerOffMacGrayed"].firstMatch
                    let privacy = settings.descendants(matching: .any)["ap.settings.staysOnMac"].firstMatch
                    let turnedOn = !banner.exists
                    if turnedOn { privacy.click() }
                    defer { if turnedOn { privacy.click() } }
                    XCTAssertTrue(waitUntil { banner.isHittable })
                    let pixels = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()))
                    let contrast = try XCTUnwrap(pixels.contrast(under: banner.frame))
                    XCTAssertGreaterThanOrEqual(contrast, 4.5, "Privacy explanation contrast in \(mode)")
                    let luminance = try XCTUnwrap(settings.screenshot().meanLuminance)
                    XCTAssertEqual(luminance < 0.5, mode == "Dark", "Settings must draw the selected appearance")
                    print("[settings] cold journey privacy contrast in \(mode): \(contrast):1")
                    shoot(settings, "cold-settings-\(mode.lowercased())-general")
                } else {
                    shoot(settings, "cold-settings-\(mode.lowercased())-\(title.lowercased())")
                }
            }
        }
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let beforeEditing = try keychainSecretReads()
        let edit = settings.buttons["ap.settings.editKey.Gemini"].firstMatch
        for _ in 0..<12 where !edit.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -140) }
        XCTAssertTrue(edit.isHittable)
        edit.click()
        let sheet = settings.sheets.firstMatch
        XCTAssertTrue(sheet.secureTextFields["ap.settings.keyEditor.field"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(try keychainSecretReads(), beforeEditing + ["Gemini"], "The spy records a real editor request")
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    func testModelsShowDownloadSpeedAndQualityAtAGlance() throws {
        guard let settings = launch(["-APUITestManagedOCR"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("Models"))
        let slider = settings.sliders.firstMatch
        shoot(settings, "settings-local-ai-default")
        guard slider.waitForExistence(timeout: 5) else { return XCTFail(settings.debugDescription) }
        XCTAssertFalse(settings.buttons["ap.managedOCR.download.qwen35-9b"].firstMatch.exists)
        let download = settings.buttons["ap.models.download"].firstMatch
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { !download.isEnabled })
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { download.isEnabled })
        for id in ["newspapers", "breaks", "labels", "dates"] {
            let box = settings.checkBoxes["ap.models." + id].firstMatch
            XCTAssertTrue(box.exists)
            let before = "\(box.value ?? "")"
            box.click()
            XCTAssertTrue(waitUntil { "\(box.value ?? "")" != before })
            box.click()
        }
        XCTAssertTrue(settings.buttons["ap.models.folder"].firstMatch.exists)
        shoot(settings, "settings-local-ai-budget")
        download.click()
        XCTAssertTrue(app.buttons["Download"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        app.showIndividualModels()
        let metrics = settings.descendants(matching: .any)["ap.managedOCR.metrics.qwen35-9b"].firstMatch
        XCTAssertTrue(metrics.waitForExistence(timeout: 5))
        for (id, label) in [("download", "Download, 6 GB"), ("speed", "Speed, 34 s/page"), ("quality", "Quality, 93/100")] {
            let metric = metrics.descendants(matching: .any)["ap.managedOCR.metric.\(id)"].firstMatch
            XCTAssertTrue(metric.exists, metrics.debugDescription)
            XCTAssertEqual(metric.label, label)
        }
        XCTAssertTrue(settings.buttons["ap.managedOCR.download.qwen35-9b"].firstMatch.isHittable)
        XCTAssertTrue(settings.buttons["ap.managedOCR.download.ovisocr3"].firstMatch.exists)
        XCTAssertTrue(settings.descendants(matching: .any)["ap.managedOCR.ovisocr3.pageUsage"].firstMatch.exists)
        XCTAssertTrue(settings.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Local model benchmarks")).firstMatch.exists,
            settings.debugDescription)
        shoot(settings, "settings-local-model-ratings")
        let segmenter = settings.buttons["ap.managedSegmenter.download"].firstMatch
        XCTAssertTrue(segmenter.exists, settings.debugDescription)
    }

    func testPrintedNavigationIsOptInAndFoundFromSettingsSearch() throws {
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = scratchRoot.appendingPathComponent("state").path
        guard let settings = launch([]) else { return }
        let search = settings.textFields["ap.settings.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("bookmarks")
        let result = settings.buttons["ap.settings.search.result.output.Link printed contents and indexes"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.click()
        let toggle = settings.descendants(matching: .any)["ap.settings.linkPrintedNavigation"].firstMatch
        XCTAssertTrue(waitUntil { toggle.isHittable })
        XCTAssertEqual("\(toggle.value ?? "")", "0")
        shoot(settings, "settings-printed-navigation")
        toggle.click()
        XCTAssertEqual("\(toggle.value ?? "")", "1")
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(app.showSettingsPanel("Output"))
        XCTAssertTrue(waitUntil { toggle.isHittable })
        XCTAssertEqual("\(toggle.value ?? "")", "1")
    }

    func testSearchFindsSettingsAcrossTabsAndRevealsTheirControls() throws {
        guard let settings = launch(["-APUITestManagedOCR"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let search = settings.textFields["ap.settings.search"].firstMatch
        guard search.waitForExistence(timeout: 5) else { return XCTFail(settings.debugDescription) }

        search.click()
        search.typeText("dark mode")
        XCTAssertTrue(settings.buttons["ap.settings.search.result.general.Appearance"].firstMatch.exists)
        shoot(settings, "settings-search-appearance")
        search.typeKey(.return, modifierFlags: [])
        let appearance = settings.descendants(matching: .any)["ap.settings.appearance"].firstMatch
        XCTAssertTrue(waitUntil { appearance.isHittable }, "Return opens the actual Appearance picker")

        search.click()
        search.typeText("processing log")
        let logResult = settings.buttons["ap.settings.search.result.advanced.Processing log file"].firstMatch
        XCTAssertTrue(logResult.waitForExistence(timeout: 5))
        logResult.click()
        let log = settings.descendants(matching: .any)["ap.settings.logFile"].firstMatch
        let form = settings.scrollViews.firstMatch
        XCTAssertTrue(waitUntil { log.isHittable && form.frame.contains(log.frame) },
                      "the result reveals the log switch near the end of Advanced")
        XCTAssertFalse(settings.descendants(matching: .any)["ap.settings.segmentJSON"].firstMatch.exists)

        search.click()
        search.typeText("Custom OCR prompt")
        settings.buttons["ap.settings.search.result.advanced.Custom OCR prompt"].firstMatch.click()
        let prompt = settings.descendants(matching: .any)["ap.settings.customPrompt"].firstMatch
        XCTAssertTrue(waitUntil { prompt.isHittable && form.frame.contains(prompt.frame) },
                      "another search in the same tab jumps to the prompt editor")

        search.click()
        search.typeText("Qwen3-VL")
        settings.buttons["ap.settings.search.result.models.Individual model downloads"].firstMatch.click()
        XCTAssertTrue(waitUntil { settings.buttons["ap.managedOCR.download.qwen3vl-8b"].firstMatch.isHittable },
                      "a model-name search opens its downloads in Models")

        search.click()
        search.typeText("Export segment JSON")
        XCTAssertTrue(settings.descendants(matching: .any)["ap.settings.search.empty"].firstMatch.waitForExistence(timeout: 5))
        shoot(settings, "settings-segment-export-retired")
        settings.buttons["ap.settings.search.clear"].firstMatch.click()
        XCTAssertTrue(waitUntil { settings.descendants(matching: .any)["ap.settings.individualModels"].firstMatch.isHittable })
        search.click()
        search.typeText("dark mode")
        XCTAssertTrue(app.showSettingsPanel("Output"))
        XCTAssertTrue(settings.descendants(matching: .any)["ap.settings.pdfFormat"].firstMatch.isHittable,
                      "selecting a tab directly dismisses search")
    }

    func testSearchFindsReorganizedControlsAndSubscriptionLimitSavesToCollection() throws {
        let state = scratchRoot.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = state.path
        let settings = try XCTUnwrap(launch())
        let search = settings.textFields["ap.settings.search"].firstMatch
        let destinations = [
            ("Historical dates", "advanced", "ap.settings.historicalDates.disclosure"),
            ("Stamp and image dates", "advanced", "ap.settings.dateImage"),
            ("Overnight batch pricing", "apis", "ap.settings.batchMode"),
            ("Weekly subscription budget", "subscriptions", "ap.settings.weeklyPlanLimit"),
        ]
        for (title, tab, control) in destinations {
            search.click()
            search.typeText(title)
            let result = settings.buttons["ap.settings.search.result.\(tab).\(title)"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            result.click()
            let target = settings.descendants(matching: .any)[control].firstMatch
            let form = settings.scrollViews.firstMatch
            XCTAssertTrue(waitUntil { target.exists && form.frame.contains(target.frame) }, title)
        }

        let limit = settings.textFields["ap.settings.weeklyPlanLimit"].firstMatch
        let json = scratchRoot.appendingPathComponent("OUT/.archivesuite/collection-settings.json")
        let before = try? Data(contentsOf: json)
        limit.click()
        limit.typeKey("a", modifierFlags: .command)
        limit.typeText("101")
        limit.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(settings.staticTexts["Enter a percentage from 0 to 100, or leave it blank for no limit."]
            .firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(try? Data(contentsOf: json), before)
        limit.typeKey("a", modifierFlags: .command)
        limit.typeText("12")
        limit.typeKey(.return, modifierFlags: [])
        let source = settings.staticTexts["ap.settings.source.weeklyPlanLimitPercent"].firstMatch
        XCTAssertTrue(waitUntil { self.text(of: source) == "Set for this collection" })
        let saved = try String(contentsOf: json, encoding: .utf8)
        XCTAssertTrue(saved.contains("weeklyPlanLimitPercent"))
        XCTAssertTrue(app.showSettingsPanel("General"))
        XCTAssertTrue(app.showSettingsPanel("Subscriptions"))
        XCTAssertEqual(limit.value as? String, "12")
    }

    func testCaptureWithDriveConfiguredDefersSecretsUntilConfigure() throws {
        try checkCaptureSettings(configured: true)
    }

    func testCaptureWithoutDriveAllowsLocalSetup() throws {
        try checkCaptureSettings(configured: false)
    }

    func testCaptureReportsDriveKeychainFailuresBeforeSignIn() throws {
        app.launchEnvironment["APUITEST_KEYCHAIN_READ_LOG"] = keychainReadLog.path
        let attemptsLog = scratchRoot.appendingPathComponent("OUT/drive-credential-attempts.txt")
        app.launchEnvironment["APUITEST_DRIVE_CREDENTIAL_LOG"] = attemptsLog.path
        let settings = try XCTUnwrap(launch(["-driveClientId", "fixture.apps.googleusercontent.com",
                                            "-APUITestStandInKey", "DriveClientSecret",
                                            "-APUITestDriveKeychainFailure"]))
        func status(startingWith prefix: String) -> XCUIElement {
            settings.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH %@ OR value BEGINSWITH %@", prefix, prefix)).firstMatch
        }
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let before = try keychainSecretReads()
        XCTAssertTrue(app.showSettingsPanel("Capture"))
        let configure = settings.buttons["ap.settings.driveRelay"].firstMatch
        XCTAssertTrue(configure.waitForExistence(timeout: 5))
        XCTAssertEqual(try keychainSecretReads(), before, "Opening Capture must stay quiet")
        configure.click()

        let secret = settings.secureTextFields["ap.settings.driveClientSecret"].firstMatch
        try revealControl(secret, in: settings)
        XCTAssertEqual(try keychainSecretReads(), before + ["DriveClientSecret"])
        let readFailure = status(startingWith: "Couldn’t read the Google Drive client secret")
        XCTAssertTrue(readFailure.exists && text(of: readFailure).contains("Unlock your Keychain"),
                      "Configure should explain the failed read and how to retry")
        shoot(settings, "s114-drive-secret-read")

        secret.click()
        secret.typeText("fixture-secret")
        secret.typeKey(.return, modifierFlags: [])
        let saveFailure = status(startingWith: "Couldn’t save the Google Drive client secret")
        XCTAssertTrue(saveFailure.exists && text(of: saveFailure).contains("Unlock your Keychain"),
                      "Editing should explain the failed save and how to retry")
        let signIn = settings.buttons["Sign in to Google Drive"].firstMatch
        try revealControl(signIn, in: settings)
        XCTAssertTrue(signIn.isEnabled, "Sign in should allow retrying the failed save")
        let edits = try String(contentsOf: attemptsLog, encoding: .utf8)
        XCTAssertTrue(edits.split(separator: "\n").allSatisfy { $0 == "save" } && !edits.isEmpty)
        signIn.click()

        let opening = status(startingWith: "Opening Google sign-in")
        XCTAssertTrue(saveFailure.exists, "Sign in should keep the save failure visible")
        XCTAssertFalse(opening.exists, "A failed save must not show the OAuth status")
        let attempts = try String(contentsOf: attemptsLog, encoding: .utf8)
        XCTAssertEqual(attempts, edits + "save\n", "Sign in should retry the save and stop on failure")
        shoot(settings, "s114-drive-secret-save")
    }

    private func checkCaptureSettings(configured: Bool) throws {
        app.launchEnvironment["APUITEST_KEYCHAIN_READ_LOG"] = keychainReadLog.path
        var args = ["-driveClientId", configured ? "fixture.apps.googleusercontent.com" : ""]
        if configured {
            args += ["-APUITestStandInKey", "DriveClientSecret", "-APUITestStandInKey", "DriveRefreshToken"]
        }
        guard let settings = launch(args) else { return }
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let before = try keychainSecretReads()

        XCTAssertTrue(app.showSettingsPanel("Capture"))
        let status = configured ? "Signed in" : "Not connected"
        XCTAssertTrue(settings.staticTexts[status].firstMatch.waitForExistence(timeout: 5))
        let afterOpening = try keychainSecretReads()
        guard afterOpening == before else {
            return XCTFail("Opening Capture read secrets: \(Array(afterOpening.dropFirst(before.count)))")
        }

        for title in ["Stage for later", "Process live", "Stage for later"] {
            let mode = settings.radioButtons[title].firstMatch
            guard mode.waitForExistence(timeout: 5) else { return XCTFail(settings.debugDescription) }
            mode.click()
            XCTAssertEqual(mode.value.map { String(describing: $0) }, "1",
                           "Capture mode should be selectable without Drive")
        }
        XCTAssertTrue(settings.staticTexts["Wired and Wi-Fi capture work without Google Drive."].firstMatch.exists)
        XCTAssertEqual(try keychainSecretReads(), before, "Changing local capture mode must not read Drive credentials")

        let configure = settings.buttons["ap.settings.driveRelay"].firstMatch
        XCTAssertEqual(configure.label, "Configure…")
        shoot(settings, configured ? "capture-drive-configured" : "capture-drive-unconfigured")
        configure.click()
        let signIn = settings.buttons[configured ? "Re-sign in" : "Sign in to Google Drive"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        XCTAssertEqual(signIn.isEnabled, configured)
        XCTAssertEqual(try keychainSecretReads(), before + ["DriveClientSecret"])
    }

    func testAPIsDefersSecretReadsUntilEditingOneKey() throws {
        app.launchEnvironment["APUITEST_KEYCHAIN_READ_LOG"] = keychainReadLog.path
        guard let settings = launch(["-APUITestStandInKey", "Gemini", "-keyValidated_Gemini", "YES"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("Processing"))

        let before = try keychainSecretReads()
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let scroll = settings.scrollViews.firstMatch
        let setup = settings.buttons["ap.settings.guidedKeySetup"].firstMatch
        for _ in 0..<12 where !setup.isHittable { scroll.scroll(byDeltaX: 0, deltaY: -200) }
        XCTAssertTrue(setup.isHittable)
        let after = try keychainSecretReads()
        guard after == before else {
            return XCTFail("Opening APIs read secrets: \(Array(after.dropFirst(before.count)))")
        }

        scroll.scroll(byDeltaX: 0, deltaY: -700)
        let edit = settings.buttons["ap.settings.editKey.Gemini"].firstMatch
        for _ in 0..<12 where !edit.isHittable { scroll.scroll(byDeltaX: 0, deltaY: -120) }
        XCTAssertTrue(edit.isHittable)
        XCTAssertTrue(settings.staticTexts["Validated"].firstMatch.exists, "presence still shows the key's status")
        shoot(settings, "apis-key-status")
        edit.click()
        let sheet = settings.sheets.firstMatch
        let field = sheet.secureTextFields["ap.settings.keyEditor.field"].firstMatch
        guard field.waitForExistence(timeout: 5) else { return XCTFail(settings.debugDescription) }
        XCTAssertEqual(try keychainSecretReads(), before + ["Gemini"])
        shoot(settings, "apis-key-editor")
        XCTAssertFalse(sheet.buttons["Save Key"].isEnabled, "opening the editor leaves the saved key unchanged")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(sheet.buttons["Remove Key"].isEnabled, "emptying an opened key offers removal")
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try keychainSecretReads(), before + ["Gemini"])
    }

    func testJPEGAndDocumentBreakOverridesStayInAdvanced() throws {
        let settings = try XCTUnwrap(launch(["-APUITestFreshReader", "-preOCRedInput", "NO"]))
        let export = settings.descendants(matching: .any)["ap.settings.outputImageFile"].firstMatch
        let size = settings.descendants(matching: .any)["ap.settings.exportedImageSize"].firstMatch
        XCTAssertTrue(app.showSettingsPanel("Output"))
        XCTAssertFalse(export.exists)
        XCTAssertFalse(size.exists)
        XCTAssertFalse(settings.staticTexts["Box Finder colour"].exists)
        XCTAssertFalse(settings.staticTexts["Folder Finder colour"].exists)
        for tab in ["Processing", "APIs"] {
            XCTAssertTrue(app.showSettingsPanel(tab))
            XCTAssertFalse(settings.descendants(matching: .any)["ap.segmentation.chatGPTRoute"].firstMatch.exists)
            XCTAssertFalse(settings.staticTexts["ap.settings.chatGPTPlan"].exists)
        }
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        try revealControl(export, in: settings)
        XCTAssertEqual("\(export.value ?? "")", "0")
        XCTAssertFalse(size.exists)
        export.click()
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertTrue(size.isEnabled)
        shoot(settings, "advanced-jpeg-export")
        export.click()
        XCTAssertTrue(size.waitForNonExistence(timeout: 5))
        try openBreakConnection(in: settings)
        XCTAssertTrue(settings.descendants(matching: .any)["ap.segmentation.chatGPTRoute"].firstMatch.exists)
        settings.descendants(matching: .any)["ap.settings.overrideConnection"].firstMatch.click()
        XCTAssertFalse(settings.descendants(matching: .any)["ap.segmentation.chatGPTRoute"].firstMatch.exists)
    }

    private func openBreakConnection(in settings: XCUIElement) throws {
        if !settings.descendants(matching: .any)["ap.settings.breakOverride"].firstMatch.exists {
            XCTAssertTrue(app.showSettingsPanel("Advanced"))
        }
        let disclosure = settings.descendants(matching: .any)["ap.settings.breakOverride"].firstMatch
        let toggle = settings.descendants(matching: .any)["ap.settings.overrideConnection"].firstMatch
        if !toggle.exists {
            try revealControl(disclosure, in: settings)
            disclosure.click()
        }
        try revealControl(toggle, in: settings)
        if "\(toggle.value ?? "")" == "0" { toggle.click() }
    }

    func testAdvancedChecksUnreadableChatGPTSignInOnlyOnRequest() throws {
        app.launchEnvironment["APUITEST_KEYCHAIN_READ_LOG"] = keychainReadLog.path
        guard let settings = launch(["-APUITestStandInKey", "ChatGPTPlanCredentials"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let before = try keychainSecretReads()

        XCTAssertTrue(app.showSettingsPanel("APIs"))
        try chooseChatGPTConnection("By your ChatGPT plan", in: settings)
        let check = settings.buttons["Check saved sign-in"].firstMatch
        for _ in 0..<12 where !check.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -160) }
        guard check.isHittable else { return XCTFail(settings.debugDescription) }
        XCTAssertEqual(try keychainSecretReads(), before)
        check.click()

        let message = "Could not open the saved ChatGPT sign-in in the Keychain."
        let error = settings.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", message, message))
        XCTAssertTrue(error.firstMatch.waitForExistence(timeout: 5), "the placeholder credential cannot be decoded")
        XCTAssertTrue(settings.buttons["Continue with ChatGPT"].firstMatch.exists, "sign-in is offered as a recovery")
        XCTAssertEqual(try keychainSecretReads(), before + ["ChatGPTPlanCredentials"])
        shoot(settings, "advanced-chatgpt-sign-in-check")
        settings.descendants(matching: .any)["ap.settings.overrideConnection"].firstMatch.click()
    }

    func testAdvancedOffersCodexOverrideForDocumentBreaks() throws {
        let codex = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fake_messages_codex", withExtension: "sh"))
        let statusFile = scratchRoot.appendingPathComponent("codex-status")
        try "signed-in".write(to: statusFile, atomically: true, encoding: .utf8)
        app.launchEnvironment["APUITEST_CODEX_STATUS_FILE"] = statusFile.path
        let settings = try XCTUnwrap(launch([
            "-localAgentTool", "codex", "-localAgentBinaryPath", codex.path,
            "-segmentationApproach", "openai", "-APUITestStandInKey", "OpenAI",
        ]))
        XCTAssertTrue(app.showSettingsPanel("APIs"))

        let browserSignIn = settings.buttons["ap.segmentation.chatGPTSignIn"].firstMatch
        let help = settings.staticTexts["ap.segmentation.chatGPTWorkspaceHelp"].firstMatch
        let check = settings.buttons["ap.segmentation.checkCodexSignIn"].firstMatch
        let reuse = settings.staticTexts["ap.segmentation.usingCodex"].firstMatch
        let status = settings.staticTexts["ap.segmentation.codexStatus"].firstMatch

        try chooseChatGPTConnection("By your ChatGPT plan", in: settings)
        XCTAssertTrue(browserSignIn.waitForExistence(timeout: 5))
        XCTAssertTrue(help.exists)
        XCTAssertTrue((help.value as? String ?? help.label).contains("workspace may block this sign-in"))
        XCTAssertFalse(check.exists)
        shoot(settings, "advanced-direct-chatgpt-plan")

        try chooseChatGPTConnection("Through Codex CLI", in: settings)
        XCTAssertTrue(reuse.waitForExistence(timeout: 5))
        XCTAssertTrue((reuse.value as? String ?? reuse.label).contains("you don’t need to sign in again"))
        XCTAssertFalse(browserSignIn.exists)
        XCTAssertFalse(help.exists)
        XCTAssertFalse(status.exists, "the result appears after an explicit check")
        try revealControl(check, in: settings)
        check.click()
        XCTAssertTrue(waitUntil { status.exists && (status.value as? String ?? status.label) == "Codex CLI is signed in to ChatGPT." })
        shoot(settings, "advanced-codex-document-breaks")

        try "signed-out".write(to: statusFile, atomically: true, encoding: .utf8)
        check.click()
        XCTAssertTrue(waitUntil { status.exists && (status.value as? String ?? status.label).contains("codex login") })
        XCTAssertFalse(browserSignIn.exists)
        shoot(settings, "advanced-codex-signed-out")

        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertFalse(reuse.exists)
        XCTAssertFalse(browserSignIn.exists)
        try chooseChatGPTConnection("By API key", in: settings)
        XCTAssertTrue(waitUntil { !reuse.exists })
        XCTAssertFalse(browserSignIn.exists)
        XCTAssertFalse(check.exists)
        XCTAssertFalse(help.exists)
        XCTAssertFalse(status.exists)
        settings.descendants(matching: .any)["ap.settings.overrideConnection"].firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        XCTAssertFalse(browserSignIn.exists)
        XCTAssertFalse(check.exists)
    }

    func testAdvancedGuidesMissingCodexForDocumentBreaks() throws {
        let missing = scratchRoot.appendingPathComponent("missing-codex")
        let settings = try XCTUnwrap(launch(["-localAgentTool", "codex", "-localAgentBinaryPath", missing.path]))
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        try chooseChatGPTConnection("Through Codex CLI", in: settings)
        let status = settings.staticTexts["ap.segmentation.codexStatus"].firstMatch
        try revealControl(status, in: settings)
        let message = status.value as? String ?? status.label
        XCTAssertTrue(message.contains("Codex CLI was not found"))
        XCTAssertTrue(message.contains("Settings › Advanced"))
        XCTAssertFalse(settings.buttons["ap.segmentation.checkCodexSignIn"].firstMatch.exists)
        XCTAssertFalse(settings.buttons["ap.segmentation.chatGPTSignIn"].firstMatch.exists)
        shoot(settings, "advanced-codex-missing")
        settings.descendants(matching: .any)["ap.settings.overrideConnection"].firstMatch.click()
    }

    private func chooseChatGPTConnection(_ title: String, in settings: XCUIElement) throws {
        try openBreakConnection(in: settings)
        let picker = settings.descendants(matching: .any)["ap.segmentation.chatGPTRoute"].firstMatch
        try revealControl(picker, in: settings)
        picker.click()
        let choice = app.menuItems[title].firstMatch
        _ = try XCTUnwrap(choice.waitForExistence(timeout: 5) ? choice : nil, app.debugDescription)
        choice.click()
    }

    private func revealControl(_ control: XCUIElement, in settings: XCUIElement) throws {
        let scroll = settings.scrollViews.firstMatch
        for _ in 0..<12 where !control.isHittable { scroll.scroll(byDeltaX: 0, deltaY: -130) }
        _ = try XCTUnwrap(control.isHittable ? control : nil, settings.debugDescription)
    }

    private func keychainSecretReads() throws -> [String] {
        guard FileManager.default.fileExists(atPath: keychainReadLog.path) else { return [] }
        return try String(contentsOf: keychainReadLog, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    private func tour(appearance: String) throws {
        let state = scratchRoot.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = state.path
        guard let settings = launch(["-archiveAppearance", appearance, "-APUITestKeepPagesOnMac"]) else { return }
        let buttons = XCUIApplication.settingsPanels.map { app.settingsPanelButton($0) }
        for (title, button) in zip(XCUIApplication.settingsPanels, buttons) {
            XCTAssertTrue(button.waitForExistence(timeout: 5), "the toolbar must hold the \(title) tab")
        }
        let xs = buttons.filter(\.exists).map(\.frame.minX)
        XCTAssertEqual(xs.count, XCUIApplication.settingsPanels.count)
        XCTAssertEqual(xs, xs.sorted(), "the tabs must sit in the design's order")

        var sizes: Set<String> = []
        for title in XCUIApplication.settingsPanels {
            XCTAssertTrue(app.showSettingsPanel(title), "the \(title) tab must be shown by its toolbar button")
            for id in Self.marks[title] ?? [] {
                XCTAssertTrue(settings.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 5),
                              "\(title) must hold \(id)")
            }
            let otherControls = Self.marks.filter { $0.key != title }.values.flatMap { $0 }
            for id in otherControls {
                XCTAssertFalse(settings.descendants(matching: .any)[id].firstMatch.exists,
                               "\(title) must leave \(id) in its own tab")
            }
            LayoutGuard.waitUntilSettled(settings)
            sizes.insert("\(Int(settings.frame.width))x\(Int(settings.frame.height))")
            if title == "General" {
                // The launch flag respects the privacy switch without turning it on.
                let privacy = settings.descendants(matching: .any)["ap.settings.staysOnMac"].firstMatch
                XCTAssertTrue(privacy.isHittable, "the privacy switch starts in view")
                if "\(privacy.value ?? "")" != "1" { privacy.click() }
                let banner = settings.staticTexts["ap.settings.readerOffMacGrayed"].firstMatch
                guard waitUntil(5, { banner.exists && banner.isHittable }) else {
                    return XCTFail("The privacy explanation must be visible without scrolling when enabled")
                }
                let pixels = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()))
                let contrast = try XCTUnwrap(pixels.contrast(under: banner.frame))
                XCTAssertGreaterThanOrEqual(contrast, 4.5, "privacy explanation contrast in \(appearance) mode")
                print("[settings] privacy explanation contrast in \(appearance) mode: \(contrast):1")
            }
            shoot(settings, "settings-tab-\(XCUIApplication.settingsPanelID(title))-\(appearance)")
            if settings.scrollViews.firstMatch.exists { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -2000) }
            shoot(settings, "settings-tab-\(XCUIApplication.settingsPanelID(title))-\(appearance)-end")
        }
        XCTAssertEqual(sizes.count, 1, "every tab keeps one window size: \(sizes.sorted())")
        // No retired panel and no split between what the window shows and what Process Files runs.
        for gone in ["Accounts", "Collection", "Reading", "Documents", "Pages and output"] {
            XCTAssertFalse(app.settingsPanelButton(gone).exists, "the retired \(gone) panel must be gone")
        }
        XCTAssertFalse(settings.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@",
                                                                 "Not switched on yet", "Not switched on yet")).firstMatch.exists)
    }

    /// A collection's own value is written to its folder only, shows its source and Reset, and the general
    /// defaults keep theirs (§3, "Per-collection scope actually works").
    func testCollectionScopeWritesOnlyThatCollection() throws {
        guard let settings = launch() else { return }
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let dayFirst = settings.radioButtons["DD/MM (International)"].firstMatch
        XCTAssertTrue(dayFirst.waitForExistence(timeout: 5), settings.debugDescription)
        for _ in 0..<15 where !dayFirst.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -150) }
        dayFirst.click()
        let file = scratchRoot.appendingPathComponent("OUT/.archivesuite/collection-settings.json")
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("numericDatesDayFirst")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [written], timeout: 5), .completed, "the collection's file holds the choice")
        let source = settings.staticTexts["ap.settings.source.numericDatesDayFirst"].firstMatch
        let wording = (source.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? source.label
        XCTAssertEqual(wording, "Set for this collection")
        let reset = settings.buttons["ap.settings.reset.numericDatesDayFirst"].firstMatch
        XCTAssertTrue(reset.exists, "a collection's own value can be removed")
        XCTAssertEqual(reset.label, "Use App Default")
        shoot(settings, "settings-collection-scope-dd-mm")

        // Expand Scope disclosure to switch back to General defaults.
        // The Scope disclosure is a button (S-245), so the Editing picker keeps its own identifier.
        XCTAssertTrue(app.showSettingsPanel("General"))
        let scope = settings.popUpButtons["ap.settings.scope"].firstMatch
        if !scope.exists { app.expandScopeDisclosure() }
        XCTAssertTrue(scope.waitForExistence(timeout: 5), settings.debugDescription)
        bringIntoView(scope, in: settings)
        scope.click()
        app.menuItems["General defaults"].firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let monthFirst = settings.radioButtons["MM/DD (US)"].firstMatch
        for _ in 0..<15 where !monthFirst.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -150) }
        XCTAssertEqual(monthFirst.value.map { String(describing: $0) }, "1", "the general default stays month first")
        shoot(settings, "settings-general-scope-mm-dd")

        // Back on the collection, Reset returns it to the inherited value.
        XCTAssertTrue(app.showSettingsPanel("General"))
        if !scope.exists { app.expandScopeDisclosure() }
        bringIntoView(scope, in: settings)
        scope.click()
        app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Collection: ")).firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        for _ in 0..<15 where !reset.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -150) }
        reset.click()
        XCTAssertTrue(waitUntil { !reset.exists }, "Reset clears the collection's own value")
        XCTAssertEqual(monthFirst.value.map { String(describing: $0) }, "1", "the collection inherits month first again")
    }

    /// An Advanced setting in use is named on Processing, with View and Reset (§5.5). It starts with nothing Advanced in
    /// use whatever ran before it in the guest, and presses the dialog's own Reset: a general setting an earlier test left
    /// (a money ceiling, Keep pages on this Mac) puts a row Reset on Processing too (W49.proc-fix-advanced-reset-uitest-order).
    func testAdvancedSettingInUseIsNamedOnProcessing() throws {
        guard let settings = launch(["-APUITestClearAdvanced"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let banner = settings.descendants(matching: .any)["ap.settings.advancedInUse"].firstMatch
        XCTAssertFalse(banner.exists, "nothing Advanced is in use at the start")
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        let log = settings.descendants(matching: .any)["ap.settings.logFile"].firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        for _ in 0..<20 where !log.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200) }
        log.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "a log file switched on is named on Processing")
        shoot(settings, "settings-advanced-in-use")
        settings.buttons["ap.settings.advancedInUse.view"].firstMatch.click()
        XCTAssertTrue(settings.descendants(matching: .any)["ap.settings.panel.advanced"].firstMatch.waitForExistence(timeout: 5),
                      "View opens the Advanced tab")
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        settings.buttons["ap.settings.advancedInUse.reset"].firstMatch.click()
        let dialog = app.descendants(matching: .any).matching(NSPredicate(
            format: "elementType == %d OR elementType == %d",
            XCUIElement.ElementType.sheet.rawValue, XCUIElement.ElementType.dialog.rawValue)).firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5), "Reset asks first")
        let confirm = dialog.buttons.matching(NSPredicate(format: "label == %@", "Restore Defaults")).firstMatch
        guard confirm.waitForExistence(timeout: 5) else { return XCTFail("the dialog's Reset: \(dialog.debugDescription)") }
        confirm.click()
        XCTAssertTrue(waitUntil { !dialog.exists }, "the dialog closes")
        XCTAssertTrue(waitUntil { !banner.exists }, "Reset puts the Advanced setting back")
        // The stored key itself went back, not only the line: the Advanced tab's switch is off again.
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertEqual(log.value.map { String(describing: $0) }, "0", "the log file switch is off after Reset")
    }

    /// S-218 (W50.rc2-proc-s218-verify): Advanced's disclosures are buttons, which assistive technology can press,
    /// not `DisclosureGroup` triangles, which carry no accessibility action. Each reads collapsed by default; the two
    /// the suspect named open on a click to show their controls and close again.
    func testAdvancedDisclosuresAreButtonsThatOpenAndClose() throws {
        guard let settings = launch(["-useGateway", "NO", "-useLocalAgent", "NO"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        for id in ["downloads", "gateway", "cli", "localSegmenter", "cluster", "visionTuning"] {
            let button = settings.buttons["ap.settings.\(id).disclosure"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(id) is a button: \(settings.debugDescription)")
            XCTAssertEqual("\(button.value ?? "")", "collapsed", "\(id) starts collapsed")
        }
        for (id, revealed) in [("downloads", "ap.settings.placeHandOnImage"), ("gateway", "ap.settings.localModel")] {
            let button = settings.buttons["ap.settings.\(id).disclosure"].firstMatch
            let control = settings.descendants(matching: .any)[revealed].firstMatch
            XCTAssertFalse(control.exists, "\(revealed) is hidden while \(id) is collapsed")
            try revealControl(button, in: settings)
            button.click()
            XCTAssertTrue(control.waitForExistence(timeout: 5), "opening \(id) shows \(revealed)")
            XCTAssertEqual("\(button.value ?? "")", "expanded")
            shoot(settings, "settings-advanced-\(id)-open")
            button.click()
            XCTAssertTrue(waitUntil { !control.exists }, "closing \(id) hides \(revealed) again")
        }
    }

    /// Preserve accessible button actions when moving these disclosures to their new tabs.
    func testScopeAndHistoricalDatesDisclosuresAreButtonsThatOpenAndClose() throws {
        guard let settings = launch() else { return }
        let groups = [("Advanced", "Historical dates", "ap.settings.historicalDates.disclosure", "ap.settings.dateYearRange"),
                      ("General", "Scope", "ap.settings.scopeDisclosure", "ap.settings.scope")]
        for (tab, title, id, revealed) in groups {
            XCTAssertTrue(app.showSettingsPanel(tab))
            let triangle = settings.disclosureTriangles.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            XCTAssertFalse(triangle.exists, "\(title) is not a disclosure triangle: \(triangle.debugDescription)")
            let button = settings.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(title) is a button: \(settings.debugDescription)")
            guard button.exists else { continue }
            let control = settings.descendants(matching: .any)[revealed].firstMatch
            if "\(button.value ?? "")" == "expanded" { button.click() }
            XCTAssertTrue(waitUntil { !control.exists }, "\(revealed) is hidden while \(title) is collapsed")
            bringIntoView(button, in: settings)
            button.click()
            XCTAssertTrue(control.waitForExistence(timeout: 5), "opening \(title) shows \(revealed)")
            XCTAssertEqual("\(button.value ?? "")", "expanded")
            shoot(settings, "settings-\(tab.lowercased())-\(id)-open")
            button.click()
            XCTAssertTrue(waitUntil { !control.exists }, "closing \(title) hides \(revealed) again")
        }
    }

    /// A preset fills the reader, and the rows below follow it.
    func testFastAndFreePresetChoosesAppleVision() throws {
        // No launch arguments for the reader's flags: an argument outranks what the preset writes.
        guard let settings = launch() else { return }
        XCTAssertTrue(app.showSettingsPanel("General"))
        let fast = settings.buttons["ap.settings.preset.fastFree"].firstMatch
        XCTAssertTrue(fast.waitForExistence(timeout: 5))
        fast.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let reader = settings.descendants(matching: .any)["ap.settings.readerPicker"].firstMatch
        XCTAssertTrue(waitUntil { self.text(of: reader).contains("Apple Vision") }, text(of: reader))
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let batch = settings.descendants(matching: .any)["ap.settings.batchModeUnavailable"].firstMatch
        XCTAssertTrue(batch.waitForExistence(timeout: 5) && text(of: batch).contains("on this Mac"))
        XCTAssertTrue(app.showSettingsPanel("General"))
        shoot(settings, "settings-preset-fast-free")
        settings.buttons["ap.settings.preset.cloud"].firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(waitUntil { self.text(of: reader).contains(" · ") }, "Cloud chooses a provider's model: \(text(of: reader))")
    }

    /// W49.proc-stays-on-mac-gray-cloud (owner, 2026-11-26): while "Keep pages on this Mac" is on, the Reader menu grays
    /// out the subscription and cloud readers and the Cloud preset is unavailable; turned off, they can be chosen again.
    func testKeepPagesOnThisMacGraysOutCloudReaders() throws {
        guard let settings = launch(["-APUITestKeepPagesOnMac"]) else { return }
        XCTAssertTrue(app.showSettingsPanel("General"))
        let keep = settings.descendants(matching: .any)["ap.settings.staysOnMac"].firstMatch
        let setup = settings.buttons["ap.settings.setupQuestions"].firstMatch
        XCTAssertTrue(keep.isHittable && setup.isHittable, "privacy and setup are accessible without scrolling")
        func isOn() -> Bool { "\(keep.value ?? "")" == "1" }
        func setKeep(_ on: Bool) {
            if !keep.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 9000) }
            if isOn() != on { keep.click() }
            XCTAssertTrue(waitUntil { isOn() == on }, "the privacy switch matches the new choice")
        }
        let reader = settings.descendants(matching: .any)["ap.settings.readerPicker"].firstMatch
        let cloudPreset = settings.buttons["ap.settings.preset.cloud"].firstMatch
        // With no key every cloud model is in the picker's "More cloud models…" submenu (S-220): open it and take
        // one exact reader there, not the first middle-dot row anywhere in the menus.
        let moreCloud = reader.menuItems["More cloud models…"].firstMatch
        let cloudItem = reader.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Gemini · ")).firstMatch
        func openCloudModels() {
            XCTAssertTrue(moreCloud.waitForExistence(timeout: 5), "the picker has its cloud submenu")
            moreCloud.hover()
        }
        let cliItem = app.menuItems.matching(NSPredicate(format: "title ENDSWITH %@", "on its own sign-in")).firstMatch

        setKeep(true)
        settings.buttons["ap.settings.preset.fastFree"].firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(waitUntil { self.text(of: reader).contains("Apple Vision") }, text(of: reader))
        XCTAssertTrue(app.showSettingsPanel("General"))
        XCTAssertTrue(waitUntil { !cloudPreset.isEnabled }, "the Cloud preset is grayed out")
        let banners = settings.descendants(matching: .any).matching(identifier: "ap.settings.readerOffMacGrayed")
        let banner = banners.firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5) && banner.isHittable, "the privacy banner is visible above the presets")
        XCTAssertEqual(banners.count, 1)
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        revealReader(reader, in: settings)
        reader.click()
        XCTAssertTrue(app.menuItems["Apple Vision (on this Mac)"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.menuItems["Apple Vision (on this Mac)"].firstMatch.isEnabled, "a reader on this Mac stays offered")
        XCTAssertTrue(cliItem.exists && !cliItem.isEnabled, "the subscription CLI is grayed out")
        openCloudModels()
        XCTAssertTrue(cloudItem.waitForExistence(timeout: 5) && !cloudItem.isEnabled, "a cloud reader is grayed out: \(cloudItem.debugDescription)")
        XCTAssertFalse(cloudItem.label.contains("add key in APIs"), "grayed-out models show their names without repeated setup instructions")
        shoot(settings, "settings-keep-pages-on-mac-grayed")
        app.typeKey(.escape, modifierFlags: [])   // the submenu
        app.typeKey(.escape, modifierFlags: [])   // the picker
        XCTAssertTrue(text(of: reader).contains("Apple Vision"), "a grayed reader cannot be chosen: \(text(of: reader))")

        XCTAssertTrue(app.showSettingsPanel("General"))
        setKeep(false)
        XCTAssertTrue(waitUntil { cloudPreset.isEnabled }, "the Cloud preset is offered again")
        XCTAssertFalse(banner.exists)
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        revealReader(reader, in: settings)
        reader.click()
        openCloudModels()
        XCTAssertTrue(cloudItem.waitForExistence(timeout: 5) && cloudItem.isEnabled,
                      "a cloud reader can be chosen again: \(cloudItem.debugDescription)")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.showSettingsPanel("General"))
        setKeep(true)   // the built-in default, for the next test in this guest
    }

    /// W49.proc-s068-check (S-068): a custom gateway with a remote URL must not pass as local under "Keep pages on this Mac"
    /// even when the local-model checkbox is ticked.
    func testS068RemoteGatewayMarkedLocalCannotPassAsLocalUnderKeepPagesOnMac() throws {
        guard let settings = launch(["-APUITestKeepPagesOnMac",
                                     "-gatewayBaseURL", "https://gateway.s068.invalid/v1",
                                     "-gatewayModelID", "s068-custom-model",
                                     "-gatewayDisplayName", "S068 Remote",
                                     "-gatewayLocalModel", "YES",
                                     "-gatewayManagedModel", ""]) else { return }
        XCTAssertTrue(app.showSettingsPanel("General"))
        let keep = settings.descendants(matching: .any)["ap.settings.staysOnMac"].firstMatch
        func isOn() -> Bool { "\(keep.value ?? "")" == "1" }
        if isOn() != true { keep.click() }
        XCTAssertTrue(waitUntil { isOn() }, "Keep pages on this Mac is on")
        let reader = settings.descendants(matching: .any)["ap.settings.readerPicker"].firstMatch
        settings.buttons["ap.settings.preset.fastFree"].firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(waitUntil { self.text(of: reader).contains("Apple Vision") }, text(of: reader))
        revealReader(reader, in: settings)
        reader.click()
        let gw = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "S068 Remote")).firstMatch
        XCTAssertTrue(gw.waitForExistence(timeout: 5), "the custom gateway is in the menu")
        XCTAssertFalse(gw.title.contains("local server on this Mac"), "remote gateway must not be labeled local: \(gw.title)")
        XCTAssertFalse(gw.isEnabled, "remote gateway must be disabled under Keep pages on this Mac")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testRemoteGatewayMarkedLocalDoesNotMatchLocalHDOrSkipRotationAndKeyChecks() throws {
        let state = scratchRoot.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = state.path
        let image = scratchRoot.appendingPathComponent("IN/Photo.jpg")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [:])).write(to: image)
        let settings = try XCTUnwrap(launch(["-APUITestKeepPagesOnMac",
            "-useAppleVision", "NO", "-useGateway", "YES", "-useLocalAgent", "NO",
            "-gatewayBaseURL", "https://gateway.s068.invalid/v1", "-gatewayModelID", "s068-custom-model",
            "-gatewayDisplayName", "S068 Remote", "-gatewayLocalModel", "YES", "-gatewayManagedModel", "",
            "-preOCRedInput", "NO", "-rotationModeRaw", "llmSingle"]))
        XCTAssertTrue(app.showSettingsPanel("General"))
        let keep = settings.descendants(matching: .any)["ap.settings.staysOnMac"].firstMatch
        if "\(keep.value ?? "")" != "1" { keep.click() }
        XCTAssertTrue(waitUntil { "\(keep.value ?? "")" == "1" })
        let localHD = settings.buttons["ap.settings.preset.localHD"].firstMatch
        let caption = settings.descendants(matching: .any)["ap.settings.preset.caption"].firstMatch
        XCTAssertTrue(localHD.exists)
        XCTAssertFalse(localHD.isSelected, "A remote gateway must not select Local HD")
        XCTAssertTrue(text(of: caption).contains("match no workflow preset"), text(of: caption))
        shoot(settings, "s098-remote-local-hd")

        XCTAssertTrue(app.showSettingsPanel("Output"))
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -220)
        LayoutGuard.waitUntilSettled(settings)
        let fallback = settings.descendants(matching: .any)["ap.settings.rotationFallback"].firstMatch
        XCTAssertFalse(fallback.exists, "The remote gateway has an LLM rotation route")
        shoot(settings, "s098-remote-rotation")
        settings.typeKey("w", modifierFlags: .command)
        app.buttons["Add Files…"].firstMatch.click()
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(image.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(open.isEnabled)
        open.click()
        XCTAssertTrue(open.waitForNonExistence(timeout: 10))
        let missingKey = "No gateway key is saved"
        let reason = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (label BEGINSWITH %@ OR value BEGINSWITH %@)",
            "ap.ocr.startBlockedReason", missingKey, missingKey)).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 8), "Start must explain the missing gateway key")
        XCTAssertFalse(app.buttons["ap.ocr.start"].firstMatch.isEnabled, "Start must wait for a gateway key")
        shoot(app.windows.firstMatch, "s098-missing-gateway-key")
    }

    func testSearchablePlacementCanBeSetForOneInputFormat() throws {
        guard let settings = launch() else { return }
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        let picker = settings.descendants(matching: .any)["ap.sheet.forms.format"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        for _ in 0..<20 where !picker.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -180) }
        picker.click()
        app.menuItems["JPEG"].click()
        let printed = settings.descendants(matching: .any)["ap.sheet.forms.printed"].firstMatch
        guard printed.waitForExistence(timeout: 5) else { return XCTFail(settings.debugDescription) }
        let scroll = settings.scrollViews.firstMatch
        for _ in 0..<12 where !(printed.isHittable && scroll.frame.insetBy(dx: 0, dy: 20).contains(printed.frame)) {
            scroll.scroll(byDeltaX: 0, deltaY: -120)
        }
        XCTAssertEqual(printed.value.map { String(describing: $0) }, "0")
        printed.click()
        XCTAssertEqual(printed.value.map { String(describing: $0) }, "1")
        shoot(settings, "settings-placement-jpeg")
        picker.click()
        app.menuItems["PNG"].click()
        XCTAssertEqual(printed.value.map { String(describing: $0) }, "0")
        picker.click()
        app.menuItems["JPEG"].click()
        XCTAssertEqual(printed.value.map { String(describing: $0) }, "1")
    }

    /// Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 6): on a direct Gemini key the agreement rule's disagreements ask
    /// the run's own OCR model, so the tab says so and no longer says the page is left as it is.
    func testDirectKeyRotationAsksTheOCRModel() throws {
        guard let settings = launch(["-selectedProvider", "Gemini", "-useAppleVision", "NO", "-useGateway", "NO",
                                     "-useLocalAgent", "NO", "-preOCRedInput", "NO", "-rotationModeRaw", "agreement"])
        else { return }
        XCTAssertTrue(app.showSettingsPanel("Output"))
        let note = settings.staticTexts["ap.settings.ocrModelRotation"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: note).contains("ask your OCR model"), text(of: note))
        XCTAssertFalse(settings.staticTexts["ap.settings.rotationUnsure"].exists)
        XCTAssertFalse(settings.staticTexts["ap.settings.openRouterRotation"].exists)
        shoot(settings, "settings-direct-key-rotation")
    }

    func testOpenRouterRotationExplainsCloudCallsAndKeepsBatchUnavailable() throws {
        guard let settings = launch(["-selectedProvider", "OpenRouter", "-useAppleVision", "NO", "-useGateway", "NO",
                                     "-useLocalAgent", "NO", "-preOCRedInput", "NO", "-rotationModeRaw", "agreement"])
        else { return }
        XCTAssertTrue(app.showSettingsPanel("Output"))
        let rotation = settings.staticTexts["ap.settings.openRouterRotation"]
        XCTAssertTrue(rotation.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: rotation).contains("Gemini 3.7 Flash through OpenRouter"), text(of: rotation))
        XCTAssertTrue(text(of: rotation).contains("estimate includes these calls"), text(of: rotation))
        XCTAssertFalse(settings.staticTexts["ap.settings.rotationUnsure"].exists)
        shoot(settings, "settings-openrouter-rotation")
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let batch = settings.descendants(matching: .any)["ap.settings.batchMode"].firstMatch
        for _ in 0..<12 where !batch.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200) }
        XCTAssertTrue(batch.exists)
        XCTAssertFalse(batch.isEnabled)
    }

    /// W52.ux-processor-calm visual audit: captures Setup Wizard, Main Window (with Setup summary & 2-line Cost Estimate),
    /// Settings (General, Processing, APIs, Advanced), and Live Capture (Stage for later) for visual inspection.
    func testCalmUXVisualAudit() throws {
        continueAfterFailure = false
        let sampleImage = scratchRoot.appendingPathComponent("IN/sample-page.jpg")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [:])).write(to: sampleImage)

        // 1. Setup Wizard opens in a single sheet
        let state = scratchRoot.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = state.path
        app.launchArguments += [
            "-APUITestGeneralInterview",
            "-APUITestSyntheticSuitePair",
            "-archiveAppearance", "light",
        ]
        app.launch()
        app.activate()
        let main = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        XCTAssertTrue(main.waitForExistence(timeout: 10))
        let wizard = app.descendants(matching: .any)["ap.advisor"].firstMatch
        XCTAssertTrue(wizard.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["ap.advisor.verticalText"].firstMatch.exists)
        LayoutGuard.waitUntilSettled(main)
        shoot(main, "w52-calm-setup-wizard")
        app.showSetupRecommendations()
        for id in ["higherAccuracyMac", "subscription", "cloudAPI"] {
            XCTAssertTrue(app.buttons["ap.quickStart.choice.\(id)"].firstMatch.exists)
        }
        app.buttons["ap.advisor.cancel"].firstMatch.click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 5))

        // 2. Main Window: Process Files (2-segment mode picker, Setup summary, 2-line Cost Estimate)
        XCTAssertFalse(main.radioButtons["Tools"].exists, "Tools tab must be demoted to menu bar")
        XCTAssertTrue(main.buttons["ap.ocr.openSettings"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(main.descendants(matching: .any)["ap.ocr.costBreakdownToggle"].firstMatch.waitForExistence(timeout: 5))
        LayoutGuard.waitUntilSettled(main)
        shoot(main, "w52-calm-main-window")

        // 3. Live Capture: Stage for later (hidden disabled Output folder, hidden Drive off, tucked connection help)
        let liveTab = [main.radioButtons["Live Capture"], main.buttons["Live Capture"]].first { $0.exists }
        try XCTUnwrap(liveTab, "Live Capture tab must exist").click()
        XCTAssertTrue(main.buttons["live.start"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(main.descendants(matching: .any)["live.outputFolder"].firstMatch.exists,
                       "Output folder must be hidden in Stage for later mode")
        LayoutGuard.waitUntilSettled(main)
        shoot(main, "w52-calm-live-capture")

        // 4. Settings: General holds Scope and presets. APIs holds the Keychain note.
        let settings = app.showSettingsWindow()
        XCTAssertTrue(settings.exists)
        XCTAssertFalse(app.settingsPanelButton("Appearance").exists, "Appearance has a home in General")
        XCTAssertTrue(app.showSettingsPanel("General"))
        XCTAssertFalse(settings.buttons["ap.settings.preset.cluster"].firstMatch.exists, "Cluster preset stays out of General")
        shoot(settings, "w52-calm-settings-general")
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertFalse(settings.buttons["ap.segmentation.openSettingsSheet"].firstMatch.exists, "Duplicate Advisor button must be removed")
        LayoutGuard.waitUntilSettled(settings)
        shoot(settings, "w52-calm-settings-processing")

        XCTAssertTrue(app.showSettingsPanel("APIs"))
        XCTAssertTrue(settings.staticTexts["ap.settings.keychainNote"].firstMatch.waitForExistence(timeout: 5))
        LayoutGuard.waitUntilSettled(settings)
        shoot(settings, "w52-calm-settings-apis")

        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        LayoutGuard.waitUntilSettled(settings)
        shoot(settings, "w52-calm-settings-advanced")
    }

    /// S-311, S-314, S-323: clean defaults select an installed reader, keep one unified Setup box in Process Files,
    /// make no billing claims for uninstalled CLIs on Subscriptions, and tuck unconfigured API keys behind Add API Key….
    func testCleanDefaultsSurfaceBudget() throws {
        continueAfterFailure = false
        let settings = try XCTUnwrap(launch(["-APUITestFreshReader"]))
        let readerSummary = app.descendants(matching: .any)["ap.ocr.readerSummary"].firstMatch
        XCTAssertTrue(readerSummary.waitForExistence(timeout: 5))
        XCTAssertTrue(text(of: readerSummary).contains("Apple Vision"),
                      "fresh install without downloaded models should default to Apple Vision, got: \(text(of: readerSummary))")
        XCTAssertTrue(app.buttons["ap.ocr.advisor"].firstMatch.exists)
        XCTAssertTrue(app.buttons["ap.ocr.openSettings"].firstMatch.exists)
        let mainWindow = app.windows.matching(NSPredicate(format: "title CONTAINS %@", "Archive Processor")).firstMatch
        if mainWindow.exists { shoot(mainWindow, "s314-sidebar-setup") }

        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let picker = settings.popUpButtons["ap.settings.readerPicker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(text(of: picker).contains("not downloaded"), "fresh install must not select a not-downloaded reader")
        XCTAssertFalse(settings.staticTexts["ap.settings.managedOCRHome"].firstMatch.exists)

        XCTAssertTrue(app.showSettingsPanel("Subscriptions"))
        let status = settings.staticTexts["ap.settings.localAgentStatus"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let statusText = text(of: status)
        XCTAssertTrue(statusText.localizedCaseInsensitiveContains("not installed"),
                      "uninstalled CLI should state it is not installed, got: \(statusText)")
        XCTAssertFalse(statusText.localizedCaseInsensitiveContains("subscription"))
        XCTAssertFalse(statusText.localizedCaseInsensitiveContains("billing"))
        XCTAssertFalse(settings.buttons["Detect & Verify"].firstMatch.exists,
                       "Detect & Verify should stay hidden when the CLI is not installed")
        shoot(settings, "s311-subscriptions-clean")

        XCTAssertTrue(app.showSettingsPanel("APIs"))
        XCTAssertFalse(settings.staticTexts["Not set"].firstMatch.exists,
                       "clean APIs tab should show no Not set rows")
        for provider in ["Gemini", "Anthropic", "OpenAI", "Mistral", "OpenRouter", "Gateway"] {
            XCTAssertFalse(settings.buttons["ap.settings.editKey.\(provider)"].firstMatch.exists,
                           "unconfigured \(provider) should be behind Add API Key…")
        }
        let addKey = settings.descendants(matching: .any)["ap.settings.addAPIKey"].firstMatch
        XCTAssertTrue(addKey.waitForExistence(timeout: 5), settings.debugDescription)
        shoot(settings, "s311-apis-clean")
    }

    /// Scrolls the Settings pane toward `element` until it can be clicked: Scope sits above the date rows, which are
    /// below the first screen, so a fixed direction overshoots one or the other.
    private func bringIntoView(_ element: XCUIElement, in settings: XCUIElement) {
        let pane = settings.scrollViews.firstMatch
        for _ in 0..<20 where !element.isHittable {
            pane.scroll(byDeltaX: 0, deltaY: element.frame.midY < pane.frame.midY ? 150 : -150)
        }
        XCTAssertTrue(element.isHittable, "\(element.identifier) should scroll into view")
    }

    private func revealReader(_ reader: XCUIElement, in settings: XCUIElement) {
        for _ in 0..<6 where !reader.isHittable {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -120)
        }
        XCTAssertTrue(reader.isHittable)
    }

    private func text(of element: XCUIElement) -> String {
        guard element.exists else { return "" }
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    private func shoot(_ element: XCUIElement, _ name: String) {
        let screenshot = element.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let path = scratchRoot.appendingPathComponent("\(name).png")
        do {
            try screenshot.pngRepresentation.write(to: path, options: .atomic)
            // `vm-gui-runner.sh` copies this test-runner-owned file through the guest agent.
            print("[shot] \(name): wrote \(path.path)")
        } catch {
            XCTFail("could not write UI-test screenshot: \(error)")
        }
    }
}
