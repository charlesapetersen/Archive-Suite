import Foundation
import XCTest

/// W50.beta2-proc-r5-interactive-memory-followup: stepping through full-size scans in the two review windows that show
/// one scan at a time must not keep the scans already passed. Synthetic 2448 x 3264 JPEGs in the app's own temporary
/// directory (`-APUITestScanMemory`); no run, model call or output.
@MainActor
final class ScanMemoryUITests: XCTestCase {
    private let pages = 40

    func testSegmentAndTagReleasesScansAlreadyPassed() throws {
        try stepThroughScans(mode: "seg", title: "Segment & Tag", canvas: nil, key: .rightArrow)
    }

    func testManualTaggingReleasesScansAlreadyPassed() throws {
        try stepThroughScans(mode: "tag", title: "Manual Tagging Review", canvas: "ap.manual.scan", key: .rightArrow)
    }

    func testLabelConfirmationReleasesScansAlreadyPassed() throws {
        try stepThroughScans(mode: "labels", title: "Confirm Box & Folder Labels", canvas: nil, key: .downArrow)
    }

    func testDocumentReviewReleasesScansAlreadyPassed() throws {
        try stepThroughScans(mode: "docs", title: "Document Segmentation Review", canvas: nil, key: .downArrow)
    }

    private func stepThroughScans(mode: String, title: String, canvas: String?, key: XCUIKeyboardKey) throws {
        continueAfterFailure = false
        let app = XCUIApplication.archiveProcessorUITestApp()
        app.launchArguments = UITestLaunch.arguments(["-APUITestMode", "-APUITestScanMemory", mode, "\(pages)"])
        app.launchEnvironment["ARCHIVEPROC_HEADLESS"] = "1"
        defer { app.terminate() }
        app.launch()
        app.activate()
        let readout = app.descendants(matching: .any)["ap.uitest.flaggedResult"].firstMatch
        XCTAssertTrue(readout.waitForExistence(timeout: 60), "the synthetic scans were not written")
        func memory() -> (now: Int, peak: Int) {
            let text = (readout.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? readout.label
            func number(_ key: String) -> Int {
                guard let range = text.range(of: key + "=") else { return -1 }
                return Int(text[range.upperBound...].prefix { $0.isNumber }) ?? -1
            }
            return (number("now"), number("peak"))
        }
        let review = app.windows[title]
        XCTAssertTrue(review.waitForExistence(timeout: 20), app.debugDescription)
        let target = canvas.map { app.descendants(matching: .any)[$0].firstMatch } ?? review
        XCTAssertTrue(target.waitForExistence(timeout: 20), app.debugDescription)
        target.click()
        Thread.sleep(forTimeInterval: 3)
        let start = memory()
        for _ in 1..<pages {
            app.typeKey(key, modifierFlags: [])
            Thread.sleep(forTimeInterval: 0.8)
        }
        Thread.sleep(forTimeInterval: 4)
        let end = memory()
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("scan-memory-\(mode)-\(UUID()).png")
        try app.screenshot().pngRepresentation.write(to: shot)
        print("[shot] scan-memory-\(mode): wrote \(shot.path)")
        print("[scanmem] mode=\(mode) pages=\(pages) start_now_MB=\(start.now) end_now_MB=\(end.now) peak_MB=\(end.peak)")
        print("[scanmem] footprint:\n\(footprintSummary())")
        XCTAssertGreaterThan(start.now, 0, "the app's memory readout")
        // One full-size scan decoded for display is about 27 MB; allow the current scan, its neighbour and framework
        // caches, but not one scan kept for every page passed (40 x 27 MB).
        XCTAssertLessThan(end.now - start.now, 250,
                          "stepping through \(pages) scans kept \(end.now - start.now) MB (start \(start.now), end \(end.now))")
    }

    /// The app's own `footprint` summary lines, best effort (the tool needs no privilege for one's own processes).
    private func footprintSummary() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
        process.arguments = ["ArchiveProcessor"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return "footprint unavailable" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        return lines.prefix(30).joined(separator: "\n")
    }
}
