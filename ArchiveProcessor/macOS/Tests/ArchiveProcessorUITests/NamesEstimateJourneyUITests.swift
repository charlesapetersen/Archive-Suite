import AppKit
import Vision
import XCTest

/// W49.proc-s044-check: independent user-path check, never calls ProcessFilesTestDriver or the old repro script.
/// Opt in: PROCESSOR_JOURNEY=namesestimate ops/gui/vm-gui-runner.sh processor xcuitest
/// A deterministic guest-loopback gateway returns letters. No real keys, corpus, uploads or spend.
@MainActor
final class NamesEstimateJourneyUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratch: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["S044_GATEWAY"] == "1" else {
            throw XCTSkip("S-044: runs only under PROCESSOR_JOURNEY=namesestimate")
        }
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("s044-user-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        app = .archiveProcessorUITestApp()
    }

    override func tearDown() async throws { app?.terminate(); app = nil }

    func testNamesRankedByInterviewAddsEstimatedCall() throws {
        let initialCalls = try gatewayCalls()
        let input = scratch.appendingPathComponent("in"), output = scratch.appendingPathComponent("out")
        for dir in [input, output] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        try makeLetter(at: input.appendingPathComponent("letter.png"))
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode", "-APUITestStandInGateway", "-APUITestInputImages", input.path,
            "-APUITestOutputDirectory", output.path, "-outputDirectory", output.path,
            "-useGateway", "YES", "-gatewayLocalModel", "NO", "-useAppleVision", "NO", "-useLocalAgent", "NO",
            "-gatewayBaseURL", "http://127.0.0.1:18472/v1", "-gatewayModelID", "s044-priced",
            "-gatewayUpstreamProvider", "Anthropic",
            "-taggingModeRaw", "automatic", "-enableCollectionSegmentation", "NO",
            "-segmentationApproach", "manual", "-rotationModeRaw", "off", "-reviewRotation", "NO",
            "-mergeDocuments", "NO", "-batchMode", "NO", "-tagVocabulary", "",
            "-sendPreviousImage", "NO", "-imageResolutionPercent", "100", "-contextCharCount", "0",
            "-skipAlreadyProcessed", "NO", "-preOCRedInput", "NO"
        ])
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": scratch.appendingPathComponent("state").path
        ]
        app.launch(); app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.descendants(matching: .any)["ap.ocr.resumeRun"].exists)
        // Enter numeric prices through their real fields. Launch arguments are strings, while
        // GatewayConfig reads stored numeric values; the earlier driver bypasses that distinction.
        app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Advanced"))
        for (label, price) in [("Input $/1M tokens", "2"), ("Output $/1M tokens", "10")] {
            let field = app.settingsWindow.textFields[label]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            for _ in 0..<15 where !field.isHittable {
                app.settingsWindow.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -180)
            }
            field.click(); field.typeKey("a", modifierFlags: .command); field.typeText(price)
            field.typeKey(.tab, modifierFlags: [])
        }
        shot("s044-gateway-prices")
        app.settingsWindow.typeKey("w", modifierFlags: .command)
        shot("s044-launched")
        let before = estimateText()
        print("[s044] estimate before names: \(before)")
        XCTAssertTrue(before.contains("$0.0213"), "OCR uses the entered $2/$10 gateway prices")
        XCTAssertFalse(before.contains("Names:"), "unranked Names adds no estimate row")
        // One metadata call per document prices tags, date, names and item fields (W49.proc-metadata-unified-apply):
        // $0.0213 OCR + $0.0038 Tagging + $0.0009 Dating.
        XCTAssertTrue(before.contains("$0.0260"))
        shot("s044-before-names")
        app.showSettingsWindow()
        XCTAssertTrue(app.showSettingsPanel("Processing"))
        let answer = app.buttons["Answer…"]
        // Scope is collapsed until a collection is customized (4681fcbad); the collection's questions are inside it.
        if !answer.waitForExistence(timeout: 3) { app.expandScopeDisclosure() }
        XCTAssertTrue(answer.waitForExistence(timeout: 10)); answer.click()
        let save = app.descendants(matching: .any)["ap.advisor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        // The ranking is under the Advisor's "More about this material" (W49.proc-settings-advisor-advanced).
        let more = app.descendants(matching: .any)["ap.advisor.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5)); more.click()
        let up = app.buttons["Move Names of people and places up"]
        let scroll = app.sheets.scrollViews.firstMatch
        for _ in 0..<15 where !up.isHittable { scroll.scroll(byDeltaX: 0, deltaY: -180) }
        XCTAssertTrue(up.exists && up.isHittable, "the Advisor offers ranking Names")
        // The arrow can become hittable while the neighbouring number is still clipped by the Form.
        scroll.scroll(byDeltaX: 0, deltaY: -220)
        // The fresh collection inherits the default three priorities. Establish the control in the UI,
        // rather than assuming that the VM's general settings have never changed.
        let namesWeight = app.textFields["ap.advisor.weight.names"]
        XCTAssertTrue(namesWeight.exists)
        XCTAssertEqual(namesWeight.value as? String, "0", "Names starts unranked")
        XCTAssertFalse(app.buttons["Move Names of people and places down"].isEnabled, "Names starts last")
        print("[s044] control: Names last, weight 0")
        // Include names without dropping one of the three existing priorities when it is moved up.
        shot("s044-names-unranked-in-advisor")
        XCTAssertTrue(namesWeight.isHittable)
        namesWeight.click(); app.typeKey("a", modifierFlags: .command); app.typeText("10")
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertEqual(namesWeight.value as? String, "10", "the positive weight was entered by hand")
        for _ in 0..<3 where up.isEnabled { up.click() }
        shot("s044-names-first-in-advisor")
        save.click()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        app.settingsWindow.typeKey("w", modifierFlags: .command)
        let after = estimateText()
        print("[s044] estimate after names: \(after)")
        XCTAssertFalse(after.contains("Names:"), "the one metadata call reads the names; no separate names row")
        XCTAssertEqual(after, before, "ranking Names leaves the estimate as it was")
        shot("s044-after-names")
        let start = app.descendants(matching: .any)["ap.ocr.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10) && start.isEnabled, "real Start is enabled")
        start.click()
        let review = app.windows.containing(.staticText, identifier: "Document Segmentation Review").firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 120), "manual segmentation opens its review")
        shot("s044-segmentation-review")
        app.typeKey(.return, modifierFlags: [])
        let complete = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Complete'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 180), "the real run reaches final review")
        shot("s044-final-review")
        complete.click()
        let deadline = Date().addingTimeInterval(30)
        var senders: [String] = []
        repeat {
            senders = quotedSenders(output)
            if !senders.isEmpty { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date() < deadline
        let allCalls = try gatewayCalls()
        XCTAssertEqual(Array(allCalls.prefix(initialCalls.count)), initialCalls, "the stand-in stayed up through this run")
        let calls = Array(allCalls.dropFirst(initialCalls.count))
        let kinds = Dictionary(grouping: calls, by: { $0["kind"] ?? "missing" }).mapValues(\.count)
        print("[s044] calls: \(kinds); quoted senders in the catalogue: \(senders)")
        XCTAssertEqual(kinds["ocr"], 1)
        XCTAssertEqual(kinds["metadata"], 1, "one metadata request for the letter")
        XCTAssertNil(kinds["tagging"]); XCTAssertNil(kinds["names"], "no separate names request")
        XCTAssertEqual(senders, ["Ada Lovelace"], "the one call's names reached the catalogue record")
        // The measured route sends the one call, with the page image, to its measured model (DateRoute.gatewayModel).
        XCTAssertTrue(calls.filter { $0["kind"] == "metadata" }.allSatisfy { $0["model"] == "gemini-3.7-flash" })
        print("[s044] CONFIRMED: collection interview → real Start → one metadata request carries the names; estimate unchanged")
    }

    // S-048 regression (W49.proc-fix-s048; the repro was W49.proc-s048-verify, then W49.proc-s048-check on Claude): the
    // same photo added once, chosen twice, chosen again by another name (its `/private` name, or through a linked
    // folder: the Open panel cannot select a linked file itself), and chosen then dropped from Finder. Each route lists one row and sends one OCR request, and the run writes one PDF.
    // The loopback gateway records the image bytes, so a second read cannot hide. No provider can bill this test.
    func testRepeatedAddListsThePhotoOnce() throws {
        for method in ["once", "picker", "other name", "Finder drop"] {
            let run = scratch.appendingPathComponent("check-\(UUID().uuidString)")
            let input = run.appendingPathComponent("in"), output = run.appendingPathComponent("out")
            let links = run.appendingPathComponent("links")
            for folder in [input, output, links] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            let photo = input.appendingPathComponent("check-photo.png")
            try makeLetter(at: photo)
            let before = try gatewayCalls().count, imagesBefore = try gatewayImages().count
            app.launchArguments = UITestLaunch.arguments([
                "-APUITestMode", "-APUITestStandInGateway",
                "-APUITestOutputDirectory", output.path, "-outputDirectory", output.path,
                "-useGateway", "YES", "-gatewayLocalModel", "NO", "-useAppleVision", "NO", "-useLocalAgent", "NO",
                "-gatewayBaseURL", "http://127.0.0.1:18472/v1", "-gatewayModelID", "s048-check",
                "-gatewayUpstreamProvider", "Anthropic", "-taggingModeRaw", "none",
                "-enableCollectionSegmentation", "NO", "-rotationModeRaw", "off", "-reviewRotation", "NO",
                "-outputImageFile", "NO", "-mergeDocuments", "NO", "-batchMode", "NO",
                "-sendPreviousImage", "NO", "-useInstitutionalComputeImport", "NO",
                "-skipAlreadyProcessed", "YES", "-preOCRedInput", "NO"
            ])
            app.launchEnvironment = [
                "ARCHIVEPROC_HEADLESS": "1",
                "ARCHIVEPROC_TEST_STATE_ROOT": scratch.appendingPathComponent("state").path
            ]
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["ap.ocr.dropZone"].waitForExistence(timeout: 15))
            XCTAssertFalse(app.descendants(matching: .any)["ap.ocr.resumeRun"].exists)
            let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'check-photo' OR value BEGINSWITH 'check-photo'"))
            addThroughPicker(photo)
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
            XCTAssertEqual(rows.count, 1)
            switch method {
            case "picker": addThroughPicker(photo)
            case "other name":
                // The other name of a temporary folder, or, where the runner's folder has none, a linked folder.
                let path = photo.path
                var other = path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count))
                    : path.hasPrefix("/var/") ? "/private" + path : ""
                if other.isEmpty {
                    let folder = links.appendingPathComponent("in-link")
                    try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: input)
                    other = folder.appendingPathComponent(photo.lastPathComponent).path
                }
                XCTAssertTrue(FileManager.default.fileExists(atPath: other), "\(other) names the same file")
                print("[s048-fix] other name: adding \(other) after \(path)")
                addThroughPicker(URL(fileURLWithPath: other))
            case "Finder drop": dragFromFinder(photo, to: rows.firstMatch)
            default: break
            }
            if method != "once" {
                let note = app.staticTexts["ap.files.repeatNote"]
                XCTAssertTrue(note.waitForExistence(timeout: 10), "the repeat is named, not silently dropped")
                print("[s048-fix] \(method): note=\(note.value ?? note.label)")
            }
            XCTAssertEqual(rows.count, 1, "rows before Start")
            shot("s048-fix-\(method.replacingOccurrences(of: " ", with: "-"))")
            let inputs = try FileManager.default.contentsOfDirectory(atPath: input.path)
            XCTAssertEqual(inputs, [photo.lastPathComponent], "the only file every add can name")
            app.descendants(matching: .any)["ap.ocr.start"].click()
            let finished = app.staticTexts.matching(NSPredicate(format:
                "label BEGINSWITH 'Done.' OR value BEGINSWITH 'Done.' OR label BEGINSWITH 'Catalogue filing' OR value BEGINSWITH 'Catalogue filing'"))
            XCTAssertTrue(finished.firstMatch.waitForExistence(timeout: 90), app.debugDescription)
            let status = finished.firstMatch.label.isEmpty ? "\(finished.firstMatch.value ?? "")" : finished.firstMatch.label
            let ocr = try gatewayCalls().dropFirst(before).filter { $0["kind"] == "ocr" }
            let images = Array(try gatewayImages().dropFirst(imagesBefore))
            let pdfs = try FileManager.default.contentsOfDirectory(atPath: output.path).filter { $0.hasSuffix(".pdf") }
            print("[s048-fix] \(method): status=\(status) rows=\(rows.count) ocr=\(ocr.count) images=\(images.count) PDFs=\(pdfs)")
            // S-240: the printed note-link pass reads each scan with accurate Vision. A guest with no working
            // accurate Vision (the Tart VM has no Neural Engine) cannot read page 1, and says so truthfully.
            let done = "Done. 1 succeeded, 0 failed."
            let unreadable = " ⚠️ Printed note links may be incomplete or go to the wrong note in 1 output PDF"
                + " (check-photo.png: PDF page 1 could not be read). Re-run it to try again."
            XCTAssertEqual(status, Self.accurateVisionWorks ? done : done + unreadable)
            XCTAssertEqual(ocr.count, 1)
            XCTAssertEqual(images.count, 1)
            XCTAssertEqual(pdfs, ["check-photo.pdf"])
            app.terminate()
        }
    }

    private func addThroughPicker(_ photo: URL) {
        app.buttons["Add Files…"].click()
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(photo.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(open.waitForExistence(timeout: 5) && open.isEnabled, app.debugDescription)
        open.click()
        XCTAssertTrue(open.waitForNonExistence(timeout: 10))
    }

    private func dragFromFinder(_ photo: URL, to row: XCUIElement) {
        let main = app.windows.firstMatch
        let rowFrame = row.frame
        let target = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        finder.typeKey("n", modifierFlags: .command)
        let window = finder.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        defer {
            finder.typeKey("w", modifierFlags: .command)
            app.activate()
        }
        finder.typeKey("g", modifierFlags: [.command, .shift])
        finder.typeText(photo.deletingLastPathComponent().path)
        finder.typeKey(.return, modifierFlags: [])
        finder.typeKey("2", modifierFlags: .command)
        let file = window.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR title == %@ OR value == %@",
            photo.lastPathComponent, photo.lastPathComponent, photo.lastPathComponent
        )).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), finder.debugDescription)
        // Keep the filename in reach while exposing the Processor row to its left.
        let title = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 12))
        let distance = max(0, rowFrame.midX + 40 - window.frame.minX)
        if distance > 0 {
            title.click(forDuration: 0.2, thenDragTo: title.withOffset(CGVector(dx: distance, dy: 0)))
        }
        print("[s048] Finder file \(file.frame), Finder window \(window.frame), Processor \(main.frame), row \(rowFrame)")
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .click(forDuration: 0.2, thenDragTo: target)
    }

    /// Whether this machine's accurate Vision text reader runs, as the note-link pass calls it.
    private static let accurateVisionWorks: Bool = {
        // Real text, so Vision runs its recognizer rather than stopping at an empty page.
        let letter = NSImage(size: NSSize(width: 600, height: 400))
        letter.lockFocus()
        NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 600, height: 400)).fill()
        "Dear friend,".draw(at: NSPoint(x: 40, y: 100),
            withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
        letter.unlockFocus()
        guard let image = letter.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        let works = (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil
        print("[s240] accurate Vision \(works ? "works" : "fails") on this machine")
        return works
    }()

    private func makeLetter(at url: URL) throws {
        let image = NSImage(size: NSSize(width: 600, height: 400))
        image.lockFocus()
        NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 600, height: 400)).fill()
        "12 March 1918\nDear friend,\nAda Lovelace".draw(at: NSPoint(x: 40, y: 100),
            withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
        image.unlockFocus()
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    private func gatewayCalls() throws -> [[String: String]] {
        try XCTUnwrap(try gatewayJSON("calls") as? [[String: String]])
    }

    private func gatewayImages() throws -> [String] {
        try XCTUnwrap(try gatewayJSON("images") as? [String])
    }

    private func gatewayJSON(_ path: String) throws -> Any {
        let request = URLRequest(url: URL(string: "http://127.0.0.1:18472/\(path)")!, timeoutInterval: 5)
        let reply = S044GatewayReply(), done = expectation(description: "guest loopback gateway answers")
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            reply.store(data, response); done.fulfill()
        }
        task.resume()
        guard XCTWaiter.wait(for: [done], timeout: 6) == .completed else {
            task.cancel(); throw URLError(.timedOut)
        }
        let (data, response) = reply.read()
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONSerialization.jsonObject(with: XCTUnwrap(data))
    }

    private func estimateText() -> [String] {
        XCTAssertTrue(app.staticTexts["Cost Estimate"].waitForExistence(timeout: 10))
        // Cost Estimate keeps two lines; its rows and the pricing note are behind Show breakdown (4681fcbad).
        let breakdown = app.descendants(matching: .any)["ap.ocr.costBreakdownToggle"].firstMatch
        if breakdown.waitForExistence(timeout: 5), breakdown.label == "Show breakdown" {
            breakdown.click()
            _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Estimates based on user-provided pricing' OR value BEGINSWITH 'Estimates based on user-provided pricing'"))
                .firstMatch.waitForExistence(timeout: 5)
        }
        let all = app.staticTexts.allElementsBoundByIndex.map { ($0.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? $0.label }
        guard let start = all.firstIndex(of: "Cost Estimate"),
              let end = all[start...].firstIndex(where: { $0.hasPrefix("Estimates based on user-provided pricing") }) else {
            print(app.debugDescription); XCTFail("priced Cost Estimate rows missing"); return []
        }
        let texts = Array(all[start...end])
        XCTAssertTrue(texts.contains(where: { $0.contains("$") }), "the check must see dollar figures, not unknown pricing")
        return texts
    }

    /// The senders a names read wrote into each filed PDF's `.archivesuite.json` catalogue companion: values whose
    /// evidence is an entity quote (a sender copied from the tags alone carries no evidence).
    private func quotedSenders(_ output: URL) -> [String] {
        let files = FileManager.default.enumerator(at: output, includingPropertiesForKeys: nil)
        return (files?.allObjects as? [URL] ?? []).filter { $0.lastPathComponent.hasSuffix(".archivesuite.json") }
            .flatMap { url -> [String] in
                guard let data = try? Data(contentsOf: url),
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let documents = json["documents"] as? [[String: Any]] else { return [] }
                return documents.flatMap { document -> [String] in
                    let senders = (document["fields"] as? [String: Any])?["senders"] as? [String: Any]
                    let evidence = senders?["evidence"] as? [[String: Any]] ?? []
                    return evidence.filter { $0["source"] as? String == "entity-quote" }
                        .flatMap { $0["observedValue"] as? [String] ?? [] }
                }
            }
    }

    private func shot(_ name: String) {
        let screenshot = app.screenshot(), path = scratch.appendingPathComponent("\(name).png")
        let attachment = XCTAttachment(screenshot: screenshot); attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
        if (try? screenshot.pngRepresentation.write(to: path)) != nil { print("[shot] \(name): wrote \(path.path)") }
    }
}

/// URLSession calls back off the UI thread; the lock protects the reply across that boundary.
private final class S044GatewayReply: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private var response: URLResponse?
    func store(_ data: Data?, _ response: URLResponse?) {
        lock.lock(); defer { lock.unlock() }
        self.data = data; self.response = response
    }
    func read() -> (Data?, URLResponse?) {
        lock.lock(); defer { lock.unlock() }
        return (data, response)
    }
}
