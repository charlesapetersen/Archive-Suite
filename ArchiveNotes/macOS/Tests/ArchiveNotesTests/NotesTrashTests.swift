import Testing
import Foundation
@testable import ArchiveNotes
@testable import ArchiveNotesCore

/// W40.fix-notes-delete-undo (Tier-2 — the delete path). A confirmed delete moves the note into the
/// store's own `Trash/`, recording the folders that held it; Put Back (the Trash view, and Edit ▸ Undo)
/// brings it home, re-indexed and filed again; Empty Trash sends it on to the Finder's Trash. All on a
/// scratch store — never a real corpus (Prime Directive #1).
@Suite("NotesTrash — delete, put back, empty")
@MainActor
struct NotesTrashTests {

    struct Env {
        let nav: NotesNavigationModel
        let model: NotesModel
        let org: OrganizationStore
        let store: NoteStore
        let index: NotesIndex
        let root: URL
        let finderTrash: URL
    }

    private func makeEnv(withIndexer: Bool = false) async throws -> Env {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notes-trash-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = NotesIndex(url: root.appendingPathComponent("index.db"))
        try await index.open()
        let org = OrganizationStore(index: index)
        try await org.load(storeRoot: root)
        let finderTrash = root.appendingPathComponent("finder-trash", isDirectory: true)
        let store = NoteStore(root: root, finderTrashForTesting: finderTrash)
        let model = NotesModel(organization: org, index: index, noteStore: store,
                               indexer: withIndexer ? NotesIndexer(index: index) : nil)
        let nav = NotesNavigationModel(model: model, defaultKind: .note)
        return Env(nav: nav, model: model, org: org, store: store, index: index, root: root,
                   finderTrash: finderTrash)
    }

    private func cleanup(_ env: Env) async {
        await env.index.close()
        try? FileManager.default.removeItem(at: env.root)
    }

    private func makeNote(_ env: Env, _ title: String) async throws -> UUID {
        let item = Item(id: UUID(), kind: .note, title: title, date: nil, datePrecision: nil,
                        dateUncertain: false, quality: nil, tags: [], zotero: [], roundup: false,
                        created: Date(), modified: Date(), schema: 1, blocks: [],
                        unknownFrontMatter: [], trailingBodyRaw: nil)
        let ref = try await env.store.create(item)
        try await env.index.upsertBatch([NoteIndexRow(item: item, mtime: ref.mtime)])
        await env.model.reloadItems()
        return item.id
    }

    private func dir(_ env: Env, _ area: String, _ id: UUID) -> URL {
        env.root.appendingPathComponent(area, isDirectory: true)
            .appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test("a confirmed delete moves the note into the store's Trash, listed with its folders")
    func deleteLandsInStoreTrash() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        let f2 = try await env.org.createFolder(name: "F2", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        try await env.org.addMembership(item: a, folder: f2)

        let trashed = await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true))

        #expect(trashed, "the delete reports the note reached the Trash")
        #expect(!exists(dir(env, "items", a)), "the note left the library")
        #expect(exists(dir(env, "Trash", a)), "it waits in the store's Trash, not gone")
        #expect(!env.model.allItems.contains { $0.id == a })
        let listed = try #require(env.model.trashedNotes.first { $0.id == a })
        #expect(listed.title == "Alpha")
        #expect(Set(listed.formerFolderIds) == [f1, f2])
    }

    @Test("Put Back brings the note home, re-indexed and filed in every folder that held it")
    func putBackRestoresNoteAndPlacements() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        let f2 = try await env.org.createFolder(name: "F2", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f2)
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))

        let restored = await env.model.putBack([a])

        #expect(restored == [a])
        #expect(exists(dir(env, "items", a)))
        #expect(!exists(dir(env, "Trash", a)))
        #expect(env.model.allItems.contains { $0.id == a }, "listed under All Notes again")
        #expect(Set(env.org.foldersContaining(item: a)) == [f1, f2], "filed back in both folders")
        #expect(env.model.trashedNotes.isEmpty)
        #expect(!env.model.noteWasTrashed(a))
        #expect(try await env.store.load(a).title == "Alpha", "the note's content came back intact")
    }

    @Test("Put Back and Undo explain a refused index row and Reload Library restores it", arguments: [false, true])
    func restoreWithIndexRefusal(useUndo: Bool) async throws {
        let env = try await makeEnv(withIndexer: true); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let b = try await makeNote(env, "Beta")
        let folder = try await env.org.createFolder(name: "Filed", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: folder)
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        try await env.index.executeForTesting("""
            CREATE TRIGGER refuse_alpha_restore BEFORE INSERT ON items
            WHEN NEW.id = '\(a.uuidString)'
            BEGIN SELECT RAISE(ABORT, 'scratch restore upsert refusal'); END;
            """)

        let undo = UndoManager()
        if useUndo {
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            env.nav.registerUndoOfDelete(a, title: "Alpha", with: undo)
            undo.endUndoGrouping()
            undo.undo()
            await env.nav.deleteHistorySettled()
            #expect(undo.canRedo)
        } else {
            #expect(await env.model.putBack([a]) == [a])
        }

        #expect(env.model.trashedNotes.isEmpty)
        #expect(try await env.store.load(a).title == "Alpha")
        #expect(env.org.foldersContaining(item: a) == [folder])
        #expect(env.model.allItems.map(\.id) == [b])
        #expect(await env.index.search("alpha").isEmpty)
        #expect(await env.index.search("beta") == [b])
        #expect(env.model.statusMessage?.contains("Reload Library") == true)

        try await env.index.executeForTesting("DROP TRIGGER refuse_alpha_restore;")
        await env.model.reloadLibrary()
        #expect(Set(env.model.allItems.map(\.id)) == [a, b])
        #expect(await env.index.search("alpha") == [a])
        #expect(env.org.foldersContaining(item: a) == [folder])
        #expect(env.model.statusMessage?.contains("Library reloaded") == true)
    }

    @Test("a Trash receipt write failure keeps the note and both placements")
    func receiptWriteFailureKeepsNoteAndPlacements() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        let f2 = try await env.org.createFolder(name: "F2", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        try await env.org.addMembership(item: a, folder: f2)

        // The directory moves with the note, so it blocks an atomic receipt write on either side.
        let receipt = dir(env, "items", a).appendingPathComponent(NoteStore.trashRecordName, isDirectory: true)
        try FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: false)
        let marker = receipt.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)

        let trashed = await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true))

        #expect(!trashed)
        #expect(env.model.trashedNotes.isEmpty)
        #expect(env.model.allItems.contains { $0.id == a })
        #expect(Set(env.org.foldersContaining(item: a)) == [f1, f2])
        #expect(Set(try await env.index.allMemberships().filter { $0.itemId == a }.map(\.folderId)) == [f1, f2])
        #expect(try await env.store.load(a).title == "Alpha")
        #expect(try String(contentsOf: marker, encoding: .utf8) == "keep")
    }

    @Test("Put Back recovers an older note with a missing or malformed receipt", arguments: [false, true])
    func legacyPutBackReportsMissingReceipt(malformed: Bool) async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let deletion = NotesNavigationModel.PendingDeletion(itemId: a, folderId: nil, title: "Alpha", allInstances: true)
        try #require(await env.nav.confirmDeletion(deletion))
        let receipt = dir(env, "Trash", a).appendingPathComponent(NoteStore.trashRecordName)
        try FileManager.default.removeItem(at: receipt)
        if malformed {
            try FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: false)
            try Data("keep".utf8).write(to: receipt.appendingPathComponent("keep.txt"))
        }

        #expect(await env.model.putBack([a]) == [a])
        #expect(try await env.store.load(a).title == "Alpha")
        #expect(env.model.statusMessage?.contains("previous folders couldn't be read") == true)
        if malformed {
            let entries = try FileManager.default.contentsOfDirectory(at: dir(env, "items", a),
                                                                      includingPropertiesForKeys: nil)
            let recovery = try #require(entries.first { $0.lastPathComponent.hasPrefix(".archivenotes-trash-recovery-") })
            #expect(try String(contentsOf: recovery.appendingPathComponent("keep.txt"), encoding: .utf8) == "keep")
        }
        #expect(await env.nav.confirmDeletion(deletion), "a later delete can write a fresh receipt")
    }

    @Test("a failed placement removal rolls back the Trash move")
    func failedPlacementRemovalRollsBackTrashMove() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        let f2 = try await env.org.createFolder(name: "F2", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        try await env.org.addMembership(item: a, folder: f2)
        try await env.index.executeForTesting("""
            CREATE TRIGGER reject_placement_delete BEFORE DELETE ON memberships
            BEGIN SELECT RAISE(ABORT, 'scratch placement delete failure'); END;
            """)

        #expect(!(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true))))
        #expect(env.model.trashedNotes.isEmpty)
        #expect(try await env.store.load(a).title == "Alpha")
        #expect(Set(env.org.foldersContaining(item: a)) == [f1, f2])
        #expect(Set(try await env.index.allMemberships().filter { $0.itemId == a }.map(\.folderId)) == [f1, f2])
    }

    @Test("a note whose folder was deleted meanwhile is put back under All Notes, and says so")
    func putBackWithFolderGone() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: f1, title: "Alpha")))
        _ = await env.model.deleteFolder(f1)

        #expect(await env.model.putBack([a]) == [a])
        #expect(env.org.foldersContaining(item: a).isEmpty)
        #expect(env.model.allItems.contains { $0.id == a })
        #expect(env.model.statusMessage?.contains("All Notes") == true)
    }

    @Test("Put Back never overwrites a note already home with the same id")
    func putBackRefusesToOverwrite() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        // Something put a note of that id back by hand.
        try FileManager.default.createDirectory(at: dir(env, "items", a), withIntermediateDirectories: true)
        let marker = dir(env, "items", a).appendingPathComponent("keep.md")
        try Data("mine".utf8).write(to: marker)

        #expect(await env.model.putBack([a]).isEmpty)
        #expect(try String(contentsOf: marker, encoding: .utf8) == "mine", "the note at home is untouched")
        #expect(exists(dir(env, "Trash", a)), "the trashed copy stays in the Trash")
        #expect(env.model.statusMessage?.contains("still in the Trash") == true)
    }

    @Test("the Trash survives a relaunch: a fresh model lists what an earlier one deleted")
    func trashListedAfterRelaunch() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        let fresh = NotesModel(organization: env.org, index: env.index, noteStore: NoteStore(root: env.root))
        await fresh.reloadTrash()
        #expect(fresh.trashedNotes.map(\.id) == [a])
    }

    @Test("a folder delete that takes its sole notes sends them to the Trash too, where Put Back finds them")
    func folderDeleteStrandedGoesToTrash() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        await env.model.deleteFolderDeletingStranded(f1, stranded: [a])
        #expect(env.model.trashedNotes.map(\.id) == [a])
        #expect(await env.model.putBack([a]) == [a])
        #expect(env.model.allItems.contains { $0.id == a })
    }

    @Test("a stray home folder with no note in it (a late asset write) does not block Put Back")
    func putBackClearsAssetOnlyStray() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        let strayAssets = dir(env, "items", a).appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: strayAssets, withIntermediateDirectories: true)
        try Data([0x89]).write(to: strayAssets.appendingPathComponent("late.png"))

        #expect(await env.model.putBack([a]) == [a])
        #expect(try await env.store.load(a).title == "Alpha", "the real note came home")
        #expect(!exists(dir(env, "Trash", a)))
    }

    @Test("a stale Undo after the note was already put back says nothing and changes nothing")
    func stalePutBackIsQuiet() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        #expect(await env.model.putBack([a]) == [a])
        env.model.statusMessage = nil
        #expect(await env.model.putBack([a]).isEmpty)
        #expect(env.model.statusMessage == nil, "no false \"still in the Trash\" message")
        #expect(exists(dir(env, "items", a)))
    }

    @Test("a trashed note that no longer parses is still listed, so it can be put back or emptied")
    func unreadableTrashEntryListed() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        let md = try #require(try FileManager.default.contentsOfDirectory(at: dir(env, "Trash", a),
                                                                          includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "md" })
        try Data("not front matter".utf8).write(to: md)
        await env.model.reloadTrash()
        #expect(env.model.trashedNotes.map(\.id) == [a])
        #expect(env.model.trashedNotes.first?.title == "Unreadable note")
    }

    @Test("Empty Trash sends the notes on (to the Finder's Trash) and leaves the store's Trash empty")
    func emptyTrashEmptiesStoreTrash() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        #expect(await env.model.emptyTrash().isEmpty)
        #expect(!exists(dir(env, "Trash", a)))
        #expect(!exists(dir(env, "items", a)))
        #expect(env.model.trashedNotes.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(at: env.finderTrash,
                                                            includingPropertiesForKeys: nil).count == 1)
    }

    /// W40.fix-notes-delete-redo (notes-2 row 17): Redo after the Undo of a delete moves the note to the Trash
    /// again, with no placement left behind, and the next Undo brings it home once more.
    @Test("Undo puts a deleted note back, Redo deletes it again, and Undo again restores it")
    func undoRedoUndoOfDelete() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let f1 = try await env.org.createFolder(name: "F1", parent: nil, kind: .normal).id
        try await env.org.addMembership(item: a, folder: f1)
        let undo = UndoManager()
        undo.groupsByEvent = false
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: f1, title: "Alpha")))
        undo.beginUndoGrouping()
        env.nav.registerUndoOfDelete(a, title: "Alpha", with: undo)
        undo.endUndoGrouping()
        #expect(undo.undoActionName == "Delete Note")

        undo.undo()
        await env.nav.deleteHistorySettled()
        #expect(exists(dir(env, "items", a)), "Undo brought the note home")
        #expect(env.org.foldersContaining(item: a) == [f1])
        #expect(undo.canRedo, "Redo is offered after the Undo")
        #expect(undo.redoActionName == "Delete Note")

        undo.redo()
        await env.nav.deleteHistorySettled()
        #expect(!exists(dir(env, "items", a)), "Redo deleted the note again")
        #expect(exists(dir(env, "Trash", a)), "into the store's Trash, never gone")
        #expect(env.org.foldersContaining(item: a).isEmpty, "with no placement left on a trashed note")
        #expect(!env.model.allItems.contains { $0.id == a })
        #expect(Set(try #require(env.model.trashedNotes.first { $0.id == a }).formerFolderIds) == [f1],
                "the Trash still knows where it came from")
        #expect(undo.canUndo)

        undo.undo()
        await env.nav.deleteHistorySettled()
        #expect(exists(dir(env, "items", a)), "the second Undo brought it home again")
        #expect(env.org.foldersContaining(item: a) == [f1])
        #expect(undo.canRedo)
    }

    @Test("a Redo whose Undo could not bring the note back deletes nothing")
    func redoAfterFailedPutBackDoesNothing() async throws {
        let env = try await makeEnv(); defer { Task { await cleanup(env) } }
        let a = try await makeNote(env, "Alpha")
        let undo = UndoManager()
        undo.groupsByEvent = false
        try #require(await env.nav.confirmDeletion(.init(itemId: a, folderId: nil, title: "Alpha", allInstances: true)))
        undo.beginUndoGrouping()
        env.nav.registerUndoOfDelete(a, title: "Alpha", with: undo)
        undo.endUndoGrouping()
        // The Trash view put it back first, so the Undo finds nothing to bring home.
        #expect(await env.model.putBack([a]) == [a])

        undo.undo()
        await env.nav.deleteHistorySettled()
        undo.redo()
        await env.nav.deleteHistorySettled()
        #expect(exists(dir(env, "items", a)), "the note the Undo did not restore stays in the library")
        #expect(!exists(dir(env, "Trash", a)))
    }
}
