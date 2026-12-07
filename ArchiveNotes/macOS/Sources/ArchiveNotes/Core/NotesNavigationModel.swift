// NotesNavigationModel.swift — per-window item-list view model (W6-S3/S4, 06-viewers §3/§4/§9).
//
// The shared `NotesModel` owns the org graph + the single item source (`allItems`) + the current
// folder/smart-folder scope; this object is per-window (@StateObject inside `NotesBrowserView`) and
// owns the list state that legitimately differs between the Notes and Extracts windows: the user
// filter (kind + tags + quality + date), the live keyword search, the sort, the selection, and the
// resulting `displayed` list. That split is what lets "two windows share one shell but differ by
// default kind" (06-viewers §1/§3) coexist with the single shared `NotesModel` that §16.1 mandates.
//
// W6-S4 layers onto the W6-S3 kind-filter + sort:
//   • a full `NotesFilter` (kind proxied by `kindFilter`, plus tags / qualities / date range);
//   • the shared folder/smart-folder SCOPE (`model.scope`) resolved to a subtree membership set;
//   • keyword full-text search (debounced, bm25 relevance) via `NotesModel.search`, intersected +
//     rank-ordered exactly like Reader's `NavigationModel` FTS pipeline.

import Foundation
import Combine
import ArchiveCore
import ArchiveNotesCore

/// Cancellation shared with a detached corpus-scale recompute. NSLock keeps the flag Sendable without
/// holding a lock across filtering or sorting work.
private final class NotesRecomputeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

@MainActor
final class NotesNavigationModel: ObservableObject {
    /// Shared source of items + org graph + scope (one instance for both windows). Strong ref is safe:
    /// the shared model never references back, so there is no retain cycle.
    let model: NotesModel

    /// This window's default item kind (Notes window → `.note`, Extracts window → `.extract`). Drives
    /// "New \(kind)" + which templates "New from Template" offers (§6). Distinct from the mutable
    /// `filter.kind`, which the user can retarget via the kind picker.
    let windowKind: Item.Kind

    /// The per-window user filter: kind (proxied by `kindFilter`) + tags + qualities + date range. Its
    /// `searchText` stays empty — the live keyword field (`searchText` below) drives FTS instead of a
    /// title substring, so body matches surface; `searchText` is only folded in on "Save as Smart
    /// Folder" so a persisted smart folder reproduces from durable data without the disposable index.
    @Published var filter: NotesFilter {
        didSet {
            guard filter != oldValue else { return }
            // Remember this window's kind featuring across launches (W7-S4). Only on a kind change,
            // and only when a persistence store was injected (the real app passes `.standard`; tests
            // pass nil so they neither read nor write `UserDefaults`).
            if !applyingLocation { restoringLocation = nil }
            if filter.kind != oldValue.kind, let store = kindPersistStore {
                NotesAppSettings.setWindowKindFilter(filter.kind, for: windowKind, into: store)
            }
            recompute()
        }
    }

    /// Which kinds this window shows. Proxies `filter.kind` so the segmented control's binding and the
    /// W6-S3 tests keep the stable `kindFilter` name while kind lives inside `NotesFilter` (§16.3).
    var kindFilter: KindFilter {
        get { filter.kind }
        set { filter.kind = newValue }
    }

    /// Raw keyword field text. A 150 ms debounce drives the FTS query (`runFullTextSearch`), matching
    /// Reader's as-you-type OCR search (`NavigationModel.swift:109-114`).
    @Published var historicalSpellingFolding = false {
        didSet {
            guard oldValue != historicalSpellingFolding else { return }
            if !searchText.isEmpty { runFullTextSearch() }
            refreshScopeTextHits(clearing: false)
        }
    }
    @Published var searchText: String = "" {
        didSet {
            if searchText != oldValue && !applyingLocation { restoringLocation = nil }
        }
    }

    /// Active multi-level sort (header-click drives this; `ColumnPickerHeaderView` sets the secondary).
    @Published var sort: [NoteSortDescriptor] = NotesSort.default {
        didSet { if sort != oldValue { recompute() } }
    }

    /// Filtered + sorted items for this window's table.
    @Published private(set) var displayed: [ItemSummary] = []

    /// The folder that supplied `displayed`, while a newer scope may still be recomputing.
    private(set) var displayedFolderID: UUID?

    /// Bumped whenever `displayed` changes, so the AppKit table rebuilds its O(N) id→row cache and
    /// diffs its snapshot only when needed (mirrors Reader's `NavigationModel.displayedGeneration`).
    @Published private(set) var displayedGeneration = 0

    /// Membership count per item id, for the "instances" column ("▣ N", blank if 1). Recomputed from
    /// the shared org graph each pass; membership mutation UI is W6-S5.
    @Published private(set) var instanceCounts: [UUID: Int] = [:]

    /// Last synchronous scheduling and state-application costs, used by the opt-in corpus-scale gate.
    private(set) var lastRecomputeSchedulingSeconds: TimeInterval = 0
    private(set) var lastRecomputeApplySeconds: TimeInterval = 0

    /// Rows selected in the table. A single-row selection loads that item into the detail pane.
    @Published var selection: Set<UUID> = [] {
        didSet {
            guard selection != oldValue else { return }
            passageRequest = nil
            currentPassageBlock = nil
            pendingReopenID = nil   // a choice made before the items arrived wins over the reopen
            guard let lastOpenStore else { return }
            if let id = selectedItemID {
                NotesAppSettings.setLastOpenItem(id, for: windowKind, into: lastOpenStore)
            } else if selection.isEmpty {
                NotesAppSettings.setLastOpenItem(nil, for: windowKind, into: lastOpenStore)
            }
        }
    }

    /// Where this window remembers the note it has open, so the next launch opens it again (owner, notes-2
    /// row 6). `nil` ⟹ neither read nor written (tests, and UITests unless they name a scratch suite).
    private let lastOpenStore: UserDefaults?
    /// The note to reopen once the store's items arrive. Dropped by any selection made first, and when the
    /// loaded store does not hold it.
    private var pendingReopenID: UUID?

    /// Per-window view mode: when true the item pane shows the templates manager instead of the note
    /// list (the sidebar "Templates" row / a folder's "Template ▸ Manage…" toggles it). W6-S6.
    var showingTemplates: Bool {
        get { paneMode == .templates }
        set { paneMode = newValue ? .templates : .notes }
    }

    /// Per-window view mode: when true the item pane shows the notes in the store's Trash, with Put
    /// Back and Empty Trash (the sidebar "Trash" row; W40.fix-notes-delete-undo). Setting
    /// `showingTemplates = false` (any folder or All Notes selection) leaves it too.
    var showingTrash: Bool {
        get { paneMode == .trash }
        set { paneMode = newValue ? .trash : .notes }
    }

    enum PaneMode: Equatable, Sendable { case notes, templates, trash }
    @Published var paneMode: PaneMode = .notes

    /// Set by File ▸ New Template…; the templates manager clears it and opens its New Template sheet
    /// (W40.fix-notes-templates).
    @Published var newTemplateRequested = false

    /// A pending single-item **delete-last-instance** confirmation (§3.6, W6-S5). Non-nil ⟹ the view
    /// MUST present the mandatory modal before anything is deleted; `nil` = nothing pending. (The
    /// batched folder-delete variant lives on the shared tree, since folder structure is shared.)
    @Published private(set) var pendingDeletion: PendingDeletion?
    private var queuedDeletions: ArraySlice<PendingDeletion> = []
    private var isConfirmingDeletion = false

    /// Whether an Undo's Put Back brought the note home, read by the Redo that follows it.
    final class DeleteHistoryStep { var putBack: [UUID] = [] }

    /// The item + folder whose removal would delete the item's sole remaining instance (§3.6), or a whole-item
    /// delete of one note or of several selected together (W49.notes-multiselect-actions: one prompt for them all).
    struct PendingDeletion: Identifiable, Equatable {
        let id = UUID()
        let itemId: UUID
        let folderId: UUID?
        let title: String
        let allInstances: Bool
        /// Every note this prompt deletes: `itemId` alone, or the selected notes of a bulk delete (always
        /// `allInstances`), in list order.
        let itemIds: [UUID]

        init(itemId: UUID, folderId: UUID?, title: String, allInstances: Bool = false) {
            self.itemId = itemId
            self.folderId = folderId
            self.title = title
            self.allInstances = allInstances
            self.itemIds = [itemId]
        }

        /// A whole-item delete of `itemIds` (at least one), every placement of each.
        init(batch itemIds: [UUID], title: String) {
            precondition(!itemIds.isEmpty)
            self.itemId = itemIds[0]
            self.folderId = nil
            self.title = title
            self.allInstances = true
            self.itemIds = itemIds
        }

        var isBatch: Bool { itemIds.count > 1 }
    }

    // MARK: FTS state (keyword search)

    /// Item ids matching the active keyword query (bm25). `nil` = no active query (don't intersect).
    private var ftsIDs: Set<UUID>? = nil
    /// bm25 position map (0 = best match) for the active query; empty when no ranked query is live.
    private var ftsRank: [UUID: Int] = [:]
    private(set) var searchExcerpts: [UUID: [SearchExcerpt.Segment]] = [:]
    /// Monotonic token so a slower older search can't overwrite a newer one's result.
    private var ftsGeneration = 0
    private var keywordSearchTask: Task<Void, Never>?
    /// Invalidates an older filter/sort pass when inputs change while a large pass is off-main.
    private var recomputeGeneration = 0
    private var pendingRecompute: Task<Void, Never>?
    private var pendingRecomputeCancellation: NotesRecomputeCancellation?

    /// Mirror of `model.scope` (the shared folder/smart-folder selection). Kept in sync from the
    /// publisher's DELIVERED value rather than read back from `model.scope`, because `@Published`
    /// emits in `willSet` — reading `model.scope` inside the sink would see the STALE prior value.
    private var scope: NotesAdvancedSearch?
    /// The index's answers for the scope's text rules (smart folder or unsaved Advanced Search), by rule id.
    private var scopeTextHits: [UUID: Set<UUID>] = [:]
    private var scopeTextGeneration = 0

    /// The Advanced Search form this window shows, or nil (W40.notes-advanced-search).
    @Published var advancedSearchRequest: AdvancedSearchRequest?

    struct AdvancedSearchRequest: Identifiable, Equatable {
        let id = UUID()
        var search: NotesAdvancedSearch
        /// The smart folder being edited, or nil for a new search.
        var editingId: UUID?
        var editingName: String = ""

        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }

    /// Where per-window kind featuring is persisted (W7-S4). `nil` ⟹ don't touch `UserDefaults` (tests);
    /// the real app injects `.standard` via `NotesBrowserView`.
    private let kindPersistStore: UserDefaults?

    private var cancellables: Set<AnyCancellable> = []

    init(model: NotesModel, defaultKind: ItemKindShell, persistingKindTo store: UserDefaults? = nil,
         rememberingLastOpenIn lastOpenStore: UserDefaults? = nil) {
        self.model = model
        let windowKind: Item.Kind = (defaultKind == .extract) ? .extract : .note
        self.windowKind = windowKind
        self.kindPersistStore = store
        self.lastOpenStore = lastOpenStore
        self.pendingReopenID = lastOpenStore.flatMap { NotesAppSettings.lastOpenItem(for: windowKind, from: $0) }
        // Restore this window's last-shown kind (W7-S4); fall back to the window default when never set
        // (or when no store is injected). Setting `filter` in init does NOT fire `didSet`, so restoring
        // never re-persists.
        let windowDefaultKind: KindFilter = (defaultKind == .extract) ? .extracts : .notes
        let restoredKind = store.flatMap { NotesAppSettings.windowKindFilter(for: windowKind, from: $0) }
        self.filter = NotesFilter(kind: restoredKind ?? windowDefaultKind)
        // Recompute whenever the shared item source changes (index load / refresh).
        model.$allItems
            .sink { [weak self] items in
                guard let self else { return }
                self.recompute(items: items)
                self.reopenLastItem(in: items)
                // An edit can change what a scope's text rules match; keep the old answers until the new arrive.
                if self.scope?.hasTextRules == true { self.refreshScopeTextHits(clearing: false) }
                // Body edits can change keyword matches and excerpts even when the same IDs remain visible.
                if !self.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    self.runFullTextSearch(preservingSort: true)
                }
            }
            .store(in: &cancellables)
        // Mirror the shared folder/smart-folder scope from the DELIVERED value (fresh; `@Published`
        // emits in willSet, so reading model.scope back here would be stale), then recompute.
        model.$scope
            .sink { [weak self] newScope in
                guard let self else { return }
                let textChanged = newScope?.textRules != self.scope?.textRules
                self.scope = newScope
                if textChanged { self.refreshScopeTextHits(clearing: true) }
                self.recompute()
            }
            .store(in: &cancellables)
        // Debounce the keyword field → FTS as-you-type (150 ms). The generation token inside
        // runFullTextSearch() handles superseded queries. dropFirst so the initial "" doesn't search.
        $searchText
            .dropFirst()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.runFullTextSearch() }
            .store(in: &cancellables)
        recompute()
    }

    // MARK: Workspace navigation

    @Published private(set) var passageRequest: NotesModel.OpenRequest?
    private var currentPassageBlock: Int?
    private var restoringLocation: NotesNavigationLocation?
    private var applyingLocation = false
    private var answeredKeyword = ""

    var location: NotesNavigationLocation {
        if let restoringLocation { return restoringLocation }
        return NotesNavigationLocation(
            windowKind: windowKind, scope: navigationScope, paneMode: paneMode,
            filter: filter, keyword: searchText, sort: sort,
            item: paneMode == .notes ? selectedItemID : nil, block: paneMode == .notes ? currentPassageBlock : nil
        )
    }

    private var navigationScope: NotesNavigationLocation.Scope {
        if let id = model.selectedFolderId { return .folder(id) }
        if let id = model.selectedSmartId { return .smartFolder(id) }
        if let search = model.scope { return .search(search) }
        return .allNotes
    }

    var enclosingScope: NotesNavigationLocation.Scope? {
        if paneMode != .notes { return .allNotes }
        if let item = selectedItemID {
            let folders = model.organization.foldersContaining(item: item)
            if folders.count == 1, let folder = folders.first { return .folder(folder) }
        }
        switch navigationScope {
        case .folder(let id):
            let parent = model.organization.folders.first { $0.id == id }?.parentId
            if selectedItemID != nil { return .folder(id) }
            if let parent, parent != OrganizationStore.allNotesFolderId { return .folder(parent) }
            return .allNotes
        case .allNotes: return selectedItemID == nil ? nil : .allNotes
        case .smartFolder, .search: return .allNotes
        }
    }

    func visitScope(_ scope: NotesNavigationLocation.Scope, deselect: Bool = false) {
        let origin = location
        guard scope != navigationScope || paneMode != .notes || deselect else { return }
        restoringLocation = nil
        paneMode = .notes
        if deselect { select(nil) }
        applyScope(scope)
        model.navigationHistory.visit(from: origin, to: location)
    }

    func visitPane(_ mode: PaneMode) {
        guard paneMode != mode else { return }
        let origin = location
        restoringLocation = nil
        paneMode = mode
        model.navigationHistory.visit(from: origin, to: location)
    }

    func visitSelection(_ ids: Set<UUID>) {
        guard selection != ids else { return }
        let origin = location
        restoringLocation = nil
        selection = ids
        model.navigationHistory.visit(from: origin, to: location)
    }

    /// Gather the source context before a cross-window jump can widen the shared folder scope.
    func openLink(id: UUID, block: Int?) {
        model.openItem(id: id, block: block, origin: location)
    }

    func visitOpenRequest(_ request: NotesModel.OpenRequest) {
        let origin = request.origin ?? location
        restoringLocation = nil
        revealForOpen(request.id)
        select(request.id)
        currentPassageBlock = request.block
        passageRequest = request
        model.navigationHistory.visit(from: origin, to: location)
    }

    func neighbor(_ offset: Int) -> UUID? {
        guard paneMode == .notes, let id = selectedItemID,
              let row = displayed.firstIndex(where: { $0.id == id }),
              displayed.indices.contains(row + offset) else { return nil }
        return displayed[row + offset].id
    }

    func historyDestination(_ direction: NotesNavigationHistory.Direction) -> NotesNavigationLocation? {
        model.navigationHistory.destination(direction, from: location) { destination in
            if let id = destination.item, !model.allItems.contains(where: { $0.id == id }) { return false }
            switch destination.scope {
            case .folder(let id):
                return model.organization.folders.contains { $0.id == id && $0.kind == .normal }
            case .smartFolder(let id): return model.smartQuery(id) != nil
            case .allNotes, .search: return true
            }
        }
    }

    func restoreLocation(_ destination: NotesNavigationLocation) {
        applyingLocation = true
        restoringLocation = destination
        select(nil)
        paneMode = destination.paneMode
        clearUserFilters()
        filter = destination.filter
        searchText = destination.keyword
        sort = destination.sort
        applyScope(destination.scope)
        applyingLocation = false
        recompute()
    }

    private func applyScope(_ scope: NotesNavigationLocation.Scope) {
        switch scope {
        case .allNotes: model.setAllNotesScope()
        case .folder(let id): model.setFolderScope(id)
        case .smartFolder(let id): model.applySmartScope(id)
        case .search(let search): model.runAdvancedSearch(search)
        }
    }

    private func finishRestoringLocation(visibleIDs: Set<UUID>) {
        guard !applyingLocation, let destination = restoringLocation else { return }
        guard destination.scope == navigationScope else {
            restoringLocation = nil
            return
        }
        guard destination.keyword.trimmingCharacters(in: .whitespaces) == answeredKeyword,
              scope?.textRules.allSatisfy({ scopeTextHits[$0.id] != nil }) != false
        else { return }
        restoringLocation = nil
        guard let id = destination.item, visibleIDs.contains(id) else { return }
        select(id)
        currentPassageBlock = destination.block
        passageRequest = model.makePassageRequest(id: id, block: destination.block)
    }

    /// Keep the passage in history while consuming its one-shot scroll. A reload or style switch
    /// will then preserve the reader's current scroll position.
    @discardableResult
    func finishPassageScroll(token: Int) -> Bool {
        guard passageRequest?.token == token else { return false }
        passageRequest = nil
        return true
    }

    // MARK: Selection → detail

    /// The single selected item (nil unless exactly one row is selected), resolved from the shared
    /// item source. The detail pane renders this; multi-select shows no single detail.
    var selectedItemID: UUID? { selection.count == 1 ? selection.first : nil }
    var selectedSummary: ItemSummary? {
        guard let id = selectedItemID else { return nil }
        return model.allItems.first { $0.id == id }
    }

    /// What this window's editor holds, reported by `NoteEditorPane` in the same call that changes it (nil while
    /// no editor is mounted). See `detailItemID`.
    @Published var editorBody: EditorBody?
    struct EditorBody: Equatable {
        /// The item whose body the editor shows.
        var loadedID: UUID?
        /// The selection the editor last finished switching to (`NoteBodyEditorModel.settledSelection`).
        var settled: NoteBodyEditorModel.SettledSelection?
    }

    /// The item the detail pane's header and inspectors describe: the selection once the editor has settled on
    /// it, and until then the item whose body the editor still shows. The body loads asynchronously, so showing
    /// the selection at once drew the new note's header over the previous note's body for 100–200 ms on every
    /// note change (W40.fix-notes-inspector-jitter). A failed load or a refused save settles too, so the header
    /// never stays on a note the user has left. nil while no editor is mounted (nothing is shown under it).
    var detailItemID: UUID? {
        guard let editorBody else { return nil }
        return editorBody.settled == .init(id: selectedItemID) ? selectedItemID : editorBody.loadedID
    }
    /// The editor has not yet settled on the selection: the header then keeps its place but names nothing, rather
    /// than reading "No note selected" over a note that is about to open.
    var detailSwitchPending: Bool { editorBody?.settled != .init(id: selectedItemID) }
    var detailSummary: ItemSummary? {
        guard let id = detailItemID else { return nil }
        return model.allItems.first { $0.id == id }
    }

    /// Open the note this window had open when Notes last quit, once the store's items hold it. Selecting it is
    /// enough: the editor loads the selection. An item of a kind the window no longer shows is left closed, as
    /// it has no row to select. An empty item set is the store not yet read, so the reopen waits for it.
    private func reopenLastItem(in items: [ItemSummary]) {
        guard let id = pendingReopenID, !items.isEmpty else { return }
        pendingReopenID = nil
        guard selection.isEmpty, let item = items.first(where: { $0.id == id }) else { return }
        switch (filter.kind, item.kind) {
        case (.all, _), (.notes, .note), (.extracts, .extract): select(id)
        default: break
        }
    }

    /// Select a single item (context-menu "Open" / double-click). Loads it into the detail pane.
    func select(_ id: UUID?) {
        selection = id.map { [$0] } ?? []
    }

    /// Bumped to move the keyboard into the note's editor: a double-click on a row away from its title, Date or
    /// Tags cell, or the row menu's Open (W49.notes-polish-small). `NoteEditorPane` takes focus once the selected
    /// note's body is loaded.
    @Published private(set) var editorFocusRequest: Int?
    private var editorFocusSequence = 0

    func requestEditorFocus() {
        editorFocusSequence &+= 1
        editorFocusRequest = editorFocusSequence
    }

    func cancelEditorFocus() { editorFocusRequest = nil }

    @Published private(set) var searchFocusRequest = 0
    private var consumedSearchFocusRequest = 0

    func requestSearchFocus() { searchFocusRequest &+= 1 }

    func takeSearchFocusRequest(_ request: Int) -> Bool {
        guard request == searchFocusRequest, request != consumedSearchFocusRequest else { return false }
        consumedSearchFocusRequest = request
        return true
    }

    func cancelSearchFocus() { consumedSearchFocusRequest = searchFocusRequest }

    // MARK: Metadata edits (front-matter date + front-matter-backed Quality mirror)

    /// Set the date + precision for `id`, forwarding to the shared model (§16.1). The metadata inspector
    /// composes the canonical string for the chosen precision; the model normalizes + persists + re-indexes.
    @discardableResult
    func setDate(_ date: String?, precision: Item.DatePrecision?, for id: UUID) async -> Bool {
        await model.setDate(date, precision: precision, for: id)
    }

    /// Toggle the "date uncertain" flag for `id` (italic date; still sorts by its value).
    func setDateUncertain(_ uncertain: Bool, for id: UUID) async {
        await model.setDateUncertain(uncertain, for: id)
    }

    /// Choose the display calendar for `id` (W24.cal1-toggle); `standard` clears it.
    func setDisplayCalendar(_ calendar: DisplayCalendar?, for id: UUID) async {
        await model.setDisplayCalendar(calendar, for: id)
    }

    /// Set or clear the sent-with (covering letter) date for `id` (W37.dual-date).
    func setSentWith(_ date: String?, precision: Item.DatePrecision?, for id: UUID) async {
        await model.setSentWith(date, precision: precision, for: id)
    }

    /// Toggle the sent-with date's own uncertainty flag for `id`.
    func setSentWithUncertain(_ uncertain: Bool, for id: UUID) async {
        await model.setSentWithUncertain(uncertain, for: id)
    }

    @discardableResult
    func setRoundup(_ roundup: Bool, for id: UUID) async -> Bool {
        await model.setRoundup(roundup, for: id)
    }

    /// Set 0...3 Quality for `id`. The model persists front matter and mirrors valid Q1...Q3 plus the
    /// date's existing Year/Month/Day/Decade facets onto this note's own `.md`.
    func setQuality(_ quality: Int?, for id: UUID) async {
        await model.setQuality(quality, for: id)
    }

    // MARK: Bulk edits of a multi-selection (W49.notes-multiselect-actions)

    /// Set Quality on every note in `ids`, one note's atomic save and Finder mirror at a time, as a single
    /// note's is: each note's write stands on its own, so a failed one leaves the others set.
    func setQuality(_ quality: Int?, for ids: [UUID]) async {
        for id in ids { await model.setQuality(quality, for: id) }
    }

    /// Add `tag` to every note in `ids` (a delta on each note's latest front matter, as the tag bar's add is).
    /// Returns the notes it could not be saved on.
    @discardableResult
    func addTag(_ tag: String, to ids: [UUID]) async -> [UUID] {
        var failed: [UUID] = []
        for id in ids where !(await model.addTag(tag, to: id)) { failed.append(id) }
        reportBulkTagFailure(failed.count, of: ids.count, verb: "add the tag to")
        return failed
    }

    /// Remove `tag` from every note in `ids` that has it. Returns the notes it could not be saved on.
    @discardableResult
    func removeTag(_ tag: String, from ids: [UUID]) async -> [UUID] {
        // The token `NotesModel.removeTag` removes, so a note that would be saved unchanged is not rewritten.
        guard let token = NotesTagVocabulary.normalizedSubjects([tag]).first else { return [] }
        let holders = ids.filter { id in
            model.allItems.first { $0.id == id }.map {
                NotesTagVocabulary.normalizedSubjects($0.managedTags).contains(token)
            } ?? true
        }
        var failed: [UUID] = []
        for id in holders where !(await model.removeTag(tag, from: id)) { failed.append(id) }
        reportBulkTagFailure(failed.count, of: holders.count, verb: "remove the tag from")
        return failed
    }

    // MARK: Rename or merge a subject across the library (W40.tag-rename-suite)

    /// Renames every subject in `olds` to `typed` on every note and extract carrying one, recording it for the other
    /// apps, as one Undo step. Merging is renaming into a subject already in use.
    @discardableResult
    func renameSubjects(_ olds: [String], to typed: String, undo: UndoManager?) async -> SubjectRenameOutcome? {
        guard let outcome = await model.renameSubjects(olds, to: typed), !outcome.changed.isEmpty else { return nil }
        if let undo { registerUndoOfRename(outcome, with: undo) }
        return outcome
    }

    /// Applies another app's recorded change here, as one Undo step (not recorded again).
    @discardableResult
    func applyTagChange(_ offer: TagChangeOffer, undo: UndoManager?) async -> SubjectRenameOutcome? {
        guard let outcome = await model.applyTagChange(offer), !outcome.changed.isEmpty else { return nil }
        if let undo { registerUndoOfRename(outcome, with: undo) }
        return outcome
    }

    /// The Tags window's Show Notes: the notes list filtered to the one tag alone (any search, folder or other filter
    /// cleared, so none hides a note carrying it).
    func showNotes(withTag tag: String) {
        paneMode = .notes
        filter = NotesFilter(kind: filter.kind)
        filter.tags = [tag]
    }

    /// Edit ▸ Undo Rename Tag for a change made in this window (`NotesModel.registerUndoOfRename`), its steps run
    /// one after another with this window's deletes (`enqueueDeleteHistory`).
    private func registerUndoOfRename(_ outcome: SubjectRenameOutcome, with undo: UndoManager) {
        model.registerUndoOfRename(outcome, with: undo) { [weak self] step in self?.enqueueDeleteHistory(step) }
    }
    // Queued on `enqueueDeleteHistory`, so Undo and Redo of renames and of deletes run one after another.

    private func reportBulkTagFailure(_ failed: Int, of total: Int, verb: String) {
        guard failed > 0, total > 1 else { return }
        model.statusMessage = "Couldn't \(verb) \(failed) of \(total) notes. The others were saved."
    }

    // MARK: Sort control (from the table header)

    func setSort(_ descriptors: [NoteSortDescriptor]) {
        guard !descriptors.isEmpty else { return }
        sort = descriptors
    }

    // MARK: Filter control (from the filter bar)

    /// Something beyond the always-visible kind control is set, so Clear All has an effect.
    var hasUserFilters: Bool {
        filter != NotesFilter(kind: filter.kind)
            || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A From or To year is set, so the date range's clear button shows.
    var hasDateFilter: Bool { filter.dateFrom != nil || filter.dateTo != nil }

    /// Drop the year range alone, leaving every other filter and the keyword in place
    /// (W40.fix-notes-filter-bar: "a simple way to clear the date filtering").
    func clearDateFilter() {
        filter.dateFrom = nil
        filter.dateTo = nil
        filter.dateRangeRole = .own
    }

    /// Reset the per-window user filter + keyword to neutral, keeping the window's kind by default.
    /// Like Reader's `clearUserFilters`, this invalidates any in-flight search and drops relevance sort.
    func clearUserFilters(kind: KindFilter? = nil) {
        keywordSearchTask?.cancel()
        answeredKeyword = ""
        ftsGeneration &+= 1        // invalidate any in-flight FTS result so it can't repopulate
        ftsIDs = nil
        ftsRank = [:]
        searchExcerpts = [:]
        searchText = ""
        if sort.first?.field == .relevance { sort = NotesSort.default }
        filter = NotesFilter(kind: kind ?? filter.kind)   // triggers didSet → recompute (if changed)
        recompute()                                // ensure a recompute even when filter was already neutral
    }

    // MARK: What is in effect (W40.fix-notes-clear-all-advanced)

    /// Clear All's effect: the filter bar and search box, and an Advanced Search run without saving (owner,
    /// notes-2 row 26). A folder or smart folder is where the list looks, chosen in the sidebar, so it stays,
    /// as in the Reader.
    func clearAll() {
        clearUserFilters()
        if model.scopeIsUnsavedSearch { model.setAllNotesScope() }
    }

    /// Clear All has something to clear.
    var canClearAll: Bool { hasUserFilters || model.scopeIsUnsavedSearch }

    var clearAllHelp: String {
        if let name = selectedSmartFolderName {
            return "Clear every filter and the search, returning to the smart folder \u{201C}\(name)\u{201D}'s own rules"
        }
        return "Clear every filter, the search and an Advanced Search. Each chip's \u{2715} clears just that one"
    }

    /// Filters and searches shown in the bar's In effect row, as the Reader shows them.
    var activeFilterChips: [NotesActiveFilterChip] {
        NotesActiveFilterChip.chips(filter: filter, keyword: searchText,
                                    advancedSearch: model.scopeIsUnsavedSearch ? scope : nil,
                                    smartFolderName: selectedSmartFolderName)
    }

    private var selectedSmartFolderName: String? {
        guard let id = model.selectedSmartId else { return nil }
        return model.organization.folders.first { $0.id == id }?.name
    }

    /// A chip's ✕: turn that one filter or search off, leaving the rest.
    func removeFilter(_ facet: NotesFilterFacet) {
        switch facet {
        case .advancedSearch, .smartFolder:
            visitScope(.allNotes)
        case .keyword:
            keywordSearchTask?.cancel()
            answeredKeyword = ""
            ftsGeneration &+= 1
            ftsIDs = nil
            ftsRank = [:]
            searchExcerpts = [:]
            searchText = ""
            if sort.first?.field == .relevance { sort = NotesSort.default }
            filter = filter.removing(facet)
            recompute()
        default:
            filter = filter.removing(facet)
        }
    }

    /// Make `id` reachable in this window's list before an open request selects it (W7-S3).
    /// Clears filters when the current list inputs hide the target. The displayed rows can still
    /// belong to an older computation. When the shared folder/smart-folder scope also hides it,
    /// widen that scope to All Notes so the open note has a highlighted row.
    /// The scope is shared, so the other window's list and sidebar selection follow it.
    /// Returns whether the scope was widened.
    @discardableResult
    func revealForOpen(_ id: UUID) -> Bool {
        guard let target = model.allItems.first(where: { $0.id == id }) else { return false }
        let scopeHidesTarget = scopeHasUnansweredTextRules
            || NotePassageResolve.scopeHides(target, scope: scope, context: scopeRuleContext)
        let filterItemIDs = filter.folderId.map { model.organization.subtreeItemIDs(of: $0) }
        if scopeHidesTarget || !filter.matches(target, folderItemIDs: filterItemIDs) || ftsIDs?.contains(id) == false {
            let targetKind: KindFilter = target.kind == .note ? .notes : .extracts
            clearUserFilters(kind: filter.kind == .all ? .all : targetKind)
        }
        guard scopeHidesTarget else { return false }
        model.setAllNotesScope()
        model.statusMessage = NotePassageResolve.scopeWidenedStatus
        return true
    }

    /// Persist what the list shows (the shared scope narrowed by this window's filter bar and search box) as
    /// a root-level smart folder (06-viewers §4, "Save as Smart Folder"). The search box is kept as the text
    /// rule it is, so the smart folder finds what the list shows rather than a title substring.
    func saveAsSmartFolder(named name: String) async {
        await model.createSmartFolder(name: name, query: effectiveSearch)
    }

    /// The shared scope narrowed by this window's filter bar and search box: what the list shows, as rules.
    var effectiveSearch: NotesAdvancedSearch {
        (scope ?? NotesAdvancedSearch()).narrowed(by: NotesAdvancedSearch(filter: filter, keyword: searchText))
    }

    // MARK: Advanced Search (W40.notes-advanced-search)

    /// Open the form on what the list shows, less the window's kind control (which stays on the window), or on
    /// the starter rows when nothing narrows the list.
    func openAdvancedSearch() {
        var shown = (scope ?? NotesAdvancedSearch())
            .narrowed(by: NotesAdvancedSearch(filter: filter, keyword: searchText, includingKind: false))
        if !shown.isActive { shown = .starter }
        advancedSearchRequest = AdvancedSearchRequest(search: shown)
    }

    /// Open the form on smart folder `id`'s rules, to save them in place.
    func editSmartFolder(_ id: UUID) {
        guard let search = model.smartQuery(id),
              let name = model.organization.folders.first(where: { $0.id == id })?.name else {
            model.statusMessage = "This smart folder's saved query is unreadable."
            return
        }
        advancedSearchRequest = AdvancedSearchRequest(search: search.isActive ? search : .starter,
                                                      editingId: id, editingName: name)
    }

    /// Show the form's rules as the list: the shared scope becomes them, and this window's filter bar and search
    /// box are cleared (the form opened with them folded in), its kind control kept.
    func runAdvancedSearch(_ search: NotesAdvancedSearch) {
        let origin = location
        restoringLocation = nil
        clearUserFilters()
        paneMode = .notes
        select(nil)
        model.runAdvancedSearch(search)
        model.navigationHistory.visit(from: origin, to: location)
    }

    /// Save the form's rules as a new smart folder and open it.
    func saveAdvancedSearch(_ search: NotesAdvancedSearch, name: String) async {
        guard let id = await model.createSmartFolder(name: name, query: search) else { return }
        let origin = location
        restoringLocation = nil
        clearUserFilters()
        paneMode = .notes
        select(nil)
        model.applySmartScope(id)
        model.navigationHistory.visit(from: origin, to: location)
    }

    func updateSmartFolder(_ id: UUID, search: NotesAdvancedSearch) async {
        await model.updateSmartFolder(id, query: search)
    }

    /// How many items `search` matches in this window (the form's live count): its rules and the window's kind
    /// control, which Search leaves in place; the rest of the filter bar is cleared by Search, so it is not applied.
    func countMatches(_ search: NotesAdvancedSearch) async -> Int {
        let hits = await model.textHits(for: search, historicalSpelling: historicalSpellingFolding)
        let context = NotesRuleContext(textHits: hits, folderItems: model.folderItems(for: search))
        let kind = NotesFilter(kind: filter.kind)
        return model.allItems.reduce(0) {
            $0 + (search.matches($1, context) && kind.matches($1, folderItemIDs: nil) ? 1 : 0)
        }
    }

    /// Re-run the scope's text rules through the index, then recompute. `clearing` drops the old answers first
    /// (a new scope); an edit keeps them until the new ones arrive.
    private func refreshScopeTextHits(clearing: Bool) {
        scopeTextGeneration &+= 1
        let generation = scopeTextGeneration
        if clearing { scopeTextHits = [:] }
        guard let scope, scope.hasTextRules else { return }
        let historicalSpelling = historicalSpellingFolding
        scopeTextTask = Task { [weak self] in
            guard let self else { return }
            let hits = await self.model.textHits(for: scope, historicalSpelling: historicalSpelling)
            guard generation == self.scopeTextGeneration else { return }
            self.scopeTextHits = hits
            self.recompute()
        }
    }
    private var scopeTextTask: Task<Void, Never>?

    /// Await the scope's text-rule answers and the recompute they start (tests).
    func waitForScopeTextHits() async {
        await scopeTextTask?.value
        await waitForPendingRecompute()
    }

    // MARK: Replication + delete-last-instance guard (W6-S5, Tier-2 — 06-viewers §5)

    /// The folders an item belongs to — the "Show all locations" inspector (§5). Only normal folders
    /// hold memberships (smart folders are queries), sorted by localized name.
    func locations(of itemId: UUID) -> [VFolder] {
        let ids = Set(model.organization.foldersContaining(item: itemId))
        return model.organization.folders
            .filter { ids.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Is `folderId` a normal (item-holding) folder? Smart folders + the All-Notes pseudo-root are
    /// queries, not containers, so a drop / "Add to Folder" onto them is refused (§5).
    func isNormalFolder(_ folderId: UUID) -> Bool {
        model.organization.folders.first { $0.id == folderId }?.kind == .normal
    }

    func removeMembership(_ itemId: UUID, from folderId: UUID) async {
        await removeMemberships([itemId], from: folderId)
    }

    /// Unlink replicants quietly and ask about each last instance (§3.6). The organization store
    /// checks the specific pair and leaves a sole membership intact until confirmed.
    func removeMemberships(_ itemIds: [UUID], from folderId: UUID) async {
        var soleInstances: [UUID] = []
        for itemId in itemIds {
            do {
                switch try await model.organization.removeMembership(item: itemId, folder: folderId) {
                case .removed, .notPresent:
                    model.rebuild(); recompute(); model.adoptMirrorFailure()
                case .wasLastInstance:
                    soleInstances.append(itemId)
                }
            } catch {
                model.statusMessage = "Couldn't remove the note from the folder."
            }
        }
        guard !soleInstances.isEmpty else { return }
        let titles = model.titles(for: soleInstances)
        enqueueDeletions(zip(soleInstances, titles).map { itemId, title in
            PendingDeletion(itemId: itemId, folderId: folderId, title: title)
        })
    }

    /// Stage a whole-item delete from the row context menu. Nothing is changed until the user confirms.
    func requestDeleteItem(_ itemId: UUID) {
        let title = model.allItems.first { $0.id == itemId }?.title ?? ""
        enqueueDeletions([PendingDeletion(itemId: itemId, folderId: nil,
                                          title: title.isEmpty ? "Untitled" : title, allInstances: true)])
    }

    /// Stage a whole-item delete of the selected notes: one note asks as before, several ask once for them all
    /// (W49.notes-multiselect-actions). Nothing is changed until the user confirms.
    func requestDeleteItems(_ itemIds: [UUID]) {
        var seen = Set<UUID>()
        let ids = itemIds.filter { seen.insert($0).inserted }
        guard let first = ids.first else { return }
        guard ids.count > 1 else { requestDeleteItem(first); return }
        enqueueDeletions([PendingDeletion(batch: ids, title: "\(ids.count) notes")])
    }

    private func enqueueDeletions(_ requests: [PendingDeletion]) {
        queuedDeletions.append(contentsOf: requests)
        if pendingDeletion == nil { advanceDeletionQueue() }
    }

    private func advanceDeletionQueue() {
        pendingDeletion = queuedDeletions.popFirst()
        if queuedDeletions.isEmpty { queuedDeletions = [] }
    }

    /// Confirm the currently presented note (test/programmatic entry point).
    func confirmPendingDeletion() async {
        guard let pending = pendingDeletion else { return }
        await confirmPendingDeletion(pending)
    }

    /// Only the current prompt can be answered. Keep it current until the fresh membership check
    /// and any Trash move finish, so the next prompt gets its own decision.
    @discardableResult
    func confirmPendingDeletion(_ pending: PendingDeletion) async -> Bool {
        !(await confirmPendingDeletionTrashing(pending)).isEmpty
    }

    /// As `confirmPendingDeletion`, returning the notes that reached the Trash, so the view offers Undo for
    /// exactly those.
    func confirmPendingDeletionTrashing(_ pending: PendingDeletion) async -> [UUID] {
        guard pendingDeletion?.id == pending.id, !isConfirmingDeletion else { return [] }
        isConfirmingDeletion = true
        defer {
            isConfirmingDeletion = false
            advanceDeletionQueue()
        }
        return await confirmDeletionTrashing(pending)
    }

    /// Perform a confirmed delete-last-instance for a specific pending item. The alert may be **stale**
    /// by the time it is confirmed — the other window can replicate, move, or remove the note while it
    /// sits open — so the verdict is taken from the membership the removal *actually applied to*, in one
    /// `OrganizationStore` call. If it is still the last placement, keep it until the file and its
    /// receipt reach the Trash. Otherwise unlink the replicated placement or ignore a stale request.
    ///
    /// W23.h3-fu: a last-placement verdict is only worth as much as its shelf life, and the trash below
    /// is a suspension point on a reentrant actor — so
    /// the hard-delete window opens before the fresh verdict, drains any add/move already in flight,
    /// and stays open until the note is gone. Later adds and moves are refused throughout that window.
    ///
    /// Returns `true` when the note reached the Trash, so the view can offer Edit ▸ Undo (a Put Back)
    /// for exactly the deletes that happened (W40.fix-notes-delete-undo).
    @discardableResult
    func confirmDeletion(_ pending: PendingDeletion) async -> Bool {
        !(await confirmDeletionTrashing(pending)).isEmpty
    }

    /// As `confirmDeletion`, returning the notes that reached the Trash. A bulk delete holds the hard-delete
    /// window for every selected note for the whole call. Each note's folders are recorded in its
    /// Trash receipt before the move, and a failed move leaves its placements intact.
    @discardableResult
    func confirmDeletionTrashing(_ pending: PendingDeletion) async -> [UUID] {
        do { try await model.organization.beginItemPlacementChange() }
        catch { model.report(error, "move the note to Trash"); return [] }
        defer { model.organization.endItemPlacementChange() }
        let ids = pending.itemIds.filter {
            !model.organization.isHardDeleting($0) && !model.puttingBackNoteIDs.contains($0)
        }
        guard !ids.isEmpty else { return [] }
        model.organization.beginHardDelete(ids)
        defer { model.organization.endHardDelete(ids) }
        if pending.allInstances {
            // Drain any earlier placement writes before the model records the folders for Put Back.
            var ready: [UUID] = []
            for id in ids {
                do {
                    try await model.organization.drainMembershipWritesForConfirmedDelete(item: id)
                    ready.append(id)
                } catch {
                    continue
                }
            }
            if ready.count < ids.count {
                let kept = ids.count - ready.count
                model.statusMessage = ids.count == 1
                    ? "Couldn't remove the note from its folders. The note is still on disk."
                    : "Couldn't remove \(kept) of \(ids.count) notes from their folders. Those notes are still on disk."
                model.rebuild(); recompute(); model.adoptMirrorFailure()
                guard !ready.isEmpty else { return [] }
            }
            let survived = Set(await model.trashItems(ready) { id in
                try await self.model.organization.removeAllMembershipsForConfirmedDelete(item: id)
            })
            recompute()
            model.adoptMirrorFailure()
            return ready.filter { !survived.contains($0) }
        }
        guard let folderId = pending.folderId else { return [] }
        do {
            try await model.organization.drainMembershipWritesForConfirmedDelete(item: pending.itemId)
            switch try await model.organization.removeMembership(
                item: pending.itemId, folder: folderId) {
            case .removed:
                // A replica appeared between the modal and this confirm — just unlink; do NOT delete.
                model.rebuild(); recompute(); model.adoptMirrorFailure(); return []
            case .notPresent:
                // A STALE alert: the other window already moved or removed this membership, so nothing
                // was removed here and the note may still be filed elsewhere. Keep it (W23.h3).
                model.rebuild(); recompute(); return []
            case .wasLastInstance:
                break                                   // keep the placement until the Trash move succeeds
            }
        } catch { model.statusMessage = "Couldn't remove the note from the folder."; return [] }
        let survived = await model.trashItems([pending.itemId]) { id in
            _ = try await self.model.organization.removeConfirmedLastMembership(item: id, folder: folderId)
        }
        recompute()
        // A committed membership removal may still be waiting on organization.json (W23.m10).
        model.adoptMirrorFailure()
        return survived.isEmpty ? [pending.itemId] : []
    }

    /// Skip just this note and offer the next queued confirmation.
    func cancelPendingDeletion(_ pending: PendingDeletion? = nil) {
        guard let current = pendingDeletion, pending == nil || pending?.id == current.id,
              !isConfirmingDeletion else { return }
        advanceDeletionQueue()
    }

    /// The notes Edit ▸ Delete… (⌘⌫) asks to delete: the selected rows of the note list in list order, or empty
    /// when the list is not showing (W40.fix-notes-delete-redo, notes-2 row 16; several since
    /// W49.notes-multiselect-actions).
    var deletableSelection: [UUID] {
        guard paneMode == .notes else { return [] }
        if selection.count == 1, let only = selection.first { return [only] }
        return exportableSelection
    }

    /// What File ▸ Export… and Print… act on (W49.notes-export-print): the selected rows, in list order. Empty
    /// while the list is not showing (templates, the Trash).
    var exportableSelection: [UUID] {
        guard paneMode == .notes, !selection.isEmpty else { return [] }
        return displayed.lazy.filter { self.selection.contains($0.id) }.map(\.id)
    }

    /// What File ▸ Export Listed… acts on: every row the list shows, which is the selected folder after the filters.
    var exportableListed: [UUID] {
        guard paneMode == .notes else { return [] }
        return displayed.map(\.id)
    }

    // MARK: Undo and Redo of a delete (W40.fix-notes-delete-undo, W40.fix-notes-delete-redo)

    /// Edit ▸ Undo after a delete that reached the Trash: Put Back. Each step registers its opposite while
    /// the manager is undoing or redoing, so it lands on the other stack, and the steps run one after
    /// another, so a quick Undo-Redo-Undo cannot put a note back before it reached the Trash.
    func registerUndoOfDelete(_ itemId: UUID, title: String, with undo: UndoManager) {
        registerUndoOfDelete([itemId], title: title, with: undo)
    }

    /// One Undo for every note a confirmed delete sent to the Trash, a bulk delete's included
    /// (W49.notes-multiselect-actions): Edit ▸ Undo puts them all back in one step.
    func registerUndoOfDelete(_ itemIds: [UUID], title: String, with undo: UndoManager) {
        guard !itemIds.isEmpty else { return }
        // The manager is held weakly: it keeps these handlers, so a strong capture would never be freed.
        undo.registerUndo(withTarget: model) { [weak self, weak undo] model in
            guard let self, let undo else { return }
            let putBack = DeleteHistoryStep()
            self.registerRedoOfDelete(itemIds, title: title, with: undo, ifPutBack: putBack)
            self.enqueueDeleteHistory {
                let restored = Set(await model.putBack(itemIds))
                putBack.putBack = itemIds.filter { restored.contains($0) }
            }
        }
        undo.setActionName(Self.deleteActionName(itemIds.count))
    }

    /// Edit ▸ Redo after that Undo: the note goes to the Trash again (notes-2 row 17), through the same
    /// guarded delete as a confirmed one — every placement Put Back made is removed first, so the note
    /// never reaches the Trash still filed, including a folder it was added to after the Undo, as Finder's
    /// Redo of a Move to Trash does. Only a note this Undo actually brought back is deleted.
    private func registerRedoOfDelete(_ itemIds: [UUID], title: String, with undo: UndoManager,
                                      ifPutBack putBack: DeleteHistoryStep) {
        undo.registerUndo(withTarget: model) { [weak self, weak undo] _ in
            guard let self, let undo else { return }
            self.registerUndoOfDelete(itemIds, title: title, with: undo)
            self.enqueueDeleteHistory {
                let again = putBack.putBack
                guard !again.isEmpty else { return }
                let pending = again.count == 1
                    ? PendingDeletion(itemId: again[0], folderId: nil, title: title, allInstances: true)
                    : PendingDeletion(batch: again, title: title)
                await self.confirmDeletionTrashing(pending)
            }
        }
        undo.setActionName(Self.deleteActionName(itemIds.count))
    }

    private static func deleteActionName(_ count: Int) -> String {
        count == 1 ? "Delete Note" : "Delete \(count) Notes"
    }

    private var deleteHistoryTail: Task<Void, Never>?

    private func enqueueDeleteHistory(_ step: @escaping @MainActor () async -> Void) {
        let previous = deleteHistoryTail
        deleteHistoryTail = Task { @MainActor in
            await previous?.value
            await step()
        }
    }

    /// Waits for the queued Undo and Redo steps of deletes and tag renames to finish (tests).
    func deleteHistorySettled() async { await deleteHistoryTail?.value }

    /// **Replicate** items into `target` (⌥-drag / "Add to Folder…"): add a membership, leaving every
    /// existing membership intact — the DevonThink replicant (one file, K places). Refuses a non-normal
    /// target. Never deletes.
    ///
    /// A refusal now prefers the store's own sentence when it has one, because W23.h3-fu introduced a
    /// refusal the user can actually provoke — dropping a note into a folder while its confirmed delete
    /// is in flight — and "Couldn't add the note to the folder" would leave them guessing at a drag that
    /// simply did nothing.
    func replicate(_ ids: [UUID], to target: UUID) async {
        guard isNormalFolder(target) else {
            model.statusMessage = "Smart folders can't hold items directly."; return
        }
        for id in ids {
            do { try await model.organization.addMembership(item: id, folder: target) }
            catch {
                model.statusMessage = (error as? LocalizedError)?.errorDescription
                    ?? "Couldn't add the note to the folder."
            }
        }
        model.rebuild(); recompute(); model.adoptMirrorFailure()
    }

    /// **Move** items into `target` (default drag / "Move to Folder…"), removing them from `source`.
    /// Each item moves as ONE transaction (`OrganizationStore.moveMembership`), whose insert precedes
    /// its delete so the item is never transiently member-less and the source-removal can never be the
    /// "last instance" — moving a note between folders must never trip the delete guard. When `source`
    /// is nil (drag from All Notes / a search — no single source folder) MOVE degrades to a pure add.
    /// Refuses a non-normal target.
    ///
    /// W23.m13: the source-removal failure is no longer swallowed. It used to be a bare `try?`, so a
    /// refused removal left the item in BOTH folders — a replicate — while the UI said it had moved.
    /// The transaction makes the failure total, which is what lets the message below promise the item
    /// is still exactly where it was.
    func move(_ ids: [UUID], to target: UUID, from source: UUID?) async {
        guard isNormalFolder(target) else {
            model.statusMessage = "Smart folders can't hold items directly."; return
        }
        var failed = 0
        for id in ids {
            do {
                if let source, source != target {
                    try await model.organization.moveMembership(item: id, from: source, to: target)
                } else {
                    try await model.organization.addMembership(item: id, folder: target)
                }
            } catch { failed += 1 }
        }
        if failed > 0 {
            model.statusMessage = failed == 1
                ? "Couldn't move a note to that folder — it's still where it was."
                : "Couldn't move \(failed) notes to that folder — they're still where they were."
        }
        model.rebuild(); recompute(); model.adoptMirrorFailure()
    }

    // MARK: Keyword search (FTS)

    /// Runs the FTS query off the main path after keyword input or an index refresh.
    func runFullTextSearch(preservingSort: Bool = false) {
        let (q, generation) = beginSearch(preservingSort: preservingSort)
        keywordSearchTask = Task { [weak self] in await self?.applySearch(q, generation: generation) }
    }

    /// Test/direct entry point: run the current `searchText` query and await the result
    /// deterministically (bypasses the 150 ms debounce + fire-and-forget `Task`). Prefer in unit tests.
    func runSearchAwaitingResult() async {
        let (q, generation) = beginSearch()
        await applySearch(q, generation: generation)
    }

    /// Invalidate the previous request and apply the keyword field's relevance-sort default.
    /// Index refreshes keep the table's current sort.
    private func beginSearch(preservingSort: Bool = false) -> (query: String, generation: Int) {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        keywordSearchTask?.cancel()
        ftsGeneration &+= 1
        guard !preservingSort else { return (q, ftsGeneration) }
        if !q.isEmpty && sort.first?.field != .relevance {
            sort = [NoteSortDescriptor(field: .relevance)]
        } else if q.isEmpty && sort.first?.field == .relevance {
            sort = NotesSort.default
        }
        return (q, ftsGeneration)
    }

    /// Fold a completed FTS result into `ftsIDs`/`ftsRank` (generation-guarded) and recompute. A `nil`
    /// ranked result (empty query) clears the keyword filter. Awaitable core of `runFullTextSearch`.
    private func applySearch(_ query: String, generation: Int) async {
        guard !Task.isCancelled, generation == ftsGeneration else { return }
        let ranked = query.isEmpty ? nil : await model.searchRanked(query, historicalSpelling: historicalSpellingFolding)
        guard !Task.isCancelled, generation == ftsGeneration else { return }
        answeredKeyword = query
        if let ranked {
            ftsIDs = Set(ranked.ids)
            ftsRank = Dictionary(uniqueKeysWithValues: ranked.ids.enumerated().map { ($1, $0) })
            searchExcerpts = ranked.excerpts
        } else {
            ftsIDs = nil
            ftsRank = [:]
            searchExcerpts = [:]
        }
        recompute()
    }

    // MARK: Recompute

    /// Rebuild `displayed` from the shared item source: shared scope → per-window user filter → live
    /// keyword (FTS) intersection → order (bm25 relevance while a query is active, else `NotesSort`).
    func recompute(items: [ItemSummary]? = nil) {
        let schedulingStart = CFAbsoluteTimeGetCurrent()
        let source = items ?? model.allItems
        recomputeGeneration &+= 1
        let generation = recomputeGeneration
        pendingRecompute?.cancel()
        pendingRecomputeCancellation?.cancel()
        pendingRecompute = nil
        pendingRecomputeCancellation = nil
        let folderID = model.selectedFolderId
        let snapshot = makeRecomputeSnapshot(source)
        if source.count < 2_000 {
            if let result = Self.compute(snapshot, cancellation: NotesRecomputeCancellation()) {
                applyRecompute(result, generation: generation, folderID: folderID)
            }
            lastRecomputeSchedulingSeconds = CFAbsoluteTimeGetCurrent() - schedulingStart
            return
        }

        // Sorting 100k rows took 1.7 seconds on the main actor. Keep normal-sized updates synchronous
        // for immediate UI/test semantics, but move corpus-scale filtering, sorting, and membership
        // counting to a detached task. The worker returns Sendable IDs and summaries; published state
        // remains owned by this main-actor model. Its cancellation token stops superseded scans/sorts.
        let cancellation = NotesRecomputeCancellation()
        pendingRecomputeCancellation = cancellation
        pendingRecompute = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Self.compute(snapshot, cancellation: cancellation)
            }.value
            guard let self, let result, !cancellation.isCancelled else { return }
            self.applyRecompute(result, generation: generation, folderID: folderID)
        }
        lastRecomputeSchedulingSeconds = CFAbsoluteTimeGetCurrent() - schedulingStart
    }

    /// Await a pending corpus-scale pass. Production views need not call this; the opt-in acceptance
    /// harness uses it to include the off-main work in its timing.
    func waitForPendingRecompute() async {
        await pendingRecompute?.value
    }

    private struct RecomputeSnapshot: Sendable {
        let source: [ItemSummary]
        let scope: NotesAdvancedSearch?
        let scopeContext: NotesRuleContext
        /// The scope's text rules have not all been answered yet: the list is empty until they are, rather
        /// than briefly showing what the rules would leave out.
        let scopePending: Bool
        let filter: NotesFilter
        let filterItemIDs: Set<UUID>?
        let ftsIDs: Set<UUID>?
        let ftsRank: [UUID: Int]
        let sort: [NoteSortDescriptor]
        let membershipItemIDs: [UUID]
    }

    private struct RecomputeResult: Sendable {
        let orderedSummaries: [ItemSummary]
        let visibleIDs: Set<UUID>
        let instanceCounts: [UUID: Int]
    }

    deinit {
        pendingRecomputeCancellation?.cancel()
        pendingRecompute?.cancel()
    }

    private var scopeRuleContext: NotesRuleContext {
        NotesRuleContext(textHits: scopeTextHits,
                         folderItems: scope.map { model.folderItems(for: $0) } ?? [:])
    }

    private var scopeHasUnansweredTextRules: Bool {
        scope?.textRules.contains { scopeTextHits[$0.id] == nil } == true
    }

    private func makeRecomputeSnapshot(_ source: [ItemSummary]) -> RecomputeSnapshot {
        let filterItemIDs = filter.folderId.map { model.organization.subtreeItemIDs(of: $0) }
        return RecomputeSnapshot(
            source: source,
            scope: scope,
            scopeContext: scopeRuleContext,
            scopePending: scopeHasUnansweredTextRules,
            filter: filter,
            filterItemIDs: filterItemIDs,
            ftsIDs: ftsIDs,
            ftsRank: ftsRank,
            sort: sort,
            membershipItemIDs: model.organization.memberships.map(\.itemId)
        )
    }

    nonisolated private static func compute(
        _ snapshot: RecomputeSnapshot,
        cancellation: NotesRecomputeCancellation
    ) -> RecomputeResult? {
        var base: [ItemSummary] = []
        base.reserveCapacity(snapshot.source.count)
        for (index, item) in (snapshot.scopePending ? [] : snapshot.source).enumerated() {
            if index.isMultiple(of: 256), cancellation.isCancelled { return nil }
            if let scope = snapshot.scope, !scope.matches(item, snapshot.scopeContext) { continue }
            if !snapshot.filter.matches(item, folderItemIDs: snapshot.filterItemIDs) { continue }
            if let ftsIDs = snapshot.ftsIDs, !ftsIDs.contains(item.id) { continue }
            base.append(item)
        }
        guard !cancellation.isCancelled else { return nil }
        let ordered: [ItemSummary]
        if !snapshot.ftsRank.isEmpty, snapshot.sort.first?.field == .relevance {
            guard let sorted = cancellableSorted(base, cancellation: cancellation, by: {
                return (snapshot.ftsRank[$0.id] ?? .max) < (snapshot.ftsRank[$1.id] ?? .max)
            }) else { return nil }
            ordered = sorted
        } else if snapshot.sort.isEmpty {
            ordered = base
        } else {
            guard let sorted = cancellableSorted(base, cancellation: cancellation, by: { a, b in
                for descriptor in snapshot.sort {
                    switch NotesSort.rank(a, b, descriptor) {
                    case .orderedAscending: return true
                    case .orderedDescending: return false
                    case .orderedSame: continue
                    }
                }
                let titleOrder = a.title.localizedStandardCompare(b.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return a.id.uuidString < b.id.uuidString
            }) else { return nil }
            ordered = sorted
        }
        guard !cancellation.isCancelled else { return nil }
        var counts: [UUID: Int] = [:]
        for (index, id) in snapshot.membershipItemIDs.enumerated() {
            if index.isMultiple(of: 256), cancellation.isCancelled { return nil }
            counts[id, default: 0] += 1
        }
        let orderedIDs = ordered.map(\.id)
        guard !cancellation.isCancelled else { return nil }
        return RecomputeResult(orderedSummaries: ordered,
                              visibleIDs: Set(orderedIDs), instanceCounts: counts)
    }

    /// Bottom-up merge sort checks cancellation between comparisons while keeping its ordering
    /// predicate stable for the entire pass. Array.sorted's comparator cannot safely abort midway.
    nonisolated private static func cancellableSorted(
        _ items: [ItemSummary],
        cancellation: NotesRecomputeCancellation,
        by areInIncreasingOrder: (ItemSummary, ItemSummary) -> Bool
    ) -> [ItemSummary]? {
        guard items.count > 1 else { return items }
        var source = items
        var destination: [ItemSummary] = []
        destination.reserveCapacity(items.count)
        var width = 1
        var workSinceCancellationCheck = 0

        while width < source.count {
            if cancellation.isCancelled { return nil }
            destination.removeAll(keepingCapacity: true)
            var start = 0
            while start < source.count {
                let middle = min(start + width, source.count)
                let end = min(start + width * 2, source.count)
                var left = start
                var right = middle
                while left < middle && right < end {
                    workSinceCancellationCheck += 1
                    if workSinceCancellationCheck.isMultiple(of: 256), cancellation.isCancelled { return nil }
                    if areInIncreasingOrder(source[right], source[left]) {
                        destination.append(source[right])
                        right += 1
                    } else {
                        destination.append(source[left])
                        left += 1
                    }
                }
                while left < middle {
                    workSinceCancellationCheck += 1
                    if workSinceCancellationCheck.isMultiple(of: 256), cancellation.isCancelled { return nil }
                    destination.append(source[left])
                    left += 1
                }
                while right < end {
                    workSinceCancellationCheck += 1
                    if workSinceCancellationCheck.isMultiple(of: 256), cancellation.isCancelled { return nil }
                    destination.append(source[right])
                    right += 1
                }
                start = end
            }
            swap(&source, &destination)
            width = width > source.count / 2 ? source.count : width * 2
        }
        return cancellation.isCancelled ? nil : source
    }

    private func applyRecompute(_ result: RecomputeResult, generation: Int, folderID: UUID?) {
        let applyStart = CFAbsoluteTimeGetCurrent()
        guard generation == recomputeGeneration else { return }
        let prunedSelection = selection.intersection(result.visibleIDs)
        if prunedSelection != selection { selection = prunedSelection }
        instanceCounts = result.instanceCounts
        displayedFolderID = folderID
        displayed = result.orderedSummaries
        displayedGeneration &+= 1
        finishRestoringLocation(visibleIDs: result.visibleIDs)
        lastRecomputeApplySeconds = CFAbsoluteTimeGetCurrent() - applyStart
    }
}
