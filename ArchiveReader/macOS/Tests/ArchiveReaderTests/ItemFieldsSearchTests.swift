import XCTest
import AppKit
import SQLite3
import ArchiveCore
@testable import ArchiveReader

/// W49.reader-item-fields-search: a corrected item field reaches search and the Item fields column. Scratch folders
/// and a scratch content index only.
@MainActor
final class ItemFieldsSearchTests: XCTestCase {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ItemFieldsSearch-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var database: URL { root.appendingPathComponent("content.sqlite3") }

    private func row(_ path: String, body: String, header: [CheckableField: String] = [:],
                     user: [CheckableField: String] = [:]) -> IndexRow {
        IndexRow(path: path, mtime: 1, name: (path as NSString).lastPathComponent, classification: nil, body: body,
                 pageCount: 2, hasText: true, readable: true, headerFields: header, userFields: user)
    }

    func testCatalogueSearchKeepsDocumentAndByteDistinctPathBoundaries() async throws {
        let index = ContentIndex(url: database)
        try await index.open()
        let path = UTF8Key("/scratch/caf\u{00e9}.pdf")
        let sameSpelling = UTF8Key("/scratch/cafe\u{0301}.pdf")
        let harbor = UUID(), quarry = UUID()
        let firstDigest = Data(repeating: 1, count: 32)
        let secondDigest = Data(repeating: 2, count: 32)
        _ = try await index.syncCatalogue([
            path: [harbor: .init(companionSHA256: firstDigest, fields: "Harbor survey"),
                   quarry: .init(companionSHA256: firstDigest, fields: "Quarry ledger")],
            sameSpelling: [harbor: .init(companionSHA256: secondDigest, fields: "Harbor receipts")]
        ], adopting: [], returningToLegacy: [])

        let harborHits = await index.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertEqual(harborHits, [path: [harbor: firstDigest], sameSpelling: [harbor: secondDigest]])
        let mixed = await index.catalogueHits(ftsExpression: #""Harbor" AND "ledger""#)
        XCTAssertTrue(mixed.isEmpty, "each matching document has to contain both terms")
        let joined = await index.catalogueHits(ftsExpression: #""Harbor" AND "survey""#)
        XCTAssertEqual(joined, [path: [harbor: firstDigest]])

        try await index.deletePaths([path.string])
        let remaining = await index.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertEqual(remaining, [sameSpelling: [harbor: secondDigest]])
        await index.close()
    }

    func testAnAdoptedPairUpdatesFieldSearchWithoutReextractingPDFText() async throws {
        let pdf = root.appendingPathComponent("letter.pdf")
        let companion = root.appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: pdf.lastPathComponent))
        let pdfBytes = Data("Scratch, with injected identity and OCR extraction.".utf8)
        try pdfBytes.write(to: pdf)
        try setTitle("Legacy corrections", pdf.lastPathComponent, in: root)
        let fileID = UUID(), contentID = UUID(), documentID = UUID(), pageID = UUID()
        let reader = try CatalogueReader(grantedRoot: root, rootInstanceID: UUID(), mode: .adopted) { _, _ in
            .init(fileID: fileID, contentRevision: contentID, pageCount: 1)
        }
        let inventory = CatalogueReader.Inventory(relativePDFPaths: [pdf.lastPathComponent], isComplete: true)
        let date = Date(timeIntervalSince1970: 20)
        func writeCompanion(title: String) throws {
            let record = try CatalogueRecord(json: Data("""
                {"schema":1,"fileID":"\(fileID)","contentRevision":"\(contentID)","revision":"\(UUID())","parents":[],
                "pages":[{"id":"\(pageID)","physicalIndex":0,"documentID":"\(documentID)","role":"searchable"}],
                "documents":[{"id":"\(documentID)","ownerFileID":"\(fileID)","fields":{
                "title":{"state":"value","value":"\(title)","fieldRevision":"\(UUID())","origin":"user"}
                }}],"fileFields":{}}
                """.utf8))
            try record.originalJSON.write(to: companion)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: companion.path)
        }
        func adoptedFile() -> ArchiveFile {
            let snapshot = reader.snapshot(inventory)
            return ArchiveFile(url: pdf, name: pdf.lastPathComponent, fileType: "PDF",
                               tags: DocumentTags.parse(raw: [], labelNumber: nil), contentModified: date,
                               isCatalogue: true, catalogueFacts: snapshot.facts(at: pdf.lastPathComponent),
                               catalogueDocuments: [snapshot.facts(at: pdf.lastPathComponent, physicalPageIndex: 0)])
        }

        let counter = ExtractionCounter()
        let driver = ContentIndexer(url: database, extractPDFForTesting: { _ in
            counter.bump()
            return ExtractedContent(fullBody: "Old header and original transcription",
                                    strippedBody: "Original transcription", classification: nil, pageCount: 1,
                                    searchBody: "Original transcription", processingHeader: "Old header")
        })
        driver.startIndexing([file(pdf)])
        try await waitForPasses(driver, 1)
        let legacy = await driver.search("corrections")
        XCTAssertEqual(legacy, [pdf.path])
        let scopedLegacy = await driver.search("corrections", bodyOnly: true)
        XCTAssertTrue(scopedLegacy.isEmpty, "scope switches must exclude stale legacy corrections immediately")

        try writeCompanion(title: "Harbor survey")
        let first = adoptedFile()
        let firstDigest = try XCTUnwrap(first.catalogueFacts?.file.get().revision.companionSHA256)
        driver.startIndexing([first])
        try await waitForPasses(driver, 2)
        let harbor = await driver.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertEqual(harbor, [UTF8Key(pdf.path): [documentID: firstDigest]])
        let legacyGone = await driver.search("corrections")
        XCTAssertTrue(legacyGone.isEmpty)
        let header = await driver.search("header", bodyOnly: true)
        XCTAssertTrue(header.isEmpty)
        let anyText = await driver.search(expression: #""header""#)
        XCTAssertEqual(anyText, [pdf.path], "Any text can still find the processing header")
        let canonicalNotBody = await driver.search("Harbor", bodyOnly: true)
        XCTAssertTrue(canonicalNotBody.isEmpty)

        try writeCompanion(title: "Quarry ledger")
        let revised = adoptedFile()
        let revisedDigest = try XCTUnwrap(revised.catalogueFacts?.file.get().revision.companionSHA256)
        driver.startIndexing([revised])
        try await waitForPasses(driver, 3)
        let quarry = await driver.catalogueHits(ftsExpression: #""Quarry""#)
        XCTAssertEqual(quarry, [UTF8Key(pdf.path): [documentID: revisedDigest]])
        let old = await driver.catalogueHits(ftsExpression: #""Harbor""#)
        XCTAssertTrue(old.isEmpty)
        XCTAssertNotEqual(firstDigest, revisedDigest)
        XCTAssertEqual(counter.count, 1)

        try FileManager.default.removeItem(at: companion)
        driver.startIndexing([adoptedFile()])
        try await waitForPasses(driver, 4)
        let detached = await driver.catalogueHits(ftsExpression: #""Quarry""#)
        XCTAssertTrue(detached.isEmpty, "unavailable facts remove the old canonical search values")
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(try Data(contentsOf: pdf), pdfBytes)
        await driver.closeForTesting()
    }

    func testTheOCRSearchFindsACorrectionAndForgetsItWhenRemoved() async throws {
        let index = ContentIndex(url: database)
        try await index.open()
        try await index.upsertBatch([
            row("/a.pdf", body: "Title: Harbor Reprot\nThe harbour.", header: [.title: "Harbor Reprot"],
                user: [.title: "Harbour Report of 1958"]),
            row("/b.pdf", body: "Nothing here."),
        ])
        let corrected = await index.search("1958")
        XCTAssertEqual(corrected, ["/a.pdf"], "the corrected title is searched with the text")
        let original = await index.search("Reprot")
        XCTAssertEqual(original, ["/a.pdf"], "page 2's own line is still in the text")
        let fields = await index.itemFields(for: ["/a.pdf", "/b.pdf"])
        XCTAssertEqual(fields[UTF8Key("/a.pdf")]?.shown.title, "Harbour Report of 1958")
        XCTAssertEqual(fields[UTF8Key("/a.pdf")]?.header.title, "Harbor Reprot")
        XCTAssertNil(fields[UTF8Key("/b.pdf")], "a file with no item fields has no entry")

        try await index.setUserFields(["/a.pdf": [:], "/b.pdf": [.byline: "Mary Jones"], "/c.pdf": [.title: "X"]])
        let gone = await index.search("1958")
        XCTAssertEqual(gone, [], "a removed correction is no longer found")
        let added = await index.search("Jones")
        XCTAssertEqual(added, ["/b.pdf"], "Add Item Field is found too")
        let stored = await index.storedUserFields()
        XCTAssertEqual(stored, ["/b.pdf": [.byline: "Mary Jones"]], "a path not indexed is not added")
        let after = await index.itemFields(for: ["/a.pdf"])
        XCTAssertEqual(after[UTF8Key("/a.pdf")]?.shown.title, "Harbor Reprot", "page 2's value shows again")
        await index.close()
    }

    func testAnAdvancedSearchOCRTextRuleReachesCorrections() async throws {
        var rule = SearchRule(field: .ocrText)
        rule.op = .allWords
        rule.text = "Harbour"
        XCTAssertEqual(rule.ftsExpression, #"{body fields document_fields} : ("Harbour")"#)
        let index = ContentIndex(url: database)
        try await index.open()
        try await index.upsertBatch([row("/a.pdf", body: "Text.", user: [.title: "Harbour Report"])])
        let hits = await index.search(expression: try XCTUnwrap(rule.ftsExpression))
        XCTAssertEqual(hits, ["/a.pdf"])
        await index.close()
    }

    /// An index written before the item-field columns is dropped and rebuilt by the next pass: it is a cache.
    func testAnOlderIndexIsRebuilt() async throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        for sql in ["CREATE TABLE files(path TEXT PRIMARY KEY, mtime REAL, inode INTEGER, size INTEGER, page_count INTEGER, has_text INTEGER, readable INTEGER);",
                    "CREATE VIRTUAL TABLE fts USING fts5(body, classification, name, path UNINDEXED);",
                    "INSERT INTO files(path, mtime) VALUES('/old.pdf', 1);",
                    "INSERT INTO fts(rowid, body, classification, name, path) VALUES(1, 'old text', '', 'old.pdf', '/old.pdf');"] {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        sqlite3_close(db)
        let index = ContentIndex(url: database)
        try await index.open()
        let indexed = await index.existingFiles()
        XCTAssertTrue(indexed.isEmpty, "the old rows are gone, so every file is extracted again")
        try await index.upsertBatch([row("/a.pdf", body: "Text.", user: [.title: "Harbour"])])
        let hits = await index.search("Harbour")
        XCTAssertEqual(hits, ["/a.pdf"])
        await index.close()
    }

    private func file(_ url: URL, modified: TimeInterval = 20) -> ArchiveFile {
        ArchiveFile(url: url, name: url.lastPathComponent, fileType: "PDF",
                    tags: DocumentTags.parse(raw: ["Unread"], labelNumber: nil),
                    contentModified: Date(timeIntervalSince1970: modified))
    }

    private func waitForPasses(_ driver: ContentIndexer, _ n: Int) async throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, driver.completedPassesForTesting < n { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(driver.completedPassesForTesting, n)
    }

    private func setTitle(_ value: String?, _ name: String, in dir: URL) throws {
        _ = try NavigationModel.editItemFields(at: dir) { f in
            var f = f
            f.set(.title, to: value, for: name)
            return f
        }
    }

    /// A pass reads the corrections beside the files: a new file takes them with its text, and a file whose text is
    /// current takes a later one without being extracted again; `syncUserFields` does the same after an edit.
    func testAPassAndAnEditKeepTheIndexOnTheCorrections() async throws {
        let dir = root.appendingPathComponent("Box 3", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.pdf"), b = dir.appendingPathComponent("b.pdf")
        for u in [a, b] { try Data("scratch fixture".utf8).write(to: u) }
        try setTitle("Harbour Report", "a.pdf", in: dir)
        let files = [file(a), file(b)]
        let probe = ExtractionCounter()
        let driver = ContentIndexer(url: database, extractPDFForTesting: { _ in
            probe.bump()
            return ExtractedContent(fullBody: "plain text", strippedBody: "plain text", classification: nil,
                                    pageCount: 2)
        })
        driver.startIndexing(files)
        try await waitForPasses(driver, 1)
        var hits = await driver.search("Harbour")
        XCTAssertEqual(hits, [a.path], "a new file takes its correction with its text")

        try setTitle("Lighthouse Survey", "b.pdf", in: dir)
        try setTitle(nil, "a.pdf", in: dir)
        driver.startIndexing(files)
        try await waitForPasses(driver, 2)
        XCTAssertEqual(probe.count, 2, "neither file was extracted again")
        hits = await driver.search("Lighthouse")
        XCTAssertEqual(hits, [b.path])
        hits = await driver.search("Harbour")
        XCTAssertEqual(hits, [], "a removed correction is dropped by the next pass")

        try setTitle("Pier Ledger", "a.pdf", in: dir)
        let changed = await driver.syncUserFields(files)
        XCTAssertTrue(changed)
        let again = await driver.syncUserFields(files)
        XCTAssertFalse(again, "nothing changed since")
        hits = await driver.search("Ledger")
        XCTAssertEqual(hits, [a.path])
        let shown = await driver.itemFields(for: [a.path, b.path])
        XCTAssertEqual(shown[UTF8Key(a.path)]?.columnText, "Pier Ledger")
        XCTAssertEqual(shown[UTF8Key(b.path)]?.columnText, "Lighthouse Survey")
        await driver.closeForTesting()
    }

    /// The model end to end: a correction written beside a listed file reaches the Item fields column once the
    /// model asks the index to read the corrections again, as it does after each edit, undo or redo.
    func testACorrectionReachesTheColumnAfterTheEdit() async throws {
        let fileURL = root.appendingPathComponent("fixture.pdf")
        try Data("scratch fixture".utf8).write(to: fileURL)
        try (fileURL as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        let indexer = ContentIndexer(url: database, extractPDFForTesting: { _ in
            ExtractedContent(fullBody: "body", strippedBody: "body", classification: nil, pageCount: 2)
        })
        do {
            let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: root), indexer: indexer)
            let path = try XCTUnwrap(model.library.files.first?.url.path, "precondition: one nav row")
            try await waitForPasses(indexer, 1)
            XCTAssertFalse(model.isColumnAvailable(AppKitTableView.itemFieldsColumnID), "no file has an item field yet")

            try setTitle("Harbour Report", "fixture.pdf", in: fileURL.deletingLastPathComponent().resolvingSymlinksInPath())
            model.syncItemFieldsToIndex()
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, model.itemFields(for: path) == nil { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertEqual(model.itemFields(for: path)?.columnText, "Harbour Report")
            let column = AppKitTableView.itemFieldsColumnID
            XCTAssertTrue(model.isColumnAvailable(column))
            XCTAssertTrue(model.effectiveHiddenColumns.contains(column))
            model.setColumn(column, visible: true)
            XCTAssertFalse(model.effectiveHiddenColumns.contains(column))
            let hits = await indexer.search("Harbour")
            XCTAssertEqual(hits, [path])
        }
        await indexer.closeForTesting()
    }

    func testTheItemFieldsCellRendersToPixels() throws {
        let field = NSTextField(labelWithString: "")
        AppKitTableView.Coordinator.configureItemFieldsTextField(
            field, fields: IndexedItemFields(user: [.title: "Harbour Report", .byline: "Mary Jones"]))
        XCTAssertEqual(field.stringValue, "Harbour Report · Mary Jones")
        let data = try XCTUnwrap(RenderProbe.pngData(fromAppKitView: field, size: CGSize(width: 220, height: 28)))
        writeRenderArtifact(data, named: "w49-item-fields-column.png")
        _ = try XCTUnwrap(assertRendersNonBlank(try XCTUnwrap(RenderProbe.cgImage(fromPNG: data)), "Item fields cell"))
    }

    func testTheColumnShowsWhatTheInspectorShows() throws {
        let header = PDFHeaderParser.parse("Extracted text.\nscan_002.jpg\nAnthropic \u{00B7} Claude \u{00B7} 6 October 2026\n"
            + "Kind: typewritten\nDocument kind: letter\nTitle: Re: the budjet\nRecipient place: Boston, MA\nDear Sir,").header
        let fields = IndexedItemFields(header: IndexedItemFields.header(of: [nil, header]),
                                       user: [.title: "Re: the budget", .recipientPlace: ""])
        XCTAssertEqual(fields.columnText, "Re: the budget · letter", "title first; \"none\" hides page 2's value")
        XCTAssertEqual(fields.columnToolTip, "Title: Re: the budget (your value)\nKind: letter")
        XCTAssertNil(IndexedItemFields(user: [.title: ""]).columnText)
        XCTAssertEqual(IndexedItemFields.decode(IndexedItemFields.encode([.byline: "A; B", .title: ""])),
                       [.byline: "A; B", .title: ""])
        XCTAssertEqual(IndexedItemFields.searchText([.byline: "A; B", .title: ""]), "A; B")
    }

    func testRetiredSidecarNamesAreRemovedFromAWarmSearchIndex() async throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        for sql in [
            "CREATE TABLE files(path TEXT PRIMARY KEY, mtime REAL, inode INTEGER, size INTEGER, page_count INTEGER, has_text INTEGER, readable INTEGER, header_fields TEXT, user_fields TEXT, sidecar_names TEXT, sidecar_stamp TEXT, is_catalogue INTEGER NOT NULL DEFAULT 0);",
            "CREATE VIRTUAL TABLE fts USING fts5(body, classification, name, fields, path UNINDEXED);",
            "INSERT INTO files(path, mtime) VALUES('/old.pdf', 1);",
            "INSERT INTO fts(rowid, body, classification, name, fields, path) VALUES(1, 'old text', '', 'old.pdf', 'Retired Writer', '/old.pdf');"
        ] {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        sqlite3_close(db)

        let index = ContentIndex(url: database)
        try await index.open()
        let indexed = await index.existingFiles()
        let hits = await index.search("Retired")
        XCTAssertTrue(indexed.isEmpty)
        XCTAssertTrue(hits.isEmpty)
        await index.close()
    }

    func testANameCorrectionReachesSearchAndTheColumnWithoutReadingLegacyJSON() async throws {
        let pdf = root.appendingPathComponent("a.pdf")
        let secondPDF = root.appendingPathComponent("b.pdf")
        let output = root.appendingPathComponent("JSON Output", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        for url in [pdf, secondPDF] { try Data("scratch fixture".utf8).write(to: url) }
        try Data(#"{"recipient_name":"Stale Recipient"}"#.utf8).write(to: root.appendingPathComponent("a.json"))
        try Data(#"{"author_name":"Other Writer"}"#.utf8).write(to: output.appendingPathComponent("b.json"))
        try setTitle("The Catalogue", "a.pdf", in: root)
        _ = try NavigationModel.editItemFields(at: root) { fields in
            var changed = fields
            changed.set(.sender, to: "Corrected Writer", for: "a.pdf")
            return changed
        }
        let driver = ContentIndexer(url: database, extractPDFForTesting: { _ in
            ExtractedContent(fullBody: "plain text", strippedBody: "plain text", classification: nil, pageCount: 2)
        })
        driver.startIndexing([file(pdf), file(secondPDF)])
        try await waitForPasses(driver, 1)
        let stale = await driver.search("Stale")
        let other = await driver.search("Other")
        let corrected = await driver.search("Corrected")
        let shown = await driver.itemFields(for: [pdf.path])
        XCTAssertTrue(stale.isEmpty)
        XCTAssertTrue(other.isEmpty)
        XCTAssertEqual(corrected, [pdf.path])
        XCTAssertEqual(shown[UTF8Key(pdf.path)]?.columnText, "The Catalogue · Corrected Writer")
        await driver.closeForTesting()
    }

}

private final class ExtractionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}
