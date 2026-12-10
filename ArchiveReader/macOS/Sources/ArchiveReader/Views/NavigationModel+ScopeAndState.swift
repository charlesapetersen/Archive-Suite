import Foundation
import Combine
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationModel {
    // MARK: Saved searches / scope

    /// Save what the list shows as a smart folder: the scope's rules narrowed by the filter bar and Find.
    func saveCurrentSearch(name: String) {
        savedSearches.add(name: name, search: effectiveSearch)
    }

    /// What the list shows, as rules: the base scope (smart folder or Advanced Search) AND the filter bar AND
    /// the Find box, as `rowPredicate` applies them.
    var effectiveSearch: AdvancedSearch {
        (scopeRules ?? AdvancedSearch()).narrowed(by: AdvancedSearch(filter: filter, fullTextQuery: fullTextQuery, catalogueMode: library.usesCatalogue))
    }

    /// A human-readable default name for "save current filters as a smart folder", built from the
    /// active smart folder's name and the active filter facets (e.g. "Unread · Q1 · Jerry Brown · Batch-A").
    var suggestedSmartFolderName: String {
        let f = filter
        var parts: [String] = scope.map { [$0.name] } ?? []
        switch f.read {
        case .all: break
        case .read: parts.append("Read")
        case .unread: parts.append("Unread")
        case .noReadState: parts.append("No read-state")
        }
        if !f.qualities.isEmpty {
            parts.append(f.qualities.sorted().map { "Q\($0)" }.joined(separator: "/"))
        }
        if let years = f.dateYearsSummary { parts.append(years) }
        if !f.subjects.isEmpty {
            parts.append(f.subjects.sorted().joined(separator: " + "))
        }
        if let p = f.pathPrefix, !p.isEmpty { parts.append(URL(fileURLWithPath: p).lastPathComponent) }
        parts += f.activeContainerFacets.map(\.value)
        let fn = f.searchText.trimmingCharacters(in: .whitespaces)
        if !fn.isEmpty { parts.append("name:\(fn)") }
        let q = fullTextQuery.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { parts.append("\u{201c}\(q)\u{201d}") }
        return parts.isEmpty ? "Smart Folder" : parts.joined(separator: " \u{b7} ")
    }


    /// Enter a smart-folder scope: the saved search becomes the visible universe; user filters reset.
    /// `saved` false is an Advanced Search run without saving; one with no active rule leaves the scope.
    func applyScope(_ search: SavedSearch, saved: Bool = true) {
        let leaving = visit
        defer { recordMove(leaving: leaving) }
        guard saved || search.search.isActive else {
            exitScope()
            clearUserFilters(recompute: false)
            recomputeInBackground()
            return
        }
        setScope(search, saved: saved, announce: true)
        clearUserFilters(recompute: false)
        recomputeInBackground()
    }

    /// Open the Advanced Search form on what the list shows now (the scope, the filter bar and Find, as rules),
    /// or on the starter rows when nothing is in effect.
    /// Inside a saved smart folder the form starts from its rules as saved, so saving back keeps a folder rule
    /// that is outside the current root, and it remembers the folder to offer Save to it.
    func openAdvancedSearch() {
        let origin = savedScope
        let current = origin.map { scopeNarrowedByFilters($0) } ?? effectiveSearch
        advancedSearchRequest = AdvancedSearchRequest(editing: nil, origin: origin,
                                                      search: current.isActive ? current : .starter)
    }

    /// The saved smart folder in scope, as the store holds it now; nil for no scope or an unsaved search.
    var savedScope: SavedSearch? {
        guard scopeIsSaved, let id = scope?.id else { return nil }
        return savedSearches.searches.first { $0.id == id }
    }

    /// `folder`'s saved rules AND the filter bar AND the Find box.
    func scopeNarrowedByFilters(_ folder: SavedSearch) -> AdvancedSearch {
        folder.search.narrowed(by: AdvancedSearch(filter: filter, fullTextQuery: fullTextQuery, catalogueMode: library.usesCatalogue))
    }

    /// Whether the filter bar offers Save to the smart folder in scope: one is, and filters narrow it.
    var canSaveFiltersToScope: Bool {
        guard let folder = savedScope else { return false }
        return scopeNarrowedByFilters(folder) != folder.search
    }

    /// The filter bar's Save to "<name>": the smart folder in scope takes its rules AND the filters as its rules,
    /// and the filters clear, since they are now the folder's own (W40.reader-smart-folder-update).
    func saveFiltersToScope() {
        guard let folder = savedScope else { return }
        saveToSmartFolder(folder.id, search: scopeNarrowedByFilters(folder))
    }

    /// Replace a smart folder's rules with `search` and show it, user filters cleared (the form's Save to
    /// "<name>", and the filter bar's). Nothing happens when the folder is gone.
    func saveToSmartFolder(_ id: UUID, search: AdvancedSearch) {
        guard savedSearches.searches.contains(where: { $0.id == id }) else {
            statusMessage = "That smart folder no longer exists — use Save as New Smart Folder."
            return
        }
        savedSearches.update(id, search: search)
        guard let saved = savedSearches.searches.first(where: { $0.id == id }) else { return }
        applyScope(saved)
    }

    /// A folder rule's value as the form shows it: its path under the archive root, or the folder's own name.
    func relativeFolderName(_ path: String) -> String {
        guard let root = rootStore.discoveredPathPrefix.map({ $0.hasSuffix("/") ? String($0.dropLast()) : $0 }),
              path.hasPrefix(root + "/") else { return URL(fileURLWithPath: path).lastPathComponent }
        return String(path.dropFirst(root.count + 1))
    }

    /// Pick a folder for a folder rule, starting in the archive. Only the path is kept; nothing is opened or
    /// written. nil when cancelled.
    func chooseFolderForRule(startingAt current: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose a folder in the archive."
        if !current.isEmpty { panel.directoryURL = URL(fileURLWithPath: current) }
        else if let root = rootStore.root { panel.directoryURL = root }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.standardizedFileURL.path
    }

    /// Delete a smart folder, from the sidebar's menu or the toolbar's Saved ▸ Delete. The open one is left first,
    /// with the whole list built off the main actor, so neither the sidebar's selection sync nor the store's
    /// change runs that pass on the main thread (W40.fix-reader-smart-folder-delete). Not a move for Back.
    func deleteSmartFolder(_ id: UUID) {
        if scopeIsSaved, scope?.id == id { exitScope(); recomputeInBackground() }
        savedSearches.delete(id)
    }

    /// Edit Smart Folder: the form, filled in with the folder's rules.
    func editSmartFolder(_ search: SavedSearch) {
        advancedSearchRequest = AdvancedSearchRequest(editing: search, search: search.search)
    }

    /// How many files `search` matches over the whole library (excluded folders left out), for the form's count.
    /// Its text rules run through the index first.
    /// Cancelling the calling task (the form's next edit) stops the row pass too; the count it then returns is
    /// partial, for a caller that drops it.
    func countMatches(_ search: AdvancedSearch) async -> Int {
        await countWithBasis(search, cancellable: true).count
    }

    /// A saved search as it was last counted: its rules as tested and their outside answers (text hits, flagged,
    /// needs attention). A row change then moves the count by that row's difference
    /// (W40.fix-reader-change-incremental). Valid until a refresh: every input that changes these answers
    /// (an index pass, a flag, an exclusion, the saved rules) starts one.
    struct CountBasis: Sendable {
        let search: AdvancedSearch
        /// From `prepared()`: tested with `matchesPrepared`.
        let rules: AdvancedSearch
        let context: RuleContext
        /// The `presentationLibrary.filesRevision` its rows were counted at.
        let filesRevision: UInt64

        func counts(_ file: ArchiveFile, excluded: [String]) -> Bool {
            !LibraryPresentation.isExcluded(file.path, by: excluded) && rules.matchesPrepared(file, context)
        }
    }

    /// `countMatches`, with the basis it counted on. The row test runs off the main actor over the library as
    /// it is when the text answers arrive. `cancellable`: the caller's cancellation stops the text queries
    /// still to run and the row pass, so a form edited rule after rule at full corpus size does not stack one
    /// whole-library pass per edit (W40.fix-reader-advanced-many-rules).
    func countWithBasis(_ search: AdvancedSearch,
                                cancellable: Bool = false) async -> (basis: CountBasis, count: Int) {
        let rules = search.droppingFolders(outside: archivePrefixes).search
        let hits = await textHits(for: rules, stopOnCancel: cancellable)
        var context = ruleContext(for: rules)
        context.textHits = hits
        context.catalogueHits = await catalogueHits(for: rules, stopOnCancel: cancellable)
        let files = presentationLibrary.files, excluded = excludedAbsolutePrefixes()
        let basis = CountBasis(search: search, rules: rules.prepared(), context: context,
                               filesRevision: presentationLibrary.filesRevision)
        if cancellable, Task.isCancelled { return (basis, 0) }
        let pass = Task.detached(priority: .userInitiated) {
            ReaderStages.measure("model.countMatches.rows") {
                Self.countRows(files, basis: basis, excluded: excluded, cancellable: cancellable)
            }
        }
        let count = await withTaskCancellationHandler { await pass.value } onCancel: { pass.cancel() }
        return (basis, count)
    }

    /// The row pass, in waves of chunks across the cores; between waves a cancelled task stops. 116k rows
    /// under twelve name rules took 1.1 s at -O on one thread (W40.fix-reader-advanced-many-rules).
    nonisolated static func countRows(_ files: [ArchiveFile], basis: CountBasis, excluded: [String],
                                              cancellable: Bool) -> Int {
        let chunk = 4096
        let chunks = (files.count + chunk - 1) / chunk
        let wave = max(1, ProcessInfo.processInfo.activeProcessorCount)
        // Each worker writes its own chunk's slot, and the waves end before the sum reads them.
        nonisolated(unsafe) let counts = UnsafeMutableBufferPointer<Int>.allocate(capacity: max(chunks, 1))
        counts.initialize(repeating: 0)
        defer { counts.deallocate() }
        var start = 0
        while start < chunks {
            if cancellable, Task.isCancelled { break }
            let first = start, n = min(wave, chunks - start)
            DispatchQueue.concurrentPerform(iterations: n) { k in
                let c = first + k
                var hits = 0
                for i in (c * chunk)..<min(files.count, (c + 1) * chunk)
                where basis.counts(files[i], excluded: excluded) { hits += 1 }
                counts[c] = hits
            }
            start += n
        }
        return counts.reduce(0, +)
    }

    /// The excluded folders as absolute path prefixes, as the list and the counts test them.
    func excludedAbsolutePrefixes() -> [String] {
        workspaceRoots.flatMap { item in
            item.store.discoveredPathPrefix.map { item.exclusions.absolutePrefixes(rootPath: $0) } ?? []
        }
    }

    private func textExpressions(for search: AdvancedSearch, catalogueMode: Bool, index: ContentIndexer, stopOnCancel: Bool) async
        -> [UUID: String] {
        var expressions: [UUID: String] = [:]
        for rule in search.textRules {
            if stopOnCancel, Task.isCancelled { break }
            guard let expression = rule.ftsExpression(catalogueMode: catalogueMode) else { continue }
            if rule.supportsSimilarSpellings, rule.allowSimilarSpellings {
                expressions[rule.id] = await index.fuzzyOCRExpression(expression,
                    words: AdvancedSearch.words(rule.text), bodyOnly: catalogueMode)
            } else {
                expressions[rule.id] = expression
            }
        }
        return expressions
    }

    /// Each active text rule's index answer, by rule id.
    func textHits(for search: AdvancedSearch, stopOnCancel: Bool = false) async -> [UUID: Set<UTF8Key>] {
        let historicalSpelling = historicalSpellingFolding
        var hits: [UUID: Set<UTF8Key>] = [:]
        let sources = hasAdditionalArchives ? workspaceRoots.filter { $0.store.root != nil }
            : [(store: rootStore, library: library, indexer: indexer, exclusions: excludedFolders)]
        for root in sources {
            let expressions = await textExpressions(for: search, catalogueMode: root.library.usesCatalogue,
                                                    index: root.indexer, stopOnCancel: stopOnCancel)
            for (id, expression) in expressions {
                if stopOnCancel, Task.isCancelled { return hits }
                let paths = await root.indexer.search(expression: expression, historicalSpelling: historicalSpelling)
                hits[id, default: []].formUnion(paths.lazy.map(UTF8Key.init))
            }
        }
        return hits
    }

    func catalogueHits(for search: AdvancedSearch, stopOnCancel: Bool = false) async
        -> [UUID: [UTF8Key: [UUID: Data]]] {
        let historicalSpelling = historicalSpellingFolding
        var hits: [UUID: [UTF8Key: [UUID: Data]]] = [:]
        for rule in search.catalogueRules {
            if stopOnCancel, Task.isCancelled { break }
            guard let expression = rule.catalogueExpression else { continue }
            for root in workspaceRoots where !hasAdditionalArchives || root.store.root != nil {
                let values = await root.indexer.catalogueHits(ftsExpression: expression, historicalSpelling: historicalSpelling)
                hits[rule.id, default: [:]].merge(values) { first, _ in first }
            }
        }
        return hits
    }

    /// The form's Search (or Save, when editing a smart folder): what its draft holds now.
    func commitAdvancedSearch(_ request: AdvancedSearchRequest) {
        if let editing = request.editing {
            updateSmartFolder(editing.id, search: request.search)
        } else {
            runAdvancedSearch(request.search)
        }
    }

    /// Run an Advanced Search without saving it: it becomes the base scope, like an unsaved smart folder.
    func runAdvancedSearch(_ search: AdvancedSearch) {
        applyScope(SavedSearch(name: "Advanced Search", search: search), saved: false)
    }

    /// Save an Advanced Search from the form as a new smart folder, and make it the scope.
    func saveAdvancedSearch(_ search: AdvancedSearch, name: String) {
        guard let id = savedSearches.add(name: name, search: search),
              let saved = savedSearches.searches.first(where: { $0.id == id }) else { return }
        applyScope(saved)
    }

    /// Edit Smart Folder: replace its rules; the active one shows the new rules at once.
    func updateSmartFolder(_ id: UUID, search: AdvancedSearch) {
        savedSearches.update(id, search: search)
        if scopeIsSaved, scope?.id == id, let current = savedSearches.searches.first(where: { $0.id == id }) {
            setScope(current, saved: true, announce: true)
            recompute()
        }
    }

    /// Set the scope and start its text rules; the user filters are left alone.
    func setScope(_ search: SavedSearch, saved: Bool, announce: Bool) {
        let (rules, dropped) = search.search.droppingFolders(outside: archivePrefixes)
        if dropped, announce {
            statusMessage = "A folder in this search isn't under the current archive root — that rule is left out."
        }
        let rulesChanged = scope?.id != search.id || scopeRules != rules
        scope = search
        scopeIsSaved = saved
        guard rulesChanged else { return }   // a rename: the rows, their answers and the sort all stand
        scopeRules = rules
        baseTextHits = [:]
        baseCatalogueHits = [:]
        baseRank = nil
        if rules.rankingExpression != nil, sort.first?.field != .relevance { sort = [ARSortDescriptor(field: .relevance)] }
        runBaseFullTextSearch()
    }

    /// Leave the scope (smart folder or Advanced Search); the caller recomputes.
    func exitScope() {
        scope = nil; scopeIsSaved = false; scopeRules = nil
        baseFtsGeneration += 1; baseTextHits = [:]; baseCatalogueHits = [:]; baseRank = nil
        if ftsRank == nil, sort.first?.field == .relevance { sort = LibrarySort.default }
    }

    /// Tooltip for every Clear All site: what `clearUserFilters` clears, and that a smart folder's own rules stay.
    var clearAllHelp: String {
        if let scope {
            let base = scopeIsSaved ? "the smart folder \u{201C}\(scope.name)\u{201D}" : "the Advanced Search"
            return "Clear every filter and search you added, returning to \(base)'s own rules"
        }
        return "Clear every filter and search. Each filter's \u{2715} clears just that one"
    }

    /// Reset user-applied filters to neutral (preserving the base scope). Every Clear All site calls this.
    func clearUserFilters(recompute doRecompute: Bool = true) {
        let leaving = visit
        filter = LibraryFilter()
        filter.read = AppSettings.defaultReadFilter
        nameFilterHasDraft = false
        filterSearchText = ""
        resetFullTextSearch()
        if doRecompute {
            recordMove(leaving: leaving)
            recomputeInBackground()
        }
    }

    func resetFullTextSearch() {
        fullTextQuery = ""
        ftsSearchTask?.cancel()
        ftsGeneration += 1
        ftsPaths = nil
        ftsRank = nil
        ftsSnippets = [:]
        if sort.first?.field == .relevance, baseRank == nil, scopeRules?.rankingExpression == nil {
            sort = LibrarySort.default
        }
    }

    /// Run the base scope's text rules through the index, one query each, into `baseTextHits`. The previous
    /// answers stay until the new ones arrive, so a refresh after an index pass does not flash the whole list.
    func runBaseFullTextSearch() {
        baseFtsGeneration += 1
        let generation = baseFtsGeneration
        guard let rules = scopeRules, rules.hasTextRules else { return }
        let historicalSpelling = historicalSpellingFolding
        Task { [weak self] in
            guard let self else { return }
            let ranked = await self.workspaceRankedSearch(snippetLimit: 0) { index, catalogue, _ in
                let expressions = await self.textExpressions(for: rules, catalogueMode: catalogue, index: index,
                                                             stopOnCancel: false)
                guard let expression = rules.rankingExpression(catalogueMode: catalogue, resolvedExpressions: expressions) else {
                    return ContentIndex.RankedSearch(paths: [], snippets: [:])
                }
                return await index.searchRanked(expression: expression, snippetLimit: 0,
                                                historicalSpelling: historicalSpelling)
            }
            guard generation == self.baseFtsGeneration else { return }
            let textRules = rules.textRules
            let hits: [UUID: Set<UTF8Key>]
            if textRules.count == 1, textRules[0].op != .noWords, rules.rankingExpression != nil {
                hits = [textRules[0].id: Set(ranked.paths.map(UTF8Key.init))]
            } else {
                hits = await self.textHits(for: rules)
            }
            let catalogueHits = await self.catalogueHits(for: rules)
            guard generation == self.baseFtsGeneration else { return }
            self.baseTextHits = hits
            self.baseCatalogueHits = catalogueHits
            self.baseRank = rules.rankingExpression.map { _ in Self.rankMap(ranked.paths) }
            self.recompute()
        }
    }

    /// Keep the active scope in sync with the saved-search store (delete → exit, rename or edit → refresh).
    func reconcileScopeWithStore() {
        guard let scope, scopeIsSaved else { return }
        if let current = savedSearches.searches.first(where: { $0.id == scope.id }) {
            if current != scope { setScope(current, saved: true, announce: false); recompute() }
        } else {
            // The active scope's saved search was deleted — exit the scope.
            exitScope(); recomputeInBackground()
        }
    }

    // MARK: Document-run convenience (opt-in; degrades when classification is absent)

    /// Extend the selection to the full document run(s) — a `Document Start` + its `Continuation`
    /// pages — for each currently-selected file, using the content index's classifications. Works
    /// over the whole library in filename order; a no-op with a note when classification is missing.
    func extendSelectionToDocumentRun() {
        let files = presentationLibrary.files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let paths = files.map(\.path)
        let snapshot = selection                              // the selection we're extending
        let selected = Set(selectedFiles.map(\.path))
        guard !selected.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            let cls = await self.workspaceIndexValues(for: paths) { await $0.classifications(for: $1) }
            // The await releases the main actor; if the user changed the selection meanwhile, abandon
            // this stale run instead of mixing a stale snapshot with the current selection (which would
            // pollute it). The selection itself is the epoch — no separate generation counter needed.
            guard self.selection == snapshot else { return }
            let classifications = paths.map { cls[UTF8Key($0)] }
            // Runs are found over the whole library (a filter must not split one), but only the members
            // the list shows join the selection (`W40.fix-reader-phantom-selection`).
            let visible = Set(self.displayed.map(\.id))
            var newSel = snapshot
            for (i, p) in paths.enumerated() where selected.contains(p) {
                if let range = DocumentRuns.runContaining(i, classifications: classifications) {
                    let archive = self.archiveStore(containingPath: p)
                    for j in range where visible.contains(files[j].id) {
                        if !self.hasAdditionalArchives || self.archiveStore(containingPath: files[j].path) === archive {
                            newSel.insert(files[j].id)
                        }
                    }
                }
            }
            if newSel != self.selection {
                self.selection = newSel
                self.statusMessage = "Extended selection to document run(s)."
            } else {
                self.statusMessage = "No document-run info (classification unavailable)."
            }
        }
    }

    // MARK: Flags (app-side, never written to the corpus)

    func toggleFlagSelection() {
        let paths = selectedFiles.map(\.path)
        guard !paths.isEmpty else { return }
        toggleFlag(paths: paths)
    }

    /// The document window's Toggle Flag (W40.fix-reader-menus-follow-window): the open file, not the list's selection.
    /// Returns false, with the reason in `statusMessage`, when none of the paths is in the library or a catalogue
    /// save could not start. In Catalogue Mode `completed` runs once the save has reported (W49.reader-doc-window-parity).
    @discardableResult func toggleFlag(paths: [String], completed: ((Set<String>) -> Void)? = nil) -> Bool {
        let files = libraryFiles(atPaths: paths)
        guard !files.isEmpty else { reportNotInLibrary(); return false }
        if library.usesCatalogue {
            let on = files.contains { row in
                guard let facts = catalogueFacts(for: row), let file = try? facts.file.get(),
                      case .value(let value) = file.pair.record.fileFields.flagged?.current else { return true }
                return !value
            }
            return applyCatalogueFileField(.flagged, .set(.flag(on)), paths: paths, completed: completed)
        }
        flags.toggleFlag(files.map(\.path))
        resortAfterFlagChange()
        return true
    }

    /// Select every currently-displayed file that carries `tag` (from the tag cloud context menu).
    /// Matches on `subjects` — the same facet the tag filter uses — so it agrees with the cloud below.
    func selectFiles(withTag tag: String) {
        selection = Set(displayed.filter { $0.hasSubject(tag) }.map(\.id))
    }

    // MARK: Display calendars (W24.cal1-reader; app-side, never written to the corpus)

    /// The calendar `file`'s date is shown in: its choice when Options allows it, else nil (as tagged).
    /// A choice is keyed by the root marker's GUID, so without a marker there is none.
    func displayCalendar(for file: ArchiveFile) -> DisplayCalendar? {
        guard DisplayCalendarSettings.isEnabled(defaults), let key = calendarKey(for: file) else { return nil }
        let calendar = displayCalendars.calendar(rootGUID: key.guid, relativePath: key.path)
        return calendar == .standard ? nil : calendar
    }

    /// The choice every selected file shares, for the menu's checkmark; nil when they differ or none
    /// of them can carry a choice.
    var selectionDisplayCalendar: DisplayCalendar? {
        var chosen = Set<DisplayCalendar>()
        for file in selectedFiles {
            guard let key = calendarKey(for: file) else { return nil }
            chosen.insert(displayCalendars.calendar(rootGUID: key.guid, relativePath: key.path))
        }
        return chosen.count == 1 ? chosen.first : nil
    }

    /// Whether a choice can be stored: a container-only root identity needs no archive write.
    var canChooseDisplayCalendar: Bool { rootStore.preferenceGUID != nil }

    func setDisplayCalendar(_ calendar: DisplayCalendar) {
        for file in selectedFiles {
            guard let key = calendarKey(for: file) else { continue }
            displayCalendars.set(calendar, rootGUID: key.guid, relativePath: key.path)
        }
        refreshDisplayedRows()
    }

    /// Re-render the visible rows without re-sorting or re-filtering: their date text changed, their
    /// order did not (sorting and the year filter use the stored date).
    func refreshDisplayedRows() {
        objectWillChange.send()
        displayedGeneration += 1
    }

    func calendarKey(for file: ArchiveFile) -> (guid: UUID, path: String)? {
        guard let store = archiveStore(containingPath: file.path), let guid = store.preferenceGUID,
              let root = store.discoveredPathPrefix else { return nil }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        let path = file.path
        guard path.hasPrefix(prefix) else { return nil }
        return (guid, String(path.dropFirst(prefix.count)))
    }

    // MARK: Reading-session resume

    /// Spelled once so the read, the write and the removal cannot drift apart — the three-call-sites,
    /// two-spellings defect `W26.fixturehang` found in `ArchiveLibrary`.
    static let selectionKey = "lastSelectionFileURLs"
    /// The row at the top of the list when it last stopped moving (W40.fix-reader-restore-scroll).
    static let topRowKey = "lastTopRowFileURL"

    /// The row a relaunch is putting back at the top. Kept while the list is still arriving — a smart
    /// folder's text search and a cold scan both change the rows after the first ones show, and the
    /// table keeps its offset, not its row — so each recompute scrolls back to it. Dropped once the user
    /// scrolls or clicks, when the row leaves the list, or when the folder, filter or sort changes.
    /// The folder, filter and sort the place belongs to; a change to any of them is the user's.
    struct ListView: Equatable { var scopeID: UUID?; var filter: LibraryFilter; var sort: [ARSortDescriptor] }
    var currentListView: ListView { ListView(scopeID: scope?.id, filter: filter, sort: sort) }
    /// Scrolling passes many rows a second; the place is written once it stops.

    func restoreSelectionIfNeeded() {
        // On the list, not the library: a restored filter may still be hiding every row (a "needs
        // attention" filter before format statuses arrive), and the resume should wait for it.
        guard !didRestoreSelection, !displayed.isEmpty else { return }
        didRestoreSelection = true
        let shown = Set(displayed.map(\.id))
        let saved = Set((defaults.stringArray(forKey: Self.selectionKey) ?? [])
            .compactMap(URL.init(string:)))
        let present = shown.intersection(saved)   // a restored filter may hide some
        if !present.isEmpty { selection = present }
        // Return to the rows that were on screen; failing that, at least show the selection.
        if let top = defaults.string(forKey: Self.topRowKey).flatMap(URL.init(string:)), shown.contains(top) {
            pendingTopRow = top
            pendingTopRowView = currentListView
            lastNotedTopRow = top
            requestScroll(to: top, atTop: true)
        } else if let first = displayed.first(where: { present.contains($0.id) }) {
            requestScroll(to: first.id)
        }
    }

    /// Keep the relaunch's place while rows are still arriving (see `pendingTopRow`).
    func reapplyPendingTopRow() {
        guard let top = pendingTopRow else { return }
        if pendingTopRowView == currentListView, displayed.contains(where: { $0.id == top }) {
            requestScroll(to: top, atTop: true)
        } else {
            pendingTopRow = nil
        }
    }

    /// The table reports its top row after each scroll. Ignored until the relaunch's place is restored,
    /// so the first, unscrolled draw cannot overwrite the place it is about to return to.
    func noteTopVisibleRow(_ id: ArchiveFile.ID) {
        guard didRestoreSelection, pendingTopRow == nil, id != lastNotedTopRow else { return }
        lastNotedTopRow = id
        topRowWrite?.cancel()
        let write = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.defaults.set(id.absoluteString, forKey: Self.topRowKey) }
        }
        topRowWrite = write
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: write)
    }

    /// The user scrolled or clicked in the list: their place wins over the one being restored.
    func userMovedInList() { pendingTopRow = nil }
    /// A run of arrow keys writes the selection once, when it stops (W40.fix-reader-selection-at-size).
    func schedulePersistSelection() {
        selectionWrite?.cancel()
        let write = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.selectionWrite = nil; self?.persistSelection() }
        }
        selectionWrite = write
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: write)
    }
    /// Writes a selection still waiting for its pause: at quit, and for tests.
    func flushSelectionWrite() {
        guard let write = selectionWrite else { return }
        write.cancel(); selectionWrite = nil
        persistSelection()
    }
    func persistSelection() { ReaderStages.measure("model.persistSelection") {
        // Cap persistence so a huge multi-select (e.g. Select All over 150k) never serializes a giant
        // array on the main actor or bloats the defaults plist; such selections aren't worth restoring.
        let paths = selection.map(\.absoluteString)
        if paths.count <= 500 {
            defaults.set(paths, forKey: Self.selectionKey)
        } else {
            defaults.removeObject(forKey: Self.selectionKey)
        }
    } }

    // MARK: Derived


    func presentationInput(_ files: [ArchiveFile]) -> LibraryPresentation.Input {
        LibraryPresentation.Input(files: files, excludedPrefixes: excludedAbsolutePrefixes(),
            matches: rowPredicate(scope: scope, filter: filter, ftsPaths: ftsPaths),
            sort: sort, marks: sortMarks(), rank: ftsRank ?? baseRank)
    }

    func recompute() {
        viewRevision &+= 1
        builtFilterAndSort = (filter, sort)
        let input = presentationInput(presentationLibrary.files)
        present(ReaderStages.measure("presentation.build") { input.build() }, marks: input.marks,
                filesRevision: presentationLibrary.filesRevision)
    }

    /// The filter and sort the last recompute was asked for.

    /// The window's filter or sort changed. Most changes made in the model recompute already, so the view's
    /// change handler ran a second whole-list build on the main thread; and leaving a smart folder sorted by
    /// relevance puts the sort back, which undid the background build of a deletion
    /// (W40.fix-reader-smart-folder-delete). A list already asked for with this filter and sort is not built again.
    func filterOrSortChanged() {
        if let built = builtFilterAndSort, built.filter == filter, built.sort == sort { return }
        recompute()
    }

    /// `recompute`, with the list built off the main actor at corpus size, where the whole-library pass held the
    /// main thread 1.2 s in Debug (W40.fix-reader-smart-folder-delete). The list shows the old rows until it is
    /// presented. Any recompute meanwhile supersedes it; so does a library change, whose own rebuild presents,
    /// since no row patch applies to a list that is not presented yet.
    /// Choosing a folder, a smart folder or All Files, and a chip's ✕, build this way too
    /// (W40.fix-reader-scope-exit-main).
    func recomputeInBackground() {
        guard presentationLibrary.files.count >= 1_000 else { recompute(); return }
        viewRevision &+= 1
        builtFilterAndSort = (filter, sort)
        let view = viewRevision, filesRevision = presentationLibrary.filesRevision
        let input = presentationInput(presentationLibrary.files)
        presentedFilesRevision = nil
        listBuildPending = true
        listBuild = Task { [weak self] in
            let (result, rowIndex) = await Task.detached(priority: .userInitiated) {
                let result = ReaderStages.measure("presentation.build (background)") { input.build() }
                let rowIndex = ReaderStages.measure("presentation.rowIndex (background)") {
                    ArchiveFile.rowIndex(result.displayed.map(\.id))
                }
                return (result, rowIndex)
            }.value
            guard let self, self.viewRevision == view, self.presentationLibrary.filesRevision == filesRevision else { return }
            self.present(result, marks: input.marks, filesRevision: filesRevision, rowIndex: rowIndex)
        }
    }

    /// The background build in flight, if any; `listBuildPending` until a list is presented.

    /// Returns once the list asked for is presented: a background build's, or a rebuild that superseded it.
    /// For tests that read `displayed` straight after a scope change.
    func listPresented(timeout: TimeInterval = 30) async {
        await listBuild?.value
        let deadline = Date().addingTimeInterval(timeout)
        while listBuildPending, Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// The `presentationLibrary.filesRevision` that `displayed` was built from, so a row patch knows whether its change
    /// set starts where the list stands (W40.fix-reader-change-incremental).

    func present(_ result: LibraryPresentation, marks: SortMarks, filesRevision: UInt64,
                         rowIndex: [ArchiveFile.ID: Int]? = nil) {
        presentedFilesRevision = filesRevision
        listBuildPending = false
        if result.ambiguousCount != ambiguousDateCount { ambiguousDateCount = result.ambiguousCount }
        let causes = result.displayed.isEmpty ? emptyCauses(in: result.universe) : []
        if causes != emptyListCauses { emptyListCauses = causes }
        lastSortMarks = marks
        displayed = result.displayed
        displayedGeneration += 1
        lastRebuildGeneration = displayedGeneration
        displayedOrderGeneration += 1
        prebuiltRowIndex = rowIndex.map { ($0, displayedOrderGeneration) }
        _tagCloudCache = nil
        duplicatedNames = result.duplicatedNames
        let selectedBefore = selection
        ReaderStages.measure("model.pruneSelection") { pruneSelectionToDisplayed() }
        // The first list after a Back that is built off main prunes the selection of the place left, which is not
        // the user's change: the restore survives it. Only that one: a later prune is a filter's, and a row it
        // removed must not come back selected when the filter clears (W40.fix-reader-scope-exit-main).
        if visitAwaitsList {
            visitAwaitsList = false
            if pendingVisitSelection?.applied == selectedBefore { pendingVisitSelection?.applied = selection }
        }
        refreshSelectionCache()
        checkSelectionEnds()
        persistViewState()
        reapplyPendingTopRow()
        reapplyVisitSelection()
    }

    /// Whether a row is listed. The base scope (smart folder) is the visible universe; the user filter layers on
    /// top, the OCR search and the needs-attention status (both from the content index) beside it.
    func rowPredicate(scope: SavedSearch?, filter: LibraryFilter,
                              ftsPaths: Set<UTF8Key>?) -> @Sendable (ArchiveFile) -> Bool {
        let rules = scope == nil ? nil : scopeRules
        let context = rules.map { ruleContext(for: $0) }
        let statuses = formatStatuses
        // Not applied until the catalog for this root has been built (a facet restored at launch would hide
        // every row until then).
        let containers = filter.activeContainerFacets.isEmpty || (!hasAdditionalArchives && containerCatalog.rootPath != containerTree?.path)
            ? nil : presentationContainerRows
        return { file in
            if let rules, let context, !rules.matches(file, context) { return false }
            guard filter.matches(file) else { return false }
            if let ftsPaths, !ftsPaths.contains(UTF8Key(file.path)) { return false }
            if filter.needsAttentionOnly, statuses[UTF8Key(file.path)]?.needsAttention != true { return false }
            if let containers, !filter.matchesContainer(containers[UTF8Key(file.path)]) { return false }
            return true
        }
    }

    /// What `search`'s rules need from outside the file: the scope's text hits, and the needs-attention and
    /// flagged sets, built only when a rule asks for them.
    func ruleContext(for search: AdvancedSearch) -> RuleContext {
        var context = RuleContext(textHits: baseTextHits, catalogueHits: baseCatalogueHits)
        if search.uses(.needsAttention) {
            context.needsAttention = Set(formatStatuses.lazy.filter { $0.value.needsAttention }.map(\.key))
        }
        if search.uses(.flagged) { context.flagged = flags.flagged }
        // Only the catalog built for this root: an older one's rows would match the wrong files.
        if search.uses(.container), (hasAdditionalArchives || containerCatalog.rootPath == containerTree?.path) {
            context.containers = presentationContainerRows
        }
        return context
    }

}
