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
        app.terminate()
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
}
