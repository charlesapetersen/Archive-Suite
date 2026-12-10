import AppKit
import ArchiveCore
import Combine

extension NavigationModel {
    typealias WorkspaceArchive = (store: RootFolderStore, library: ArchiveLibrary, indexer: ContentIndexer,
                                  exclusions: ExcludedFoldersStore)

    var workspaceRoots: [WorkspaceArchive] {
        [(rootStore, library, indexer, excludedFolders)] + additionalRoots.map {
            ($0.store, $0.library, $0.indexer, $0.exclusions)
        }
    }

    var presentationLibrary: ArchiveLibrary { combinedLibrary ?? library }
    var hasAdditionalArchives: Bool { !additionalRoots.isEmpty }
    var archivePrefixes: [String] { workspaceRoots.compactMap { $0.store.discoveredPathPrefix } }

    func workspacePathPrefix(_ prefix: String?) -> String? {
        if !hasAdditionalArchives { return Self.sanitizedPathPrefix(prefix, against: rootStore.discoveredPathPrefix) }
        return archivePrefixes.lazy.compactMap { Self.sanitizedPathPrefix(prefix, against: $0) }.first
    }

    func archiveStore(containingPath path: String) -> RootFolderStore? {
        workspaceArchive(containingPath: path)?.store
    }

    func workspaceArchive(containingPath path: String) -> WorkspaceArchive? {
        let candidate = LibraryIndexPath(path)
        return workspaceRoots.first { item in
            guard let prefix = item.store.discoveredPathPrefix else { return false }
            let root = LibraryIndexPath(prefix)
            return candidate == root || candidate.isContained(in: root)
        }
    }

    func workspaceActionFiles(paths: [String]?) -> [ArchiveFile] {
        paths.map { presentationLibrary.files(atPaths: $0) } ?? selectedFiles
    }

    func allowsArchive(_ url: URL, except store: RootFolderStore) -> Bool {
        guard workspaceRoots.contains(where: { $0.store !== store && $0.store.root != nil }) else { return true }
        guard let resolved = CorpusWalker.discoveredPathPrefix(for: url) else { return false }
        let path = LibraryIndexPath(resolved)
        return workspaceRoots.allSatisfy { item in
            guard item.store !== store, let prefix = item.store.discoveredPathPrefix else { return true }
            let existing = LibraryIndexPath(prefix)
            return path != existing && !path.isContained(in: existing) && !existing.isContained(in: path)
        }
    }

    func restoreAdditionalArchives() {
#if DEBUG
        if isUITestMode { return }
#endif
        let records = defaults.dictionary(forKey: Self.workspaceKey) as? [String: String] ?? [:]
        for (key, name) in records.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
            guard let id = UUID(uuidString: key) else { continue }
            let entry = ReaderWorkspaceRoot(id: id, defaults: defaults, cacheDirectory: workspaceCacheDirectory)
            if let prefix = entry.store.discoveredPathPrefix, let primary = rootStore.discoveredPathPrefix,
               LibraryIndexPath(prefix) == LibraryIndexPath(primary) {
                // A quit between promoting the bookmark and updating the list can leave both slots.
                entry.store.clear()
                continue
            }
            if let url = entry.store.root, !allowsArchive(url, except: entry.store) { entry.store.disconnect() }
            entry.savedName = name
            additionalRoots.append(entry)
            observeArchive(entry)
        }
        if additionalRoots.count != records.count { persistAdditionalArchives() }
        refreshWorkspace()
    }

    func addArchive(_ url: URL) {
        guard rootStore.root != nil || !additionalRoots.isEmpty else { adoptChosenRoot(url); return }
        let entry = ReaderWorkspaceRoot(id: UUID(), defaults: defaults, cacheDirectory: workspaceCacheDirectory)
        if let refusal = entry.store.setRoot(url, allows: { allowsArchive($0, except: entry.store) }) {
            statusMessage = refusal.message
            announce(statusMessage)
            return
        }
        guard let granted = entry.store.root else { return }
        entry.savedName = granted.lastPathComponent
        additionalRoots.append(entry)
        persistAdditionalArchives()
#if DEBUG
        if !isUITestMode { RecentArchiveFolders.note(granted, in: defaults) }
#else
        RecentArchiveFolders.note(granted, in: defaults)
#endif
        observeArchive(entry)
        workspaceContainerRowsChanged()
        refreshWorkspace()
        rebuildFolderTrees()
    }

    func removeArchive(_ entry: ReaderWorkspaceRoot) {
        guard additionalRoots.contains(where: { $0 === entry }) else { return }
        let prefix = entry.store.discoveredPathPrefix
        additionalRoots.removeAll { $0 === entry }
        persistAdditionalArchives()
        entry.store.clear()
        entry.stop()
        workspaceGrantRemoved(prefix)
    }

    func removePrimaryArchive() {
        guard canChangePrimaryArchive else { return }
        let prefix = rootStore.discoveredPathPrefix
        let next = additionalRoots.first { $0.store.root != nil && $0.store.bookmark != nil }
        if let next, let data = next.store.bookmark {
            if let refusal = rootStore.setRoot(bookmark: data, name: next.savedName, ensureIdentity: false,
                                                allows: { self.allowsArchive($0, except: next.store) }) {
                statusMessage = refusal.message
                announce(statusMessage)
                return
            }
            additionalRoots.removeAll { $0 === next }
            persistAdditionalArchives()
            next.store.clear()
            next.stop()
            batchRetry = nil
            containerHistory = []
            containerGeneration &+= 1
            containerCatalog = .empty
            containerSignature = nil
            containerLevelsDraft = nil
            containerSetAsideOffer = nil
            if let url = rootStore.root { startLibrary(url) }
        } else {
            rootStore.clear()
            library.start(scope: nil)
            indexer.startIndexing([])
            refreshContainers()
        }
        workspaceGrantRemoved(prefix)
    }

    var primaryArchiveIsBusy: Bool {
        tagBatch != nil || catalogueEditSaving || containerEditSaving || containerLevelsSaving
            || showingSegmentExport || segmentExportPreparation != nil
    }

    var canChangePrimaryArchive: Bool { !choosingRoot && !primaryArchiveIsBusy }

    func liveDocumentIsGranted(_ url: URL) -> Bool {
        let path = LibraryIndexPath(url).value
        // Resume can pass an aliased spelling (/var/...); the resolved location still has to be
        // under that same live grant. A symlink in one open archive cannot borrow another grant.
        guard let actual = CorpusWalker.discoveredPathPrefix(for: url) else { return false }
        if let owner = archiveStore(containingPath: path), let prefix = owner.discoveredPathPrefix {
            return ReaderArchiveLayout.isContained(path: actual, underRootPath: prefix)
        }
        return workspaceRoots.contains { item in
            guard let root = item.store.root, let prefix = item.store.discoveredPathPrefix else { return false }
            return ReaderArchiveLayout.isContained(path: path, underRootPath: root.path)
                && ReaderArchiveLayout.isContained(path: actual, underRootPath: prefix)
        }
    }

    func closeViewersForDepartedGrant(_ prefix: String?) {
        if let prefix, !archivePrefixes.contains(prefix) {
            documentWindows?.closeDocuments(in: prefix)
            if showingPreview, previewSelectionPathsOverlap(prefix) { showingPreview = false }
            if openViewerSelection?.filePaths.contains(where: {
                ReaderArchiveLayout.isContained(path: $0, underRootPath: prefix)
            }) == true { openViewerSelection = nil }
        }
    }

    private func previewSelectionPathsOverlap(_ prefix: String) -> Bool {
        selection.contains { LibraryIndexPath($0).isContained(in: LibraryIndexPath(prefix)) }
    }

    private func workspaceGrantRemoved(_ prefix: String?) {
        closeViewersForDepartedGrant(prefix)
        workspaceContainerRowsChanged()
        if let path = filter.pathPrefix, !archivePrefixes.contains(where: { Self.sanitizedPathPrefix(path, against: $0) != nil }) {
            setFolderScope(nil)
        }
        if let prefix, let target = pendingReveal, LibraryIndexPath(target).isContained(in: LibraryIndexPath(prefix)) {
            pendingReveal = nil
            pendingRevealPage = nil
            pendingRevealJPEGRelativePath = nil
        }
        refreshWorkspace()
        rebuildFolderTrees()
        if let scope { setScope(scope, saved: scopeIsSaved, announce: false); recompute() }
        refreshFullTextSearchIfActive()
    }

    private func persistAdditionalArchives() {
#if DEBUG
        if isUITestMode { return }
#endif
        defaults.set(Dictionary(uniqueKeysWithValues: additionalRoots.map { ($0.id.uuidString, $0.savedName) }),
                     forKey: Self.workspaceKey)
    }

    private func observeArchive(_ entry: ReaderWorkspaceRoot) {
        entry.exclusions.useRoot(entry.store.exclusionIdentity, canUseLegacyKey: false)
        entry.library.setRootResolver { [weak self, weak entry] in
            guard let self, let entry else { return nil }
            let oldPrefix = entry.store.discoveredPathPrefix
            let url = entry.store.reResolveSavedRoot { self.allowsArchive($0, except: entry.store) }
            self.closeViewersForDepartedGrant(oldPrefix)
            entry.exclusions.useRoot(entry.store.exclusionIdentity, canUseLegacyKey: false)
            entry.configureContentCache()
            return url.map { self.resolvedLibraryRoot($0, store: entry.store) }
        }
        entry.library.onCatalogueOnlyRoot = { [weak self, weak entry] url in
            guard let self, let entry, self.catalogueChoice(for: url) == nil,
                  self.saveCatalogueMode(true, for: url) else { return false }
            self.startWorkspaceArchive(entry)
            return entry.library.usesCatalogue
        }
        entry.library.$filesRevision.combineLatest(entry.library.$phase)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak entry] _, _ in
                guard let self, let entry else { return }
                let changed = entry.observedRevision != entry.library.filesRevision
                let phaseChanged = entry.observedPhase != entry.library.phase
                guard changed || phaseChanged else { return }
                entry.observedRevision = entry.library.filesRevision
                entry.observedPhase = entry.library.phase
                if changed || entry.library.phase.isSettled { self.indexWorkspaceArchive(entry) }
                if changed { self.refreshWorkspaceContainers(entry) }
                self.refreshWorkspace(rowsChanged: changed)
            }.store(in: &entry.subscriptions)
        entry.library.$containersRevision.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self, weak entry] _ in
                if let self, let entry { self.refreshWorkspaceContainers(entry) }
            }.store(in: &entry.subscriptions)
        entry.library.$userItemFieldsRevision.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self, weak entry] _ in
                if let self, let entry { self.syncWorkspaceItemFields(entry) }
            }.store(in: &entry.subscriptions)
        entry.library.$jpegPartnerIndex.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.publishLinkTarget() }.store(in: &entry.subscriptions)
        entry.indexer.$progress.combineLatest(entry.indexer.$failure).receive(on: DispatchQueue.main)
            .sink { [weak self] progress, _ in
                self?.refreshWorkspaceIndexStatus()
                if progress == nil {
                    self?.refreshFormatStatuses()
                    self?.refreshFullTextSearchIfActive()
                    self?.refreshSmartFolderCounts()
                }
            }.store(in: &entry.subscriptions)
        entry.exclusions.$excludedRelativePaths.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self, weak entry] _ in
                guard let self, let entry, let prefix = entry.store.discoveredPathPrefix else { return }
                entry.indexer.pruneExcluded(prefixes: entry.exclusions.absolutePrefixes(rootPath: prefix))
                self.indexWorkspaceArchive(entry)
                self.rebuildFolderTrees()
                self.refreshSmartFolderCounts()
                self.recompute()
            }.store(in: &entry.subscriptions)
        startWorkspaceArchive(entry)
    }

    func startWorkspaceArchive(_ entry: ReaderWorkspaceRoot) {
        guard let url = entry.store.root else { return }
        entry.exclusions.useRoot(entry.store.exclusionIdentity, canUseLegacyKey: false)
        entry.configureContentCache()
        let root = resolvedLibraryRoot(url, store: entry.store)
        entry.library.start(scope: root.url, markerGUID: root.markerGUID,
                            catalogueInstance: root.catalogueInstance, itemTypeColours: root.itemTypeColours)
    }

    /// `syncItemFieldsToIndex` for a workspace archive: one correction sync at a time, the next queued. Two
    /// overlapping syncs let the earlier one store what it read after the later one stored a newer
    /// correction, so the column and search kept the older value (S-236).
    func syncWorkspaceItemFields(_ entry: ReaderWorkspaceRoot) {
        guard !entry.itemFieldSyncRunning else { entry.itemFieldSyncQueued = true; return }
        entry.itemFieldSyncRunning = true
        let rows = indexableWorkspaceRows(entry)
        Task { [weak self] in
            let changed = await entry.indexer.syncUserFields(rows)
            entry.itemFieldSyncRunning = false
            guard let self else { return }
            if changed {
                self.refreshFullTextSearchIfActive()
                self.refreshFormatStatuses()
            }
            if entry.itemFieldSyncQueued {
                entry.itemFieldSyncQueued = false
                if self.additionalRoots.contains(where: { $0 === entry }) { self.syncWorkspaceItemFields(entry) }
            }
        }
    }

    private func indexableWorkspaceRows(_ entry: ReaderWorkspaceRoot) -> [ArchiveFile] {
        guard let prefix = entry.store.discoveredPathPrefix else { return [] }
        let files = entry.library.files
        guard !entry.exclusions.excludedRelativePaths.isEmpty else { return files }
        return files.filter { !entry.exclusions.isExcludedAbsolute($0.path, rootPath: prefix) }
    }

    private func indexWorkspaceArchive(_ entry: ReaderWorkspaceRoot) {
        let rows = indexableWorkspaceRows(entry)
        entry.indexer.startIndexing(rows)
        if entry.library.phase.isSettled, !rows.isEmpty, let prefix = entry.store.discoveredPathPrefix {
            entry.indexer.pruneIfSettled(currentPaths: rows.map(\.path), rootPrefix: prefix)
        }
    }

    func refreshWorkspaceIndexStatus() {
        guard hasAdditionalArchives else {
            indexFailure = indexer.failure
            indexProgress.value = indexer.progress
            isIndexing = indexer.progress != nil
            return
        }
        let active = workspaceRoots.filter { $0.store.root != nil }
        let progress = active.compactMap { $0.indexer.progress }
        indexFailure = active.compactMap { $0.indexer.failure }.first
        indexProgress.value = progress.isEmpty ? nil : (progress.reduce(0) { $0 + $1.done },
                                                        progress.reduce(0) { $0 + $1.total })
        if isIndexing != !progress.isEmpty { isIndexing = !progress.isEmpty }
    }

    func refreshWorkspace(rowsChanged: Bool = true) {
        if !hasAdditionalArchives {
            if combinedLibrary != nil {
                combinedLibrary = nil
                presentedFilesRevision = nil
                rebuildFolderTrees()
                libraryDidChange()
            }
        } else {
            let combined = combinedLibrary ?? ArchiveLibrary(libraryIndexURL: nil, catalogueCacheDirectory: nil,
                                                              defaults: defaults)
            combinedLibrary = combined
            let active = workspaceRoots.filter { $0.store.root != nil }
            combined.scopeDescription = "All Archives"
            let phases = active.map { $0.library.phase }
            let unavailable = additionalRoots.contains { $0.store.root == nil }
                || (rootStore.root == nil && rootStore.hasSavedBookmark)
            if phases.contains(where: \.isScanning) {
                combined.phase = active.allSatisfy { $0.library.files.isEmpty }
                    ? .firstScan(done: 0, seen: 0) : .revalidating(asOf: nil)
            } else if let failed = phases.first(where: { $0.failure != nil }) {
                combined.phase = failed
            } else if unavailable {
                combined.phase = .degraded(.rootUnreadable, asOf: nil)
            } else {
                let settled = phases.compactMap { phase -> (date: Date, scanned: Int)? in
                    if case let .settled(date, scanned) = phase { return (date, scanned) }
                    return nil
                }
                combined.phase = .settled(asOf: settled.map(\.date).min() ?? Date(),
                                          scanned: settled.reduce(0) { $0 + $1.scanned })
            }
            combined.liveUpdateFailure = active.compactMap { $0.library.liveUpdateFailure }.first
            if rowsChanged {
                combined.replaceFiles(active.flatMap { $0.library.files })
                libraryRevision &+= 1
                libraryPreparation?.cancel()
                presentedFilesRevision = nil
                libraryDidChange()
            } else {
                applyPendingRevealIfPossible()
            }
        }
        objectWillChange.send()
        refreshWorkspaceIndexStatus()
        publishLinkTarget()
    }

    func refreshWorkspaceContainers(_ entry: ReaderWorkspaceRoot) {
        entry.containerBuild?.cancel()
        guard let url = entry.store.root, let prefix = entry.store.discoveredPathPrefix else {
            entry.containerCatalog = .empty
            return
        }
        let tree = ReaderArchiveLayout(grantedRoot: url).mainRoot
        let path = tree == url ? prefix : prefix + "/" + ReaderArchiveLayout.mainDirectoryName
        let paths = entry.library.files.map(\.path)
        entry.containerBuild = Task { [weak self, weak entry] in
            let build = Task.detached(priority: .utility) {
                ContainerCatalog.build(treeRoot: tree, rootPath: path, filePaths: paths)
            }
            let catalog = await withTaskCancellationHandler { await build.value } onCancel: { build.cancel() }
            guard !Task.isCancelled, let self, let entry, entry.store.root == url else { return }
            entry.containerCatalog = catalog
            self.workspaceContainerRowsChanged()
        }
    }

    var presentationContainerCatalog: ContainerCatalog {
        hasAdditionalArchives ? combinedContainerCatalog : containerCatalog
    }

    var presentationContainerRows: [UTF8Key: ContainerRow] { presentationContainerCatalog.rows }

    func workspaceContainerRowsChanged() {
        guard hasAdditionalArchives else { combinedContainerCatalog = .empty; return }
        var rows = containerCatalog.rows
        for entry in additionalRoots {
            rows.merge(entry.containerCatalog.rows) { first, _ in first }
        }
        combinedContainerCatalog = .workspace(rows: rows)
        containerCatalogRevision &+= 1
        let activeRules = containerValuesChanged(signature: LibraryChangeSignature.containers(rows))
        if activeRules || !filter.activeContainerFacets.isEmpty || sort.contains(where: { $0.field == .container }) {
            recomputeInBackground()
        }
        objectWillChange.send()
    }

    func workspaceDisambiguator(for file: ArchiveFile) -> String? {
        guard isDuplicatedName(file.name) else { return nil }
        guard hasAdditionalArchives, let store = archiveStore(containingPath: file.path), let url = store.root else {
            return DuplicateNames.disambiguator(for: file.url)
        }
        let label = archiveLabel(for: url)
        let parent = (file.path as NSString).deletingLastPathComponent
        guard let root = store.discoveredPathPrefix,
              case let .inside(relative) = ExcludedFoldersStore.placement(of: parent, rootPath: root) else { return label }
        return label + " / " + relative
    }

    func archiveLabel(for url: URL) -> String {
        let name = url.lastPathComponent
        return workspaceRoots.filter { $0.store.root?.lastPathComponent == name }.count > 1 ? url.path : name
    }
}

extension NavigationModel {
    func copyWorkspaceArchiveLinks(paths: [String]?) {
        let files = workspaceActionFiles(paths: paths)
        guard !files.isEmpty else { return }
        var entries: [ArchiveLinkPayload.Entry] = []
        for file in files {
            guard let archive = archiveStore(containingPath: file.path),
                  let source = workspaceRoots.first(where: { $0.store === archive }),
                  let target = prepareArchiveLinkCopy(for: file.url),
                  let link = ArchiveLinkWriter.durableLink(for: file.url, target: target,
                                                           jpegPartnerIndex: source.library.jpegPartnerIndex)
            else { return }
            entries.append(.init(link: link.url.absoluteString, display: file.url.deletingPathExtension().lastPathComponent,
                                 page: nil))
        }
        archiveCopyGeneration &+= 1
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([ArchiveLinkWriter.pasteboardItem(entries: entries, plainURLs: entries.map(\.link))])
        statusMessage = Self.archiveLinksCopiedMessage(count: entries.count)
    }
}
