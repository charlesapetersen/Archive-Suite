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

    private func read(_ url: URL, colours: ItemTypeColors = .none) throws -> DocumentTags {
        guard case let .success(names, label) = TagReading.read(url) else { throw XCTSkip("unreadable") }
        return DocumentTags.parse(raw: names, labelNumber: label, colours: colours)
    }

    private func setType(_ type: ItemType?, on url: URL) throws {
        let delta = TagEditing.delta(for: .setItemType(type), given: try read(url))
        _ = try TagWriter.apply(delta, to: url)
    }

    /// A Finder colour is metadata, not a type. A deliberate Reader edit writes the explicit type token and
    /// preserves the colour and unrelated subject.
    func testColourMarkedFileGetsAnExplicitTypeTokenWithoutColourInference() throws {
        let url = try makeFile("old-box.pdf", tags: ["Red", "box", "Unread"], label: 6)
        let bytes = try Data(contentsOf: url)
        XCTAssertNil(try read(url).itemType, "a colour alone is no type")

        try setType(.folder, on: url)
        let after = try read(url)
        XCTAssertEqual(after.itemType, .folder)
        XCTAssertEqual(after.itemTypeToken, "Folder")
        XCTAssertEqual(after.labelNumber, 6)
        XCTAssertTrue(after.raw.contains("Red"))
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

    /// Clearing the type removes only the explicit type token; a Finder colour remains metadata.
    func testClearingTheTypeLeavesFinderColourAlone() throws {
        let typed = try makeFile("typed.pdf", tags: ["Red", "Box", "1948"], label: 6)
        try setType(nil, on: typed)
        let t = try read(typed)
        XCTAssertNil(t.itemType)
        XCTAssertEqual(t.labelNumber, 6)
        XCTAssertEqual(t.raw, ["Red", "1948"])

        let green = try makeFile("green.pdf", tags: ["Green", "Folder"], label: 2)
        try setType(nil, on: green)
        let g = try read(green)
        XCTAssertNil(g.itemType)
        XCTAssertEqual(g.labelNumber, 2, "the user's own colour, not a type colour, stays")
    }

    func testMarkerColoursRemainDisplayOnly() throws {
        let suite = ThrowawayDefaults.name("ItemTypeTests-\(UUID().uuidString)")
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { ThrowawayDefaults.discard(suite) }
        XCTAssertEqual(ItemTypePreferences.markerColours(d), ItemTypeColors.none, "no marker colour by default")
        ItemTypePreferences.setMarkerColour(.blue, for: .box, d)
        XCTAssertEqual(ItemTypePreferences.markerColours(d), ItemTypeColors(box: .blue))
    }

    func testLibraryRowsDoNotInferTypeFromFinderColour() throws {
        let url = try makeFile("row.pdf", tags: ["Purple"], label: 3)
        let entry = CorpusEntry(url: url, tagNames: ["Purple"], labelNumber: 3,
                                contentModified: Date(timeIntervalSince1970: 1_000),
                                contentTypeIdentifier: "com.adobe.pdf", isDataless: false)
        let library = ArchiveLibrary()
        library.replaceFilesForTesting([library.row(entry, tagNames: ["Purple"], labelNumber: 3)])
        XCTAssertNil(try XCTUnwrap(library.files.first).itemType)
        XCTAssertEqual(try XCTUnwrap(library.files.first).tags.raw, ["Purple"])
    }

    func testFinderMarkerColoursStayWithTheirArchiveAcrossRescanAndPathRefresh() async throws {
        let marker = try makeArchiveFixture("markers")
        let document = try makeArchiveFixture("documents")

        for markersFirst in [true, false] {
            let marked = makeLibrary()
            let unmarked = makeLibrary()
            let markedRoot = (marked, marker, nil as ItemType?)
            let plainRoot = (unmarked, document, nil as ItemType?)
            let archives = markersFirst ? [markedRoot, plainRoot] : [plainRoot, markedRoot]
            defer { archives.forEach { $0.0.start(scope: nil) } }

            for (library, file, expected) in archives {
                library.start(scope: file.deletingLastPathComponent())
                try await waitForSettled(library)
                XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, expected, "initial scan")
            }
            for (library, file, expected) in archives {
                reinspect(file, in: library)
                XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, expected, "file reinspection")
                library.rescan()
                try await waitForSettled(library)
                XCTAssertEqual(try XCTUnwrap(library.files.first).itemType, expected, "rescan with both archives open")
            }

            let (remaining, file, expected) = archives[0]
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
        cold.start(scope: markerRoot, markerGUID: markerGUID)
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
        warm.start(scope: markerRoot, markerGUID: markerGUID)
        other.start(scope: documentRoot)
        try await waitForSettled(other)
        try await wait("a warm row before revalidation") { pending != nil }
        let cached = try XCTUnwrap(warm.files.first)
        XCTAssertTrue(cached.provenance.isCache)
        XCTAssertNil(cached.itemType)
        reinspect(document, in: other)
        XCTAssertNil(try XCTUnwrap(other.files.first).itemType)

        let request = try XCTUnwrap(pending)
        request.completion(LibraryScan.revalidatedPass(root: request.root, cached: request.cached,
                                                       isCancelled: request.isCancelled, onBatch: request.onBatch))
        try await waitForSettled(warm)
        let revalidated = try XCTUnwrap(warm.files.first)
        XCTAssertFalse(revalidated.provenance.isCache)
        XCTAssertNil(revalidated.itemType)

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
