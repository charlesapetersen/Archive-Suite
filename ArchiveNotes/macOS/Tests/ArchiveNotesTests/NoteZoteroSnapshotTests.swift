import Testing
import Foundation
@testable import ArchiveNotes
import ArchiveNotesCore

// S-233 (`W50.rc2-notes-s233-verify`) — the body read leaves the note's Zotero links in `NotesModel.zoteroSnapshots`, so
// the detail pane's Zotero views can draw them in the pass the note changes, not "no reference" until a second read.
// Scratch `mktemp` store only.

@Suite("NotesModel Zotero snapshots — taken with the body read")
@MainActor
struct NoteZoteroSnapshotTests {

    struct Env { let model: NotesModel; let store: NoteStore; let index: NotesIndex; let root: URL }

    private func makeEnv() async throws -> Env {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notes-zotero-snapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.db"))
        try await index.open()
        let org = OrganizationStore(index: index)
        try await org.load(storeRoot: root)
        let store = NoteStore(root: root)
        let model = NotesModel(organization: org, index: index, noteStore: store)
        return Env(model: model, store: store, index: index, root: root)
    }

    private func cleanup(_ env: Env) async {
        await env.index.close()
        try? FileManager.default.removeItem(at: env.root)
    }

    private func makeNote(_ env: Env, zotero: [ZoteroRef] = [], body: String? = nil) async throws -> UUID {
        let item = Item(id: UUID(), kind: .note, title: "Note", date: nil,
                        datePrecision: nil, dateUncertain: false, quality: nil, tags: [], zotero: zotero,
                        roundup: false, created: Date(), modified: Date(), schema: 1, blocks: [],
                        unknownFrontMatter: [], trailingBodyRaw: body)
        _ = try await env.store.create(item)
        return item.id
    }

    @Test("loading a body records the note's references and attached links")
    func bodyReadRecordsSnapshot() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let ref = try #require(ZoteroSelectLink.parse("zotero://select/library/items/ABCD1234"))
        let withRef = try await makeNote(env, zotero: [ref])
        let without = try await makeNote(env, body: "Plain text.")
        #expect(env.model.zoteroSnapshot(for: withRef) == nil)

        _ = await env.model.loadBody(for: withRef)
        _ = await env.model.loadBody(for: without)

        let snapshot = try #require(env.model.zoteroSnapshot(for: withRef))
        #expect(snapshot.refs.map(\.selectLink) == [ref.selectLink])
        #expect(snapshot.attachedLinks == [ref.selectLink])
        #expect(env.model.zoteroSnapshot(for: without)?.refs.isEmpty == true)
        #expect(env.model.zoteroSnapshot(for: nil) == nil)
    }

    @Test("a later read replaces the snapshot, and only the last eight notes are kept")
    func snapshotIsReplacedAndBounded() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let first = try await makeNote(env)
        _ = await env.model.loadBody(for: first)
        #expect(env.model.zoteroSnapshot(for: first)?.refs.isEmpty == true)

        let ref = try #require(ZoteroSelectLink.parse("zotero://select/library/items/WXYZ9876"))
        let item = try await env.store.load(first)
        var updated = item
        updated.zotero = [ref]
        _ = try await env.store.save(updated)
        _ = await env.model.itemForZoteroAutoFill(first)
        #expect(env.model.zoteroSnapshot(for: first)?.refs.map(\.selectLink) == [ref.selectLink])

        var later: [UUID] = []
        for _ in 0..<8 {
            let id = try await makeNote(env)
            _ = await env.model.loadBody(for: id)
            later.append(id)
        }
        #expect(env.model.zoteroSnapshot(for: first) == nil, "the oldest snapshot is dropped past eight")
        #expect(later.allSatisfy { env.model.zoteroSnapshot(for: $0) != nil })
        #expect(env.model.zoteroSnapshots.count == 8)
    }
}
