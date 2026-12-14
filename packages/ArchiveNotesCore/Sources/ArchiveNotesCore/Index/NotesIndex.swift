import Foundation
import SQLite3
import ArchiveCore

/// The SQLite database for Archive Notes. Item summaries, full-text search, and extract
/// provenance are caches rebuilt from Markdown. Organization tables hold durable data.
///
/// Forked from Reader's `ContentIndex`, adapted for UUID-keyed items with prose-tuned
/// BM25 weights (title=10, tags=6, linked-document names=3, body=1) per §1.4/§16.5 of the overview.
///
/// An `actor` so the SQLite connection is confined to one isolation domain (safe under Swift 6);
/// indexing runs off the main actor while the UI stays responsive.
public actor NotesIndex {
    public enum IndexError: Error { case open(String), sql(String) }

    private var db: OpaquePointer?
    private let searchTokenizer = ArchiveSearchTokenizer()
    private let url: URL
    /// Keep the cutoff after Put Back so older in-flight rows cannot become valid again.
    private var lastDeletion: [UUID: ContinuousClock.Instant] = [:]
    /// The reads made within the current `checkedRead`, each with the SQLite message if it failed (S-295).
    private var reads: [(read: IndexRead, failure: String?)] = []

    private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(url: URL) { self.url = url }

    /// Local to this index, so a synced pending marker alone cannot authorize crash recovery.
    public nonisolated var organizationRecoveryURL: URL { url.appendingPathExtension("organization-recovery") }

    /// Open (creating if needed) and bring the schema up to date. **All-or-nothing:** it either
    /// returns with `db` fully set up, or it throws with `db` back to nil. That nil is as load-bearing
    /// as the throw — the `guard db == nil` below is what makes this idempotent, so a handle left
    /// behind by a failed PRAGMA/migration/schema step would turn every later `open()` into a silent
    /// no-op and poison the DB for the life of the process (W23.m9). It costs more here than in
    /// Reader: this file also holds the app-owned `folders`/`memberships` tables, not only the
    /// disposable FTS cache.
    public func open() throws {
        guard db == nil else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            let message = lastMessage
            discardHandle()
            throw IndexError.open(message)
        }
        do {
            guard let db, searchTokenizer.register(on: db) == SQLITE_OK else {
                throw IndexError.sql("Could not register the archive search tokenizer: \(lastMessage)")
            }
            try openSchema()
        } catch {
            // `sqlite3_open_v2` is lazy: a corrupt or foreign file opens cleanly and fails on the
            // FIRST statement ("file is not a database"). Drop the handle so the next open() re-reads
            // the file instead of inheriting a connection every query fails on.
            discardHandle()
            throw error
        }
    }

    /// The PRAGMA + schema half of `open()`, split out so one `catch` covers every step of it.
    private func openSchema() throws {
        sqlite3_busy_timeout(db, 3000)
        try exec("PRAGMA journal_mode = WAL;")
        try exec("PRAGMA synchronous = NORMAL;")

        // Non-FTS items table: carries every field the list/sort UI needs without
        // reading .md files (§16.5 ItemSummary projection).
        try exec("""
            CREATE TABLE IF NOT EXISTS items(
                id TEXT PRIMARY KEY,
                mtime REAL,
                title TEXT,
                kind TEXT,
                date TEXT,
                date_precision TEXT,
                date_uncertain INTEGER,
                sort_date INTEGER,
                quality INTEGER,
                created REAL,
                modified REAL,
                managed_tags TEXT,
                source_count INTEGER DEFAULT 0,
                roundup INTEGER NOT NULL DEFAULT 0,
                sent_with TEXT,
                sent_with_uncertain INTEGER NOT NULL DEFAULT 0,
                display_calendar TEXT
            );
            """)

        // Additive migration (W7-S4): a DB created before `source_count` existed keeps its rows, so
        // `CREATE TABLE IF NOT EXISTS` above is a no-op for it. The items table is a rebuildable cache,
        // so an `ADD COLUMN` (default 0) is safe + non-destructive; stale rows read 0 until their next
        // mtime-triggered re-index refreshes the count. Guarded so a fresh DB (column already present)
        // doesn't hit a duplicate-column error.
        if !itemsHasColumn("source_count") {
            try exec("ALTER TABLE items ADD COLUMN source_count INTEGER DEFAULT 0;")
        }
        // NULL marks legacy rows that need a fresh disk projection even when their mtime is unchanged.
        // Keep the durable folders/memberships tables and the existing FTS rows intact during migration.
        if !itemsHasColumn("roundup") {
            try exec("ALTER TABLE items ADD COLUMN roundup INTEGER;")
        }
        // W37.dual-date: the sent-with date's role-labelled columns (wire value, e.g. "1958-03" or
        // "1950s"). Same additive guard; no backfill is needed — nothing yet carries a sent-with date.
        if !itemsHasColumn("sent_with") {
            try exec("ALTER TABLE items ADD COLUMN sent_with TEXT;")
        }
        if !itemsHasColumn("sent_with_uncertain") {
            try exec("ALTER TABLE items ADD COLUMN sent_with_uncertain INTEGER NOT NULL DEFAULT 0;")
        }
        // W24.cal1-toggle: the display calendar's raw value. A file may already carry
        // `display_calendar` (hand-written, or saved by a newer build) while its row predates the
        // column, so every existing row's mtime is set to -1: no file has that mtime, so the next build
        // re-reads every `.md` (the upsert's newer-row guard never fires against -1). Not the `roundup`
        // NULL marker — that column is NOT NULL in a DB created since it existed.
        if !itemsHasColumn("display_calendar") {
            try exec("ALTER TABLE items ADD COLUMN display_calendar TEXT;")
            try exec("UPDATE items SET mtime = -1;")
        }

        // W40.notes-remove-authors: notes have no authors any more. Both tables are rebuildable caches, so a DB
        // from before drops the column and its FTS table, and every row is re-read from its `.md` (mtime -1, as
        // for `display_calendar` above), which refills the new FTS table. The folders tables are untouched. One
        // transaction, so a failure part-way cannot leave an empty FTS table whose rows are never re-read.
        if itemsHasColumn("authors") {
            try exec("BEGIN IMMEDIATE;")
            do {
                try exec("ALTER TABLE items DROP COLUMN authors;")
                try exec("DROP TABLE IF EXISTS fts;")
                try exec("UPDATE items SET mtime = -1;")
                try exec("COMMIT;")
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }

        // Replace only the disposable search table. Mark old item projections stale so the
        // indexer rereads their verbatim Markdown. Folder and membership records stay in place.
        try exec("BEGIN IMMEDIATE;")
        do {
            guard let stmt = prepare("SELECT sql FROM sqlite_schema WHERE name = 'fts';") else {
                throw IndexError.sql(lastMessage)
            }
            let result = sqlite3_step(stmt)
            let schema = result == SQLITE_ROW ? sqlite3_column_text(stmt, 0).map { String(cString: $0) } : nil
            sqlite3_finalize(stmt)
            guard result == SQLITE_ROW || result == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
            if let schema, !schema.contains("tokenize='\(ArchiveSearchTokenizer.name)'") {
                try exec("DROP TABLE fts;")
                try exec("UPDATE items SET mtime = -1;")
            }
            try exec("""
                CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(
                    title, tags, links, body, id UNINDEXED, tokenize='\(ArchiveSearchTokenizer.name)'
                );
                """)
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
        try createExtractSources()
        try createItemDates()

        // Organizational tables (app-owned durable data — NOT pruned by mtime).
        try exec("""
            CREATE TABLE IF NOT EXISTS folders(
                id TEXT PRIMARY KEY,
                name TEXT,
                parent_id TEXT,
                sort_order INTEGER,
                kind TEXT DEFAULT 'normal',
                query_json TEXT
            );
            """)
        // `folder_id` is a FOREIGN KEY (W23.m15): without it the table happily stored a membership to
        // any UUID, so every note filed after a folder was deleted added a row nothing could render,
        // empty, or restore. NO ACTION rather than ON DELETE CASCADE, deliberately — a cascade would
        // make any accidental delete of a folder row silently destroy its contents, whereas NO ACTION
        // turns the same mistake into a loud constraint failure. `deleteFolderGraph` already deletes a
        // folder's memberships before the folder itself, which is exactly what NO ACTION requires.
        try exec("""
            CREATE TABLE IF NOT EXISTS memberships(
                item_id TEXT,
                folder_id TEXT,
                added_at REAL,
                PRIMARY KEY(item_id, folder_id),
                FOREIGN KEY(folder_id) REFERENCES folders(id)
            );
            """)
        try migrateMembershipsToForeignKey()
        try exec("CREATE INDEX IF NOT EXISTS memberships_folder ON memberships(folder_id);")
        try exec("CREATE INDEX IF NOT EXISTS memberships_item   ON memberships(item_id);")
        try exec("""
            CREATE TABLE IF NOT EXISTS template_assignments(
                folder_id TEXT PRIMARY KEY,
                template_id TEXT
            );
            """)
        try exec("""
            CREATE TABLE IF NOT EXISTS organization_maintenance(
                key TEXT PRIMARY KEY,
                completed_at REAL NOT NULL,
                finding_count INTEGER NOT NULL
            );
            """)

        try exec("""
            CREATE TABLE IF NOT EXISTS organization_agent_generation(
                generation TEXT NOT NULL,
                modified REAL NOT NULL
            );
            """)

        // Enforcement is per-connection and OFF by default, which is why every statement above — the
        // membership rebuild included — ran unconstrained. Last, so the migration could copy a legacy
        // table's pre-existing ghost rows through instead of failing on them: SQLite checks foreign
        // keys as rows are WRITTEN, so those survive here and are revived when `OrganizationStore.load`
        // restores the system folder they name. Only NEW violations are refused from now on.
        //
        // `template_assignments.folder_id` is deliberately left unconstrained: a stale assignment is
        // inert (the resolver simply finds nothing) and `clearDanglingAssignments` already tidies it,
        // so a second table rebuild would buy nothing and risk durable data.
        try exec("PRAGMA foreign_keys = ON;")
    }

    /// The primary and sent-with projections already exist in `items`. Re-read all Markdown once
    /// for additional dates, including entries older builds kept verbatim. Commit the mtime
    /// invalidation with the new table so an interrupted migration can be retried.
    private func createItemDates() throws {
        let existsSQL = "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'item_dates';"
        guard try scalarInt(existsSQL) == 0 else { return }
        try exec("BEGIN IMMEDIATE;")
        do {
            if try scalarInt(existsSQL) == 0 {
                try exec("""
                    CREATE TABLE item_dates(
                        uuid TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                        date TEXT NOT NULL,
                        precision TEXT NOT NULL,
                        uncertain INTEGER NOT NULL,
                        position INTEGER NOT NULL,
                        PRIMARY KEY(uuid, date)
                    ) WITHOUT ROWID;
                    UPDATE items SET mtime = NULL;
                    """)
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Create the cache and invalidate existing extracts in the same transaction. Their links only
    /// exist in Markdown, so the normal indexing pass rereads even extracts whose files haven't changed.
    /// NULL stays pending across interrupted builds and is accepted by the normal upsert.
    private func createExtractSources() throws {
        let existsSQL = "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'extract_sources';"
        guard try scalarInt(existsSQL) == 0 else { return }
        try exec("BEGIN IMMEDIATE;")
        do {
            // A second connection may have finished setup while this one waited for the write lock.
            if try scalarInt(existsSQL) == 0 {
                try exec("""
                    CREATE TABLE extract_sources(
                        extract_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                        passage_ordinal INTEGER NOT NULL,
                        source_note_id TEXT NOT NULL,
                        source_block_id TEXT,
                        source_block_index INTEGER,
                        PRIMARY KEY(extract_id, passage_ordinal)
                    ) WITHOUT ROWID;
                    CREATE INDEX extract_sources_by_note ON extract_sources(source_note_id);
                    UPDATE items SET mtime = NULL WHERE kind = 'extract';
                    """)
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Give a pre-W23.m15 `memberships` table its `folder_id` foreign key — the standard SQLite
    /// rebuild, since a constraint cannot be added in place. A no-op once the FK is present, so it
    /// costs one `PRAGMA` per launch thereafter.
    ///
    /// Runs BEFORE `PRAGMA foreign_keys = ON`, which is what lets the copy carry a legacy DB's ghost
    /// memberships across. Dropping them here instead would delete durable organization data to
    /// satisfy a constraint added after the fact — and those rows are precisely what comes back to
    /// life when the system folder they name is restored.
    private func migrateMembershipsToForeignKey() throws {
        guard !membershipsHaveForeignKey() else { return }
        try exec("BEGIN IMMEDIATE;")
        do {
            try exec("""
                CREATE TABLE memberships_new(
                    item_id TEXT,
                    folder_id TEXT,
                    added_at REAL,
                    PRIMARY KEY(item_id, folder_id),
                    FOREIGN KEY(folder_id) REFERENCES folders(id)
                );
                """)
            try exec("""
                INSERT INTO memberships_new(item_id, folder_id, added_at)
                SELECT item_id, folder_id, added_at FROM memberships;
                """)
            try exec("DROP TABLE memberships;")
            try exec("ALTER TABLE memberships_new RENAME TO memberships;")
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
        // The old table's indexes went with it; the `CREATE INDEX IF NOT EXISTS` pair in `openSchema`
        // runs immediately after this and rebuilds them.
    }

    /// Whether `memberships` already declares a foreign key — the migration guard.
    private func membershipsHaveForeignKey() -> Bool {
        guard let stmt = prepare("PRAGMA foreign_key_list(memberships);") else { return false }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    public func close() { discardHandle() }

    /// Release the connection and clear `db`. Uses `sqlite3_close_v2`, which — unlike `sqlite3_close`
    /// — never returns BUSY: it hands the handle back even if a statement outlived a mid-setup
    /// failure, so clearing `db` can't strand a live connection still holding the file lock.
    private func discardHandle() {
        if db != nil { sqlite3_close_v2(db); db = nil }
    }

    // MARK: - Mtime checks (incremental indexing)

    /// All stored (uuid-string, mtime) pairs in one query — the indexer pulls this once to
    /// partition items into work (mtime differs) vs skipped.
    public func existingMTimes() -> [String: Double] {
        guard let stmt = prepare("""
            SELECT id, mtime FROM items WHERE roundup IS NOT NULL AND mtime IS NOT NULL;
            """) else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var map: [String: Double] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) {
                map[String(cString: c)] = sqlite3_column_double(stmt, 1)
            }
        }
        return map
    }

    // MARK: - Upsert

    /// Batch-insert multiple rows in one transaction. All extraction must be done BEFORE calling
    /// this — no `await`/suspension between BEGIN and COMMIT (actor-reentrancy invariant).
    public func upsertBatch(_ rows: [NoteIndexRow]) throws {
        guard !rows.isEmpty else { return }
        try exec("BEGIN IMMEDIATE;")
        do {
            for row in rows { try upsertRow(row) }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// The body of a single-item upsert. Called inside an already-open transaction — fully
    /// synchronous (no await) to preserve the actor-reentrancy invariant.
    private func upsertRow(_ row: NoteIndexRow) throws {
        if let deletedAt = lastDeletion[row.id], row.capturedAt <= deletedAt { return }

        // A current disk file may legitimately predate the cached row after an outside restore.
        // Verify its ref here so neither a queued scan nor a delayed save can replace it with a
        // version that has since disappeared, even if that version carried a higher mtime.
        if let ref = row.fileRef, !ref.matchesCurrentFile() { return }

        let idStr = row.id.uuidString
        var rowid: Int64? = nil
        var storedMtime: Double? = nil

        if let sel = prepare("SELECT rowid, mtime FROM items WHERE id = ?;") {
            bindText(sel, 1, idStr)
            if sqlite3_step(sel) == SQLITE_ROW {
                rowid = sqlite3_column_int64(sel, 0)
                if sqlite3_column_type(sel, 1) != SQLITE_NULL {
                    storedMtime = sqlite3_column_double(sel, 1)
                }
            }
            sqlite3_finalize(sel)
        }

        // Rows without a file ref retain the timestamp ordering guard. Old ExtractBuilder.append
        // rows stored Unix-epoch mtimes, so allow a reference-date mtime to repair an unmistakably
        // Unix-epoch cache value. The one-day allowance accounts for plausible future file dates.
        if row.fileRef == nil, let storedMtime, storedMtime > row.mtime {
            let referenceDateCeiling = Date().timeIntervalSinceReferenceDate + 86_400
            guard storedMtime > referenceDateCeiling, row.mtime.isFinite, row.mtime <= referenceDateCeiling else {
                return
            }
        }

        if let rowid {
            // Update existing: delete old FTS row, update items row, insert new FTS row.
            try run("DELETE FROM fts WHERE rowid = ?;") { sqlite3_bind_int64($0, 1, rowid) }
            try run("""
                UPDATE items SET mtime=?, title=?, kind=?, date=?, date_precision=?,
                    date_uncertain=?, sort_date=?, quality=?, created=?,
                    modified=?, managed_tags=?, source_count=?, roundup=?, sent_with=?,
                    sent_with_uncertain=?, display_calendar=? WHERE rowid=?;
                """) { stmt in
                self.bindItemColumns(stmt, row, startIndex: 1)
                sqlite3_bind_int64(stmt, 17, rowid)
            }
            try insertFTS(rowid: rowid, row: row)
            try run("DELETE FROM extract_sources WHERE extract_id = ?;") { bindText($0, 1, idStr) }
            try run("DELETE FROM item_dates WHERE uuid = ?;") { bindText($0, 1, idStr) }
        } else {
            // Insert new row.
            try run("""
                INSERT INTO items(id, mtime, title, kind, date, date_precision,
                    date_uncertain, sort_date, quality, created, modified, managed_tags,
                    source_count, roundup, sent_with, sent_with_uncertain, display_calendar)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """) { stmt in
                self.bindText(stmt, 1, idStr)
                self.bindItemColumns(stmt, row, startIndex: 2)
            }
            let newRow = sqlite3_last_insert_rowid(db)
            try insertFTS(rowid: newRow, row: row)
        }
        for (position, date) in row.additionalDates.enumerated() {
            try run("INSERT INTO item_dates(uuid, date, precision, uncertain, position) VALUES (?, ?, ?, ?, ?);") {
                bindText($0, 1, idStr)
                bindText($0, 2, date.wireValue)
                bindText($0, 3, date.precision.rawValue)
                sqlite3_bind_int($0, 4, date.uncertain ? 1 : 0)
                sqlite3_bind_int64($0, 5, Int64(position))
            }
        }
        try insertExtractPassages(row.extractPassages, extractID: idStr)
    }

    private func insertExtractPassages(_ passages: [ExtractPassage], extractID: String) throws {
        guard !passages.isEmpty else { return }
        guard let stmt = prepare("""
            INSERT INTO extract_sources(extract_id, passage_ordinal, source_note_id, source_block_id, source_block_index)
            VALUES(?, ?, ?, ?, ?);
            """) else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, extractID)
        for (ordinal, passage) in passages.enumerated() {
            sqlite3_bind_int64(stmt, 2, Int64(ordinal))
            bindText(stmt, 3, passage.noteID.uuidString)
            if let id = passage.blockID { bindText(stmt, 4, id.uuidString) } else { sqlite3_bind_null(stmt, 4) }
            if let index = passage.blockIndex {
                sqlite3_bind_int64(stmt, 5, Int64(index))
            } else {
                sqlite3_bind_null(stmt, 5)
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
            sqlite3_reset(stmt)
        }
    }

    private func bindItemColumns(_ stmt: OpaquePointer?, _ row: NoteIndexRow, startIndex s: Int32) {
        sqlite3_bind_double(stmt, s, row.mtime)
        bindText(stmt, s + 1, row.title)
        bindText(stmt, s + 2, row.kind.rawValue)
        if let d = row.date { bindText(stmt, s + 3, d) } else { sqlite3_bind_null(stmt, s + 3) }
        if let dp = row.datePrecision { bindText(stmt, s + 4, dp.rawValue) } else { sqlite3_bind_null(stmt, s + 4) }
        sqlite3_bind_int(stmt, s + 5, row.dateUncertain ? 1 : 0)
        if let sd = row.sortDate { sqlite3_bind_int64(stmt, s + 6, Int64(sd)) } else { sqlite3_bind_null(stmt, s + 6) }
        if let q = row.quality { sqlite3_bind_int64(stmt, s + 7, Int64(q)) } else { sqlite3_bind_null(stmt, s + 7) }
        sqlite3_bind_double(stmt, s + 8, row.created.timeIntervalSince1970)
        sqlite3_bind_double(stmt, s + 9, row.modified.timeIntervalSince1970)
        bindText(stmt, s + 10, row.managedTags)
        sqlite3_bind_int64(stmt, s + 11, Int64(row.sourceCount))
        sqlite3_bind_int(stmt, s + 12, row.roundup ? 1 : 0)
        if let sent = row.sentWith { bindText(stmt, s + 13, sent.wireValue) } else { sqlite3_bind_null(stmt, s + 13) }
        sqlite3_bind_int(stmt, s + 14, row.sentWithUncertain ? 1 : 0)
        if let cal = row.displayCalendar { bindText(stmt, s + 15, cal.rawValue) } else { sqlite3_bind_null(stmt, s + 15) }
    }

    private func insertFTS(rowid: Int64, row: NoteIndexRow) throws {
        try run("INSERT INTO fts(rowid, title, tags, links, body, id) VALUES(?, ?, ?, ?, ?, ?);") { stmt in
            sqlite3_bind_int64(stmt, 1, rowid)
            self.bindText(stmt, 2, row.title)
            self.bindText(stmt, 3, row.tags)
            self.bindText(stmt, 4, row.linkedDocs)
            self.bindText(stmt, 5, row.body)
            self.bindText(stmt, 6, row.id.uuidString)
        }
    }

    // MARK: - Extract provenance

    // Keep the source-note seek outside the join, even when the planner has no table statistics.
    static let extractsDerivedSQL = """
        SELECT sources.extract_id, items.title, sources.source_block_id, sources.source_block_index
        FROM extract_sources AS sources
        CROSS JOIN items ON items.id = sources.extract_id
        WHERE sources.source_note_id = ?
        ORDER BY sources.extract_id, sources.passage_ordinal;
        """

    /// Resolve reverse provenance using only matching passage rows and their extract titles.
    public func extractsDerived(from noteID: UUID) -> [DerivedExtractRef] {
        guard let stmt = prepare(Self.extractsDerivedSQL) else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, noteID.uuidString)
        var extracts: [UUID: (title: String, passages: [ExtractPassage])] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let rawID = sqlite3_column_text(stmt, 0),
                  let id = UUID(uuidString: String(cString: rawID)) else { continue }
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let blockID = sqlite3_column_text(stmt, 2).flatMap { UUID(uuidString: String(cString: $0)) }
            let blockIndex = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 3))
            extracts[id, default: (title, [])].passages.append(
                ExtractPassage(noteID: noteID, blockID: blockID, blockIndex: blockIndex)
            )
        }
        return extracts.map { id, entry in
            DerivedExtractRef(id: id, title: entry.title, passages: entry.passages)
        }.sorted(by: DerivedExtractRef.orderedByTitle)
    }

    // MARK: - Search

    /// Full-text search -> matching item UUIDs in **bm25 relevance order** (best match first).
    /// Column weights (FTS5 column order: title, tags, links, body): title=10, tags=6, linked-document names=3,
    /// body=1 — prose-tuned per §1.4/§16.5.
    public func search(_ query: String, limit: Int? = nil, historicalSpelling: Bool = false) -> [UUID] {
        search(expression: ftsMatchExpression(query), limit: limit, historicalSpelling: historicalSpelling)
    }

    /// Full-text search with a ready FTS5 expression, in bm25 order: an Advanced Search text rule's, which
    /// `AdvancedSearchText.ftsExpression` builds so no typed text is FTS5 syntax (W40.notes-advanced-search).
    public func search(expression match: String, limit: Int? = nil, historicalSpelling: Bool = false) -> [UUID] {
        rankedRows(match: match, limit: limit, historicalSpelling: historicalSpelling).map(\.id)
    }

    public struct RankedSearch: Sendable {
        public let ids: [UUID]
        public let excerpts: [UUID: [SearchExcerpt.Segment]]

        public init(ids: [UUID], excerpts: [UUID: [SearchExcerpt.Segment]]) {
            self.ids = ids
            self.excerpts = excerpts
        }
    }

    /// Preserve the full ranking. Preview work is bounded separately so a common word in a
    /// large library does not build an excerpt for every hit or stall subsequent searches.
    public func searchRanked(_ query: String, historicalSpelling: Bool = false) -> RankedSearch {
        let match = ftsMatchExpression(query)
        let rows = rankedRows(match: match, limit: nil, historicalSpelling: historicalSpelling)
        var excerpts: [UUID: [SearchExcerpt.Segment]] = [:]
        let fullHighlight = SearchExcerpt.needsFullHighlight(for: match)
        let fragments = fullHighlight
            ? "highlight(fts, 3, ?1, ?2), highlight(fts, 0, ?1, ?2), highlight(fts, 1, ?1, ?2), highlight(fts, 2, ?1, ?2)"
            : "snippet(fts, -1, ?1, ?2, ?3, ?4)"
        if !rows.isEmpty {
            let snippetRead = IndexRead(table: .snippets, key: match)
            if let stmt = prepareRead("SELECT \(fragments) FROM fts WHERE fts MATCH ?5 AND rowid = ?6;", snippetRead) {
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, SearchExcerpt.openMark)
                bindText(stmt, 2, SearchExcerpt.closeMark)
                if !fullHighlight {
                    bindText(stmt, 3, SearchExcerpt.ellipsis)
                    sqlite3_bind_int(stmt, 4, Int32(SearchExcerpt.tokenCount))
                }
                bindText(stmt, 5, match)
                let deadline = DispatchTime.now() + .milliseconds(250)
                var snippetFailed = false
                for row in rows.prefix(100) {
                    guard !Task.isCancelled, DispatchTime.now() < deadline else { break }
                    sqlite3_reset(stmt)
                    sqlite3_bind_int64(stmt, 6, row.rowID)
                    let rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
                    if rc == SQLITE_ROW {
                        for column in 0..<sqlite3_column_count(stmt) {
                            guard let text = sqlite3_column_text(stmt, column) else { continue }
                            let marked = String(decoding: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(stmt, column))),
                                                as: UTF8.self)
                            let snippet = fullHighlight ? SearchExcerpt.excerpt(fromFullHighlight: marked) : marked
                            let segments = SearchExcerpt.segments(from: snippet)
                            if SearchExcerpt.hasMatch(segments) {
                                excerpts[row.id] = segments
                                break
                            }
                        }
                    } else if rc != SQLITE_DONE {
                        finishRead(rc, snippetRead)
                        snippetFailed = true
                        break
                    }
                }
                if !snippetFailed, !Task.isCancelled {
                    finishRead(SQLITE_DONE, snippetRead)
                }
            }
        }
        return RankedSearch(ids: rows.map(\.id), excerpts: excerpts)
    }

    private func rankedRows(match: String, limit: Int?, historicalSpelling: Bool) -> [(rowID: Int64, id: UUID)] {
        guard !match.isEmpty, !Task.isCancelled else { return [] }
        let order = "ORDER BY bm25(fts, 10.0, 6.0, 3.0, 1.0)"
        let sql = "SELECT rowid, id FROM fts WHERE fts MATCH ? \(order)" + (limit == nil ? ";" : " LIMIT ?;")
        let read = IndexRead(table: .fts, key: match)
        guard let stmt = prepareRead(sql, read) else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, match)
        if let limit { sqlite3_bind_int64(stmt, 2, Int64(limit)) }
        var rows: [(Int64, UUID)] = []
        var rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
        while !Task.isCancelled, rc == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1), let uuid = UUID(uuidString: String(cString: c)) {
                rows.append((sqlite3_column_int64(stmt, 0), uuid))
            }
            rc = stepSearch(stmt, historicalSpelling: historicalSpelling)
        }
        if !Task.isCancelled { finishRead(rc, read) }
        return rows
    }

    private func stepSearch(_ stmt: OpaquePointer, historicalSpelling: Bool) -> Int32 {
        searchTokenizer.withHistoricalSpelling(historicalSpelling) { sqlite3_step(stmt) }
    }

    // MARK: - ItemSummary projection

    /// Load an ItemSummary for a specific UUID from the items table.
    public func summary(for id: UUID) -> ItemSummary? {
        let read = IndexRead(table: .items, key: id.uuidString)
        guard let stmt = prepareRead("""
            SELECT id, title, kind, date, date_precision, date_uncertain,
                   sort_date, quality, created, modified, mtime, managed_tags, source_count, roundup,
                   sent_with, sent_with_uncertain, display_calendar
            FROM items WHERE id = ?;
            """, read) else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id.uuidString)
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_ROW else {
            finishRead(rc, read)
            return nil
        }
        guard var summary = readSummaryRow(stmt) else {
            finishRead(SQLITE_DONE, read)
            return nil
        }
        summary.additionalDates = additionalDates(for: id)[id] ?? []
        finishRead(SQLITE_DONE, read)
        return summary
    }

    /// Load every indexed item as an `ItemSummary` (the item-list projection, §16.5). Used by the
    /// browser to render the list without touching `.md` files. Ordering is left to the UI
    /// (`NotesSort`); rows that fail to decode (corrupt UUID) are skipped rather than aborting.
    public func allSummaries() -> [ItemSummary] {
        let read = IndexRead(table: .items, key: "all")
        guard let stmt = prepareRead("""
            SELECT id, title, kind, date, date_precision, date_uncertain,
                   sort_date, quality, created, modified, mtime, managed_tags, source_count, roundup,
                   sent_with, sent_with_uncertain, display_calendar
            FROM items;
            """, read) else { return [] }
        defer { sqlite3_finalize(stmt) }
        // Step the items cursor first so both reads share the same SQLite snapshot.
        var rc = sqlite3_step(stmt)
        guard rc == SQLITE_ROW else {
            finishRead(rc, read)
            return []
        }
        var out: [ItemSummary] = []
        var dates = additionalDates()
        repeat {
            if var row = readSummaryRow(stmt) {
                row.additionalDates = dates.removeValue(forKey: row.id) ?? []
                out.append(row)
            }
            rc = sqlite3_step(stmt)
        } while rc == SQLITE_ROW
        finishRead(rc, read)
        return out
    }

    /// One query for the entire list, or a UUID-keyed lookup for one summary.
    private func additionalDates(for id: UUID? = nil) -> [UUID: [DateValue]] {
        let scope = id == nil ? "" : "WHERE uuid = ?"
        let read = IndexRead(table: .itemDates, key: id?.uuidString ?? "all")
        guard let stmt = prepareRead("""
            SELECT uuid, date, precision, uncertain FROM item_dates \(scope) ORDER BY uuid, position;
            """, read) else { return [:] }
        defer { sqlite3_finalize(stmt) }
        if let id { bindText(stmt, 1, id.uuidString) }
        var dates: [UUID: [DateValue]] = [:]
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            guard let uuid = sqlite3_column_text(stmt, 0).flatMap({ UUID(uuidString: String(cString: $0)) }),
                  let wire = sqlite3_column_text(stmt, 1).map({ String(cString: $0) }),
                  let precision = sqlite3_column_text(stmt, 2).flatMap({
                      Item.DatePrecision(rawValue: String(cString: $0))
                  }) else {
                rc = sqlite3_step(stmt)
                continue
            }
            let date = precision == .decade && wire.hasSuffix("s") ? String(wire.dropLast()) : wire
            if let value = DateValue(date: date, precision: precision,
                                     uncertain: sqlite3_column_int(stmt, 3) != 0) {
                dates[uuid, default: []].append(value)
            }
            rc = sqlite3_step(stmt)
        }
        finishRead(rc, read)
        return dates
    }

    /// All indexed item IDs as a set.
    public func allIndexedIDs() -> Set<UUID> {
        guard let stmt = prepare("SELECT id FROM items;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var set = Set<UUID>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0), let uuid = UUID(uuidString: String(cString: c)) {
                set.insert(uuid)
            }
        }
        return set
    }

    public func indexedCount() -> Int {
        guard let stmt = prepare("SELECT count(*) FROM items;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    // MARK: - Pruning

    /// Delete items by UUID from the items and FTS tables. Additional dates and owned extract passages cascade;
    /// deleting a source note leaves provenance in its snapshot extracts. Batches of 500 rows per
    /// transaction. Fully synchronous within each transaction (no await between BEGIN/COMMIT).
    public func deleteItems(_ ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        let batchSize = 500
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let end = min(start + batchSize, ids.count)
            let batch = ids[start..<end]
            let cutoff = ContinuousClock.now
            try exec("BEGIN IMMEDIATE;")
            do {
                for id in batch {
                    let idStr = id.uuidString
                    if let sel = prepare("SELECT rowid FROM items WHERE id = ?;") {
                        bindText(sel, 1, idStr)
                        if sqlite3_step(sel) == SQLITE_ROW {
                            let rowid = sqlite3_column_int64(sel, 0)
                            sqlite3_finalize(sel)
                            try run("DELETE FROM fts WHERE rowid = ?;") { sqlite3_bind_int64($0, 1, rowid) }
                            try run("DELETE FROM items WHERE rowid = ?;") { sqlite3_bind_int64($0, 1, rowid) }
                        } else {
                            sqlite3_finalize(sel)
                        }
                    }
                }
                try exec("COMMIT;")
                // Include UUIDs without a row. Their first projection may still be in flight.
                for id in batch { lastDeletion[id] = cutoff }
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }
    }

    // MARK: - Maintenance

    /// Post-pass maintenance: merge FTS segments and truncate the WAL.
    public func performMaintenance(rowsIndexed: Int) {
        if rowsIndexed > 5000 {
            try? exec("INSERT INTO fts(fts) VALUES('optimize');")
        } else if rowsIndexed > 0 {
            try? exec("INSERT INTO fts(fts, rank) VALUES('merge', 500);")
        }
        try? exec("PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: - FTS match expression

    /// Build a safe FTS5 MATCH expression: `"term1" "term2"*` (implicit AND), doubling embedded
    /// quotes. Last token gets `*` prefix-wildcard if >2 chars for as-you-type matching.
    public nonisolated func ftsMatchExpression(_ query: String) -> String {
        let tokens = query.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return "" }
        return tokens.enumerated()
            .map { (i, tok) in
                let quoted = "\"" + tok.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                if i == tokens.count - 1 && tok.count > 2 {
                    return quoted + "*"
                }
                return quoted
            }
            .joined(separator: " ")
    }

    // MARK: - Folder CRUD (organizational tables — app-owned, NOT pruned by mtime)

    /// The three organization reads throw on a failed prepare or step rather than returning the rows
    /// read so far: `OrganizationStore.load` adopts what they return as the folder graph and may export
    /// it over `organization.json`, so a half-read must not look like a whole one
    /// (W40.fix-notes-index-failure-empty-fu1).
    public func allFolders() throws -> [VFolder] {
        guard let stmt = prepare("SELECT id, name, parent_id, sort_order, kind, query_json FROM folders;") else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        var result: [VFolder] = []
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            defer { rc = sqlite3_step(stmt) }
            guard let c0 = sqlite3_column_text(stmt, 0),
                  let uuid = UUID(uuidString: String(cString: c0)) else { continue }
            let name = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let parentId: UUID? = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil :
                sqlite3_column_text(stmt, 2).flatMap { UUID(uuidString: String(cString: $0)) }
            let sortOrder = Int(sqlite3_column_int64(stmt, 3))
            let kindStr = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "normal"
            let kind = VFolder.Kind(rawValue: kindStr) ?? .normal
            let queryJSON: String? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil :
                sqlite3_column_text(stmt, 5).map { String(cString: $0) }
            result.append(VFolder(id: uuid, name: name, parentId: parentId,
                                  sortOrder: sortOrder, kind: kind, queryJSON: queryJSON))
        }
        guard rc == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
        return result
    }

    public func insertFolder(_ f: VFolder) throws {
        try run("""
            INSERT OR REPLACE INTO folders(id, name, parent_id, sort_order, kind, query_json)
            VALUES(?, ?, ?, ?, ?, ?);
            """) { stmt in
            self.bindText(stmt, 1, f.id.uuidString)
            self.bindText(stmt, 2, f.name)
            if let p = f.parentId { self.bindText(stmt, 3, p.uuidString) } else { sqlite3_bind_null(stmt, 3) }
            sqlite3_bind_int64(stmt, 4, Int64(f.sortOrder))
            self.bindText(stmt, 5, f.kind.rawValue)
            if let q = f.queryJSON { self.bindText(stmt, 6, q) } else { sqlite3_bind_null(stmt, 6) }
        }
    }

    /// Update an existing folder row in place.
    ///
    /// A real `UPDATE`, no longer an alias for `insertFolder`'s `INSERT OR REPLACE` (W23.m15).
    ///
    /// **The REPLACE was survivable, and the tests say so** — an early draft of this change claimed the
    /// opposite. REPLACE satisfies the conflict by deleting the existing row and inserting a new one,
    /// but SQLite checks an *immediate* foreign key at the END of the statement: deleting and
    /// re-inserting the same primary key nets the violation count back to zero, and NO ACTION means the
    /// child rows were never touched in between. Restoring the old alias reddens nothing about
    /// memberships. Two reasons this is still the right shape:
    ///
    /// 1. It is **non-upserting**, which is what "update" should mean here: a row that isn't there is a
    ///    no-op, not a resurrection from a stale in-memory copy. Both callers (`renameFolder`,
    ///    `moveFolder`) have already found the folder in the graph.
    /// 2. It removes the delete-and-reinsert entirely, so no rename's correctness rests on the FK
    ///    having been declared NO ACTION. Declare `ON DELETE CASCADE` here one day and a REPLACE
    ///    *would* silently empty the folder; an in-place UPDATE cannot.
    public func updateFolder(_ f: VFolder) throws {
        try run("""
            UPDATE folders SET name = ?, parent_id = ?, sort_order = ?, kind = ?, query_json = ?
            WHERE id = ?;
            """) { stmt in
            self.bindText(stmt, 1, f.name)
            if let p = f.parentId { self.bindText(stmt, 2, p.uuidString) } else { sqlite3_bind_null(stmt, 2) }
            sqlite3_bind_int64(stmt, 3, Int64(f.sortOrder))
            self.bindText(stmt, 4, f.kind.rawValue)
            if let q = f.queryJSON { self.bindText(stmt, 5, q) } else { sqlite3_bind_null(stmt, 5) }
            self.bindText(stmt, 6, f.id.uuidString)
        }
    }

    public func deleteFolder(id: UUID) throws {
        try run("DELETE FROM folders WHERE id = ?;") { self.bindText($0, 1, id.uuidString) }
    }

    // MARK: - Membership CRUD

    public func allMemberships() throws -> [Membership] {
        guard let stmt = prepare("SELECT item_id, folder_id, added_at FROM memberships;") else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        var result: [Membership] = []
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            defer { rc = sqlite3_step(stmt) }
            guard let c0 = sqlite3_column_text(stmt, 0),
                  let itemId = UUID(uuidString: String(cString: c0)),
                  let c1 = sqlite3_column_text(stmt, 1),
                  let folderId = UUID(uuidString: String(cString: c1)) else { continue }
            let addedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            result.append(Membership(itemId: itemId, folderId: folderId, addedAt: addedAt))
        }
        guard rc == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
        return result
    }

    public func insertMembership(_ m: Membership) throws {
        try run("INSERT OR IGNORE INTO memberships(item_id, folder_id, added_at) VALUES(?, ?, ?);") { stmt in
            self.bindText(stmt, 1, m.itemId.uuidString)
            self.bindText(stmt, 2, m.folderId.uuidString)
            sqlite3_bind_double(stmt, 3, m.addedAt.timeIntervalSince1970)
        }
    }

    public func deleteMembership(item: UUID, folder: UUID) throws {
        try run("DELETE FROM memberships WHERE item_id = ? AND folder_id = ?;") { stmt in
            self.bindText(stmt, 1, item.uuidString)
            self.bindText(stmt, 2, folder.uuidString)
        }
    }

    private func deleteMembershipsForFolder(_ folderId: UUID) throws {
        try run("DELETE FROM memberships WHERE folder_id = ?;") { self.bindText($0, 1, folderId.uuidString) }
    }

    public func deleteMembershipsForItem(_ itemId: UUID) throws {
        try exec("BEGIN IMMEDIATE;")
        do {
            try run("DELETE FROM memberships WHERE item_id = ?;") { self.bindText($0, 1, itemId.uuidString) }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Remove legacy memberships whose folder row is genuinely gone, once per store. The caller must
    /// restore the fixed-ID system folders first: their older ghost memberships are recoverable data.
    /// Returns the number found on the first run, including zero; returns nil after the sweep is stamped.
    public func sweepGhostMembershipsOnce() throws -> Int? {
        let key = "w23-m15-ghost-memberships-v1"
        if try organizationMaintenanceCompleted(key) { return nil }

        try exec("BEGIN IMMEDIATE;")
        do {
            // Another connection may have completed the sweep between the fast check and our lock.
            if try organizationMaintenanceCompleted(key) {
                try exec("COMMIT;")
                return nil
            }
            let count = try scalarInt("""
                SELECT COUNT(*) FROM memberships AS m
                LEFT JOIN folders AS f ON f.id = m.folder_id
                WHERE f.id IS NULL;
                """)
            try exec("""
                DELETE FROM memberships
                WHERE NOT EXISTS (SELECT 1 FROM folders WHERE folders.id = memberships.folder_id);
                """)
            try run("INSERT INTO organization_maintenance(key, completed_at, finding_count) VALUES(?, ?, ?);") { stmt in
                self.bindText(stmt, 1, key)
                sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
                sqlite3_bind_int64(stmt, 3, Int64(count))
            }
            try exec("COMMIT;")
            return count
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    // MARK: - Template assignment CRUD

    public func allTemplateAssignments() throws -> [TemplateAssignment] {
        guard let stmt = prepare("SELECT folder_id, template_id FROM template_assignments;") else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        var result: [TemplateAssignment] = []
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            defer { rc = sqlite3_step(stmt) }
            guard let c0 = sqlite3_column_text(stmt, 0),
                  let folderId = UUID(uuidString: String(cString: c0)),
                  let c1 = sqlite3_column_text(stmt, 1),
                  let templateId = UUID(uuidString: String(cString: c1)) else { continue }
            result.append(TemplateAssignment(folderId: folderId, templateId: templateId))
        }
        guard rc == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
        return result
    }

    public func insertTemplateAssignment(_ a: TemplateAssignment) throws {
        try run("INSERT OR REPLACE INTO template_assignments(folder_id, template_id) VALUES(?, ?);") { stmt in
            self.bindText(stmt, 1, a.folderId.uuidString)
            self.bindText(stmt, 2, a.templateId.uuidString)
        }
    }

    public func deleteTemplateAssignment(folder: UUID) throws {
        try run("DELETE FROM template_assignments WHERE folder_id = ?;") { self.bindText($0, 1, folder.uuidString) }
    }

    // MARK: - Multi-row organization transactions (W23.m13)

    // Each of these is ONE method rather than BEGIN/COMMIT exposed to the caller, for the same reason
    // `upsertBatch` is: this actor's transaction invariant is "no suspension between BEGIN and COMMIT".
    // A caller awaiting each leg across the actor boundary could let another mutation interleave inside
    // the open transaction — and `OrganizationStore` is `@MainActor`, which is reentrant at every await.

    /// Delete a folder and everything that referenced it as ONE unit: the reparented children, the
    /// folder's memberships, its template assignment, and the folder row. Either all of it lands or
    /// none of it does.
    ///
    /// Before W23.m13 these were four independent writes. The nastiest ordering was real and silent: the
    /// memberships delete commits, the folder delete then fails, and the caller's in-memory cleanup is
    /// skipped by the throw — so memory (and `organization.json`, whose export never runs) still list
    /// the memberships while the DB has none. `load()` prefers the DB whenever it holds folders, so the
    /// next launch adopts the lossy half as the durable truth and the items are orphaned with no §3.6
    /// confirmation ever shown.
    public func deleteFolderGraph(id: UUID, reparentedChildren: [VFolder]) throws {
        try exec("BEGIN IMMEDIATE;")
        do {
            // `updateFolder`, not `insertFolder`: these rows already exist, so this is an update, and
            // it should not silently re-create a child that another window deleted (W23.m15).
            for child in reparentedChildren { try updateFolder(child) }
            try deleteMembershipsForFolder(id)
            try deleteTemplateAssignment(folder: id)
            try deleteFolder(id: id)
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Move one item's membership from `source` to `target` as ONE unit — the durable half of a MOVE.
    ///
    /// The insert precedes the delete inside the transaction, so the item is never transiently
    /// member-less and a move can still never trip the §3.6 delete-last-instance guard. Because it is a
    /// transaction, a failed source-removal no longer leaves the item **replicated in both folders**
    /// while the UI reports a move (W23.m13): the target add rolls back with it.
    public func moveMembership(item: UUID, from source: UUID, to target: UUID, addedAt: Date) throws {
        try exec("BEGIN IMMEDIATE;")
        do {
            try insertMembership(Membership(itemId: item, folderId: target, addedAt: addedAt))
            try deleteMembership(item: item, folder: source)
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    /// Clear several folders' template assignments as ONE unit, so a failure part-way through cannot
    /// leave some folders pointing at a template and others not (W23.m13).
    public func deleteTemplateAssignments(folders: [UUID]) throws {
        guard !folders.isEmpty else { return }
        try exec("BEGIN IMMEDIATE;")
        do {
            for f in folders { try deleteTemplateAssignment(folder: f) }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    #if DEBUG
    /// Test-only fault-injection seam: run one raw statement on this index's connection.
    /// `OrganizationAtomicityTests` (W23.m13) uses it to install a `RAISE(ABORT)` trigger that breaks
    /// exactly ONE leg of a transaction, which is the only way to prove the other legs roll back.
    /// Not compiled into Release.
    func executeForTesting(_ sql: String) throws { try exec(sql) }

    /// Test-only: the index names attached to `table`. `SystemFolderIntegrityTests` (W23.m15) uses it
    /// to prove the FK migration's `DROP TABLE` didn't leave the memberships indexes behind — a loss
    /// nothing else would report, since a missing index is a silent full scan, not an error.
    func indexNamesForTesting(_ table: String) -> Set<String> {
        guard let stmt = prepare("PRAGMA index_list(\(table));") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) { names.insert(String(cString: c)) }
        }
        return names
    }
    #endif

    // MARK: - Bulk organization replace (for JSON import on DB wipe)

    public func organizationAgentVersion() throws -> OrganizationFile.AgentVersion? {
        guard let stmt = prepare("SELECT generation, modified FROM organization_agent_generation LIMIT 1;")
        else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        switch sqlite3_step(stmt) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let raw = sqlite3_column_text(stmt, 0), let generation = UUID(uuidString: String(cString: raw))
            else { throw IndexError.sql("Invalid organization generation") }
            return OrganizationFile.AgentVersion(generation: generation,
                modified: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)))
        default: throw IndexError.sql(lastMessage)
        }
    }

    public func replaceOrganization(folders: [VFolder], memberships: [Membership],
                             assignments: [TemplateAssignment], agentVersion: OrganizationFile.AgentVersion? = nil) throws {
        try exec("BEGIN IMMEDIATE;")
        do {
            // Children before parents, then parents before children on the way back in — the FK's
            // ordering, not a style choice: clearing `folders` while a membership still referenced a
            // row would be refused outright (W23.m15).
            try exec("DELETE FROM memberships;")
            try exec("DELETE FROM template_assignments;")
            try exec("DELETE FROM folders;")
            for f in folders { try insertFolder(f) }
            for m in memberships { try insertMembership(m) }
            for a in assignments { try insertTemplateAssignment(a) }
            try exec("DELETE FROM organization_agent_generation;")
            if let agentVersion {
                guard let stmt = prepare("INSERT INTO organization_agent_generation VALUES (?, ?);")
                else { throw IndexError.sql(lastMessage) }
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, agentVersion.generation.uuidString)
                sqlite3_bind_double(stmt, 2, agentVersion.modified.timeIntervalSince1970)
                guard sqlite3_step(stmt) == SQLITE_DONE else { throw IndexError.sql(lastMessage) }
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    // MARK: - SQLite helpers

    private func readSummaryRow(_ stmt: OpaquePointer?) -> ItemSummary? {
        guard let c0 = sqlite3_column_text(stmt, 0),
              let uuid = UUID(uuidString: String(cString: c0)) else { return nil }

        let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
        let kindStr = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "note"
        let kind = Item.Kind(rawValue: kindStr) ?? .note
        let date: String? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil :
            sqlite3_column_text(stmt, 3).map { String(cString: $0) }
        let dpStr = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil :
            sqlite3_column_text(stmt, 4).map { String(cString: $0) }
        let datePrecision = dpStr.flatMap { Item.DatePrecision(rawValue: $0) }
        let dateUncertain = sqlite3_column_int(stmt, 5) != 0
        let sortDate: Int? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil :
            Int(sqlite3_column_int64(stmt, 6))
        let quality: Int? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil :
            ItemSummary.supportedQuality(Int(sqlite3_column_int64(stmt, 7)))
        let created = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        let modified = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        let mtime = sqlite3_column_double(stmt, 10)
        let tagsJSON = sqlite3_column_text(stmt, 11).map { String(cString: $0) } ?? "[]"
        let managedTags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        let sourceCount = Int(sqlite3_column_int64(stmt, 12))
        // A wire value that no longer parses (hand-edited cache) reads as no sent-with date; the next
        // re-index from the authoritative `.md` repairs it.
        let sentWith: ArchiveDate? = sqlite3_column_type(stmt, 14) == SQLITE_NULL ? nil :
            sqlite3_column_text(stmt, 14).flatMap { ArchiveDate.parse(wireValue: String(cString: $0)) }

        return ItemSummary(id: uuid, title: title, kind: kind, date: date,
                           datePrecision: datePrecision, dateUncertain: dateUncertain,
                           sortDate: sortDate, quality: quality,
                           created: created, modified: modified, mtime: mtime,
                           managedTags: managedTags, sourceNoteCount: sourceCount,
                           roundup: sqlite3_column_int(stmt, 13) != 0,
                           sentWith: sentWith,
                           sentWithUncertain: sentWith != nil && sqlite3_column_int(stmt, 15) != 0,
                           displayCalendar: sqlite3_column_text(stmt, 16)
                               .flatMap { DisplayCalendar(rawValue: String(cString: $0)) })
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

    /// One index read: the table and query scope it ran (S-295).
    public struct IndexRead: Hashable, Sendable {
        public enum Table: Hashable, Sendable { case fts, snippets, items, itemDates }
        public let table: Table
        public let key: String

        public init(table: Table, key: String = "") {
            self.table = table
            self.key = key
        }
    }

    /// Runs `body`'s reads and returns, with their result, each read and the SQLite message of one
    /// that failed after the index opened (S-295): a statement that could not be prepared, or a step
    /// that ended in an error rather than at the last row. An expression FTS5 rejects as written is
    /// a genuine zero-hit answer, not a failure.
    public func checkedRead<T: Sendable>(_ body: @Sendable (isolated NotesIndex) -> T)
        -> (value: T, reads: [(read: IndexRead, failure: String?)]) {
        reads = []
        defer { reads = [] }
        let value = body(self)
        return (value, reads)
    }

    private func prepareRead(_ sql: String, _ read: IndexRead) -> OpaquePointer? {
        let stmt = prepare(sql)
        if stmt == nil { reads.append((read, lastMessage)) }
        return stmt
    }

    private func finishRead(_ rc: Int32, _ read: IndexRead) {
        let message = lastMessage
        let rejected = (read.table == .fts || read.table == .snippets)
            && rc == SQLITE_ERROR
            && (message.hasPrefix("fts5: syntax error") || message.hasPrefix("no such column"))
        reads.append((read, rc == SQLITE_DONE || rejected ? nil : message))
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        return sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK ? stmt : nil
    }

    private func organizationMaintenanceCompleted(_ key: String) throws -> Bool {
        guard let stmt = prepare("SELECT 1 FROM organization_maintenance WHERE key = ? LIMIT 1;") else {
            throw IndexError.sql(lastMessage)
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW { return true }
        if rc == SQLITE_DONE { return false }
        throw IndexError.sql(lastMessage)
    }

    private func scalarInt(_ sql: String) throws -> Int {
        guard let stmt = prepare(sql) else { throw IndexError.sql(lastMessage) }
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_ROW else { throw IndexError.sql(lastMessage) }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// Whether the `items` table already has `column` — the additive-migration guard (W7-S4). Uses
    /// `PRAGMA table_info` so a fresh DB (new column baked into `CREATE TABLE`) skips the `ALTER`.
    private func itemsHasColumn(_ column: String) -> Bool {
        columns(of: "items").contains(column)
    }

    /// A table's column names from `PRAGMA table_info` (empty when the table does not exist). Also reads an
    /// FTS5 virtual table's columns.
    private func columns(of table: String) -> Set<String> {
        guard let stmt = prepare("PRAGMA table_info(\(table));") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) { names.insert(String(cString: c)) }
        }
        return names
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text64(stmt, index, value, UInt64(value.utf8.count), TRANSIENT, UInt8(SQLITE_UTF8))
    }

    private var lastMessage: String {
        db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown SQLite error"
    }
}
