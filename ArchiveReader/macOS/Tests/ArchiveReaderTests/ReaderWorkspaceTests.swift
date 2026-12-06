import ArchiveCore
import XCTest
@testable import ArchiveReader

@MainActor
final class ReaderWorkspaceTests: XCTestCase {
    func testReadsSearchesAndResolvesLinksAcrossThreeArchives() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        var roots: [URL] = []
        var documents: [URL] = []
        for name in ["Minutes", "Letters", "Reports"] {
            let root = scratch.appendingPathComponent(name, isDirectory: true)
            let folder = root.appendingPathComponent("Box", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let pdf = folder.appendingPathComponent("001.pdf")
            try TestPDFBuilder.textPDFData(pages: ["Evidence from \(name)"]).write(to: pdf)
            try (pdf as NSURL).setResourceValue(["Unread", "1901", name], forKey: .tagNamesKey)
            _ = try RootMarker.ensure(at: root, kind: .reader, name: name)
            roots.append(root)
            documents.append(pdf)
        }
        let escaped = roots[0].appendingPathComponent("Elsewhere.pdf")
        try FileManager.default.createSymbolicLink(at: escaped, withDestinationURL: documents[1])

        let defaults = fixtureDefaults(pinnedTo: roots[0])
        let primaryIndex = ContentIndexer(url: scratch.appendingPathComponent("primary.sqlite3"))
        let model = NavigationModel(defaults: defaults, indexer: primaryIndex, workspaceCacheDirectory: scratch)
        model.filter = LibraryFilter()
        model.addArchive(roots[1])
        model.addArchive(roots[2])
        XCTAssertEqual(model.additionalRoots.count, 2)
        model.addArchive(roots[1].appendingPathComponent("Box", isDirectory: true))
        XCTAssertEqual(model.additionalRoots.count, 2, "nested roots cannot own the same documents")
        XCTAssertFalse(model.liveDocumentIsGranted(escaped), "a symlink into another granted archive cannot borrow its access")
        try await waitUntil { model.displayed.count == 3 && model.archiveFolderTrees.count == 3 }

        XCTAssertEqual(Set(model.displayed.compactMap { model.workspaceDisambiguator(for: $0) }),
                       ["Minutes / Box", "Letters / Box", "Reports / Box"])
        let additional = try XCTUnwrap(model.additionalRoots.first)
        let marker = try XCTUnwrap(additional.store.rootMarker)
        let secondaryPath = try XCTUnwrap(CorpusWalker.discoveredPathPrefix(for: documents[1]))
        let router = DeepLinkRouter()
        let link = DurableLink.readerReveal(rootGUID: marker.guid, relativePath: "Box/001.pdf", page: 1,
                                           jpegRelativePath: nil)
        router.handle(link.url)
        router.nav = model
        try await waitUntil { model.openViewerSelection?.filePaths == [secondaryPath] }
        XCTAssertEqual(model.openViewerSelection?.initialPage, 1)
        model.setFolderScope(additional.store.discoveredPathPrefix)
        XCTAssertEqual(model.displayed.map(\.path), [secondaryPath])
        model.setFolderScope(nil)

        model.fullTextQuery = "Evidence"
        try await waitUntil { model.ftsPaths?.count == 3 }
        var textRule = SearchRule(field: .ocrText, op: .allWords)
        textRule.text = "Letters"
        let smart = AdvancedSearch(combine: .all, rules: [textRule])
        let count = await model.countWithBasis(smart).count
        XCTAssertEqual(count, 1)
        additional.exclusions.add("Box")
        let excluded = try XCTUnwrap(additional.store.discoveredPathPrefix) + "/Box"
        XCTAssertEqual(model.excludedAbsolutePrefixes(), [excluded])
        try await waitUntil { model.displayed.count == 2 }
        XCTAssertFalse(model.displayed.contains { $0.path == secondaryPath },
                       "displayed=\(model.displayed.map(\.path)) excluded=\(model.excludedAbsolutePrefixes()) fts=\(String(describing: model.ftsPaths))")
        XCTAssertTrue(defaults.stringArray(forKey: "ar.excludedFolders")?.isEmpty ?? true)

        let indexes = model.additionalRoots.map(\.indexer)
        for entry in model.additionalRoots { model.removeArchive(entry) }
        XCTAssertFalse(model.hasAdditionalArchives)
        XCTAssertEqual(model.presentationLibrary.files.map(\.name), ["001.pdf"])
        model.revealAndSelect(rootGUID: marker.guid, relativePath: "Box/001.pdf", page: 1)
        XCTAssertTrue(model.statusMessage.contains("different archive"))
        XCTAssertNil(model.openViewerSelection)
        primaryIndex.startIndexing([])
        await primaryIndex.closeForTesting()
        for index in indexes { await index.closeForTesting() }
    }

    func testBookmarkSlotsAndExclusionsSurviveReopenIndependently() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let primary = scratch.appendingPathComponent("Primary", isDirectory: true)
        let other = scratch.appendingPathComponent("Other", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        for url in [primary, other] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let defaults = fixtureDefaults()
        let bookmarkKey = "ar.workspace.bookmark.test"
        let first = RootFolderStore(defaults: defaults)
        let second = RootFolderStore(defaults: defaults, bookmarkKey: bookmarkKey)
        XCTAssertNil(first.setRoot(primary))
        XCTAssertNil(second.setRoot(other))
        let secondExclusions = ExcludedFoldersStore(defaults: defaults)
        secondExclusions.useRoot(second.exclusionIdentity, canUseLegacyKey: false)
        secondExclusions.add("Drafts")

        let reopened = RootFolderStore(defaults: defaults, bookmarkKey: bookmarkKey)
        XCTAssertEqual(reopened.discoveredPathPrefix, CorpusWalker.discoveredPathPrefix(for: other))
        XCTAssertEqual(reopened.rootMarker, second.rootMarker)
        let reopenedExclusions = ExcludedFoldersStore(defaults: defaults)
        reopenedExclusions.useRoot(reopened.exclusionIdentity, canUseLegacyKey: false)
        XCTAssertEqual(reopenedExclusions.excludedRelativePaths, ["Drafts"])
        reopenedExclusions.useRoot(first.exclusionIdentity, canUseLegacyKey: true)
        XCTAssertTrue(reopenedExclusions.excludedRelativePaths.isEmpty)

        reopened.clear()
        XCTAssertFalse(RootFolderStore(defaults: defaults, bookmarkKey: bookmarkKey).hasSavedBookmark)
        XCTAssertTrue(RootFolderStore(defaults: defaults).hasSavedBookmark)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(40)) }
        XCTAssertTrue(condition())
    }
}
