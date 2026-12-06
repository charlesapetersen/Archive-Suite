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

/// One passage's provenance, in the order it occurs in the extract.
struct ExtractPassage: Sendable {
    let noteID: UUID
    let blockID: UUID?
    let blockIndex: Int?

    init(noteID: UUID, blockID: UUID?, blockIndex: Int?) {
        self.noteID = noteID
        self.blockID = blockID
        self.blockIndex = blockIndex
    }

    init?(_ block: Block) {
        guard block.kind == .notePassage, let source = block.source,
              let target = source.notePassageTarget else { return nil }
        self.init(noteID: target.id, blockID: source.sourceBlockId, blockIndex: target.block)
    }
}

extension DerivedExtractRef {
    init(id: UUID, title: String, passages: [ExtractPassage]) {
        var seenBlockIDs: Set<UUID> = []
        let blockIDs = passages.compactMap(\.blockID).filter { seenBlockIDs.insert($0).inserted }
        let blockIndices = Set(passages.compactMap(\.blockIndex)).sorted()
        self.init(id: id, title: title, passageCount: passages.count,
                  referencedBlockIds: blockIDs, referencedBlockIndices: blockIndices)
    }

    static func orderedByTitle(_ lhs: Self, _ rhs: Self) -> Bool {
        let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
    }
}

/// Pure, deterministic reverse index from source note UUID -> derived extracts.
public struct ExtractBackIndex: Equatable, Sendable {
    private var bySourceNote: [UUID: [DerivedExtractRef]]

    public init(items: [Item]) {
        var acc: [UUID: [DerivedExtractRef]] = [:]
        for item in items where item.kind == .extract {
            let passagesBySource = Dictionary(grouping: item.blocks.compactMap(ExtractPassage.init), by: \.noteID)
            for (sourceId, passages) in passagesBySource {
                acc[sourceId, default: []].append(
                    DerivedExtractRef(id: item.id, title: item.title, passages: passages)
                )
            }
        }
        for key in acc.keys {
            acc[key]?.sort(by: DerivedExtractRef.orderedByTitle)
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
