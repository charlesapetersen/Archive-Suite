#if DEBUG
import XCTest

/// W52.proc-pdf-ui: verifies the top-level Archival Photos | Scanned PDFs mode switch, first-use setup wizard launch,
/// zero archival-photo chrome in Scanned PDFs, adding a PDF, toggling output/options controls, and keeping the file
/// list alive when switching modes.
@MainActor
final class ScannedPDFViewUITests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("w52-scanned-pdf-ui-\(UUID().uuidString)", isDirectory: true)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func launch(reset: Bool, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments(
            ["-APUITestMode", "-APUITestScannedPDFSample"] + (reset ? [] : ["-APUITestKeepScannedPDF"]) + extra)
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": root.appendingPathComponent("state").path,
        ]
        app.launch()
        app.activate()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func label(_ e: XCUIElement) -> String {
        [e.label, e.value as? String ?? ""].joined(separator: " ")
    }

    private func takeShot(_ app: XCUIApplication, name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let file = root.appendingPathComponent(name + ".png")
        if (try? screenshot.pngRepresentation.write(to: file, options: .atomic)) != nil {
            print("[shot] \(name): wrote \(file.path)")
        }
    }

    private func scrollToReveal(_ target: XCUIElement, in scroll: XCUIElement) {
        guard scroll.exists else { return }
        for _ in 0..<12 {
            let viewport = scroll.frame
            let frame = target.frame
            if viewport.contains(frame) && target.isHittable { return }
            scroll.scroll(byDeltaX: 0, deltaY: frame.maxY > viewport.maxY ? -160 : 160)
        }
    }

    func testModeSwitchWizardAddPDFAndOptions() throws {
        let app = launch(reset: true)
        defer { app.terminate() }

        // 1. Default mode is Archival Photos with nested Process Files | Live Capture picker.
        let workspacePicker = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspacePicker.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(element(app, "ap.mode.picker").waitForExistence(timeout: 10),
                      "Process Files | Live Capture stays visible in Archival Photos")
        takeShot(app, name: "w52-ui-1-archival-photos")

        // 2. Switch to Scanned PDFs: first use opens the 3-step setup wizard automatically.
        workspacePicker.radioButtons["Scanned PDFs"].firstMatch.click()
        let wizard = element(app, "ap.scannedPDF.wizard")
        XCTAssertTrue(wizard.waitForExistence(timeout: 15), app.debugDescription)
        element(app, "ap.scannedPDF.wizard.next").click()
        element(app, "ap.scannedPDF.wizard.next").click()
        element(app, "ap.scannedPDF.wizard.done").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 10), "wizard closes on Done")

        // 3. Zero archival-photo chrome in Scanned PDFs mode.
        XCTAssertTrue(element(app, "ap.scannedPDF.view").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(element(app, "ap.mode.picker").exists,
                       "Process Files | Live Capture picker must not appear in Scanned PDFs mode")
        XCTAssertTrue(element(app, "ap.scannedPDF.dropZone").exists, "calm drop zone shown when empty")
        takeShot(app, name: "w52-ui-2-scanned-pdf-empty")

        // 4. Add a PDF via Choose Files… (intercepted by -APUITestScannedPDFSample in DEBUG).
        let chooseFiles = element(app, "ap.scannedPDF.chooseFiles")
        XCTAssertTrue(chooseFiles.waitForExistence(timeout: 5), app.debugDescription)
        chooseFiles.click()
        let fileCount = element(app, "ap.scannedPDF.fileCount")
        XCTAssertTrue(fileCount.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(label(fileCount).contains("1 PDF"), label(fileCount))
        XCTAssertTrue(element(app, "ap.scannedPDF.row").exists)
        XCTAssertTrue(element(app, "ap.scannedPDF.start").isEnabled)
        takeShot(app, name: "w52-ui-3-scanned-pdf-queued")

        // 5. Toggle output mode (Searchable PDF <-> Extract text) and Options popover.
        XCTAssertFalse(element(app, "ap.scannedPDF.textFormat").exists,
                       "text format picker stays hidden for Searchable PDF")
        let outputPicker = element(app, "ap.scannedPDF.outputMode")
        outputPicker.radioButtons["Extract text"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.scannedPDF.textFormat").waitForExistence(timeout: 5),
                      "text format picker appears for Extract text")
        // S-342: Extract text writes no PDF, so Options shows none of the PDF-only options or presets.
        element(app, "ap.scannedPDF.optionsButton").click()
        let textPopover = element(app, "ap.scannedPDF.optionsPopover")
        XCTAssertTrue(textPopover.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element(app, "ap.scannedPDF.options.warnDigitalText").exists, app.debugDescription)
        for id in ["useJBIG2", "photoDetail", "rebuildMode", "imageDetail", "rebuildImages", "joinHyphenated",
                   "preset.bookScan", "preset.photographs", "presetNote"] {
            XCTAssertFalse(element(app, "ap.scannedPDF.options.\(id)").exists, "\(id) is shown for Extract text")
        }
        takeShot(app, name: "w49-s342-options-extract-text")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(textPopover.waitForNonExistence(timeout: 5))
        outputPicker.radioButtons["Searchable PDF"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.scannedPDF.textFormat").waitForNonExistence(timeout: 5))

        element(app, "ap.scannedPDF.optionsButton").click()
        let popover = element(app, "ap.scannedPDF.optionsPopover")
        XCTAssertTrue(popover.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element(app, "ap.scannedPDF.options.useJBIG2").exists, "a searchable PDF shows its options")
        XCTAssertFalse(element(app, "ap.scannedPDF.options.imageDetail").exists, "no Photographed pages choice (S-342)")
        element(app, "ap.scannedPDF.options.preset.photographs").click()
        let presetNote = element(app, "ap.scannedPDF.options.presetNote")
        XCTAssertTrue(presetNote.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(label(presetNote).contains("Photos applied"), label(presetNote))

        let moreOptions = element(app, "ap.scannedPDF.options.moreOptions")
        let scroll = popover.scrollViews.firstMatch
        scrollToReveal(moreOptions, in: scroll)
        moreOptions.click()
        let splitToggle = element(app, "ap.scannedPDF.options.splitFacingSpreads")
        XCTAssertTrue(splitToggle.waitForExistence(timeout: 5), app.debugDescription)
        scrollToReveal(splitToggle, in: scroll)
        splitToggle.click()
        let spreadOrder = element(app, "ap.scannedPDF.options.facingSpreadOrder")
        XCTAssertTrue(spreadOrder.waitForExistence(timeout: 5),
                      "page order picker appears when Split facing-page spreads is enabled")
        takeShot(app, name: "w52-ui-4-scanned-pdf-options")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(popover.waitForNonExistence(timeout: 5))

        // 6. Switch back to Archival Photos and return to Scanned PDFs: list stays alive and wizard does not reopen.
        workspacePicker.radioButtons["Archival Photos"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.mode.picker").waitForExistence(timeout: 10))
        workspacePicker.radioButtons["Scanned PDFs"].firstMatch.click()
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard").exists,
                       "setup wizard must not reopen once completed")
        XCTAssertTrue(element(app, "ap.scannedPDF.fileCount").waitForExistence(timeout: 10))
        XCTAssertTrue(label(element(app, "ap.scannedPDF.fileCount")).contains("1 PDF"))
    }

    /// W49.proc-s340-verify (S-340): in Scanned PDFs the menu commands act on this mode, not the hidden Archival Photos
    /// view: Processing ▸ Setup Wizard… opens the Scanned PDFs wizard, File ▸ Add Files… (⌘O) adds a PDF here, and
    /// ⌘R starts the run and ⌘. stops it.
    func testMenuCommandsActOnScannedPDFs() throws {
        let app = launch(reset: true)
        defer { app.terminate() }

        let workspacePicker = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspacePicker.waitForExistence(timeout: 30), app.debugDescription)
        workspacePicker.radioButtons["Scanned PDFs"].firstMatch.click()
        let wizard = element(app, "ap.scannedPDF.wizard")
        XCTAssertTrue(wizard.waitForExistence(timeout: 15), app.debugDescription)
        element(app, "ap.scannedPDF.wizard.next").click()
        element(app, "ap.scannedPDF.wizard.next").click()
        element(app, "ap.scannedPDF.wizard.done").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, "ap.scannedPDF.view").waitForExistence(timeout: 10), app.debugDescription)

        // 1. Processing ▸ Setup Wizard… opens this mode's wizard, not Archival Photos' setup questions,
        // and Import Institutional Compute Text… is disabled in Scanned PDFs (W49.proc-s340-residuals).
        let processing = app.menuBars.menuBarItems["Processing"]
        XCTAssertTrue(processing.waitForExistence(timeout: 10), app.debugDescription)
        processing.click()
        let importItem = app.menuBars.menuItems["Import Institutional Compute Text\u{2026}"]
        XCTAssertTrue(importItem.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(importItem.isEnabled, "Import Institutional Compute Text… must be disabled in Scanned PDFs")
        let setupItem = app.menuBars.menuItems["Setup Wizard\u{2026}"]
        XCTAssertTrue(setupItem.waitForExistence(timeout: 5), app.debugDescription)
        setupItem.click()
        XCTAssertTrue(wizard.waitForExistence(timeout: 10),
                      "Setup Wizard… in Scanned PDFs opens the Scanned PDFs wizard\n" + app.debugDescription)
        takeShot(app, name: "s340-1-setup-wizard-menu")
        element(app, "ap.scannedPDF.wizard.cancel").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 10))

        // 2. ⌘O adds a PDF to this list (intercepted by -APUITestScannedPDFSample).
        app.typeKey("o", modifierFlags: .command)
        let fileCount = element(app, "ap.scannedPDF.fileCount")
        XCTAssertTrue(fileCount.waitForExistence(timeout: 10), "⌘O adds a PDF in Scanned PDFs\n" + app.debugDescription)
        XCTAssertTrue(label(fileCount).contains("1 PDF"), label(fileCount))
        takeShot(app, name: "s340-2-add-files-shortcut")

        // 3. ⌘R starts the run; ⌘. stops it, unless it has already finished.
        app.typeKey("r", modifierFlags: .command)
        let cancel = element(app, "ap.scannedPDF.cancel")
        let start = element(app, "ap.scannedPDF.start")
        let started = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in cancel.exists || app.staticTexts["Cancelled"].exists
                || app.staticTexts["Done"].exists || !start.exists || !start.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 10), .completed, "⌘R starts the run\n" + app.debugDescription)
        if cancel.exists {
            app.typeKey(".", modifierFlags: .command)
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 60), "⌘. stops the run\n" + app.debugDescription)
        }
        takeShot(app, name: "s340-3-run-shortcuts")

        // 4. Switching back to Archival Photos re-enables Import Institutional Compute Text…
        workspacePicker.radioButtons["Archival Photos"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.mode.picker").waitForExistence(timeout: 10))
        processing.click()
        XCTAssertTrue(importItem.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(importItem.isEnabled, "Import Institutional Compute Text… must be enabled in Archival Photos")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// W49.proc-s337-verify (S-339): a locked PDF's password applies as typed, so clicking Start without pressing Return
    /// uses it; focusing and leaving the field untouched keeps the password question; Retry Failed is unavailable
    /// with no output folder, like Start.
    func testLockedPDFPasswordAppliesAsTypedAndRetryFailedNeedsAFolder() throws {
        let app = launch(reset: true, extra: ["-APUITestScannedPDFLockedSample"])
        defer { app.terminate() }

        let workspacePicker = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspacePicker.waitForExistence(timeout: 30), app.debugDescription)
        workspacePicker.radioButtons["Scanned PDFs"].firstMatch.click()
        let wizard = element(app, "ap.scannedPDF.wizard")
        XCTAssertTrue(wizard.waitForExistence(timeout: 15), app.debugDescription)
        element(app, "ap.scannedPDF.wizard.next").click()
        element(app, "ap.scannedPDF.wizard.next").click()
        element(app, "ap.scannedPDF.wizard.done").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 10))

        element(app, "ap.scannedPDF.chooseFiles").click()
        let password = element(app, "ap.scannedPDF.row.password")
        XCTAssertTrue(password.waitForExistence(timeout: 15), "a locked PDF shows its password field")

        // 1. Start without a password: the file asks for it.
        let start = element(app, "ap.scannedPDF.start")
        XCTAssertTrue(start.isEnabled, app.debugDescription)
        start.click()
        let needsPassword = app.staticTexts["Password needed"].firstMatch
        XCTAssertTrue(needsPassword.waitForExistence(timeout: 60), app.debugDescription)
        let retry = element(app, "ap.scannedPDF.retryFailed")
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(retry.isEnabled)
        takeShot(app, name: "s339-1-needs-password")

        // 2. No output folder: Retry Failed is unavailable, as Start is.
        let beside = element(app, "ap.scannedPDF.besideOriginal")
        beside.click()
        XCTAssertTrue(element(app, "ap.scannedPDF.chooseFolder").waitForExistence(timeout: 5))
        XCTAssertFalse(retry.isEnabled, "Retry Failed needs an output folder or Save beside each original")
        takeShot(app, name: "s339-2-retry-needs-folder")
        beside.click()
        XCTAssertTrue(element(app, "ap.scannedPDF.chooseFolder").waitForNonExistence(timeout: 5))
        XCTAssertTrue(retry.isEnabled)

        // 3. Focus the field and leave it untouched: the password question stays.
        password.click()
        element(app, "ap.scannedPDF.fileCount").click()
        XCTAssertTrue(needsPassword.exists, "an untouched field writes nothing")

        // 4. Type the password and click Start without pressing Return (the field keeps focus): the run uses it.
        password.click()
        password.typeText("uitest")
        XCTAssertTrue(needsPassword.waitForNonExistence(timeout: 10), "a new password queues the file again")
        XCTAssertTrue(start.isEnabled, app.debugDescription)
        start.click()
        XCTAssertTrue(element(app, "ap.scannedPDF.cancel").waitForNonExistence(timeout: 300), "the run finishes")
        XCTAssertFalse(app.staticTexts["Password needed"].exists, app.debugDescription)
        takeShot(app, name: "s339-3-password-applied")
    }

    func testUnavailablePageKindReaderBlocksStartAndRetry() {
        let app = launch(reset: true, extra: ["-APUITestScannedPDFReaderFixture", "override",
                                             "-APUITestScannedPDFLockedSample", "-APUITestScannedPDFSlowReader"])
        defer { app.terminate() }

        let workspace = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspace.waitForExistence(timeout: 30), app.debugDescription)
        workspace.radioButtons["Scanned PDFs"].firstMatch.click()
        let choose = element(app, "ap.scannedPDF.chooseFiles")
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        let start = element(app, "ap.scannedPDF.start")
        XCTAssertTrue(element(app, "ap.scannedPDF.row").waitForExistence(timeout: 10))
        XCTAssertFalse(start.isEnabled, "An unavailable Handwritten reader must block Start")
        let warning = app.staticTexts["Choose an available reader in Options › Reader by page kind."].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5), app.debugDescription)
        app.typeKey("r", modifierFlags: .command)
        XCTAssertFalse(app.staticTexts["Password needed"].waitForExistence(timeout: 2),
                       "The Start shortcut must respect the same reader guard")

        let changeReader = element(app, "ap.uitest.scannedPDF.changeReader")
        changeReader.click()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        XCTAssertTrue(start.isEnabled)
        start.click()

        let retry = element(app, "ap.scannedPDF.retryFailed")
        XCTAssertTrue(retry.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(retry.isEnabled)
        changeReader.click()
        XCTAssertTrue(warning.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(retry.isEnabled, "An unavailable Handwritten reader must also block Retry Failed")
        takeShot(app, name: "s370-unavailable-override-blocks-retry")
    }

    func testRemovingCustomReaderWhileScannedPDFsIsOpenBlocksStart() {
        let app = launch(reset: true, extra: ["-APUITestScannedPDFReaderFixture", "custom",
                                             "-APUITestStandInKey", "Gemini"])
        defer { app.terminate() }

        let workspace = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspace.waitForExistence(timeout: 30), app.debugDescription)
        workspace.radioButtons["Scanned PDFs"].firstMatch.click()
        let choose = element(app, "ap.scannedPDF.chooseFiles")
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        let start = element(app, "ap.scannedPDF.start")
        XCTAssertTrue(element(app, "ap.scannedPDF.row").waitForExistence(timeout: 10))
        XCTAssertTrue(start.isEnabled, app.debugDescription)

        element(app, "ap.uitest.scannedPDF.changeReader").click()
        let warning = app.staticTexts["Choose an available reader in Setup…"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "The open workspace must react to a removed custom model")
        XCTAssertFalse(start.isEnabled)
    }

    func testOpenSetupWizardRechecksReaderWhenOpenRouterListingChanges() {
        let app = launch(reset: true, extra: ["-APUITestScannedPDFReaderFixture", "listing",
                                             "-APUITestStandInKey", "OpenRouter"])
        defer { app.terminate() }

        let workspace = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspace.waitForExistence(timeout: 30), app.debugDescription)
        workspace.radioButtons["Scanned PDFs"].firstMatch.click()
        let setup = element(app, "ap.scannedPDF.setupButton")
        XCTAssertTrue(setup.waitForExistence(timeout: 10))
        setup.click()
        let next = element(app, "ap.scannedPDF.wizard.next")
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertTrue(next.isEnabled, app.debugDescription)

        element(app, "ap.uitest.scannedPDF.changeReader").click()
        let unavailable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [unavailable], timeout: 5), .completed,
                       "The open wizard must disable Continue when the selected model drops out of the listing")
    }

    /// W49.proc-s368-verify. S-368: with setup never completed, a run's selectable-text question asked while Archival
    /// Photos is shown brings Scanned PDFs back with the question's sheet, and the Setup Wizard does not open over the
    /// run, then or when the user switches away and back. S-369: a file stopped partway and then skipped at that question
    /// is queued again and run by "Resume unfinished…". The stand-in reader (`-APUITestScannedPDFSlowReader`) reads page
    /// 1 at once, page 2 after 15 seconds and later pages after 300 (until Cancel); the second file asks the question.
    func testRunQuestionKeepsSetupClosedAndResumeRequeuesASkippedFile() throws {
        let app = launch(reset: true, extra: ["-APUITestScannedPDFDigitalPair", "-APUITestScannedPDFSlowReader"])
        defer { app.terminate() }

        // 1. First use opens the wizard; Cancel leaves setup incomplete.
        let workspacePicker = element(app, "ap.workspace.picker")
        XCTAssertTrue(workspacePicker.waitForExistence(timeout: 30), app.debugDescription)
        workspacePicker.radioButtons["Scanned PDFs"].firstMatch.click()
        let wizard = element(app, "ap.scannedPDF.wizard")
        XCTAssertTrue(wizard.waitForExistence(timeout: 15), app.debugDescription)
        element(app, "ap.scannedPDF.wizard.cancel").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 10))

        // 2. Add the pair and start; switch to Archival Photos while the first file reads.
        element(app, "ap.scannedPDF.chooseFiles").click()
        let fileCount = element(app, "ap.scannedPDF.fileCount")
        XCTAssertTrue(fileCount.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(label(fileCount).contains("2 PDFs"), label(fileCount))
        let start = element(app, "ap.scannedPDF.start")
        XCTAssertTrue(start.isEnabled, app.debugDescription)
        start.click()
        let cancel = element(app, "ap.scannedPDF.cancel")
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), app.debugDescription)
        workspacePicker.radioButtons["Archival Photos"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.mode.picker").waitForExistence(timeout: 10))

        // 3. The second file's question brings Scanned PDFs back with its sheet, and no wizard.
        let question = app.staticTexts["This PDF already has selectable text"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 90), "the run's question comes forward\n" + app.debugDescription)
        XCTAssertFalse(wizard.waitForExistence(timeout: 3), "S-368: the Setup Wizard opened over the running batch")
        XCTAssertTrue(question.exists, "S-368: the run's question was displaced")
        takeShot(app, name: "s368-1-question-not-wizard")
        app.buttons["Process"].firstMatch.click()
        XCTAssertTrue(question.waitForNonExistence(timeout: 10))
        // Unfixed, the wizard queued behind the question opened the moment it closed, over the running batch.
        XCTAssertFalse(wizard.waitForExistence(timeout: 3), "S-368: the Setup Wizard opened once the question closed")

        // 4. Switching away and back while the run reads its last page: still no wizard.
        workspacePicker.radioButtons["Archival Photos"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.mode.picker").waitForExistence(timeout: 10))
        workspacePicker.radioButtons["Scanned PDFs"].firstMatch.click()
        XCTAssertFalse(wizard.waitForExistence(timeout: 3), "S-368: the Setup Wizard opened on returning to a run")
        XCTAssertTrue(cancel.exists, "the run is still going\n" + app.debugDescription)
        takeShot(app, name: "s368-2-return-no-wizard")

        // 5. Stop it partway: page 1 is journalled, so the mode offers to resume it.
        cancel.click()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 60), app.debugDescription)
        let banner = element(app, "ap.scannedPDF.resumeBanner")
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "an unfinished run is offered\n" + app.debugDescription)

        // 6. Retry, and skip it at the question: it is listed as skipped and its journal stays.
        let retry = element(app, "ap.scannedPDF.retryFailed")
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        retry.click()
        XCTAssertTrue(question.waitForExistence(timeout: 30), app.debugDescription)
        app.buttons["Skip"].firstMatch.click()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(banner.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(start.isEnabled, "nothing else is queued")
        takeShot(app, name: "s369-1-skipped-unfinished")

        // 7. "Resume unfinished…" queues the skipped file and runs it: its question is asked again.
        element(app, "ap.scannedPDF.resumeButton").click()
        XCTAssertTrue(question.waitForExistence(timeout: 30),
                      "S-369: Resume unfinished… left the skipped file skipped and did nothing\n" + app.debugDescription)
        takeShot(app, name: "s369-2-resumed")
        app.buttons["Skip"].firstMatch.click()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 30), app.debugDescription)
    }
}
#endif
