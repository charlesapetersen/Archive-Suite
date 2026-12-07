import ArchiveNotesCore
import Foundation
import Testing
@testable import ArchiveNotes

@MainActor
struct OrganizationFolderCycleTests {
    @Test(arguments: [false, true])
    func importedCycleKeepsFoldersAndNotesVisible(reload: Bool) async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrganizationFolderCycle-\(UUID())", isDirectory: true)
        let root = scratch.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let index = NotesIndex(url: scratch.appendingPathComponent("local.sqlite"))
        try await index.open()
        let store = OrganizationStore(index: index)
        let unaffected = VFolder(id: UUID(), name: "Unrelated", sortOrder: 3, kind: .normal)
        let initial = OrganizationStore.systemFolderSeeds + [unaffected]
        if reload {
            try OrganizationFile.export(folders: initial, memberships: [], assignments: [], to: root)
            try await store.load(storeRoot: root)
            #expect(store.folders.contains(unaffected))
        }

        let firstID = UUID(), secondID = UUID()
        let first = VFolder(id: firstID, name: "Letters", parentId: secondID, sortOrder: 4, kind: .normal)
        let second = VFolder(id: secondID, name: "Research", parentId: firstID, sortOrder: 5, kind: .normal)
        let noteID = UUID()
        let placement = Membership(itemId: noteID, folderId: firstID, addedAt: .distantPast)
        try OrganizationFile.export(folders: initial + [first, second], memberships: [placement],
                                    assignments: [], to: root)
        let mirror = root.appendingPathComponent("organization.json")
        let importedBytes = try Data(contentsOf: mirror)

        let readOnly = OrganizationStore(index: index)
        readOnly.loadReadOnlyMirror(storeRoot: root)
        #expect(readOnly.isReadOnlyMirror)
        expectVisibleFolders(in: readOnly, firstID: firstID, secondID: secondID, unaffectedID: unaffected.id)

        if reload {
            #expect(try await store.reloadFromMirrorIfChanged() == .adopted)
        } else {
            try await store.load(storeRoot: root)
        }
        await store.flushPendingMirror()
        #expect(try Data(contentsOf: mirror) == importedBytes)
        #expect(try await store.reloadFromMirrorIfChanged() == .unchanged)

        expectVisibleFolders(in: store, firstID: firstID, secondID: secondID, unaffectedID: unaffected.id)
        #expect(store.foldersContaining(item: noteID) == [firstID])
        #expect(try await index.allMemberships() == [placement])
        let indexed = try await index.allFolders()
        #expect(indexed.filter { ($0.id == firstID || $0.id == secondID) && $0.parentId == nil }.count == 1)
        await index.close()
    }

    @Test func olderCachedCycleIsRecoveredWhenTheMirrorIsMissing() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrganizationCachedCycle-\(UUID())", isDirectory: true)
        let root = scratch.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let index = NotesIndex(url: scratch.appendingPathComponent("local.sqlite"))
        try await index.open()
        let folderID = UUID()
        let folder = VFolder(id: folderID, name: "Sources", parentId: folderID, sortOrder: 3, kind: .normal)
        let placement = Membership(itemId: UUID(), folderId: folderID, addedAt: .distantPast)
        try await index.replaceOrganization(folders: OrganizationStore.systemFolderSeeds + [folder],
                                            memberships: [placement], assignments: [])
        let store = OrganizationStore(index: index)
        try await store.load(storeRoot: root)
        await store.flushPendingMirror()
        let forest = NotesFolderNode.buildNormalForest(folders: store.folders, memberships: store.memberships)
        #expect(forest.first { $0.id == folderID }?.itemCount == 1)
        let indexed = try await index.allFolders()
        #expect(indexed.contains { $0.id == folderID && $0.parentId == nil })
        #expect(try await index.allMemberships() == [placement])
        await index.close()
    }

    private func expectVisibleFolders(in store: OrganizationStore, firstID: UUID, secondID: UUID,
                                      unaffectedID: UUID) {
        let forest = NotesFolderNode.buildNormalForest(folders: store.folders, memberships: store.memberships)
        let visible = forest + forest.flatMap(\.children)
        #expect(visible.first { $0.id == firstID }?.itemCount == 1)
        #expect(visible.contains { $0.id == secondID })
        #expect(forest.contains { $0.id == unaffectedID })
    }
}
