import XCTest
import SQLite3
import ArchiveCore
@testable import ArchiveReader

/// S-149: a search over an index that opened cleanly must still report a failed read. Before the fix a statement
/// that could not be prepared answered no hits, and a step that failed ended the loop as if the results were
/// complete, so the status bar stayed healthy over a zero or partial hit count. A genuine zero-hit query stays a
/// healthy zero. Scratch index files only; the damage is done through a second SQLite connection after opening.
@MainActor
final class ContentIndexReadFailureTests: XCTestCase {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ContentIndexReadFailure-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var database: URL { root.appendingPathComponent("content.sqlite3") }

    /// A populated index with one OCR row and one catalogue document, written and closed.
    private func populate() async throws {
        let index = ContentIndex(url: database)
        try await index.open()
        try await index.upsert(path: "/scratch/0001.pdf", mtime: 1, name: "0001.pdf", classification: nil,
                               body: "chafee letter to the governor")
        _ = try await index.syncCatalogue([
            UTF8Key("/scratch/0002.pdf"): [UUID(): .init(companionSHA256: Data(repeating: 1, count: 32),
                                                        fields: "Harbor survey")]
        ], adopting: [], returningToLegacy: [])
        await index.close()
    }

    /// The populated index, opened and queried once by an indexer that reports it healthy.
    private func populated() async throws -> ContentIndexer {
        try await populate()
        let indexer = ContentIndexer(url: database)
        let healthy = await indexer.search("chafee")
        XCTAssertEqual(healthy, ["/scratch/0001.pdf"])
        let catalogue = await indexer.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertEqual(catalogue.count, 1)
        XCTAssertNil(indexer.failure)
        return indexer
    }

    /// Overwrites the root page of `table`'s b-tree in the closed scratch file. Opening reads only the schema, so the
    /// damage surfaces when a query steps into the table. Checks that a raw query prepares and then fails to step.
    private func corruptRootPage(of table: String, probe: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw XCTSkip("could not open the scratch index")
        }
        func integer(_ sql: String) -> Int64 {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return sqlite3_column_int64(stmt, 0)
        }
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil), SQLITE_OK)
        let root = integer("SELECT rootpage FROM sqlite_schema WHERE name = '\(table)';")
        let size = integer("PRAGMA page_size;")
        sqlite3_close(db)
        XCTAssertGreaterThan(root, 1)
        let handle = try FileHandle(forWritingTo: database)
        try handle.seek(toOffset: UInt64((root - 1) * size))
        try handle.write(contentsOf: Data(repeating: 0xFF, count: Int(size)))
        try handle.close()

        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw XCTSkip("could not reopen the scratch index")
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        // The archive tokenizer is not registered on this connection; the probe reads the shadow table directly.
        XCTAssertEqual(sqlite3_prepare_v2(db, probe, -1, &stmt, nil), SQLITE_OK, "the damage leaves the query preparable")
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
        XCTAssertNotEqual(rc, SQLITE_DONE, "the damage fails a read that steps into the table")
    }

    /// Runs `sql` on a second connection to the scratch index.
    private func damage(_ sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw XCTSkip("could not open the scratch index")
        }
        defer { sqlite3_close(db) }
        var message: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &message)
        let text = message.map { String(cString: $0) } ?? ""
        sqlite3_free(message)
        XCTAssertEqual(rc, SQLITE_OK, text)
    }

    private func assertUnavailable(_ indexer: ContentIndexer, _ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        guard case .unavailable = indexer.failure else {
            return XCTFail("\(label): expected .unavailable, got \(String(describing: indexer.failure))",
                           file: file, line: line)
        }
    }

    func testAGenuineZeroHitQueryStaysHealthy() async throws {
        let indexer = try await populated()
        let none = await indexer.search("zanzibar")
        XCTAssertTrue(none.isEmpty)
        let ranked = await indexer.searchRanked("zanzibar")
        XCTAssertTrue(ranked.paths.isEmpty)
        let expression = await indexer.search(expression: #""zanzibar""#)
        XCTAssertTrue(expression.isEmpty)
        let catalogue = await indexer.catalogueHits(ftsExpression: #""zanzibar""#)
        XCTAssertTrue(catalogue.isEmpty)
        let rejected = await indexer.search(expression: #""chafee" AND"#)
        XCTAssertTrue(rejected.isEmpty)
        let rejectedCatalogue = await indexer.catalogueHits(ftsExpression: #""Harbor" AND"#)
        XCTAssertTrue(rejectedCatalogue.isEmpty)
        XCTAssertNil(indexer.failure, "no matches, and an expression FTS5 rejects, are not failures")
    }

    /// A failed read stays reported across a clean read of another table, a query that only opens the index and a
    /// finished pass, and clears once the same read succeeds again.
    func testAFailedReadStaysReportedUntilTheSameReadSucceeds() async throws {
        let indexer = try await populated()
        try damage("ALTER TABLE catalogue_documents RENAME TO catalogue_documents_away;")
        let missing = await indexer.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertTrue(missing.isEmpty)
        assertUnavailable(indexer, "catalogue rule")
        let ocr = await indexer.search("chafee")
        XCTAssertEqual(ocr, ["/scratch/0001.pdf"])
        assertUnavailable(indexer, "after a clean read of the OCR table")
        _ = await indexer.classifications(for: ["/scratch/0001.pdf"])
        assertUnavailable(indexer, "after a query that only opens the index")
        let passes = indexer.completedPassesForTesting
        let absent = URL(fileURLWithPath: "/scratch/absent.pdf") // An unreadable row: the pass writes and finishes.
        indexer.startIndexing([ArchiveFile(url: absent, name: absent.lastPathComponent, fileType: "PDF",
                                           tags: DocumentTags.parse(raw: [], labelNumber: nil),
                                           contentModified: Date(timeIntervalSince1970: 1))])
        await waitForPass(indexer, after: passes)
        assertUnavailable(indexer, "after a finished pass")

        try damage("ALTER TABLE catalogue_documents_away RENAME TO catalogue_documents;")
        let back = await indexer.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertEqual(back.count, 1)
        XCTAssertNil(indexer.failure, "the same read succeeding clears it")
    }

    private func waitForPass(_ indexer: ContentIndexer, after passes: Int) async {
        let deadline = Date().addingTimeInterval(5)
        while indexer.completedPassesForTesting == passes, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertGreaterThan(indexer.completedPassesForTesting, passes, "the pass finished")
    }

    /// The OCR table's segments are damaged, so a query over the opened index fails while it steps.
    func testAFailedOCRReadReportsUnavailable() async throws {
        try await populate()
        try corruptRootPage(of: "fts_data", probe: "SELECT block FROM fts_data;")
        let indexer = ContentIndexer(url: database)
        let hits = await indexer.searchRanked("chafee")
        XCTAssertTrue(hits.paths.isEmpty)
        assertUnavailable(indexer, "ranked OCR search")
    }

    /// The OCR table is gone after opening, so the query cannot be prepared.
    func testAnOCRQueryThatCannotBePreparedReportsUnavailable() async throws {
        let indexer = try await populated()
        try damage("DROP TABLE fts;")
        let hits = await indexer.search(expression: #""chafee""#)
        XCTAssertTrue(hits.isEmpty)
        assertUnavailable(indexer, "expression search")
    }

    /// A catalogue text rule over damaged catalogue rows reports the failure too.
    func testAFailedCatalogueReadReportsUnavailable() async throws {
        try await populate()
        try corruptRootPage(of: "catalogue_fts_data", probe: "SELECT block FROM catalogue_fts_data;")
        let indexer = ContentIndexer(url: database)
        let hits = await indexer.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertTrue(hits.isEmpty)
        assertUnavailable(indexer, "catalogue rule")
    }

    func testACatalogueQueryThatCannotBePreparedReportsUnavailable() async throws {
        let indexer = try await populated()
        try damage("DROP TABLE catalogue_fts;")
        let hits = await indexer.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertTrue(hits.isEmpty)
        assertUnavailable(indexer, "catalogue rule")
    }
}
