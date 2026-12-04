import Foundation
import ProcessorCore

/// Main-actor observable wrapper around `ProcessingRunQueue` owned by `OCRProcessor`
/// (`W49.proc-run-queue`) so batches added while a run is active persist across tab switches
/// and advance automatically one after another when each run finishes.
@MainActor
final class ProcessingQueueStore: ObservableObject {
    @Published private(set) var queue = ProcessingRunQueue()

    var waiting: [ProcessingRunQueue.Batch] { queue.waiting }
    var isPaused: Bool {
        get { queue.isPaused }
        set { queue.isPaused = newValue }
    }
    var isEmpty: Bool { queue.isEmpty }
    var batchCount: Int { queue.batchCount }
    var totalURLCount: Int { queue.totalURLCount }

    @discardableResult
    func enqueue(_ urls: [URL], activeURLs: [URL] = [], label: String? = nil) -> ProcessingRunQueue.EnqueueResult {
        queue.enqueue(urls: urls, activeURLs: activeURLs, label: label)
    }

    func dequeueNext() -> ProcessingRunQueue.Batch? {
        queue.dequeueNext()
    }

    func remove(id: UUID) {
        queue.remove(id: id)
    }

    func move(id: UUID, to index: Int) {
        queue.move(id: id, to: index)
    }

    func togglePause() {
        queue.isPaused.toggle()
    }

    func clearWaiting() {
        queue.clearWaiting()
    }
}
