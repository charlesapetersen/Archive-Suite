import ArchiveCore
import XCTest
@testable import ArchiveReader

/// S-236 — two quick item-field saves in one archive must reach its search index in order. The first
/// correction sync is held between its read of the corrections and its store; a second correction is
/// saved and its sync allowed to run; then the first is released. The column and search must end with
/// the second correction, in a secondary workspace archive as in the primary (the control). Scratch
/// folders and scratch indexes only.
@MainActor
final class WorkspaceItemFieldSyncOrderTests: XCTestCase {
    /// Holds the first sync that reaches it until `open()`; every later sync passes.
    private final class HoldFirst: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private let opened = DispatchSemaphore(value: 0)
        var started: Int { lock.withLock { count } }

        func pass() {
            let first = lock.withLock { () -> Bool in count += 1; return count == 1 }
            if first { opened.wait() }
        }

        func open() { opened.signal() }
    }

    private struct Lane {
        let library: ArchiveLibrary
        let indexer: ContentIndexer
        let box: URL
    }

    func testASecondaryArchiveKeepsTheLaterOfTwoQuickSaves() async throws {
        let (_, _, secondary) = try await fixture()
        let final = try await holdFirstSyncAcrossASecondSave(secondary)
        XCTAssertEqual(final.column, "Quay Book", "the column shows the later correction")
        XCTAssertEqual(final.later, true, "search finds the later correction")
        XCTAssertEqual(final.earlier, false, "search no longer finds the earlier one")
    }

    func testThePrimaryArchiveKeepsTheLaterOfTwoQuickSaves() async throws {
        let (_, primary, _) = try await fixture()
        let final = try await holdFirstSyncAcrossASecondSave(primary)
        XCTAssertEqual(final.column, "Quay Book")
        XCTAssertEqual(final.later, true)
        XCTAssertEqual(final.earlier, false)
    }

    private func holdFirstSyncAcrossASecondSave(_ lane: Lane) async throws
        -> (column: String?, later: Bool, earlier: Bool) {
        let path = try XCTUnwrap(lane.library.files.first?.path)
        try await waitUntil { await lane.indexer.itemFields(for: [path])[UTF8Key(path)]?.columnText == "Harbour Report" }
        let gate = HoldFirst()
        lane.indexer.userFieldsReadForTesting = { gate.pass() }
        defer { lane.indexer.userFieldsReadForTesting = nil }
        let finishedBefore = lane.indexer.userFieldSyncsFinishedForTesting

        try setTitle("Pier Ledger", in: lane.box)
        lane.library.userItemFieldsRevision &+= 1
        try await waitUntil { gate.started >= 1 }   // the first sync has read "Pier Ledger" and is held
        try setTitle("Quay Book", in: lane.box)
        lane.library.userItemFieldsRevision &+= 1
        // Let every sync that can run past the held one finish, the file watcher's included.
        try await waitUntilSettled { lane.indexer.userFieldSyncsFinishedForTesting - finishedBefore == gate.started - 1 }
        gate.open()
        try await waitUntilSettled { lane.indexer.userFieldSyncsFinishedForTesting - finishedBefore == gate.started }

        let column = await lane.indexer.itemFields(for: [path])[UTF8Key(path)]?.columnText
        let later = await lane.indexer.search("Quay") == [path]
        let earlier = await lane.indexer.search("Pier") == [path]
        return (column, later, earlier)
    }

    private func fixture(_ testName: String = #function) async throws -> (NavigationModel, Lane, Lane) {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        var boxes: [URL] = []
        for name in ["Primary", "Secondary"] {
            let root = scratch.appendingPathComponent(name, isDirectory: true)
            let box = root.appendingPathComponent("Box", isDirectory: true)
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            let pdf = box.appendingPathComponent("Letter.pdf")
            try TestPDFBuilder.textPDFData(pages: ["Plain text"]).write(to: pdf)
            try (pdf as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
            try setTitle("Harbour Report", in: box)
            _ = try RootMarker.ensure(at: root, kind: .reader, name: name)
            boxes.append(box)
        }
        let primaryIndex = ContentIndexer(url: scratch.appendingPathComponent("primary.sqlite3"))
        let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: boxes[0].deletingLastPathComponent(), testName),
                                    indexer: primaryIndex, workspaceCacheDirectory: scratch)
        model.addArchive(boxes[1].deletingLastPathComponent())
        let entry = try XCTUnwrap(model.additionalRoots.first)
        addTeardownBlock { @MainActor in
            model.removeArchive(entry)
            model.library.start(scope: nil)
            await primaryIndex.closeForTesting()
            await entry.indexer.closeForTesting()
            try? FileManager.default.removeItem(at: scratch)
        }
        try await waitUntil {
            primaryIndex.completedPassesForTesting > 0 && entry.indexer.completedPassesForTesting > 0
                && model.library.files.count == 1 && entry.library.files.count == 1
        }
        return (model, Lane(library: model.library, indexer: primaryIndex, box: boxes[0]),
                Lane(library: entry.library, indexer: entry.indexer, box: boxes[1]))
    }

    private func setTitle(_ value: String, in box: URL) throws {
        _ = try NavigationModel.editItemFields(at: box) { f in
            var f = f
            f.set(.title, to: value, for: "Letter.pdf")
            return f
        }
    }

    private func waitUntil(_ condition: () async -> Bool, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out", line: line)
    }

    /// `condition` holds, and has held for two seconds, longer than the file watcher takes to report a save.
    private func waitUntilSettled(_ condition: () -> Bool, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(20)
        var heldSince: Date?
        while Date() < deadline {
            if condition() {
                if let since = heldSince, Date().timeIntervalSince(since) >= 2 { return }
                heldSince = heldSince ?? Date()
            } else {
                heldSince = nil
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for the syncs to settle", line: line)
    }
}
