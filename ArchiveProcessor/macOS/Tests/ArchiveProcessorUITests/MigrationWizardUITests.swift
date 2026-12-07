import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@MainActor
final class MigrationWizardUITests: XCTestCase {
    private func writePNG(to url: URL, gray: CGFloat) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 120, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
        ctx.setFillColor(CGColor(gray: 0.15, alpha: 1))
        ctx.fill(CGRect(x: 16, y: 24, width: 88, height: 24))
        let img = try XCTUnwrap(ctx.makeImage())
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
    }

    private func captureShot(_ app: XCUIApplication, name: String) throws {
        let shot = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString).png")
        try app.screenshot().pngRepresentation.write(to: shot)
        print("[shot] \(name): wrote \(shot.path)")
    }

    func testImportExistingArchiveWizardEndToEnd() throws {
        continueAfterFailure = false

        let scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("Migration-wizard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratchRoot, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratchRoot) }

        let source = scratchRoot.appendingPathComponent("Migration-wizard-source", isDirectory: true)
        let img1 = source.appendingPathComponent("Box 1/Album A/scan01.png")
        let img2 = source.appendingPathComponent("Box 1/Album A/scan02.png")
        let img3 = source.appendingPathComponent("Box 1/Album B/scan01.png")
        try writePNG(to: img1, gray: 0.92)
        try writePNG(to: img2, gray: 0.84)
        try writePNG(to: img3, gray: 0.78)
        let original1 = try Data(contentsOf: img1)
        let original2 = try Data(contentsOf: img2)

        let register = scratchRoot.appendingPathComponent("register.csv")
        let csv = """
        Folder path,Title,Date,Author
        Box 1/Album A,Harbor Ledger,1898-04,Anne Martin
        Box 1/Album B,Port Receipts,1899,Charles Dupont
        """
        try Data(csv.utf8).write(to: register)

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("Migration-wizard-dest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: destination) }

        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestMigrationSource", source.path,
            "-APUITestMigrationMetadata", register.path,
            "-APUITestMigrationDestination", destination.path
        ])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        defer { app.terminate() }
        app.launch()

        // Open wizard via File ▸ Import Existing Archive…
        app.activate()
        let fileMenu = app.menuBars.menuBarItems["File"]
        XCTAssertTrue(fileMenu.waitForExistence(timeout: 12), app.debugDescription)
        fileMenu.click()
        let importItem = fileMenu.menuItems["Import Existing Archive…"]
        XCTAssertTrue(importItem.waitForExistence(timeout: 8), app.debugDescription)
        importItem.click()

        // Step 1: Source & Metadata
        let chooseSource = app.buttons["migrationWizard.chooseSource"].firstMatch
        XCTAssertTrue(chooseSource.waitForExistence(timeout: 12), app.debugDescription)
        chooseSource.click()

        let chooseMeta = app.buttons["migrationWizard.chooseMetadata"].firstMatch
        XCTAssertTrue(chooseMeta.waitForExistence(timeout: 8), app.debugDescription)
        chooseMeta.click()

        let detectedNote = app.staticTexts["migrationWizard.detectedPresetNote"].firstMatch
        XCTAssertTrue(detectedNote.waitForExistence(timeout: 8), app.debugDescription)
        try captureShot(app, name: "migration-wizard-step1-source")

        let scanButton = app.buttons["migrationWizard.scanButton"].firstMatch
        XCTAssertTrue(scanButton.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        scanButton.click()

        // Step 2: Mapping & Review
        let approveAll = app.buttons["migrationWizard.approveAll"].firstMatch
        XCTAssertTrue(approveAll.waitForExistence(timeout: 15), app.debugDescription)
        approveAll.click()

        let continueToDest = app.buttons["migrationWizard.continueToDestination"].firstMatch
        XCTAssertTrue(continueToDest.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        try captureShot(app, name: "migration-wizard-step2-mapping-review")
        continueToDest.click()

        // Step 3: Destination & Filing
        let chooseDest = app.buttons["migrationWizard.chooseDestination"].firstMatch
        XCTAssertTrue(chooseDest.waitForExistence(timeout: 12), app.debugDescription)
        chooseDest.click()

        let destValid = app.staticTexts["migrationWizard.destinationValid"].firstMatch
        XCTAssertTrue(destValid.waitForExistence(timeout: 8), app.debugDescription)

        let fileButton = app.buttons["migrationWizard.fileButton"].firstMatch
        XCTAssertTrue(fileButton.wait(for: \.isEnabled, toEqual: true, timeout: 8), app.debugDescription)
        fileButton.click()

        let receipt = app.staticTexts["migrationWizard.receiptText"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 25), app.debugDescription)
        try captureShot(app, name: "migration-wizard-step3-receipt")

        // Confirm source stayed strictly read-only
        XCTAssertEqual(try Data(contentsOf: img1), original1)
        XCTAssertEqual(try Data(contentsOf: img2), original2)

        let continueToHandoff = app.buttons["migrationWizard.continueToHandoff"].firstMatch
        XCTAssertTrue(continueToHandoff.waitForExistence(timeout: 10), app.debugDescription)
        continueToHandoff.click()

        // Step 4: OCR Queue Handoff
        let sendButton = app.buttons["migrationWizard.sendToOCRQueue"].firstMatch
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), app.debugDescription)
        try captureShot(app, name: "migration-wizard-step4-handoff")
        sendButton.click()

        let status = app.staticTexts["migrationWizard.handoffStatus"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 12), app.debugDescription)
        try captureShot(app, name: "migration-wizard-step4-handed-off")

        let doneButton = app.buttons["migrationWizard.doneButton"].firstMatch
        XCTAssertTrue(doneButton.waitForExistence(timeout: 8), app.debugDescription)
        doneButton.click()

        // Verify Process Files received the staged Migration Kit batch
        let intakeText = app.staticTexts["Approved Migration Kit metadata and containers"].firstMatch
        let intakeAny = app.descendants(matching: .any)["Approved Migration Kit metadata and containers"].firstMatch
        let received = intakeText.waitForExistence(timeout: 12) || intakeAny.waitForExistence(timeout: 4)
        XCTAssertTrue(received, app.debugDescription)
        try captureShot(app, name: "migration-wizard-process-files-handoff")
    }
}
