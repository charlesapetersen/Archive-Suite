import AppKit
import PDFKit
import XCTest

/// Independent UI reproductions with synthetic inputs and replies. All assertions observe the
/// settings window, Process Files status, requests as built, or files in the run's scratch output.
@MainActor
final class MessageJourneyUITests: XCTestCase {
    private var app: XCUIApplication!
    private var root: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        app = .archiveProcessorUITestApp()
    }

    override func tearDown() async throws { app?.terminate() }

    func testWizardReportsRefusedKeySave() throws {
        try prepare()
        launch("key", loadPhotos: false)
        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let guided = element("ap.settings.guidedKeySetup")
        reveal(guided, in: settings.scrollViews.firstMatch)
        XCTAssertFalse(text("Validated").exists, "the scratch row starts without a validation chip")
        guided.click()
        let sheet = settings.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        sheet.radioButtons["OpenAI"].click()
        let field = element("ap.keyWizard.keyField")
        reveal(field, in: sheet.scrollViews.firstMatch)
        field.click()
        field.typeText("sk-scratch-wizard-input")
        let validate = sheet.buttons["Validate key"]
        reveal(validate, in: sheet.scrollViews.firstMatch)
        validate.click()
        let failure = element("ap.keyWizard.saveFailure")
        XCTAssertTrue(failure.waitForExistence(timeout: 10), sheet.debugDescription)
        reveal(failure, in: sheet.scrollViews.firstMatch)
        XCTAssertTrue(sheet.staticTexts["✓ Your OpenAI key works."].exists)
        shot("s024-wizard-save-failed")
        sheet.buttons["Done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))

        XCTAssertTrue(text("Save failed").waitForExistence(timeout: 5))
        XCTAssertFalse(text("Validated").exists)
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let account = settings.buttons["ap.settings.editKey.OpenAI"].firstMatch
        XCTAssertTrue(account.exists, settings.debugDescription)
        reveal(account, in: settings.scrollViews.firstMatch)
        let chip = text("Save failed")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), settings.debugDescription)
        XCTAssertEqual(chip.frame.midY, account.frame.midY, accuracy: 12, "the chip belongs to the OpenAI row")
        XCTAssertEqual(account.label, "Enter OpenAI API key", account.debugDescription)
        XCTAssertFalse(settings.secureTextFields["OpenAI API key"].exists)
        XCTAssertFalse(text("Validated").exists)
        shot("s024-apis-save-failed")
    }

    func testOpenAIPresetHelpAndRequestMatchSelectedModel() throws {
        try prepare()
        try makePhoto("in/one.jpg")
        launch("preset")
        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let reader = element("ap.settings.readerPicker")
        reveal(reader, in: settings.scrollViews.firstMatch)
        reader.click()
        app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@ OR title ENDSWITH %@ OR title ENDSWITH %@", "Gateway", "(gateway)", "(local server on this Mac)")).firstMatch.click()
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        let preset = settings.buttons["Fill in OpenAI preset"]
        reveal(preset, in: settings.scrollViews.firstMatch)
        preset.click()
        let help = element("ap.settings.openAIPresetHelp")
        XCTAssertTrue(help.exists)
        help.click()
        let guidance = settings.popovers.firstMatch.staticTexts.firstMatch
        XCTAssertTrue(guidance.waitForExistence(timeout: 5), settings.debugDescription)
        let helpText = try XCTUnwrap(guidance.value as? String)
        XCTAssertTrue(helpText.contains("GPT-5.4 mini"), helpText)
        XCTAssertTrue(helpText.contains("supports reasoning"), helpText)
        XCTAssertTrue(helpText.contains("uses its OpenAI default"), helpText)
        shot("s025-openai-preset-help")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let model = settings.textFields["Model ID"]
        reveal(model, in: settings.scrollViews.firstMatch)
        XCTAssertEqual(model.value as? String, "gpt-5.4-mini")
        shot("s025-openai-preset")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        start()
        waitForDone(succeeded: 1)
        let reads = try calls().filter { ($0["images"] as? Int) == 1 && ($0["model"] as? String) == "gpt-5.4-mini" }
        XCTAssertEqual(reads.count, 1)
        let read = try XCTUnwrap(reads.first)
        XCTAssertEqual(read["url"] as? String, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(read["max_completion_tokens"] as? Int, 8192)
        XCTAssertTrue(read["max_tokens"] is NSNull)
        XCTAssertTrue(read["reasoning_effort"] is NSNull)
        print("[s025] preset OCR request \(read)")
    }

    func testCustomGatewayKeepsCompatibleTokenLimitForSameModel() throws {
        try prepare()
        try makePhoto("in/one.jpg")
        launch("custom-gateway", extra: [
            "-useGateway", "YES", "-gatewayLocalModel", "NO", "-gatewayBaseURL", "https://example.invalid/v1",
            "-gatewayModelID", "gpt-5.4-mini", "-gatewayUpstreamProvider", "OpenAI",
        ])
        start()
        waitForDone(succeeded: 1)
        let reads = try calls().filter { ($0["images"] as? Int) == 1 }
        XCTAssertEqual(reads.count, 1)
        let read = try XCTUnwrap(reads.first)
        XCTAssertEqual(read["model"] as? String, "gpt-5.4-mini")
        XCTAssertEqual(read["url"] as? String, "https://example.invalid/v1/chat/completions")
        XCTAssertEqual(read["max_tokens"] as? Int, 8192)
        XCTAssertTrue(read["max_completion_tokens"] is NSNull)
        XCTAssertTrue(read["reasoning_effort"] is NSNull)
    }

    /// S-018: the unverified Codex adapter does not wait for the window, so its message must not promise it.
    func testCodexLimitMessageSaysThePageWasNotRead() throws {
        try prepare()
        try makePhoto("in/one.jpg")
        let cli = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fake_messages_codex", withExtension: "sh"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path), cli.path)
        launch("codex", extra: ["-APUITestLocalAgent", "-localAgentTool", "codex", "-localAgentBinaryPath", cli.path])
        start()
        continueAfterFailures()
        waitForDone(succeeded: 0, failed: 1)
        let log = try runLog()
        XCTAssertTrue(log.contains("OpenAI Codex CLI usage limit reached"), log)
        let times = try String(contentsOf: root.appendingPathComponent("cli-calls"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
        let reset = try String(contentsOf: root.appendingPathComponent("reset"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let secondsRemaining = try XCTUnwrap(Double(reset)) - Date().timeIntervalSince1970
        XCTAssertEqual(times.count, 1)
        XCTAssertGreaterThan(secondsRemaining, 0)
        XCTAssertTrue(log.contains("This page was not read; retry it after the reset."), log)
        XCTAssertFalse(log.contains("paces to your subscription window"), log)
        print("[s018] \(times.count) CLI call and \(Int(secondsRemaining))s remained at completion.\n\(log)")
    }

    func testMissingLocalSegmenterBlocksQwenAndGLMBeforeOCR() throws {
        try prepare()
        try makePhoto("in/one.jpg")
        launch("local-segmenter-setup", extra: [
            "-APUITestStandInKey", "OpenRouter",
            "-useGateway", "YES", "-useLocalAgent", "NO", "-gatewayLocalModel", "NO",
            "-gatewayManagedModel", "", "-gatewayBaseURL", "https://api.openai.com/v1",
            "-gatewayModelID", "scratch-transcription", "-taggingModeRaw", "automatic",
            "-segmentationApproach", "local", "-localSegmenterPartner", "glm", "-localSegmenterModelID", ""
        ])
        let reason = element("ap.ocr.startBlockedReason")
        let missing = text("The built-in Qwen3.5 2B model is unavailable")
        XCTAssertTrue(reason.waitForExistence(timeout: 10))
        XCTAssertTrue(missing.waitForExistence(timeout: 10), reason.debugDescription)
        XCTAssertFalse(element("ap.ocr.start").isEnabled)
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(missing.exists)
        XCTAssertFalse(app.staticTexts["OCR Failures"].exists)
        XCTAssertEqual(try calls().count, 0)
        shot("processor-missing-local-segmenter")
    }

    func testMissingManagedReaderBlocksStartAndOffersDownload() throws {
        for mode in ["Light", "Dark"] {
            try prepare()
            try makePhoto("in/letter.jpg")
            // Represents a saved model choice whose files are missing. The VM is below the model's memory floor.
            launch("local-reader-setup", loadPhotos: false, extra: [
                "-APUITestManagedOCR",
                "-useGateway", "YES", "-useLocalAgent", "NO",
                "-gatewayManagedModel", "mlx-community/Qwen3.5-9B-4bit"
            ])
            closeSettings(chooseAppearance(mode))
            app.buttons["Add Files…"].click()
            app.selectPathInOpenPanel(root.appendingPathComponent("in/letter.jpg"), button: "Open")
            XCTAssertTrue(text("letter.jpg").waitForExistence(timeout: 5))
            let reason = element("ap.ocr.startBlockedReason")
            let download = app.buttons["ap.ocr.downloadReader"]
            XCTAssertTrue(download.waitForExistence(timeout: 10), reason.debugDescription)
            XCTAssertTrue(text("Download Qwen3.5 9B before starting").exists)
            XCTAssertFalse(element("ap.ocr.start").isEnabled)
            XCTAssertFalse(text("Whole-page estimate").exists, "the missing local reader should not show cloud pricing")
            app.typeKey("r", modifierFlags: .command)
            XCTAssertTrue(download.exists, "the Start shortcut must stay blocked too")

            let slug = "missing-reader-\(mode.lowercased())"
            XCTAssertTrue(download.isHittable)
            shot("\(slug)-blocked")
            download.click()
            let confirm = app.buttons["Download"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the inline download must ask before starting")
            shot("\(slug)-confirm")
            confirm.click()

            XCTAssertTrue(text("finish downloading").waitForExistence(timeout: 10))
            XCTAssertFalse(element("ap.ocr.start").isEnabled)
            XCTAssertFalse(text("Whole-page estimate").exists)
            XCTAssertFalse(download.exists, "there is only one download per model")
            shot("\(slug)-downloading")
            app.terminate()
        }
    }

    func testUnavailableSystemReaderBlocksStartInVM() throws {
        try prepare()
        launch("local-reader-setup", loadPhotos: false, extra: [
            "-APUITestSyntheticMultiPagePDF", "-useAppleVision", "YES",
            "-visionUseLLMJudgment", "NO", "-selectedModelId_Apple Vision", "apple-fm-27"
        ])
        let reason = element("ap.ocr.startBlockedReason")
        XCTAssertTrue(text("Check Apple Intelligence in System Settings").waitForExistence(timeout: 10),
                      reason.debugDescription)
        XCTAssertFalse(element("ap.ocr.start").isEnabled)
        let recheck = app.buttons["Check Again"].firstMatch
        XCTAssertTrue(recheck.isHittable)
        recheck.click()
        XCTAssertFalse(element("ap.ocr.start").isEnabled, "the system reader still needs Apple Intelligence in the guest")
        shot("processor-system-reader-unavailable")
    }

    func testVisionCollectionIDCanBeTurnedOffFromStart() throws {
        try prepare()
        try makePhoto("in/page.jpg")
        launch("vision-collection", extra: visionArguments, collectionID: nil)

        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let identify = element("ap.settings.identifyCollections")
        reveal(identify, in: settings.scrollViews.firstMatch)
        if String(describing: identify.value ?? "") != "1" { identify.click() }
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))

        let start = element("ap.ocr.start")
        let action = element("ap.ocr.turnOffCollectionID")
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        XCTAssertFalse(start.isEnabled)
        XCTAssertTrue(text("Turn off Collection ID to process").exists)
        XCTAssertTrue(action.isHittable)
        shot("processor-vision-collection-id-blocked")
        action.click()

        XCTAssertTrue(action.waitForNonExistence(timeout: 5))
        XCTAssertTrue(start.isEnabled)
        assertVisionEstimateBeforeStart()
        shot("processor-vision-collection-id-off")
    }

    /// W46.p23-box-folder-turned-photos: the four-turn box and folder check shows only with collection identification
    /// on, and is on by default (owner, 2026-12-18).
    func testSidewaysBoxFolderCheckIsOnByDefaultUnderCollectionID() throws {
        try prepare()
        try makePhoto("in/page.jpg")
        launch("vision-collection", extra: visionArguments, collectionID: nil)

        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let identify = element("ap.settings.identifyCollections")
        let allTurns = element("ap.settings.boxFolderAllTurns")
        reveal(identify, in: settings.scrollViews.firstMatch)
        if String(describing: identify.value ?? "") == "1" { identify.click() }
        XCTAssertTrue(allTurns.waitForNonExistence(timeout: 5), "no chrome while collection identification is off")
        identify.click()
        XCTAssertTrue(allTurns.waitForExistence(timeout: 5))
        reveal(allTurns, in: settings.scrollViews.firstMatch)
        XCTAssertEqual(String(describing: allTurns.value ?? ""), "1")
        shot("processor-settings-box-folder-all-turns")
    }

    func testVisionFolderTreeCanStartWithCollectionIDEnabled() throws {
        try assertVisionFolderTreeCanStart(applyingPreset: false)
    }

    func testFastAndFreeKeepsFolderTreeMapping() throws {
        try assertVisionFolderTreeCanStart(applyingPreset: true)
    }

    private func assertVisionFolderTreeCanStart(applyingPreset: Bool) throws {
        try prepare()
        try makePhoto("in/Box 1/Folder 1/page.jpg")
        launch("vision-collection", loadPhotos: false,
               extra: visionArguments + ["-APUITestDroppedPath", root.appendingPathComponent("in").path],
               collectionID: applyingPreset ? nil : true)

        let readFolders = app.buttons["Preserve Folder Tree"]
        XCTAssertTrue(readFolders.waitForExistence(timeout: 10))
        readFolders.click()
        XCTAssertTrue(element("ap.files.treeNote").waitForExistence(timeout: 10))
        if applyingPreset {
            let settings = app.showSettingsWindow()
            XCTAssertTrue(app.showSettingsPanel("Processing"))
            let scroll = settings.scrollViews.firstMatch
            let identify = element("ap.settings.identifyCollections")
            reveal(identify, in: scroll)
            if String(describing: identify.value ?? "") != "1" { identify.click() }
            XCTAssertTrue(app.showSettingsPanel("General"))
            let fast = settings.buttons["ap.settings.preset.fastFree"]
            reveal(fast, in: scroll)
            fast.click()
            XCTAssertTrue(text("Folder-tree intake still uses the folder names.").waitForExistence(timeout: 5))
            closeSettings(settings)
            XCTAssertTrue(element("ap.files.treeNote").exists)
        }
        XCTAssertFalse(element("ap.ocr.turnOffCollectionID").exists)
        assertVisionEstimateBeforeStart()
        start()
        XCTAssertTrue(element("ap.containerLevels.save").waitForExistence(timeout: 10),
                      "Start should advance to the folder-level mapping sheet before OCR.")
        shot(applyingPreset ? "processor-fast-free-folder-tree-start" : "processor-vision-folder-tree-start")
    }

    func testNestedFolderJourneySavesLabelsWritesPDFsAndOpensFlaggedPage() throws {
        for mode in ["Light", "Dark"] {
            try prepare()
            let input = root.appendingPathComponent("in/Letters")
            let output = root.appendingPathComponent("out")
            // Keep real PDF writing observable between XCUITest's accessibility polls.
            let names = ["review-letter"] + (1...23).map { "clear-\($0)" }
            for name in names {
                try makePhoto("in/Letters/Box 17/Folder 8/\(name).jpg", width: 1600, height: 2200)
            }
            // macOS Vision cannot recognize text in this guest. Substitute only its OCR response so the
            // intake, Settings, Advisor, filing, PDF generation and inspection use the shipping controls.
            launchScratchRoute(visionReplies: "flagged-ocr")
            let settings = chooseAppearance(mode)
            XCTAssertTrue(app.showSettingsPanel("Processing"))
            let identify = element("ap.settings.identifyCollections")
            reveal(identify, in: settings.scrollViews.firstMatch)
            if String(describing: identify.value ?? "") != "1" { identify.click() }
            XCTAssertEqual(String(describing: identify.value ?? ""), "1")
            closeSettings(settings)
            let slug = "nested-\(mode.lowercased())"
            XCTAssertTrue(text("Add images, PDFs or folders to process.").waitForExistence(timeout: 5))
            shot("\(slug)-empty")
            XCTAssertTrue(text("No tagging").exists, "Process Files must follow the preference in Settings")
            XCTAssertFalse(element("ap.ocr.taggingPicker").exists)
            XCTAssertFalse(element("ap.segmentation.picker").exists)

            app.typeKey("o", modifierFlags: [.command, .shift])
            app.selectPathInOpenPanel(output, button: "Select Output Folder")
            app.buttons["Add Files…"].click()
            app.selectPathInOpenPanel(input, button: "Open")
            let preserve = app.buttons["Preserve Folder Tree"]
            XCTAssertTrue(preserve.waitForExistence(timeout: 5))
            shot("\(slug)-intake")
            preserve.click()
            XCTAssertTrue(preserve.waitForNonExistence(timeout: 5))
            // A collection's first drop no longer opens the Advisor by itself (4681fcbad): it is in Processing ▸.
            let save = element("ap.advisor.save")
            XCTAssertFalse(element("ap.advisor.cancel").exists, "the folder drop does not pop the Advisor")
            app.menuBars.menuBarItems["Processing"].firstMatch.click()
            app.menuItems["Setup Wizard…"].firstMatch.click()
            app.openAdvancedAdvisor()
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            XCTAssertTrue(save.isEnabled)
            XCTAssertTrue(element("ap.advisor.apply").isEnabled)
            shot("\(slug)-advisor")
            save.click()
            XCTAssertTrue(save.waitForNonExistence(timeout: 5))
            XCTAssertTrue(FileManager.default.fileExists(atPath: output
                .appendingPathComponent(".archivesuite/collection-settings.json").path))

            // Set the format after the Advisor opens on the empty collection and saves its settings file.
            let outputSettings = app.showSettingsWindow()
            XCTAssertTrue(app.showSettingsPanel("Output"))
            let format = element("ap.settings.pdfFormat")
            reveal(format, in: outputSettings.scrollViews.firstMatch)
            format.click()
            app.menuItems["Image + separate text page"].click()
            closeSettings(outputSettings)
            XCTAssertTrue(element("ap.files.treeNote").exists)
            XCTAssertTrue(element("ap.ocr.timeEstimate").exists)
            XCTAssertFalse(element("ap.ocr.turnOffCollectionID").exists)
            shot("\(slug)-ready")
            start()
            let saveLabels = element("ap.containerLevels.save")
            XCTAssertTrue(saveLabels.waitForExistence(timeout: 10))
            XCTAssertTrue(text("Container: Box 17").exists)
            element("ap.containerLevels.level1").click()
            app.menuItems["Series"].firstMatch.click()
            XCTAssertTrue(text("Series: Letters").waitForExistence(timeout: 5))
            shot("\(slug)-folder-labels")

            let started = Date()
            print("transient-mark: \(started.timeIntervalSince1970) \(slug) confirms folder labels")
            saveLabels.click()
            let writing = text("Writing PDFs and searchable text…")
            XCTAssertTrue(writing.waitForExistence(timeout: 30), "The PDF stage should show live progress")
            print("transient-mark: \(Date().timeIntervalSince1970) \(slug) writing PDFs and searchable text visible")
            XCTAssertTrue(writing.isHittable, "PDF progress should appear above the scrolling file list")
            XCTAssertTrue(element("ap.ocr.activeProgress").exists)
            let progress = writing.label
            shot("\(slug)-writing")
            waitForDone(succeeded: names.count)
            print("transient-mark: \(Date().timeIntervalSince1970) \(slug) finished")
            print("[user-route] \(slug) completed in \(Date().timeIntervalSince(started)) s. Observed \(progress).")
            shot("\(slug)-complete")

            let map = output.appendingPathComponent(".archivesuite/container-levels.json")
            let labels = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: map)) as? [String: Any])
            XCTAssertEqual(labels["levels"] as? [String], ["series", "box", "folder"])
            let destination = output.appendingPathComponent("Letters/Box 17/Folder 8")
            let filed = try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
            XCTAssertEqual(Set(filed.filter { $0.pathExtension == "pdf" }.map(\.lastPathComponent)),
                           Set(names.map { "\($0).pdf" }))
            for name in names {
                let pdf = try XCTUnwrap(PDFDocument(url: destination.appendingPathComponent("\(name).pdf")))
                XCTAssertEqual(pdf.pageCount, 2)
                let page = try XCTUnwrap(pdf.page(at: 1)?.string)
                XCTAssertTrue(page.split(whereSeparator: \.isNewline).contains { $0 == "Reading for \(name)" })
            }

            let inspect = app.buttons["Inspect review-letter.jpg"].firstMatch
            reveal(inspect, in: app.scrollViews.containing(.button, identifier: "ap.ocr.inspectFlaggedPage").firstMatch)
            inspect.click()
            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.staticTexts["Reading for review-letter"].waitForExistence(timeout: 10))
            XCTAssertTrue(sheet.images["Source scan"].firstMatch.exists)
            shot("\(slug)-inspection")
            sheet.buttons["Done"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
            app.terminate()
        }
    }

    func testFlatVisionFailureCanBeCancelledAfterRealFileIntake() throws {
        for mode in ["Light", "Dark"] {
            try prepare()
            // The fixture contains a coloured edge and no text. This run calls Apple's actual OCR.
            try makePhoto("in/blank.jpg")
            launchScratchRoute()
            let settings = chooseAppearanceAndVision(mode)
            let identify = element("ap.settings.identifyCollections")
            reveal(identify, in: settings.scrollViews.firstMatch)
            if String(describing: identify.value ?? "") == "1" { identify.click() }
            closeSettings(settings)

            app.typeKey("o", modifierFlags: [.command, .shift])
            app.selectPathInOpenPanel(root.appendingPathComponent("out"), button: "Select Output Folder")
            app.buttons["Add Files…"].click()
            app.selectPathInOpenPanel(root.appendingPathComponent("in/blank.jpg"), button: "Open")
            XCTAssertTrue(text("blank.jpg").waitForExistence(timeout: 5))
            XCTAssertFalse(element("ap.files.treeNote").exists)
            let slug = "flat-\(mode.lowercased())"
            shot("\(slug)-ready")
            start()

            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.staticTexts["OCR Failures"].waitForExistence(timeout: 20))
            let reason = sheet.descendants(matching: .any)["ap.ocr.retryFailureReason"].firstMatch
            XCTAssertTrue(reason.waitForExistence(timeout: 5))
            XCTAssertTrue(sheet.frame.contains(reason.frame), "the reason must fit within the dialog")
            let displayedReason = [reason.label, reason.value as? String ?? ""].max(by: { $0.count < $1.count }) ?? ""
            XCTAssertFalse(displayedReason.isEmpty)
            shot("\(slug)-ocr-failures")
            sheet.buttons["Cancel"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
            XCTAssertTrue(text("Cancelled.").waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Resume Run"].exists)
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("state/pending_run.json").path))
            let output = try XCTUnwrap(FileManager.default.enumerator(
                at: root.appendingPathComponent("out"), includingPropertiesForKeys: nil))
            XCTAssertFalse(output.contains { ($0 as? URL)?.pathExtension == "pdf" })
            let rowReason = element("ap.files.failureReason")
            XCTAssertTrue(rowReason.waitForExistence(timeout: 5))
            let rowText = [rowReason.label, rowReason.value as? String ?? ""].max(by: { $0.count < $1.count }) ?? ""
            let fullReason = rowText.replacingOccurrences(of: #" \(vision_[a-z_]+\)$"#, with: "", options: .regularExpression)
            XCTAssertEqual(displayedReason, fullReason, "the dialog should show the full error")
            let pixels = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()))
            let contrast = try XCTUnwrap(pixels.contrast(under: rowReason.frame))
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "the cancelled run's OCR error must be readable in \(mode)")
            print("[user-route] \(slug): OCR failure reason contrast \(contrast):1")
            shot("\(slug)-cancelled")
            app.terminate()
        }
    }

    private func launchScratchRoute(visionReplies: String? = nil) {
        let output = root.appendingPathComponent("out").path
        app.launchArguments = UITestLaunch.deterministicWindowState + [
            "-APUITestMode", "-APUITestOutputDirectory", output,
            "-preOCRedInput", "NO", "-mergeDocuments", "NO", "-reviewRotation", "NO", "-outputImageFile", "NO",
            "-datingEnabled", "NO",
        ]
        if visionReplies != nil {
            app.launchArguments += [
                "-APUITestCollectionInterview", "-useAppleVision", "YES",
                "-visionUseLLMJudgment", "NO", "-taggingModeRaw", "none",
            ]
        }
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": root.appendingPathComponent("state").path,
        ]
        if let visionReplies { app.launchEnvironment["AP_MESSAGE_JOURNEY"] = visionReplies }
        app.launch()
        XCTAssertTrue(element("ap.mode.picker").waitForExistence(timeout: 15))
    }

    private func chooseAppearance(_ mode: String) -> XCUIElement {
        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("General"))
        let appearance = element("ap.settings.appearance")
        reveal(appearance, in: settings.scrollViews.firstMatch)
        appearance.click()
        app.menuItems[mode].click()
        return settings
    }

    private func chooseAppearanceAndVision(_ mode: String) -> XCUIElement {
        let settings = chooseAppearance(mode)
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let scroll = settings.scrollViews.firstMatch
        let tagging = element("ap.settings.taggingMode")
        reveal(tagging, in: scroll)
        tagging.click()
        app.menuItems["Automatic (LLM)"].click()
        app.chooseReader("Apple Vision (on this Mac)")
        let judgement = element("ap.settings.visionUseLLMJudgment")
        reveal(judgement, in: scroll)
        if String(describing: judgement.value ?? "") == "1" { judgement.click() }
        let useNoTagging = element("ap.settings.visionUseNoTagging")
        reveal(useNoTagging, in: scroll)
        let explanation = element("ap.ocr.reOCRExplanation")
        XCTAssertTrue(explanation.exists)
        XCTAssertTrue([explanation.label, explanation.value as? String ?? ""].contains("Automatic subject tags need a text model."),
                      "Process Files should show the conflict from Settings")
        useNoTagging.click()
        XCTAssertTrue(useNoTagging.waitForNonExistence(timeout: 5))
        let mainMode = element("ap.ocr.taggingMode")
        XCTAssertTrue(mainMode.exists)
        XCTAssertTrue([mainMode.label, mainMode.value as? String].contains("No tagging"))
        return settings
    }

    private func closeSettings(_ settings: XCUIElement) {
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
    }

    private var visionArguments: [String] {
        ["-useAppleVision", "YES", "-visionUseLLMJudgment", "NO",
         "-selectedModelId_Apple Vision", "macos-vision"]
    }

    func testCompletedRunLetsYouInspectEveryFlaggedPage() throws {
        try prepare()
        try makePhoto("in/clear.jpg")
        for index in 1...4 { try makePhoto("in/review-\(index).jpg") }
        launch("flagged-ocr", extra: visionArguments)
        start()
        waitForDone(succeeded: 5)

        let warning = element("ap.ocr.flaggedPages")
        XCTAssertTrue(warning.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(warning.label.contains("4 pages may have read poorly"), warning.debugDescription)
        reveal(warning, in: app.scrollViews.firstMatch)
        warning.click()
        for index in 1...4 {
            XCTAssertTrue(app.buttons["Inspect review-\(index).jpg"].exists, app.debugDescription)
        }
        XCTAssertFalse(app.buttons["Inspect clear.jpg"].exists)
        XCTAssertFalse(text("was measured on").exists)
        let last = app.buttons["Inspect review-4.jpg"].firstMatch
        reveal(last, in: app.scrollViews.firstMatch)
        shot("processor-flagged-ocr-summary")
        last.click()

        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.staticTexts["Reading for review-4"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(sheet.staticTexts["review-4.jpg"].exists)
        XCTAssertTrue(sheet.images["Source scan"].firstMatch.waitForExistence(timeout: 10), sheet.debugDescription)
        shot("processor-flagged-ocr-inspection")
        sheet.buttons["Done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    /// W50.rc-proc-vertical-cjk-warning: a run with two vertical pages Apple Vision could not read — one it read
    /// nothing of, one it kept two characters of — says so once in the run summary, naming the readers measured on
    /// vertical print, and on the row of the page whose few characters were kept. A plain page adds nothing.
    func testCompletedRunSaysWhichFilesLookLikeVerticalScript() throws {
        try prepare()
        try makePhoto("in/clear.jpg")
        try makePhoto("in/vertical-none.jpg")
        try makePhoto("in/vertical-few.jpg")
        launch("vertical-ocr", extra: visionArguments)
        start()
        // A page read to nothing is a failed file: the OCR Failures sheet names it with the vertical reason first.
        XCTAssertTrue(text("This page looks like vertical Japanese or Chinese").waitForExistence(timeout: 35),
                      app.debugDescription)
        continueAfterFailures()
        waitForDone(succeeded: 2, failed: 1)

        let warning = element("ap.ocr.verticalScript")
        XCTAssertTrue(warning.waitForExistence(timeout: 10), app.debugDescription)
        let label = [warning.label, warning.value as? String ?? ""].joined(separator: " ")
        XCTAssertTrue(label.contains("2 files look like vertical Japanese or Chinese, which Apple Vision cannot read"), label)
        XCTAssertTrue(label.contains("Claude Sonnet 5.5") && label.contains("Qwen3-VL 8B"), label)
        XCTAssertTrue(label.contains("Settings › Processing › Reader"), label)
        reveal(warning, in: app.scrollViews.firstMatch)
        XCTAssertTrue(text("Looks like vertical Japanese or Chinese").exists, app.debugDescription)
        let hint = element("ap.files.remediationHint")
        XCTAssertTrue(hint.exists, app.debugDescription)
        XCTAssertTrue([hint.label, hint.value as? String ?? ""].contains { $0.contains("Why failed: On vertical Meiji print") },
                      hint.debugDescription)
        XCTAssertFalse(text("Why flagged: the reader returned no text").exists, "the vertical reason replaces the generic hint")
        shot("processor-vertical-script-summary")
    }

    func testCompletedPDFRunNamesAndShowsTheFlaggedSourcePage() throws {
        try prepare()
        try makePhoto("tall.jpg", width: 260, height: 450)
        try makePhoto("wide.jpg", width: 450, height: 260)
        let pdf = PDFDocument()
        for (index, name) in ["tall.jpg", "wide.jpg"].enumerated() {
            let image = try XCTUnwrap(NSImage(contentsOf: root.appendingPathComponent(name)))
            pdf.insert(try XCTUnwrap(PDFPage(image: image)), at: index)
        }
        let source = root.appendingPathComponent("in/letter.pdf")
        XCTAssertTrue(pdf.write(to: source))
        launch("flagged-pdf-ocr", loadPhotos: false, extra: visionArguments + ["-APUITestDroppedPath", source.path])
        start()
        waitForDone(succeeded: 1)

        let inspect = app.buttons["Inspect letter.pdf, page 2"].firstMatch
        XCTAssertTrue(inspect.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Inspect letter.pdf, page 1"].exists)
        reveal(inspect, in: app.scrollViews.firstMatch)
        inspect.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.staticTexts["letter.pdf, page 2"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(sheet.staticTexts["OCR Text for the Whole PDF"].exists)
        XCTAssertTrue(text("Reading for the wide page").exists)
        let preview = sheet.images["Source scan"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10), sheet.debugDescription)
        XCTAssertGreaterThan(preview.frame.width, preview.frame.height)
        shot("processor-flagged-ocr-pdf-page")
        element("ap.ocr.improveInspectedPage").click()
        let dialog = element("ap.reocr.dialog")
        XCTAssertTrue(dialog.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(dialog.staticTexts["1 page"].waitForExistence(timeout: 10), dialog.debugDescription)
        shot("processor-improve-from-inspect")
        dialog.buttons["Close"].click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 10))

        // S-329: Improve OCR lives inside Inspect and the Processing menu, not as a third button beside Inspect.
        XCTAssertFalse(element("ap.ocr.improveFlaggedPage").exists,
                       "S-329: duplicate Improve OCR button must not appear beside Inspect")
    }

    private func assertVisionEstimateBeforeStart() {
        XCTAssertTrue(element("ap.ocr.appleVisionCost").exists)
        XCTAssertTrue(element("ap.ocr.timeEstimate").exists)
        XCTAssertTrue(text("Under 5 sec").exists)
        XCTAssertFalse(element("ap.ocr.segmentationCost").exists)
        XCTAssertFalse(element("ap.ocr.newspaperAllowance").exists)
        XCTAssertFalse(text("Newspaper layout allowance").exists)
    }

    func testCanRetryEmptyLocalReadingWithAnotherBackend() throws {
        try prepare()
        try makePhoto("in/01-empty.jpg")
        try makePhoto("in/02-readable.jpg", width: 420)
        let lightOn = "prithivMLmods/LightOnOCR-3-4B-MLX/8bit"
        launch("retry-reader", extra: [
            "-useGateway", "YES", "-gatewayBaseURL", "http://127.0.0.1:8080/v1",
            "-gatewayManagedModel", "", "-gatewayModelID", lightOn,
            "-gatewayDisplayName", "LightOnOCR-3 4B", "-gatewayLocalModel", "YES",
            "-APUITestStandInKey", "OpenAI"
        ])
        start()
        // S-326: a user's own local server (managedModel == "") has no automatic fallback pass, so mid-run
        // failures show the plain reason rather than promising another reader.
        let reason = text("The reader found no text on this page")
        XCTAssertTrue(reason.waitForExistence(timeout: 10))
        XCTAssertFalse(element("ap.files.setAside").exists,
                       "S-326: set-aside note must not appear on a route with no automatic fallback pass")
        XCTAssertFalse(app.staticTexts["OCR Failures"].exists)
        XCTAssertFalse(text("check your key").exists)
        shot("processor-empty-local-reading")

        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.staticTexts["OCR Failures"].waitForExistence(timeout: 15))
        XCTAssertTrue(text("The reader found no text on this page").exists)
        let picker = element("ap.ocr.retryBackend")
        XCTAssertTrue(picker.exists && picker.isEnabled)
        picker.click()
        let alternate = picker.menuItems["OpenAI · GPT-5.4 mini"]
        XCTAssertTrue(alternate.waitForExistence(timeout: 5), app.debugDescription)
        alternate.click()
        XCTAssertTrue(text("API charges may apply").exists)
        shot("processor-retry-reader")
        sheet.buttons["Retry 1 File"].click()
        waitForDone(succeeded: 2)
        let records = try calls()
        XCTAssertEqual(records.filter { ($0["model"] as? String) == lightOn }.count, 2)
        XCTAssertEqual(records.filter { ($0["url"] as? String)?.contains("api.openai.com") == true }.count, 1)
        let pdf = try XCTUnwrap(PDFDocument(url: root.appendingPathComponent("out/01-empty.pdf")))
        XCTAssertTrue(pdf.string?.contains("A synthetic archival page.") == true)
    }

    func testCancelOCRFailuresStopsRunAndOffersResume() throws {
        try prepare()
        try makePhoto("in/one.jpg")
        let cli = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fake_messages_codex", withExtension: "sh"))
        launch("codex", extra: ["-APUITestLocalAgent", "-localAgentTool", "codex", "-localAgentBinaryPath", cli.path])
        start()

        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.staticTexts["OCR Failures"].waitForExistence(timeout: 15))
        let cancel = sheet.buttons["Cancel"]
        XCTAssertTrue(cancel.exists)
        shot("processor-ocr-failures-cancel")
        cancel.click()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(text("Cancelled.").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Resume Run"].exists, "cancelling keeps the interrupted run")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("state/pending_run.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("out/one.pdf").path))
        shot("processor-ocr-failures-cancelled")
    }

    func testComparativeRotationReportsFailedVotesAndPagesLeftUnturned() throws {
        for (rotationMode, voteCount) in [("llmSingle", 1), ("llmMajority", 3)] {
            var markerBounds: [CGRect] = []
            for failedVote in [false, true] {
                let mode = failedVote ? "rotation-fail" : "rotation-ok"
                let name = "s029-\(rotationMode)-\(mode)"
                try prepare()
                // A text-free portrait page, scanned clockwise. The blue bar marks its top edge.
                try makePhoto("in/sideways.jpg", width: 640, height: 320)
                launch(mode, extra: ["-useGateway", "YES", "-gatewayBaseURL", "https://api.openai.com/v1",
                                     "-gatewayModelID", "scratch-transcription", "-rotationModeRaw", rotationMode])
                start()
                waitForDone(succeeded: 1)
                let rotations = try calls().filter { ($0["images"] as? Int) == 4 }
                XCTAssertEqual(rotations.count, voteCount)
                let expected = failedVote ? 500 : 200
                XCTAssertTrue(rotations.allSatisfy { ($0["status"] as? Int) == expected })
                let pdf = try XCTUnwrap(PDFDocument(url: root.appendingPathComponent("out/sideways.pdf")))
                let page = try XCTUnwrap(pdf.page(at: 0))
                let bounds = try boundsOfBlueMarker(in: page, name: "\(name)-pdf")
                markerBounds.append(bounds)
                let log = try runLog()
                if failedVote {
                    XCTAssertTrue(text("Comparative rotation check failed on 1 page").exists, app.debugDescription)
                    XCTAssertTrue(text("1 page left unturned, rotation unsure.").exists, app.debugDescription)
                    XCTAssertTrue(log.contains("• sideways.jpg: Comparative rotation check failed."), log)
                    XCTAssertTrue(log.contains("Apple Vision checked rotation instead. Left unturned, rotation unsure."), log)
                } else {
                    XCTAssertFalse(text("rotation unsure").exists, app.debugDescription)
                    XCTAssertFalse(text("rotation check failed").exists, app.debugDescription)
                    XCTAssertFalse(log.contains("Rotation warnings:"), log)
                    XCTAssertTrue(text("Rotated 270°").exists, app.debugDescription)
                }
                shot(name)
                print("[s029] \(name) \(rotations.count) vote request(s) at HTTP \(expected), rendered blue marker \(bounds.size)")
                app.terminate()
            }
            XCTAssertGreaterThan(markerBounds[0].width, markerBounds[0].height, "a usable comparative reply turns the page")
            XCTAssertLessThan(markerBounds[1].width, markerBounds[1].height, "with no vote or Vision answer, the page stays sideways")
        }
    }

    func testRunLogKeepsBothSameNamedFailuresByPath() throws {
        try prepare()
        try makePhoto("in/a/same.jpg")
        try makePhoto("in/b/same.jpg", width: 420, height: 280)
        launch("duplicates", loadPhotos: false, extra: ["-useGateway", "YES",
                                                          "-gatewayBaseURL", "https://api.openai.com/v1",
                                                          "-gatewayModelID", "scratch-transcription"])
        let readInside = app.buttons["Preserve Folder Tree"]
        XCTAssertTrue(readInside.waitForExistence(timeout: 10), app.debugDescription)
        readInside.click()
        start()
        let skipLevels = element("ap.containerLevels.skip")
        XCTAssertTrue(skipLevels.waitForExistence(timeout: 10))
        XCTAssertEqual(skipLevels.label, "Skip Labels and Start")
        skipLevels.click()
        continueAfterFailures()
        waitForDone(succeeded: 0, failed: 2)
        let reads = try calls().filter { ($0["images"] as? Int) == 1 }
        XCTAssertEqual(reads.count, 2)
        XCTAssertTrue(reads.allSatisfy { ($0["status"] as? Int) == 400 })
        let log = try runLog()
        XCTAssertTrue(log.contains("Total files: 2"), log)
        XCTAssertTrue(log.contains("Failed: 2"), log)
        let refusals = log.split(whereSeparator: \.isNewline)
            .filter { $0.contains("[400]: Scratch refusal") }
        XCTAssertEqual(refusals.count, 2, log)
        for (folder, orientation) in [("a", "portrait"), ("b", "landscape")] {
            let input = root.appendingPathComponent("in/\(folder)/same.jpg").standardizedFileURL.path
            XCTAssertTrue(refusals.contains("  • \(input) [400]: Scratch refusal for the \(orientation) page"), log)
        }
        let files = FileManager.default.enumerator(atPath: root.appendingPathComponent("out").path)?.allObjects as? [String] ?? []
        XCTAssertEqual(files.filter { $0.hasSuffix("/same.pdf") }.sorted(), ["in/a/same.pdf", "in/b/same.pdf"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: treeLevelMap.path))
        shot("s030-two-failures-reported-by-path")
        print("[s030] \(reads.count) refusals; outputs \(files).\n\(log)")
    }

    func testTreeQuestionCanReadOnlyTheSelectedFoldersOwnFiles() throws {
        try launchTreeLevelsJourney()
        shot("files-tree-question")
        app.buttons["Only Top-Level Files"].click()

        XCTAssertTrue(text("cover.jpg").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(text("letter.jpg").exists)
        XCTAssertFalse(element("ap.files.treeNote").exists)
        start()
        waitForDone(succeeded: 1)

        XCTAssertEqual(try calls().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("out/cover.pdf").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: treeLevelMap.path))
    }

    func testTreeLevelsCanBeEditedAndSavedBeforeFiling() throws {
        try launchTreeLevelsJourney(includeCover: false)
        app.buttons["Preserve Folder Tree"].click()
        XCTAssertTrue(element("ap.files.treeNote").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(text("letter.jpg").exists, app.debugDescription)

        start()
        let title = text("Label folder levels for Archive Reader")
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(text("This uses folder names even with Collection ID off.").exists, app.debugDescription)
        XCTAssertEqual(element("ap.containerLevels.save").label, "Save Labels and Start")
        element("ap.containerLevels.cancel").click()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("ap.ocr.start").isEnabled, app.debugDescription)
        XCTAssertTrue(try calls().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: treeLevelMap.path))

        start()
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let preview = text("Container: Box 17")
        XCTAssertTrue(preview.exists, app.debugDescription)
        XCTAssertTrue(text("Folder 8").exists, app.debugDescription)
        element("ap.containerLevels.level1").click()
        app.menuItems["Series"].firstMatch.click()
        XCTAssertTrue(text("Series: in").waitForExistence(timeout: 5), app.debugDescription)
        shot("files-tree-levels")

        element("ap.containerLevels.save").click()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        waitForDone(succeeded: 1)

        let map = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: treeLevelMap)) as? [String: Any])
        XCTAssertEqual(map["levels"] as? [String], ["series", "box", "folder"])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("out/in/Box 17/Folder 8/letter.pdf").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("in/.archivesuite/container-levels.json").path
        ))
    }

    private var treeLevelMap: URL {
        root.appendingPathComponent("out/.archivesuite/container-levels.json")
    }

    private func launchTreeLevelsJourney(includeCover: Bool = true) throws {
        try prepare()
        if includeCover { try makePhoto("in/cover.jpg") }
        try makePhoto("in/Box 17/Folder 8/letter.jpg")
        launch("tree-levels", loadPhotos: false, extra: ["-useGateway", "YES",
                                                         "-gatewayBaseURL", "https://api.openai.com/v1",
                                                         "-gatewayModelID", "scratch-transcription"])
        XCTAssertTrue(text("Preserve the folder tree?").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Preserve Folder Tree"].exists)
        XCTAssertTrue(app.buttons["Only Top-Level Files"].exists)
        XCTAssertTrue(app.buttons["Cancel"].exists)
    }

    func testTreeSummaryReportsSkippedBranchesAndDotFolderFiling() throws {
        try prepare()
        let boundary = ".in/" + (1...12).map { "Level \($0)" }.joined(separator: "/")
        try makePhoto("\(boundary)/edge.jpg")
        try makePhoto("\(boundary)/Folder 10/ignored.jpg")
        try makePhoto("\(boundary)/Folder 2/Below/ignored.jpg")
        launch("tree-depth", loadPhotos: false, extra: ["-useGateway", "YES",
                                                         "-gatewayBaseURL", "https://api.openai.com/v1",
                                                         "-gatewayModelID", "scratch-transcription"])

        let readInside = app.buttons["Preserve Folder Tree"]
        XCTAssertTrue(readInside.waitForExistence(timeout: 10), app.debugDescription)
        readInside.click()
        let warning = text("Skipped 2 folder branches more than 12 levels deep.")
        XCTAssertTrue(warning.waitForExistence(timeout: 10), app.debugDescription)
        start()
        waitForDone(succeeded: 1)

        XCTAssertTrue(warning.exists)
        XCTAssertTrue(text("\(boundary)/Folder 2").exists, app.debugDescription)
        XCTAssertTrue(text("Its folder structure is skipped when filing PDFs.").exists, app.debugDescription)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("out/edge.pdf").path))
        XCTAssertEqual(try calls().count, 1)
        shot("tree-depth-summary")

        let live = [app.radioButtons["Live Capture"], app.buttons["Live Capture"]].first { $0.exists }
        try XCTUnwrap(live).click()
        XCTAssertTrue(app.buttons["live.start"].waitForExistence(timeout: 5))
        let processFiles = [app.radioButtons["Process Files"], app.buttons["Process Files"]].first { $0.exists }
        try XCTUnwrap(processFiles).click()
        waitForDone(succeeded: 1)
        XCTAssertTrue(warning.exists, app.debugDescription)
        XCTAssertTrue(text("Its folder structure is skipped when filing PDFs.").exists, app.debugDescription)

        app.buttons["Clear"].click()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
    }

    private func prepare() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("archive-messages-\(UUID().uuidString)")
        for child in ["in", "out", "calls", "backup", "state"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(child), withIntermediateDirectories: true)
        }
    }

    private func makePhoto(_ relativePath: String, width: Int = 320, height: Int = 480) throws {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                                    bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * bitmap.bytesPerRow + x * 3
                let border = x > width * 4 / 5 && y > height / 6 && y < height * 5 / 6
                pixels[index] = border ? 55 : 244
                pixels[index + 1] = border ? 85 : 244
                pixels[index + 2] = border ? 160 : 244
            }
        }
        let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]))
        try jpeg.write(to: url)
    }

    private func boundsOfBlueMarker(in page: PDFPage, name: String) throws -> CGRect {
        let image = page.thumbnail(of: CGSize(width: 306, height: 396), for: .mediaBox)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        saveShot(png, name)
        var bounds = CGRect.null
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.blueComponent > color.redComponent + 0.20,
                      color.blueComponent > color.greenComponent + 0.15 else { continue }
                bounds = bounds.union(CGRect(x: x, y: y, width: 2, height: 2))
            }
        }
        XCTAssertFalse(bounds.isNull, "the rendered PDF contains the fixture's blue border")
        return bounds
    }

    private func launch(_ mode: String, loadPhotos: Bool = true, extra: [String] = [], collectionID: Bool? = false) {
        let output = root.appendingPathComponent("out").path
        let collectionArguments = collectionID.map { ["-enableCollectionSegmentation", $0 ? "YES" : "NO"] } ?? []
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestStandInGateway", "-APUITestOutputDirectory", output, "-outputDirectory", output,
            "-offerExperimentalRoutes", "YES", "-selectedProvider", "OpenAI", "-batchMode", "NO", "-taggingModeRaw", "none",
            "-reviewRotation", "NO", "-reviewDocumentSegmentation", "NO",
            "-outputImageFile", "NO", "-mergeDocuments", "NO", "-sendPreviousImage", "NO", "-skipAlreadyProcessed", "NO",
            "-preOCRedInput", "NO", "-useAppleVision", "NO", "-writeLogFile", "YES", "-ocrPageKindRouting", "NO"
        ] +
            collectionArguments +
            (mode.hasPrefix("rotation") ? [] : ["-rotationModeRaw", "off"]) +
            (loadPhotos ? ["-APUITestInputImages", root.appendingPathComponent("in").path] : []) + extra)
        app.launchEnvironment = ["ARCHIVEPROC_HEADLESS": "1", "AP_MESSAGE_JOURNEY": mode,
                                 "ARCHIVEPROC_TEST_BACKUP_ROOT": root.appendingPathComponent("backup").path,
                                 "AP_MESSAGE_CLI_DIR": root.path]
        app.launch()
        XCTAssertTrue(element("ap.mode.picker").waitForExistence(timeout: 15))
    }

    private func start() {
        let button = element("ap.ocr.start")
        XCTAssertTrue(button.waitForExistence(timeout: 10) && button.isEnabled, app.debugDescription)
        XCTAssertTrue(button.isHittable)
        button.click()
    }

    private func continueAfterFailures() {
        let button = app.buttons["Continue Without Retrying"].firstMatch
        if button.waitForExistence(timeout: 15) { button.click() }
    }

    private func waitForDone(succeeded: Int, failed: Int = 0) {
        let done = "Done. \(succeeded) succeeded, \(failed) failed."
        XCTAssertTrue(text(done).waitForExistence(timeout: 35), app.debugDescription)
    }

    private func runLog() throws -> String {
        let output = root.appendingPathComponent("out")
        let files = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
        let log = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("ArchiveProcessor_Log_") })
        return try String(contentsOf: log, encoding: .utf8)
    }

    private func calls() throws -> [[String: Any]] {
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("calls"),
                                                               includingPropertiesForKeys: nil)
        return try files.map { try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? [String: Any]) }
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func text(_ fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@",
                                             fragment, fragment)).firstMatch
    }

    private func reveal(_ control: XCUIElement, in scroll: XCUIElement) {
        XCTAssertTrue(control.waitForExistence(timeout: 10))
        if scroll.exists {
            for _ in 0..<14 {
                let mid = control.frame.midY
                let viewport = scroll.frame.insetBy(dx: 0, dy: 6)
                if (viewport.minY...viewport.maxY).contains(mid), control.isHittable { return }
                scroll.scroll(byDeltaX: 0, deltaY: mid < viewport.minY ? 180 : -180)
            }
        }
        XCTAssertTrue(control.isHittable, control.debugDescription)
    }

    private func shot(_ name: String) {
        saveShot(app.screenshot().pngRepresentation, name)
    }

    private func saveShot(_ png: Data, _ name: String) {
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let path = root.appendingPathComponent("\(name).png")
        do {
            try png.write(to: path, options: .atomic)
            print("[shot] \(name): wrote \(path.path)")
        } catch {
            XCTFail("Could not save \(name): \(error)")
        }
    }
}
