import XCTest
import SQLite3
import ArchiveCore
@testable import ArchiveReader

/// S-152 (W50.rc2-reader-s152-verify): two byte-distinct paths whose Unicode spellings are canonically
/// equivalent (`Café` as NFC and as NFD) are two rows to the library, which keys paths by their bytes.
/// Swift `String` compares them as equal, so the ranked OCR search must not key its hits by `String`.
/// APFS will not hold both spellings in one folder (a network share or another file system can), so the
/// second spelling's library row and index row are added beside the real file's.
@MainActor
final class ByteDistinctSearchPathTests: XCTestCase {
    func testCanonicallyEquivalentPathsKeepSeparateHitsAndRanks() async throws {
        let (scratch, _, indexer, model, real, twinPath) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: scratch) }

        model.fullTextQuery = "sharedterm"
        model.runFullTextSearch()
        let searchDeadline = Date().addingTimeInterval(10)
        while Date() < searchDeadline, model.ftsRank == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)   // let the recompute publish

        let listed = model.displayed.map { Array($0.path.utf8) }
        XCTAssertEqual(listed.count, 3, "both spellings and the control are listed, the miss is not")
        XCTAssertEqual(Set(listed), Set([real.path, twinPath,
                                         scratch.appendingPathComponent("Other.pdf").path].map { Array($0.utf8) }))
        XCTAssertEqual(listed.first, Array(real.path.utf8), "the three-mention file ranks first")
        XCTAssertEqual(model.ftsRank?.count, 3, "one rank per byte-distinct hit")
        XCTAssertEqual(model.ftsPaths?.count, 3, "one member per byte-distinct hit")
        XCTAssertNotEqual(model.ftsRank?[UTF8Key(real.path)], model.ftsRank?[UTF8Key(twinPath)],
                          "the two spellings rank separately")

        // S-237 (W50.rc2-reader-s237-verify): each spelling's preview line comes from its own body.
        let realPreview = model.searchSnippet(for: real.path).map(Self.text)
        let twinPreview = model.searchSnippet(for: twinPath).map(Self.text)
        XCTAssertTrue(realPreview?.contains("in the cafe file") == true,
                      "the real file shows its own preview: \(realPreview ?? "none")")
        XCTAssertTrue(twinPreview?.contains("in the other spelling") == true,
                      "the twin shows its own preview: \(twinPreview ?? "none")")

        // The same when the search leaves the previews out and the rows fill them in: each spelling is
        // queued and filled on its own.
        model.ftsSnippetLimit = 0
        model.runFullTextSearch()
        let unfilledDeadline = Date().addingTimeInterval(10)
        while Date() < unfilledDeadline, !model.ftsSnippets.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(model.searchSnippet(for: real.path), "precondition: the search gave no previews")
        XCTAssertNil(model.searchSnippet(for: twinPath))
        let fillDeadline = Date().addingTimeInterval(10)
        while Date() < fillDeadline, model.searchSnippet(for: real.path) == nil || model.searchSnippet(for: twinPath) == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(model.searchSnippet(for: real.path).map(Self.text)?.contains("in the cafe file") == true)
        XCTAssertTrue(model.searchSnippet(for: twinPath).map(Self.text)?.contains("in the other spelling") == true)
        XCTAssertEqual(model.takeFilledSnippetPaths(), [UTF8Key(real.path), UTF8Key(twinPath)],
                       "the table reloads both spellings' rows")

        // Membership is per spelling too: a word only the twin holds lists the twin alone.
        model.fullTextQuery = "twinonlyword"
        model.runFullTextSearch()
        let twinDeadline = Date().addingTimeInterval(10)
        while Date() < twinDeadline, model.ftsPaths?.count != 1 { try await Task.sleep(nanoseconds: 10_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(model.displayed.map { Array($0.path.utf8) }, [Array(twinPath.utf8)],
                       "the real file does not hold the word, so it is not listed")
        await indexer.closeForTesting()
    }

    /// S-242 (W50.rc2-reader-s242-verify): each spelling's classification, PDF format status and item fields
    /// come from its own index row, in the columns, the Inspector and the needs-attention filter and sort.
    func testCanonicallyEquivalentPathsKeepSeparateClassificationFormatAndItemFields() async throws {
        let (scratch, database, indexer, model, real, twinPath) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let twinName = (twinPath as NSString).lastPathComponent
        // The twin's library row starts another pass (it reads the twin's row back): let it finish first.
        let passes = indexer.completedPassesForTesting
        let settle = Date().addingTimeInterval(10)
        while Date() < settle, indexer.completedPassesForTesting == passes || !indexer.isIdleForTesting {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try setIndexValues(database: database, fileName: real.name, classification: "Document Start",
                           title: "Real Title", readable: true)
        try setIndexValues(database: database, fileName: twinName, classification: "Continuation",
                           title: "Twin Title", readable: false)

        model.refreshFormatStatuses()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, model.itemFields(for: real.path) == nil || model.itemFields(for: twinPath) == nil
                || model.classification(for: real.path) == nil || model.classification(for: twinPath) == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(model.classification(for: real.path), "Document Start", "the real file's own classification")
        XCTAssertEqual(model.classification(for: twinPath), "Continuation", "the twin's own classification")
        XCTAssertEqual(model.formatStatus(for: real.path)?.needsAttention, false, "the real file reads")
        XCTAssertEqual(model.formatStatus(for: twinPath)?.needsAttention, true, "the twin does not")
        XCTAssertEqual(model.itemFields(for: real.path)?.columnText, "Real Title", "the real file's own item fields")
        XCTAssertEqual(model.itemFields(for: twinPath)?.columnText, "Twin Title", "the twin's own item fields")

        // The needs-attention set the filter and the ⚠︎ sort read holds the twin alone.
        let twin = try XCTUnwrap(model.library.files.first { $0.path.utf8.elementsEqual(twinPath.utf8) })
        model.sort = [ARSortDescriptor(field: .attention), ARSortDescriptor(field: .itemFields)]
        let marks = model.sortMarks()
        XCTAssertEqual(marks.needsAttention, [UTF8Key(twinPath)], "only the twin needs attention")
        XCTAssertEqual(marks.itemFields, [UTF8Key(real.path): "Real Title", UTF8Key(twinPath): "Twin Title"],
                       "each spelling sorts by its own item fields")
        var attention = LibraryFilter()
        attention.needsAttentionOnly = true
        let predicate = model.rowPredicate(scope: nil, filter: attention, ftsPaths: nil)
        XCTAssertFalse(predicate(real), "the real file is not listed by needs attention")
        XCTAssertTrue(predicate(twin), "the twin is")
        var rule = AdvancedSearch()
        rule.rules = [SearchRule(field: .needsAttention)]
        XCTAssertEqual(model.ruleContext(for: rule).needsAttention, [UTF8Key(twinPath)],
                       "a smart folder's needs-attention rule matches the twin alone")
        await indexer.closeForTesting()
    }

    /// S-243 (W50.rc2-reader-s243-verify): flagging one spelling flags that row alone, in the ⚑ cell, the flag
    /// sort, a Flagged rule and the saved set.
    func testCanonicallyEquivalentPathsKeepSeparateFlags() async throws {
        let (scratch, _, indexer, model, real, twinPath) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let twin = try XCTUnwrap(model.library.files.first { $0.path.utf8.elementsEqual(twinPath.utf8) })

        model.flags.setFlag(true, for: real.path)
        XCTAssertTrue(model.flags.isFlagged(real.path), "the real file is flagged")
        XCTAssertFalse(model.flags.isFlagged(twinPath), "the twin is not")
        model.sort = [ARSortDescriptor(field: .flag)]
        XCTAssertEqual(model.sortMarks().flagged, [UTF8Key(real.path)], "the flag sort puts the real file alone first")
        var rule = AdvancedSearch()
        rule.rules = [SearchRule(field: .flagged)]
        let context = model.ruleContext(for: rule)
        XCTAssertTrue(rule.matches(real, context), "a Flagged rule matches the real file")
        XCTAssertFalse(rule.matches(twin, context), "and not the twin")

        // Flagging the twin as well, then unflagging the real file, leaves the twin alone flagged.
        model.flags.toggleFlag([twinPath])
        XCTAssertTrue(model.flags.isFlagged(twinPath))
        model.flags.setFlag(false, for: real.path)
        XCTAssertFalse(model.flags.isFlagged(real.path), "the real file's flag is off")
        XCTAssertTrue(model.flags.isFlagged(twinPath), "the twin keeps its own")
        await indexer.closeForTesting()
    }

    /// S-243: the saved flags keep each spelling's bytes.
    func testSavedFlagsKeepEachSpelling() throws {
        let suite = ThrowawayDefaults.name("ByteDistinctFlags-\(UUID().uuidString)")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { ThrowawayDefaults.discard(suite) }
        let composed = "/scratch/Caf\u{E9}.pdf", decomposed = "/scratch/Cafe\u{301}.pdf"
        let store = FlagStore(defaults: defaults)
        store.toggleFlag([composed, decomposed])
        XCTAssertEqual(store.flagged.count, 2, "both spellings are flagged")
        store.setFlag(false, for: composed)
        let reloaded = FlagStore(defaults: defaults)
        XCTAssertFalse(reloaded.isFlagged(composed), "the composed spelling stays unflagged after a relaunch")
        XCTAssertTrue(reloaded.isFlagged(decomposed), "the decomposed one stays flagged")
    }

    /// S-243: two spellings in one folder resolve to the same Container cell (every input to it compares the
    /// names as Swift strings), but each is its own row in the facet counts.
    func testCanonicallyEquivalentPathsEachCountInTheContainerFacets() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ByteDistinctContainers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let composed = root.path + "/Fromm, Box 2, Folder 4 - Caf\u{E9}.pdf"
        let decomposed = root.path + "/Fromm, Box 2, Folder 4 - Cafe\u{301}.pdf"
        let catalog = ContainerCatalog.build(treeRoot: root, rootPath: root.path,
                                             filePaths: [composed, decomposed, root.path + "/Fromm, Box 2, Folder 5 - other.pdf"])
        XCTAssertEqual(catalog.facetValues(.container).map(\.count), [3], "each spelling counts in Box 2")
        XCTAssertEqual(catalog.rows.count, 3, "one row per byte-distinct path")
    }

    /// S-244: two spellings of one folder name, each with its own container file, are two folders: each file shows
    /// its own folder's values, and each folder keeps its own editor state and warnings. APFS cannot hold both
    /// spellings, so the lookup reads the second from a stand-in folder.
    func testCanonicallyEquivalentFoldersKeepTheirOwnContainerValues() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ByteDistinctFolders-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
        XCTAssertEqual(composed, decomposed, "precondition: Swift treats the two spellings as one string")
        let real = root.appendingPathComponent(composed, isDirectory: true)
        let standIn = root.appendingPathComponent("stand-in", isDirectory: true)
        for (dir, box) in [(real, "Box 51"), (standIn, "Box 52")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try ContainerFileStore.write(ContainerFile(directory: ContainerFieldSet([
                .container: ContainerValue(box, source: .user)])), directory: dir, expecting: nil)
        }
        let lookup = ContainerLookup(treeRoot: root) { components in
            let mapped = components.first.map { Array($0.utf8) == Array(decomposed.utf8) } == true
                ? ["stand-in"] + components.dropFirst() : components
            return mapped.reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
        }
        // The decomposed folder sorts first, as a network share may list it: its context must not serve the other.
        let paths = [root.path + "/" + decomposed + "/a.pdf", root.path + "/" + composed + "/a.pdf"]
        XCTAssertNotEqual(Array(paths[0].utf8), Array(paths[1].utf8), "precondition: their bytes differ")
        let catalog = ContainerCatalog.build(treeRoot: root, rootPath: root.path, filePaths: paths, lookup: lookup)
        XCTAssertEqual(catalog.rows[UTF8Key(paths[0])]?.cell, "Box 52", "the decomposed folder's file shows its own box")
        XCTAssertEqual(catalog.rows[UTF8Key(paths[1])]?.cell, "Box 51", "the composed folder's file shows its own box")
        XCTAssertEqual(catalog.detail(forPath: paths[0])?.rows.first { $0.field == .container }?.text, "Box 52")
        XCTAssertEqual(catalog.detail(forPath: paths[1])?.rows.first { $0.field == .container }?.text, "Box 51")
        XCTAssertEqual(catalog.editor(forPath: paths[0])?.written[.container], "Box 52")
        XCTAssertEqual(catalog.editor(forPath: paths[1])?.written[.container], "Box 51")
        XCTAssertEqual(catalog.facetValues(.container).map(\.value).sorted(), ["Box 51", "Box 52"])
    }

    /// The S-152 fixture: the real `Café.pdf` (as the file system stores it), `Other.pdf` and `Miss.pdf`,
    /// indexed, plus the other spelling's library row and index row (`twinBody`).
    private func makeFixture() async throws
        -> (URL, URL, ContentIndexer, NavigationModel, ArchiveFile, String) {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ByteDistinctSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let composed = "Caf\u{E9}.pdf", decomposed = "Cafe\u{301}.pdf"
        XCTAssertEqual(composed, decomposed, "precondition: Swift treats the two spellings as one string")
        XCTAssertNotEqual(Array(composed.utf8), Array(decomposed.utf8), "precondition: their bytes differ")
        for name in [composed, "Other.pdf", "Miss.pdf"] {
            let url = scratch.appendingPathComponent(name)
            try Data("scratch fixture".utf8).write(to: url)
            try (url as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        }
        let database = scratch.appendingPathComponent("content.sqlite3")
        let twinBody = "a single sharedterm here, and a twinonlyword, in the other spelling"
        let twinName = TwinName()   // set once the twin's spelling is known
        let indexer = ContentIndexer(url: database, extractPDFForTesting: { url in
            // An index pass may read the twin too (the file system opens it as the real file): by its own bytes.
            let body = twinName.matches(url.lastPathComponent) ? twinBody
                : url.lastPathComponent.hasPrefix("Miss") ? "nothing relevant here"
                : url.lastPathComponent.hasPrefix("Other") ? "one sharedterm mention"
                : "sharedterm sharedterm sharedterm in the cafe file"
            return ExtractedContent(fullBody: body, strippedBody: body, classification: nil, pageCount: 2)
        })
        let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: scratch), indexer: indexer)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, indexer.completedPassesForTesting == 0 || !indexer.isIdleForTesting {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let real = try XCTUnwrap(model.library.files.first { $0.name == composed }, "the NFC file is listed")

        // The other spelling (the file system stores the name decomposed, so the twin is usually the
        // composed one): its own library row and its own index row, ranked below the real one (one
        // mention, like Other.pdf).
        let twinPath = Self.otherSpelling(real.path)
        XCTAssertEqual(twinPath, real.path, "precondition: Swift treats the two paths as one string")
        XCTAssertNotEqual(Array(twinPath.utf8), Array(real.path.utf8), "precondition: their bytes differ")
        let twinURL = twinPath.withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: false,
                                                                    relativeTo: nil) }
        let twin = ArchiveFile(url: twinURL, name: Self.otherSpelling(real.name), fileType: real.fileType,
                               tags: real.tags, contentModified: real.contentModified)
        XCTAssertEqual(Array(twin.path.utf8), Array(twinPath.utf8), "precondition: the row keeps its own bytes")
        twinName.set(twin.name)
        model.library.replaceFilesForTesting(model.library.files + [twin])
        try insertIndexRow(database: database, copying: real.path, twinName: twin.name,
                           body: twinBody)
        return (scratch, database, indexer, model, real, twinPath)
    }

    /// The twin's file name, compared by its bytes, for the extractor (which runs off the main actor).
    final class TwinName: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes: [UInt8]?
        func set(_ name: String) { lock.withLock { bytes = Array(name.utf8) } }
        func matches(_ name: String) -> Bool { lock.withLock { bytes == Array(name.utf8) } }
    }

    /// A preview line's plain text.
    static func text(_ segments: [SearchSnippet.Segment]) -> String { segments.map(\.text).joined() }

    /// `string` with its composed characters decomposed, or, if it has none, its decomposed ones composed:
    /// the same Swift `String`, different bytes.
    static func otherSpelling(_ string: String) -> String {
        let decomposed = string.decomposedStringWithCanonicalMapping
        return Array(decomposed.utf8) != Array(string.utf8) ? decomposed : string.precomposedStringWithCanonicalMapping
    }

    /// Adds an index row in the other spelling beside the row for `path`, through a second connection (WAL):
    /// a `files` row (what the preview fill looks paths up by) and an `fts` row with the same rowid.
    private func insertIndexRow(database: URL, copying path: String, twinName: String, body: String) throws {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        let db = try XCTUnwrap(connection)
        defer { sqlite3_close(db) }
        let tokenizer = ArchiveSearchTokenizer()
        XCTAssertEqual(tokenizer.register(on: db), SQLITE_OK)
        var read: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT path FROM fts;", -1, &read, nil), SQLITE_OK,
                       String(cString: sqlite3_errmsg(db)))
        var stored: [String] = []
        while sqlite3_step(read) == SQLITE_ROW { stored.append(String(cString: sqlite3_column_text(read, 0))) }
        sqlite3_finalize(read)
        // The index may store root-relative paths: find the real file's row and write its other spelling.
        let fileName = (path as NSString).lastPathComponent
        let original = try XCTUnwrap(stored.first { Array($0.utf8).suffix(fileName.utf8.count)
                                         .elementsEqual(fileName.utf8) }, "the real file is indexed: \(stored)")
        let storedTwin = Self.otherSpelling(original)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var file: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, """
            INSERT INTO files(rowid, path, mtime, inode, size, page_count, has_text, readable, header_fields,
                              user_fields, is_catalogue)
                SELECT (SELECT max(m) + 1 FROM (SELECT max(rowid) AS m FROM fts UNION ALL SELECT max(rowid) FROM files)),
                       ?, mtime, inode, size, page_count, has_text, readable, header_fields, user_fields, is_catalogue
                FROM files WHERE path = ?;
            """, -1, &file, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_bind_text(file, 1, storedTwin, -1, transient)
        sqlite3_bind_text(file, 2, original, -1, transient)
        XCTAssertEqual(sqlite3_step(file), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
        sqlite3_finalize(file)
        XCTAssertEqual(sqlite3_changes(db), 1, "the twin has its own files row")
        var insert: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, """
            INSERT INTO fts(rowid, body, classification, name, fields, processing_header, document_fields, path)
                VALUES((SELECT rowid FROM files WHERE path = ?3), ?1, NULL, ?2, '', '', '', ?3);
            """, -1, &insert, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        defer { sqlite3_finalize(insert) }
        sqlite3_bind_text(insert, 1, body, -1, transient)
        sqlite3_bind_text(insert, 2, twinName, -1, transient)
        sqlite3_bind_text(insert, 3, storedTwin, -1, transient)
        XCTAssertEqual(sqlite3_step(insert), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
    }

    /// Sets the classification, a corrected title and the readable flag of the index row whose path ends in
    /// `fileName`'s bytes, through a second connection (WAL).
    private func setIndexValues(database: URL, fileName: String, classification: String, title: String,
                                readable: Bool) throws {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        let db = try XCTUnwrap(connection)
        defer { sqlite3_close(db) }
        let tokenizer = ArchiveSearchTokenizer()
        XCTAssertEqual(tokenizer.register(on: db), SQLITE_OK)
        var read: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT rowid, path FROM files;", -1, &read, nil), SQLITE_OK)
        var rowid: Int64?
        while sqlite3_step(read) == SQLITE_ROW {
            let bytes = UnsafeBufferPointer(start: sqlite3_column_text(read, 1), count: Int(sqlite3_column_bytes(read, 1)))
            if Array(bytes).suffix(fileName.utf8.count).elementsEqual(fileName.utf8) { rowid = sqlite3_column_int64(read, 0) }
        }
        sqlite3_finalize(read)
        let row = try XCTUnwrap(rowid, "\(fileName) is indexed")
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for sql in ["UPDATE files SET user_fields = ?1, readable = ?2, has_text = 1 WHERE rowid = ?3;",
                    "UPDATE fts SET classification = ?4 WHERE rowid = ?3;"] {
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
            if sql.contains("?1") {
                sqlite3_bind_text(stmt, 1, IndexedItemFields.encode([.title: title]), -1, transient)
                sqlite3_bind_int(stmt, 2, readable ? 1 : 0)
            }
            sqlite3_bind_int64(stmt, 3, row)
            if sql.contains("?4") { sqlite3_bind_text(stmt, 4, classification, -1, transient) }
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
            XCTAssertEqual(sqlite3_changes(db), 1)
            sqlite3_finalize(stmt)
        }
    }
}
