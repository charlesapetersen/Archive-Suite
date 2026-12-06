import Foundation
import CoreServices
import ArchiveCore

/// A tiny set whose identity is filesystem UTF-8 bytes, not Swift's canonical-Unicode equality.
/// FSEvents can name both NFC and NFD spellings in one coalesced batch; collapsing them would leave
/// one live row stale until the next full scan.
struct CorpusWatchPathSet: Sendable, Equatable, ExpressibleByArrayLiteral, Sequence {
    private var storage: [LibraryIndexPath: String] = [:]

    init(arrayLiteral elements: String...) { self.init(elements) }
    init(_ elements: some Sequence<String>) {
        for element in elements { storage[LibraryIndexPath(element)] = element }
    }

    var isEmpty: Bool { storage.isEmpty }
    var count: Int { storage.count }
    mutating func insert(_ path: String) { storage[LibraryIndexPath(path)] = path }
    mutating func removeAll() { storage.removeAll() }
    mutating func formUnion(_ other: Self) {
        for path in other { insert(path) }
    }
    func contains(_ path: String) -> Bool { storage[LibraryIndexPath(path)] != nil }
    func filter(_ included: (String) throws -> Bool) rethrows -> Self {
        try Self(storage.values.filter(included))
    }
    func makeIterator() -> Array<String>.Iterator { Array(storage.values).makeIterator() }
}

/// Construct a URL from the bytes FSEvents/FileManager supplied. `URL(fileURLWithPath:)` performs a
/// canonical Unicode round-trip and can silently turn an NFC event into a nonexistent NFD pathname.
enum ExactFileURL {
    static func make(_ path: String, isDirectory: Bool = false) -> URL {
        path.withCString {
            URL(fileURLWithFileSystemRepresentation: $0, isDirectory: isDirectory, relativeTo: nil)
        }
    }
}

/// Discovery work and metadata refreshes requested by an FSEvents batch.
///
/// Paths stay byte-for-byte filesystem paths. No Unicode normalisation or symlink resolution belongs
/// here: the watcher is reporting the namespace that changed, and the corpus contains decomposed names.
struct CorpusWatchRequest: Sendable, Equatable {
    var paths: CorpusWatchPathSet = []
    var subtrees: CorpusWatchPathSet = []
    var fullRescan = false
    var reResolveRoot = false
    var containersChanged = false

    var isEmpty: Bool { paths.isEmpty && subtrees.isEmpty && !fullRescan && !reResolveRoot && !containersChanged }

    mutating func merge(_ other: CorpusWatchRequest) {
        if other.reResolveRoot {
            self = CorpusWatchRequest(reResolveRoot: true)
            return
        }
        guard !reResolveRoot else { return }
        if other.fullRescan {
            paths.removeAll()
            subtrees.removeAll()
            fullRescan = true
            return
        }
        guard !fullRescan else { return }
        containersChanged = containersChanged || other.containersChanged
        paths.formUnion(other.paths)
        subtrees.formUnion(other.subtrees)
        compactSubtrees()
        paths = paths.filter { path in !subtrees.contains { Self.contains(path, under: $0) } }
    }

    /// Reduce one callback without trusting semantic item flags. Flags choose only recovery scope or
    /// work that may be skipped (`OwnEvent` and known atomic-write siblings); every retained path is
    /// subsequently re-statted and re-read.
    static func reduce(root: URL, paths: [String], flags: [FSEventStreamEventFlags]) -> CorpusWatchRequest {
        let rootPath = watchedPathPrefix(root)
        var request = CorpusWatchRequest()

        for (path, eventFlags) in zip(paths, flags) {
            // Root replacement outranks every other bit in a unioned event. In particular,
            // RootChanged|UserDropped must re-resolve the bookmark; walking the old pathname is the
            // weaker recovery and may inspect a different object after a rename/replacement.
            if has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)) {
                request.reResolveRoot = true
                continue
            }

            // Stream-wide recovery flags are deliberately checked BEFORE path containment. The SDK
            // says a dropped-event sentinel may carry `/`, and HistoryDone's path is meaningless.
            // Dropped events require a scan of every directory monitored by this stream — not merely
            // the callback path — so the only safe response for this one-root stream is a root pass.
            if has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagEventIdsWrapped))
                || has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone))
                || has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped))
                || has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped)) {
                ReaderLog.watcher.notice("FSEvents requested full rescan (flags=\(eventFlags, privacy: .public))")
                request.fullRescan = true
                continue
            }

            guard contains(path, under: rootPath) else { continue }

            if has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagMount))
                || has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount)) {
                request.reResolveRoot = true
                continue
            }

            let baseLength = rootPath.utf8.count
            let relative = String(decoding: path.utf8.dropFirst(baseLength), as: UTF8.self)
            if PreservationCopy.isPayloadPath(relative) { continue }

            if has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)) {
                guard !isAtomicWriteTemporarySibling(path) else { continue }
                if same(path, rootPath) { request.fullRescan = true }
                else { request.subtrees.insert(path) }
                continue
            }

            if has(eventFlags, FSEventStreamEventFlags(kFSEventStreamEventFlagOwnEvent)) { continue }
            guard !isAtomicWriteTemporarySibling(path) else { continue }
            if same(path, rootPath) {
                request.fullRescan = true
                continue
            }
            // The hidden metadata directory can be created, replaced or removed as a unit.
            let metadata = "/" + ContainerFile.folderName
            if path.hasSuffix(metadata + "/" + ContainerFile.fileName) || path.hasSuffix(metadata) {
                request.containersChanged = true
                continue
            }
            request.paths.insert(path)
        }

        if request.reResolveRoot {
            return CorpusWatchRequest(reResolveRoot: true)
        }
        if request.fullRescan {
            return CorpusWatchRequest(fullRescan: true)
        }
        request.compactSubtrees()
        request.paths = request.paths.filter { path in
            !request.subtrees.contains { contains(path, under: $0) }
        }
        return request
    }

    /// Foundation atomic saves observed in the corpus use `a.txt.sb-858602c2-RXb79N`. Ignore that
    /// exact temporary-sibling shape; an ordinary user file merely containing `.sb-` must still be read.
    static func isAtomicWriteTemporarySibling(_ path: String) -> Bool {
        let name = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path
        return name.range(
            of: #"\.sb-[0-9A-Fa-f]{8}-[A-Za-z0-9]{6}$"#,
            options: .regularExpression
        ) != nil
    }

    private mutating func compactSubtrees() {
        var kept: [String] = []
        for candidate in subtrees.sorted(by: { $0.count < $1.count }) {
            if !kept.contains(where: { Self.contains(candidate, under: $0) }) {
                kept.append(candidate)
            }
        }
        subtrees = CorpusWatchPathSet(kept)
    }

    static func contains(_ path: String, under root: String) -> Bool {
        let pathBytes = Array(path.utf8)
        let rootBytes = Array(canonicalRootPath(root).utf8)
        guard pathBytes.starts(with: rootBytes) else { return false }
        if rootBytes == [UInt8(ascii: "/")] { return pathBytes.first == UInt8(ascii: "/") }
        return pathBytes.count == rootBytes.count
            || (pathBytes.count > rootBytes.count && pathBytes[rootBytes.count] == UInt8(ascii: "/"))
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    private static func canonicalRootPath(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// The prefix FSEvents delivers paths under for this root — the ONLY spelling event paths may be
    /// tested against.
    ///
    /// Measured: FSEvents `realpath`s the watch root itself and reports target-spelled paths whichever
    /// spelling the writer used. `canonicalRootPath` alone only trims a trailing slash, so under a
    /// root whose spelling differs from its resolved one the containment guard in `reduce` dropped
    /// **every** event — a watcher that looked perfectly healthy and delivered no live updates at all.
    /// (`W26.symroot-fu1`.)
    ///
    /// Applied to the ROOT only, never to an event path: those arrive already resolved, and
    /// `realpath`-ing each one would be a syscall per event that could only change a correct answer
    /// into a wrong one for a path that has since been deleted.
    static func watchedPathPrefix(_ root: URL) -> String {
        canonicalRootPath(CorpusWalker.discoveredPathPrefix(for: root) ?? root.path)
    }

    private static func has(_ flags: FSEventStreamEventFlags,
                            _ flag: FSEventStreamEventFlags) -> Bool {
        (flags & flag) != 0
    }
}

enum CorpusWatcherStartResult: Equatable, Sendable {
    case started
    /// Stream creation or `FSEventStreamStart` failed. A successful start is the direct capability
    /// check: device UUID probes return nil for some valid read-only/firmlink arrangements, while a
    /// running stream proves the chosen root actually has a usable event channel.
    case journalUnavailable
}

/// `Sendable` because `start()` is called off the main thread: `FSEventStreamCreate` `open(2)`s the
/// watched root, and doing that on the main actor is how the app came to hang at launch with no window
/// (`W26.fsev-fu1`). A conforming type must therefore tolerate `start()` on an arbitrary thread —
/// `ArchiveLibrary` serialises the rest: `stop()` is only ever called on an instance whose `start()`
/// has already returned, so no lock is needed. Deliberately no lock, in fact: one taken around a
/// `start()` that never returns would block `stop()` on the main thread and restore the original bug.
protocol CorpusWatching: AnyObject, Sendable {
    func start() -> CorpusWatcherStartResult
    func stop()
    @discardableResult func flushSync() -> Bool
}

/// A per-root FSEvents stream. It owns one additional security-scope access for exactly the stream's
/// lifetime, and it deliberately persists no event ID: launch does a full walk, then watches SinceNow.
final class CorpusWatcher: CorpusWatching, @unchecked Sendable {
    typealias Handler = @Sendable (CorpusWatchRequest) -> Void

    private final class CallbackBox: @unchecked Sendable {
        weak var owner: CorpusWatcher?
        init(owner: CorpusWatcher? = nil) { self.owner = owner }
    }

    private let root: URL
    private let handler: Handler
    private let startSecurityScope: @Sendable (URL) -> Bool
    private let stopSecurityScope: @Sendable (URL) -> Void
    private let queue: DispatchQueue
    private let callbackBox = CallbackBox()
    private var stream: FSEventStreamRef?
    private var holdsSecurityScope = false

    init(root: URL,
         startSecurityScope: @escaping @Sendable (URL) -> Bool = {
             $0.startAccessingSecurityScopedResource()
         },
         stopSecurityScope: @escaping @Sendable (URL) -> Void = {
             $0.stopAccessingSecurityScopedResource()
         },
         queue: DispatchQueue = DispatchQueue(label: "ArchiveReader.CorpusWatcher", qos: .utility),
         handler: @escaping Handler) {
        self.root = root
        self.queue = queue
        self.startSecurityScope = startSecurityScope
        self.stopSecurityScope = stopSecurityScope
        self.handler = handler
        callbackBox.owner = self
    }

    /// ⚠️ **Called off the main thread on purpose** (`W26.fsev-fu1`). `FSEventStreamCreate` below
    /// `open(2)`s `root`; under an unanswerable TCC prompt, a stalled network/cloud mount or a
    /// disconnected volume that syscall never returns, and this used to run inside
    /// `NavigationModel.init()`. See `ArchiveLibrary.startWatcher(root:holdingDiscovery:)` for the
    /// sequencing that keeps the stream ahead of the launch walk without waiting for it on the main
    /// thread. Never make this callable only from the main actor again.
    func start() -> CorpusWatcherStartResult {
        if stream != nil { return .started }

        // `false` means the URL did not vend a security scope (normal for test/scratch URLs), not that
        // the path is inaccessible. Only a successful start increments the scope count and needs a stop.
        holdsSecurityScope = startSecurityScope(root)

        // The STREAM owns the box (+1 at create, -1 when the stream is freed), not merely the watcher:
        // a callback already running or queued on `queue` when the watcher is freed must still find a
        // live box, whose weak `owner` is nil by then, so it does nothing. With `retain: nil` the box
        // died with the watcher and such a callback read freed memory — a SIGBUS in
        // `swift_weakLoadStrong` from this callback, seen once in the unit bundle on 2026-10-17 while
        // tests created and dropped models in quick succession (`W45.corpuswatcher-uaf`).
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(callbackBox).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<CallbackBox>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<CallbackBox>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, rawFlags, _ in
            guard let info else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()
            guard let owner = box.owner else { return }
            let array = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue()
            let paths = array as NSArray as? [String] ?? []
            let n = min(Int(count), paths.count)
            guard n > 0 else { return }
            owner.receive(paths: Array(paths.prefix(n)), flags: Array(UnsafeBufferPointer(start: rawFlags,
                                                                                         count: n)))
        }

        let createFlags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagWatchRoot
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagMarkSelf
        )
        guard let made = FSEventStreamCreate(
            nil,
            callback,
            &context,
            [root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            createFlags
        ) else {
            releaseSecurityScope()
            return .journalUnavailable
        }

        FSEventStreamSetDispatchQueue(made, queue)
        guard FSEventStreamStart(made) else {
            // `Stop` is valid only after a successful `Start` (FSEvents.h). The stream is scheduled,
            // so invalidate while it is still scheduled, then release.
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
            releaseSecurityScope()
            return .journalUnavailable
        }
        stream = made
        return .started
    }

    func stop() {
        guard let active = stream else {
            releaseSecurityScope()
            return
        }
        // FSEvents.h requires this exact order. `Stop` does NOT wait for a callback already running or
        // queued on `queue`; that callback is safe because FSEvents keeps the stream, and through its
        // context retain (see `start()`) the callback box, alive until it has run — measured by
        // `testTheStreamKeepsTheCallbackBoxAliveForCallbacksQueuedBeforeTeardown` with this synchronous
        // release. Never drain `queue` here (`queue.sync {}`): `stop()` runs on the main thread while a
        // callback can be in a filesystem call on a stalled root (`W26.fsev-fu1`), and it is also
        // reached from INSIDE a callback that held the watcher's last reference, where a drain would
        // wait on itself. A callback that still runs after this returns reaches `handler` only if the
        // watcher is still alive (an explicit `stop()`), and `ArchiveLibrary` drops those by generation.
        FSEventStreamStop(active)
        FSEventStreamInvalidate(active)       // while still scheduled on `queue`
        FSEventStreamRelease(active)
        stream = nil
        releaseSecurityScope()
    }

    @discardableResult
    func flushSync() -> Bool {
        guard let stream else { return false }
        FSEventStreamFlushSync(stream)
        return true
    }

    deinit { stop() }

#if DEBUG
    /// The box the stream's context points at, so a test can hold it weakly and see who keeps it alive.
    var callbackBoxForTesting: AnyObject { callbackBox }
#endif

    private func receive(paths: [String], flags: [FSEventStreamEventFlags]) {
        let request = CorpusWatchRequest.reduce(root: root, paths: paths, flags: flags)
        if !request.isEmpty { handler(request) }
    }

    private func releaseSecurityScope() {
        if holdsSecurityScope {
            stopSecurityScope(root)
            holdsSecurityScope = false
        }
    }
}

// MARK: - Read work (never on the FSEvents queue or main actor)

struct CorpusPathChange: Sendable {
    let url: URL
    let inspection: CorpusPathInspection
    /// A regular file named as a catalogue companion that the full walk would also see (not hidden, not inside a
    /// package), so the tags-mode companion count takes it at once (W49.reader-mirror-followups).
    var isWalkedCatalogueCompanion = false
}

struct CorpusSubtreeChange: Sendable {
    let url: URL
    let pass: DiscoveryPass
}

struct CorpusWatchChangeSet: Sendable {
    let paths: [CorpusPathChange]
    let subtrees: [CorpusSubtreeChange]
}

/// One-way cancellation shared by the main actor and one live-event read thread.
final class CorpusWatchCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

enum CorpusWatchWork {
    static func onDedicatedThread(root: URL,
                                  request: CorpusWatchRequest,
                                  cancellation: CorpusWatchCancellation,
                                  startSecurityScope: @escaping @Sendable (URL) -> Bool = {
                                      $0.startAccessingSecurityScopedResource()
                                  },
                                  stopSecurityScope: @escaping @Sendable (URL) -> Void = {
                                      $0.stopAccessingSecurityScopedResource()
                                  },
                                  completion: @escaping @Sendable (CorpusWatchChangeSet) -> Void) {
        let thread = Thread {
            // RootFolderStore and CorpusWatcher both release their root-lifetime scopes on a root
            // switch. A subtree pass already in flight owns this third, operation-lifetime access so
            // it never continues I/O after both longer-lived grants have gone away. A cancelled task
            // that has not started reading avoids acquiring an obsolete root altogether.
            guard !cancellation.isCancelled else {
                DispatchQueue.main.async {
                    completion(CorpusWatchChangeSet(paths: [], subtrees: []))
                }
                return
            }
            let holdsSecurityScope = startSecurityScope(root)
            defer {
                if holdsSecurityScope { stopSecurityScope(root) }
            }

            var pathChanges: [CorpusPathChange] = []
            var subtreePaths = request.subtrees

            let grantPath = CorpusWalker.discoveredPathPrefix(for: root) ?? root.path
            func staysInsideGrant(_ url: URL) -> Bool {
                guard let resolved = CorpusWalker.discoveredPathPrefix(for: url) else { return true }
                return LibraryIndexPath(resolved).isContained(in: LibraryIndexPath(grantPath))
            }

            for path in request.paths.sorted() {
                guard !cancellation.isCancelled else { break }
                let url = ExactFileURL.make(path)
                let inspection: CorpusPathInspection = staysInsideGrant(url)
                    ? CorpusWalker.inspect(url, followFileSymlinks: false) : .nonRegular
                switch inspection {
                case .directory where CorpusWatchEligibility.includes(url, under: root):
                    subtreePaths.insert(path)
                case .directory:
                    // A hidden/package directory is outside the launch walk's universe. Remove any
                    // last-known descendants if its status changed since the previous pass.
                    pathChanges.append(CorpusPathChange(url: url, inspection: .nonRegular))
                case .directorySymbolicLink:
                    // The launch walk never traverses a directory symlink; do not expand one merely
                    // because FSEvents named it directly.
                    pathChanges.append(CorpusPathChange(url: url, inspection: .nonRegular))
                case .tracked where !CorpusWatchEligibility.includes(url, under: root):
                    pathChanges.append(CorpusPathChange(url: url, inspection: .untracked))
                case .tracked, .untracked:
                    // The eligibility read costs metadata calls, so only a companion's name pays for it.
                    let companion = CatalogueRecord.isCompanionFilename(url.lastPathComponent)
                        && CorpusWatchEligibility.includes(url, under: root)
                    pathChanges.append(CorpusPathChange(url: url, inspection: inspection,
                                                        isWalkedCatalogueCompanion: companion))
                default:
                    pathChanges.append(CorpusPathChange(url: url, inspection: inspection))
                }
            }

            let compacted = compact(subtreePaths)
            // A subtree supersedes exact changes below it, including an event that was delivered in
            // the same coalesced batch before the directory flag was known.
            pathChanges.removeAll { change in
                compacted.contains { CorpusWatchRequest.contains(change.url.path, under: $0) }
            }

            var subtreeChanges: [CorpusSubtreeChange] = []
            for path in compacted.sorted() {
                guard !cancellation.isCancelled else { break }
                let url = ExactFileURL.make(path, isDirectory: true)
                let inspection: CorpusPathInspection = staysInsideGrant(url)
                    ? CorpusWalker.inspect(url, followFileSymlinks: false) : .nonRegular
                switch inspection {
                case .directory where CorpusWatchEligibility.includes(url, under: root):
                    subtreeChanges.append(CorpusSubtreeChange(
                        url: url,
                        pass: LibraryScan.pass(root: url,
                                               isCancelled: { cancellation.isCancelled })
                    ))
                case .directory:
                    pathChanges.append(CorpusPathChange(url: url, inspection: .nonRegular))
                case .directorySymbolicLink:
                    // FileManager's launch walk sees but never descends a directory symlink. Preserve
                    // that universe for live events; following it here could enumerate outside root.
                    pathChanges.append(CorpusPathChange(url: url, inspection: .nonRegular))
                case let inspection:
                    // The directory may have been removed or replaced after FSEvents named it. That
                    // positive re-stat is enough to remove its old descendants; never trust ItemRemoved.
                    pathChanges.append(CorpusPathChange(url: url, inspection: inspection))
                }
            }
            let result = CorpusWatchChangeSet(paths: pathChanges, subtrees: subtreeChanges)
            DispatchQueue.main.async { completion(result) }
        }
        thread.name = "ArchiveReader.CorpusWatchWork"
        thread.qualityOfService = .utility
        thread.start()
    }

    private static func compact(_ paths: CorpusWatchPathSet) -> CorpusWatchPathSet {
        var kept: [String] = []
        for candidate in paths.sorted(by: { $0.count < $1.count }) {
            if !kept.contains(where: { CorpusWatchRequest.contains(candidate, under: $0) }) {
                kept.append(candidate)
            }
        }
        return CorpusWatchPathSet(kept)
    }
}

/// Preserve the full walk's `.skipsHiddenFiles` / `.skipsPackageDescendants` universe for direct
/// events. Without this, touching `.hidden.pdf` (or a PDF inside an rtfd/app package) would make the
/// live library disagree with the next launch scan.
enum CorpusWatchEligibility {
    static func includes(_ url: URL, under root: URL) -> Bool {
        // The same spelling `reduce` tests against, and for the same measured reason: `url` is an
        // event path, already resolved. Comparing it to the caller's spelling of the root suppressed
        // every subtree rescan under a symlinked or otherwise aliased root. (`W26.symroot-fu1`.)
        let rootPath = CorpusWatchRequest.watchedPathPrefix(root)
        guard CorpusWatchRequest.contains(url.path, under: rootPath) else { return false }
        let pathBytes = Array(url.path.utf8)
        let rootBytes = Array(rootPath.utf8)
        guard pathBytes.count != rootBytes.count else { return true }

        var cursorBytes = rootBytes
        let rootIsSlash = rootBytes == [UInt8(ascii: "/")]
        let relative = pathBytes.dropFirst(rootBytes.count + (rootIsSlash ? 0 : 1))
        for component in relative.split(separator: UInt8(ascii: "/"),
                                        omittingEmptySubsequences: false) {
            if cursorBytes != [UInt8(ascii: "/")] { cursorBytes.append(UInt8(ascii: "/")) }
            cursorBytes.append(contentsOf: component)
            let cursor = ExactFileURL.make(String(decoding: cursorBytes, as: UTF8.self))
            guard let values = try? cursor.resourceValues(forKeys: [.isHiddenKey, .isPackageKey]) else {
                // A concurrent disappearance is classified by `CorpusWalker.inspect`; inability to
                // fetch optional eligibility metadata must not turn into a silent skip.
                return true
            }
            if values.isHidden == true || values.isPackage == true { return false }
        }
        return true
    }
}
