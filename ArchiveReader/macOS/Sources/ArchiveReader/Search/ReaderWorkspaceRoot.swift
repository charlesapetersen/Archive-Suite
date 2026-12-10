import ArchiveCore
import Combine
import Foundation

/// An additional grant, its live discovery, and the disposable caches owned by that grant.
@MainActor
final class ReaderWorkspaceRoot {
    let id: UUID
    var savedName = ""
    let store: RootFolderStore
    let library: ArchiveLibrary
    let indexer: ContentIndexer
    let exclusions: ExcludedFoldersStore
    var subscriptions: Set<AnyCancellable> = []
    var observedRevision: UInt64?
    var observedPhase: LibraryPhase?
    var containerCatalog = ContainerCatalog.empty
    var containerBuild: Task<Void, Never>?
    /// `NavigationModel.syncWorkspaceItemFields`: a correction sync is running, and another was asked for.
    var itemFieldSyncRunning = false
    var itemFieldSyncQueued = false

    init(id: UUID, defaults: UserDefaults, cacheDirectory: URL) {
        self.id = id
        store = RootFolderStore(defaults: defaults, bookmarkKey: "ar.workspace.bookmark." + id.uuidString)
        exclusions = ExcludedFoldersStore(defaults: defaults)
        library = ArchiveLibrary(libraryIndexURL: cacheDirectory.appendingPathComponent("library-\(id).sqlite3"),
                                 defaults: defaults)
        indexer = ContentIndexer(url: cacheDirectory.appendingPathComponent("content-\(id).sqlite3"))
    }

    func configureContentCache() {
        let scope: ReaderRootCacheScope?
        if let url = store.root, let marker = store.rootMarker, let prefix = store.discoveredPathPrefix,
           let identity = ReaderRootIdentity.capture(url) {
            scope = ReaderRootCacheScope(markerGUID: marker.guid, identity: identity, rootPath: prefix)
        } else {
            scope = nil
        }
        indexer.grantedRootPath = store.discoveredPathPrefix
        indexer.setRootCache(scope)
    }

    func stop() {
        subscriptions.removeAll()
        containerBuild?.cancel()
        library.start(scope: nil)
        indexer.startIndexing([])
        indexer.resetPruneState()
        store.disconnect()
    }
}
