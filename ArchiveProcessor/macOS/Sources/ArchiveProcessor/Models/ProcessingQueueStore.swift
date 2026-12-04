import Foundation
import ProcessorCore

/// Main-actor observable wrapper around `ProcessingRunQueue` owned by `OCRProcessor`
/// (`W49.proc-run-queue`) so batches added while a run is active persist across tab switches
/// and advance automatically one after another when each run finishes.
///
/// W49.proc-run-queue-verify (S-081): the window's queue is saved beside the interrupted-run journal on every change
/// and restored, paused, on launch (`persist(at:)`). Other processors (the test drivers make their own) keep theirs in
/// memory only.
@MainActor
final class ProcessingQueueStore: ObservableObject {
    @Published private(set) var queue = ProcessingRunQueue() {
        didSet { if queue != oldValue { save() } }
    }
    private var fileURL: URL?
    /// The store that is saved, for the quit question: the first window's. A second window's queue is kept in memory.
    private(set) static weak var persisted: ProcessingQueueStore?
    /// Every window's queue, for the quit question.
    private static let all = NSHashTable<ProcessingQueueStore>.weakObjects()
    /// Batches waiting in windows whose queue is not saved.
    static var unsavedBatchCount: Int {
        all.allObjects.filter { $0 !== persisted }.reduce(0) { $0 + $1.batchCount }
    }

    init() {
        Self.all.add(self)
    }

    static let fileName = "processing_queue.json"

    var waiting: [ProcessingRunQueue.Batch] { queue.waiting }
    var isPaused: Bool { queue.isPaused }
    var pauseReason: ProcessingRunQueue.PauseReason? { queue.pauseReason }
    var isEmpty: Bool { queue.isEmpty }
    var batchCount: Int { queue.batchCount }
    var totalURLCount: Int { queue.totalURLCount }

    /// Saves the queue at `url` from now on, first restoring what is saved there (paused). Only the first call counts.
    func persist(at url: URL) {
        guard fileURL == nil, Self.persisted == nil else { return }
        if let data = try? Data(contentsOf: url), var merged = ProcessingRunQueue.restored(from: data) {
            // Anything queued before this call goes after the saved batches.
            for batch in queue.waiting {
                merged.enqueue(urls: batch.urls, label: batch.label, subfolders: batch.subfolders,
                               flatDotFolders: batch.flatDotFolders, foldersBeyondDepth: batch.foldersBeyondDepth)
            }
            queue = merged
        }
        fileURL = url
        Self.persisted = self
        save()
    }

    private func save() {
        guard let fileURL else { return }
        guard let data = queue.savedData() else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // Write-then-rename, as the run journals are written: a crash mid-write leaves the previous queue.
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("[ArchiveProcessor] ERROR: could not save the processing queue: %@", error.localizedDescription)
        }
    }

    @discardableResult
    func enqueue(_ urls: [URL], activeURLs: [URL] = [], label: String? = nil) -> ProcessingRunQueue.EnqueueResult {
        queue.enqueue(urls: urls, activeURLs: activeURLs, label: label, identity: ProcessFilesTree.fileIdentity)
    }

    /// S-083: a drop's files, folders already expanded, compared with the run's files by device and inode, as the
    /// idle intake compares them (`ProcessFilesTree.withoutRepeats`).
    @discardableResult
    func enqueue(_ intake: ProcessFilesTree.Intake, activeURLs: [URL]) -> ProcessingRunQueue.EnqueueResult {
        queue.enqueue(urls: intake.files, activeURLs: activeURLs, subfolders: intake.subfolders,
                      flatDotFolders: intake.flatDotFolders, foldersBeyondDepth: intake.foldersBeyondDepth,
                      identity: ProcessFilesTree.fileIdentity)
    }

    func advance(_ conditions: ProcessingRunQueue.AdvanceConditions) -> ProcessingRunQueue.Batch? {
        queue.advance(conditions)
    }

    func wait(_ conditions: ProcessingRunQueue.AdvanceConditions) -> ProcessingRunQueue.Wait? {
        queue.wait(conditions)
    }

    func canAdvance(_ conditions: ProcessingRunQueue.AdvanceConditions) -> Bool {
        queue.canAdvance(conditions)
    }

    func remove(id: UUID) {
        queue.remove(id: id)
    }

    func move(id: UUID, to index: Int) {
        queue.move(id: id, to: index)
    }

    func togglePause() {
        if queue.isPaused { queue.resume() } else { queue.pause() }
    }

    func pauseForStop() {
        queue.pauseForStop()
    }

    func clearWaiting() {
        queue.clearWaiting()
    }
}
