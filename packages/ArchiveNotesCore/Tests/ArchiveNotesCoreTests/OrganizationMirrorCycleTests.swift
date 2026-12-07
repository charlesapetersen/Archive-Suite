import ArchiveNotesCore
import Foundation
import Testing

struct OrganizationMirrorCycleTests {
    @Test(arguments: [false, true])
    func cyclicFoldersAndTheirPlacementsStayReachable(reload: Bool) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrganizationMirrorCycle-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let unaffected = VFolder(id: UUID(), name: "Unrelated", sortOrder: 0, kind: .normal)
        let firstID = UUID(), secondID = UUID()
        let first = VFolder(id: firstID, name: "Letters", parentId: secondID, sortOrder: 1, kind: .normal)
        let second = VFolder(id: secondID, name: "Research", parentId: firstID, sortOrder: 2, kind: .normal)
        let child = VFolder(id: UUID(), name: "Drafts", parentId: firstID, sortOrder: 0, kind: .normal)
        let selfParentID = UUID()
        let selfParent = VFolder(id: selfParentID, name: "Sources", parentId: selfParentID,
                                 sortOrder: 3, kind: .normal)
        let placement = Membership(itemId: UUID(), folderId: firstID, addedAt: .distantPast)

        if reload {
            try OrganizationFile.export(folders: [unaffected], memberships: [], assignments: [], to: root)
            let lease = try OrganizationFile.Lease(root: root)
            #expect(try lease.appState().snapshot?.graph.folders == [unaffected])
        }
        try OrganizationFile.export(folders: [child, first, second, unaffected, selfParent],
                                    memberships: [placement], assignments: [], to: root)
        let mirror = root.appendingPathComponent("organization.json")
        let original = try Data(contentsOf: mirror)
        let state = try OrganizationFile.Lease(root: root).appState()
        let snapshot = try #require(state.snapshot)
        let graph = snapshot.graph

        // Follow the same root-to-child reachability as the sidebar.
        let children = Dictionary(grouping: graph.folders, by: \.parentId)
        var queue = children[nil] ?? []
        var reachable = Set<UUID>()
        while let folder = queue.popLast() {
            if reachable.insert(folder.id).inserted {
                queue.append(contentsOf: children[folder.id] ?? [])
            }
        }
        #expect(reachable == [firstID, secondID, child.id, unaffected.id, selfParentID])
        #expect(graph.memberships.filter { reachable.contains($0.folderId) } == [placement])
        #expect(graph.folders.contains(unaffected))
        #expect(graph.folders.contains(child))
        #expect(snapshot.bytes == original)
        #expect(try Data(contentsOf: mirror) == original)
    }
}
