import Foundation
import ArchiveNotesCore
import os

/// Result of `removeMembership`: `.removed` if the membership was deleted,
/// `.wasLastInstance` if removing would leave the item with zero memberships
/// (caller must show the §3.6 delete-last-instance confirmation), or `.notPresent` if the requested
/// `(item, folder)` pair no longer exists at all — **nothing was removed**, so the caller must treat
/// it as a no-op + refresh and never as a last instance (W23.h3).
enum RemoveResult: Sendable { case removed; case wasLastInstance; case notPresent }

/// Outcome of a **confirmed** §3.6 delete-last-instance (`removeConfirmedLastMembership`). Every case
/// is decided from the membership set the removal *actually applied to* — never from a bare count —
/// because only `.deletedLastInstance` licenses the caller to trash the note (W23.h3).
enum ConfirmedRemoveResult: Sendable {
    /// The pair existed, was removed, and the item now has **zero** memberships: really the last
    /// instance. The caller completes the deletion (trash the note + drop its index row).
    case deletedLastInstance
    /// The pair existed and was removed, but the item still holds other memberships (a concurrent
    /// replicate or move). Unlinked only — the caller must **keep** the file.
    case unlinkedNotLast
    /// The pair was already gone when the confirm arrived — a **stale** alert. Nothing was removed and
    /// the note may well be filed elsewhere; the caller must keep the file and refresh.
    case notPresent
}

/// A refusal from `OrganizationStore` — a mutation the graph will not perform, as opposed to a
/// storage failure (W23.m15).
///
/// The first two are **permanent backstops**, not the primary UX: the sidebar disables Rename/Delete on
/// a system folder, and every replicate/move target comes from the rendered tree. They exist so a future
/// caller that skips those checks gets a refusal instead of silently destroying a system folder or
/// minting a membership to a folder that does not exist. `itemBeingDeleted` is different in kind — a
/// **transient** refusal that lasts only as long as one confirmed hard delete (W23.h3-fu).
enum OrganizationError: Error, LocalizedError, Equatable {
    /// A rename/delete aimed at one of the three fixed-ID system folders (§16.6).
    case systemFolderImmutable(name: String)
    /// A membership aimed at a folder id that is not in the graph — the ghost-membership defect.
    case unknownFolder(UUID)
    /// A membership aimed at an item whose **confirmed** hard delete is already in flight. Granting it
    /// would leave a live membership row pointing at a note that is on its way to the Trash (W23.h3-fu).
    case itemBeingDeleted(UUID)
    case confirmedDeleteRequired(UUID)
    case folderBeingDeleted(UUID)
    /// The graph was read from `organization.json` because the index holding it could not be opened
    /// (W40.fix-notes-index-failure-empty). It is shown, never changed: a write has no table to land
    /// in, and the mirror must not be overwritten from a graph the database never confirmed.
    case readOnlyWhileIndexUnavailable
    case outsideOrganizationWrite
    case pendingMirrorSave
    case conflictingMirrorChanges

    var errorDescription: String? {
        switch self {
        case .systemFolderImmutable(let name):
            return "“\(name)” is a built-in folder — it can't be renamed or deleted."
        case .unknownFolder(let id):
            return "That folder no longer exists (\(id.uuidString))."
        case .itemBeingDeleted:
            return "That note is being deleted — it can't be filed into a folder."
        case .confirmedDeleteRequired:
            return "The note's delete must be confirmed before its folder placements are removed."
        case .folderBeingDeleted:
            return "That folder is being deleted — the note can't be filed into it."
        case .outsideOrganizationWrite:
            return "The library’s folders are being changed outside Notes or have newer changes on disk. Use File ▸ Reload Library and try again."
        case .pendingMirrorSave:
            return "The library has a pending folder save. Let Notes finish saving on the Mac that made the changes, then try again."
        case .conflictingMirrorChanges:
            return "Folder changes on disk conflict with changes saved only in this Mac’s index. Both copies were kept."
        case .readOnlyWhileIndexUnavailable:
            return "Folders can't be changed while the search index is unavailable."
        }
    }
}

/// Why `organization.json` — the durable mirror (§4/§11) — does not currently reflect committed
/// organization state (W23.m10). `nil` means it does.
enum OrganizationMirrorFailure: Sendable, Equatable {
    /// The export ran and failed: a full, read-only or vanished volume, or an encode error.
    case writeFailed(detail: String)
    case conflictingChanges
    /// No store root is configured, so there is nowhere to mirror to and nothing was written at all.
    case noStoreRoot

    /// One line for the sidebar status line — the same surface `NotesIndexer.Failure` uses (W23.m9).
    var message: String {
        switch self {
        case .writeFailed(let d):
            return "Folder organization couldn't be saved to organization.json (\(d)) — the change is "
                 + "live now, but rebuilding the notes index or opening this store on another Mac "
                 + "would bring the older organization back."
        case .conflictingChanges:
            return OrganizationError.conflictingMirrorChanges.localizedDescription
        case .noStoreRoot:
            return "Folder organization isn't being saved to disk — no notes store is open, so this "
                 + "change is only in memory."
        }
    }
}

// MARK: - OrganizationStore

/// Owns the folder tree, memberships, and template assignments (§16.1).
/// Persists to the index DB on every mutation and to `organization.json` (atomic) in a coalesced write
/// shortly after, off the main actor (W49.notes-org-export-async).
/// The DB is a disposable cache; `organization.json` is the durable mirror (§11).
@MainActor final class OrganizationStore: ObservableObject {
    /// Stable system folder IDs (§16.6) — deterministic across launches.
    static let allNotesFolderId  = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let inboxFolderId     = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let extractsFolderId  = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    /// The canonical shape of every system folder — **one** definition, used both to seed a fresh
    /// store and to restore a system folder that went missing (W23.m15). Order is the sidebar order.
    ///
    /// Restoration is by **ID**, and only when the id is absent: a system folder the user renamed
    /// keeps its name, because "missing" and "not called Inbox any more" are different questions.
    static let systemFolderSeeds: [VFolder] = [
        VFolder(id: allNotesFolderId, name: "All Notes", parentId: nil,
                sortOrder: 0, kind: .smart, queryJSON: nil),
        VFolder(id: inboxFolderId, name: "Inbox", parentId: nil,
                sortOrder: 1, kind: .normal, queryJSON: nil),
        VFolder(id: extractsFolderId, name: "Extracts", parentId: nil,
                sortOrder: 2, kind: .normal, queryJSON: nil),
    ]

    /// Whether `id` is one of the three fixed-ID system folders (§16.6) — the ids the app itself files
    /// into (`newItem` → Inbox, `createExtract` → Extracts) and that the sidebar always shows.
    static func isSystemFolder(_ id: UUID) -> Bool {
        systemFolderSeeds.contains { $0.id == id }
    }

    /// The **canonical** name of a system folder id (not the user's possibly-renamed one) — for the
    /// refusal message. `nil` for a user folder.
    static func systemFolderName(_ id: UUID) -> String? {
        systemFolderSeeds.first { $0.id == id }?.name
    }

    @Published private(set) var folders: [VFolder] = []
    @Published private(set) var memberships: [Membership] = []
    @Published private(set) var assignments: [TemplateAssignment] = []

    /// Why the durable mirror is stale, when it is (`nil` = `organization.json` matches what has been
    /// committed). Published so the UI can say so, and readable by a caller **synchronously right after
    /// its `await`** (this store is `@MainActor`) to find out whether the mutation it just made actually
    /// reached disk — that is the seam W23.m13 needs for its rollback decisions.
    ///
    /// Deliberately observable STATE rather than an error thrown out of each mutation. Three reasons,
    /// all load-bearing — do not "simplify" this back into a `throws`:
    /// 1. The export is the LAST step of every mutation, so by the time it can fail the SQLite and
    ///    in-memory change has already committed. Throwing would make ~17 call sites report "Couldn't
    ///    create the folder" about a folder that *exists*, and skip the `rebuild()` that shows it — a
    ///    worse lie than the silence being fixed here.
    /// 2. Callers swallow mutation errors on exactly the paths at issue, so a thrown error would go
    ///    unseen there: `clearDanglingAssignments` still uses `try?` by design (it is a lazy background
    ///    tidy off the resolve path). W23.m13 removed the other two — `deleteTemplate` and `move`'s
    ///    source removal now report — but they report the *mutation's* failure; the mirror is a
    ///    separate degradation that outlives the call, which is the next reason.
    /// 3. Staleness persists until a later export succeeds. That is a state, not an event.
    ///
    /// **It reports the last write that finished, not the mutation just made (W49.notes-org-export-async).**
    /// A mutation schedules a coalesced write off the main actor, so right after its `await` this still
    /// shows the previous outcome; `onMirrorOutcome` fires when the new one lands, and
    /// `flushPendingMirror()` waits for it. `.noStoreRoot` is the exception and is set at once.
    @Published private(set) var mirrorFailure: OrganizationMirrorFailure?

    /// `true` while `organization.json` does not reflect committed organization state.
    var isMirrorStale: Bool { mirrorFailure != nil }

    private let index: NotesIndex
    private var storeRoot: URL?

    /// `true` once `load(storeRoot:)` has finished reading the graph — the precondition for a
    /// *speculative* re-export (W23.m10-fu). `load` assigns `storeRoot` before it awaits the DB, so
    /// between those two points the store has a destination but not yet the graph that belongs in it.
    /// A mutation can never fall into that window (it is what fills the graph), but an opportunistic
    /// retry fires on an app notification at an arbitrary moment, and exporting there would overwrite
    /// the user's `organization.json` with a half-built forest.
    private var didLoadGraph = false

    /// `true` while the graph on show came from `loadReadOnlyMirror(storeRoot:)` rather than the
    /// database. Every mutation refuses while it is set, and `storeRoot` stays nil, so no export can
    /// write the mirror either (W40.fix-notes-index-failure-empty).
    private(set) var isReadOnlyMirror = false
    private var readOnlyMirrorRoot: URL?

    /// The Extracts system folder ID (§16.1 / §16.6).
    var extractsHomeFolderId: UUID { Self.extractsFolderId }

    /// How long a mutation's mirror write waits for more mutations to join it (W49.notes-org-export-async).
    private let mirrorDebounce: Duration

    /// Called on the main actor each time a mirror write's outcome lands on `mirrorFailure`, so the
    /// model can show or retract its status line once the write it scheduled has actually finished.
    var onMirrorOutcome: (() -> Void)?

    init(index: NotesIndex, mirrorDebounce: Duration = .milliseconds(250)) {
        self.index = index
        self.mirrorDebounce = mirrorDebounce
    }

    /// Adopt the library mirror unless the index has changes awaiting publication. Recover those
    /// changes only when the mirror still matches the base recorded beside this index.
    ///
    /// **Every path ends with all three system folders present (W23.m15).** They used to be seeded only
    /// when the whole folder table was empty, so a store that had *any* other folder came up without a
    /// deleted Inbox or Extracts — permanently, since nothing else ever recreated them while the app
    /// kept filing new notes and extracts under their fixed ids. Restoration is by id, so it is a no-op
    /// for a healthy store and cannot clobber a rename.
    ///
    /// **A graph it could not read whole is refused, not adopted (W40.fix-notes-index-failure-empty-fu1).**
    /// The index reads throw on a failed step, and the DB-first branch reads folders, memberships and
    /// assignments before it touches any state. Any throw leaves the store showing the mirror read-only,
    /// as `loadReadOnlyMirror` does, with `storeRoot` cleared: no later mutation or speculative retry can
    /// write the database or export what this call left half-built over `organization.json`.
    func load(storeRoot: URL) async throws {
        // A write still waiting for the previous graph must land at the previous root before either
        // changes; otherwise it could fire mid-load and put the old graph in the new store's mirror.
        await flushPendingMirror()
        organizationLease = nil
        publication = nil
        ownsPendingRecovery = false
        knownMirrorRevisions.removeAll()
        self.storeRoot = storeRoot
        isLoadingGraph = true
        do {
            let lease = try OrganizationFile.Lease(root: storeRoot.resolvingSymlinksInPath())
            organizationLease = lease
            try await loadGraph(lease: lease)
        } catch {
            isLoadingGraph = false
            didLoadGraph = false
            // Nothing from the half-built graph may reach the mirror.
            cancelPendingDebounce()
            mirrorDirty = false
            organizationLease = nil
            showMirrorReadOnly(storeRoot: storeRoot)
            throw error
        }
        isLoadingGraph = false
        didLoadGraph = true
        isReadOnlyMirror = false
        readOnlyMirrorRoot = nil
        // A debounce that fired mid-load left its write pending; start it now the graph is whole.
        if mirrorDirty, pendingDebounce == nil { startMirrorWrite() }
        releaseOrganizationLeaseIfIdle()
    }

    private func loadGraph(lease: OrganizationFile.Lease) async throws {
        let dbFolders = try await index.allFolders()
        let disk = try lease.appState()
        let snapshot = disk.snapshot
        let recovery = try MirrorPublication.Recovery.read(at: index.organizationRecoveryURL)
        let pending = try lease.hasPendingAppChanges()
        agentVersion = try await index.organizationAgentVersion()
        let hasExternalChange = snapshot?.agentVersion?.isNewer(than: agentVersion) == true
        let dbMemberships = try await index.allMemberships()
        let dbAssignments = try await index.allTemplateAssignments()
        folders = dbFolders
        memberships = dbMemberships
        assignments = dbAssignments

        let matchesIndex = snapshot.map { graphMatches($0.graph) } == true
        let hasPendingChanges = recovery?.isPending == true || pending
        let isKnownBase = recovery?.revision == disk.revision
        if !dbFolders.isEmpty, !matchesIndex, hasPendingChanges, !isKnownBase {
            throw OrganizationError.conflictingMirrorChanges
        }
        // A different valid mirror wins on a clean launch, even with the same agent generation.
        // An unchanged base can still be missing changes committed to this index.
        if let snapshot, dbFolders.isEmpty || (!isKnownBase && !matchesIndex) || (hasExternalChange && matchesIndex) {
            try await adoptMirrorGraph(snapshot.graph, agentVersion: snapshot.agentVersion)
        } else {
            let restored = missingSystemFolders(in: folders)
            for f in restored { try await index.insertFolder(f) }
            folders.append(contentsOf: restored)
        }

        // Fixed-ID folders are now present on every load path. Preserve memberships that can revive
        // against those folders, and report then remove only the remaining legacy ghosts.
        if let swept = try await index.sweepGhostMembershipsOnce() {
            if swept > 0 {
                NotesLog.organization.notice("Swept \(swept, privacy: .public) membership(s) for removed folders")
            }
            memberships = try await index.allMemberships()
        }
        let adoptedPublication = MirrorPublication(revision: disk.revision, recoveryURL: index.organizationRecoveryURL)
        publication = adoptedPublication
        knownMirrorRevisions.insert(disk.revision)
        ownsPendingRecovery = recovery?.isPending == true
        mirrorFailure = nil
        if snapshot.map({ graphMatches($0.graph) }) != true {
            try markPending(using: lease)
            exportOrganization()
        } else if !ownsPendingRecovery, !isKnownBase {
            try adoptedPublication.recordRecoveryBase(isPending: false)
        }
    }

    /// Compare placement timestamps at the same precision used by SQLite and the JSON encoder.
    private func graphMatches(_ file: OrganizationFileGraph) -> Bool {
        func byId(_ f: [VFolder]) -> [VFolder] { f.sorted { $0.id.uuidString < $1.id.uuidString } }
        func edges(_ m: [Membership]) -> [String] {
            m.map { "\($0.folderId)/\($0.itemId)/\($0.addedAt.timeIntervalSince1970)" }.sorted()
        }
        func links(_ a: [TemplateAssignment]) -> [String] { a.map { "\($0.folderId)/\($0.templateId)" }.sorted() }
        return byId(file.folders) == byId(folders)
            && edges(file.memberships) == edges(memberships)
            && links(file.assignments) == links(assignments)
    }

    /// Show the folders while the index cannot be opened (W40.fix-notes-index-failure-empty). Reads
    /// `organization.json` (or the system folders when there is none) into memory and writes nothing:
    /// not the database, which is unopenable, and not the mirror, which is the only copy of the graph
    /// on disk until the index is back. `reloadAfterIndexRecovery()` replaces it with a real `load`.
    func loadReadOnlyMirror(storeRoot: URL) {
        guard !didLoadGraph else { return }
        showMirrorReadOnly(storeRoot: storeRoot)
    }

    private func showMirrorReadOnly(storeRoot: URL) {
        if let file = OrganizationFile.load(from: storeRoot) {
            folders = file.folders + missingSystemFolders(in: file.folders)
            let live = Set(folders.map(\.id))
            memberships = file.memberships.filter { live.contains($0.folderId) }
            assignments = file.assignments.filter { live.contains($0.folderId) }
        } else {
            folders = Self.systemFolderSeeds
            memberships = []
            assignments = []
        }
        self.storeRoot = nil
        isReadOnlyMirror = true
        readOnlyMirrorRoot = storeRoot
    }

    /// The index opened again after `loadReadOnlyMirror`: do the real `load`, which imports the mirror
    /// into an empty database or adopts the graph a recovered one already holds. A no-op otherwise.
    /// If that `load` fails, `load` leaves the mirror on show, read-only, as before.
    func reloadAfterIndexRecovery() async throws {
        guard isReadOnlyMirror, let root = readOnlyMirrorRoot else { return }
        try await load(storeRoot: root)
    }

    // MARK: - Reload Library (W49.notes-reload-library)

    /// What `reloadFromMirrorIfChanged()` did with `organization.json`.
    enum MirrorReloadOutcome: Equatable {
        /// The file holds the graph already on show, or there is no file to read.
        case unchanged
        /// The file was edited outside this app (another Mac through a sync service, or by hand) and
        /// its graph is now the one in the index and on show.
        case adopted
        /// The file differs but was not adopted, for the reason given; the graph on show is unchanged.
        case keptLocal(String)
    }

    /// `true` while `reloadFromMirrorIfChanged()` is replacing the graph. Placement writes wait for it
    /// (`beginPlacementWrite`), since they do not take the folder-graph lock.
    private var isReloadingMirror = false
    private var mirrorReloadWaiters: [CheckedContinuation<Void, Never>] = []
    /// When this session's latest successful mirror write was applied, so the file it wrote is no newer.
    private var lastMirrorWriteLanded: Date?
    /// Placement writes (adds, moves and removals alike) between their first check and their publish.
    private var placementWritesInFlight = 0

    /// Every placement write opens with this, and balances it with `endPlacementWrite()` in a `defer`.
    /// It returns without suspending unless a reload is replacing the graph, so it changes nothing for a
    /// write outside File ▸ Reload Library.
    private func beginPlacementWrite() async {
        while isReloadingMirror {
            await withCheckedContinuation { mirrorReloadWaiters.append($0) }
        }
        placementWritesInFlight += 1
    }

    private func endPlacementWrite() { placementWritesInFlight -= 1 }

    /// File ▸ Reload Library: adopt an `organization.json` that changed on disk outside this app.
    ///
    /// First publish pending local changes, then compare the file with the graph on show. An adopted
    /// graph replaces the database and memory in one transaction, DB first.
    ///
    /// A known earlier revision restored with an older timestamp is written back from the graph on show.
    /// A timestamp alone cannot establish that a different graph is older. Nothing is adopted while the
    /// mirror is stale (the file then lacks changes of this session), while a
    /// confirmed delete or a folder delete is in flight, or while a placement write is part-way or landed
    /// during the read. A missing
    /// or unreadable file is left alone, never treated as an empty graph. Folder and template writes wait
    /// on the folder-graph lock and placement writes in `beginPlacementWrite` until the swap is done.
    func reloadFromMirrorIfChanged() async throws -> MirrorReloadOutcome {
        guard didLoadGraph, !isReadOnlyMirror, let root = storeRoot else { return .unchanged }
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        await flushPendingMirror()
        guard storeRoot == root else { return .unchanged }
        if mirrorFailure == .conflictingChanges {
            return .keptLocal(OrganizationMirrorFailure.conflictingChanges.message)
        }
        if isMirrorStale {
            return .keptLocal("Folder changes made here have not reached organization.json yet, so the "
                              + "copy on disk was not loaded over them.")
        }
        // A placement that publishes while the file is read takes a new snapshot (or leaves one
        // pending): the file read may then predate it, and adopting it would undo the placement.
        let seqBeforeRead = mirrorWriteSeq
        let lease = try acquireOrganizationLease(at: root)
        defer { releaseOrganizationLeaseIfIdle() }
        let read = Task.detached(priority: .utility) { try lease.appState() }
        let disk = try await read.value
        guard let snapshot = disk.snapshot else { return .unchanged }
        let file = snapshot.graph
        let hasExternalChange = snapshot.agentVersion?.isNewer(than: agentVersion) == true
        guard hardDeleting.isEmpty, deletingFolders.isEmpty, placementWritesInFlight == 0,
              mirrorWriteSeq == seqBeforeRead, !isMirrorWritePending, mirrorMutations == 0 else {
            return .keptLocal("A note or folder was being changed, so the folders were not reloaded. Try again.")
        }
        let newPublication = MirrorPublication(revision: disk.revision, recoveryURL: index.organizationRecoveryURL)
        if !hasExternalChange, graphMatches(file) {
            if disk.revision != publication?.revision { try newPublication.recordRecoveryBase(isPending: false) }
            publication = newPublication
            knownMirrorRevisions.insert(disk.revision)
            return .unchanged
        }
        let acceptedAt = [lastMirrorWriteLanded, agentVersion?.modified].compactMap { $0 }.max()
        if knownMirrorRevisions.contains(disk.revision), let acceptedAt, snapshot.modified <= acceptedAt {
            try markPending(using: lease, base: newPublication)
            publication = newPublication
            exportOrganization()
            return .keptLocal("organization.json on disk is older than the folders saved here (a sync "
                              + "service may have restored an earlier copy), so the folders here were kept "
                              + "and written back to it.")
        }

        isReloadingMirror = true
        defer {
            isReloadingMirror = false
            let waiters = mirrorReloadWaiters
            mirrorReloadWaiters = []
            for waiter in waiters { waiter.resume() }
            releaseOrganizationLeaseIfIdle()
        }
        let adoptedVersion = hasExternalChange ? snapshot.agentVersion : agentVersion
        try await adoptMirrorGraph(file, agentVersion: adoptedVersion)
        publication = newPublication
        knownMirrorRevisions.insert(disk.revision)
        try newPublication.recordRecoveryBase(isPending: false)
        // The file differs from the adopted graph only if something was restored or dropped.
        if !graphMatches(file) {
            exportOrganization()
        }
        return .adopted
    }

    /// Restore fixed folders before dropping dangling edges. Deduplicate with the index's rules:
    /// the last folder or assignment for a key and the first placement for each pair.
    private func adoptMirrorGraph(_ file: OrganizationFileGraph,
                                  agentVersion adoptedVersion: OrganizationFile.AgentVersion?) async throws {
        func lastByKey<T, K: Hashable>(_ rows: [T], _ key: (T) -> K) -> [T] {
            var seen = Set<K>()
            return rows.reversed().filter { seen.insert(key($0)).inserted }.reversed()
        }
        let fileFolders = lastByKey(file.folders, \.id)
        let newFolders = fileFolders + missingSystemFolders(in: fileFolders)
        let live = Set(newFolders.map(\.id))
        var seenPlacements = Set<String>()
        let newMemberships = file.memberships.filter {
            live.contains($0.folderId) && seenPlacements.insert("\($0.folderId)/\($0.itemId)").inserted
        }
        let newAssignments = lastByKey(file.assignments.filter { live.contains($0.folderId) }, \.folderId)
        // A throw rolls the transaction back: the database and memory still hold the graph on show.
        try await index.replaceOrganization(
            folders: newFolders, memberships: newMemberships, assignments: newAssignments,
            agentVersion: adoptedVersion)
        agentVersion = adoptedVersion
        folders = newFolders
        memberships = newMemberships
        assignments = newAssignments
    }

    private func refuseWhileReadOnly() throws {
        if isReadOnlyMirror { throw OrganizationError.readOnlyWhileIndexUnavailable }
    }

    // MARK: - Folder operations

    // MainActor is reentrant at each index await. Serialize folder-graph mutations through their
    // SQLite commit and memory/mirror publish, so delete cannot overtake a stale folder snapshot.
    // The released lock is handed directly to the first waiter; no other caller can cut in.
    private var folderGraphWriteActive = false
    private var folderGraphWriteWaiters: [CheckedContinuation<Void, Never>] = []

    private func beginFolderGraphWrite() async {
        if folderGraphWriteActive {
            await withCheckedContinuation { continuation in
                folderGraphWriteWaiters.append(continuation)
                #if DEBUG
                folderGraphWaiterEnqueuedHookForTesting?()
                #endif
            }
        } else {
            folderGraphWriteActive = true
        }
    }

    private func endFolderGraphWrite() {
        if folderGraphWriteWaiters.isEmpty {
            folderGraphWriteActive = false
        } else {
            folderGraphWriteWaiters.removeFirst().resume()
        }
    }

    #if DEBUG
    /// Pauses a graph write after SQLite commits, before the in-memory graph and mirror publish.
    var folderGraphAfterIndexHookForTesting: (@MainActor (UUID) async -> Void)?
    var folderGraphWaiterEnqueuedHookForTesting: (@MainActor () -> Void)?
    #endif

    @discardableResult
    func createFolder(name: String, parent: UUID? = nil, kind: VFolder.Kind = .normal,
                      queryJSON: String? = nil) async throws -> VFolder {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        if let parent { try requireFolderExists(parent) }
        let folder = VFolder(
            id: UUID(), name: name, parentId: parent,
            sortOrder: nextSortOrder(under: parent), kind: kind, queryJSON: queryJSON)
        try await index.insertFolder(folder)
        #if DEBUG
        if let hook = folderGraphAfterIndexHookForTesting { await hook(folder.id) }
        #endif
        folders.append(folder)
        exportOrganization()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) async throws {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try refuseSystemFolder(id)
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        var updated = folders[i]
        updated.name = name
        try await index.updateFolder(updated)
        #if DEBUG
        if let hook = folderGraphAfterIndexHookForTesting { await hook(id) }
        #endif
        folders[i] = updated
        exportOrganization()
    }

    /// Replace a smart folder's saved rules (`queryJSON`); a normal or system folder is left alone.
    func updateSmartQuery(_ id: UUID, queryJSON: String) async throws {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try refuseSystemFolder(id)
        guard let i = folders.firstIndex(where: { $0.id == id }), folders[i].kind == .smart else { return }
        var updated = folders[i]
        updated.queryJSON = queryJSON
        try await index.updateFolder(updated)
        folders[i] = updated
        exportOrganization()
    }

    /// Move a folder to a new parent. Refuses (no-op) if the move would create a cycle.
    func moveFolder(_ id: UUID, newParent: UUID?, sortOrder: Int) async throws {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        if let newParent { try requireFolderExists(newParent) }
        guard !wouldCreateCycle(moving: id, to: newParent) else { return }
        var updated = folders[i]
        updated.parentId = newParent
        updated.sortOrder = sortOrder
        try await index.updateFolder(updated)
        #if DEBUG
        if let hook = folderGraphAfterIndexHookForTesting { await hook(id) }
        #endif
        folders[i] = updated
        exportOrganization()
    }

    /// Delete a folder. Children are reparented to the deleted folder's parent.
    /// Returns UUIDs of items that became orphaned (zero memberships remaining)
    /// so the caller can show the batch-delete confirmation (§3.6).
    ///
    /// **All-or-nothing, and memory never runs ahead of the disk (W23.m13).** This used to be four
    /// independent awaited writes with the in-memory reparent applied *before* its own DB update, so a
    /// SQLite failure part-way through left the graph half-deleted in memory and differently
    /// half-deleted on disk. A throw from here now means nothing changed anywhere: the DB legs are one
    /// transaction, and every in-memory mutation happens after it commits.
    ///
    /// **Refuses a system folder (W23.m15).** Inbox and Extracts are the fixed ids `newItem` and
    /// `createExtract` file into, and `load` only ever *restored* them when the folder table was
    /// entirely empty — so deleting one was permanent while the app went on writing memberships to it.
    @discardableResult
    func deleteFolder(_ id: UUID) async throws -> [UUID] {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try refuseSystemFolder(id)
        guard folders.contains(where: { $0.id == id }) else { return [] }
        try beginFolderDeletion(id)
        defer { endFolderDeletion(id) }
        await waitForFolderMembershipWrites(id)
        let deletedParent = folders.first(where: { $0.id == id })?.parentId

        // Reparent children to the deleted folder's parent (or root) — as COPIES. Nothing in `folders`
        // moves until the transaction below says the whole deletion committed.
        var reparented: [VFolder] = []
        for f in folders where f.parentId == id {
            var child = f
            child.parentId = deletedParent
            reparented.append(child)
        }

        try await index.deleteFolderGraph(id: id, reparentedChildren: reparented)
        #if DEBUG
        if let hook = folderGraphAfterIndexHookForTesting { await hook(id) }
        #endif

        // Committed. Now — and only now — move memory to match. `affectedMemberships` is read here
        // rather than before the await so it reflects the same set the `DELETE … WHERE folder_id = ?`
        // just removed, not a snapshot taken before this actor hop.
        let affectedMemberships = memberships.filter { $0.folderId == id }
        for child in reparented {
            if let i = folders.firstIndex(where: { $0.id == child.id }) { folders[i] = child }
        }
        memberships.removeAll { $0.folderId == id }
        assignments.removeAll { $0.folderId == id }
        folders.removeAll { $0.id == id }

        // Find items left with zero memberships
        var orphaned: [UUID] = []
        for m in affectedMemberships {
            if membershipCount(item: m.itemId) == 0 {
                orphaned.append(m.itemId)
            }
        }

        exportOrganization()
        return orphaned
    }

    // MARK: - Replication

    /// File `item` into `folder`.
    ///
    /// **Refuses a folder that is not in the graph (W23.m15).** Without this the store would happily
    /// write a membership to any UUID — and the `memberships` table had no foreign key to catch it — so
    /// every note created after Inbox was deleted added a row nothing could ever render or remove.
    /// The FK now refuses the same write at the SQL layer; this guard is what makes the refusal a
    /// clear error instead of a constraint violation, and keeps memory from running ahead of the DB.
    ///
    /// **Refuses an item whose confirmed hard delete is in flight (W23.h3-fu)** — see the hard-delete
    /// guard below.
    func addMembership(item: UUID, folder: UUID) async throws {
        await beginPlacementWrite()
        defer { endPlacementWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try requireFolderExists(folder)
        guard !memberships.contains(where: { $0.itemId == item && $0.folderId == folder }) else { return }
        try beginMembershipWrite(item, into: folder)
        defer { endMembershipWrite(item, into: folder) }
        let m = Membership(itemId: item, folderId: folder, addedAt: Date())
        try await index.insertMembership(m)
        #if DEBUG
        if let hook = membershipWriteAfterIndexHookForTesting { await hook(item) }
        #endif
        memberships.append(m)
        exportOrganization()
    }

    /// Returns `.removed` if the membership was deleted, `.wasLastInstance` **without mutating** if
    /// this pair is the item's only instance (§3.6 guard), or `.notPresent` if the pair is already gone.
    ///
    /// The pair-existence check comes FIRST and is what makes the count meaningful: a bare
    /// `membershipCount <= 1` cannot tell "this is the last membership" from "this membership is stale
    /// and some *other* one is the last", and answering `.wasLastInstance` to the second question is
    /// what let a stale confirmation trash a live note (W23.h3). With the pair proven present,
    /// `count == 1` provably means *this* pair is the only one.
    func removeMembership(item: UUID, folder: UUID) async throws -> RemoveResult {
        await beginPlacementWrite()
        defer { endPlacementWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        guard memberships.contains(where: { $0.itemId == item && $0.folderId == folder }) else {
            return .notPresent
        }
        if membershipCount(item: item) <= 1 {
            return .wasLastInstance
        }
        try await index.deleteMembership(item: item, folder: folder)
        memberships.removeAll { $0.itemId == item && $0.folderId == folder }
        exportOrganization()
        return .removed
    }

    /// Clear the placement for a **confirmed** §3.6 deletion and report what the removal applied to.
    /// The app moves the note with its Trash receipt before calling this for the last placement.
    ///
    /// This is deliberately ONE call rather than the old check-then-force-remove pair. `NotesIndex` is an
    /// actor, so the caller's `await` between a "was it the last instance?" question and an unconditional
    /// force-remove was a suspension point the other window could interleave at — and `@MainActor` is
    /// reentrant there. Deciding inside the store, *after* the removal, closes that window: the
    /// last-instance verdict is read from what survives, so a membership that appeared while the DB write
    /// was in flight counts too and downgrades the outcome to `.unlinkedNotLast` (keep the file).
    func removeConfirmedLastMembership(item: UUID, folder: UUID) async throws -> ConfirmedRemoveResult {
        await beginPlacementWrite()
        defer { endPlacementWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        guard memberships.contains(where: { $0.itemId == item && $0.folderId == folder }) else {
            return .notPresent
        }
        try await index.deleteMembership(item: item, folder: folder)
        memberships.removeAll { $0.itemId == item && $0.folderId == folder }
        exportOrganization()
        return membershipCount(item: item) == 0 ? .deletedLastInstance : .unlinkedNotLast
    }

    /// Remove every folder placement for a user-confirmed whole-item delete. The caller opens the
    /// hard-delete window first, so a concurrent replicate or move cannot add a placement while this
    /// transaction runs or while the note is being sent to Trash. Database first, memory after commit.
    func removeAllMembershipsForConfirmedDelete(item: UUID) async throws {
        await beginPlacementWrite()
        defer { endPlacementWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try await drainMembershipWritesForConfirmedDelete(item: item)
        try await index.deleteMembershipsForItem(item)
        memberships.removeAll { $0.itemId == item }
        exportOrganization()
    }

    /// Freeze new placements and wait for already-admitted add/move writes before making a confirmed
    /// delete-last-instance decision. The caller must keep the hard-delete window open through the
    /// subsequent membership verdict and, when deleted, through the Trash move.
    func drainMembershipWritesForConfirmedDelete(item: UUID) async throws {
        guard isHardDeleting(item) else { throw OrganizationError.confirmedDeleteRequired(item) }
        await waitForMembershipWrites(item)
    }

    /// **Move** one item's membership from `source` to `target` as a single durable unit (W23.m13):
    /// either it ends up in `target` and out of `source`, or nothing at all changed.
    ///
    /// This exists because the caller's old shape — `addMembership` then a `try?`-swallowed
    /// `removeMembership` — reported a move while leaving the item **replicated in both folders**
    /// whenever the removal failed. Suppressing the error there was not gratuitous: the removal cannot
    /// be allowed to trip the §3.6 delete-last-instance guard, which is also why the add had to come
    /// first. Both properties survive here — the insert precedes the delete *inside* the transaction,
    /// so the item is never transiently member-less — but a failure is now honest and total.
    ///
    /// A no-op (not an error) when the item is already only in `target`, so a stale drag costs nothing.
    ///
    /// Like `addMembership`, this **mints** a membership, so it is refused for an item whose confirmed
    /// hard delete is in flight (W23.h3-fu). Nothing is lost by refusing: a guarded item is one the
    /// store just proved has zero memberships, so there is no `source` row to move.
    func moveMembership(item: UUID, from source: UUID, to target: UUID) async throws {
        await beginPlacementWrite()
        defer { endPlacementWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        guard source != target else { return try await addMembership(item: item, folder: target) }
        try requireFolderExists(target)
        let inSource = memberships.contains { $0.itemId == item && $0.folderId == source }
        let inTarget = memberships.contains { $0.itemId == item && $0.folderId == target }
        guard inSource || !inTarget else { return }
        try beginMembershipWrite(item, into: target)
        defer { endMembershipWrite(item, into: target) }

        let m = Membership(itemId: item, folderId: target, addedAt: Date())
        try await index.moveMembership(item: item, from: source, to: target, addedAt: m.addedAt)
        #if DEBUG
        if let hook = membershipWriteAfterIndexHookForTesting { await hook(item) }
        #endif

        if !inTarget { memberships.append(m) }
        memberships.removeAll { $0.itemId == item && $0.folderId == source }
        exportOrganization()
    }

    // MARK: - Hard-delete guard (W23.h3-fu)

    /// Items whose **confirmed** hard delete is in flight, counted rather than flagged so overlapping
    /// and nested guards compose (the trash primitive holds one; its caller holds another across the
    /// wider window). A `Bool` would let the inner `end` unguard the item while the outer window is
    /// still open — exactly the gap this closes.
    private var hardDeleting: [UUID: Int] = [:]
    /// Placement writes that passed their hard-delete guard but have not finished publishing their
    /// SQLite + in-memory + JSON updates yet. Confirmed whole-item deletion drains these before unlinking.
    private var inFlightMembershipWrites: [UUID: Int] = [:]
    private var membershipWriteWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    /// Folder deletions close admission to new writes for that destination and wait for admitted writes.
    private var deletingFolders: Set<UUID> = []
    private var inFlightFolderMembershipWrites: [UUID: Int] = [:]
    private var folderMembershipWriteWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    #if DEBUG
    /// Deterministically holds a placement writer after SQLite commits but before memory/mirror publish.
    var membershipWriteAfterIndexHookForTesting: (@MainActor (UUID) async -> Void)?
    #endif

    /// Open a hard-delete window over `ids`: `addMembership` / `moveMembership` refuse them until it
    /// closes, so no replicate or move can slip a live membership onto a note on its way to the Trash.
    ///
    /// This exists because W23.h3 closed only the *decision* — `removeConfirmedLastMembership` reads its
    /// last-instance verdict from what survives the removal, so a membership that appears during the DB
    /// write downgrades the outcome. But `@MainActor` is reentrant at every `await`, and the caller then
    /// awaits the trash itself: a replicate landing in **that** gap arrives after the verdict is already
    /// `.deletedLastInstance`, so nothing downgrades and the note is trashed with a live membership row
    /// pointing at it. The verdict has to stay true until the file is gone, which is what this window is.
    ///
    /// **Every `begin` must be balanced by an `end` on every exit path — use `defer`.**
    func beginHardDelete(_ ids: [UUID]) {
        for id in ids { hardDeleting[id, default: 0] += 1 }
    }

    /// Close one hard-delete window over `ids` (see `beginHardDelete`). Tolerates an id that is not
    /// guarded, so an unbalanced `end` can never drive the count negative and permanently unguard.
    func endHardDelete(_ ids: [UUID]) {
        for id in ids {
            guard let n = hardDeleting[id] else { continue }
            if n <= 1 { hardDeleting.removeValue(forKey: id) } else { hardDeleting[id] = n - 1 }
        }
    }

    /// Is a confirmed hard delete of `id` in flight?
    func isHardDeleting(_ id: UUID) -> Bool { hardDeleting[id] != nil }

    private func requireNotHardDeleting(_ id: UUID) throws {
        guard !isHardDeleting(id) else { throw OrganizationError.itemBeingDeleted(id) }
    }

    /// Register before the first suspension point. A folder delete sees every admitted destination write.
    private func beginMembershipWrite(_ item: UUID, into folder: UUID) throws {
        try requireNotHardDeleting(item)
        guard !deletingFolders.contains(folder) else { throw OrganizationError.folderBeingDeleted(folder) }
        inFlightMembershipWrites[item, default: 0] += 1
        inFlightFolderMembershipWrites[folder, default: 0] += 1
    }

    private func endMembershipWrite(_ item: UUID, into folder: UUID) {
        finishMembershipWriteCounter(item, counts: &inFlightMembershipWrites, waiters: &membershipWriteWaiters)
        finishMembershipWriteCounter(folder, counts: &inFlightFolderMembershipWrites,
                                     waiters: &folderMembershipWriteWaiters)
    }

    private func finishMembershipWriteCounter(_ id: UUID, counts: inout [UUID: Int],
                                              waiters: inout [UUID: [CheckedContinuation<Void, Never>]]) {
        guard let count = counts[id] else { return }
        if count > 1 {
            counts[id] = count - 1
            return
        }
        counts.removeValue(forKey: id)
        let pending = waiters.removeValue(forKey: id) ?? []
        for waiter in pending { waiter.resume() }
    }

    private func waitForMembershipWrites(_ item: UUID) async {
        guard inFlightMembershipWrites[item, default: 0] > 0 else { return }
        await withCheckedContinuation { continuation in
            membershipWriteWaiters[item, default: []].append(continuation)
        }
    }

    private func beginFolderDeletion(_ id: UUID) throws {
        guard deletingFolders.insert(id).inserted else { throw OrganizationError.folderBeingDeleted(id) }
    }

    private func endFolderDeletion(_ id: UUID) {
        deletingFolders.remove(id)
    }

    private func waitForFolderMembershipWrites(_ folder: UUID) async {
        guard inFlightFolderMembershipWrites[folder, default: 0] > 0 else { return }
        await withCheckedContinuation { continuation in
            folderMembershipWriteWaiters[folder, default: []].append(continuation)
        }
    }

    func foldersContaining(item: UUID) -> [UUID] {
        memberships.filter { $0.itemId == item }.map(\.folderId)
    }

    func items(in folder: UUID) -> [UUID] {
        memberships.filter { $0.folderId == folder }.map(\.itemId)
    }

    /// Every item id that is a member of `folder` **or any of its descendant folders** (the subtree
    /// union). Replicated items are counted once (a `Set`). Cycle-safe (a visited guard) and O(F + M).
    /// This is the graph analog of Reader's path-prefix scope; W6-S4 uses it to scope the item list to
    /// a selected folder (06-viewers §4, "Folder scope").
    func subtreeItemIDs(of folder: UUID) -> Set<UUID> {
        // Build the parent→children adjacency once, then walk the subtree from `folder`.
        var childrenOf: [UUID: [UUID]] = [:]
        for f in folders { if let p = f.parentId { childrenOf[p, default: []].append(f.id) } }
        var subtree: Set<UUID> = [folder]
        var stack = [folder]
        while let cur = stack.popLast() {
            for child in childrenOf[cur] ?? [] where subtree.insert(child).inserted {
                stack.append(child)
            }
        }
        var ids = Set<UUID>()
        for m in memberships where subtree.contains(m.folderId) { ids.insert(m.itemId) }
        return ids
    }

    func membershipCount(item: UUID) -> Int {
        memberships.count(where: { $0.itemId == item })
    }

    // MARK: - Templates

    func assignTemplate(_ template: UUID, to folder: UUID) async throws {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try requireFolderExists(folder)
        let a = TemplateAssignment(folderId: folder, templateId: template)
        try await index.insertTemplateAssignment(a)
        if let i = assignments.firstIndex(where: { $0.folderId == folder }) {
            assignments[i] = a
        } else {
            assignments.append(a)
        }
        exportOrganization()
    }

    func removeTemplateAssignment(folder: UUID) async throws {
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try await index.deleteTemplateAssignment(folder: folder)
        assignments.removeAll { $0.folderId == folder }
        exportOrganization()
    }

    /// Clear several folders' template assignments as one durable unit, memory after the commit
    /// (W23.m13) — so a failure part-way through a template deletion cannot leave some folders
    /// pointing at the template and others not.
    func removeTemplateAssignments(folders folderIds: [UUID]) async throws {
        guard !folderIds.isEmpty else { return }
        await beginFolderGraphWrite()
        defer { endFolderGraphWrite() }
        try refuseWhileReadOnly()
        try beginMirrorMutation()
        defer { endMirrorMutation() }
        try await index.deleteTemplateAssignments(folders: folderIds)
        let cleared = Set(folderIds)
        assignments.removeAll { cleared.contains($0.folderId) }
        exportOrganization()
    }

    /// Resolve the template for a folder by walking up ancestors (§16.4).
    func template(for folder: UUID) -> UUID? {
        if let a = assignments.first(where: { $0.folderId == folder }) {
            return a.templateId
        }
        if let f = folders.first(where: { $0.id == folder }), let parent = f.parentId {
            return template(for: parent)
        }
        return nil
    }

    // MARK: - Private helpers

    private func nextSortOrder(under parent: UUID?) -> Int {
        let siblings = folders.filter { $0.parentId == parent }
        return VFolder.nextSortOrder(after: siblings.map(\.sortOrder).max())
    }

    /// Walk up from `target` via parentId; if we reach `id`, moving would create a cycle.
    private func wouldCreateCycle(moving id: UUID, to target: UUID?) -> Bool {
        guard let target else { return false }
        if target == id { return true }
        var current: UUID? = target
        var visited = Set<UUID>()
        while let c = current {
            if c == id { return true }
            if !visited.insert(c).inserted { break }
            current = folders.first(where: { $0.id == c })?.parentId
        }
        return false
    }

    /// The system folders absent from `existing`, in canonical order — what `load` must restore
    /// (W23.m15). Empty for a healthy store, which is why this is safe to run on every launch.
    private func missingSystemFolders(in existing: [VFolder]) -> [VFolder] {
        let present = Set(existing.map(\.id))
        return Self.systemFolderSeeds.filter { !present.contains($0.id) }
    }

    /// Throw if `id` names a system folder — the rename/delete backstop (W23.m15).
    private func refuseSystemFolder(_ id: UUID) throws {
        if let name = Self.systemFolderName(id) {
            throw OrganizationError.systemFolderImmutable(name: name)
        }
    }

    /// Throw unless `folder` is in the graph — the ghost-membership backstop (W23.m15).
    private func requireFolderExists(_ folder: UUID) throws {
        guard folders.contains(where: { $0.id == folder }) else {
            throw OrganizationError.unknownFolder(folder)
        }
    }

    /// Re-export the whole graph to the durable mirror and record the outcome on `mirrorFailure`
    /// (W23.m10). Never throws — see `mirrorFailure` for why that is the deliberate shape.
    ///
    /// A success CLEARS a previous failure, and does so correctly: the export is whole-graph, not
    /// incremental, so one working write brings the mirror fully back in sync — including the changes
    /// whose own exports failed. That also means a transient full disk can't leave a permanent warning.
    /// Re-export a mirror that is already known stale, so a volume that came back is picked up without
    /// waiting for the operator's next organization change (W23.m10-fu).
    ///
    /// W23.m10 clears `mirrorFailure` on the next *successful* export — and the only thing that exports
    /// is a mutation. So after a transient full disk or an unplugged volume, an operator who simply
    /// stops touching folders keeps a stale `organization.json` for the rest of the session, and into
    /// the next one (the DB wins at startup, so nothing re-syncs it on launch either). This is the
    /// retry that closes that gap; it is deliberately the same whole-graph export, so one working write
    /// recovers *everything* that missed the mirror rather than replaying a queue of changes.
    ///
    /// **Runs only while stale**, which is what makes it safe to hang off something as frequent as app
    /// activation: a healthy mirror is never rewritten, so no app switch touches the user's file.
    /// Returns whether an export was attempted — the caller reads `mirrorFailure` for the outcome.
    ///
    /// **Reentrancy is safe here, by the store's existing convention, not by luck.** Its trigger is a
    /// synchronous notification, so it can land on the main actor while a mutation is suspended at its
    /// `await` — and `@MainActor` is reentrant. Every mutation commits in the order DB transaction →
    /// memory → export, with no suspension between the last two, so the only state a retry can observe
    /// mid-mutation is the consistent *pre-mutation* graph: it writes that, and the mutation's own
    /// export overwrites it a moment later with the new one. (If that mutation instead throws, memory
    /// never moved and the pre-mutation graph was the right thing to have written.) A mutation that
    /// updated memory before its await would break that — hence this note next to the convention.
    ///
    /// The retry starts its write at once, without the mutation debounce; its outcome lands through
    /// `onMirrorOutcome` like any other write's (W49.notes-org-export-async).
    @discardableResult
    func retryStaleMirrorExport() -> Bool {
        guard isMirrorStale, didLoadGraph else { return false }
        guard storeRoot != nil else { mirrorFailure = .noStoreRoot; return true }
        mirrorDirty = true
        cancelPendingDebounce()
        startMirrorWrite()
        return true
    }

    // MARK: - Mirror writes (W49.notes-org-export-async)
    //
    // Every mutation used to encode the whole graph and rewrite `organization.json` on the main actor,
    // so a bulk change of N items paid N whole-graph writes while the UI waited. A mutation now marks
    // the mirror dirty; the first one in a burst starts a short debounce, and when it ends the graph as
    // it is AT THAT MOMENT is encoded and written on `mirrorQueue`. Later mutations in the burst join
    // the same write, and one that lands while a write is running starts the next.
    //
    // Ordering. The snapshot is taken on the main actor, where the graph is always consistent (see
    // `retryStaleMirrorExport` for the commit-order convention that guarantees it). Writes run in
    // order on one serial queue, so the newest snapshot is always the last one renamed into place, and
    // outcomes are applied in sequence order, so an older write's result never overwrites a newer
    // one's on `mirrorFailure`. Each write is whole-graph, so one success heals every failure before it.
    //
    // Quitting. `flushMirrorSynchronously()` runs from `willTerminate`: it waits for any running write
    // and writes what is still pending before the process ends. A single file write bounds it.

    private var organizationLease: OrganizationFile.Lease?
    private var mirrorMutations = 0
    private var agentVersion: OrganizationFile.AgentVersion?
    private var publication: MirrorPublication?
    private var ownsPendingRecovery = false
    /// Confirm a restored file is one this session has actually seen before relying on its timestamp.
    private var knownMirrorRevisions: Set<Data> = []

    private func acquireOrganizationLease(at root: URL) throws -> OrganizationFile.Lease {
        if let organizationLease { return organizationLease }
        do {
            let lease = try OrganizationFile.Lease(root: root.resolvingSymlinksInPath())
            organizationLease = lease
            return lease
        } catch {
            throw OrganizationError.outsideOrganizationWrite
        }
    }

    /// Reserve the graph before a compound action creates or restores a file. A denied placement
    /// leaves the original note in Trash or the new note unwritten.
    func beginItemPlacementChange() throws {
        try refuseWhileReadOnly()
        try beginMirrorMutation()
    }

    func endItemPlacementChange() { endMirrorMutation() }

    private func beginMirrorMutation() throws {
        if mirrorMutations == 0, !(isMirrorWritePending && organizationLease != nil), let root = storeRoot {
            let lease = try acquireOrganizationLease(at: root)
            do {
                try markPending(using: lease)
            } catch {
                releaseOrganizationLeaseIfIdle()
                throw error
            }
        }
        mirrorMutations += 1
    }

    private func markPending(using lease: OrganizationFile.Lease, base: MirrorPublication? = nil) throws {
        guard let base = base ?? publication else { throw OrganizationError.outsideOrganizationWrite }
        do {
            try lease.requireAppRevision(base.revision)
        } catch NoteStore.GuardedError.conflict {
            throw OrganizationError.outsideOrganizationWrite
        }
        if !ownsPendingRecovery {
            if try lease.hasPendingAppChanges() { throw OrganizationError.pendingMirrorSave }
            try base.recordRecoveryBase(isPending: true)
            ownsPendingRecovery = true
        }
        try lease.markPendingAppChanges()
    }

    private func endMirrorMutation() {
        mirrorMutations -= 1
        releaseOrganizationLeaseIfIdle()
    }

    private func releaseOrganizationLeaseIfIdle() {
        guard !isLoadingGraph, !isReloadingMirror, mirrorMutations == 0,
              !isMirrorWritePending, let lease = organizationLease else { return }
        organizationLease = nil
        if ownsPendingRecovery, !isMirrorStale {
            do {
                try lease.clearPendingAppChanges()
                try publication?.recordRecoveryBase(isPending: false)
                ownsPendingRecovery = false
            }
            catch {
                mirrorFailure = .writeFailed(detail: error.localizedDescription)
                onMirrorOutcome?()
            }
        }
    }

    /// Committed organization changes not yet handed to a write.
    private var mirrorDirty = false
    /// The debounce sleep before the next write, if one is scheduled.
    private var pendingDebounce: Task<Void, Never>?
    /// The latest write: its snapshot written and its outcome applied once this task finishes.
    private var mirrorWriteChain: Task<Void, Never>?
    /// The sequence number given to the latest snapshot, and that of the latest outcome applied.
    private var mirrorWriteSeq = 0
    private var appliedMirrorSeq = 0
    /// How many whole-graph writes have been started, for the coalescing tests.
    private(set) var mirrorWriteCount = 0
    /// Where every mirror encode and write runs, one at a time, in order.
    private let mirrorQueue = DispatchQueue(label: "ArchiveNotes.OrganizationStore.mirror", qos: .utility)
    private let mirrorGate = MirrorWriteGate()
    /// `true` while `load` is building the graph; writes wait for it to finish.
    private var isLoadingGraph = false

    #if DEBUG
    /// A change not yet snapshotted into a write (dirty, or waiting for its debounce). Tests only.
    var hasUnsnapshottedMirrorChange: Bool { mirrorDirty || pendingDebounce != nil }

    /// Park the write queue until `release` is signalled, so a test can line writes up behind it.
    func holdMirrorQueue(until release: DispatchSemaphore) {
        mirrorQueue.async { release.wait() }
    }
    #endif

    /// `true` from a mutation until the write that carries it has landed on `mirrorFailure`.
    var isMirrorWritePending: Bool {
        mirrorDirty || pendingDebounce != nil || appliedMirrorSeq < mirrorWriteSeq
    }

    private func exportOrganization() {
        guard storeRoot != nil else { mirrorFailure = .noStoreRoot; return }
        mirrorDirty = true
        guard pendingDebounce == nil else { return }
        let delay = mirrorDebounce
        pendingDebounce = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.pendingDebounce = nil
            self.startMirrorWrite()
        }
    }

    private func cancelPendingDebounce() {
        pendingDebounce?.cancel()
        pendingDebounce = nil
    }

    /// Snapshot the graph now and queue its write after any write already running.
    private func startMirrorWrite() {
        guard mirrorDirty else { return }
        // Mid-`load` the graph in memory may be half built: keep the change pending until it is whole.
        guard !isLoadingGraph else { return }
        mirrorDirty = false
        guard let root = storeRoot else { return }
        guard let (snapshot, seq) = takeMirrorSnapshot(root: root) else { return }
        let queue = mirrorQueue, gate = mirrorGate
        let previous = mirrorWriteChain
        mirrorWriteChain = Task { [weak self] in
            await previous?.value
            let outcome: OrganizationMirrorFailure?? = await withCheckedContinuation { done in
                queue.async { done.resume(returning: gate.write(snapshot, seq: seq)) }
            }
            // A write skipped because a newer one already landed reports nothing; the newer did.
            if case .some(let failure) = outcome { self?.applyMirrorOutcome(failure, seq: seq) }
        }
    }

    private func takeMirrorSnapshot(root: URL) -> (MirrorSnapshot, Int)? {
        do {
            guard let publication else { throw OrganizationError.outsideOrganizationWrite }
            let lease = try acquireOrganizationLease(at: root)
            if !ownsPendingRecovery { try markPending(using: lease) }
            mirrorWriteSeq += 1
            mirrorWriteCount += 1
            return (MirrorSnapshot(folders: folders, memberships: memberships,
                                   assignments: assignments, lease: lease,
                                   publication: publication, agentVersion: agentVersion), mirrorWriteSeq)
        } catch {
            mirrorFailure = .writeFailed(detail: error.localizedDescription)
            releaseOrganizationLeaseIfIdle()
            onMirrorOutcome?()
            return nil
        }
    }

    private func applyMirrorOutcome(_ outcome: OrganizationMirrorFailure?, seq: Int) {
        guard seq > appliedMirrorSeq else { return }
        appliedMirrorSeq = seq
        mirrorFailure = outcome
        if outcome == nil {
            lastMirrorWriteLanded = Date()
            if let publication { knownMirrorRevisions.insert(publication.revision) }
        }
        releaseOrganizationLeaseIfIdle()
        onMirrorOutcome?()
    }

    /// Write anything pending now and wait until every write so far has finished and its outcome is on
    /// `mirrorFailure`. For a caller that must read the result, or must not race a later root change.
    /// A mutation that lands while this waits is written and waited for too.
    func flushPendingMirror() async {
        while isMirrorWritePending, !isLoadingGraph {
            cancelPendingDebounce()
            startMirrorWrite()
            guard let chain = mirrorWriteChain else { break }
            await chain.value
            if mirrorWriteChain == chain, !mirrorDirty, pendingDebounce == nil {
                mirrorWriteChain = nil
                break
            }
        }
    }

    /// The quit path: write the graph as it is now, synchronously, after any write already running, so
    /// the file the next launch inherits holds every committed change. That includes a snapshot already
    /// handed to a queued write: its task needs the main actor to run, and the main actor is blocked
    /// here until the process ends. A mirror known to be stale is retried too (W23.m10-fu). Bounded by
    /// one write in progress plus this one.
    func flushMirrorSynchronously() {
        cancelPendingDebounce()
        if isMirrorStale, didLoadGraph { mirrorDirty = true }
        let pending = mirrorDirty || appliedMirrorSeq < mirrorWriteSeq
        mirrorDirty = false
        guard pending, let root = storeRoot, !isLoadingGraph else {
            mirrorQueue.sync {}
            return
        }
        guard let (snapshot, seq) = takeMirrorSnapshot(root: root) else { return }
        let gate = mirrorGate
        if case .some(let failure) = mirrorQueue.sync(execute: { gate.write(snapshot, seq: seq) }) {
            applyMirrorOutcome(failure, seq: seq)
        }
    }
}

/// Lets a queued write stand down when a newer snapshot has already been written, so a synchronous
/// quit flush that overtakes queued writes is never renamed over by an older graph. Touched only on
/// `mirrorQueue`, which is serial, hence `@unchecked Sendable` (W49.notes-org-export-async).
private final class MirrorWriteGate: @unchecked Sendable {
    private var newestWritten = 0

    /// The write's outcome (`.some(nil)` on success), or `nil` when a newer snapshot already landed.
    func write(_ snapshot: MirrorSnapshot, seq: Int) -> OrganizationMirrorFailure?? {
        guard seq > newestWritten else { return nil }
        newestWritten = seq
        return .some(snapshot.write())
    }
}

/// All snapshots descended from one adopted graph share its publication base. The serial write
/// queue advances it with the digest of the bytes it actually wrote. A local recovery record lets a
/// relaunch tell an interrupted write from a different Mac's pending marker or mirror change.
private final class MirrorPublication: Sendable {
    struct Recovery {
        let revision: Data
        let isPending: Bool

        static func read(at url: URL) throws -> Self? {
            do {
                let bytes = try Data(contentsOf: url)
                guard let flag = bytes.first, flag <= 1, bytes.count == 1 || bytes.count == 33 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return Self(revision: Data(bytes.dropFirst()), isPending: flag == 1)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return nil
            }
        }
    }

    private let base: OSAllocatedUnfairLock<Data>
    private let recoveryURL: URL

    init(revision: Data, recoveryURL: URL) {
        base = OSAllocatedUnfairLock(initialState: revision)
        self.recoveryURL = recoveryURL
    }

    var revision: Data { base.withLock { $0 } }

    func recordRecoveryBase(isPending: Bool) throws {
        // One status byte followed by the SHA-256 digest, or no digest for a missing mirror.
        try (Data([isPending ? 1 : 0]) + revision).write(to: recoveryURL, options: .atomic)
    }

    func publish(_ graph: OrganizationFileGraph, using lease: OrganizationFile.Lease,
                 agentVersion: OrganizationFile.AgentVersion?) throws {
        let published = try lease.publishApp(graph, generation: agentVersion?.generation, replacing: revision)
        base.withLock { $0 = published }
        try recordRecoveryBase(isPending: true)
    }
}

/// One graph to write, captured on the main actor (W49.notes-org-export-async).
private struct MirrorSnapshot: Sendable {
    let folders: [VFolder]
    let memberships: [Membership]
    let assignments: [TemplateAssignment]
    // OrganizationStore owns the lease until it applies the result. Queued snapshots may
    // outlive a synchronous quit flush, and must not keep the library locked afterward.
    weak var lease: OrganizationFile.Lease?
    let publication: MirrorPublication
    let agentVersion: OrganizationFile.AgentVersion?

    /// Encode and write the snapshot; returns the failure to record, or `nil` on success.
    func write() -> OrganizationMirrorFailure? {
        do {
            guard let lease else { throw OrganizationError.outsideOrganizationWrite }
            try publication.publish((folders, memberships, assignments), using: lease, agentVersion: agentVersion)
            return nil
        } catch NoteStore.GuardedError.conflict {
            return .conflictingChanges
        } catch {
            NotesLog.organization.error("organization.json export failed: \(error.localizedDescription, privacy: .public)")
            return .writeFailed(detail: error.localizedDescription)
        }
    }
}
