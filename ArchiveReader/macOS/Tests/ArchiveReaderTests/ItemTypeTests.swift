import XCTest
@testable import ArchiveReader
import ArchiveCore

/// W40.suite-item-types: Box and Folder are item types, written as their tag; colour is the user's. These
/// run on throwaway temp files only — NEVER the corpus — through the real `TagWriter`.
@MainActor
final class ItemTypeTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ItemTypeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    private func makeFile(_ name: String, tags: [String], label: Int? = nil) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try Data("PDF-BYTES-\(UUID().uuidString)".utf8).write(to: url)
        if !tags.isEmpty { try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey) }
        if let label { try (url as NSURL).setResourceValue(label, forKey: .labelNumberKey) }
        return url
    }

    private func read(_ url: URL, colours: ItemTypeColors = .redBoxPurpleFolder) throws -> DocumentTags {
        guard case let .success(names, label) = TagReading.read(url) else { throw XCTSkip("unreadable") }
        return DocumentTags.parse(raw: names, labelNumber: label, colours: colours)
    }

    private func setType(_ type: ItemType?, on url: URL) throws {
        let delta = TagEditing.delta(for: .setItemType(type), given: try read(url))
        _ = try TagWriter.apply(delta, to: url)
    }

    /// An older Red box photo, re-typed as a folder: the Folder token is written and the Red label, which
    /// would still read as a box, is cleared with its token. A subject `box` and the bytes are untouched.
    func testRetypingAnOlderColourMarkedFileWritesTheTokenAndClearsTheStaleColour() throws {
        let url = try makeFile("old-box.pdf", tags: ["Red", "box", "Unread"], label: 6)
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(try read(url).itemType, .box, "read through the root's colours")
        XCTAssertNil(try read(url, colours: .none).itemType, "a colour alone is no type")

        try setType(.folder, on: url)
        let after = try read(url)
        XCTAssertEqual(after.itemType, .folder)
        XCTAssertEqual(after.itemTypeToken, "Folder")
        XCTAssertEqual(after.labelNumber ?? 0, 0)
        XCTAssertFalse(after.raw.contains("Red"))
        XCTAssertTrue(after.raw.contains("box"), "a subject box is not the type")
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    /// Confirming the type a colour already gave writes the token and keeps the user's colour.
    func testConfirmingTheColourTypeWritesTheTokenAndKeepsTheColour() throws {
        let url = try makeFile("old-folder.pdf", tags: ["Purple", "Unread"], label: 3)
        try setType(.folder, on: url)
        let after = try read(url, colours: .none)
        XCTAssertEqual(after.itemType, .folder, "the token now carries it on its own")
        XCTAssertEqual(after.labelNumber, 3)
        XCTAssertTrue(after.raw.contains("Purple"))
    }

    /// Clearing the type removes the token and a colour that still means a type, so the file reads as none;
    /// a colour that means nothing under the root's setting stays.
    func testClearingTheTypeRemovesTokenAndTypeColourOnly() throws {
        let typed = try makeFile("typed.pdf", tags: ["Red", "Box", "1948"], label: 6)
        try setType(nil, on: typed)
        let t = try read(typed)
        XCTAssertNil(t.itemType)
        XCTAssertEqual(t.labelNumber ?? 0, 0)
        XCTAssertEqual(t.raw, ["1948"])

        let green = try makeFile("green.pdf", tags: ["Green", "Folder"], label: 2)
        try setType(nil, on: green)
        let g = try read(green)
        XCTAssertNil(g.itemType)
        XCTAssertEqual(g.labelNumber, 2, "the user's own colour, not a type colour, stays")
    }

    /// The per-root answer round-trips, stays absent until given, and is kept per root.
    func testRootColoursArePerRootAndAbsentUntilAnswered() throws {
        let suite = "ItemTypeTests-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let a = UUID(), b = UUID()
        XCTAssertNil(ItemTypePreferences.rootColours(for: a, d))
        ItemTypePreferences.setRootColours(.redBoxPurpleFolder, for: a, d)
        ItemTypePreferences.setRootColours(.none, for: b, d)
        XCTAssertEqual(ItemTypePreferences.rootColours(for: a, d), .redBoxPurpleFolder)
        XCTAssertEqual(ItemTypePreferences.rootColours(for: b, d), ItemTypeColors.none)
        XCTAssertEqual(ItemTypePreferences.markerColours(d), ItemTypeColors.none, "no marker colour by default")
        ItemTypePreferences.setMarkerColour(.blue, for: .box, d)
        XCTAssertEqual(ItemTypePreferences.markerColours(d), ItemTypeColors(box: .blue))
    }

    /// The library reads rows through the root's colours, and re-reads them when the answer changes.
    func testLibraryRowsFollowTheRootColours() throws {
        let url = try makeFile("row.pdf", tags: ["Purple"], label: 3)
        let entry = CorpusEntry(url: url, tagNames: ["Purple"], labelNumber: 3,
                                contentModified: Date(timeIntervalSince1970: 1_000),
                                contentTypeIdentifier: "com.adobe.pdf", isDataless: false)
        let library = ArchiveLibrary()
        library.replaceFilesForTesting([library.row(entry, tagNames: ["Purple"], labelNumber: 3)])
        XCTAssertNil(try XCTUnwrap(library.files.first).itemType)
        library.setRootItemTypeColours(.redBoxPurpleFolder)
        XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, .folder)
    }

    func testFinderMarkerColoursStayWithTheirArchiveAcrossRescanAndPathRefresh() async throws {
        let marker = try makeArchiveFixture("markers")
        let document = try makeArchiveFixture("documents")

        for markersFirst in [true, false] {
            let marked = makeLibrary()
            let unmarked = makeLibrary()
            let markedRoot = (marked, marker, ItemTypeColors.redBoxPurpleFolder, ItemType.box as ItemType?)
            let plainRoot = (unmarked, document, ItemTypeColors.none, nil as ItemType?)
            let archives = markersFirst ? [markedRoot, plainRoot] : [plainRoot, markedRoot]
            defer { archives.forEach { $0.0.start(scope: nil) } }

            for (library, file, colours, expected) in archives {
                library.start(scope: file.deletingLastPathComponent(), itemTypeColours: colours)
                try await waitForSettled(library)
                XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, expected, "initial scan")
            }
            for (library, file, _, expected) in archives {
                reinspect(file, in: library)
                XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, expected, "file reinspection")
                library.rescan()
                try await waitForSettled(library)
                XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, expected, "rescan with both archives open")
            }

            let (remaining, file, _, expected) = archives[0]
            archives[1].0.start(scope: nil)
            remaining.rescan()
            try await waitForSettled(remaining)
            reinspect(file, in: remaining)
            XCTAssertEqual(try XCTUnwrap(remaining.files.first).itemType, expected, "after removing the other archive")
        }
    }

    func testWarmRowsUseTheirArchiveColoursAndKeepThemThroughRevalidation() async throws {
        let marker = try makeArchiveFixture("markers")
        let document = try makeArchiveFixture("documents")
        let markerRoot = marker.deletingLastPathComponent()
        let documentRoot = document.deletingLastPathComponent()
        let database = tempDir.appendingPathComponent("library.sqlite3")
        let markerGUID = UUID()

        let cold = ArchiveLibrary(libraryIndexURL: database, catalogueCacheDirectory: nil,
                                  watcherFactory: { _, _ in ItemTypeTestWatcher() })
        defer { cold.start(scope: nil) }
        cold.start(scope: markerRoot, markerGUID: markerGUID, itemTypeColours: .redBoxPurpleFolder)
        try await waitForSettled(cold)
        cold.start(scope: nil)
        await cold.closeLibraryIndexForTesting()

        var pending: IndexedLibraryScanRequest?
        let warm = ArchiveLibrary(libraryIndexURL: database, catalogueCacheDirectory: nil,
                                  watcherFactory: { _, _ in ItemTypeTestWatcher() },
                                  indexedScanStarter: { pending = $0 })
        let other = makeLibrary()
        defer {
            warm.start(scope: nil)
            other.start(scope: nil)
        }
        warm.start(scope: markerRoot, markerGUID: markerGUID, itemTypeColours: .redBoxPurpleFolder)
        other.start(scope: documentRoot)
        try await waitForSettled(other)
        try await wait("a warm row before revalidation") { pending != nil }
        let cached = try XCTUnwrap(warm.files.first)
        XCTAssertTrue(cached.provenance.isCache)
        XCTAssertEqual(cached.itemType, .box)

        warm.setRootItemTypeColours(ItemTypeColors(folder: .red))
        let reclassified = try XCTUnwrap(warm.files.first)
        XCTAssertEqual(reclassified.provenance, cached.provenance)
        XCTAssertEqual(reclassified.itemType, .folder)
        reinspect(document, in: other)
        XCTAssertNil(try XCTUnwrap(other.files.first).itemType)

        let request = try XCTUnwrap(pending)
        request.completion(LibraryScan.revalidatedPass(root: request.root, cached: request.cached,
                                                       isCancelled: request.isCancelled, onBatch: request.onBatch))
        try await waitForSettled(warm)
        let revalidated = try XCTUnwrap(warm.files.first)
        XCTAssertFalse(revalidated.provenance.isCache)
        XCTAssertEqual(revalidated.itemType, .folder)

        other.start(scope: nil)
        warm.start(scope: documentRoot)
        try await waitForSettled(warm)
        XCTAssertNil(try XCTUnwrap(warm.files.first).itemType, "the next root has no marker mapping")
        await warm.closeLibraryIndexForTesting()
    }

    private func makeArchiveFixture(_ archive: String) throws -> URL {
        try FileManager.default.createDirectory(at: tempDir.appendingPathComponent(archive),
                                                withIntermediateDirectories: true)
        return try makeFile("\(archive)/red.pdf", tags: ["Unread", "Red"], label: 6)
    }

    private func makeLibrary() -> ArchiveLibrary {
        ArchiveLibrary(libraryIndexURL: nil, catalogueCacheDirectory: nil,
                       watcherFactory: { _, _ in ItemTypeTestWatcher() })
    }

    private func waitForSettled(_ library: ArchiveLibrary) async throws {
        try await wait("discovery to settle") { library.phase.isSettled }
    }

    private func wait(_ description: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(ready(), "timed out waiting for \(description)")
    }

    private func reinspect(_ file: URL, in library: ArchiveLibrary) {
        let url = URL(fileURLWithPath: file.path)
        let inspection = CorpusWalker.inspect(url)
        guard case .tracked = inspection else { return XCTFail("expected a tracked scratch PDF") }
        let change = CorpusPathChange(url: url, inspection: inspection)
        library.finishWatchReadForTesting(CorpusWatchChangeSet(paths: [change], subtrees: []),
                                          readGeneration: library.beginWatchReadForTesting())
    }

    /// The list marker: the user's colour as a dot, or, with none chosen (the default), the type's name.
    func testNameCellShowsTheTypeNameOrTheChosenColour() {
        let named = NSTextField(labelWithString: "")
        AppKitTableView.Coordinator.configureNameTextField(
            named, name: "00001.pdf", dotColor: nil, typeLabel: ItemType.box.displayName,
            disambiguator: nil, snippet: nil, fontSize: 13)
        XCTAssertTrue(named.attributedStringValue.string.hasPrefix("Box · 00001.pdf"))
        XCTAssertFalse(named.attributedStringValue.string.contains("●"))

        let dotted = NSTextField(labelWithString: "")
        AppKitTableView.Coordinator.configureNameTextField(
            dotted, name: "00001.pdf", dotColor: ItemTypePreferences.nsColor(.blue), typeLabel: nil,
            disambiguator: nil, snippet: nil, fontSize: 13)
        XCTAssertTrue(dotted.attributedStringValue.string.hasPrefix("● 00001.pdf"))
    }
}

private final class ItemTypeTestWatcher: CorpusWatching {
    func start() -> CorpusWatcherStartResult { .started }
    func stop() {}
    func flushSync() -> Bool { true }
}
