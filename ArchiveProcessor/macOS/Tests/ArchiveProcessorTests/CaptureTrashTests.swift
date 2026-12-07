#if DEBUG
import Foundation
import XCTest

final class CaptureTrashTests: XCTestCase {
    private final class ScratchTrash: FileManager, @unchecked Sendable {
        let destination: URL
        let refusesMove: Bool
        private(set) var removeCalls = 0

        init(destination: URL, refusesMove: Bool) {
            self.destination = destination
            self.refusesMove = refusesMove
            super.init()
        }

        override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
            if refusesMove { throw CocoaError(.fileWriteNoPermission) }
            try moveItem(at: url, to: destination)
        }

        override func removeItem(at url: URL) throws {
            removeCalls += 1
            try super.removeItem(at: url)
        }
    }

    func testTrashRefusalPreservesOriginal() throws {
        let (original, trash, bytes) = try makeScratchCapture()
        let fm = ScratchTrash(destination: trash, refusesMove: true)

        XCTAssertFalse(CaptureTrash.move(original, using: fm))
        XCTAssertEqual(fm.removeCalls, 0)
        XCTAssertEqual(try? Data(contentsOf: original), bytes)
    }

    func testSuccessfulTrashMovesOriginalIntact() throws {
        let (original, trash, bytes) = try makeScratchCapture()
        let fm = ScratchTrash(destination: trash, refusesMove: false)

        XCTAssertTrue(CaptureTrash.move(original, using: fm))
        XCTAssertFalse(fm.fileExists(atPath: original.path))
        XCTAssertEqual(try Data(contentsOf: trash), bytes)
        XCTAssertEqual(fm.removeCalls, 0)
    }

    func testAlreadyMissingSourceCanBeRetired() throws {
        let (original, trash, _) = try makeScratchCapture()
        let missing = original.deletingLastPathComponent().appendingPathComponent("already-moved.jpg")
        let fm = ScratchTrash(destination: trash, refusesMove: true)

        XCTAssertTrue(CaptureTrash.move(missing, using: fm))
        XCTAssertEqual(fm.removeCalls, 0)
    }

    private func makeScratchCapture() throws -> (original: URL, trash: URL, bytes: Data) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("capture.jpg")
        let trash = root.appendingPathComponent("trashed-capture.jpg")
        let bytes = Data("Scratch capture".utf8)
        try bytes.write(to: original)
        return (original, trash, bytes)
    }
}
#endif
