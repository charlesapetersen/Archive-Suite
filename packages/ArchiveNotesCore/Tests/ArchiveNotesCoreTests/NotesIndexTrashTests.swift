import Foundation
import Testing
@testable import ArchiveNotesCore

struct NotesIndexTrashTests {
    enum Projection: CaseIterable {
        case scan, editorSave, withoutFileReference
    }

    @Test(arguments: Projection.allCases)
    func delayedRowStaysOutOfAllNotesAndSearchUntilFreshPutBackProjection(_ projection: Projection) async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NotesIndexTrash-\(UUID())")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch.appendingPathComponent("Fixture.archivenotes"))
        let index = NotesIndex(url: scratch.appendingPathComponent("search.sqlite"))
        try await index.open()
        let time = Date()
        let item = Item(id: UUID(), kind: .note, title: "Scratch", dateUncertain: false, tags: [],
                        zotero: [], roundup: false, created: time, modified: time, schema: 1,
                        blocks: [], unknownFrontMatter: [])
        let ref = try await store.create(item)
        try await index.upsertBatch([NoteIndexRow(item: item, ref: ref)])
        try #require(await index.allSummaries().map(\.id) == [item.id])

        let save = try await store.saveBody("Searchable passage", basedOn: "", for: item.id).current
        let delayed: NoteIndexRow
        switch projection {
        case .scan:
            delayed = try #require(NoteIndexRow(reading: save.ref.url))
        case .editorSave:
            delayed = NoteIndexRow(item: save.item, ref: save.ref)
        case .withoutFileReference:
            delayed = NoteIndexRow(item: save.item, mtime: save.ref.mtime)
        }

        // Hold the projection here while the app's Trash sequence moves the note and drops its cache row.
        try await store.delete(item.id)
        try await index.deleteItems([item.id])
        try #require(await store.isTrashed(item.id))
        try #require(await index.allSummaries().isEmpty)
        try await index.upsertBatch([delayed])
        #expect(await index.allSummaries().isEmpty)
        #expect(await index.search("searchable").isEmpty)

        // Put Back moves the same Markdown home. Its original file identity and mtime are valid again,
        // but only a projection captured after the deletion should populate the index.
        _ = try await store.putBack(item.id)
        let restored = try await store.currentItemTransaction(item.id)
        try #require(restored.ref.mtime == save.ref.mtime)
        try await index.upsertBatch([delayed])
        if projection == .editorSave {
            // A save can also suspend before it builds the row from its captured transaction.
            try await index.upsertBatch([NoteIndexRow(item: save.item, ref: save.ref)])
        }
        #expect(await index.allSummaries().isEmpty)
        #expect(await index.search("searchable").isEmpty)

        try await index.upsertBatch([NoteIndexRow(item: restored.item, ref: restored.ref)])
        #expect(await index.allSummaries().map(\.id) == [item.id])
        #expect(await index.search("searchable") == [item.id])
        await index.close()
    }
}
