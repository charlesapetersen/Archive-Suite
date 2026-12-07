import Testing
import Foundation
import AppKit
import SwiftUI
@testable import ArchiveNotes
@testable import ArchiveNotesCore

/// W6-S3: per-window item-list view model (`NotesNavigationModel`) — kind filtering, sort, selection→
/// detail, generation bumps, instance counts, and the shared-source refresh path. Also stands in for
/// the plan's `NotesTableSnapshotTests` (id-diff) by asserting `displayed.map(\.id)` — the exact list
/// the AppKit diffable data source snapshots.
@MainActor
struct NotesNavigationModelTests {

    private func makeModel() async throws -> (NotesModel, NotesIndex, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notes-nav-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.db"))
        try await index.open()
        let store = OrganizationStore(index: index)
        try await store.load(storeRoot: root)
        return (NotesModel(organization: store), index, root)
    }
    private func cleanup(_ root: URL, _ index: NotesIndex) async {
        await index.close(); try? FileManager.default.removeItem(at: root)
    }
    private func sum(_ title: String, kind: Item.Kind, sortDate: Int? = nil, id: UUID = UUID()) -> ItemSummary {
        let t = Date(timeIntervalSince1970: 0)
        return ItemSummary(id: id, title: title, kind: kind, date: nil, datePrecision: nil,
                           dateUncertain: false, sortDate: sortDate, quality: nil,
                           created: t, modified: t, mtime: 0, managedTags: [])
    }

    enum FolderDropScenario: CaseIterable {
        case scopeChangedAfterDrag, scopeChangedBeforeRecompute, sameScopeMove, optionCopy, allNotesDrag
    }

    @Test(arguments: FolderDropScenario.allCases)
    func tableDragUsesTheDisplayedFolder(scenario: FolderDropScenario) async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await model.organization.flushPendingMirror(); await cleanup(root, index) } }
        let a = try await model.organization.createFolder(name: "A").id
        let b = try await model.organization.createFolder(name: "B").id
        let c = try await model.organization.createFolder(name: "C").id
        let store = NoteStore(root: root)
        let item = Item(id: UUID(), kind: .note, title: "Filed in A and B", dateUncertain: false,
                        tags: [], zotero: [], roundup: false, created: Date(), modified: Date(),
                        schema: 1, blocks: [], unknownFrontMatter: [])
        _ = try await store.create(item)
        let note = try #require(await store.allItemSummaries().first)
        try await model.organization.addMembership(item: note.id, folder: a)
        try await model.organization.addMembership(item: note.id, folder: b)
        let filler = scenario == .scopeChangedBeforeRecompute
            ? (1...1_999).map { sum("Other note \($0)", kind: .note) } : []
        model.replaceItems([note] + filler)
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        if scenario != .allNotesDrag { model.setFolderScope(a) }
        await nav.waitForPendingRecompute()
        #expect(nav.displayed.map(\.id) == [note.id])

        if scenario == .scopeChangedBeforeRecompute {
            let generation = nav.displayedGeneration
            model.setFolderScope(b)
            // The detached recompute can't publish while this test holds the main actor.
            #expect(nav.displayedGeneration == generation)
        }
        let view = NotesTableView(model: nav, selection: .constant([]), onDoubleClick: {}, buildContextMenu: { _ in nil })
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 500, height: 200)
        host.layoutSubtreeIfNeeded()
        let table = try #require(findTable(in: host))
        let dataSource = try #require(table.dataSource as? NotesTableDataSource)
        let writer = try #require(dataSource.tableView(table, pasteboardWriterForRow: 0) as? NSPasteboardItem)
        let payload = try #require(writer.string(forType: .string))
        #expect(writer.data(forType: NotesItemDrag.pasteboardType) == Data(payload.utf8))

        if scenario == .scopeChangedAfterDrag || scenario == .allNotesDrag || scenario == .optionCopy {
            model.setFolderScope(b)
        }
        await NotesFolderTreeView.acceptItemDrop(payload, onto: c, replicate: scenario == .optionCopy, nav: nav)

        let shouldKeepA = scenario == .optionCopy || scenario == .allNotesDrag
        let placements = Set(model.organization.foldersContaining(item: note.id))
        #expect(placements.contains(a) == shouldKeepA, "The drag started in A unless it was an All Notes drag")
        #expect(placements.contains(b), "The drop must preserve the unrelated placement in B")
        #expect(placements.contains(c), "The drop should file the note in C")
        let saved = try await index.allMemberships().filter { $0.itemId == note.id }
        #expect(Set(saved.map(\.folderId)) == (shouldKeepA ? [a, b, c] : [b, c]))
    }

    private func findTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { findTable(in: $0) }.first
    }

    @Test func historyRestoresFolderSelectionAndBranchesAfterBack() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let folder = try await model.organization.createFolder(name: "Parent")
        let child = try await model.organization.createFolder(name: "Child", parent: folder.id)
        let a = sum("A", kind: .note), b = sum("B", kind: .note)
        try await model.organization.addMembership(item: a.id, folder: child.id)
        try await model.organization.addMembership(item: b.id, folder: child.id)
        model.replaceItems([a, b])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.visitScope(.folder(child.id))
        #expect(nav.enclosingScope == .folder(folder.id))
        nav.visitSelection([a.id])
        let first = nav.location
        #expect(nav.neighbor(-1) == nil)
        #expect(nav.neighbor(1) == b.id)
        nav.visitSelection([b.id])
        let second = nav.location
        #expect(nav.neighbor(1) == nil)
        #expect(nav.enclosingScope == .folder(child.id))

        let previous = try #require(nav.historyDestination(.back))
        #expect(previous == first)
        model.navigationHistory.travel(.back, from: second, to: previous)
        nav.restoreLocation(previous)
        #expect(nav.selectedItemID == a.id)
        #expect(nav.historyDestination(.forward) == second)

        nav.visitSelection([a.id])
        #expect(nav.historyDestination(.forward) == second, "reselecting the same row is not a visit")
        nav.visitScope(.allNotes)
        #expect(nav.historyDestination(.forward) == nil)
        #expect(nav.historyDestination(.back) == first)
    }

    @Test func sourceJumpRestoresSmartFolderAndPassageAcrossWindows() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let note = sum("Source", kind: .note), extract = sum("Quotation", kind: .extract)
        let query = NotesAdvancedSearch(filter: NotesFilter(kind: .extracts), keyword: "")
        let smart = try #require(await model.createSmartFolder(name: "Extracts", query: query))
        model.replaceItems([note, extract])
        let notes = NotesNavigationModel(model: model, defaultKind: .note)
        let extracts = NotesNavigationModel(model: model, defaultKind: .extract)
        extracts.visitScope(.smartFolder(smart))
        extracts.visitSelection([extract.id])
        let origin = extracts.location
        extracts.openLink(id: note.id, block: 2)
        notes.visitOpenRequest(try #require(model.pendingOpen))
        let source = notes.location
        #expect(source.scope == .allNotes)
        #expect(source.block == 2)
        #expect(notes.historyDestination(.back) == origin)

        model.navigationHistory.travel(.back, from: source, to: origin)
        extracts.restoreLocation(origin)
        #expect(extracts.selectedItemID == extract.id)
        #expect(model.selectedSmartId == smart)
        #expect(extracts.historyDestination(.forward) == source)
        model.navigationHistory.travel(.forward, from: extracts.location, to: source)
        notes.restoreLocation(source)
        #expect(notes.selectedItemID == note.id)
        #expect(notes.passageRequest?.block == 2)
        let token = try #require(notes.passageRequest?.token)
        #expect(notes.finishPassageScroll(token: token))
        #expect(notes.passageRequest == nil)
        #expect(notes.location.block == 2)

        model.replaceItems([note])
        #expect(notes.historyDestination(.back)?.item != extract.id, "deleted notes should be skipped")
    }

    @Test func historyRestoresSelectionAfterKeywordAndSmartFolderResultsSettle() async throws {
        let (model, index, root) = try await makeModelWithIndex()
        defer { Task { await cleanup(root, index) } }
        let a = sum("A", kind: .note), b = sum("B", kind: .note)
        try await index.upsertBatch([
            row(a.id, title: a.title, body: "merchant canal"),
            row(b.id, title: b.title, body: "merchant railway"),
        ])
        model.replaceItems([a, b])
        let query = NotesAdvancedSearch(filter: NotesFilter(kind: .notes), keyword: "merchant")
        let smart = try #require(await model.createSmartFolder(name: "Merchants", query: query))
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.visitScope(.smartFolder(smart))
        await nav.waitForScopeTextHits()
        nav.searchText = "canal"
        await nav.runSearchAwaitingResult()
        nav.visitSelection([a.id])
        let canal = nav.location

        nav.clearAll()
        nav.visitScope(.allNotes, deselect: true)
        nav.restoreLocation(canal)
        #expect(nav.selectedItemID == nil, "selection waits while the two text queries settle")
        await nav.waitForScopeTextHits()
        await nav.runSearchAwaitingResult()
        #expect(nav.displayed.map(\.id) == [a.id])
        #expect(nav.selectedItemID == a.id)
        #expect(nav.location == canal)
    }

    @Test func focusRequestsAreOneShotAndCanBeSuperseded() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.requestEditorFocus()
        let first = try #require(nav.editorFocusRequest)
        nav.cancelEditorFocus()
        #expect(nav.editorFocusRequest == nil)
        nav.requestEditorFocus()
        #expect(nav.editorFocusRequest != first)

        nav.requestSearchFocus()
        let search = nav.searchFocusRequest
        #expect(nav.takeSearchFocusRequest(search))
        #expect(!nav.takeSearchFocusRequest(search))
        nav.requestSearchFocus()
        nav.cancelSearchFocus()
        #expect(!nav.takeSearchFocusRequest(nav.searchFocusRequest))
    }

    @Test func defaultKindSeededFromWindow() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        #expect(NotesNavigationModel(model: model, defaultKind: .note).kindFilter == .notes)
        #expect(NotesNavigationModel(model: model, defaultKind: .extract).kindFilter == .extracts)
    }

    @Test func kindFilterScopesDisplayed() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        model.replaceItems([sum("n1", kind: .note), sum("e1", kind: .extract), sum("n2", kind: .note)])

        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        #expect(Set(nav.displayed.map(\.title)) == ["n1", "n2"])   // notes only

        nav.kindFilter = .extracts
        #expect(nav.displayed.map(\.title) == ["e1"])

        nav.kindFilter = .all
        #expect(nav.displayed.count == 3)
    }

    @Test func changingKindBumpsGeneration() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        model.replaceItems([sum("n", kind: .note), sum("e", kind: .extract)])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        let before = nav.displayedGeneration
        nav.kindFilter = .all
        #expect(nav.displayedGeneration > before)
        // Setting the same value again is a no-op (didSet guards on change).
        let steady = nav.displayedGeneration
        nav.kindFilter = .all
        #expect(nav.displayedGeneration == steady)
    }

    @Test func sortReordersDisplayed() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        model.replaceItems([
            sum("b", kind: .note, sortDate: 20000000),
            sum("a", kind: .note, sortDate: 19000000),
        ])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        // Default sort = date asc → 1900 before 2000.
        #expect(nav.displayed.map(\.title) == ["a", "b"])
        nav.setSort([NoteSortDescriptor(field: .date, ascending: false)])
        #expect(nav.displayed.map(\.title) == ["b", "a"])
    }

    @Test func setSortIgnoresEmpty() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.setSort([NoteSortDescriptor(field: .title, ascending: false)])
        let current = nav.sort
        nav.setSort([])   // empty → ignored, keeps prior sort
        #expect(nav.sort == current)
    }

    @Test func singleSelectionResolvesDetailSummary() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let a = sum("a", kind: .note), b = sum("b", kind: .note)
        model.replaceItems([a, b])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)

        nav.select(a.id)
        #expect(nav.selectedItemID == a.id)
        #expect(nav.selectedSummary?.title == "a")

        // Multi-select → no single detail.
        nav.selection = [a.id, b.id]
        #expect(nav.selectedItemID == nil)
        #expect(nav.selectedSummary == nil)

        nav.select(nil)
        #expect(nav.selection.isEmpty)
    }

    @Test func selectionPrunedWhenItemDisappears() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let gone = sum("gone", kind: .note), stays = sum("stays", kind: .note)
        model.replaceItems([gone, stays])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.selection = [gone.id, stays.id]

        // Refresh the shared source without `gone` → the sink recomputes and prunes it.
        model.replaceItems([stays])
        #expect(nav.selection == [stays.id])
        #expect(nav.displayed.map(\.id) == [stays.id])
    }

    @Test func kindFilterPrunesSelectionOfHiddenItem() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let e = sum("e", kind: .extract)
        model.replaceItems([sum("n", kind: .note), e])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.kindFilter = .all      // show both kinds so the extract is visible + selectable
        nav.select(e.id)
        #expect(nav.selectedSummary?.title == "e")
        // Switch to notes-only → the extract is no longer visible, so its selection is dropped.
        nav.kindFilter = .notes
        #expect(nav.selection.isEmpty)
    }

    @Test func replaceItemsRefreshesViaSink() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        #expect(nav.displayed.isEmpty)
        model.replaceItems([sum("late", kind: .note)])
        #expect(nav.displayed.map(\.title) == ["late"])   // Combine sink recomputed
    }

    @Test func supersedingLargeRecomputeKeepsOnlyNewestFilterResult() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let notes = (0..<2_500).map { sum(String(format: "Note %04d", $0), kind: .note) }
        let extracts = (0..<3).map { sum("Extract \($0)", kind: .extract) }
        model.replaceItems(notes + extracts)

        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.kindFilter = .all
        nav.kindFilter = .extracts
        await nav.waitForPendingRecompute()

        #expect(nav.displayed.count == extracts.count)
        #expect(nav.displayed.allSatisfy { $0.kind == .extract })
    }

    @Test func instanceCountsFromMemberships() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let multi = sum("multi", kind: .note), single = sum("single", kind: .note)
        model.replaceItems([multi, single])

        let f1 = try await model.organization.createFolder(name: "F1", parent: nil, kind: .normal)
        let f2 = try await model.organization.createFolder(name: "F2", parent: nil, kind: .normal)
        try await model.organization.addMembership(item: multi.id, folder: f1.id)
        try await model.organization.addMembership(item: multi.id, folder: f2.id)
        try await model.organization.addMembership(item: single.id, folder: f1.id)

        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.recompute()   // membership mutation UI is W6-S5; recompute picks up counts here
        #expect(nav.instanceCounts[multi.id] == 2)
        #expect(nav.instanceCounts[single.id] == 1)
    }

    // MARK: - W6-S4: kind proxy

    @Test func kindFilterProxiesFilterKind() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        #expect(nav.filter.kind == .notes)
        nav.kindFilter = .all
        #expect(nav.filter.kind == .all)
        nav.filter.kind = .extracts
        #expect(nav.kindFilter == .extracts)
    }

    // MARK: - W6-S4: folder scope (shared model.scope)

    @Test func folderScopeNarrowsDisplayed() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let a = sum("a", kind: .note), b = sum("b", kind: .note), c = sum("c", kind: .note)
        model.replaceItems([a, b, c])
        let folder = try await model.organization.createFolder(name: "F", parent: nil, kind: .normal)
        try await model.organization.addMembership(item: a.id, folder: folder.id)
        try await model.organization.addMembership(item: b.id, folder: folder.id)   // c is not a member

        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        #expect(nav.displayed.count == 3)                          // no scope → all notes

        model.setFolderScope(folder.id)                            // scope sink → recompute
        #expect(Set(nav.displayed.map(\.title)) == ["a", "b"])
        model.setAllNotesScope()
        #expect(nav.displayed.count == 3)
    }

    /// W40.fix-notes-jump-pending-template: a jump to a note the shared folder scope excludes widens the
    /// scope to All Notes and says so, so the row is listed (and highlighted) as well as loaded.
    @Test func revealForOpenWidensAFolderScopeThatHidesTheTarget() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let member = sum("member", kind: .note), outside = sum("outside", kind: .note)
        model.replaceItems([member, outside])
        let folder = try await model.organization.createFolder(name: "F", parent: nil, kind: .normal)
        try await model.organization.addMembership(item: member.id, folder: folder.id)
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        model.setFolderScope(folder.id)
        #expect(nav.displayed.map(\.id) == [member.id])

        #expect(nav.revealForOpen(member.id) == false)             // in scope: the scope stays
        #expect(model.selectedFolderId == folder.id)
        #expect(model.statusMessage == nil)

        #expect(nav.revealForOpen(outside.id) == true)
        #expect(model.scope == nil && model.selectedFolderId == nil)
        #expect(nav.displayed.contains { $0.id == outside.id })
        #expect(model.statusMessage == NotePassageResolve.scopeWidenedStatus)
    }

    /// A user filter alone hiding the target is cleared as before, and leaves the shared scope alone.
    @Test func revealForOpenClearsUserFiltersWithoutTouchingAScopeThatShowsTheTarget() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let a = sum("alpha", kind: .note), b = sum("beta", kind: .note)
        model.replaceItems([a, b])
        let folder = try await model.organization.createFolder(name: "F", parent: nil, kind: .normal)
        try await model.organization.addMembership(item: a.id, folder: folder.id)
        try await model.organization.addMembership(item: b.id, folder: folder.id)
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        model.setFolderScope(folder.id)
        nav.filter = NotesFilter(searchText: "alpha", kind: nav.filter.kind)
        #expect(nav.displayed.map(\.id) == [a.id])

        #expect(nav.revealForOpen(b.id) == false)
        #expect(model.selectedFolderId == folder.id)
        #expect(Set(nav.displayed.map(\.id)) == [a.id, b.id])
    }

    enum LinkedOpenFilterChange: CaseIterable {
        case excludesTarget, excludesTargetByKind, keepsTarget, includesTarget
    }

    @Test(arguments: LinkedOpenFilterChange.allCases)
    func linkedPassageSurvivesPendingFilterRecompute(change: LinkedOpenFilterChange) async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let store = NoteStore(root: root)
        let item = Item(id: UUID(), kind: .note, title: "Linked note", dateUncertain: false,
                        quality: 2, tags: [], zotero: [], roundup: false, created: Date(), modified: Date(),
                        schema: 1, blocks: [
                            Block(kind: .freeform, markdown: "Introduction.\n", unknownHeaderFields: []),
                            Block(kind: .freeform, markdown: "Linked passage.\n", unknownHeaderFields: []),
                        ], unknownFrontMatter: [])
        _ = try await store.create(item)
        let target = try #require(await store.allItemSummaries().first)
        let saved = try await store.load(target.id)
        try #require(saved.blocks.count == 2)
        model.replaceItems([target] + (1...1_999).map { sum("Other note \($0)", kind: .note) })
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        if change == .includesTarget { nav.filter.qualities = [1] }
        await nav.waitForPendingRecompute()
        try #require(nav.displayed.contains { $0.id == target.id } == (change != .includesTarget))
        let previousGeneration = nav.displayedGeneration

        switch change {
        case .excludesTarget: nav.filter.qualities = [1]
        case .excludesTargetByKind: nav.kindFilter = .extracts
        case .keepsTarget, .includesTarget: nav.filter.qualities = [2]
        }
        // The detached computation can finish, but it cannot publish until this main-actor test yields.
        try #require(nav.displayedGeneration == previousGeneration)
        nav.openLink(id: target.id, block: 1)
        let request = try #require(model.pendingOpen)
        nav.visitOpenRequest(request)
        model.consumeOpen(ifCurrent: request)
        try #require(nav.selectedItemID == target.id)
        try #require(nav.passageRequest == request)

        await nav.waitForPendingRecompute()
        #expect(nav.displayedGeneration > previousGeneration)
        #expect(nav.selectedItemID == target.id)
        #expect(nav.passageRequest == request)
        #expect(nav.location.block == 1)
        #expect(nav.displayed.contains { $0.id == target.id })
        #expect(nav.kindFilter == .notes)
        #expect(nav.filter.qualities == (change == .keepsTarget || change == .includesTarget ? [2] : []))
    }

    @Test func smartFolderBadgeCountsSavedQueryAndRefreshesOnItemsAndMembership() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let inside = sum("Budget inside", kind: .note)
        let outside = sum("Budget outside", kind: .note)
        let extract = sum("Budget extract", kind: .extract)
        let folder = try await model.organization.createFolder(name: "Projects", kind: .normal)
        let child = try await model.organization.createFolder(
            name: "Child", parent: folder.id, kind: .normal)
        try await model.organization.addMembership(item: inside.id, folder: child.id)
        try await model.organization.addMembership(item: inside.id, folder: folder.id)
        try await model.organization.addMembership(item: extract.id, folder: folder.id)

        let query = NotesAdvancedSearch(filter: NotesFilter(searchText: "budget", kind: .notes, folderId: folder.id),
                                        keyword: "")
        let json = String(data: try JSONEncoder().encode(query), encoding: .utf8)!
        let smart = try await model.organization.createFolder(
            name: "Project budgets", kind: .smart, queryJSON: json)
        let unreadable = try await model.organization.createFolder(
            name: "Broken query", kind: .smart, queryJSON: "{")

        model.rebuild()
        model.replaceItems([inside, outside, extract])
        await model.waitForSmartFolderCounts()
        #expect(model.smartFolderCounts[smart.id] == 1)
        #expect(model.smartFolderCounts[unreadable.id] == nil)

        model.replaceItems([outside, extract])
        await model.waitForSmartFolderCounts()
        #expect(model.smartFolderCounts[smart.id] == 0, "zero is a real badge count")

        try await model.organization.addMembership(item: outside.id, folder: folder.id)
        model.rebuild()
        await model.waitForSmartFolderCounts()
        #expect(model.smartFolderCounts[smart.id] == 1)
    }

    // MARK: - W6-S4: facet filters (quality / date)

    @Test func qualityAndDateFacetsNarrowDisplayed() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let hi = sumQ("hi", quality: 3, sortDate: 19750000)
        let lo = sumQ("lo", quality: 2, sortDate: 19750000)
        let old = sumQ("old", quality: 3, sortDate: 19500000)
        model.replaceItems([hi, lo, old])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)

        nav.filter.qualities = [3]
        #expect(Set(nav.displayed.map(\.title)) == ["hi", "old"])
        nav.filter.dateFrom = 19700000                            // 1970 onward
        #expect(nav.displayed.map(\.title) == ["hi"])             // old (1950) drops out
    }

    // MARK: - W6-S4: keyword FTS (relevance + intersection + clear)

    @Test func keywordSearchIntersectsAndRanksByRelevance() async throws {
        let (model, index, root) = try await makeModelWithIndex()
        defer { Task { await cleanup(root, index) } }
        let titleHit = UUID(), bodyHit = UUID(), unrelated = UUID()
        // "napoleon" in the TITLE (bm25 weight 10) outranks a body-only mention (weight 1).
        try await index.upsertBatch([
            row(bodyHit, title: "War notes", body: "a passing mention of napoleon here"),
            row(titleHit, title: "Napoleon Bonaparte", body: "empire"),
            row(unrelated, title: "Gardening", body: "tomatoes"),
        ])
        model.replaceItems([
            sum("War notes", kind: .note, id: bodyHit),
            sum("Napoleon Bonaparte", kind: .note, id: titleHit),
            sum("Gardening", kind: .note, id: unrelated),
        ])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)

        nav.searchText = "napoleon"
        await nav.runSearchAwaitingResult()
        #expect(nav.displayed.map(\.id) == [titleHit, bodyHit])   // title-hit first, unrelated excluded
        #expect(nav.sort.first?.field == .relevance)

        nav.searchText = ""
        await nav.runSearchAwaitingResult()
        #expect(nav.displayed.count == 3)                         // keyword cleared → all restored
        #expect(nav.sort.first?.field == .date)                   // relevance dropped
    }

    // MARK: - W6-S4: clear + save-as-smart-folder

    @Test func clearUserFiltersResetsFacetsKeepsKind() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        model.replaceItems([sum("a", kind: .note)])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.filter.qualities = [3]
        nav.filter.tags = ["X"]
        nav.searchText = "zzz"
        nav.sort = [NoteSortDescriptor(field: .relevance)]

        nav.clearUserFilters()
        #expect(nav.filter.qualities.isEmpty)
        #expect(nav.filter.tags.isEmpty)
        #expect(nav.searchText == "")
        #expect(nav.kindFilter == .notes)                         // kind preserved
        #expect(nav.sort.first?.field == .date)                   // relevance dropped
    }

    /// W40.fix-notes-filter-bar: the date range clears on its own, leaving the other facets.
    @Test func clearDateFilterKeepsOtherFacets() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        model.replaceItems([sum("a", kind: .note)])
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        #expect(!nav.hasDateFilter)
        #expect(!nav.hasUserFilters)
        nav.filter.dateFrom = 19600000
        nav.filter.dateTo = 19701231
        nav.filter.tags = ["X"]
        nav.searchText = "zzz"
        #expect(nav.hasDateFilter)

        nav.clearDateFilter()
        #expect(!nav.hasDateFilter)
        #expect(nav.filter.dateFrom == nil && nav.filter.dateTo == nil)
        #expect(nav.filter.tags == ["X"])
        #expect(nav.searchText == "zzz")
        #expect(nav.hasUserFilters)                               // the tag and keyword remain
    }

    /// One bound alone counts as a date filter, and Clear All sees every facet (round-up included).
    @Test func hasUserFiltersCoversEveryFacet() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.filter.dateTo = 19701231
        #expect(nav.hasDateFilter && nav.hasUserFilters)
        nav.clearUserFilters()
        #expect(!nav.hasUserFilters)
        nav.filter.roundup = true
        #expect(nav.hasUserFilters)
        nav.clearUserFilters()
        nav.kindFilter = .all                                    // kind is never a clearable filter
        #expect(!nav.hasUserFilters)
        nav.searchText = "   "
        #expect(!nav.hasUserFilters)
    }

    @Test func saveAsSmartFolderPersistsEffectiveQuery() async throws {
        let (model, index, root) = try await makeModel()
        defer { Task { await cleanup(root, index) } }
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        nav.filter.qualities = [3]
        nav.searchText = "brown"

        await nav.saveAsSmartFolder(named: "My Search")
        let smart = model.organization.folders.first { $0.kind == .smart && $0.name == "My Search" }
        #expect(smart != nil)
        let decoded = try #require(smart?.queryJSON
            .flatMap { try? JSONDecoder().decode(NotesAdvancedSearch.self, from: Data($0.utf8)) })
        #expect(decoded.rules.contains { $0.field == .quality && $0.qualities == [3] })
        // The search box is kept as the full-text rule it is (every column, last word a prefix), not a title.
        #expect(decoded.rules.contains { $0.field == .text && $0.op == .allWords && $0.text == "brown*" })
        #expect(decoded.rules.contains { $0.field == .kind && $0.kind == .note })   // the window's kind
    }

    // MARK: - W6-S4 helpers

    private func makeModelWithIndex() async throws -> (NotesModel, NotesIndex, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notes-fts-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.db"))
        try await index.open()
        let store = OrganizationStore(index: index)
        try await store.load(storeRoot: root)
        return (NotesModel(organization: store, index: index), index, root)
    }
    private func sumQ(_ title: String, kind: Item.Kind = .note, quality: Int?, sortDate: Int?,
                      id: UUID = UUID()) -> ItemSummary {
        let t = Date(timeIntervalSince1970: 0)
        return ItemSummary(id: id, title: title, kind: kind, date: nil, datePrecision: nil,
                           dateUncertain: false, sortDate: sortDate, quality: quality,
                           created: t, modified: t, mtime: 0, managedTags: [])
    }
    private func row(_ id: UUID, title: String, body: String, kind: Item.Kind = .note) -> NoteIndexRow {
        let t = Date(timeIntervalSince1970: 0)
        return NoteIndexRow(id: id, mtime: 0, title: title, kind: kind, tags: "",
                            body: body, date: nil, datePrecision: nil,
                            dateUncertain: false, sortDate: nil, quality: nil, created: t,
                            modified: t, managedTags: "[]", sourceCount: 0, fileRef: nil, capturedAt: .now)
    }
}
