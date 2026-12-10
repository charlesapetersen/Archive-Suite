import AppKit
import XCTest

@MainActor
final class ShortcutIntakeUITests: XCTestCase {
    private var scratch: URL!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("Shortcut-intake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        app?.terminate()
        if let scratch { try FileManager.default.removeItem(at: scratch) }
    }

    func testOpenFolderFromLiveCaptureShowsTheScratchFile() throws {
        let (input, files) = try makeInput(pdfCount: 1)
        launch(input: input)
        let window = app.windows.containing(.any, identifier: "ap.mode.picker").firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        let live = try XCTUnwrap([window.radioButtons["Live Capture"], window.buttons["Live Capture"]].first { $0.exists })
        live.click()
        let liveStart = window.buttons["live.start"].firstMatch
        XCTAssertTrue(liveStart.waitForExistence(timeout: 10), "Live Capture must be active before sending the input")
        sendShortcut()
        XCTAssertTrue(liveStart.waitForNonExistence(timeout: 10), "The shortcut should return to Process Files")
        XCTAssertTrue(window.staticTexts[files[0].lastPathComponent].waitForExistence(timeout: 10),
                      "The shortcut's file must reach the newly mounted Process Files list")
        // Process Files stays mounted behind Live Capture (ContentView keeps OCRView with isActive), so the
        // shortcut is admitted at once rather than queued for a view that has not mounted.
        expectDialog(containing: "Added 1 file")

        sendShortcut()
        expectDialog(containing: "refused the selection")
        expectDialog(containing: "Already listed")
    }

    func testOpenFolderReportsFilesQueuedBehindAnActiveRun() throws {
        let (input, _) = try makeInput(pdfCount: 1)
        launch(input: input, extra: ["-APUITestShortcutActiveRun"])
        sendShortcut()
        expectDialog(containing: "Queued 1 file behind the current run.")
        XCTAssertTrue(app.descendants(matching: .any)["ap.runQueue.bar"].firstMatch.waitForExistence(timeout: 10))
    }

    func testImproveOCRShowsFirstEightLocalPDFsAndReportsTruncation() throws {
        let (input, files) = try makeInput(pdfCount: 9)
        launch(input: input, extra: ["-APUITestShortcutImproveOCR", "-APUITestImproveOCRSupport"])
        sendShortcut()
        let dialog = app.descendants(matching: .any)["ap.reocr.dialog"].firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 10))
        XCTAssertTrue(dialog.staticTexts[files[0].lastPathComponent].waitForExistence(timeout: 15))
        XCTAssertTrue(dialog.staticTexts[files[7].lastPathComponent].exists)
        XCTAssertFalse(dialog.staticTexts[files[8].lastPathComponent].exists)
        dialog.buttons["Close"].click()
        expectDialog(containing: "Opened 8 PDFs for Improve OCR.")
        expectDialog(containing: "1 PDF was left out.")
    }

    private func launch(input: URL, extra: [String] = []) {
        app = .archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestShortcutInput", input.path,
        ] + extra)
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": scratch.appendingPathComponent("state").path,
        ]
        app.launch()
    }

    private func sendShortcut() {
        let button = app.buttons["ap.uitest.shortcutInput"]
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.click()
    }

    private func expectDialog(containing words: String) {
        let identifier = "ap.uitest.shortcutDialog"
        let matching = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)", identifier, words, words))
        XCTAssertTrue(matching.firstMatch.waitForExistence(timeout: 10),
                      "Expected ‘\(words)’ in \(app.descendants(matching: .any)[identifier].firstMatch.debugDescription)")
    }

    private func makeInput(pdfCount: Int) throws -> (URL, [URL]) {
        let input = scratch.appendingPathComponent("Input", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: false)
        let files = (1...pdfCount).map { input.appendingPathComponent("Shortcut scan \($0).pdf") }
        for file in files {
            var page = CGRect(x: 0, y: 0, width: 612, height: 792)
            let pdf = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &page, nil))
            pdf.beginPDFPage(nil)
            pdf.fill(CGRect(x: 72, y: 72, width: 100, height: 20))
            pdf.endPDFPage()
            pdf.closePDF()
        }
        return (input, files)
    }
}
