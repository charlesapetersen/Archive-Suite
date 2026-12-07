#if DEBUG
import AppKit
import PDFKit
import XCTest

@MainActor
final class FacingSpreadUITests: XCTestCase {
    func testOptInRightFirstAndKeepWhole() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("w52-\(UUID().uuidString)", isDirectory: true)
        let input = root.appendingPathComponent("Input", isDirectory: true)
        let output = root.appendingPathComponent("Output", isDirectory: true)
        for folder in [input, output] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let split = try FacingSpreadFixture.encoded(FacingSpreadFixture.image(top: 445, bottom: 516))
        for (name, bytes) in [
            ("A - split", split), ("B - keep", split),
            ("C - ambiguous", try FacingSpreadFixture.encoded(FacingSpreadFixture.image(crossing: true))),
            ("D - single", try FacingSpreadFixture.encoded(FacingSpreadFixture.image(shape: .single)))
        ] {
            try bytes.write(to: input.appendingPathComponent(name + ".png"))
        }
        let app = XCUIApplication.archiveProcessorUITestApp()
        defer { app.terminate() }
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestLocalAgent", "-APUITestFacingSpreadReader",
            "-APUITestInputImages", input.path, "-APUITestOutputDirectory", output.path, "-outputDirectory", output.path,
            "-useAppleVision", "NO", "-useGateway", "NO", "-batchMode", "NO",
            "-preOCRedInput", "NO", "-mergeDocuments", "NO", "-taggingModeRaw", "none",
            "-reviewRotation", "NO", "-rotationModeRaw", "off", "-reviewDocumentSegmentation", "NO",
            "-enableCollectionSegmentation", "NO", "-outputImageFile", "NO", "-macItemFields", "NO"
        ])
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": root.appendingPathComponent("state").path
        ]
        app.launch()
        app.activate()
        let settings = app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        let toggle = settings.descendants(matching: .any)["ap.settings.splitFacingPages"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let order = settings.descendants(matching: .any)["ap.settings.facingSpreadOrder"].firstMatch
        if order.exists { toggle.click() }
        XCTAssertFalse(order.exists)
        takeShot(app, name: "w52-facing-pages-off", in: root)
        toggle.click()
        XCTAssertTrue(order.waitForExistence(timeout: 5))
        order.click()
        let rtl = app.menuItems["Right to left"].firstMatch
        XCTAssertTrue(rtl.waitForExistence(timeout: 5))
        rtl.click()
        takeShot(app, name: "w52-facing-pages-rtl-setting", in: root)
        app.typeKey("w", modifierFlags: .command)

        let start = app.descendants(matching: .any)["ap.ocr.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed)
        start.click()
        let splitButton = app.buttons["ap.spread.split"]
        let proposed = splitButton.waitForExistence(timeout: 35)
        if !proposed { takeShot(app, name: "w52-facing-pages-proposal-missing", in: root) }
        XCTAssertTrue(proposed, app.debugDescription)
        XCTAssertTrue(app.staticTexts["ap.spread.order"].exists)
        takeShot(app, name: "w52-facing-pages-right-first", in: root)
        splitButton.click()
        let second = app.sheets.containing(.staticText, identifier: "B - keep.png").firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 30))
        takeShot(app, name: "w52-facing-pages-keep-whole", in: root)
        app.buttons["ap.spread.keep"].click()

        let deadline = Date().addingTimeInterval(120)
        var outputs: [URL] = []
        repeat {
            outputs = (try? fm.contentsOfDirectory(at: output, includingPropertiesForKeys: nil))?
                .filter { $0.pathExtension == "pdf" && !$0.lastPathComponent.hasPrefix(".") } ?? []
            if outputs.count == 4 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        if outputs.count != 4 { takeShot(app, name: "w52-facing-pages-filing-missing", in: root) }
        XCTAssertEqual(outputs.count, 4, app.debugDescription)
        XCTAssertFalse(splitButton.exists)
        let reading = try XCTUnwrap(outputs.first { $0.lastPathComponent.hasPrefix("A - split") })
        let pdf = try XCTUnwrap(PDFDocument(url: reading))
        XCTAssertEqual(pdf.pageCount, 4, "Two image/text pairs")
        for whole in outputs where whole != reading {
            XCTAssertEqual(PDFDocument(url: whole)?.pageCount, 2, whole.lastPathComponent)
        }
        for index in [0, 2] {
            let page = try XCTUnwrap(pdf.page(at: index))
            let thumbnail = page.thumbnail(of: CGSize(width: 250, height: 250), for: .mediaBox)
            let rendered = try XCTUnwrap(thumbnail.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let pixels = (0..<rendered.pixelsHigh).flatMap { y in
                (0..<rendered.pixelsWide).compactMap { x in
                    rendered.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.redComponent
                }
            }
            XCTAssertGreaterThan(pixels.filter { $0 < 0.4 }.count, 100, "Image page \(index + 1) rendered")
        }
        let preservation = try XCTUnwrap(fm.enumerator(at: output.appendingPathComponent("Preservation"),
                                                      includingPropertiesForKeys: nil))
        let files = preservation.compactMap { $0 as? URL }
        let mapURL = try XCTUnwrap(files.first { $0.lastPathComponent == "pages.json"
            && (try? String(contentsOf: $0, encoding: .utf8))?.contains("facingPage") == true })
        let map = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: mapURL)) as? [String: Any])
        let pages = try XCTUnwrap(map["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.compactMap { ($0["facingPage"] as? [String: Any])?["side"] as? String }, ["right", "left"])
        XCTAssertEqual(pages.compactMap { $0["originalPageIndex"] as? Int }, [0, 0])
        let names = try XCTUnwrap(map["storedNames"] as? [String])
        XCTAssertEqual(names.count, 1)
        XCTAssertEqual(try Data(contentsOf: mapURL.deletingLastPathComponent().appendingPathComponent(names[0])), split)
        XCTAssertEqual(try Data(contentsOf: input.appendingPathComponent("A - split.png")), split)
        takeShot(app, name: "w52-facing-pages-filed", in: root)
    }

    private func takeShot(_ app: XCUIApplication, name: String, in root: URL) {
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
