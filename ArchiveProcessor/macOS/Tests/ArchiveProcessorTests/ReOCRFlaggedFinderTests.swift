import ArchiveCore
import Foundation
import ProcessorCore
import XCTest

final class ReOCRFlaggedFinderTests: XCTestCase {
    func testStopsAtFirstFlaggedFileBeyondLimit() throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for index in 0..<5 {
            let pdf = folder.appendingPathComponent("Flagged-\(index).pdf")
            try Data().write(to: pdf)
            _ = try CoordinatedTagWriter.write(pdf) { _, label in ([DocumentTags.poorOCRTag], label) }
        }

        let limited = ReOCRFlaggedFinder.find(in: folder, limit: 1)
        XCTAssertEqual(limited.files.count, 1)
        XCTAssertEqual(limited.scanned, 2)
        XCTAssertTrue(limited.truncated)

        let exact = ReOCRFlaggedFinder.find(in: folder, limit: 5)
        XCTAssertEqual(exact.files.count, 5)
        XCTAssertEqual(exact.scanned, 5)
        XCTAssertFalse(exact.truncated)
    }

    func testCountsUnreadableFinderTagsAndCatalogueRecords() throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Clean.pdf", "Unreadable.pdf", "Broken.pdf"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let unreadable = folder.appendingPathComponent("Unreadable.pdf")
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny readextattr", unreadable.path]
        try chmod.run()
        chmod.waitUntilExit()
        XCTAssertEqual(chmod.terminationStatus, 0)
        XCTAssertNil(TagReading.read(unreadable).tagNames)
        try Data("{".utf8).write(to: folder.appendingPathComponent("Broken.pdf.archivesuite.json"))

        let found = ReOCRFlaggedFinder.find(in: folder)
        XCTAssertEqual(found.scanned, 3)
        XCTAssertEqual(found.unreadableRecords, 2)
        XCTAssertTrue(found.files.isEmpty)
        XCTAssertFalse(found.truncated)
    }

    @MainActor
    func testCancelledScanDoesNotCheckPDFs() async throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("Page.pdf"))
        let found = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return ReOCRFlaggedFinder.find(in: folder)
        }.value
        XCTAssertEqual(found.scanned, 0)
        XCTAssertTrue(found.files.isEmpty)
    }

    private func scratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("reocr-flagged-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
