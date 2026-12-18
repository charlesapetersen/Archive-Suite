import CoreGraphics
import CoreML
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class BoxFolderDetectorTests: XCTestCase {
    /// The unit bundle is not app-hosted, so compile the shipped package from the source tree as the app build does.
    private func useRepoModel() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/ArchiveProcessor/Resources/BoxFolderDetector.mlpackage")
        BoxFolderDetector.modelURLOverride = try MLModel.compileModel(at: package)
        BoxFolderDetector.releaseModel()
    }
    func testUnreadablePhotoOrMissingModelStaysACandidate() {
        XCTAssertTrue(BoxFolderDetector.isCandidate(nil))
    }

    func testCandidateRuleIsRecallFirst() {
        let page = BoxFolderDetector.Reading(document: 0.99, folderLabel: 0.005, boxLabel: 0.005)
        let faint = BoxFolderDetector.Reading(document: 0.90, folderLabel: 0.08, boxLabel: 0.02)
        let label = BoxFolderDetector.Reading(document: 0.10, folderLabel: 0.80, boxLabel: 0.10)
        XCTAssertFalse(BoxFolderDetector.isCandidate(page))
        XCTAssertTrue(BoxFolderDetector.isCandidate(faint), "a faint container signal still goes to the reader")
        XCTAssertTrue(BoxFolderDetector.isCandidate(label))
        // W46.p23-box-folder-coreml-parity: the validation folder label the app's own read path scores lowest.
        let lowestFolder = BoxFolderDetector.Reading(document: 0.9678, folderLabel: 0.0300, boxLabel: 0.0022)
        XCTAssertTrue(BoxFolderDetector.isCandidate(lowestFolder), "the app path's faintest validation label is kept")
    }

    func testBundledModelLoadsAndReadsAPhotoWithProbabilitiesThatSumToOne() throws {
        try useRepoModel()
        XCTAssertTrue(BoxFolderDetector.isAvailable, "BoxFolderDetector.mlpackage must load")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bfd-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.65, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 40, y: 250, width: 220, height: 90))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        for degrees in [0, 90, 180, 270] {
            let reading = try XCTUnwrap(BoxFolderDetector.read(photo: url, rotation: degrees),
                                        "must read at \(degrees) degrees")
            XCTAssertEqual(reading.document + reading.folderLabel + reading.boxLabel, 1, accuracy: 0.01)
        }
        XCTAssertNil(BoxFolderDetector.read(photo: url.appendingPathExtension("missing"), rotation: 0))

        // W46.p23-box-folder-turned-photos: the four-turn reading is the single turn with the highest container score.
        let turns = try [0, 90, 180, 270].map { try XCTUnwrap(BoxFolderDetector.read(photo: url, rotation: $0)) }
        let all = try XCTUnwrap(BoxFolderDetector.readAllTurns(photo: url))
        XCTAssertEqual(all.nonDocument, turns.map(\.nonDocument).max() ?? -1, accuracy: 1e-6)
        XCTAssertTrue(turns.contains(all))
        XCTAssertNil(BoxFolderDetector.readAllTurns(photo: url.appendingPathExtension("missing")))
    }

    func testAllTurnsIsOnByDefaultWithItsOwnThreshold() {
        let saved = UserDefaults.standard.object(forKey: DefaultsKeys.boxFolderAllTurns)
        defer { UserDefaults.standard.set(saved, forKey: DefaultsKeys.boxFolderAllTurns) }
        UserDefaults.standard.removeObject(forKey: DefaultsKeys.boxFolderAllTurns)
        XCTAssertTrue(BoxFolderDetector.readsAllTurns, "owner, 2026-12-18: on by default")
        UserDefaults.standard.set(false, forKey: DefaultsKeys.boxFolderAllTurns)
        XCTAssertFalse(BoxFolderDetector.readsAllTurns)
        XCTAssertEqual(BoxFolderDetector.allTurnsThreshold, 0.04)
        // The lowest four-turn validation container (0.042) is kept; a page at 0.035 is not flagged at this cut.
        let lowest = BoxFolderDetector.Reading(document: 0.958, folderLabel: 0.040, boxLabel: 0.002)
        let page = BoxFolderDetector.Reading(document: 0.965, folderLabel: 0.030, boxLabel: 0.005)
        XCTAssertTrue(BoxFolderDetector.isCandidate(lowest, threshold: BoxFolderDetector.allTurnsThreshold))
        XCTAssertFalse(BoxFolderDetector.isCandidate(page, threshold: BoxFolderDetector.allTurnsThreshold))
    }

    /// W46.p23-box-folder-turned-photos — the held-out replay through the shipped `readAllTurns`. Opt-in (about a
    /// minute): `BOXFOLDER_REPLAY_DIR` is the `prepare.py` render folder holding `coreml-parity.json` and `img/`.
    func testHeldOutSplitsKeepEveryContainerAtAllTurns() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["BOXFOLDER_REPLAY_DIR"] ?? env["TEST_RUNNER_BOXFOLDER_REPLAY_DIR"] else {
            throw XCTSkip("set BOXFOLDER_REPLAY_DIR to replay the held-out splits")
        }
        try useRepoModel()
        let root = URL(fileURLWithPath: dir)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("coreml-parity.json"))) as? [String: Any])
        let photos = try XCTUnwrap(json["photos"] as? [String: [[String: Any]]])
        var report: [String] = []
        for split in ["val", "test"] {
            let rows = try XCTUnwrap(photos[split])
            var containers = 0, kept = 0, documents = 0, flagged = 0
            let start = Date()
            for row in rows {
                let file = try XCTUnwrap(row["file"] as? String), isDocument = (row["cls"] as? String) == "document"
                let reading = try XCTUnwrap(BoxFolderDetector.readAllTurns(photo: root.appendingPathComponent(file)), file)
                let candidate = BoxFolderDetector.isCandidate(reading, threshold: BoxFolderDetector.allTurnsThreshold)
                if isDocument { documents += 1; flagged += candidate ? 1 : 0 } else { containers += 1; kept += candidate ? 1 : 0 }
            }
            let ms = Date().timeIntervalSince(start) * 1000 / Double(rows.count)
            report.append("\(split): \(kept)/\(containers) containers kept, \(flagged)/\(documents) documents flagged, \(String(format: "%.1f", ms)) ms a photo")
            if split == "val" { XCTAssertEqual(kept, containers, "every validation container at every turn") }
            else { XCTAssertGreaterThanOrEqual(kept, containers - 1, "test's one known miss only") }
        }
        print("BOXFOLDER_REPLAY " + report.joined(separator: " | "))
    }

    func testMissingModelRecordsLoadErrorAndKeepsFallbackCandidate() {
        let saved = BoxFolderDetector.modelURLOverride
        defer {
            BoxFolderDetector.modelURLOverride = saved
            BoxFolderDetector.releaseModel()
        }
        BoxFolderDetector.modelURLOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-bfd-\(UUID().uuidString).mlmodelc")
        BoxFolderDetector.releaseModel()
        XCTAssertFalse(BoxFolderDetector.isAvailable)
        XCTAssertNotNil(BoxFolderDetector.loadError)
        XCTAssertTrue(BoxFolderDetector.isCandidate(nil))
    }
}
