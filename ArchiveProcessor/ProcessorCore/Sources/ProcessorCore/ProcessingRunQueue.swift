import Foundation

/// W49.proc-run-queue: pure FIFO background processing queue for Archive Processor.
/// Holds batches of files/folders added while a run is already in progress, deduplicates
/// against active and already-queued paths, supports reorder/remove/pause/clear, and
/// serializes cleanly to JSON.
public struct ProcessingRunQueue: Equatable, Codable, Sendable {
    public struct Batch: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        public let label: String
        public let urls: [URL]
        public let enqueuedAt: Date

        public init(id: UUID = UUID(), label: String? = nil, urls: [URL], enqueuedAt: Date = Date()) {
            self.id = id
            self.urls = urls
            self.enqueuedAt = enqueuedAt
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
    }

    public struct EnqueueResult: Equatable, Sendable {
        public let batch: Batch?
        public let addedCount: Int
        public let skippedDuplicateCount: Int
    }

    public private(set) var waiting: [Batch]
    public var isPaused: Bool

    public init(waiting: [Batch] = [], isPaused: Bool = false) {
        self.waiting = waiting
        self.isPaused = isPaused
    }

    public var isEmpty: Bool { waiting.isEmpty }
    public var batchCount: Int { waiting.count }
    public var totalURLCount: Int { waiting.reduce(0) { $0 + $1.urls.count } }

    /// Enqueues a new batch of URLs, skipping any standardized path already present in
    /// `activeURLs` or an existing waiting batch.
    @discardableResult
    public mutating func enqueue(
        urls: [URL],
        activeURLs: [URL] = [],
        label: String? = nil,
        now: Date = Date()
    ) -> EnqueueResult {
        var seen = Set(activeURLs.map { $0.standardizedFileURL.path })
        for b in waiting {
            for u in b.urls { seen.insert(u.standardizedFileURL.path) }
        }
        var fresh: [URL] = []
        var skipped = 0
        for u in urls {
            let key = u.standardizedFileURL.path
            if seen.insert(key).inserted {
                fresh.append(u)
            } else {
                skipped += 1
            }
        }
        guard !fresh.isEmpty else {
            return EnqueueResult(batch: nil, addedCount: 0, skippedDuplicateCount: skipped)
        }
        let batch = Batch(label: label, urls: fresh, enqueuedAt: now)
        waiting.append(batch)
        return EnqueueResult(batch: batch, addedCount: fresh.count, skippedDuplicateCount: skipped)
    }

    /// Pops and returns the next waiting batch unless the queue is paused or empty.
    public mutating func dequeueNext() -> Batch? {
        guard !isPaused, !waiting.isEmpty else { return nil }
        return waiting.removeFirst()
    }

    /// Removes a specific waiting batch by ID.
    @discardableResult
    public mutating func remove(id: UUID) -> Bool {
        guard let idx = waiting.firstIndex(where: { $0.id == id }) else { return false }
        waiting.remove(at: idx)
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
    }
}
