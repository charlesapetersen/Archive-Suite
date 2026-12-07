import Foundation
import ArchiveCoreUI
import Combine
import os
import ArchiveCore

extension ArchiveLibrary {
    // MARK: - Starting and re-running discovery

    /// Start (or restart) discovery within a scope. `nil` clears the library.
    ///
    /// Note what is gone with Spotlight: there is no whole-Mac scope any more. The old `nil`-scope
    /// branch set `NSMetadataQueryLocalComputerScope` and was documented "future use" — dead code that
    /// only a Spotlight index could have served, and walking the whole Mac is not something this app
    /// should ever do.
    func start(scope: URL?, markerGUID: UUID? = nil, catalogueInstance: UUID? = nil,
               itemTypeColours: ItemTypeColors = .none) {
        jpegScanCancellation?.cancel()
        jpegScanCancellation = nil
        jpegScanGeneration &+= 1
        jpegPartnerIndex = nil
        jpegPartnerScanStatus = .notConfigured
        watchCancellation?.cancel()
        watchCancellation = nil
        indexPreparation?.cancel(); indexPreparation = nil
        indexCommit?.cancel(); indexCommit = nil
        stopWatcher()
        inFlight?.cancel()
        inFlight = nil
        cancelScanStallDeadline()
        scheduledRootRescan?.cancel()
        scheduledRootRescan = nil
        pendingWatchRequest = CorpusWatchRequest()
        queuedRootRescan = false
        queuedRootRescanIsUrgent = false
        watchWorkInFlight = false       // any old completion is rejected by `rootGeneration`
        rootGeneration &+= 1
        // Invalidate a completion from the preceding root immediately. An indexed start does async
        // cache preparation before its own `beginScan`; without this bump the old pass still matched
        // `currentScan` during that gap and could publish old-root rows into the new root.
        clock &+= 1
        currentScan = clock
        self.catalogueInstance = scope == nil ? nil : catalogueInstance
        didSettleLegacyDiscovery = false
        catalogueCompanionsSeen = 0
        catalogueCompanionFolders = [:]
        catalogueReader = nil
        catalogueSnapshot = nil
        cataloguePass = nil
        cataloguePublishes &+= 1
        catalogueRowsRevision = nil
        replaceFiles([])
        // The old root's list will never catch up; each waiter checks the root it saved under.
        fireCatalogueCatchUpWaiters()
        verifiedWrites.removeAll()      // no override may leak across roots
        lastSettled = nil
        lastRootScanStartedAt = nil
        liveUpdateFailure = nil
        cachedIndexEntries = [:]
        indexRoot = scope.flatMap { url in
            markerGUID.map { LibraryIndexRoot(path: LibraryIndexPath(url).value, markerGUID: $0) }
        }
        root = scope
        rootItemTypeColours = scope == nil ? .none : itemTypeColours
        rootDiscoveryPrefix = scope.map { url in
            // Falls back to the caller's spelling rather than to nil for the same reason the primitive
            // does not probe openability: `realpath` fails only when the path does not resolve at all,
            // and a root that has momentarily gone away still needs a spelling to compare with.
            LibraryIndexPath(CorpusWalker.discoveredPathPrefix(for: url) ?? LibraryIndexPath(url).value)
        }
        guard let scope else {
            phase = .noRoot
            scopeDescription = "No folder selected"
            return
        }
        refreshJPEGPartnerIndex(scope: scope)
        scopeDescription = scope.lastPathComponent
        phase = .firstScan(done: 0, seen: 0)
        // Off the main thread, and the walk below waits behind it rather than the main thread waiting
        // on its `open(2)` — see `startWatcher(root:holdingDiscovery:)`. The warm-start snapshot is
        // deliberately NOT held: it comes from the cache database, not from the watched volume.
        startWatcher(root: scope, holdingDiscovery: true)
        if usesPersistedIndex, let indexRoot, let libraryIndex {
            prepareInitialIndexedScan(root: scope, indexRoot: indexRoot, index: libraryIndex,
                                      rootGeneration: rootGeneration)
        } else {
            beginScan(root: scope)
        }
    }

    /// Whether this root may use the persisted warm-start cache at all.
    ///
    /// Fixture roots must answer NO on **every** path that starts a pass, not just the first one:
    /// they stay synchronous (`beginScan`'s fixture branch finishes before the caller returns, which
    /// is the contract the deep-link/UI fixture tests are calibrated against) and they never open the
    /// real Application Support database. Gating only `start(scope:)` left ⌘⌥R — `rescan()` →
    /// `requestRootRescan` → `drainWatchWork` — going through the async indexed path, which both
    /// broke that synchrony and let a unit test write the owner's live cache.
    /// ⚠️ The exception below is what makes the fixture lane's warm start possible **and** is the only
    /// way a fixture root can reach a persisted cache: `fixtureIndexOverride` is true only when the
    /// launch named a scratch database, which the initialiser has already substituted for the real one.
    var usesPersistedIndex: Bool {
        guard !usesCatalogue else { return false }
#if DEBUG
        if isFixtureRoot, !fixtureIndexOverride { return false }
#endif
        return indexRoot != nil && libraryIndex != nil
    }

#if DEBUG
    /// Whether this process is pinned to a fixture root. One spelling, so the several behaviours that
    /// key off it (no persisted index, a synchronous walk, an inline watcher start) cannot drift apart.
    var isFixtureRoot: Bool {
        defaults.string(forKey: Self.fixtureRootKey) != nil
    }

    /// How long to hold a fixture root's asynchronous pass once its warm rows are on screen.
    ///
    /// Zero — no hold — unless the launch asked for one AND pinned a scratch cache, because a hold is
    /// meaningless without warm rows to hold it over. See `beginScan` for where it is applied and why
    /// it must precede the stall deadline.
    var fixtureScanHold: TimeInterval {
        guard isFixtureRoot, fixtureIndexOverride else { return 0 }
        return max(0, defaults.double(forKey: Self.fixtureScanHoldKey))
    }
#endif

    /// RootChanged/Mount/Unmount must go back through the bookmark owner rather than assuming the old
    /// path still names the granted directory. `NavigationModel` installs this before starting a root.
    func setRootResolver(_ resolver: @escaping @MainActor () -> ResolvedLibraryRoot?) {
        rootResolver = resolver
    }

    /// Re-walk the current root, keeping the rows already on screen (File ▸ Rescan Archive Folder, ⌘⌥R).
    ///
    /// `CorpusWatcher` normally applies external changes live. This explicit path remains the immediate
    /// recovery control for a journal-less volume and the operator's way to demand a full proof now.
    func rescan() {
        guard let root else { return }
        ReaderLog.library.info("Manual archive rescan requested")
        refreshJPEGPartnerIndex(scope: root)
        retryWatcherIfNeeded(root: root)
        requestRootRescan(urgent: true)
    }

    /// Bring the catalogue list up to date after the Reader's own catalogue write, which FSEvents marks
    /// `OwnEvent` and drops: the written root-relative paths go through the same revision as an event batch
    /// (`startCatalogueRevision`), which falls back to a full pass whenever it declines. Without a catalogue
    /// pass to revise, this is `rescan()` (W49.reader-catalogue-edit-revise).
    ///
    /// `caughtUp` is called once the published list and snapshot cover these paths: a revision that took this
    /// request, or a full pass begun after it, has been adopted. An edit made after that is based on what was
    /// written rather than on the record the save replaced (W49.reader-catalogue-edit-patch). Other work queued
    /// behind it does not hold it up. Without a pass to revise, it is called at once.
    func reviseCatalogue(relativePaths: [String], caughtUp: (@MainActor () -> Void)? = nil) {
        guard usesCatalogue, let rootPath = cataloguePass?.rootPath, !relativePaths.isEmpty else {
            rescan()
            caughtUp?()
            return
        }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        pendingWatchRequest.merge(CorpusWatchRequest(paths: CorpusWatchPathSet(relativePaths.map { prefix + $0 })))
        catalogueRequestSerial &+= 1
        if let caughtUp { catalogueCatchUpWaiters.append((catalogueRequestSerial, caughtUp)) }
        drainWatchWork()
    }

    /// The published list now covers every `reviseCatalogue` request up to `serial`: call their waiters.
    func noteCatalogueCovered(through serial: UInt64) {
        catalogueCoveredSerial = max(catalogueCoveredSerial, serial)
        guard catalogueCatchUpWaiters.contains(where: { $0.serial <= catalogueCoveredSerial }) else { return }
        let due = catalogueCatchUpWaiters.filter { $0.serial <= catalogueCoveredSerial }
        catalogueCatchUpWaiters.removeAll { $0.serial <= catalogueCoveredSerial }
        for waiter in due { waiter.body() }
    }

    func fireCatalogueCatchUpWaiters() {
        guard !catalogueCatchUpWaiters.isEmpty else { return }
        let waiters = catalogueCatchUpWaiters
        catalogueCatchUpWaiters = []
        for waiter in waiters { waiter.body() }
    }

    /// The journal-unavailable fallback. There is intentionally no periodic timer competing with the
    /// content indexer: activation retries the stream, and re-walks only when the last clean settle is
    /// older than five minutes. Explicit ⌘⌥R remains available at any age.
    func revalidateOnActivation(now: Date = Date(), staleAfter: TimeInterval = 5 * 60) {
        guard let root, watcher == nil else { return }   // a live stream needs no polling at all
        // The retry cannot report synchronously any more — its `FSEventStreamCreate` opens the root off
        // the main thread (`W26.fsev-fu1`) — so the catch-up walk for a stream that DOES come back is
        // requested by the start's own completion (`owesCatchUpPass`) rather than from here. What is
        // left here is the volume that stays journal-less: re-walk only once the snapshot is stale.
        retryWatcherIfNeeded(root: root)
        guard let lastSettled, now.timeIntervalSince(lastSettled) >= staleAfter else { return }
        refreshJPEGPartnerIndex(scope: root)
        requestRootRescan(urgent: true)
    }

    /// Build the sibling JPEG index without tags or image reads. A scope that is still the old MAIN
    /// folder cannot reach the sibling, so it is reported as needing a common-parent re-grant instead
    /// of being mistaken for a clean no-partner result.
    func refreshJPEGPartnerIndex(scope: URL) {
        jpegScanCancellation?.cancel()
        let cancellation = CorpusWatchCancellation()
        jpegScanCancellation = cancellation
        jpegScanGeneration &+= 1
        let generation = jpegScanGeneration
        let rootGeneration = self.rootGeneration
        let layout = ReaderArchiveLayout(grantedRoot: scope)
        jpegPartnerIndex = nil
        guard !layout.needsCommonParentGrant else {
            jpegPartnerScanStatus = .needsCommonParentGrant
            return
        }
        jpegPartnerScanStatus = .scanning
        let jpegRoot = layout.jpegRoot
        let mayUsePersistedIndex: Bool
#if DEBUG
        mayUsePersistedIndex = !isFixtureRoot || fixtureIndexOverride
#else
        mayUsePersistedIndex = true
#endif
        let indexRoot = mayUsePersistedIndex ? self.indexRoot : nil
        let libraryIndex = mayUsePersistedIndex ? self.libraryIndex : nil
        let thread = Thread { [weak self] in
            let holdsScope = scope.startAccessingSecurityScopedResource()
            defer { if holdsScope { scope.stopAccessingSecurityScopedResource() } }
            let siblings: [String]
            do {
                siblings = try FileManager.default.contentsOfDirectory(atPath: scope.path)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.finishJPEGPartnerScan(nil, status: .incomplete,
                                                    generation: generation, rootGeneration: rootGeneration)
                    }
                }
                return
            }
            guard siblings.contains(ReaderArchiveLayout.jpegDirectoryName) else {
                let empty = JPEGPartnerIndex(jpegRootPath: jpegRoot.path, candidates: [],
                                             isClean: true, filesSeen: 0)
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.persistAndPublishJPEGPartnerIndex(empty, jpegRoot: jpegRoot,
                                                                scan: nil, indexRoot: indexRoot,
                                                                libraryIndex: libraryIndex,
                                                                generation: generation,
                                                                rootGeneration: rootGeneration)
                    }
                }
                return
            }
            guard let rootPath = CorpusWalker.discoveredPathPrefix(for: scope),
                  let jpegPath = CorpusWalker.discoveredPathPrefix(for: jpegRoot),
                  ReaderArchiveLayout.isContained(path: jpegPath, underRootPath: rootPath) else {
                DispatchQueue.main.async { [weak self] in
                    self?.finishJPEGPartnerScan(nil, status: .incomplete, generation: generation,
                                                rootGeneration: rootGeneration)
                }
                return
            }
            let scan = CorpusWalker.scanFingerprints(root: jpegRoot, followFileSymlinks: false,
                                                       isCancelled: { cancellation.isCancelled })
            let fresh = JPEGPartnerIndex(jpegRoot: jpegRoot, scan: scan)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.persistAndPublishJPEGPartnerIndex(fresh, jpegRoot: jpegRoot,
                                                            scan: scan, indexRoot: indexRoot,
                                                            libraryIndex: libraryIndex,
                                                            generation: generation,
                                                            rootGeneration: rootGeneration)
                }
            }
        }
        thread.name = "ArchiveReader.JPEGPartnerIndex"
        thread.qualityOfService = .utility
        thread.start()
    }

    func persistAndPublishJPEGPartnerIndex(_ fresh: JPEGPartnerIndex, jpegRoot: URL,
                                                   scan: CorpusFingerprintScanResult?,
                                                   indexRoot: LibraryIndexRoot?, libraryIndex: LibraryIndex?,
                                                   generation: UInt64, rootGeneration: UInt64) {
        guard generation == jpegScanGeneration, rootGeneration == self.rootGeneration else {
            return
        }
        guard let scan, let indexRoot, let libraryIndex else {
            finishJPEGPartnerScan(fresh, status: fresh.isClean ? .ready : .incomplete,
                                  generation: generation, rootGeneration: rootGeneration)
            return
        }
        Task {
            let result: JPEGPartnerIndex
            do {
                result = try await libraryIndex.revalidatedJPEGPartnerIndex(
                    for: indexRoot, jpegRoot: jpegRoot, scan: scan
                )
            } catch {
                NSLog("LibraryIndex: could not persist JPEG partner index: \(error)")
                result = fresh
            }
            finishJPEGPartnerScan(result, status: result.isClean ? .ready : .incomplete,
                                  generation: generation, rootGeneration: rootGeneration)
        }
    }

    func finishJPEGPartnerScan(_ result: JPEGPartnerIndex?, status: JPEGPartnerScanStatus,
                                       generation: UInt64, rootGeneration: UInt64) {
        guard generation == jpegScanGeneration, rootGeneration == self.rootGeneration else { return }
        jpegPartnerIndex = result
        jpegPartnerScanStatus = status
        jpegScanCancellation = nil
    }

    func prepareInitialIndexedScan(root: URL, indexRoot: LibraryIndexRoot,
                                           index: LibraryIndex, rootGeneration: UInt64) {
        indexPreparation = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let snapshot: LibraryIndexSnapshot
            do {
                snapshot = try await index.snapshot(for: indexRoot)
            } catch is CancellationError {
                return
            } catch {
                NSLog("LibraryIndex: warm start unavailable: \(error)")
                guard let self, !Task.isCancelled, rootGeneration == self.rootGeneration else { return }
                self.indexPreparation = nil
                self.beginScan(root: root)
                return
            }
            guard let self, !Task.isCancelled, rootGeneration == self.rootGeneration else { return }
            self.cachedIndexEntries = snapshot.entries
            self.publishWarmSnapshot(snapshot)

            do {
                let scan = try await index.beginScan(root: indexRoot)
                guard !Task.isCancelled, rootGeneration == self.rootGeneration else { return }
                self.indexPreparation = nil
                self.beginScan(root: root, cached: snapshot.entries, indexScan: scan)
            } catch is CancellationError {
                return
            } catch {
                NSLog("LibraryIndex: scan provenance unavailable: \(error)")
                guard !Task.isCancelled, rootGeneration == self.rootGeneration else { return }
                self.indexPreparation = nil
                // Revalidate against the loaded map even when persistence is unavailable; stat/ctime
                // still proves which raw-tag rows are reusable, and disk remains the sole truth.
                self.beginScan(root: root, cached: snapshot.entries)
            }
        }
    }

    func prepareSubsequentIndexedScan(root: URL) {
        guard indexPreparation == nil, let indexRoot, let index = libraryIndex else {
            if indexRoot == nil || libraryIndex == nil { beginScan(root: root) }
            return
        }
        let rootGeneration = self.rootGeneration
        let cached = cachedIndexEntries
        indexPreparation = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let scan = try await index.beginScan(root: indexRoot)
                guard let self, !Task.isCancelled, rootGeneration == self.rootGeneration else { return }
                self.indexPreparation = nil
                self.beginScan(root: root, cached: cached, indexScan: scan)
            } catch is CancellationError {
                return
            } catch {
                NSLog("LibraryIndex: could not start persisted revalidation: \(error)")
                guard let self, !Task.isCancelled, rootGeneration == self.rootGeneration else { return }
                self.indexPreparation = nil
                self.beginScan(root: root, cached: cached)
            }
        }
    }

    func publishWarmSnapshot(_ snapshot: LibraryIndexSnapshot) {
        // Cache rows hold the paths the WALKER wrote, so containment is against the walker's spelling
        // of the root and not the caller's. Against `LibraryIndexPath(root)` this filter emptied
        // `warm` on every launch under any root whose spelling differs from its resolved one — the
        // guard below still passed on a non-nil `asOf`, so a fully warm root showed zero files until
        // the whole revalidation walk finished. (`W26.symroot-fu1`; `reverifyCacheRows` in
        // `NavigationModel` is the same comparison on the write path and had to move with this one.)
        guard root != nil, let rootPath = rootDiscoveryPrefix else { return }
        let warm = snapshot.entries.values
            .filter { entry in
                guard LibraryIndexPath(entry.path).isContained(in: rootPath) else { return false }
                let relative = String(decoding: entry.path.utf8.dropFirst(rootPath.value.utf8.count), as: UTF8.self)
                return !PreservationCopy.isPayloadPath(relative)
            }
            .filter(\.tracked)
            .map { row($0, provenance: .cache(asOf: snapshot.asOf)) }
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        guard !warm.isEmpty || snapshot.asOf != nil else { return } // truly cold root
        replaceFiles(warm)
        lastSettled = snapshot.asOf
        phase = .revalidating(asOf: snapshot.asOf)
    }

    func beginScan(root: URL, cached: [LibraryIndexPath: LibraryIndexEntry] = [:],
                           indexScan: LibraryIndexScan? = nil) {
        // `W26.fsev` requires the stream to be watching before the walk reads anything, or a change in
        // between is lost for good. Since `W26.fsev-fu1` the stream comes up off the main thread, so
        // the *walk* waits here — one deferred call — instead of the main thread waiting on `open(2)`.
        // `drainWatchWork` is gated on the same flag, so at most this one pass can ever be waiting.
        if watcherStartHoldsDiscovery {
            passWaitingForWatcher = { [weak self] in
                self?.beginScan(root: root, cached: cached, indexScan: indexScan)
            }
            return
        }
#if DEBUG
        rootScanStartsForTesting += 1
#endif
        clock += 1
        let generation = clock
        let rootGeneration = self.rootGeneration
        currentScan = generation
        let token = ScanCancellation()
        inFlight = token
        lastRootScanStartedAt = Date()

        if let catalogueInstance {
            beginCatalogueScan(root: root, instance: catalogueInstance, generation: generation,
                               rootGeneration: rootGeneration, token: token)
            return
        }

#if DEBUG
        // A fixture root scans SYNCHRONOUSLY — same walker, same predicate, same failure accounting;
        // only the delivery thread differs. That distinction is the whole point: pre-W26 this key
        // selected a different discovery *mechanism* (the `#if DEBUG` fixture loader), which is how a
        // Release build shipped with no filesystem discovery at all. Two shipped tests
        // (`DocumentPageLinkTests`, `RootMarkerStateTests`) assert on `files` the moment
        // `NavigationModel()` returns, and the XCUITest fixture lane's `waitForRows` timings were
        // calibrated against a synchronous load.
        // Through `isFixtureRoot`, NOT a second direct read: the property's own comment promises "one
        // spelling, so the several behaviours that key off it cannot drift apart", and this line was the
        // counter-example — three call sites, two spellings, and only two of them injectable.
        //
        // `fixtureIndexOverride` is the ONE fixture root that must not take this branch: a synchronous
        // `LibraryScan.pass` neither consults `cached` nor leaves a `.revalidating` window, so a lane
        // pinned to a scratch warm-start database would have had its warm start compiled away
        // (`W26.verify-fu2`). Every other fixture test sets no index key and keeps this path exactly.
        if isFixtureRoot, !fixtureIndexOverride {
            finish(LibraryScan.pass(root: root, isCancelled: { token.isCancelled }),
                   generation: generation, rootGeneration: rootGeneration, indexScan: nil)
            return
        }
        // The warm-start UI check's stall hook. Deliberately BEFORE `armScanStallDeadline`: this delay
        // is the test's own, so reporting it as "the archive folder has not answered" would be a lie
        // the app tells about itself. `inFlight` is already set, so `drainWatchWork` correctly refuses
        // to start a competing pass while this one is waiting, and a root switch or a newer pass drops
        // it through the same generation guards every other deferred completion goes through.
        if fixtureScanHold > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + fixtureScanHold) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !token.isCancelled,
                          generation == self.currentScan,
                          rootGeneration == self.rootGeneration else { return }
                    self.startAsyncPass(root: root, cached: cached, indexScan: indexScan,
                                        generation: generation, rootGeneration: rootGeneration,
                                        token: token)
                }
            }
            return
        }
#endif
        startAsyncPass(root: root, cached: cached, indexScan: indexScan,
                       generation: generation, rootGeneration: rootGeneration, token: token)
    }

    func beginCatalogueScan(root: URL, instance: UUID, generation: UInt64,
                                    rootGeneration: UInt64, token: ScanCancellation) {
        armScanStallDeadline(generation: generation)
        // The previous pass's reads make each unchanged PDF and companion cheap to check again. The first pass
        // of a root has none, so it starts from the saved cache, whose rows it also shows at once.
        let memory = cataloguePass?.snapshot?.memory
        let writer = catalogueCacheWriter
        // The walk reads every file after this point, so it covers every save requested so far.
        let covers = catalogueRequestSerial
        let loadsWarm = cataloguePass == nil && files.isEmpty
        let thread = Thread { [weak self] in
            let warm = loadsWarm ? writer.flatMap { ReaderCatalogueCache.load(from: $0.directory, instance: instance) } : nil
            let pass = ReaderCatalogueScan.run(root: root, instance: instance, memory: memory, warm: warm,
                                               isCancelled: { token.isCancelled },
                                               onWarm: { [weak self] rows, asOf in
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.publishWarmCatalogue(rows, asOf: asOf, generation: generation, rootGeneration: rootGeneration)
                    }
                }
            }, onProgress: { [weak self] seen in
                DispatchQueue.main.async { [weak self] in
                    self?.reportProgress(generation: generation, found: 0, seen: seen)
                }
            })
            let cache = writer == nil || token.isCancelled ? nil : pass.cache(instance: instance)
            Task { @MainActor [weak self] in
                guard let self, !token.isCancelled,
                      self.rootGeneration == rootGeneration, self.currentScan == generation else { return }
                self.cancelScanStallDeadline()
                if let snapshot = pass.snapshot {
                    await ReaderCataloguePairMemory.shared.remember(snapshot: snapshot)
                }
                guard !token.isCancelled,
                      self.rootGeneration == rootGeneration, self.currentScan == generation else { return }
                self.adoptCataloguePass(pass, cache: cache)
                let phase = DiscoveryHealth.phase(after: pass.health, root: pass.rootStability,
                                                  finishedAt: Date(), lastSettled: self.lastSettled)
                self.publishFinishedPass(pass.rows, next: phase, generation: generation)
                self.catalogueRowsRevision = self.filesRevision
                self.noteCatalogueCovered(through: covers)
            }
        }
        thread.name = "ArchiveReader.CatalogueScan"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// The saved list, shown while the first pass of a launch revalidates it: the catalogue counterpart of
    /// `publishWarmSnapshot`. Its rows are as of the cache and carry `.cache` provenance; the reader and snapshot
    /// stay unset, so nothing can be edited from them until the disk pass lands.
    func publishWarmCatalogue(_ rows: [ArchiveFile], asOf: Date, generation: UInt64, rootGeneration: UInt64) {
        guard rootGeneration == self.rootGeneration, generation == currentScan, inFlight != nil,
              cataloguePass == nil, files.isEmpty, !rows.isEmpty else { return }
        replaceFiles(rows)
        lastSettled = asOf
        if stalledScan == nil { phase = .revalidating(asOf: asOf) }
    }

    func adoptCataloguePass(_ pass: ReaderCatalogueScan, cache: ReaderCatalogueCache?,
                                    savingAfter delay: TimeInterval = 0) {
        catalogueReader = pass.reader
        catalogueSnapshot = pass.snapshot
        cataloguePass = pass
        cataloguePublishes &+= 1
        if let cache { catalogueCacheWriter?.save(cache, after: delay) }
    }

    /// Revise the last catalogue pass for one event batch, off the main thread. Falls back to a full pass when
    /// there is no pass to revise or the revision declines (`ReaderCatalogueScan.revise`).
    func startCatalogueRevision(root: URL, request: CorpusWatchRequest) {
        guard let pass = cataloguePass, let instance = catalogueInstance, pass.snapshot != nil else {
            requestRootRescan(urgent: false)
            return
        }
        watchWorkInFlight = true
        let rootGeneration = self.rootGeneration
        let publishes = cataloguePublishes
        let covers = catalogueRequestSerial   // every request merged so far is in `request`
        let cancellation = CorpusWatchCancellation()
        watchCancellation = cancellation
        let writes = catalogueCacheWriter != nil
        let paths = Array(request.paths), subtrees = Array(request.subtrees)
        let thread = Thread { [weak self] in
            let holdsScope = root.startAccessingSecurityScopedResource()
            defer { if holdsScope { root.stopAccessingSecurityScopedResource() } }
            let revised = cancellation.isCancelled ? nil
                : ReaderCatalogueScan.revise(pass, root: root, paths: paths, subtrees: subtrees,
                                             isCancelled: { cancellation.isCancelled })
            let cache = writes ? revised?.cache(instance: instance) : nil
            Task { @MainActor [weak self] in
                // Only what the revision read again: every other pair is as the last pass remembered it.
                if let revised, let snapshot = revised.snapshot, !cancellation.isCancelled {
                    await ReaderCataloguePairMemory.shared.remember(snapshot.rememberablePairs(at: revised.rereadPaths),
                                                                    instance: snapshot.rootInstanceID)
                }
                self?.finishCatalogueRevision(revised, cache: cache, rootGeneration: rootGeneration, publishes: publishes,
                                              covers: covers)
            }
        }
        thread.name = "ArchiveReader.CatalogueRevision"
        thread.qualityOfService = .utility
        thread.start()
    }

    func finishCatalogueRevision(_ revised: ReaderCatalogueScan?, cache: ReaderCatalogueCache?,
                                         rootGeneration: UInt64, publishes: UInt64, covers: UInt64) {
        guard rootGeneration == self.rootGeneration else { return }
        watchWorkInFlight = false
        watchCancellation = nil
        if let revised, publishes == cataloguePublishes, inFlight == nil {
            adoptCataloguePass(revised, cache: cache, savingAfter: 30)
            // Only the rows the revision made again, so the row index and the presentation are patched rather
            // than rebuilt for every row (W49.reader-catalogue-edit-patch). The patch applies only to the rows
            // of the pass it revised; anything else on screen takes the whole list.
            ReaderStages.measure("library.apply (catalogue batch)") {
                if let changes = revised.rowChanges, catalogueRowsRevision == filesRevision {
                    commit(changes.map { ($0.path, $0.row) })
                } else {
                    replaceFiles(revised.rows)
                }
            }
            catalogueRowsRevision = filesRevision
            noteCatalogueCovered(through: covers)
        } else {
            requestRootRescan(urgent: false)
        }
        drainWatchWork()
    }

    /// Hand a pass to another thread. Split out of `beginScan` so the DEBUG stall hook above can defer
    /// exactly this — arming included — and nothing else.
    func startAsyncPass(root: URL, cached: [LibraryIndexPath: LibraryIndexEntry],
                                indexScan: LibraryIndexScan?, generation: UInt64,
                                rootGeneration: UInt64, token: ScanCancellation) {
        // Everything below here hands the walk to another thread and cannot be waited on. Arm the
        // stall deadline first, and only here: the fixture branch in `beginScan` has already finished,
        // and its `watcherStartHoldsDiscovery` branch has not started anything yet (the stream's own
        // deadline covers that interval).
        armScanStallDeadline(generation: generation)
        // Progress only — NOT rows. See `finish`: rows are published once per pass, atomically.
        let onBatch: @Sendable (CorpusScanBatch) -> Void = { [weak self] batch in
            let found = batch.entries.filter { CorpusWalker.tracksReadState($0.tagNames) }.count
            let seen = batch.filesSeen
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.reportProgress(generation: generation,
                                                                found: found, seen: seen) }
            }
        }
        let completion: @Sendable (DiscoveryPass) -> Void = { [weak self] pass in
            MainActor.assumeIsolated {
                self?.finish(pass, generation: generation, rootGeneration: rootGeneration,
                             indexScan: indexScan)
            }
        }
        if indexScan != nil || !cached.isEmpty {
            indexedScanStarter(IndexedLibraryScanRequest(
                root: root, cached: cached, isCancelled: { token.isCancelled },
                onBatch: onBatch, completion: completion
            ))
        } else {
            LibraryScan.onDedicatedThread(root: root,
                                          isCancelled: { token.isCancelled },
                                          onBatch: onBatch, completion: completion)
        }
    }

    /// Real progress — a count Spotlight could never give. Only meaningful during a first scan; a
    /// revalidation deliberately leaves the on-screen rows and their counts alone.
    func reportProgress(generation: UInt64, found: Int, seen: Int) {
        guard generation == currentScan else { return }
        // Tracked for EVERY pass, not just a first scan, because this is what `scanDidStall` reads:
        // a revalidation records no visible progress, but it is just as capable of hanging on the
        // root probe, and "still scanning" is just as false about it.
        filesSeenInCurrentPass = max(filesSeenInCurrentPass, seen)
        if stalledScan == generation, seen > 0 {
            // It answered after all. Withdraw the stall BEFORE adding to the counts: a walk that is
            // producing files must not keep a phase `LibraryEmptyState` reads as "could not look".
            stalledScan = nil
            phase = files.isEmpty ? .firstScan(done: 0, seen: 0) : .revalidating(asOf: lastSettled)
        }
        guard case let .firstScan(done, _) = phase else { return }
        phase = .firstScan(done: done + found, seen: seen)
    }

    /// Report — never cancel — a walk that has not answered (`W26.fsev-fu2`).
    ///
    /// `W26.fsev-fu1` bounded the FSEvents stream's `open(2)`, so an unopenable root draws a window
    /// and the status bar says live updates are not responding. `CorpusWalker`'s own `opendir(3)`
    /// probe blocks on the *same* root with no bound at all, so the list's state stayed
    /// `.firstScan(done: 0, seen: 0)` — an honest status bar above a spinner that lies for ever.
    ///
    /// This is a *reported* deadline, not a cancellation, and the distinction is forced rather than
    /// chosen: a thread blocked in `opendir`/`readdir` cannot be interrupted, and `ScanCancellation`
    /// is only consulted between directory entries, which a stalled probe never reaches. The pass
    /// keeps running and supersedes this verdict if it ever comes back — through the same generation
    /// token every other late completion already goes through.
    func armScanStallDeadline(generation: UInt64) {
        cancelScanStallDeadline()
        guard scanStallTimeout > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scanDidStall(generation: generation) }
        }
        scanStallDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + scanStallTimeout, execute: work)
    }

    func cancelScanStallDeadline() {
        scanStallDeadline?.cancel()
        scanStallDeadline = nil
        stalledScan = nil
        filesSeenInCurrentPass = 0
    }

    /// The pass has run for `scanStallTimeout` without examining a single file, so it never got past
    /// the root. Say so as a **degraded** phase: `.firstScan` blanks the list behind a spinner and
    /// `LibraryEmptyState` reads it as `.scanning`, which is the shape of claim this wave exists to
    /// stop the app from making about a folder it has not read.
    ///
    /// ⚠️ Deliberately NOT routed through `DiscoveryHealth`. That type judges a *finished* pass, and
    /// callers of `isSettled` — content-index pruning above all — are entitled to assume a phase it
    /// produced describes one. `.degraded` is not settled, so this grants no pruning and makes no
    /// absence authoritative; it only replaces one sentence with a truer one.
    func scanDidStall(generation: UInt64) {
        scanStallDeadline = nil
        guard generation == currentScan, inFlight != nil, filesSeenInCurrentPass == 0 else { return }
        stalledScan = generation
        phase = .degraded(.scanStalled, asOf: lastSettled)
    }

    /// Publish a finished pass: rows first, then the verdict about how much of it to trust.
    ///
    /// **Rows are published once, atomically, at the end of the pass** — batches drive the progress
    /// counter only. Two reasons, both load-bearing: (1) `pruneIfSettled` computes
    /// `indexedUnderRoot.subtracting(currentPaths)`, so a PARTIAL row list makes everything not yet
    /// walked look deleted (plan §7a.11's sharpening) — publishing progressively is exactly what would
    /// endanger it; (2) `NavigationModel.libraryDidChange` rebuilds the folder tree, subject cache and
    /// smart-folder counts per emission, so 200 partial emissions at corpus scale would be quadratic
    /// work for a list the user cannot use yet anyway.
    func finish(_ pass: DiscoveryPass, generation: UInt64, rootGeneration: UInt64,
                        indexScan: LibraryIndexScan?) {
        guard rootGeneration == self.rootGeneration, generation == currentScan else { return }
        // The walk is over, whatever it found — including a pass already reported stalled, which is
        // exactly the "let a late-arriving pass supersede it" half of the item.
        cancelScanStallDeadline()
        let next = DiscoveryHealth.phase(after: pass.result, root: pass.rootStability,
                                         finishedAt: Date(), lastSettled: lastSettled)
        if pass.result.completed {
            var folders: [String: Set<String>] = [:]
            for url in pass.result.catalogueCompanions { Self.insertCompanion(LibraryIndexPath(url).value, into: &folders) }
            catalogueCompanionFolders = folders
            catalogueCompanionsSeen = folders.values.reduce(0) { $0 + $1.count }
        }

        guard let indexScan, let index = libraryIndex else {
            let nextFiles = merged(pass: pass, generation: generation,
                                   absenceIsAuthoritative: next.isSettled)
            publishFinishedPass(nextFiles, next: next, generation: generation)
            return
        }

        let result = pass.result
        let verdict = LibraryIndexScanVerdict(
            finishedAt: Date(),
            filesSeen: result.filesSeen,
            directoryErrors: result.directoryErrors.count,
            outcome: result.rootUnreadable ? "failed" : (next.isSettled ? "complete" : "partial"),
            absenceIsAuthoritative: next.isSettled
        )
        let persistedRoot = indexRoot
        indexCommit = Task { [weak self] in
            guard !Task.isCancelled else { return }
            var refreshed: LibraryIndexSnapshot?
            do {
                try await index.completeScan(indexScan, entries: result.entries, verdict: verdict)
                if let persistedRoot, !Task.isCancelled {
                    refreshed = try await index.snapshot(for: persistedRoot)
                }
            } catch is CancellationError {
                return
            } catch {
                NSLog("LibraryIndex: scan persistence failed: \(error)")
            }
            guard let self, !Task.isCancelled,
                  rootGeneration == self.rootGeneration, generation == self.currentScan else { return }
            self.indexCommit = nil
            if let refreshed { self.cachedIndexEntries = refreshed.entries }
            // Merge only when the durable commit is ready to publish. A verified TagWriter result may
            // have landed while SQLite was working; `merged` observes its newer sequence and keeps it.
            let nextFiles = self.merged(pass: pass, generation: generation,
                                        absenceIsAuthoritative: next.isSettled)
            self.publishFinishedPass(nextFiles, next: next, generation: generation)
        }
    }

    func publishFinishedPass(_ nextFiles: [ArchiveFile], next: LibraryPhase,
                                     generation: UInt64) {
        guard generation == currentScan else { return }
        if !didSettleLegacyDiscovery, next.isSettled, !queuedRootRescan {
            if catalogueCompanionsSeen > 0, let root,
               !nextFiles.contains(where: { $0.url.pathExtension.lowercased() == "pdf" }) {
                // Named changes may include a PDF the walk read before it received its tags.
                if !pendingWatchRequest.paths.isEmpty || !pendingWatchRequest.subtrees.isEmpty {
                    queuedRootRescan = true
                } else if onCatalogueOnlyRoot?(root) == true {
                    return
                }
            }
            didSettleLegacyDiscovery = !queuedRootRescan
        }
        inFlight = nil
        replaceFiles(nextFiles)
        if case let .settled(asOf, _) = next { lastSettled = asOf }
        // A coalesced recovery request received during this pass means discovery is still in
        // progress. Never publish an authoritative `.settled` window while the queued pass waits for
        // its minimum interval or runs; content-index pruning keys directly off this state.
        if queuedRootRescan {
            phase = files.isEmpty ? .firstScan(done: 0, seen: 0) : .revalidating(asOf: lastSettled)
        } else {
            phase = next
        }
        drainWatchWork()
    }

}


/// One-way cancellation bit shared between the main actor and the walking thread.
final class ScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
