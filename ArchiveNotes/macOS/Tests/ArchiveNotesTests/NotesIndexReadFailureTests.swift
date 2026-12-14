import Testing
import Foundation
import SQLite3
@testable import ArchiveNotes
@testable import ArchiveNotesCore

/// S-295 (`W50.rc3-fresh-s295-verify`): a read over an already-opened `NotesIndex` that fails in
/// SQLite (`prepare` or `step`) must report `.unavailable` instead of answering "no matches" or an
/// empty note list, and `reloadItems()` must fall back to the on-disk note list.
///
/// Genuine zero-hit queries and FTS5-rejected expressions stay healthy (`indexFailure == nil`).
/// Scratch temp dirs only; damage is applied to the closed DB file or through a second connection.
@Suite("Notes index read failure reporting (S-295)")
@MainActor
struct NotesIndexReadFailureTests {

    private struct Env {
        let dir: URL
        let storeRoot: URL
        let indexURL: URL
        let store: NoteStore
        let noteIDs: [UUID]
    }

    private func makeItem(_ title: String, body: String) -> Item {
        Item(id: UUID(), kind: .note, title: title, date: nil, datePrecision: nil,
             dateUncertain: false, quality: nil, tags: [], zotero: [], roundup: false,
             created: Date(), modified: Date(), schema: 1, blocks: [],
             unknownFrontMatter: [], trailingBodyRaw: body)
    }

    /// Creates a scratch store of 5 notes, indexes them into a `NotesIndex`, verifies a healthy
    /// search hit, and closes the index so callers can damage or reopen it cleanly.
    private func makePopulatedEnv() async throws -> Env {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesIndexReadFailure-\(UUID().uuidString)", isDirectory: true)
        let storeRoot = dir.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: storeRoot, withIntermediateDirectories: true)
        let store = NoteStore(root: storeRoot)
        let specs: [(String, String)] = [
            ("Governor Letter", "chafee letter to the governor about harbor duties"),
            ("Harbor Survey", "survey of the providence harbor basin"),
            ("Ledger Notes", "customs ledger entries from autumn"),
            ("Shipping List", "vessels cleared for Newport"),
            ("Correspondence", "draft reply to the committee"),
        ]
        var ids: [UUID] = []
        for (title, body) in specs {
            let saved = try await store.create(makeItem(title, body: body))
            ids.append(saved.id)
        }
        let indexURL = dir.appendingPathComponent("index.sqlite3")
        let index = NotesIndex(url: indexURL)
        try await index.open()
        let indexer = NotesIndexer(index: index)
        let model = NotesModel(organization: OrganizationStore(index: index), index: index,
                               noteStore: store, indexer: indexer)
        await model.buildIndexFromDisk()
        try #require(model.allItems.count == 5, "precondition: 5 notes indexed")
        try #require(await model.search("chafee") == [ids[0]], "precondition: search finds chafee")
        try #require(model.indexFailure == nil, "precondition: index starts healthy")
        await index.close()
        return Env(dir: dir, storeRoot: storeRoot, indexURL: indexURL, store: store, noteIDs: ids)
    }

    private func openModel(for env: Env) -> (NotesIndex, NotesIndexer, NotesModel) {
        let index = NotesIndex(url: env.indexURL)
        let indexer = NotesIndexer(index: index)
        let model = NotesModel(organization: OrganizationStore(index: index), index: index,
                               noteStore: env.store, indexer: indexer)
        return (index, indexer, model)
    }

    /// Overwrites the root page of `table`'s b-tree in the closed scratch file. Opening reads only
    /// the schema, so the damage surfaces when a query steps into the table.
    private func corruptRootPage(of table: String, in database: URL, probe: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(db)
            Issue.record("could not open scratch index for corruption")
            return
        }
        func integer(_ sql: String) -> Int64 {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return sqlite3_column_int64(stmt, 0)
        }
        try #require(sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil) == SQLITE_OK)
        let root = integer("SELECT rootpage FROM sqlite_schema WHERE name = '\(table)';")
        let size = integer("PRAGMA page_size;")
        sqlite3_close(db)
        try #require(root > 1, "expected rootpage > 1 for \(table)")
        let handle = try FileHandle(forWritingTo: database)
        try handle.seek(toOffset: UInt64((root - 1) * size))
        try handle.write(contentsOf: Data(repeating: 0xFF, count: Int(size)))
        try handle.close()

        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            Issue.record("could not reopen scratch index for probe")
            return
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try #require(sqlite3_prepare_v2(db, probe, -1, &stmt, nil) == SQLITE_OK,
                     "damage leaves probe query preparable")
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
        try #require(rc != SQLITE_DONE, "damage fails a read that steps into \(table)")
    }

    /// Runs `sql` on a second connection to the scratch index.
    private func damage(_ sql: String, in database: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(db)
            Issue.record("could not open scratch index for damage")
            return
        }
        defer { sqlite3_close(db) }
        var message: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &message)
        let text = message.map { String(cString: $0) } ?? ""
        sqlite3_free(message)
        try #require(rc == SQLITE_OK, Comment(rawValue: text))
    }

    private func expectUnavailable(_ failure: NotesIndexer.Failure?, _ context: String) {
        guard case .unavailable = failure else {
            Issue.record("\(context): expected .unavailable, got \(String(describing: failure))")
            return
        }
    }

    // MARK: - Healthy controls

    @Test("a genuine zero-hit query and an FTS5-rejected expression stay healthy")
    func genuineZeroHitAndRejectedExpressionStayHealthy() async throws {
        let env = try await makePopulatedEnv()
        defer { try? FileManager.default.removeItem(at: env.dir) }
        let (index, indexer, model) = openModel(for: env)
        defer { Task { await index.close() } }

        #expect(await model.search("zanzibar").isEmpty)
        #expect(await model.searchRanked("zanzibar", historicalSpelling: false).ids.isEmpty)
        #expect(await model.search(expression: #""zanzibar""#).isEmpty)
        #expect(await model.search(expression: #""chafee" AND"#).isEmpty)
        #expect(await model.search(expression: #"bogus_column : "chafee""#).isEmpty)
        #expect(model.indexFailure == nil)
        #expect(indexer.failure == nil)
        #expect(model.statusMessage == nil)
    }

    // MARK: - Corrupt root pages (step errors on an open index)

    @Test("corrupt fts_data root page reports unavailable on search and searchRanked")
    func corruptFtsDataReportsUnavailable() async throws {
        let env = try await makePopulatedEnv()
        defer { try? FileManager.default.removeItem(at: env.dir) }
        try corruptRootPage(of: "fts_data", in: env.indexURL, probe: "SELECT block FROM fts_data;")

        let (index, indexer, model) = openModel(for: env)
        defer { Task { await index.close() } }

        let ranked = await model.searchRanked("chafee", historicalSpelling: false)
        #expect(ranked.ids.isEmpty)
        expectUnavailable(indexer.failure, "indexer after searchRanked on corrupt fts_data")
        expectUnavailable(model.indexFailure, "model after searchRanked on corrupt fts_data")
        #expect(model.statusMessage?.isEmpty == false)

        let hits = await model.search("chafee")
        #expect(hits.isEmpty)
        expectUnavailable(model.indexFailure, "model after search on corrupt fts_data")
    }

    @Test("corrupt items root page reports unavailable and reloadItems falls back to disk list")
    func corruptItemsRootPageReportsUnavailableAndFallsBackToDisk() async throws {
        let env = try await makePopulatedEnv()
        defer { try? FileManager.default.removeItem(at: env.dir) }
        try corruptRootPage(of: "items", in: env.indexURL, probe: "SELECT title FROM items;")

        let (index, indexer, model) = openModel(for: env)
        defer { Task { await index.close() } }

        await model.reloadItems()
        expectUnavailable(indexer.failure, "indexer after reloadItems on corrupt items")
        expectUnavailable(model.indexFailure, "model after reloadItems on corrupt items")
        #expect(model.statusMessage?.isEmpty == false)
        #expect(Set(model.allItems.map(\.id)) == Set(env.noteIDs),
                "reloadItems must fall back to the on-disk note list instead of publishing []")
    }

    // MARK: - Missing tables after open (prepare errors on an open index)

    @Test("dropped fts table reports unavailable on search and searchRanked")
    func droppedFtsTableReportsUnavailable() async throws {
        let env = try await makePopulatedEnv()
        defer { try? FileManager.default.removeItem(at: env.dir) }
        let (index, indexer, model) = openModel(for: env)
        defer { Task { await index.close() } }

        try #require(await model.search("chafee") == [env.noteIDs[0]])
        try #require(model.indexFailure == nil)

        try damage("DROP TABLE fts;", in: env.indexURL)

        let hits = await model.search(expression: #""chafee""#)
        #expect(hits.isEmpty)
        expectUnavailable(indexer.failure, "indexer after expression search on dropped fts")
        expectUnavailable(model.indexFailure, "model after expression search on dropped fts")
        #expect(model.statusMessage?.isEmpty == false)
    }

    @Test("dropped item_dates table reports unavailable on reloadItems and falls back to disk list")
    func droppedItemDatesReportsUnavailableAndFallsBackToDisk() async throws {
        let env = try await makePopulatedEnv()
        defer { try? FileManager.default.removeItem(at: env.dir) }
        let (index, indexer, model) = openModel(for: env)
        defer { Task { await index.close() } }

        await model.reloadItems()
        try #require(model.allItems.count == 5)
        try #require(model.indexFailure == nil)

        try damage("DROP TABLE item_dates;", in: env.indexURL)

        await model.reloadItems()
        expectUnavailable(indexer.failure, "indexer after reloadItems on dropped item_dates")
        expectUnavailable(model.indexFailure, "model after reloadItems on dropped item_dates")
        #expect(model.statusMessage?.isEmpty == false)
        #expect(Set(model.allItems.map(\.id)) == Set(env.noteIDs),
                "reloadItems must fall back to disk when additionalDates fails")
    }

    @Test("a failed read stays reported across a clean read of another table and clears once it succeeds again")
    func failedReadStaysReportedUntilSameReadSucceeds() async throws {
        let env = try await makePopulatedEnv()
        defer { try? FileManager.default.removeItem(at: env.dir) }
        let (index, indexer, model) = openModel(for: env)
        defer { Task { await index.close() } }

        await model.reloadItems()
        try #require(model.indexFailure == nil)

        try damage("ALTER TABLE item_dates RENAME TO item_dates_away;", in: env.indexURL)
        await model.reloadItems()
        expectUnavailable(model.indexFailure, "after item_dates renamed away")

        // A clean read of another table (fts) must not clear the failed item_dates read.
        let hits = await model.search("chafee")
        #expect(hits == [env.noteIDs[0]])
        expectUnavailable(indexer.failure, "indexer stays unavailable after clean fts read")
        expectUnavailable(model.indexFailure, "model stays unavailable after clean fts read")

        // Restoring item_dates and re-running reloadItems clears the failure.
        try damage("ALTER TABLE item_dates_away RENAME TO item_dates;", in: env.indexURL)
        await model.reloadItems()
        #expect(indexer.failure == nil)
        #expect(model.indexFailure == nil)
        #expect(model.statusMessage == nil)
    }
}
