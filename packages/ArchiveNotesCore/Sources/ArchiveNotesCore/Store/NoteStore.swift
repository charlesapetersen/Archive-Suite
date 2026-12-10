import Foundation
import ArchiveCore

/// Reference to a persisted note on disk (Sendable for cross-actor transport).
public struct ItemRef: Sendable {
    public let id: UUID
    public let url: URL
    public let mtime: Double
    /// In-process capture time for ordering index projections against deletions, independent of file mtime.
    let capturedAt = ContinuousClock.now
    /// Monotonic, NoteStore-local revision for this item's last save. Unlike a filesystem identifier,
    /// this changes even when a metadata-preserving replacement retains the same inode.
    public let revision: UInt64
    /// Captured immediately after a store write so a deferred tag projection can prove the file was not
    /// replaced by a later edit before it reaches the audited writer.
    public let identity: FileIdentity?

    public init(id: UUID, url: URL, mtime: Double, revision: UInt64 = 0, identity: FileIdentity? = nil) {
        self.id = id
        self.url = url
        self.mtime = mtime
        self.revision = revision
        self.identity = identity
    }

    static func modificationTime(at url: URL) -> Double? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
    }

    func matchesCurrentFile() -> Bool {
        guard Self.modificationTime(at: url) == mtime else { return false }
        guard let identity else { return true }
        return FileIdentity.capture(url).map(identity.matches) ?? false
    }
}

/// The outcome of one atomic item transaction (`NoteStore.withItem`/`withTemplate`): the item
/// exactly as it was written and its on-disk ref. Callers index/publish `item` rather than re-reading
/// the store, so what they show is what landed.
public struct ItemTransaction: Sendable {
    public let item: Item
    public let ref: ItemRef

    public init(item: Item, ref: ItemRef) {
        self.item = item
        self.ref = ref
    }
}

/// A note waiting in the store's Trash (W40.fix-notes-delete-undo).
public struct TrashedNote: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let title: String
    public let kind: Item.Kind
    public let deletedAt: Date
    /// The folders that held it when it was deleted; Put Back files it there again where they exist.
    public let formerFolderIds: [UUID]
}

/// The single persistence layer for Archive Notes' UUID-folder store.
///
/// Every note lives in `<root>/items/<uuid>/<Title>.md` with an optional `assets/` subfolder.
/// All filesystem mutation is confined to this actor (Swift 6 safe). The resolved `root` URL
/// must already have its security scope started by `RootFolderStore` before use.
///
/// **Delete contract:** `delete` moves the item dir to the store's `Trash/` (recoverable, Put Back). The
/// delete-last-membership guard (00-overview section 3.6) is enforced by the caller (W6 UI),
/// not here -- this is the low-level primitive that assumes the guard already passed.
public actor NoteStore {
    private static let copyTitleSuffix = " copy"
    private static let recoveredDraftTitleSuffix = " — Recovered draft"

    /// Each successful item/template content save advances its local revision.
    private var revisions: [UUID: UInt64] = [:]

    public enum StoreError: LocalizedError, Equatable, Sendable {
        case writeFailed(String)
        case notFound(UUID)
        case readFailed(String)
        case assetWriteFailed(String)
        case identityMismatch(container: UUID, markdown: UUID)

        public var errorDescription: String? {
            if case let .identityMismatch(container, markdown) = self {
                return "The note folder has ID \(container), but the Markdown has ID \(markdown)."
            }
            return nil
        }
    }

    private let root: URL

    #if DEBUG
    /// Test-only seam (S-168): a checked body save calls the hook at `stage` (after the baseline matched,
    /// before the last byte check, or after it and just before the swap), so a test can land an uncoordinated outside replacement there. It fires
    /// once unless `repeating`. Not compiled into Release.
    enum BodySaveTestStage: Sendable { case checked, publishing, swapping }
    private var bodySaveHookForTesting: (stage: BodySaveTestStage, repeating: Bool, run: @Sendable (URL) -> Void)?
    func setBodySaveHookForTesting(at stage: BodySaveTestStage, repeating: Bool = false,
                                   _ hook: @escaping @Sendable (URL) -> Void) {
        bodySaveHookForTesting = (stage, repeating, hook)
    }
    private func runBodySaveHook(_ stage: BodySaveTestStage, _ url: URL) {
        guard let hook = bodySaveHookForTesting, hook.stage == stage else { return }
        if !hook.repeating { bodySaveHookForTesting = nil }
        hook.run(url)
    }
    #endif

    public init(root: URL) {
        self.root = root
    }

    // MARK: - Directory URLs (pure, no I/O)

    /// The store's root URL. Immutable + `Sendable`, so it is safe to read synchronously off-actor —
    /// the @MainActor `ItemAssetStore` (W7-S5) reads it to derive `assets/` paths without an actor hop.
    public nonisolated var rootURL: URL { root }

    /// Pure path math for an item's dir / assets dir, exposed `nonisolated static` so the @MainActor
    /// `ItemAssetStore` can compute the *same* paths this actor writes to — keeping the on-disk layout a
    /// single source of truth (no divergence between the synchronous asset-name reservation and the
    /// actor's byte write).
    public nonisolated static func itemDir(root: URL, id: UUID) -> URL {
        root.appendingPathComponent("items", isDirectory: true)
            .appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    public nonisolated static func assetsDir(root: URL, id: UUID) -> URL {
        entryAssetsDir(itemDir(root: root, id: id))
    }

    private nonisolated static func entryAssetsDir(_ dir: URL) -> URL {
        dir.appendingPathComponent("assets", isDirectory: true)
    }

    public func itemDir(_ id: UUID) -> URL { Self.itemDir(root: root, id: id) }

    public func assetsDir(_ id: UUID) -> URL { Self.assetsDir(root: root, id: id) }

    /// Templates area (00-overview §3.7): `<root>/Templates/<uuid>/<Name>.md`, parallel to `items/`.
    /// Kept separate so templates never leak into the note list / All Notes count / FTS index.
    public func templatesDir() -> URL {
        root.appendingPathComponent("Templates", isDirectory: true)
    }

    public func templateDir(_ id: UUID) -> URL {
        templatesDir().appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    // MARK: - CRUD (notes — thin wrappers over the container-generic workers)

    public func create(_ item: Item) throws -> ItemRef { recordRevision(try createEntry(item, in: itemDir(item.id))) }
    public func load(_ id: UUID) throws -> Item { try loadEntry(id, in: itemDir(id)) }

    /// Whole-item overwrite. ⚠️ **W23.h2 — to EDIT an existing item, use `withItem` instead.** Pairing
    /// `load` with `save` re-opens the lost-update window this store now closes: the save writes the
    /// *whole* item, so it silently discards every field a concurrent edit changed in between. This
    /// primitive is for callers that already hold the authoritative item (tests, a full re-write).
    public func save(_ item: Item) throws -> ItemRef { recordRevision(try saveEntry(item, in: itemDir(item.id))) }

    /// Result of an editor save. A conflict never rewrites the original: its current body is returned
    /// and the complete in-app draft (including its assets) is durable in a separate UUID folder.
    public struct BodySave: Sendable {
        public let current: ItemTransaction
        public let recoveredDraft: ItemTransaction?

        public var body: String {
            BlockParser.serialize(leadingText: current.item.trailingBodyRaw, blocks: current.item.blocks)
        }
    }

    /// Compare the editor's own loaded/saved body inside the read→write boundary. File coordination
    /// extends the actor's serialization to cooperating external editors/sync clients. Metadata-only
    /// edits do not conflict. No suspension is allowed between the comparison and replacement.
    public func saveBody(_ markdown: String, basedOn expectedBody: String, for id: UUID) throws -> BodySave {
        try saveBody(markdown, basedOn: expectedBody, for: id, in: itemDir(id), recoveryDirectory: itemDir)
    }

    /// Templates use the same conflict check and keep their recovered drafts under Templates.
    public func saveTemplateBody(_ markdown: String, basedOn expectedBody: String, for id: UUID) throws -> BodySave {
        try saveBody(markdown, basedOn: expectedBody, for: id, in: templateDir(id), recoveryDirectory: templateDir)
    }

    private func saveBody(_ markdown: String, basedOn expectedBody: String, for id: UUID,
                          in dir: URL, recoveryDirectory: (UUID) -> URL) throws -> BodySave {
        try coordinateEntry(id, in: dir) { coordinatedURL in
            // S-168: an editor that does not coordinate can replace the file between the check and the
            // write, so the check is bound to the exact bytes it read and a late change is checked again.
            var url = coordinatedURL
            for _ in 0..<Self.bodySaveAttempts {
                let (current, verified) = try checkedEntryTransaction(id, at: url)
                let body = BlockParser.serialize(leadingText: current.item.trailingBodyRaw, blocks: current.item.blocks)
                // An identical already-landed body needs no replacement (or modified-time change).
                if body == markdown { return BodySave(current: current, recoveredDraft: nil) }

                var edited = current.item
                let parsed = BlockParser.parse(markdown)
                edited.trailingBodyRaw = parsed.leadingText
                edited.blocks = parsed.blocks
                edited.modified = Date()
                if body == expectedBody {
                    #if DEBUG
                    runBodySaveHook(.checked, url)
                    #endif
                    guard let ref = try publishBody(edited, over: verified, at: &url, in: dir) else { continue }
                    return BodySave(current: ItemTransaction(item: edited, ref: recordRevision(ref)), recoveredDraft: nil)
                }
                return try saveRecoveredDraft(edited, current: current, from: dir, recoveryDirectory: recoveryDirectory)
            }
            throw StoreError.writeFailed("The note kept changing outside Notes during the save. Your text is still in the editor; save again.")
        }
    }

    private static let bodySaveAttempts = 3

    private func saveRecoveredDraft(_ draft: Item, current: ItemTransaction, from dir: URL,
                                    recoveryDirectory: (UUID) -> URL) throws -> BodySave {
        var edited = draft
        edited.id = UUID()
        edited.title += Self.recoveredDraftTitleSuffix
        edited.created = edited.modified
        let draftDir = recoveryDirectory(edited.id)
        let fm = FileManager.default
        try fm.createDirectory(at: draftDir, withIntermediateDirectories: false)
        do {
            // Finish copying assets before publishing the recovered Markdown.
            let sourceAssets = Self.entryAssetsDir(dir)
            if fm.fileExists(atPath: sourceAssets.path) {
                try copyRecoveryAssets(from: sourceAssets, to: Self.entryAssetsDir(draftDir),
                                       itemRoot: dir.resolvingSymlinksInPath())
            }
            let ref = recordRevision(try createEntry(edited, in: draftDir))
            return BodySave(current: current, recoveredDraft: ItemTransaction(item: edited, ref: ref))
        } catch {
            try? fm.removeItem(at: draftDir)
            throw error
        }
    }

    /// Replace the note's Markdown with `item` only if the file still holds `verified`, the bytes the
    /// save checked (S-168). The swap keeps the file it replaced; if that is not `verified`, an outside
    /// version landed in between, so it is put back and nil asks the caller to check again. Nil is
    /// also returned, with nothing written, when the change shows before the swap. `url` follows a rename.
    private func publishBody(_ item: Item, over verified: Data, at url: inout URL, in dir: URL) throws -> ItemRef? {
        let fm = FileManager.default
        url = try renameToTitle(item, from: url, in: dir)
        let target = url
        #if DEBUG
        runBodySaveHook(.publishing, target)
        #endif
        guard fm.contents(atPath: target.path) == verified else { return nil }
        #if DEBUG
        runBodySaveHook(.swapping, target)
        #endif
        let ours = Data(FrontMatterCodec.encode(item).utf8)
        let replacementURL = dir.appendingPathComponent(".notes-replacement-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: replacementURL) }
        try ours.write(to: replacementURL)
        // The default replacement keeps the note file's Finder tags and color label (see `saveEntry`).
        let replacedName = ".notes-replaced-\(UUID().uuidString)"
        let replacedURL = dir.appendingPathComponent(replacedName)
        do {
            _ = try fm.replaceItemAt(target, withItemAt: replacementURL, backupItemName: replacedName,
                                     options: [.withoutDeletingBackupItem])
        } catch {
            // A backup left by a half-done swap may be the only copy of the version it replaced.
            if fm.fileExists(atPath: replacedURL.path) { throw Self.keptReplacedVersion(replacedName, error) }
            throw error
        }
        if fm.contents(atPath: replacedURL.path) == verified {
            try? fm.removeItem(at: replacedURL)
            let mtime = ItemRef.modificationTime(at: target) ?? Date().timeIntervalSinceReferenceDate
            return ItemRef(id: item.id, url: target, mtime: mtime, identity: FileIdentity.capture(target))
        }
        let displacedName = ".notes-replaced-\(UUID().uuidString)"
        let displacedURL = dir.appendingPathComponent(displacedName)
        do {
            _ = try fm.replaceItemAt(target, withItemAt: replacedURL, backupItemName: displacedName,
                                     options: [.withoutDeletingBackupItem])
        } catch {
            throw Self.keptReplacedVersion(replacedName, error)
        }
        guard fm.contents(atPath: displacedURL.path) == ours else {
            throw Self.keptReplacedVersion(displacedName, nil)
        }
        try? fm.removeItem(at: displacedURL)
        return nil
    }

    private static func keptReplacedVersion(_ name: String, _ error: Error?) -> StoreError {
        .writeFailed("The note changed outside Notes during the save. The version it replaced is kept as "
            + "the hidden file \(name) in the note's folder." + (error.map { " (\($0.localizedDescription))" } ?? ""))
    }

    /// Duplicate Note (W49.notes-polish-small): the note's fields and body under a fresh id, titled "<title> copy". Its
    /// `assets/` is copied before the copy's .md is written, as a recovered draft's is, so every relative image
    /// reference in the copy resolves in its own folder. The original is only read.
    public func duplicate(_ id: UUID) throws -> ItemTransaction {
        var copy = try load(id)
        copy.id = UUID()
        copy.title = Self.copyTitle(copy.title)
        copy.created = Date()
        copy.modified = copy.created
        let sourceAssets = assetsDir(id)
        try FileManager.default.createDirectory(at: itemDir(copy.id), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: sourceAssets.path) {
            try copyRecoveryAssets(from: sourceAssets, to: assetsDir(copy.id),
                                   itemRoot: itemDir(id).resolvingSymlinksInPath())
        }
        let ref = try create(copy)
        return ItemTransaction(item: copy, ref: ref)
    }

    public nonisolated static func copyTitle(_ title: String) -> String {
        (title.isEmpty ? "Untitled" : title) + copyTitleSuffix
    }

    /// Materialize contained symlinks: an absolute link back into the original item would otherwise
    /// stop resolving under the recovery item's containment boundary. Escaping links stay links (and
    /// stay blocked by AssetPathResolver); never follow one into the corpus or another item.
    private func copyRecoveryAssets(from source: URL, to destination: URL, itemRoot: URL,
                                    ancestors: Set<URL> = []) throws {
        let fm = FileManager.default
        let resolved = source.resolvingSymlinksInPath().standardizedFileURL
        let root = itemRoot.standardizedFileURL
        guard resolved == root || resolved.path.hasPrefix(root.path + "/") else {
            try fm.copyItem(at: source, to: destination)
            return
        }
        let values = try resolved.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else {
            try fm.copyItem(at: resolved, to: destination)
            return
        }
        guard !ancestors.contains(resolved) else {
            throw StoreError.assetWriteFailed("Cannot copy cyclic assets into a recovered draft")
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for child in try fm.contentsOfDirectory(at: resolved, includingPropertiesForKeys: nil) {
            try copyRecoveryAssets(from: child, to: destination.appendingPathComponent(child.lastPathComponent),
                                   itemRoot: root, ancestors: ancestors.union([resolved]))
        }
    }

    /// Move the item directory to the store's own Trash (`<root>/Trash/<uuid>/`), recording the
    /// folders it was filed in, so Notes can list it and put it back (W40.fix-notes-delete-undo).
    /// Never `removeItem`.
    ///
    /// Throws `StoreError.notFound` when the directory is **already** absent, and whatever the receipt
    /// write or move raised when the disk refused (full/read-only volume, no permission, a locked entry) — two
    /// outcomes a caller must not conflate, because only the second one leaves the note on disk. Ask
    /// `itemExists` rather than classifying the error (W23.m12).
    public func delete(_ id: UUID, formerFolders: [UUID] = []) throws {
        let dir = itemDir(id)
        guard FileManager.default.fileExists(atPath: dir.path) else { throw StoreError.notFound(id) }
        let fm = FileManager.default
        try fm.createDirectory(at: trashDir(), withIntermediateDirectories: true)
        let destination = trashedItemDir(id)
        // A second copy of the same id already in the Trash (only by hand or a sync tool: the moves are
        // atomic renames) goes on to the Finder's Trash, still recoverable there, so the move below
        // never has to choose between two copies.
        if fm.fileExists(atPath: destination.path) { try deleteEntry(id, in: destination) }
        let record = TrashRecord(deletedAt: Date(), folderIds: formerFolders)
        try coordinatedMove(dir, to: destination, deleting: true, receipt: JSONEncoder().encode(record))
    }

    /// Is this item's directory still on disk? Read-only ground truth, for a caller that has to
    /// decide whether a failed `delete` left the note behind (W23.m12): the note's index row may only
    /// be dropped once the note is genuinely gone, and the *fact* is more trustworthy than the error
    /// type — `trashItem` can fail for reasons that neither leave nor remove the directory reliably.
    public func itemExists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: itemDir(id).path)
    }

    // MARK: - Atomic edit transactions (W23.h2)
    //
    // `load` + `save` are two SEPARATE actor calls, so a caller that spells its edit out as
    // load → mutate → save has a suspension point in the middle: two tasks can both load the same
    // old item, apply different edits, and save in either order, and the later whole-item save
    // silently drops the other's body, metadata or source blocks. (Measured before the fix: 24
    // concurrent same-item appends left exactly ONE survivor.) `@MainActor` does not help — it is
    // reentrant at every `await`.
    //
    // `withItem` makes the TRANSACTION the unit of serialization: the whole read-modify-write runs
    // inside one actor-isolated call, and because `mutate` is **synchronous** there is no suspension
    // point between the read and the write — no other transaction can interleave. Prefer it over
    // `load` + `save` for every edit to an existing item; a bare `load`/`save` pair is now only for
    // read-only reads and whole-item replacements that do not depend on prior on-disk state.

    /// Atomically load → mutate → save one note. `mutate` sees the CURRENT on-disk item (never a
    /// caller's stale copy) and must be synchronous, which is what makes the transaction atomic —
    /// do the async part (asset copies, parsing, clock reads) *before* the call and capture the
    /// result. A throwing `mutate` aborts the transaction and leaves the `.md` untouched.
    public func withItem(_ id: UUID,
                  _ mutate: @Sendable (inout Item) throws -> Void) throws -> ItemTransaction {
        let directory = itemDir(id)
        return try coordinateEntry(id, in: directory) { _ in try withEntry(id, in: directory, mutate) }
    }

    /// `withItem` for a template (same atomicity, `Templates/<uuid>/` container).
    public func withTemplate(_ id: UUID,
                      _ mutate: @Sendable (inout Item) throws -> Void) throws -> ItemTransaction {
        let directory = templateDir(id)
        return try coordinateEntry(id, in: directory) { _ in try withEntry(id, in: directory, mutate) }
    }

    private func coordinateEntry<T>(_ id: UUID, in dir: URL, _ write: (URL) throws -> T) throws -> T {
        let url = try markdownCandidate(for: id, in: dir)
        return try coordinate(url, options: .forReplacing) { coordinated in
            guard coordinated.path == url.path, try markdownCandidate(for: id, in: dir).path == url.path else {
                throw StoreError.writeFailed("Markdown file moved during save")
            }
            return try write(url)
        }
    }

    /// The atomic load→mutate→save worker behind `withItem` / `withTemplate`. **Do not add an `await`
    /// to this function** — its atomicity IS the absence of a suspension point between the read and the
    /// write, so one `await` here silently re-opens W23.h2 with no test failing anywhere obvious.
    private func withEntry(_ id: UUID, in dir: URL,
                           _ mutate: (inout Item) throws -> Void) throws -> ItemTransaction {
        var item = try loadEntry(id, in: dir)
        try mutate(&item)
        guard item.id == id else { throw StoreError.identityMismatch(container: id, markdown: item.id) }
        let ref = recordRevision(try saveEntry(item, in: dir))
        return ItemTransaction(item: item, ref: ref)
    }

    public func allItemIDs() -> [UUID] {
        let itemsDir = root.appendingPathComponent("items", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: itemsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries.compactMap { UUID(uuidString: $0.lastPathComponent) }
    }

    public func mdURL(for id: UUID) throws -> URL {
        let url = try markdownCandidate(for: id, in: itemDir(id))
        _ = try Self.loadMarkdown(for: id, at: url)
        return url
    }

    /// Read the current authoritative item and the identity/mtime of the same on-disk revision. This
    /// is used after an optimistic metadata projection loses its identity check: callers must not put
    /// the older transaction into the disposable index and briefly show stale metadata in the UI.
    public func currentItemTransaction(_ id: UUID) throws -> ItemTransaction {
        try currentEntryTransaction(id, at: markdownCandidate(for: id, in: itemDir(id)))
    }

    private func currentEntryTransaction(_ id: UUID, at url: URL) throws -> ItemTransaction {
        try checkedEntryTransaction(id, at: url).0
    }

    /// The transaction and the exact bytes it was decoded from. The identity is captured first, so an
    /// outside replacement in between pairs newer bytes with an older identity and fails safe.
    private func checkedEntryTransaction(_ id: UUID, at url: URL) throws -> (ItemTransaction, Data) {
        let mtime = ItemRef.modificationTime(at: url) ?? Date().timeIntervalSinceReferenceDate
        let ref = ItemRef(id: id, url: url, mtime: mtime,
                          revision: revisions[id] ?? 0, identity: FileIdentity.capture(url))
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw StoreError.readFailed("Cannot read \(url.lastPathComponent)")
        }
        let item = try Self.decodeMarkdown(for: id, data: data, name: url.lastPathComponent)
        return (ItemTransaction(item: item, ref: ref), data)
    }

    /// Candidate URLs and mtimes for an index build. Leave the Markdown ID check to row extraction
    /// so an incremental pass can skip reading unchanged files. Callers that need the note use
    /// `load` or `mdURL` to verify its identity.
    public func allItemRefs() -> [ItemRef] {
        var refs: [ItemRef] = []
        for id in allItemIDs() {
            guard let url = try? markdownCandidate(for: id, in: itemDir(id)) else { continue }
            let mtime = ItemRef.modificationTime(at: url) ?? 0
            refs.append(ItemRef(id: id, url: url, mtime: mtime))
        }
        return refs
    }

    /// Every on-disk item that parses, as a list summary — the note list's source while the index is
    /// unavailable (W40.fix-notes-index-failure-empty). Reads each `.md`; an unreadable one is skipped,
    /// as the indexer skips it.
    public func allItemSummaries() -> [ItemSummary] {
        allItemRefs().compactMap { ref in
            (try? Self.loadMarkdown(for: ref.id, at: ref.url)).map { ItemSummary(item: $0, mtime: ref.mtime) }
        }
    }

    // MARK: - Trash (W40.fix-notes-delete-undo)
    //
    // A deleted note waits in `<root>/Trash/<uuid>/`, beside `items/`, with a small record of when it
    // was deleted and which folders held it. Put Back moves it home; Empty Trash sends it on to the
    // Finder's Trash, so even an emptied note stays recoverable there.

    static let trashRecordName = ".archivenotes-trash.json"

    struct TrashRecord: Codable {
        let deletedAt: Date
        let folderIds: [UUID]
    }

    public func trashDir() -> URL { root.appendingPathComponent("Trash", isDirectory: true) }

    public func trashedItemDir(_ id: UUID) -> URL {
        trashDir().appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    /// Every note in the Trash, newest deletion first.
    public func trashedNotes() -> [TrashedNote] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(
            at: trashDir(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [TrashedNote] = []
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue }
            // An entry whose note no longer parses is still listed, so it can be put back or emptied.
            let item = try? loadEntry(id, in: dir)
            let record = trashRecord(in: dir)
            let fallbackDate = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate]
                as? Date) ?? Date.distantPast
            result.append(TrashedNote(id: id, title: item?.title ?? "Unreadable note", kind: item?.kind ?? .note,
                                      deletedAt: record?.deletedAt ?? fallbackDate,
                                      formerFolderIds: record?.folderIds ?? []))
        }
        return result.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// Move a trashed note back to `items/` and return the folders it was filed in. Refuses (and
    /// moves nothing) when a note of that id is already home, so a put-back never overwrites a note.
    /// A home folder with no note in it (an asset write that landed after the delete recreated
    /// `items/<uuid>/assets/`) is not a note: it goes to the Finder's Trash first, so it cannot block
    /// the put-back for good.
    public func putBack(_ id: UUID) throws -> [UUID] {
        try putBackReportingPlacements(id) ?? []
    }

    /// Move the note home, then project its current Markdown into the cache. A move failure throws.
    /// A projection failure leaves the note home and returns the receipt so callers can restore its
    /// folders and tell the user to retry indexing from disk.
    public func putBack(_ id: UUID, updating index: NotesIndex?) async throws
        -> (formerFolders: [UUID]?, indexError: (any Error)?) {
        let folders = try putBackReportingPlacements(id)
        guard let index else { return (folders, nil) }
        do {
            let tx = try currentItemTransaction(id)
            try await index.upsertBatch([NoteIndexRow(item: tx.item, ref: tx.ref)])
            return (folders, nil)
        } catch {
            return (folders, error)
        }
    }

    /// A nil result means the note came home with a missing or unreadable receipt. An empty array
    /// is a valid receipt for a note that had no folders.
    public func putBackReportingPlacements(_ id: UUID) throws -> [UUID]? {
        let source = trashedItemDir(id)
        guard FileManager.default.fileExists(atPath: source.path) else { throw StoreError.notFound(id) }
        let destination = itemDir(id)
        if FileManager.default.fileExists(atPath: destination.path) {
            guard !Self.holdsNote(destination) else {
                throw StoreError.writeFailed("A note with this id is already in the library")
            }
            try deleteEntry(id, in: destination)
        }
        let record = trashRecord(in: source)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try coordinatedMove(source, to: destination, deleting: false)
        let receiptURL = destination.appendingPathComponent(Self.trashRecordName)
        if let record {
            try? FileManager.default.removeItem(at: receiptURL)
            return record.folderIds
        }
        // Preserve any unreadable receipt while freeing the reserved name for a later delete.
        let recoveryURL = destination.appendingPathComponent(".archivenotes-trash-recovery-\(UUID().uuidString)")
        try? FileManager.default.moveItem(at: receiptURL, to: recoveryURL)
        return nil
    }

    /// Send a trashed note on to the Finder's Trash (still recoverable there). Never `removeItem`.
    public func emptyFromTrash(_ id: UUID) throws { try deleteEntry(id, in: trashedItemDir(id)) }

    /// Does this directory hold a note's `.md`, at any depth? Conservative: anything unreadable counts
    /// as a note, so a stray is only ever cleared when it provably holds none.
    private static func holdsNote(_ dir: URL) -> Bool {
        final class Flag: @unchecked Sendable { var failed = false }
        let flag = Flag()
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                          errorHandler: { _, _ in flag.failed = true; return false })
        else { return true }
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" { return true }
        return flag.failed
    }

    public func isTrashed(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: trashedItemDir(id).path) }

    private func trashRecord(in dir: URL) -> TrashRecord? {
        let url = dir.appendingPathComponent(Self.trashRecordName)
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TrashRecord.self, from: data)
    }

    /// A coordinated directory move. A delete coordinates the source `.forDeleting`, as `deleteEntry`
    /// does, so a presenter that refuses the deletion still keeps the note where it is (W9.d12c); a
    /// put-back coordinates `.forMoving`. Presenters are told of the move either way.
    private func coordinatedMove(_ source: URL, to destination: URL, deleting: Bool, receipt: Data? = nil) throws {
        var coordinationError: NSError?
        var moveError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: source, options: deleting ? .forDeleting : .forMoving,
            writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { from, to in
            let receiptURL = from.appendingPathComponent(Self.trashRecordName)
            do {
                // The receipt travels with the note. A refused write leaves the live directory in place.
                if let receipt { try receipt.write(to: receiptURL, options: .atomic) }
                coordinator.item(at: from, willMoveTo: to)
                do { try FileManager.default.moveItem(at: from, to: to) }
                catch {
                    if receipt != nil { try? FileManager.default.removeItem(at: receiptURL) }
                    throw error
                }
                coordinator.item(at: from, didMoveTo: to)
            } catch { moveError = error }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
    }

    // MARK: - CRUD (templates — same primitives, stored under Templates/)

    public func createTemplate(_ item: Item) throws -> ItemRef {
        recordRevision(try createEntry(item, in: templateDir(item.id)))
    }
    public func loadTemplate(_ id: UUID) throws -> Item { try loadEntry(id, in: templateDir(id)) }
    /// Whole-template overwrite — see `save`'s warning; to EDIT a template use `withTemplate`.
    public func saveTemplate(_ item: Item) throws -> ItemRef {
        recordRevision(try saveEntry(item, in: templateDir(item.id)))
    }

    /// Move the template directory to the Trash (recoverable). Never `removeItem`.
    public func deleteTemplate(_ id: UUID) throws { try deleteEntry(id, in: templateDir(id)) }

    /// Every template on disk, projected to `Template` (id / name=title / kind) by decoding each
    /// `Templates/<uuid>/<Name>.md`. Unreadable entries are skipped (best-effort listing). Sorted by
    /// localized name for stable menu/list order.
    public func allTemplates() -> [Template] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(
            at: templatesDir(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [Template] = []
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent),
                  let item = try? loadEntry(id, in: dir) else { continue }
            result.append(Template(item))
        }
        return result.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - Container-generic workers (shared by notes + templates)

    private func recordRevision(_ ref: ItemRef) -> ItemRef {
        let revision = (revisions[ref.id] ?? 0) &+ 1
        revisions[ref.id] = revision
        return ItemRef(id: ref.id, url: ref.url, mtime: ref.mtime,
                       revision: revision, identity: ref.identity)
    }

    private func createEntry(_ item: Item, in dir: URL) throws -> ItemRef {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: Self.entryAssetsDir(dir), withIntermediateDirectories: true)

        let filename = Self.sanitizedTitle(item.title) + ".md"
        let fileURL = dir.appendingPathComponent(filename)

        let text = FrontMatterCodec.encode(item)
        try Data(text.utf8).write(to: fileURL, options: [.atomic])

        let mtime = ItemRef.modificationTime(at: fileURL) ?? Date().timeIntervalSinceReferenceDate
        return ItemRef(id: item.id, url: fileURL, mtime: mtime, identity: FileIdentity.capture(fileURL))
    }

    private func loadEntry(_ id: UUID, in dir: URL) throws -> Item {
        try Self.loadMarkdown(for: id, at: markdownCandidate(for: id, in: dir))
    }

    /// Decode a Markdown occurrence only under its container's UUID.
    static func loadMarkdown(for id: UUID, at url: URL) throws -> Item {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw StoreError.readFailed("Cannot read \(url.lastPathComponent)")
        }
        return try decodeMarkdown(for: id, data: data, name: url.lastPathComponent)
    }

    private static func decodeMarkdown(for id: UUID, data: Data, name: String) throws -> Item {
        guard let text = String(data: data, encoding: .utf8) else {
            throw StoreError.readFailed("Cannot read \(name)")
        }
        let item: Item
        do {
            item = try FrontMatterCodec.decode(text)
        } catch {
            throw StoreError.readFailed("Parse failed for \(id): \(error)")
        }
        guard item.id == id else { throw StoreError.identityMismatch(container: id, markdown: item.id) }
        return item
    }

    private func saveEntry(_ item: Item, in dir: URL) throws -> ItemRef {
        let fm = FileManager.default

        guard fm.fileExists(atPath: dir.path) else {
            throw StoreError.notFound(item.id)
        }

        let currentURL = try markdownCandidate(for: item.id, in: dir)
        _ = try Self.loadMarkdown(for: item.id, at: currentURL)
        let targetURL = try renameToTitle(item, from: currentURL, in: dir)

        // Replace content atomically while retaining the existing file metadata. Finder tags and the
        // color label belong to this note file, not its YAML bytes; `Data.write(.atomic)` alone swaps
        // in a new inode and silently drops those xattrs. FileManager's default replacement
        // preserves the destination file metadata.
        let text = FrontMatterCodec.encode(item)
        let replacementURL = dir.appendingPathComponent(".notes-replacement-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: replacementURL) }
        try Data(text.utf8).write(to: replacementURL)
        _ = try fm.replaceItemAt(targetURL, withItemAt: replacementURL, backupItemName: nil, options: [])

        let mtime = ItemRef.modificationTime(at: targetURL) ?? Date().timeIntervalSinceReferenceDate
        return ItemRef(id: item.id, url: targetURL, mtime: mtime, identity: FileIdentity.capture(targetURL))
    }

    /// Rename the Markdown if the title changed (the filename is a projection of the title).
    private func renameToTitle(_ item: Item, from currentURL: URL, in dir: URL) throws -> URL {
        let newFilename = Self.sanitizedTitle(item.title) + ".md"
        guard currentURL.lastPathComponent != newFilename else { return currentURL }
        // Component-boundary guard: both URLs must be under this entry's dir.
        precondition(currentURL.deletingLastPathComponent().standardizedFileURL ==
                     dir.standardizedFileURL,
                     "NoteStore: source URL escapes entry dir")
        var targetURL = dir.appendingPathComponent(newFilename)
        // Disambiguate intra-dir collision (defensive; one .md per dir by construction).
        if FileManager.default.fileExists(atPath: targetURL.path) {
            targetURL = Self.disambiguate(targetURL, in: dir)
        }
        try FileManager.default.moveItem(at: currentURL, to: targetURL)
        return targetURL
    }

    private func deleteEntry(_ id: UUID, in dir: URL) throws {
        guard FileManager.default.fileExists(atPath: dir.path) else {
            throw StoreError.notFound(id)
        }
        var coordinationError: NSError?
        var trashError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: dir, options: .forDeleting,
                                                       error: &coordinationError) { coordinatedURL in
            do {
                var resultURL: NSURL?
                try FileManager.default.trashItem(at: coordinatedURL, resultingItemURL: &resultURL)
            } catch { trashError = error }
        }
        if let coordinationError { throw coordinationError }
        if let trashError { throw trashError }
    }

    private func markdownCandidate(for id: UUID, in dir: URL) throws -> URL {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else {
            throw StoreError.notFound(id)
        }

        let mdFiles = entries.filter { $0.pathExtension == "md" }
        guard let first = mdFiles.first else {
            throw StoreError.notFound(id)
        }
        if mdFiles.count == 1 { return first }

        // Prefer the file whose Markdown ID matches, even if another file shares the title stem.
        for url in mdFiles {
            if (try? Self.loadMarkdown(for: id, at: url)) != nil {
                return url
            }
        }
        // The reader can report a specific error for the candidate. It must validate before use.
        return mdFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first!
    }

    // MARK: - Assets

    public func importAsset(_ data: Data, preferredName: String, into id: UUID) throws -> String {
        let dir = assetsDir(id)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var targetURL = dir.appendingPathComponent(preferredName)
        if fm.fileExists(atPath: targetURL.path) {
            targetURL = Self.disambiguateAsset(preferredName, in: dir)
        }

        do {
            try data.write(to: targetURL, options: [.atomic])
        } catch {
            throw StoreError.assetWriteFailed(error.localizedDescription)
        }
        return "assets/\(targetURL.lastPathComponent)"
    }

    /// W7-S5 — write pre-named inline-image bytes into `id`'s `assets/<name>`, **without**
    /// re-disambiguating. The @MainActor `ItemAssetStore` is the single arbiter of asset names: it
    /// reserves a unique `name` synchronously and hands the editor the matching `assets/<name>` markdown
    /// reference, then calls this to persist the bytes at exactly that name. Contrast `importAsset`,
    /// which disambiguates itself and is used where the caller does *not* pre-commit a name. Guarantees:
    ///  - **Never overwrite** (no data loss): if `name` already exists, throws — a dangling reference
    ///    renders as a missing-asset placeholder, never a silent byte replacement.
    ///  - **Component boundary:** `name` must be a single path component, so a crafted name can't escape
    ///    the item's `assets/` dir.
    public func writeReservedAsset(_ data: Data, name: String, into id: UUID) throws {
        guard !name.isEmpty, !name.contains("/"), name != "..", name != "." else {
            throw StoreError.assetWriteFailed("unsafe asset name: \(name)")
        }
        let dir = assetsDir(id)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let target = dir.appendingPathComponent(name)
        // Defense in depth: the resolved parent must be exactly the assets dir (matches `saveEntry`).
        precondition(target.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL,
                     "NoteStore.writeReservedAsset: name escapes assets dir")
        guard !fm.fileExists(atPath: target.path) else {
            throw StoreError.assetWriteFailed("asset already exists: \(name)")
        }
        do {
            try data.write(to: target, options: [.atomic])
        } catch {
            throw StoreError.assetWriteFailed(error.localizedDescription)
        }
    }

    // MARK: - Filename sanitization

    public static func sanitizedTitle(_ title: String) -> String {
        var s = title
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")

        // Trim leading/trailing whitespace and dots.
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))

        // Keep the stem within 200 UTF-8 bytes, leaving room for .md and a numeric collision suffix.
        let maxBytes = 200
        if s.utf8.count > maxBytes {
            let suffix = [recoveredDraftTitleSuffix, copyTitleSuffix].first { s.hasSuffix($0) } ?? ""
            var remaining = maxBytes - suffix.utf8.count
            let prefix = s.dropLast(suffix.count).prefix { character in
                remaining -= String(character).utf8.count
                return remaining >= 0
            }.trimmingCharacters(in: .whitespaces)
            return (prefix.isEmpty ? "Untitled" : prefix) + suffix
        }

        return s.isEmpty ? "Untitled" : s
    }

    // MARK: - Disambiguation helpers

    private static func disambiguate(_ url: URL, in dir: URL) -> URL {
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let fm = FileManager.default
        var n = 2
        while true {
            let candidate = dir.appendingPathComponent("\(stem) (\(n)).\(ext)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    private static func disambiguateAsset(_ name: String, in dir: URL) -> URL {
        let nsName = name as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        let fm = FileManager.default
        var n = 1
        while true {
            let candidate: URL
            if ext.isEmpty {
                candidate = dir.appendingPathComponent("\(stem)-\(n)")
            } else {
                candidate = dir.appendingPathComponent("\(stem)-\(n).\(ext)")
            }
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
