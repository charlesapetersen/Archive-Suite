#if DEBUG
import Foundation
import ProcessorCore
import XCTest

final class ProcessingQueueStoreTests: XCTestCase {
    @MainActor
    func testReopenDoesNotRestoreRemovedBatchFromImmutablePredecessor() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let oldFile = directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: UUID()))
        defer {
            chflags(oldFile.path, 0)
            try? fm.removeItem(at: directory)
        }

        var previous = ProcessingRunQueue()
        previous.enqueue(urls: [directory.appendingPathComponent("scratch.png")])
        let savedData = try XCTUnwrap(previous.savedData())
        try savedData.write(to: oldFile)
        try fm.setAttributes([.immutable: true], ofItemAtPath: oldFile.path)
        let replacementID = UUID()
        let replacement = directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: replacementID))

        // The live-window registry's autoreleased snapshot must drain before simulating a relaunch.
        weak var closedStore: ProcessingQueueStore?
        try autoreleasepool {
            let store = ProcessingQueueStore(id: replacementID, identity: ProcessingRunQueue.pathIdentity)
            closedStore = store
            store.persist(in: directory)
            let batch = try XCTUnwrap(store.waiting.first)
            XCTAssertEqual(store.waiting, previous.waiting)
            store.remove(id: batch.id)
            XCTAssertTrue(store.isEmpty)
            XCTAssertTrue(try JSONDecoder().decode(ProcessingRunQueue.self, from: Data(contentsOf: replacement)).isEmpty)
            XCTAssertEqual(try Data(contentsOf: oldFile), savedData, "The predecessor still survives cleanup.")
        }
        XCTAssertNil(closedStore, "Reopening must recover from disk without a live window holding the files.")

        let freshSource = directory.appendingPathComponent("fresh.png")
        autoreleasepool {
            let reopened = ProcessingQueueStore(identity: ProcessingRunQueue.pathIdentity)
            closedStore = reopened
            reopened.persist(in: directory)
            XCTAssertTrue(reopened.isEmpty, "The saved removal must survive reopening.")
            XCTAssertFalse(fm.fileExists(atPath: replacement.path), "Cleanup can still remove the writable replacement.")
            reopened.enqueue([freshSource])
        }
        XCTAssertNil(closedStore)

        let reopened = ProcessingQueueStore(identity: ProcessingRunQueue.pathIdentity)
        reopened.persist(in: directory)
        XCTAssertEqual(reopened.waiting.map(\.urls), [[freshSource]])
        XCTAssertEqual(reopened.pauseReason, .reopened)
        XCTAssertEqual(try Data(contentsOf: oldFile), savedData)
        reopened.clearWaiting()

        try fm.setAttributes([.immutable: false], ofItemAtPath: oldFile.path)
        reopened.persist(in: directory)
        XCTAssertNil(reopened.saveWarning)
        XCTAssertTrue(ProcessingQueueFiles.unowned(in: directory, owned: []).isEmpty)
    }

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

    @MainActor
    func testRestoredQueueRefusesReplacementArchiveAtSamePathAndKeepsControls() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("s274-queue-\(UUID().uuidString)", isDirectory: true)
        let stateDir = root.appendingPathComponent("state", isDirectory: true)
        let archiveDir = root.appendingPathComponent("archive", isDirectory: true)
        let otherDir = root.appendingPathComponent("other", isDirectory: true)
        try fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: otherDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let targetPath = archiveDir.appendingPathComponent("doc01.jpg")
        try Data("ARCHIVE_A_CONTENT".utf8).write(to: targetPath)

        // 1. Replacement archive at the same path must be refused by source identity.
        autoreleasepool {
            let store = ProcessingQueueStore(identity: ProcessingRunQueue.fileIdentity)
            store.persist(in: stateDir)
            let res = store.enqueue([targetPath])
            XCTAssertEqual(res.addedCount, 1)
            XCTAssertEqual(res.batch?.fileIdentities[targetPath], ProcessingRunQueue.fileIdentity(targetPath))
        }
        let replacementStaging = root.appendingPathComponent("archiveB.jpg")
        try Data("ARCHIVE_B_REPLACEMENT".utf8).write(to: replacementStaging)
        _ = try fm.replaceItemAt(targetPath, withItemAt: replacementStaging)

        try autoreleasepool {
            let reopened = ProcessingQueueStore(identity: ProcessingRunQueue.fileIdentity)
            reopened.persist(in: stateDir)
            XCTAssertEqual(reopened.pauseReason, .reopened)
            reopened.togglePause()
            let batch = try XCTUnwrap(reopened.advance(.init()))
            let check = reopened.checkFiles(for: batch)
            XCTAssertEqual(check.identityChanged, [targetPath], "Replacement archive at same path must be refused.")
            XCTAssertTrue(check.admitted.isEmpty)
            XCTAssertTrue(check.missing.isEmpty)
        }

        // 2. Unchanged-inode control + different-path control: A stays admitted even when B is placed elsewhere.
        let differentPathB = otherDir.appendingPathComponent("doc01.jpg")
        try Data("ARCHIVE_B_ELSEWHERE".utf8).write(to: differentPathB)
        autoreleasepool {
            let store = ProcessingQueueStore(identity: ProcessingRunQueue.fileIdentity)
            store.persist(in: stateDir)
            store.enqueue([targetPath])
        }
        try autoreleasepool {
            let reopened = ProcessingQueueStore(identity: ProcessingRunQueue.fileIdentity)
            reopened.persist(in: stateDir)
            reopened.togglePause()
            let batch = try XCTUnwrap(reopened.advance(.init()))
            let check = reopened.checkFiles(for: batch)
            XCTAssertEqual(check.admitted, [targetPath])
            XCTAssertTrue(check.identityChanged.isEmpty)
            XCTAssertTrue(check.missing.isEmpty)
        }

        // 3. Missing-file control: deleting the queued file reports missing, not identityChanged.
        autoreleasepool {
            let store = ProcessingQueueStore(identity: ProcessingRunQueue.fileIdentity)
            store.persist(in: stateDir)
            store.enqueue([targetPath])
        }
        try fm.removeItem(at: targetPath)
        try autoreleasepool {
            let reopened = ProcessingQueueStore(identity: ProcessingRunQueue.fileIdentity)
            reopened.persist(in: stateDir)
            reopened.togglePause()
            let batch = try XCTUnwrap(reopened.advance(.init()))
            let check = reopened.checkFiles(for: batch)
            XCTAssertEqual(check.missing, [targetPath])
            XCTAssertTrue(check.admitted.isEmpty)
            XCTAssertTrue(check.identityChanged.isEmpty)
        }
    }
}
#endif
