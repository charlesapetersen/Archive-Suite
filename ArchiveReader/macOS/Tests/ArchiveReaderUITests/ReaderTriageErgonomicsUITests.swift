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
        for _ in 0..<5 { app.readerToolbarMenuItem("ar.doc.zoom", "Zoom In Image").click() }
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
        app.openReaderFilters()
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

        app.buttons["ar.filter.more"].click()
        app.popUpButtons["ar.filter.readState"].firstMatch.click()
        let noState = app.menuItems["No read-state"].firstMatch
        XCTAssertTrue(noState.waitForExistence(timeout: 5))
        noState.click()
        wait("the No read-state filter hides the Unread scratch PDF") { self.rowCount == 0 }
    }

    func testHistoricalDateEntryAndYearOverlap() throws {
        let pdf = try XCTUnwrap(fixturePDF)
        let originalBytes = try Data(contentsOf: pdf)
        typeInField("ar.filter.name", text: filename)
        wait("the scratch PDF is the only row") { self.rowCount == 1 }
        clickRow(0)
        if !app.buttons["ar.tagEditor.done"].exists { pressKey("i", modifiers: [.command, .option]) }
        let date = app.textFields["ar.tagEditor.date"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.click()
        pressKey("a", modifiers: .command)
        date.typeText("44 BCE .. 14 CE\r")
        wait("the complete range is saved in one tag and the previous year is removed") {
            let tags = try? URL(fileURLWithPath: pdf.path).resourceValues(forKeys: [.tagNamesKey]).tagNames
            return tags?.contains("Date -43..14") == true && tags?.contains("1957") == false
        }
        XCTAssertEqual(try Data(contentsOf: pdf), originalBytes)
        app.buttons["ar.tagEditor.done"].click()
        XCTAssertTrue(date.waitForNonExistence(timeout: 5))

        func filter(_ year: String) {
            app.openReaderFilters()
            app.buttons["ar.filter.dates"].firstMatch.click()
            for identifier in ["ar.filter.dateFrom", "ar.filter.dateTo"] {
                let field = app.textFields[identifier]
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                field.click()
                pressKey("a", modifiers: .command)
                field.typeText(year)
            }
            app.buttons["Done"].firstMatch.click()
        }
        filter("40 BCE")
        wait("a window beginning after the range's start still matches it") { self.rowCount == 1 }
        let range = table.staticTexts.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
            "ar.cell.date.", "44 BCE – 14 CE", "44 BCE – 14 CE")).firstMatch
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        captureScreenshot("w52-reader-historical-date-overlap")
        filter("15 CE")
        wait("a window after the end excludes the range") { self.rowCount == 0 }
    }

    private func wait(_ description: String, _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(8)
        while !predicate(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(predicate(), description)
    }
}
