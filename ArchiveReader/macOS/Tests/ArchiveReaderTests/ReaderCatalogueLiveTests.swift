import ArchiveCore
import Combine
import CoreGraphics
import CoreText
import CryptoKit
import XCTest
@testable import ArchiveReader

/// W49.reader-catalogue-scale: Catalogue Mode keeps its list current from file-system events without walking
/// and reading the whole root, and starts warm from a saved cache. Every root is a scratch directory.
@MainActor
final class ReaderCatalogueLiveTests: XCTestCase {
    nonisolated(unsafe) private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderCatalogueLive-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: - The revision, on its own

    func testCatalogueOnlyRootAdoptsAndRemembersModeUnlessExplicitlyDisabled() async throws {
        let root = try makeRoot()
        try item("Box 1/Letter.pdf", subjects: ["From the catalogue"], in: root)
        let suite = ThrowawayDefaults.name("ReaderCatalogueColdStart-\(UUID())")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { ThrowawayDefaults.discard(suite) }
        let model = NavigationModel(defaults: defaults, thumbnailer: nil)
        XCTAssertNil(model.rootStore.setRoot(root))
        model.startLibrary(root)
        try await waitUntil { model.library.phase.isSettled }
        XCTAssertTrue(model.library.usesCatalogue)
        XCTAssertEqual(model.library.files.first?.subjects, ["From the catalogue"])

        let reopened = NavigationModel(defaults: defaults, thumbnailer: nil)
        XCTAssertTrue(reopened.library.usesCatalogue, "the detected mode is saved for this root")

        model.setCatalogueMode(false)
        try await waitUntil { model.library.phase.isSettled }
        XCTAssertFalse(model.library.usesCatalogue, "an explicit choice wins over detection")
        XCTAssertTrue(model.library.files.isEmpty)
    }

    /// W50.beta2-proc-r6-reader-open-check: a Processor-shaped catalogue file (image page, then a text page whose header
    /// carries `Classification:`), opened as the UITest fixture launch opens a root, gives the list its Capture marker.
    /// The model side is sound here; the off-screen Reader still showed none for the Round 6 batch (S-336).
    func testCatalogueRootShowsTheCaptureMarkerFromPageTwo() async throws {
        let root = try makeRoot()
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let pdfURL = root.appendingPathComponent("Box 1/Letter.pdf")
        try FileManager.default.createDirectory(at: pdfURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeProcessedPDF(pdfURL, identity: identity)
        let document = UUID(), source = UUID()
        try Data("""
            {"schema":1,"fileID":"\(identity.fileID)","contentRevision":"\(identity.contentRevision)",
             "revision":"\(UUID())","parents":[],
             "pages":[{"id":"\(UUID())","physicalIndex":0,"documentID":"\(document)","role":"image","sourcePageID":"\(source)"},
                      {"id":"\(UUID())","physicalIndex":1,"documentID":"\(document)","role":"text","sourcePageID":"\(source)"}],
             "documents":[{"id":"\(document)","ownerFileID":"\(identity.fileID)"}],
             "fileFields":{"readState":{"fieldRevision":"\(UUID())","origin":"model","state":"value","value":"unread"}}}
            """.utf8).write(to: companionURL("Box 1/Letter.pdf", in: root))
        let suite = ThrowawayDefaults.name("ReaderCatalogueMarker-\(UUID())")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { ThrowawayDefaults.discard(suite) }
        let indexer = ContentIndexer(url: scratch.appendingPathComponent("marker-index.sqlite"), scopesRootCaches: false)
        defaults.set(root.path, forKey: "ARUITestRootPath")   // the UITest fixture launch's root
        let model = NavigationModel(defaults: defaults, indexer: indexer, thumbnailer: nil)
        try await waitUntil { model.library.phase.isSettled }
        XCTAssertTrue(model.library.usesCatalogue)
        XCTAssertTrue(model.library.isFixtureRoot)
        let path = try XCTUnwrap(model.library.files.first?.path)
        try await waitUntil(timeout: 10) { !model.classifications.isEmpty }
        XCTAssertEqual(model.classification(for: path), "Continuation")
        XCTAssertTrue(model.isColumnAvailable(AppKitTableView.captureMarkerColumnID))
    }

    func testMixedRootKeepsItsFinderTaggedPDFs() async throws {
        let root = try makeRoot()
        try item("Catalogue.pdf", subjects: ["From the catalogue"], in: root)
        _ = try plainPDF("Legacy.PDF", in: root)
        let legacy = root.appendingPathComponent("Legacy.PDF")
        try (legacy as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        let suite = ThrowawayDefaults.name("ReaderCatalogueMixedRoot-\(UUID())")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { ThrowawayDefaults.discard(suite) }
        let model = NavigationModel(defaults: defaults, thumbnailer: nil)
        XCTAssertNil(model.rootStore.setRoot(root))
        model.startLibrary(root)
        try await waitUntil { model.library.phase.isSettled }
        XCTAssertFalse(model.library.usesCatalogue)
        XCTAssertEqual(model.library.files.map(\.name), ["Legacy.PDF"])
        XCTAssertEqual(model.library.catalogueCompanionsSeen, 1)
    }

    func testDetectionWaitsForTheFirstCleanPassWithoutAQueuedRescan() {
        let library = ArchiveLibrary()
        library.root = scratch
        library.catalogueCompanionsSeen = 1
        var offered = 0
        library.onCatalogueOnlyRoot = { _ in offered += 1; return false }
        // Hold watch work so this test can deliver the already-queued pass by hand.
        library.watchWorkInFlight = true
        let generation = library.currentScan
        library.publishFinishedPass([], next: .degraded(.scanStalled, asOf: nil), generation: generation)
        XCTAssertEqual(offered, 0)

        library.queuedRootRescan = true
        let clean = LibraryPhase.settled(asOf: Date(), scanned: 1)
        library.publishFinishedPass([], next: clean, generation: generation)
        XCTAssertEqual(offered, 0)

        library.queuedRootRescan = false
        library.pendingWatchRequest.paths.insert(scratch.appendingPathComponent("Changed.pdf").path)
        library.publishFinishedPass([], next: clean, generation: generation)
        XCTAssertTrue(library.queuedRootRescan, "a pending change can affect the mode decision")
        XCTAssertEqual(offered, 0)

        library.queuedRootRescan = false
        library.pendingWatchRequest = CorpusWatchRequest()
        library.publishFinishedPass([], next: clean, generation: generation)
        XCTAssertEqual(offered, 1)
        library.publishFinishedPass([], next: clean, generation: generation)
        XCTAssertEqual(offered, 1, "later rescans do not change a folder's mode")
    }

    func testARevisionAgreesWithAFullPassAfterEditsAddsAndRemovals() throws {
        let root = try makeRoot()
        let a = try item("Box 1/A.pdf", subjects: ["Alpha"], in: root)
        _ = try item("Box 1/B.pdf", subjects: ["Beta"], in: root)
        _ = try item("Box 2/C.pdf", subjects: ["Gamma"], in: root)
        try plainPDF("Box 2/Plain.pdf", in: root)
        let instance = UUID()
        let first = run(root, instance)
        XCTAssertEqual(first.rows.map(\.name), ["A.pdf", "B.pdf", "C.pdf", "Plain.pdf"])

        // An edited companion, a removed PDF, a new PDF in a new folder (named only by its folder), and a
        // rewritten PDF.
        try companion(for: a, subjects: ["Alpha", "Edited"]).write(to: companionURL("Box 1/A.pdf", in: root))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Box 1/B.pdf"))
        _ = try item("Box 3/D.pdf", subjects: ["Delta"], in: root)
        try plainPDF("Box 2/Plain.pdf", in: root)
        let paths = [companionURL("Box 1/A.pdf", in: root).path, root.appendingPathComponent("Box 1/B.pdf").path,
                     root.appendingPathComponent("Box 2/Plain.pdf").path]
        let revised = try XCTUnwrap(ReaderCatalogueScan.revise(
            first, root: root, paths: paths,
            subtrees: [root.appendingPathComponent("Box 3").path], isCancelled: { false }))
        let full = run(root, instance)
        XCTAssertEqual(revised.rows.map(\.path), full.rows.map(\.path))
        XCTAssertEqual(revised.rows.map(\.subjects), full.rows.map(\.subjects))
        XCTAssertEqual(revised.rows.first?.subjects, ["Alpha", "Edited"])
        XCTAssertEqual(revised.rows.map(\.name), ["A.pdf", "C.pdf", "Plain.pdf", "D.pdf"])
    }

    func testARevisionFollowsAnOwnerThatMovesAndThenLeaves() throws {
        let root = try makeRoot()
        let owner = try item("Owner/Letter.pdf", subjects: ["Owned"], in: root)
        try member("Member/Enclosure.pdf", owner: owner, in: root)
        let first = run(root, UUID())
        let member = try XCTUnwrap(first.rows.first { $0.name == "Enclosure.pdf" })
        XCTAssertEqual(member.subjects, ["Owned"], "precondition: the member reads its owner's fields")

        // The owner and its companion move to another folder: two removals and two additions, by path.
        let moved = root.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        for name in ["Letter.pdf", "Letter.pdf.archivesuite.json"] {
            try FileManager.default.moveItem(at: root.appendingPathComponent("Owner/\(name)"),
                                             to: moved.appendingPathComponent(name))
        }
        let movedPaths = ["Owner/Letter.pdf", "Owner/Letter.pdf.archivesuite.json",
                          "Elsewhere/Letter.pdf", "Elsewhere/Letter.pdf.archivesuite.json"]
            .map { root.appendingPathComponent($0).path }
        let afterMove = try XCTUnwrap(ReaderCatalogueScan.revise(first, root: root,
                                                                 paths: movedPaths, subtrees: [], isCancelled: { false }))
        XCTAssertEqual(afterMove.rows.first { $0.name == "Enclosure.pdf" }?.subjects, ["Owned"])
        XCTAssertEqual(afterMove.rows.first { $0.name == "Letter.pdf" }?.path,
                       moved.appendingPathComponent("Letter.pdf").path)

        // The owner leaves the root: the member's document is unavailable, as a full pass says.
        try FileManager.default.removeItem(at: moved)
        let afterRemoval = try XCTUnwrap(ReaderCatalogueScan.revise(afterMove, root: root,
                                                                    paths: [moved.path], subtrees: [], isCancelled: { false }))
        let full = run(root, first.snapshot!.rootInstanceID)
        XCTAssertEqual(afterRemoval.rows.map(\.path), full.rows.map(\.path))
        XCTAssertEqual(afterRemoval.rows.first?.subjects, [])
        XCTAssertEqual(afterRemoval.rows.first?.subjects, full.rows.first?.subjects)
    }

    func testARevisionDeclinesWhatOnlyAFullPassCanAnswer() throws {
        let root = try makeRoot()
        _ = try item("A.pdf", subjects: ["Alpha"], in: root)
        let first = run(root, UUID())
        XCTAssertNil(ReaderCatalogueScan.revise(first, root: root, paths: ["/elsewhere/X.pdf"],
                                                subtrees: [], isCancelled: { false }),
                     "a path outside the root")
        XCTAssertNil(ReaderCatalogueScan.revise(first, root: root,
                                                paths: [root.appendingPathComponent("A.pdf").path],
                                                subtrees: [], isCancelled: { true }),
                     "a cancelled revision")
        let unsettled = ReaderCatalogueScan(reader: first.reader, snapshot: nil, rows: first.rows, health: first.health,
                                            rootStability: first.rootStability, rootPath: first.rootPath,
                                            walkIsComplete: true, candidates: first.candidates)
        XCTAssertNil(ReaderCatalogueScan.revise(unsettled, root: root, paths: [], subtrees: [],
                                                isCancelled: { false }),
                     "a pass with no snapshot to carry")
        let incomplete = ReaderCatalogueScan(reader: first.reader, snapshot: first.snapshot, rows: first.rows,
                                             health: first.health, rootStability: first.rootStability,
                                             rootPath: first.rootPath, walkIsComplete: false, candidates: first.candidates)
        XCTAssertNil(ReaderCatalogueScan.revise(incomplete, root: root, paths: [], subtrees: [], isCancelled: { false }),
                     "an incomplete inventory, which only a walk can complete")
        try FileManager.default.linkItem(at: root.appendingPathComponent("A.pdf"), to: root.appendingPathComponent("Link.pdf"))
        XCTAssertNil(ReaderCatalogueScan.revise(first, root: root, paths: [root.appendingPathComponent("Link.pdf").path],
                                                subtrees: [], isCancelled: { false }),
                     "a new hard link, which changes the read of a path no event names")
    }

    func testTheWarmCacheShowsTheRowsBeforeTheWalkOnlyForItsOwnInstance() throws {
        let root = try makeRoot()
        _ = try item("A.pdf", subjects: ["Alpha"], in: root)
        try plainPDF("Plain.pdf", in: root)
        let instance = UUID()
        let first = run(root, instance)
        let saved = try XCTUnwrap(first.cache(instance: instance))
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let cache = try PropertyListDecoder().decode(ReaderCatalogueCache.self, from: encoder.encode(saved))

        final class Box: @unchecked Sendable { var rows: [ArchiveFile]? }
        let box = Box()
        let pass = ReaderCatalogueScan.run(root: root, instance: instance, warm: cache, isCancelled: { false },
                                           onWarm: { rows, _ in box.rows = rows }, onProgress: { _ in })
        let warm = try XCTUnwrap(box.rows)
        XCTAssertEqual(warm.map(\.path), pass.rows.map(\.path))
        XCTAssertEqual(warm.map(\.subjects), pass.rows.map(\.subjects))
        XCTAssertTrue(warm.allSatisfy { $0.provenance.isCache })
        XCTAssertFalse(pass.rows.contains { $0.provenance.isCache })

        let other = Box()
        _ = ReaderCatalogueScan.run(root: root, instance: UUID(), warm: cache, isCancelled: { false },
                                    onWarm: { rows, _ in other.rows = rows }, onProgress: { _ in })
        XCTAssertNil(other.rows, "another instance's cache is never shown")

        let elsewhere = ReaderCatalogueCache(instance: instance, rootPath: cache.rootPath + "-moved", savedAt: cache.savedAt,
                                             memory: cache.memory, files: cache.files)
        let moved = Box()
        _ = ReaderCatalogueScan.run(root: root, instance: instance, warm: elsewhere, isCancelled: { false },
                                    onWarm: { rows, _ in moved.rows = rows }, onProgress: { _ in })
        XCTAssertNil(moved.rows, "a cache saved under another root path names files that are not there")
    }

    // MARK: - The library

    func testTheLibraryAppliesCatalogueEventsWithoutAFullWalk() async throws {
        let root = try makeRoot()
        let a = try item("Box/A.pdf", subjects: ["Alpha"], in: root)
        _ = try item("Box/B.pdf", subjects: ["Beta"], in: root)
        let capture = WatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil, catalogueCacheDirectory: nil,
                                     defaults: fixtureDefaults()) { _, handler in
            let watcher = EmittingWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root, markerGUID: UUID(), catalogueInstance: UUID())
        try await waitUntil { library.phase.isSettled && library.files.count == 2 }
        let walks = library.rootScanStartsForTesting

        try companion(for: a, subjects: ["Alpha", "Live"]).write(to: companionURL("Box/A.pdf", in: root))
        capture.latest?.emit(CorpusWatchRequest(paths: [companionURL("Box/A.pdf", in: root).path]))
        try await waitUntil { library.files.first?.subjects == ["Alpha", "Live"] }
        _ = try item("Box/C.pdf", subjects: ["Gamma"], in: root)
        capture.latest?.emit(CorpusWatchRequest(paths: [root.appendingPathComponent("Box/C.pdf").path]))
        try await waitUntil { library.files.count == 3 }
        XCTAssertEqual(library.rootScanStartsForTesting, walks, "a named change is a revision, not a walk")
        XCTAssertTrue(library.phase.isSettled)
        XCTAssertNotNil(try library.catalogueSnapshot?.facts(at: "Box/C.pdf").file.get())

        capture.latest?.emit(CorpusWatchRequest(fullRescan: true))
        try await waitUntil { library.rootScanStartsForTesting == walks + 1 && library.phase.isSettled }
        XCTAssertEqual(library.files.map(\.name), ["A.pdf", "B.pdf", "C.pdf"])
    }

    /// W49.reader-catalogue-edit-revise: FSEvents drops the Reader's own writes, so after each kind of catalogue
    /// write the library is revised for the written companions, and must then match a full pass without one.
    func testTheReadersOwnCatalogueWritesAreRevisedToMatchAFullPass() async throws {
        try await assertOwnWritesAreRevised(root: makeRoot())
    }

    /// The same under a root whose name is decomposed non-ASCII: the revision's paths are spelled from the pass's
    /// own root prefix, so they must still name the rows the walk listed.
    func testOwnWritesAreRevisedUnderADecomposedNonASCIIRoot() async throws {
        let root = scratch.appendingPathComponent("Pa\u{0308}pste-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await assertOwnWritesAreRevised(root: root)
    }

    private func assertOwnWritesAreRevised(root: URL) async throws {
        let a = try item("Box/A.pdf", subjects: ["Alpha"], in: root)
        _ = try item("Box/B.pdf", subjects: ["Beta"], in: root)
        let owner = try item("Owner/Letter.pdf", subjects: ["Owned"], in: root)
        try member("Member/Enclosure.pdf", owner: owner, in: root)
        try plainPDF("Box/Plain.pdf", in: root)
        let capture = WatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil, catalogueCacheDirectory: nil,
                                     defaults: fixtureDefaults()) { _, handler in
            let watcher = EmittingWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root, markerGUID: UUID(), catalogueInstance: UUID())
        try await waitUntil { library.phase.isSettled && library.files.count == 5 }
        let walks = library.rootScanStartsForTesting
        let reader = try XCTUnwrap(library.catalogueReader)
        let writer = CatalogueWriter(reader: reader)
        func facts(_ path: String) throws -> ItemFacts.FileFacts {
            try XCTUnwrap(library.catalogueSnapshot).facts(at: path).file.get()
        }
        func subjects(_ name: String) -> [String]? { library.files.first { $0.name == name }?.subjects }
        func setSubjects(_ identity: Identity, _ values: [String], at path: String) throws -> CatalogueWriter.Receipt {
            try writer.save([CatalogueEdit(.document(identity.document, .subjects), .set(.names(values)))],
                            basedOn: facts(path))
        }
        func revise(_ pdfPaths: String...) {
            library.reviseCatalogue(relativePaths: pdfPaths.map { CatalogueRecord.companionFilename(forPDFFilename: $0) })
        }
        func paired(_ rows: [ArchiveFile]) -> [Bool] { rows.map { (try? $0.catalogueFacts?.file.get()) != nil } }
        func assertMatchesAFullPass(_ step: String, line: UInt = #line) async throws {
            try await waitUntil { library.phase.isSettled }
            let full = run(root, reader.rootInstanceID)
            XCTAssertEqual(library.files.map(\.path), full.rows.map(\.path), step, line: line)
            XCTAssertEqual(library.files.map(\.subjects), full.rows.map(\.subjects), step, line: line)
            XCTAssertEqual(library.files.map(\.tags), full.rows.map(\.tags), step, line: line)
            XCTAssertEqual(library.files.map(\.catalogueDocuments.count), full.rows.map(\.catalogueDocuments.count),
                           step, line: line)
            XCTAssertEqual(paired(library.files), paired(full.rows), step, line: line)
            XCTAssertEqual(library.rootScanStartsForTesting, walks, "\(step): a revision, not a walk", line: line)
        }

        // A field edit on a stand-alone record.
        let edit = try setSubjects(a, ["Alpha", "Edited"], at: "Box/A.pdf")
        revise("Box/A.pdf")
        try await waitUntil { subjects("A.pdf") == ["Alpha", "Edited"] }
        try await assertMatchesAFullPass("field edit")

        // An owner's edit reaches its member in another folder.
        _ = try setSubjects(owner, ["Owned", "Again"], at: "Owner/Letter.pdf")
        revise("Owner/Letter.pdf")
        try await waitUntil { subjects("Enclosure.pdf") == ["Owned", "Again"] }
        try await assertMatchesAFullPass("owner edit")

        // Undo of the first edit.
        let inverse = try XCTUnwrap(edit.inverse)
        _ = try writer.reverse(inverse, basedOn: facts("Box/A.pdf"))
        revise("Box/A.pdf")
        try await waitUntil { subjects("A.pdf") == ["Alpha"] }
        try await assertMatchesAFullPass("undo")

        // A companion repair after an outside rename, then its undo.
        let beforeRename = try facts("Box/B.pdf")
        try FileManager.default.moveItem(at: root.appendingPathComponent("Box/B.pdf"),
                                         to: root.appendingPathComponent("Box/B2.pdf"))
        capture.latest?.emit(CorpusWatchRequest(paths: [root.appendingPathComponent("Box/B.pdf").path,
                                                        root.appendingPathComponent("Box/B2.pdf").path]))
        try await waitUntil { library.files.contains { $0.name == "B2.pdf" } }
        let unrepaired = subjects("B2.pdf")
        XCTAssertNotEqual(unrepaired, ["Beta"], "precondition: the renamed PDF has lost its companion")
        let receipt = try writer.reassociateCompanion(
            from: beforeRename, to: .init(rootInstanceID: reader.rootInstanceID, relativePath: "Box/B2.pdf"))
        revise("Box/B.pdf", "Box/B2.pdf")
        try await waitUntil { subjects("B2.pdf") == ["Beta"] }
        try await assertMatchesAFullPass("companion repair")
        _ = try writer.undoReassociation(receipt)
        revise("Box/B.pdf", "Box/B2.pdf")
        try await waitUntil { subjects("B2.pdf") == unrepaired }
        try await assertMatchesAFullPass("repair undo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: companionURL("Box/B.pdf", in: root).path))
    }

    func testTheLibrarySavesItsListAndTheNextStartShowsItWarm() async throws {
        let root = try makeRoot()
        _ = try item("A.pdf", subjects: ["Alpha"], in: root)
        _ = try item("B.pdf", subjects: ["Beta"], in: root)
        let cacheDirectory = scratch.appendingPathComponent("cache", isDirectory: true)
        let instance = UUID()
        let first = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil,
                                   catalogueCacheDirectory: cacheDirectory, defaults: fixtureDefaults()) { _, handler in
            EmittingWatcher(handler: handler)
        }
        first.start(scope: root, markerGUID: UUID(), catalogueInstance: instance)
        try await waitUntil { first.phase.isSettled && first.files.count == 2 }
        first.flushCatalogueCacheForTesting()
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: ReaderCatalogueCache.url(in: cacheDirectory, instance: instance).path))
        first.start(scope: nil)

        let second = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil,
                                    catalogueCacheDirectory: cacheDirectory, defaults: fixtureDefaults()) { _, handler in
            EmittingWatcher(handler: handler)
        }
        final class Published: @unchecked Sendable { var lists: [[ArchiveFile]] = [] }
        let published = Published()
        let observation = second.$filesRevision.sink { [weak second] _ in
            MainActor.assumeIsolated { published.lists.append(second?.files ?? []) }
        }
        defer { observation.cancel() }
        second.start(scope: root, markerGUID: UUID(), catalogueInstance: instance)
        try await waitUntil { second.phase.isSettled && second.files.count == 2 }
        let warm = try XCTUnwrap(published.lists.first { !$0.isEmpty }, "the saved list was published")
        XCTAssertEqual(warm.map(\.name), ["A.pdf", "B.pdf"])
        XCTAssertTrue(warm.allSatisfy { $0.provenance.isCache }, "before the walk, the rows are the cache's")
        XCTAssertEqual(warm.map(\.subjects), [["Alpha"], ["Beta"]])
        XCTAssertFalse(second.files.contains { $0.provenance.isCache }, "the walk replaces them")
        XCTAssertNotNil(second.catalogueReader)

        // A damaged cache is a cold start, not a failure.
        try Data("not a cache".utf8).write(to: ReaderCatalogueCache.url(in: cacheDirectory, instance: instance))
        let third = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil,
                                   catalogueCacheDirectory: cacheDirectory, defaults: fixtureDefaults()) { _, handler in
            EmittingWatcher(handler: handler)
        }
        third.start(scope: root, markerGUID: UUID(), catalogueInstance: instance)
        try await waitUntil { third.phase.isSettled && third.files.count == 2 }
    }

    // MARK: - W49.reader-catalogue-edit-patch

    /// A companion named in another normal form than the PDF the walk listed (a name written NFC by one tool and
    /// reported NFD by another) must still have its PDF read again: the reader keys its reads by the walk's bytes.
    func testARevisionRereadsAPDFWhoseCompanionIsNamedInAnotherNormalForm() throws {
        let root = try makeRoot()
        let composed = "P\u{00E4}pste.pdf", decomposed = "Pa\u{0308}pste.pdf"
        let identity = try item("Staging.pdf", subjects: ["Alpha"], in: root)
        // Rename by bytes, so the names on disk are composed (Foundation would decompose them).
        for suffix in ["", ".archivesuite.json"] {
            XCTAssertEqual(rename(root.path + "/Staging.pdf" + suffix, root.path + "/" + composed + suffix), 0)
        }
        let instance = UUID()
        let first = run(root, instance)
        let listed = try XCTUnwrap(first.candidates.first)
        XCTAssertTrue(listed.relativePath.utf8.elementsEqual(composed.utf8), "precondition: the walk lists NFC bytes")
        XCTAssertEqual(first.rows.first?.subjects, ["Alpha"])

        try companion(for: identity, subjects: ["Alpha", "Edited"])
            .write(to: ExactFileURL.make(root.path + "/" + composed + ".archivesuite.json"))
        let companionEvent = try XCTUnwrap(ReaderCatalogueScan.revise(
            first, root: root, paths: [root.path + "/" + decomposed + ".archivesuite.json"], subtrees: [],
            isCancelled: { false }))
        XCTAssertEqual(companionEvent.rows.first?.subjects, ["Alpha", "Edited"], "the edited companion is read again")
        XCTAssertEqual(companionEvent.rereadPaths.map { Array($0.utf8) }, [Array(composed.utf8)])

        // The PDF itself named in the other form keeps the listed spelling: one row, still read.
        let pdfEvent = try XCTUnwrap(ReaderCatalogueScan.revise(
            companionEvent, root: root, paths: [root.path + "/" + decomposed], subtrees: [], isCancelled: { false }))
        XCTAssertEqual(pdfEvent.rows.count, 1)
        XCTAssertTrue(try XCTUnwrap(pdfEvent.candidates.first).relativePath.utf8.elementsEqual(composed.utf8))
        XCTAssertEqual(pdfEvent.rows.first?.subjects, ["Alpha", "Edited"])
        XCTAssertNotNil(try pdfEvent.snapshot?.facts(at: composed).file.get())
    }

    /// New rows merged into the listed order land where a full pass puts them, however many arrive at once.
    func testARevisionMergesManyNewRowsInListOrder() throws {
        let root = try makeRoot()
        for name in ["B", "D", "F"] { _ = try item("Box/\(name).pdf", subjects: [name], in: root) }
        let instance = UUID()
        let first = run(root, instance)
        for name in ["A", "C", "E", "G", "item 10", "item 9"] { _ = try item("Box/\(name).pdf", subjects: [name], in: root) }
        let revised = try XCTUnwrap(ReaderCatalogueScan.revise(
            first, root: root, paths: [], subtrees: [root.appendingPathComponent("Box").path], isCancelled: { false }))
        let full = run(root, instance)
        XCTAssertEqual(revised.rows.map(\.path), full.rows.map(\.path))
        XCTAssertEqual(revised.rows.map(\.name), ["A.pdf", "B.pdf", "C.pdf", "D.pdf", "E.pdf", "F.pdf", "G.pdf",
                                                  "item 9.pdf", "item 10.pdf"])
    }

    /// A one-companion revision patches the rows it made again rather than replacing the whole list, so the
    /// row index survives and the list hears of those rows alone; additions and removals are patched too.
    func testARevisionPatchesOnlyTheRowsItChanged() async throws {
        let root = try makeRoot()
        let a = try item("Box/A.pdf", subjects: ["Alpha"], in: root)
        _ = try item("Box/B.pdf", subjects: ["Beta"], in: root)
        try plainPDF("Box/C.pdf", in: root)
        let capture = WatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil, catalogueCacheDirectory: nil,
                                     defaults: fixtureDefaults()) { _, handler in
            let watcher = EmittingWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root, markerGUID: UUID(), catalogueInstance: UUID())
        try await waitUntil { library.phase.isSettled && library.files.count == 3 }
        let walks = library.rootScanStartsForTesting
        _ = library.takeChange()
        func path(_ name: String) throws -> String { try XCTUnwrap(library.files.first { $0.name == name }).path }
        let aPath = try path("A.pdf"), bPath = try path("B.pdf")

        try companion(for: a, subjects: ["Alpha", "Live"]).write(to: companionURL("Box/A.pdf", in: root))
        capture.latest?.emit(CorpusWatchRequest(paths: [companionURL("Box/A.pdf", in: root).path]))
        try await waitUntil { library.files.first?.subjects == ["Alpha", "Live"] }
        let edited = library.takeChange()
        XCTAssertEqual(try XCTUnwrap(edited.rows, "a patch, not the whole library").keys.map(\.string), [aPath])
        XCTAssertNotNil(library.rowIndex, "the row index is kept")

        for name in ["B.pdf", "B.pdf.archivesuite.json"] {
            try FileManager.default.removeItem(at: root.appendingPathComponent("Box/" + name))
        }
        _ = try item("Box/AA.pdf", subjects: ["Added"], in: root)
        capture.latest?.emit(CorpusWatchRequest(paths: [bPath, root.appendingPathComponent("Box/AA.pdf").path]))
        try await waitUntil { library.files.map(\.name) == ["A.pdf", "AA.pdf", "C.pdf"] }
        let moved = library.takeChange()
        XCTAssertEqual(Set(try XCTUnwrap(moved.rows).keys.map(\.string)), [bPath, try path("AA.pdf")])
        let full = run(root, try XCTUnwrap(library.catalogueReader).rootInstanceID)
        XCTAssertEqual(library.files.map(\.path), full.rows.map(\.path))
        XCTAssertEqual(library.files.map(\.subjects), full.rows.map(\.subjects))
        XCTAssertEqual(library.rootScanStartsForTesting, walks, "revisions, not walks")
    }

    /// A save's waiter hears as soon as the revision carrying its paths is published, not when the whole library
    /// next falls idle: here a full pass is queued behind it and held back by the rescan interval.
    func testASavesWaiterIsNotHeldUpByLaterQueuedWork() async throws {
        let root = try makeRoot()
        let a = try item("Box/A.pdf", subjects: ["Alpha"], in: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 3_600, libraryIndexURL: nil, catalogueCacheDirectory: nil,
                                     defaults: fixtureDefaults()) { _, handler in EmittingWatcher(handler: handler) }
        library.start(scope: root, markerGUID: UUID(), catalogueInstance: UUID())
        try await waitUntil { library.phase.isSettled && library.files.count == 1 && library.catalogueSnapshot != nil }
        try companion(for: a, subjects: ["Alpha", "Saved"]).write(to: companionURL("Box/A.pdf", in: root))
        final class Heard: @unchecked Sendable { var subjects: [String]?? }
        let heard = Heard()
        library.reviseCatalogue(relativePaths: [CatalogueRecord.companionFilename(forPDFFilename: "Box/A.pdf")],
                                caughtUp: { heard.subjects = .some(library.files.first?.subjects) })
        library.requestRootRescan(urgent: false)   // queued, and not due for an hour
        try await waitUntil { heard.subjects != nil }
        XCTAssertEqual(heard.subjects, .some(["Alpha", "Saved"]), "the waiter sees the revised list")
    }

    func testPlainFirstEditJoinsCatalogueAndUndoPreservesPDFBytes() async throws {
        let root = try makeRoot()
        _ = try RootMarker.ensure(at: root, kind: .reader, name: "Scratch")
        _ = try item("Paired.pdf", subjects: ["Existing"], in: root)
        _ = try plainPDF("Plain.pdf", in: root)
        _ = try plainPDF("Untouched.pdf", in: root)
        func hashes() throws -> [SHA256.Digest] {
            try ["Paired.pdf", "Plain.pdf", "Untouched.pdf"].map {
                try SHA256.hash(data: Data(contentsOf: root.appendingPathComponent($0)))
            }
        }
        let before = try hashes()
        let plain = companionURL("Plain.pdf", in: root)
        let untouched = companionURL("Untouched.pdf", in: root)
        let defaults = fixtureDefaults()
        let model = NavigationModel(defaults: defaults, indexer: ContentIndexer(url: scratch.appendingPathComponent("plain.sqlite")),
                                    thumbnailer: nil)
        XCTAssertNil(model.rootStore.setRoot(root))
        model.setCatalogueMode(true)
        try await waitUntil { model.library.phase.isSettled && model.library.files.count == 3 }
        let path = try XCTUnwrap(model.library.files.first { $0.name == "Plain.pdf" }).path
        XCTAssertEqual(model.library.files.first { $0.name == "Paired.pdf" }?.subjects, ["Existing"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: untouched.path))

        model.applyEdit(.addSubject("Research"), paths: [path])
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(model.library.files.first { $0.path == path }?.subjects, ["Research"])
        let stored = try CatalogueRecord(json: Data(contentsOf: plain))
        XCTAssertEqual(stored.sourcePDFSHA256, Data(before[1]))
        XCTAssertEqual(try hashes(), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: untouched.path))

        model.reverseCatalogueEdit(redo: false)
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(model.library.files.first { $0.path == path }?.subjects, [])
        model.reverseCatalogueEdit(redo: true)
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(model.library.files.first { $0.path == path }?.subjects, ["Research"])
        XCTAssertEqual(try hashes(), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: untouched.path))
    }

    func testPlainContainerEditEstablishesOnlyTheSelectedCompanion() async throws {
        let root = try makeRoot()
        _ = try RootMarker.ensure(at: root, kind: .reader, name: "Scratch")
        _ = try plainPDF("Selected.pdf", in: root)
        _ = try plainPDF("Untouched.pdf", in: root)
        let pdf = root.appendingPathComponent("Selected.pdf")
        let before = try SHA256.hash(data: Data(contentsOf: pdf))
        let model = NavigationModel(defaults: fixtureDefaults(),
                                    indexer: ContentIndexer(url: scratch.appendingPathComponent("container-index.sqlite")),
                                    thumbnailer: nil)
        XCTAssertNil(model.rootStore.setRoot(root))
        model.setCatalogueMode(true)
        try await waitUntil {
            model.library.phase.isSettled && model.library.files.count == 2
                && model.containerCatalog.rootPath == model.containerTree?.path
        }
        let selected = try XCTUnwrap(model.library.files.first { $0.name == "Selected.pdf" })
        let companion = companionURL("Selected.pdf", in: root)
        model.setContainerFieldForSelection(.container, "Box 14", paths: [selected.path])
        try await waitUntil {
            !model.containerEditSaving && !model.catalogueEditSaving
                && FileManager.default.fileExists(atPath: companion.path)
        }
        let record = try CatalogueRecord(json: Data(contentsOf: companion))
        XCTAssertEqual(record.sourcePDFSHA256, Data(before))
        XCTAssertEqual(try SHA256.hash(data: Data(contentsOf: pdf)), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: companionURL("Untouched.pdf", in: root).path))
    }

    func testPlainCandidateRefusesChangedPDFOrOccupiedCompanionAndManualReviewMintsOnlyItsInput() throws {
        let root = try makeRoot()
        _ = try plainPDF("Occupied.pdf", in: root)
        _ = try plainPDF("Replaced.pdf", in: root)
        _ = try plainPDF("Reviewed.pdf", in: root)
        _ = try plainPDF("Untouched.pdf", in: root)
        let scan = run(root, UUID())
        let snapshot = try XCTUnwrap(scan.snapshot)
        let reader = try XCTUnwrap(scan.reader)
        let writer = CatalogueWriter(reader: reader)
        let occupied = try snapshot.editableFacts(at: "Occupied.pdf").file.get()
        let occupiedURL = companionURL("Occupied.pdf", in: root)
        let obstruction = Data("already here".utf8)
        try obstruction.write(to: occupiedURL)
        XCTAssertThrowsError(try writer.initializeCompanion(basedOn: occupied))
        XCTAssertEqual(try Data(contentsOf: occupiedURL), obstruction)
        let replaced = try snapshot.editableFacts(at: "Replaced.pdf").file.get()
        let pdf = root.appendingPathComponent("Replaced.pdf")
        try FileManager.default.moveItem(at: pdf, to: root.appendingPathComponent("Moved.pdf"))
        _ = try plainPDF("Replaced.pdf", in: root)
        XCTAssertThrowsError(try writer.initializeCompanion(basedOn: replaced))
        XCTAssertFalse(FileManager.default.fileExists(atPath: companionURL("Replaced.pdf", in: root).path))

        let reviewedURL = root.appendingPathComponent("Reviewed.pdf")
        let before = try SHA256.hash(data: Data(contentsOf: reviewedURL))
        let draft = try ReaderManualReviewIntake.make(root: root, inventory: .init(used: ["Reviewed.pdf"], skipped: []),
                                                      reader: reader)
        let stamp = try XCTUnwrap(draft.sources.first?.catalogue)
        let bound = try reader.discover().facts(at: "Reviewed.pdf").file.get().pair.record
        XCTAssertEqual(bound.fileID, stamp.fileID)
        XCTAssertEqual(bound.sourcePDFSHA256, Data(before))
        XCTAssertEqual(try SHA256.hash(data: Data(contentsOf: reviewedURL)), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: companionURL("Untouched.pdf", in: root).path))
        try Data("changed".utf8).write(to: reviewedURL)
        XCTAssertThrowsError(try reader.discover().facts(at: "Reviewed.pdf").file.get())
    }

    /// The second of two quick edits to one field goes in the moment the first save reports done, and must be
    /// based on what the first wrote, not refused as a conflict with it.
    func testABackToBackEditOfOneFieldBuildsOnTheFirst() async throws {
        let root = try makeRoot()
        _ = try RootMarker.ensure(at: root, kind: .reader, name: "Scratch")
        _ = try item("Box/A.pdf", subjects: ["Alpha"], in: root)
        let defaults = fixtureDefaults()
        let model = NavigationModel(defaults: defaults, indexer: ContentIndexer(url: scratch.appendingPathComponent("index.sqlite")),
                                    thumbnailer: nil)
        XCTAssertNil(model.rootStore.setRoot(root))
        let key = try XCTUnwrap(ReaderRootIdentity.legacyCatalogueKey(for: root))
        defaults.set(UUID().uuidString, forKey: key)
        defaults.set(true, forKey: key + ".enabled")
        model.startLibrary(root)
        try await waitUntil {
            model.library.usesCatalogue && model.catalogueReader != nil && model.library.phase.isSettled
                && model.library.files.first?.isCatalogue == true
        }
        let path = try XCTUnwrap(model.library.files.first).path
        final class Second: @unchecked Sendable { var started = false }
        let second = Second()
        let observation = model.$catalogueEditSaving.dropFirst().filter { !$0 }.first().sink { _ in
            Task { @MainActor in
                model.applyEdit(.addSubject("Beta"), paths: [path])
                second.started = true
            }
        }
        defer { observation.cancel() }
        model.applyEdit(.addSubject("Gamma"), paths: [path])
        try await waitUntil { second.started && !model.catalogueEditSaving }
        XCTAssertEqual(model.library.files.first?.subjects, ["Alpha", "Gamma", "Beta"])
        XCTAssertEqual(model.catalogueEditFailures, [])
    }

    func testRetrySavesOnlyTheCatalogueRecordThatWasBusy() async throws {
        let root = try makeRoot()
        _ = try RootMarker.ensure(at: root, kind: .reader, name: "Scratch")
        _ = try item("Open/A.pdf", subjects: ["Alpha"], in: root)
        _ = try item("Busy/B.pdf", subjects: ["Beta"], in: root)
        let defaults = fixtureDefaults()
        let model = NavigationModel(defaults: defaults, indexer: ContentIndexer(url: scratch.appendingPathComponent("retry-index.sqlite")),
                                    thumbnailer: nil)
        XCTAssertNil(model.rootStore.setRoot(root))
        let key = try XCTUnwrap(ReaderRootIdentity.legacyCatalogueKey(for: root))
        defaults.set(UUID().uuidString, forKey: key)
        defaults.set(true, forKey: key + ".enabled")
        model.startLibrary(root)
        try await waitUntil {
            model.library.usesCatalogue && model.catalogueReader != nil && model.library.phase.isSettled
                && model.library.files.count == 2
        }
        let busy = open(root.appendingPathComponent("Busy").path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(busy, 0)
        defer { close(busy) }
        XCTAssertEqual(flock(busy, LOCK_EX | LOCK_NB), 0)
        model.applyEdit(.addSubject("Edited"), paths: model.library.files.map(\.path))
        try await waitUntil(timeout: 12) { !model.catalogueEditSaving }
        let retry = try XCTUnwrap(model.batchRetry)
        XCTAssertEqual(model.catalogueLastSaveChanged, 1)
        XCTAssertEqual(model.library.files.first(where: { $0.name == "A.pdf" })?.subjects, ["Alpha", "Edited"])
        XCTAssertEqual(model.library.files.first(where: { $0.name == "B.pdf" })?.subjects, ["Beta"])
        XCTAssertEqual(flock(busy, LOCK_UN), 0)
        retry()
        try await waitUntil { !model.catalogueEditSaving }
        XCTAssertEqual(model.catalogueLastSaveChanged, 1)
        XCTAssertEqual(model.library.files.first(where: { $0.name == "B.pdf" })?.subjects, ["Beta", "Edited"])
        XCTAssertNil(model.batchRetry)
    }

    // MARK: - At size

    /// A thousand catalogued PDFs: a revision for one changed companion must cost a small part of a pass.
    /// Measured, and asserted only loosely, since unattended sessions run at a throttled priority.
    func testARevisionAtAThousandFilesCostsAFractionOfAPass() throws {
        let root = try makeRoot()
        var items: [Identity] = []
        for index in 0..<1_000 {
            let path = "Box \(index / 100)/Item \(index).pdf"
            items.append(try index.isMultiple(of: 4) ? item(path, subjects: ["S\(index)"], in: root) : plainPDF(path, in: root))
        }
        let instance = UUID()
        let (cold, coldSeconds) = timed { run(root, instance) }
        let (_, warmSeconds) = timed {
            ReaderCatalogueScan.run(root: root, instance: instance, memory: cold.snapshot?.memory,
                                    isCancelled: { false }, onProgress: { _ in })
        }
        try companion(for: items[0], subjects: ["Changed"]).write(to: companionURL("Box 0/Item 0.pdf", in: root))
        let (revised, reviseSeconds) = timed {
            ReaderCatalogueScan.revise(cold, root: root,
                                       paths: [companionURL("Box 0/Item 0.pdf", in: root).path], subtrees: [],
                                       isCancelled: { false })
        }
        print("W49 catalogue rows=\(cold.rows.count) cold pass \(ms(coldSeconds)), pass with memory \(ms(warmSeconds)), "
              + "revision of one companion \(ms(reviseSeconds))")
        XCTAssertEqual(revised?.rows.first { $0.name == "Item 0.pdf" }?.subjects, ["Changed"])
        XCTAssertLessThan(reviseSeconds, coldSeconds, "a one-file revision is cheaper than reading every file")
        XCTAssertLessThan(warmSeconds, coldSeconds, "unchanged files are not parsed again")
    }

    // MARK: - Fixtures

    private struct Identity {
        let pdf: CataloguePDFIdentity
        let document = UUID()
        let page = UUID()
    }

    private func makeRoot() throws -> URL {
        let root = scratch.appendingPathComponent("root-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func run(_ root: URL, _ instance: UUID) -> ReaderCatalogueScan {
        ReaderCatalogueScan.run(root: root, instance: instance, isCancelled: { false }, onProgress: { _ in })
    }

    @discardableResult
    private func item(_ path: String, subjects: [String], in root: URL) throws -> Identity {
        let identity = Identity(pdf: CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID()))
        try writePDF(path, identity: identity.pdf, in: root)
        try companion(for: identity, subjects: subjects).write(to: companionURL(path, in: root))
        return identity
    }

    /// A PDF whose single page belongs to `owner`'s document, which holds the fields.
    private func member(_ path: String, owner: Identity, in root: URL) throws {
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        try writePDF(path, identity: identity, in: root)
        try Data("""
            {"schema":1,"fileID":"\(identity.fileID)","contentRevision":"\(identity.contentRevision)","revision":"\(UUID())",
             "parents":[],"pages":[{"id":"\(UUID())","physicalIndex":0,"documentID":"\(owner.document)","role":"searchable"}],
             "documents":[{"id":"\(owner.document)","ownerFileID":"\(owner.pdf.fileID)"}],"fileFields":{}}
            """.utf8).write(to: companionURL(path, in: root))
    }

    @discardableResult
    private func plainPDF(_ path: String, in root: URL) throws -> Identity {
        try writePDF(path, identity: nil, in: root)
        return Identity(pdf: CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID()))
    }

    private func companion(for identity: Identity, subjects: [String]) throws -> Data {
        let values = try String(decoding: JSONSerialization.data(withJSONObject: subjects), as: UTF8.self)
        return Data("""
            {"schema":1,"fileID":"\(identity.pdf.fileID)","contentRevision":"\(identity.pdf.contentRevision)",
             "revision":"\(UUID())","parents":[],
             "pages":[{"id":"\(identity.page)","physicalIndex":0,"documentID":"\(identity.document)","role":"searchable"}],
             "documents":[{"id":"\(identity.document)","ownerFileID":"\(identity.pdf.fileID)","fields":{
               "subjects":{"state":"value","value":\(values),"fieldRevision":"\(UUID())","origin":"user"}}}],
             "fileFields":{}}
            """.utf8)
    }

    private func companionURL(_ path: String, in root: URL) -> URL {
        root.appendingPathComponent(path + ".archivesuite.json")
    }

    private func writePDF(_ path: String, identity: CataloguePDFIdentity?, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let packet = Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"></rdf:RDF></x:xmpmeta>
            """.utf8)
        var bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        if let identity { pdf.addDocumentMetadata(try XCTUnwrap(identity.adding(to: packet)) as CFData) }
        pdf.beginPDFPage(nil)
        pdf.fill(bounds.insetBy(dx: 10, dy: 10))
        pdf.endPDFPage()
        pdf.closePDF()
    }

    /// A two-page PDF shaped like the Round 6 batch's: a scan page, then the Processor's page-2 header and text.
    private func writeProcessedPDF(_ url: URL, identity: CataloguePDFIdentity) throws {
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        let packet = Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"></rdf:RDF></x:xmpmeta>
            """.utf8)
        pdf.addDocumentMetadata(try XCTUnwrap(identity.adding(to: packet)) as CFData)
        pdf.beginPDFPage(nil); pdf.fill(bounds.insetBy(dx: 50, dy: 50)); pdf.endPDFPage()
        pdf.beginPDFPage(nil)
        let lines = ["Extracted text.", "006.jpg",
                     "LightOnOCR-3 4B, 8-bit (this Mac) \u{00B7} prithivMLmods/LightOnOCR-3-4B-MLX/8bit \u{00B7} 16 December 2026",
                     "Classification: Continuation", "Image straightened: 1.56 degrees clockwise", "",
                     "to unconventional problems will not be adequate."]
        let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        for (i, text) in lines.enumerated() where !text.isEmpty {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            pdf.textPosition = CGPoint(x: 40, y: 740 - CGFloat(i) * 14)
            CTLineDraw(line, pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
    }

    private func timed<T>(_ body: () throws -> T) rethrows -> (T, Double) {
        let start = DispatchTime.now().uptimeNanoseconds
        let value = try body()
        return (value, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
    }

    private func ms(_ seconds: Double) -> String { String(format: "%.1f ms", seconds * 1000) }

    private func waitUntil(timeout: TimeInterval = 20, _ predicate: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("condition did not become true within \(timeout)s")
    }
}

private final class EmittingWatcher: CorpusWatching, @unchecked Sendable {
    let handler: CorpusWatcher.Handler
    init(handler: @escaping CorpusWatcher.Handler) { self.handler = handler }
    func start() -> CorpusWatcherStartResult { .started }
    func stop() {}
    func flushSync() -> Bool { true }
    func emit(_ request: CorpusWatchRequest) { handler(request) }
}

private final class WatcherCapture: @unchecked Sendable { var latest: EmittingWatcher? }
