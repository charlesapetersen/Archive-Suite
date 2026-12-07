import AppKit
import ArchiveCore
import CoreGraphics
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

    func testImproveOCRReceiptRefreshesOnlyItsOwningWorkspaceArchive() async throws {
        let fixture = try await receiptFixture()
        let model = fixture.model
        let entry = try XCTUnwrap(model.additionalRoots.first)
        let primaryRow = try XCTUnwrap(model.library.files.first)
        let secondaryRow = try XCTUnwrap(entry.library.files.first)
        let primaryBefore = await model.indexer.search("Staleword")
        let secondaryBefore = await entry.indexer.search("Staleword")
        XCTAssertEqual(primaryBefore, [primaryRow.path])
        XCTAssertEqual(secondaryBefore, [secondaryRow.path])

        let receipt = try fixture.publishReplacement(of: secondaryRow, in: entry.store)
        var reloaded: [String] = []
        let observer = NotificationCenter.default.publisher(for: .readerFileContentsReplaced).sink { note in
            reloaded += note.userInfo?[ReaderFileContentsReplaced.pathsKey] as? [String] ?? []
            XCTAssertFalse(fixture.isSeen(receipt), "reload must be requested before acknowledging the receipt")
        }
        defer { observer.cancel() }

        model.checkImproveOCRReceipts(libraryChanged: true)
        try await waitUntil { !ImproveOCRReceiptCheck.running }
        if fixture.isSeen(receipt) {
            try await waitUntil { await entry.indexer.search("Revisedword") == [secondaryRow.path] }
        }

        let newHits = await entry.indexer.search("Revisedword")
        let staleHits = await entry.indexer.search("Staleword")
        let unaffectedHits = await model.indexer.search("Staleword")
        XCTAssertEqual(newHits, [secondaryRow.path], "the owning index must extract the revised text")
        XCTAssertTrue(staleHits.isEmpty)
        XCTAssertEqual(unaffectedHits, [primaryRow.path])
        XCTAssertEqual(reloaded, [secondaryRow.path])
        XCTAssertTrue(fixture.isSeen(receipt))
    }

    func testImproveOCRReceiptWaitsIfPrimaryChangesAfterScan() async throws {
        let fixture = try await receiptFixture()
        let model = fixture.model
        let primary = try XCTUnwrap(model.rootStore.root)
        let primaryRow = try XCTUnwrap(model.library.files.first)
        let receipt = try fixture.publishReplacement(of: primaryRow, in: model.rootStore)
        var reloaded: [String] = []
        let observer = NotificationCenter.default.publisher(for: .readerFileContentsReplaced).sink { note in
            reloaded += note.userInfo?[ReaderFileContentsReplaced.pathsKey] as? [String] ?? []
        }
        defer { observer.cancel() }

        var appliedScan = false
        model.checkImproveOCRReceipts(libraryChanged: true, beforeApplying: { paths in
            appliedScan = true
            XCTAssertEqual(paths, [primaryRow.path], "the detached scan matched the old primary")
            XCTAssertNil(model.rootStore.setRoot(fixture.nextPrimary))
            model.startLibrary(fixture.nextPrimary)
        })
        try await waitUntil { !ImproveOCRReceiptCheck.running }

        XCTAssertTrue(appliedScan)
        XCTAssertFalse(fixture.isSeen(receipt), "the new primary cannot acknowledge the old primary's receipt")
        XCTAssertTrue(reloaded.isEmpty)
        try await waitUntil {
            let nextRow = model.library.files.first
            guard let nextRow else { return false }
            return await model.indexer.search("Staleword") == [nextRow.path]
        }
        let wrongRootHits = await model.indexer.search("Revisedword")
        XCTAssertTrue(wrongRootHits.isEmpty)

        // Reopen the original archive by itself. The unseen receipt must still refresh its warm index.
        for entry in model.additionalRoots { model.removeArchive(entry) }
        XCTAssertNil(model.rootStore.setRoot(primary))
        model.startLibrary(primary)
        try await waitUntil { model.library.files.first?.path == primaryRow.path }
        try await waitUntil { !ImproveOCRReceiptCheck.running }
        model.checkImproveOCRReceipts(libraryChanged: true)
        try await waitUntil { !ImproveOCRReceiptCheck.running }
        if fixture.isSeen(receipt), reloaded.count == 1 {
            try await waitUntil { await model.indexer.search("Revisedword") == [primaryRow.path] }
        }
        let reopenedHits = await model.indexer.search("Revisedword")
        XCTAssertEqual(reopenedHits, [primaryRow.path])
        XCTAssertEqual(reloaded, [primaryRow.path])
        XCTAssertTrue(fixture.isSeen(receipt))
    }

    @MainActor
    private struct ReceiptFixture {
        let model: NavigationModel
        let nextPrimary: URL
        let folder: URL
        let replacement: Data
        let date: Date

        func publishReplacement(of row: ArchiveFile, in store: RootFolderStore) throws -> ImproveOCRReceipt {
            let root = try XCTUnwrap(store.root)
            let marker = try XCTUnwrap(store.rootMarker)

            // Replace text in place while preserving the exact index stamp (date, inode and size).
            let handle = try FileHandle(forWritingTo: row.url)
            try handle.write(contentsOf: replacement)
            try handle.close()
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: row.path)
            let inspection = CorpusWalker.inspect(row.url, predicate: { _ in true })
            let inspectedRow: ArchiveFile? = if case .tracked(let changed) = inspection {
                ArchiveLibrary.row(changed, tagNames: changed.tagNames, labelNumber: changed.labelNumber)
            } else { nil }
            let changedRow = try XCTUnwrap(inspectedRow, "rewritten scratch PDF could not be inspected")
            XCTAssertEqual(changedRow.contentModified, row.contentModified)
            XCTAssertEqual(changedRow.contentIdentity, row.contentIdentity)

            let key = try ImproveOCRFlagStore.FileKey(rootGUID: marker.guid, root: root, file: row.url)
            let receipt = ImproveOCRReceipt(operationID: UUID(), key: key, textPages: [0],
                                            beforeSHA256: String(repeating: "a", count: 64),
                                            afterSHA256: String(repeating: "b", count: 64), outcome: .published)
            try receipt.write(to: folder)
            return receipt
        }

        func isSeen(_ receipt: ImproveOCRReceipt) -> Bool {
            (ImproveOCRSupport.shared.defaults.stringArray(forKey: ImproveOCRReceiptInbox.seenKey) ?? [])
                .contains(receipt.operationID.uuidString)
        }
    }

    private func receiptFixture(_ testName: String = #function) async throws -> ReceiptFixture {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        let primary = scratch.appendingPathComponent("Primary", isDirectory: true)
        let secondary = scratch.appendingPathComponent("Secondary", isDirectory: true)
        let nextPrimary = scratch.appendingPathComponent("New Primary", isDirectory: true)
        let folder = scratch.appendingPathComponent("Improve OCR", isDirectory: true)
        let support = ImproveOCRSupport.shared
        support.disconnect()
        addTeardownBlock { @MainActor in
            support.disconnect()
            try FileManager.default.removeItem(at: scratch)
        }

        let originalText = TestPDFBuilder.textPDFData(pages: ["Staleword"], pairs: false)
        let replacementText = TestPDFBuilder.textPDFData(pages: ["Revisedword"], pairs: false)
        let size = max(originalText.count, replacementText.count)
        let original = originalText + Data(repeating: 0x20, count: size - originalText.count)
        let replacement = replacementText + Data(repeating: 0x20, count: size - replacementText.count)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for root in [primary, secondary, nextPrimary] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let pdf = root.appendingPathComponent("Letter.pdf")
            try original.write(to: pdf)
            try (pdf as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: pdf.path)
            _ = try RootMarker.ensure(at: root, kind: .reader, name: root.lastPathComponent)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let primaryIndex = ContentIndexer(url: scratch.appendingPathComponent("primary.sqlite3"))
        let model = NavigationModel(defaults: fixtureDefaults(pinnedTo: primary, testName), indexer: primaryIndex,
                                    workspaceCacheDirectory: scratch)
        model.addArchive(secondary)
        let entry = try XCTUnwrap(model.additionalRoots.first)
        addTeardownBlock { @MainActor in
            model.removeArchive(entry)
            model.library.start(scope: nil)
            await primaryIndex.closeForTesting()
            await entry.indexer.closeForTesting()
        }
        try await waitUntil {
            primaryIndex.completedPassesForTesting > 0 && entry.indexer.completedPassesForTesting > 0
        }
        try support.connect(folder)
        return ReceiptFixture(model: model, nextPrimary: nextPrimary, folder: folder, replacement: replacement, date: date)
    }

    func testResearchActionsUseTheSelectedRowsArchives() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let primary = scratch.appendingPathComponent("Primary", isDirectory: true)
        let secondary = scratch.appendingPathComponent("Secondary", isDirectory: true)
        let primaryBox = primary.appendingPathComponent("Box 1", isDirectory: true)
        let secondaryTree = secondary.appendingPathComponent("Archival Photos", isDirectory: true)
        let secondaryBox = secondaryTree.appendingPathComponent("Box 2", isDirectory: true)
        let jpegPath = "Archival Photos JPEGS/Box 2/letter.jpg"
        let jpeg = secondary.appendingPathComponent(jpegPath)
        for folder in [primaryBox, secondaryBox, jpeg.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("Scratch JPEG partner".utf8).write(to: jpeg)
        for tree in [primary, secondaryTree] {
            try ContainerFileStore.writeLevelMap(.init(levels: [.box]), root: tree.resolvingSymlinksInPath(), expecting: nil)
        }
        for name in ["letter.pdf", "report.pdf"] {
            let pdf = primaryBox.appendingPathComponent(name)
            try TestPDFBuilder.textPDFData(pages: ["Finder archive"]).write(to: pdf)
            try (pdf as NSURL).setResourceValue(["Unread", "1901", "Finder subject"], forKey: .tagNamesKey)
        }
        try writeCatalogueLetter(to: secondaryBox.appendingPathComponent("letter.pdf"))

        let defaults = fixtureDefaults()
        XCTAssertNil(RootFolderStore(defaults: defaults).setRoot(primary))
        let primaryIndex = ContentIndexer(url: scratch.appendingPathComponent("primary.sqlite3"))
        let model = NavigationModel(defaults: defaults, indexer: primaryIndex, workspaceCacheDirectory: scratch)
        model.filter = LibraryFilter()
        try await waitUntil { model.displayed.count == 2 }
        let primaryRows = model.displayed.sorted { $0.name < $1.name }
        let primaryGUID = try XCTUnwrap(model.rootStore.rootMarker?.guid)
        let primaryLinks: [DurableLink] = primaryRows.map {
            .readerReveal(rootGUID: primaryGUID, relativePath: "Box 1/\($0.name)", page: nil)
        }
        let singleArchive = try XCTUnwrap(model.zoteroGathererWithLinks(primaryRows))()
        XCTAssertEqual(singleArchive.compactMap { $0.link.flatMap(URL.init(string:)).flatMap(DurableLink.init(url:)) },
                       primaryLinks)

        model.addArchive(secondary)
        let entry = try XCTUnwrap(model.additionalRoots.first)
        try await waitUntil {
            model.displayed.count == 3 && entry.library.usesCatalogue && entry.library.jpegPartnerScanStatus == .ready
                && model.library.jpegPartnerScanStatus == .ready && model.presentationContainerRows.count == 3
        }
        let secondaryRow = try XCTUnwrap(entry.library.files.first)
        let secondaryGUID = try XCTUnwrap(entry.store.rootMarker?.guid)
        let secondaryLink = DurableLink.readerReveal(rootGUID: secondaryGUID,
                                                    relativePath: "Archival Photos/Box 2/letter.pdf",
                                                    page: nil, jpegRelativePath: jpegPath)
        model.selection = [secondaryRow.id]
        XCTAssertEqual(model.selectedFiles.map(\.path), [secondaryRow.path])
        let selected = model.zoteroGathererWithLinks(model.selectedFiles)?() ?? []
        XCTAssertEqual(selected.compactMap { $0.link.flatMap(URL.init(string:)).flatMap(DurableLink.init(url:)) },
                       [secondaryLink])
        XCTAssertEqual(selected.first.flatMap { ZoteroExport.item($0)["title"] as? String }, "Catalogue letter")
        XCTAssertEqual(selected.first?.container[.container], "Box 2")

        let paths = [primaryRows[0].path, secondaryRow.path, primaryRows[1].path]
        let mixed = model.zoteroGathererWithLinks(model.workspaceActionFiles(paths: paths))?() ?? []
        XCTAssertEqual(mixed.compactMap { $0.link.flatMap(URL.init(string:)).flatMap(DurableLink.init(url:)) },
                       [primaryLinks[0], secondaryLink, primaryLinks[1]])
        XCTAssertEqual(mixed.compactMap { $0.container[.container] }, ["Box 1", "Box 2", "Box 1"])
        XCTAssertEqual(mixed.first?.tags?.subjects, ["Finder subject"])

        XCTAssertEqual(model.notesSourceLink().link, secondaryLink)
        XCTAssertEqual(model.notesSourceLink(paths: [secondaryRow.path]).link, secondaryLink)
        XCTAssertEqual(model.notesSourceLink(paths: [primaryRows[0].path]).link, primaryLinks[0])
        XCTAssertNil(model.notesSourceLink(paths: paths).link)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        model.copyArchivalLocation(pasteboard: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Box 2")
        model.copyArchivalLocation(paths: paths, pasteboard: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Box 1\nBox 2")

        // An open copy can share the same durable identity, which link resolution cannot disambiguate.
        let marker = try Data(contentsOf: primary.appendingPathComponent(RootMarker.filename))
        try marker.write(to: secondary.appendingPathComponent(RootMarker.filename), options: .atomic)
        XCTAssertNil(model.zoteroGathererWithLinks([secondaryRow]))
        XCTAssertNil(model.notesSourceLink().link)
        XCTAssertTrue(model.notesSourceLink().refusal?.contains("More than one open folder") == true)
        model.copyArchivalLocation(pasteboard: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Box 2")

        model.removeArchive(entry)
        primaryIndex.startIndexing([])
        await primaryIndex.closeForTesting()
        await entry.indexer.closeForTesting()
    }

    func testCurrentListResearchExportUsesEachRowsArchive() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let primary = scratch.appendingPathComponent("Primary", isDirectory: true)
        let secondary = scratch.appendingPathComponent("Secondary", isDirectory: true)
        let secondaryTree = secondary.appendingPathComponent("Archival Photos", isDirectory: true)
        let primaryBox = primary.appendingPathComponent("Box 1", isDirectory: true)
        let secondaryBox = secondaryTree.appendingPathComponent("Box 2", isDirectory: true)
        let jpegPath = "Archival Photos JPEGS/Box 2/02.jpg"
        let jpeg = secondary.appendingPathComponent(jpegPath)
        for folder in [primaryBox, secondaryBox, jpeg.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for tree in [primary, secondaryTree] {
            try ContainerFileStore.writeLevelMap(.init(levels: [.box]), root: tree.resolvingSymlinksInPath(), expecting: nil)
        }
        for name in ["01.pdf", "03.pdf"] {
            let pdf = primaryBox.appendingPathComponent(name)
            try TestPDFBuilder.textPDFData(pages: ["Finder archive"]).write(to: pdf)
            try (pdf as NSURL).setResourceValue(["Unread", "1901", "Finder subject"], forKey: .tagNamesKey)
        }
        try writeCatalogueLetter(to: secondaryBox.appendingPathComponent("02.pdf"))
        try Data("Scratch JPEG partner".utf8).write(to: jpeg)

        _ = try RootMarker.ensure(at: primary, kind: .reader, name: "Primary")
        let defaults = fixtureDefaults(pinnedTo: primary)
        let primaryIndex = ContentIndexer(url: scratch.appendingPathComponent("primary.sqlite3"))
        let model = NavigationModel(defaults: defaults, indexer: primaryIndex, workspaceCacheDirectory: scratch)
        model.filter = LibraryFilter()
        model.sort = [.init(field: .name)]
        func export(_ format: ResearchExportFormat) async throws -> [ResearchExportRow] {
            let gather = try model.researchExportGatherer(model.researchExportFiles(currentList: true), format: format)
            return try await Task.detached { try gather() }.value
        }
        func links(_ rows: [ResearchExportRow]) -> [DurableLink] {
            rows.compactMap { $0.source.link.flatMap(URL.init(string:)).flatMap(DurableLink.init(url:)) }
        }

        try await waitUntil { model.displayed.count == 2 && model.library.jpegPartnerScanStatus == .ready }
        let primaryGUID = try XCTUnwrap(model.rootStore.rootMarker?.guid)
        let first = DurableLink.readerReveal(rootGUID: primaryGUID, relativePath: "Box 1/01.pdf", page: nil)
        let last = DurableLink.readerReveal(rootGUID: primaryGUID, relativePath: "Box 1/03.pdf", page: nil)
        let singleArchive = try await export(.csv)
        XCTAssertEqual(links(singleArchive), [first, last])
        XCTAssertEqual(singleArchive.compactMap(\.date), ["1901", "1901"])

        // Use explicit modes because pinned fixtures share one catalogue preference.
        model.fixtureCatalogueChoice = false
        model.addArchive(secondary)
        let entry = try XCTUnwrap(model.additionalRoots.first)
        let secondaryGUID = try XCTUnwrap(entry.store.rootMarker?.guid)
        let secondaryRoot = try XCTUnwrap(entry.store.root)
        entry.library.start(scope: secondaryRoot, markerGUID: secondaryGUID, catalogueInstance: UUID())
        try await waitUntil {
            model.displayed.map(\.name) == ["01.pdf", "02.pdf", "03.pdf"]
                && entry.library.usesCatalogue && entry.library.jpegPartnerScanStatus == .ready
        }
        let middle = DurableLink.readerReveal(rootGUID: secondaryGUID, relativePath: "Archival Photos/Box 2/02.pdf",
                                             page: nil, jpegRelativePath: jpegPath)
        let references = try await export(.ris)
        XCTAssertEqual(links(references), [first, middle, last])
        XCTAssertEqual(references.dropFirst().first?.fields.title, "Catalogue letter")
        do {
            let findingAid = try await export(.csv)
            XCTAssertEqual(links(findingAid), [first, middle, last])
            XCTAssertEqual(findingAid.map { $0.source.container[.container] }, ["Box 1", "Box 2", "Box 1"])
            XCTAssertEqual(findingAid.map(\.date), ["1901", nil, "1901"])
            let csv = String(decoding: ResearchExport.render(findingAid, as: .csv), as: UTF8.self)
            let csvLinks = csv.components(separatedBy: "\r\n").dropFirst().dropLast().map { $0.split(separator: ",").last }
            XCTAssertEqual(csvLinks, [first, middle, last].map { Substring($0.url.absoluteString) })
        } catch {
            XCTFail("Could not gather the workspace finding aid: \(error.localizedDescription)")
        }

        model.removeArchive(entry)
        model.library.start(scope: nil)
        primaryIndex.startIndexing([])
        await primaryIndex.closeForTesting()
        await entry.indexer.closeForTesting()
    }

    private func writeCatalogueLetter(to url: URL) throws {
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let packet = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        var bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        pdf.addDocumentMetadata(try XCTUnwrap(identity.adding(to: packet)) as CFData)
        pdf.beginPDFPage(nil)
        pdf.fill(bounds.insetBy(dx: 10, dy: 10))
        pdf.endPDFPage()
        pdf.closePDF()
        let document = UUID()
        try Data("""
        {"schema":1,"fileID":"\(identity.fileID)","contentRevision":"\(identity.contentRevision)",
         "revision":"\(UUID())","parents":[],"fileFields":{},
         "pages":[{"id":"\(UUID())","physicalIndex":0,"documentID":"\(document)","role":"searchable"}],
         "documents":[{"id":"\(document)","ownerFileID":"\(identity.fileID)","fields":{
          "title":{"state":"value","value":"Catalogue letter","fieldRevision":"\(UUID())","origin":"user"}}}]}
        """.utf8).write(to: url.appendingPathExtension("archivesuite.json"))
    }

    private func waitUntil(_ condition: () async -> Bool, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTFail("Timed out waiting for workspace", line: line)
    }
}
