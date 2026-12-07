import Testing
import Foundation
import AppKit
@testable import ArchiveNotes

@Suite("NotesItemDrag — pasteboard codec and drop operation")
struct NotesItemDragTests {

    @Test func roundTripsIDsInOrderAndSourceFolder() {
        let payload = NotesItemDrag.Payload(ids: [UUID(), UUID(), UUID()], sourceFolderID: UUID())
        #expect(NotesItemDrag.decode(NotesItemDrag.encode(payload)) == payload)
    }

    @Test func stringRoundTripsWithoutSourceFolder() {
        let payload = NotesItemDrag.Payload(ids: [UUID(), UUID()], sourceFolderID: nil)
        let text = String(decoding: NotesItemDrag.encode(payload), as: UTF8.self)
        #expect(NotesItemDrag.decode(string: text) == payload)
    }

    @Test func malformedDataCannotProduceAPayload() {
        #expect(NotesItemDrag.decode(Data("not json".utf8)) == nil)
        #expect(NotesItemDrag.decode(Data()) == nil)
        #expect(NotesItemDrag.decode(string: "[\"\(UUID())\"]") == nil)
    }

    @Test func rejectsPayloadFromAnotherProcess() {
        let json = """
            {"ids":["\(UUID())"],"sourceFolderID":"\(UUID())","processID":"\(UUID())"}
            """
        #expect(NotesItemDrag.decode(string: json) == nil)
    }

    @Test func optionModifierPicksReplicateElseMove() {
        #expect(NotesItemDrag.operation(optionHeld: true) == .copy)   // ⌥ = replicate
        #expect(NotesItemDrag.operation(optionHeld: false) == .move)  // plain = move
    }

    @Test func folderDragAlwaysMoves() {
        #expect(NotesItemDrag.operation(isFolder: true, optionHeld: true) == .move)
        #expect(NotesItemDrag.operation(isFolder: true, optionHeld: false) == .move)
        #expect(NotesItemDrag.operation(isFolder: false, optionHeld: true) == .copy)
        #expect(NotesItemDrag.operation(isFolder: false, optionHeld: false) == .move)
    }

    // W40.fix-notes-folder-drag: the row's highlight and its drop both come from these two.

    @Test func folderDropZoneSplitsTheRowIntoEdgesAndMiddle() {
        #expect(NotesItemDrag.dropZone(y: 0, rowHeight: 24, isFolder: true) == .before)
        #expect(NotesItemDrag.dropZone(y: 6, rowHeight: 24, isFolder: true) == .before)
        #expect(NotesItemDrag.dropZone(y: 7, rowHeight: 24, isFolder: true) == .into)
        #expect(NotesItemDrag.dropZone(y: 12, rowHeight: 24, isFolder: true) == .into)
        #expect(NotesItemDrag.dropZone(y: 17, rowHeight: 24, isFolder: true) == .into)
        #expect(NotesItemDrag.dropZone(y: 18, rowHeight: 24, isFolder: true) == .after)
        #expect(NotesItemDrag.dropZone(y: 24, rowHeight: 24, isFolder: true) == .after)
    }

    @Test func notesAndUnmeasuredRowsAlwaysDropInto() {
        for y in [0.0, 12, 24] {
            #expect(NotesItemDrag.dropZone(y: y, rowHeight: 24, isFolder: false) == .into)
        }
        #expect(NotesItemDrag.dropZone(y: 0, rowHeight: 0, isFolder: true) == .into)
    }

    @Test func dragKindReadsTheDragPasteboard() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("an.test.drag.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        // Note rows from the table: the ids type wins even though `.string` holds JSON too.
        let note = UUID()
        let data = NotesItemDrag.encode(.init(ids: [note], sourceFolderID: nil))
        let item = NSPasteboardItem()
        item.setData(data, forType: NotesItemDrag.pasteboardType)
        item.setString(String(decoding: data, as: UTF8.self), forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        #expect(NotesItemDrag.dragKind(on: pasteboard) == .items)

        // A folder row's drag: its id as text.
        let folder = UUID()
        pasteboard.clearContents()
        pasteboard.setString(folder.uuidString, forType: .string)
        #expect(NotesItemDrag.dragKind(on: pasteboard) == .folder(folder))

        // The folder type, when it is there, is read first.
        let other = UUID()
        let folderType = NSPasteboard.PasteboardType(NotesItemDrag.folderTypeIdentifier)
        pasteboard.declareTypes([folderType, .string], owner: nil)
        pasteboard.setData(Data(other.uuidString.utf8), forType: folderType)
        pasteboard.setString("not an id", forType: .string)
        #expect(NotesItemDrag.dragKind(on: pasteboard) == .folder(other))

        // Text from another app, and nothing at all.
        pasteboard.clearContents()
        pasteboard.setString("some dragged words", forType: .string)
        #expect(NotesItemDrag.dragKind(on: pasteboard) == .other)
        pasteboard.clearContents()
        #expect(NotesItemDrag.dragKind(on: pasteboard) == .other)
    }
}
