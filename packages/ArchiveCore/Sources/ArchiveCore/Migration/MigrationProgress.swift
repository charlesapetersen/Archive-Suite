import Foundation

/// Delivered on the operation's worker. Inventory visits have an unknown total.
public struct MigrationProgress: Sendable {
    public enum Phase: Sendable {
        case inventory, mapping, planning, checkingSources, filing, staging, verifying, containers
    }

    public typealias Handler = @Sendable (MigrationProgress) -> Void

    public let phase: Phase
    public let completed: Int
    public let total: Int?
    public let currentPath: String?

    static func report(_ handler: Handler?, _ phase: Phase, _ completed: Int = 0,
                       _ total: Int? = nil, path: String? = nil) throws {
        try Task.checkCancellation()
        handler?(.init(phase: phase, completed: completed, total: total, currentPath: path))
        try Task.checkCancellation()
    }
}
