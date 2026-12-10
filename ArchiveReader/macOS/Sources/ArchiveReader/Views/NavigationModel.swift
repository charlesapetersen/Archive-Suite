import Foundation
import Combine
import AppKit
import ArchiveCore
import ArchiveCoreUI

/// A node in the sidebar folder tree, derived from discovered file paths. `path` is the absolute
/// directory path (identity); `fileCount` is the recursive number of files in the subtree.
struct FolderNode: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    var fileCount: Int
    var children: [FolderNode]
    var id: String { path }
    /// `OutlineGroup` wants `nil` (not `[]`) for leaves, so they get no disclosure triangle.
    var childrenOrNil: [FolderNode]? { children.isEmpty ? nil : children }
}

/// View model for the navigation window: owns the library + root store, the filter/sort/selection
/// state, and the (safe) actions. All tag mutations go through `TagWriter`.
/// The Advanced Search form's subject: `editing` is the smart folder being edited, nil for a new search.
/// The form edits `draft`, which the request holds, so a sheet that is presented again or rebuilt resumes the
/// rules as edited, not as they opened (W40.fix-reader-advanced-many-rules).
@MainActor
struct AdvancedSearchRequest: Identifiable {
    let id = UUID()
    var editing: SavedSearch?
    /// The smart folder the list was showing when a new search opened (`editing` nil), which the form offers
    /// to save back to (W40.reader-smart-folder-update).
    var origin: SavedSearch?
    let draft: AdvancedSearchDraft

    init(editing: SavedSearch?, origin: SavedSearch? = nil, search: AdvancedSearch) {
        self.editing = editing
        self.origin = editing == nil ? origin : nil
        draft = AdvancedSearchDraft(search)
    }

    var search: AdvancedSearch { draft.search }
}

/// The form's working copy of its rules. A reference, so every view of one request edits the same rules.
@MainActor
final class AdvancedSearchDraft: ObservableObject {
    @Published var search: AdvancedSearch
    init(_ search: AdvancedSearch) { self.search = search }
}

@MainActor
final class NavigationModel: ObservableObject {
    let library: ArchiveLibrary
    @Published var cloudSyncLocation: CatalogueCloudSyncSheet.Location?
    let rootStore: RootFolderStore
    let workspaceCacheDirectory: URL
    static let workspaceKey = "ar.workspace.additionalFolders"
    var additionalRoots: [ReaderWorkspaceRoot] = []
    var combinedLibrary: ArchiveLibrary?
    var combinedContainerCatalog: ContainerCatalog = .empty
    @Published var archiveFolderTrees: [FolderNode] = []
    let indexer: ContentIndexer
    /// App-owned thumbnail renderer used when the batch Copy Archive Link(s) path vends rich payloads.
    let thumbnailer: PDFThumbnailer?
    /// Monotonic lease for an async archive-copy enrichment. A later copy command must always win over
    /// an older thumbnail task, even when both began against the same pasteboard change count.
    var archiveCopyGeneration = 0
    let flags: FlagStore
    let savedSearches: SavedSearchStore
    let excludedFolders: ExcludedFoldersStore
    /// W24.cal1-reader: each document's display calendar, app-side (never written to the corpus).
    let displayCalendars: DisplayCalendarPreferences

    /// The defaults domain EVERY key this model touches is read from and written to — the fixture pin
    /// (`ARUITestRootPath`), the view state (`ar.viewState`), the resumed selection
    /// (`lastSelectionFileURLs`), and, through the two stores it owns, `archiveRootBookmark` and
    /// `ar.excludedFolders`.
    ///
    /// Injected for the reason `W26.fixturehang` records: a test that writes the pin into the
    /// process-wide `com.archivereader.app` domain and is then KILLED runs no teardown, so the pin
    /// persists into the owner's real defaults and every later launch — the owner's actual app included
    /// — starts in fixture mode pinned to a deleted `mktemp` directory. `ArchiveLibrary` and
    /// `RootFolderStore` already took an injected domain; they were unreachable from a test because the
    /// model that constructs them did not. Production passes `.standard`; only tests pass a throwaway
    /// suite.
    let defaults: UserDefaults

    @Published var filter = LibraryFilter()
    /// The text field binds to this; a debounce pipeline copies it into `filter.searchText` after
    /// a 150 ms pause so recompute doesn't fire on every keystroke at 40k+ rows.
    @Published var filterSearchText = ""
    /// W40.suite-item-types: the list marker's colour per item type (Options ▸ Item types); none shows the
    /// type's name instead.
    @Published var itemTypeMarkerColours = ItemTypePreferences.markerColours()
    @Published var sort = LibrarySort.default
    @Published var selection = Set<ArchiveFile.ID>() {
        didSet {
            followSelectionEnds()
            schedulePersistSelection(); if !patchingSelection { refreshSelectionCache() }
        }
    }
    /// The two ends of the selection, as an `NSTableView` has them (W40.reader-selection-current): ⇧↑/⇧↓ select
    /// the rows from the anchor to the cursor, and move the cursor. One row selected is both. An end that leaves
    /// the selection is forgotten, and the selection's first and last rows stand in for it.
    var selectionAnchor: ArchiveFile.ID?
    var selectionCursor: ArchiveFile.ID?
    /// The file the preview sheet or the frontmost document window shows, which the list marks "on view"
    /// among the selected rows (W40.reader-selection-current). Whoever reported it last owns it; only the owner
    /// takes it back, so a closing window cannot clear the file another one shows.
    @Published var fileOnViewPath: String?
    var fileOnViewOwner: ObjectIdentifier?
    /// The `displayedGeneration` of the last rebuild of `displayed` (a filter, a sort, a new library). Every change
    /// after it was a row patch (a tag change), so a table that took the rows at or after it holds the surviving rows
    /// where they were on screen rather than where the scroll offset falls (W40.reader-selection-current).
    var lastRebuildGeneration = 0
    /// Set while a row patch prunes the selection, which then patches the selection cache itself.
    var patchingSelection = false
    @Published var fullTextQuery = ""
    /// The active smart folder's base scope — the visible universe. `nil` = whole root. User
    /// `filter` narrows *within* this. Selecting a folder / All Files exits the scope. It is either a saved
    /// smart folder or an Advanced Search run without saving (`scopeIsSaved` false), which behaves the same.
    @Published var scope: SavedSearch?
    @Published var scopeIsSaved = false
    /// `scope`'s rules as they are tested: folder rules outside the current root left out.
    var scopeRules: AdvancedSearch?
    /// Per text rule of the scope, the paths its index query matched (`RuleContext.textHits`). A rule not
    /// answered yet is absent and skipped. Separate from `ftsPaths` so a scoped OCR query never lights the user
    /// filter indicators.
    @Published var baseTextHits: [UUID: Set<UTF8Key>] = [:]
    var baseCatalogueHits: [UUID: [UTF8Key: [UUID: Data]]] = [:]
    /// The scope's positive text rules together (`AdvancedSearch.rankingExpression`): their bm25 order, used for
    /// the relevance sort while Find is empty. Scope rules never supply preview snippets.
    var baseRank: [UTF8Key: Int]?
    var baseFtsGeneration = 0
    // Sheet/dialog presentation lives on the model so menu commands can trigger it too.
    /// The non-modal inspector follows the visible selection. Its editor owns explicit target paths.
    @Published var showingEditor = false {
        didSet {
            guard showingEditor != oldValue else { return }
            pruneSelectionToDisplayed(); refreshSelectionCache(); followSelectionInInspector()
        }
    }
    /// What the library window's inspector edits (W40.fix-reader-selection-at-size): the selection's paths, frozen
    /// while it is hidden, so a hidden inspector is not rebuilt for every arrow key, and a draft it holds survives
    /// ⌥⌘I when the selection has not changed meanwhile. `generation` is its identity, and changes only when the set of paths does, not their order.
    var inspectorTarget = InspectorTarget()
    struct InspectorTarget: Equatable { var paths: [String] = []; var generation = 0 }
    @Published var showingPreview = false
    @Published var showingSaveDialog = false
    @Published var renamingSearch: SavedSearch?     // non-nil while renaming a smart folder
    /// The Advanced Search form, while it is open: a new search, or a smart folder being edited.
    @Published var advancedSearchRequest: AdvancedSearchRequest?
    @Published var focusSearchRequest = 0      // C5: menu → focus OCR search
    @Published var focusTagFilterRequest = 0   // C5: menu → focus tag filter
    func requestFocusSearch()    { focusSearchRequest &+= 1 }
    func requestFocusTagFilter() { focusTagFilterRequest &+= 1 }
    @Published var displayed: [ArchiveFile] = []
    @Published var duplicatedNames: Set<String> = []   // base names shared by ≥2 displayed rows
    /// Monotonic counter incremented each time `displayed` is set (in `recompute()`). Lets the
    /// AppKit table bridge skip its O(N) snapshot comparison when `updateNSView`
    /// fires for unrelated state changes (selection, scroll, font size).
    var displayedGeneration: Int = 0
    /// Incremented only when `displayed`'s rows or their order may have changed, not when rows were only
    /// replaced in place (a tag change, W40.fix-reader-change-incremental). The table skips its comparison
    /// of every row id while this stands.
    var displayedOrderGeneration: Int = 0
    /// Each displayed row's index by id, when the background build made it with the list; the table takes it
    /// instead of hashing every id on the main thread (~60 ms at 116k rows, W40.fix-reader-table-apply-at-size).
    /// Nil once `displayedOrderGeneration` moves on: rows that only changed in place keep their index.
    var displayedRowIndex: [ArchiveFile.ID: Int]? {
        prebuiltRowIndex?.order == displayedOrderGeneration ? prebuiltRowIndex?.index : nil
    }
    var prebuiltRowIndex: (index: [ArchiveFile.ID: Int], order: Int)?
    @Published var selectedFilesCache: [ArchiveFile] = [] { didSet { followSelectionInInspector() } }
    @Published var allSubjectsCache: [String] = []
    @Published var folderTree: FolderNode?   // sidebar file tree, derived from paths
    @Published var smartFolderCounts: [UUID: Int] = [:]   // D2: files matching each saved search
    @Published var historicalSpellingFolding = false {
        didSet {
            guard oldValue != historicalSpellingFolding else { return }
            refreshFullTextSearchIfActive()
            refreshSmartFolderCounts()
        }
    }
    /// Keyed by the path's bytes, as the library keys its rows: two byte-distinct, canonically equivalent
    /// spellings are two files, which `String` keys would merge or trap on (S-152).
    @Published var ftsPaths: Set<UTF8Key>?      // nil = no full-text query active
    var ftsRank: [UTF8Key: Int]?    // bm25 position map (0 = best); nil = no ranked query
    /// Marked keyword-in-context OCR excerpt (see `SearchSnippet`) per matching path, for the
    /// top-ranked hits of the active full-text query. Empty when no query is active. The list reads it
    /// via `searchSnippet(for:)` to render a preview line under matching rows.
    @Published var ftsSnippets: [UTF8Key: String] = [:]
    /// The hits `searchRanked` gave no snippet (past its cap or its time budget) are filled in as their
    /// rows are drawn (W40.fix-reader-fts-snippets): `searchSnippet(for:)` queues the path, and one task at a
    /// time asks the index for a batch, newest request first so the rows on screen come before rows already
    /// scrolled past. `snippetFill` is reset whenever a new result is published.
    struct SnippetFill {
        var resultGeneration = 0     // the `ftsGeneration` whose result the fill belongs to
        var query = ""
        var historicalSpelling = false
        var approximateBranches: [ContentIndex.ApproximateBranch] = []
        var pending: [String] = []
        var queued: Set<UTF8Key> = []  // in `pending`, or already asked for: never asked twice
        var running = false
    }
    var snippetFill = SnippetFill()
    /// Bumped after each filled batch, so the table reloads those of `filledSnippetPaths` it shows.
    var snippetFillGeneration = 0
    /// Paths given a snippet since the table last took them (`takeFilledSnippetPaths`).
    var filledSnippetPaths: Set<UTF8Key> = []
    /// Rows asked for in one call to the index; the index's own time budget bounds the call as well.
    nonisolated static let snippetFillBatch = 40
    /// The most rows waiting at once, about ten screens. A fast scroll past more drops the oldest; they are
    /// asked for again if they are drawn again, so the index is not kept busy on rows long gone.
    nonisolated static let snippetFillQueueLimit = 400
    /// How many top hits the search itself gives snippets to; the rest are filled in. A test sets it low.
    var ftsSnippetLimit = 300
    /// Page-2 `Classification:` values published by the disposable content index for nav-row display.
    /// Missing/unindexed rows stay absent and render as an em dash; classification never drives a write.
    @Published var classifications: [UTF8Key: String] = [:]
    /// W49.reader-item-fields-search: page 2's item fields with the user's corrections over them, per path, from the
    /// content index, for the Item fields column. Display only.
    @Published var itemFields: [UTF8Key: IndexedItemFields] = [:] { didSet { itemFieldsRevision &+= 1 } }
    /// Bumped with each change to `itemFields`, so the table redraws its Item fields cells.
    var itemFieldsRevision = 0
    /// W47.ct-reader-view: where each listed file sits in its archive, from the container files, the level map
    /// and the file names (`ContainerCatalog`). Built off the main thread on each change to the listed paths;
    /// display, sort and filter only.
    @Published var containerCatalog: ContainerCatalog = .empty { didSet { containerCatalogRevision &+= 1 } }
    /// Bumped with each catalog published, so the table redraws its Container cells.
    var containerCatalogRevision = 0
    /// The level map and the folder it governs, while the sheet is open (`NavigationModel+Containers`).
    @Published var containerLevelsDraft: ReaderContainerLevelsEdit?
    /// An explicit File ▸ Container Levels… command takes priority over the startup offer.
    var containerLevelsOpenRequest: UUID?
    /// Why the last level-map save failed, shown in the sheet.
    @Published var containerLevelsError: String?
    /// Whether a level-map save is being written; the sheet's Save waits for it.
    @Published var containerLevelsSaving = false
    /// W47.ct-reader-edit: why the last container edit was refused, for the Inspector; nil once one succeeds.
    @Published var containerEditError: String?
    /// A container edit is being written (`NavigationModel+ContainerEdits`); one at a time.
    @Published var containerEditSaving = false

    @Published var catalogueEditSaving = false
    @Published var catalogueEditFeedback: String?
    @Published var catalogueEditFailures: [String] = []
    @Published var catalogueHistory = CatalogueEditJournal.Heads()
    var catalogueHistoryRootID: UUID?
    /// W40.reader-item-field-edit: why the last item-field edit was refused, for the Inspector's Checks.
    @Published var itemFieldEditError: String?
    /// W47.ct-folder-date-reader: the offer to date a folder run's undated documents by its confirmed date.
    @Published var folderDatingOffer: FolderDatingOffer?
    /// W49.reader-ct-set-aside: the offer to set aside a container file the last edit could not overwrite.
    @Published var containerSetAsideOffer: ContainerSetAsideOffer?
    /// The file the last item-field edit was for; its error is shown only with that file (nil: with any).
    var itemFieldEditPath: String? { didSet { itemFieldEditForSelection = false } }
    /// The last item-field error came from a selection's edit, so a single file selected after it does not show it.
    /// Set after `itemFieldEditPath`, which clears it.
    var itemFieldEditForSelection = false
    /// Bumped after each `.archivesuite` edit, undo or redo, so the Checks section reads the user's values again.
    @Published var itemFieldRevision = 0
    /// `syncItemFieldsToIndex`: a sync is running, and another was asked for while it ran.
    var itemFieldSyncRunning = false
    var itemFieldSyncQueued = false
    var containerGeneration = 0
    /// `LibraryChangeSignature.containers` of the catalog last published (W47.ct-reader-facet-rules).
    var containerValuesSig = 0
    /// The paths the last catalog build started from, so an unchanged set is not rebuilt.
    var containerSignature: ContainerPathSignature?
    /// One build at a time: a change during a build asks for one more when it lands, rather than a build per batch
    /// of a first scan.
    var containerBuildInFlight = false
    var containerRebuildPending = false
    /// The list columns the user has hidden, from the header's menu (W40.fix-reader-columns-in-header).
    @Published var hiddenColumns: Set<String> = [] {
        didSet { if hiddenColumns != oldValue { AppSettings.setHiddenColumns(hiddenColumns, in: defaults) } }
    }
    /// The columns the list hides: the user's choice, plus Capture marker while no file in the library has one.
    /// Files made before the apps carry no page-2 marker, so for most material the column could only be blank.
    /// The same holds for Container while no file has a container value (W47.ct-reader-view).
    var effectiveHiddenColumns: Set<String> {
        var hidden = hiddenColumns
        if needsAttentionCount == 0 { hidden.insert("warning") }
        if classifications.isEmpty { hidden.insert(AppKitTableView.captureMarkerColumnID) }
        if itemFields.isEmpty { hidden.insert(AppKitTableView.itemFieldsColumnID) }
        if presentationContainerRows.isEmpty { hidden.insert(AppKitTableView.containerColumnID) }
        return hidden
    }
    /// Columns with library-specific values are available when at least one file can fill them.
    func isColumnAvailable(_ id: String) -> Bool {
        switch id {
        case "warning": return needsAttentionCount > 0
        case AppKitTableView.captureMarkerColumnID: return !classifications.isEmpty
        case AppKitTableView.itemFieldsColumnID: return !itemFields.isEmpty
        case AppKitTableView.containerColumnID: return !presentationContainerRows.isEmpty
        default: return true
        }
    }
    func setColumn(_ id: String, visible: Bool) {
        guard id != "name" else { return }   // the file name is always shown
        if visible { hiddenColumns.remove(id) } else { hiddenColumns.insert(id) }
    }
    @Published var formatStatuses: [UTF8Key: PDFFormatStatus] = [:]   // non-standard-PDF detection, per path (bytes)
    @Published var needsAttentionCount = 0     // indexed files that need attention
    @Published var ambiguousDateCount = 0      // files with two tags for one date facet (R-47)
    /// Whether an index pass is running. Its count lives in `indexProgress`, which only the status bar observes:
    /// a tick of it used to republish this model, re-running every view of it (W40.fix-reader-selection-at-size).
    @Published var isIndexing = false
    let indexProgress = IndexProgress()
    var indexingProgress: (done: Int, total: Int)? { indexProgress.value }
    /// Mirrored from `ContentIndexer.failure` — a degraded content index, so the status bar can say so
    /// instead of going idle over a partial or unopenable one (W23.m9). `nil` = healthy.
    @Published var indexFailure: ContentIndexer.Failure?
    @Published var undoDepth = 0
    /// How many undos Redo Tag Change can reverse (W40.fix-reader-redo).
    @Published var redoDepth = 0
    /// Each window's container and item-field undo steps with when each was made, so Edit ▸ Undo can name the next one
    /// and weigh it against the tag ledger (W49.reader-undo-menu-names; `NavigationModel+ContainerEdits`).
    @Published var containerHistory: [ContainerHistory] = []
    @Published var showingSegmentExport = false
    @Published var showingManualReview = false
    @Published var segmentExport: SegmentPDFExport.Draft?
    @Published var segmentExportError: String?
    var segmentExportPreparation: (id: UUID, task: Task<SegmentPDFExport.Draft, Error>)?
    @Published var statusMessage = ""
    /// A bulk tag change running off the main actor, for the status bar's count and Cancel button
    /// (W49.reader-batch-writes-async; `NavigationModel+TagBatch`). Nil when none is running.
    @Published var tagBatch: TagBatchStatus?
    @Published var batchRetry: (() -> Void)?
    var tagBatchControl: TagBatch.Control?
    var tagBatchTask: Task<Void, Never>?
    /// A batch of more files than this runs off the main actor; tests lower it to drive that path.
    var tagBatchInlineLimit = 8
    /// Tests: a batch off the main actor cancels itself once this many files are done.
    var tagBatchStopAfter: Int?
    /// At quit: cancel the running batch, wait for its lanes' current files, and report it there and then.
    var tagBatchQuitFlush: (() -> Void)?
    // G4 keyboard triage: bumped whenever a triage action wants the newly-selected row scrolled into
    // view. The window observes the counter (so scrolling to the *same* id twice still fires) and asks
    // its ScrollViewReader to reveal `scrollTargetID`. Pure UI hint — never a file operation.
    @Published var scrollRequest = 0
    var scrollTargetID: ArchiveFile.ID?
    var scrollTargetAtTop = false
    // W23.m4: bumped when a deep link that cited a PAGE wants the document window opened on it. Same
    // shape as `scrollRequest` — the window observes the counter (so two links to the same page both
    // fire) and calls `openWindow`, which only a View can do. Read-only w.r.t. the corpus.
    @Published var openViewerRequest = 0
    var openViewerSelection: DocumentSelection?

    // Deep-link reveal: stashed until the target is visible in library.files (gather deferral).
    var pendingReveal: String?
    var pendingRevealPage: Int?
    var pendingRevealJPEGRelativePath: String?
    var pendingRevealSettledMisses = 0

    /// W23.m4: app-level carrier so a DOCUMENT window can write page links. This model is the single
    /// writer (see `publishLinkTarget`), so a root switch can never leave another window citing the old
    /// archive. Weak — the context is owned by the app scene, which outlives this model.
    var pendingRevealRootGUID: UUID?
    weak var documentWindows: DocumentWindowRegistry?
    weak var linkContext: ArchiveLinkContext?

    /// Ledger-derived history only; refreshed at launch, action boundaries and archive switches.
    var undoGroups: [[AuditLedger.Entry]] = []
    var redoGroups: [[AuditLedger.Entry]] = []
    var seenRecordingFailures = AuditLedger.shared.recordingFailureCount
    var cancellables = Set<AnyCancellable>()
#if DEBUG
    /// Keep the fixture's mode choice in memory, away from the user's archive preferences.
    var fixtureCatalogueChoice: Bool?
#endif

    /// `excludedFolders` defaults to the process-wide singleton, which is what production wants: the
    /// Settings scene (`OptionsView`) observes `ExcludedFoldersStore.shared`, so the model must be
    /// looking at that same object or an exclusion added in Settings would not narrow the list. A test
    /// passing a throwaway `defaults` gets its own instance on that domain instead — nothing else
    /// observes it, and nothing it persists reaches the owner's `ar.excludedFolders`.
    init(defaults: UserDefaults = .standard, excludedFolders: ExcludedFoldersStore? = nil,
         indexer: ContentIndexer = ContentIndexer(),
         workspaceCacheDirectory: URL = ArchiveLibrary.defaultLibraryIndexURL.deletingLastPathComponent(),
         thumbnailer: PDFThumbnailer? = ArchiveTestHost.isUnitTestHost ? nil : ArchiveLinkThumbnailer.shared) {
        self.defaults = defaults
        self.savedSearches = SavedSearchStore(defaults: defaults)
        self.flags = FlagStore(defaults: defaults)
        self.hiddenColumns = AppSettings.hiddenColumns(in: defaults, defaultHidden: AppKitTableView.optionalColumnIDs)
        self.indexer = indexer
        self.workspaceCacheDirectory = workspaceCacheDirectory
        self.thumbnailer = thumbnailer
        self.library = ArchiveLibrary(defaults: defaults)
        self.rootStore = RootFolderStore(defaults: defaults)
        self.displayCalendars = DisplayCalendarPreferences(defaults: defaults)
        self.excludedFolders = excludedFolders
            ?? (defaults === UserDefaults.standard ? .shared : ExcludedFoldersStore(defaults: defaults))
        library.setRootResolver { [weak self] in
            guard let self else { return nil }
            let oldPrefix = self.rootStore.discoveredPathPrefix
            let url = self.rootStore.reResolveSavedRoot { self.allowsArchive($0, except: self.rootStore) }
            self.closeViewersForDepartedGrant(oldPrefix)
            self.excludedFoldersForPrimaryRoot()
            self.configureContentIndex(for: url)
            return url.map { self.resolvedLibraryRoot($0) }
        }
        library.onCatalogueOnlyRoot = { [weak self] in self?.autoEnterCatalogueMode(for: $0) ?? false }
        library.onExternalTagChanges = { [weak self] in self?.folderDateRecordsSeeExternal($0) }   // W49…fu2
        filter.read = AppSettings.defaultReadFilter
        excludedFoldersForPrimaryRoot()
        restoreAdditionalArchives()
        restoreViewState()   // last session's filter + sort override the defaults (C2)
        filterSearchText = filter.searchText   // seed from restored state
        // ArchiveLibrary is @MainActor and only mutates `files` on the main actor, so this publisher
        // fires on main. Defer its consumption until the new value commits (@Published uses willSet).
        library.$filesRevision
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return }
                // Invalidate before willSet finishes, including work already preparing off-main.
                self.libraryRevision &+= 1
                self.libraryPreparation?.cancel()
                let revision = self.libraryRevision
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.libraryRevision == revision else { return }
                    ReaderStages.measure("model.libraryDidChange") {
                        if self.hasAdditionalArchives {
                            let change = self.library.takeChange()
                            if change.rows == nil || !change.fields.isSubset(of: .tags) {
                                self.indexPrimaryArchive(self.library.files)
                                self.refreshContainers()
                            }
                            self.refreshWorkspace()
                        } else {
                            self.libraryDidChange()
                        }
                    }
                }
            } }
            .store(in: &cancellables)
        // Debounce the filename search text — 150 ms pause before recomputing (fixes the typing
        // beachball at 40k+ rows by keeping recompute off the per-keystroke path).
        $filterSearchText
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] text in MainActor.assumeIsolated {
                guard let self else { return }
                self.nameFilterHasDraft = false
                guard self.filter.searchText != text else { return }
                self.filter.searchText = text
            } }
            .store(in: &cancellables)
        // Debounce the OCR full-text search — 150 ms pause before running the FTS5 query, so
        // results update as-you-type without firing a search on every keystroke. The generation
        // token inside runFullTextSearch() already handles superseded queries.
        $fullTextQuery
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] text in MainActor.assumeIsolated {
                guard let self else { return }
                // An empty box whose search is already reset (the ✕, Clear All, a root change) has nothing to
                // rebuild; the reset's recompute put a whole-list build back on main after the ✕'s background one
                // (W40.fix-reader-scope-exit-main). A search still running is dropped all the same.
                if text.trimmingCharacters(in: .whitespaces).isEmpty, self.ftsPaths == nil, self.ftsRank == nil,
                   !(self.sort.first?.field == .relevance && self.scopeRules?.rankingExpression == nil) {
                    self.ftsSearchTask?.cancel()
                    self.ftsGeneration += 1
                    return
                }
                self.runFullTextSearch()
            } }
            .store(in: &cancellables)
        indexer.$failure
            .sink { [weak self] f in MainActor.assumeIsolated {
                guard let self else { return }
                if self.hasAdditionalArchives { DispatchQueue.main.async { [weak self] in self?.refreshWorkspaceIndexStatus() } }
                else { self.indexFailure = f }
            } }
            .store(in: &cancellables)
        indexer.$progress
            .sink { [weak self] p in MainActor.assumeIsolated {
                if self?.hasAdditionalArchives == true {
                    DispatchQueue.main.async { [weak self] in self?.refreshWorkspaceIndexStatus() }
                } else {
                    self?.indexProgress.value = p
                    if self?.isIndexing != (p != nil) { self?.isIndexing = p != nil }
                }
                if p == nil {
                    self?.refreshFormatStatuses()           // a pass just finished → fold in new detection flags
                    self?.refreshFullTextSearchIfActive()   // Part B: newly indexed files may now match the active query
                }
            } }
            .store(in: &cancellables)
        // Committed results become visible during a long build. Coalesce fast batches to avoid
        // repeatedly reading/sorting the whole library; the idle callback above still flushes the end.
        indexer.$contentRevision
            .dropFirst()
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshFormatStatuses() } }
            .store(in: &cancellables)
        // A quit straight after a scroll still saves the place (W40.fix-reader-restore-scroll).
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                self?.topRowWrite?.perform(); self?.flushSelectionWrite()
                self?.tagBatchQuitFlush?()   // a running tag batch stops and reports before the process ends
            } }
            .store(in: &cancellables)
        // Republish when flags change so the table's flag column refreshes.
        flags.objectWillChange
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        // A flag change moves rows in or out of a scope with a Flagged rule, and changes such folders' counts.
        flags.objectWillChange
            .receive(on: DispatchQueue.main)   // after the change commits
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return }
                if self.scopeRules?.uses(.flagged) == true { self.recompute() }
                if self.savedSearches.searches.contains(where: { $0.search.uses(.flagged) }) {
                    self.refreshSmartFolderCounts()
                }
            } }
            .store(in: &cancellables)
        // Republish on library changes (phase / scope) so the results-area spinner is reactive.
        library.objectWillChange
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        savedSearches.objectWillChange
            .receive(on: DispatchQueue.main)   // run after the change commits, so counts see the new set
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return }
                self.objectWillChange.send()
                self.smartFoldersChanged()
                self.reconcileScopeWithStore()
            } }
            .store(in: &cancellables)
        self.excludedFolders.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return }
                self.rebuildFolderTrees()
                // Every archive count, so a re-included folder is indexed again and a prune still waiting to
                // delete its rows sees it listed (S-150). Unchanged files are skipped.
                let indexable = self.indexableFiles(self.library.files)
                if !indexable.isEmpty { self.indexer.startIndexing(indexable) }
                self.refreshSmartFolderCounts()
                self.recompute()
                self.pruneExcludedFromIndex()
            } }
            .store(in: &cancellables)
        // W23.m4: keep the app-level link target in step with the granted root — a re-grant, a switch
        // (`chooseRoot`) or a clear (Options) all flow through `rootStore`. Async on main so the sink
        // reads the COMMITTED value (`@Published` emits in willSet), same reason as the library sink.
        rootStore.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                self?.publishLinkTarget()
                self?.refreshUndoHistory()
            } }
            .store(in: &cancellables)
        library.$userItemFieldsRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                self?.itemFieldRevision &+= 1   // the Checks read the user's values again
                self?.syncItemFieldsToIndex()
            } }
            .store(in: &cancellables)
        library.$containersRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                self?.refreshContainers(force: true)
            } }
            .store(in: &cancellables)
        library.$jpegPartnerIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.publishLinkTarget() } }
            .store(in: &cancellables)
        library.$jpegPartnerScanStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
            .store(in: &cancellables)
        // W40.suite-item-types: the root's older-material colours, before its rows are built, and again
        // whenever the root or either setting changes.
        applyItemTypePreferences()
        rootStore.$preferenceGUID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.applyItemTypePreferences() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: ItemTypePreferences.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.applyItemTypePreferences() } }
            .store(in: &cancellables)
        // W47.ct-reader-view: the level map is offered once the root's scan has settled.
        library.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in MainActor.assumeIsolated {
                if self?.hasAdditionalArchives == true { self?.refreshWorkspace(rowsChanged: false) }
                if phase.isSettled { self?.refreshContainers() }   // offers the map once the build is current
                // W40.tag-rename-suite: other apps' tag changes, offered once each per session.
                if phase.isSettled, !ArchiveTestHost.isUnitTestHost {
                    Task { [weak self] in await self?.offerNewTagChanges() }
                }
            } }
            .store(in: &cancellables)
        if let root = rootStore.root {
            startLibrary(root)
            // A root granted before the question existed is asked once too, after launch; never under a
            // test host or a fixture root, where nobody is there to answer.
            if !ArchiveTestHost.isUnitTestHost, !ProcessInfo.processInfo.arguments.contains("-ARUITestRootPath") {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.askItemTypeColoursIfNeeded() }
                }
            }
        }
        refreshUndoHistory()
    }

    func excludedFoldersForPrimaryRoot() {
        guard defaults.string(forKey: fixtureRootKey) == nil else { return }
        excludedFolders.useRoot(rootStore.exclusionIdentity, canUseLegacyKey: true)
    }

    /// Apply each open archive's older-material colours to its own rows.
    func applyItemTypePreferences() {
        let marker = ItemTypePreferences.markerColours(defaults)
        if marker != itemTypeMarkerColours { itemTypeMarkerColours = marker }
        let id = rootStore.preferenceGUID
        let name = rootStore.root?.lastPathComponent
        // Published on the next turn: the model can be made inside a view update, which may not publish.
        DispatchQueue.main.async {
            let active = ActiveRootItemTypes.shared
            if active.rootID != id { active.rootID = id }
            if active.rootName != name { active.rootName = name }
        }
        for archive in workspaceRoots {
            guard let root = archive.store.root, archive.library.root == root else { continue }
            let colours = ItemTypePreferences.rootColours(for: archive.store.preferenceGUID, defaults) ?? .none
            archive.library.setRootItemTypeColours(colours)
        }
    }

    /// Asked once, when the user chooses a root that has no answer yet: older material may carry the
    /// type only as a Finder colour. The answer is kept app-side, per root; Options ▸ Item types changes it.
    func askItemTypeColoursIfNeeded() {
        guard let id = rootStore.preferenceGUID, ItemTypePreferences.rootColours(for: id, defaults) == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Did this folder mark box and folder photos with a colour?"
        alert.informativeText = "Box and Folder items are tagged “Box” and “Folder”. Material made before that "
            + "may carry only a Finder colour. Nothing is written to your files; you can change this in "
            + "Settings ▸ Item types."
        alert.addButton(withTitle: "Red Means Box, Purple Means Folder")
        alert.addButton(withTitle: "No Colours")
        let colours: ItemTypeColors = alert.runModal() == .alertFirstButtonReturn ? .redBoxPurpleFolder : .none
        ItemTypePreferences.setRootColours(colours, for: id, defaults)
    }

    /// Retry a root bookmark after an ejection/mount event, then apply the no-timer fallback for a
    /// volume that cannot provide FSEvents. Called from the navigation window's activation notice.
    func applicationDidBecomeActive(now: Date = Date()) {
        if rootStore.root == nil, rootStore.hasSavedBookmark,
           let restored = rootStore.reResolveSavedRoot(allows: { allowsArchive($0, except: rootStore) }) {
            startLibrary(restored)
        }
        for entry in additionalRoots {
            if entry.store.root != nil {
                entry.library.revalidateOnActivation(now: now)
            } else if entry.store.reResolveSavedRoot(allows: { allowsArchive($0, except: entry.store) }) != nil {
                startWorkspaceArchive(entry)
            }
        }
        library.revalidateOnActivation(now: now)
        checkImproveOCRReceipts()
    }

    /// Adopt the app-level link context and seed it with the current root (the store resolved its saved
    /// bookmark in `init`, before the subscription above existed). Called by the navigation window.
    func attach(linkContext: ArchiveLinkContext) {
        self.linkContext = linkContext
        linkContext.prepareForCopy = { [weak self] url in self?.prepareArchiveLinkCopy(for: url) }
        linkContext.copyFailureMessage = { [weak self] in self?.statusMessage ?? "Choose an archive folder first." }
        publishLinkTarget()
    }

    /// Mirror the granted root + marker into the app-level context, so any window can build a durable
    /// link. Clears it when either is missing — a link with no marker GUID isn't portable.
    func publishLinkTarget() {
        let layout = rootStore.root.map { ReaderArchiveLayout(grantedRoot: $0) }
        linkContext?.update(rootPath: rootStore.discoveredPathPrefix,
                            marker: rootStore.rootMarker,
                            mainRootPath: layout?.mainRoot.path,
                            jpegRootPath: layout?.jpegRoot.path,
                            jpegPartnerIndex: library.jpegPartnerIndex,
                            preferenceGUID: rootStore.preferenceGUID)
        linkContext?.setAdditionalSources(additionalRoots.compactMap { entry in
            guard let url = entry.store.root, let prefix = entry.store.discoveredPathPrefix,
                  let index = entry.library.jpegPartnerIndex, index.isClean else { return nil }
            let target = ArchiveLinkTarget(rootPath: prefix, marker: entry.store.rootMarker,
                                           mainRootPath: ReaderArchiveLayout(grantedRoot: url).mainRoot.path,
                                           preferenceGUID: entry.store.preferenceGUID)
            return ArchiveLinkContext.Source(target: target, index: index)
        })
    }


    // MARK: Extension-backed state (W49.reader-model-split)
    var didRestoreSelection = false
    var pendingTopRow: ArchiveFile.ID?
    var pendingTopRowView: ListView?
    var lastNotedTopRow: ArchiveFile.ID?
    var topRowWrite: DispatchWorkItem?
    var selectionWrite: DispatchWorkItem?
    var viewRevision: UInt64 = 0
    var builtFilterAndSort: (filter: LibraryFilter, sort: [ARSortDescriptor])?
    var listBuild: Task<Void, Never>?
    var listBuildPending = false
    var presentedFilesRevision: UInt64?
    var lastSortMarks = SortMarks()
    var formatGeneration = 0
    let viewStateKey = "ar.viewState"
    let fixtureRootKey = "ARUITestRootPath"
    var ftsGeneration = 0
    var ftsSearchTask: Task<Void, Never>?
    var selectionPositions: SelectionPositions?
    var subjectSpellingByKey: [String: String] = [:]
    var _tagCloudCache: [(tag: String, count: Int)]?
    var pathsSig = 0, subjectsSig = 0, matchSig = 0
    var libraryRevision: UInt64 = 0
    var libraryPreparation: Task<LibraryPresentation.Refresh?, Never>?
    var subjectsGeneration = 0
    var rowPatchesForTesting = 0
    var pendingVisitSelection: (place: Place, ids: Set<ArchiveFile.ID>, applied: Set<ArchiveFile.ID>)?
    var visitAwaitsList = false
    var nameFilterHasDraft = false
    var filterTextEdit: (field: FilterText, start: Visit)?
    var smartFolderCountGeneration = 0
    var smartFolderBasis: [UUID: CountBasis] = [:]
    var smartFolderCountsLive = false
    var smartFolderCountsRevision: UInt64 = 0
    var choosingRoot = false
    @Published var tagChangeOffers: [ReaderTagChangeOffer] = []
    @Published var showingTagChanges = false
    var tagChangesPresented: Set<UUID> = []
    var tagChangeRefreshing = false
    var tagChangeDefaultsSuite: String?
    var tagsWindowModel: TagsWindowModel?
    var tagsWindowBuilding = false
    var tagsWindowStale = false
    var tagsWindowPendingTag: String?
    var tagsWindowFollow: AnyCancellable?
    var tagsWindowVisible = false
    var catalogueLastSaveChanged = 0
    /// While the filters hide every row: the chips that, removed alone, would bring rows back.
    @Published var emptyListCauses: [FilterFacet] = []
    /// The folders, smart folders and searches this window has shown.
    @Published var placeHistory = NavigationHistory<Visit>()
}
