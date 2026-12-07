import Foundation
import ArchiveCoreUI
import Combine
import os
import ArchiveCore

struct ResolvedLibraryRoot: Sendable {
    let url: URL
    let markerGUID: UUID?
    var catalogueInstance: UUID? = nil
    var itemTypeColours: ItemTypeColors = .none
}

enum JPEGPartnerScanStatus: Equatable {
    case notConfigured
    case needsCommonParentGrant
    case scanning
    case ready
    case incomplete
}

/// Injectable only so the warm-start contract can be tested without a timing race. Production uses
/// the same dedicated thread as before; a test can hold this request after cache rows are published,
/// inspect that intermediate state, then run and deliver the real revalidation pass.
struct IndexedLibraryScanRequest: Sendable {
    let root: URL
    let cached: [LibraryIndexPath: LibraryIndexEntry]
    let isCancelled: @Sendable () -> Bool
    let onBatch: (@Sendable (CorpusScanBatch) -> Void)?
    let completion: @Sendable (DiscoveryPass) -> Void
}

/// Discovers the tagged-PDF universe by **walking the filesystem** (`ArchiveCore.CorpusWalker`).
///
/// The master predicate is unchanged — a file belongs to the library iff it carries a `Read` or
/// `Unread` tag (`CorpusWalker.tracksReadState`, shared so discovery and the write path cannot drift).
/// Tag facets here are for display/sort/filter only; the authoritative read for a write is done inside
/// `TagWriter`.
///
/// **Why this is not `NSMetadataQuery` any more (W26, owner directive 2026-08-04).** On 2026-08-04 the
/// owner pointed the Reader at 1,849 correctly-tagged PDFs and was told *"No Read/Unread-tagged PDFs
/// were found in this folder."* The Data volume's Spotlight index was dead — `mdfind` returned 0 for
/// that folder, for `$HOME`, for `/Applications` and for the real corpus — and this class had **no
/// Release filesystem fallback at all** (the working walk was `#if DEBUG`). Two failures: the index
/// went blind, and the app then blamed the files. The old "no per-file disk I/O (the fast path at
/// 150k)" justification was already void: `ContentIndexer` opens and extracts text from every PDF
/// anyway, and a measured full walk of the real corpus (123,028 files) takes 10.15 s single-threaded.
///
/// So discovery is now deterministic, and — the part that actually fixes the incident — it can say
/// **"I could not look"** separately from **"there is nothing here"**: see `phase` / `LibraryPhase`.
@MainActor
final class ArchiveLibrary: ObservableObject {
    /// Every listed row, in `localizedStandardCompare` order of its path. Not `@Published` itself, so a change
    /// to a few rows edits this one buffer in place instead of copying all of it (at 116k rows each copy was
    /// tens of megabytes the allocator kept; W40.fix-reader-change-incremental). Every change bumps
    /// `filesRevision` first, and `takeChange()` says which rows it touched.
    var files: [ArchiveFile] = []
    /// Bumped on every change to `files`; subscribe to `$filesRevision` to hear of one.
    @Published var filesRevision: UInt64 = 0
    var pendingChange = LibraryChangeSet()
    var pendingChangeFrom: UInt64 = 0
    /// `files`' row index, while it matches; see `rowIndexForPatch()`.
    var rowIndex: LibraryRowIndex?
    var rowIndexGeneration: UInt64 = 0
    var rowIndexBuild: Task<Void, Never>?
    /// Replaced `isGathering: Bool` outright (plan §7a.4 / the walk2 item): one boolean could not both
    /// drive a list-blanking spinner and gate destructive content-index pruning once discovery
    /// revalidates behind rows that are already on screen.
    @Published var phase: LibraryPhase = .noRoot
    @Published var scopeDescription = "No folder selected"
    /// A clean walk can be authoritative even when this volume cannot supply live events. Keep that
    /// verdict separate from `phase`, but surface it beside scan failures so the Reader never goes
    /// quietly stale. The fallback is explicit rescan + stale window-activation revalidation.
    @Published var liveUpdateFailure: DiscoveryFailure?
    var discoveryFailure: DiscoveryFailure? { phase.failure ?? liveUpdateFailure }
    /// `nil` is unknown while scanning or after an incomplete walk. A clean empty index is verified
    /// absence; callers must not collapse those states.
    @Published var jpegPartnerIndex: JPEGPartnerIndex?
    @Published var jpegPartnerScanStatus: JPEGPartnerScanStatus = .notConfigured
    /// W49.reader-item-fields-follow: bumped when the watcher sees a folder's `.archivesuite/item-fields.json`
    /// change, written by another app or another copy of the Reader (this one's own writes are marked and skipped),
    /// so the model reads the corrections into the index again rather than at the next pass.
    @Published var userItemFieldsRevision: UInt64 = 0
    /// Container metadata can change while the paths and Finder tags of all listed files stay the same.
    @Published var containersRevision: UInt64 = 0
    /// Catalogue companions the last finished tags-mode pass saw (W49.storage-finder). The Processor files new output
    /// with no Finder tags. A root without a mode choice can adopt Catalogue Mode on its first clean pass.
    /// Zero in Catalogue Mode and until a pass finishes. A companion the file watcher reports
    /// counts at once (W49.reader-mirror-followups): the count is of `catalogueCompanionFolders`, which a finished pass
    /// replaces and each watch batch amends.
    @Published var catalogueCompanionsSeen = 0
    /// Lets the navigation model apply the root's mode preference before publishing an empty legacy list.
    var onCatalogueOnlyRoot: (@MainActor (URL) -> Bool)?
    var didSettleLegacyDiscovery = false
    /// Each folder holding companions, by its path, to their filenames; by folder so that a watch batch clears what a
    /// removed folder held with one look-up per ancestor of each folder rather than a pass over every companion.
    var catalogueCompanionFolders: [String: Set<String>] = [:]

    /// The root being walked, so `rescan()` needs no argument.
    var root: URL?
    /// Finder labels for this root's older Box and Folder photos. Scans and cache reads deliver raw
    /// tag facts; rows interpret them on the main actor using the owning library's current setting.
    var rootItemTypeColours: ItemTypeColors = .none
    var catalogueInstance: UUID?
    var usesCatalogue: Bool { catalogueInstance != nil }
    var catalogueReader: CatalogueReader?
    var catalogueSnapshot: CatalogueReader.Snapshot?
    /// The last published catalogue pass, which an event batch revises instead of walking the root again, and
    /// a counter bumped on each publish so a revision begun on an older pass is never applied over a newer one
    /// (W49.reader-catalogue-scale).
    var cataloguePass: ReaderCatalogueScan?
    var cataloguePublishes: UInt64 = 0
    /// `filesRevision` when `files` last held exactly `cataloguePass`'s rows, so a revision may patch them.
    var catalogueRowsRevision: UInt64?
    /// `reviseCatalogue` requests, numbered; the highest the published list covers; and each request's waiter.
    var catalogueRequestSerial: UInt64 = 0
    var catalogueCoveredSerial: UInt64 = 0
    var catalogueCatchUpWaiters: [(serial: UInt64, body: @MainActor () -> Void)] = []
    /// Where the catalogue list is saved for the next launch's warm start. Nil keeps every catalogue launch cold.
    let catalogueCacheWriter: ReaderCatalogueCacheWriter?

    /// `root` spelled the way the walker reports paths under it — the only spelling a *discovered*
    /// path may be compared against. Derived from `root` here rather than read off `RootFolderStore`
    /// on purpose: during a root switch this object is still finishing the previous root's pass, and
    /// borrowing the store's current answer would judge one root's rows against another's.
    /// (`W26.symroot-fu1`.)
    var rootDiscoveryPrefix: LibraryIndexPath?

    /// When discovery last completed a clean pass on a root that held still. Dates `.revalidating`
    /// and `.degraded`, so the UI can say what it knew and when instead of an undated wrong claim.
    var lastSettled: Date?

    // MARK: - Live change scheduling

    typealias WatcherFactory = (URL, @escaping CorpusWatcher.Handler) -> any CorpusWatching
    let watcherFactory: WatcherFactory
    let indexedScanStarter: @MainActor (IndexedLibraryScanRequest) -> Void
    let minimumRootRescanInterval: TimeInterval
    let libraryIndex: LibraryIndex?
    let watcherStartTimeout: TimeInterval
    let scanStallTimeout: TimeInterval
    var watcher: (any CorpusWatching)?
    var jpegScanCancellation: CorpusWatchCancellation?
    var jpegScanGeneration: UInt64 = 0

    /// The walk's own stall reporting (`W26.fsev-fu2`). `filesSeenInCurrentPass` is the discriminator:
    /// a walk that has examined even one file is demonstrably past the root probe, whatever else is
    /// slow about it. `stalledScan` names the pass a deadline has already spoken about, so the verdict
    /// is withdrawn exactly once and cannot be re-applied to its successor.
    var scanStallDeadline: DispatchWorkItem?
    var stalledScan: UInt64?
    var filesSeenInCurrentPass = 0

    /// A stream start dispatched off the main thread that has not reported yet (`W26.fsev-fu1`).
    struct PendingWatcherStart {
        let watcher: any CorpusWatching
        let rootGeneration: UInt64
        var deadline: DispatchWorkItem?
        /// A stream that comes up *after* discovery has already started owes one catch-up pass:
        /// `kFSEventStreamEventIdSinceNow` cannot replay an interval it was not watching.
        var owesCatchUpPass: Bool
    }
    var pendingWatcherStart: PendingWatcherStart?
    /// True while the launch walk is waiting for that start. Gates `beginScan` and `drainWatchWork`,
    /// which is what preserves `W26.fsev`'s stream-before-walk ordering now that the start is async.
    var watcherStartHoldsDiscovery = false
    /// The one pass held by that flag. At most one, because every path that could start a second one
    /// is gated on the same flag.
    var passWaitingForWatcher: (@MainActor () -> Void)?
    var rootResolver: (@MainActor () -> ResolvedLibraryRoot?)?
    var rootGeneration: UInt64 = 0
    var watchWorkInFlight = false
    var watchCancellation: CorpusWatchCancellation?
    var pendingWatchRequest = CorpusWatchRequest()
    var queuedRootRescan = false
    var queuedRootRescanIsUrgent = false
    var lastRootScanStartedAt: Date?
    var scheduledRootRescan: DispatchWorkItem?
    var indexRoot: LibraryIndexRoot?
    var cachedIndexEntries: [LibraryIndexPath: LibraryIndexEntry] = [:]
    var indexPreparation: Task<Void, Never>?
    var indexCommit: Task<Void, Never>?
#if DEBUG
    var rootScanStartsForTesting = 0
#endif

    /// `watcherStartTimeout` bounds how long the launch walk waits for the FSEvents stream to come up
    /// before going ahead without it (`W26.fsev-fu1`). Two seconds is generous for the `open(2)` this
    /// covers — microseconds on local disk, and the only cost of firing early is one catch-up pass.
    ///
    /// `scanStallTimeout` bounds how long a pass may examine **zero** files before the app says so
    /// (`W26.fsev-fu2`). Five seconds rather than the stream's two, because this one covers real work:
    /// a healthy walk emits its first 500-file batch in ~40 ms (measured 123,028 files in 10.15 s), so
    /// five seconds with nothing seen means the root probe itself has not returned. Firing early costs
    /// only a sentence that the next progress callback — or the finished pass — withdraws.
    /// `defaults` is injected for ONE reason: the fixture pin (`ARUITestRootPath`) must not be read from
    /// the process-wide domain. Reading `.standard` meant a test that wrote the key and was then KILLED
    /// (no teardown) left it in the owner's real `com.archivereader.app` defaults, so every later launch —
    /// including the owner's actual app — silently started in fixture mode, pinned to a deleted `mktemp`
    /// directory. That is `W26.fixturehang`'s second defect, and it was observed twice on 2026-08-07
    /// (`SymlinkedRootTests-9ED68E63…`, then `-2F56A414…`). `ArchiveLibrary` is the THIRD instance of this
    /// one pattern — `W26.symroot-fu1` did it for `RootFolderStore`, `W26.notesabsence-fu1` for
    /// `ReaderRootStore`. Production passes `.standard`; only tests pass a throwaway suite.
    init(minimumRootRescanInterval: TimeInterval = 1.0,
         libraryIndexURL: URL? = ArchiveLibrary.defaultLibraryIndexURL,
         catalogueCacheDirectory: URL? = ArchiveLibrary.defaultCatalogueCacheDirectory,
         watcherStartTimeout: TimeInterval = 2.0,
         scanStallTimeout: TimeInterval = 5.0,
         defaults: UserDefaults = .standard,
         watcherFactory: @escaping WatcherFactory = { root, handler in
             CorpusWatcher(root: root, handler: handler)
         },
         indexedScanStarter: @escaping @MainActor (IndexedLibraryScanRequest) -> Void = { request in
             LibraryScan.revalidateOnDedicatedThread(
                root: request.root, cached: request.cached,
                isCancelled: request.isCancelled, onBatch: request.onBatch,
                completion: request.completion
             )
         }) {
        self.minimumRootRescanInterval = max(0, minimumRootRescanInterval)
#if DEBUG
        // A fixture root normally has NO warm-start cache at all (`usesPersistedIndex`). The one lane
        // that needs one names its own scratch database, and this is where that redirection happens —
        // once, in the initialiser — so no later code path can reach the real Application Support file
        // while a fixture is pinned (`W26.verify-fu2`).
        let scratchIndexPath = defaults.string(forKey: Self.fixtureLibraryIndexKey)
            .flatMap { $0.isEmpty ? nil : $0 }
        self.fixtureIndexOverride = scratchIndexPath != nil
        let resolvedIndexURL = scratchIndexPath.map { URL(fileURLWithPath: $0) } ?? libraryIndexURL
        self.libraryIndex = resolvedIndexURL.map { LibraryIndex(url: $0) }
        // The scratch database's lane keeps its catalogue cache beside it, and any other fixture root keeps none,
        // so a fixture can never read or write the real Application Support cache either.
        let catalogueDirectory = scratchIndexPath.map {
            URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("catalogue-cache-v1", isDirectory: true)
        } ?? (defaults.string(forKey: Self.fixtureRootKey) != nil ? nil : catalogueCacheDirectory)
        self.catalogueCacheWriter = catalogueDirectory.map { ReaderCatalogueCacheWriter(directory: $0) }
#else
        self.libraryIndex = libraryIndexURL.map { LibraryIndex(url: $0) }
        self.catalogueCacheWriter = catalogueCacheDirectory.map { ReaderCatalogueCacheWriter(directory: $0) }
#endif
        self.watcherStartTimeout = max(0, watcherStartTimeout)
        self.scanStallTimeout = max(0, scanStallTimeout)
        self.defaults = defaults
        self.watcherFactory = watcherFactory
        self.indexedScanStarter = indexedScanStarter
    }

    static var defaultLibraryIndexURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ArchiveReader", isDirectory: true)
            .appendingPathComponent("library-index-v1.sqlite3")
    }

    /// Beside the library index. Nil in the unit-test host, which is the Reader app itself: a test that wants a
    /// catalogue cache names a scratch directory, so none can read or write the owner's.
    nonisolated static var defaultCatalogueCacheDirectory: URL? {
        guard !ArchiveTestHost.isUnitTestHost else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ArchiveReader", isDirectory: true)
            .appendingPathComponent("catalogue-cache-v1", isDirectory: true)
    }

#if DEBUG
    /// Blocks until every catalogue cache this library has handed to its writer is on disk.
    func flushCatalogueCacheForTesting() { catalogueCacheWriter?.flush() }
#endif

    // MARK: - The write-vs-walk ordering guard (replaced ~80 lines of TTL/convergence overlay)
    //
    // The deleted `PendingWrite` machinery (`pending`, `settleTimer`, `overrideTTL`,
    // `overrideDecision`, `sameTags`/`sameLabel`, `armSettleTimer` — and its 8-case test file) existed
    // for exactly one reason: Spotlight kept re-emitting a file's OLD `kMDItemUserTags` after a
    // verified write, so a laggy reload clobbered the correct value. There is no index to lag now.
    //
    // But deleting it outright would have removed the only WRITE-VS-WALK ORDERING guard, and the
    // plan's original justification ("a re-walk reads the same disk through the same primitive, so it
    // converges") confused convergence with sequencing (plan §7a.2). The real hazard: the owner marks
    // 2,000 rows Read; a rescan starts around write #300 and reads files #300–#2000 *while their
    // writes are still pending*; its emission then lands after `applyVerifiedWrites` and publishes
    // pre-write values over verified ones.
    //
    // The replacement is a sequence number, not a timer: one monotonic counter stamps both scan starts
    // and verified writes, and a row whose write is NEWER than the pass's start keeps the verified
    // value. No TTL, no timer, no value comparison — an ordering guarantee instead of a race that
    // usually settles.
    struct VerifiedWrite { let after: [String]; let afterLabel: Int?; let seq: UInt64 }
    var verifiedWrites: [URL: VerifiedWrite] = [:]

    /// A row whose tags a watch batch changed from the disk, not from a verified write of the Reader's own: an edit
    /// in Finder or another app (W49.reader-folder-date-undo-fu2).
    struct ExternalTagChange: Sendable {
        let url: URL
        let old: DocumentTags
        let new: DocumentTags
    }
    /// Told, after a watch batch has merged, of its `ExternalTagChange`s. A walk or a warm snapshot tells nothing.
    var onExternalTagChanges: (([ExternalTagChange]) -> Void)?
    var clock: UInt64 = 0
    /// Generation of the pass whose result may still be published. Bumped per pass, so a superseded
    /// pass's late completion is dropped rather than publishing stale rows over a newer root's
    /// (`ContentIndexer`'s generation-token discipline, same shape).
    var currentScan: UInt64 = 0
    var inFlight: ScanCancellation?

    /// The defaults domain the fixture pin is read from — injected, never `.standard` implicitly.
    /// See `init`'s note: a process-wide read is how a killed test leaked fixture mode into the real app.
    let defaults: UserDefaults

#if DEBUG
    /// Launch/defaults key that pins the app to a fixture root (XCUITest + unit tests).
    static let fixtureRootKey = "ARUITestRootPath"
    /// Launch/defaults key naming a **scratch** warm-start database for the fixture lane
    /// (`W26.verify-fu2`). Its presence is the whole opt-in: without it a fixture root keeps the
    /// cold, synchronous behaviour every other fixture test is calibrated against, and — the part that
    /// matters for safety — never opens the owner's real `library-index-v1.sqlite3`.
    static let fixtureLibraryIndexKey = "ARUITestLibraryIndexPath"
    /// Launch/defaults key (seconds) that HOLDS a fixture root's revalidation pass after its warm rows
    /// are published, so `.revalidating` becomes a state a UI test can enter deliberately instead of a
    /// sub-100 ms transient it has to catch by luck — the flake class `W21.vmgui-c` cost two days.
    static let fixtureScanHoldKey = "ARUITestScanHoldSeconds"
    /// Set once, in `init`, from `fixtureLibraryIndexKey`. A stored flag rather than a second read of
    /// the key for the reason `isFixtureRoot` documents: one spelling, so the behaviours that key off
    /// it cannot drift apart.
    let fixtureIndexOverride: Bool
#endif


    // MARK: Extension-backed state (W49.reader-model-split)
    var forceWholeMergeForTesting = false
}
