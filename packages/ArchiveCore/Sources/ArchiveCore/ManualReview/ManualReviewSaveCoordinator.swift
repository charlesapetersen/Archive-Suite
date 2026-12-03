import Foundation

/// Debounces and serializes `ManualReviewStore.save` off `@MainActor` while preserving strict revision ordering
/// (W49.manual-review-ui-responsiveness). Coalesces rapid in-memory edits (e.g. per-keystroke field changes)
/// into a single `flock` + JSON encode + `fsync` write, and supports explicit `flush()` before export/close.
public actor ManualReviewSaveCoordinator {
    private let store: ManualReviewStore
    private let debounce: Duration
    private var persistedRevision: UInt64
    private var pendingDraft: ManualReviewDraft?
    private var scheduledTask: Task<Void, Never>?
    private var activeFlush: Task<Void, Error>?
    private var lastError: Error?

    public init(store: ManualReviewStore, persistedRevision: UInt64, debounce: Duration = .milliseconds(250)) {
        self.store = store
        self.persistedRevision = persistedRevision
        self.debounce = debounce
    }

    /// Record a newer draft revision to be saved off the main actor after `debounce`.
    /// Stale or duplicate revisions are ignored so out-of-order tasks can never regress on-disk state.
    public func enqueue(_ draft: ManualReviewDraft, onError: (@Sendable (String) -> Void)? = nil) {
        let floor = pendingDraft?.revision ?? persistedRevision
        guard draft.revision > floor else { return }
        pendingDraft = draft
        lastError = nil
        scheduledTask?.cancel()
        let delay = debounce
        scheduledTask = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            do {
                try await self.flush()
            } catch {
                onError?(error.localizedDescription)
            }
        }
    }

    /// Immediately persist any pending draft revision off `@MainActor` and wait for completion.
    public func flush() async throws {
        scheduledTask?.cancel()
        scheduledTask = nil
        if let activeFlush {
            try await activeFlush.value
        }
        while let draft = pendingDraft {
            guard draft.revision > persistedRevision else {
                pendingDraft = nil
                break
            }
            let expected = persistedRevision
            pendingDraft = nil
            let store = self.store
            let task = Task.detached(priority: .userInitiated) {
                try store.save(draft, replacing: expected)
            }
            activeFlush = task
            do {
                try await task.value
                activeFlush = nil
                persistedRevision = draft.revision
                lastError = nil
            } catch {
                activeFlush = nil
                // Preserve the unsaved draft if no newer revision arrived while saving.
                if pendingDraft == nil {
                    pendingDraft = draft
                }
                lastError = error
                throw error
            }
        }
    }

    /// Update the known on-disk revision after an external reload (e.g. post-commit `store.open`).
    public func syncPersistedRevision(_ revision: UInt64) {
        if revision >= persistedRevision {
            persistedRevision = revision
            if let pending = pendingDraft, pending.revision <= revision {
                pendingDraft = nil
            }
        }
    }

    public func currentPersistedRevision() -> UInt64 {
        persistedRevision
    }
}
