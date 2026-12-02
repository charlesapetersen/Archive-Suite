import AppKit
import XCTest

// W40.live-capture-queued-card-verify (S-076) — does the next queued Live Capture tag card open with its own
// segment's values? The test stands in for the phone over loopback: it reads the LAN port and token from the
// READY file, posts two synthetic one-page document segments with distinct dates and qualities, and saves
// the cards by hand. Apple Vision with No tagging, so no key and no money.
//
//   queued   — both segments are complete before the first Save. After saving card 1, the open card must show
//              segment 2's date and quality and no subject; Save on it must record segment 2's own values.
//   separate — the same two segments, the second sent only after card 1 has closed: the reference.
//
// Each phase records what the second card showed and what the session manifest kept, then files both PDFs.
// It runs only in `PROCESSOR_JOURNEY=queuedcard ops/gui/vm-gui-runner.sh processor xcuitest`.
@MainActor
final class LiveCaptureQueuedCardUITests: XCTestCase {
    private var app: XCUIApplication!
    private var scratchRoot: URL!

    private struct Segment {
        let id: String
        let year: Int
        let month: Int
        let quality: String
        let shownDate: String
        let shownQuality: String
    }

    private let first = Segment(id: "s076-first", year: 1961, month: 2, quality: "Q2",
                                shownDate: "Feb 1961", shownQuality: "2")
    private let second = Segment(id: "s076-second", year: 1962, month: 3, quality: "Q1",
                                 shownDate: "Mar 1962", shownQuality: "1")
    private let firstSubject = "Scratch S076 Peregrine"

    override func setUp() async throws {
        continueAfterFailure = true
        guard ProcessInfo.processInfo.environment["S076_QUEUED"] == "1" else {
            throw XCTSkip("S-076 check: runs only under PROCESSOR_JOURNEY=queuedcard")
        }
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-s076-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratchRoot, withIntermediateDirectories: true)
        print("[s076] scratch=\(scratchRoot.path)")
        app = .archiveProcessorUITestApp()
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    func testQueuedCardAgainstSeparateArrival() throws {
        let queued = try runPhase("queued", queueBoth: true)
        let separate = try runPhase("separate", queueBoth: false)
        print("[s076] RESULT queued=\(queued)")
        print("[s076] RESULT separate=\(separate)")

        // The reference must be right, or the comparison means nothing.
        XCTAssertEqual(separate.secondCardDate, second.shownDate, "separate: card 2 shows segment 2's date")
        XCTAssertTrue(separate.secondCardQuality.hasPrefix(second.shownQuality), "separate: card 2 quality")
        XCTAssertFalse(separate.secondCardHadFirstSubject, "separate: card 2 has no subject chip")
        XCTAssertEqual(separate.manifestSecond, "subjects=[] quality=1 year=1962 month=3")

        XCTAssertEqual(queued.secondCardDate, second.shownDate, "queued: card 2 shows segment 2's date")
        XCTAssertTrue(queued.secondCardQuality.hasPrefix(second.shownQuality), "queued: card 2 quality")
        XCTAssertFalse(queued.secondCardHadFirstSubject, "queued: card 2 has no subject chip from card 1")
        XCTAssertEqual(queued.manifestSecond, separate.manifestSecond,
                       "queued: Save on card 2 records what the separate run records")
        XCTAssertEqual(queued.manifestFirst, separate.manifestFirst, "card 1's record is the same either way")
        XCTAssertEqual(queued.filed, separate.filed, "the filed records match the separate run")
    }

    // MARK: One phase

    private struct PhaseResult: CustomStringConvertible {
        var firstCardDate = ""
        var firstCardQuality = ""
        var secondCardDate = ""
        var secondCardQuality = ""
        var secondCardHadFirstSubject = false
        var manifestFirst = ""
        var manifestSecond = ""
        var filed: [String] = []
        var description: String {
            "card1(date=\(firstCardDate), quality=\(firstCardQuality)) "
                + "card2(date=\(secondCardDate), quality=\(secondCardQuality), firstSubjectChip=\(secondCardHadFirstSubject)) "
                + "manifest{first: \(manifestFirst); second: \(manifestSecond)} filed=\(filed)"
        }
    }

    private func runPhase(_ name: String, queueBoth: Bool) throws -> PhaseResult {
        let root = scratchRoot.appendingPathComponent(name, isDirectory: true)
        let out = root.appendingPathComponent("out", isDirectory: true)
        let backup = root.appendingPathComponent("backup", isDirectory: true)
        for dir in [out, backup] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let ready = root.appendingPathComponent("ready.txt")
        app.terminate()
        app.launchArguments = UITestLaunch.arguments([
            "-APUITestMode",
            "-APUITestOutputDirectory", out.path,
            "-liveProcessingMode", "live",
            "-useAppleVision", "YES", "-visionUseLLMJudgment", "NO",
            "-useGateway", "NO", "-useLocalAgent", "NO",
            "-taggingModeRaw", "none",
            "-rotationModeRaw", "off", "-reviewRotation", "NO", "-mergeDocuments", "NO",
            "-tagVocabulary", "", "-outputDirectory", out.path
        ])
        app.launchEnvironment = [
            "ARCHIVEPROC_HEADLESS": "1",
            "ARCHIVEPROC_TEST_STATE_ROOT": root.appendingPathComponent("state").path,
            "ARCHIVEPROC_TEST_BACKUP_ROOT": backup.path,
            "LIVECAPTURE_AUTOSTART": "1",
            "LIVECAPTURE_TRANSPORT": "lan",
            "LIVECAPTURE_READYFILE": ready.path,
            "LIVECAPTURE_TESTOUT": out.path
        ]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the Processor window must appear")
        let phone = try LoopbackPhone(readyFile: ready)
        var result = PhaseResult()

        try phone.send(first)
        if queueBoth { try phone.send(second) }

        let save = app.buttons["Save ▸"]
        XCTAssertTrue(save.waitForExistence(timeout: 120), "\(name): card 1 must appear")
        settle()
        result.firstCardDate = dateShown()
        result.firstCardQuality = qualityShown()
        attachScreenshot("s076-\(name)-card1-open")
        app.typeText(firstSubject)
        app.typeKey(.return, modifierFlags: [])
        settle()
        attachScreenshot("s076-\(name)-card1-filled")
        save.click()

        if !queueBoth {
            // Reference: card 1 must close before segment 2 is sent.
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 30), .completed, "\(name): card 1 closes")
            XCTAssertTrue(waitForManifest(backup, timeout: 30) { $0[self.first.id] != nil },
                          "\(name): card 1's Save reaches the manifest")
            try phone.send(second)
        } else {
            let saved = waitForManifest(backup, timeout: 30) { $0[self.first.id] != nil }
            if !saved {
                let found = files(under: backup).filter { $0.lastPathComponent.hasSuffix(".json") }
                print("[s076] \(name) after card 1 Save: json files=\(found.map(\.path)) manifest=\(manifestDump(backup))")
            }
            XCTAssertTrue(saved, "\(name): card 1's Save reaches the manifest")
        }

        // The second card: give it time to present (a queued one is already open).
        XCTAssertTrue(save.waitForExistence(timeout: 120), "\(name): card 2 must appear")
        let dateDeadline = Date().addingTimeInterval(20)
        while dateShown() != second.shownDate, Date() < dateDeadline { settle() }
        settle()
        result.secondCardDate = dateShown()
        result.secondCardQuality = qualityShown()
        result.secondCardHadFirstSubject = app.sheets.firstMatch.staticTexts[firstSubject].exists
            || app.staticTexts[firstSubject].exists
        attachScreenshot("s076-\(name)-card2-open")
        print("[s076] \(name) card2 tree:\n\(app.sheets.firstMatch.debugDescription)")
        // Save card 2 exactly as it was offered: no typing.
        save.click()
        XCTAssertTrue(waitForManifest(backup, timeout: 30) { $0[self.second.id] != nil },
                      "\(name): card 2's Save reaches the manifest")
        let tags = manifestTags(backup)
        result.manifestFirst = tags[first.id] ?? "missing"
        result.manifestSecond = tags[second.id] ?? "missing"
        print("[s076] \(name) manifest=\(manifestDump(backup))")

        try phone.finish()
        try finishAndFinalize(collection: "S076 \(name)")
        let pdfs = waitForPDFs(in: out, count: 2, timeout: 180)
        XCTAssertEqual(pdfs.count, 2, "\(name): two PDFs filed: \(pdfs.map(\.lastPathComponent))")
        result.filed = pdfs.map { catalogueSummary(of: $0) }.sorted()
        attachScreenshot("s076-\(name)-finalized")
        return result
    }

    // MARK: Card reading

    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(1)) }

    private func dateShown() -> String {
        let field = app.textFields["ap.date.own"]
        guard field.exists else { return "<no field>" }
        return (field.value as? String) ?? ""
    }

    private func qualityShown() -> String {
        let picker = app.sheets.firstMatch.popUpButtons.firstMatch
        guard picker.exists else { return "<no picker>" }
        return (picker.value as? String) ?? picker.label
    }

    private func finishAndFinalize(collection: String) throws {
        let finish = app.descendants(matching: .any)["live.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 60), "Finish appears once photos are in")
        let deadline = Date().addingTimeInterval(600)
        while !(finish.label.contains("(2)") && finish.isEnabled), Date() < deadline { settle() }
        XCTAssertTrue(finish.label.contains("(2)"), "both segments staged before Finish: '\(finish.label)'")
        finish.click()
        let finalize = app.buttons["Finalize & move files"]
        XCTAssertTrue(finalize.waitForExistence(timeout: 60), "Finish opens the collection finalize sheet")
        let name = app.textFields["Collection name"]
        if name.exists {
            name.click()
            name.typeKey("a", modifierFlags: .command)
            name.typeText(collection)
        }
        finalize.click()
    }

    // MARK: Files

    private func manifestURL(_ backup: URL) -> URL? {
        files(under: backup).first { $0.lastPathComponent == "manifest.json" && !$0.pathComponents.contains("_processed") }
    }

    private func manifestObject(_ backup: URL) -> [String: Any]? {
        guard let url = manifestURL(backup), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func manifestDump(_ backup: URL) -> String {
        guard let url = manifestURL(backup), let data = try? Data(contentsOf: url) else { return "<none>" }
        return String(decoding: data, as: UTF8.self)
    }

    /// groupId → "subjects=[…] quality=N year=Y month=M" from the manifest's Mac tag decisions.
    private func manifestTags(_ backup: URL) -> [String: String] {
        guard let root = manifestObject(backup), let mac = root["macTags"] as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (id, raw) in mac {
            guard let t = raw as? [String: Any] else { continue }
            let subjects = (t["subjects"] as? [String]) ?? []
            let year = (t["year"] as? Int).map(String.init) ?? "nil"
            let month = (t["month"] as? Int).map(String.init) ?? "nil"
            out[id] = "subjects=\(subjects) quality=\((t["quality"] as? Int) ?? 0) year=\(year) month=\(month)"
        }
        return out
    }

    private func waitForManifest(_ backup: URL, timeout: TimeInterval, _ done: ([String: String]) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if done(manifestTags(backup)) { return true }
            settle()
        } while Date() < deadline
        return false
    }

    private func waitForPDFs(in dir: URL, count: Int, timeout: TimeInterval) -> [URL] {
        let deadline = Date().addingTimeInterval(timeout)
        var found: [URL] = []
        repeat {
            found = files(under: dir).filter { $0.pathExtension.lowercased() == "pdf" }
            if found.count >= count { break }
            settle()
        } while Date() < deadline
        return found
    }

    private func files(under dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return e.compactMap { $0 as? URL }.filter { !$0.hasDirectoryPath }.sorted { $0.path < $1.path }
    }

    /// The filed record's subjects, date and quality from the catalogue companion, without the file name.
    private func catalogueSummary(of pdf: URL) -> String {
        let companion = pdf.appendingPathExtension("archivesuite.json")
        guard let data = try? Data(contentsOf: companion),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "\(pdf.lastPathComponent): no companion" }
        var quality = "none"
        if let q = ((root["fileFields"] as? [String: Any])?["quality"] as? [String: Any])?["value"] as? Int {
            quality = "Q\(q)"
        }
        var subjects: [String] = []
        var date = "none"
        if let docs = root["documents"] as? [[String: Any]],
           let fields = docs.first(where: { $0["fields"] is [String: Any] })?["fields"] as? [String: Any] {
            subjects = ((fields["subjects"] as? [String: Any])?["value"] as? [String]) ?? []
            if let d = ((fields["documentDate"] as? [String: Any])?["value"] as? [String: Any])?["date"] as? String {
                date = d
            }
        }
        return "date=\(date) quality=\(quality) subjects=\(subjects)"
    }

    private func attachScreenshot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let path = scratchRoot.appendingPathComponent("\(name).png")
        if (try? screenshot.pngRepresentation.write(to: path, options: .atomic)) != nil {
            print("[shot] \(name): wrote \(path.path)")
        }
    }

    // MARK: The stand-in phone

    /// Posts what the companion posts for a one-page document segment, over loopback, with the session token.
    private final class LoopbackPhone {
        let base: URL
        let token: String
        let sender = UUID().uuidString
        private var revision: Int64 = 0

        private final class Reply: @unchecked Sendable {
            var status = -1
            var failure: String?
        }

        init(readyFile: URL) throws {
            let deadline = Date().addingTimeInterval(60)
            var line = ""
            while Date() < deadline {
                line = (try? String(contentsOf: readyFile, encoding: .utf8)) ?? ""
                if line.contains("LIVECAPTURE_READY") { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
            func field(_ key: String) -> String? {
                line.split(separator: " ").first { $0.hasPrefix("\(key)=") }
                    .map { String($0.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            guard let port = field("port"), let token = field("token"), !token.isEmpty,
                  let base = URL(string: "http://127.0.0.1:\(port)") else {
                throw NSError(domain: "s076", code: 1, userInfo: [NSLocalizedDescriptionKey: "no READY line: \(line)"])
            }
            self.base = base
            self.token = token
        }

        func send(_ s: Segment) throws {
            try post("/photo", body: Self.jpeg(label: "\(s.id) \(s.year)-\(s.month)"), headers: [
                "X-Group": s.id, "X-Seq": "0", "X-Type": "document", "X-Device": "s076-loopback",
                "X-Quality": s.quality, "X-Year": "\(s.year)", "X-Month": "\(s.month)",
                "Content-Type": "image/jpeg"
            ])
            try post("/segment/complete", body: Data(), headers: [
                "X-Group": s.id, "X-Quality": s.quality, "X-Year": "\(s.year)", "X-Month": "\(s.month)"
            ])
            try status()
        }

        func finish() throws {
            try status()
            try post("/session/complete", body: Data(), headers: [:])
        }

        private func status() throws {
            revision += 1
            try post("/phone/status", body: Data(), headers: [
                "X-Pending": "0", "X-Phone-Sender": sender, "X-Phone-Status-Revision": "\(revision)"
            ])
        }

        private func post(_ path: String, body: Data, headers: [String: String]) throws {
            var req = URLRequest(url: base.appendingPathComponent(String(path.dropFirst())))
            req.httpMethod = "POST"
            req.httpBody = body
            req.timeoutInterval = 30
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let reply = Reply()
            let done = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: req) { data, response, error in
                reply.status = (response as? HTTPURLResponse)?.statusCode ?? -1
                if let error { reply.failure = error.localizedDescription }
                else if reply.status != 200 { reply.failure = String(decoding: data ?? Data(), as: UTF8.self) }
                done.signal()
            }.resume()
            // Wait on the run loop so the app under test is never starved by a blocked runner thread.
            let deadline = Date().addingTimeInterval(35)
            while done.wait(timeout: .now()) == .timedOut, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            print("[s076] POST \(path) \(headers["X-Group"] ?? "") → \(reply.status)")
            if reply.status != 200 {
                throw NSError(domain: "s076", code: reply.status, userInfo: [
                    NSLocalizedDescriptionKey: "POST \(path) failed: \(reply.status) \(reply.failure ?? "")"])
            }
        }

        static func jpeg(label: String) -> Data {
            let size = NSSize(width: 900, height: 1200)
            let image = NSImage(size: size, flipped: false) { rect in
                NSColor.white.setFill(); rect.fill()
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 48),
                                                            .foregroundColor: NSColor.black]
                ("Scratch page\n" + label as NSString).draw(at: NSPoint(x: 80, y: 900), withAttributes: attrs)
                return true
            }
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
            else { return Data() }
            return data
        }
    }
}
