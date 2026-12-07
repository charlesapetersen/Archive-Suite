#if DEBUG
import Foundation
import ProcessorCore
import XCTest

final class ProcessingQueueStoreTests: XCTestCase {
    @MainActor
    func testFailedRestoreSaveKeepsPreviousCopiesUntilRetrySucceeds() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }

        let source = directory.appendingPathComponent("scratch.png")
        try Data().write(to: source)
        var previous = ProcessingRunQueue()
        previous.enqueue(urls: [source])
        let savedData = try XCTUnwrap(previous.savedData())
        // Two copies can exist if the app was interrupted after a save and before removing the old file.
        let oldFiles = (0..<2).map { _ in directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: UUID())) }
        for file in oldFiles { try savedData.write(to: file) }

        let id = UUID()
        let replacement = directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: id))
        try fm.createDirectory(at: replacement, withIntermediateDirectories: false)

        func recoverFromDisk() -> (queue: ProcessingRunQueue?, read: [URL]) {
            let files = ProcessingQueueFiles.unowned(in: directory, owned: [])
            return ProcessingQueueFiles.restore(files, before: .init())
        }

        let store = ProcessingQueueStore(id: id, identity: ProcessingRunQueue.pathIdentity)
        store.persist(in: directory)

        XCTAssertEqual(store.waiting, previous.waiting)
        XCTAssertEqual(store.pauseReason, .reopened)
        XCTAssertNotNil(store.saveWarning)
        XCTAssertEqual(Set(recoverFromDisk().read), Set(oldFiles))
        XCTAssertEqual(recoverFromDisk().queue?.waiting, previous.waiting)
        for file in oldFiles { XCTAssertEqual(try Data(contentsOf: file), savedData) }

        let otherWindow = ProcessingQueueStore(identity: ProcessingRunQueue.pathIdentity)
        otherWindow.persist(in: directory)
        XCTAssertTrue(otherWindow.isEmpty, "The first window still owns the restored batches.")
        XCTAssertEqual(Set(recoverFromDisk().read), Set(oldFiles))

        try fm.removeItem(at: replacement)
        store.persist(in: directory)

        XCTAssertNil(store.saveWarning)
        let recovered = recoverFromDisk()
        XCTAssertEqual(recovered.read, [replacement])
        XCTAssertEqual(recovered.queue?.waiting, previous.waiting)

        store.clearWaiting()
        XCTAssertTrue(ProcessingQueueFiles.unowned(in: directory, owned: []).isEmpty)
    }

    @MainActor
    func testAdvancingLastUnsavedBatchStillPreservesPreviousFile() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }

        var previous = ProcessingRunQueue()
        previous.enqueue(urls: [directory.appendingPathComponent("scratch.png")])
        let oldFile = directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: UUID()))
        let savedData = try XCTUnwrap(previous.savedData())
        try savedData.write(to: oldFile)

        // For this failure, the directory refuses new files while still allowing the old one to be unlinked.
        func changeWriteACL(_ option: String) throws {
            let chmod = Process()
            chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
            chmod.arguments = [option, "everyone deny add_file", directory.path]
            try chmod.run()
            chmod.waitUntilExit()
            XCTAssertEqual(chmod.terminationStatus, 0)
        }
        try changeWriteACL("+a")
        let store = ProcessingQueueStore(identity: ProcessingRunQueue.pathIdentity)
        store.persist(in: directory)
        store.togglePause()
        XCTAssertEqual(store.advance(.init()), previous.waiting.first)

        XCTAssertTrue(store.isEmpty)
        XCTAssertNotNil(store.saveWarning)
        XCTAssertEqual(try Data(contentsOf: oldFile), savedData)

        try changeWriteACL("-a")
        store.persist(in: directory)
        XCTAssertNil(store.saveWarning)
        XCTAssertTrue(ProcessingQueueFiles.unowned(in: directory, owned: []).isEmpty)
    }
}
#endif
