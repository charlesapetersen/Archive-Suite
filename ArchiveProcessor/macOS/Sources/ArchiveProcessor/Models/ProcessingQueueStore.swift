import Foundation
import ProcessorCore

/// Main-actor observable wrapper around `ProcessingRunQueue` owned by `OCRProcessor`
/// (`W49.proc-run-queue`) so batches added while a run is active persist across tab switches
/// and advance automatically one after another when each run finishes.
///
/// W49.proc-run-queue-verify (S-081): the window's queue is saved beside the interrupted-run journal on every change
/// and restored, paused, on launch (`persist(in:)`). W49.proc-run-queue-windows: every window saves its own file
/// (`ProcessingQueueFiles`), and a window that opens restores every saved queue no open window is saving. Other
/// processors (the test drivers make their own) keep theirs in memory only.
@MainActor
final class ProcessingQueueStore: ObservableObject {
    @Published private(set) var queue = ProcessingRunQueue() {
        didSet { if queue != oldValue { save() } }
    }
    private let id = UUID()
    private var fileURL: URL?
    /// Every window's queue, for the saved files they own and the quit question.
    private static let all = NSHashTable<ProcessingQueueStore>.weakObjects()
    /// The windows' queues that are saved.
    static var saved: [ProcessingQueueStore] { all.allObjects.filter { $0.fileURL != nil } }

    init() {
        Self.all.add(self)
    }

    var waiting: [ProcessingRunQueue.Batch] { queue.waiting }
    var isPaused: Bool { queue.isPaused }
    var pauseReason: ProcessingRunQueue.PauseReason? { queue.pauseReason }
    var isEmpty: Bool { queue.isEmpty }
    var batchCount: Int { queue.batchCount }
    var totalURLCount: Int { queue.totalURLCount }

    /// Saves the queue in `directory` from now on, first restoring (paused) every queue saved there that no open
    /// window is saving; anything queued before this call goes after the saved batches. Only the first call counts.
    func persist(in directory: URL) {
        guard fileURL == nil else { return }
        let owned = Set(Self.saved.compactMap { $0.fileURL?.lastPathComponent })
        let restored = ProcessingQueueFiles.restore(ProcessingQueueFiles.unowned(in: directory, owned: owned),
                                                    before: queue, identity: ProcessFilesTree.fileIdentity)
        fileURL = directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: id))
        if let merged = restored.queue { queue = merged }
        save()
        // Only once this window's file holds them: a crash in between leaves them in both files, never in neither.
        for file in restored.read { try? FileManager.default.removeItem(at: file) }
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
