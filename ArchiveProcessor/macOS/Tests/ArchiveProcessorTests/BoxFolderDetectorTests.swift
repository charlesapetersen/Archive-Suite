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
