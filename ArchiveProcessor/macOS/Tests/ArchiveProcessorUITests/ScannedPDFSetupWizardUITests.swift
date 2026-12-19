#if DEBUG
import XCTest

/// W52.proc-pdf-settings-wizard: the Scanned PDFs setup wizard's three steps complete, Done saves the choices, and a
/// second launch opens with them; Cancel saves nothing.
@MainActor
final class ScannedPDFSetupWizardUITests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("w52-wizard-\(UUID().uuidString)", isDirectory: true)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func launch(reset: Bool) -> XCUIApplication {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments(
            ["-APUITestMode", "-APUITestScannedPDFSetup"] + (reset ? [] : ["-APUITestKeepScannedPDF"]))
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

    private func waitForStep(_ app: XCUIApplication, _ number: Int) {
        let step = element(app, "ap.scannedPDF.wizard.step")
        XCTAssertTrue(step.waitForExistence(timeout: 30), app.debugDescription)
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@",
                                   "Step \(number) of 3", "Step \(number) of 3"), object: step)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 5), .completed, label(step))
    }

    private func choose(_ app: XCUIApplication, popUp id: String, item: String) {
        let popUp = element(app, id)
        XCTAssertTrue(popUp.waitForExistence(timeout: 5), app.debugDescription)
        popUp.click()
        let row = app.menuItems[item].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.click()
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

    private func result(_ app: XCUIApplication) -> String {
        let text = element(app, "ap.uitest.scannedPDFSetup")
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        return label(text)
    }

    func testThreeStepsSaveAndReopen() throws {
        var app = launch(reset: true)
        waitForStep(app, 1)
        XCTAssertTrue(element(app, "ap.scannedPDF.wizard.reader").exists)
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard.back").exists, "the first step has no Back")
        takeShot(app, name: "w52-scanned-pdf-wizard-1-reader")
        element(app, "ap.scannedPDF.wizard.next").click()

        waitForStep(app, 2)
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard.textFormat").exists, "no format choice for a searchable PDF")
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard.chooseFolder").exists, "no folder chooser while saving beside")
        takeShot(app, name: "w52-scanned-pdf-wizard-2-destination")
        element(app, "ap.scannedPDF.wizard.next").click()

        waitForStep(app, 3)
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard.linkPrintedNotes").exists, "extras start folded away")
        // S-342: a scanned PDF is never read as a photograph, so there is no Photographed pages choice.
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard.imageDetail").exists, app.debugDescription)
        element(app, "ap.scannedPDF.wizard.preset.photographs").click()
        let note = element(app, "ap.scannedPDF.wizard.presetNote")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue(label(note).contains("Photos applied — changed Photo detail."), label(note))
        let more = element(app, "ap.scannedPDF.wizard.moreOptions")
        XCTAssertTrue(more.waitForExistence(timeout: 5), app.debugDescription)
        let scroll = element(app, "ap.scannedPDF.wizard").scrollViews.firstMatch
        scrollToReveal(more, in: scroll)
        more.click()
        let notes = element(app, "ap.scannedPDF.wizard.linkPrintedNotes")
        XCTAssertTrue(notes.waitForExistence(timeout: 5), app.debugDescription)
        scrollToReveal(notes, in: scroll)
        XCTAssertTrue(notes.isHittable, app.debugDescription)
        notes.click()
        takeShot(app, name: "w52-scanned-pdf-wizard-3-size-extras")

        // S-342: Extract text writes no PDF, so step 3 shows none of the PDF-only options or presets; the choices made
        // for a searchable PDF are kept.
        element(app, "ap.scannedPDF.wizard.back").click()
        waitForStep(app, 2)
        let output = element(app, "ap.scannedPDF.wizard.output")
        XCTAssertTrue(output.waitForExistence(timeout: 5))
        output.radioButtons["Extract text"].firstMatch.click()
        choose(app, popUp: "ap.scannedPDF.wizard.textFormat", item: "JSON (.json)")
        element(app, "ap.scannedPDF.wizard.next").click()
        waitForStep(app, 3)
        XCTAssertTrue(element(app, "ap.scannedPDF.wizard.warnDigitalText").waitForExistence(timeout: 5), app.debugDescription)
        for id in ["useJBIG2", "photoDetail", "rebuildMode", "imageDetail", "rebuildImages", "joinHyphenated",
                   "preset.bookScan", "preset.newspaper", "preset.typescript", "preset.photographs", "linkPrintedNotes",
                   "linkPrintedNavigation", "preserveAnnotations"] {
            XCTAssertFalse(element(app, "ap.scannedPDF.wizard.\(id)").exists, "\(id) is shown for Extract text")
        }
        takeShot(app, name: "w49-s342-wizard-3-extract-text")
        element(app, "ap.scannedPDF.wizard.done").click()
        XCTAssertTrue(element(app, "ap.scannedPDF.wizard").waitForNonExistence(timeout: 10))

        let saved = result(app)
        XCTAssertTrue(saved.contains("saved extractText json setup=true jbig2=true photo=maximum notes=true"), saved)
        app.terminate()

        // A second launch reads the saved choices back.
        app = launch(reset: false)
        waitForStep(app, 1)
        element(app, "ap.scannedPDF.wizard.next").click()
        waitForStep(app, 2)
        let format = element(app, "ap.scannedPDF.wizard.textFormat")
        XCTAssertTrue(format.waitForExistence(timeout: 5), "Extract text was saved")
        XCTAssertTrue(label(format).contains("JSON (.json)"), label(format))
        takeShot(app, name: "w52-scanned-pdf-wizard-reopened")
        element(app, "ap.scannedPDF.wizard.cancel").click()
        XCTAssertTrue(result(app).contains("cancelled"))
        app.terminate()
    }

    func testCancelSavesNothing() throws {
        var app = launch(reset: true)
        waitForStep(app, 1)
        element(app, "ap.scannedPDF.wizard.next").click()
        waitForStep(app, 2)
        element(app, "ap.scannedPDF.wizard.output").radioButtons["Extract text"].firstMatch.click()
        XCTAssertTrue(element(app, "ap.scannedPDF.wizard.textFormat").waitForExistence(timeout: 5))
        element(app, "ap.scannedPDF.wizard.cancel").click()
        XCTAssertTrue(result(app).contains("cancelled"))
        app.terminate()

        app = launch(reset: false)
        waitForStep(app, 1)
        element(app, "ap.scannedPDF.wizard.next").click()
        waitForStep(app, 2)
        XCTAssertFalse(element(app, "ap.scannedPDF.wizard.textFormat").exists, "the cancelled choice was not saved")
        app.terminate()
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
}
#endif
