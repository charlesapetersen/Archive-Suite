import Foundation
import Testing
@testable import ArchiveNotes
import ArchiveNotesCore

@MainActor
struct OrganizationMirrorSyncTests {
    @Test(arguments: [false, true], [false, true])
    func outsidePlacementSurvivesStaleIndex(relaunch: Bool, backdated: Bool) async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("org-mirror-sync-\(UUID())", isDirectory: true)
        let root = scratch.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let localIndexURL = scratch.appendingPathComponent("local.sqlite")
        let localIndex = NotesIndex(url: localIndexURL)
        try await localIndex.open()
        let local = OrganizationStore(index: localIndex, mirrorDebounce: .seconds(30))
        try await local.load(storeRoot: root)
        let shared = try await local.createFolder(name: "Shared research")
        await local.flushPendingMirror()

        let otherIndex = NotesIndex(url: scratch.appendingPathComponent("other.sqlite"))
        try await otherIndex.open()
        let other = OrganizationStore(index: otherIndex, mirrorDebounce: .seconds(30))
        try await other.load(storeRoot: root)
        let item = UUID()
        let outsideFolder = try await other.createFolder(name: "From the other Mac", parent: shared.id)
        try await other.addMembership(item: item, folder: outsideFolder.id)
        await other.flushPendingMirror()
        await otherIndex.close()

        let mirror = root.appendingPathComponent("organization.json")
        if backdated {
            try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: mirror.path)
        }
        let outsideBytes = try Data(contentsOf: mirror)
        let outsideGraph = try OrganizationFile.graph(in: outsideBytes)
        try #require(outsideGraph.memberships.contains { $0.itemId == item && $0.folderId == outsideFolder.id })
        try #require(!local.folders.contains { $0.id == outsideFolder.id })

        if relaunch {
            await localIndex.close()
            let reopenedIndex = NotesIndex(url: localIndexURL)
            try await reopenedIndex.open()
            let reopened = OrganizationStore(index: reopenedIndex, mirrorDebounce: .seconds(30))
            try await reopened.load(storeRoot: root)
            await reopened.flushPendingMirror()
            #expect(reopened.foldersContaining(item: item) == [outsideFolder.id])
            #expect(try await reopenedIndex.allFolders().contains { $0 == outsideFolder })
            await reopenedIndex.close()
        } else {
            await #expect(throws: OrganizationError.outsideOrganizationWrite) {
                try await local.addMembership(item: UUID(), folder: shared.id)
            }
            await local.flushPendingMirror()
            #expect(try await localIndex.allMemberships().isEmpty)
            #expect(try Data(contentsOf: mirror) == outsideBytes)
            #expect(try await local.reloadFromMirrorIfChanged() == .adopted)
            try await local.addMembership(item: item, folder: shared.id)
            await local.flushPendingMirror()
            #expect(local.mirrorFailure == nil)
            #expect(local.foldersContaining(item: item).contains(shared.id))
            await localIndex.close()
        }
        let finalBytes = try Data(contentsOf: mirror)
        let finalGraph = try OrganizationFile.graph(in: finalBytes)
        #expect(finalGraph.memberships.contains { $0.itemId == item && $0.folderId == outsideFolder.id })
        if relaunch { #expect(finalBytes == outsideBytes, "launch must leave the outside mirror byte-for-byte") }
    }

    @Test func syncDuringDebounceKeepsBothGraphsAcrossRelaunch() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("org-mirror-deferred-sync-\(UUID())", isDirectory: true)
        let root = scratch.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let localIndexURL = scratch.appendingPathComponent("local.sqlite")
        let localIndex = NotesIndex(url: localIndexURL)
        try await localIndex.open()
        var local: OrganizationStore? = OrganizationStore(index: localIndex, mirrorDebounce: .seconds(30))
        try await #require(local).load(storeRoot: root)
        await local?.flushPendingMirror()
        let mirror = root.appendingPathComponent("organization.json")
        let base = try Data(contentsOf: mirror)

        let otherIndex = NotesIndex(url: scratch.appendingPathComponent("other.sqlite"))
        try await otherIndex.open()
        let other = OrganizationStore(index: otherIndex, mirrorDebounce: .seconds(30))
        try await other.load(storeRoot: root)
        let outside = try await other.createFolder(name: "From the other Mac")
        await other.flushPendingMirror()
        await otherIndex.close()
        let outsideBytes = try Data(contentsOf: mirror)
        try base.write(to: mirror, options: .atomic)

        let unpublished = try await #require(local).createFolder(name: "Only in the local index")
        try #require(local?.isMirrorWritePending == true)
        // A sync client can install the other Mac's bytes without taking this Mac's writer lease.
        try outsideBytes.write(to: mirror, options: .atomic)
        await local?.flushPendingMirror()
        #expect(local?.mirrorFailure == .conflictingChanges)
        await local?.drainMirrorForTermination()
        #expect(try Data(contentsOf: mirror) == outsideBytes)
        local = nil
        await localIndex.close()

        let reopenedIndex = NotesIndex(url: localIndexURL)
        try await reopenedIndex.open()
        let reopened = OrganizationStore(index: reopenedIndex)
        await #expect(throws: OrganizationError.conflictingMirrorChanges) {
            try await reopened.load(storeRoot: root)
        }
        #expect(reopened.isReadOnlyMirror)
        #expect(reopened.folders.contains { $0.id == outside.id })
        #expect(try await reopenedIndex.allFolders().contains { $0.id == unpublished.id })
        #expect(try Data(contentsOf: mirror) == outsideBytes)
        await reopenedIndex.close()
    }
}
