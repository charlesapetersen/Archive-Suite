import Foundation
import os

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
    /// Advanced by `reset`, so a save still in flight across a reset does not record its revision over the reload.
    private var generation = 0

    public init(store: ManualReviewStore, persistedRevision: UInt64, debounce: Duration = .milliseconds(250)) {
        self.store = store
        self.persistedRevision = persistedRevision
        self.debounce = debounce
        Self.registry.withLock { live in
            live.removeAll { $0.coordinator == nil }
            live.append(Weak(coordinator: self))
        }
    }

    private struct Weak: @unchecked Sendable {
        weak var coordinator: ManualReviewSaveCoordinator?
    }

    /// Every live coordinator, so a quit can save the edits still waiting for their debounce (S-094).
    private static let registry = OSAllocatedUnfairLock<[Weak]>(initialState: [])

    private static var live: [ManualReviewSaveCoordinator] {
        registry.withLock { $0.compactMap(\.coordinator) }
    }

    /// Whether any review editor's coordinator is still alive and may hold an unsaved edit.
    public static var hasLive: Bool { !live.isEmpty }

    /// Save every live coordinator's pending draft now. Returns the errors of those that failed; their drafts stay
    /// pending.
    public static func flushAll() async -> [Error] {
        var failures: [Error] = []
        for coordinator in live {
            do { try await coordinator.flush() } catch { failures.append(error) }
        }
        return failures
    }

    /// Record a newer draft revision to be saved off the main actor after `debounce`.
    /// Stale or duplicate revisions are ignored so out-of-order tasks can never regress on-disk state.
    public func enqueue(_ draft: ManualReviewDraft, onError: (@Sendable (Error) -> Void)? = nil) {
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
                onError?(error)
            }
        }
    }

    /// Immediately persist any pending draft revision off `@MainActor` and wait for completion.
    /// Flushes run one after another: each waits for the one before it to finish its bookkeeping, so it reads the
    /// revision that flush published rather than the one it was given (S-094).
    public func flush() async throws {
        scheduledTask?.cancel()
        scheduledTask = nil
        let previous = activeFlush
        let task = Task {
            _ = await previous?.result
            try await self.drain()
        }
        activeFlush = task
        defer { if activeFlush == task { activeFlush = nil } }
        try await task.value
    }

    /// Drop any unsaved draft and take `revision` as the one on disk, after the editor reloads a draft that
    /// another window changed. The dropped draft was built on the superseded state, so saving it would undo
    /// that window's change.
    public func reset(persistedRevision revision: UInt64) {
        scheduledTask?.cancel()
        scheduledTask = nil
        pendingDraft = nil
        lastError = nil
        persistedRevision = revision
        generation += 1
    }

    private func drain() async throws {
        while let draft = pendingDraft {
            guard draft.revision > persistedRevision else {
                pendingDraft = nil
                break
            }
            let expected = persistedRevision
            let started = generation
            pendingDraft = nil
            let store = self.store
            let save = Task.detached(priority: .userInitiated) {
                try store.save(draft, replacing: expected)
            }
            do {
                try await save.value
                guard generation == started else { return }
                persistedRevision = draft.revision
                lastError = nil
            } catch {
                guard generation == started else { throw error }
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
