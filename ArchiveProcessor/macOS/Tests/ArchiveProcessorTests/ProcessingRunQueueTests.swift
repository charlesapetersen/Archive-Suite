import Foundation
import ProcessorCore
import XCTest

final class ProcessingRunQueueTests: XCTestCase {
    func testFIFOEnqueueDequeueAndDeduplication() {
        var q = ProcessingRunQueue()
        let active = [URL(fileURLWithPath: "/tmp/box1/p1.jpg")]
        let b1 = [URL(fileURLWithPath: "/tmp/box1/p1.jpg"), URL(fileURLWithPath: "/tmp/box1/p2.jpg")]
        let b2 = [URL(fileURLWithPath: "/tmp/box1/p2.jpg"), URL(fileURLWithPath: "/tmp/box2/p1.jpg")]

        let r1 = q.enqueue(urls: b1, activeURLs: active)
        XCTAssertEqual(r1.addedCount, 1)
        XCTAssertEqual(r1.skippedDuplicateCount, 1)
        XCTAssertEqual(q.batchCount, 1)
        XCTAssertEqual(q.totalURLCount, 1)

        let r2 = q.enqueue(urls: b2, activeURLs: active)
        XCTAssertEqual(r2.addedCount, 1)
        XCTAssertEqual(r2.skippedDuplicateCount, 1)
        XCTAssertEqual(q.batchCount, 2)

        // All duplicates -> no empty batch added
        let r3 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/box2/p1.jpg")], activeURLs: active)
        XCTAssertNil(r3.batch)
        XCTAssertEqual(r3.addedCount, 0)
        XCTAssertEqual(q.batchCount, 2)

        // Pause prevents dequeue without losing items
        q.pause()
        XCTAssertNil(q.dequeueNext())
        XCTAssertEqual(q.batchCount, 2)

        q.resume()
        let first = q.dequeueNext()
        XCTAssertEqual(first?.urls.map(\.lastPathComponent), ["p2.jpg"])
        let second = q.dequeueNext()
        XCTAssertEqual(second?.urls.map(\.lastPathComponent), ["p1.jpg"])
        XCTAssertTrue(q.isEmpty)
    }

    func testReorderRemoveClearAndCodableRoundTrip() throws {
        var q = ProcessingRunQueue()
        let r1 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], label: "Box A")
        let r2 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/b.pdf")], label: "Box B")
        let r3 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/c.pdf")], label: "Box C")
        let idA = try XCTUnwrap(r1.batch?.id)
        let idB = try XCTUnwrap(r2.batch?.id)
        let idC = try XCTUnwrap(r3.batch?.id)

        q.move(id: idC, to: 0)
        XCTAssertEqual(q.waiting.map(\.id), [idC, idA, idB])

        let data = try JSONEncoder().encode(q)
        let decoded = try JSONDecoder().decode(ProcessingRunQueue.self, from: data)
        XCTAssertEqual(decoded, q)

        XCTAssertTrue(q.remove(id: idA))
        XCTAssertEqual(q.waiting.map(\.id), [idC, idB])

        q.clearWaiting()
        XCTAssertTrue(q.isEmpty)
    }

    /// W49.proc-run-queue-verify S-083. Reproduced on unpatched code as `enqueue(urls: [folder], activeURLs: files)`,
    /// which queued the folder again (added 1). The app now expands a drop's folders first (`ProcessFilesTree.collect`)
    /// and compares files by device and inode; this pins the queue's half: expanded files that the run has are repeats,
    /// reported, and a file under a second name is one file.
    func testRedroppedFolderOfActiveFilesIsARepeat() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rq-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let p1 = dir.appendingPathComponent("p1.jpg"), p2 = dir.appendingPathComponent("p2.jpg")
        let p3 = dir.appendingPathComponent("p3.jpg"), alias = dir.appendingPathComponent("alias.jpg")
        for u in [p1, p2, p3] { try Data([1]).write(to: u) }
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: p1)
        func inode(_ u: URL) -> String {
            var info = stat()
            return stat(u.path, &info) == 0 ? "\(info.st_dev):\(info.st_ino)" : u.path
        }
        var q = ProcessingRunQueue()
        let all = q.enqueue(urls: [p1, p2], activeURLs: [p1, p2], identity: inode)
        XCTAssertNil(all.batch)
        XCTAssertEqual(all.skipped, [p1, p2])
        let some = q.enqueue(urls: [alias, p3], activeURLs: [p1, p2], subfolders: [p3: "box", alias: "box"],
                             identity: inode)
        XCTAssertEqual(some.batch?.urls, [p3])
        XCTAssertEqual(some.batch?.subfolders, [p3: "box"])
        XCTAssertEqual(some.skipped, [alias])
        XCTAssertNil(q.enqueue(urls: [p3], identity: inode).batch, "a file already waiting is a repeat")
    }

    private let one = [URL(fileURLWithPath: "/tmp/next/p1.jpg")]

    /// S-079, S-080: a stopped run pauses the queue; a run waiting on a sheet holds it; nothing else is lost.
    func testAdvanceDecision() {
        var q = ProcessingRunQueue()
        q.enqueue(urls: one)
        typealias C = ProcessingRunQueue.AdvanceConditions
        XCTAssertNil(q.advance(C(runActive: true)))
        XCTAssertNil(q.advance(C(draining: true)))
        XCTAssertNil(q.advance(C(runHeld: true)))
        XCTAssertNil(q.advance(C(recoveryPending: true)))
        XCTAssertNil(q.advance(C(intakeBusy: true)))
        XCTAssertNil(q.advance(C(listHasNewFiles: true)))
        XCTAssertEqual(q.wait(C(runActive: true, runHeld: true)), .run)
        XCTAssertEqual(q.wait(C(runHeld: true, recoveryPending: true)), .review)
        XCTAssertEqual(q.batchCount, 1)

        q.pauseForStop()
        XCTAssertEqual(q.pauseReason, .stop)
        XCTAssertNil(q.advance(C()), "Stop pauses the queue (S-079)")
        q.resume()
        XCTAssertEqual(q.advance(C())?.urls, one, "Resume Queue lets it go on (S-082)")
        XCTAssertTrue(q.isEmpty)

        q.pauseForStop()
        XCTAssertNil(q.pauseReason, "a Stop with nothing waiting pauses nothing")
    }

    /// S-081: the queue is saved and comes back paused, its batches and their folders intact.
    func testSavedQueueComesBackPaused() throws {
        var q = ProcessingRunQueue()
        XCTAssertNil(q.savedData(), "an empty queue saves nothing (the file is removed)")
        q.enqueue(urls: one, label: "Box 1", subfolders: [one[0]: "Box 1"])
        q.enqueue(urls: [URL(fileURLWithPath: "/tmp/next/p2.jpg")])
        let data = try XCTUnwrap(q.savedData())
        let restored = try XCTUnwrap(ProcessingRunQueue.restored(from: data))
        XCTAssertEqual(restored.waiting, q.waiting)
        XCTAssertEqual(restored.pauseReason, .reopened)
        XCTAssertFalse(restored.canAdvance(.init()))
        XCTAssertNil(ProcessingRunQueue.restored(from: Data("not json".utf8)))
        XCTAssertNil(ProcessingRunQueue.restored(from: try JSONEncoder().encode(ProcessingRunQueue())))
    }

    func testClearingOrEmptyingTheQueueUnpausesIt() throws {
        var q = ProcessingRunQueue()
        let id = try XCTUnwrap(q.enqueue(urls: one).batch?.id)
        q.pauseForStop()
        q.remove(id: id)
        XCTAssertFalse(q.isPaused)
        q.enqueue(urls: one)
        q.pause()
        q.clearWaiting()
        XCTAssertFalse(q.isPaused)
    }

    /// W49.proc-run-queue-windows: two windows' saved queues both come back, in the window that opens first, oldest
    /// first, with what that window queued before it was saved after them; a file another open window saves, or one
    /// that is not a queue, is not taken.
    func testEveryWindowsSavedQueueIsRestored() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("queue-windows-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func save(_ q: ProcessingRunQueue, as name: String, age: TimeInterval) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try XCTUnwrap(q.savedData()).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)],
                                                  ofItemAtPath: url.path)
            return url
        }
        let p = (1...5).map { URL(fileURLWithPath: "/tmp/w/p\($0).jpg") }
        var first = ProcessingRunQueue()
        first.enqueue(urls: [p[0], p[1]], label: "Box 1", subfolders: [p[0]: "Box 1"])
        var second = ProcessingRunQueue()
        second.enqueue(urls: [p[2]], label: "Box 2")
        second.enqueue(urls: [p[1]], label: "Again") // the first window has it: left out, and the batch with it
        var owned = ProcessingRunQueue()
        owned.enqueue(urls: [p[4]])
        let firstFile = try save(first, as: ProcessingQueueFiles.fileName(for: UUID()), age: 60)
        let secondFile = try save(second, as: ProcessingQueueFiles.fileName(for: UUID()), age: 30)
        let ownedName = ProcessingQueueFiles.fileName(for: UUID())
        _ = try save(owned, as: ownedName, age: 90)
        let broken = dir.appendingPathComponent(ProcessingQueueFiles.fileName(for: UUID()))
        try Data("not json".utf8).write(to: broken)
        try Data("{}".utf8).write(to: dir.appendingPathComponent("pending_run.json"))

        let files = ProcessingQueueFiles.unowned(in: dir, owned: [ownedName])
        XCTAssertEqual(Set(files.map(\.lastPathComponent)),
                       Set([firstFile, secondFile, broken].map(\.lastPathComponent)))
        var queuedHere = ProcessingRunQueue()
        queuedHere.enqueue(urls: [p[3], p[2]], label: "Dropped")
        let restored = ProcessingQueueFiles.restore(files, before: queuedHere)
        let queue = try XCTUnwrap(restored.queue)
        XCTAssertEqual(queue.waiting.map(\.label), ["Box 1", "Box 2", "Dropped"])
        XCTAssertEqual(queue.waiting.map(\.urls), [[p[0], p[1]], [p[2]], [p[3]]])
        XCTAssertEqual(queue.waiting[0].subfolders, [p[0]: "Box 1"])
        XCTAssertEqual(queue.waiting[0].id, first.waiting[0].id, "a batch keeps its identity")
        XCTAssertEqual(queue.pauseReason, .reopened, "the restored queues wait for Resume Queue")
        XCTAssertEqual(Set(restored.read), Set([firstFile, secondFile]), "an unreadable file is left where it is")

        XCTAssertNil(ProcessingQueueFiles.restore([], before: queuedHere).queue, "nothing saved: nothing to restore")
    }
}
