import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ManualReviewUITests: XCTestCase {
    func testSavedPhotosStartOfflineAndCheckpointTheCard() throws {
        continueAfterFailure = false
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("Manual-review-input-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("Manual-review-output-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: out) }
        let photo = scratch.appendingPathComponent("01 photo.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 150))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 12, y: 20, width: 70, height: 45))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(photo as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let original = try Data(contentsOf: photo)

        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestManualReviewInput", scratch.path, "-APUITestManualReviewOutput", out.path
        ])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        defer { app.terminate() }
        app.launch()
        func openReview() {
            app.activate()
            let file = app.menuBars.menuBarItems["File"]
            XCTAssertTrue(file.waitForExistence(timeout: 10))
            file.click()
            let review = file.menuItems["Review Saved Photos…"]
            XCTAssertTrue(review.waitForExistence(timeout: 6))
            review.click()
        }
        openReview()
        let choose = app.buttons["Choose Photo Folder…"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        let begin = app.buttons["manualReview.startPhotos"]
        XCTAssertTrue(begin.waitForExistence(timeout: 8))
        begin.click()
        let start = app.buttons["manualReview.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 12), app.debugDescription)
        start.click()
        app.buttons["manualReview.end"].click()
        let field = app.textFields["manualReview.field.date"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.click()
        field.typeText("March 1958")
        // Quit as a user does: ⌘Q saves the edit still in its debounce (S-094). `terminate()` kills the app, which
        // no save can outrun, so the edit was lost whenever the kill came within 250 ms of the last keystroke.
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), app.debugDescription)
        app.launch()
        openReview()
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", scratch.lastPathComponent + " ·")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription)
        resume.click()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, "March 1958")
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("processor-manual-review-\(UUID()).png")
        try app.screenshot().pngRepresentation.write(to: shot)
        print("[shot] manual-review-processor-resumed-card: wrote \(shot.path)")
        let author = app.textFields["manualReview.field.author"]
        XCTAssertTrue(author.waitForExistence(timeout: 6))
        author.click()
        author.typeText(" Alice Smith; Bob Jones ")
        app.buttons["manualReview.saveCard"].click()
        XCTAssertTrue(app.buttons["Export Reviewed Copies…"].wait(for: \.isEnabled, toEqual: true, timeout: 8),
                      app.debugDescription)
        app.buttons["Export Reviewed Copies…"].click()
        let confirm = app.buttons["Confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])

        app.buttons["Export Reviewed Copies…"].click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription)
        confirm.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 20), app.debugDescription)
        let folders = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
            .filter { !$0.lastPathComponent.hasPrefix(".") }
        XCTAssertEqual(folders.count, 1)
        let folderURL = try XCTUnwrap(folders.first)
        let files = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
        let exported = try XCTUnwrap(files.first(where: { $0.pathExtension == "pdf" }))
        let pdf = try XCTUnwrap(PDFDocument(url: exported))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("OCR not requested") == true)
        let record = exported.appendingPathExtension("archivesuite.json")
        let catalogue = try String(contentsOf: record, encoding: .utf8)
        XCTAssertTrue(catalogue.contains("1958-03"))
        XCTAssertTrue(catalogue.contains("notRequested"))
        // W49.manual-review-processor-record-fix: names split and trimmed, filed unread, un-OCRed marked.
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: Any])
        let document = try XCTUnwrap((json["documents"] as? [[String: Any]])?.first)
        let byline = try XCTUnwrap((document["fields"] as? [String: Any])?["byline"] as? [String: Any])
        XCTAssertEqual(byline["value"] as? [String], ["Alice Smith", "Bob Jones"], catalogue)
        let readState = try XCTUnwrap((json["fileFields"] as? [String: Any])?["readState"] as? [String: Any])
        XCTAssertEqual(readState["value"] as? String, "unread", catalogue)
        XCTAssertEqual((json["manualReview"] as? [String: Any])?["ocrPending"] as? Bool, true, catalogue)
        let preservation = folderURL.appendingPathComponent("Preservation", isDirectory: true)
        let originals = FileManager.default.enumerator(at: preservation, includingPropertiesForKeys: nil)?
            .allObjects.compactMap { $0 as? URL }.filter { $0.pathExtension == "jpg" } ?? []
        XCTAssertEqual(originals.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(originals.first)), original)
        XCTAssertEqual(try Data(contentsOf: photo), original)
    }

    /// S-115: a durable destination receipt can outlive a failed first workspace result save.
    func testExportOffersRecoveryAfterFirstResultSaveFails() throws {
        continueAfterFailure = false
        let review = try ReviewFixture(photos: 1, width: 100, height: 150)
        defer { review.remove() }
        let app = review.launch(["-APUITestInterruptManualReviewReceiptSave"])
        defer { app.terminate() }
        review.open(app)
        review.begin(app)
        app.buttons["manualReview.start"].click()
        app.buttons["manualReview.end"].click()
        app.buttons["manualReview.saveCard"].click()

        let export = app.buttons["Export Reviewed Copies…"]
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        export.click()
        let confirm = app.buttons["Confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), app.debugDescription)
        confirm.click()
        let failure = app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@",
            "Scratch export result could not be saved.", "Scratch export result could not be saved.")).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 20), app.debugDescription)

        let batches = try FileManager.default.contentsOfDirectory(at: review.output, includingPropertiesForKeys: nil)
        XCTAssertEqual(batches.count, 1)
        let batch = try XCTUnwrap(batches.first)
        let files = try FileManager.default.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)
        let receipt = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix(".archivesuite-pair-")
            && $0.pathExtension == "receipt" })
        let pdf = try XCTUnwrap(files.first { $0.pathExtension == "pdf" })
        let companion = pdf.appendingPathExtension("archivesuite.json")
        let filed = try [pdf, companion, receipt].map { url in
            (url, try Data(contentsOf: url), try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)
        }

        app.buttons["manualReview.preview.cancel"].click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
        app.terminate()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestManualReviewInput", review.input.path, "-APUITestManualReviewOutput", review.output.path
        ])
        app.launch()
        review.open(app)
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", review.input.lastPathComponent + " ·"))
            .firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription)
        resume.click()
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        export.click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), app.debugDescription)

        let recovery = app.staticTexts["Recover Prior Export"]
        let freshExportOffered = app.staticTexts["Export Reviewed Photos"].exists
        XCTAssertTrue(recovery.exists, "Expected recovery of \(batch.lastPathComponent). Fresh export was offered: \(freshExportOffered).")
        let originalPath = app.staticTexts.matching(NSPredicate(format: "value ENDSWITH %@ OR label ENDSWITH %@",
            batch.lastPathComponent, batch.lastPathComponent)).firstMatch
        XCTAssertTrue(originalPath.exists, app.debugDescription)
        confirm.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: review.output.path), [batch.lastPathComponent])
        for (url, bytes, fileNumber) in filed {
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber, fileNumber)
        }

        export.click()
        let alreadyFiled = app.staticTexts["Reviewed Photos Already Filed"]
        XCTAssertTrue(alreadyFiled.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// S-107: reviewed labels carry the same catalogue metadata as normally filed labels.
    func testExportedMarkersMatchOrdinaryCatalogueMetadata() throws {
        continueAfterFailure = false
        let review = try ReviewFixture(photos: 3, width: 100, height: 150)
        defer { review.remove() }
        // Set Blue and Yellow in the app's launch argument domain, without saving preferences.
        let app = review.launch(["-itemTypeColourBox", "4", "-itemTypeColourFolder", "5"])
        defer { app.terminate() }
        review.open(app)
        review.begin(app)

        for (page, type, name) in [(1, "Box", "Box 12"), (2, "Folder", "Folder 7")] {
            app.buttons["manualReview.page.\(page)"].click()
            app.buttons["\(type) Label…"].click()
            let label = app.textFields["Label"].firstMatch
            XCTAssertTrue(label.waitForExistence(timeout: 8), app.debugDescription)
            label.click()
            label.typeText(name)
            let save = app.buttons["Save Label"]
            save.click()
            XCTAssertTrue(save.waitForNonExistence(timeout: 8), app.debugDescription)
        }

        // Label exports travel with the following document. Its own subject must remain a user edit.
        app.buttons["manualReview.page.3"].click()
        app.buttons["manualReview.start"].click()
        app.buttons["manualReview.end"].click()
        let subject = app.textFields["manualReview.subject"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 8), app.debugDescription)
        subject.click()
        subject.typeText("Housing")
        subject.typeKey(.return, modifierFlags: [])
        app.buttons["manualReview.saveCard"].click()

        let export = app.buttons["Export Reviewed Copies…"]
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        export.click()
        let confirm = app.buttons["Confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), app.debugDescription)
        confirm.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 20), app.debugDescription)

        let batch = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: review.output, includingPropertiesForKeys: nil)
            .first { !$0.lastPathComponent.hasPrefix(".") })
        let companions = try FileManager.default.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".pdf.archivesuite.json") }
        XCTAssertEqual(companions.count, 3)
        func fields(for name: String) throws -> (document: [String: Any], file: [String: Any]) {
            let url = try XCTUnwrap(companions.first { $0.lastPathComponent.hasSuffix(" \(name).pdf.archivesuite.json") })
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let document = try XCTUnwrap((json["documents"] as? [[String: Any]])?.first)
            return (try XCTUnwrap(document["fields"] as? [String: Any]),
                    try XCTUnwrap(json["fileFields"] as? [String: Any]))
        }

        let document = try fields(for: "Document").document
        let subjects = document["subjects"] as? [String: Any]
        XCTAssertEqual(subjects?["value"] as? [String], ["Housing"])
        XCTAssertEqual(subjects?["origin"] as? String, "user")
        XCTAssertNil(document["itemType"])
        // These are the ordinary Process Files values checked by TextLayerTestDriver on the same settings.
        continueAfterFailure = true
        for (name, type, colour) in [("Box 12", "Box", "blue"), ("Folder 7", "Folder", "yellow")] {
            let record = try fields(for: name)
            XCTAssertEqual((record.document["itemType"] as? [String: Any])?["value"] as? String, type.lowercased())
            XCTAssertEqual((record.document["subjects"] as? [String: Any])?["value"] as? [String], [type], name)
            XCTAssertEqual((record.file["colour"] as? [String: Any])?["value"] as? String, colour, name)
        }
    }

    /// S-093: Cancel while Export reads the photos with Apple Vision stops the preparation and opens no preview.
    func testCancelDuringExportPreparationOpensNoPreview() throws {
        continueAfterFailure = false
        let review = try ReviewFixture(photos: 16, width: 2400, height: 3200)
        defer { review.remove() }
        let app = review.launch()
        defer { app.terminate() }
        review.open(app)
        let vision = app.checkBoxes["Read remaining photos with Apple Vision before exporting"]
        XCTAssertTrue(vision.waitForExistence(timeout: 8), app.debugDescription)
        vision.click()
        review.begin(app)
        app.buttons["manualReview.start"].click()
        let next = app.buttons["manualReview.continue"]
        for _ in 1..<review.count {
            XCTAssertTrue(next.waitForExistence(timeout: 6), app.debugDescription)
            next.click()
        }
        app.buttons["manualReview.end"].click()
        app.buttons["manualReview.saveCard"].click()
        let export = app.buttons["Export Reviewed Copies…"]
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        export.click()
        // The editor's identifier covers its children, so its busy Cancel is found by label.
        let cancel = app.buttons.matching(NSPredicate(format: "label == 'Cancel'")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.click()
        let preview = app.buttons["Confirm"].firstMatch
        let cancelled = app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@",
                                                             "Operation cancelled.", "Operation cancelled.")).firstMatch
        // Unfixed, the preparation ran on and its preview opened once every photo was read, with no message.
        XCTAssertTrue(cancelled.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertFalse(preview.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: review.output.path), [])
    }

    /// S-094: an edit typed just before ⌘Q, inside the save debounce, is still there after relaunch.
    func testEditJustBeforeQuitIsSaved() throws {
        continueAfterFailure = false
        let review = try ReviewFixture(photos: 1, width: 100, height: 150)
        defer { review.remove() }
        // A 250 ms debounce is shorter than XCUITest's gap between two events, so the test widens it to make the
        // quit land inside it every time.
        let app = review.launch(["-ManualReviewSaveDebounceSeconds", "20"])
        defer { app.terminate() }
        review.open(app)
        review.begin(app)
        app.buttons["manualReview.start"].click()
        app.buttons["manualReview.end"].click()
        let field = app.textFields["manualReview.field.date"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.click()
        field.typeText("March 1958")
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), app.debugDescription)
        app.launch()
        review.open(app)
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", review.input.lastPathComponent + " ·"))
            .firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription)
        resume.click()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(field.value as? String, "March 1958")
    }
}

/// Scratch photos and an empty export folder for one Manual Review test, never the real corpus.
@MainActor
struct ReviewFixture {
    let input: URL
    let output: URL
    let count: Int
    private let stateRoot: URL

    init(photos: Int, width: Int, height: Int) throws {
        let temporary = FileManager.default.temporaryDirectory
        input = temporary.appendingPathComponent("Manual-review-input-\(UUID().uuidString)", isDirectory: true)
        output = temporary.appendingPathComponent("Manual-review-output-\(UUID().uuidString)", isDirectory: true)
        count = photos
        stateRoot = temporary.appendingPathComponent("Manual-review-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stateRoot.appendingPathComponent("state"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        for index in 0..<photos {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            // Rows of bars give Apple Vision line-like shapes to work through.
            for row in stride(from: height / 10, to: height - height / 10, by: max(height / 40, 4)) {
                context.fill(CGRect(x: width / 10 + (row * (index + 3)) % max(width / 8, 1), y: row,
                                    width: width * 3 / 5, height: max(height / 120, 1)))
            }
            let photo = input.appendingPathComponent(String(format: "%02d photo.jpg", index + 1))
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(photo as CFURL,
                UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: input)
        try? FileManager.default.removeItem(at: output)
        try? FileManager.default.removeItem(at: stateRoot)
    }

    func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestManualReviewInput", input.path, "-APUITestManualReviewOutput", output.path
        ] + extra)
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        app.launchEnvironment["ARCHIVEPROC_TEST_STATE_ROOT"] = stateRoot.appendingPathComponent("state")
            .resolvingSymlinksInPath().path
        app.launch()
        return app
    }

    func open(_ app: XCUIApplication) {
        app.activate()
        let file = app.menuBars.menuBarItems["File"]
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        file.click()
        let review = file.menuItems["Review Saved Photos…"]
        XCTAssertTrue(review.waitForExistence(timeout: 6))
        review.click()
    }

    func begin(_ app: XCUIApplication) {
        let choose = app.buttons["Choose Photo Folder…"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.click()
        let begin = app.buttons["manualReview.startPhotos"]
        XCTAssertTrue(begin.waitForExistence(timeout: 8))
        begin.click()
        XCTAssertTrue(app.buttons["manualReview.start"].waitForExistence(timeout: 12), app.debugDescription)
    }
}
