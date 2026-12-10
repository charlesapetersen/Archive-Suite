import Foundation
import SQLite3
import os
import ArchiveCore

/// A row of extracted content ready for batch insertion. `Sendable` so task-group children
/// can return it safely.
struct IndexRow: Sendable {
    let path: String
    let mtime: Double
    var identity: ContentIdentity? = nil
    let name: String
    let classification: String?
    let body: String
    let pageCount: Int
    let hasText: Bool
    let readable: Bool
    var processingHeader = ""
    var documentFields = ""
    /// Page 2's item fields and the user's corrections beside the file (W49.reader-item-fields-search).
    var headerFields: [CheckableField: String] = [:]
    var userFields: [CheckableField: String] = [:]
    var isCatalogue = false
}

/// Search material for one logical document as resolved for one listed PDF.
struct CatalogueIndexedDocument: Equatable, Sendable {
    let companionSHA256: Data
    let fields: String
}

/// The content modification date, inode, and size checked before reusing an extraction
/// (W44.reocr-reader-freshness). A tag edit leaves all three unchanged.
struct ContentStamp: Equatable, Sendable {
    let mtime: Double
    let identity: ContentIdentity?
}

/// A disposable, rebuildable full-text index over the OCR body text of the corpus, backed by the
/// **system SQLite** FTS5 engine (`import SQLite3` — no third-party dependency). The filesystem +
/// tags remain the source of truth; deleting this DB loses nothing (it re-indexes on next launch).
///
/// An `actor` so the SQLite connection is confined to one isolation domain (safe under Swift 6);
/// indexing runs off the main actor while the UI stays responsive.
actor ContentIndex {
    enum IndexError: Error { case open(String), sql(String) }

    struct IndexedFile: Sendable {
        let stamp: ContentStamp
        let readable: Bool
    }

    private var db: OpaquePointer?
    /// The search reads made within the current `checkedRead`, each with the SQLite message if it failed (S-149).
    private var reads: [(read: SearchRead, failure: String?)] = []
    private let searchTokenizer = ArchiveSearchTokenizer()
    private let url: URL
    private let scope: ReaderRootCacheScope?
    private let waitForPrevious: Task<Void, Never>?
    private let retired = OSAllocatedUnfairLock(initialState: false)

    // SQLite wants a destructor telling it to copy bound text; -1 == SQLITE_TRANSIENT.
    private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL, scope: ReaderRootCacheScope? = nil, waitForPrevious: Task<Void, Never>? = nil) {
        self.url = url
        self.scope = scope
        self.waitForPrevious = waitForPrevious
    }

    nonisolated func retire() {
        retired.withLock { $0 = true }
    }

    private func checkCurrentScope() throws {
        try Task.checkCancellation()
        guard !retired.withLock({ $0 }), scope?.isCurrent != false else { throw CancellationError() }
    }

    /// Open (creating if needed) and bring the schema up to date. **All-or-nothing:** it either
    /// returns with `db` fully set up, or it throws with `db` back to nil. That nil is as load-bearing
    /// as the throw — the `guard db == nil` below is what makes this idempotent, so a handle left
    /// behind by a failed PRAGMA/schema step would turn every later `open()` into a silent no-op and
    /// poison the index for the life of the process (W23.m9).
    func open() async throws {
        await waitForPrevious?.value
        try checkCurrentScope()
        guard db == nil else { return }   // idempotent — callers open() before every use
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            let message = lastMessage
            discardHandle()               // SQLite may allocate a handle even on failure — free it so a retry works
            throw IndexError.open(message)
        }
        do {
            sqlite3_busy_timeout(db, 3000)
            // WAL + relaxed sync: cheaper batched writes, fewer fsyncs. Safe because the DB is a
            // disposable cache — a crash just means re-indexing. performMaintenance truncates the
            // -wal/-shm sidecars after each pass.
            try exec("PRAGMA journal_mode = WAL;")
            try exec("PRAGMA synchronous = NORMAL;")
            // Hold the writer lock from inspection through setup so only one opener rebuilds an old cache.
            guard let db, searchTokenizer.register(on: db) == SQLITE_OK else {
                throw IndexError.sql("Could not register the archive search tokenizer: \(lastMessage)")
            }
            try exec("BEGIN IMMEDIATE;")
            // Bookkeeping table (path-indexed for fast incremental checks) + FTS5 search table.
            // `page_count`/`has_text`/`readable` carry the non-standard-PDF detection (display + triage);
            // a fresh v2 DB filename (see ContentIndexer) means every row is written with these columns.
            // W44.reocr-reader-freshness: the freshness key gained `inode`/`size`. A table written before
            // that is dropped with its text and rebuilt by the next pass — no migration, the index is a
            // cache, and dropping inside the same file leaves no orphan behind.
            // W49.reader-item-fields-search: the same for `header_fields`/`user_fields` and the FTS `fields` column;
            // Retired segment-sidecar names can still be present in FTS in a warm cache. Rebuild both tables.
            // Old rows contain the processing header in body. Their freshness stamps must go too so
            // the next pass re-extracts every PDF using the separate search texts.
            let columns = try columnNames("files")
            let ftsColumns = try columnNames("fts")
            let usesCurrentTokenizer = try hasCurrentTokenizer("fts")
            if (!columns.isEmpty || !ftsColumns.isEmpty) &&
                (!usesCurrentTokenizer || !columns.contains("inode") || !columns.contains("user_fields") || !columns.contains("is_catalogue")
                    || columns.contains("sidecar_names") || columns.contains("sidecar_stamp")
                    || !ftsColumns.contains("processing_header") || !ftsColumns.contains("document_fields")) {
                try exec("DROP TABLE IF EXISTS fts;")
                try exec("DROP TABLE IF EXISTS files;")
            }
            try exec("CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, mtime REAL, inode INTEGER, size INTEGER, page_count INTEGER, has_text INTEGER, readable INTEGER, header_fields TEXT, user_fields TEXT, is_catalogue INTEGER NOT NULL DEFAULT 0);")
            try exec("""
                CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(
                    body, classification, name, fields, processing_header, document_fields, path UNINDEXED,
                    tokenize='\(ArchiveSearchTokenizer.name)'
                );
                """)
            try exec("""
                CREATE TABLE IF NOT EXISTS catalogue_documents(
                    path TEXT NOT NULL, document_id TEXT NOT NULL, digest TEXT NOT NULL,
                    fields TEXT NOT NULL, UNIQUE(path, document_id)
                );
                """)
            if try !hasCurrentTokenizer("catalogue_fts") {
                try exec("""
                    DROP TABLE IF EXISTS catalogue_fts;
                    CREATE VIRTUAL TABLE catalogue_fts USING fts5(fields, tokenize='\(ArchiveSearchTokenizer.name)');
                    INSERT INTO catalogue_fts(rowid, fields) SELECT rowid, fields FROM catalogue_documents;
                    """)
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            // `sqlite3_open_v2` is lazy: a corrupt or foreign file opens cleanly and fails on the
            // FIRST statement ("file is not a database"). Drop the handle so the next open() re-reads
            // the file instead of inheriting a connection every query fails on.
            discardHandle()
            throw error
        }
    }

    func close() { discardHandle() }

    /// Release the connection and clear `db`. Uses `sqlite3_close_v2`, which — unlike `sqlite3_close`
    /// — never returns BUSY: it hands the handle back even if a statement outlived a mid-setup
    /// failure, so clearing `db` can't strand a live connection still holding the file lock.
    private func discardHandle() {
        if db != nil { sqlite3_close_v2(db); db = nil }
    }

    /// True if `path` is absent, was unreadable, or its stored stamp differs.
    func needsIndex(path: String, mtime: Double, identity: ContentIdentity? = nil) -> Bool {
        guard let stmt = prepare("SELECT mtime, inode, size FROM files WHERE path = ? AND readable != 0;") else { return true }
        defer { sqlite3_finalize(stmt) }
        bindPath(stmt, 1, path)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return stamp(stmt, from: 0) != ContentStamp(mtime: mtime, identity: identity)
        }
        return true
    }

    /// Read freshness and readability together. Keep unreadable rows in the snapshot so catalogue
    /// adoption can still find them and clear their legacy fields.
    func existingFiles() -> [String: IndexedFile] {
        guard let stmt = prepare("SELECT path, mtime, inode, size, readable FROM files;") else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var map: [String: IndexedFile] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let path = readPath(stmt, 0) {
                map[path] = IndexedFile(stamp: stamp(stmt, from: 1), readable: sqlite3_column_int(stmt, 4) != 0)
            }
        }
        return map
    }

    /// The stamp in columns `first` (mtime), `first + 1` (inode), `first + 2` (size). A row written
    /// without an identity has NULL in both.
    private func stamp(_ stmt: OpaquePointer, from first: Int32) -> ContentStamp {
        let mtime = sqlite3_column_double(stmt, first)
        guard sqlite3_column_type(stmt, first + 1) != SQLITE_NULL else {
            return ContentStamp(mtime: mtime, identity: nil)
        }
        return ContentStamp(mtime: mtime, identity: ContentIdentity(
            inode: UInt64(bitPattern: sqlite3_column_int64(stmt, first + 1)),
            size: sqlite3_column_int64(stmt, first + 2)))
    }

    /// The column names of `table`; empty when it does not exist.
    private func hasCurrentTokenizer(_ table: String) throws -> Bool {
        guard let stmt = prepare("SELECT sql FROM sqlite_schema WHERE name = ?;") else {
            throw IndexError.sql(lastMessage)
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, table)
        switch sqlite3_step(stmt) {
        case SQLITE_DONE: return false
        case SQLITE_ROW:
            return sqlite3_column_text(stmt, 0).map {
                String(cString: $0).contains("tokenize='\(ArchiveSearchTokenizer.name)'")
            } ?? false
        default: throw IndexError.sql(lastMessage)
        }
    }

    private func columnNames(_ table: String) throws -> Set<String> {
        guard let stmt = prepare("PRAGMA table_info(\(table));") else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        var names: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) { names.insert(String(cString: c)) }
        }
        return names
    }

    private func bindIdentity(_ stmt: OpaquePointer, _ index: Int32, _ identity: ContentIdentity?) {
        if let identity {
            sqlite3_bind_int64(stmt, index, Int64(bitPattern: identity.inode))
            sqlite3_bind_int64(stmt, index + 1, identity.size)
        } else {
            sqlite3_bind_null(stmt, index)
            sqlite3_bind_null(stmt, index + 1)
        }
    }

    /// Insert or replace the indexed text + format-detection flags for one file. `readable=false`
    /// records an unreadable/non-PDF file (empty body) so it can still be surfaced as needing attention.
    func upsert(path: String, mtime: Double, identity: ContentIdentity? = nil, name: String,
                classification: String?, body: String,
                pageCount: Int = 0, hasText: Bool = true, readable: Bool = true,
                processingHeader: String = "", documentFields: String = "",
                headerFields: [CheckableField: String] = [:], userFields: [CheckableField: String] = [:],
                isCatalogue: Bool = false) throws {
        try checkCurrentScope()
        try exec("BEGIN IMMEDIATE;")
        do {
            try upsertRow(path: path, mtime: mtime, identity: identity, name: name, classification: classification,
                          body: body, pageCount: pageCount, hasText: hasText, readable: readable,
                          processingHeader: processingHeader, documentFields: documentFields,
                          headerFields: headerFields, userFields: userFields,
                          isCatalogue: isCatalogue)
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Batch-insert multiple rows in one transaction. All extraction must be done BEFORE calling
    /// this — no `await`/suspension between BEGIN and COMMIT (actor-reentrancy invariant: the
    /// synchronous exec/prepare/run/insertFTS calls must not be interleaved by another actor call).
    func upsertBatch(_ rows: [IndexRow]) throws {
        try checkCurrentScope()
        guard !rows.isEmpty else { return }
        try exec("BEGIN IMMEDIATE;")
        do {
            for row in rows {
                try upsertRow(path: row.path, mtime: row.mtime, identity: row.identity, name: row.name,
                              classification: row.classification, body: row.body,
                              pageCount: row.pageCount, hasText: row.hasText, readable: row.readable,
                              processingHeader: row.processingHeader, documentFields: row.documentFields,
                              headerFields: row.headerFields, userFields: row.userFields,
                              isCatalogue: row.isCatalogue)
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// The body of a single-file upsert. Called inside an already-open transaction — no
    /// BEGIN/COMMIT here. Fully synchronous (no await) to preserve the actor-reentrancy invariant.
    private func upsertRow(path: String, mtime: Double, identity: ContentIdentity?, name: String,
                           classification: String?,
                           body: String, pageCount: Int, hasText: Bool, readable: Bool,
                           processingHeader: String, documentFields: String,
                           headerFields: [CheckableField: String], userFields: [CheckableField: String],
                           isCatalogue: Bool) throws {
        guard scope == nil || scope?.relativePath(path) != nil else {
            throw IndexError.sql("content path is outside the granted archive")
        }
        let header = isCatalogue ? "" : IndexedItemFields.encode(headerFields)
        let user = isCatalogue ? "" : IndexedItemFields.encode(userFields)
        let fields = isCatalogue ? "" : IndexedItemFields.searchText(userFields)
        var rowid: Int64? = nil
        if let sel = prepare("SELECT rowid FROM files WHERE path = ?;") {
            bindPath(sel, 1, path)
            if sqlite3_step(sel) == SQLITE_ROW { rowid = sqlite3_column_int64(sel, 0) }
            sqlite3_finalize(sel)
        }
        let ftsRowID: Int64
        if let rowid {
            try run("DELETE FROM fts WHERE rowid = ?;") { sqlite3_bind_int64($0, 1, rowid) }
            try run("UPDATE files SET mtime = ?, inode = ?, size = ?, page_count = ?, has_text = ?, readable = ?, header_fields = ?, user_fields = ?, is_catalogue = ? WHERE rowid = ?;") {
                sqlite3_bind_double($0, 1, mtime)
                self.bindIdentity($0, 2, identity)
                sqlite3_bind_int($0, 4, Int32(pageCount))
                sqlite3_bind_int($0, 5, hasText ? 1 : 0)
                sqlite3_bind_int($0, 6, readable ? 1 : 0)
                self.bindText($0, 7, header)
                self.bindText($0, 8, user)
                sqlite3_bind_int($0, 9, isCatalogue ? 1 : 0)
                sqlite3_bind_int64($0, 10, rowid)
            }
            ftsRowID = rowid
        } else {
            try run("INSERT INTO files(path, mtime, inode, size, page_count, has_text, readable, header_fields, user_fields, is_catalogue) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?);") {
                self.bindPath($0, 1, path); sqlite3_bind_double($0, 2, mtime)
                self.bindIdentity($0, 3, identity)
                sqlite3_bind_int($0, 5, Int32(pageCount))
                sqlite3_bind_int($0, 6, hasText ? 1 : 0)
                sqlite3_bind_int($0, 7, readable ? 1 : 0)
                self.bindText($0, 8, header)
                self.bindText($0, 9, user)
                sqlite3_bind_int($0, 10, isCatalogue ? 1 : 0)
            }
            ftsRowID = sqlite3_last_insert_rowid(db)
        }
        try insertFTS(rowid: ftsRowID, body: body, classification: classification, name: name, fields: fields,
                      processingHeader: processingHeader, documentFields: documentFields, path: path)
    }

    /// Adopted content rows must be re-extracted if the path later returns to legacy mode.
    func existingCataloguePaths() -> Set<UTF8Key> {
        guard let stmt = prepare("SELECT path FROM files WHERE is_catalogue = 1;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var paths: Set<UTF8Key> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let path = readPath(stmt, 0) { paths.insert(UTF8Key(path)) }
        }
        return paths
    }

    /// Replace canonical search facts independently of the PDF extraction stamp. An adopted path without
    /// available facts supplies an empty document map and invalidates any prior metadata.
    func syncCatalogue(_ documents: [UTF8Key: [UUID: CatalogueIndexedDocument]],
                       adopting: Set<UTF8Key>, returningToLegacy: Set<UTF8Key>) throws -> Int {
        try checkCurrentScope()
        guard !documents.isEmpty || !returningToLegacy.isEmpty else { return 0 }
        let stored = try storedCatalogueDocuments()
        let stale = returningToLegacy.filter { stored[$0] != nil }
        let changed = documents.filter {
            (scope == nil || scope?.relativePath($0.key.string) != nil) && stored[$0.key, default: [:]] != $0.value
        }
        guard !adopting.isEmpty || !changed.isEmpty || !stale.isEmpty else { return 0 }

        try exec("BEGIN IMMEDIATE;")
        do {
            for path in adopting {
                // Readers may have a warm cache from legacy mode. Remove previous catalogue-like text
                // while preserving the PDF's own text, classifications and name.
                try run("UPDATE fts SET fields = '' WHERE rowid = (SELECT rowid FROM files WHERE path = ? AND is_catalogue = 0);") {
                    self.bindPath($0, 1, path.string)
                }
                try run("""
                    UPDATE files SET header_fields = '', user_fields = '', is_catalogue = 1 WHERE path = ? AND is_catalogue = 0;
                    """) { self.bindPath($0, 1, path.string) }
            }
            for path in stale {
                try deleteCatalogueDocuments(at: path.string)
            }
            for (path, docs) in changed {
                try deleteCatalogueDocuments(at: path.string)
                for (id, doc) in docs {
                    try run("INSERT INTO catalogue_documents(path, document_id, digest, fields) VALUES(?, ?, ?, ?);") {
                        self.bindPath($0, 1, path.string)
                        self.bindText($0, 2, id.uuidString)
                        self.bindText($0, 3, doc.companionSHA256.base64EncodedString())
                        self.bindText($0, 4, doc.fields)
                    }
                    let rowid = sqlite3_last_insert_rowid(db)
                    try run("INSERT INTO catalogue_fts(rowid, fields) VALUES(?, ?);") {
                        sqlite3_bind_int64($0, 1, rowid)
                        self.bindText($0, 2, doc.fields)
                    }
                }
            }
            try exec("COMMIT;")
            return adopting.count + changed.count + stale.count
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    private func storedCatalogueDocuments() throws -> [UTF8Key: [UUID: CatalogueIndexedDocument]] {
        guard let stmt = prepare("SELECT path, document_id, digest, fields FROM catalogue_documents;") else {
            throw IndexError.sql(lastMessage)
        }
        defer { sqlite3_finalize(stmt) }
        var out: [UTF8Key: [UUID: CatalogueIndexedDocument]] = [:]
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            if let (path, id, digest) = catalogueIdentity(stmt),
               let fields = sqlite3_column_text(stmt, 3) {
                out[path, default: [:]][id] = CatalogueIndexedDocument(
                    companionSHA256: digest, fields: String(cString: fields))
            }
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
        return out
    }

    private func deleteCatalogueDocuments(at path: String) throws {
        try run("""
            DELETE FROM catalogue_fts WHERE rowid IN (SELECT rowid FROM catalogue_documents WHERE path = ?);
            """) { self.bindPath($0, 1, path) }
        try run("DELETE FROM catalogue_documents WHERE path = ?;") { self.bindPath($0, 1, path) }
    }

    /// Matching logical documents, each stamped with the companion bytes that supplied its fields.
    /// Callers compare the digest to their live facts before accepting a hit.
    func catalogueHits(ftsExpression: String, historicalSpelling: Bool = false) -> [UTF8Key: [UUID: Data]] {
        let read = SearchRead(table: .catalogue, match: ftsExpression)
        guard !ftsExpression.isEmpty, let stmt = prepareRead("""
            SELECT d.path, d.document_id, d.digest FROM catalogue_fts
            JOIN catalogue_documents AS d ON catalogue_fts.rowid = d.rowid WHERE catalogue_fts MATCH ?;
            """, read) else { return [:] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, ftsExpression)
        var hits: [UTF8Key: [UUID: Data]] = [:]
        var rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
        while rc == SQLITE_ROW {
            if let (path, id, digest) = catalogueIdentity(stmt) { hits[path, default: [:]][id] = digest }
            rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
        }
        finishRead(rc, read)
        return hits
    }

    private func catalogueIdentity(_ stmt: OpaquePointer) -> (UTF8Key, UUID, Data)? {
        guard let path = readPath(stmt, 0),
              let id = sqlite3_column_text(stmt, 1).flatMap({ UUID(uuidString: String(cString: $0)) }),
              let digest = sqlite3_column_text(stmt, 2).flatMap({ Data(base64Encoded: String(cString: $0)) })
        else { return nil }
        return (UTF8Key(path), id, digest)
    }

    /// Full-text search of the **OCR text** (the body column) → matching file paths. This is the
    /// "Search OCR text" box: a word only in the file name or the classification is not a hit
    /// (W40.fix-reader-ocr-search-names; the filter bar's name box searches names). The user's corrected
    /// item fields and Page 2's item-field values are searched with the body (W49.reader-item-fields-search).
    /// Input is tokenized
    /// and quoted so arbitrary user text can never be an FTS5 syntax error; terms are AND-combined.
    ///
    /// Returns **all** matching paths by default (`limit == nil`), ordered by **bm25 relevance**
    /// (best match first). `limit` remains available for callers/tests that deliberately want a
    /// bounded result.
    func search(_ query: String, limit: Int? = nil, bodyOnly: Bool = false,
                historicalSpelling: Bool = false) -> [String] {
        rankedHits(match: Self.scopeToBody(ocrTextMatchExpression(query), bodyOnly), limit: limit, historicalSpelling: historicalSpelling)
            .map { $0.path }
    }

    /// Paths matching a ready-made FTS5 expression (an Advanced Search text rule, `AdvancedSearch`), bm25
    /// order. The expression's words arrive quoted; one SQLite still rejects gives no hits.
    func search(expression: String, bodyOnly: Bool = false, historicalSpelling: Bool = false) -> [String] {
        rankedHits(match: Self.scopeToBody(expression, bodyOnly), historicalSpelling: historicalSpelling)
            .map { $0.path }
    }

    /// `searchRanked` for a ready-made expression; its snippets highlight the expression's own terms.
    func searchRanked(expression: String, snippetLimit: Int = 300,
                      snippetBudget: TimeInterval = SearchSnippet.timeBudget, bodyOnly: Bool = false,
                      historicalSpelling: Bool = false) -> RankedSearch {
        let expression = Self.scopeToBody(expression, bodyOnly)
        let hits = rankedHits(match: expression, historicalSpelling: historicalSpelling)
        guard !hits.isEmpty else { return RankedSearch(paths: [], snippets: [:]) }
        let top = Array(hits.prefix(max(0, snippetLimit)))
        return RankedSearch(paths: hits.map { $0.path },
                            snippets: snippetMap(match: expression, stopTerms: nil, hits: top,
                                                 budget: snippetBudget, historicalSpelling: historicalSpelling).snippets)
    }

    private func rankedHits(match: String, limit: Int? = nil, historicalSpelling: Bool) -> [(rowid: Int64, path: String)] {
        guard !match.isEmpty else { return [] }
        // For Advanced Search's "Any text", name hits rank highest (10), then classification and
        // corrected item fields (5), then body and the PDF's own metadata (1). bm25 returns negative scores
        // (more negative = more relevant); ORDER BY ascending puts the best matches first.
        let sql = limit == nil
            ? "SELECT rowid, path FROM fts WHERE fts MATCH ? ORDER BY bm25(fts, 1.0, 5.0, 10.0, 5.0, 1.0, 1.0);"
            : "SELECT rowid, path FROM fts WHERE fts MATCH ? ORDER BY bm25(fts, 1.0, 5.0, 10.0, 5.0, 1.0, 1.0) LIMIT ?;"
        let read = SearchRead(table: .ocr, match: match)
        guard let stmt = prepareRead(sql, read) else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, match)
        if let limit { sqlite3_bind_int(stmt, 2, Int32(limit)) }
        var hits: [(rowid: Int64, path: String)] = []
        var rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
        while rc == SQLITE_ROW {
            if let path = readPath(stmt, 1) {
                hits.append((sqlite3_column_int64(stmt, 0), path))
            }
            rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
        }
        finishRead(rc, read)
        return hits
    }

    /// A ranked full-text result: **every** matching path (bm25 order, best first) plus keyword-in-context
    /// `snippet()` previews for the top-ranked matches. `Sendable` so it crosses the actor boundary.
    struct RankedSearch: Sendable {
        /// All matching paths, best match first — the caller intersects this with tag facets and uses
        /// the order for `.relevance` sorting, so it must NOT be truncated (a bound here would drop hits).
        let paths: [String]
        /// Marked KWIC snippet (see `SearchSnippet`) per path, for the top `snippetLimit` matches only.
        /// Absent for deeper matches and for those the time budget did not reach; the list fills those in
        /// with `snippets(_:for:)` as their rows come into view.
        let snippets: [UTF8Key: String]
        /// Query branches for approximate hits, reused by deferred snippet extraction.
        var approximateBranches: [ApproximateBranch] = []
    }

    struct ApproximateBranch: Sendable {
        let match: String
        let highlight: String
    }

    /// Full-text search returning both the complete ranked path list (as `search`) and bounded
    /// keyword-in-context snippets. Snippet extraction reads each matched document's body, so it is
    /// deliberately capped at the top `snippetLimit` hits: a broad query at 150k scale computes a
    /// fragment for a few hundred rows, not for every match, and stops at `snippetBudget` seconds of
    /// snippet work, so one query cannot hold the actor for long (W40.fix-reader-fts-snippet-stall).
    func searchRanked(_ query: String, snippetLimit: Int = 300,
                      snippetBudget: TimeInterval = SearchSnippet.timeBudget, bodyOnly: Bool = false,
                      allowApproximate: Bool = false, historicalSpelling: Bool = false) -> RankedSearch {
        guard !Task.isCancelled else { return RankedSearch(paths: [], snippets: [:]) }
        let expression = Self.scopeToBody(ocrTextMatchExpression(query), bodyOnly)
        let hits = rankedHits(match: expression, historicalSpelling: historicalSpelling)
        // Keep the opt-in meaningful even when a historical spelling is also one OCR edit away.
        if hits.isEmpty, allowApproximate,
           let approximate = approximateOCRMatch(matchTerms(query), bodyOnly: bodyOnly),
           historicalSpelling || !hasMatch(expression, historicalSpelling: true) {
            let nearHits = rankedHits(match: approximate.match, historicalSpelling: historicalSpelling)
            let top = Array(nearHits.prefix(max(0, snippetLimit)))
            return RankedSearch(paths: nearHits.map { $0.path },
                                snippets: snippetMap(match: "", stopTerms: nil, hits: top, budget: snippetBudget,
                                                     approximateBranches: approximate.branches,
                                                     historicalSpelling: historicalSpelling).snippets,
                                approximateBranches: approximate.branches)
        }
        guard !hits.isEmpty else { return RankedSearch(paths: [], snippets: [:]) }
        let top = Array(hits.prefix(max(0, snippetLimit)))
        return RankedSearch(paths: hits.map { $0.path },
                            snippets: snippetMap(match: Self.scopeToBody(snippetMatchExpression(query), bodyOnly),
                                                 stopTerms: stopWordSnippetTerms(query, historicalSpelling: historicalSpelling), hits: top,
                                                 budget: snippetBudget, historicalSpelling: historicalSpelling).snippets)
    }

    /// The snippets `searchRanked` left out, filled in afterwards for the rows the list shows
    /// (W40.fix-reader-fts-snippets). `paths` are hits of `query`, in the order to serve them; work stops
    /// after `budget` seconds, as in `searchRanked`. `attempted` is how many of `paths`, from the front, were
    /// looked at — those without an entry in `snippets` have none to give (no body text, an unindexed path),
    /// and the rest are for the caller to ask for again.
    func snippets(_ query: String, for paths: [String], budget: TimeInterval = SearchSnippet.timeBudget,
                  bodyOnly: Bool = false, approximateBranches: [ApproximateBranch] = [], historicalSpelling: Bool = false)
        -> (snippets: [UTF8Key: String], attempted: Int) {
        snippets(match: Self.scopeToBody(snippetMatchExpression(query), bodyOnly),
                 stopTerms: approximateBranches.isEmpty
                    ? stopWordSnippetTerms(query, historicalSpelling: historicalSpelling) : nil, for: paths,
                 budget: budget, approximateBranches: approximateBranches, historicalSpelling: historicalSpelling)
    }

    /// Advanced Search keeps its literal matching and explicit prefix syntax. It asks for alternatives
    /// only when the ordinary expression has no hits, just like the live OCR search.
    func fuzzyOCRExpression(_ expression: String, words: [String], bodyOnly: Bool) -> String {
        // With folding off, reserve queries with a direct historical hit for the opt-in.
        guard !hasMatch(expression, historicalSpelling: true) else { return expression }
        let terms = words.compactMap { word -> (Substring, String)? in
            guard let term = AdvancedSearchText.ftsExpression(op: .allWords, text: word, column: nil) else {
                return nil
            }
            return (word[...], term)
        }
        return approximateOCRMatch(terms, bodyOnly: bodyOnly)?.match ?? expression
    }

    private func hasMatch(_ expression: String, historicalSpelling: Bool) -> Bool {
        guard !Task.isCancelled, !expression.isEmpty,
              let stmt = prepare("SELECT 1 FROM fts WHERE fts MATCH ? LIMIT 1;") else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, expression)
        return stepSearch(stmt, historicalSpelling: historicalSpelling) == SQLITE_ROW
    }

    private func approximateOCRMatch(_ terms: [(token: Substring, term: String)], bodyOnly: Bool)
        -> (match: String, branches: [ApproximateBranch])? {
        guard (1...OCRSearchEdits.maxQueryTerms).contains(terms.count), !Task.isCancelled,
              (try? exec("CREATE VIRTUAL TABLE IF NOT EXISTS temp.ocr_words USING fts5vocab(main, fts, col);")) != nil
        else { return nil }

        let columns = bodyOnly ? "body" : Self.ocrTextColumns
        var branches: [ApproximateBranch] = []
        for (index, term) in terms.enumerated() {
            guard !Task.isCancelled else { return nil }
            let variants = OCRSearchEdits.alternatives(for: term.token)
            let found = nearbyOCRTerms(variants, bodyOnly: bodyOnly)
            guard !found.isEmpty else { continue }
            var branch = terms.map { $0.term }
            let spellings = found.joined(separator: " OR ")
            branch[index] = "(\(spellings))"
            branches.append(ApproximateBranch(match: "\(columns) : (\(branch.joined(separator: " AND ")))",
                                              highlight: "\(columns) : (\(spellings))"))
        }
        guard !branches.isEmpty, !Task.isCancelled else { return nil }
        return (branches.map { "(\($0.match))" }.joined(separator: " OR "), branches)
    }

    private func nearbyOCRTerms(_ variants: [String], bodyOnly: Bool) -> [String] {
        guard !variants.isEmpty, !Task.isCancelled else { return [] }
        let placeholders = Array(repeating: "?", count: variants.count).joined(separator: ",")
        let columns = bodyOnly ? "'body'" : "'body', 'fields', 'document_fields'"
        let sql = """
            SELECT term FROM temp.ocr_words WHERE term IN (\(placeholders)) AND col IN (\(columns))
            GROUP BY term ORDER BY max(doc) DESC, term LIMIT \(OCRSearchEdits.alternativesPerTerm);
            """
        guard let statement = prepare(sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        for (index, spelling) in variants.enumerated() {
            bindText(statement, Int32(index + 1), spelling)
        }
        var matches: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let term = sqlite3_column_text(statement, 0) {
                matches.append("\"" + String(cString: term) + "\"")
            }
        }
        return matches
    }

    private nonisolated static func scopeToBody(_ expression: String, _ bodyOnly: Bool) -> String {
        guard bodyOnly, !expression.isEmpty else { return expression }
        return "body : (\(expression))"
    }

    private func snippets(match: String, stopTerms: [SearchSnippet.Term]?, for paths: [String],
                          budget: TimeInterval, approximateBranches: [ApproximateBranch], historicalSpelling: Bool)
        -> (snippets: [UTF8Key: String], attempted: Int) {
        guard !paths.isEmpty,
              let stmt = prepare("SELECT rowid FROM files WHERE path = ?;") else { return ([:], 0) }
        var hits: [(rowid: Int64, path: String)] = []
        for path in paths {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            bindPath(stmt, 1, path)
            if sqlite3_step(stmt) == SQLITE_ROW { hits.append((sqlite3_column_int64(stmt, 0), path)) }
        }
        sqlite3_finalize(stmt)
        let filled = snippetMap(match: match, stopTerms: stopTerms, hits: hits, budget: budget,
                                approximateBranches: approximateBranches, historicalSpelling: historicalSpelling)
        guard filled.attempted < hits.count else { return (filled.snippets, paths.count) }
        // Stopped early: everything in `paths` before the first unattempted hit counts as looked at.
        let nextPath = hits[filled.attempted].path
        return (filled.snippets, paths.firstIndex { $0.utf8.elementsEqual(nextPath.utf8) } ?? paths.count)
    }

    /// KWIC `snippet()` of the body or corrected item fields, keyed by path. MATCH plus `rowid = ?`
    /// seeks the doclists to each requested row before reading its body. For an approximate hit,
    /// first find a branch that the row satisfies. The exact path uses `snippetMatchExpression` or
    /// the Advanced Search expression. Check the clock before each row and drop empty snippets.
    /// Matched terms carry `SearchSnippet` marks for the UI to emphasise.
    /// `attempted` counts the hits looked at before the budget ran out (all of them when it did not).
    private func snippetMap(match: String, stopTerms: [SearchSnippet.Term]?, hits: [(rowid: Int64, path: String)],
                            budget: TimeInterval, approximateBranches: [ApproximateBranch] = [],
                            historicalSpelling: Bool)
        -> (snippets: [UTF8Key: String], attempted: Int) {
        guard !match.isEmpty || !approximateBranches.isEmpty, !hits.isEmpty else { return ([:], hits.count) }
        if let terms = stopTerms {
            return scannedSnippetMap(terms: terms, hits: hits, budget: budget)
        }
        // W49.reader-item-fields-follow: a hit on the user's corrected item fields alone (column 3, `fields`) gets
        // a body snippet with no mark in it, so that row is asked again for a snippet of the fields, which has one.
        let sql = """
            SELECT CASE WHEN ?8 THEN highlight(fts, ?1, ?2, ?3) ELSE snippet(fts, ?1, ?2, ?3, ?4, ?5) END
            FROM fts WHERE fts MATCH ?6 AND rowid = ?7;
            """
        guard let stmt = prepare(sql) else { return ([:], hits.count) }
        defer { sqlite3_finalize(stmt) }

        // A document can contain a candidate spelling from a branch it did not satisfy. Check the
        // branch's other words before highlighting its spelling, and leave those words out of snippet().
        let qualifier = approximateBranches.isEmpty ? nil : prepare("SELECT 1 FROM fts WHERE fts MATCH ? AND rowid = ?;")
        defer { sqlite3_finalize(qualifier) }
        func highlightExpression(for rowid: Int64) -> String? {
            guard !approximateBranches.isEmpty else { return match }
            guard let qualifier else { return nil }
            for branch in approximateBranches {
                sqlite3_reset(qualifier)
                bindText(qualifier, 1, branch.match)
                sqlite3_bind_int64(qualifier, 2, rowid)
                if stepSearch(qualifier, historicalSpelling: historicalSpelling) == SQLITE_ROW { return branch.highlight }
            }
            return nil
        }

        func snippet(column: Int32, rowid: Int64, expression: String) -> String {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            let fullHighlight = SearchExcerpt.needsFullHighlight(for: expression)
            sqlite3_bind_int(stmt, 1, column)
            bindText(stmt, 2, SearchSnippet.openMark)
            bindText(stmt, 3, SearchSnippet.closeMark)
            bindText(stmt, 4, SearchSnippet.ellipsis)
            sqlite3_bind_int(stmt, 5, Int32(SearchExcerpt.tokenCount))
            bindText(stmt, 6, expression)
            sqlite3_bind_int64(stmt, 7, rowid)
            sqlite3_bind_int(stmt, 8, fullHighlight ? 1 : 0)
            guard stepSearch(stmt, historicalSpelling: historicalSpelling) == SQLITE_ROW else { return "" }
            guard let text = sqlite3_column_text(stmt, 0) else { return "" }
            let marked = String(decoding: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(stmt, 0))),
                                as: UTF8.self)
            return fullHighlight ? SearchExcerpt.excerpt(fromFullHighlight: marked) : marked
        }
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, budget) * 1e9)
        var out: [UTF8Key: String] = [:]
        var attempted = 0
        for hit in hits {
            guard DispatchTime.now().uptimeNanoseconds < deadline else { break }
            attempted += 1
            guard let expression = highlightExpression(for: hit.rowid) else { continue }
            var snip = snippet(column: 0, rowid: hit.rowid, expression: expression)
            if !snip.contains(SearchSnippet.openMark) {
                let fields = snippet(column: Self.fieldsColumn, rowid: hit.rowid, expression: expression)
                if fields.contains(SearchSnippet.openMark) { snip = fields }
            }
            if !snip.contains(SearchSnippet.openMark) {
                let document = snippet(column: Self.documentFieldsColumn, rowid: hit.rowid, expression: expression)
                if document.contains(SearchSnippet.openMark) { snip = document }
            }
            if !snip.isEmpty { out[UTF8Key(hit.path)] = snip }
        }
        return (out, attempted)
    }

    /// `snippetMap` for a query made only of stop words: the body is read and scanned in Swift
    /// (`SearchSnippet.fragment`), because `snippet()` on such a query costs up to a second on one long
    /// OCR body (W40.fix-reader-fts-snippets). Same budget, same `attempted` count.
    private func scannedSnippetMap(terms: [SearchSnippet.Term], hits: [(rowid: Int64, path: String)],
                                   budget: TimeInterval) -> (snippets: [UTF8Key: String], attempted: Int) {
        guard let stmt = prepare("SELECT body FROM fts WHERE rowid = ?;") else { return ([:], hits.count) }
        defer { sqlite3_finalize(stmt) }
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, budget) * 1e9)
        var out: [UTF8Key: String] = [:]
        var attempted = 0
        for hit in hits {
            guard DispatchTime.now().uptimeNanoseconds < deadline else { break }
            attempted += 1
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            sqlite3_bind_int64(stmt, 1, hit.rowid)
            guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { continue }
            let body = String(decoding: UnsafeBufferPointer(start: c, count: Int(sqlite3_column_bytes(stmt, 0))), as: UTF8.self)
            if let snip = SearchSnippet.fragment(in: body, terms: terms) { out[UTF8Key(hit.path)] = snip }
        }
        return (out, attempted)
    }

    /// The FTS columns the OCR text box and an Advanced Search OCR-text rule match: the text and the user's
    /// Page 2's item-field values and the user's corrections (W49.reader-item-fields-search).
    nonisolated static let ocrTextColumns = "{body fields document_fields}"

    /// The FTS column index of `fields`, for `snippet()`.
    nonisolated static let fieldsColumn: Int32 = 3

    private static let documentFieldsColumn: Int32 = 5

    /// Page 2's item fields and the user's corrections, per indexed path among `paths` that has
    /// any. One scan of the rows that have any, since most files (made before the apps) have none.
    func itemFields(for paths: [String]) -> [UTF8Key: IndexedItemFields] {
        guard !paths.isEmpty, let stmt = prepare("SELECT path, header_fields, user_fields FROM files "
                                                 + "WHERE is_catalogue = 0 AND (header_fields <> '' OR user_fields <> '');") else { return [:] }
        defer { sqlite3_finalize(stmt) }
        // By bytes: two canonically equivalent spellings of a path are two rows, each with its own fields (S-242).
        let wanted = Set(paths.map(UTF8Key.init))
        var out: [UTF8Key: IndexedItemFields] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let path = readPath(stmt, 0).map(UTF8Key.init), wanted.contains(path) else { continue }
            let header = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let user = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let fields = IndexedItemFields(header: IndexedItemFields.fields(IndexedItemFields.decode(header)),
                                           user: IndexedItemFields.decode(user))
            if !fields.isEmpty { out[path] = fields }
        }
        return out
    }

    /// Every indexed path with corrections stored, and them.
    func storedUserFields() -> [String: [CheckableField: String]] {
        guard let stmt = prepare("SELECT path, user_fields FROM files WHERE is_catalogue = 0 AND user_fields <> '';") else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var out: [String: [CheckableField: String]] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let path = readPath(stmt, 0), let u = sqlite3_column_text(stmt, 1) else { continue }
            let values = IndexedItemFields.decode(String(cString: u))
            if !values.isEmpty { out[path] = values }
        }
        return out
    }

    /// Stores the user's corrections for indexed paths, in one transaction; a path not indexed is skipped (its
    /// extraction reads them). The number of rows changed.
    @discardableResult
    func setUserFields(_ changes: [String: [CheckableField: String]]) throws -> Int {
        try checkCurrentScope()
        guard !changes.isEmpty else { return 0 }
        try exec("BEGIN IMMEDIATE;")
        do {
            var changed = 0
            for (path, values) in changes {
                var rowid: Int64?
                if let sel = prepare("SELECT rowid FROM files WHERE path = ? AND is_catalogue = 0;") {
                    bindPath(sel, 1, path)
                    if sqlite3_step(sel) == SQLITE_ROW {
                        rowid = sqlite3_column_int64(sel, 0)
                    }
                    sqlite3_finalize(sel)
                }
                guard let rowid else { continue }
                try run("UPDATE files SET user_fields = ? WHERE rowid = ?;") {
                    self.bindText($0, 1, IndexedItemFields.encode(values))
                    sqlite3_bind_int64($0, 2, rowid)
                }
                try run("UPDATE fts SET fields = ? WHERE rowid = ?;") {
                    self.bindText($0, 1, IndexedItemFields.searchText(values))
                    sqlite3_bind_int64($0, 2, rowid)
                }
                changed += 1
            }
            try exec("COMMIT;")
            return changed
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Each indexed path's classification among `paths`, keyed by its bytes (S-242).
    func classifications(for paths: [String]) -> [UTF8Key: String] {
        guard !paths.isEmpty,
              let stmt = prepare("SELECT classification FROM fts WHERE rowid = "
                                 + "(SELECT rowid FROM files WHERE path = ?) LIMIT 1;") else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var out: [UTF8Key: String] = [:]
        for path in paths {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            bindPath(stmt, 1, path)
            if sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) {
                let value = String(cString: c)
                if !value.isEmpty { out[UTF8Key(path)] = value }
            }
        }
        return out
    }

    /// Per-path non-standard-PDF status (readable / has-text → `PDFFormatStatus`), for the paths that
    /// are indexed, keyed by their bytes (S-242). Unindexed paths are simply absent from the map. One prepared
    /// statement, reset per path, so it scales to the whole corpus.
    func formatFlags(for paths: [String]) -> [UTF8Key: PDFFormatStatus] {
        guard !paths.isEmpty, let stmt = prepare("SELECT readable, has_text FROM files WHERE path = ?;") else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var out: [UTF8Key: PDFFormatStatus] = [:]
        for p in paths {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            bindPath(stmt, 1, p)
            if sqlite3_step(stmt) == SQLITE_ROW {
                let readable = sqlite3_column_int(stmt, 0) != 0
                let hasText  = sqlite3_column_int(stmt, 1) != 0
                out[UTF8Key(p)] = PDFFormatStatus.classify(readable: readable, hasText: hasText)
            }
        }
        return out
    }

    /// Count of indexed files that need attention: unreadable OR opened-but-no-text. Corpus-wide over
    /// the entire (never-pruned, root-shared) index — see `needsAttentionCount(among:)` for the
    /// current-library-scoped count the UI badge uses.
    func needsAttentionCount() -> Int {
        guard let stmt = prepare("SELECT count(*) FROM files WHERE readable = 0 OR has_text = 0;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    /// Count of files needing attention (unreadable OR opened-but-no-text) **among `paths`** — the
    /// current library's path set. The index is shared across roots and never pruned, so a corpus-wide
    /// count over-reports after a root switch (rows for other roots / removed files); scoping to the
    /// live path set keeps the badge in step with the path-scoped `needsAttentionOnly` filter it drives.
    /// One prepared statement, reset per path (like `formatFlags`), so it scales to the whole corpus.
    func needsAttentionCount(among paths: [String]) -> Int {
        guard !paths.isEmpty, let stmt = prepare("SELECT readable, has_text FROM files WHERE path = ?;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        var count = 0
        for p in paths {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            bindPath(stmt, 1, p)
            if sqlite3_step(stmt) == SQLITE_ROW {
                let readable = sqlite3_column_int(stmt, 0) != 0
                let hasText  = sqlite3_column_int(stmt, 1) != 0
                if !readable || !hasText { count += 1 }
            }
        }
        return count
    }

    func indexedCount() -> Int {
        guard let stmt = prepare("SELECT count(*) FROM files;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    /// All stored paths as a set — one query, used by the pruner to diff against the live library.
    func allPaths() -> Set<String> {
        guard let stmt = prepare("SELECT path FROM files UNION SELECT path FROM catalogue_documents;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var set = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let path = readPath(stmt, 0) { set.insert(path) }
        }
        return set
    }

    /// Delete a batch of paths from both the bookkeeping and FTS tables. Batches of ~500 rows per
    /// transaction (mirrors `upsertBatch`'s discipline). Fully synchronous within each transaction
    /// (no await between BEGIN and COMMIT) to preserve the actor-reentrancy invariant.
    func deletePaths(_ paths: [String]) throws {
        try checkCurrentScope()
        guard !paths.isEmpty else { return }
        let batchSize = 500
        for start in stride(from: 0, to: paths.count, by: batchSize) {
            let end = min(start + batchSize, paths.count)
            let batch = paths[start..<end]
            try exec("BEGIN IMMEDIATE;")
            do {
                for path in batch {
                    try deleteCatalogueDocuments(at: path)
                    // Look up the rowid so we can delete the matching FTS row (FTS5 content tables
                    // are keyed by rowid, not by a column value).
                    if let sel = prepare("SELECT rowid FROM files WHERE path = ?;") {
                        bindPath(sel, 1, path)
                        if sqlite3_step(sel) == SQLITE_ROW {
                            let rowid = sqlite3_column_int64(sel, 0)
                            sqlite3_finalize(sel)
                            try run("DELETE FROM fts WHERE rowid = ?;") { sqlite3_bind_int64($0, 1, rowid) }
                            try run("DELETE FROM files WHERE rowid = ?;") { sqlite3_bind_int64($0, 1, rowid) }
                        } else {
                            sqlite3_finalize(sel)
                        }
                    }
                }
                try exec("COMMIT;")
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }
    }

    /// A prune's delete: drops only the `candidates` no file set recorded after `epoch` lists, decided in
    /// this actor turn so no indexing pass can read the rows in between (S-150).
    func deletePaths(_ candidates: [String], unlessListedSince epoch: Int,
                     in fence: ContentIndexer.SnapshotFence) throws {
        try deletePaths(fence.stillAbsent(candidates, since: epoch))
    }

    /// Post-pass maintenance: merge FTS segments and truncate the WAL. Actor-isolated so the
    /// sqlite3 handle is never touched off-actor. Skips on zero-row passes. Prefers incremental
    /// merge on small passes; full optimize only on bulk builds (rewrites the entire index —
    /// multi-second on 150k, blocks search for its duration, so it must not fire each pass).
    func performMaintenance(rowsIndexed: Int) {
        if rowsIndexed > 5000 {
            try? exec("INSERT INTO fts(fts) VALUES('optimize');")
            try? exec("INSERT INTO catalogue_fts(catalogue_fts) VALUES('optimize');")
        } else if rowsIndexed > 0 {
            try? exec("INSERT INTO fts(fts, rank) VALUES('merge', 500);")
            try? exec("INSERT INTO catalogue_fts(catalogue_fts, rank) VALUES('merge', 500);")
        }
        // Checkpoint: reclaim WAL space. TRUNCATE shrinks the -wal file; single-connection
        // design means no concurrent reader can leave it partial. Busy result is non-fatal.
        // Always runs (even after prune-only deletes with rowsIndexed == 0).
        try? exec("PRAGMA wal_checkpoint(TRUNCATE);")
    }

    /// Build a safe FTS5 MATCH expression: `"term1" "term2"*` (implicit AND), doubling embedded
    /// quotes. The LAST token gets a `*` prefix-wildcard so partial words match while typing
    /// (e.g. "news" → matches "newspaper"). Short tokens (≤2 chars) skip the wildcard because
    /// prefix expansion on 1–2-char terms is too broad (performance + relevance).
    nonisolated func ftsMatchExpression(_ query: String) -> String {
        matchTerms(query).map { $0.term }.joined(separator: " ")
    }

    /// `ftsMatchExpression` limited to the OCR text and the user's item fields:
    /// `{body fields document_fields} : ("term1" "term2"*)`.
    /// What `search` and `searchRanked` match with; empty for an empty query.
    nonisolated func ocrTextMatchExpression(_ query: String) -> String {
        let expression = ftsMatchExpression(query)
        return expression.isEmpty ? "" : "\(Self.ocrTextColumns) : (\(expression))"
    }

    /// The expression `snippet()` is given: `ftsMatchExpression` without its `SearchSnippet.stopWords`
    /// terms, or all of it when every term is one. Dropping AND-ed terms only widens the match, so every
    /// hit of the full expression still matches this one; the dropped words are just not highlighted.
    nonisolated func snippetMatchExpression(_ query: String) -> String {
        let terms = matchTerms(query)
        let kept = terms.filter { !SearchSnippet.stopWords.contains($0.token.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        return (kept.isEmpty ? terms : kept).map { $0.term }.joined(separator: " ")
    }

    /// Each whitespace-separated query token with its quoted (and, for the last, wildcarded) FTS5 term.
    /// The query's terms for `SearchSnippet.fragment` when every one is a stop word, else `nil` (then
    /// `snippetMatchExpression` leaves the stop words out and `snippet()` is cheap). The last term is a
    /// prefix where `matchTerms` makes it one.
    nonisolated func stopWordSnippetTerms(_ query: String, historicalSpelling: Bool = false) -> [SearchSnippet.Term]? {
        let tokens = query.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return nil }
        var terms: [SearchSnippet.Term] = []
        for (i, token) in tokens.enumerated() {
            let word = token.trimmingCharacters(in: .punctuationCharacters)
            guard let keys = ArchiveSearchTokenizer.wordKeys(word[...]),
                  SearchSnippet.stopWords.contains(keys.standard) else { return nil }
            terms.append(SearchSnippet.Term(word: keys.standard, isPrefix: i == tokens.count - 1 && token.count > 2,
                                            historical: historicalSpelling ? keys.historical : nil))
        }
        return terms
    }

    private nonisolated func matchTerms(_ query: String) -> [(token: Substring, term: String)] {
        let tokens = query.split(whereSeparator: { $0.isWhitespace })
        return tokens.enumerated().map { (i, tok) in
            let quoted = "\"" + tok.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            return (tok, i == tokens.count - 1 && tok.count > 2 ? quoted + "*" : quoted)
        }
    }

    // MARK: - SQLite helpers

    /// A scope owns a separate database, so only relative paths are stored. Keeping the
    /// mapping at the SQL boundary preserves absolute paths for the caller and for PDF I/O.
    private func bindPath(_ statement: OpaquePointer?, _ index: Int32, _ path: String) {
        guard let scope else { bindText(statement, index, path); return }
        if let relative = scope.relativePath(path) {
            bindText(statement, index, relative)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func readPath(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard let bytes = sqlite3_column_text(statement, index),
              let value = String(bytes: UnsafeBufferPointer(start: bytes,
                                                            count: Int(sqlite3_column_bytes(statement, index))),
                                 encoding: .utf8)
        else { return nil }
        guard let scope else { return value }
        return scope.absolutePath(value)
    }

    private func insertFTS(rowid: Int64, body: String, classification: String?, name: String, fields: String,
                           processingHeader: String, documentFields: String, path: String) throws {
        try run("""
            INSERT INTO fts(rowid, body, classification, name, fields, processing_header, document_fields, path)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?);
            """) { stmt in
            sqlite3_bind_int64(stmt, 1, rowid)
            self.bindText(stmt, 2, body)
            self.bindText(stmt, 3, classification ?? "")
            self.bindText(stmt, 4, name)
            self.bindText(stmt, 5, fields)
            self.bindText(stmt, 6, processingHeader)
            self.bindText(stmt, 7, documentFields)
            self.bindPath(stmt, 8, path)
        }
    }

    private func stepSearch(_ stmt: OpaquePointer, historicalSpelling: Bool) -> Int32 {
        searchTokenizer.withHistoricalSpelling(historicalSpelling) { sqlite3_step(stmt) }
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? lastMessage
            sqlite3_free(err)
            throw IndexError.sql(m)
        }
    }

    private func run(_ sql: String, _ bind: (OpaquePointer) -> Void) throws {
        guard let stmt = prepare(sql) else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw IndexError.sql(lastMessage) }
    }

    /// One search read: the table and the match expression it ran.
    struct SearchRead: Hashable, Sendable {
        enum Table: Sendable { case ocr, catalogue }
        let table: Table
        let match: String
    }

    /// Runs `body`'s search reads and returns, with their result, each read and the SQLite message of one that failed
    /// after the index opened (S-149): a statement that could not be prepared, or a step that ended in an error rather
    /// than at the last row. Without it such a read answers no hits, or only the hits read before the error, and the
    /// status bar stays healthy. An expression FTS5 rejects as written is a genuine zero-hit answer, not a failure.
    func checkedRead<T: Sendable>(_ body: @Sendable (isolated ContentIndex) -> T)
        -> (value: T, reads: [(read: SearchRead, failure: String?)]) {
        reads = []
        defer { reads = [] }
        let value = body(self)
        return (value, reads)
    }

    private func prepareRead(_ sql: String, _ read: SearchRead) -> OpaquePointer? {
        let stmt = prepare(sql)
        if stmt == nil { reads.append((read, lastMessage)) }
        return stmt
    }

    private func finishRead(_ rc: Int32, _ read: SearchRead) {
        let message = lastMessage
        // Words arrive quoted, but an Advanced Search expression SQLite still rejects gives no hits by design.
        let rejected = rc == SQLITE_ERROR && (message.hasPrefix("fts5: syntax error") || message.hasPrefix("no such column"))
        reads.append((read, rc == SQLITE_DONE || rejected ? nil : message))
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        return sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK ? stmt : nil
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text64(stmt, index, value, UInt64(value.utf8.count), TRANSIENT, UInt8(SQLITE_UTF8))
    }

    private var lastMessage: String { db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown SQLite error" }
}
