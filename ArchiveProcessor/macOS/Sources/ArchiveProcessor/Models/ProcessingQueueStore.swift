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
    @Published private(set) var saveWarning: String?
    private let id: UUID
    private let identity: (URL) -> String
    private var fileURL: URL?
    /// Claim restored files until they are removed. A successful save supersedes any that still remain.
    private var restoreSources: [URL] = []
    /// Every window's queue, for the saved files they own and the quit question.
    private static let all = NSHashTable<ProcessingQueueStore>.weakObjects()
    /// The windows whose queues use disk storage.
    static var saved: [ProcessingQueueStore] { all.allObjects.filter { $0.fileURL != nil } }

    init(id: UUID = UUID(), identity: @escaping (URL) -> String) {
        self.id = id
        self.identity = identity
        Self.all.add(self)
    }

    var waiting: [ProcessingRunQueue.Batch] { queue.waiting }
    var isPaused: Bool { queue.isPaused }
    var pauseReason: ProcessingRunQueue.PauseReason? { queue.pauseReason }
    var isEmpty: Bool { queue.isEmpty }
    var batchCount: Int { queue.batchCount }
    var totalURLCount: Int { queue.totalURLCount }

    /// Saves the queue in `directory` from now on, first restoring (paused) every queue saved there that no open
    /// window is saving; anything queued before this call goes after the saved batches. Later calls can retry a save.
    func persist(in directory: URL) {
        guard fileURL == nil else {
            if saveWarning != nil || !restoreSources.isEmpty { save() }
            return
        }
        let stores = Self.saved
        var owned = Set(stores.compactMap { $0.fileURL?.lastPathComponent })
        for store in stores { owned.formUnion(store.restoreSources.map(\.lastPathComponent)) }

        let restored = ProcessingQueueFiles.restore(ProcessingQueueFiles.unowned(in: directory, owned: owned),
                                                    before: queue, identity: identity)
        restoreSources = restored.read
        // Install the restored queue before enabling saves, so the observer doesn't write it a second time.
        if let merged = restored.queue { queue = merged }
        fileURL = directory.appendingPathComponent(ProcessingQueueFiles.fileName(for: id))
        save()
    }

    private func save() {
        guard let fileURL else { return }
        do {
            if queue.isEmpty && restoreSources.isEmpty {
                try Self.removeQueueFile(fileURL)
            } else {
                let data = try ProcessingQueueFiles.savedData(for: queue, superseding: restoreSources)
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
                restoreSources.removeAll { file in
                    do {
                        try Self.removeQueueFile(file)
                        return true
                    } catch {
                        NSLog("[ArchiveProcessor] WARNING: could not retire processing queue file %@: %@",
                              file.lastPathComponent, error.localizedDescription)
                        return false
                    }
                }
                // Keep an empty replacement on disk as long as a predecessor could still be read.
                if queue.isEmpty && restoreSources.isEmpty { try Self.removeQueueFile(fileURL) }
            }
            if saveWarning != nil { saveWarning = nil }
        } catch {
            NSLog("[ArchiveProcessor] ERROR: could not save the processing queue: %@", error.localizedDescription)
            saveWarning = "Couldn’t save the processing queue. Recent queue changes may be missing when you reopen Archive Processor."
        }
    }

    private static func removeQueueFile(_ file: URL) throws {
        // Remove a file only. A directory at the queue path must be left in place.
        if unlink(file.path) != 0, errno != ENOENT {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: file.path])
        }
    }

    @discardableResult
    func enqueue(_ urls: [URL], activeURLs: [URL] = [], label: String? = nil, subfolders: [URL: String] = [:],
                 flatDotFolders: [URL: String] = [:], foldersBeyondDepth: [URL] = []) -> ProcessingRunQueue.EnqueueResult {
        queue.enqueue(urls: urls, activeURLs: activeURLs, label: label, subfolders: subfolders,
                      flatDotFolders: flatDotFolders, foldersBeyondDepth: foldersBeyondDepth, identity: identity)
    }

    func advance(_ conditions: ProcessingRunQueue.AdvanceConditions) -> ProcessingRunQueue.Batch? {
        queue.advance(conditions)
    }

    func checkFiles(
        for batch: ProcessingRunQueue.Batch,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> ProcessingRunQueue.Batch.AdmissionCheck {
        batch.checkFiles(fileExists: fileExists, identity: identity)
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
