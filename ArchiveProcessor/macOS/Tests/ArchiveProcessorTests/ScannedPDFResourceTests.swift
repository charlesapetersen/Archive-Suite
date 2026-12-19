#if DEBUG
import Foundation
import XCTest

/// W49.proc-s344-verify (S-345): a dropped folder is walked off the main actor and each listed file is opened once
/// for the lock check. Scratch only. S-344's checks need the app's reader route, so they are in
/// `NewspaperLayoutTestDriver` (`scripts/test-newspaper-layout.sh`).
@MainActor
final class ScannedPDFResourceTests: XCTestCase {
    /// S-345: a dropped folder is walked off the main actor and lands in the list.
    func testAddCollectingWalksFoldersOffTheMainActor() async throws {
        final class Recording: FileManager, @unchecked Sendable {
            private let lock = NSLock()
            private var main: [Bool] = []
            var calls: [Bool] { lock.lock(); defer { lock.unlock() }; return main }
            override func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
                lock.lock(); main.append(Thread.isMainThread); lock.unlock()
                return super.fileExists(atPath: path, isDirectory: isDirectory)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("s345-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("%PDF-1.4\n".utf8).write(to: folder.appendingPathComponent("a.pdf"))
        let processor = ScannedPDFProcessor(resolveRoute: { _ in
            ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil)
        }, checkpoints: nil)
        let fm = Recording()
        await processor.addCollecting([folder], fileManager: fm)
        XCTAssertEqual(processor.jobs.map(\.source.lastPathComponent), ["a.pdf"])
        XCTAssertFalse(fm.calls.isEmpty)
        XCTAssertFalse(fm.calls.contains(true), "the folder walk ran on the main thread")
    }

    nonisolated private static func block(on semaphore: DispatchSemaphore) { semaphore.wait() }

    /// S-345 (review): a walk overtaken by Clear List or the window closing (cancel) adds nothing.
    func testAddCollectingOvertakenByClearOrCancelAddsNothing() async throws {
        final class Gate: FileManager, @unchecked Sendable {
            let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
            private let lock = NSLock()
            private var held = false
            override func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
                lock.lock(); let first = !held; held = true; lock.unlock()
                if first { entered.signal(); release.wait() }
                return super.fileExists(atPath: path, isDirectory: isDirectory)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("s345g-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: file)
        let processor = ScannedPDFProcessor(resolveRoute: { _ in
            ScannedPDFRunRoute(name: "Apple Vision", builtIn: true, pageReader: nil)
        }, checkpoints: nil)
        for overtake in [{ processor.clear() }, { processor.cancel() }] {
            let gate = Gate()
            let walk = Task { await processor.addCollecting([file], fileManager: gate) }
            await Task.detached { Self.block(on: gate.entered) }.value
            overtake()
            gate.release.signal()
            let added = await walk.value
            XCTAssertFalse(added)
            XCTAssertEqual(processor.jobs.count, 0)
        }
        let added = await processor.addCollecting([file])
        XCTAssertTrue(added)
        XCTAssertEqual(processor.jobs.count, 1)
    }

    /// S-345: each job is opened for the lock check once; a removal opens nothing; a re-added file is checked again.
    func testLockInspectionOpensEachJobOnce() {
        var inspection = ScannedPDFLockInspection()
        let a = (UUID(), URL(fileURLWithPath: "/tmp/a.pdf")), b = (UUID(), URL(fileURLWithPath: "/tmp/b.pdf"))
        let c = (UUID(), URL(fileURLWithPath: "/tmp/c.pdf"))
        XCTAssertEqual(inspection.pending([a, b]).map(\.0), [a.0, b.0])
        XCTAssertEqual(inspection.pending([a, b, c]).map(\.0), [c.0], "an add opens only the new file")
        XCTAssertEqual(inspection.pending([a, c]).map(\.0), [], "a removal opens nothing")
        XCTAssertEqual(inspection.pending([]).map(\.0), [])
        XCTAssertEqual(inspection.pending([a]).map(\.0), [a.0], "a cleared list forgets what it checked")
    }
}
#endif
