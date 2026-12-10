import XCTest
import SQLite3
import ArchiveCore
@testable import ArchiveReader

/// W44.reocr-reader-freshness: the content index's freshness key is the date, inode and size, so a
/// replacement that keeps the date is extracted again and a tag edit is not. Scratch files only.
@MainActor
final class ContentIndexFreshnessTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ContentIndexFreshnessTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    func testSameDateReplacementIsExtractedAgain() async throws {
        let file = scratch.appendingPathComponent("letter.pdf")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try write("old words", to: file, date: date)
        let (driver, index, probe) = makeDriver()

        driver.startIndexing([try discover(file)])
        try await waitForPasses(driver, 1)
        XCTAssertEqual(probe.count, 1)

        // Replace the file as a publication does: a new file renamed over it, the date put back,
        // the size unchanged, so only the inode tells the two apart.
        let staged = scratch.appendingPathComponent("staged.tmp")
        try write("new words", to: staged, date: date)
        XCTAssertEqual(rename(staged.path, file.path), 0)
        let replaced = try discover(file)
        XCTAssertEqual(replaced.contentModified, date, "the replacement kept the date")

        driver.startIndexing([replaced])
        try await waitForPasses(driver, 2)
        XCTAssertEqual(probe.count, 2, "a same-date replacement is extracted again")
        try await index.open()
        let oldHits = await index.search("old")
        let newHits = await index.search("new")
        XCTAssertEqual(oldHits, [])
        XCTAssertEqual(newHits, [file.path])
        await index.close()
        await driver.closeForTesting()
    }

    func testSameDateSameInodeRewriteOfAnotherSizeIsExtractedAgain() async throws {
        let file = scratch.appendingPathComponent("letter.pdf")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try write("old words", to: file, date: date)
        let (driver, _, probe) = makeDriver()
        driver.startIndexing([try discover(file)])
        try await waitForPasses(driver, 1)

        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("longer new words".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)

        driver.startIndexing([try discover(file)])
        try await waitForPasses(driver, 2)
        XCTAssertEqual(probe.count, 2, "a rewrite in place that changed the size is extracted again")
        await driver.closeForTesting()
    }

    func testTagEditIsNotExtractedAgain() async throws {
        let file = scratch.appendingPathComponent("letter.pdf")
        try write("some words", to: file, date: Date(timeIntervalSince1970: 1_700_000_000))
        let (driver, _, probe) = makeDriver()
        let before = try discover(file)
        driver.startIndexing([before])
        try await waitForPasses(driver, 1)

        try (URL(fileURLWithPath: file.path) as NSURL).setResourceValue(["Read", "1957"], forKey: .tagNamesKey)
        let after = try discover(file)
        XCTAssertNotEqual(after.tags, before.tags, "the tag write landed")
        XCTAssertEqual(after.contentModified, before.contentModified)
        XCTAssertEqual(after.contentIdentity, before.contentIdentity)

        driver.startIndexing([after])
        try await waitForPasses(driver, 2)
        XCTAssertEqual(probe.count, 1, "a tag edit does not re-extract the text")
        await driver.closeForTesting()
    }

    func testTemporaryPDFOpenFailureRetriesOnLaterPass() async throws {
        try await assertTemporaryPDFOpenFailureRetries(reopen: false)
    }

    func testTemporaryPDFOpenFailureRetriesAfterWarmReopen() async throws {
        try await assertTemporaryPDFOpenFailureRetries(reopen: true)
    }

    private func assertTemporaryPDFOpenFailureRetries(reopen: Bool) async throws {
        let pdf = scratch.appendingPathComponent("letter.pdf")
        let textless = scratch.appendingPathComponent("scan.pdf")
        let unreadable = scratch.appendingPathComponent("damaged.pdf")
        try TestPDFBuilder.textPDFData(pages: ["larkspur"], pairs: false).write(to: pdf)
        try TestPDFBuilder.textPDFData(pages: [""], pairs: false).write(to: textless)
        try Data("damaged PDF".utf8).write(to: unreadable)
        let urls = [pdf, textless, unreadable]
        let initialRows = try urls.map(discover)
        XCTAssertNotNil(initialRows[0].contentModified)
        XCTAssertNotNil(initialRows[0].contentIdentity)

        let attempts = ExtractionCounter()
        let textlessAttempts = ExtractionCounter()
        let indexURL = scratch.appendingPathComponent("content.sqlite3")
        let extract: @Sendable (URL) -> ExtractedContent? = { url in
            if url.path == pdf.path {
                attempts.increment()
                if attempts.count == 1 { return nil }
            }
            if url.path == textless.path { textlessAttempts.increment() }
            return PDFTextExtractor.extract(url)
        }
        let driver = ContentIndexer(url: indexURL, extractPDFForTesting: extract)
        driver.startIndexing(initialRows)
        try await waitForPasses(driver, 1)
        XCTAssertEqual(attempts.count, 1)
        let paths = urls.map(\.path)
        let failedHits = await driver.search("larkspur", bodyOnly: true)
        let failedStatuses = await driver.formatStatuses(for: paths)
        XCTAssertEqual(failedHits, [])
        XCTAssertEqual(failedStatuses, [UTF8Key(pdf.path): .unreadable, UTF8Key(textless.path): .noTextLayer,
                                        UTF8Key(unreadable.path): .unreadable])

        // The injected failure affects only the first open. Discovery sees the same file stamp.
        let restoredRows = try urls.map(discover)
        XCTAssertEqual(restoredRows[0].contentModified, initialRows[0].contentModified)
        XCTAssertEqual(restoredRows[0].contentIdentity, initialRows[0].contentIdentity)
        let retryDriver: ContentIndexer
        if reopen {
            await driver.closeForTesting()
            retryDriver = ContentIndexer(url: indexURL, extractPDFForTesting: extract)
            let warmStatuses = await retryDriver.formatStatuses(for: paths)
            XCTAssertEqual(warmStatuses, failedStatuses, "the warm index contains the failed extraction")
        } else {
            retryDriver = driver
        }
        retryDriver.startIndexing(restoredRows)
        try await waitForPasses(retryDriver, reopen ? 1 : 2)
        let recoveredHits = await retryDriver.search("larkspur", bodyOnly: true)
        let recoveredStatuses = await retryDriver.formatStatuses(for: paths)
        XCTAssertEqual(recoveredHits, [pdf.path])
        XCTAssertEqual(recoveredStatuses, [UTF8Key(pdf.path): .standard, UTF8Key(textless.path): .noTextLayer,
                                           UTF8Key(unreadable.path): .unreadable])
        XCTAssertEqual(attempts.count, 2)
        XCTAssertEqual(textlessAttempts.count, 1, "a readable PDF with no text has a current stamp")
        await retryDriver.closeForTesting()
    }

    /// The warm-start cache row and the disk row of one unchanged file carry the same stamp, so a
    /// launch from the cache followed by the walk's refresh extracts nothing twice.
    func testCacheAndDiskRowsOfOneFileCarryTheSameIdentity() throws {
        let file = scratch.appendingPathComponent("letter.pdf")
        try write("words", to: file, date: Date(timeIntervalSince1970: 1_700_000_000))
        guard case let .tracked(entry) = CorpusWalker.inspect(file, predicate: { _ in true }),
              let fingerprint = entry.fingerprint else { return XCTFail("not tracked") }
        let row = ArchiveLibrary.row(entry, tagNames: entry.tagNames, labelNumber: entry.labelNumber)
        XCTAssertEqual(row.contentIdentity, ContentIdentity(fingerprint))
        XCTAssertEqual(row.contentIdentity?.size, 5)
    }

    /// An index written before the key gained inode and size is dropped and rebuilt, not read with
    /// its old rows taken as current.
    func testOldSchemaIsDroppedAndRebuilt() async throws {
        let url = scratch.appendingPathComponent("content.sqlite3")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        for sql in ["CREATE TABLE files(path TEXT PRIMARY KEY, mtime REAL, page_count INTEGER, has_text INTEGER, readable INTEGER);",
                    "CREATE VIRTUAL TABLE fts USING fts5(body, classification, name, path UNINDEXED);",
                    "INSERT INTO files(path, mtime, page_count, has_text, readable) VALUES('/a.pdf', 1, 1, 1, 1);",
                    "INSERT INTO fts(rowid, body, classification, name, path) VALUES(1, 'stale', NULL, 'a', '/a.pdf');"] {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        sqlite3_close(db)

        let index = ContentIndex(url: url)
        try await index.open()
        let storedFiles = await index.existingFiles()
        let hits = await index.search("stale")
        XCTAssertTrue(storedFiles.isEmpty)
        XCTAssertEqual(hits, [])
        let identity = ContentIdentity(inode: 42, size: 7)
        try await index.upsert(path: "/a.pdf", mtime: 1, identity: identity, name: "a",
                               classification: nil, body: "fresh")
        let stored = await index.existingFiles()
        XCTAssertEqual(stored["/a.pdf"]?.stamp, ContentStamp(mtime: 1, identity: identity))
        let sameStamp = await index.needsIndex(path: "/a.pdf", mtime: 1, identity: identity)
        let otherInode = await index.needsIndex(path: "/a.pdf", mtime: 1,
                                                identity: ContentIdentity(inode: 43, size: 7))
        let noIdentity = await index.needsIndex(path: "/a.pdf", mtime: 1)
        XCTAssertFalse(sameStamp)
        XCTAssertTrue(otherInode)
        XCTAssertTrue(noIdentity)
        await index.close()
    }

    func testWholeRootMoveReusesTextAndCopyWithSameMarkerStartsCold() async throws {
        let parent = scratch.resolvingSymlinksInPath()
        let original = parent.appendingPathComponent("Original", isDirectory: true)
        let moved = parent.appendingPathComponent("Moved", isDirectory: true)
        let copy = parent.appendingPathComponent("Copy", isDirectory: true)
        let name = "letter.pdf"
        let file = original.appendingPathComponent(name)
        let marker = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        try write("unique archival words", to: file, date: date)
        let (driver, _, probe) = makeDriver()
        func scope(_ root: URL) throws -> ReaderRootCacheScope {
            ReaderRootCacheScope(markerGUID: marker, identity: try XCTUnwrap(ReaderRootIdentity.capture(root)),
                                 rootPath: root.path)
        }
        let originalScope = try scope(original)
        driver.setRootCache(originalScope)
        driver.startIndexing([try discover(file)])
        try await waitForPasses(driver, 1)
        XCTAssertEqual(probe.count, 1)

        try FileManager.default.copyItem(at: original, to: copy)
        try FileManager.default.moveItem(at: original, to: moved)
        let movedFile = moved.appendingPathComponent(name)
        let movedScope = try scope(moved)
        XCTAssertEqual(movedScope.key, originalScope.key)
        driver.setRootCache(movedScope)
        driver.startIndexing([try discover(movedFile)])
        try await waitForPasses(driver, 2)
        XCTAssertEqual(probe.count, 1, "An unchanged file needs no extraction after the whole root moves.")
        let ranked = await driver.searchRanked("archival")
        XCTAssertEqual(ranked.paths, [movedFile.path])
        XCTAssertNotNil(ranked.snippets[UTF8Key(movedFile.path)])
        let oldStatus = await driver.formatStatuses(for: [file.path])
        XCTAssertTrue(oldStatus.isEmpty)

        let renamed = moved.appendingPathComponent("renamed.pdf")
        try FileManager.default.moveItem(at: movedFile, to: renamed)
        driver.startIndexing([try discover(renamed)])
        try await waitForPasses(driver, 3)
        XCTAssertEqual(probe.count, 2, "A leaf rename is a different relative occurrence.")
        let renamedHits = await driver.search("archival")
        XCTAssertTrue(renamedHits.contains(renamed.path))

        try FileManager.default.moveItem(at: copy, to: original)
        let copyScope = try scope(original)
        XCTAssertNotEqual(copyScope.key, movedScope.key)
        driver.setRootCache(copyScope)
        let copyWarmHits = await driver.search("archival")
        XCTAssertTrue(copyWarmHits.isEmpty, "A copy with the same marker cannot read the original cache.")
        driver.startIndexing([try discover(original.appendingPathComponent(name))])
        try await waitForPasses(driver, 4)
        XCTAssertEqual(probe.count, 3)
        await driver.closeForTesting()
    }

    func testScopedCatalogueHitsAndDeletionUseMovedRelativeOccurrence() async throws {
        let parent = scratch.resolvingSymlinksInPath()
        let original = parent.appendingPathComponent("Catalogue", isDirectory: true)
        let moved = parent.appendingPathComponent("Moved", isDirectory: true)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        let file = original.appendingPathComponent("sub/Letter.pdf").path
        let document = UUID(), marker = UUID()
        let digest = Data([5])
        let database = parent.appendingPathComponent("catalogue-index.sqlite3")
        func index(at root: URL) throws -> ContentIndex {
            let identity = try XCTUnwrap(ReaderRootIdentity.capture(root))
            return ContentIndex(url: database,
                                scope: ReaderRootCacheScope(markerGUID: marker, identity: identity, rootPath: root.path))
        }
        let initial = try index(at: original)
        try await initial.open()
        try await initial.upsert(path: file, mtime: 1, name: "Letter", classification: nil,
                                 body: "source words", isCatalogue: true)
        _ = try await initial.syncCatalogue(
            [UTF8Key(file): [document: CatalogueIndexedDocument(companionSHA256: digest, fields: "Borealis")]],
            adopting: [], returningToLegacy: []
        )
        await initial.close()

        try FileManager.default.moveItem(at: original, to: moved)
        let reopened = try index(at: moved)
        try await reopened.open()
        let newPath = moved.appendingPathComponent("sub/Letter.pdf").path
        let hits = await reopened.catalogueHits(ftsExpression: "Borealis")
        XCTAssertEqual(hits, [UTF8Key(newPath): [document: digest]])
        try await reopened.deletePaths([file])
        let kept = await reopened.allPaths()
        XCTAssertEqual(kept, [newPath], "An old absolute path cannot evict the moved row.")
        try await reopened.deletePaths([newPath])
        let removed = await reopened.catalogueHits(ftsExpression: "Borealis")
        XCTAssertTrue(removed.isEmpty)
        await reopened.close()
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        do {
            try await initial.open()
            XCTFail("A different directory at the original path cannot reopen its old scope.")
            await initial.close()
        } catch is CancellationError {
            // The old scope belongs to the moved directory, regardless of the old spelling.
        }
    }

    // MARK: - Helpers

    private func write(_ text: String, to url: URL, date: Date) throws {
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// The row discovery builds, through the same `stat(2)` and resource read as the walk.
    private func discover(_ url: URL) throws -> ArchiveFile {
        guard case let .tracked(entry) = CorpusWalker.inspect(url, predicate: { _ in true }) else {
            throw XCTSkip("scratch file was not tracked")
        }
        return ArchiveLibrary.row(entry, tagNames: entry.tagNames, labelNumber: entry.labelNumber)
    }

    /// A driver whose extractor reads the scratch file's bytes as its text and counts the opens.
    private func makeDriver() -> (ContentIndexer, ContentIndex, ExtractionCounter) {
        let url = scratch.appendingPathComponent("content.sqlite3")
        let counter = ExtractionCounter()
        let driver = ContentIndexer(url: url, extractPDFForTesting: { file in
            counter.increment()
            let body = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            return ExtractedContent(fullBody: body, strippedBody: body, classification: nil, pageCount: 1)
        })
        return (driver, ContentIndex(url: url), counter)
    }

    private func waitForPasses(_ driver: ContentIndexer, _ passes: Int) async throws {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, driver.completedPassesForTesting < passes {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(driver.completedPassesForTesting, passes)
    }
}

private final class ExtractionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}
