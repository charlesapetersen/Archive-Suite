import Foundation
import Combine
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationModel {
    // MARK: Deep-link reveal (archivereader://reveal)

    /// Reveal and select a file identified by a deep link. Exits any active scope/filter so the
    /// target is visible, then selects and scrolls to it. If the library is still gathering, the
    /// reveal is deferred until the target appears (or settled-absence gives up).
    /// Returns the displayed reason when the archive itself cannot be matched.
    @discardableResult
    func revealAndSelect(rootGUID: UUID, relativePath: String, page: Int?, jpegRelativePath: String? = nil) -> String? {
        let opened = workspaceRoots.filter { $0.store.root != nil }
        guard !opened.isEmpty else {
            statusMessage = "No archive folder is open. Choose one in the File menu."
            return statusMessage
        }
        let matches = opened.filter { item in
            item.store.root.map { RootMarkerState.reading($0).durableMarker?.guid == rootGUID } == true
        }
        guard matches.count == 1, let rootPath = matches[0].store.discoveredPathPrefix else {
            if matches.count > 1 {
                statusMessage = "More than one open folder has this archive’s identity. Close one copy to follow the link."
            } else if opened.count == 1, let store = opened.first?.store, store.rootMarker == nil {
                statusMessage = store.markerState.degradation?.message ?? "This archive folder has no identity to match the link against."
            } else {
                statusMessage = "This link points at a different archive. Open its folder in the File menu."
            }
            return statusMessage
        }
        // Built from the spelling the LIBRARY holds, because that is what `applyPendingRevealIfPossible`
        // matches `$0.path` against. Composed from the root URL, this reported "Document not found
        // in the current archive" for a file visible on screen under any root whose spelling differs
        // from its resolved one. (`W26.symroot-fu1`.)
        // Joined as STRINGS, not through `URL(fileURLWithPath:)`: that initialiser normalises composed
        // Unicode, so on a volume storing a decomposed name it would produce a spelling the walk never
        // emitted and the match below would miss — trading this item's bug for `W26.idx`'s. The same
        // joiner `ExcludedFoldersStore` uses.
        let targetPath = (rootPath.hasSuffix("/") ? rootPath : rootPath + "/") + relativePath
        pendingRevealRootGUID = rootGUID
        pendingReveal = targetPath
        pendingRevealPage = page
        pendingRevealJPEGRelativePath = jpegRelativePath
        pendingRevealSettledMisses = 0
        // Exit any narrowing so the target is visible.
        let leaving = visit
        if scope != nil { exitScope() }
        clearUserFilters(recompute: false)
        recordMove(leaving: leaving)
        recompute()
        applyPendingRevealIfPossible()
        return nil
    }

    /// Try to select the pending reveal target. Called after recompute and after each
    /// `libraryDidChange` emission. Gives up after 3 settled (non-gathering) misses.
    func applyPendingRevealIfPossible() {
        guard let targetPath = pendingReveal else { return }
        let owner = archiveStore(containingPath: targetPath)
        if let guid = pendingRevealRootGUID,
           owner?.root.map({ RootMarkerState.reading($0).durableMarker?.guid }) != guid {
            pendingReveal = nil
            pendingRevealPage = nil
            pendingRevealJPEGRelativePath = nil
            return
        }
        // Check if the target is in the current library files.
        if let file = presentationLibrary.files(atPaths: [targetPath]).first,
           liveDocumentIsGranted(file.url),
           !excludedAbsolutePrefixes().contains(where: { LibraryIndexPath(targetPath).isContained(in: LibraryIndexPath($0)) }) {
            selection = [file.id]
            requestScroll(to: file.id)
            statusMessage = ""
            // W23.m4 defect 3: a link that cited a PAGE has to land ON that page. Selecting the row and
            // dropping `pendingRevealPage` — which is all this did — silently discarded the page half of
            // every `reader-page` citation Notes writes (the reveal contract in
            // `execution-plans/archive-notes/00-overview.md` §8.3 requires it be passed on). Ask the
            // window to open the viewer there; a link with no page keeps the plain select-and-scroll.
            if let page = pendingRevealPage {
                requestOpenViewer(DocumentSelection(filePaths: [file.path], initialPage: page,
                                                     jpegRelativePath: pendingRevealJPEGRelativePath,
                                                     pinsJPEGPartner: true))
            }
            pendingReveal = nil
            pendingRevealPage = nil
            pendingRevealJPEGRelativePath = nil
            pendingRevealSettledMisses = 0
            return
        }
        // Only an authoritative settled pass may count an absence. A revalidating pass is unfinished,
        // and a degraded pass may have omitted the target merely because it could not reach it — counting
        // either one as a miss would turn "I could not look" back into "the document is not here" after
        // three retries, the same category error W26 removes from discovery.
        guard let archive = archiveStore(containingPath: targetPath),
              workspaceRoots.first(where: { $0.store === archive })?.library.phase.isSettled == true else { return }
        // Settled but target not found — increment the confirmation counter.
        pendingRevealSettledMisses += 1
        if hasAdditionalArchives || pendingRevealSettledMisses >= 3 {
            statusMessage = "Document not found in the current archive."
            pendingReveal = nil
            pendingRevealPage = nil
            pendingRevealJPEGRelativePath = nil
            pendingRevealSettledMisses = 0
        }
    }

    /// A catalog was published with values signed `signature`. When they changed, the smart folders with a
    /// container rule are recounted, and the list rebuilt when the scope tests a container (W47.ct-reader-facet-rules).
    /// Returns whether the scope's rules test one, so the caller can fold the list rebuild into its own.
    func containerValuesChanged(signature: Int) -> Bool {
        guard signature != containerValuesSig else { return false }
        containerValuesSig = signature
        if savedSearches.searches.contains(where: { $0.search.uses(.container) }) { refreshSmartFolderCounts() }
        return scopeRules?.uses(.container) == true
    }

    /// True while `smartFolderCounts` counts the library at `smartFolderCountsRevision`: the last refresh
    /// finished with every search counted at that one revision, and each row change since moved the counts.

    /// Count each saved rule tree over the whole library, independently of the open scope and user filters.
    /// Text rules use the same index answers as the Advanced Search form. Keep the previous counts until
    /// refreshed answers arrive; a changed library, rule, flag, exclusion or index pass supersedes the task.
    func refreshSmartFolderCounts() {
        smartFolderCountGeneration += 1
        smartFolderCountsLive = false
        let generation = smartFolderCountGeneration
        let searches = savedSearches.searches
        smartFolderCounts = smartFolderCounts.filter { id, _ in searches.contains { $0.id == id } }
        Task { [weak self] in
            guard let self, generation == self.smartFolderCountGeneration else { return }
            var counts: [UUID: Int] = [:]
            var bases: [UUID: CountBasis] = [:]
            for search in searches {
                let (basis, count) = await self.countWithBasis(search.search)
                guard generation == self.smartFolderCountGeneration else { return }
                counts[search.id] = count
                bases[search.id] = basis
            }
            guard generation == self.smartFolderCountGeneration else { return }
            self.smartFolderCounts = counts
            self.smartFolderBasis = bases
            // Searches counted at different revisions (a change landed between them) are not one state to
            // move from; the change's own pass, already queued, recounts.
            let revisions = Set(bases.values.map(\.filesRevision))
            self.smartFolderCountsRevision = revisions.first ?? self.presentationLibrary.filesRevision
            self.smartFolderCountsLive = revisions.count <= 1
        }
    }

    /// The saved searches changed. A deletion, a rename or a reorder leaves every remaining folder's rules as they
    /// were counted, so their counts stand and only the deleted ones' are dropped; anything else is recounted.
    /// Deleting one used to recount every other folder over the whole library (W40.fix-reader-smart-folder-delete).
    func smartFoldersChanged() {
        let searches = savedSearches.searches
        guard smartFolderCountsLive,
              searches.allSatisfy({ smartFolderBasis[$0.id]?.search == $0.search && smartFolderCounts[$0.id] != nil })
        else { refreshSmartFolderCounts(); return }
        let ids = Set(searches.map(\.id))
        if smartFolderBasis.count != ids.count { smartFolderBasis = smartFolderBasis.filter { ids.contains($0.key) } }
        if smartFolderCounts.count != ids.count { smartFolderCounts = smartFolderCounts.filter { ids.contains($0.key) } }
    }

    /// Move each smart folder's count by the changed rows' difference, the rows before against the rows after.
    /// A count that is not live (a refresh running, the saved searches changed since) is refreshed instead,
    /// off the main actor.
    func applyCountChanges(_ change: LibraryChangeSet) {
        let searches = savedSearches.searches
        guard smartFolderCountsLive, searches.count == smartFolderBasis.count,
              searches.allSatisfy({ smartFolderBasis[$0.id]?.search == $0.search && smartFolderCounts[$0.id] != nil })
        else { refreshSmartFolderCounts(); return }
        if smartFolderCountsRevision == change.toRevision { return }   // counted after the change already
        guard smartFolderCountsRevision == change.fromRevision, let rows = change.rows?.values
        else { refreshSmartFolderCounts(); return }
        smartFolderCountsRevision = change.toRevision
        let excluded = excludedAbsolutePrefixes()
        var counts = smartFolderCounts
        ReaderStages.measure("model.countChanges") {
            for search in searches {
                guard let basis = smartFolderBasis[search.id], var count = counts[search.id] else { continue }
                for row in rows {
                    if let old = row.old, basis.counts(old, excluded: excluded) { count -= 1 }
                    if let new = row.new, basis.counts(new, excluded: excluded) { count += 1 }
                }
                counts[search.id] = count
            }
        }
        if counts != smartFolderCounts { smartFolderCounts = counts }
    }

    /// Build the sidebar folder tree from the discovered file paths under the archive root — no extra
    /// disk scan (stays within the tagged universe). Each node's `fileCount` is its recursive total.
    func buildFolderTree() -> FolderNode? {
        guard let path = rootStore.discoveredPathPrefix, !library.files.isEmpty else { return nil }
        return buildFolderTree(rootPath: path, files: library.files, exclusions: excludedFolders)
    }

    func rebuildFolderTrees() {
        if !hasAdditionalArchives {
            folderTree = buildFolderTree()
            if !archiveFolderTrees.isEmpty { archiveFolderTrees = [] }
            return
        }
        archiveFolderTrees = workspaceRoots.compactMap { item in
            guard let url = item.store.root, let path = item.store.discoveredPathPrefix else { return nil }
            let tree = buildFolderTree(rootPath: path, files: item.library.files, exclusions: item.exclusions)
            return FolderNode(path: path, name: archiveLabel(for: url), fileCount: tree.fileCount, children: tree.children)
        }
    }

    private func buildFolderTree(rootPath: String, files: [ArchiveFile], exclusions: ExcludedFoldersStore) -> FolderNode {
        let root = rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        final class Mut { var count = 0; var children: [String: Mut] = [:] }
        let top = Mut()
        let hasExclusions = !exclusions.excludedRelativePaths.isEmpty
        for f in files {
            let path = f.path
            if hasExclusions, exclusions.isExcludedAbsolute(path, rootPath: rootPath) { continue }
            top.count += 1                                  // recursive total at the root
            guard path.hasPrefix(root + "/") else { continue }
            var comps = String(path.dropFirst(root.count + 1)).split(separator: "/").map(String.init)
            guard comps.count >= 1 else { continue }
            comps.removeLast()                              // drop the file name → directory components
            var cur = top
            for c in comps {
                let child = cur.children[c] ?? { let m = Mut(); cur.children[c] = m; return m }()
                child.count += 1
                cur = child
            }
        }
        func convert(_ m: Mut, path: String, name: String) -> FolderNode {
            let kids = m.children
                .map { convert($0.value, path: path + "/" + $0.key, name: $0.key) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return FolderNode(path: path, name: name, fileCount: m.count, children: kids)
        }
        return convert(top, path: root, name: URL(fileURLWithPath: root).lastPathComponent)
    }

    // MARK: Root selection


    func chooseRoot(adding: Bool = false) {
        guard adding ? !choosingRoot : canChangePrimaryArchive else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = adding ? "Add Archive Folder" : "Choose Archive Folder"
        panel.message = "Choose the folder where your archive PDFs are saved."
            + " If your archive has separate PDF and JPEG folders, choose the folder that contains both."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        choosingRoot = true
        Task {
            defer { choosingRoot = false }
            guard await CloudDriveWarning.confirmUse(of: [url]), !primaryArchiveIsBusy else { return }
            if adding { addArchive(url) } else { adoptChosenRoot(url) }
        }
    }

    @discardableResult
    func adoptChosenRoot(_ url: URL) -> RootFolderStore.RootPickRefusal? {
        // A refused pick used to be an `NSLog` and nothing else — no root, no scan, and a window
        // that looked exactly as it had before the panel opened. Say why, and leave the previous
        // root's view state alone rather than tearing it down for a root we did not get.
        // (`W26.symroot-fu1`.)
        let outgoing = rootStore.root
        let previousPrefix = rootStore.discoveredPathPrefix
        if let refusal = rootStore.setRoot(url, allows: { allowsArchive($0, except: rootStore) }) {
            statusMessage = refusal.message
            announce(statusMessage)
            return refusal
        }
        resetForAdoptedRoot(leaving: outgoing)
        closeViewersForDepartedGrant(previousPrefix)
        return nil
    }

    /// File ▸ Open Recent (W49.reader-ux-gaps-small): reopen a folder opened before, through its bookmark. A folder
    /// that no longer opens says why and leaves the current one showing, as a refused pick does.
    func openRecentRoot(_ entry: RecentArchiveFolder) {
        guard canChangePrimaryArchive else { return }
        choosingRoot = true
        Task {
            defer { choosingRoot = false }
            // The folder may have moved into a cloud drive since it was chosen, so it is checked again as a pick is.
            var stale = false
            if let url = try? URL(resolvingBookmarkData: entry.bookmark, options: .withSecurityScope, relativeTo: nil,
                                  bookmarkDataIsStale: &stale) {
                let accessing = url.startAccessingSecurityScopedResource()
                let confirmed = await CloudDriveWarning.confirmUse(of: [url])
                if accessing { url.stopAccessingSecurityScopedResource() }
                guard confirmed else { return }
            }
            guard !primaryArchiveIsBusy else { return }
            let outgoing = rootStore.root
            let previousPrefix = rootStore.discoveredPathPrefix
            if let refusal = rootStore.setRoot(bookmark: entry.bookmark, name: entry.name,
                                                allows: { self.allowsArchive($0, except: self.rootStore) }) {
                statusMessage = refusal.message
                announce(statusMessage)
                return
            }
            resetForAdoptedRoot(leaving: outgoing)
            closeViewersForDepartedGrant(previousPrefix)
        }
    }

    /// File ▸ Open Recent's list after a switch: the folder opened first, then the one left (never a UI-test fixture).
    func recordRecentRoots(adopted: URL, leaving outgoing: URL?) {
        if let outgoing, outgoing != adopted, defaults.string(forKey: "ARUITestRootPath") == nil {
            RecentArchiveFolders.note(outgoing, in: defaults)
        }
        RecentArchiveFolders.note(adopted, in: defaults)
    }

    /// The new root's view state and scan, once `rootStore` has adopted it. Open Recent gets the folder left as well
    /// as the one opened, so the folder reopened at launch, which no pick recorded, is there to go back to.
    func resetForAdoptedRoot(leaving outgoing: URL?) {
        // Scan the root we ADOPTED, which is not necessarily the URL that was picked: a symlinked
        // pick is adopted as its target, because a security-scoped bookmark cannot open a link.
        guard let adopted = rootStore.root else { return }
        recordRecentRoots(adopted: adopted, leaving: outgoing)
        batchRetry = nil
        // A scope from the old root can't apply to a new one, nor can its folders' Back and Forward.
        exitScope()
        filterTextEdit = nil
        nameFilterHasDraft = false
        placeHistory.clear()
        pendingVisitSelection = nil
        indexer.resetPruneState()   // old root's pending-prune set is invalid for the new root
        filter.pathPrefix = nil
        filter.containerFacets = nil   // another root's boxes and collections
        containerGeneration += 1       // a build for the old root still running is dropped when it lands
        containerCatalog = .empty
        containerSignature = nil
        containerLevelsDraft = nil     // a sheet for the old root must not save into this one
        containerLevelsOpenRequest = nil
        containerLevelsError = nil
        containerEditError = nil       // the old root's refusal
        containerSetAsideOffer = nil   // and its offer
        itemFieldEditError = nil
        filterSearchText = filter.searchText   // sync debounced field
        // R-3: an OCR search active over the OLD corpus leaves ftsPaths holding old-root paths; once
        // the new library loads, recompute would AND the new files against those → empty/wrong
        // results while the search box + FTS indicator stay lit. Clear the full-text search so the
        // new scope starts clean. (ftsPaths is cleared directly since fullTextQuery="" makes a later
        // runFullTextSearch a no-op reset anyway.)
        fullTextQuery = ""
        ftsPaths = nil
        ftsRank = nil
        ftsSnippets = [:]
        if sort.first?.field == .relevance { sort = LibrarySort.default }
        ftsSearchTask?.cancel()
        ftsGeneration += 1   // R-3 race: invalidate any in-flight OLD-root FTS search so its completion
                             // (which passes the `generation == ftsGeneration` guard) can't repopulate
                             // ftsPaths with stale old-root paths after the new library loads.
        // Asked before the scan, so the first rows are read through the answer.
        askItemTypeColoursIfNeeded()
        applyItemTypePreferences()
        startLibrary(adopted)
    }

    /// Re-walk the granted archive folder (File ▸ Rescan Archive Folder, ⌘⌥R).
    ///
    /// External changes normally arrive through `CorpusWatcher`. This read-only command remains the
    /// immediate recovery path when the event channel is unavailable or the operator wants a full proof.
    func rescan() {
        guard !archivePrefixes.isEmpty else {
            statusMessage = "No archive folder is open. Choose one in File ▸ Choose Archive Folder…"
            announce(statusMessage)
            return
        }
        library.rescan()
        additionalRoots.forEach { $0.library.rescan() }
        refreshContainers(force: true)   // the container files are read again, though no path changed
        statusMessage = "Rescanning \(presentationLibrary.scopeDescription)…"
        announce(statusMessage)
    }

    /// Immediately prune content-index rows under any excluded folder prefix.
    /// Called when the exclusion list changes so search results don't lag the display filter.
    func pruneExcludedFromIndex() {
        guard let rootPath = rootStore.discoveredPathPrefix, !excludedFolders.excludedRelativePaths.isEmpty else { return }
        let prefixes = excludedFolders.absolutePrefixes(rootPath: rootPath)
        indexer.pruneExcluded(prefixes: prefixes)
    }

}
