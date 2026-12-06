import AppKit
import CoreText
import XCTest

final class ReaderTriageErgonomicsUITests: FixtureUITestCase {
    private let historyID = UUID().uuidString
    private let filename = "W52 Triage Resume.pdf"
    private var fixturePDF: URL?

    override var extraLaunchArguments: [String] {
        ["-ARUITestLedgerID", historyID, "-returnOpensSelection", "YES", "-ar.doc.thumbnailsVisible", "YES",
         "-readFilterDefault", "all"]
    }

    override func setUp() async throws {
        try requireGeneratedScratchFixtureForTagWrites()
        let directory = URL(fileURLWithPath: Self.fixturePath, isDirectory: true)
            .appendingPathComponent("W52-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent(filename)
        fixturePDF = url
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 1...3 {
            pdf.beginPDFPage(nil)
            let text = NSAttributedString(string: (1...45).map { "W52 scan \(page), line \($0). Test reading position." }
                .joined(separator: "\n"), attributes: [.font: NSFont.systemFont(ofSize: 16)])
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text),
                CFRange(location: 0, length: 0), CGPath(rect: box.insetBy(dx: 20, dy: 20), transform: nil), nil)
            CTFrameDraw(frame, pdf)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        try (url as NSURL).setResourceValue(["Unread", "1957", "Sent With 1958"], forKey: .tagNamesKey)
        try await super.setUp()
    }

    override func tearDown() async throws {
        try await super.tearDown()
        if let fixturePDF { try FileManager.default.removeItem(at: fixturePDF.deletingLastPathComponent()) }
    }

    func testReturnIsListScopedAndRecentlyOpenedResumesThePageAfterRelaunch() throws {
        typeInField("ar.filter.name", text: filename)
        app.typeKey(.return, modifierFlags: [])
        wait("the file-name filter shows the merged scratch PDF") { self.rowCount == 1 }
        let documentWindow = app.windows[filename]
        XCTAssertFalse(documentWindow.exists, "Return in the filter must stay in the filter")
        let row = table.tableRows.element(boundBy: 0)
        visiblePoint(of: row).click()
        XCTAssertTrue(row.isSelected, "the file list has the selected row before Return")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(documentWindow.waitForExistence(timeout: 8), "optional Return opens the selected row")
        let second = documentWindow.buttons["ar.doc.thumb.1.2"]
        XCTAssertTrue(second.waitForExistence(timeout: 7))
        second.click()
        wait("the second page is on view") { (second.value as? String) == "current" }
        let zoomIn = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                       "ar.doc.imageZoomIn", "Zoom In Image")).firstMatch
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 5))
        for _ in 0..<5 { zoomIn.click() }
        // The thumbnail scroller is first. PDFKit exposes the image pane's scroll view without an AX id.
        documentWindow.scrollViews.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -420)
        captureScreenshot("w52-triage-before-reopen")

        pressKey("w", modifiers: .command)
        wait("the document window closed") { !documentWindow.exists }
        app.terminate()
        app.launch()
        app.activate()
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        let fileMenu = app.menuBars.element(boundBy: 0).menuBarItems["File"]
        fileMenu.click()
        let recent = fileMenu.menuItems["Recently Opened"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.hover()
        let document = recent.menuItems[filename]
        XCTAssertTrue(document.waitForExistence(timeout: 5))
        document.click()
        XCTAssertTrue(documentWindow.waitForExistence(timeout: 8))
        wait("the recently opened document returns on page two") { (second.value as? String) == "current" }
        captureScreenshot("w52-triage-resumed")
    }

    func testReadPickerAndYearMatchRoles() {
        typeInField("ar.filter.name", text: filename)
        wait("the scratch PDF is the only row") { self.rowCount == 1 }
        let dates = app.buttons["ar.filter.dates"].firstMatch
        XCTAssertTrue(dates.waitForExistence(timeout: 5))
        dates.click()
        typeInField("ar.filter.dateFrom", text: "1958")
        typeInField("ar.filter.dateTo", text: "1958")
        let sent = app.descendants(matching: .any)["ar.filter.dateSentWith"].firstMatch
        sent.click()
        app.buttons["Done"].firstMatch.click()
        let date = table.staticTexts.matching(NSPredicate(format:
            "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value BEGINSWITH %@)",
            "ar.cell.date.", "Sent With date matched", "Sent With ·")).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 7))
        captureScreenshot("w52-triage-sent-with-match")

        let noState = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "No read-state")).firstMatch
        XCTAssertTrue(noState.waitForExistence(timeout: 5))
        noState.click()
        wait("the No read-state filter hides the Unread scratch PDF") { self.rowCount == 0 }
    }

    private func wait(_ description: String, _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(8)
        while !predicate(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(predicate(), description)
    }
}
