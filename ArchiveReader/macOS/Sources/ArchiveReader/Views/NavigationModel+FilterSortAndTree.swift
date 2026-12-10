import Foundation
import Combine
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationModel {
    // MARK: What is in effect (W40.fix-reader-filter-bar)

    /// Filters and searches shown under In effect in the Filters popover. The ordinary folder is already selected in the
    /// sidebar; a smart folder stays here because its saved rules keep narrowing the list.
    var activeFilterChips: [ActiveFilterChip] {
        listConstraints.filter { $0.facet != .folder }
    }

    /// All constraints, including the sidebar location, for empty-list explanations and recovery actions.
    var listConstraints: [ActiveFilterChip] {
        ActiveFilterChip.chips(filter: filter, smartFolderName: scope?.name,
                               fullTextQuery: ftsPaths == nil ? nil : fullTextQuery)
    }

    func emptyCauses(in universe: [ArchiveFile]) -> [FilterFacet] {
        guard !universe.isEmpty else { return [] }
        func bringsRowsBack(_ facet: FilterFacet) -> Bool {
            let pred = rowPredicate(scope: facet == .smartFolder ? nil : scope, filter: filter.removing(facet),
                                    ftsPaths: facet == .text ? nil : ftsPaths)
            return universe.contains(where: pred)
        }
        let facets = listConstraints.map(\.facet)
        let causes = facets.filter { !$0.isLocation && bringsRowsBack($0) }
        return causes.isEmpty ? facets.filter { $0.isLocation && bringsRowsBack($0) } : causes
    }

    var emptyListState: LibraryEmptyState? {
        let state = LibraryEmptyState.forPhase(presentationLibrary.phase, rowCount: presentationLibrary.files.count,
                                               displayedCount: displayed.count)
        if state == .filteredOut, case .unavailable = indexFailure,
           ftsPaths?.isEmpty == true, !fullTextQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            return .ocrSearchUnavailable
        }
        return state
    }

    /// The empty list's sentence, naming what hides the rows.
    var emptyListExplanation: String {
        ActiveFilterChip.emptyExplanation(chips: listConstraints, causes: emptyListCauses)
    }

    /// A chip's ✕: turn that one filter or search off, leaving the rest.
    func removeFilter(_ facet: FilterFacet) {
        let leaving = visit
        defer { recordMove(leaving: leaving) }
        switch facet {
        case .smartFolder:
            exitScope()
        case .text:
            // `runFullTextSearch`'s reset, without its task's main-thread recompute, which would undo the
            // background build below (W40.fix-reader-scope-exit-main).
            resetFullTextSearch()
            if sort.first?.field == .relevance, scopeRules?.rankingExpression == nil { sort = LibrarySort.default }
        case .name:
            nameFilterHasDraft = false
            filterSearchText = ""
            filter = filter.removing(facet)
        default:
            filter = filter.removing(facet)
        }
        recomputeInBackground()
    }

    /// The marks `displayed` was sorted with, so the selection cache sorts the same way without rebuilding them on
    /// every selection change.

    /// The ⚑ and ⚠︎ sort keys, built only when the sort uses them (W40.fix-reader-columns).
    func sortMarks() -> SortMarks {
        var marks = SortMarks()
        if sort.contains(where: { $0.field == .flag }) { marks.flagged = flags.flagged }
        if sort.contains(where: { $0.field == .attention }) {
            marks.needsAttention = Set(formatStatuses.lazy.filter { $0.value.needsAttention }.map(\.key))
        }
        if sort.contains(where: { $0.field == .container }) {
            marks.containers = presentationContainerRows.compactMapValues { $0.cell.isEmpty ? nil : $0.cell }
        }
        if sort.contains(where: { $0.field == .itemFields }) {
            marks.itemFields = itemFields.compactMapValues(\.columnText)
        }
        return marks
    }

    /// A flag toggled while the list is sorted by ⚑ moves its row, as a tag edit does under a tag sort.
    func resortAfterFlagChange() {
        if sort.contains(where: { $0.field == .flag }) { recompute() }
    }

    /// The detected non-standard-PDF status for a file, if the content index has seen it yet.
    func formatStatus(for path: String) -> PDFFormatStatus? { formatStatuses[UTF8Key(path)] }

    /// Box/Folder/Document Start/Continuation from the content index, for the optional provenance column.
    func classification(for path: String) -> String? { classifications[UTF8Key(path)] }

    /// A file's item fields as the Inspector shows them, for the Item fields column (W49.reader-item-fields-search).
    func itemFields(for path: String) -> IndexedItemFields? { itemFields[UTF8Key(path)] }

    /// Whether another currently-displayed row shares this file's base name (case-insensitive) — the
    /// nav list then surfaces the containing folder to disambiguate. Read-only display aid.
    func isDuplicatedName(_ name: String) -> Bool { DuplicateNames.isDuplicated(name, in: duplicatedNames) }

    /// Fold the content index's per-file classification + format flags (+ needs-attention count) into
    /// the model, then recompute. Generation-guarded so a slower earlier refresh can't clobber a newer one
    /// (same pattern as `runFullTextSearch`). Triggered on library change, committed batches and pass end.
    func refreshFormatStatuses() {
        formatGeneration += 1
        let generation = formatGeneration
        let paths = ReaderStages.measure("model.formatStatuses.paths") { presentationLibrary.files.map(\.path) }
        Task { [weak self] in
            guard let self else { return }
            let statuses = await self.workspaceIndexValues(for: paths) { await $0.formatStatuses(for: $1) }
            let classifications = await self.workspaceIndexValues(for: paths) { await $0.classifications(for: $1) }
            let itemFields = await self.workspaceIndexValues(for: paths) { await $0.itemFields(for: $1) }
            let count = self.hasAdditionalArchives ? statuses.values.filter(\.needsAttention).count
                : await self.indexer.needsAttentionCount(among: paths)
            guard generation == self.formatGeneration else { return }   // superseded by a newer refresh
            ReaderStages.measure("model.formatStatuses.publish") {
                self.formatStatuses = statuses
                self.classifications = classifications
                if self.itemFields != itemFields { self.itemFields = itemFields }
                self.needsAttentionCount = count
            }
            self.recompute()
            if self.savedSearches.searches.contains(where: { $0.search.uses(.needsAttention) || $0.search.hasTextRules }) {
                self.refreshSmartFolderCounts()   // counts follow committed content and format statuses
            }
        }
    }

    // MARK: View-state persistence (C2) — filter + sort survive relaunch (selection is persisted separately)

    /// `unsavedScope` is an Advanced Search run without saving, which comes back like a smart folder does.
    struct ViewState: Codable {
        var filter: LibraryFilter; var sort: [ARSortDescriptor]; var scopeID: UUID?; var unsavedScope: AdvancedSearch?
    }

#if DEBUG
    /// True when the app was launched for UI testing (`-ARUITestRootPath` set). The UITest build
    /// shares its bundle ID — and therefore its sandbox UserDefaults container — with the owner's
    /// real Archive Reader. So view-state (filter/sort/scope) must NOT be restored (it would inherit
    /// the owner's live filter, e.g. a `read=unread` filter that hides the whole fixture → 0 rows)
    /// nor persisted (it would clobber the owner's saved view-state). Tests start from clean defaults.
    ///
    /// Read from the INJECTED domain, and that is load-bearing rather than tidiness. This guard used to
    /// be the only thing keeping unit tests off the owner's real `ar.viewState`, and it worked purely
    /// because those tests wrote the pin into `.standard` — the very leak `W26.fixturehang` is about.
    /// Moving them onto a throwaway suite without moving this read would have made the guard read
    /// `nil`, turned every such test into "not a UI test", and started clobbering the owner's saved
    /// filter/sort. With both on `defaults`, the pin and the state it suppresses live in one domain.
    var isUITestMode: Bool { defaults.string(forKey: fixtureRootKey) != nil }
#endif

    func persistViewState() {
#if DEBUG
        if isUITestMode { return }   // never write the owner's shared view-state during a UI test
#endif
        // Never persist .relevance — it's transient (active only while a query is live).
        let persistedSort = sort.first?.field == .relevance ? LibrarySort.default : sort
        if let d = try? JSONEncoder().encode(ViewState(filter: filter, sort: persistedSort,
                                                               scopeID: scopeIsSaved ? scope?.id : nil,
                                                               unsavedScope: scopeIsSaved ? nil : scope?.search)) {
            defaults.set(d, forKey: viewStateKey)
        }
    }
    func restoreViewState() {
#if DEBUG
        if isUITestMode { return }   // clean defaults for deterministic tests; don't inherit owner state
#endif
        guard let d = defaults.data(forKey: viewStateKey),
              let s = try? JSONDecoder().decode(ViewState.self, from: d) else { return }
        var f = s.filter
        f.pathPrefix = workspacePathPrefix(f.pathPrefix)
        filter = f
        // Coerce a persisted .relevance (stale from an older build) to the default sort.
        if !s.sort.isEmpty { sort = s.sort.first?.field == .relevance ? LibrarySort.default : s.sort }
        // Restore the active scope (if its saved search still exists).
        if let sid = s.scopeID, let search = savedSearches.searches.first(where: { $0.id == sid }) {
            setScope(search, saved: true, announce: false)
            clearUserFilters(recompute: false)
        } else if let unsaved = s.unsavedScope, unsaved.isActive {
            setScope(SavedSearch(name: "Advanced Search", search: unsaved), saved: false, announce: false)
            clearUserFilters(recompute: false)
        }
    }

    /// Drop a folder scope (`pathPrefix`) that isn't under `rootPath` — returns nil for a stale prefix,
    /// otherwise the prefix unchanged. Uses a path-component boundary (the same test as
    /// `LibraryFilter.matches`) so a sibling root whose path merely shares a name prefix
    /// (`Archive` vs `ArchiveBox`) doesn't keep a stale scope. When either input is nil there is
    /// nothing to validate against, so the prefix passes through untouched (preserves prior behavior).
    /// Pure/`nonisolated` so it's unit-testable off the main actor. Shared by `restoreViewState` and
    /// `applySaved`, which both restore a persisted filter that may predate a root change.
    nonisolated static func sanitizedPathPrefix(_ prefix: String?, against rootPath: String?) -> String? {
        guard let p = prefix, let rawRoot = rootPath else { return prefix }
        let root = rawRoot.hasSuffix("/") ? String(rawRoot.dropLast()) : rawRoot
        if p != root, !p.hasPrefix(root + "/") { return nil }
        return prefix
    }

    // MARK: Column-header sorting (bridges the SwiftUI Table sortOrder ↔ the descriptor model)

    /// Run (or clear) the corpus full-text search, then re-filter. AND-combined with the tag facets.
    /// A generation token ensures a slower older search can't overwrite a newer one's result.
    /// Results are returned in **bm25 relevance order** and fed into `ftsRank` so `recompute()` can
    /// sort by relevance when `.relevance` is the active sort.
    func runFullTextSearch() {
        let q = fullTextQuery.trimmingCharacters(in: .whitespaces)
        ftsGeneration += 1
        let generation = ftsGeneration
        // Auto-select relevance sort while a query is active; fall back when cleared.
        if !q.isEmpty && sort.first?.field != .relevance {
            sort = [ARSortDescriptor(field: .relevance)]
        } else if q.isEmpty && sort.first?.field == .relevance && scopeRules?.rankingExpression == nil {
            sort = LibrarySort.default   // a scope with text rules keeps its own relevance order
        }
        let historicalSpelling = historicalSpellingFolding
        ftsSearchTask?.cancel()
        ftsSearchTask = Task { [weak self] in
            guard let self else { return }
            let result: ContentIndex.RankedSearch? = q.isEmpty
                ? nil : await self.workspaceRankedSearch(snippetLimit: self.ftsSnippetLimit) { index, catalogue, limit in
                    await index.searchRanked(q, snippetLimit: limit, bodyOnly: catalogue,
                                             historicalSpelling: historicalSpelling)
                }
            guard generation == self.ftsGeneration else { return }   // superseded by a newer search
            if let result {
                self.ftsPaths = Set(result.paths.map(UTF8Key.init))
                self.ftsRank = Self.rankMap(result.paths)
                self.ftsSnippets = result.snippets
                self.snippetFill = SnippetFill(resultGeneration: generation, query: q,
                                               historicalSpelling: historicalSpelling,
                                               approximateBranches: result.approximateBranches)
            } else {
                self.ftsPaths = nil
                self.ftsRank = nil
                self.ftsSnippets = [:]
            }
            self.recompute()
        }
    }

    /// Each hit's position in bm25 order (0 = best), keyed by the path's bytes; a path listed twice keeps
    /// its first, best position.
    nonisolated static func rankMap(_ paths: [String]) -> [UTF8Key: Int] {
        Dictionary(paths.enumerated().map { (UTF8Key($1), $0) }) { first, _ in first }
    }

    /// Highlight segments for the active query's keyword-in-context snippet of `path`, or `nil` when
    /// there is no active full-text query, no snippet for the path yet (one the search left out is then
    /// queued, and arrives with a later table reload), an empty-body doc, or the snippet carries no
    /// highlighted match. The list cell renders the returned runs as a dimmed second line under the name.
    func searchSnippet(for path: String) -> [SearchSnippet.Segment]? {
        guard !fullTextQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let hits = ftsPaths else { return nil }
        guard let raw = ftsSnippets[UTF8Key(path)], !raw.isEmpty else {
            if hits.contains(UTF8Key(path)) { requestSnippet(for: path) }
            return nil
        }
        let segments = SearchSnippet.segments(from: raw)
        return SearchSnippet.hasMatch(segments) ? segments : nil
    }

    /// The paths filled since the last call, for the table to reload the rows among them it shows.
    func takeFilledSnippetPaths() -> Set<UTF8Key> {
        defer { filledSnippetPaths = [] }
        return filledSnippetPaths
    }

#if DEBUG
    /// Publishes a full-text result without an index, as `runFullTextSearch` would: the 150k list lane
    /// (`ReaderAtSizeTests`) measures the rows' cost with a query active and every snippet still to fill.
    func setFullTextResultForTesting(query: String, paths: [String], snippets: [String: String]) {
        fullTextQuery = query
        ftsGeneration += 1
        ftsPaths = Set(paths.map(UTF8Key.init))
        ftsRank = Self.rankMap(paths)
        ftsSnippets = Dictionary(uniqueKeysWithValues: snippets.map { (UTF8Key($0.key), $0.value) })
        snippetFill = SnippetFill(resultGeneration: ftsGeneration, query: query)
    }

    var pendingSnippetCountForTesting: Int { snippetFill.pending.count }
#endif

    func requestSnippet(for path: String) {
        // Only for the result on screen: between a new query and its result the old hits are still shown.
        guard snippetFill.resultGeneration == ftsGeneration, !snippetFill.query.isEmpty,
              snippetFill.queued.insert(UTF8Key(path)).inserted else { return }
        snippetFill.pending.append(path)
        if snippetFill.pending.count > Self.snippetFillQueueLimit {
            let dropped = snippetFill.pending.prefix(snippetFill.pending.count - Self.snippetFillQueueLimit)
            snippetFill.queued.subtract(dropped.map(UTF8Key.init))
            snippetFill.pending.removeFirst(dropped.count)
        }
        guard !snippetFill.running else { return }
        snippetFill.running = true
        let generation = snippetFill.resultGeneration
        Task { [weak self] in await self?.fillSnippets(for: generation) }
    }

    /// Drains `snippetFill.pending` a batch at a time, off the main thread in the index actor. Stops when
    /// the queue is empty or a newer result replaced the one it was filling.
    func fillSnippets(for generation: Int) async {
        let query = snippetFill.query
        let approximateBranches = snippetFill.approximateBranches
        let historicalSpelling = snippetFill.historicalSpelling
        while snippetFill.resultGeneration == generation, !snippetFill.pending.isEmpty {
            let batch = Array(snippetFill.pending.suffix(Self.snippetFillBatch).reversed())
            snippetFill.pending.removeLast(batch.count)
            let filled = await workspaceSnippets(query, for: batch,
                                                approximateBranches: approximateBranches, historicalSpelling: historicalSpelling)
            guard snippetFill.resultGeneration == generation, ftsGeneration == generation else { return }
            // What the time budget did not reach goes back on the queue, still first in line.
            snippetFill.pending.append(contentsOf: batch[filled.attempted...].reversed())
            if !filled.snippets.isEmpty {
                ftsSnippets.merge(filled.snippets) { old, _ in old }
                filledSnippetPaths.formUnion(filled.snippets.keys)
                snippetFillGeneration += 1
            }
            if filled.attempted == 0 { break }   // the index is unavailable; rows simply stay without one
        }
        if snippetFill.resultGeneration == generation { snippetFill.running = false }
    }

    /// Re-run any active full-text search after an index pass completes (Part B: search-during-index
    /// refresh). The pass may have indexed files that now match the query but were upserted after the
    /// original search ran — re-querying folds them in. Also refreshes the base scope's OCR query.
    func refreshFullTextSearchIfActive() {
        if !fullTextQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            runFullTextSearch()
        }
        if scopeRules?.hasTextRules == true { runBaseFullTextSearch() }
    }

    /// Selected files resolved against the DISPLAYED rows only, in sort order — every selection-wide
    /// action (the Inspector, Mark Read, Open, Copy Links, Flag) acts on this, so none can reach a file the
    /// list does not show. It once resolved against the whole library, which let a filtered-away
    /// selection be tagged unseen (`W40.fix-reader-phantom-selection`). Cached (recomputed on
    /// selection / sort / library change) to avoid an O(N) scan + sort on every SwiftUI render.
    var selectedFiles: [ArchiveFile] { selectedFilesCache }

    /// Unique subject tags across the library, for filter/editor suggestions. Cached (see above).
    var allSubjects: [String] { allSubjectsCache }

    /// File-count per distinct subject across the WHOLE library (not just the displayed rows), for
    /// the near-duplicate tag finder. Counts each tag once per file, case variants as one tag in the
    /// spelling most files use (`tagCounts`). Computed on demand (the finder is opened rarely) — never
    /// on the render path.
    var subjectFileCounts: [String: Int] {
        Dictionary(uniqueKeysWithValues: tagCounts(presentationLibrary.files.lazy.map(\.subjects)).map { ($0.tag, $0.count) })
    }

    /// The spelling the library already uses for `tag`, by tag identity, or nil when it has no such tag.
    func librarySpelling(of tag: String) -> String? { subjectSpellingByKey[tagKey(tag)] }

    /// The spelling a new tag is written in: tags that differ only in case are one tag, so a typed
    /// "lincoln" is written "Lincoln" when the library has "Lincoln" (W40.fix-tags-case-insensitive).
    func spellingForNewTag(_ tag: String) -> String { librarySpelling(of: tag) ?? tag }

    func refreshSelectionCache() {
        let sel = selection
        selectedFilesCache = ReaderStages.measure("model.selectionCache") {
            guard !sel.isEmpty else { selectionPositions = nil; return [] }
            let positions = followedSelectionPositions(sel)
                ?? displayedPositions(of: sel)?.sorted()
                ?? displayed.indices.filter { sel.contains(displayed[$0].id) }
            selectionPositions = SelectionPositions(order: displayedOrderGeneration, ids: sel, positions: positions)
            return positions.map { displayed[$0] }
        }
    }

    /// Where the selection's rows stand in `displayed`, ascending, while the list keeps its order: a selection
    /// change is then resolved from what it added and removed, so ⇧-arrow with 500 selected looks up one row,
    /// not 501 (W40.fix-reader-selection-at-size). A row replaced in place keeps its position, and the cache
    /// reads every row from `displayed`, so it always holds the list's current values.
    struct SelectionPositions { var order: Int; var ids: Set<ArchiveFile.ID>; var positions: [Int] }

    /// The selection's positions, from the last ones and the rows added and removed since; nil when the list
    /// changed order since, or the change is too large to be worth following.
    func followedSelectionPositions(_ sel: Set<ArchiveFile.ID>) -> [Int]? {
        guard let last = selectionPositions, last.order == displayedOrderGeneration,
              abs(last.ids.count - sel.count) <= 64 else { return nil }
        let removed = last.ids.subtracting(sel), added = sel.subtracting(last.ids)
        guard removed.count + added.count <= 64 else { return nil }
        var positions = removed.isEmpty ? last.positions : last.positions.filter { !removed.contains(displayed[$0].id) }
        guard let found = added.isEmpty ? [] : displayedPositions(of: added) else { return nil }
        for i in found {
            var lo = 0, hi = positions.count
            while lo < hi { let mid = (lo + hi) / 2; if positions[mid] < i { lo = mid + 1 } else { hi = mid } }
            positions.insert(i, at: lo)
        }
        return positions
    }

    /// Up to this many selected rows are found in the list one by one; more, and one pass over it is cheaper.
    static let selectionLookupLimit = 4_096

    /// Where each of these rows stands in `displayed`, found by binary search on the list's sort keys
    /// (W40.fix-reader-selection-at-size), so the cost is the selection's, not the library's: a scan of every row
    /// took 90-116 ms at 116k on each arrow key. Nil when any is not found that way (a row the list does not
    /// show, or one the library changed since the list was built), or there are too many: the caller scans.
    func displayedPositions(of ids: Set<ArchiveFile.ID>) -> [Int]? {
        guard ids.count <= Self.selectionLookupLimit, !displayed.isEmpty else { return nil }
        let rows = presentationLibrary.files(atPaths: ids.map(\.path))
        guard rows.count == ids.count else { return nil }
        let sort = self.sort, marks = lastSortMarks, rank = ftsRank ?? baseRank
        var positions: [Int] = []
        positions.reserveCapacity(rows.count)
        for row in rows {
            guard ids.contains(row.id), let i = Self.sortedPosition(of: row, in: displayed, before: {
                LibraryPresentation.listedBefore($0, $1, sort: sort, marks: marks, rank: rank)
            }) else { return nil }
            positions.append(i)
        }
        return positions
    }

    /// Where `file`'s row is in `list`, a list sorted by `before`: a binary search, then a walk over the rows
    /// whose sort keys equal its own. Nil when it is not there, or `list` is sorted some other way.
    static func sortedPosition(of file: ArchiveFile, in list: [ArchiveFile],
                                       before: (ArchiveFile, ArchiveFile) -> Bool) -> Int? {
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if before(list[mid], file) { lo = mid + 1 } else { hi = mid }
        }
        var k = lo
        while k < list.count, !before(file, list[k]) {
            if list[k].path == file.path { return k }
            k += 1
        }
        return nil
    }

    /// The inspector follows the selection only while it is shown (`inspectorTarget`).
    func followSelectionInInspector() {
        guard showingEditor else { return }
        let files = selectedFilesCache
        let old = inspectorTarget.paths
        if files.count == old.count, zip(files, old).allSatisfy({ $0.path == $1 }) { return }
        let paths = files.map(\.path)
        if paths.count == old.count, Set(paths) == Set(old) {
            inspectorTarget.paths = paths   // the same files in a new order: the same editor
        } else {
            inspectorTarget = InspectorTarget(paths: paths, generation: inspectorTarget.generation &+ 1)
        }
    }

    /// A row the filter hid leaves the selection, as it leaves the table's highlight; kept, it was
    /// counted in the status bar and came back selected when the filter cleared
    /// (`W40.fix-reader-phantom-selection`). Losing a selection to a narrowing filter is the price,
    /// as in Finder.
    func pruneSelectionToDisplayed() {
        guard !selection.isEmpty, displayedPositions(of: selection) == nil else { return }
        let visible = Set(displayed.map(\.id))
        if !selection.isSubset(of: visible) { selection.formIntersection(visible) }
    }

    /// Tag cloud over the *currently displayed* rows: each **subject** tag with the number of visible
    /// files carrying it, alphabetical (the view scales font size by count via log). Counts each tag
    /// once per file. Built from `subjects` (not `topicalTags`) so clicking a chip is always a valid
    /// subject filter — quality (Q1–Q3) and marker-color have their own dedicated controls.
    /// Date-facet-like tokens (year/month/day/decade) are excluded even if they were demoted to
    /// `subjects` during a facet collision — they clutter the cloud and have their own column.
    var tagCloud: [(tag: String, count: Int)] {
        if let cached = _tagCloudCache { return cached }
        // Case variants are one tag, shown in the spelling most of the visible files use.
        let result = tagCounts(displayed.lazy.map(\.subjects), include: { !DocumentTags.isDateFacetLike($0) })
            .sorted { $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
        _tagCloudCache = result
        return result
    }

    /// The tag cloud's minimum-count control (W40.fix-reader-tagcloud-threshold): the tags used on at least
    /// `minimumCount` of the visible files. A tag that is in the tag filter stays, whatever its count, so it can
    /// still be clicked off.
    nonisolated static func tagCloud(_ cloud: [(tag: String, count: Int)], minimumCount: Int,
                         keeping active: Set<String>) -> [(tag: String, count: Int)] {
        guard minimumCount > 1 else { return cloud }
        let activeKeys = Set(active.map(tagKey))
        return cloud.filter { $0.count >= minimumCount || activeKeys.contains(tagKey($0.tag)) }
    }

    // MARK: Folder tree (sidebar)

    // Cheap change-signatures (see `LibraryChangeSignature`) so a tag edit — which never moves files and,
    // for read-state/quality, never touches subjects — doesn't rebuild path-/subject-invariant derived
    // state on every library emission (or re-run it on a repeat emission from a re-walk). A false
    // "unchanged" only ever
    // yields a briefly-stale derived cache, self-healing on the next real change; never a data risk.

    /// React to a new `presentationLibrary.files`: rebuild only what actually changed, then recompute + index.
    func libraryDidChange() {
        let change = presentationLibrary.takeChange()
        if ReaderStages.measure("model.applyRowChanges", { applyRowChanges(change) }) {
#if DEBUG
            rowPatchesForTesting += 1
#endif
            return
        }
        let files = presentationLibrary.files
        let ps = LibraryChangeSignature.paths(files)
        let pathsChanged = ps != pathsSig
        if pathsChanged { pathsSig = ps; ReaderStages.measure("model.buildFolderTree") { rebuildFolderTrees() } }            // paths → folder tree
        // Tag edits leave the path set alone. At scale the cache + sort pass used to block the
        // first frame with the verified chip for ~400 ms (50k rows, Debug). Prepare immutable data
        // off-main; smaller libraries keep the cheap synchronous path. No write or ledger work moves.
        if !pathsChanged, files.count >= 1_000 {
            let revision = libraryRevision, view = viewRevision, filesRevision = presentationLibrary.filesRevision
            let input = presentationInput(files), previousSubjects = subjectsSig
            let preparation = Task.detached(priority: .userInitiated) {
                ReaderStages.measure("presentation.prepare") {
                    LibraryPresentation.Refresh.prepare(input, previousSubjects: previousSubjects)
                }
            }
            libraryPreparation = preparation
            Task { [weak self] in
                guard let self else { return }
                guard let result = await preparation.value, !preparation.isCancelled,
                      self.libraryRevision == revision else {
                    // Superseded unapplied: the change it was rebuilding for (signatures, counts, indexing) is
                    // done by nothing else, so the next change must rebuild too, not patch.
                    if self.libraryPreparation == preparation {
                        self.libraryPreparation = nil
                        self.presentedFilesRevision = nil
                    }
                    return
                }
                self.libraryPreparation = nil
                ReaderStages.measure("model.libraryDidChange (prepared)") {
                    self.updateLibraryCaches(subjects: result.subjectsSignature, matches: result.matchSignature,
                                             spellings: result.spellings)
                    // A filter/sort/flag change may already have recomputed a newer presentation.
                    if self.viewRevision == view {
                        self.present(result.presentation, marks: input.marks, filesRevision: filesRevision)
                    }
                    self.finishLibraryChange(files, pathsChanged: false)
                }
            }
            return
        }
        libraryPreparation = nil   // an interrupted preparation is superseded by this whole rebuild
        let ss = LibraryChangeSignature.subjects(files)
        let spellings = ss == subjectsSig ? nil : LibraryPresentation.subjectSpellings(files)
        updateLibraryCaches(subjects: ss, matches: LibraryChangeSignature.matchFacets(files), spellings: spellings)
        recompute()
        finishLibraryChange(files, pathsChanged: pathsChanged)
    }

    /// A change that only replaced rows (their tags; no row came or went, no file's content changed) is
    /// patched from those rows alone (W40.fix-reader-change-incremental): each moves in `displayed` only if its
    /// sort key changed, enters or leaves it as the filter says, the smart-folder counts move by its
    /// difference, and the selection loses only a row that left. No indexing pass, format-status read, prune
    /// or second recompute starts: a tag change cannot change what those read. False: rebuild instead,
    /// because rows came or went, a file's content changed (the index must read it), or the list is in a
    /// state a patch cannot extend (empty, or a rebuild still preparing).
    func applyRowChanges(_ change: LibraryChangeSet) -> Bool {
        guard let rows = change.rows, !rows.isEmpty, libraryPreparation == nil, !displayed.isEmpty,
              change.fields.isSubset(of: .tags) else { return false }
        let changed = rows.values.compactMap { row in row.old.flatMap { old in row.new.map { (old, $0) } } }
        guard changed.count == rows.count else { return false }
        // The list must stand where the change set starts. A recompute in between (a filter, a sort, a
        // flag) already shows the new rows, and only the parts that do not read the list remain.
        if presentedFilesRevision == change.toRevision {
            applyFacetChanges(changed, change: change)
            return true
        }
        guard presentedFilesRevision == change.fromRevision else { return false }

        let predicate = rowPredicate(scope: scope, filter: filter, ftsPaths: ftsPaths)
        let excluded = excludedAbsolutePrefixes()
        let sort = self.sort, marks = lastSortMarks, rank = ftsRank ?? baseRank
        func before(_ a: ArchiveFile, _ b: ArchiveFile) -> Bool {
            LibraryPresentation.listedBefore(a, b, sort: sort, marks: marks, rank: rank)
        }
        /// Where `file`'s row is in `list`: by binary search on its sort keys, else (a list sorted some other
        /// way) by a scan.
        func position(of file: ArchiveFile, in list: [ArchiveFile]) -> Int? {
            Self.sortedPosition(of: file, in: list, before: before) ?? list.firstIndex { $0.path == file.path }
        }

        var list = displayed
        var membershipChanged = false, orderChanged = false, cloudChanged = false
        var left = Set<ArchiveFile.ID>()
        var ambiguous = ambiguousDateCount
        for (old, new) in changed {
            if LibraryPresentation.isExcluded(new.path, by: excluded) { continue }
            ambiguous += (new.dateIsAmbiguous ? 1 : 0) - (old.dateIsAmbiguous ? 1 : 0)
            if old.subjects != new.subjects { cloudChanged = true }
            let shown = predicate(new)
            if let i = position(of: old, in: list) {
                if shown, i == 0 || !before(new, list[i - 1]), i == list.count - 1 || !before(list[i + 1], new) {
                    list[i] = new
                    continue
                }
                list.remove(at: i)
                orderChanged = true
                if !shown { membershipChanged = true; left.insert(new.id); continue }
            } else if !shown {
                continue
            } else {
                membershipChanged = true
            }
            var lo = 0, hi = list.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if before(list[mid], new) { lo = mid + 1 } else { hi = mid }
            }
            list.insert(new, at: lo)
        }
        guard !list.isEmpty else { return false }   // the empty list's explanation needs the whole rebuild

        // Every selected row left: the next row stays selected in their place, the previous at the end, so the arrow
        // keys carry on from there (owner, 2026-11-10, W40.reader-selection-current). Found in the list as it stood.
        let successor = selection.isEmpty || !selection.isSubset(of: left) ? nil
            : Self.rowAfterLeaving(selection, in: displayed, left: left,
                                   oldRows: Dictionary(changed.map { ($0.0.id, $0.0) }, uniquingKeysWith: { a, _ in a }),
                                   position: position(of:in:))

        displayed = list
        displayedGeneration += 1
        if orderChanged || membershipChanged { displayedOrderGeneration += 1 }
        if membershipChanged {
            duplicatedNames = DuplicateNames.duplicatedNames(in: list)
            cloudChanged = true
        }
        if cloudChanged { _tagCloudCache = nil }
        if ambiguous != ambiguousDateCount { ambiguousDateCount = ambiguous }

        // The selection: a row that left goes, and the cache takes the changed rows' new values.
        let changedIDs = Set(changed.map(\.1.id))
        if !left.isEmpty, !selection.isDisjoint(with: left) {
            patchingSelection = successor == nil
            selection = successor.map { [$0] } ?? selection.subtracting(left)   // a successor's cache is built anew
            patchingSelection = false
        }
        if successor != nil {
            // `refreshSelectionCache` ran against the new list.
        } else if selection.isEmpty {
            if !selectedFilesCache.isEmpty { selectedFilesCache = [] }
        } else if !selection.isDisjoint(with: changedIDs) || !left.isEmpty {
            let shownNow = changed.map(\.1).filter { selection.contains($0.id) && !left.contains($0.id)
                                                     && !LibraryPresentation.isExcluded($0.path, by: excluded)
                                                     && predicate($0) }
            let kept = selectedFilesCache.filter { !changedIDs.contains($0.id) }
            selectedFilesCache = ReaderStages.measure("model.selectionCache (patch)") {
                (kept + shownNow).sorted(by: before)   // the list's order, as `refreshSelectionCache` gives
            }
        }

        presentedFilesRevision = change.toRevision
        applyFacetChanges(changed, change: change)

        if orderChanged || membershipChanged { checkSelectionEnds() }
        restoreSelectionIfNeeded()
        applyPendingRevealIfPossible()
        if membershipChanged { reapplyPendingTopRow() }
        return true
    }

    /// The row that takes the selection's place when every selected row leaves the list: the first row after the
    /// last of them that stays, else the last row before the first of them that stays (W40.reader-selection-current).
    /// `list` is the list before the change, `oldRows` the selected rows as they were in it; nil if none is found.
    static func rowAfterLeaving(_ selection: Set<ArchiveFile.ID>, in list: [ArchiveFile], left: Set<ArchiveFile.ID>,
                                oldRows: [ArchiveFile.ID: ArchiveFile],
                                position: (ArchiveFile, [ArchiveFile]) -> Int?) -> ArchiveFile.ID? {
        let positions = selection.compactMap { oldRows[$0].flatMap { position($0, list) } }
        guard let first = positions.min(), let last = positions.max() else { return nil }
        if last + 1 < list.count, let after = list[(last + 1)...].first(where: { !left.contains($0.id) }) {
            return after.id
        }
        return list[..<first].last { !left.contains($0.id) }?.id
    }

    /// What the changed rows' facets feed besides the list: the match signature, the smart-folder counts, and
    /// the subjects only if they moved.
    func applyFacetChanges(_ changed: [(ArchiveFile, ArchiveFile)], change: LibraryChangeSet) {
        for (old, new) in changed {
            matchSig ^= LibraryChangeSignature.matchFacets(of: old) ^ LibraryChangeSignature.matchFacets(of: new)
        }
        applyCountChanges(change)
        if changed.contains(where: { $0.0.subjects != $0.1.subjects }) { refreshSubjectsInBackground() }
    }

#if DEBUG
    /// Library changes `applyRowChanges` patched rather than rebuilt.
#endif

    /// The subject union and its spellings after a patch that changed a row's subjects, off the main actor. A
    /// newer refresh, or a whole rebuild that set them itself, supersedes it.
    func refreshSubjectsInBackground() {
        subjectsGeneration += 1
        let generation = subjectsGeneration, files = presentationLibrary.files, previous = subjectsSig
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                ReaderStages.measure("model.subjects (background)") { () -> (Int, [String]?) in
                    let ss = LibraryChangeSignature.subjects(files)
                    return (ss, ss == previous ? nil : LibraryPresentation.subjectSpellings(files))
                }
            }.value
            guard let self, generation == self.subjectsGeneration else { return }
            self.subjectsSig = result.0
            if let spellings = result.1 {
                self.allSubjectsCache = spellings
                self.subjectSpellingByKey = Dictionary(spellings.map { (tagKey($0), $0) }, uniquingKeysWith: { a, _ in a })
            }
        }
    }

    func updateLibraryCaches(subjects: Int, matches: Int, spellings: [String]?) {
        subjectsGeneration += 1   // supersedes a background subjects refresh
        subjectsSig = subjects
        if let spellings {
            allSubjectsCache = spellings
            subjectSpellingByKey = Dictionary(spellings.map { (tagKey($0), $0) }, uniquingKeysWith: { a, _ in a })
        }
        if matches != matchSig { matchSig = matches; refreshSmartFolderCounts() }
    }

    func finishLibraryChange(_ files: [ArchiveFile], pathsChanged: Bool) {
        ReaderStages.measure("model.finishLibraryChange") { finishLibraryChangeStages(files, pathsChanged: pathsChanged) }
    }

    /// The files the content index covers: excluded folders are never added to it.
    func indexableFiles(_ files: [ArchiveFile], in archive: WorkspaceArchive? = nil) -> [ArchiveFile] {
        let store = archive?.store ?? rootStore
        let exclusions = archive?.exclusions ?? excludedFolders
        if let rootPath = store.discoveredPathPrefix, !exclusions.excludedRelativePaths.isEmpty {
            return files.filter { !exclusions.isExcludedAbsolute($0.path, rootPath: rootPath) }
        }
        return files
    }

    func finishLibraryChangeStages(_ files: [ArchiveFile], pathsChanged: Bool) {
        indexPrimaryArchive(hasAdditionalArchives ? library.files : files)
        if library.usesCatalogue { refreshCatalogueEditHistory() }
        checkImproveOCRReceipts(libraryChanged: true)   // W44.reocr-reader: replaced files keep their dates
        if pathsChanged {
            refreshFormatStatuses()     // format status is path-keyed; tag-only edits can't change it
            if !hasAdditionalArchives { refreshContainers() }
        }
        restoreSelectionIfNeeded()
        applyPendingRevealIfPossible()
    }

    func indexPrimaryArchive(_ files: [ArchiveFile]) {
        let filesToIndex = indexableFiles(files)
        indexer.startIndexing(filesToIndex)
        // Prune stale index rows — separate from startIndexing (a destructive delete must never ride
        // a harmless-on-empty indexing emission). Gated: settled + non-empty + root known.
        // Uses filesToIndex (excludes user-excluded folders) so excluded paths are eligible for pruning.
        //
        // `phase.isSettled` is strictly narrower than the `!isGathering` it replaced (plan §7a.4): a
        // revalidating OR degraded pass now blocks pruning too, because both hand over a snapshot that
        // omits files they merely failed to reach — and `pruneIfSettled` treats every omission as a
        // deletion candidate.
        if library.phase.isSettled, !filesToIndex.isEmpty, let rootPath = rootStore.discoveredPathPrefix {
            indexer.pruneIfSettled(currentPaths: filesToIndex.map(\.path), rootPrefix: rootPath)
        }
    }

    /// Scope the list to a folder subtree (nil = whole root), then recompute.
    ///
    /// Recomputes explicitly rather than leaning on `NavigationWindowView`'s `.onChange(of: filter)`:
    /// this is driven from the sidebar's `List(selection:)` binding, whose `set` runs *inside* SwiftUI's
    /// selection-commit (a mutation during a view update). `.onChange` can miss such a change (it may
    /// reconcile its tracked value to the new one before comparing), which left the highlight moving to
    /// the clicked row while the list + status bar stayed on the old scope. Recompute here is the
    /// deterministic path; the `.onChange` still covers filter-bar edits made from their own closures.
    func setFolderScope(_ path: String?) {
        let leaving = visit
        defer { recordMove(leaving: leaving) }
        let scopeWasActive = scope != nil
        if scopeWasActive { exitScope() }
        guard scopeWasActive || filter.pathPrefix != path else { return }
        filter.pathPrefix = path
        recomputeInBackground()
    }

    /// Whether the list is narrowed by anything "Show in All Files" would lift: a folder, a smart folder or
    /// search, the filter bar or Find.
    var canShowInAllFiles: Bool {
        guard !selection.isEmpty else { return false }
        var neutral = LibraryFilter()
        neutral.read = AppSettings.defaultReadFilter
        return scope != nil || filter != neutral || !fullTextQuery.isEmpty || !filterSearchText.isEmpty
    }

    /// "Show in All Files" (W40.reader-show-in-all-files, owner 2026-11-17): the selected rows among their
    /// neighbours. Lifts the scope, folder, filters and Find as a deep-link reveal does, then selects the same
    /// rows and scrolls to the first. A read filter left by the default that would hide one of them is
    /// lifted too, since a row not shown is not among its neighbours. A move for Back, which returns to the
    /// search with its selection.
    /// The list is built off main at corpus size, as choosing All Files is; the selection is put back as a Back's
    /// is, once the list is presented. It is emptied first so that putting it back scrolls to it.
    func showInAllFiles() {
        guard !selection.isEmpty else { return }
        showInAllFiles(ids: selection, files: selectedFiles)
    }

    /// Shows `files` (their `ids`) among their neighbours, as `showInAllFiles()` does with the selection: also how a
    /// container warning's Show reaches a file the list does not show now (W49.reader-ct-warnings-all).
    func showInAllFiles(ids: Set<ArchiveFile.ID>, files: [ArchiveFile]) {
        showFileLocation(folder: nil, ids: ids, files: files)
    }

    private func showFileLocation(folder: String?, ids: Set<ArchiveFile.ID>, files: [ArchiveFile]) {
        guard !ids.isEmpty else { return }
        let leaving = visit
        clearUserFilters(recompute: false)
        if scope != nil { exitScope() }
        filter.pathPrefix = folder
        if !files.allSatisfy(filter.matches) { filter.read = .all }
        selection = []
        recomputeInBackground()
        recordMove(leaving: leaving)
        pendingVisitSelection = (.folder(folder), ids, selection)
        visitAwaitsList = listBuildPending
        reapplyVisitSelection()
    }

    // MARK: Back and Forward (W40.reader-back-forward)

    /// What the navigation window shows, for Go ▸ Back and Forward: a folder (nil is All Files), a saved smart
    /// folder, or an Advanced Search run without saving.
    enum Place: Equatable {
        case folder(String?)
        case smartFolder(UUID)
        case search(SavedSearch)
    }

    /// The filters and selected rows on leaving a place. These visits live only in the window's history.
    struct Visit {
        let place: Place
        let filter: LibraryFilter
        let query: String
        let selection: Set<ArchiveFile.ID>

        func hasSameLocation(as other: Visit) -> Bool {
            place == other.place && filter == other.filter && query == other.query
        }
    }

    enum FilterText { case name, ocr }

    var currentPlace: Place {
        guard let scope else { return .folder(filter.pathPrefix) }
        return scopeIsSaved ? .smartFolder(scope.id) : .search(scope)
    }

    var visit: Visit {
        var snapshot = filter
        if nameFilterHasDraft { snapshot.searchText = filterSearchText }
        return Visit(place: currentPlace, filter: snapshot, query: fullTextQuery, selection: selection)
    }

    func changeFilters(_ edit: (inout LibraryFilter) -> Void) {
        let leaving = visit
        var updated = filter
        edit(&updated)
        guard filter != updated else { return }
        filter = updated
        recordMove(leaving: leaving)
        recomputeInBackground()
    }

    /// Typing in a field is one visit. Return to the filter in effect before that editing session began.
    func editFilterText(_ field: FilterText, to text: String) {
        guard text != (field == .name ? filterSearchText : fullTextQuery) else { return }
        if filterTextEdit?.field != field {
            finishFilterTextEdit(at: visit)
            filterTextEdit = (field, visit)
        }
        pendingVisitSelection = nil
        if field == .name {
            nameFilterHasDraft = true
            filterSearchText = text
        } else {
            fullTextQuery = text
        }
    }

    func endFilterTextEdit(_ field: FilterText) {
        if filterTextEdit?.field == field { finishFilterTextEdit(at: visit) }
    }

    private func finishFilterTextEdit(at ending: Visit) {
        guard let edit = filterTextEdit else { return }
        filterTextEdit = nil
        if !edit.start.hasSameLocation(as: ending) { placeHistory.record(leaving: edit.start) }
    }

    private var hasUnrecordedFilterEdit: Bool {
        filterTextEdit.map { !$0.start.hasSameLocation(as: visit) } ?? false
    }

    var canGoBack: Bool { hasUnrecordedFilterEdit || placeHistory.back.contains(where: placeExists) }
    var canGoForward: Bool { !hasUnrecordedFilterEdit && placeHistory.forward.contains(where: placeExists) }

    func goBack() {
        finishFilterTextEdit(at: visit)
        guard let to = placeHistory.goBack(from: visit, isAvailable: placeExists) else { return }
        travel(to)
    }

    func goForward() {
        guard canGoForward else { return }
        finishFilterTextEdit(at: visit)
        guard let to = placeHistory.goForward(from: visit, isAvailable: placeExists) else { return }
        travel(to)
    }

    /// Deleted smart folders and folders outside the open workspace are skipped.
    func placeExists(_ visit: Visit) -> Bool {
        switch visit.place {
        case .smartFolder(let id): return savedSearches.searches.contains { $0.id == id }
        case .folder(let path?): return archivePrefixes.isEmpty || archiveStore(containingPath: path) != nil
        default: return true
        }
    }

    func recordMove(leaving: Visit) {
        guard !leaving.hasSameLocation(as: visit) else { return }
        finishFilterTextEdit(at: leaving)
        placeHistory.record(leaving: leaving)
        pendingVisitSelection = nil
    }

    func travel(_ to: Visit) {
        pendingVisitSelection = nil
        if to.place != currentPlace {
            switch to.place {
            case .folder: if scope != nil { exitScope() }
            case .smartFolder(let id):
                if let search = savedSearches.searches.first(where: { $0.id == id }) { setScope(search, saved: true, announce: true) }
            case .search(let search): setScope(search, saved: false, announce: true)
            }
        }
        if to.query != fullTextQuery { resetFullTextSearch() }
        filter = to.filter
        nameFilterHasDraft = false
        filterSearchText = to.filter.searchText
        fullTextQuery = to.query
        recomputeInBackground()
        pendingVisitSelection = (to.place, to.selection, selection)
        visitAwaitsList = listBuildPending
        reapplyVisitSelection()
    }

    /// From a folder, go up one level. From results or All Files, show the selected file's
    /// physical folder. The top-level folder is represented by All Files in a single archive.
    private var enclosingDestination: (folder: String?, file: ArchiveFile?)? {
        if scope == nil, let folder = filter.pathPrefix, let root = archiveStore(containingPath: folder)?.discoveredPathPrefix {
            let parent = (folder as NSString).deletingLastPathComponent
            return (folder == root || (parent == root && !hasAdditionalArchives) ? nil : parent, nil)
        }
        if selectedFiles.count == 1, let file = selectedFiles.first,
           let root = archiveStore(containingPath: file.path)?.discoveredPathPrefix {
            let folder = (file.path as NSString).deletingLastPathComponent
            if folder != root || hasAdditionalArchives || scope != nil || canShowInAllFiles {
                return (folder == root && !hasAdditionalArchives ? nil : folder, file)
            }
        }
        return scope == nil ? nil : (nil, nil)
    }

    private var enclosingContainerFacet: ContainerFacet? {
        guard filter.pathPrefix == nil || scope != nil else { return nil }
        return filter.activeContainerFacets.last?.facet
    }

    var canGoToEnclosingFolder: Bool { enclosingContainerFacet != nil || enclosingDestination != nil }

    func goToEnclosingFolder() {
        if let facet = enclosingContainerFacet {
            changeFilters { $0.setContainerFacet(facet, nil) }
            return
        }
        guard let destination = enclosingDestination else { return }
        if let file = destination.file {
            showEnclosingFolder(of: file)
        } else {
            setFolderScope(destination.folder)
        }
    }

    /// Also used by the Document window. Reuse Show in All Files' selection path so a background
    /// rebuild cannot leave the document selected in the list that was just left.
    func showEnclosingFolder(of file: ArchiveFile) {
        let folder = (file.path as NSString).deletingLastPathComponent
        guard let root = archiveStore(containingPath: file.path)?.discoveredPathPrefix else { return }
        showFileLocation(folder: folder == root && !hasAdditionalArchives ? nil : folder, ids: [file.id], files: [file])
    }

    func showEnclosingFolder(of path: String) {
        guard let file = presentationLibrary.files(atPaths: [path]).first else { return }
        showEnclosingFolder(of: file)
    }

    /// Select the returned-to place's rows that are listed. Rows a smart folder's text rules bring in later are
    /// added as they arrive, until the user changes the selection or the place.
    func reapplyVisitSelection() {
        guard let pending = pendingVisitSelection, !listBuildPending else { return }   // the list is the place left
        guard pending.place == currentPlace, selection == pending.applied else { pendingVisitSelection = nil; return }
        let listed = pending.ids.isEmpty ? [] : pending.ids.intersection(displayed.lazy.map(\.id))
        if listed == pending.ids { pendingVisitSelection = nil }
        guard listed != selection else { return }
        let firstNew = displayed.first { listed.contains($0.id) && !selection.contains($0.id) }
        selection = listed
        pendingVisitSelection?.applied = listed
        if let firstNew { requestScroll(to: firstNew.id) }
    }

}
