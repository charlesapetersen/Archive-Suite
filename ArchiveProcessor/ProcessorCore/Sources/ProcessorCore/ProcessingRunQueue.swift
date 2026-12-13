import Foundation

/// W49.proc-run-queue: pure FIFO background processing queue for Archive Processor.
/// Holds batches of files added while a run is already in progress, deduplicates them
/// against active and already-queued files, supports reorder/remove/pause/clear, and
/// serializes cleanly to JSON.
///
/// W49.proc-run-queue-verify: the advance decision lives here too (`advance(_:)`), so it is unit-tested rather than
/// spread over the view. A Stop pauses the queue (S-079), a run waiting on a review or tagging sheet holds it (S-080),
/// a saved queue comes back paused (S-081), and folders are expanded into their files before de-duplication (S-083).
public struct ProcessingRunQueue: Equatable, Codable, Sendable {
    public struct Batch: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        public let label: String
        /// The batch's files, folders already expanded (`ProcessFilesTree.collect`).
        public let urls: [URL]
        public let enqueuedAt: Date
        /// For each file from a folder read as a tree, its folder below the output folder.
        public let subfolders: [URL: String]
        public let flatDotFolders: [URL: String]
        public let foldersBeyondDepth: [URL]
        /// S-274: recorded source file identities at enqueue time (e.g. volumeUUID:dev:ino), verified before
        /// a restored batch is admitted so a replacement archive at the same path is refused.
        public let fileIdentities: [URL: String]

        public struct AdmissionCheck: Equatable, Sendable {
            public let admitted: [URL]
            public let missing: [URL]
            public let identityChanged: [URL]

            public init(admitted: [URL], missing: [URL], identityChanged: [URL]) {
                self.admitted = admitted
                self.missing = missing
                self.identityChanged = identityChanged
            }
        }

        public init(id: UUID = UUID(), label: String? = nil, urls: [URL], enqueuedAt: Date = Date(),
                    subfolders: [URL: String] = [:], flatDotFolders: [URL: String] = [:],
                    foldersBeyondDepth: [URL] = [], fileIdentities: [URL: String] = [:]) {
            self.id = id
            self.urls = urls
            self.enqueuedAt = enqueuedAt
            self.subfolders = subfolders
            self.flatDotFolders = flatDotFolders
            self.foldersBeyondDepth = foldersBeyondDepth
            self.fileIdentities = fileIdentities
            if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.label = label
            } else if urls.count == 1 {
                self.label = urls[0].lastPathComponent
            } else if let first = urls.first {
                self.label = "\(first.lastPathComponent) + \(urls.count - 1) more"
            } else {
                self.label = "Empty batch"
            }
        }

        /// Verifies each queued URL against disk existence and its recorded intake identity (S-274).
        /// A missing file is reported in `missing`; an existing file whose identity changed (or lacks a
        /// recorded identity) is reported in `identityChanged` and is never admitted.
        public func checkFiles(
            fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
            identity: (URL) -> String = ProcessingRunQueue.fileIdentity
        ) -> AdmissionCheck {
            var admitted: [URL] = []
            var missing: [URL] = []
            var identityChanged: [URL] = []
            for url in urls {
                guard fileExists(url) else {
                    missing.append(url)
                    continue
                }
                guard let recorded = fileIdentities[url], identity(url) == recorded else {
                    identityChanged.append(url)
                    continue
                }
                admitted.append(url)
            }
            return AdmissionCheck(admitted: admitted, missing: missing, identityChanged: identityChanged)
        }
    }

    public struct EnqueueResult: Equatable, Sendable {
        public let batch: Batch?
        public let addedCount: Int
        public let skippedDuplicateCount: Int
        /// The files left out because the run or a waiting batch already has them, in the order given.
        public let skipped: [URL]
    }

    /// Why the queue is paused. A Stop pauses it, so the run it ended is not followed by the next batch (S-079); a
    /// queue saved when the app quit comes back paused, so a reopened app never starts a run nobody asked for (S-081).
    public enum PauseReason: String, Codable, Sendable {
        case user, stop, reopened
    }

    /// What the queue waits on before it may start its next batch.
    public struct AdvanceConditions: Hashable, Sendable {
        /// A run is processing.
        public var runActive: Bool
        /// A run is waiting on a sheet: final review, manual tagging, manual segmentation and tagging, and the like.
        public var runHeld: Bool
        /// A Stop or a quit waits for the pages being read.
        public var draining: Bool
        /// An interrupted run or a pending paid batch waits to be resumed or dismissed; Start waits on it too.
        public var recoveryPending: Bool
        /// A drop is being checked, a tree question is asked or a tree is being read.
        public var intakeBusy: Bool
        /// The file list holds files the last run did not take, which the next batch would replace.
        public var listHasNewFiles: Bool

        public init(runActive: Bool = false, runHeld: Bool = false, draining: Bool = false,
                    recoveryPending: Bool = false, intakeBusy: Bool = false, listHasNewFiles: Bool = false) {
            self.runActive = runActive
            self.runHeld = runHeld
            self.draining = draining
            self.recoveryPending = recoveryPending
            self.intakeBusy = intakeBusy
            self.listHasNewFiles = listHasNewFiles
        }
    }

    /// What a waiting, unpaused queue waits for, for the bar to say.
    public enum Wait: Equatable, Sendable {
        case run, review, recovery, listedFiles, intake
    }

    public private(set) var waiting: [Batch]
    public private(set) var pauseReason: PauseReason?

    public init(waiting: [Batch] = [], pauseReason: PauseReason? = nil) {
        self.waiting = waiting
        self.pauseReason = pauseReason
    }

    public var isPaused: Bool { pauseReason != nil }
    public var isEmpty: Bool { waiting.isEmpty }
    public var batchCount: Int { waiting.count }
    public var totalURLCount: Int { waiting.reduce(0) { $0 + $1.urls.count } }

    /// The default file identity: the standardized path. The app passes its device-and-inode identity.
    public static func pathIdentity(_ url: URL) -> String { url.standardizedFileURL.path }

    /// S-048 / S-274: filesystem identity for a source file — volume UUID (when available), device and inode,
    /// so `/var` vs `/private/var`, symlinks, hard links, and case variants match, while a replacement file
    /// or swapped archive at the same path gets a distinct identity.
    public static func fileIdentity(_ url: URL) -> String {
        var info = stat()
        if stat(url.path, &info) == 0 {
            if let vol = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString, !vol.isEmpty {
                return "\(vol):\(info.st_dev):\(info.st_ino)"
            }
            return "\(info.st_dev):\(info.st_ino)"
        }
        return url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Enqueues a new batch of files, skipping any whose identity is already in `activeURLs`, in a waiting batch or
    /// earlier in `urls`.
    @discardableResult
    public mutating func enqueue(
        urls: [URL],
        activeURLs: [URL] = [],
        label: String? = nil,
        now: Date = Date(),
        subfolders: [URL: String] = [:],
        flatDotFolders: [URL: String] = [:],
        foldersBeyondDepth: [URL] = [],
        identity: (URL) -> String = ProcessingRunQueue.pathIdentity
    ) -> EnqueueResult {
        var seen = Set(activeURLs.map(identity))
        for b in waiting {
            for u in b.urls { seen.insert(identity(u)) }
        }
        var fresh: [URL] = []
        var freshIdentities: [URL: String] = [:]
        var skipped: [URL] = []
        for u in urls {
            let id = identity(u)
            if seen.insert(id).inserted {
                fresh.append(u)
                freshIdentities[u] = id
            } else {
                skipped.append(u)
            }
        }
        guard !fresh.isEmpty else {
            return EnqueueResult(batch: nil, addedCount: 0, skippedDuplicateCount: skipped.count, skipped: skipped)
        }
        let kept = Set(fresh)
        let batch = Batch(label: label, urls: fresh, enqueuedAt: now,
                          subfolders: subfolders.filter { kept.contains($0.key) },
                          flatDotFolders: flatDotFolders.filter { kept.contains($0.key) },
                          foldersBeyondDepth: foldersBeyondDepth,
                          fileIdentities: freshIdentities)
        waiting.append(batch)
        return EnqueueResult(batch: batch, addedCount: fresh.count, skippedDuplicateCount: skipped.count,
                             skipped: skipped)
    }

    /// Pops and returns the next waiting batch unless the queue is paused or empty.
    public mutating func dequeueNext() -> Batch? {
        guard !isPaused, !waiting.isEmpty else { return nil }
        return waiting.removeFirst()
    }

    /// What holds an unpaused, non-empty queue back, or nil when it may start its next batch now.
    public func wait(_ c: AdvanceConditions) -> Wait? {
        if c.runActive || c.draining { return .run }
        if c.runHeld { return .review }
        if c.recoveryPending { return .recovery }
        if c.intakeBusy { return .intake }
        if c.listHasNewFiles { return .listedFiles }
        return nil
    }

    public func canAdvance(_ c: AdvanceConditions) -> Bool {
        !isPaused && !isEmpty && wait(c) == nil
    }

    /// The next batch to start, popped, when nothing holds the queue back.
    public mutating func advance(_ c: AdvanceConditions) -> Batch? {
        guard canAdvance(c) else { return nil }
        return waiting.removeFirst()
    }

    public mutating func pause(_ reason: PauseReason = .user) {
        pauseReason = reason
    }

    public mutating func resume() {
        pauseReason = nil
    }

    /// A Stop (or any cancellation) ends the run: the batches behind it wait until Resume Queue (S-079).
    public mutating func pauseForStop() {
        guard !isEmpty else { return }
        pauseReason = .stop
    }

    /// Removes a specific waiting batch by ID.
    @discardableResult
    public mutating func remove(id: UUID) -> Bool {
        guard let idx = waiting.firstIndex(where: { $0.id == id }) else { return false }
        waiting.remove(at: idx)
        if waiting.isEmpty { pauseReason = nil }
        return true
    }

    /// Moves a waiting batch to a new index (clamped to valid bounds).
    public mutating func move(id: UUID, to destination: Int) {
        guard let from = waiting.firstIndex(where: { $0.id == id }), waiting.count >= 2 else { return }
        let item = waiting.remove(at: from)
        let clamped = max(0, min(destination, waiting.count))
        waiting.insert(item, at: clamped)
    }

    /// Clears all waiting batches without affecting any active run.
    public mutating func clearWaiting() {
        waiting.removeAll()
        pauseReason = nil
    }

    // MARK: - Saving (S-081)

    /// The queue as saved, or nil when there is nothing to save (the file is then removed).
    public func savedData() -> Data? {
        guard !isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    /// A saved queue as the reopened app shows it: paused, so nothing starts until Resume Queue. Nil when the data is
    /// not a queue or holds no batch.
    public static func restored(from data: Data) -> ProcessingRunQueue? {
        (try? JSONDecoder().decode(ProcessingRunQueue.self, from: data))?.reopened
    }

    fileprivate var reopened: ProcessingRunQueue? {
        guard !isEmpty else { return nil }
        var queue = self
        queue.pause(.reopened)
        return queue
    }

    /// W49.proc-run-queue-windows: adds another saved queue's batches after this one's, as they were saved (their
    /// labels, folders and order), leaving out any file a batch already here has. A batch with no file left is dropped.
    public mutating func appendBatches(of other: ProcessingRunQueue,
                                       identity: (URL) -> String = ProcessingRunQueue.pathIdentity) {
        var seen = Set(waiting.flatMap { $0.urls.map(identity) })
        for batch in other.waiting {
            let fresh = batch.urls.filter { seen.insert(identity($0)).inserted }
            guard !fresh.isEmpty else { continue }
            let kept = Set(fresh)
            waiting.append(Batch(id: batch.id, label: batch.label, urls: fresh, enqueuedAt: batch.enqueuedAt,
                                 subfolders: batch.subfolders.filter { kept.contains($0.key) },
                                 flatDotFolders: batch.flatDotFolders.filter { kept.contains($0.key) },
                                 foldersBeyondDepth: batch.foldersBeyondDepth,
                                 fileIdentities: batch.fileIdentities.filter { kept.contains($0.key) }))
        }
        if other.isPaused, !isEmpty, !isPaused { pauseReason = other.pauseReason }
    }
}

/// W49.proc-run-queue-windows: every window's queue is saved, each in its own file in the state folder
/// (`processing_queue-<id>.json`). A window that opens restores every saved queue no open window is saving, so a
/// second window's batches come back at the next launch, and a closed window's come back in the next window opened.
public enum ProcessingQueueFiles {
    public static let prefix = "processing_queue-"
    public static let suffix = ".json"

    /// Store the replacement and its predecessors in the same atomic write, including after the last batch leaves.
    private struct Snapshot: Codable {
        let queue: ProcessingRunQueue
        let supersedes: [String]

        private enum CodingKeys: String, CodingKey { case supersedes }

        init(queue: ProcessingRunQueue, supersedes: [String]) {
            self.queue = queue
            self.supersedes = supersedes
        }

        init(from decoder: Decoder) throws {
            queue = try ProcessingRunQueue(from: decoder)
            let metadata = try decoder.container(keyedBy: CodingKeys.self)
            supersedes = try metadata.decodeIfPresent([String].self, forKey: .supersedes) ?? []
        }

        func encode(to encoder: Encoder) throws {
            try queue.encode(to: encoder)
            if !supersedes.isEmpty {
                var metadata = encoder.container(keyedBy: CodingKeys.self)
                try metadata.encode(supersedes, forKey: .supersedes)
            }
        }
    }

    public static func fileName(for id: UUID) -> String { prefix + id.uuidString + suffix }

    public static func isQueueFile(_ name: String) -> Bool { name.hasPrefix(prefix) && name.hasSuffix(suffix) }

    public static func savedData(for queue: ProcessingRunQueue, superseding files: [URL]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Snapshot(queue: queue, supersedes: files.map(\.lastPathComponent)))
    }

    /// The saved queue files in `directory` that no open window saves to (`owned`), oldest first.
    public static func unowned(in directory: URL, owned: Set<String>) -> [URL] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        let files = names.filter { isQueueFile($0) && !owned.contains($0) }.map { directory.appendingPathComponent($0) }
        func modified(_ url: URL) -> Date {
            ((try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
        }
        return files.sorted { (modified($0), $0.lastPathComponent) < (modified($1), $1.lastPathComponent) }
    }

    /// The current saved batches followed by `queued`, paused when saved batches are restored (nil when none are).
    /// Return the consumed queue files and any predecessors they supersede so the next save can retire them together.
    public static func restore(_ files: [URL], before queued: ProcessingRunQueue,
                               identity: (URL) -> String = ProcessingRunQueue.pathIdentity)
        -> (queue: ProcessingRunQueue?, read: [URL]) {
        let decoder = JSONDecoder()
        let snapshots: [(file: URL, snapshot: Snapshot)] = files.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return nil }
            return (file, snapshot)
        }
        // Even an empty replacement supersedes its predecessors. Match names against the listed files so
        // a predecessor that still exists stays recorded when this replacement is itself retired.
        let superseded = Set(snapshots.flatMap { $0.snapshot.supersedes })
        let consumed = superseded.union(snapshots.map { $0.file.lastPathComponent })
        let read = files.filter { consumed.contains($0.lastPathComponent) }
        var merged: ProcessingRunQueue?
        for (file, snapshot) in snapshots where !superseded.contains(file.lastPathComponent) {
            guard let saved = snapshot.queue.reopened else { continue }
            if merged == nil { merged = saved } else { merged?.appendBatches(of: saved, identity: identity) }
        }
        guard var merged else { return (nil, read) }
        merged.appendBatches(of: queued, identity: identity)
        return (merged, read)
    }
}
