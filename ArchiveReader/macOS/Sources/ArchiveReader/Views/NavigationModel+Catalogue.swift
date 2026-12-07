import ArchiveCore
import Foundation

extension NavigationModel {
    var catalogueReader: CatalogueReader? { library.catalogueReader }
    var catalogueSnapshot: CatalogueReader.Snapshot? { library.catalogueSnapshot }

    func catalogueFacts(for row: ArchiveFile, physicalPageIndex: Int? = nil) -> ItemFacts? {
        guard row.isCatalogue else { return nil }
        if physicalPageIndex == nil, !row.canCreateCompanion { return row.catalogueFacts }
        guard let rootPath = rootStore.discoveredPathPrefix,
              let relative = ReaderCatalogueScan.relativePath(of: row.url, under: rootPath) else { return nil }
        return catalogueSnapshot?.editableFacts(at: relative, physicalPageIndex: physicalPageIndex)
    }

    func resolvedLibraryRoot(_ url: URL, store: RootFolderStore? = nil) -> ResolvedLibraryRoot {
        let store = store ?? rootStore
        return ResolvedLibraryRoot(url: url, markerGUID: store.rootMarker?.guid,
                                   catalogueInstance: catalogueInstance(for: url),
                                   itemTypeColours: ItemTypePreferences.rootColours(for: store.preferenceGUID, defaults) ?? .none)
    }

    func configureContentIndex(for root: URL?) {
        let scope: ReaderRootCacheScope?
        if let root, let marker = rootStore.rootMarker, let rootPath = rootStore.discoveredPathPrefix,
           let identity = ReaderRootIdentity.capture(root) {
            scope = ReaderRootCacheScope(markerGUID: marker.guid, identity: identity, rootPath: rootPath)
        } else {
            scope = nil
        }
        indexer.grantedRootPath = rootStore.discoveredPathPrefix
        indexer.setRootCache(scope)
    }

    func startLibrary(_ url: URL) {
        excludedFoldersForPrimaryRoot()
        configureContentIndex(for: url)
        let resolved = resolvedLibraryRoot(url)
        library.start(scope: resolved.url, markerGUID: resolved.markerGUID,
                      catalogueInstance: resolved.catalogueInstance, itemTypeColours: resolved.itemTypeColours)
        // The tag ledger's Undo and Redo follow the mode at once (W49.reader-catalogue-undo-guard).
        refreshUndoHistory()
    }

    var scopedArchive: (store: RootFolderStore, library: ArchiveLibrary)? {
        if let path = filter.pathPrefix, let store = archiveStore(containingPath: path),
           let entry = additionalRoots.first(where: { $0.store === store }) {
            return (store, entry.library)
        }
        return rootStore.root == nil ? nil : (rootStore, library)
    }

    func setScopedCatalogueMode(_ enabled: Bool) {
        guard let archive = scopedArchive else { return }
        if archive.store === rootStore {
            setCatalogueMode(enabled)
        } else if let entry = additionalRoots.first(where: { $0.store === archive.store }) {
            setCatalogueMode(enabled, for: entry)
        }
    }

    func setCatalogueMode(_ enabled: Bool, for entry: ReaderWorkspaceRoot) {
        guard let root = entry.store.root, saveCatalogueMode(enabled, for: root) else { return }
        startWorkspaceArchive(entry)
        refreshFullTextSearchIfActive()
    }

    func setCatalogueMode(_ enabled: Bool) {
        // A running tag batch keeps writing Finder tags off the main actor; it finishes in the mode it began in.
        guard !refuseWhileTagBatchRuns(), let root = rootStore.root else { return }
#if DEBUG
        if library.isFixtureRoot {
            fixtureCatalogueChoice = enabled
        } else if !saveCatalogueMode(enabled, for: root) {
            return
        }
#else
        guard saveCatalogueMode(enabled, for: root) else { return }
#endif
        startLibrary(root)
        refreshCatalogueEditHistory()
        refreshFullTextSearchIfActive()
    }

    func autoEnterCatalogueMode(for root: URL) -> Bool {
        guard root == rootStore.root, tagBatch == nil, catalogueChoice(for: root) == nil else { return false }
        setCatalogueMode(true)
        return library.usesCatalogue
    }

    func saveCatalogueMode(_ enabled: Bool, for root: URL) -> Bool {
        guard let key = cataloguePreferenceKey(for: root) else { return false }
        if defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) == nil {
            defaults.set(UUID().uuidString, forKey: key)
        }
        defaults.set(enabled, forKey: key + ".enabled")
        return true
    }

    func catalogueChoice(for root: URL) -> Bool? {
#if DEBUG
        if library.isFixtureRoot {
            return fixtureCatalogueChoice ?? defaults.object(forKey: "ARUITestCatalogue").map { _ in
                defaults.bool(forKey: "ARUITestCatalogue")
            }
        }
#endif
        guard let key = cataloguePreferenceKey(for: root),
              defaults.object(forKey: key + ".enabled") != nil else { return nil }
        return defaults.bool(forKey: key + ".enabled")
    }

    private func catalogueInstance(for root: URL) -> UUID? {
        guard catalogueChoice(for: root) == true else { return nil }
#if DEBUG
        if library.isFixtureRoot {
            return UUID(uuidString: "7AF0E743-A085-4200-A2F4-FA7304C54A63")
        }
#endif
        guard let key = cataloguePreferenceKey(for: root) else { return nil }
        return defaults.string(forKey: key).flatMap(UUID.init(uuidString:))
    }

    private func cataloguePreferenceKey(for root: URL) -> String? {
        // Preserve the in-place setting on filesystems without a usable directory birth time.
        guard let identity = ReaderRootIdentity.capture(root) else {
            return ReaderRootIdentity.legacyCatalogueKey(for: root)
        }
        let key = "readerCatalogue.instance.\(identity.key)"
        restoreCataloguePreference(for: identity, key: key)
        return key
    }

    /// Keep the existing instance ID when reopening an adopted root at its previous path.
    private func restoreCataloguePreference(for identity: ReaderRootIdentity, key: String) {
        let prior = identity.previousCatalogueKey
        guard defaults.string(forKey: key) == nil,
              let existing = defaults.string(forKey: prior), UUID(uuidString: existing) != nil else { return }
        defaults.set(existing, forKey: key)
        defaults.set(defaults.bool(forKey: prior + ".enabled"), forKey: key + ".enabled")
    }
}
