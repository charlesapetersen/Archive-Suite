import Foundation

/// Revisioned per-sender drain holds. Stored separately from Drive state so restoring an Android
/// cable hold does not schedule a Drive scan. Retain zero revisions to reject delayed positives.
public struct AOADrainLedger: Codable, Equatable, Sendable {
    private struct Report: Codable, Equatable, Sendable {
        let revision: Int64
        let pending: Int
    }
    private var reports: [UUID: Report] = [:]

    public init() {}

    public var pendingCount: Int { reports.values.map(\.pending).max() ?? 0 }

    public mutating func report(sender: UUID, revision: Int64, pending: Int, viaAOA: Bool,
                                knownRevision: Int64) {
        let previous = reports[sender]
        // On a retry of the same structured status, persist any in-memory change from its first
        // attempt. Only a strictly newer state from the same sender advances a saved hold.
        guard revision > (previous?.revision ?? 0), revision >= knownRevision,
              viaAOA || (previous?.pending ?? 0) > 0 else { return }
        // An initial zero doesn't establish a hold, but a later zero is needed to fence a
        // delayed pre-drain positive across restart.
        guard pending > 0 || previous != nil else { return }
        reports[sender] = Report(revision: revision, pending: pending)
    }

    public func clearingHolds() -> Self {
        var cleared = self
        cleared.reports = reports.mapValues { Report(revision: $0.revision, pending: 0) }
        return cleared
    }
}
