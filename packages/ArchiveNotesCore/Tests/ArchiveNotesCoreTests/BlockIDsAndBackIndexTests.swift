import ArchiveNotesCore
import Foundation
import XCTest

final class BlockIDsAndBackIndexTests: XCTestCase {
    func testStableBlockIdRoundTripAndReorderResolution() {
        let idA = UUID()
        let idB = UUID()
        let bA = Block(kind: .freeform, blockId: idA, markdown: "First passage.\n", unknownHeaderFields: [])
        let bB = Block(kind: .readerPage, blockId: idB,
                       source: SourceAnchor(display: "Box 1, p. 4", page: 4),
                       markdown: "Second passage.\n", unknownHeaderFields: [])

        let serialized = BlockParser.serialize(leadingText: nil, blocks: [bA, bB])
        XCTAssertTrue(serialized.contains("id: \(idA.uuidString.lowercased())"))
        XCTAssertTrue(serialized.contains("id: \(idB.uuidString.lowercased())"))

        let (_, reparsed) = BlockParser.parse(serialized)
        XCTAssertEqual(reparsed, [bA, bB])

        // Reorder / insert a new block at index 0 -> stable blockId still resolves bB cleanly!
        let inserted = Block(kind: .freeform, markdown: "Inserted intro.\n", unknownHeaderFields: [])
        let reordered = [inserted, bB, bA]
        XCTAssertEqual(Block.resolveTargetIndex(in: reordered, blockId: idB, fallbackIndex: 1), 1)
        XCTAssertEqual(Block.resolveTargetIndex(in: reordered, blockId: idA, fallbackIndex: 0), 2)
        // Legacy extract without blockId still falls back cleanly to index
        XCTAssertEqual(Block.resolveTargetIndex(in: reordered, blockId: nil, fallbackIndex: 0), 0)
    }

    func testReverseExtractBackIndexAndSourceBlockIdRoundTrip() {
        let noteId = UUID()
        let blockId = UUID()
        let now = Date()
        let sourceNote = Item(
            id: noteId,
            kind: .note,
            title: "Terman Oral History",
            dateUncertain: false,
            tags: [],
            zotero: [],
            roundup: false,
            created: now,
            modified: now,
            schema: 1,
            blocks: [Block(kind: .freeform, blockId: blockId, markdown: "Key quote.", unknownHeaderFields: [])],
            unknownFrontMatter: []
        )

        let anchor = SourceAnchor.notePassage(
            sourceNoteId: noteId,
            sourceBlockIndex: 0,
            sourceTitle: sourceNote.title,
            sourceDateDisplay: "1974",
            sourceBlockId: blockId
        )
        let extractBlock = Block(kind: .notePassage, source: anchor, markdown: "Key quote.", unknownHeaderFields: [])
        // Verify source_block_id survives BlockParser round-trip
        let md = BlockParser.serialize(leadingText: nil, blocks: [extractBlock])
        XCTAssertTrue(md.contains("source_block_id: \(blockId.uuidString.lowercased())"))
        let (_, parsedBlocks) = BlockParser.parse(md)
        XCTAssertEqual(parsedBlocks.first?.source?.sourceBlockId, blockId)

        let ex1 = Item(
            id: UUID(), kind: .extract, title: "B — Silicon Valley Quote",
            dateUncertain: false, tags: [], zotero: [], roundup: false,
            created: now, modified: now, schema: 1,
            blocks: parsedBlocks, unknownFrontMatter: []
        )
        let ex2 = Item(
            id: UUID(), kind: .extract, title: "A — Earlier Extract",
            dateUncertain: false, tags: [], zotero: [], roundup: false,
            created: now, modified: now, schema: 1,
            blocks: [
                Block(kind: .notePassage,
                      source: SourceAnchor.notePassage(sourceNoteId: noteId, sourceBlockIndex: 0,
                                                       sourceTitle: sourceNote.title, sourceDateDisplay: ""),
                      markdown: "Legacy extract without blockId.", unknownHeaderFields: []),
            ],
            unknownFrontMatter: []
        )

        let backIndex = ExtractBackIndex(items: [sourceNote, ex1, ex2])
        XCTAssertEqual(backIndex.extractCount(for: noteId), 2)
        XCTAssertEqual(backIndex.extractsDerived(from: noteId).map(\.title),
                       ["A — Earlier Extract", "B — Silicon Valley Quote"])
        XCTAssertEqual(backIndex.extractsReferencing(sourceNoteId: noteId, blockId: blockId).map(\.id), [ex1.id])
    }
}
