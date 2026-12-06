import AppKit
import XCTest

/// W49.proc-s072-verify (S-072): Improve OCR on Flagged Files over a scratch folder whose only PDF has a malformed
/// catalogue companion, then again with a valid flagged pair added. It records what the person is told each time;
/// it asserts only the selection rule (a broken companion is not a flag), so it stays green in the gate whatever the
/// wording. A fix for S-072 adds its assertions on the two messages here. Scratch files only, no network, $0.
/// Run: VM_KEEP=1 ONLY_TESTING=ArchiveProcessorUITests/FlaggedFinderMessageUITests ops/gui/vm-gui-runner.sh processor xcuitest
@MainActor
final class FlaggedFinderMessageUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratch: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("s072-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        app = .archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestOutputDirectory", scratch.appendingPathComponent("out").path
        ])
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": scratch.appendingPathComponent("state").path
        ]
    }

    override func tearDown() async throws { app?.terminate(); app = nil }

    func testBrokenCompanionMessageAloneAndBesideAFlaggedPair() throws {
        let box = scratch.appendingPathComponent("S072 Box", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        try makePDF(box.appendingPathComponent("Broken.pdf"))
        try Data("{".utf8).write(to: box.appendingPathComponent("Broken.pdf.archivesuite.json"))

        app.launch(); app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))

        // 1. Only the PDF whose record cannot be read.
        chooseFolderForFlaggedFiles(box)
        let alone = alertText()
        print("[s072] broken alone: alert=\(alone ?? "<none>") dialog=\(dialogFiles())")
        shot("s072-broken-alone")
        XCTAssertNotNil(alone, "an empty result is reported")
        XCTAssertTrue(alone?.contains("1 catalogue record could not be read") == true,
                      "S-072: unreadable catalogue record must be reported when nothing is flagged: \(alone ?? "<none>")")
        XCTAssertFalse(dialog.exists, "a broken companion is not a flag")
        dismissAnySheetButton("OK")
        XCTAssertNil(alertText(timeout: 2), "the alert is dismissed")

        // 2. The same folder with a valid flagged pair added.
        let flagged = box.appendingPathComponent("Flagged.pdf")
        try makePDF(flagged)
        try flaggedCompanion().write(to: box.appendingPathComponent("Flagged.pdf.archivesuite.json"))
        chooseFolderForFlaggedFiles(box)
        XCTAssertTrue(dialog.waitForExistence(timeout: 20), "the flagged pair opens Improve OCR")
        let warning = dialog.descendants(matching: .any)["ap.reocr.finderWarning"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "S-072: finder warning banner appears inside Improve OCR")
        let warningText = warning.label.isEmpty ? "\(warning.value ?? "")" : warning.label
        let files = dialogFiles()
        print("[s072] broken beside flagged: warning=\(warningText) dialog=\(files)")
        shot("s072-broken-beside-flagged")
        XCTAssertTrue(warningText.contains("1 catalogue record could not be read"),
                      "S-072: unreadable catalogue record must be reported beside flagged files: \(warningText)")
        XCTAssertTrue(files.contains("Flagged.pdf") && !files.contains("Broken.pdf"), "selection rule unchanged: \(files)")
    }

    /// W49.proc-s077-verify (S-077): unreadable subfolder count must still be reported when nothing is flagged.
    func testUnreadableFolderReportedWhenNothingIsFlagged() throws {
        let box = scratch.appendingPathComponent("S077 Box", isDirectory: true)
        let locked = box.appendingPathComponent("LockedSubfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try makePDF(box.appendingPathComponent("Clean.pdf"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        app.launch(); app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))

        chooseFolderForFlaggedFiles(box)
        let msg = alertText()
        print("[s077] locked subfolder alone: alert=\(msg ?? "<none>")")
        XCTAssertTrue(msg?.contains("1 folder could not be read") == true,
                      "S-077: unreadable folder count must be reported when nothing is flagged: \(msg ?? "<none>")")
        XCTAssertFalse(dialog.exists)
        dismissAnySheetButton("OK")
    }

    func testUnreadableFinderTagsReportedForPDFWithoutCompanion() throws {
        let box = scratch.appendingPathComponent("S100 Box", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let pdf = box.appendingPathComponent("Unreadable-tags.pdf")
        try makePDF(pdf)
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny readextattr", pdf.path]
        try chmod.run()
        chmod.waitUntilExit()
        XCTAssertEqual(chmod.terminationStatus, 0)
        let read = getxattr(pdf.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0)
        let readError = errno
        XCTAssertEqual(read, -1)
        XCTAssertEqual(readError, EACCES, "The fixture must deny reading extended attributes")

        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        chooseFolderForFlaggedFiles(box)
        let message = alertText()
        print("[s100] unreadable Finder tags: \(message ?? "<none>")")
        shot("s100-unreadable-finder-tags")
        XCTAssertTrue(message?.contains("1 catalogue record could not be read") == true, message ?? "<none>")
        XCTAssertFalse(dialog.exists)
        dismissAnySheetButton("OK")
    }

    private var dialog: XCUIElement { app.descendants(matching: .any)["ap.reocr.dialog"] }

    private func chooseFolderForFlaggedFiles(_ folder: URL) {
        let item = app.menuBars.menuItems["Improve OCR on Flagged Files…"]
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.click()
        let choose = app.buttons["Find Flagged Files"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10), app.debugDescription)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(folder.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(choose.waitForExistence(timeout: 5) && choose.isEnabled, app.debugDescription)
        choose.click()
        XCTAssertTrue(choose.waitForNonExistence(timeout: 10))
    }

    /// The Improve OCR alert's text, whichever way SwiftUI presents it (alert window or sheet).
    private func alertText(timeout: TimeInterval = 15) -> String? {
        let titled = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Improve OCR' OR value == 'Improve OCR'"))
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for container in [app.alerts.firstMatch, app.sheets.firstMatch, app.dialogs.firstMatch] where container.exists {
                let texts = container.staticTexts.allElementsBoundByIndex
                    .map { $0.label.isEmpty ? "\($0.value ?? "")" : $0.label }.filter { !$0.isEmpty }
                if texts.contains("Improve OCR") || titled.firstMatch.exists, container.buttons["OK"].exists {
                    return texts.joined(separator: " | ")
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return nil
    }

    private func dismissAnySheetButton(_ title: String) {
        for container in [app.alerts.firstMatch, app.sheets.firstMatch, app.dialogs.firstMatch] where container.buttons[title].exists {
            container.buttons[title].click()
        }
    }

    private func dialogFiles() -> [String] {
        guard dialog.exists else { return [] }
        return dialog.staticTexts.allElementsBoundByIndex
            .map { $0.label.isEmpty ? "\($0.value ?? "")" : $0.label }.filter { $0.hasSuffix(".pdf") }
    }

    private func makePDF(_ url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        context.beginPDFPage(nil); context.fill(CGRect(x: 72, y: 72, width: 100, height: 20)); context.endPDFPage()
        context.closePDF()
    }

    /// A schema-1 catalogue record whose file fields set OCR Poor (`SPEC/catalogue.md`), as Processor writes it.
    private func flaggedCompanion() throws -> Data {
        let file = UUID().uuidString, document = UUID().uuidString, source = UUID().uuidString
        func page(_ index: Int, _ role: String) -> [String: Any] {
            ["id": UUID().uuidString, "physicalIndex": index, "documentID": document, "sourcePageID": source, "role": role]
        }
        let record: [String: Any] = [
            "schema": 1, "fileID": file, "contentRevision": UUID().uuidString, "revision": UUID().uuidString,
            "parents": [], "pages": [page(0, "image"), page(1, "text")],
            "documents": [["id": document, "ownerFileID": file, "fields": [String: Any]()]],
            "fileFields": ["ocrPoor": ["state": "value", "value": true, "origin": "user", "fieldRevision": UUID().uuidString]]
        ]
        return try JSONSerialization.data(withJSONObject: record, options: .sortedKeys)
    }

    private func shot(_ name: String) {
        let screenshot = app.screenshot(), path = scratch.appendingPathComponent("\(name).png")
        let attachment = XCTAttachment(screenshot: screenshot); attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
        if (try? screenshot.pngRepresentation.write(to: path)) != nil { print("[shot] \(name): wrote \(path.path)") }
    }
}
