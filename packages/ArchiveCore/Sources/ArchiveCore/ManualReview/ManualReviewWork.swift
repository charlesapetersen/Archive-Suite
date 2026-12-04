import Foundation

/// Off-main-actor work for a review step that the editor's Cancel button can stop (S-093). Awaiting a
/// `Task.detached`'s `value` does not pass the caller's cancellation on, so the Cancel button cancelled only the
/// editor's own task while the slow work ran to the end and its preview opened anyway.
///
/// Use it only for work that prepares or reads. A step that publishes files keeps a plain detached task, so a Cancel
/// never stops it part way through.
public enum ManualReviewWork {
    public static func detached<T: Sendable>(priority: TaskPriority = .userInitiated,
                                             _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task.detached(priority: priority, operation: operation)
        let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        return value
    }
}
