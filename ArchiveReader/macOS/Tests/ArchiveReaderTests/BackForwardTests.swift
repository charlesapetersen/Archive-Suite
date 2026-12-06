import XCTest
import SwiftUI
import ArchiveCore
@testable import ArchiveReader

/// W40.reader-back-forward (owner, 2026-11-13): Go ▸ Back and Forward, ⌘[ and ⌘], through a viewer's page jumps
/// and the navigation window's folders, as in Preview and Finder.
@MainActor
final class BackForwardTests: XCTestCase {

    // MARK: The history model

    func testBackAndForwardRetraceTheJumpsAndStopAtTheEnds() {
        var history = NavigationHistory<String>()
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertNil(history.goBack(from: "A"), "nothing behind the first place")
        history.record(leaving: "A")          // A → B
        history.record(leaving: "B")          // B → C
        XCTAssertEqual(history.goBack(from: "C"), "B")
        XCTAssertEqual(history.goBack(from: "B"), "A")
        XCTAssertNil(history.goBack(from: "A"), "Back stops at the first place")
        XCTAssertFalse(history.canGoBack)
        XCTAssertEqual(history.goForward(from: "A"), "B")
        XCTAssertEqual(history.goForward(from: "B"), "C")
        XCTAssertNil(history.goForward(from: "C"), "Forward stops at the last place")
        XCTAssertFalse(history.canGoForward)
        XCTAssertTrue(history.canGoBack)
    }

    func testAJumpAfterGoingBackDropsTheForwardList() {
        var history = NavigationHistory<String>()
        history.record(leaving: "A")          // A → B
        history.record(leaving: "B")          // B → C
        XCTAssertEqual(history.goBack(from: "C"), "B")
        XCTAssertTrue(history.canGoForward)
        history.record(leaving: "B")          // B → D, a new branch
        XCTAssertFalse(history.canGoForward, "C is gone, as in a browser")
        XCTAssertEqual(history.goBack(from: "D"), "B")
        XCTAssertEqual(history.goBack(from: "B"), "A")
        XCTAssertEqual(history.goForward(from: "A"), "B")
        XCTAssertEqual(history.goForward(from: "B"), "D")
    }

    func testAPlaceThatIsGoneIsSkippedAndTheOldestPlacesGoFirst() {
        var history = NavigationHistory<String>(limit: 3)
        for place in ["A", "B", "C", "D"] { history.record(leaving: place) }
        XCTAssertEqual(history.back, ["B", "C", "D"], "the limit drops the oldest")
        XCTAssertEqual(history.goBack(from: "E", isAvailable: { $0 != "D" }), "C", "a place that is gone is skipped")
        XCTAssertEqual(history.forward, ["E"])
        history.removeAll { $0 == "B" }
        XCTAssertEqual(history.back, [])
        XCTAssertNil(history.goBack(from: "C", isAvailable: { _ in false }))
        XCTAssertEqual(history.forward, ["E"], "a failed step changes nothing else")
    }

    // MARK: The viewer's page jumps

    /// A five-page scan (pairs 0, 1, 2) and two one-page files.
    private func viewer() throws -> (DocumentViewerModel, [URL]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("back-forward-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var urls: [URL] = []
        for (name, pages) in [("a.pdf", 5), ("b.pdf", 1), ("c.pdf", 1)] {
            let url = dir.appendingPathComponent(name)
            XCTAssertTrue(TestPDFBuilder.write(pages: (0..<pages).map { "\(name) PAGE \($0 + 1) word" }, to: url))
            urls.append(url)
        }
        let model = DocumentViewerModel(persists: false, thumbnailer: nil)
        model.load(DocumentSelection(filePaths: urls.map(\.path)))
        return (model, urls)
    }

    func testAThumbnailOrTileJumpIsUndoneByBackAndRedoneByForward() throws {
        let (reader, urls) = try viewer()
        XCTAssertFalse(reader.canGoBack)
        reader.openThumbnail(file: 0, pair: 2)
        XCTAssertTrue(reader.canGoBack)
        reader.setShowingAllPages(true)
        reader.openTiledPage(file: 2, page: 1)
        XCTAssertEqual(reader.currentFilePath, urls[2].path)

        reader.goBack()
        XCTAssertEqual(reader.index, 0)
        XCTAssertEqual(reader.pair, 2, "Back returns to the page the tile was chosen from")
        reader.goBack()
        XCTAssertEqual(reader.index, 0)
        XCTAssertEqual(reader.pair, 0)
        XCTAssertFalse(reader.canGoBack)
        XCTAssertTrue(reader.canGoForward)
        reader.goForward()
        XCTAssertEqual(reader.pair, 2)
        reader.goForward()
        XCTAssertEqual(reader.currentFilePath, urls[2].path)
        XCTAssertFalse(reader.canGoForward)
    }

    func testSteppingAPageIsNotAJumpAndBackFromItReturnsToTheJumpsOrigin() throws {
        let (reader, _) = try viewer()
        reader.next()
        reader.next()
        XCTAssertFalse(reader.canGoBack, "stepping one page at a time is not a jump, as in Preview")
        reader.openThumbnail(file: 0, pair: 2)
        XCTAssertFalse(reader.canGoBack, "a thumbnail of the page on view goes nowhere")
        reader.openThumbnail(file: 0, pair: 0)
        reader.next()                              // pair 1, stepped
        reader.goBack()
        XCTAssertEqual(reader.pair, 2, "Back returns to where the jump started")
        reader.goForward()
        XCTAssertEqual(reader.pair, 1, "Forward returns to the page Back left, stepped to after the jump")
    }

    func testAFindHitInAnotherFileIsAJump() throws {
        let (reader, urls) = try viewer()
        reader.findQuery = "c.pdf"
        reader.performFind()
        XCTAssertEqual(reader.currentFilePath, urls[2].path, "precondition: the hit is in the third file")
        reader.goBack()
        XCTAssertEqual(reader.index, 0)
        XCTAssertEqual(reader.pair, 0)
    }

    func testANewSelectionForgetsPlacesInFilesNoLongerOpen() throws {
        let (reader, urls) = try viewer()
        reader.openThumbnail(file: 2, pair: 0)    // left a.pdf
        reader.load(DocumentSelection(filePaths: [urls[1].path, urls[2].path]))
        XCTAssertFalse(reader.canGoBack, "a.pdf is no longer open")
        reader.goBack()
        XCTAssertEqual(reader.currentFilePath, urls[1].path, "Back with nothing behind changes nothing")
    }

    // MARK: The navigation window's folders

    private func makeRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BackForwardTests-root-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for (folder, names) in [("Smith", ["Smith letter.pdf", "Smith memo.pdf"]), ("Jones", ["Jones memo.pdf"])] {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for name in names {
                let url = dir.appendingPathComponent(name)
                try Data("scratch PDF \(name)".utf8).write(to: url)
                try (url as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
            }
        }
        return root
    }

    private func folder(_ model: NavigationModel, _ name: String) -> String {
        let file = model.library.files.first { $0.name.hasPrefix(name) }!.path
        return (file as NSString).deletingLastPathComponent
    }

    func testBackReturnsToTheFolderWithItsSelection() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        model.filter.read = .all
        model.recompute()
        let smith = folder(model, "Smith"), jones = folder(model, "Jones")
        XCTAssertFalse(model.canGoBack)

        model.setFolderScope(smith)
        let memo = try XCTUnwrap(model.displayed.first { $0.name == "Smith memo.pdf" })
        model.selection = [memo.id]
        model.setFolderScope(jones)
        model.selection = [model.displayed[0].id]
        model.setFolderScope(jones)
        XCTAssertEqual(model.placeHistory.back.count, 2, "choosing the folder on view again is not a move")

        model.goBack()
        XCTAssertEqual(model.filter.pathPrefix, smith)
        XCTAssertEqual(model.selection, [memo.id], "the selection is put back, as in Finder")
        model.goBack()
        XCTAssertEqual(model.currentPlace, .folder(nil), "All Files")
        XCTAssertTrue(model.selection.isEmpty, "nothing was selected there")
        XCTAssertFalse(model.canGoBack)
        model.goForward()
        model.goForward()
        XCTAssertEqual(model.filter.pathPrefix, jones)
        XCTAssertEqual(model.selection.count, 1)
        XCTAssertFalse(model.canGoForward)

        model.goBack()
        model.setFolderScope(nil)                 // a new branch
        XCTAssertFalse(model.canGoForward)
    }

    func testSmartFoldersAreInTheHistoryUntilDeleted() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        model.filter.read = .all
        model.recompute()
        var rule = SearchRule(field: .fileName)
        rule.text = "memo"
        let id = try XCTUnwrap(model.savedSearches.add(name: "Memos", search: AdvancedSearch(combine: .all, rules: [rule])))
        let memos = try XCTUnwrap(model.savedSearches.searches.first { $0.id == id })
        model.applyScope(memos)
        XCTAssertEqual(model.displayed.count, 2)
        model.setFolderScope(folder(model, "Smith"))
        model.goBack()
        XCTAssertEqual(model.currentPlace, .smartFolder(id))
        XCTAssertEqual(model.displayed.count, 2)

        model.goForward()
        model.savedSearches.delete(id)
        XCTAssertTrue(model.canGoBack, "All Files is still behind the deleted smart folder")
        model.goBack()
        XCTAssertEqual(model.currentPlace, .folder(nil), "the deleted smart folder is skipped")
    }

    func testHistoryRestoresFiltersWithinSmartFoldersAndAcrossHierarchy() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        let smith = folder(model, "Smith")
        var rule = SearchRule(field: .fileName)
        rule.text = "memo"
        let id = try XCTUnwrap(model.savedSearches.add(name: "Memos", search: AdvancedSearch(combine: .all, rules: [rule])))
        model.applyScope(try XCTUnwrap(model.savedSearches.searches.first { $0.id == id }))
        model.changeFilters { $0.pathPrefix = smith }
        let memo = try XCTUnwrap(model.displayed.first)
        model.selection = [memo.id]
        model.goToEnclosingFolder()
        XCTAssertEqual(model.currentPlace, .folder(smith))
        XCTAssertEqual(model.displayed.count, 2)
        XCTAssertEqual(model.selection, [memo.id])
        model.goBack()
        XCTAssertEqual(model.currentPlace, .smartFolder(id))
        XCTAssertEqual(model.filter.pathPrefix, smith)
        XCTAssertEqual(model.displayed.map(\.id), [memo.id])
        XCTAssertEqual(model.selection, [memo.id])
        model.goBack()
        XCTAssertNil(model.filter.pathPrefix)
        XCTAssertEqual(model.displayed.count, 2)
        model.goForward()
        XCTAssertEqual(model.displayed.map(\.id), [memo.id])
    }

    func testTextEditsAreOneVisitAndARevertedEditPreservesForward() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        model.editFilterText(.name, to: "S")
        model.editFilterText(.name, to: "Smith")
        XCTAssertTrue(model.canGoBack)
        model.goBack()
        XCTAssertTrue(model.filterSearchText.isEmpty)
        XCTAssertFalse(model.canGoBack, "the intermediate typing is not a visit")
        model.editFilterText(.name, to: "temporary")
        XCTAssertFalse(model.canGoForward)
        model.editFilterText(.name, to: "")
        model.endFilterTextEdit(.name)
        model.goForward()
        XCTAssertEqual(model.filter.searchText, "Smith")
        XCTAssertEqual(model.filterSearchText, "Smith", "Forward restores the field and the applied filter")
        XCTAssertEqual(model.displayed.count, 2)

        model.editFilterText(.ocr, to: "printed")
        model.endFilterTextEdit(.ocr)
        model.goBack()
        XCTAssertTrue(model.fullTextQuery.isEmpty)
        model.goForward()
        XCTAssertEqual(model.fullTextQuery, "printed")
        XCTAssertEqual(model.filterSearchText, "Smith")
    }

    func testContainerFilterAndClearAllHaveSeparateVisits() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        let facet = ContainerFacet.container
        model.changeFilters { $0.setContainerFacet(.collection, "Letters") }
        model.changeFilters { $0.setContainerFacet(facet, "Box 1") }
        model.changeFilters { $0.setContainerFacet(facet, "Box 2") }
        model.goToEnclosingFolder()
        XCTAssertNil(model.filter.containerFacet(facet))
        XCTAssertEqual(model.filter.containerFacet(.collection), "Letters")
        model.goBack()
        XCTAssertEqual(model.filter.containerFacet(facet), "Box 2")
        model.clearUserFilters()
        XCTAssertNil(model.filter.containerFacet(facet))
        model.goBack()
        XCTAssertEqual(model.filter.containerFacet(facet), "Box 2")
        model.goBack()
        XCTAssertEqual(model.filter.containerFacet(facet), "Box 1")
        model.goForward()
        XCTAssertEqual(model.filter.containerFacet(facet), "Box 2")
    }

    // MARK: Show in All Files (W40.reader-show-in-all-files)

    func testShowInAllFilesFromASmartFolderSelectsTheRowAmongItsNeighboursAndBackReturns() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        model.filter.read = .all
        model.recompute()
        XCTAssertFalse(model.canShowInAllFiles, "nothing selected")
        model.selection = [model.displayed[0].id]
        XCTAssertFalse(model.canShowInAllFiles, "All Files with no filter has nothing to lift")
        var rule = SearchRule(field: .fileName)
        rule.text = "memo"
        let id = try XCTUnwrap(model.savedSearches.add(name: "Memos", search: AdvancedSearch(combine: .all, rules: [rule])))
        model.applyScope(try XCTUnwrap(model.savedSearches.searches.first { $0.id == id }))
        model.fullTextQuery = "scratch"
        XCTAssertEqual(model.displayed.count, 2)
        let memo = try XCTUnwrap(model.displayed.first { $0.name == "Jones memo.pdf" })
        model.selection = [memo.id]
        XCTAssertTrue(model.canShowInAllFiles)

        model.showInAllFiles()
        XCTAssertEqual(model.currentPlace, .folder(nil), "All Files")
        XCTAssertEqual(model.fullTextQuery, "", "Find is lifted")
        XCTAssertEqual(model.displayed.count, 3, "the neighbours are listed")
        XCTAssertEqual(model.selection, [memo.id])
        XCTAssertEqual(model.scrollTargetID, memo.id)
        XCTAssertFalse(model.canShowInAllFiles)

        model.goBack()
        XCTAssertEqual(model.currentPlace, .smartFolder(id), "Back returns to the smart folder")
        XCTAssertEqual(model.selection, [memo.id])
    }

    func testShowInAllFilesLiftsAFolderAndTheFilterBar() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        model.filter.read = .all
        model.recompute()
        model.setFolderScope(folder(model, "Smith"))
        model.filter.searchText = "letter"
        model.recompute()
        let letter = try XCTUnwrap(model.displayed.first)
        XCTAssertEqual(model.displayed.count, 1)
        model.selection = [letter.id]
        XCTAssertTrue(model.canShowInAllFiles)

        model.showInAllFiles()
        XCTAssertNil(model.filter.pathPrefix)
        XCTAssertEqual(model.displayed.count, 3)
        XCTAssertEqual(model.selection, [letter.id])
    }

    /// W49.reader-ct-warnings-all: a warning's Show in the Library health list selects its file where the list is,
    /// and reaches one in another folder through All Files.
    func testAContainerWarningsShowReachesAFileInAnotherFolder() throws {
        let model = fixtureNavigationModel(pinnedTo: try makeRoot())
        model.filter.read = .all
        model.recompute()
        model.setFolderScope(folder(model, "Smith"))
        model.recompute()
        let jones = try XCTUnwrap(model.library.files.first { $0.name == "Jones memo.pdf" })
        let smith = try XCTUnwrap(model.displayed.first { $0.name == "Smith memo.pdf" })
        func row(_ file: ArchiveFile) -> ContainerWarningRow {
            ContainerWarningRow(ContainerWarning(.disagreement([.container]), start: file.name),
                                directoryPath: (file.path as NSString).deletingLastPathComponent)
        }

        model.showContainerWarning(row(smith))
        XCTAssertEqual(model.selection, [smith.id])
        XCTAssertNotNil(model.filter.pathPrefix, "a file the list shows is selected in place")

        model.showContainerWarning(row(jones))
        XCTAssertNil(model.filter.pathPrefix, "the folder is lifted")
        XCTAssertEqual(model.selection, [jones.id])
        model.goBack()
        XCTAssertEqual(model.selection, [smith.id], "Back returns to the folder")

        let gone = ContainerWarningRow(ContainerWarning(.longUnmarkedRun(count: 30), start: "gone.pdf"),
                                       directoryPath: "/nowhere")
        model.showContainerWarning(gone)
        XCTAssertEqual(model.statusMessage, "“gone.pdf” is no longer in the library.")
    }

    // MARK: Keys

    func testBackAndForwardTakeCommandBracketsAndTheUnreadCommandsMoveToOption() {
        XCTAssertEqual(ReaderCommand.goBack.key, CommandKey("["))
        XCTAssertEqual(ReaderCommand.goForward.key, CommandKey("]"))
        XCTAssertEqual(ReaderCommand.previousUnread.key, CommandKey("[", [.command, .option]))
        XCTAssertEqual(ReaderCommand.nextUnread.key, CommandKey("]", [.command, .option]))
        XCTAssertEqual(ReaderCommand.listPreviousUnread.key, CommandKey("[", []), "the bare keys in the list stay")
        XCTAssertEqual(ReaderCommand.listNextUnread.key, CommandKey("]", []))
    }
}
