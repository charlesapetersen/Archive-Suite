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
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ByteDistinctSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let composed = "Caf\u{E9}.pdf", decomposed = "Cafe\u{301}.pdf"
        XCTAssertEqual(composed, decomposed, "precondition: Swift treats the two spellings as one string")
        XCTAssertNotEqual(Array(composed.utf8), Array(decomposed.utf8), "precondition: their bytes differ")
        for name in [composed, "Other.pdf", "Miss.pdf"] {
            let url = scratch.appendingPathComponent(name)
            try Data("scratch fixture".utf8).write(to: url)
            try (url as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        }
        let database = scratch.appendingPathComponent("content.sqlite3")
        let indexer = ContentIndexer(url: database, extractPDFForTesting: { url in
            let body = url.lastPathComponent.hasPrefix("Miss") ? "nothing relevant here"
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
        model.library.replaceFilesForTesting(model.library.files + [twin])
        try insertIndexRow(database: database, copying: real.path, twinName: twin.name,
                           body: "a single sharedterm here, and a twinonlyword, in the other spelling")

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

    /// `string` with its composed characters decomposed, or, if it has none, its decomposed ones composed:
    /// the same Swift `String`, different bytes.
    static func otherSpelling(_ string: String) -> String {
        let decomposed = string.decomposedStringWithCanonicalMapping
        return Array(decomposed.utf8) != Array(string.utf8) ? decomposed : string.precomposedStringWithCanonicalMapping
    }

    /// Adds an index row in the other spelling beside the row for `path`, through a second connection (WAL).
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
        var insert: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, """
            INSERT INTO fts(rowid, body, classification, name, fields, processing_header, document_fields, path)
                VALUES((SELECT max(rowid) + 1 FROM fts), ?, NULL, ?, '', '', '', ?);
            """, -1, &insert, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        defer { sqlite3_finalize(insert) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(insert, 1, body, -1, transient)
        sqlite3_bind_text(insert, 2, twinName, -1, transient)
        sqlite3_bind_text(insert, 3, storedTwin, -1, transient)
        XCTAssertEqual(sqlite3_step(insert), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
    }
}
