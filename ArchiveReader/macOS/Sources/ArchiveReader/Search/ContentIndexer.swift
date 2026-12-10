import Foundation
import Combine
import ArchiveCore

/// Drives the background content-indexing of the library into `ContentIndex`, and answers full-text
/// queries. Indexing runs off the main actor (detached); @Published progress drives the UI.
@MainActor
final class ContentIndexer: ObservableObject {
    /// (done, total) while indexing; nil when idle.
    @Published private(set) var progress: (done: Int, total: Int)?

    /// Advances after a batch is committed, so health can read new results before the pass ends.
    /// Extraction progress alone isn't enough: it is published more often than rows are written.
    @Published private(set) var contentRevision = 0

    /// Why the content index is degraded, when it is (`nil` = healthy).
    ///
    /// The index is a disposable cache, so a failure here is never data loss — but without this it
    /// was a silent lie (W23.m9): a failed `open()` or a failed batch write was swallowed by `try?`,
    /// the pass then finished like any other, and the status bar went idle over an empty index. An
    /// empty search result is indistinguishable from "no matches", and an empty format-health count
    /// reads as "nothing needs attention".
    enum Failure: Equatable, Sendable {
        /// The index could not be opened, or a search could not be read from it (S-149) — results can't be trusted.
        case unavailable(detail: String)
        /// The pass ran, but `rows` cache rows could not be updated or removed — results are incomplete.
        case incomplete(rows: Int)

        /// One line for the status bar.
        var message: String {
            switch self {
            case .unavailable:       return "Search index unavailable"
            case .incomplete(let n): return "Search index incomplete — \(n) file\(n == 1 ? "" : "s") missing"
            }
        }

        /// The longer explanation, for the status bar's tooltip.
        var detail: String {
            switch self {
            case .unavailable(let d):
                return "Full-text search and format health can't be read from the index (\(d)). "
                     + "The index is a rebuildable cache — tags and files are unaffected."
            case .incomplete(let n):
                return "\(n) file\(n == 1 ? "" : "s") couldn't be updated in the index, so search may "
                     + "miss \(n == 1 ? "it" : "them"). The next indexing pass retries."
            }
        }
    }

    /// Published so the status bar can show a degraded index instead of an idle one.
    @Published private(set) var failure: Failure?
    /// Search reads that failed after the index opened, by table and expression (S-149). Each stays reported until the
    /// same read succeeds, or the index is replaced; opening again or a finished pass does not clear it.
    private var failedSearchReads: [ContentIndex.SearchRead: String] = [:]
    /// What the status bar showed before the first failed read (a pass's `incomplete`), shown again once they clear.
    private var failureBeforeSearchReads: Failure?

    var grantedRootPath: String?
    private var index: ContentIndex
    private(set) var rootCacheScope: ReaderRootCacheScope?
    private var previousClose: Task<Void, Never>?
    private let indexURL: URL
    private let scopesRootCaches: Bool
    /// Handle to the running detached pass so a scope change can cancel it (otherwise the stale pass
    /// holds the slot forever — its `Task.isCancelled` check was dead code without this).
    private var task: Task<Void, Never>?
    /// A newer file set requested while a pass was running. Coalesced (newest wins) and launched when
    /// the current pass finishes, so a live/incremental discovery update (an FSEvents re-inspection or a
    /// revalidation pass) is never silently dropped.
    private var pending: [ArchiveFile]?
    /// Epoch token: each launch/cancel bumps it so a superseded pass's async progress/finish callbacks
    /// can't clobber the current pass's state (same pattern as NavigationModel.ftsGeneration).
    private var generation = 0
    /// Kept below the dataless policy wrapper so tests can spy on the exact would-open-PDF boundary.
    private let extractPDF: @Sendable (URL) -> ExtractedContent?
#if DEBUG
    /// Deterministic completion seam for async driver tests; not part of user-visible state.
    private(set) var completedPassesForTesting = 0
    /// No pass running and none queued.
    var isIdleForTesting: Bool { task == nil && pending == nil }

    /// Close a scratch index before its test directory is reclaimed. Production owns its cache for the
    /// process lifetime; tests deliberately use short-lived directories and must not unlink an open WAL.
    func closeForTesting() async {
        let running = task
        index.retire()
        startIndexing([])
        resetPruneState()
        await running?.value
        await previousClose?.value
        await index.close()
    }
#endif

    /// Point the driver at a specific index file. The app path uses `init()`; tests pass a scratch
    /// (or deliberately corrupt) URL so the `Failure` paths are exercisable headlessly.
    init(url: URL, scopesRootCaches: Bool = true) {
        indexURL = url
        self.scopesRootCaches = scopesRootCaches
        index = ContentIndex(url: url)
        extractPDF = PDFTextExtractor.extract
    }

    /// Test-only shape: inject at the PDF-open boundary while retaining the production dataless
    /// filter and thread-scoped no-materialisation policy around every invocation.
    init(url: URL, extractPDFForTesting: @escaping @Sendable (URL) -> ExtractedContent?) {
        indexURL = url
        scopesRootCaches = true
        index = ContentIndex(url: url)
        extractPDF = extractPDFForTesting
    }

    convenience init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ArchiveReader", isDirectory: true)
        let regularIndex = dir.appendingPathComponent("content-index-v2.sqlite3")
        var indexURL = regularIndex
#if DEBUG
        // Fixture UITests may point the rebuildable cache into their verified scratch root so they
        // can corrupt and repair it without touching the app's own content index.
        let defaults = UserDefaults.standard
        if let fixturePath = defaults.string(forKey: "ARUITestRootPath"), !fixturePath.isEmpty,
           let indexPath = defaults.string(forKey: "ARUITestContentIndexPath"), !indexPath.isEmpty {
            let root = URL(fileURLWithPath: fixturePath).standardizedFileURL
            let expected = root.appendingPathComponent("content-index-v2.sqlite3").standardizedFileURL
            let requested = URL(fileURLWithPath: indexPath).standardizedFileURL
            if requested == expected, Self.isGeneratedReaderFixture(root) {
                indexURL = requested
            }
        }
#endif
        // v2: the schema gained non-standard-PDF columns (page_count/has_text/readable). Because
        // unchanged files won't re-index into an old DB, bumping the *filename* makes the new schema a
        // clean full re-index — safe, since the index is an explicitly disposable/rebuildable cache.
        // (The stale content-index.sqlite3 is left in place: the write-surface lint bans file-delete
        // APIs app-wide, and the orphan is a rebuildable cache the user can clear.)
        self.init(url: indexURL, scopesRootCaches: indexURL == regularIndex)
    }

#if DEBUG
    /// The only test root allowed to redirect the index write path is the generated scratch fixture.
    /// Keep the DEBUG launch override fail-closed so a malformed test invocation cannot write beside
    /// an arbitrary archive selected with `ARUITestRootPath`.
    private static func isGeneratedReaderFixture(_ root: URL) -> Bool {
        guard let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true,
              let marker = try? Data(contentsOf: root.appendingPathComponent(".archive-suite-root.json")) else {
            return false
        }
        let expected = Data((#"{"guid":"a4f1c2d8-0e3b-4a71-9c55-6d8e1f2a3b40","name":"AR-GUI-Fixture","kind":"reader","createdAt":"2026-07-30T00:00:00Z"}"# + "\n").utf8)
        return marker == expected
    }
#endif

    /// Switch the SQL path mapping before discovery can publish rows from the newly resolved grant.
    /// A moved root opens the same database with a new prefix. Closing the preceding actor first
    /// prevents a suspended old-path operation from racing the new connection to that database.
    func setRootCache(_ newScope: ReaderRootCacheScope?) {
        guard scopesRootCaches, rootCacheScope != newScope else { return }
        let old = index
        old.retire()
        let preceding = previousClose
        let close = Task {
            await preceding?.value
            await old.close()
        }
        let url = newScope.map {
            indexURL.deletingLastPathComponent().appendingPathComponent("ContentIndexes", isDirectory: true)
                .appendingPathComponent($0.key + ".sqlite3")
        } ?? indexURL
        previousClose = close
        rootCacheScope = newScope
        index = ContentIndex(url: url, scope: newScope, waitForPrevious: close)
        startIndexing([])
        resetPruneState()
        failedSearchReads = [:]
        failureBeforeSearchReads = nil
        setFailure(nil)
    }

    /// Incrementally index the given files (skips unchanged content after a successful PDF open).
    ///
    /// - An **empty** set means the library was cleared (a scope change, or no tagged files): cancel any
    ///   in-flight pass and drop queued work so a stale-scope pass can't starve the new scope. The next
    ///   non-empty call (the new scope's `DidFinishGathering`) starts a fresh pass promptly.
    /// - If a pass is **already running**, the request is *coalesced* into `pending` (newest wins) and
    ///   launched on completion. The follow-up pass skips unchanged, readable files, so a tag-only
    ///   update (mark Read, edit tags) does not repeat successful extractions.
    /// W44.reocr-reader: drop the rows of files whose contents an Improve OCR receipt says were replaced, keeping
    /// their dates, so the next pass extracts them again (a replacement that kept the inode and size too would
    /// otherwise pass the stamp check, W44.reocr-reader-freshness). The rows are a
    /// disposable cache; the files are untouched. False when the index could not be changed.
    func forget(_ paths: [String], in root: LibraryIndexPath) async -> Bool {
        guard !paths.isEmpty else { return true }
        let index = self.index
        let scope = rootCacheScope
        guard grantedRootPath.map(LibraryIndexPath.init) == root,
              paths.allSatisfy({ ReaderArchiveLayout.isContained(path: $0, underRootPath: root.value) }),
              scope.map({ scope in paths.allSatisfy { scope.relativePath($0) != nil } }) != false else { return false }
        // A pass already extracting could commit pre-replacement text with the same stamp. Let it finish
        // before deleting its row so the re-index queued after this call always sees the invalidation.
        await task?.value
        guard index === self.index, grantedRootPath.map(LibraryIndexPath.init) == root else { return false }
        do {
            try await index.open()
            try await index.deletePaths(paths)
            return index === self.index && grantedRootPath.map(LibraryIndexPath.init) == root
        } catch { return false }
    }

    func startIndexing(_ files: [ArchiveFile]) {
        if !files.isEmpty { snapshotFence.record(files) }
        ReaderStages.measure("indexer.startIndexing") { startIndexingStage(files) }
    }

    private func startIndexingStage(_ files: [ArchiveFile]) {
        guard !files.isEmpty else {
            generation += 1                 // invalidate any in-flight pass's callbacks
            task?.cancel(); task = nil; pending = nil; progress = nil
            return
        }
        if task != nil { pending = files; return }
        launch(files)
    }

    private func launch(_ rows: [ArchiveFile]) {
        let rootPath = grantedRootPath
        generation += 1
        let gen = generation
        let idx = index
        let extractPDF = extractPDF
        let userFieldEdits = userFieldEdits
        // Reserve cores for the main thread + system: at least 1 worker, leave 2 cores free.
        let workers = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
        task = Task.detached(priority: .utility) { [weak self] in
            do {
                try await idx.open()
            } catch {
                // Nothing is writable, so extracting every PDF in the library would only throw the
                // results away one batch at a time. Report the failure and stop (W23.m9).
                await self?.finish(gen, .couldNotOpen(Self.detail(error)))
                return
            }
            guard !Task.isCancelled else { return }
            // Read the stored files in one query to partition work without per-file actor round-trips.
            let existing = await idx.existingFiles()
            let previouslyCatalogue = await idx.existingCataloguePaths()
            // Old warm snapshots can contain file symlinks. Verify physical provenance
            // before the index reads the PDF or any neighboring item-fields file.
            let files = CorpusWalker.withDatalessMaterializationDisabled {
                guard let rootPath else { return rows }
                return rows.filter { Self.isPhysicallyInside($0.url, rootPath: rootPath) }
            }
            let datalessPaths = files.filter(\.isDataless).map(\.path)
            var cacheRowsDropped = 0
            if !datalessPaths.isEmpty {
                // Never let PDFDocument materialise a cloud placeholder. If a previously-local file
                // became dataless, remove only its disposable content row so stale OCR text cannot
                // masquerade as a current searchable result.
                do {
                    try await idx.deletePaths(datalessPaths)
                    await self?.didCommit(gen)
                }
                catch { cacheRowsDropped = datalessPaths.count }
            }
            let legacyFiles = files.filter { !$0.isCatalogue }
            let catalogueDocuments = Self.catalogueDocuments(of: files)
            let adopting = Set(catalogueDocuments.keys.filter {
                existing[$0.string] != nil && !previouslyCatalogue.contains($0)
            })
            let legacyPaths = Set(legacyFiles.map { UTF8Key($0.path) })
            do {
                if try await idx.syncCatalogue(catalogueDocuments, adopting: adopting,
                                               returningToLegacy: legacyPaths) > 0 {
                    await self?.didCommit(gen)
                }
            } catch {
                guard !Task.isCancelled else { return }
                // Canonical facts are a separate cache operation even for files with current OCR text.
                cacheRowsDropped += catalogueDocuments.count + previouslyCatalogue.intersection(legacyPaths).count
            }

            // W49.reader-item-fields-search: the user's corrections beside the files, read fresh each pass. A
            // file whose text is current gets them here; one extracted below takes them with its row.
            // S-151: a correction saved after this read is synced on its own and can land first, before this
            // pass writes the row (an existing row is overwritten; a new one did not exist to update). So
            // the count of syncs is noted before the read, and once it moves, each write below is followed by
            // the files' corrections read again.
            let editsAtRead = userFieldEdits.count
            let userFields = Self.userFields(of: legacyFiles)
            if let changed = try? await idx.setUserFields(Self.userFieldChanges(
                stored: await idx.storedUserFields(), current: userFields, among: legacyFiles)), changed > 0 {
                await self?.didCommit(gen)
            }
            if userFieldEdits.count != editsAtRead, await Self.resyncUserFields(legacyFiles, idx, edits: userFieldEdits) {
                await self?.didCommit(gen)
            }

            let work = files.filter { f in
                guard !f.isDataless else { return false }
                // PDFKit can fail temporarily without a stamp change. The unreadable row still
                // reports format health, and the next pass tries the open again.
                guard let stored = existing[f.path], stored.readable else { return true }
                return stored.stamp != Self.stamp(f) || (!f.isCatalogue && previouslyCatalogue.contains(UTF8Key(f.path)))
            }
            var workByPath: [String: ArchiveFile]?
            /// After a batch write, the batch's corrections as saved now, when a sync ran during the pass.
            func resync(_ rows: [IndexRow]) async {
                guard userFieldEdits.count != editsAtRead else { return }
                if workByPath == nil {
                    workByPath = Dictionary(work.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                }
                let written = rows.compactMap { workByPath?[$0.path] }
                if await Self.resyncUserFields(written, idx, edits: userFieldEdits) { await self?.didCommit(gen) }
            }
            let total = files.count
            let skipped = total - work.count
            await self?.report((skipped, total), gen)
            if work.isEmpty {
                await self?.finish(gen, cacheRowsDropped > 0 ? .rowsDropped(cacheRowsDropped) : .ok)
                return
            }

            // Parallel extraction: bounded task group (width = workers). Each child captures
            // primitives only, runs PDFTextExtractor off-actor, returns a Sendable IndexRow.
            // DB writes stay serialized through the ContentIndex actor via batched upserts.
            let batchSize = 500
            var batch: [IndexRow] = []
            batch.reserveCapacity(batchSize)
            var done = skipped
            var rowsIndexed = 0
            /// Extracted rows a failed batch write dropped — surfaced as `.incomplete`, not swallowed.
            var droppedRows = cacheRowsDropped

            await withTaskGroup(of: IndexRow?.self) { group in
                var queued = 0
                var workIter = work.makeIterator()

                // Seed the group with `workers` tasks.
                while queued < workers, let f = workIter.next() {
                    group.addTask(priority: .utility) {
                        guard !Task.isCancelled else { return nil }
                        return Self.extractRow(f, user: userFields[f.path] ?? [:], rootPath: rootPath,
                                               extractPDF: extractPDF)
                    }
                    queued += 1
                }

                // As each child completes, enqueue the next file and collect rows for batching.
                for await row in group {
                    if Task.isCancelled { group.cancelAll(); break }
                    if let row {
                        batch.append(row)
                        rowsIndexed += 1
                    }
                    done += 1

                    // Flush the batch when full.
                    if batch.count >= batchSize {
                        do {
                            try await idx.upsertBatch(batch)
                            await self?.didCommit(gen)
                            await resync(batch)
                        } catch { droppedRows += batch.count }
                        batch.removeAll(keepingCapacity: true)
                    }

                    // Progress reporting (every 100 files or at the end).
                    if done % 100 == 0 || done == total {
                        await self?.report((done, total), gen)
                    }

                    // Feed the next file into the group.
                    if let f = workIter.next() {
                        group.addTask(priority: .utility) {
                            guard !Task.isCancelled else { return nil }
                            return Self.extractRow(f, user: userFields[f.path] ?? [:], rootPath: rootPath,
                                               extractPDF: extractPDF)
                        }
                    }
                }
            }

            // Scope changes cancel old work before another scope can rebuild these cache rows.
            guard !Task.isCancelled else { return }
            // Flush any remaining rows.
            if !batch.isEmpty {
                do {
                    try await idx.upsertBatch(batch)
                    await self?.didCommit(gen)
                    await resync(batch)
                } catch { droppedRows += batch.count }
            }

            // Post-pass maintenance (actor-isolated): merge FTS segments + truncate WAL.
            await idx.performMaintenance(rowsIndexed: rowsIndexed)

            await self?.finish(gen, droppedRows > 0 ? .rowsDropped(droppedRows) : .ok)
        }
    }

    /// The path's document selections already resolve split ownership under the root grant.
    /// One document contributes one index row regardless of how many of its pages were selected.
    private nonisolated static func catalogueDocuments(of files: [ArchiveFile])
        -> [UTF8Key: [UUID: CatalogueIndexedDocument]] {
        var out: [UTF8Key: [UUID: CatalogueIndexedDocument]] = [:]
        for file in files where file.isCatalogue {
            var documents: [UUID: CatalogueIndexedDocument] = [:]
            if !file.isDataless {
                for facts in file.catalogueDocuments {
                    guard let resolved = try? facts.document.get(), let fields = resolved.document.fields else { continue }
                    let id = resolved.document.id
                    documents[id] = CatalogueIndexedDocument(
                        companionSHA256: resolved.owner.revision.companionSHA256,
                        fields: ReaderCatalogueFacets.searchValues(fields).joined(separator: "\n"))
                }
            }
            out[UTF8Key(file.path)] = documents
        }
        return out
    }

    private nonisolated static func isPhysicallyInside(_ url: URL, rootPath: String) -> Bool {
        guard let path = CorpusWalker.discoveredPathPrefix(for: url) else { return false }
        return ReaderArchiveLayout.isContained(path: path, underRootPath: rootPath)
    }

    /// Each extraction worker owns the thread-scoped dataless policy for exactly its synchronous
    /// PDF open. The outer `isDataless` filter is the ordinary path; this guard closes the race where
    /// a local file becomes a placeholder after discovery but before `PDFDocument(url:)`.
    private nonisolated static func extractRow(
        _ file: ArchiveFile, user: [CheckableField: String], rootPath: String?,
        extractPDF: @Sendable (URL) -> ExtractedContent?
    ) -> IndexRow {
        CorpusWalker.withDatalessMaterializationDisabled {
            let path = file.path
            let stamp = Self.stamp(file)
            if rootPath.map({ Self.isPhysicallyInside(file.url, rootPath: $0) }) != false,
               let content = extractPDF(file.url) {
                let documentFields = content.textPages.compactMap { $0.header?.itemFields }
                    .flatMap { fields in fields.lines.map { $0.value } }.joined(separator: "\n")
                return IndexRow(path: path, mtime: stamp.mtime, identity: stamp.identity, name: file.name,
                                classification: content.classification, body: content.searchBody,
                                pageCount: content.pageCount,
                                hasText: !content.fullBody.isEmpty, readable: true,
                                processingHeader: content.processingHeader,
                                documentFields: documentFields,
                                headerFields: file.isCatalogue ? [:] : IndexedItemFields.values(of: IndexedItemFields.header(of: content)),
                                userFields: user,
                                isCatalogue: file.isCatalogue)
            }
            return IndexRow(path: path, mtime: stamp.mtime, identity: stamp.identity, name: file.name,
                            classification: nil, body: "",
                            pageCount: 0, hasText: false, readable: false, userFields: user,
                            isCatalogue: file.isCatalogue)
        }
    }

    /// The user's item-field values for each of `files` that has any, read from each folder's `item-fields.json`
    /// once (`UserItemFields`). A folder whose file cannot be read gives none, as the Inspector shows none. Dataless
    /// files have no row, so they are left out.
    nonisolated static func userFields(of files: [ArchiveFile]) -> [String: [CheckableField: String]] {
        var out: [String: [CheckableField: String]] = [:]
        let byFolder = Dictionary(grouping: files.lazy.filter { !$0.isDataless && !$0.isCatalogue }) {
            $0.url.deletingLastPathComponent().path
        }
        for group in byFolder.values {
            guard let first = group.first, let doc = UserItemFields.load(folderOf: first.url) else { continue }
            for file in group {
                let values = doc.values(for: file.url.lastPathComponent)
                if !values.isEmpty { out[file.path] = values }
            }
        }
        return out
    }

    /// The rows of `files` whose stored corrections differ from `current`, with the values to store.
    nonisolated static func userFieldChanges(stored: [String: [CheckableField: String]],
                                             current: [String: [CheckableField: String]],
                                             among files: [ArchiveFile]) -> [String: [CheckableField: String]] {
        var out: [String: [CheckableField: String]] = [:]
        for file in files where !file.isDataless && !file.isCatalogue {
            let now = current[file.path] ?? [:]
            if (stored[file.path] ?? [:]) != now { out[file.path] = now }
        }
        return out
    }

    /// Reads the corrections beside `files` again and stores those that changed (after an item-field edit, undo
    /// or redo, W49.reader-item-fields-search). True when a row changed. A file not yet indexed takes its
    /// corrections when it is.
    func syncUserFields(_ files: [ArchiveFile]) async -> Bool {
        guard !files.isEmpty else { return false }
        // Counted before anything is read or written, so a pass that read the corrections earlier knows to
        // read them again after its own writes (S-151).
        userFieldEdits.bump()
        guard let idx = await openForQuery() else { return false }
#if DEBUG
        let afterRead = userFieldsReadForTesting
        defer { userFieldSyncsFinishedForTesting += 1 }
#else
        let afterRead: (@Sendable () -> Void)? = nil
#endif
        return await Task.detached(priority: .userInitiated) {
            await Self.resyncUserFields(files, idx, afterRead: afterRead)
        }.value
    }
#if DEBUG
    /// Runs inside a correction sync between its read of the corrections and its store (S-236 tests).
    var userFieldsReadForTesting: (@Sendable () -> Void)?
    /// Correction syncs that reached the index and returned.
    private(set) var userFieldSyncsFinishedForTesting = 0
#endif

    /// Reads the corrections beside `files` and stores those that differ from the index. True when a row changed.
    ///
    /// With `edits` (a pass), the read is repeated while a sync started during it: that sync can store a newer
    /// correction between this read and this write, which would then put back the value read here.
    private nonisolated static func resyncUserFields(_ files: [ArchiveFile], _ idx: ContentIndex,
                                                     edits: EditCount? = nil,
                                                     afterRead: (@Sendable () -> Void)? = nil) async -> Bool {
        guard !files.isEmpty else { return false }
        var changed = false
        while true {
            let before = edits?.count
            let current = userFields(of: files)
            afterRead?()
            let changes = userFieldChanges(stored: await idx.storedUserFields(), current: current, among: files)
            if ((try? await idx.setUserFields(changes)) ?? 0) > 0 { changed = true }
            guard let edits, edits.count != before else { return changed }
        }
    }

    /// How many correction syncs have started, readable off the main actor by a running pass (S-151).
    final class EditCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func bump() { lock.withLock { value += 1 } }
    }
    private let userFieldEdits = EditCount()

    /// Page 2's item fields and the user's corrections, per indexed path that has either.
    func itemFields(for paths: [String]) async -> [UTF8Key: IndexedItemFields] {
        guard let index = await openForQuery() else { return [:] }
        return await index.itemFields(for: paths)
    }

    /// The freshness stamp discovery recorded for `file`, as the index stores it.
    private nonisolated static func stamp(_ file: ArchiveFile) -> ContentStamp {
        ContentStamp(mtime: file.contentModified?.timeIntervalSince1970 ?? 0, identity: file.contentIdentity)
    }

    /// The SQLite message out of a `ContentIndex.IndexError`, for a `Failure`'s detail line.
    private nonisolated static func detail(_ error: Error) -> String {
        switch error {
        case ContentIndex.IndexError.open(let m), ContentIndex.IndexError.sql(let m): return m
        default: return String(describing: error)
        }
    }

    /// Open the current index for a query, recording an `unavailable` failure (and returning nil) when it
    /// can't be opened — a query over a dead index otherwise degrades to an empty result the user
    /// reads as "no matches" (W23.m9).
    private func openForQuery() async -> ContentIndex? {
        let current = index
        do {
            try await current.open()
            guard current === index, !Task.isCancelled else { return nil }
            // A failed search read stays reported until a search reads cleanly again (S-149).
            if case .unavailable = failure, failedSearchReads.isEmpty { setFailure(nil) }
            return current
        } catch is CancellationError {
            return nil
        } catch {
            if current === index { setFailure(.unavailable(detail: Self.detail(error))) }
            return nil
        }
    }

    /// Runs a search on the opened `index` and reports a read that failed after opening as `unavailable`, so a
    /// zero or partial hit count over a damaged index is not shown as a healthy "no matches" (S-149). Several reads
    /// make one search (an Advanced Search's rules and catalogue rules), so a clean read clears only its own earlier
    /// failure; the report goes once every failed read has succeeded again.
    private func checkedSearch<T: Sendable>(_ index: ContentIndex,
                                            _ body: @Sendable (isolated ContentIndex) -> T) async -> T {
        let (value, reads) = await index.checkedRead(body)
        guard index === self.index, !reads.isEmpty else { return value }
        let wasFailing = !failedSearchReads.isEmpty
        var latest: String?
        for (read, message) in reads {
            failedSearchReads[read] = message
            if let message { latest = message }
        }
        if !failedSearchReads.isEmpty {
            if !wasFailing {
                if case .unavailable = failure { failureBeforeSearchReads = nil } else { failureBeforeSearchReads = failure }
            }
            if let latest { setFailure(.unavailable(detail: "a search could not be read: \(latest)")) }
        } else if wasFailing {
            setFailure(failureBeforeSearchReads)
            failureBeforeSearchReads = nil
        }
        return value
    }

    /// Assign `failure` only when it actually changes — `@Published` republishes on every set, and the
    /// query paths run per keystroke.
    private func setFailure(_ new: Failure?) {
        if failure != new {
            if let new {
                ReaderLog.index.error("Content index degraded: \(new.message, privacy: .public)")
            } else {
                ReaderLog.index.info("Content index healthy")
            }
            failure = new
        }
    }

    /// Current catalogue-rule hits with each resolved owner's companion digest.
    func catalogueHits(ftsExpression: String, historicalSpelling: Bool = false) async -> [UTF8Key: [UUID: Data]] {
        guard let index = await openForQuery() else { return [:] }
        return await checkedSearch(index) { $0.catalogueHits(ftsExpression: ftsExpression, historicalSpelling: historicalSpelling) }
    }

    /// Full-text search → matching file paths in **bm25 relevance order** (best match first).
    func search(_ query: String, bodyOnly: Bool = false) async -> [String] {
        guard let index = await openForQuery() else { return [] }
        return await checkedSearch(index) { $0.search(query, bodyOnly: bodyOnly) }
    }

    /// Full-text search → every matching path (bm25 order) plus bounded keyword-in-context snippets
    /// for the top hits (see `ContentIndex.searchRanked`), so a broad query doesn't compute a fragment
    /// for every match at corpus scale.
    func searchRanked(_ query: String, snippetLimit: Int = 300,
                      bodyOnly: Bool = false, historicalSpelling: Bool = false) async -> ContentIndex.RankedSearch {
        guard let index = await openForQuery() else { return ContentIndex.RankedSearch(paths: [], snippets: [:]) }
        return await checkedSearch(index) {
            $0.searchRanked(query, snippetLimit: snippetLimit, bodyOnly: bodyOnly, allowApproximate: true,
                            historicalSpelling: historicalSpelling)
        }
    }

    /// Paths matching a ready-made FTS5 expression (an Advanced Search text rule), bm25 order.
    func search(expression: String, bodyOnly: Bool = false, historicalSpelling: Bool = false) async -> [String] {
        guard let index = await openForQuery() else { return [] }
        return await checkedSearch(index) {
            $0.search(expression: expression, bodyOnly: bodyOnly, historicalSpelling: historicalSpelling)
        }
    }

    func fuzzyOCRExpression(_ expression: String, words: [String], bodyOnly: Bool) async -> String {
        guard let index = await openForQuery() else { return expression }
        return await index.fuzzyOCRExpression(expression, words: words, bodyOnly: bodyOnly)
    }

    /// `searchRanked` for a ready-made expression (an Advanced Search's text rules together).
    func searchRanked(expression: String, snippetLimit: Int = 300,
                      bodyOnly: Bool = false, historicalSpelling: Bool = false) async -> ContentIndex.RankedSearch {
        guard let index = await openForQuery() else { return ContentIndex.RankedSearch(paths: [], snippets: [:]) }
        return await checkedSearch(index) {
            $0.searchRanked(expression: expression, snippetLimit: snippetLimit, bodyOnly: bodyOnly,
                            historicalSpelling: historicalSpelling)
        }
    }

    /// The snippets `searchRanked` left out, for the hits the list is showing (see `ContentIndex.snippets`).
    func snippets(_ query: String, for paths: [String], bodyOnly: Bool = false,
                  approximateBranches: [ContentIndex.ApproximateBranch] = [],
                  historicalSpelling: Bool = false) async -> (snippets: [UTF8Key: String], attempted: Int) {
        guard let index = await openForQuery() else { return ([:], 0) }
        return await index.snippets(query, for: paths, bodyOnly: bodyOnly, approximateBranches: approximateBranches,
                                    historicalSpelling: historicalSpelling)
    }

    /// Classification (`Document Start`/`Continuation`/`Box`/`Folder`) per path, where indexed.
    func classifications(for paths: [String]) async -> [UTF8Key: String] {
        guard let index = await openForQuery() else { return [:] }
        return await index.classifications(for: paths)
    }

    /// Non-standard-PDF status per path (unreadable / no-text-layer / standard), where indexed.
    func formatStatuses(for paths: [String]) async -> [UTF8Key: PDFFormatStatus] {
        guard let index = await openForQuery() else { return [:] }
        return await index.formatFlags(for: paths)
    }

    /// Count of files that need attention (unreadable or text-less) **among the current library's
    /// paths** — the shared index is never pruned, so a corpus-wide count over-reports after a root
    /// switch. Scoped so the badge matches the path-scoped `needsAttentionOnly` filter.
    func needsAttentionCount(among paths: [String]) async -> Int {
        guard let index = await openForQuery() else { return 0 }
        return await index.needsAttentionCount(among: paths)
    }

    // MARK: - Pruning (gated cache eviction)

    /// Paths that were absent in the *previous* settled emission. A path is only eligible for
    /// deletion after it has been confirmed absent across **two consecutive** settled snapshots.
    ///
    /// ⚠️ **The reason changed with `W26.walk2`; the gate did not.** It was written to close
    /// Spotlight's transient-drop window (a file could momentarily vanish from a `DidUpdate` after a
    /// tag write and reappear on the next one). A deterministic walk has no such drop — but it has its
    /// own transient-absence mode: a file being replaced by an atomic rewrite, or one whose tags could
    /// not be read on that pass. The gate counts **emissions, not time**, so with one emission per
    /// walk it now means "absent from two consecutive complete passes" — strictly stronger than what
    /// it replaced. Re-tuned by re-reading, not removed (`W26.walk2`); deleting it was considered and
    /// rejected, because index rows are the one thing here whose loss the user notices as
    /// silently-missing search results.
    private var pendingPrune: Set<String>?

    /// The in-flight prune task. Serialized: a new call cancels any prior in-flight task so two
    /// overlapping detached tasks cannot race on `pendingPrune` and defeat the two-emission gate.
    private var pruneTask: Task<Void, Never>?

    /// Epoch token for pruning — distinct from the indexing `generation` above. Every emission takes
    /// a fresh one, and a task still holding an older one is *superseded*: all of its writes (the
    /// `pendingPrune` update and the row delete) become no-ops.
    ///
    /// Cancelling the prior task is not enough on its own (W23.l2). Cancellation is cooperative, so a
    /// task already past its last `Task.isCancelled` check runs to completion — and `MainActor.run` is
    /// not cancellation-aware, so its late hops execute too. Verified against the runtime, not assumed:
    /// a superseded task was observed reading a `pendingPrune` a NEWER emission had just written,
    /// treating it as "the previous emission", and deleting after only ONE current absence; and in the
    /// other interleaving, deleting a path the newest snapshot said was present. The source files are
    /// never at risk (this index is a rebuildable cache) but the rows vanish from search until a
    /// reindex.
    private var pruneGeneration = 0

    /// Open a new prune epoch, superseding any task holding an older one.
    ///
    /// Internal rather than private so a test can supersede an emission deterministically, without
    /// having to win a real race against a detached task.
    func beginPruneGeneration() -> Int {
        pruneGeneration += 1
        return pruneGeneration
    }

    /// True while `gen` is still the current prune epoch.
    func isCurrentPruneGeneration(_ gen: Int) -> Bool { gen == pruneGeneration }

    /// The newest file set handed to indexing, which a prune's delete is checked against (S-150).
    private let snapshotFence = SnapshotFence()

    /// The in-flight prune task, so a test can await an emission rather than sleep on it.
    var inFlightPruneTask: Task<Void, Never>? { pruneTask }

    /// The latest exclusion prune, for the same reason.
    private(set) var excludedPruneTask: Task<Void, Never>?

    /// Awaited by a prune just before its row delete. Nil in the app; a test holds a prune at its last
    /// database hop with it (S-150).
    var pruneDeleteHold: (@Sendable () async -> Void)?

    /// Apply one emission's prune decision: read the pending set, decide, and write the new pending
    /// set — **all in one main-actor hop**, and only if `gen` is still current. Returns the rows to
    /// delete (empty when superseded).
    ///
    /// The single hop is load-bearing, not tidiness: the old code read `pendingPrune` in one hop and
    /// wrote it in another, and a newer emission's hop could land in between. The generation check and
    /// the atomic read-decide-write together are what make a superseded task inert.
    func commitPruneDecision(gen: Int,
                             indexedUnderRoot: Set<String>,
                             currentPaths: Set<String>) -> Set<String> {
        commitPruneDecision(gen: gen, absent: Self.absentPaths(indexedUnderRoot: indexedUnderRoot,
                                                               currentPaths: currentPaths))
    }

    /// The same, from the absent set `absentPaths` already worked out. `pruneIfSettled` computes it
    /// off the main actor: at 116k rows the set difference alone held the main thread for hundreds of
    /// milliseconds after every tag edit (W40.fix-reader-list-recompute-at-size).
    func commitPruneDecision(gen: Int, absent: Set<String>) -> Set<String> {
        guard gen == pruneGeneration else { return [] }
        let decision = Self.pruneDecision(absent: absent, previousPending: pendingPrune)
        pendingPrune = decision.newPending
        return decision.delete
    }

    /// Pure two-emission prune gate (mirrors `NotesIndexer.pruneDecision`, whose fork this is).
    /// Extracted so the data-safety guarantee is deterministically unit-testable — no async, no
    /// `ContentIndex`, no corpus.
    ///
    /// - `currentPaths` empty → `([], nil)`: an empty snapshot is never a reason to prune (mid-gather
    ///   or scope-cleared). `NavigationModel` already refuses to call with an empty set; holding the
    ///   guarantee here too means it can't be lost to a future caller.
    /// - nothing absent → `([], nil)`.
    /// - first sighting of an absence → stash it, delete nothing.
    /// - an absence confirmed across two consecutive emissions → delete it; carry the rest forward.
    nonisolated static func pruneDecision(
        indexedUnderRoot: Set<String>,
        currentPaths: Set<String>,
        previousPending: Set<String>?
    ) -> (delete: Set<String>, newPending: Set<String>?) {
        pruneDecision(absent: absentPaths(indexedUnderRoot: indexedUnderRoot, currentPaths: currentPaths),
                      previousPending: previousPending)
    }

    /// The indexed paths the snapshot no longer lists; empty for an empty snapshot, which is never a
    /// reason to prune.
    nonisolated static func absentPaths(indexedUnderRoot: Set<String>, currentPaths: Set<String>) -> Set<String> {
        currentPaths.isEmpty ? [] : indexedUnderRoot.subtracting(currentPaths)
    }

    nonisolated static func pruneDecision(
        absent: Set<String>,
        previousPending: Set<String>?
    ) -> (delete: Set<String>, newPending: Set<String>?) {
        guard !absent.isEmpty else { return ([], nil) }
        guard let prev = previousPending else { return ([], absent) }   // first sighting: stash
        let confirmed = absent.intersection(prev)
        let remaining = absent.subtracting(confirmed)
        return (confirmed, remaining.isEmpty ? nil : remaining)
    }

    /// Evict index rows for files no longer under `rootPrefix` — but ONLY when the snapshot is
    /// settled and confirmed across two emissions:
    ///   Gate 1: `library.phase.isSettled` (caller ensures) and `!currentPaths.isEmpty` (also enforced
    ///           inside `pruneDecision`, so an empty snapshot can never wipe the index)
    ///   Gate 2: a path must be absent in two consecutive calls (transient-drop guard)
    ///   Gate 3: only paths under `rootPrefix` (component-boundary) are candidates
    ///   Gate 4: the emission must still be the current one — a superseded task writes nothing
    ///           (W23.l2; cancelling it is cooperative and can arrive too late)
    ///
    /// This is a separate call from `startIndexing` — a destructive delete must never ride the
    /// harmless-on-empty indexing emission.
    /// `currentPaths` is an array so the caller builds no set on the main actor; the task does.
    func pruneIfSettled(currentPaths: [String], rootPrefix: String) {
        pruneTask?.cancel()
        // Gate 4 (W23.l2): cancellation alone is cooperative and can arrive too late, so stamp this
        // emission. Everything the task writes below is a no-op once the stamp goes stale.
        let gen = beginPruneGeneration()
        let idx = index
        let hold = pruneDeleteHold
        let fence = snapshotFence, decidedAt = snapshotFence.decide()
        pruneTask = Task.detached(priority: .utility) { [weak self] in
            defer { fence.close(decidedAt) }
            guard !Task.isCancelled else { return }
            // A failed open needs no `Failure` here (unlike the query paths): `allPaths()` then reads
            // empty, `absent` is empty, and the prune deletes nothing — it degrades to a no-op, and
            // the indexing/query paths are what report the failure to the user.
            try? await idx.open()
            let indexed = await idx.allPaths()
            guard !Task.isCancelled else { return }

            // Scope to the current root using a component-boundary test (not substring LIKE).
            // A root "/Archive" must not match "/ArchiveBox/file.pdf".
            let normalizedRoot = rootPrefix.hasSuffix("/") ? String(rootPrefix.dropLast()) : rootPrefix
            let indexedUnderRoot = indexed.filter { path in
                path == normalizedRoot || path.hasPrefix(normalizedRoot + "/")
            }
            let absent = Self.absentPaths(indexedUnderRoot: indexedUnderRoot, currentPaths: Set(currentPaths))
            guard !Task.isCancelled else { return }

            // Gates 2+4, atomically: diff against the current library set, confirm across two
            // emissions, and carry the remainder forward — in one main-actor hop, and only if this
            // emission is still the current one.
            let toDelete = await MainActor.run { [weak self] () -> Set<String> in
                self?.commitPruneDecision(gen: gen, absent: absent) ?? []
            }
            guard !toDelete.isEmpty else { return }

            // The decision was current when it was taken, but the delete is another suspension away.
            // Re-check rather than evict rows a newer snapshot may already have said are present:
            // skipping costs only that the rows survive one more two-emission cycle, while deleting
            // them wrongly costs search hits until a reindex.
            let stillCurrent = await MainActor.run { [weak self] in
                self?.isCurrentPruneGeneration(gen) ?? false
            }
            guard stillCurrent else { return }

            // A snapshot that is not settled indexes without pruning, so it cannot supersede this task: a
            // file it lists is back, its row was kept as unchanged, and deleting it now would lose the
            // search hit until the next pass lists it again (S-150). Checked inside the delete's actor turn.
            await hold?()
            try? await idx.deletePaths(Array(toDelete), unlessListedSince: decidedAt, in: fence)
            await idx.performMaintenance(rowsIndexed: 0) // checkpoint only
            try? await idx.open() // ensure WAL checkpoint worked; harmless if already open
        }
    }

    /// Immediately prune index rows whose path falls under any of the given absolute prefixes.
    /// Called when the user excludes a folder, so search results stop matching immediately
    /// (not gated by the two-emission window).
    func pruneExcluded(prefixes: [String]) {
        guard !prefixes.isEmpty else { return }
        let idx = index
        let hold = pruneDeleteHold
        let fence = snapshotFence, decidedAt = snapshotFence.decide()
        excludedPruneTask = Task.detached(priority: .utility) {
            defer { fence.close(decidedAt) }
            try? await idx.open()
            let all = await idx.allPaths()
            let toDelete = all.filter { path in
                prefixes.contains { prefix in
                    path == prefix || path.hasPrefix(prefix + "/")
                }
            }
            if !toDelete.isEmpty {
                // Re-including the folder before this lands must keep its rows (S-150).
                await hold?()
                try? await idx.deletePaths(Array(toDelete), unlessListedSince: decidedAt, in: fence)
                await idx.performMaintenance(rowsIndexed: 0)
            }
        }
    }

    /// The non-empty file sets given to `startIndexing`, counted. A prune notes the count when it decides;
    /// its delete then spares any path listed by a set recorded after that, not only the newest: a later
    /// unsettled set can omit a file it failed to reach after an earlier one listed it and skipped its row.
    ///
    /// Sets are recorded synchronously on the main actor before their pass can read the index, and read
    /// inside the delete's actor turn, so either the delete lands first and the pass finds the row gone
    /// (and extracts the file again) or the delete sees the newer set and keeps the row. Sets are kept
    /// only while a prune decided before them is still open.
    final class SnapshotFence: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var sets: [(epoch: Int, files: [ArchiveFile])] = []
        private var open: [Int: Int] = [:]

        func record(_ files: [ArchiveFile]) {
            lock.withLock {
                count += 1
                if !open.isEmpty { sets.append((count, files)) }
            }
        }

        /// Opens a prune decision at the current count; each must be closed with `close`.
        func decide() -> Int {
            lock.withLock { open[count, default: 0] += 1; return count }
        }

        func close(_ epoch: Int) {
            lock.withLock {
                if let n = open[epoch] { open[epoch] = n > 1 ? n - 1 : nil }
                guard let oldest = open.keys.min() else { sets = []; return }
                sets.removeAll { $0.epoch <= oldest }
            }
        }

        /// The `candidates` still to delete: those no set recorded after `epoch` lists.
        func stillAbsent(_ candidates: [String], since epoch: Int) -> [String] {
            let newer = lock.withLock { sets.filter { $0.epoch > epoch }.map(\.files) }
            guard !newer.isEmpty else { return candidates }
            var listed = Set<String>()
            for files in newer { for file in files { listed.insert(file.path) } }
            return candidates.filter { !listed.contains($0) }
        }
    }

    /// Reset the pending-prune state (e.g. on a scope/root change that invalidates the snapshot).
    ///
    /// Bumps the epoch as well as cancelling: an in-flight task from the OLD root can be past its last
    /// cancellation check, and without the bump its late hop would re-stash that root's absences over
    /// the state this call just cleared.
    func resetPruneState() {
        pruneTask?.cancel(); pruneTask = nil; pendingPrune = nil
        _ = beginPruneGeneration()
    }

    /// Publish progress only for the current pass (a superseded/cancelled pass is ignored).
    private func report(_ p: (Int, Int)?, _ gen: Int) { guard gen == generation else { return } ; progress = p }

    private func didCommit(_ gen: Int) {
        guard gen == generation else { return }
        contentRevision += 1
    }

    /// How a pass ended, from the pass's own point of view. `finish` maps this to the published
    /// `failure`, so health is decided in exactly one place — and the mapping is a pure function the
    /// tests can check without having to make SQLite fail a write on demand.
    enum Outcome: Equatable, Sendable {
        /// Every extracted row was written (or there was no work).
        case ok
        /// The pass ran but `Int` cache rows couldn't be updated or removed.
        case rowsDropped(Int)
        /// The index never opened, so nothing was attempted.
        case couldNotOpen(String)

        /// The state a pass ending this way leaves behind. `.ok` clears any earlier failure: a pass
        /// that wrote everything it extracted is the strongest evidence the index is healthy.
        var failure: Failure? {
            switch self {
            case .ok:                  return nil
            case .rowsDropped(let n):  return .incomplete(rows: n)
            case .couldNotOpen(let d): return .unavailable(detail: d)
            }
        }
    }

    /// Called when a pass ends. If it's still the current pass, record what it achieved, clear the
    /// slot and drain any coalesced request; a superseded pass (cancelled or replaced) is ignored so
    /// it can't clobber newer state.
    private func finish(_ gen: Int, _ outcome: Outcome = .ok) {
        guard gen == generation else { return }
#if DEBUG
        completedPassesForTesting += 1
#endif
        // A completed pass is the authority on health: it either wrote everything it extracted
        // (so any earlier failure is stale) or it says what it couldn't write.
        // A search read that failed is not answered by a pass, which may have written nothing (S-149).
        if failedSearchReads.isEmpty { setFailure(outcome.failure) } else { failureBeforeSearchReads = outcome.failure }
        task = nil
        if let next = pending { pending = nil; launch(next) }
        else { progress = nil }
    }
}
