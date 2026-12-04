import Foundation

/// W49.notes-block-ids: reverse back-index mapping each source note (and optionally durable
/// per-block GUIDs within it) to the snapshot extracts derived from that note.
public struct DerivedExtractRef: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let passageCount: Int
    public let referencedBlockIds: [UUID]
    public let referencedBlockIndices: [Int]

    public init(
        id: UUID,
        title: String,
        passageCount: Int,
        referencedBlockIds: [UUID] = [],
        referencedBlockIndices: [Int] = []
    ) {
        self.id = id
        self.title = title
        self.passageCount = passageCount
        self.referencedBlockIds = referencedBlockIds
        self.referencedBlockIndices = referencedBlockIndices
    }
}

/// Pure, deterministic reverse index from source note UUID -> derived extracts.
public struct ExtractBackIndex: Equatable, Sendable {
    private var bySourceNote: [UUID: [DerivedExtractRef]]

    public init(items: [Item]) {
        var acc: [UUID: [DerivedExtractRef]] = [:]
        for item in items where item.kind == .extract {
            var passagesBySource: [UUID: (count: Int, blockIds: [UUID], indices: [Int])] = [:]
            for block in item.blocks where block.kind == .notePassage {
                guard let target = block.source?.notePassageTarget else { continue }
                var entry = passagesBySource[target.id] ?? (0, [], [])
                entry.count += 1
                if let bid = block.source?.sourceBlockId, !entry.blockIds.contains(bid) {
                    entry.blockIds.append(bid)
                }
                if let bIdx = target.block, !entry.indices.contains(bIdx) {
                    entry.indices.append(bIdx)
                }
                passagesBySource[target.id] = entry
            }
            for (sourceId, entry) in passagesBySource {
                acc[sourceId, default: []].append(
                    DerivedExtractRef(
                        id: item.id,
                        title: item.title,
                        passageCount: entry.count,
                        referencedBlockIds: entry.blockIds,
                        referencedBlockIndices: entry.indices.sorted()
                    )
                )
            }
        }
        for key in acc.keys {
            acc[key]?.sort {
                if $0.title.localizedCaseInsensitiveCompare($1.title) != .orderedSame {
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                return $0.id.uuidString < $1.id.uuidString
            }
        }
        self.bySourceNote = acc
    }

    /// All extracts derived from `sourceNoteId`, sorted stably by title.
    public func extractsDerived(from sourceNoteId: UUID) -> [DerivedExtractRef] {
        bySourceNote[sourceNoteId] ?? []
    }

    /// Number of distinct extracts derived from `sourceNoteId`.
    public func extractCount(for sourceNoteId: UUID) -> Int {
        bySourceNote[sourceNoteId]?.count ?? 0
    }

    /// Extracts derived specifically from a durable block GUID inside `sourceNoteId`.
    public func extractsReferencing(sourceNoteId: UUID, blockId: UUID) -> [DerivedExtractRef] {
        (bySourceNote[sourceNoteId] ?? []).filter { $0.referencedBlockIds.contains(blockId) }
    }
}
