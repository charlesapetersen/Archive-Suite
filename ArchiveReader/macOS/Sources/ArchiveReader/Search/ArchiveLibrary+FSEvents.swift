import Foundation
import ArchiveCoreUI
import Combine
import os
import ArchiveCore

extension ArchiveLibrary {
    // MARK: - FSEvents delivery and bounded revalidation

    /// Bring up this root's FSEvents stream — **without opening the root on the main thread.**
    ///
    /// `FSEventStreamCreate` `open(2)`s every watched path. On local disk that is microseconds, which is
    /// how it survived a whole wave sitting on the main actor inside `NavigationModel.init()`; under an
    /// unanswerable TCC prompt, a stalled network/cloud mount or a disconnected volume the `open` never
    /// returns and **the app never draws a window** (`W26.fsev-fu1`, from a stack sample of a 9-minute
    /// 0%-CPU hang, not from a reading).
    ///
    /// `holdingDiscovery` is what keeps `W26.fsev`'s ordering guarantee — the stream must be watching
    /// before the launch walk reads anything. The walk is *deferred* (`passWaitingForWatcher`) rather
    /// than *waited on*, so the ordering survives while the main thread does not block.
    /// `watcherStartTimeout` bounds that deferral: a root that will not open must degrade to "no live
    /// updates, list what you can" rather than to "no window at all".
    ///
    /// A dedicated `Thread`, not a shared queue: a start stuck in `open(2)` must not occupy a pool slot
    /// that the NEXT root's start would then queue behind. Such a start is unkillable — FSEvents offers
    /// no cancel — so its thread, and the security scope it took, leak for the life of the process.
    /// That is the price of the stall itself, not of this deferral.
    func startWatcher(root: URL, holdingDiscovery: Bool) {
        // One start at a time: a second `FSEventStreamCreate` on a root whose first one is stuck would
        // block identically and leak a second thread. ⚠️ Returning here would ALSO drop
        // `holdingDiscovery`, so a `holdingDiscovery: true` caller must never reach it — and cannot:
        // `start(scope:)` calls `stopWatcher()` first, which clears `pendingWatcherStart`. Only
        // `retryWatcherIfNeeded` can land here, and it passes `false`.
        guard pendingWatcherStart == nil else { return }
#if DEBUG
        if isFixtureRoot {
            startWatcherOffMainThread(root: root)
            return
        }
#endif
        let generation = rootGeneration
        let made = makeWatcher(root: root, generation: generation)
        let deadline = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.watcherStartDidStall(generation: generation) }
        }
        pendingWatcherStart = PendingWatcherStart(watcher: made, rootGeneration: generation,
                                                  deadline: deadline,
                                                  owesCatchUpPass: !holdingDiscovery)
        watcherStartHoldsDiscovery = holdingDiscovery
        DispatchQueue.main.asyncAfter(deadline: .now() + watcherStartTimeout, execute: deadline)

        let thread = Thread { [weak self] in
            let result = made.start()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else {
                        made.stop()          // the library is gone; do not leave a stream running
                        return
                    }
                    self.watcherDidStart(made, result: result)
                }
            }
        }
        thread.name = "ArchiveReader.CorpusWatcherStart"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

#if DEBUG
    /// The fixture lane starts its stream OFF the main thread, like every other lane (`W26.fixturehang`).
    ///
    /// It used to call `made.start()` INLINE, and **the carve-out's stated premise was measured false.**
    /// It argued the hazard could not arise because "a fixture root is a scratch directory the test itself
    /// just created on local disk, so its `open(2)` cannot block" — but that is about the wrong file:
    /// `FSEventStreamCreate` does not open the root, it opens every **ANCESTOR** (`watch_all_parents`), and
    /// a container fixture root (`~/Library/Containers/com.archivereader.app/Data/tmp/…`) has ancestors
    /// under `~/Library`. One of those is what parks. FSEvents offers no cancel, so on the main thread the
    /// thread is unrecoverable: `sample` showed the whole unit bundle at 0 % CPU with the test host alive,
    /// indefinitely — which the daemon can only end by burning `GATE_MAXRUN` and parking, blaming build
    /// time. This is precisely the bug `W26.fsev-fu1` exists to prevent, reached through the one lane it
    /// deliberately left inline.
    ///
    /// **What the carve-out actually had to protect is the WALK's synchrony, and that is a separate
    /// branch** — `beginScan`'s fixture branch above. Two shipped tests (`DocumentPageLinkTests`,
    /// `RootMarkerStateTests`) read `files` the moment `NavigationModel()` returns, and the XCUITest lane's
    /// `waitForRows` timings were calibrated against a synchronous load. The *stream start* was never what
    /// either depends on. So the walk stays synchronous and only the start moves.
    ///
    /// Deliberately NOT routed through `startWatcher`'s production machinery: no `pendingWatcherStart`, no
    /// stall deadline, and `owesCatchUpPass: false` unconditionally. A catch-up pass would add a rescan
    /// that every fixture test counting passes would see — that is the behaviour worth preserving, and it
    /// is preserved exactly.
    func startWatcherOffMainThread(root: URL) {
        let generation = rootGeneration
        let made = makeWatcher(root: root, generation: generation)
        let thread = Thread { [weak self] in
            let result = made.start()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Same identity discipline as `watcherDidStart`: a start whose root was replaced while
                    // it was blocked gets stopped, never installed over a newer root's stream.
                    guard let self, self.rootGeneration == generation, self.root != nil else {
                        made.stop()
                        return
                    }
                    self.install(made, result: result, owesCatchUpPass: false)
                }
            }
        }
        thread.name = "ArchiveReader.CorpusWatcherStart.fixture"
        thread.qualityOfService = .userInitiated
        thread.start()
    }
#endif

    func makeWatcher(root: URL, generation: UInt64) -> any CorpusWatching {
        watcherFactory(root) { [weak self] request in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.receiveWatchRequest(request, rootGeneration: generation)
                }
            }
        }
    }

    func watcherDidStart(_ made: any CorpusWatching, result: CorpusWatcherStartResult) {
        // Identity, not merely generation: every abandonment path clears `pendingWatcherStart`, so a
        // stream nobody is waiting for any more gets stopped instead of installed — including one whose
        // `open` finally returned long after its root was replaced.
        guard let pending = pendingWatcherStart, pending.watcher === made,
              pending.rootGeneration == rootGeneration, root != nil else {
            made.stop()
            return
        }
        pending.deadline?.cancel()
        pendingWatcherStart = nil
        install(made, result: result, owesCatchUpPass: pending.owesCatchUpPass)
        releaseDiscoveryHold()
    }

    func install(_ made: any CorpusWatching, result: CorpusWatcherStartResult,
                         owesCatchUpPass: Bool) {
        switch result {
        case .started:
            watcher = made
            liveUpdateFailure = nil
            // A SinceNow stream cannot replay what it was not watching, so a stream that arrived after
            // discovery had already begun pays for the gap with exactly one catch-up pass.
            if owesCatchUpPass { requestRootRescan(urgent: true) }
        case .journalUnavailable:
            made.stop()
            watcher = nil
            liveUpdateFailure = .liveUpdatesUnavailable
        }
    }

    /// The stream's `open(2)` outran its deadline. Say so and stop holding the app hostage to it: a
    /// list of what can be read, plus an honest "not responding", beats a window that never appears.
    ///
    /// The start is **not** abandoned — if it ever returns, `install` still adopts the stream and pays
    /// for the interval it missed. That is why `owesCatchUpPass` is set here rather than at the start.
    func watcherStartDidStall(generation: UInt64) {
        guard var pending = pendingWatcherStart, pending.rootGeneration == generation,
              generation == rootGeneration else { return }
        pending.deadline = nil
        pending.owesCatchUpPass = true
        pendingWatcherStart = pending
        liveUpdateFailure = .liveUpdatesStalled
        releaseDiscoveryHold()
    }

    /// Let the pass that was waiting for the stream run. Idempotent.
    func releaseDiscoveryHold() {
        watcherStartHoldsDiscovery = false
        let held = passWaitingForWatcher
        passWaitingForWatcher = nil
        held?()
        drainWatchWork()
    }

    /// Bring the stream back after a journal failure or a stalled start (⌘⌥R, window activation).
    ///
    /// Asynchronous since `W26.fsev-fu1`, so it reports no outcome and the caller must not condition
    /// anything on one: a start that succeeds requests its own catch-up pass. It also never holds
    /// discovery — the operator asked for a walk *now*, and a stalled stream must not delay it.
    func retryWatcherIfNeeded(root: URL) {
        guard watcher == nil, pendingWatcherStart == nil else { return }
        startWatcher(root: root, holdingDiscovery: false)
    }

    func stopWatcher() {
        pendingWatcherStart?.deadline?.cancel()
        // Dropping the reference is what abandons an in-flight start: `watcherDidStart` checks identity,
        // so one still stuck in `open(2)` stops itself if it ever returns.
        pendingWatcherStart = nil
        watcherStartHoldsDiscovery = false
        passWaitingForWatcher = nil
        watcher?.stop()
        watcher = nil
    }

    func receiveWatchRequest(_ request: CorpusWatchRequest, rootGeneration: UInt64) {
        guard root != nil, rootGeneration == self.rootGeneration else { return }
        if request.reResolveRoot {
            stopWatcher()
            inFlight?.cancel()
            let resolved = rootResolver?()
            if rootResolver != nil {
                start(scope: resolved?.url, markerGUID: resolved?.markerGUID,
                      catalogueInstance: resolved?.catalogueInstance)
            }
            else { requestRootRescan(urgent: true) }   // standalone/test library: safest fallback
            return
        }
        if usesCatalogue {
            if let root, requestTouchesJPEGPartnerTree(request, root: root) {
                refreshJPEGPartnerIndex(scope: root)
            }
            // A companion may supply fields to other rows in different folders, so a revision resolves owners
            // again across the whole inventory; it reads again only what the batch names
            // (`startCatalogueRevision`). Dropped events still need the full pass.
            if request.fullRescan {
                pendingWatchRequest = CorpusWatchRequest()
                requestRootRescan(urgent: false)
            } else if !request.isEmpty {
                pendingWatchRequest.merge(request)
                drainWatchWork()
            }
            return
        }
        if let root, requestTouchesJPEGPartnerTree(request, root: root) {
            refreshJPEGPartnerIndex(scope: root)
        }
        if Self.touchesUserItemFields(request) { userItemFieldsRevision &+= 1 }
        let sidecarFolders = Self.sidecarFolders(request)
        if !sidecarFolders.isEmpty {
            touchedSidecarFolders.formUnion(sidecarFolders)
            sidecarRevision &+= 1
        }
        if request.fullRescan {
            pendingWatchRequest = CorpusWatchRequest()
            requestRootRescan(urgent: false)
            return
        }
        pendingWatchRequest.merge(request)
        drainWatchWork()
    }

    /// Whether `request` names a folder's item-field file, or a subtree that may hold one. A full rescan needs no
    /// signal: the pass reads every listed folder's corrections.
    nonisolated static func touchesUserItemFields(_ request: CorpusWatchRequest) -> Bool {
        let suffix = "/" + ContainerFile.folderName + "/" + UserItemFields.fileName
        return !request.subtrees.isEmpty || request.paths.contains { $0.hasSuffix(suffix) }
    }

    /// The folders whose files' sidecars `request` may have changed: each named `.json`'s folder (the PDFs' folder
    /// for one in `JSON Output`), and each subtree. A full rescan needs none: the pass compares every sidecar.
    nonisolated static func sidecarFolders(_ request: CorpusWatchRequest) -> Set<String> {
        var out = Set(request.subtrees.map { $0 })
        for path in request.paths where path.lowercased().hasSuffix(".json") {
            var folder = (path as NSString).deletingLastPathComponent
            let name = (folder as NSString).lastPathComponent
            if name == ContainerFile.folderName { continue }   // the item-field file, read by its own signal
            if name == ZoteroSidecar.folderName { folder = (folder as NSString).deletingLastPathComponent }
            out.insert(folder)
        }
        return out
    }

    /// The folders `sidecarRevision` has announced since the last call, emptied.
    func takeTouchedSidecarFolders() -> Set<String> {
        defer { touchedSidecarFolders.removeAll() }
        return touchedSidecarFolders
    }

    func requestTouchesJPEGPartnerTree(_ request: CorpusWatchRequest, root: URL) -> Bool {
        if request.fullRescan { return true }
        let jpegRoot = ReaderArchiveLayout(grantedRoot: root).jpegRoot.path
        return request.paths.contains { CorpusWatchRequest.contains($0, under: jpegRoot) }
            || request.subtrees.contains { CorpusWatchRequest.contains($0, under: jpegRoot) }
    }

    /// At most one full re-walk is active and at most one is queued. Further callbacks merely keep
    /// that one bit set. A short minimum interval prevents a fast/small root from spinning if a writer
    /// produces a sustained stream; this delayed work item is event-triggered, not a periodic timer.
    func requestRootRescan(urgent: Bool) {
        guard root != nil else { return }
        queuedRootRescan = true
        queuedRootRescanIsUrgent = queuedRootRescanIsUrgent || urgent
        pendingWatchRequest = CorpusWatchRequest()
        // A pass reported stalled keeps its degraded phase (`W26.fsev-fu2`). `drainWatchWork` cannot
        // start the queued rescan while that walk is still in flight, so an optimistic "Scanning…"
        // here would put back the very spinner the deadline exists to remove — and ⌘⌥R, the control
        // whose tooltip says it will NOT force a stalled read to return, is the likeliest caller.
        if !phase.isScanning, stalledScan == nil {
            phase = files.isEmpty ? .firstScan(done: 0, seen: 0) : .revalidating(asOf: lastSettled)
        }
        drainWatchWork()
    }

    func drainWatchWork() {
        guard inFlight == nil, !watchWorkInFlight, indexPreparation == nil,
              !watcherStartHoldsDiscovery, let root else { return }

        if queuedRootRescan {
            let urgent = queuedRootRescanIsUrgent
            let elapsed = lastRootScanStartedAt.map { Date().timeIntervalSince($0) } ?? .infinity
            let delay = urgent ? 0 : max(0, minimumRootRescanInterval - elapsed)
            if delay > 0 {
                guard scheduledRootRescan == nil else { return }
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        self?.scheduledRootRescan = nil
                        self?.drainWatchWork()
                    }
                }
                scheduledRootRescan = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                return
            }
            scheduledRootRescan?.cancel()
            scheduledRootRescan = nil
            queuedRootRescan = false
            queuedRootRescanIsUrgent = false
            pendingWatchRequest = CorpusWatchRequest() // the new pass covers every callback received so far
            if usesPersistedIndex { prepareSubsequentIndexedScan(root: root) }
            else { beginScan(root: root) }
            return
        }

        guard !pendingWatchRequest.isEmpty else { return }
        let request = pendingWatchRequest
        pendingWatchRequest = CorpusWatchRequest()
        if usesCatalogue {
            startCatalogueRevision(root: root, request: request)
            return
        }
        watchWorkInFlight = true
        let rootGeneration = self.rootGeneration
        clock += 1
        let readGeneration = clock
        let cancellation = CorpusWatchCancellation()
        watchCancellation = cancellation
        CorpusWatchWork.onDedicatedThread(root: root, request: request,
                                          cancellation: cancellation) { [weak self] changes in
            MainActor.assumeIsolated {
                self?.finishWatchWork(changes, rootGeneration: rootGeneration,
                                      readGeneration: readGeneration)
            }
        }
    }

    func finishWatchWork(_ changes: CorpusWatchChangeSet,
                                 rootGeneration: UInt64,
                                 readGeneration: UInt64) {
        guard rootGeneration == self.rootGeneration else { return }
        watchWorkInFlight = false
        watchCancellation = nil
        ReaderStages.measure("library.apply (watch batch)") { apply(changes, readGeneration: readGeneration) }
        noteCatalogueCompanions(changes)
        drainWatchWork()
    }

    /// Amend the companion count from a tags-mode watch batch (W49.reader-mirror-followups), by the rules `apply` uses
    /// for rows: a path read as a file, gone or replaced clears what it held (a folder replaced by a file, or removed,
    /// clears everything beneath it) and a walked companion is then put back; an unreadable path proves neither and
    /// keeps what was known. A clean subtree pass replaces what was known beneath it; an unclean one only adds.
    func noteCatalogueCompanions(_ changes: CorpusWatchChangeSet) {
        guard !changes.paths.isEmpty || !changes.subtrees.isEmpty else { return }
        var folders = catalogueCompanionFolders
        var cleared: Set<String> = []
        var added: [String] = []
        for change in changes.paths {
            switch change.inspection {
            case .tracked, .untracked, .directorySymbolicLink, .nonRegular, .vanished:
                let path = LibraryIndexPath(change.url).value
                cleared.insert(path)
                if let (folder, name) = Self.splitCompanionPath(path) { folders[folder]?.remove(name) }
                if change.isWalkedCatalogueCompanion { added.append(path) }
            case .directory, .unreadable:
                break
            }
        }
        for change in changes.subtrees {
            if DiscoveryHealth.failure(for: change.pass.result, root: change.pass.rootStability) == nil {
                cleared.insert(LibraryIndexPath(change.url).value)
            }
            added += change.pass.result.catalogueCompanions.map { LibraryIndexPath($0).value }
        }
        if !cleared.isEmpty {
            for folder in Array(folders.keys) where Self.isAtOrUnder(folder, anyOf: cleared) { folders[folder] = nil }
        }
        for path in added { Self.insertCompanion(path, into: &folders) }
        catalogueCompanionFolders = folders.filter { !$0.value.isEmpty }
        let count = catalogueCompanionFolders.values.reduce(0) { $0 + $1.count }
        if count != catalogueCompanionsSeen { catalogueCompanionsSeen = count }
    }

    /// `path` split at its last slash, by bytes, as the index keys paths.
    nonisolated static func splitCompanionPath(_ path: String) -> (folder: String, name: String)? {
        let bytes = Array(path.utf8)
        guard let slash = bytes.lastIndex(of: UInt8(ascii: "/")) else { return nil }
        return (String(decoding: bytes[..<slash], as: UTF8.self), String(decoding: bytes[(slash + 1)...], as: UTF8.self))
    }

    nonisolated static func insertCompanion(_ path: String, into folders: inout [String: Set<String>]) {
        guard let (folder, name) = splitCompanionPath(path) else { return }
        folders[folder, default: []].insert(name)
    }

    /// Whether `folder` is one of `prefixes` or lies beneath one: a look-up for it and for each of its ancestors.
    nonisolated static func isAtOrUnder(_ folder: String, anyOf prefixes: Set<String>) -> Bool {
        var cursor = folder
        while true {
            if prefixes.contains(cursor) { return true }
            guard let (parent, _) = splitCompanionPath(cursor), !parent.isEmpty else { return false }
            cursor = parent
        }
    }

    /// Merge a path/subtree batch once. A clean subtree may authoritatively replace only that prefix;
    /// an unreadable subtree keeps every unseen prior row, the same conservative rule as a full pass.
    func apply(_ changes: CorpusWatchChangeSet, readGeneration: UInt64) {
        if let patch = rowPatch(for: changes, readGeneration: readGeneration) {
            commit(patch.rows)
            finishApply(failures: patch.failures, folderFailures: patch.folderFailures,
                        changes: changes, readGeneration: readGeneration)
            if !patch.external.isEmpty { onExternalTagChanges?(patch.external) }
            return
        }
        var rows = Dictionary(uniqueKeysWithValues: files.map { (LibraryIndexPath($0.url), $0) })
        let priorRows = rows
        var failures: [CorpusReadFailure] = []
        var folderFailures = 0
        var external: [ExternalTagChange] = []
        func placed(_ row: ArchiveFile, at path: LibraryIndexPath) {
            rows[path] = row
            if let prior = priorRows[path], prior.tags != row.tags {
                external.append(ExternalTagChange(url: row.url, old: prior.tags, new: row.tags))
            }
        }

        for change in changes.paths {
            let path = LibraryIndexPath(change.url)
            // Every non-directory inspection positively proves that the old subtree no longer
            // exists. Clear the whole prefix first; then a tracked replacement may add the exact
            // path back. This covers directory -> regular-file replacement without trusting rename
            // or removal flags.
            switch change.inspection {
            case .tracked, .untracked, .directorySymbolicLink, .nonRegular, .vanished:
                rows = rows.filter { !CorpusWatchRequest.contains($0.key.value, under: path.value) }
            case .directory, .unreadable:
                break
            }

            if let write = verifiedWrites[change.url], write.seq > readGeneration {
                // The user's verified edit happened after this read began. It has the same precedence
                // as in `merged(pass:)`; an older external revalidation cannot undo its tags. When
                // this read did produce a tracked entry, retain its fresh content mtime/type so a
                // concurrent external content edit still invalidates the content index.
                if CorpusWalker.tracksReadState(write.after) {
                    if case let .tracked(entry) = change.inspection {
                        rows[path] = Self.row(entry, tagNames: write.after,
                                              labelNumber: write.afterLabel)
                    } else if let base = priorRows[path] {
                        rows[path] = Self.rebuilt(base, after: write.after,
                                                 afterLabel: write.afterLabel)
                    }
                }
                continue
            }

            switch change.inspection {
            case let .tracked(entry):
                placed(Self.row(entry, tagNames: entry.tagNames, labelNumber: entry.labelNumber), at: path)
            case .untracked:
                break
            case .directorySymbolicLink, .nonRegular, .vanished:
                break
            case let .unreadable(failure):
                failures.append(failure)       // keep the last-known row; absence is not proven
            case .directory:
                folderFailures += 1            // work converts this to a subtree; defensive only
            }
        }

        for change in changes.subtrees {
            let outcome = DiscoveryHealth.failure(for: change.pass.result, root: change.pass.rootStability)
            if outcome == nil {
                let subtreePath = LibraryIndexPath(change.url).value
                rows = rows.filter { !CorpusWatchRequest.contains($0.key.value, under: subtreePath) }
            } else {
                failures.append(contentsOf: change.pass.result.unreadable)
                folderFailures += change.pass.result.directoryErrors.count
                if change.pass.result.rootUnreadable || change.pass.rootStability != .heldStill {
                    folderFailures += 1
                }
            }
            for entry in change.pass.result.entries {
                let path = LibraryIndexPath(entry.url)
                if let write = verifiedWrites[entry.url], write.seq > readGeneration {
                    if CorpusWalker.tracksReadState(write.after) {
                        rows[path] = Self.row(entry, tagNames: write.after,
                                             labelNumber: write.afterLabel)
                    } else {
                        rows.removeValue(forKey: path)
                    }
                } else {
                    placed(Self.row(entry, tagNames: entry.tagNames, labelNumber: entry.labelNumber), at: path)
                }
            }

            // A clean subtree replacement removed its prior rows before installing the pass. A file
            // read as untracked before a newer verified edit will therefore be absent from `entries`;
            // reinsert that last-known row with the verified value rather than losing the user edit.
            for (url, write) in verifiedWrites
                where write.seq > readGeneration
                    && CorpusWatchRequest.contains(url.path, under: change.url.path) {
                let path = LibraryIndexPath(url)
                if CorpusWalker.tracksReadState(write.after), let base = priorRows[path] {
                    rows[path] = Self.rebuilt(base, after: write.after,
                                              afterLabel: write.afterLabel)
                } else {
                    rows.removeValue(forKey: path)
                }
            }
        }

        let nextFiles = rows.values.sorted { Self.listedBefore($0.path, $1.path) }
        if nextFiles != files { replaceFiles(nextFiles) }
        finishApply(failures: failures, folderFailures: folderFailures,
                    changes: changes, readGeneration: readGeneration)
        if !external.isEmpty { onExternalTagChanges?(external) }
    }

    /// The listed order: `localizedStandardCompare` of the paths.
    nonisolated static func listedBefore(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    struct RowPatch {
        /// The row each touched path ends with (nil: not listed), in the order first touched.
        var rows: [(path: String, row: ArchiveFile?)] = []
        var failures: [CorpusReadFailure] = []
        var folderFailures = 0
        var external: [ExternalTagChange] = []
    }

    /// `apply`'s merge, worked out for the touched paths alone, or nil when the batch needs the
    /// whole-library merge: a subtree read, or a path some row lies under (the merge clears a path's
    /// whole prefix, so a file that replaced a folder must take its rows with it). Every rule is the
    /// merge's own, in the same order; only the lookup changed, from a dictionary of every row to the
    /// row index (W40.fix-reader-change-incremental). The prior row is the one listed before this batch.
    func rowPatch(for changes: CorpusWatchChangeSet, readGeneration: UInt64) -> RowPatch? {
        guard changes.subtrees.isEmpty, !changes.paths.isEmpty else { return nil }
#if DEBUG
        if forceWholeMergeForTesting { return nil }
#endif
        let index = rowIndexForPatch()
        var patch = RowPatch()
        var touched: [UTF8Key: Int] = [:]          // path → position in `patch.rows`
        func current(_ path: String) -> ArchiveFile? {
            if let k = touched[UTF8Key(path)] { return patch.rows[k].row }
            return index.position(of: path).map { files[$0] }
        }
        func set(_ path: String, _ row: ArchiveFile?) {
            if let k = touched[UTF8Key(path)] { patch.rows[k].row = row; return }
            touched[UTF8Key(path)] = patch.rows.count
            patch.rows.append((path, row))
        }
        for change in changes.paths {
            let path = LibraryIndexPath(change.url).value
            // A folder-spelled URL ("…/x/") keys the merge's dictionary differently from the row it clears,
            // so the merge's own answer is the only exact one.
            if path.count > 1, path.hasSuffix("/") { return nil }
            switch change.inspection {
            case .tracked, .untracked, .directorySymbolicLink, .nonRegular, .vanished:
                // The merge clears every row at or under `path`. Here only the row at `path` may go: a
                // row under it, listed or added earlier in this batch, needs the whole merge.
                if index.hasRows(under: path) { return nil }
                if patch.rows.contains(where: { $0.row != nil && CorpusWatchRequest.contains($0.path, under: path)
                                                && $0.path != path }) { return nil }
                if current(path) != nil { set(path, nil) }
            case .directory, .unreadable:
                break
            }

            if let write = verifiedWrites[change.url], write.seq > readGeneration {
                if CorpusWalker.tracksReadState(write.after) {
                    if case let .tracked(entry) = change.inspection {
                        guard LibraryIndexPath(entry.url).value == path else { return nil }
                        set(path, Self.row(entry, tagNames: write.after, labelNumber: write.afterLabel))
                    } else if let base = index.position(of: path).map({ files[$0] }) {
                        set(path, Self.rebuilt(base, after: write.after, afterLabel: write.afterLabel))
                    }
                }
                continue
            }

            switch change.inspection {
            case let .tracked(entry):
                // The walker's entry is always for the path it inspected; if not, the row's own path
                // decides where it goes, and only the merge places it.
                guard LibraryIndexPath(entry.url).value == path else { return nil }
                let row = Self.row(entry, tagNames: entry.tagNames, labelNumber: entry.labelNumber)
                set(path, row)
                if let prior = index.position(of: path).map({ files[$0] }), prior.tags != row.tags {
                    patch.external.append(ExternalTagChange(url: row.url, old: prior.tags, new: row.tags))
                }
            case .untracked, .directorySymbolicLink, .nonRegular, .vanished:
                break
            case let .unreadable(failure):
                patch.failures.append(failure)
            case .directory:
                patch.folderFailures += 1
            }
        }
        return patch
    }

    /// Put a patch's rows into `files` in place: a replacement keeps its position, a removal closes up,
    /// and a new row goes where the listed order puts it. Publishes once, and only if a row changed.
    func commit(_ rows: [(path: String, row: ArchiveFile?)]) {
        let index = rowIndexForPatch()
        var replacements: [(position: Int, row: ArchiveFile)] = []
        var removals: [Int] = []
        var additions: [ArchiveFile] = []
        var changed: [(path: String, old: ArchiveFile?, new: ArchiveFile?)] = []
        for (path, row) in rows {
            let position = index.position(of: path)
            let old = position.map { files[$0] }
            if old == nil, row == nil { continue }
            if let old, let row, old == row { continue }
            changed.append((path, old, row))
            switch (position, row) {
            case let (p?, r?): replacements.append((p, r))
            case let (p?, nil): removals.append(p)
            case let (nil, r?): additions.append(r)
            case (nil, nil): break
            }
        }
        guard !changed.isEmpty else { return }
        filesRevision &+= 1
        for (position, row) in replacements { files[position] = row }
        if !removals.isEmpty || !additions.isEmpty {
            for position in removals.sorted(by: >) { files.remove(at: position) }
            for row in additions {
                var lo = 0, hi = files.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if Self.listedBefore(files[mid].path, row.path) { lo = mid + 1 } else { hi = mid }
                }
                files.insert(row, at: lo)
            }
            invalidateRowIndex()
        }
        for c in changed { pendingChange.record(path: c.path, old: c.old, new: c.new) }
    }

    /// Replace every row: a walk, a warm snapshot, the whole-library merge.
    func replaceFiles(_ next: [ArchiveFile]) {
        filesRevision &+= 1
        files = next
        pendingChange.markWhole()
        invalidateRowIndex()
    }

    /// What changed since the last call (see `LibraryChangeSet`), and start afresh.
    func takeChange() -> LibraryChangeSet {
        var change = pendingChange
        change.fromRevision = pendingChangeFrom
        change.toRevision = filesRevision
        pendingChange = LibraryChangeSet()
        pendingChangeFrom = filesRevision
        return change
    }

    func invalidateRowIndex() {
        rowIndex = nil
        rowIndexGeneration &+= 1
        rowIndexBuild?.cancel()
        rowIndexBuild = nil
        guard files.count >= 1_000 else { return }   // small libraries build it when asked, in no time
        // Built off the main actor in the quiet after a publish, so the first change after a walk finds it.
        let generation = rowIndexGeneration, snapshot = files
        rowIndexBuild = Task { [weak self] in
            let built = await Task.detached(priority: .utility) {
                ReaderStages.measure("library.rowIndex") { LibraryRowIndex(snapshot) }
            }.value
            guard let self, self.rowIndexGeneration == generation else { return }
            self.rowIndex = built
            self.rowIndexBuild = nil
        }
    }

    /// The row index for `files`, built here if the background build has not finished.
    func rowIndexForPatch() -> LibraryRowIndex {
        if let rowIndex { return rowIndex }
        let built = ReaderStages.measure("library.rowIndex") { LibraryRowIndex(files) }
        rowIndex = built
        rowIndexGeneration &+= 1      // a background build of the same rows is no longer needed
        rowIndexBuild?.cancel()
        rowIndexBuild = nil
        return built
    }

    /// The rows at these paths, in the order given; a path the library does not list is left out. Uses
    /// the row index when it is built, so the inspector's lookup is not a scan of every row.
    func files(atPaths paths: [String]) -> [ArchiveFile] {
        guard !paths.isEmpty else { return [] }
        if let rowIndex {
            return paths.compactMap { path in rowIndex.position(of: path).map { files[$0] } }
        }
        if paths.count == 1 { return files.first { $0.path == paths[0] }.map { [$0] } ?? [] }
        let wanted = Set(paths)
        var found: [String: ArchiveFile] = [:]
        for f in files where wanted.contains(f.path) { found[f.path] = f }
        return paths.compactMap { found[$0] }
    }

    func finishApply(failures: [CorpusReadFailure], folderFailures: Int,
                             changes: CorpusWatchChangeSet, readGeneration: UInt64) {
        let nextFiles = files
        if !failures.isEmpty || folderFailures > 0 {
            let synthetic = CorpusScanResult(entries: [], unreadable: failures,
                                             directoryErrors: (0..<folderFailures).map {
                                                 CorpusReadFailure(url: root ?? URL(fileURLWithPath: "/"),
                                                                   reason: "live subtree could not be read (\($0))")
                                             },
                                             filesSeen: 0, vanishedMidScan: 0,
                                             rootUnreadable: false, cancelled: false)
            if let failure = DiscoveryHealth.failure(for: synthetic, root: .heldStill) {
                phase = .degraded(failure, asOf: lastSettled)
            }
        } else if nextFiles.isEmpty, !changes.paths.isEmpty || !changes.subtrees.isEmpty {
            // A path-local read cannot maintain the full walk's exact `filesSeen` denominator. If a
            // live edit empties the tracked library, establish it before the empty-state UI says
            // "folder empty" or "none of N are tagged" (e.g. launch scanned 0, then an untracked file
            // was created). This rare boundary is one coalesced root pass, never per-event polling.
            requestRootRescan(urgent: false)
        }

        // Live reads are serialized with full walks and with one another. Once a live read stamped
        // after a verified write has merged, no older operation remains that could overwrite that
        // write, so its ordering guard can be retired. Without this, a healthy watcher plus no manual
        // rescans would retain one entry for every Reader edit for the process's entire lifetime.
        verifiedWrites = verifiedWrites.filter { $0.value.seq > readGeneration }
    }

    @discardableResult
    func flushWatcherForTesting() -> Bool { watcher?.flushSync() ?? false }

    func receiveWatchRequestForTesting(_ request: CorpusWatchRequest) {
        receiveWatchRequest(request, rootGeneration: rootGeneration)
    }

#if DEBUG
    /// Deterministic race seam: capture a watch-read timestamp, interleave a verified write, then
    /// deliver the already-read result without racing real threads in a unit test.
    func beginWatchReadForTesting() -> UInt64 { clock += 1; return clock }

    func finishWatchReadForTesting(_ changes: CorpusWatchChangeSet, readGeneration: UInt64) {
        apply(changes, readGeneration: readGeneration)
    }

    var verifiedWriteCountForTesting: Int { verifiedWrites.count }

    /// Send every watch batch through the whole-library merge: the oracle the row patch is tested against.

    /// Lets a NavigationModel write-safety test model rows already published from a warm cache.
    func replaceFilesForTesting(_ replacement: [ArchiveFile]) { replaceFiles(replacement) }

    func closeLibraryIndexForTesting() async { await libraryIndex?.close() }
#endif

    /// Build the row list from a completed pass. Two rules, and both are the point of this wave.
    ///
    /// 1. **A pass whose absences are not authoritative keeps every unseen existing row** (plan
    ///    §5.13 tier 1 / §7a.3). That includes a directly-unreadable file, every descendant of a
    ///    directory the enumerator could not enter, and a clean-looking short walk whose root changed
    ///    underneath it. "I could not reach it" must not render as "it is gone". A third-party tag
    ///    removal may therefore remain visible until the next clean pass — the deliberately conservative
    ///    answer when the same pass cannot prove absence.
    /// 2. **A verified write newer than this pass's start wins** (the §7a.2 ordering guard above).
    func merged(pass: DiscoveryPass, generation: UInt64,
                        absenceIsAuthoritative: Bool) -> [ArchiveFile] {
        let result = pass.result
        var out: [ArchiveFile] = []
        out.reserveCapacity(result.entries.count)
        var placed = Set<LibraryIndexPath>()

        for entry in result.entries {
            placed.insert(LibraryIndexPath(entry.url))
            if let write = verifiedWrites[entry.url], write.seq > generation {
                // The walk read this file BEFORE the write landed; the write's verified re-read wins.
                guard CorpusWalker.tracksReadState(write.after) else { continue }
                out.append(Self.row(entry, tagNames: write.after, labelNumber: write.afterLabel))
            } else {
                guard CorpusWalker.tracksReadState(entry.tagNames) else { continue }
                out.append(Self.row(entry, tagNames: entry.tagNames, labelNumber: entry.labelNumber))
            }
        }

        if !absenceIsAuthoritative {
            for row in files where !placed.contains(LibraryIndexPath(row.url)) {
                out.append(row)
            }
        }

        // GC: an override this pass has now overtaken is finished. Anything newer than the pass stays,
        // so a *second* stale pass cannot resurrect a pre-write value either.
        verifiedWrites = verifiedWrites.filter { $0.value.seq > generation }
        return out
    }

}
