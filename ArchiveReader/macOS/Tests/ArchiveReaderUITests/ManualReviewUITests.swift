import CoreGraphics
import XCTest

@MainActor
final class ManualReviewUITests: XCTestCase {
    func testFolderReviewIncludesAnUntaggedPDFAndResumesItsCard() throws {
        continueAfterFailure = false
        let fixture = URL(fileURLWithPath: FixtureUITestCase.canonicalFixturePath, isDirectory: true)
        let root = fixture.appendingPathComponent("Review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("01 untagged.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 30, y: 40, width: 140, height: 170))
        context.endPDFPage()
        context.closePDF()
        let original = try Data(contentsOf: source)

        let app = XCUIApplication.archiveUITestApp()
        app.launchArguments += ["-ARUITestRootPath", root.path]
        defer { app.terminate() }
        app.launch()
        func review() {
            let menu = app.menuBars.menuBarItems["File"]
            XCTAssertTrue(menu.waitForExistence(timeout: 12))
            app.activate()
            menu.click()
            let command = menu.menuItems["Review Documents…"]
            XCTAssertTrue(command.waitForExistence(timeout: 6))
            command.click()
        }
        review()
        let folder = app.buttons["manualReview.fromFolder"]
        XCTAssertTrue(folder.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(folder.label.contains("(1)"))
        folder.click()
        let start = app.buttons["manualReview.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 12), app.debugDescription)
        start.click()
        app.buttons["manualReview.end"].click()
        let title = app.textFields["manualReview.field.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.click()
        title.typeText("Housing report")
        // Quit as a user does (S-094). AppKit refuses ⌘Q while the review sheet is open, so it is closed first, which
        // saves the edit still in its debounce. `terminate()` kills the app, which no save can outrun, so the edit
        // was lost whenever the kill came within 250 ms of the last keystroke.
        app.buttons.matching(NSPredicate(format: "label == 'Close'")).firstMatch.click()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10), app.debugDescription)
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), app.debugDescription)
        app.launch()
        review()
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", root.lastPathComponent + " ·")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 12), app.debugDescription)
        resume.click()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.value as? String, "Housing report")
        _ = captureScreenshot("manual-review-reader-resumed-card")
        let subject = app.textFields["manualReview.subject"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        subject.click()
        subject.typeText("Housing")
        subject.typeKey(.return, modifierFlags: [])
        app.buttons["manualReview.saveCard"].click()
        XCTAssertTrue(app.buttons["Export Reviewed Copies…"].wait(for: \.isEnabled, toEqual: true, timeout: 8),
                      app.debugDescription)
        app.buttons["Save Changes to Existing Files…"].click()
        let confirm = app.buttons["Confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse((try source.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []).contains("Housing"))
        confirm.click()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let tags = try URL(fileURLWithPath: source.path).resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
            if tags.contains("Housing") { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue((try URL(fileURLWithPath: source.path).resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []).contains("Housing"))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
    func testCatalogueSplitSaveUsesOneOwnerAndKeepsTheMember() throws {
        continueAfterFailure = false
        let fixture = URL(fileURLWithPath: FixtureUITestCase.canonicalFixturePath, isDirectory: true)
        let root = fixture.appendingPathComponent("Adopted-review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let document = UUID()
        let first = try cataloguePDF("01 owner", root: root, file: owner, owner: owner, document: document)
        let second = try cataloguePDF("02 member", root: root, file: UUID(), owner: owner, document: document)
        let firstBytes = try Data(contentsOf: first.pdf)
        let secondBytes = try Data(contentsOf: second.pdf)
        let untouched = try Data(contentsOf: second.catalogue)
        let before = try Data(contentsOf: first.catalogue)

        let app = XCUIApplication.archiveUITestApp()
        app.launchArguments += ["-ARUITestRootPath", root.path, "-ARUITestCatalogue", "YES"]
        defer { app.terminate() }
        app.launch()
        app.activate()
        XCTAssertTrue(app.tables["ar.table"].tableRows.firstMatch.waitForExistence(timeout: 25), app.debugDescription)
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        file.menuItems["Review Documents…"].click()
        let begin = app.buttons["manualReview.fromFolder"]
        XCTAssertTrue(begin.waitForExistence(timeout: 12), app.debugDescription)
        begin.click()
        let start = app.buttons["manualReview.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 12), app.debugDescription)
        start.click()
        app.buttons["manualReview.continue"].click()
        app.buttons["manualReview.end"].click()
        let subject = app.textFields["manualReview.subject"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 8))
        subject.click()
        subject.typeText("Housing")
        subject.typeKey(.return, modifierFlags: [])
        app.buttons["manualReview.saveCard"].click()
        app.buttons["Save Changes to Existing Files…"].click()
        let confirm = app.buttons["Confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(try Data(contentsOf: first.catalogue), before)
        confirm.click()
        waitFor {
            (try? String(contentsOf: first.catalogue, encoding: .utf8))?.contains("Housing") == true
        }
        XCTAssertEqual(try Data(contentsOf: second.catalogue), untouched)
        XCTAssertEqual(try Data(contentsOf: first.pdf), firstBytes)
        XCTAssertEqual(try Data(contentsOf: second.pdf), secondBytes)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        let close = app.buttons["Close"].firstMatch
        close.click()
        let edit = app.menuBars.menuBarItems["Edit"]
        edit.click()
        let undo = edit.menuItems["Undo Manual Review"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10), app.debugDescription)
        undo.click()
        waitFor {
            (try? String(contentsOf: first.catalogue, encoding: .utf8))?.contains("Housing") == false
        }
        XCTAssertEqual(try Data(contentsOf: second.catalogue), untouched)
    }

    private func waitFor(_ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && !predicate() { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(predicate())
    }

    private func cataloguePDF(_ name: String, root: URL, file: UUID, owner: UUID, document: UUID)
        throws -> (pdf: URL, catalogue: URL) {
        let url = root.appendingPathComponent(name).appendingPathExtension("pdf")
        let generation = UUID()
        let metadata = Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:ascat="https://github.com/charlesapetersen/Archive-Suite/ns/catalogue/1.0/">
            <ascat:identity>\(file) \(generation)</ascat:identity>
            </rdf:Description></rdf:RDF></x:xmpmeta>
            """.utf8)
        var box = CGRect(x: 0, y: 0, width: 200, height: 250)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.addDocumentMetadata(metadata as CFData)
        context.beginPDFPage(nil)
        context.fill(box.insetBy(dx: 20, dy: 30))
        context.endPDFPage()
        context.closePDF()
        let catalogue = url.appendingPathExtension("archivesuite.json")
        var record: [String: Any] = ["id": document.uuidString, "ownerFileID": owner.uuidString]
        if file == owner { record["fields"] = [:] as [String: Any] }
        try JSONSerialization.data(withJSONObject: [
            "schema": 1, "fileID": file.uuidString, "contentRevision": generation.uuidString,
            "revision": UUID().uuidString, "parents": [], "fileFields": [:] as [String: Any],
            "documents": [record], "pages": [
                ["id": UUID().uuidString, "physicalIndex": 0, "documentID": document.uuidString, "role": "searchable"]
            ]
        ]).write(to: catalogue)
        return (url, catalogue)
    }

}
