import XCTest
import ArchiveCore
@testable import ArchiveReader

/// S-151 — a correction saved while a pass is extracting must win over the older value that pass read
/// before it started. The extractor is held after the pass has read the corrections; a new one is saved
/// and synced, then extraction finishes. Both a first-time row and an existing row that is extracted
/// again must end with the saved value in the Item fields column and in search. Scratch folders and a
/// scratch content index only.
@MainActor
final class ItemFieldsPassOrderTests: XCTestCase {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ItemFieldsPassOrder-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Blocks every extraction while closed and records that one has started.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        private var started = 0
        private let opened = DispatchSemaphore(value: 0)

        func close() { lock.withLock { closed = true } }
        var startedCount: Int { lock.withLock { started } }

        func pass() {
            let wait = lock.withLock { () -> Bool in started += 1; return closed }
            if wait { opened.wait(); opened.signal() }
        }

        func open() {
            let wasClosed = lock.withLock { () -> Bool in defer { closed = false }; return closed }
            if wasClosed { opened.signal() }
        }
    }

    private func file(_ url: URL, modified: TimeInterval) -> ArchiveFile {
        ArchiveFile(url: url, name: url.lastPathComponent, fileType: "PDF",
                    tags: DocumentTags.parse(raw: [], labelNumber: nil),
                    contentModified: Date(timeIntervalSince1970: modified))
    }

    private func setTitle(_ value: String?, _ name: String, in dir: URL) throws {
        _ = try NavigationModel.editItemFields(at: dir) { f in
            var f = f
            f.set(.title, to: value, for: name)
            return f
        }
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    private func makeDriver(_ gate: Gate) -> ContentIndexer {
        ContentIndexer(url: root.appendingPathComponent("content.sqlite3"), extractPDFForTesting: { _ in
            gate.pass()
            return ExtractedContent(fullBody: "plain text", strippedBody: "plain text", classification: nil,
                                    pageCount: 2)
        })
    }

    /// Run a pass over `files` that is held at extraction while `edit` saves and syncs a correction.
    private func passHeldAcross(_ driver: ContentIndexer, _ gate: Gate, _ files: [ArchiveFile],
                                edit: () async throws -> Void) async throws {
        let before = driver.completedPassesForTesting
        let startedBefore = gate.startedCount
        gate.close()
        driver.startIndexing(files)
        let held = await waitUntil { gate.startedCount > startedBefore }
        XCTAssertTrue(held, "extraction must start, after the pass read the corrections")
        try await edit()
        gate.open()
        let finished = await waitUntil { driver.completedPassesForTesting > before && driver.isIdleForTesting }
        XCTAssertTrue(finished, "the held pass must finish")
    }

    /// A file indexed for the first time: the sync finds no row to update, and the pass then writes it.
    func testACorrectionSavedDuringAFirstExtractionIsKept() async throws {
        let dir = root.appendingPathComponent("Box 1", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.pdf")
        try Data("scratch fixture".utf8).write(to: a)
        try setTitle("Harbour Report", "a.pdf", in: dir)
        let gate = Gate()
        let driver = makeDriver(gate)
        let files = [file(a, modified: 20)]

        try await passHeldAcross(driver, gate, files) {
            try setTitle("Pier Ledger", "a.pdf", in: dir)
            _ = await driver.syncUserFields(files)
        }

        let shown = await driver.itemFields(for: [a.path])
        XCTAssertEqual(shown[UTF8Key(a.path)]?.columnText, "Pier Ledger", "the column shows the saved correction")
        let saved = await driver.search("Ledger")
        XCTAssertEqual(saved, [a.path], "search finds the saved correction")
        let old = await driver.search("Harbour")
        XCTAssertEqual(old, [], "search no longer finds the replaced one")
        await driver.closeForTesting()
    }

    /// A file already indexed whose contents changed, so the pass extracts it again: the sync updates the
    /// row first, and the pass must not put the older value back.
    func testACorrectionSavedDuringAReextractionIsKept() async throws {
        let dir = root.appendingPathComponent("Box 2", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.pdf")
        try Data("scratch fixture".utf8).write(to: a)
        try setTitle("Harbour Report", "a.pdf", in: dir)
        let gate = Gate()
        let driver = makeDriver(gate)
        driver.startIndexing([file(a, modified: 20)])
        let first = await waitUntil { driver.completedPassesForTesting == 1 && driver.isIdleForTesting }
        XCTAssertTrue(first)
        let initial = await driver.search("Harbour")
        XCTAssertEqual(initial, [a.path], "the first pass stores the first correction")

        let changed = [file(a, modified: 30)]
        try await passHeldAcross(driver, gate, changed) {
            try setTitle("Pier Ledger", "a.pdf", in: dir)
            let synced = await driver.syncUserFields(changed)
            XCTAssertTrue(synced, "the sync updates the existing row")
        }

        let shown = await driver.itemFields(for: [a.path])
        XCTAssertEqual(shown[UTF8Key(a.path)]?.columnText, "Pier Ledger", "the column shows the saved correction")
        let saved = await driver.search("Ledger")
        XCTAssertEqual(saved, [a.path], "search finds the saved correction")
        let old = await driver.search("Harbour")
        XCTAssertEqual(old, [], "search no longer finds the replaced one")
        await driver.closeForTesting()
    }

    /// Control: with no edit during the pass, the pass stores what it read.
    func testAPassWithoutAnEditStoresTheCorrectionItRead() async throws {
        let dir = root.appendingPathComponent("Box 3", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.pdf")
        try Data("scratch fixture".utf8).write(to: a)
        try setTitle("Harbour Report", "a.pdf", in: dir)
        let gate = Gate()
        let driver = makeDriver(gate)
        try await passHeldAcross(driver, gate, [file(a, modified: 20)]) {}
        let shown = await driver.itemFields(for: [a.path])
        XCTAssertEqual(shown[UTF8Key(a.path)]?.columnText, "Harbour Report")
        await driver.closeForTesting()
    }
}
