import AppKit
import XCTest

// Processor has deliberately no corpus fixture. Every launch below receives an unguessable scratch
// input/output pair, and `ARCHIVEPROC_HEADLESS=1` keeps KeychainHelper from opening, saving, or seeding
// a credential. Tests that process files use local fixtures and offline readers.
@MainActor
final class ProcessorUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!
    private var inputDirectory: URL!
    private var outputDirectory: URL!

    // XCTest's synchronous `…WithError` hooks are nonisolated in Swift 6. Async hooks inherit this
    // class's main-actor isolation, so XCUITest state stays warning-free and race-checked.
    override func setUp() async throws {
        continueAfterFailure = false
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-\(UUID().uuidString)", isDirectory: true)
        inputDirectory = scratchRoot.appendingPathComponent("IN", isDirectory: true)
        outputDirectory = scratchRoot.appendingPathComponent("OUT", isDirectory: true)
        try FileManager.default.createDirectory(at: inputDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        app = .archiveProcessorUITestApp()
        relaunch()
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
        // The OS owns this uniquely named temporary root. Leaving it avoids broad cleanup code in a
        // test target and is harmless: macOS removes /tmp contents on its normal schedule.
    }

    func testDefaultProcessFilesShowsScratchDropZoneAndTaggingPanel() throws {
        XCTAssertTrue(element("ap.ocr.dropZone").waitForExistence(timeout: 10),
                      "the default, no-corpus launch must show the Process Files drop zone")
        XCTAssertTrue(element("ap.ocr.taggingPanel").exists,
                      "the Process Files tagging panel needs a stable UI-test identity")
        XCTAssertFalse(element("ap.ocr.taggingPicker").exists)
        XCTAssertFalse(element("ap.segmentation.picker").exists)
        attachScreenshot("processor-default-drop-zone")
    }

    /// The old sheet's Rules tab is gone (W49.proc-settings-advisor-advanced): the scanned-newspaper detector is a switch
    /// in Settings › Advanced, and the newspaper layout helper's download is in Settings › Models.
    func testNewspaperLayoutRuleOffersItsHelper() throws {
        openSettings("Advanced")
        let scan = element("ap.settings.scanNewspapersDocLayoutYOLO")
        XCTAssertTrue(scan.waitForExistence(timeout: 10), "Advanced offers the scanned-newspaper detector")
        attachScreenshot("processor-newspaper-scan-evidence")
        openSettings("Models")
        app.showIndividualModels()
        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Download the newspaper layout helper")).firstMatch
        let row = element("ap.sheet.newspaperLayoutDownload")
        XCTAssertTrue(download.waitForExistence(timeout: 10) || row.waitForExistence(timeout: 2),
                      "Models offers the checked layout helper download")
        attachScreenshot("processor-newspaper-layout-rule")
    }

    func testIntelSettingsExplainWhyDownloadsAreUnavailable() {
        relaunch(extra: ["-APUITestIntelMac", "-APUITestManagedOCR"])
        openSettings("Models")
        let settings = app.settingsWindow
        XCTAssertTrue(settings.staticTexts["Downloadable readers and specialized models require Apple silicon."]
            .waitForExistence(timeout: 10))
        XCTAssertFalse(element("ap.models.budget").exists)
        XCTAssertFalse(element("ap.gemma.settingsDownload").exists)
        XCTAssertFalse(element("ap.managedItemFieldsText").exists)
        XCTAssertFalse(element("ap.sheet.newspaperLayoutDownload").exists)
        attachScreenshot("processor-intel-model-settings")

        openSettings("Advanced")
        // Advanced keeps its inactive sections collapsed (4681fcbad): open the two that hold these rows.
        let newspaper = settings.staticTexts["The scanned-newspaper layout helper requires Apple silicon."]
        revealInSettings(newspaper)
        XCTAssertTrue(newspaper.exists)
        expandAdvancedSection("ap.settings.downloads.disclosure")
        let placer = settings.staticTexts["The handwriting placer requires Apple silicon."]
        revealInSettings(placer)
        XCTAssertTrue(placer.exists)
        expandAdvancedSection("ap.settings.localSegmenter.disclosure")
        let segmenter = settings.staticTexts[
            "The segmenter download requires Apple silicon. You can connect to an existing segmenter server."
        ]
        revealInSettings(segmenter)
        XCTAssertTrue(segmenter.exists)
        XCTAssertTrue(element("ap.segmentation.local.server").exists)
        XCTAssertFalse(element("ap.sheet.scanNewspaperLayoutDownload").exists)
        XCTAssertFalse(element("ap.sheet.handPlacerDownload").exists)
        attachScreenshot("processor-intel-advanced-settings")
    }

    func testAnthropicGuidedKeySetupShowsConsoleCostPrivacyAndKeyShape() throws {
        openSettings("APIs")
        let guidedSetup = element("ap.settings.guidedKeySetup")
        XCTAssertTrue(guidedSetup.waitForExistence(timeout: 10), "Settings must expose the guided key setup")
        guidedSetup.click()

        XCTAssertTrue(element("ap.keyWizard.providerPicker").waitForExistence(timeout: 10),
                      "the reusable provider wizard needs a stable selector")
        let console = element("ap.keyWizard.openConsole")
        XCTAssertTrue(console.exists && console.label.contains("Anthropic"),
                      "Anthropic is the first guided provider and opens its own Console")
        XCTAssertTrue(element("ap.keyWizard.keyField").exists, "the Anthropic key field must be exposed")
        XCTAssertTrue(renderedText(of: element("ap.keyWizard.step.2")).contains("sk-ant-"),
                      "the guide must tell an operator the Anthropic key prefix")
        XCTAssertTrue(renderedText(of: element("ap.keyWizard.costNote")).contains("Pay-as-you-go"),
                      "the guide must state that Anthropic API use has no free tier")
        XCTAssertTrue(renderedText(of: element("ap.keyWizard.privacyNote")).contains("does not use data sent through its API to train"),
                      "the guide must surface the provider privacy note before a key is entered")
        attachScreenshot("processor-anthropic-guided-key")
    }

    func testMultiPageScratchPDFDisablesTaggingAndExplainsAutoReOCR() throws {
        relaunch(extra: ["-APUITestSyntheticMultiPagePDF"])

        let reOCRNote = element("ap.ocr.reOCRExplanation")
        XCTAssertTrue(reOCRNote.waitForExistence(timeout: 10),
                      "a multi-page PDF admitted through the scratch drop route must announce auto re-OCR")
        XCTAssertTrue(renderedText(of: reOCRNote).contains("Not applied to a multi-page PDF"),
                      "the multi-page explanation must describe the automatic re-OCR route")
        XCTAssertFalse(element("ap.ocr.taggingMode").exists,
                       "a PDF-only rebuild should show the explanation without a tagging choice")
        let toggle = element("ap.ocr.costBreakdownToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "cost estimate offers Show breakdown")
        toggle.click()
        XCTAssertTrue(element("ap.ocr.pdfPageCost").waitForExistence(timeout: 5),
                      "re-OCR calls the model once per page, so the cost breakdown must price PDF pages directly")
        attachScreenshot("processor-multipage-auto-reocr")
    }

    /// A disabled Start names the unmet condition. A PDF-only rebuild explains why segmentation is skipped.
    func testDisabledStartAndSegmentationSayWhy() throws {
        relaunch(extra: ["-preOCRedInput", "NO"])
        let start = element("ap.ocr.startBlockedReason")
        XCTAssertTrue(start.waitForExistence(timeout: 10), "an empty window says why Start is disabled")
        XCTAssertTrue(renderedText(of: start).contains("Add images, PDFs or folders to process."),
                      "with nothing dropped the reason names all supported inputs: \(renderedText(of: start))")
        relaunch(extra: ["-APUITestSyntheticMultiPagePDF", "-preOCRedInput", "NO"])
        let reason = element("ap.ocr.startBlockedReason")
        XCTAssertTrue(reason.waitForExistence(timeout: 10), "a file is queued and Start is still disabled, so say why")
        XCTAssertTrue(renderedText(of: reason).contains("API key"),
                      "with no key saved the reason names the key: \(renderedText(of: reason))")
        let seg = element("ap.ocr.segmentationDisabledReason")
        XCTAssertTrue(seg.exists, "the main window says why segmentation is skipped for a multi-page PDF")
        XCTAssertTrue(renderedText(of: seg).contains("multi-page PDF"), "reason text: \(renderedText(of: seg))")
        attachScreenshot("processor-start-blocked-reason")

        relaunch(extra: ["-preOCRedInput", "YES"])
        let pdfOnlyStart = element("ap.ocr.startBlockedReason")
        XCTAssertTrue(pdfOnlyStart.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: pdfOnlyStart).contains("Add PDFs or folders containing PDFs."))
    }

    func testIncompleteGatewayBlocksStartWithOpenRouterSelected() {
        relaunch(extra: ["-APUITestSyntheticMultiPagePDF", "-APUITestStandInGateway",
                         "-selectedProvider", "OpenRouter", "-useGateway", "YES", "-useAppleVision", "NO",
                         "-useLocalAgent", "NO", "-gatewayBaseURL", "", "-gatewayModelID", ""])
        let reason = element("ap.ocr.startBlockedReason")
        XCTAssertTrue(reason.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: reason).contains("Set the gateway URL and model"))
        XCTAssertFalse(element("ap.ocr.start").isEnabled)
    }

    func testUnavailableOpenRouterModelStaysVisibleWithoutAReplacementEstimate() throws {
        let removedID = "test/unavailable-vision-model"
        relaunch(extra: ["-APUITestSyntheticMultiPagePDF", "-selectedProvider", "OpenRouter",
                         "-selectedModelId_OpenRouter", removedID,
                         "-useAppleVision", "NO", "-useGateway", "NO", "-useLocalAgent", "NO"])
        let estimate = element("ap.ocr.openRouterEstimateUnavailable")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: estimate).contains(removedID))
        XCTAssertFalse(element("ap.ocr.pdfPageCost").exists)
        XCTAssertFalse(element("ap.ocr.start").isEnabled)
        attachScreenshot("processor-openrouter-unavailable-estimate")

        openSettings("Processing")
        let settingsEstimate = element("ap.settings.costPane")
        XCTAssertTrue(settingsEstimate.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: settingsEstimate).contains(removedID))

        let warning = element("ap.settings.openRouterUnavailable")
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: warning).contains(removedID))
        let picker = element("ap.settings.readerPicker")
        XCTAssertTrue(picker.exists)
        XCTAssertTrue(renderedText(of: picker).contains(removedID), picker.debugDescription)
        picker.click()
        app.typeKey(.escape, modifierFlags: [])
        attachScreenshot("processor-openrouter-unavailable-picker")
        picker.click()
        let title = NSPredicate(format: "title BEGINSWITH %@", "OpenRouter · Gemini 3.8 Flash")
        // S-220: choose from the warning's own picker; without a key, OpenRouter's models are in its submenu.
        let more = picker.menuItems["More cloud models…"]
        if more.waitForExistence(timeout: 2) { more.hover() }
        let replacement = picker.menuItems.matching(title).firstMatch
        XCTAssertTrue(replacement.waitForExistence(timeout: 5), "the picker offers a pinned replacement")
        XCTAssertTrue(replacement.isEnabled, "the pinned replacement can be chosen")
        replacement.click()
        attachScreenshot("processor-openrouter-replacement-chosen")
        XCTAssertTrue(waitUntil { renderedText(of: picker).contains("Gemini 3.8 Flash") },
                      "the picker shows the chosen route: \(renderedText(of: picker))")
        XCTAssertTrue(waitUntil { !warning.exists }, "an explicit replacement clears the saved-model warning")
    }

    func testOpenRouterImageChargeIsListedAndShownWithoutAnEstimate() throws {
        relaunch(extra: ["-APUITestSyntheticMultiPagePDF", "-APUITestOpenRouterImageCharge",
                         "-selectedProvider", "OpenRouter", "-selectedModelId_OpenRouter", "test/vision-per-image",
                         "-useAppleVision", "NO", "-useGateway", "NO", "-useLocalAgent", "NO"])
        let estimate = element("ap.ocr.openRouterUnpriced")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: estimate).contains("Price not estimated"))
        XCTAssertFalse(element("ap.ocr.pdfPageCost").exists)
        attachScreenshot("processor-openrouter-image-charge-estimate")

        openSettings("Processing")
        let settingsEstimate = element("ap.settings.costPane")
        XCTAssertTrue(settingsEstimate.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: settingsEstimate).contains("Price not estimated"))

        let picker = element("ap.settings.readerPicker")
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let label = "Fixture Image Reader (not measured, price not estimated)"
        XCTAssertTrue(renderedText(of: picker).contains(label), picker.debugDescription)
        picker.click()
        XCTAssertTrue(app.menuItems.matching(NSPredicate(format: "title CONTAINS %@", label)).firstMatch
            .waitForExistence(timeout: 5))
        attachScreenshot("processor-openrouter-image-charge-picker")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testHelpAndWindowMenusOfferHandbookDiagnosticsAndRunHistory() throws {
        XCTAssertTrue(element("ap.ocr.dropZone").waitForExistence(timeout: 10))
        let menuBar = app.menuBars.firstMatch
        let helpItems = menuBar.menuBarItems["Help"].menuItems
        let history = app.windows["Processing History"]
        let https = try XCTUnwrap(URL(string: "https://github.com"))
        let browserURL = try XCTUnwrap(NSWorkspace.shared.urlForApplication(toOpen: https))
        let browserID = try XCTUnwrap(Bundle(url: browserURL)?.bundleIdentifier)
        let browser = XCUIApplication(bundleIdentifier: browserID)
        let browserWasRunning = browser.state != .notRunning
        defer { if !browserWasRunning && browser.state != .notRunning { browser.terminate() } }

        for mode in ["Light", "Dark"] {
            pickAppearance(mode)
            let slug = mode.lowercased()

            menuBar.menuBarItems["Help"].click()
            for title in ["Quick Start Guide", "Copy Diagnostics Info", "Export Logs…", "Report a Bug / Send Feedback…"] {
                XCTAssertTrue(helpItems[title].exists, "Help offers \(title)")
                XCTAssertTrue(helpItems[title].isEnabled, "Help enables \(title)")
            }
            attachScreenshot("processor-help-menu-\(slug)", screenshot: XCUIScreen.main.screenshot())
            let clipboard = NSPasteboard.general
            let beforeCopy = clipboard.changeCount
            helpItems["Copy Diagnostics Info"].click()
            XCTAssertTrue(waitUntil { clipboard.changeCount > beforeCopy }, "the command copies fresh diagnostics")
            let diagnostics = clipboard.string(forType: .string) ?? ""
            XCTAssertTrue(diagnostics.contains("com.archivelabapp.processor"), "diagnostics identify the app")
            XCTAssertTrue(diagnostics.contains("\nmacOS: "), "diagnostics include the OS version")

            if mode == "Light" {
                menuBar.menuBarItems["Help"].click()
                helpItems["Quick Start Guide"].click()
                XCTAssertTrue(browser.wait(for: .runningForeground, timeout: 12), "Quick Start Guide opens the default browser")
                app.activate()
            }
            menuBar.menuBarItems["Help"].click()
            helpItems["Run History"].click()
            XCTAssertTrue(history.buttons["Done"].waitForExistence(timeout: 5), "Help opens the history window")
            attachScreenshot("processor-history-from-help-\(slug)", screenshot: history.screenshot())
            history.buttons["Done"].click()
            XCTAssertTrue(history.waitForNonExistence(timeout: 5), "Done closes the history window")

            menuBar.menuBarItems["Window"].click()
            attachScreenshot("processor-window-menu-\(slug)", screenshot: XCUIScreen.main.screenshot())
            menuBar.menuBarItems["Window"].menuItems["Processing History"].click()
            XCTAssertTrue(history.buttons["Done"].waitForExistence(timeout: 5), "Window reopens Processing History")
            history.buttons["Done"].click()
            XCTAssertTrue(history.waitForNonExistence(timeout: 5))
        }
    }

    /// W40.fix-suite-shortcuts: File ▸ Add Files… (⌘O) and Choose Output Folder… (⇧⌘O, the suite's "choose
    /// folder" key) open the panels their buttons open, and Processing ▸ Stop Processing is listed on ⌘.
    func testFileMenuShortcutsOpenTheirPanels() throws {
        XCTAssertTrue(element("ap.ocr.dropZone").waitForExistence(timeout: 10), "the Process Files window is up")
        for title in ["Add Files…", "Choose Output Folder…", "Stop Processing"] {
            XCTAssertTrue(app.menuBars.menuItems[title].exists, "the menu bar lists \(title)")
        }

        app.typeKey("o", modifierFlags: .command)
        let open = app.buttons["Open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "⌘O opens the Add Files panel")
        attachScreenshot("processor-cmd-o-add-files")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(open.waitForNonExistence(timeout: 5), "Escape dismisses it")

        app.typeKey("o", modifierFlags: [.command, .shift])
        let select = app.buttons["Select Output Folder"]
        XCTAssertTrue(select.waitForExistence(timeout: 5), "⇧⌘O opens the output-folder panel")
        attachScreenshot("processor-shift-cmd-o-output-folder")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(select.waitForNonExistence(timeout: 5), "Escape dismisses it")
    }

    /// The Processing menu opens a mixed-Kind file, whose pages have independent choices and reader groups.
    func testImproveOCRDialogListsTheFileTheKindAndTheReaders() throws {
        // An empty store ID in the argument domain reads as no connection whatever the guest's own defaults hold: a
        // VM exploration session (W50.rc2-vm-explore-processor) left a connected shared folder in them.
        relaunch(extra: ["-APUITestSyntheticSuitePair", "-APUITestMixedKinds", "-ImproveOCR.supportStoreID", ""])
        XCTAssertTrue(element("ap.ocr.start").waitForExistence(timeout: 10), "the Process Files window is up with the file")
        XCTAssertTrue(app.menuBars.menuItems["Improve OCR…"].exists, "the Processing menu lists Improve OCR…")
        XCTAssertTrue(app.menuBars.menuItems["Improve OCR on Flagged Files…"].exists, "and the flagged-files entry")
        app.typeKey("i", modifierFlags: [.command, .shift])
        let dialog = element("ap.reocr.dialog")
        XCTAssertTrue(dialog.waitForExistence(timeout: 10), "⇧⌘I opens the Improve OCR dialog")
        XCTAssertTrue(app.staticTexts["Letter 1952.pdf"].waitForExistence(timeout: 10), "the dropped file is listed after loading")
        let firstKind = element("ap.reocr.kind.Letter 1952.pdf.1")
        let secondKind = element("ap.reocr.kind.Letter 1952.pdf.3")
        XCTAssertTrue(firstKind.exists && secondKind.exists, "both image pages have a Kind picker")
        func heading(_ kind: String) -> XCUIElement { app.staticTexts["\(kind): 1 page"] }
        XCTAssertTrue(heading("Typewritten").exists && heading("Printed").exists, "both header Kinds have a group")
        attachScreenshot("processor-improve-ocr-dialog")

        secondKind.click()
        let forms = app.menuItems["Form or table"]
        XCTAssertTrue(forms.waitForExistence(timeout: 5))
        forms.click()
        XCTAssertTrue(heading("Form or table").waitForExistence(timeout: 5), "the chosen page joins its new group")
        XCTAssertTrue(heading("Typewritten").exists, "the first page keeps its Kind")
        XCTAssertFalse(heading("Printed").exists)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ap.reocr.row.typewritten.'"))
        XCTAssertGreaterThan(rows.count, 0, "the first page's Kind still has ranked readers")
        let why = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'needs its shared folder' OR value CONTAINS 'needs its shared folder'"))
        let blocker = element("ap.reocr.blocker")
        XCTAssertTrue(why.firstMatch.waitForExistence(timeout: 5),
                      "Run says why it is not offered: the shared folder is not connected; it says: \(renderedText(of: blocker))")
        XCTAssertFalse(element("ap.reocr.run").isEnabled, "Run is not offered until the folder is connected")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5), "Escape closes it")
    }

    /// W44.reocr-processor, the whole journey off-screen: with a scratch shared folder connected, Run reads the page
    /// (a DEBUG stand-in reader: Apple Vision, the only ready reader in a keyless VM, errors inside the guest, and is
    /// proven on the host by ReOCRJobTestDriver case 12), the comparison is shown, Accept puts the new text in place, and
    /// the dialog says so. The file is the app's own scratch archive; never the corpus. No network, $0.
    func testImproveOCRRunsAndAccepts() throws {
        relaunch(extra: ["-APUITestSyntheticSuitePair", "-APUITestImproveOCRSupport", "-APUITestImproveOCRFakeReader"])
        XCTAssertTrue(element("ap.ocr.start").waitForExistence(timeout: 10), "the Process Files window is up with the file")
        app.typeKey("i", modifierFlags: [.command, .shift])
        XCTAssertTrue(element("ap.reocr.dialog").waitForExistence(timeout: 10), "⇧⌘I opens the Improve OCR dialog")
        let run = element("ap.reocr.run")
        XCTAssertTrue(element("ap.reocr.estimate").waitForExistence(timeout: 10) && run.isEnabled,
                      "after loading, the folder is connected and Vision is ready")
        XCTAssertTrue(element("ap.reocr.estimate").exists, "the estimate is shown")
        run.click()
        let accept = element("ap.reocr.accept")
        XCTAssertTrue(accept.waitForExistence(timeout: 60), "the page is read and the comparison shown")
        let layer = element("ap.reocr.imageLayer.1")
        XCTAssertTrue(layer.exists, "the review names the image page's searchable text before acceptance")
        XCTAssertTrue(renderedText(of: layer).contains("image page 1"))
        // W49.proc-reocr-preservation: each page says which image it was read from; the synthetic pair has no record.
        let input = element("ap.reocr.input.1")
        XCTAssertTrue(input.exists, "the review names the image each page was read from")
        XCTAssertTrue(renderedText(of: input).contains("Read from the reading PDF: no Preservation Copy is recorded"),
                      renderedText(of: input))
        let reviewScroll = element("ap.reocr.dialog").scrollViews.firstMatch
        for _ in 0..<8 where !reviewScroll.frame.contains(layer.frame) {
            reviewScroll.scroll(byDeltaX: 0, deltaY: -250)
        }
        XCTAssertTrue(reviewScroll.frame.contains(layer.frame), "the layer message can be scrolled into view")
        attachScreenshot("processor-improve-ocr-compare")
        XCTAssertFalse(run.isEnabled, "the pending review must be decided before another run")
        XCTAssertTrue(accept.isEnabled, "a full reading can be accepted")
        accept.click()
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Accepted' OR value BEGINSWITH 'Accepted'"))
        XCTAssertTrue(done.firstMatch.waitForExistence(timeout: 30), "the dialog reports the acceptance")
        XCTAssertTrue(run.isEnabled, "after accepting and refreshing, Run is offered again")
        attachScreenshot("processor-improve-ocr-accepted")
        run.click()
        let reject = element("ap.reocr.reject")
        XCTAssertTrue(reject.waitForExistence(timeout: 60), "the refreshed file can be read again in the same dialog")
        let updated = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@",
                                                           "A TYPED LETTER OF 1952", "A TYPED LETTER OF 1952"))
        XCTAssertGreaterThanOrEqual(updated.count, 2, "the next comparison uses the accepted text as Before")
        let rejectScroll = element("ap.reocr.dialog").scrollViews.firstMatch
        for _ in 0..<8 where !rejectScroll.frame.contains(reject.frame) {
            rejectScroll.scroll(byDeltaX: 0, deltaY: -250)
        }
        reject.click()
        XCTAssertTrue(app.staticTexts["Rejected. The file is unchanged."].waitForExistence(timeout: 30))
        XCTAssertTrue(run.isEnabled, "rejecting also makes another Run available")

        // The history lists the acceptance and puts the old text back.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("ap.reocr.dialog").waitForNonExistence(timeout: 5), "the dialog closes")
        XCTAssertTrue(app.menuBars.menuItems["Improve OCR History…"].exists, "the Processing menu lists the history")
        app.menuBars.menuItems["Improve OCR History…"].click()
        XCTAssertTrue(element("ap.reocr.history").waitForExistence(timeout: 10), "the history opens")
        let restore = element("ap.reocr.history.restore")
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "the accepted change offers Restore")
        restore.click()
        let back = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The old text is back' OR value BEGINSWITH 'The old text is back'"))
        XCTAssertTrue(back.firstMatch.waitForExistence(timeout: 30), "Restore puts the old text back and says so")
        attachScreenshot("processor-improve-ocr-history-restored")
    }

    func testInstitutionalComputingImportOffersNeutralFolderChooser() throws {
        relaunch(extra: ["-APUITestSyntheticMultiPagePDF"])
        // Outside cluster mode the import lives in Processing ▸ Import Institutional Compute Text… (W52.ux-processor-calm),
        // so the Files tab keeps no permanent row for it.
        let choose = element("ap.ocr.institutionalComputeChoose")
        XCTAssertTrue(element("ap.ocr.start").waitForExistence(timeout: 10))
        XCTAssertFalse(choose.exists, "the inline import stays out of the Files tab outside cluster mode")
        attachScreenshot("processor-institutional-computing-import")
        app.menuBars.menuBarItems["Processing"].firstMatch.click()
        let command = app.menuItems["Import Institutional Compute Text…"].firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 5) && command.isEnabled, "the Processing menu offers the cluster import")
        command.click()
        let confirm = app.buttons["Use This Folder"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the import must open the folder chooser")
        attachScreenshot("processor-institutional-computing-folder")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "Escape dismisses the folder chooser")
        XCTAssertFalse(element("ap.ocr.institutionalComputeSummary").exists, "cancelling leaves the next run without an import")
    }

    /// W46.seg-check-context: a flagged pass with a scrolling run of pages and the central pair marked. Done waits for every gap's answer, an
    /// answer moves to the next gap, and the answers come back in order. W46.seg-check-blind: only Split and Join
    /// are offered, and the model's proposal is not shown. Synthetic pages, no run behind it.
    func testFlaggedBoundaryPassNeedsEveryAnswerBeforeDone() throws {
        relaunch(extra: LayoutGuard.darkSettingArguments + ["-APUITestFlaggedReview"])

        let counter = element("flaggedReview.counter")
        XCTAssertTrue(counter.waitForExistence(timeout: 10), "the flagged pass must open")
        XCTAssertTrue(renderedText(of: counter).contains("1 of 2"), "the counter starts at the first gap")
        XCTAssertFalse(element("flaggedReview.proposal").exists, "the sheet does not show the model's proposal")
        XCTAssertFalse(element("flaggedReview.keep").exists, "the sheet asks only Split or Join")
        let cue = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "letter seems", "letter seems")
        XCTAssertFalse(app.staticTexts.matching(cue).firstMatch.exists, "the model's cue is not shown")
        XCTAssertTrue(element("flaggedReview.split").exists && element("flaggedReview.join").exists,
                      "the sheet offers Split and Join")
        let done = element("flaggedReview.done")
        XCTAssertFalse(done.isEnabled, "Done must wait until every flagged gap is answered")
        XCTAssertTrue(element("flaggedReview.context").exists, "a horizontal context strip is shown")
        for page in 0...5 {
            XCTAssertTrue(element("flaggedReview.page.\(page)").exists, "three pages either side, including page \(page + 1)")
        }
        XCTAssertFalse(element("flaggedReview.page.6").exists, "context is bounded to six pages")
        XCTAssertTrue(element("flaggedReview.currentGap").exists, "the gap to check is marked")
        XCTAssertFalse(element("flaggedReview.answer.3").exists, "an unanswered neighbour reveals no proposal")
        XCTAssertTrue(waitUntil {
            guard let pixels = ScreenPixels(XCUIScreen.main.screenshot()) else { return false }
            return [2, 3].allSatisfy { index in
                let page = self.element("flaggedReview.page.\(index)").frame
                // Sample the printed line well inside the paper, clear of the edge and the filename.
                let ink = CGRect(x: page.minX + page.width * 0.16, y: page.minY + page.height * 0.38,
                                 width: page.width * 0.68, height: page.height * 0.19)
                return (pixels.inkHeight(under: ink) ?? 0) > 10
            }
        }, "both fixed-white sample pages must show their printed line in Dark mode")
        attachScreenshot("processor-flagged-review-first-gap")

        let leftFit = element("flaggedReview.zoom.2.fit")
        let rightFit = element("flaggedReview.zoom.3.fit")
        element("flaggedReview.zoom.2.in").click()
        XCTAssertTrue(leftFit.label.contains("130%"))
        XCTAssertTrue(rightFit.label.contains("100%"), "one photo can zoom independently")
        element("flaggedReview.zoom.all.in").click()
        XCTAssertTrue(leftFit.label.contains("130%") && rightFit.label.contains("130%"),
                      "the shared controls set both photos to the same zoom")
        element("flaggedReview.zoom.all.fit").click()
        XCTAssertTrue(leftFit.label.contains("100%") && rightFit.label.contains("100%"))

        app.typeKey("s", modifierFlags: [])
        XCTAssertTrue(waitUntil { self.renderedText(of: counter).contains("2 of 2") },
                      "an answer moves on to the next unanswered gap")
        XCTAssertFalse(done.isEnabled, "one gap is still unanswered")
        XCTAssertTrue(element("flaggedReview.answer.2").waitForExistence(timeout: 5), "the earlier answer is drawn at its gap")
        XCTAssertTrue(renderedText(of: element("flaggedReview.answer.2")).contains("Split"), "only the human answer is shown")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitUntil { self.renderedText(of: counter).contains("1 of 2") }, "undo returns to the changed gap")
        let answered = element("flaggedReview.answered")
        XCTAssertEqual(renderedText(of: answered), "0 of 2 answered")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(waitUntil { self.renderedText(of: answered) == "1 of 2 answered" }, "redo restores the answer")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(element("flaggedReview.answer.2").waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: element("flaggedReview.answer.2")).contains("Split"))
        attachScreenshot("processor-flagged-review-context-answered")
        element("flaggedReview.context").swipeLeft()
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(waitUntil { self.renderedText(of: counter).contains("1 of 2") }, "left returns to an answered gap")
        XCTAssertTrue(waitUntil {
            abs(self.element("flaggedReview.currentGap").frame.midX - self.element("flaggedReview.context").frame.midX) < 40
        }, "moving recentres the question after scrolling through context")
        app.typeKey("j", modifierFlags: [])
        XCTAssertTrue(waitUntil { self.renderedText(of: counter).contains("2 of 2") }, "changing an answer returns to the unanswered gap")
        XCTAssertTrue(renderedText(of: element("flaggedReview.answer.2")).contains("Join"), "the neighbouring answer updates")
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey("s", modifierFlags: [])
        app.typeKey("j", modifierFlags: [])
        XCTAssertTrue(waitUntil { done.isEnabled }, "Done is enabled once every gap is answered")
        done.click()

        let result = element("ap.uitest.flaggedResult")
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Done must close the pass and return the answers")
        XCTAssertTrue(renderedText(of: result).contains("done=true split,join"),
                      "the answers come back in gap order: \(renderedText(of: result))")
    }

    /// W40.processor-date-field: the manual segment card types its date in one Date field, by the suite's rules, with
    /// Sent with folded below; text that cannot be read keeps Save disabled; what is saved is the same Year / Month /
    /// Day strings and Sent-with wire value as before. Synthetic pages, no run behind it, nothing written to a file.
    func testManualSegmentCardTypesOneDateWithSentWithBelow() throws {
        relaunch(extra: ["-APUITestManualSegTag"])

        let date = element("ap.date.own")
        XCTAssertTrue(date.waitForExistence(timeout: 15), "the manual segment card must show one Date field")
        XCTAssertFalse(app.textFields["1968 or 1970s"].exists, "the old Year field is gone")
        let save = app.buttons["Save ▸"]
        XCTAssertTrue(save.exists, "the card's Save button")
        func type(_ field: XCUIElement, _ text: String) {
            field.click()
            field.typeKey("a", modifierFlags: .command)
            field.typeText(text)
        }

        type(date, "12/3/1968")
        XCTAssertTrue(element("ap.date.own.unreadable").waitForExistence(timeout: 5),
                      "an all-number date that is not year-first is refused, and the field says why")
        XCTAssertFalse(save.isEnabled, "Save waits while the Date text cannot be read")

        type(date, "31 February 1968")
        XCTAssertTrue(element("ap.date.own.dayWarning").waitForExistence(timeout: 5),
                      "an impossible day is dropped to its month, and said")
        XCTAssertTrue(save.isEnabled, "a month is a date that can be saved")

        type(date, "12 March 1968")
        XCTAssertTrue(waitUntil { self.renderedText(of: self.element("ap.date.own.reads")).contains("Mar 12, 1968") },
                      "the field says the date it read")

        date.typeKey(.return, modifierFlags: [])
        let undo = app.buttons["ap.review.undo"]
        let redo = app.buttons["ap.review.redo"]
        XCTAssertTrue(undo.isEnabled, "Return adds the whole date edit to the review history")
        undo.click()
        XCTAssertTrue(waitUntil { !self.element("ap.date.own.reads").exists }, "undo restores the empty date")
        redo.click()
        XCTAssertTrue(waitUntil { self.renderedText(of: self.element("ap.date.own.reads")).contains("Mar 12, 1968") })

        // The heading is the disclosure's chevron button (S-245), which opens and closes it.
        let heading = app.buttons["ap.date.sentWith.heading"].firstMatch
        if !heading.exists { print("[w40pdf] card tree:\n\(app.windows.firstMatch.debugDescription)") }
        XCTAssertTrue(heading.exists, "Sent with is a level below Date")
        XCTAssertFalse(element("ap.date.sentWith").exists, "Sent with is folded away when the item has none")
        heading.click()
        let sentWith = element("ap.date.sentWith")
        if !sentWith.waitForExistence(timeout: 5) {
            print("[w40pdf] after click value=\(String(describing: heading.value)) tree:\n\(app.windows.firstMatch.debugDescription)")
            attachScreenshot("processor-manual-segment-card-sentwith-click")
        }
        XCTAssertTrue(sentWith.exists, "unfolding shows the Sent-with field")
        type(sentWith, "March 1958")
        XCTAssertTrue(waitUntil { heading.label.contains("Mar 1958") },
                      "the folded heading names the Sent-with date")
        let subjects = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Add subject…'")).firstMatch
        XCTAssertTrue(subjects.exists)
        subjects.click()
        subjects.typeText("Undo Scratch Subject")
        subjects.typeKey(.return, modifierFlags: [])
        let tag = app.buttons["Remove Undo Scratch Subject"]
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        undo.click()
        XCTAssertTrue(tag.waitForNonExistence(timeout: 5))
        redo.click()
        XCTAssertTrue(tag.waitForExistence(timeout: 5))

        attachScreenshot("processor-manual-segment-card-date")

        save.click()
        let result = element("ap.uitest.flaggedResult")
        // The DEBUG bridge polls the completed segments, then SwiftUI publishes its AX text. Existence alone
        // does not check that text is readable; wait for a nonempty result, not for a particular answer. Keep
        // the original ten-second bound, and check the saved strings separately so a wrong value fails.
        XCTAssertTrue(waitUntil(10) { result.exists && !self.renderedText(of: result).isEmpty },
                      "Save must publish the committed segment's tags")
        // W40.suite-month-tag-zero: the owner's Month format is now `3 March` (SPEC/tag-format.md).
        XCTAssertTrue(renderedText(of: result).contains("segtag date=1968|3 March|Day 12 sentWith=1958-03"),
                      "the saved strings are the tag format's: \(renderedText(of: result))")
    }

    /// W36.seg-opt-proof, moved by W46.settings-sheet and W49.proc-settings-advisor-advanced: the Segmentation chooser in
    /// Settings › Processing offers every approach, and its figures, cost and other choices are on the Advisor sheet it
    /// opens: the batch's answers, one row per stage with its next step up and an override, and the Range charts.
    func testSegmentationChooserOffersEachApproachAndTheSheetShowsTheFigures() throws {
        openSettings("Processing")
        let settings = app.settingsWindow
        let picker = settings.descendants(matching: .any)["ap.segmentation.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Processing Settings must show the Segmentation chooser")
        scrollUntilHittable(picker, in: settings)
        for label in ["Full manual", "Claude only", "Gemini only", "ChatGPT only", "Claude and ChatGPT together"] {
            picker.click()
            XCTAssertTrue(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", label)).firstMatch
                .waitForExistence(timeout: 5), "the chooser must offer \(label)")
            app.typeKey(.escape, modifierFlags: [])
        }

        let sheetButton = element("ap.settings.compareRoutes")
        XCTAssertTrue(sheetButton.waitForExistence(timeout: 5), "Processing footer opens the Advisor for its figures")
        sheetButton.click()
        app.openAdvancedAdvisor()
        XCTAssertTrue(element("ap.advisor").waitForExistence(timeout: 10), "the Advisor sheet appears")
        for id in ["ap.advisor.pages", "ap.advisor.batchLimit", "ap.advisor.hours", "ap.advisor.measure", "ap.advisor.preference"] {
            XCTAssertTrue(element(id).exists, "the Advisor asks \(id)")
        }
        for stage in ["reading", "segmentation", "dating", "entities"] {
            XCTAssertTrue(element("ap.advisor.stage.\(stage)").waitForExistence(timeout: 5), "the Advisor has the \(stage) row")
            XCTAssertTrue(element("ap.advisor.override.\(stage)").exists, "the \(stage) row has its override menu")
            XCTAssertTrue(renderedText(of: element("ap.advisor.next.\(stage)")).hasPrefix("Next step up"),
                          "the \(stage) row says its next step up")
        }
        XCTAssertTrue(app.sheets.firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Advisor guide and benchmarks")).firstMatch.exists)
        attachScreenshot("processor-advisor")

        // W46.settings-range-view: the Range tab, one chart per stage (choosing from it:
        // testRangeChoosingSetsTheCardsOverrideAndTheWayBack).
        let range = app.sheets.firstMatch.radioButtons["Range"]
        XCTAssertTrue(range.waitForExistence(timeout: 5), "the Advisor has a Range tab")
        range.click()
        for stage in ["reading", "segmentation", "dating", "entities"] {
            XCTAssertTrue(element("ap.sheet.range.\(stage)").waitForExistence(timeout: 5), "the Range tab charts \(stage)")
        }
        XCTAssertTrue(element("ap.sheet.range.reading.chart").exists, "the reading chart is drawn")
        attachScreenshot("processor-advisor-range")
        let chineseComparison = element("ap.sheet.range.reading.comparison.ling3-flash-vl-farmshare")
        let comparison = renderedText(of: chineseComparison)
        XCTAssertTrue(comparison.contains("then-leader Gemini 3.7 Flash"), comparison)
        XCTAssertTrue(comparison.contains("MinerU2.5-Pro leads") && comparison.contains("91.12% on 40 pages"), comparison)
        XCTAssertTrue(comparison.contains("unavailable as a Processor reader"), comparison)
        let scroll = app.sheets.firstMatch.scrollViews.firstMatch
        for _ in 0..<36 {
            if scroll.frame.insetBy(dx: 0, dy: 12).contains(chineseComparison.frame) { break }
            scroll.scroll(byDeltaX: 0, deltaY: -120)
        }
        XCTAssertTrue(waitUntil { scroll.frame.insetBy(dx: 0, dy: 12).contains(chineseComparison.frame) },
                      "the full Chinese-print comparison fits in the visible Range")
        attachScreenshot("processor-advisor-chinese-print")
        element("ap.advisor.cancel").click()
        XCTAssertTrue(waitUntil { !self.element("ap.advisor").exists }, "Cancel closes the sheet")
    }

    /// W46.seg-review-rule: with the model on this Mac chosen, Settings offers "Check it against" an online
    /// model. This guest has no key, so a saved Gemini partner is listed as unavailable beside "No second model",
    /// and the chooser says the second model is what the run needs (both set in the launch's argument domain).
    func testLocalSegmenterOffersAnOnlinePartner() throws {
        relaunch(extra: ["-segmentationApproach", "local", "-localSegmenterPartner", "gemini"])
        openSettings("Processing")
        let partner = element("ap.segmentation.local.partner")
        XCTAssertTrue(partner.waitForExistence(timeout: 10), "the model on this Mac offers a second model to check against")
        scrollUntilHittable(partner, in: app.settingsWindow)
        partner.click()
        for title in ["No second model", "Gemini only (unavailable)"] {
            XCTAssertTrue(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", title)).firstMatch
                .waitForExistence(timeout: 5), "the partner menu lists \(title)")
        }
        app.typeKey(.escape, modifierFlags: [])
        let why = element("ap.segmentation.unavailable")
        XCTAssertTrue(why.waitForExistence(timeout: 5), "a partner that cannot run says why")
        XCTAssertTrue(renderedText(of: why).contains("second model"), "the reason names the second model: \(renderedText(of: why))")
        attachScreenshot("processor-segmentation-local-partner")
    }

    /// W46.settings-range-view and W49.proc-settings-advisor-advanced: choosing on the Range tab changes the row's
    /// choice, and Apply writes it. The scratch collection overrides the dating row with a route that cannot run here
    /// (no key), so the row is Custom; the range's row for the app's own pick goes back to it, the row is no longer
    /// Custom, and after Apply the reopened Advisor shows it so. (With no key and this guest's memory, no other route can
    /// be chosen, so the way back is the click there is to check.)
    func testRangeChoosingSetsTheCardsOverrideAndTheWayBack() throws {
        relaunch(extra: ["-APUITestRangeOverride"])
        openSettings("Processing")
        let sheetButton = element("ap.settings.compareRoutes")
        XCTAssertTrue(sheetButton.waitForExistence(timeout: 10), "Settings › Processing opens the Advisor")
        sheetButton.click()
        app.openAdvancedAdvisor()
        XCTAssertTrue(element("ap.advisor").waitForExistence(timeout: 10), "the Advisor sheet appears")
        let reset = element("ap.advisor.reset.dating")
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "the overridden dating row is Custom, with a way back")
        app.sheets.firstMatch.radioButtons["Range"].click()
        // The app's own pick depends on the guest's memory; its row's button is "Use recommendation".
        let back = app.descendants(matching: .button)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "ap.sheet.range.dating.choose.",
                                  "Use recommendation")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the dates table offers the app's own pick as the way back")
        let scroll = app.sheets.firstMatch.scrollViews.firstMatch
        for _ in 0..<60 where !back.isHittable {
            scroll.scroll(byDeltaX: 0, deltaY: -300)
        }
        attachScreenshot("processor-advisor-range-way-back")
        back.click()
        app.sheets.firstMatch.radioButtons["Advisor"].click()
        XCTAssertTrue(element("ap.advisor.stage.dating").waitForExistence(timeout: 5), "the Advisor tab is back")
        XCTAssertTrue(waitUntil { !self.element("ap.advisor.reset.dating").exists },
                      "choosing the app's pick on the range takes the dating row back to it")
        element("ap.advisor.apply").click()
        XCTAssertTrue(waitUntil { !self.element("ap.advisor").exists }, "Apply closes the sheet")
        sheetButton.click()
        app.openAdvancedAdvisor()
        XCTAssertTrue(element("ap.advisor.stage.dating").waitForExistence(timeout: 10), "the Advisor opens again")
        XCTAssertFalse(element("ap.advisor.reset.dating").exists, "Apply cleared the collection's dating choice")
        element("ap.advisor.cancel").click()
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    func testLocalAgentSettingsAndFilesShowAPIKeyCost() throws {
        relaunch(extra: ["-APUITestLocalAgent", "-APUITestSyntheticMultiPagePDF", "-APUITestClaudeKey"])
        let filesCost = element("ap.ocr.localAgentCost")
        XCTAssertTrue(waitUntil(10) { self.renderedText(of: filesCost).contains("Claude Code bills its API key") },
                      "Process Files cost display: \(renderedText(of: filesCost))")
        showCostBreakdown()
        XCTAssertTrue(renderedText(of: element("ap.ocr.localAgentPacing")).contains("cost Claude Code reports"))
        openSettings("Processing")
        XCTAssertTrue(waitUntil(10) { self.renderedText(of: self.element("ap.settings.costPane"))
            .contains("Claude Code bills its API key") })
        attachScreenshot("processor-local-agent-key-cost")
    }

    func testLocalAgentSettingsAndFilesShowSubscriptionCostAndGuidedSetup() throws {
        relaunch(extra: ["-APUITestLocalAgent", "-APUITestSyntheticMultiPagePDF", "-APUITestClaudePlan"],
                 environment: ["APUITestLocalAgentScript": ""])

        let filesCost = element("ap.ocr.localAgentCost")
        XCTAssertTrue(waitUntil(10) { self.renderedText(of: filesCost).contains("Included in your subscription") },
                      "the OCR Files card must state the detected subscription cost model")
        showCostBreakdown()
        XCTAssertTrue(renderedText(of: element("ap.ocr.localAgentPacing")).contains("paces and resumes"),
                      "the OCR Files card must explain subscription-window pacing")
        // W40.fix-processor-localagent-key: the UI test saves no key, and the Local Agent needs none, so with a
        // file and an output folder Start is enabled and gives no reason.
        let start = element("ap.ocr.start")
        XCTAssertTrue(start.exists && start.isEnabled, "the Local Agent must not wait for a direct provider's API key")
        XCTAssertFalse(element("ap.ocr.startBlockedReason").exists,
                       "no reason line while Start is enabled: \(renderedText(of: element("ap.ocr.startBlockedReason")))")

        // W49.proc-settings-redesign-core: the estimate is the Processing tab's footer, the CLI's setup is in Subscriptions.
        openSettings("Processing")
        let settingsCost = element("ap.settings.costPane")
        XCTAssertTrue(settingsCost.waitForExistence(timeout: 10),
                      "the Settings estimate needs a stable UI-test identity")
        XCTAssertTrue(renderedText(of: settingsCost).contains("Included in your subscription — usage limits apply."),
                      "the Settings estimate must use the same no-dollar cost message")
        XCTAssertTrue(renderedText(of: settingsCost).contains("paces and resumes"),
                      "the Settings estimate must describe its subscription pacing")
        XCTAssertTrue(app.showSettingsPanel("Subscriptions"), "Settings must have a Subscriptions panel")
        XCTAssertTrue(element("ap.settings.localAgentToolPicker").waitForExistence(timeout: 10),
                      "Subscriptions must hold the CLI picker")

        let guidedSetup = element("ap.settings.localAgentGuidedSetup")
        XCTAssertTrue(guidedSetup.exists, "Local Agent setup must be reachable without a key or CLI login")
        guidedSetup.click()
        let wizardToolPicker = element("ap.localAgentWizard.toolPicker")
        XCTAssertTrue(wizardToolPicker.waitForExistence(timeout: 10),
                      "the Local Agent wizard must expose its subscription selector")
        for name in ["Claude Code", "Antigravity CLI", "OpenAI Codex CLI"] {
            XCTAssertTrue(wizardToolPicker.label.contains(name), name)
        }
        XCTAssertTrue(waitUntil {
            self.renderedText(of: self.element("ap.localAgentWizard.installation")) == "Claude Code is installed."
        }, "the wizard must recognize the existing CLI path")
        XCTAssertFalse(element("ap.localAgentWizard.install").exists)
        XCTAssertTrue(element("ap.localAgentWizard.docs").exists,
                      "the selected Local Agent needs its setup documentation link")
        XCTAssertTrue(renderedText(of: element("ap.localAgentWizard.entitlementNote")).contains("Claude Code enabled"),
                      "the default guided step must explain Claude's subscription login")
        attachScreenshot("processor-local-agent-cost-and-wizard")
    }

    /// W40.fix-processor-settings-fields: each Settings text field is a field of its own, with its placeholder
    /// inside it, not a label alone on its row. The accessibility tree cannot see a border, so the screenshots
    /// are the visual half of this check.
    func testSettingsTextFieldsShowTheirFieldAndPlaceholder() throws {
        openSettings("APIs")
        let settings = app.settingsWindow
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings must come up")
        defer { chooseBackend("Direct API", in: settings) }

        let addKey = settings.popUpButtons["ap.settings.addAPIKey"].firstMatch.exists
            ? settings.popUpButtons["ap.settings.addAPIKey"].firstMatch
            : settings.menuButtons["ap.settings.addAPIKey"].firstMatch
        for _ in 0..<12 where !addKey.isHittable {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -160)
        }
        XCTAssertTrue(addKey.waitForExistence(timeout: 5), settings.debugDescription)
        addKey.click()
        let anthropicItem = app.menuItems["Anthropic"].firstMatch
        XCTAssertTrue(anthropicItem.waitForExistence(timeout: 5))
        anthropicItem.click()
        let editor = settings.sheets.firstMatch
        let anthropicKey = editor.secureTextFields["ap.settings.keyEditor.field"].firstMatch
        XCTAssertTrue(anthropicKey.waitForExistence(timeout: 5), editor.debugDescription)
        XCTAssertEqual(anthropicKey.label, "Anthropic API key")
        XCTAssertEqual(anthropicKey.placeholderValue, "Not set — paste a key",
                       "an empty key field must say it is empty, not read like a stored key")
        editor.buttons["Cancel"].click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        chooseBackend("API Gateway", in: settings)
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        let gatewayFields = ["Gateway URL": "https://…/v1",
                             "Model ID": "The model name the gateway expects",
                             "Display name": "Shown in PDF headers",
                             "Input $/1M tokens": "For the cost estimate",
                             "Output $/1M tokens": "For the cost estimate"]
        for (label, prompt) in gatewayFields {
            let field = settings.textFields[label]
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the \(label) row needs its field")
            XCTAssertEqual(field.placeholderValue, prompt, "\(label) must keep its placeholder inside the field")
            XCTAssertGreaterThanOrEqual(field.frame.width, 200, "\(label) must draw a usable field")
        }
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -450)   // bring the rows into the shot
        attachScreenshot("processor-settings-gateway-fields")

        chooseBackend("Local CLI Agent", in: settings)
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        for label in ["CLI path", "CLI model"] {
            let field = settings.textFields[label]
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the Local CLI \(label) row needs its field")
            XCTAssertTrue((field.placeholderValue ?? "").hasPrefix("Optional"),
                          "the Local CLI \(label) must say it is optional inside the field")
        }
        attachScreenshot("processor-settings-local-cli-fields")
        XCTAssertTrue(app.showSettingsPanel("Output"))
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -2000)   // down to the image-size fields
        attachScreenshot("processor-settings-size-fields")

        XCTAssertTrue(app.showSettingsPanel("Capture"))
        let clientID = settings.textFields["Google client ID"]
        // The relay's fields sit behind Configure… even when credentials are already saved.
        element("ap.settings.driveRelay").click()
        XCTAssertTrue(clientID.waitForExistence(timeout: 5), "the Google client ID needs its field")
        XCTAssertEqual(clientID.placeholderValue, "…apps.googleusercontent.com",
                       "the client-ID placeholder belongs inside its field, not in the label column")
        attachScreenshot("processor-settings-drive-fields")
    }

    func testClearingVisionLanguagesOffersAutoDetection() throws {
        openSettings()
        let settings = app.settingsWindow
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        chooseBackend("Apple Vision (on this Mac)", in: settings)
        defer { chooseBackend("Direct API", in: settings) }

        let languages = settings.textFields["ap.settings.visionLanguages"]
        XCTAssertTrue(languages.waitForExistence(timeout: 5))
        scrollUntilHittable(languages, in: settings)
        languages.click()
        languages.typeKey("a", modifierFlags: .command)
        languages.typeText("fr-FR")
        XCTAssertEqual(languages.value as? String, "fr-FR")
        languages.typeKey("a", modifierFlags: .command)
        languages.typeKey(.delete, modifierFlags: [])
        languages.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(app.showSettingsPanel("Output"))
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(languages.waitForExistence(timeout: 5))
        scrollUntilHittable(languages, in: settings)
        XCTAssertEqual(languages.value as? String, "")
        XCTAssertTrue(languages.placeholderValue?.hasPrefix("Auto-detect") == true)
        attachScreenshot("processor-vision-language-auto")
    }

    /// W40.fix-processor-settings-backend-mismatch: a backend that does not use batch mode or the worker stepper
    /// says so instead of offering them, and transcription-only Apple Vision names a Tagging mode it cannot run.
    func testSettingsShowOnlyWhatTheBackendUses() throws {
        relaunch(extra: ["-segmentationApproach", "local", "-localSegmenterModelID", ""])
        XCTAssertFalse(element("ap.ocr.taggingPicker").exists)
        XCTAssertFalse(element("ap.segmentation.picker").exists)
        openSettings("Processing")
        let settings = app.settingsWindow
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings must come up")
        chooseTagging("Automatic (LLM)", in: settings)
        defer {
            chooseBackend("Direct API", in: settings)
            chooseTagging("Automatic (LLM)", in: settings)
        }

        chooseBackend("Apple Vision (on this Mac)", in: settings)
        let reader = element("ap.settings.readerPicker")
        XCTAssertTrue(waitUntil { renderedText(of: reader).contains("Apple Vision") })
        let languages = element("ap.settings.visionLanguages")
        XCTAssertTrue(languages.exists)
        // The languages sit right under the Reader menu (W49.proc-settings-redesign-core: at the top of Processing).
        scrollUntilHittable(languages, in: settings)
        let visible = settings.scrollViews.firstMatch.frame
        XCTAssertTrue(visible.contains(languages.frame) && visible.contains(reader.frame),
                      "Apple Vision languages should be visible with the Reader menu")
        let conflict = element("ap.settings.visionTaggingConflict")
        XCTAssertTrue(conflict.waitForExistence(timeout: 5), "an LLM Tagging mode must be named beside transcription-only")
        XCTAssertTrue(renderedText(of: element("ap.ocr.reOCRExplanation")).contains("subject tags need a text model"),
                      "the main window's Setup box must say the mode needs a text model: \(renderedText(of: element("ap.ocr.reOCRExplanation")))")
        let useNoTagging = element("ap.settings.visionUseNoTagging")
        scrollUntilHittable(useNoTagging, in: settings)
        attachScreenshot("processor-settings-apple-vision-backend-match")
        useNoTagging.click()
        XCTAssertTrue(waitUntil { !conflict.exists }, "No tagging must clear the conflict line")
        let mode = element("ap.ocr.taggingMode")
        XCTAssertTrue(waitUntil { renderedText(of: mode) == "No tagging" },
                      "the main-window summary follows the preference in Settings")
        // The Setup summary names the mode; its explanation line now appears only when a mode cannot run (4681fcbad).
        XCTAssertTrue(waitUntil {
            let line = element("ap.ocr.reOCRExplanation")
            return !line.exists || !renderedText(of: line).contains("subject tags need a text model")
        }, "the subject-tagging warning clears: \(renderedText(of: element("ap.ocr.reOCRExplanation")))")

        XCTAssertTrue(app.showSettingsPanel("APIs"))
        let batchReason = element("ap.settings.batchModeUnavailable")
        XCTAssertTrue(batchReason.waitForExistence(timeout: 5), "Apple Vision must say batch mode is not used")
        XCTAssertTrue(renderedText(of: batchReason).contains("on this Mac"), renderedText(of: batchReason))
        XCTAssertFalse(element("ap.settings.batchMode").isEnabled, "Apple Vision must not offer batch mode")
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        XCTAssertTrue(renderedText(of: element("ap.settings.ocrWorkersFixed")).contains("performance core"),
                      "Apple Vision's worker row must show the count it uses, not a stepper it ignores")

        chooseBackend("Local CLI Agent", in: settings)
        XCTAssertTrue(app.showSettingsPanel("APIs"))
        XCTAssertTrue(waitUntil { renderedText(of: batchReason).contains("subscription") },
                      "the Local CLI Agent must say batch mode is not used: \(renderedText(of: batchReason))")
        XCTAssertFalse(element("ap.settings.batchMode").isEnabled, "the Local CLI Agent must not offer batch mode")
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        XCTAssertTrue(renderedText(of: element("ap.settings.ocrWorkersFixed")).hasPrefix("1, set by the CLI cap"),
                      "the Local CLI Agent's worker row must match its cap")
        scrollUntilHittable(element("ap.settings.ocrWorkersFixed"), in: settings)
        attachScreenshot("processor-settings-local-cli-backend-match")
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        XCTAssertTrue(renderedText(of: element("ap.settings.costPane")).contains("one page at a time"),
                      "the pacing pane must state the same cap")

        chooseBackend("Direct API", in: settings)
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        XCTAssertTrue(waitUntil { !element("ap.settings.ocrWorkersFixed").exists },
                      "the direct route keeps its worker stepper")
    }

    func testVisionPhotoRetrySetting() throws {
        relaunch(extra: ["-visionPhotoRetry", "NO", "-visionUseLLMJudgment", "NO"])
        openSettings("Processing")
        let settings = app.settingsWindow
        chooseBackend("Apple Vision (on this Mac)", in: settings)
        let languages = element("ap.settings.visionLanguages")
        XCTAssertTrue(languages.waitForExistence(timeout: 5))
        scrollUntilHittable(languages, in: settings)
        let photoRetry = settings.switches["ap.settings.visionPhotoRetry"]
        XCTAssertTrue(photoRetry.waitForExistence(timeout: 5), settings.debugDescription)
        XCTAssertTrue(photoRetry.isHittable, photoRetry.debugDescription)
        attachScreenshot("processor-vision-photo-retry", screenshot: settings.screenshot())

        chooseBackend("Local CLI Agent", in: settings)
        XCTAssertTrue(photoRetry.waitForNonExistence(timeout: 5), "The pilot applies only to Apple Vision")
    }

    private func chooseTagging(_ title: String, in settings: XCUIElement) {
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let picker = settings.descendants(matching: .any)["ap.settings.taggingMode"]
        guard picker.waitForExistence(timeout: 5) else { return XCTFail("Settings needs its Tagging picker") }
        scrollUntilHittable(picker, in: settings)
        picker.click()
        let item = app.menuItems[title]
        guard item.waitForExistence(timeout: 3) else { return XCTFail("the Tagging picker must offer \(title)") }
        XCTAssertFalse(app.menuItems["Copy source file tags"].exists)
        item.click()
    }

    private func scrollUntilHittable(_ target: XCUIElement, in settings: XCUIElement) {
        for _ in 0..<12 where target.exists && !target.isHittable {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -150)
        }
    }

    private func revealWizardControl(_ target: XCUIElement, in scroll: XCUIElement) {
        // Accessibility can report a control as hittable when the fixed footer covers it.
        for _ in 0..<8 where !scroll.frame.contains(target.frame) {
            scroll.scroll(byDeltaX: 0, deltaY: target.frame.minY < scroll.frame.minY ? 140 : -140)
        }
        XCTAssertTrue(target.isHittable && scroll.frame.contains(target.frame), target.debugDescription)
    }

    /// Chooses a reader in the Processing tab's Reader menu by the backend it stands for (W49.proc-settings-redesign-core:
    /// one menu replaced the backend, provider and model pickers). "Direct API" is Gemini's first model.
    private func chooseBackend(_ title: String, in settings: XCUIElement) {
        app.showSettingsPanel("Processing")
        let picker = element("ap.settings.readerPicker")
        guard picker.waitForExistence(timeout: 5) else { return XCTFail("Settings needs its Reader menu") }
        if !picker.isHittable {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 8000)
            scrollUntilHittable(picker, in: settings)
        }
        picker.click()
        let predicate: NSPredicate
        switch title {
        case "Direct API": predicate = NSPredicate(format: "title BEGINSWITH %@", "Gemini · ")
        case "API Gateway": predicate = NSPredicate(format: "title BEGINSWITH %@ OR title ENDSWITH %@ OR title ENDSWITH %@", "Gateway", "(gateway)", "(local server on this Mac)")
        case "Local CLI Agent": predicate = NSPredicate(format: "title ENDSWITH %@", "on its own sign-in")
        default: predicate = NSPredicate(format: "title == %@", title)
        }
        let item = app.menuItems.matching(predicate).firstMatch
        guard item.waitForExistence(timeout: 3) else { return XCTFail("the Reader menu must offer \(title)") }
        item.click()
    }

    /// W40.fix-processor-resume-run-key: Resume Run follows the interrupted run's own backend. A Local Agent run
    /// resumes with no key in the field, even with the direct route selected now; a direct run still waits for its
    /// provider's key and says which one.
    func testInterruptedRunAsksForTheRunsOwnBackendKey() throws {
        relaunch(extra: ["-APUITestPendingRun", "localAgent"])
        let resume = element("ap.ocr.resumeRun")
        XCTAssertTrue(resume.waitForExistence(timeout: 10), "the synthetic Local Agent run must show the Interrupted Run box")
        XCTAssertTrue(resume.isEnabled, "a Local Agent run must not wait for a direct provider's API key")
        XCTAssertTrue(renderedText(of: element("ap.ocr.pendingRunCaption")).contains("No API key is needed"),
                      "the caption must name the run's backend: \(renderedText(of: element("ap.ocr.pendingRunCaption")))")
        attachScreenshot("processor-interrupted-run-local-agent")

        relaunch(extra: ["-APUITestPendingRun", "Anthropic"])
        XCTAssertTrue(resume.waitForExistence(timeout: 10), "the synthetic direct run must show the Interrupted Run box")
        XCTAssertFalse(resume.isEnabled, "a direct run with no key in the field cannot resume")
        let caption = renderedText(of: element("ap.ocr.pendingRunCaption"))
        XCTAssertTrue(caption.contains("Anthropic") && caption.contains("API key"),
                      "the caption must name the run's provider: \(caption)")
    }

    /// W40.fix-processor-compare-count: the Compare Models footer counts every ticked model, and says how many
    /// can run. Headless, no provider has a key, so a ticked model is selected but cannot run.
    func testCompareModelsCountsTickedModelsWithoutKeys() throws {
        app.menuBars.menuBarItems["Tools"].firstMatch.click()
        let openTools = app.menuItems["Open Tools Window"].firstMatch
        XCTAssertTrue(openTools.waitForExistence(timeout: 5), "Tools menu must offer Open Tools Window")
        openTools.click()
        let window = app.windows["Tools"].firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), "the Tools window should open")
        for mode in ["Light", "Dark"] {
            pickAppearance(mode)
            let slug = mode.lowercased()
            let compare = window.buttons["Compare Models…"]
            XCTAssertTrue(compare.waitForExistence(timeout: 5), "Tools must offer Compare Models")
            let hint = "Add the API key for the current route in Settings › APIs."
            XCTAssertTrue(window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                hint, hint)).firstMatch.exists)
            XCTAssertFalse(window.buttons["Test Resolution…"].isEnabled)
            XCTAssertTrue(window.buttons["View History…"].isEnabled)
            attachScreenshot("processor-tools-key-hint-\(slug)")
            compare.click()

            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Compare Models must open its selection sheet")
            let ticked = { sheet.checkBoxes.allElementsBoundByIndex.filter { ($0.value as? Int) == 1 }.count }
            if ticked() == 0 { sheet.checkBoxes.firstMatch.click() }
            let count = ticked()
            XCTAssertGreaterThan(count, 0, "the test needs a ticked model")

            let summary = element("compareModels.selectionSummary")
            XCTAssertTrue(summary.waitForExistence(timeout: 5), "the footer must show the selection summary")
            XCTAssertEqual(renderedText(of: summary), "\(count) model\(count == 1 ? "" : "s") selected, 0 can run",
                           "a ticked model without a key is counted as selected")
            let warning = element("ap.compareModels.missingKeys")
            XCTAssertTrue(warning.waitForExistence(timeout: 5))
            let pixels = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()))
            let contrast = try XCTUnwrap(pixels.contrast(under: warning.frame))
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "The missing-key caption must be readable in \(mode)")
            print("[tools] Compare Models missing-key contrast in \(mode): \(contrast):1")
            attachScreenshot("processor-compare-models-count-\(slug)")
            sheet.buttons["Cancel"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        }
    }

    func testGemmaOfferDisclosesSizeAndCanBeDismissed() {
        relaunch(extra: ["-APUITestGemmaOffer", "-readContainerLabels", "YES"])
        // The offer is for label reading, so it shows on Live Capture only (4681fcbad), not over Process Files.
        XCTAssertFalse(app.buttons["ap.gemma.download"].exists, "Process Files carries no Gemma banner")
        let main = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        guard let live = [main.radioButtons["Live Capture"], main.buttons["Live Capture"]].first(where: { $0.exists })
        else { return XCTFail("Live Capture tab is missing") }
        live.click()

        XCTAssertTrue(app.buttons["ap.gemma.download"].waitForExistence(timeout: 10))
        attachScreenshot("processor-gemma-offer")
        let size = element("ap.gemma.requirements")
        XCTAssertTrue(size.exists)
        let requirements = renderedText(of: size)
        XCTAssertTrue(requirements.contains("8 GB to download"), requirements)
        XCTAssertTrue(requirements.contains("9 GB of memory"), requirements)
        app.buttons["ap.gemma.dismiss"].click()
        XCTAssertFalse(app.buttons["ap.gemma.download"].exists)
    }

    /// W49.proc-managed-local-ocr: Settings › Models offers the measured page readers with their disk and memory
    /// needs before any download, and asks before one starts. The guest has 6 GB, so the run says it has 18.
    func testManagedPageReadersShowNeedsAndAskBeforeDownload() {
        relaunch(extra: ["-APUITestManagedOCR"])
        openSettings("Models")
        app.showIndividualModels()
        let download = app.buttons["ap.managedOCR.download.qwen35-9b"]
        XCTAssertTrue(download.waitForExistence(timeout: 10), "Models offers Qwen3.5 9B to download")
        XCTAssertTrue(app.buttons["ap.managedOCR.download.qwen3vl-8b"].exists, "and Qwen3-VL 8B")
        func shown(_ fragment: String) -> Bool {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", fragment, fragment))
                .firstMatch.exists
        }
        XCTAssertTrue(shown("Qwen3.5 9B (recommended)"), "the recommended reader is marked")
        attachScreenshot("processor-managed-ocr-offer")
        download.click()
        let confirm = app.buttons["Download"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "a download asks first")
        XCTAssertTrue(shown("6 GB download"), "the download size is shown at confirmation")
        XCTAssertTrue(shown("9.1 GB memory in use"), "the memory needs are shown at confirmation")
        attachScreenshot("processor-managed-ocr-confirm")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(download.waitForExistence(timeout: 5), "cancelling the question starts nothing")
    }

    func testLiveLabelCardExplainsAppleVisionFallback() {
        relaunch(extra: ["-APUITestLabelFallback"])

        let fallback = element("ap.container.fallback")
        XCTAssertTrue(fallback.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: fallback).contains("Apple Vision"))
        let missingNumber = element("ap.container.missingNumber")
        XCTAssertTrue(missingNumber.exists)
        XCTAssertTrue(renderedText(of: missingNumber).contains("enter it below"))
        let reviewLater = app.buttons["Review Later"]
        XCTAssertTrue(reviewLater.exists)
        attachScreenshot("processor-label-fallback")
        reviewLater.click()
        XCTAssertFalse(fallback.exists)
    }

    func testLiveCaptureTrainingWarningKeepsPhotosPausedUntilApproved() {
        relaunch(extra: ["-APUITestLiveCaptureTrainingWarning"])

        let notice = element("live.training-warning")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(renderedText(of: notice).contains("Antigravity CLI"))
        let finish = element("live.finish")
        XCTAssertTrue(app.staticTexts["2 photos · 1 group"].exists, "Both received photos should be available in Live Capture")
        XCTAssertTrue(finish.exists)
        XCTAssertFalse(finish.isEnabled, "Queued photos should not have started OCR")
        app.buttons["Check Settings again"].click()
        XCTAssertTrue(notice.exists, "The same route should still require a decision after rechecking")
        XCTAssertFalse(finish.isEnabled)
        attachScreenshot("live-capture-training-warning")

        element("live.training-cancel").click()
        let review = element("live.training-review")
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertFalse(finish.isEnabled, "Cancel must leave OCR paused")
        review.click()
        element("live.training-continue").click()
        XCTAssertTrue(finish.isEnabled, "Approval must start OCR for the already received photos")
        XCTAssertFalse(notice.exists)
    }

    func testFinishPreparationCanBeCancelled() throws {
        relaunch(extra: ["-APUITestLiveCaptureFinishingScrim"])

        let progress = element("live.finishing-throbber")
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        let start = element("live.start")
        XCTAssertTrue(start.exists, "the underlying controls must stay visible")
        XCTAssertFalse(start.isEnabled, "the protected controls must also be disabled for keyboard and accessibility")
        let cancel = element("live.cancel-finish")
        XCTAssertTrue(cancel.exists && cancel.isEnabled && cancel.isHittable,
                      "Finish preparation must leave its own Cancel reachable")
        attachScreenshot("processor-live-capture-finish-preparation")
        cancel.click()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        XCTAssertFalse(progress.exists)
        let notice = element("live.finish-notice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        let noticeText = (notice.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? notice.label
        XCTAssertTrue(noticeText.contains("Finish cancelled"), "unexpected notice text: \(noticeText)")
    }

    /// W40.fix-processor-visual-polish: the name prompt takes typing at once (as an alert it opened with the focus on
    /// Cancel and no caret in the field). Since W46.settings-layers the prompt is New Project's; Escape writes nothing.
    func testNewProjectTakesTheNameWithoutAClick() throws {
        openSettings("General")
        openScopeDisclosure()
        let save = app.buttons["New project…"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "Settings must offer New project")
        save.click()
        let field = element("ap.nameSheet.field")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "New project must open the name sheet")
        Thread.sleep(forTimeInterval: 0.5)   // the sheet focuses its field one run-loop turn after it appears
        app.typeText("Box 12")
        XCTAssertEqual(field.value as? String, "Box 12", "the name field must hold the caret when the sheet opens")
        attachScreenshot("processor-new-project-sheet")
        app.typeKey(.escape, modifierFlags: [])
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "Escape must cancel the sheet")
    }

    func testGeneralInterviewOpensAtFirstStart() throws {
        relaunch(extra: ["-APUITestGeneralInterview"])
        let wizard = element("ap.advisor")
        XCTAssertTrue(wizard.waitForExistence(timeout: 10))
        XCTAssertTrue(mentioned("Setup Wizard"))
        XCTAssertFalse(element("ap.quickStart.cloudStorage").exists)
        XCTAssertFalse(mentioned("Finder-tag archives"))
        for control in ["measure", "language", "script", "verticalText", "diplomaticSpelling", "pages"] {
            XCTAssertTrue(element("ap.advisor." + control).exists, control)
        }
        attachScreenshot("processor-first-launch-materials")
        element("ap.advisor.cancel").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.sheets.firstMatch.exists, "Skipping the wizard should leave no onboarding sheets")
    }

    func testWizardCountsPhotosAndPDFPagesThroughSubfolders() throws {
        let nested = inputDirectory.appendingPathComponent("Box 1/Folder 1", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAAD0lEQVR4nGP4jwYYRrYAAID5/wEokJxdAAAAAElFTkSuQmCC"))
        try png.write(to: inputDirectory.appendingPathComponent("photo.png"))
        let pdf = nested.appendingPathComponent("letter.pdf")
        var page = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &page, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 80, y: 220, width: 180, height: 20))
            context.endPDFPage()
        }
        context.closePDF()
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader"])
        app.advanceAdvisor(to: "measure")
        let measure = element("ap.advisor.measure")
        XCTAssertTrue(measure.waitForExistence(timeout: 10))
        app.sheets.firstMatch.radioButtons["Percentage"].click()
        let sampleSize = element("ap.advisor.sampleSize")
        sampleSize.click()
        sampleSize.typeKey("a", modifierFlags: .command)
        sampleSize.typeText("50")
        measure.click()
        app.selectPathInOpenPanel(inputDirectory, button: "Measure")
        let count = element("ap.advisor.pages")
        XCTAssertTrue(waitUntil(30) {
            self.renderedText(of: count) == "3" && measure.exists && measure.isEnabled
        }, "Count every page even when a sample contains no recognizable writing")
        XCTAssertTrue(mentioned("Sample: 2 pages"))
        attachScreenshot("processor-wizard-nested-folder")
        element("ap.advisor.cancel").click()
        XCTAssertTrue(measure.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: inputDirectory.appendingPathComponent("photo.png")), png)
    }

    func testWizardStopsCollectionMeasurementAndRestoresNavigation() throws {
        // A longer PDF lets the test stop real Vision work through the normal Choose Folder panel.
        let pdf = inputDirectory.appendingPathComponent("measurement-sample.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 720, height: 1000)
        let context = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &bounds, nil))
        for index in 1...96 {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for row in 0..<28 {
                let line = "Page \(index) · Record \(row) of the processing rehearsal"
                (line as NSString).draw(at: CGPoint(x: 72, y: 920 - row * 28), withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)
                ])
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()

        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader"])
        app.advanceAdvisor(to: "measure")
        let sample = element("ap.advisor.sampleSize")
        sample.click()
        sample.typeKey("a", modifierFlags: .command)
        sample.typeText("96")
        element("ap.advisor.measure").click()
        app.selectPathInOpenPanel(inputDirectory, button: "Measure")
        let stop = element("ap.advisor.stopMeasurement")
        let next = element("ap.advisor.next")
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        XCTAssertFalse(next.isEnabled)
        stop.click()
        XCTAssertTrue(waitUntil(3) { next.isEnabled && sample.isEnabled && !stop.exists },
                      "Stop should give page editing and navigation back while the request drains")
        XCTAssertFalse(mentioned("Sample: 96 pages"), "Stopping discards the partial mix")
        attachScreenshot("processor-wizard-after-stop")
        next.click()
        XCTAssertTrue(element("ap.advisor.hours").waitForExistence(timeout: 5))
    }

    func testWizardComparesAndSelectsReadingPlansForMixedPages() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR"])
        app.advanceAdvisor(to: "measure")
        element("ap.advisor.kind.handwritten").click()
        element("ap.advisor.kind.typewritten").click()
        app.advanceAdvisor(to: "hours")
        let sheet = app.sheets.firstMatch
        let scroll = sheet.scrollViews.firstMatch
        let hours = element("ap.advisor.hours")
        hours.click()
        hours.typeKey("a", modifierFlags: .command)
        hours.typeText("24")
        let disk = sheet.radioButtons["32 GB"]
        revealWizardControl(disk, in: scroll)
        disk.click()
        app.advanceAdvisor(to: "summary")
        let plans = sheet.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ap.advisor.readingPlan."))
        XCTAssertTrue(plans.firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(plans.count, 2, "Mixed pages should show more than one plan within the limits")
        XCTAssertLessThanOrEqual(plans.count, 5)
        XCTAssertTrue(element("ap.advisor.readingPlanRoutingNote").exists,
                      "Per-kind plans say their accuracy assumes correct page-kind routing")
        let mixed = plans.matching(NSPredicate(format: "label CONTAINS %@", "Uncertain, unclassified or PDF pages")).firstMatch
        revealWizardControl(mixed, in: scroll)
        XCTAssertTrue(mixed.isHittable)
        mixed.click()
        let recommendation = element("ap.advisor.liveRecommendation")
        let selected = renderedText(of: recommendation)
        for kind in ["Typewritten", "Handwritten", "Uncertain, unclassified or PDF pages"] {
            XCTAssertTrue(selected.contains(kind), selected)
        }
        attachScreenshot("processor-wizard-reading-plans")
        element("ap.advisor.next").click()
        XCTAssertTrue(waitUntil { self.renderedText(of: recommendation).contains("Uncertain, unclassified or PDF pages") },
                      "The next step should retain the selected reading plan")
    }

    private func showWizardDownloads() -> XCUIElement {
        app.showSetupRecommendations()
        let local = element("ap.quickStart.choice.higherAccuracyMac")
        scrollUntilHittable(local, in: app.sheets.firstMatch)
        local.click()
        element("ap.advisor.next").click()
        let slider = element("ap.models.budget")
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        scrollUntilHittable(slider, in: app.sheets.firstMatch)
        return slider
    }

    func testWizardFinishStartsLocalDownloadInProcessFiles() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR",
                         "-APUITestManagedDownloadDiskSpace"])
        let slider = showWizardDownloads()
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).click()
        element("ap.advisor.next").click()
        let finish = element("ap.features.save")
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: element("ap.features.downloadSummary")).contains("Download about "))
        XCTAssertFalse(element("ap.ocr.modelProgress").exists)
        attachScreenshot("processor-wizard-download-review")
        finish.click()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 5))
        let progress = element("ap.ocr.modelProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: progress).contains("Qwen3-VL 8B"))
        let first = renderedText(of: progress)
        XCTAssertTrue(waitUntil(10) {
            let text = self.renderedText(of: progress)
            return text != first && text.contains("%") && text.contains("GB left")
        })
        attachScreenshot("processor-wizard-live-download")
        openSettings("Models")
        let settingsProgress = element("ap.models.progress")
        XCTAssertTrue(settingsProgress.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: settingsProgress).contains("Qwen3-VL 8B"))
        XCTAssertTrue(app.settingsWindow.staticTexts["32 GB"].exists)
        app.showIndividualModels()
        XCTAssertTrue(element("ap.managedOCR.cancel.qwen3vl-8b").waitForExistence(timeout: 5))
    }

    func testWizardAllLocalModelsRecommendQwen9ForMixedPages() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR"])
        app.advanceAdvisor(to: "measure")
        let hand = element("ap.advisor.kind.handwritten")
        XCTAssertTrue(hand.waitForExistence(timeout: 8))
        hand.click()
        element("ap.advisor.kind.typewritten").click()
        app.advanceAdvisor(to: "hours")
        let hours = element("ap.advisor.hours")
        hours.click()
        hours.typeKey("a", modifierFlags: .command)
        hours.typeText("24")
        app.advanceAdvisor(to: "summary")
        let local = element("ap.quickStart.choice.higherAccuracyMac")
        revealWizardControl(local, in: app.sheets.firstMatch.scrollViews.firstMatch)
        local.click()
        element("ap.advisor.next").click()
        let slider = element("ap.models.budget")
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).click()
        let chosen = element("ap.advisor.liveRecommendation")
        XCTAssertTrue(waitUntil { self.renderedText(of: chosen).contains("Qwen3.5 9B") })
        element("ap.advisor.next").click()
        let finish = element("ap.features.save")
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertFalse(element("ap.features.reader").exists)
        XCTAssertFalse(element("ap.features.localModels").exists)
        XCTAssertFalse(chosen.exists)
        attachScreenshot("processor-wizard-32gb-summary")
        element("ap.features.downloadLater").click()
        finish.click()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: element("ap.ocr.readerSummary")).contains("Qwen3.5 9B"))
        XCTAssertTrue(element("ap.ocr.advisor").exists)
    }

    func testWizardRecommendationFollowsDraftBeforeFeatures() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR"])
        let sheet = app.sheets.firstMatch
        let strip = element("ap.advisor.liveRecommendation")
        let next = element("ap.advisor.next")
        let back = element("ap.advisor.back")
        let scroll = sheet.scrollViews.firstMatch
        func summary() -> String { renderedText(of: strip) }
        func edit(_ field: XCUIElement, _ value: String) {
            field.click()
            field.typeKey("a", modifierFlags: .command)
            if value.isEmpty { field.typeKey(.delete, modifierFlags: []) }
            else { field.typeText(value) }
        }
        func checkStep(_ marker: XCUIElement, screenshot: String) {
            XCTAssertTrue(marker.waitForExistence(timeout: 5))
            XCTAssertTrue(strip.isHittable)
            XCTAssertGreaterThan(strip.frame.minY, marker.frame.minY)
            attachScreenshot("wizard-live-" + screenshot)
        }

        XCTAssertTrue(element("ap.advisor.verticalText").waitForExistence(timeout: 8))
        XCTAssertFalse(element("ap.advisor.pages").exists)
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        checkStep(element("ap.advisor.verticalText"), screenshot: "1-writing")
        let startYear = sheet.textFields["Start year"]
        revealWizardControl(startYear, in: scroll)
        edit(startYear, "1700")
        let languagePicker = element("ap.advisor.language")
        revealWizardControl(languagePicker, in: scroll)
        languagePicker.click()
        let languageSearch = element("ap.advisor.language.search")
        XCTAssertTrue(languageSearch.waitForExistence(timeout: 5))
        languageSearch.typeText("German")
        element("ap.advisor.language.de").click()
        element("ap.advisor.language.done").click()
        revealWizardControl(startYear, in: scroll)
        edit(startYear, "")

        let scriptPicker = element("ap.advisor.script")
        revealWizardControl(scriptPicker, in: scroll)
        scriptPicker.click()
        let scriptSearch = element("ap.advisor.script.search")
        XCTAssertTrue(scriptSearch.waitForExistence(timeout: 5))
        scriptSearch.typeText("Arabic")
        let arabic = element("ap.advisor.script.arabic")
        XCTAssertTrue(arabic.waitForExistence(timeout: 5))
        arabic.click()
        element("ap.advisor.script.done").click()
        revealWizardControl(scriptPicker, in: scroll)
        scriptPicker.click()
        XCTAssertTrue(scriptSearch.waitForExistence(timeout: 5))
        edit(scriptSearch, "Arabic")
        XCTAssertTrue(arabic.waitForExistence(timeout: 5))
        arabic.click()
        element("ap.advisor.script.done").click()
        app.advanceAdvisor(to: "pages")
        let pages = element("ap.advisor.pages")
        let initial = summary()
        XCTAssertTrue(initial.contains("Estimated reading accuracy") && initial.contains("0% weekly") && initial.contains("$0"), initial)
        edit(pages, "1500")
        XCTAssertTrue(waitUntil { summary() != initial }, "The estimate must change before leaving the page field")
        edit(pages, "1000")
        XCTAssertTrue(waitUntil { summary() == initial })
        element("ap.advisor.kind.handwritten").click()
        let typed = element("ap.advisor.kind.typewritten")
        revealWizardControl(typed, in: scroll)
        typed.click()
        checkStep(pages, screenshot: "1-materials")

        app.advanceAdvisor(to: "hours")
        app.sliders["ap.advisor.hoursSlider"].adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue(waitUntil { summary() != initial })
        edit(element("ap.advisor.hours"), "24")
        edit(element("ap.advisor.weeklyPlanLimit"), "12")
        XCTAssertTrue(waitUntil { summary().contains("Weekly limit 12%") })
        let subscriptionEstimate = element("ap.advisor.subscriptionEstimate")
        let entryTier = renderedText(of: subscriptionEstimate)
        let highTier = element("ap.advisor.subscriptionTier.high")
        revealWizardControl(highTier, in: scroll)
        highTier.click()
        XCTAssertTrue(waitUntil { self.renderedText(of: subscriptionEstimate) != entryTier })
        XCTAssertTrue(renderedText(of: subscriptionEstimate).contains("at 12%"))
        XCTAssertTrue(waitUntil { summary().contains("Estimated processing time & cost") })
        checkStep(element("ap.advisor.hours"), screenshot: "2-limits")
        let beforeStorage = summary()

        app.advanceAdvisor(to: "summary")
        checkStep(element("ap.advisor.summary"), screenshot: "3-reader")
        XCTAssertEqual(summary(), beforeStorage)
        XCTAssertFalse(mentioned("Compare your current connections"))
        let subscription = element("ap.quickStart.choice.subscription")
        revealWizardControl(subscription, in: scroll)
        subscription.click()
        XCTAssertTrue(waitUntil { summary().contains("AI subscription (rough estimate)") && summary().contains("% weekly")
            && summary().contains("(assumed allowance)") }, summary())
        next.click()
        element("ap.quickStart.subscription").click()
        app.menuItems["Antigravity CLI"].click()
        // The agy estimate comes from the measured app-request row (W46.p24-wizard-estimate-receipts); its weekly
        // share rests on the assumed plan allowance, which the figure says.
        XCTAssertTrue(waitUntil { summary().contains("Antigravity CLI")
            && summary().contains("% weekly (assumed allowance)") }, summary())
        back.click()
        let higherAccuracy = element("ap.quickStart.choice.higherAccuracyMac")
        revealWizardControl(higherAccuracy, in: scroll)
        higherAccuracy.click()
        next.click()
        let slider = element("ap.models.budget")
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        revealWizardControl(slider, in: scroll)
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { summary().contains("Time unknown") && !next.isEnabled })
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { summary().contains("Qwen3.5 9B") })
        checkStep(slider, screenshot: "4-storage")

        let atFullStorage = summary()
        XCTAssertEqual(element("ap.models.reading").label, "Read text from pages")
        XCTAssertEqual(element("ap.models.breaks").label, "Find where documents start")
        let alternatives = element("ap.models.alternatives")
        revealWizardControl(alternatives, in: scroll)
        XCTAssertTrue(sheet.staticTexts["Read handwriting or try another reader on a photo"].exists)
        XCTAssertEqual(checkboxValue(alternatives), 1)
        alternatives.click()
        XCTAssertTrue(waitUntil { summary() != atFullStorage })
        alternatives.click()
        XCTAssertTrue(waitUntil { summary() == atFullStorage })
        next.click()
        let dating = element("ap.features.dating")
        XCTAssertTrue(dating.waitForExistence(timeout: 5))
        XCTAssertFalse(strip.exists)
        attachScreenshot("wizard-live-5-features")
        back.click()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil { summary() == atFullStorage })
        back.click()
        XCTAssertTrue(element("ap.advisor.summary").waitForExistence(timeout: 5))
        back.click()
        let lessTime = sheet.radioButtons["Less time"]
        XCTAssertTrue(lessTime.waitForExistence(timeout: 5))
        lessTime.click()
        XCTAssertTrue(waitUntil { summary() != atFullStorage })
        app.openAdvancedAdvisor()
        XCTAssertFalse(strip.exists)
        element("ap.advisor.basic").click()
        XCTAssertTrue(waitUntil { summary().contains("Estimated processing time & cost") })
        element("ap.advisor.cancel").click()
    }

    func testWizardRecommendationRespondsToCashAndSubscriptionLimits() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR",
                         "-APUITestClaudePlan", "-APUITestStandInKey", "Gemini"])
        let strip = element("ap.advisor.liveRecommendation")
        func summary() -> String { renderedText(of: strip) }
        func edit(_ field: XCUIElement, _ value: String) {
            field.click()
            field.typeKey("a", modifierFlags: .command)
            if value.isEmpty { field.typeKey(.delete, modifierFlags: []) }
            else { field.typeText(value) }
        }

        XCTAssertTrue(strip.waitForExistence(timeout: 8))
        app.advanceAdvisor(to: "hours")
        // Give a downloaded reader enough time to fit when subscriptions are off.
        edit(element("ap.advisor.hours"), "24")
        let cash = element("ap.advisor.budget")
        let weekly = element("ap.advisor.weeklyPlanLimit")
        edit(cash, "0")
        XCTAssertTrue(waitUntil { summary().contains("AI subscription (rough estimate)") && summary().contains("$0") },
                      summary())
        edit(weekly, "0")
        XCTAssertTrue(waitUntil { summary().contains("this Mac") && summary().contains("$0") }, summary())
        let freeLocal = summary()
        edit(cash, "50")
        XCTAssertTrue(waitUntil { summary().contains("Gemini") && !summary().contains(" · $0 · ") }, summary())
        edit(cash, "0")
        XCTAssertTrue(waitUntil { summary() == freeLocal })
        edit(weekly, "")
        XCTAssertTrue(waitUntil { summary().contains("AI subscription (rough estimate)") }, summary())
        edit(weekly, "0")
        let sheet = app.sheets.firstMatch
        sheet.radioButtons["None"].click()
        sheet.radioButtons["Less time"].click()
        // The privacy switch heads the Limits page, scrolled out of view by the fields above.
        let staysOnMac = element("ap.advisor.staysOnMac")
        revealWizardControl(staysOnMac, in: sheet.scrollViews.firstMatch)
        staysOnMac.click()
        app.advanceAdvisor(to: "summary")
        XCTAssertTrue(element("ap.quickStart.choice.fastFree").label.contains("Recommended"))
        XCTAssertFalse(element("ap.quickStart.choice.subscription").isEnabled)
        XCTAssertFalse(element("ap.quickStart.choice.cloudAPI").isEnabled)
        XCTAssertTrue(element("ap.quickStart.privacy").exists)
        element("ap.advisor.next").click()
        XCTAssertTrue(sheet.staticTexts["The built-in reader is ready to use."].waitForExistence(timeout: 5))
        element("ap.advisor.cancel").click()
    }

    func testGeneralHidesSetupCardAndAdvancedOpensProcessingOptions() {
        let card = element("ap.ocr.advisor")
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        openSettings("General")
        let toggle = element("ap.settings.hideSetupWizardCard")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(element("ap.settings.setupQuestions").exists)
        toggle.click()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        openSettings("Advanced")
        XCTAssertFalse(toggle.exists)

        for (entry, control) in [("openBatchSettings", "ap.advisor.weeklyPlanLimit"),
                                 ("openStageModels", "ap.advisor.stage.reading"),
                                 ("openRangeCharts", "ap.sheet.range.reading.chart")] {
            let button = element("ap.settings." + entry)
            XCTAssertTrue(button.isHittable)
            button.click()
            XCTAssertTrue(element(control).waitForExistence(timeout: 10), entry)
            XCTAssertFalse(element("ap.advisor.progress").exists)
            XCTAssertFalse(element("ap.advisor.basic").exists)
            attachScreenshot("processor-advanced-" + entry)
            element("ap.advisor.cancel").click()
            XCTAssertTrue(element(control).waitForNonExistence(timeout: 5))
        }
        openSettings("General")
        toggle.click()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
    }

    func testWizardReportsOfflineDownloadInProcessFiles() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR",
                         "-APUITestOfflineDownload"])
        _ = showWizardDownloads()
        element("ap.advisor.next").click()
        let finish = element("ap.features.save")
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.click()
        let failure = element("ap.ocr.modelProgress.failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: failure).contains("offline"))
        XCTAssertFalse(element("ap.ocr.modelProgress").exists)
    }

    func testWizardCanDeferLocalDownloads() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR"])
        _ = showWizardDownloads()
        element("ap.advisor.next").click()
        let later = element("ap.features.downloadLater")
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        later.click()
        element("ap.features.save").click()
        XCTAssertTrue(later.waitForNonExistence(timeout: 5))
        XCTAssertFalse(element("ap.ocr.modelProgress").exists)
        openSettings("Models")
        XCTAssertTrue(element("ap.models.download").waitForExistence(timeout: 5))
        XCTAssertTrue(element("ap.models.download").isEnabled)
    }

    func testWizardSkipFeaturesStillStartsPlannedModels() {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR"])
        _ = showWizardDownloads()
        element("ap.advisor.next").click()
        let skip = element("ap.features.skip")
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.click()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5))
        let progress = element("ap.ocr.modelProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: progress).contains("Qwen3-VL 8B"))
        let layout = element("ap.ocr.modelProgress.layout")
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: layout).contains("MB left"))
        attachScreenshot("processor-wizard-concurrent-downloads")
        openSettings("Models")
        app.showIndividualModels()
        XCTAssertTrue(element("ap.managedOCR.cancel.qwen3vl-8b").waitForExistence(timeout: 5))
        XCTAssertTrue(element("ap.managedSegmenter.cancel").exists)
    }

    func testWizardWritingAndDownloadBudget() throws {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader", "-APUITestManagedOCR"])
        let vertical = element("ap.advisor.verticalText")
        XCTAssertTrue(vertical.waitForExistence(timeout: 8))
        scrollUntilHittable(vertical, in: app.sheets.firstMatch)
        vertical.click()
        XCTAssertFalse(element("ap.advisor.verticalWarning").exists)
        let slider = showWizardDownloads()
        let download = element("ap.models.download")
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { download.exists && !download.isEnabled })
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        XCTAssertTrue(waitUntil { download.isEnabled })
        for control in ["folder", "reading", "breaks", "labels", "dates", "newspapers"] {
            XCTAssertTrue(element("ap.models." + control).exists, control)
        }
        attachScreenshot("processor-wizard-local-models")
        element("ap.advisor.back").click()
        XCTAssertTrue(element("ap.advisor.summary").waitForExistence(timeout: 5))
        element("ap.advisor.back").click()
        XCTAssertTrue(element("ap.advisor.hours").waitForExistence(timeout: 5))
        element("ap.advisor.back").click()
        XCTAssertTrue(element("ap.advisor.measure").waitForExistence(timeout: 5))
        element("ap.advisor.back").click()
        XCTAssertTrue(vertical.waitForExistence(timeout: 5))
        XCTAssertEqual(checkboxValue(vertical), 1)
        element("ap.advisor.cancel").click()
    }

    func testSubscriptionThroughFeatureChoicesAndReopen() throws {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader"])
        app.showSetupRecommendations()
        let subscription = element("ap.quickStart.choice.subscription")
        XCTAssertTrue(subscription.waitForExistence(timeout: 8))
        scrollUntilHittable(subscription, in: app.sheets.firstMatch)
        subscription.click()
        element("ap.advisor.next").click()
        let sheet = app.sheets.firstMatch
        let picker = sheet.popUpButtons["ap.quickStart.subscription"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let content = sheet.scrollViews.firstMatch
        revealWizardControl(picker, in: content)
        picker.click()
        XCTAssertTrue(app.menuItems["Antigravity CLI"].waitForExistence(timeout: 5),
                      "The subscription menu must open and offer Antigravity CLI")
        app.menuItems["ChatGPT (Codex CLI)"].click()
        XCTAssertTrue(waitUntil { self.renderedText(of: picker).contains("Codex") })
        attachScreenshot("processor-onboarding-subscription")
        element("ap.advisor.next").click()
        let finish = element("ap.features.save")
        XCTAssertTrue(finish.waitForExistence(timeout: 8))
        let grouping = element("ap.features.grouping")
        let dating = element("ap.features.dating")
        let naming = element("ap.features.naming")
        for option in [grouping, dating, naming] { XCTAssertEqual(checkboxValue(option), 1) }
        XCTAssertFalse(element("ap.features.tagging").exists)
        XCTAssertFalse(element("ap.features.rotation").exists)
        attachScreenshot("processor-onboarding-features")
        finish.click()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: element("ap.ocr.readerSummary")).contains("Codex"))
        XCTAssertTrue(renderedText(of: element("ap.ocr.taggingMode")).contains("Automatic"))
        openSettings("General")
        let setup = element("ap.settings.setupQuestions")
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        XCTAssertFalse(element("ap.settings.featureChoices").exists)
        setup.click()
        XCTAssertTrue(element("ap.advisor.verticalText").waitForExistence(timeout: 5))
        app.showSetupRecommendations()
        scrollUntilHittable(subscription, in: app.sheets.firstMatch)
        subscription.click()
        element("ap.advisor.next").click()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: picker).contains("Codex"))
        element("ap.advisor.next").click()
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        for option in [grouping, dating, naming] { XCTAssertEqual(checkboxValue(option), 1) }
        revealWizardControl(grouping, in: content)
        grouping.click()
        XCTAssertEqual(checkboxValue(grouping), 0)
        XCTAssertEqual(checkboxValue(dating), 1)
        element("ap.features.skip").click()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: element("ap.ocr.taggingMode")).contains("Automatic"))
        XCTAssertEqual(renderedText(of: element("ap.ocr.dating")), "On")
        openSettings("Processing")
        let settings = app.settingsWindow
        chooseTagging("No tagging", in: settings)
        XCTAssertEqual(renderedText(of: element("ap.ocr.dating")), "On")
        chooseTagging("Manual (human)", in: settings)
        XCTAssertEqual(renderedText(of: element("ap.ocr.dating")), "On")
        chooseTagging("Automatic (LLM)", in: settings)
        let settingsDating = element("ap.settings.dating")
        scrollUntilHittable(settingsDating, in: settings)
        settingsDating.click()
        XCTAssertTrue(waitUntil { self.renderedText(of: self.element("ap.ocr.dating")) == "Off" })
        XCTAssertTrue(renderedText(of: element("ap.ocr.taggingMode")).contains("Automatic"))
        attachScreenshot("processor-independent-dating-settings")
    }

    func testSetupWizardDetectsAndVerifiesAllThreeSubscriptionCLIs() throws {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestFreshReader"],
                 environment: try subscriptionCLIFixtureEnvironment())
        app.showSetupRecommendations()
        let subscription = element("ap.quickStart.choice.subscription")
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(subscription.waitForExistence(timeout: 8))
        scrollUntilHittable(subscription, in: sheet)
        subscription.click()
        element("ap.advisor.next").click()
        let picker = sheet.popUpButtons["ap.quickStart.subscription"]

        for (menu, name) in [("Claude Code", "Claude Code"), ("ChatGPT (Codex CLI)", "OpenAI Codex CLI"),
                             ("Antigravity CLI", "Antigravity CLI")] {
            let content = sheet.scrollViews.firstMatch
            for _ in 0..<8 where !content.frame.contains(picker.frame) {
                content.scroll(byDeltaX: 0, deltaY: -120)
            }
            XCTAssertTrue(picker.isHittable)
            picker.click()
            XCTAssertTrue(app.menuItems[menu].waitForExistence(timeout: 5))
            app.menuItems[menu].click()
            let installation = element("ap.quickStart.subscriptionInstallation")
            XCTAssertTrue(waitUntil { self.renderedText(of: installation) == "\(name) is installed." })
            let setup = element("ap.quickStart.subscriptionSetup")
            for _ in 0..<8 where !content.frame.contains(setup.frame) {
                content.scroll(byDeltaX: 0, deltaY: -100)
            }
            XCTAssertTrue(setup.isHittable, name)
            setup.click()

            assertInstalledSubscriptionWizard(name)
            if name == "Antigravity CLI" {
                let googleSignIn = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                               "sign in with your Google account", "sign in with your Google account")
                XCTAssertTrue(app.staticTexts.matching(googleSignIn).firstMatch.exists)
                let claudeWarning = "If Claude Code uses an API key, it bills that key."
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@",
                                                                     claudeWarning, claudeWarning)).firstMatch.exists)
                attachScreenshot("processor-installed-gemini-setup")
            }
            let done = element("ap.localAgentWizard.done")
            done.click()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        }
    }

    func testSubscriptionsGuidedSetupHidesInstallForAllThreeSubscriptionCLIs() throws {
        relaunch(extra: ["-APUITestLocalAgent"], environment: try subscriptionCLIFixtureEnvironment())
        openSettings("Subscriptions")
        for name in ["Claude Code", "OpenAI Codex CLI", "Antigravity CLI"] {
            let picker = element("ap.settings.localAgentToolPicker")
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            picker.click()
            XCTAssertTrue(app.menuItems[name].waitForExistence(timeout: 5))
            app.menuItems[name].click()
            element("ap.settings.localAgentGuidedSetup").click()
            assertInstalledSubscriptionWizard(name)
            let done = element("ap.localAgentWizard.done")
            done.click()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        }
        relaunch(extra: ["-APUITestLocalAgent"], environment: ["APUITestLocalAgentScript": ""])
        openSettings("Subscriptions")
        element("ap.settings.localAgentGuidedSetup").click()
        let install = element("ap.localAgentWizard.install")
        XCTAssertTrue(install.waitForExistence(timeout: 8))
        XCTAssertTrue(install.label.contains("Install Claude Code"))
    }

    private func assertInstalledSubscriptionWizard(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let installation = element("ap.localAgentWizard.installation")
        XCTAssertTrue(waitUntil { self.renderedText(of: installation) == "\(name) is installed." }, name, file: file, line: line)
        XCTAssertFalse(element("ap.localAgentWizard.install").exists, name, file: file, line: line)
        let verify = element("ap.localAgentWizard.verify")
        XCTAssertTrue(verify.isEnabled, name, file: file, line: line)
        verify.click()
        let verification = element("ap.localAgentWizard.verification")
        XCTAssertTrue(waitUntil { self.renderedText(of: verification) == "\(name) is installed and signed in." },
                      "\(name): \(renderedText(of: verification))", file: file, line: line)
        XCTAssertFalse(element("ap.localAgentWizard.install").exists, name, file: file, line: line)
    }

    private func subscriptionCLIFixtureEnvironment() throws -> [String: String] {
        let script = try XCTUnwrap(Bundle(for: ProcessorUITests.self).url(forResource: "localagent-fake-cli", withExtension: "sh"))
        return ["APUITestLocalAgentScript": try String(contentsOf: script, encoding: .utf8)]
    }

    func testSidebarOpensOneCollectionSetupWizard() throws {
        // Scene activation reloads the output preference after the test fixture initializes the view.
        relaunch(extra: ["-APUITestFreshReader", "-outputDirectory", outputDirectory.path])
        let wizard = element("ap.ocr.advisor")
        XCTAssertTrue(wizard.waitForExistence(timeout: 8))
        XCTAssertTrue(wizard.isHittable)
        XCTAssertFalse(element("ap.ocr.preset").exists)
        attachScreenshot("processor-onboarding-sidebar")
        wizard.click()
        let back = element("ap.advisor.back")
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        let title = "Collection “\(outputDirectory.lastPathComponent)”"
        XCTAssertTrue(app.sheets.firstMatch.staticTexts[title].waitForExistence(timeout: 5),
                      "The sidebar wizard must target the current output folder")
        back.click()
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        XCTAssertFalse(element("ap.features.save").exists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputDirectory.appendingPathComponent(".archivesuite/collection-settings.json").path))
    }

    func testFreshSetupDoesNotOptInToTagging() throws {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestManagedOCR", "-APUITestFreshReader"])
        XCTAssertTrue(element("ap.advisor.verticalText").waitForExistence(timeout: 10))
        let tagging = element("ap.ocr.taggingMode")
        XCTAssertTrue(tagging.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: tagging).contains("No tagging"))
        attachScreenshot("processor-first-run-summary")
    }

    /// Exercise the real confirmation boundary but never start a download in the guest.
    func testFirstRunLocalDownloadsRequireConfirmation() throws {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestManagedOCR", "-APUITestFreshReader"])
        let slider = showWizardDownloads()
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        let download = element("ap.models.download")
        XCTAssertTrue(waitUntil { download.exists && download.isEnabled })
        scrollUntilHittable(download, in: app.sheets.firstMatch)
        download.click()
        let confirm = app.buttons["Download"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        attachScreenshot("processor-first-run-download-confirmation")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(download.isEnabled)
        element("ap.advisor.cancel").click()
        XCTAssertTrue(download.waitForNonExistence(timeout: 5))
        openSettings("Models")
        app.showIndividualModels()
        for id in ["qwen35-9b", "qwen3vl-8b", "lightonocr3-4b", "ovisocr3"] {
            XCTAssertTrue(element("ap.managedOCR.download." + id).exists, id)
            XCTAssertFalse(element("ap.managedOCR.cancel." + id).exists, id)
        }
    }

    func testFirstRunSkipDownloadsNothingAndServerIsInAdvanced() throws {
        relaunch(extra: ["-APUITestGeneralInterview", "-APUITestManagedOCR", "-APUITestFreshReader"])
        let wizard = element("ap.advisor")
        XCTAssertTrue(wizard.waitForExistence(timeout: 10))
        let readerSummary = renderedText(of: element("ap.ocr.readerSummary"))
        _ = showWizardDownloads()
        attachScreenshot("processor-first-run-skip-local")
        element("ap.advisor.cancel").click()
        XCTAssertTrue(wizard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(renderedText(of: element("ap.ocr.readerSummary")), readerSummary)

        openSettings("Models")
        app.showIndividualModels()
        XCTAssertTrue(app.buttons["ap.managedOCR.download.qwen35-9b"].waitForExistence(timeout: 10),
                      "Skip starts no download")
        XCTAssertFalse(app.buttons["ap.managedOCR.cancel.qwen35-9b"].exists)

        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let tagging = element("ap.settings.taggingMode")
        XCTAssertTrue(tagging.waitForExistence(timeout: 5))
        XCTAssertTrue(renderedText(of: tagging).contains("No tagging"),
                      "Skip leaves tagging off: \(renderedText(of: tagging))")

        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        let local = element("ap.settings.localModel")
        let gateway = element("ap.settings.gateway.disclosure")
        XCTAssertTrue(gateway.waitForExistence(timeout: 5), "Advanced has the custom gateway & local server group")
        if !local.exists { gateway.click() }
        XCTAssertTrue(local.waitForExistence(timeout: 5), "Advanced has the switch for a model server on this Mac")
        let wasOn = checkboxValue(local) == 1
        if !wasOn { local.click() }
        XCTAssertTrue(element("ap.settings.localModelFill").waitForExistence(timeout: 5),
                      "and with it the server controls: the preset and Check server")
        XCTAssertTrue(app.buttons["Check server"].firstMatch.exists)
        attachScreenshot("processor-advanced-own-server")
        if !wasOn { local.click() }
    }

    /// Any element whose label or value contains `fragment`: a plain-style button can fold its texts into its label.
    private func mentioned(_ fragment: String) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", fragment, fragment))
            .firstMatch.exists
    }

    private func checkboxValue(_ element: XCUIElement) -> Int? {
        (element.value as? NSNumber)?.intValue ?? Int(element.value as? String ?? "")
    }

    func testAdvisorWizardKeepsRangeInAdvanced() {
        relaunch(extra: ["-APUITestManagedOCR"])
        openSettings("General")
        openScopeDisclosure()
        let answer = app.buttons["Answer…"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        answer.click()
        let sheet = app.sheets.firstMatch
        let range = sheet.radioButtons["Range"]
        func checkStep(_ control: String, _ name: String) {
            XCTAssertTrue(element("ap.advisor.\(control)").waitForExistence(timeout: 10))
            LayoutGuard.waitUntilSettled(sheet)
            XCTAssertFalse(range.exists)
            XCTAssertFalse(element("ap.advisor.batchLimit").exists)
            XCTAssertFalse(element("ap.advisor.override.reading").exists)
            attachScreenshot("processor-wizard-\(name)")
        }

        checkStep("verticalText", "1-dates-languages-and-scripts")
        XCTAssertTrue(element("ap.advisor.diplomaticSpelling").exists)
        XCTAssertFalse(element("ap.advisor.measure").exists)
        app.advanceAdvisor(to: "measure")
        checkStep("measure", "1-material")
        XCTAssertTrue(element("ap.advisor.mix").exists)
        XCTAssertFalse(element("ap.advisor.apply").exists)
        element("ap.advisor.kind.handwritten").click()
        XCTAssertFalse(element("ap.advisor.verticalText").exists)
        XCTAssertTrue(element("ap.advisor.pages").exists)
        XCTAssertTrue(sheet.staticTexts["Estimated pages"].exists)
        XCTAssertTrue(element("ap.advisor.back").exists)
        app.advanceAdvisor(to: "hours")
        checkStep("preference", "2-limits")
        XCTAssertTrue(element("ap.advisor.budget").isEnabled)
        let weekly = element("ap.advisor.weeklyPlanLimit")
        XCTAssertTrue(weekly.isEnabled)
        weekly.click()
        weekly.typeText("101")
        XCTAssertTrue(waitUntil { !self.element("ap.advisor.next").isEnabled })
        weekly.typeKey("a", modifierFlags: [.command])
        weekly.typeText("25")
        app.advanceAdvisor(to: "summary")
        checkStep("summary", "3-recommendation")
        XCTAssertFalse(mentioned("Compare your current connections"))
        XCTAssertFalse(element("ap.models.budget").exists)
        let local = element("ap.quickStart.choice.higherAccuracyMac")
        scrollUntilHittable(local, in: sheet)
        local.click()
        element("ap.advisor.next").click()
        XCTAssertTrue(element("ap.models.budget").waitForExistence(timeout: 5))
        XCTAssertTrue(element("ap.models.folder").exists)
        attachScreenshot("processor-wizard-4-storage")
        element("ap.advisor.next").click()
        XCTAssertTrue(element("ap.features.dating").waitForExistence(timeout: 5))
        XCTAssertTrue(element("ap.features.grouping").exists)
        XCTAssertTrue(element("ap.advisor.back").exists)
        element("ap.advisor.back").click()
        XCTAssertTrue(element("ap.models.budget").waitForExistence(timeout: 5))
        element("ap.advisor.back").click()
        XCTAssertTrue(element("ap.advisor.summary").waitForExistence(timeout: 5))
        XCTAssertFalse(element("ap.advisor.apply").exists)
        element("ap.advisor.back").click()
        XCTAssertTrue(element("ap.advisor.hours").waitForExistence(timeout: 5))
        XCTAssertEqual(renderedText(of: weekly), "25")

        app.openAdvancedAdvisor()
        XCTAssertTrue(element("ap.advisor.batchLimit").waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.radioButtons["Lower cost"].exists)
        XCTAssertFalse(mentioned("within 1 pt"))
        range.click()
        XCTAssertTrue(element("ap.sheet.range.reading.chart").waitForExistence(timeout: 5))
        LayoutGuard.waitUntilSettled(sheet)
        attachScreenshot("processor-wizard-advanced-range")
        element("ap.advisor.basic").click()
        XCTAssertTrue(range.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("ap.advisor.hours").waitForExistence(timeout: 5))
        XCTAssertFalse(element("ap.advisor.summary").exists)
        element("ap.advisor.cancel").click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(answer.exists, "Cancel leaves the collection unanswered")
    }

    func testCollectionInterviewWaitsForPickerIntake() throws {
        let first = scratchRoot.appendingPathComponent("First collection", isDirectory: true)
        let second = scratchRoot.appendingPathComponent("Second collection", isDirectory: true)
        for folder in [first, second] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let input = inputDirectory.appendingPathComponent("scratch.png")
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAAD0lEQVR4nGP4jwYYRrYAAID5/wEokJxdAAAAAElFTkSuQmCC"))
        try png.write(to: input)
        relaunch(extra: ["-APUITestCollectionInterview"])
        let dismiss = element("ap.advisor.cancel")

        chooseCollection(first)
        XCTAssertTrue(app.staticTexts[first.lastPathComponent].waitForExistence(timeout: 5))
        XCTAssertFalse(dismiss.exists, "Choosing an empty destination must leave the file picker available.")

        app.buttons["Add Files…"].click()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("ap.ocr.dropZone").exists)
        XCTAssertFalse(dismiss.exists, "Cancel must leave the destination eligible for the first successful intake.")

        addCollectionInput(input)
        // W52.ux-processor-calm: dropping/adding files never auto-pops SettingsAdvisorSheet;
        // the file-aware Advisor opens on demand from Processing ▸ Setup Wizard….
        XCTAssertFalse(dismiss.exists, "Adding files must not auto-pop the Advisor sheet.")
        app.menuBars.menuBarItems["Processing"].firstMatch.click()
        let advisorMenuItem = app.menuItems["Setup Wizard…"].firstMatch
        XCTAssertTrue(advisorMenuItem.waitForExistence(timeout: 5), "Processing menu must offer Setup Wizard…")
        advisorMenuItem.click()
        XCTAssertTrue(app.staticTexts["Collection “First collection”"].waitForExistence(timeout: 10))
        attachScreenshot("processor-collection-picker-intake")
        element("ap.advisor.cancel").click()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.appendingPathComponent(".archivesuite").path))

        chooseCollection(second)
        XCTAssertFalse(dismiss.exists, "Switching collections must not auto-pop the Advisor sheet.")
        app.menuBars.menuBarItems["Processing"].firstMatch.click()
        XCTAssertTrue(advisorMenuItem.waitForExistence(timeout: 5))
        advisorMenuItem.click()
        XCTAssertTrue(app.staticTexts["Collection “Second collection”"].waitForExistence(timeout: 10),
                      "The queued files are available to the new destination via Processing ▸ Setup Wizard….")
        element("ap.advisor.cancel").click()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))

        chooseCollection(first)
        XCTAssertTrue(app.staticTexts[first.lastPathComponent].waitForExistence(timeout: 5))
        addCollectionInput(input)
        XCTAssertFalse(dismiss.exists, "Additional files must not auto-pop the Advisor sheet.")
    }

    func testCollectionInterviewUsesDroppedFilesAndKeepsSavedAnswers() throws {
        // The scratch PDF enters through the DropReceiver's normal URL callback path.
        let flags = ["-APUITestCollectionInterview", "-APUITestSyntheticMultiPagePDF",
                     "-outputDirectory", outputDirectory.path]
        relaunch(extra: flags)
        let save = element("ap.advisor.save")
        XCTAssertTrue(element("ap.ocr.reOCRExplanation").waitForExistence(timeout: 10))
        XCTAssertFalse(element("ap.advisor.cancel").exists, "First drop must not auto-pop the Advisor sheet.")
        app.menuBars.menuBarItems["Processing"].firstMatch.click()
        let advisorMenuItem = app.menuItems["Setup Wizard…"].firstMatch
        XCTAssertTrue(advisorMenuItem.waitForExistence(timeout: 5))
        advisorMenuItem.click()
        app.openAdvancedAdvisor()
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Collection “OUT”"].exists)
        let limit = element("ap.advisor.batchLimit")
        scrollUntilHittable(limit, in: app.sheets.firstMatch)
        limit.click()
        let unlimited = app.menuItems["No limit"]
        XCTAssertTrue(unlimited.waitForExistence(timeout: 5))
        unlimited.click()
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        let settings = outputDirectory.appendingPathComponent(".archivesuite/collection-settings.json")
        let saved = try Data(contentsOf: settings)

        relaunch(extra: flags)
        XCTAssertTrue(element("ap.ocr.reOCRExplanation").waitForExistence(timeout: 10))
        XCTAssertFalse(element("ap.advisor.cancel").exists, "A later intake must keep the saved answers and never auto-pop the sheet.")
        XCTAssertEqual(try Data(contentsOf: settings), saved)
        openSettings("General")
        let answer = app.buttons["Answer again…"]
        if !answer.exists { app.expandScopeDisclosure() }
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        answer.click()
        app.openAdvancedAdvisor()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertEqual(limit.value as? String, "No limit")
    }

    /// W49.proc-run-queue-verify (S-081, S-082): a waiting batch is saved, comes back paused after a quit and relaunch,
    /// and Resume Queue starts it: it moves into the file list.
    func testSavedQueueComesBackPausedAndResumeQueueStartsIt() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAAD0lEQVR4nGP4jwYYRrYAAID5/wEokJxdAAAAAElFTkSuQmCC"))
        let page = inputDirectory.appendingPathComponent("queued-page.png")
        try png.write(to: page)
        relaunch(extra: ["-APUITestQueuedPath", page.path])
        XCTAssertTrue(element("ap.runQueue.bar").waitForExistence(timeout: 10), "the queued batch is shown")
        // W49.proc-run-queue-windows: each window saves its own `processing_queue-<id>.json`.
        let state = scratchRoot.appendingPathComponent("state")
        func savedQueues() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: state.path)) ?? [])
                .filter { $0.hasPrefix("processing_queue-") && $0.hasSuffix(".json") }
        }
        let original = savedQueues()
        XCTAssertEqual(original.count, 1, "the queue is saved")

        // W49.proc-s121-verify: a readable but unwritable scratch state folder permits restore but blocks the save.
        let warning = element("ap.runQueue.saveWarning")
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: state.path)[.posixPermissions])
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: state.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: state.path) }
            relaunch()
            XCTAssertTrue(warning.waitForExistence(timeout: 10), "Process Files reports the failed queue save")
            XCTAssertTrue(renderedText(of: warning).contains("Couldn’t save the processing queue"))
            XCTAssertEqual(savedQueues(), original, "the old saved queue remains in the state folder")
            attachScreenshot("processor-queue-save-warning")
        }

        relaunch()
        XCTAssertTrue(element("ap.runQueue.bar").waitForExistence(timeout: 10), "the saved queue comes back")
        XCTAssertFalse(warning.exists, "a successful save clears the warning")
        XCTAssertEqual(savedQueues().count, 1, "the reopened window saves the restored queue in its own file only")
        let note = element("ap.runQueue.note")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        let noteText = (note.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? note.label
        XCTAssertTrue(noteText.contains("Saved when Archive Processor last quit"),
                      "the reopened queue says it is paused: \(noteText)")
        attachScreenshot("processor-queue-reopened")
        let toggle = element("ap.runQueue.pauseToggle")
        XCTAssertTrue(toggle.exists, "a reopened queue offers Resume Queue")
        XCTAssertTrue([toggle.label, toggle.title, toggle.value as? String ?? ""].contains("Resume Queue"),
                      "the toggle reads Resume Queue: \(toggle.label)")
        toggle.click()
        let started = element("ap.runQueue.bar").waitForNonExistence(timeout: 10)
        if !started { attachScreenshot("processor-queue-not-resumed") }
        XCTAssertTrue(started, "Resume Queue starts the batch; the bar says: "
                      + (note.exists ? "\(note.label) | \(note.value as? String ?? "")" : "no note")
                      + "; toggle: \(toggle.exists ? toggle.label : "gone")")
        // The batch's file replaces the empty drop zone (and, with this launch's settings, its run may start at once).
        let gone = element("ap.ocr.dropZone").waitForNonExistence(timeout: 10)
        attachScreenshot("processor-queue-resumed")
        XCTAssertTrue(gone, "the batch's file is listed in place of the drop zone")
        XCTAssertEqual(savedQueues(), [], "an empty queue is not saved, and the restored file is gone")
    }

    func testCollectionAdvisorCanSaveAndApplyDefaultsAfterFolderTreeIntake() throws {
        let tree = inputDirectory.appendingPathComponent("Letters", isDirectory: true)
        let nested = tree.appendingPathComponent("Box 1/Folder 1", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAAD0lEQVR4nGP4jwYYRrYAAID5/wEokJxdAAAAAElFTkSuQmCC"))
        for page in 1...40 {
            try png.write(to: nested.appendingPathComponent("page-\(page).png"))
        }
        func openAdvisor(in folder: URL) {
            // Use the normal drop callback with a scratch folder. The VM cannot reliably drag Finder files.
            relaunch(extra: ["-APUITestCollectionInterview", "-APUITestDroppedPath", tree.path,
                             "-outputDirectory", folder.path], outputFolder: folder)
            let readFolders = app.buttons["Preserve Folder Tree"]
            XCTAssertTrue(readFolders.waitForExistence(timeout: 5))
            readFolders.click()
            XCTAssertTrue(readFolders.waitForNonExistence(timeout: 5))
            // The drop no longer opens the Advisor by itself (4681fcbad): it is in Processing ▸.
            app.menuBars.menuBarItems["Processing"].firstMatch.click()
            app.menuItems["Setup Wizard…"].firstMatch.click()
            let title = "Collection “\(folder.lastPathComponent)”"
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        }

        openAdvisor(in: outputDirectory)
        let save = element("ap.advisor.save")
        let apply = element("ap.advisor.apply")
        app.advanceAdvisor(to: "measure")
        XCTAssertTrue(app.buttons["Measure added files"].exists)
        attachScreenshot("processor-folder-tree-advisor")
        app.openAdvancedAdvisor()
        XCTAssertTrue(save.isEnabled && apply.isEnabled)
        save.click()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        let settingsPath = ".archivesuite/collection-settings.json"
        XCTAssertFalse(try Data(contentsOf: outputDirectory.appendingPathComponent(settingsPath)).isEmpty)

        let second = scratchRoot.appendingPathComponent("Second collection", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        openAdvisor(in: second)
        app.openAdvancedAdvisor()
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertTrue(save.isEnabled && apply.isEnabled)
        apply.click()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 5))
        XCTAssertFalse(try Data(contentsOf: second.appendingPathComponent(settingsPath)).isEmpty)
    }

    /// Scrolls Settings down until `element` is in the accessibility tree; a Form leaves rows below the fold out.
    private func revealInSettings(_ element: XCUIElement) {
        let pane = app.settingsWindow.scrollViews.firstMatch
        for _ in 0..<25 where !(element.exists && element.isHittable) { pane.scroll(byDeltaX: 0, deltaY: -200) }
    }

    private func expandAdvancedSection(_ id: String) {
        let button = app.settingsWindow.descendants(matching: .any)[id].firstMatch
        revealInSettings(button)
        XCTAssertTrue(button.exists, "Advanced has \(id)")
        if "\(button.value ?? "")" != "expanded" { button.click() }
        XCTAssertTrue(waitUntil { "\(button.value ?? "")" == "expanded" }, "\(id) opens")
    }

    /// Cost Estimate keeps two lines; its notes are behind Show breakdown (4681fcbad).
    private func showCostBreakdown() {
        let toggle = element("ap.ocr.costBreakdownToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Cost Estimate offers its breakdown")
        if toggle.label == "Show breakdown" { toggle.click() }
    }

    /// Scope is collapsed until a collection is customized (4681fcbad); its rows hold the collection's questions.
    private func openScopeDisclosure() {
        if !app.buttons["New project…"].exists { app.expandScopeDisclosure() }
    }

    private func chooseCollection(_ folder: URL) {
        app.typeKey("o", modifierFlags: [.command, .shift])
        app.selectPathInOpenPanel(folder, button: "Select Output Folder")
    }

    private func addCollectionInput(_ file: URL) {
        app.buttons["Add Files…"].click()
        app.selectPathInOpenPanel(file, button: "Open")
    }

    /// Settings opens the collection wizard on dates, languages and scripts. Cancelling an Advanced edit saves nothing.
    func testCollectionInterviewOpensFromSettings() throws {
        openSettings("General")
        openScopeDisclosure()
        let answer = app.buttons["Answer…"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10), "a collection with no answers must offer the interview")
        answer.click()
        XCTAssertTrue(element("ap.advisor.verticalText").waitForExistence(timeout: 10))
        app.advanceAdvisor(to: "measure")
        let measure = app.sheets.firstMatch.buttons["ap.advisor.measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 10), "The materials page offers measurement")
        XCTAssertEqual(measure.label, "Measure files or folder…")
        XCTAssertTrue(measure.isEnabled)
        attachScreenshot("processor-collection-interview")
        app.openAdvancedAdvisor()
        let save = element("ap.advisor.save")
        if !save.waitForExistence(timeout: 10) { attachScreenshot("processor-collection-interview-missing") }
        XCTAssertTrue(save.exists, "the collection interview must open")
        let limit = element("ap.advisor.batchLimit")
        scrollUntilHittable(limit, in: app.sheets.firstMatch)
        XCTAssertTrue(limit.isHittable)
        limit.click()
        let unlimited = app.menuItems["No limit"]
        XCTAssertTrue(unlimited.waitForExistence(timeout: 5))
        unlimited.click()
        XCTAssertEqual(limit.value as? String, "No limit")
        attachScreenshot("processor-collection-interview-no-limit")
        element("ap.advisor.cancel").click()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "Cancel must close the Advisor")
        XCTAssertTrue(app.buttons["Answer…"].exists, "a skipped interview leaves the collection without answers")
    }

    /// W46.settings-interviews: a new project is asked about its material as soon as it is named.
    func testNewProjectAsksAboutItsMaterial() throws {
        openSettings("General")
        openScopeDisclosure()
        let newProject = app.buttons["New project…"]
        XCTAssertTrue(newProject.waitForExistence(timeout: 10), "Settings must offer New project")
        newProject.click()
        let field = element("ap.nameSheet.field")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "New project must open the name sheet")
        Thread.sleep(forTimeInterval: 0.5)
        app.typeText("Letters\r")
        let dismiss = element("ap.advisor.cancel")
        if !dismiss.waitForExistence(timeout: 10) { attachScreenshot("processor-project-interview-missing") }
        XCTAssertTrue(dismiss.exists, "the new project's interview must open after the name sheet")
        XCTAssertTrue(app.staticTexts["Project “Letters”"].exists, "the interview must name the project")
        attachScreenshot("processor-project-interview")
        dismiss.click()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: dismiss)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "Cancel must close the Advisor")
    }

    /// W40.fix-processor-visual-polish: the Files header with Add Files… stays put when the list scrolls.
    func testFilesHeaderStaysAboveTheScrolledList() throws {
        relaunch(extra: ["-APUITestSyntheticVolume"])
        let add = app.buttons["Add Files…"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the Files header must offer Add Files…")
        let before = add.frame.minY
        for list in app.windows.firstMatch.scrollViews.allElementsBoundByIndex {
            list.scroll(byDeltaX: 0, deltaY: -40000)
        }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(add.isHittable, "Add Files… must stay in reach with the list scrolled to its end")
        XCTAssertEqual(add.frame.minY, before, accuracy: 1, "the Files header must not scroll with the list")
        attachScreenshot("processor-files-header-pinned")
    }

    func testEmptyPaneClearNamesCountAndConfirmsSummaryLoss() throws {
        relaunch(extra: ["-APUITestLiveCaptureEmptyPaneClear"])

        let clear = element("live.clear")
        XCTAssertTrue(clear.waitForExistence(timeout: 10), "the emptied pane must offer its abandonment action")
        XCTAssertEqual(clear.label, "Discard 3 processed documents + 1 Box/Folder marker",
                       "the button must count documents separately from the staged Box marker")

        // W40.fix-processor-live-emptied-mixed: the fixture's summary reports an unfiled segment and the
        // server is stopped, so the pane must show a warning (not the success check) and must not tell the
        // user to shoot on the phone as if the server were running.
        XCTAssertTrue(element("live.summary-warning").exists, "a partial finish must draw the warning icon")
        XCTAssertFalse(element("live.summary-done").exists, "a partial finish must not draw the success check")
        let next = element("live.summary-next")
        XCTAssertTrue(next.exists, "the emptied pane must say what to do next")
        XCTAssertTrue(renderedText(of: next).hasPrefix("Start the server"),
                      "with the server stopped, the hint must start from starting it")
        attachScreenshot("processor-live-emptied-partial-finish")

        clear.click()
        let confirmation = app.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "Clear must ask before dropping processed work")
        let message = confirmation.staticTexts.element(boundBy: 1)
        XCTAssertTrue(message.exists, "the confirmation must include explanatory copy")
        let copy = renderedText(of: message)
        XCTAssertTrue(copy.contains("finish summary") && copy.contains("which segments did not file"),
                      "the confirmation must say that the partial-finish record goes with Clear")
        XCTAssertTrue(copy.contains("Processed PDFs remain") && copy.contains("no longer offered for filing"),
                      "the confirmation must explain which recoverable output survives")
        attachScreenshot("processor-live-clear-confirmation")

        let cancel = element("live.clear-cancel")
        XCTAssertTrue(cancel.exists, "the confirmation must offer a clear Cancel action")
        cancel.click()
        XCTAssertTrue(clear.exists, "Cancel must leave the processed work and its label in place")

        clear.click()
        let discard = element("live.clear-confirm")
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.click()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: clear)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed,
                       "confirming must clear the session roster")
    }

    func testLiveCaptureModeAppliesOnlyToNextSessionAfterFirstPhoto() throws {
        let relay = scratchRoot.appendingPathComponent("mode-relay")
        let backup = scratchRoot.appendingPathComponent("mode-backup")
        relaunch(extra: ["-useAppleVision", "YES", "-visionUseLLMJudgment", "NO",
                         "-useGateway", "NO", "-useLocalAgent", "NO", "-readContainerLabels", "NO"],
                 environment: [
                    "ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path,
                    "LIVECAPTURE_AUTOSTART": "1",
                    "LIVECAPTURE_TRANSPORT": "fileRelay",
                    "LIVECAPTURE_RELAYDIR": relay.path
                 ])
        let picker = element("live.mode-picker")
        let active = element("live.active-mode")
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(picker.isHittable, "the mode must be visible without scrolling before shooting")
        XCTAssertFalse(active.exists, "starting the receiver doesn't set the session's mode")

        func selectMode(_ title: String) {
            picker.click()
            let option = app.menuItems[title]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.click()
            XCTAssertEqual(picker.value as? String, title)
        }
        selectMode("Process live")
        selectMode("Stage for later")
        attachScreenshot("live-capture-mode-before-shooting")

        let relaySession = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: relay, includingPropertiesForKeys: nil)
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("_epoch.json").path) })
        let epoch = try JSONDecoder().decode([String: String].self,
                                             from: Data(contentsOf: relaySession.appendingPathComponent("_epoch.json")))
        let token = try XCTUnwrap(epoch["token"])
        let sessionEpoch = try XCTUnwrap(epoch["epoch"])
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [:]))
        // Send scratch photos through the real offline receiver. The sidecar commits each JPEG.
        func sendPhoto(_ seq: Int) throws {
            let stem = "mode-test__\(seq)"
            try jpeg.write(to: relaySession.appendingPathComponent(stem + ".jpg"), options: .atomic)
            let metadata = ["kind": "photo", "token": token, "epoch": sessionEpoch,
                            "group": "mode-test", "seq": String(seq), "type": "document"]
            try JSONEncoder().encode(metadata)
                .write(to: relaySession.appendingPathComponent(stem + ".json"), options: .atomic)
        }
        try sendPhoto(0)
        XCTAssertTrue(app.buttons["Process 1 →"].waitForExistence(timeout: 10))
        XCTAssertEqual(renderedText(of: active), "This session: Stage for later")
        XCTAssertEqual(picker.label, "Next session")
        selectMode("Process live")
        try sendPhoto(1)
        XCTAssertTrue(app.buttons["Process 2 →"].waitForExistence(timeout: 10))
        XCTAssertEqual(renderedText(of: active), "This session: Stage for later")
        XCTAssertFalse(element("live.session-route").exists, "staging never activates a model route")
        XCTAssertFalse(element("live.finish").exists)
        let sessionFolder = backup.appendingPathComponent(sessionEpoch)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionFolder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sessionFolder.appendingPathComponent("_processed").path),
                       "neither capture nor the next-mode change starts the live processing pipeline")
        attachScreenshot("live-capture-mode-next-session")

        element("live.clear").click()
        XCTAssertTrue(active.waitForNonExistence(timeout: 10))
        XCTAssertEqual(picker.label, "When capturing")
        XCTAssertEqual(picker.value as? String, "Process live")
        XCTAssertFalse(element("live.session-route").exists, "clearing into the saved mode doesn't activate processing")
        selectMode("Stage for later")
    }

    func testLiveCaptureTagCardShowsEditablePhoneDate() throws {
        try checkLiveCaptureDateFiling(entered: "Mar 1961", stored: "1961-03")
    }

    func testLiveCaptureTagCardFilesHistoricalInterval() throws {
        try checkLiveCaptureDateFiling(entered: "44 BC..14 CE", stored: "-43..14",
                                       screenshot: "live-capture-historical-interval")
    }

    private func checkLiveCaptureDateFiling(entered: String, stored: String, screenshot: String? = nil) throws {
        let relay = scratchRoot.appendingPathComponent("date-relay")
        let backup = scratchRoot.appendingPathComponent("date-backup")
        relaunch(extra: ["-liveProcessingMode", "live", "-useAppleVision", "YES", "-visionUseLLMJudgment", "NO",
                         "-useGateway", "NO", "-useLocalAgent", "NO", "-taggingModeRaw", "none",
                         "-rotationModeRaw", "off", "-reviewRotation", "NO", "-mergeDocuments", "NO"],
                 environment: [
                    "ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path,
                    "LIVECAPTURE_AUTOSTART": "1",
                    "LIVECAPTURE_TRANSPORT": "fileRelay",
                    "LIVECAPTURE_RELAYDIR": relay.path,
                    "LIVECAPTURE_TESTOUT": outputDirectory.path
                 ])
        var epochFile: URL?
        XCTAssertTrue(waitUntil(10) {
            let sessions = try? FileManager.default.contentsOfDirectory(at: relay, includingPropertiesForKeys: nil)
            epochFile = sessions?.map { $0.appendingPathComponent("_epoch.json") }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            return epochFile != nil
        }, "the offline receiver must publish its epoch before the phone can send a segment")
        let publishedEpoch = try XCTUnwrap(epochFile)
        let relaySession = publishedEpoch.deletingLastPathComponent()
        let epoch = try JSONDecoder().decode([String: String].self,
                                             from: Data(contentsOf: publishedEpoch))
        let credentials = ["token": try XCTUnwrap(epoch["token"]), "epoch": try XCTUnwrap(epoch["epoch"])]
        func send(_ name: String, _ fields: [String: String]) throws {
            try JSONEncoder().encode(credentials.merging(fields) { current, _ in current })
                .write(to: relaySession.appendingPathComponent(name), options: .atomic)
        }
        let image = NSImage(size: NSSize(width: 160, height: 120), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("February 1961" as NSString).draw(at: NSPoint(x: 10, y: 50),
                                               withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
            return true
        }
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [:]))
        try jpeg.write(to: relaySession.appendingPathComponent("date-test__0.jpg"), options: .atomic)
        try send("date-test__0.json", ["kind": "photo", "group": "date-test", "seq": "0", "type": "document"])
        try send("date-test.segment.json", ["kind": "segment-complete", "group": "date-test", "seqs": "0",
                                            "year": "1961", "month": "2", "quality": "Q2"])
        let sender = UUID().uuidString.lowercased()
        try send("_phone.\(sender).status.json", ["kind": "phone-status", "sender": sender, "pending": "0", "rev": "1"])

        let date = app.textFields["ap.date.own"]
        let save = app.buttons["Save ▸"]
        XCTAssertTrue(waitUntil(15) { date.exists && date.value as? String == "Feb 1961" })
        XCTAssertFalse(element("ap.date.own.reads").exists)
        attachScreenshot("live-capture-phone-date")

        func replaceDate(with text: String) {
            date.click()
            date.typeKey("a", modifierFlags: .command)
            date.typeText(text)
        }
        replaceDate(with: "1960s")
        XCTAssertTrue(element("ap.date.own.unreadable").exists)
        XCTAssertFalse(save.isEnabled)
        replaceDate(with: "12 Mar 1961")
        XCTAssertTrue(renderedText(of: element("ap.date.own.dayWarning")).contains("the day is not kept"))
        XCTAssertTrue(save.isEnabled)
        replaceDate(with: "1961")
        XCTAssertEqual(date.value as? String, "1961")
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(element("ap.date.own.dayWarning").exists)
        XCTAssertFalse(element("ap.date.own.reads").exists)
        replaceDate(with: entered)
        XCTAssertEqual(date.value as? String, entered)
        XCTAssertFalse(element("ap.date.own.unreadable").exists)
        XCTAssertTrue(save.isEnabled)
        if let screenshot { attachScreenshot(screenshot) }
        save.click()

        let finish = element("live.finish")
        XCTAssertTrue(waitUntil(30) { finish.exists && finish.isEnabled && finish.label.contains("(1)") })
        finish.click()
        let finalize = app.buttons["Finalize & move files"]
        XCTAssertTrue(finalize.waitForExistence(timeout: 10))
        let name = app.textFields["Collection name"]
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Date card scratch")
        finalize.click()

        func companion() -> URL? {
            let files = FileManager.default.enumerator(at: outputDirectory, includingPropertiesForKeys: nil)
            return files?.compactMap { $0 as? URL }.first { $0.lastPathComponent.hasSuffix(".pdf.archivesuite.json") }
        }
        XCTAssertTrue(waitUntil(30) { companion() != nil })
        let data = try Data(contentsOf: XCTUnwrap(companion()))
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fileFields = record["fileFields"] as? [String: Any]
        XCTAssertEqual((fileFields?["quality"] as? [String: Any])?["value"] as? Int, 2)
        let documents = record["documents"] as? [[String: Any]]
        let fields = documents?.first?["fields"] as? [String: Any]
        let storedDate = (fields?["documentDate"] as? [String: Any])?["value"] as? [String: Any]
        XCTAssertEqual(storedDate?["date"] as? String, stored)
    }

    func testLiveCaptureLabelReviewsShowUprightPreviewsAndRecoverSavedFields() throws {
        let relay = scratchRoot.appendingPathComponent("label-relay")
        let backup = scratchRoot.appendingPathComponent("label-backup")
        let arguments = ["-liveProcessingMode", "live", "-APUITestLocalAgent", "-APUITestLiveCaptureLabelReader",
                         "-useAppleVision", "NO", "-useGateway", "NO", "-readContainerLabels", "YES",
                         "-taggingModeRaw", "none", "-rotationModeRaw", "off", "-macItemFields", "NO"]
        let environment = ["ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path, "LIVECAPTURE_AUTOSTART": "1",
                           "LIVECAPTURE_TRANSPORT": "fileRelay", "LIVECAPTURE_RELAYDIR": relay.path,
                           "LIVECAPTURE_TESTOUT": outputDirectory.path]
        relaunch(extra: arguments, environment: environment)

        var epochFile: URL?
        XCTAssertTrue(waitUntil(10) {
            let sessions = try? FileManager.default.contentsOfDirectory(at: relay, includingPropertiesForKeys: nil)
            epochFile = sessions?.map { $0.appendingPathComponent("_epoch.json") }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            return epochFile != nil
        })
        let epochURL = try XCTUnwrap(epochFile)
        let relaySession = epochURL.deletingLastPathComponent()
        let epoch = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: epochURL))
        let token = try XCTUnwrap(epoch["token"])
        let sessionID = try XCTUnwrap(epoch["epoch"])
        let sessionFolder = backup.appendingPathComponent(sessionID)

        func sendMarker(_ type: String, number: String) throws -> Data {
            let text = "\(type.uppercased()) NO. \(number)"
            // This landscape original carries a sideways label. A clockwise preview turn puts its
            // blue header above the text, which can be checked in the rendered screenshots.
            let image = NSImage(size: NSSize(width: 340, height: 240), flipped: false) { rect in
                NSColor.white.setFill()
                rect.fill()
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: 217, yBy: 22)
                transform.rotate(byDegrees: 90)
                transform.concat()
                NSColor.systemBlue.setFill()
                NSRect(x: 0, y: 130, width: 190, height: 25).fill()
                (text as NSString).draw(at: NSPoint(x: 0, y: 88),
                                        withAttributes: [.font: NSFont.boldSystemFont(ofSize: 24)])
                NSGraphicsContext.restoreGraphicsState()
                return true
            }
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let jpeg = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [:]))
            try jpeg.write(to: relaySession.appendingPathComponent("\(type)-review__0.jpg"), options: .atomic)
            let metadata = ["kind": "photo", "token": token, "epoch": sessionID, "group": "\(type)-review",
                            "seq": "0", "type": type]
            try JSONEncoder().encode(metadata)
                .write(to: relaySession.appendingPathComponent("\(type)-review__0.json"), options: .atomic)
            return jpeg
        }

        let preview = element("ap.container.preview")
        func expectPreview(_ degrees: String) {
            let expected = "Label photo, \(degrees)° clockwise"
            if !waitUntil(10, { preview.exists && preview.label == expected }) {
                attachScreenshot("live-capture-label-preview-unexpected")
                XCTFail("Expected '\(expected)', saw '\(preview.exists ? preview.label : "no preview")'")
            }
        }
        func save(_ button: XCUIElement, field: XCUIElement, value: String) {
            field.click()
            field.typeKey("a", modifierFlags: .command)
            field.typeText(value)
            button.click()
            XCTAssertTrue(button.waitForNonExistence(timeout: 10))
        }

        let box = try sendMarker("box", number: "17")
        let boxSave = app.buttons["Save Box Label"]
        XCTAssertTrue(boxSave.waitForExistence(timeout: 30))
        expectPreview("90")
        let boxNumber = app.textFields["ap.container.container"]
        XCTAssertEqual(boxNumber.value as? String, "Box 17")
        XCTAssertTrue(app.buttons["Review Later"].exists)
        attachScreenshot("live-capture-box-label-upright")
        app.buttons["Turn Left"].click()
        expectPreview("0")
        attachScreenshot("live-capture-box-label-sideways")
        app.buttons["Turn Right"].click()
        expectPreview("90")
        save(boxSave, field: boxNumber, value: "Box 18")

        let folder = try sendMarker("folder", number: "A")
        let folderSave = app.buttons["Save Folder Label"]
        XCTAssertTrue(folderSave.waitForExistence(timeout: 30))
        expectPreview("90")
        relaunch(extra: arguments, environment: environment)
        XCTAssertTrue(folderSave.waitForExistence(timeout: 20), "an unresolved label reopens after a restart")
        expectPreview("90")
        let folderNumber = app.textFields["ap.container.folder"]
        XCTAssertEqual(folderNumber.value as? String, "A")
        attachScreenshot("live-capture-folder-label-recovered")
        save(folderSave, field: folderNumber, value: "24")

        relaunch(extra: arguments, environment: environment)
        XCTAssertTrue(element("live.finish").waitForExistence(timeout: 20))
        XCTAssertFalse(boxSave.exists || folderSave.exists, "saved label cards stay resolved after a restart")
        struct SavedValue: Decodable, Equatable { let value: String; let source: String }
        struct SavedSession: Decodable { let containerFields: [String: [String: SavedValue]] }
        let data = try Data(contentsOf: sessionFolder.appendingPathComponent("manifest.json"))
        let fields = try JSONDecoder().decode(SavedSession.self, from: data).containerFields
        XCTAssertEqual(fields["box-review"]?["container"], SavedValue(value: "Box 18", source: "user"))
        XCTAssertEqual(fields["folder-review"]?["folder"], SavedValue(value: "24", source: "user"))
        let originals = try FileManager.default.contentsOfDirectory(at: sessionFolder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" }.map { try Data(contentsOf: $0) }
        XCTAssertEqual(Set(originals), Set([box, folder]))
    }

    func testLiveCaptureReportsOriginalMissingFromCaptureRecord() throws {
        let backup = scratchRoot.appendingPathComponent("capture-recovery")
        let folder = backup.appendingPathComponent("2026-12-12T10-00-00Z")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("scratch capture bytes".utf8).write(to: folder.appendingPathComponent("000001-page.jpg"))
        try Data("[]".utf8).write(to: folder.appendingPathComponent("manifest.json"))

        // S-287: measure the recovery notice explanatory text against its actual background in Light and Dark
        // appearances (>= 4.5:1), and verify the notice stays absent with no damaged session.
        for (appearance, modeArgs) in [("light", LayoutGuard.lightModeArguments), ("dark", LayoutGuard.darkModeArguments)] {
            relaunch(extra: modeArgs, environment: ["ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path])
            let main = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
            let live = try XCTUnwrap([main.radioButtons["Live Capture"], main.buttons["Live Capture"]]
                .first(where: { $0.exists }))
            live.click()

            let notice = app.staticTexts["live.damaged-manifest-notice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 10), "recovery notice should appear in \(appearance) mode")
            XCTAssertTrue(renderedText(of: notice).contains(
                "Photos in Backup Folder session \(folder.lastPathComponent) need recovery."
            ))
            XCTAssertEqual(app.buttons["live.damaged-manifest-notice"].label, "Show in Finder")
            LayoutGuard.waitUntilSettled(main)
            let pixels = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()))
            let ratio = try XCTUnwrap(pixels.contrast(under: notice.frame),
                                      "recovery notice text must be visible in \(appearance) mode")
            print("[s287-contrast] live.damaged-manifest-notice in \(appearance) mode: \(String(format: "%.2f", ratio)):1")
            XCTAssertGreaterThanOrEqual(ratio, 4.5,
                                        "live.damaged-manifest-notice contrast in \(appearance) mode (\(String(format: "%.2f", ratio)):1)")
            attachScreenshot("live-capture-incomplete-record-\(appearance)")
        }

        let cleanBackup = scratchRoot.appendingPathComponent("capture-clean")
        try FileManager.default.createDirectory(at: cleanBackup, withIntermediateDirectories: true)
        relaunch(extra: LayoutGuard.lightModeArguments, environment: ["ARCHIVEPROC_TEST_BACKUP_ROOT": cleanBackup.path])
        let main = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        let live = try XCTUnwrap([main.radioButtons["Live Capture"], main.buttons["Live Capture"]]
            .first(where: { $0.exists }))
        live.click()
        XCTAssertTrue(element("live.start").waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["live.damaged-manifest-notice"].exists,
                       "recovery notice must stay hidden when no damaged session exists")
    }

    func testWiredStartWithDriveCredentialsUnavailable() {
        let backup = scratchRoot.appendingPathComponent("wired-start")
        relaunch(extra: ["-driveClientId", "test-client.apps.googleusercontent.com"],
                 environment: ["ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path])
        let main = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        guard let live = [main.radioButtons["Live Capture"], main.buttons["Live Capture"]].first(where: { $0.exists })
        else { return XCTFail("Live Capture tab is missing") }
        live.click()

        let start = element("live.start")
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.click()
        XCTAssertTrue(app.staticTexts["Listening (Wi-Fi / USB)"].waitForExistence(timeout: 10))
        // A client ID without a saved sign-in is not a configured relay, so no Drive status takes room (f903bbdd1,
        // progressive disclosure), and wired capture listens without waiting on Drive.
        XCTAssertFalse(app.staticTexts["Drive off — check Settings › Capture"].exists)
        XCTAssertFalse(app.staticTexts["Drive starting…"].exists)
        XCTAssertFalse(app.staticTexts["Watching Drive"].exists)
        attachScreenshot("live-wired-start-drive-unavailable")
        app.buttons["Stop"].click()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
    }

    func testLiveFinishWithDriveReceiverUnavailable() throws {
        func files(in root: URL, endingIn suffixes: Set<String>) -> [URL] {
            let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            return entries?.compactMap { $0 as? URL }.filter { suffixes.contains($0.pathExtension) } ?? []
        }

        func stage(backup: URL, previouslyUsedRelay: Bool) throws -> Set<Data> {
            try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            let extra = ["-APUITestLiveCaptureFinishSettle", "-reviewRotation", "NO"]
                + (previouslyUsedRelay ? ["-APUITestPreviouslyUsedRelay", "-APUITestShortFinishWait"] : [])
            relaunch(extra: extra, environment: [
                "ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path,
                "LIVECAPTURE_TESTOUT": outputDirectory.path,
                "LIVECAPTURE_DRIVE": "1"
            ])
            let save = app.buttons["Save ▸"]
            XCTAssertTrue(save.waitForExistence(timeout: 15), "the wired segment offers its tag card")
            save.click()

            let finish = element("live.finish")
            let staged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '(1)' AND enabled == true"),
                                                   object: finish)
            XCTAssertEqual(XCTWaiter.wait(for: [staged], timeout: 30), .completed)
            // The fixture's receiver has failed, and a failed Drive watcher is no longer "starting" (77d1cab2c,
            // CaptureSession.relayReceiverDidFail); with no saved sign-in no Drive row takes room (f903bbdd1).
            XCTAssertFalse(app.staticTexts["Drive starting…"].exists, "a failed watcher is not shown as starting")
            XCTAssertFalse(app.staticTexts["Watching Drive"].exists)
            let originals = try Set(files(in: backup, endingIn: ["jpg", "jpeg"]).map { try Data(contentsOf: $0) })
            XCTAssertEqual(originals.count, 2, "both distinct wired originals are in the scratch backup")
            finish.click()
            return originals
        }

        let wiredBackup = scratchRoot.appendingPathComponent("wired-backup")
        let originals = try stage(backup: wiredBackup, previouslyUsedRelay: false)
        let finalize = app.buttons["Finalize & move files"]
        XCTAssertTrue(finalize.waitForExistence(timeout: 10), "an idle relay report must not hold wired Finish")
        attachScreenshot("live-finish-wired-collection-naming")
        element("live.cancel-filing").click()
        XCTAssertEqual(try Set(files(in: wiredBackup, endingIn: ["jpg", "jpeg"]).map { try Data(contentsOf: $0) }), originals)
        element("live.finish").click()
        XCTAssertTrue(finalize.waitForExistence(timeout: 10), "Finish can be retried after cancelling collection naming")
        let name = app.textFields["Collection name"]
        XCTAssertTrue(name.exists)
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Wired scratch collection")
        finalize.click()
        let deadline = Date().addingTimeInterval(30)
        while files(in: outputDirectory, endingIn: ["pdf"]).count < 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(files(in: outputDirectory, endingIn: ["pdf"]).count, 2)
        XCTAssertEqual(try Set(files(in: outputDirectory, endingIn: ["jpg", "jpeg"]).map { try Data(contentsOf: $0) }), originals,
                       "filing after a retry preserves the exact bytes of both originals")

        let relayBackup = scratchRoot.appendingPathComponent("relay-backup")
        let kept = try stage(backup: relayBackup, previouslyUsedRelay: true)
        let wait = element("live.finish-relay-wait")
        XCTAssertTrue(wait.waitForExistence(timeout: 10), "a previously used relay still needs a successful scan")
        let message = renderedText(of: wait)
        XCTAssertTrue(message.contains("Drive") && message.contains("restart the connection"), message)
        XCTAssertFalse(finalize.exists)
        let clear = element("live.clear")
        XCTAssertTrue(clear.exists && clear.isEnabled && clear.isHittable)
        let cancel = element("live.cancel-finish")
        XCTAssertTrue(cancel.exists && cancel.isEnabled && cancel.isHittable)
        attachScreenshot("live-finish-relay-recovery")
        app.typeKey(.escape, modifierFlags: [])
        let cancelled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: wait)
        XCTAssertEqual(XCTWaiter.wait(for: [cancelled], timeout: 5), .completed)
        let notice = element("live.finish-notice")
        // The notice's words are in its value on macOS 27.2 (the label is empty), so read whichever carries them.
        XCTAssertTrue(renderedText(of: notice).contains("Finish cancelled"), renderedText(of: notice))

        let finish = element("live.finish")
        finish.click()
        XCTAssertTrue(wait.waitForExistence(timeout: 5), "retry still waits until the receiver works")
        XCTAssertTrue(notice.waitForExistence(timeout: 15), "a stalled Cloud check must time out")
        XCTAssertTrue(waitUntil { self.renderedText(of: notice).contains("timed out waiting for photos") }, renderedText(of: notice))
        XCTAssertFalse(wait.exists)
        XCTAssertFalse(finalize.exists, "timeout must never bypass the Cloud queue check")
        XCTAssertTrue(clear.isEnabled && finish.isEnabled)
        XCTAssertEqual(try Set(files(in: relayBackup, endingIn: ["jpg", "jpeg"]).map { try Data(contentsOf: $0) }), kept)
        attachScreenshot("live-finish-relay-timeout")

        app.buttons["Stop"].click()
        finish.click()
        XCTAssertTrue(wait.waitForExistence(timeout: 5), "stopping the watcher cannot clear the pending Drive check")
        XCTAssertFalse(finalize.exists)
        cancel.click()
    }

    func testFileRelayQuarantinesEmptyGroupInVM() throws {
        let relayRoot = scratchRoot.appendingPathComponent("relay", isDirectory: true)
        let relayOut = scratchRoot.appendingPathComponent("relay-out", isDirectory: true)
        let done = relayOut.appendingPathComponent("DONE.txt")
        try FileManager.default.createDirectory(at: relayOut, withIntermediateDirectories: true)

        relaunch(environment: [
            "FILERELAY_TESTMODE": "1",
            "FILERELAY_RELAYROOT": relayRoot.path,
            "FILERELAY_TESTOUT": relayOut.path,
            "FILERELAY_TESTDONE": done.path
        ], expectsWindow: false)   // a FileRelay test launch is windowless (ProcessorAppDelegate.launchesWindowlessTest)

        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: done.path), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: done.path),
                      "the offline FileRelay driver must finish in the VM")

        let resultsURL = relayOut.appendingPathComponent("results.json")
        let data = try Data(contentsOf: resultsURL)
        let results = try JSONDecoder().decode(FileRelayResults.self, from: data)
        XCTAssertTrue(results.allPass, "all FileRelay invariant cases must pass: \(results.cases)")
        XCTAssertTrue(results.cases.contains {
            $0.name == "empty-group-rejected-and-quarantined(W3.net-r1)" && $0.pass
        }, "the real relay receiver must quarantine both files for an empty group ID")
    }

    private func relaunch(extra: [String] = [], environment: [String: String] = [:], outputFolder: URL? = nil,
                          expectsWindow: Bool = true) {
        app.terminate()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestOutputDirectory", (outputFolder ?? outputDirectory).path
        ] + extra)
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = scratchRoot.appendingPathComponent("state").path
        environment.forEach { app.launchEnvironment[$0.key] = $0.value }
        app.launch()
        guard expectsWindow else { return }
        app.activate()
        guard app.windows.firstMatch.waitForExistence(timeout: 10) else {
            // The gate recognizes this marker as a VM/keychain-launch infrastructure failure, keeps this
            // rendered snapshot, and SKIPs rather than turning an unlock panel into a false product RED.
            attachScreenshot("processor-no-window")
            print("PROCESSOR_UI_NO_WINDOW")
            XCTFail("the main Archive Processor window should appear within 10 seconds")
            return
        }
    }

    /// Brings up Settings and, when `panel` is given, shows that tab (W49.proc-settings-redesign-core).
    private func openSettings(_ panel: String? = nil) {
        app.showSettingsWindow()
        if let panel { XCTAssertTrue(app.showSettingsPanel(panel), "Settings must have a \(panel) panel") }
    }

    private func pickAppearance(_ title: String) {
        openSettings("General")
        let settings = app.settingsWindow
        let picker = settings.descendants(matching: .any)["ap.settings.appearance"].firstMatch
        scrollUntilHittable(picker, in: settings)
        picker.click()
        app.menuItems[title].click()
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// SwiftUI's grouped accessibility elements expose their visible string as `value` on some macOS
    /// releases and as `label` on others. Both are read-only AX snapshots of the rendered control.
    private func renderedText(of element: XCUIElement) -> String {
        guard element.exists else { return "" }
        if let value = element.value as? String, !value.isEmpty {
            return value
        }
        return element.label
    }

    private func attachScreenshot(_ name: String, screenshot captured: XCUIScreenshot? = nil) {
        let screenshot = captured ?? app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let path = scratchRoot.appendingPathComponent("\(name).png")
        do {
            try screenshot.pngRepresentation.write(to: path, options: .atomic)
            // `vm-gui-runner.sh` copies this test-runner-owned file through the guest agent. A sandboxed
            // UI-test runner cannot write directly to the host's mounted artifact directory.
            print("[shot] \(name): wrote \(path.path)")
        } catch {
            XCTFail("could not write UI-test screenshot: \(error)")
        }
    }
}

private struct FileRelayResults: Decodable {
    struct Case: Decodable {
        let name: String
        let pass: Bool
        let detail: String
    }

    let allPass: Bool
    let cases: [Case]
}

enum UITestLaunch {
    /// Harness arguments are not documents. Without this AppKit treats the scratch-path switches as
    /// open-file requests and starts this `WindowGroup` with no Process Files window at all.
    static let deterministicWindowState = ["-NSTreatUnknownArgumentsAsOpen", "NO"]

    /// W49.proc-settings-redesign-core: the lower-scoring and experimental choices are offered unless a test sets the
    /// switch itself, so the suites that drive such a route find it.
    static let allSettingsShown = ["-offerExperimentalRoutes", "YES"]

    static func arguments(_ extra: [String]) -> [String] {
        deterministicWindowState + (extra.contains("-offerExperimentalRoutes") ? [] : allSettingsShown) + extra
    }
}

extension XCUIApplication {
    func openAdvancedAdvisor() {
        let advanced = descendants(matching: .any)["ap.advisor.advanced"]
        XCTAssertTrue(advanced.waitForExistence(timeout: 10))
        advanced.click()
        XCTAssertTrue(sheets.firstMatch.radioButtons["Range"].waitForExistence(timeout: 5))
    }

    func advanceAdvisor(to control: String) {
        let next = descendants(matching: .any)["ap.advisor.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        if control == "hours", descendants(matching: .any)["ap.advisor.verticalText"].exists {
            advanceAdvisor(to: "measure")
        }
        next.click()
        XCTAssertTrue(descendants(matching: .any)["ap.advisor.\(control)"].waitForExistence(timeout: 5))
    }

    func showSetupRecommendations() {
        advanceAdvisor(to: "hours")
        advanceAdvisor(to: "summary")
    }

    static func archiveProcessorUITestApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += UITestLaunch.deterministicWindowState
        return app
    }

    func selectPathInOpenPanel(_ url: URL, button label: String) {
        let panel = dialogs["open-panel"]
        let button = panel.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), panel.debugDescription)
        typeKey("g", modifierFlags: [.command, .shift])
        let goToFolder = panel.sheets["GoToWindow"]
        XCTAssertTrue(goToFolder.textFields["PathTextField"].waitForExistence(timeout: 5), "Go to Folder opens")
        typeText(url.deletingLastPathComponent().path)
        typeKey(.return, modifierFlags: [])
        // On macOS 27 the first Return sometimes selects the suggestion without closing the sheet.
        if !goToFolder.waitForNonExistence(timeout: 3) { typeKey(.return, modifierFlags: []) }
        XCTAssertTrue(goToFolder.waitForNonExistence(timeout: 5), "the Go to Folder sheet closes")
        let item = panel.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@",
            url.lastPathComponent, url.lastPathComponent)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), panel.debugDescription)
        item.click()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed, panel.debugDescription)
        button.click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), panel.debugDescription)
    }
}
