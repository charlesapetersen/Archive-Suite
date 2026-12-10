import XCTest
@testable import ArchiveReader
@testable import ArchiveCore

/// S-150 — a prune that has already decided to delete must not remove the row of a file a newer
/// snapshot has put back.
///
/// Each test holds a prune at its last database hop (`pruneDeleteHold`), lets the file return and a
/// new indexing pass finish (it skips the unchanged row), then releases the prune. The controls keep
/// the file absent or excluded and require the row to go, so the fence cannot pass by never deleting.
/// Scratch index files only; no PDF, no corpus.
@MainActor
final class ContentIndexerPruneFenceTests: XCTestCase {

    private let root = "/scratch/fence-root"
    private var keep: String { "\(root)/keep.pdf" }
    private var gone: String { "\(root)/sub/gone.pdf" }

    /// Holds one task until released, and reports when it has arrived.
    private final class Hold: @unchecked Sendable {
        private let lock = NSLock()
        private var arrived = false
        private var release: CheckedContinuation<Void, Never>?
        private var released = false

        func wait() async {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.lock()
                arrived = true
                if released { lock.unlock(); c.resume(); return }
                release = c
                lock.unlock()
            }
        }

        var hasArrived: Bool { lock.lock(); defer { lock.unlock() }; return arrived }

        func open() {
            lock.lock()
            released = true
            let c = release; release = nil
            lock.unlock()
            c?.resume()
        }
    }

    private var urls: [URL] = []
    private var indexers: [ContentIndexer] = []

    override func tearDown() async throws {
        for ix in indexers { await ix.closeForTesting() }
        for url in urls {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
            }
        }
        indexers = []; urls = []
        try await super.tearDown()
    }

    private func makeIndexer() -> ContentIndexer {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cix-fence-\(UUID().uuidString).sqlite3")
        urls.append(url)
        // Readable rows with a stable stamp, so a returning file is skipped as unchanged; an unreadable
        // row is extracted again every pass, which would hide the late delete.
        let ix = ContentIndexer(url: url, extractPDFForTesting: { _ in
            ExtractedContent(fullBody: "fencedword", strippedBody: "fencedword", classification: nil, pageCount: 1)
        })
        indexers.append(ix)
        return ix
    }

    /// A file at a path that need not exist; the injected extractor reads it.
    private func file(_ path: String) -> ArchiveFile {
        let url = URL(fileURLWithPath: path)
        return ArchiveFile(url: url, name: url.lastPathComponent, fileType: "PDF",
                           tags: DocumentTags.parse(raw: [], labelNumber: nil),
                           contentModified: Date(timeIntervalSince1970: 1))
    }

    /// The indexed paths, required to agree with what a text search finds.
    private func rows(_ ix: ContentIndexer, line: UInt = #line) async -> Set<String> {
        let indexed = Set(await ix.formatStatuses(for: [keep, gone]).keys.map(\.string))
        let hits = Set(await ix.search("fencedword"))
        XCTAssertEqual(indexed, hits, "search must find exactly the indexed rows", line: line)
        return indexed
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return await condition()
    }

    /// Index `files` and wait until that pass has finished.
    private func indexAndWait(_ ix: ContentIndexer, _ files: [String]) async {
        let before = ix.completedPassesForTesting
        ix.startIndexing(files.map(file))
        let finished = await waitUntil { ix.completedPassesForTesting > before && ix.isIdleForTesting }
        XCTAssertTrue(finished, "the indexing pass must finish")
    }

    /// Bring both rows in, then make `gone`'s absence pending (the first of the two emissions).
    private func primedIndexer() async -> ContentIndexer {
        let ix = makeIndexer()
        await indexAndWait(ix, [keep, gone])
        let initial = await rows(ix)
        XCTAssertEqual(initial, [keep, gone], "both files must be indexed first")
        await indexAndWait(ix, [keep])
        ix.pruneIfSettled(currentPaths: [keep], rootPrefix: root)
        await ix.inFlightPruneTask?.value
        let afterOne = await rows(ix)
        XCTAssertEqual(afterOne, [keep, gone], "one absence must not prune")
        return ix
    }

    /// Start the confirming emission and hold it just before its delete.
    private func heldConfirmingPrune(_ ix: ContentIndexer) async -> (Hold, Task<Void, Never>?) {
        let hold = Hold()
        ix.pruneDeleteHold = { await hold.wait() }
        ix.startIndexing([file(keep)])
        ix.pruneIfSettled(currentPaths: [keep], rootPrefix: root)
        let task = ix.inFlightPruneTask
        ix.pruneDeleteHold = nil
        let arrived = await waitUntil { hold.hasArrived }
        XCTAssertTrue(arrived, "the confirming prune must reach its delete")
        return (hold, task)
    }

    /// The file comes back while the confirmed prune waits to delete: its row must survive. The newer
    /// snapshot is not settled (a revalidating or degraded pass), so it indexes without pruning and
    /// nothing cancels the held task.
    func testHeldPruneKeepsARowThatCameBack() async {
        let ix = await primedIndexer()
        let (hold, held) = await heldConfirmingPrune(ix)

        await indexAndWait(ix, [keep, gone])                       // back, unchanged: skipped

        hold.open()
        await held?.value
        let after = await rows(ix)
        XCTAssertEqual(after, [keep, gone], "a late prune must not drop the row of a file that is back")
    }

    /// The same return in a settled snapshot: its own prune emission supersedes the held one.
    func testHeldPruneKeepsARowThatCameBackInASettledSnapshot() async {
        let ix = await primedIndexer()
        let (hold, held) = await heldConfirmingPrune(ix)

        await indexAndWait(ix, [keep, gone])
        ix.pruneIfSettled(currentPaths: [keep, gone], rootPrefix: root)
        await ix.inFlightPruneTask?.value

        hold.open()
        await held?.value
        let after = await rows(ix)
        XCTAssertEqual(after, [keep, gone])
    }

    /// The file comes back in one unsettled snapshot and is missing from the next, which failed to reach
    /// it: the row the first one kept must still survive, so the fence checks every newer set.
    func testHeldPruneKeepsARowListedByAnyNewerSnapshot() async {
        let ix = await primedIndexer()
        let (hold, held) = await heldConfirmingPrune(ix)

        await indexAndWait(ix, [keep, gone])                       // back, unchanged: skipped
        await indexAndWait(ix, [keep])                             // a degraded pass that missed it

        hold.open()
        await held?.value
        let after = await rows(ix)
        XCTAssertEqual(after, [keep, gone], "a set that listed the file after the decision keeps its row")
    }

    /// Control: the file stays absent through a newer snapshot, so the held prune still evicts it.
    func testHeldPruneStillEvictsARowThatStaysAbsent() async {
        let ix = await primedIndexer()
        let (hold, held) = await heldConfirmingPrune(ix)

        await indexAndWait(ix, [keep])                             // a newer snapshot, still absent

        hold.open()
        await held?.value
        let after = await rows(ix)
        XCTAssertEqual(after, [keep], "an absent file's row must still be pruned")
    }

    /// An exclusion is reversed while its prune waits to delete: the re-included row must survive.
    func testHeldExclusionPruneKeepsAReincludedRow() async {
        let ix = makeIndexer()
        await indexAndWait(ix, [keep, gone])

        let hold = Hold()
        ix.pruneDeleteHold = { await hold.wait() }
        ix.pruneExcluded(prefixes: ["\(root)/sub"])
        let held = ix.excludedPruneTask
        ix.pruneDeleteHold = nil
        let arrived = await waitUntil { hold.hasArrived }
        XCTAssertTrue(arrived, "the exclusion prune must reach its delete")

        await indexAndWait(ix, [keep])                             // the excluded list
        await indexAndWait(ix, [keep, gone])                       // re-included, unchanged: skipped

        hold.open()
        await held?.value
        let after = await rows(ix)
        XCTAssertEqual(after, [keep, gone], "a late exclusion prune must not drop a re-included row")
    }

    /// Control: the folder stays excluded, before and after a newer snapshot, and its row goes.
    func testHeldExclusionPruneStillEvictsAnExcludedRow() async {
        for refresh in [false, true] {
            let ix = makeIndexer()
            await indexAndWait(ix, [keep, gone])

            let hold = Hold()
            ix.pruneDeleteHold = { await hold.wait() }
            ix.pruneExcluded(prefixes: ["\(root)/sub"])
            let held = ix.excludedPruneTask
            ix.pruneDeleteHold = nil
            let arrived = await waitUntil { hold.hasArrived }
            XCTAssertTrue(arrived)
            if refresh { await indexAndWait(ix, [keep]) }

            hold.open()
            await held?.value
            let after = await rows(ix)
            XCTAssertEqual(after, [keep], "a still-excluded row must be pruned (newer snapshot: \(refresh))")
        }
    }

    /// The model with one archive: re-including a folder while its exclusion prune waits to delete must keep
    /// its rows. Only the multi-archive model handed the exclusion change to indexing, so with one archive
    /// nothing listed the folder again and nothing indexed it again either.
    func testReincludingAFolderInOneArchiveKeepsItsRows() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("PruneFence-\(UUID())")
        let sub = scratch.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let a = scratch.appendingPathComponent("a.pdf"), b = sub.appendingPathComponent("b.pdf")
        for url in [a, b] {
            try Data("fixture".utf8).write(to: url)
            try (url as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        }
        let defaults = fixtureDefaults(pinnedTo: scratch)
        let ix = ContentIndexer(url: scratch.appendingPathComponent("index.sqlite3"), extractPDFForTesting: { _ in
            ExtractedContent(fullBody: "fencedword", strippedBody: "fencedword", classification: nil, pageCount: 1)
        })
        let model = NavigationModel(defaults: defaults, indexer: ix)
        XCTAssertFalse(model.hasAdditionalArchives)
        func hits() async -> Set<String> { Set(await ix.search("fencedword")) }
        let indexed = await waitUntil { await hits() == [a.path, b.path] }
        XCTAssertTrue(indexed, "both scratch files must be indexed first")

        let hold = Hold()
        ix.pruneDeleteHold = { await hold.wait() }
        model.excludedFolders.add("Sub")
        let arrived = await waitUntil { hold.hasArrived }
        XCTAssertTrue(arrived, "the exclusion prune must reach its delete")
        ix.pruneDeleteHold = nil
        let held = ix.excludedPruneTask

        let passes = ix.completedPassesForTesting
        model.excludedFolders.remove("Sub")
        let reindexed = await waitUntil { ix.completedPassesForTesting > passes && ix.isIdleForTesting }
        XCTAssertTrue(reindexed, "re-including the folder must start an indexing pass")
        hold.open()
        await held?.value
        let after = await hits()
        XCTAssertEqual(after, [a.path, b.path], "the re-included file must stay searchable")
        await ix.closeForTesting()
    }
}
