import XCTest
import CoreServices
import ArchiveCore
@testable import ArchiveReader

final class CorpusWatchRequestTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/fsev-root", isDirectory: true)
    private func flag(_ value: Int) -> FSEventStreamEventFlags { FSEventStreamEventFlags(value) }

    func testSemanticItemFlagsNeverDecideWhatHappened() {
        let path = root.appendingPathComponent("changed.pdf").path
        let lied = flag(kFSEventStreamEventFlagItemRenamed)
            | flag(kFSEventStreamEventFlagItemModified)
            | flag(kFSEventStreamEventFlagItemXattrMod)

        let request = CorpusWatchRequest.reduce(root: root, paths: [path], flags: [lied])

        XCTAssertEqual(request.paths, [path], "unioned flags mean only: re-stat and re-read this path")
        XCTAssertFalse(request.fullRescan)
    }

    func testOwnEventsAndMeasuredAtomicSiblingsAreSkippedPrecisely() {
        let own = root.appendingPathComponent("ours.pdf").path
        let temp = root.appendingPathComponent("a.txt.sb-858602c2-RXb79N").path
        let ordinary = root.appendingPathComponent("research.sb-notes.pdf").path
        let request = CorpusWatchRequest.reduce(
            root: root,
            paths: [own, temp, ordinary],
            flags: [flag(kFSEventStreamEventFlagOwnEvent), 0, 0]
        )

        XCTAssertEqual(request.paths, [ordinary])
        XCTAssertTrue(CorpusWatchRequest.isAtomicWriteTemporarySibling(temp))
        XCTAssertFalse(CorpusWatchRequest.isAtomicWriteTemporarySibling(ordinary),
                       "a broad `.sb-` substring test would hide a legitimate corpus filename")
    }

    func testExternalContainerEventsRequestAMetadataRefreshWithoutFileDiscovery() {
        let path = root.path + "/box/.archivesuite/containers.json"
        let own = flag(kFSEventStreamEventFlagOwnEvent)
        let request = CorpusWatchRequest.reduce(root: root, paths: [path], flags: [0])
        XCTAssertEqual(request, CorpusWatchRequest(containersChanged: true))
        XCTAssertFalse(request.isEmpty)
        XCTAssertTrue(CorpusWatchRequest.reduce(root: root, paths: [path], flags: [own]).isEmpty)
        XCTAssertTrue(CorpusWatchRequest.reduce(root: root, paths: [path + ".sb-858602c2-RXb79N"], flags: [0]).isEmpty)
        XCTAssertTrue(CorpusWatchRequest.reduce(root: URL(fileURLWithPath: "/"),
            paths: ["/.archivesuite/containers.json"], flags: [0]).containersChanged)
        var merged = CorpusWatchRequest(paths: [root.path + "/memo.pdf"])
        merged.merge(request)
        XCTAssertTrue(merged.containersChanged)
        XCTAssertEqual(merged.paths.count, 1)
    }

    func testMustScanSubDirsCompactsDescendantsAndSupersedesExactPaths() {
        let box = root.appendingPathComponent("Box").path
        let child = root.appendingPathComponent("Box/Nested").path
        let leaf = root.appendingPathComponent("Box/Nested/leaf.pdf").path
        let request = CorpusWatchRequest.reduce(
            root: root,
            paths: [box, child, leaf],
            flags: [flag(kFSEventStreamEventFlagMustScanSubDirs),
                    flag(kFSEventStreamEventFlagMustScanSubDirs), 0]
        )

        XCTAssertEqual(request.subtrees, [box])
        XCTAssertTrue(request.paths.isEmpty)
    }

    func testRecoveryFlagsOverrideOwnEventSuppression() {
        let own = flag(kFSEventStreamEventFlagOwnEvent)
        let subtree = CorpusWatchRequest.reduce(
            root: root, paths: [root.appendingPathComponent("Box").path],
            flags: [own | flag(kFSEventStreamEventFlagMustScanSubDirs)]
        )
        XCTAssertEqual(subtree.subtrees, [root.appendingPathComponent("Box").path],
                       "a dropped/coalesced range can contain external work even if OwnEvent is unioned")

        let wrapped = CorpusWatchRequest.reduce(
            root: root, paths: [root.path],
            flags: [own | flag(kFSEventStreamEventFlagEventIdsWrapped)]
        )
        XCTAssertTrue(wrapped.fullRescan)

        let moved = CorpusWatchRequest.reduce(
            root: root, paths: [root.path],
            flags: [own | flag(kFSEventStreamEventFlagRootChanged)]
        )
        XCTAssertTrue(moved.reResolveRoot)

        let movedAndDropped = CorpusWatchRequest.reduce(
            root: root, paths: ["/"],
            flags: [flag(kFSEventStreamEventFlagRootChanged)
                    | flag(kFSEventStreamEventFlagUserDropped)]
        )
        XCTAssertEqual(movedAndDropped, CorpusWatchRequest(reResolveRoot: true),
                       "bookmark re-resolution must outrank a recovery walk of the obsolete path")
    }

    func testDroppedAndHistorySentinelsIgnoreTheirPathAndRecoverTheWholeRoot() {
        let own = flag(kFSEventStreamEventFlagOwnEvent)
        let dropped = CorpusWatchRequest.reduce(
            root: root,
            paths: ["/"],
            flags: [own | flag(kFSEventStreamEventFlagUserDropped)]
        )
        XCTAssertTrue(dropped.fullRescan,
                      "the SDK permits `/` for a dropped-event sentinel and requires every watched directory")

        let history = CorpusWatchRequest.reduce(
            root: root,
            paths: ["/this/path/is/documented-as-meaningless"],
            flags: [flag(kFSEventStreamEventFlagHistoryDone)]
        )
        XCTAssertTrue(history.fullRescan,
                      "HistoryDone explicitly has no meaningful path; containment must not discard it")
    }

    func testOutsideRootPathsAreNeverRead() {
        let request = CorpusWatchRequest.reduce(root: root,
                                                paths: ["/tmp/not-the-granted-root/private.pdf"],
                                                flags: [0])
        XCTAssertTrue(request.isEmpty)
    }

    func testCanonicalEquivalentEventPathsRemainByteDistinct() {
        let composed = root.path + "/caf\u{e9}.pdf"
        let decomposed = root.path + "/cafe\u{301}.pdf"
        XCTAssertEqual(composed, decomposed, "precondition: ordinary Swift equality collapses them")

        let request = CorpusWatchRequest.reduce(root: root, paths: [composed, decomposed], flags: [0, 0])

        XCTAssertEqual(request.paths.count, 2,
                       "coalescing must retain both filesystem spellings for independent re-reads")
        XCTAssertTrue(request.paths.contains(composed))
        XCTAssertTrue(request.paths.contains(decomposed))
        XCTAssertFalse(CorpusWatchRequest.contains(
            root.path + "/cafe\u{301}/child.pdf", under: root.path + "/caf\u{e9}"
        ), "canonical-equivalent directory names are not the same containment boundary")
        XCTAssertTrue(CorpusWatchRequest.contains("/tmp/archive/file.pdf", under: "/"),
                      "selecting the filesystem root must retain every absolute descendant event")
        // Every component visible: the cursor arithmetic must reconstruct `/Users`, then
        // `/Users/Shared` — a dropped or doubled first separator resolves neither.
        XCTAssertTrue(CorpusWatchEligibility.includes(
            ExactFileURL.make("/Users/Shared/archive-fixture.pdf"),
            under: ExactFileURL.make("/", isDirectory: true)
        ), "root eligibility must not drop or double the first path separator")
        // And the launch walk's `.skipsHiddenFiles` universe still applies to the FIRST component.
        // macOS marks `/tmp` hidden, so an event under it is not eligible even when the root is `/`.
        XCTAssertFalse(CorpusWatchEligibility.includes(
            ExactFileURL.make("/tmp/archive/file.pdf"),
            under: ExactFileURL.make("/", isDirectory: true)
        ), "a hidden first component stays outside the walk's universe, root or not")
    }

    /// Events under a root whose spelling is not its resolved one must still be retained.
    ///
    /// FSEvents `realpath`s the watch root and delivers TARGET-spelled paths whichever spelling the
    /// writer used, so testing them against the caller's spelling of the root dropped every event at
    /// `reduce`'s containment guard: a watcher that reported `.started`, logged no failure, and
    /// delivered no live update at all. `CorpusWatchEligibility` suppressed subtree rescans the same
    /// way. A MID-PATH symlink on purpose — `canonicalRoot` leaves such a root byte-unchanged (its
    /// final component is a real directory), so nothing upstream hides the divergence.
    /// (`W26.symroot-fu1`.)
    func testEventsUnderARootReachedThroughASymlinkAreRetained() throws {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CorpusWatchSymroot-\(UUID().uuidString)", isDirectory: true)
        let real = scratch.appendingPathComponent("real", isDirectory: true)
        let watched = real.appendingPathComponent("corpus", isDirectory: true)
        try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createSymbolicLink(
            at: scratch.appendingPathComponent("link", isDirectory: true), withDestinationURL: real)

        let linkedRoot = scratch.appendingPathComponent("link", isDirectory: true)
            .appendingPathComponent("corpus", isDirectory: true)
        XCTAssertNotEqual(linkedRoot.path, watched.path,
                          "precondition: the fixture's two spellings really differ")

        // What FSEvents actually delivers: the resolved spelling.
        let delivered = watched.appendingPathComponent("changed.pdf").path
        let request = CorpusWatchRequest.reduce(root: linkedRoot, paths: [delivered],
                                                flags: [flag(kFSEventStreamEventFlagItemXattrMod)])
        XCTAssertEqual(request.paths, [delivered],
                       "a tag write inside the granted root must not be discarded as foreign")

        // The root's own event still reads as the root, so a MustScanSubDirs on it escalates properly
        // rather than being filtered out or mistaken for a descendant subtree.
        let rootEvent = CorpusWatchRequest.reduce(
            root: linkedRoot, paths: [watched.path],
            flags: [flag(kFSEventStreamEventFlagMustScanSubDirs)])
        XCTAssertTrue(rootEvent.fullRescan)
        XCTAssertTrue(rootEvent.subtrees.isEmpty)

        XCTAssertTrue(CorpusWatchEligibility.includes(ExactFileURL.make(delivered),
                                                      under: linkedRoot),
                      "and the eligibility gate must agree, or subtree rescans stay suppressed")
    }
}

@MainActor
final class CorpusWatcherLibraryTests: XCTestCase {
    private func makeRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CorpusWatcherLibraryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    @discardableResult
    private func makeFile(_ relative: String, tags: [String], root: URL) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: url)
        try (URL(fileURLWithPath: url.path) as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
        return url
    }

    private func waitUntil(timeout: TimeInterval = 10,
                           _ predicate: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("condition did not become true within \(timeout)s")
    }

    func testExternalContainerReplacementAndRemovalReachTheOpenReader() async throws {
        let root = try makeRoot()
        let pdf = try makeFile("papers/memo.pdf", tags: ["Unread"], root: root)
        let folder = pdf.deletingLastPathComponent().resolvingSymlinksInPath()
        let stage = try makeRoot().resolvingSymlinksInPath()
        try ContainerFileStore.write(
            ContainerFile(directory: ContainerFieldSet([.container: ContainerValue("Box 51", source: .user)])),
            directory: folder, expecting: nil)
        try ContainerFileStore.write(
            ContainerFile(directory: ContainerFieldSet([.container: ContainerValue("Box 52", source: .user)])),
            directory: stage, expecting: nil)
        let liveMetadata = ContainerFileStore.containerFileURL(in: folder)
        let stagedMetadata = ContainerFileStore.containerFileURL(in: stage)
        let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: root),
                                    indexer: ContentIndexer(url: stage.appendingPathComponent("index.sqlite3")))
        try await waitUntil {
            model.library.phase.isSettled && model.containerRow(for: pdf.path)?.facets[.container] == "Box 51"
        }
        XCTAssertTrue(model.library.flushWatcherForTesting())
        let previousRevision = model.library.containersRevision

        func move(_ source: URL, to target: URL) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/mv")
            process.arguments = ["-f", source.path, target.path]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            XCTAssertTrue(model.library.flushWatcherForTesting())
        }
        try move(stagedMetadata, to: liveMetadata)
        try await waitUntil {
            model.library.containersRevision > previousRevision
                && model.containerRow(for: pdf.path)?.facets[.container] == "Box 52"
        }

        try move(liveMetadata, to: stagedMetadata)
        try await waitUntil { model.containerRow(for: pdf.path)?.facets[.container] == nil }
        XCTAssertEqual(model.library.files.map(\.path), [pdf.path])
        await model.indexer.closeForTesting()
    }

    /// W49.reader-mirror-followups: a catalogue companion the watcher reports counts at once in tags mode, once each,
    /// and a removed one stops counting; one the full walk would skip (inside a hidden folder) is not counted.
    func testTheWatcherKeepsTheCatalogueCompanionCountCurrent() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let first = try makeFile("a.pdf.archivesuite.json", tags: [], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }
        XCTAssertEqual(library.catalogueCompanionsSeen, 1)
        func seen(_ urls: URL...) {
            library.receiveWatchRequestForTesting(CorpusWatchRequest(paths: CorpusWatchPathSet(urls.map(\.path))))
        }

        let filed = try makeFile("b.pdf.archivesuite.json", tags: [], root: root)
        let hidden = try makeFile(".hidden/c.pdf.archivesuite.json", tags: [], root: root)
        seen(filed, hidden, first)
        try await waitUntil { library.catalogueCompanionsSeen != 1 }
        XCTAssertEqual(library.catalogueCompanionsSeen, 2, "the new one counts once; the hidden one not at all")

        try FileManager.default.removeItem(at: first)
        seen(first, filed)
        try await waitUntil { library.catalogueCompanionsSeen != 2 }
        XCTAssertEqual(library.catalogueCompanionsSeen, 1)

        try makeFile("sub/d.pdf.archivesuite.json", tags: [], root: root)
        library.receiveWatchRequestForTesting(CorpusWatchRequest(
            subtrees: CorpusWatchPathSet([root.appendingPathComponent("sub").path])))
        try await waitUntil { library.catalogueCompanionsSeen != 1 }
        XCTAssertEqual(library.catalogueCompanionsSeen, 2)

        // A removed folder takes its companions with it.
        let sub = root.appendingPathComponent("sub")
        try FileManager.default.removeItem(at: sub)
        seen(sub)
        try await waitUntil { library.catalogueCompanionsSeen != 2 }
        XCTAssertEqual(library.catalogueCompanionsSeen, 1)
    }

    func testCompanionFoldersClearByAncestor() {
        let cleared: Set<String> = ["/r/a"]
        XCTAssertTrue(ArchiveLibrary.isAtOrUnder("/r/a", anyOf: cleared))
        XCTAssertTrue(ArchiveLibrary.isAtOrUnder("/r/a/b/c", anyOf: cleared))
        XCTAssertFalse(ArchiveLibrary.isAtOrUnder("/r/ab", anyOf: cleared))
        XCTAssertFalse(ArchiveLibrary.isAtOrUnder("/r", anyOf: cleared))
        XCTAssertEqual(ArchiveLibrary.splitCompanionPath("/r/a/x.pdf.archivesuite.json")?.folder, "/r/a")
    }

    func testAThirdPartyPathReadUpdatesTheRowWithoutAFullWalk() async throws {
        let root = try makeRoot()
        let file = try makeFile("changed.pdf", tags: ["Unread"], root: root)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }
        let scansBefore = library.rootScanStartsForTesting

        // A fresh URL simulates Finder/Processor changing only the tag xattr.
        try (URL(fileURLWithPath: file.path) as NSURL)
            .setResourceValue(["Read", "Subject/External"], forKey: .tagNamesKey)
        capture.latest?.emit(CorpusWatchRequest(paths: [file.path]))

        try await waitUntil {
            library.files.first?.readState == .read
                && library.files.first?.subjects == ["Subject/External"]
        }
        XCTAssertEqual(library.rootScanStartsForTesting, scansBefore,
                       "an ordinary file event is one stat/tag read, not a full-corpus walk")
    }

    func testComposedFilenameEventKeepsItsExactFilesystemSpellingThroughLiveRead() async throws {
        let root = try makeRoot()
        // Create with the COMPOSED spelling, then adopt whatever the volume actually stored — this
        // boot volume writes the decomposed form. Emitting the test's own composed spelling instead
        // would feed the library an event FSEvents can never deliver (both the walk and the callback
        // report the same on-disk bytes), and the row it added would be a SECOND row for one file.
        try Data("fixture".utf8).write(to: ExactFileURL.make(root.path + "/caf\u{e9}.pdf"))
        let onDisk = try XCTUnwrap(FileManager.default
            .contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        let path = fileSystemPath(onDisk)
        let file = ExactFileURL.make(path)
        try (file as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0, libraryIndexURL: nil) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }
        // BYTES, not `String ==`. Swift string equality is canonical, so comparing the spellings as
        // strings passes for an NFC/NFD mismatch — the exact failure this test exists to catch.
        XCTAssertEqual(library.files.first.map { Array(fileSystemPath($0.url).utf8) },
                       Array(path.utf8),
                       "precondition: launch discovery retained the on-disk spelling byte-for-byte")

        try (ExactFileURL.make(path) as NSURL).setResourceValue(["Read", "Subject/Exact"],
                                                                forKey: .tagNamesKey)
        let request = CorpusWatchRequest.reduce(root: root, paths: [path], flags: [0])
        XCTAssertTrue(request.paths.contains(path), "the exact callback path survives reduction")
        capture.latest?.emit(request)

        try await waitUntil {
            library.files.first?.readState == .read
                && library.files.first?.subjects == ["Subject/Exact"]
        }
        XCTAssertEqual(library.files.count, 1,
                       "the live read must UPDATE the discovered row, never add a lookalike beside it")
        XCTAssertEqual(library.files.first.map { Array(fileSystemPath($0.url).utf8) },
                       Array(path.utf8),
                       "live inspection must update the exact row, not an NFC/NFD lookalike")
    }

    private func fileSystemPath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { $0.map(String.init(cString:)) ?? url.path }
    }

    func testMustScanSubDirsReplacesOnlyThatSubtree() async throws {
        let root = try makeRoot()
        try makeFile("outside.pdf", tags: ["Read"], root: root)
        let old = try makeFile("Box/old.pdf", tags: ["Unread"], root: root)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        try FileManager.default.removeItem(at: old)
        try makeFile("Box/new.pdf", tags: ["Read", "Subject/New"], root: root)
        capture.latest?.emit(CorpusWatchRequest(subtrees: [root.appendingPathComponent("Box").path]))

        try await waitUntil {
            Set(library.files.map(\.url.lastPathComponent)) == ["new.pdf", "outside.pdf"]
        }
        XCTAssertTrue(library.phase.isSettled, "a clean subtree replacement preserves full-scan authority")
    }

    func testDirectoryReplacedByTrackedFileRemovesPhantomDescendants() async throws {
        let root = try makeRoot()
        try makeFile("outside.pdf", tags: ["Read"], root: root)
        let old = try makeFile("Box/old.pdf", tags: ["Unread"], root: root)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        try FileManager.default.removeItem(at: old.deletingLastPathComponent())
        let replacement = try makeFile("Box", tags: ["Read", "Subject/Replacement"], root: root)
        capture.latest?.emit(CorpusWatchRequest(paths: [replacement.path]))

        try await waitUntil {
            Set(library.files.map(\.url.lastPathComponent)) == ["Box", "outside.pdf"]
        }
        XCTAssertFalse(library.files.contains { $0.name == "old.pdf" },
                       "a positive non-directory re-stat authoritatively clears the old subtree")
    }

    func testDirectEventsCannotAddHiddenOrPackageDescendantRows() async throws {
        let root = try makeRoot()
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        let hidden = try makeFile(".hidden.pdf", tags: ["Unread"], root: root)
        let packaged = try makeFile("Bundle.rtfd/inside.pdf", tags: ["Read"], root: root)
        capture.latest?.emit(CorpusWatchRequest(paths: [hidden.path, packaged.path]))

        try await waitUntil { library.phase.isSettled && library.rootScanStartsForTesting >= 2 }
        XCTAssertTrue(library.files.isEmpty,
                      "live path reads must preserve skipsHiddenFiles/skipsPackageDescendants")
    }

    func testDirectEventCannotExpandADirectorySymlinkOutsideTheRoot() async throws {
        let root = try makeRoot()
        let outside = try makeRoot()
        try makeFile("secret.pdf", tags: ["Unread", "Subject/Outside"], root: outside)
        let link = root.appendingPathComponent("linked-directory")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }
        XCTAssertTrue(library.files.isEmpty, "the launch walk must not descend a directory symlink")

        capture.latest?.emit(CorpusWatchRequest(paths: [link.path]))
        try await waitUntil {
            !library.files.isEmpty || library.rootScanStartsForTesting == 2
        }

        XCTAssertTrue(library.files.isEmpty,
                      "a direct event must preserve the launch walk's no-directory-symlink universe")
        XCTAssertEqual(library.rootScanStartsForTesting, 2,
                       "the empty-denominator proof rewalks root instead of following the link")
    }

    func testAnEmptyLiveResultRewalksBeforePublishingAnEmptyDenominator() async throws {
        let root = try makeRoot()
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }
        guard case .settled(_, scanned: 0) = library.phase else {
            return XCTFail("fixture starts genuinely empty")
        }

        let untracked = try makeFile("ordinary.pdf", tags: ["Subject/Only"], root: root)
        capture.latest?.emit(CorpusWatchRequest(paths: [untracked.path]))

        try await waitUntil { library.phase.isSettled && library.rootScanStartsForTesting == 2 }
        guard case let .settled(_, scanned) = library.phase else { return XCTFail("expected settled") }
        XCTAssertEqual(scanned, 1,
                       "path-local changes must not leave the UI claiming a now-nonempty folder is empty")
    }

    func testRootRecoveryFlagsReResolveTheBookmarkOwnerBeforeWalking() async throws {
        let rootA = try makeRoot()
        let rootB = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: rootA)
        try makeFile("b.pdf", tags: ["Read"], root: rootB)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        var resolutions = 0
        library.setRootResolver {
            resolutions += 1
            return ResolvedLibraryRoot(url: rootB, markerGUID: nil)
        }
        library.start(scope: rootA)
        try await waitUntil { library.phase.isSettled }

        library.receiveWatchRequestForTesting(CorpusWatchRequest(reResolveRoot: true))
        try await waitUntil { library.phase.isSettled && library.files.first?.name == "b.pdf" }

        XCTAssertEqual(resolutions, 1)
        XCTAssertEqual(library.scopeDescription, rootB.lastPathComponent)
    }

    func testQueuedCallbackFromOldRootCannotAffectReplacementRoot() async throws {
        let rootA = try makeRoot()
        let rootB = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: rootA)
        try makeFile("b.pdf", tags: ["Read"], root: rootB)
        let capture = MockWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = MockCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        library.start(scope: rootA)
        try await waitUntil { library.phase.isSettled }
        let oldWatcher = try XCTUnwrap(capture.latest)

        library.start(scope: rootB)
        try await waitUntil { library.phase.isSettled && library.files.first?.name == "b.pdf" }
        let scansBefore = library.rootScanStartsForTesting
        oldWatcher.emit(CorpusWatchRequest(fullRescan: true))
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(library.rootScanStartsForTesting, scansBefore)
        XCTAssertEqual(library.files.map(\.name), ["b.pdf"])
    }

    func testWatchReadStartedBeforeVerifiedWriteCannotOverwriteIt() async throws {
        let root = try makeRoot()
        let file = try makeFile("changed.pdf", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        let readGeneration = library.beginWatchReadForTesting()
        let staleInspection = CorpusWalker.inspect(file)
        try (URL(fileURLWithPath: file.path) as NSURL)
            .setResourceValue(["Read", "Subject/User"], forKey: .tagNamesKey)
        library.applyVerifiedWrites([
            TagWriteResult(url: file, before: ["Unread"], after: ["Read", "Subject/User"],
                           beforeLabel: nil, afterLabel: nil,
                           inverse: TagDelta(add: ["Unread"], remove: ["Read", "Subject/User"]))
        ])

        library.finishWatchReadForTesting(
            CorpusWatchChangeSet(paths: [CorpusPathChange(url: file, inspection: staleInspection)],
                                 subtrees: []),
            readGeneration: readGeneration
        )

        XCTAssertEqual(library.files.first?.readState, .read)
        XCTAssertEqual(library.files.first?.subjects, ["Subject/User"],
                       "an older external re-read must yield to the newer verified Reader edit")
    }

    func testVerifiedWritePrecedenceStillKeepsFreshExternalContentMetadata() async throws {
        let root = try makeRoot()
        let file = try makeFile("changed.bin", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        let readGeneration = library.beginWatchReadForTesting()
        let freshDate = Date(timeIntervalSince1970: 2_000_000_000)
        let freshEntry = CorpusEntry(url: file, tagNames: ["Unread"], labelNumber: nil,
                                     contentModified: freshDate,
                                     contentTypeIdentifier: "com.adobe.pdf", isDataless: false)
        library.applyVerifiedWrites([
            TagWriteResult(url: file, before: ["Unread"], after: ["Read", "Subject/User"],
                           beforeLabel: nil, afterLabel: nil,
                           inverse: TagDelta(add: ["Unread"], remove: ["Read", "Subject/User"]))
        ])

        library.finishWatchReadForTesting(
            CorpusWatchChangeSet(paths: [CorpusPathChange(url: file,
                                                          inspection: .tracked(freshEntry))],
                                 subtrees: []),
            readGeneration: readGeneration
        )

        XCTAssertEqual(library.files.first?.readState, .read)
        XCTAssertEqual(library.files.first?.subjects, ["Subject/User"])
        XCTAssertEqual(library.files.first?.contentModified, freshDate,
                       "the content index must see the external edit's fresh mtime")
        XCTAssertEqual(library.files.first?.fileType, "PDF",
                       "verified tag precedence must not restore stale content metadata")
    }

    func testSubtreeReadStartedBeforeVerifiedWriteCannotOverwriteIt() async throws {
        let root = try makeRoot()
        let file = try makeFile("Box/changed.pdf", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        let readGeneration = library.beginWatchReadForTesting()
        let box = file.deletingLastPathComponent()
        let stalePass = LibraryScan.pass(root: box)
        try (URL(fileURLWithPath: file.path) as NSURL)
            .setResourceValue(["Read", "Subject/User"], forKey: .tagNamesKey)
        library.applyVerifiedWrites([
            TagWriteResult(url: file, before: ["Unread"], after: ["Read", "Subject/User"],
                           beforeLabel: nil, afterLabel: nil,
                           inverse: TagDelta(add: ["Unread"], remove: ["Read", "Subject/User"]))
        ])

        library.finishWatchReadForTesting(
            CorpusWatchChangeSet(paths: [],
                                 subtrees: [CorpusSubtreeChange(url: box, pass: stalePass)]),
            readGeneration: readGeneration
        )

        XCTAssertEqual(library.files.first?.readState, .read)
        XCTAssertEqual(library.files.first?.subjects, ["Subject/User"])
    }

    func testWatchReadCannotResurrectAVerifiedMembershipRemoval() async throws {
        let root = try makeRoot()
        let file = try makeFile("changed.pdf", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        let readGeneration = library.beginWatchReadForTesting()
        let staleInspection = CorpusWalker.inspect(file)
        try (URL(fileURLWithPath: file.path) as NSURL).setResourceValue([], forKey: .tagNamesKey)
        library.applyVerifiedWrites([
            TagWriteResult(url: file, before: ["Unread"], after: [],
                           beforeLabel: nil, afterLabel: nil,
                           inverse: TagDelta(add: ["Unread"]))
        ])
        XCTAssertTrue(library.files.isEmpty)

        library.finishWatchReadForTesting(
            CorpusWatchChangeSet(paths: [CorpusPathChange(url: file, inspection: staleInspection)],
                                 subtrees: []),
            readGeneration: readGeneration
        )

        XCTAssertTrue(library.files.isEmpty,
                      "an older live read must not resurrect a row the verified write removed")
    }

    func testNewerSerializedLiveReadRetiresVerifiedWriteGuard() async throws {
        let root = try makeRoot()
        let file = try makeFile("changed.pdf", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        try (URL(fileURLWithPath: file.path) as NSURL).setResourceValue(["Read"], forKey: .tagNamesKey)
        library.applyVerifiedWrites([
            TagWriteResult(url: file, before: ["Unread"], after: ["Read"],
                           beforeLabel: nil, afterLabel: nil,
                           inverse: TagDelta(add: ["Unread"], remove: ["Read"]))
        ])
        XCTAssertEqual(library.verifiedWriteCountForTesting, 1)

        let newerRead = library.beginWatchReadForTesting()
        library.finishWatchReadForTesting(
            CorpusWatchChangeSet(paths: [CorpusPathChange(url: file,
                                                          inspection: CorpusWalker.inspect(file))],
                                 subtrees: []),
            readGeneration: newerRead
        )

        XCTAssertEqual(library.files.first?.readState, .read)
        XCTAssertEqual(library.verifiedWriteCountForTesting, 0,
                       "a converged live stream must not retain every Reader edit forever")
    }

    func testBurstQueuesAtMostOneMoreRootWalk() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            MockCorpusWatcher(handler: handler)
        }

        library.start(scope: root)
        // The completion cannot reach this MainActor until the first await, so all three requests are
        // guaranteed to arrive before the launch walk has started — since `W26.fsev-fu1` that walk is
        // waiting for the stream's off-thread `open(2)`, which is why this count is 0 rather than 1.
        // The invariant under test is unchanged: three requests still collapse into ONE queued bit, so
        // the totals below are the launch walk plus exactly one more, never four.
        library.receiveWatchRequestForTesting(CorpusWatchRequest(fullRescan: true))
        library.receiveWatchRequestForTesting(CorpusWatchRequest(fullRescan: true))
        library.receiveWatchRequestForTesting(CorpusWatchRequest(fullRescan: true))
        XCTAssertEqual(library.rootScanStartsForTesting, 0,
                       "the launch walk waits for the stream, so the burst coalesces before it starts")

        try await waitUntil { library.phase.isSettled && library.rootScanStartsForTesting == 2 }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(library.rootScanStartsForTesting, 2,
                       "one active + one queued bit; a burst cannot create an unbounded scan train")
    }

    func testQueuedRecoveryNeverPublishesSettledBeforeItsDelayedWalkStarts() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let library = ArchiveLibrary(minimumRootRescanInterval: 5) { _, handler in
            MockCorpusWatcher(handler: handler)
        }

        library.start(scope: root)
        library.receiveWatchRequestForTesting(CorpusWatchRequest(fullRescan: true))
        try await waitUntil {
            library.files.count == 1 && library.rootScanStartsForTesting == 1
        }

        XCTAssertTrue(library.phase.isScanning)
        XCTAssertFalse(library.phase.isSettled,
                       "absence and content-index pruning stay disabled while recovery is queued")
    }

    func testJournalFailureIsVisibleAndActivationUsesTheStaleFallback() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let attempts = CounterBox()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            attempts.increment()
            return MockCorpusWatcher(startResult: .journalUnavailable, handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }

        XCTAssertEqual(library.liveUpdateFailure, .liveUpdatesUnavailable)
        XCTAssertTrue(library.phase.isSettled,
                      "the just-completed walk is authoritative even though continuous refresh is not")
        XCTAssertTrue(library.discoveryFailure?.detail.contains("five minutes") == true)
        let scansBefore = library.rootScanStartsForTesting

        library.revalidateOnActivation(now: Date.distantFuture, staleAfter: 0)
        try await waitUntil { library.phase.isSettled && library.rootScanStartsForTesting == scansBefore + 1 }
        XCTAssertGreaterThanOrEqual(attempts.value, 2, "activation retries the event channel before falling back")
    }

    func testRecoveredSinceNowStreamStillRunsACatchUpWalkForItsOutage() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let attempts = CounterBox()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let attempt = attempts.increment()
            return MockCorpusWatcher(startResult: attempt == 1 ? .journalUnavailable : .started,
                                     handler: handler)
        }
        library.start(scope: root)
        try await waitUntil { library.phase.isSettled }
        let scansBefore = library.rootScanStartsForTesting

        library.revalidateOnActivation(now: Date(), staleAfter: .infinity)
        try await waitUntil {
            library.phase.isSettled && library.rootScanStartsForTesting == scansBefore + 1
        }

        XCTAssertNil(library.liveUpdateFailure)
        XCTAssertEqual(attempts.value, 2)
    }

    // MARK: - W26.fsev-fu1 — the stream's `open(2)` is not allowed to hold the main thread

    /// The bug itself, pinned at its narrowest: `FSEventStreamCreate` opens the watched root, and until
    /// `W26.fsev-fu1` it did so on the main thread inside `NavigationModel.init()`. A stack sample of a
    /// 9-minute 0%-CPU hang is what found it. Nothing about a *result* is asserted here — only where the
    /// syscall runs, because that is the whole defect.
    func testTheStreamsOpenIsNotPerformedOnTheMainThread() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let capture = BlockingWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = BlockingCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        defer { capture.latest?.release() }

        library.start(scope: root)
        try XCTUnwrap(capture.latest).waitUntilStarting()

        XCTAssertEqual(try XCTUnwrap(capture.latest).startedOnMainThread, false,
                       "FSEventStreamCreate open(2)s the root; on the main thread that is the hang")
    }

    /// The ordering guarantee `W26.fsev` exists for, kept while the main thread stays free.
    ///
    /// Both halves matter and they pull against each other: the walk must not read anything before the
    /// stream is watching (or a change in between is lost for good), yet the main thread must not wait
    /// for the stream's `open`. So the walk is *deferred*, not *waited on* — and because the ordering
    /// held, no catch-up pass is owed.
    func testTheLaunchWalkWaitsForTheStreamWhileTheMainThreadDoesNot() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let capture = BlockingWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = BlockingCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        defer { capture.latest?.release() }

        let before = Date()
        library.start(scope: root)
        let returned = Date().timeIntervalSince(before)
        let watcher = try XCTUnwrap(capture.latest)
        watcher.waitUntilStarting()

        XCTAssertLessThan(returned, 1.0, "start(scope:) returned without waiting on the stream's open")
        XCTAssertEqual(library.rootScanStartsForTesting, 0,
                       "the walk has NOT started: the stream is not watching yet (W26.fsev ordering)")
        XCTAssertTrue(library.phase.isFirstScan, "and the app already has a phase to draw")
        XCTAssertNil(library.liveUpdateFailure, "nothing has failed yet — the open is merely in progress")

        watcher.release()
        try await waitUntil { library.phase.isSettled }

        XCTAssertEqual(library.files.map(\.url.lastPathComponent), ["a.pdf"])
        XCTAssertNil(library.liveUpdateFailure)
        XCTAssertEqual(library.rootScanStartsForTesting, 1,
                       "the ordering held, so no catch-up pass is owed")
        XCTAssertTrue(library.flushWatcherForTesting(), "and the stream really was installed")
    }

    /// A root whose `open` does not come back — an unanswered permission prompt, a stalled network or
    /// cloud mount, a disconnected volume. The deadline is what turns the old silent stall into a drawn
    /// window: discovery goes ahead without live events, and the reason is stated.
    func testAStalledStreamStartStopsHoldingDiscoveryAndSaysWhy() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let capture = BlockingWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0, watcherStartTimeout: 0.2) { _, handler in
            let watcher = BlockingCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        defer { capture.latest?.release() }

        library.start(scope: root)
        let watcher = try XCTUnwrap(capture.latest)
        watcher.waitUntilStarting()
        try await waitUntil { library.liveUpdateFailure == .liveUpdatesStalled }
        try await waitUntil { library.phase.isSettled }

        XCTAssertEqual(library.files.map(\.url.lastPathComponent), ["a.pdf"],
                       "an unanswerable open must not cost the user the list of what IS readable")
        XCTAssertEqual(library.discoveryFailure?.message, "Archive folder is not responding")
        XCTAssertTrue(library.discoveryFailure?.detail.contains("no answer") == true)
        XCTAssertFalse(library.flushWatcherForTesting(), "no stream is installed while it is stalled")
        XCTAssertEqual(library.rootScanStartsForTesting, 1)

        // The start is not abandoned. When it finally returns, the stream is adopted — and because
        // discovery ran without it, `kFSEventStreamEventIdSinceNow` owes exactly one catch-up pass.
        watcher.release()
        try await waitUntil { library.liveUpdateFailure == nil && library.phase.isSettled }
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertTrue(library.flushWatcherForTesting())
        XCTAssertEqual(library.rootScanStartsForTesting, 2,
                       "one catch-up pass for the interval nothing was watching — and only one")
    }

    /// The late answer may be a *failure*, and then the stall wording must give way to the finished one:
    /// "not responding" describes not knowing, `liveUpdatesUnavailable` describes knowing. No catch-up
    /// pass is owed either, because there is no stream to have missed anything.
    func testAStalledStartThatEventuallyFailsReportsTheJournalAnswerInstead() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let capture = BlockingWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0, watcherStartTimeout: 0.2) { _, handler in
            let watcher = BlockingCorpusWatcher(result: .journalUnavailable, handler: handler)
            capture.latest = watcher
            return watcher
        }
        defer { capture.latest?.release() }

        library.start(scope: root)
        let watcher = try XCTUnwrap(capture.latest)
        watcher.waitUntilStarting()
        try await waitUntil { library.liveUpdateFailure == .liveUpdatesStalled }
        try await waitUntil { library.phase.isSettled }
        watcher.release()

        try await waitUntil { library.liveUpdateFailure == .liveUpdatesUnavailable }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(library.rootScanStartsForTesting, 1,
                       "no stream came up, so nothing owes a catch-up walk")
        XCTAssertTrue(library.discoveryFailure?.detail.contains("five minutes") == true,
                      "and the stale-activation fallback is the one being advertised")
    }

    /// The adversarial case for making the start async: the owner switches root while the first root's
    /// `open` is still stuck. When it finally returns it must be STOPPED, not installed — otherwise the
    /// Reader ends up with a live stream on a directory nobody is looking at, feeding events into the
    /// new root's library. The new root must also not be held behind the stuck start.
    func testARootSwitchAbandonsAStreamWhoseOpenIsStillStuck() async throws {
        let stuckRoot = try makeRoot()
        try makeFile("stuck.pdf", tags: ["Unread"], root: stuckRoot)
        let nextRoot = try makeRoot()
        try makeFile("next.pdf", tags: ["Read"], root: nextRoot)

        let capture = BlockingWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { root, handler in
            guard root == stuckRoot else { return MockCorpusWatcher(handler: handler) }
            let watcher = BlockingCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        defer { capture.latest?.release() }

        library.start(scope: stuckRoot)
        let stuck = try XCTUnwrap(capture.latest)
        stuck.waitUntilStarting()
        XCTAssertEqual(library.rootScanStartsForTesting, 0)

        library.start(scope: nextRoot)
        try await waitUntil { library.phase.isSettled }
        XCTAssertEqual(library.files.map(\.url.lastPathComponent), ["next.pdf"],
                       "the new root is not held behind the abandoned root's open")
        let passesBefore = library.rootScanStartsForTesting

        stuck.release()
        try await waitUntil { stuck.stops == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(library.files.map(\.url.lastPathComponent), ["next.pdf"])
        XCTAssertEqual(library.scopeDescription, nextRoot.lastPathComponent)
        XCTAssertEqual(library.rootScanStartsForTesting, passesBefore,
                       "an abandoned stream owes nothing: no catch-up pass for a root nobody watches")
        XCTAssertNil(library.liveUpdateFailure,
                     "and the live root's healthy stream is not blamed for the abandoned one")
    }

    /// What watcher IDENTITY buys over the root generation alone — and it takes this exact sequence to
    /// see it, which is why the check is written on identity rather than on the generation.
    ///
    /// `receiveWatchRequest`'s RootChanged branch with **no resolver** installed — the documented
    /// standalone/test-library fallback — stops the watcher and re-walks the SAME root, so
    /// `rootGeneration` never moves. A ⌘⌥R then starts a *second* stream under that same generation.
    /// When the first, abandoned start finally returns, a completion checking only the generation would
    /// adopt it: a live stream on a root the app already decided it could not trust, and the pending
    /// replacement discarded in its place.
    func testAnAbandonedStartIsRefusedEvenThoughTheRootGenerationNeverMoved() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let watchers = BlockingWatcherLog()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0) { _, handler in
            let watcher = BlockingCorpusWatcher(handler: handler)
            watchers.append(watcher)
            return watcher
        }
        defer { watchers.releaseAll() }

        library.start(scope: root)
        let abandoned = try XCTUnwrap(watchers.all.first)
        abandoned.waitUntilStarting()

        library.receiveWatchRequestForTesting(CorpusWatchRequest(reResolveRoot: true))
        // Dropping the held pass must not cost the walk: that branch requests its own urgent re-walk,
        // and it is not held behind the abandoned start.
        try await waitUntil { library.phase.isSettled }
        XCTAssertEqual(library.files.map(\.url.lastPathComponent), ["a.pdf"])

        library.rescan()                       // a second start, under the SAME root generation
        try await waitUntil { watchers.all.count == 2 }
        let replacement = watchers.all[1]
        replacement.waitUntilStarting()

        abandoned.release()
        try await waitUntil { abandoned.stops == 1 }
        XCTAssertFalse(library.flushWatcherForTesting(),
                       "the abandoned stream must not quietly become the live one")
        XCTAssertEqual(replacement.stops, 0, "nor may it displace the start that replaced it")

        replacement.release()
        try await waitUntil { library.flushWatcherForTesting() }
        XCTAssertEqual(abandoned.stops, 1)
    }

    // MARK: - W26.fixturehang

    /// A defaults domain that exists only for this test. **Never `.standard`** — a killed test host runs no
    /// teardown, and a pin left behind in the real `com.archivereader.app` domain is exactly
    /// `W26.fixturehang`'s trigger: every later launch, including the owner's actual app, then starts in
    /// fixture mode pinned to a deleted `mktemp` directory.
    private func throwawayDefaults(pinning root: URL?) -> UserDefaults {
        let (suite, name) = ThrowawayDefaults.make("ar.fixture.\(UUID().uuidString)")
        addTeardownBlock { ThrowawayDefaults.discard(name) }
        if let root { suite.set(root.path, forKey: "ARUITestRootPath") }
        return suite
    }

    /// Half (b): the FIXTURE lane must start its stream off the main thread too.
    ///
    /// `testTheStreamsOpenIsNotPerformedOnTheMainThread` proves it for the production lane. The fixture
    /// lane was deliberately left inline on a premise that was measured FALSE: `FSEventStreamCreate` does
    /// not open the root, it opens every ANCESTOR, and a container fixture root's ancestors are under
    /// `~/Library`. FSEvents has no cancel, so on the main thread that `open(2)` is unrecoverable — it hung
    /// the entire unit bundle at 0 % CPU until the daemon's `GATE_MAXRUN` killed it and parked the run.
    ///
    /// This test is only writable *because* half (a) landed: it pins fixture mode in a THROWAWAY suite.
    func testTheFixtureLanesStreamOpenIsAlsoNotOnTheMainThread() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)
        let capture = BlockingWatcherCapture()
        let library = ArchiveLibrary(minimumRootRescanInterval: 0,
                                     defaults: throwawayDefaults(pinning: root)) { _, handler in
            let watcher = BlockingCorpusWatcher(handler: handler)
            capture.latest = watcher
            return watcher
        }
        defer { capture.latest?.release() }

        library.start(scope: root)
        try XCTUnwrap(capture.latest).waitUntilStarting()

        XCTAssertEqual(try XCTUnwrap(capture.latest).startedOnMainThread, false,
                       "the fixture lane open(2)s every ancestor; on the main thread that IS the gate hang")
    }

    /// Half (a): the pin is read from the INJECTED domain, never the process-wide one.
    ///
    /// The discriminator is observable: the production lane arms a stall deadline, so a start that never
    /// returns reports `.liveUpdatesStalled`; the fixture lane arms none and stays silent. So an EMPTY
    /// injected suite must take the PRODUCTION lane even though this very process may hold a stale
    /// `ARUITestRootPath` in `.standard` — which was the leak that silently put real launches into fixture
    /// mode. Before the fix this test could not distinguish them at all: both read `.standard`.
    func testTheFixturePinIsReadFromTheInjectedDomainNotTheProcessWideOne() async throws {
        let root = try makeRoot()
        try makeFile("a.pdf", tags: ["Unread"], root: root)

        // No pin in the injected suite -> production lane -> the stall deadline fires.
        let unpinned = BlockingWatcherCapture()
        let production = ArchiveLibrary(minimumRootRescanInterval: 0, watcherStartTimeout: 0.05,
                                        defaults: throwawayDefaults(pinning: nil)) { _, handler in
            let w = BlockingCorpusWatcher(handler: handler); unpinned.latest = w; return w
        }
        defer { unpinned.latest?.release() }
        production.start(scope: root)
        try await waitUntil { production.liveUpdateFailure == .liveUpdatesStalled }

        // Pinned -> fixture lane -> no deadline armed, so nothing is ever reported as stalled.
        let pinned = BlockingWatcherCapture()
        let fixture = ArchiveLibrary(minimumRootRescanInterval: 0, watcherStartTimeout: 0.05,
                                     defaults: throwawayDefaults(pinning: root)) { _, handler in
            let w = BlockingCorpusWatcher(handler: handler); pinned.latest = w; return w
        }
        defer { pinned.latest?.release() }
        fixture.start(scope: root)
        try XCTUnwrap(pinned.latest).waitUntilStarting()

        XCTAssertNil(fixture.liveUpdateFailure,
                     "a stall report here means the PRODUCTION lane ran for a pinned root — i.e. the pin "
                     + "was not read from the injected domain")
    }
}

final class CorpusWatcherStreamTests: XCTestCase {
    func testCancelledReadKeepsItsOwnScopeUntilTheWorkerStops() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("changed.pdf")
        try Data("bytes".utf8).write(to: file)
        let cancellation = CorpusWatchCancellation()
        let starts = CounterBox()
        let stops = CounterBox()
        let emptyResult = CounterBox()
        let enteredStart = expectation(description: "worker acquired its operation scope")
        let releaseStart = DispatchSemaphore(value: 0)
        let completed = expectation(description: "cancelled live read completed")

        CorpusWatchWork.onDedicatedThread(
            root: root,
            request: CorpusWatchRequest(paths: [file.path]),
            cancellation: cancellation,
            startSecurityScope: { _ in
                starts.increment()
                enteredStart.fulfill()
                releaseStart.wait()
                return true
            },
            stopSecurityScope: { _ in stops.increment() }
        ) { changes in
            if changes.paths.isEmpty && changes.subtrees.isEmpty { emptyResult.increment() }
            completed.fulfill()
        }

        wait(for: [enteredStart], timeout: 2)
        cancellation.cancel()       // the root switch happens while the worker owns its operation scope
        releaseStart.signal()
        wait(for: [completed], timeout: 2)

        XCTAssertEqual(starts.value, 1)
        XCTAssertEqual(stops.value, 1, "the operation-lifetime access must balance on cancellation")
        XCTAssertEqual(emptyResult.value, 1, "a cancelled old-root worker must perform no path reads")
    }

    func testSecurityScopeIsHeldUntilStreamTeardownAndReleasedOnEveryExit() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let starts = CounterBox()
        let stops = CounterBox()
        let watcher = CorpusWatcher(root: root,
                                    startSecurityScope: { _ in starts.increment(); return true },
                                    stopSecurityScope: { _ in stops.increment() },
                                    handler: { _ in })

        let result = watcher.start()
        XCTAssertEqual(starts.value, 1)
        if result == .started {
            XCTAssertEqual(stops.value, 0, "the access must span the stream's whole running lifetime")
        } else {
            XCTAssertEqual(stops.value, 1, "a failed stream start must release the access immediately")
        }
        watcher.stop()
        watcher.stop()
        XCTAssertEqual(stops.value, 1, "Stop/Invalidate/Release and scope release are idempotent")
    }

    /// Real APFS journal, real external process, no Spotlight. The mock-backed library tests above pin
    /// merge semantics; this pins that the OS notification channel actually delivers a Finder-tag xattr.
    func testAPFSStreamSeesAThirdPartyFinderTagWriteAndFlushesDeterministically() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("external.pdf")
        try Data("bytes".utf8).write(to: file)

        let delivered = expectation(description: "FSEvents delivered the external tag write")
        let didFulfill = FlagBox()
        let watcher = CorpusWatcher(root: root) { request in
            let covered = request.fullRescan
                || request.paths.contains(file.path)
                || request.subtrees.contains { CorpusWatchRequest.contains(file.path, under: $0) }
            if covered && didFulfill.claim() { delivered.fulfill() }
        }
        XCTAssertEqual(watcher.start(), .started,
                       "the local APFS temp volume must provide the FSEvents journal this feature requires")
        defer { watcher.stop() }

        let plist = try PropertyListSerialization.data(fromPropertyList: ["Unread"],
                                                       format: .binary, options: 0)
        let hex = plist.map { String(format: "%02x", $0) }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-w", "-x", "com.apple.metadata:_kMDItemUserTags", hex, file.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        XCTAssertTrue(watcher.flushSync(), "tests need the stream's deterministic kernel flush point")
        wait(for: [delivered], timeout: 5)
    }

    /// `W45.corpuswatcher-uaf`. FSEvents may run, or have queued, a callback when the watcher is freed:
    /// `FSEventStreamStop` does not wait for it. The box the callback dereferences must therefore be kept
    /// alive by the stream until every callback queued before teardown has run, and freed after.
    func testTheStreamKeepsTheCallbackBoxAliveForCallbacksQueuedBeforeTeardown() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = DispatchQueue(label: "CorpusWatcherStreamTests.blocked")
        let blocker = DispatchSemaphore(value: 0)
        let handled = CounterBox()
        let occupied = DispatchSemaphore(value: 0)
        var handledBeforeTeardown = 0
        weak var box: AnyObject?
        do {
            let watcher = CorpusWatcher(root: root, queue: queue) { _ in handled.increment() }
            XCTAssertEqual(watcher.start(), .started)
            box = watcher.callbackBoxForTesting
            // Occupy the queue so a delivered batch waits behind us, as a callback in flight would.
            queue.async { occupied.signal(); blocker.wait() }
            occupied.wait()
            handledBeforeTeardown = handled.value
            try Data("bytes".utf8).write(to: root.appendingPathComponent("late.pdf"))
            // Nothing observable says a batch has been queued behind the blocker (a flush would wait on
            // the blocked queue), so wait well past the stream's 0.25 s latency. Too short a wait could
            // only fail this test spuriously, never pass it wrongly.
            Thread.sleep(forTimeInterval: 2)
            withExtendedLifetime(watcher) {}        // alive until here even in an optimised build
        }                                           // the watcher is freed here: deinit → stop()
        XCTAssertNotNil(box, "the stream, not the freed watcher, must own the box a queued callback reads")
        blocker.signal()
        queue.sync {}                               // the queued callback runs; FSEvents lets go of the stream
        XCTAssertNil(box, "the stream's release must balance its retain: the box must not leak")
        XCTAssertEqual(handled.value, handledBeforeTeardown, "a callback for a freed watcher must not reach its handler")
    }

    /// Watchers created and dropped fast while events arrive — the shape the 2026-10-17 SIGBUS came from.
    func testWatchersStartedAndDroppedWhileEventsArriveDoNotTouchFreedMemory() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let writing = FlagBox()
        let writerDone = DispatchSemaphore(value: 0)
        let writer = Thread {
            defer { writerDone.signal() }
            var n = 0
            while !writing.isSet {
                try? Data("\(n)".utf8).write(to: root.appendingPathComponent("churn-\(n % 8).pdf"))
                n += 1
                usleep(500)
            }
        }
        writer.qualityOfService = .userInteractive  // the join below must not wait on a lower QoS
        writer.start()
        defer { _ = writing.claim(); writerDone.wait() }   // joined before the root is removed
        for _ in 0..<150 {
            let watcher = CorpusWatcher(root: root) { _ in }
            XCTAssertEqual(watcher.start(), .started)
            usleep(UInt32.random(in: 0...30_000))   // sometimes long enough for a batch to be in flight
            if Bool.random() { watcher.stop() }      // explicit stop, or teardown from deinit alone
        }
    }

    private func temporaryRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CorpusWatcherStreamTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

private final class MockCorpusWatcher: CorpusWatching, @unchecked Sendable {
    let startResult: CorpusWatcherStartResult
    let handler: CorpusWatcher.Handler
    private(set) var stops = 0

    init(startResult: CorpusWatcherStartResult = .started,
         handler: @escaping CorpusWatcher.Handler) {
        self.startResult = startResult
        self.handler = handler
    }
    func start() -> CorpusWatcherStartResult { startResult }
    func stop() { stops += 1 }
    func flushSync() -> Bool { startResult == .started }
    func emit(_ request: CorpusWatchRequest) { handler(request) }
}

private final class MockWatcherCapture: @unchecked Sendable { var latest: MockCorpusWatcher? }

/// A stream whose `start()` blocks exactly where `FSEventStreamCreate`'s `open(2)` blocks on a root
/// behind an unanswered permission prompt, a stalled mount or a disconnected volume (`W26.fsev-fu1`).
/// It also records the thread it was called on, which is the property the fix is *about*.
///
/// Always `release()` it before the test ends — a `DispatchSemaphore` deallocated while a thread waits
/// on it traps inside libdispatch.
private final class BlockingCorpusWatcher: CorpusWatching, @unchecked Sendable {
    private let result: CorpusWatcherStartResult
    private let handler: CorpusWatcher.Handler
    private let entered = DispatchSemaphore(value: 0)
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var mainThread: Bool?
    private var stopCount = 0
    private let gateTimeout: TimeInterval
    /// Set when `start()`'s gate wait hit its bound instead of being released — i.e. the pathology in
    /// W28.fsevhang occurred. Surfaced so a hang shows up as an assertable fact, not as a silent stall.
    private var gateTimedOut = false

    /// `gateTimeout` is injectable ONLY so the bound itself is testable in milliseconds instead of on
    /// faith — a guard nothing exercises is the failure mode this repo already learned about the write
    /// lint. Production callers take the default.
    init(result: CorpusWatcherStartResult = .started,
         gateTimeout: TimeInterval = 30,
         handler: @escaping CorpusWatcher.Handler) {
        self.result = result
        self.gateTimeout = gateTimeout
        self.handler = handler
    }

    func start() -> CorpusWatcherStartResult {
        lock.lock(); mainThread = Thread.isMainThread; lock.unlock()
        entered.signal()
        // BOUNDED ON PURPOSE (W28.fsevhang). An unbounded `gate.wait()` here could hang the whole
        // `xcodebuild test` run forever — not fail it, HANG it: no verdict, no failing test name, and
        // the health gate's `step()` never returns. Two ways it happened:
        //   * a watcher the library creates *after* the test body's `defer { releaseAll() }` snapshot
        //     is never signalled by anyone, so its start blocks for good;
        //   * whatever thread blocks here can starve the MainActor, and EVERY other timeout in this
        //     file is downstream of that — `waitUntil`'s predicate is @MainActor and its deadline loop
        //     needs the main actor to resume, so a starved MainActor means even its 10s XCTFail cannot
        //     fire. This wait is therefore the ONE place a bound actually breaks the cycle.
        // The bound is far above any healthy run (a released gate returns in microseconds), so it only
        // ever fires on the pathology, converting an infinite hang into a normal test failure.
        if gate.wait(timeout: .now() + gateTimeout) == .timedOut {
            lock.lock(); gateTimedOut = true; lock.unlock()
        }
        return result
    }
    func stop() { lock.lock(); stopCount += 1; lock.unlock() }
    func flushSync() -> Bool { result == .started }
    func emit(_ request: CorpusWatchRequest) { handler(request) }

    var startedOnMainThread: Bool? { lock.lock(); defer { lock.unlock() }; return mainThread }
    var stops: Int { lock.lock(); defer { lock.unlock() }; return stopCount }
    var timedOutWaitingForGate: Bool { lock.lock(); defer { lock.unlock() }; return gateTimedOut }

    /// Block until `start()` has actually been entered, so a test's "the walk has not begun" assertion
    /// cannot pass merely because the start had not been dispatched yet.
    func waitUntilStarting(timeout: TimeInterval = 5) {
        XCTAssertEqual(entered.wait(timeout: .now() + timeout), .success,
                       "the stream start was never dispatched")
    }
    func release() { gate.signal() }
}

private final class BlockingWatcherCapture: @unchecked Sendable { var latest: BlockingCorpusWatcher? }

/// Every watcher the factory made, in order, for the cases where *which* one got installed is the
/// assertion. `releaseAll` in a `defer` keeps a blocked start from outliving its semaphore.
private final class BlockingWatcherLog: @unchecked Sendable {
    private let lock = NSLock()
    private var watchers: [BlockingCorpusWatcher] = []
    /// Latched by `releaseAll`. The library may create a watcher AFTER the test body's
    /// `defer { releaseAll() }` has already taken its snapshot — a plain `forEach` over that snapshot
    /// signals a set the late arrival is not in, so its `start()` blocks with no remaining releaser
    /// (W28.fsevhang). Once released, the log stays released and lets late arrivals straight through.
    private var releasedEverything = false
    var all: [BlockingCorpusWatcher] { lock.lock(); defer { lock.unlock() }; return watchers }
    func append(_ watcher: BlockingCorpusWatcher) {
        lock.lock(); watchers.append(watcher); let alreadyReleased = releasedEverything; lock.unlock()
        if alreadyReleased { watcher.release() }   // never let one appear behind the release
    }
    func releaseAll() {
        lock.lock(); releasedEverything = true; let snapshot = watchers; lock.unlock()
        snapshot.forEach { $0.release() }
    }
}

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    @discardableResult func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return count
    }
}

private final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !value else { return false }
        value = true
        return true
    }
}

/// W28.fsevhang — the harness's own anti-hang guards. These exist because the pathology they guard
/// cannot hang the gate loudly: an unbounded wait produces NO failure and NO test name, just an
/// `xcodebuild test` that never returns and a `step()` that never reports. A guard nothing exercises is
/// exactly what this repo already learned about with the write-surface lint, so both are proved here,
/// in milliseconds, using the injectable bound rather than the 30s production default.
final class BlockingWatcherHarnessTests: XCTestCase {

    /// The bound itself: a start nobody releases must RETURN, not block forever, and must say it timed out.
    func testAnUnreleasedStartReturnsAtItsBoundInsteadOfBlockingForever() {
        let watcher = BlockingCorpusWatcher(gateTimeout: 0.25) { _ in }
        let began = Date()
        let result = watcher.start()               // nobody ever calls release()
        let elapsed = Date().timeIntervalSince(began)

        XCTAssertEqual(result, .started, "the bound must not change what start reports")
        XCTAssertTrue(watcher.timedOutWaitingForGate,
                      "hitting the bound must be recorded, so a hang is an assertable fact")
        XCTAssertLessThan(elapsed, 5, "start returned only after \(elapsed)s — the bound did not hold")
    }

    /// The race the bound is a net for: a watcher created AFTER `releaseAll()` took its snapshot. Before
    /// the fix it was in nobody's release set and blocked until the bound; now the log lets it through.
    func testAWatcherAppendedAfterReleaseAllIsReleasedImmediately() {
        let log = BlockingWatcherLog()
        log.releaseAll()                            // the test body's `defer` has already run

        let late = BlockingCorpusWatcher(gateTimeout: 30) { _ in }   // production bound on purpose
        log.append(late)                            // must not leave it waiting behind the release

        let began = Date()
        _ = late.start()
        let elapsed = Date().timeIntervalSince(began)

        XCTAssertFalse(late.timedOutWaitingForGate,
                       "the late arrival waited out its bound — append did not release it")
        XCTAssertLessThan(elapsed, 5,
                          "start took \(elapsed)s; a released gate should return ~instantly")
    }
}
