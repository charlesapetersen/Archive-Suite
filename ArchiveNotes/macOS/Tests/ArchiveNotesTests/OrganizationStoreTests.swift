import Testing
import Foundation
@testable import ArchiveNotes
import ArchiveNotesCore

@MainActor
struct OrganizationStoreTests {
    private func makeTempEnv() async throws -> (store: OrganizationStore, index: NotesIndex, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("org-store-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dbURL = root.appendingPathComponent("index.db")
        let index = NotesIndex(url: dbURL)
        try await index.open()
        let store = OrganizationStore(index: index)
        try await store.load(storeRoot: root)
        return (store, index, root)
    }

    private func cleanup(_ root: URL, _ index: NotesIndex) async {
        await index.close()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - System folders

    @Test func seedsSystemFoldersOnFreshInstall() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        #expect(store.folders.count == 3)
        let ids = Set(store.folders.map(\.id))
        #expect(ids.contains(OrganizationStore.allNotesFolderId))
        #expect(ids.contains(OrganizationStore.inboxFolderId))
        #expect(ids.contains(OrganizationStore.extractsFolderId))
        #expect(store.extractsHomeFolderId == OrganizationStore.extractsFolderId)

        let allNotes = store.folders.first { $0.id == OrganizationStore.allNotesFolderId }
        #expect(allNotes?.kind == .smart)
        #expect(allNotes?.name == "All Notes")
    }

    // MARK: - Folder CRUD

    @Test func createFolder() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let folder = try await store.createFolder(name: "Research")
        #expect(store.folders.count == 4) // 3 system + 1
        #expect(folder.name == "Research")
        #expect(folder.kind == .normal)
        #expect(folder.parentId == nil)

        // Persisted to DB
        let dbFolders = try await index.allFolders()
        #expect(dbFolders.contains { $0.id == folder.id })
    }

    @Test func renameFolder() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let folder = try await store.createFolder(name: "Old Name")
        try await store.renameFolder(folder.id, to: "New Name")
        #expect(store.folders.first { $0.id == folder.id }?.name == "New Name")
    }

    @Test func moveFolderCycleGuardRefuses() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let parent = try await store.createFolder(name: "Parent")
        let child = try await store.createFolder(name: "Child", parent: parent.id)

        // Try to move parent under child — should be a no-op (cycle)
        try await store.moveFolder(parent.id, newParent: child.id, sortOrder: 0)
        #expect(store.folders.first { $0.id == parent.id }?.parentId == nil)

        // Try to move a folder under itself — should be a no-op
        try await store.moveFolder(parent.id, newParent: parent.id, sortOrder: 0)
        #expect(store.folders.first { $0.id == parent.id }?.parentId == nil)
    }

    @Test func moveFolderValidMoveSucceeds() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let a = try await store.createFolder(name: "A")
        let b = try await store.createFolder(name: "B")

        // Move B under A — valid, no cycle
        try await store.moveFolder(b.id, newParent: a.id, sortOrder: 0)
        #expect(store.folders.first { $0.id == b.id }?.parentId == a.id)
    }

    @Test func deleteFolderReparentsChildrenAndReturnsOrphans() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let parent = try await store.createFolder(name: "Parent")
        let child = try await store.createFolder(name: "Child", parent: parent.id)
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: parent.id)

        let orphaned = try await store.deleteFolder(parent.id)

        // Child reparented to root (parent's parent was nil)
        #expect(store.folders.first { $0.id == child.id }?.parentId == nil)
        // Parent removed
        #expect(!store.folders.contains { $0.id == parent.id })
        // Item had only one membership (in deleted folder) → orphaned
        #expect(orphaned == [itemId])
        #expect(store.membershipCount(item: itemId) == 0)
    }

    // MARK: - Replication

    @Test func addMembershipAndFoldersContaining() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let f1 = try await store.createFolder(name: "F1")
        let f2 = try await store.createFolder(name: "F2")
        let itemId = UUID()

        try await store.addMembership(item: itemId, folder: f1.id)
        try await store.addMembership(item: itemId, folder: f2.id)

        #expect(store.membershipCount(item: itemId) == 2)
        #expect(Set(store.foldersContaining(item: itemId)) == Set([f1.id, f2.id]))
        #expect(store.items(in: f1.id) == [itemId])

        // Duplicate add is a no-op
        try await store.addMembership(item: itemId, folder: f1.id)
        #expect(store.membershipCount(item: itemId) == 2)
    }

    @Test func overlappingAddsKeepOnePlacementAndRequireConfirmation() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }
        let folder = try await store.createFolder(name: "Only placement")
        let item = UUID()

        _ = try await overlapPlacementWrites(in: store) {
            try await store.addMembership(item: item, folder: folder.id)
        } second: {
            try await store.addMembership(item: item, folder: folder.id)
        }

        try await expectOnlyPlacement(folder.id, in: store, index: index, root: root)
        let result = try await store.removeMembership(item: item, folder: folder.id)
        #expect(result == .wasLastInstance)
        try await expectOnlyPlacement(folder.id, in: store, index: index, root: root)
    }

    @Test func overlappingRemovalsKeepLastPlacementUntilConfirmed() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }
        let first = try await store.createFolder(name: "First placement")
        let last = try await store.createFolder(name: "Last placement")
        let item = UUID()
        try await store.addMembership(item: item, folder: first.id)
        try await store.addMembership(item: item, folder: last.id)

        let (unlinked, needsConfirmation) = try await overlapPlacementWrites(in: store) {
            try await store.removeMembership(item: item, folder: first.id)
        } second: {
            try await store.removeMembership(item: item, folder: last.id)
        }

        #expect(unlinked == .removed)
        #expect(needsConfirmation == .wasLastInstance)
        try await expectOnlyPlacement(last.id, in: store, index: index, root: root)
    }

    /// Hold the first command after SQLite commits. Release it once the second either queues,
    /// reaches SQLite itself (the unfixed path), or returns without writing.
    private func overlapPlacementWrites<First: Sendable, Second: Sendable>(
        in store: OrganizationStore,
        first: @escaping @MainActor () async throws -> First,
        second: @escaping @MainActor () async throws -> Second
    ) async throws -> (First, Second) {
        let (firstPaused, signalFirst) = AsyncStream<Void>.makeStream()
        let (secondArrived, signalSecond) = AsyncStream<Void>.makeStream()
        let (releaseFirst, resumeFirst) = AsyncStream<Void>.makeStream()
        var firstHasPaused = false
        store.membershipWriteAfterIndexHookForTesting = { _ in
            if firstHasPaused {
                signalSecond.finish()
            } else {
                firstHasPaused = true
                signalFirst.finish()
                for await _ in releaseFirst {}
            }
        }
        store.folderGraphWaiterEnqueuedHookForTesting = { signalSecond.finish() }
        defer {
            store.membershipWriteAfterIndexHookForTesting = nil
            store.folderGraphWaiterEnqueuedHookForTesting = nil
        }
        let firstWrite = Task {
            defer { signalFirst.finish() }
            return try await first()
        }
        for await _ in firstPaused {}
        let secondWrite = Task {
            defer { signalSecond.finish() }
            return try await second()
        }
        for await _ in secondArrived {}
        resumeFirst.finish()
        let firstResult = await firstWrite.result
        let secondResult = await secondWrite.result
        #expect(firstHasPaused)
        return (try firstResult.get(), try secondResult.get())
    }

    private func expectOnlyPlacement(_ folder: UUID, in store: OrganizationStore,
                                     index: NotesIndex, root: URL) async throws {
        await store.flushPendingMirror()
        let committed = try await index.allMemberships()
        let mirror = try #require(OrganizationFile.load(from: root))
        let memory = store.memberships.map {
            Membership(itemId: $0.itemId, folderId: $0.folderId,
                       addedAt: Date(timeIntervalSince1970: $0.addedAt.timeIntervalSince1970))
        }
        #expect(store.mirrorFailure == nil)
        #expect(committed.map(\.folderId) == [folder])
        #expect(memory == committed)
        #expect(mirror.memberships == committed)
    }

    @Test func removeMembershipRemovedWhenMultiple() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let f1 = try await store.createFolder(name: "F1")
        let f2 = try await store.createFolder(name: "F2")
        let itemId = UUID()

        try await store.addMembership(item: itemId, folder: f1.id)
        try await store.addMembership(item: itemId, folder: f2.id)

        let result = try await store.removeMembership(item: itemId, folder: f1.id)
        #expect(result == .removed)
        #expect(store.membershipCount(item: itemId) == 1)
        #expect(store.foldersContaining(item: itemId) == [f2.id])
    }

    @Test func removeMembershipWasLastInstanceDoesNotMutate() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let folder = try await store.createFolder(name: "Only")
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: folder.id)

        let countBefore = store.memberships.count
        let result = try await store.removeMembership(item: itemId, folder: folder.id)

        #expect(result == .wasLastInstance)
        // State unchanged — the membership was NOT removed
        #expect(store.memberships.count == countBefore)
        #expect(store.membershipCount(item: itemId) == 1)
    }

    /// W23.h3: a pair that is already gone must report `.notPresent`, NOT `.wasLastInstance` — even
    /// though the bare count is 1, because that 1 is a *different* (live) folder.
    @Test func removeMembershipNotPresentWhenPairIsStale() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let a = try await store.createFolder(name: "A")
        let b = try await store.createFolder(name: "B")
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: b.id)     // the note lives in B only

        #expect(store.membershipCount(item: itemId) == 1)             // the count a stale check trusts
        let result = try await store.removeMembership(item: itemId, folder: a.id)

        #expect(result == .notPresent)
        #expect(store.foldersContaining(item: itemId) == [b.id])      // B untouched
    }

    /// W23.h3: a stale pair must not be reported as a successful removal either — with ≥2 memberships
    /// the old code deleted nothing and still answered `.removed`.
    @Test func removeMembershipNotPresentEvenWithOtherMemberships() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let a = try await store.createFolder(name: "A")
        let b = try await store.createFolder(name: "B")
        let c = try await store.createFolder(name: "C")
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: b.id)
        try await store.addMembership(item: itemId, folder: c.id)

        let result = try await store.removeMembership(item: itemId, folder: a.id)

        #expect(result == .notPresent)
        #expect(store.membershipCount(item: itemId) == 2)             // nothing removed
    }

    // MARK: - Confirmed delete-last-instance (W23.h3)

    @Test func removeConfirmedLastMembershipDeletesTheLastInstance() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let folder = try await store.createFolder(name: "Only")
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: folder.id)

        let result = try await store.removeConfirmedLastMembership(item: itemId, folder: folder.id)

        #expect(result == .deletedLastInstance)                       // caller may trash the note
        #expect(store.membershipCount(item: itemId) == 0)
        #expect(try await index.allMemberships().isEmpty)                 // and it left the DB
    }

    /// A replicate admitted before Delete opens must finish publishing before the whole-item unlink
    /// starts. This pauses precisely after SQLite insert and before the in-memory/mirror update.
    @Test func wholeItemDeleteDrainsAnInFlightMembershipWrite() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let folder = try await store.createFolder(name: "Placement")
        let itemId = UUID()
        var reachedPause: CheckedContinuation<Void, Never>?
        var releaseWriter: CheckedContinuation<Void, Never>?
        let writerPaused = Task {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                reachedPause = continuation
            }
        }
        store.membershipWriteAfterIndexHookForTesting = { _ in
            reachedPause?.resume()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                releaseWriter = continuation
            }
        }
        let add = Task { try await store.addMembership(item: itemId, folder: folder.id) }
        await writerPaused.value

        store.beginHardDelete([itemId])
        defer { store.endHardDelete([itemId]) }
        var deletionFinished = false
        let deletion = Task {
            try await store.removeAllMembershipsForConfirmedDelete(item: itemId)
            deletionFinished = true
        }
        await Task.yield()
        #expect(!deletionFinished)  // it waits for the pre-admitted writer to publish first

        releaseWriter?.resume()
        try await add.value
        try await deletion.value

        store.membershipWriteAfterIndexHookForTesting = nil
        #expect(store.membershipCount(item: itemId) == 0)
        #expect(try await index.allMemberships().allSatisfy { $0.itemId != itemId })
    }

    /// A placement aimed at a folder cannot publish a dangling edge after that folder is deleted.
    @Test func folderDeleteDrainsAnInFlightMembershipWrite() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let folder = try await store.createFolder(name: "Soon Deleted")
        let itemId = UUID()
        var reachedPause: CheckedContinuation<Void, Never>?
        var releaseWriter: CheckedContinuation<Void, Never>?
        let writerPaused = Task {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                reachedPause = continuation
            }
        }
        store.membershipWriteAfterIndexHookForTesting = { _ in
            reachedPause?.resume()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                releaseWriter = continuation
            }
        }
        let add = Task { try await store.addMembership(item: itemId, folder: folder.id) }
        await writerPaused.value

        var deleteFinished = false
        let deletion = Task {
            _ = try await store.deleteFolder(folder.id)
            deleteFinished = true
        }
        await Task.yield()
        #expect(!deleteFinished)  // deletion waits for the admitted writer's memory/mirror publish

        releaseWriter?.resume()
        try await add.value
        try await deletion.value

        store.membershipWriteAfterIndexHookForTesting = nil
        #expect(!store.folders.contains { $0.id == folder.id })
        #expect(store.memberships.allSatisfy { $0.folderId != folder.id })
        #expect(try await index.allMemberships().allSatisfy { $0.folderId != folder.id })
    }

    /// The pair existed but another membership appeared in between: unlink only, never trash.
    @Test func removeConfirmedLastMembershipUnlinksWhenNotActuallyLast() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let a = try await store.createFolder(name: "A")
        let b = try await store.createFolder(name: "B")
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: a.id)
        try await store.addMembership(item: itemId, folder: b.id)

        let result = try await store.removeConfirmedLastMembership(item: itemId, folder: a.id)

        #expect(result == .unlinkedNotLast)                           // caller must KEEP the file
        #expect(store.foldersContaining(item: itemId) == [b.id])
    }

    /// The confirm arrives after the pair is gone (the stale-alert case): nothing removed, nothing to
    /// trash. This is the case the removed `forceRemoveLastMembership` had no way to express — it
    /// force-removed a no-op pair and let the caller trash a live note.
    @Test func removeConfirmedLastMembershipReportsStalePair() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let a = try await store.createFolder(name: "A")
        let b = try await store.createFolder(name: "B")
        let itemId = UUID()
        try await store.addMembership(item: itemId, folder: b.id)     // moved out of A already

        let result = try await store.removeConfirmedLastMembership(item: itemId, folder: a.id)

        #expect(result == .notPresent)
        #expect(store.foldersContaining(item: itemId) == [b.id])      // the live membership survives
    }

    /// A rename paused after its DB write must publish before delete snapshots the graph.
    @Test func folderDeleteWaitsForRenamePublish() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }
        let target = try await store.createFolder(name: "Target")
        let sibling = try await store.createFolder(name: "Sibling")
        var reachedPause: AsyncStream<Void>.Continuation!
        let paused = AsyncStream<Void> { reachedPause = $0 }
        var pauseEvents = paused.makeAsyncIterator()
        var waiterEnqueued: AsyncStream<Void>.Continuation!
        let queued = AsyncStream<Void> { waiterEnqueued = $0 }
        var queueEvents = queued.makeAsyncIterator()
        store.folderGraphWaiterEnqueuedHookForTesting = { _ = waiterEnqueued.yield(()) }
        var releaseWriter: CheckedContinuation<Void, Never>?
        var shouldPause = true
        store.folderGraphAfterIndexHookForTesting = { id in
            guard id == target.id && shouldPause else { return }
            shouldPause = false
            _ = reachedPause.yield(())
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                releaseWriter = continuation
            }
        }
        let rename = Task { try await store.renameFolder(target.id, to: "Renamed") }
        _ = await pauseEvents.next()
        var deletionFinished = false
        let deletion = Task {
            _ = try await store.deleteFolder(target.id)
            deletionFinished = true
        }
        _ = await queueEvents.next()
        #expect(!deletionFinished)
        releaseWriter?.resume()
        try await rename.value
        try await deletion.value
        store.folderGraphAfterIndexHookForTesting = nil
        store.folderGraphWaiterEnqueuedHookForTesting = nil
        #expect(store.folders.contains { $0.id == sibling.id && $0.name == "Sibling" })
        #expect(!store.folders.contains { $0.id == target.id })
        #expect((try await index.allFolders()).contains { $0.id == sibling.id })
        #expect(!(try await index.allFolders()).contains { $0.id == target.id })
    }

    /// A move paused after its DB write must finish before the target can be deleted.
    @Test func folderDeleteWaitsForMovePublish() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }
        let parent = try await store.createFolder(name: "Parent")
        let target = try await store.createFolder(name: "Target")
        let sibling = try await store.createFolder(name: "Sibling")
        var reachedPause: AsyncStream<Void>.Continuation!
        let paused = AsyncStream<Void> { reachedPause = $0 }
        var pauseEvents = paused.makeAsyncIterator()
        var waiterEnqueued: AsyncStream<Void>.Continuation!
        let queued = AsyncStream<Void> { waiterEnqueued = $0 }
        var queueEvents = queued.makeAsyncIterator()
        store.folderGraphWaiterEnqueuedHookForTesting = { _ = waiterEnqueued.yield(()) }
        var releaseWriter: CheckedContinuation<Void, Never>?
        var shouldPause = true
        store.folderGraphAfterIndexHookForTesting = { id in
            guard id == target.id && shouldPause else { return }
            shouldPause = false
            _ = reachedPause.yield(())
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                releaseWriter = continuation
            }
        }
        let move = Task { try await store.moveFolder(target.id, newParent: parent.id, sortOrder: 0) }
        _ = await pauseEvents.next()
        let deletion = Task { try await store.deleteFolder(target.id) }
        _ = await queueEvents.next()
        #expect(store.folders.contains { $0.id == target.id && $0.parentId == nil })
        releaseWriter?.resume()
        try await move.value
        _ = try await deletion.value
        store.folderGraphAfterIndexHookForTesting = nil
        store.folderGraphWaiterEnqueuedHookForTesting = nil
        #expect(store.folders.contains { $0.id == sibling.id })
        #expect(!store.folders.contains { $0.id == target.id })
        #expect(!(try await index.allFolders()).contains { $0.id == target.id })
    }

    /// A child creation queued behind deletion must recheck its parent after the lock handoff.
    @Test func createFolderRefusesParentDeletedDuringWait() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }
        let parent = try await store.createFolder(name: "Parent")
        var reachedPause: AsyncStream<Void>.Continuation!
        let paused = AsyncStream<Void> { reachedPause = $0 }
        var pauseEvents = paused.makeAsyncIterator()
        var waiterEnqueued: AsyncStream<Void>.Continuation!
        let queued = AsyncStream<Void> { waiterEnqueued = $0 }
        var queueEvents = queued.makeAsyncIterator()
        store.folderGraphWaiterEnqueuedHookForTesting = { _ = waiterEnqueued.yield(()) }
        var releaseDelete: CheckedContinuation<Void, Never>?
        store.folderGraphAfterIndexHookForTesting = { id in
            guard id == parent.id else { return }
            _ = reachedPause.yield(())
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                releaseDelete = continuation
            }
        }
        let deletion = Task { try await store.deleteFolder(parent.id) }
        _ = await pauseEvents.next()
        let create = Task { try await store.createFolder(name: "Late Child", parent: parent.id) }
        _ = await queueEvents.next()
        releaseDelete?.resume()
        _ = try await deletion.value
        do {
            _ = try await create.value
            Issue.record("child creation accepted a deleted parent")
        } catch OrganizationError.unknownFolder(let id) {
            #expect(id == parent.id)
        }
        store.folderGraphAfterIndexHookForTesting = nil
        store.folderGraphWaiterEnqueuedHookForTesting = nil
        #expect(!store.folders.contains { $0.name == "Late Child" })
        #expect(!(try await index.allFolders()).contains { $0.name == "Late Child" })
    }

    /// A template assignment queued behind deletion cannot resurrect a stale graph edge.
    @Test func assignTemplateRefusesFolderDeletedDuringWait() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }
        let folder = try await store.createFolder(name: "Soon Deleted")
        var reachedPause: AsyncStream<Void>.Continuation!
        let paused = AsyncStream<Void> { reachedPause = $0 }
        var pauseEvents = paused.makeAsyncIterator()
        var waiterEnqueued: AsyncStream<Void>.Continuation!
        let queued = AsyncStream<Void> { waiterEnqueued = $0 }
        var queueEvents = queued.makeAsyncIterator()
        store.folderGraphWaiterEnqueuedHookForTesting = { _ = waiterEnqueued.yield(()) }
        var releaseDelete: CheckedContinuation<Void, Never>?
        store.folderGraphAfterIndexHookForTesting = { id in
            guard id == folder.id else { return }
            _ = reachedPause.yield(())
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                releaseDelete = continuation
            }
        }
        let deletion = Task { try await store.deleteFolder(folder.id) }
        _ = await pauseEvents.next()
        let assignment = Task { try await store.assignTemplate(UUID(), to: folder.id) }
        _ = await queueEvents.next()
        releaseDelete?.resume()
        _ = try await deletion.value
        do {
            try await assignment.value
            Issue.record("template assignment accepted a deleted folder")
        } catch OrganizationError.unknownFolder(let id) {
            #expect(id == folder.id)
        }
        store.folderGraphAfterIndexHookForTesting = nil
        store.folderGraphWaiterEnqueuedHookForTesting = nil
        #expect(store.assignments.allSatisfy { $0.folderId != folder.id })
        #expect((try await index.allTemplateAssignments()).allSatisfy { $0.folderId != folder.id })
    }

    // MARK: - Templates

    @Test func assignTemplateAndInheritance() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let parent = try await store.createFolder(name: "Parent")
        let child = try await store.createFolder(name: "Child", parent: parent.id)
        let templateId = UUID()

        // No template assigned yet
        #expect(store.template(for: child.id) == nil)

        // Assign template to parent
        try await store.assignTemplate(templateId, to: parent.id)
        // Child inherits from parent (§16.4 ancestor walk)
        #expect(store.template(for: child.id) == templateId)
        #expect(store.template(for: parent.id) == templateId)

        // Remove the template
        try await store.removeTemplateAssignment(folder: parent.id)
        #expect(store.template(for: parent.id) == nil)
    }

    // MARK: - Organization.json export/round-trip

    @Test func exportAndReloadFromJSON() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("org-store-json-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("index.db")
        let index = NotesIndex(url: dbURL)
        try await index.open()

        // Create data
        let store1 = OrganizationStore(index: index)
        try await store1.load(storeRoot: root)
        let folder = try await store1.createFolder(name: "Test")
        let itemId = UUID()
        try await store1.addMembership(item: itemId, folder: folder.id)
        let templateId = UUID()
        try await store1.assignTemplate(templateId, to: folder.id)
        await store1.flushPendingMirror()

        // Verify organization.json exists
        let jsonURL = root.appendingPathComponent("organization.json")
        #expect(FileManager.default.fileExists(atPath: jsonURL.path))

        await index.close()

        // Simulate DB wipe: reopen with a new (empty) DB
        let dbURL2 = root.appendingPathComponent("index2.db")
        let index2 = NotesIndex(url: dbURL2)
        try await index2.open()

        let store2 = OrganizationStore(index: index2)
        try await store2.load(storeRoot: root)

        // Should have rebuilt from organization.json
        #expect(store2.folders.contains { $0.id == folder.id && $0.name == "Test" })
        #expect(store2.memberships.contains { $0.itemId == itemId && $0.folderId == folder.id })
        #expect(store2.assignments.contains { $0.folderId == folder.id && $0.templateId == templateId })

        // System folders also present
        #expect(store2.folders.contains { $0.id == OrganizationStore.inboxFolderId })

        await index2.close()
    }

    // MARK: - DB persistence round-trip

    @Test func foldersPersistToDB() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("org-store-db-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("index.db")
        let index = NotesIndex(url: dbURL)
        try await index.open()

        let store1 = OrganizationStore(index: index)
        try await store1.load(storeRoot: root)
        let folder = try await store1.createFolder(name: "Persistent")
        let itemId = UUID()
        try await store1.addMembership(item: itemId, folder: folder.id)

        // A clean quit flushes the mirror and releases the writer lease before reopening the DB.
        store1.flushMirrorSynchronously()
        await index.close()
        try await index.open()

        let store2 = OrganizationStore(index: index)
        try await store2.load(storeRoot: root)
        #expect(store2.folders.contains { $0.id == folder.id && $0.name == "Persistent" })
        #expect(store2.membershipCount(item: itemId) == 1)

        await index.close()
    }

    // MARK: - subtreeItemIDs (W6-S4 folder scope)

    @Test func subtreeItemIDsIncludesDescendantsAndDedupesReplicants() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        // parent ▸ child ▸ grandchild, plus a sibling outside the parent subtree.
        let parent = try await store.createFolder(name: "Parent")
        let child = try await store.createFolder(name: "Child", parent: parent.id)
        let grandchild = try await store.createFolder(name: "Grandchild", parent: child.id)
        let sibling = try await store.createFolder(name: "Sibling")

        let inParent = UUID(), inChild = UUID(), inGrandchild = UUID(), inSibling = UUID()
        let replicant = UUID()   // lives in both child and sibling
        try await store.addMembership(item: inParent, folder: parent.id)
        try await store.addMembership(item: inChild, folder: child.id)
        try await store.addMembership(item: inGrandchild, folder: grandchild.id)
        try await store.addMembership(item: inSibling, folder: sibling.id)
        try await store.addMembership(item: replicant, folder: child.id)
        try await store.addMembership(item: replicant, folder: sibling.id)

        let subtree = store.subtreeItemIDs(of: parent.id)
        #expect(subtree == [inParent, inChild, inGrandchild, replicant])   // replicant counted once
        #expect(!subtree.contains(inSibling))

        // A leaf folder returns only its direct members.
        #expect(store.subtreeItemIDs(of: grandchild.id) == [inGrandchild])
    }

    @Test func subtreeItemIDsEmptyForUnknownOrEmptyFolder() async throws {
        let (store, index, root) = try await makeTempEnv()
        defer { Task { await cleanup(root, index) } }

        let empty = try await store.createFolder(name: "Empty")
        #expect(store.subtreeItemIDs(of: empty.id).isEmpty)
        #expect(store.subtreeItemIDs(of: UUID()).isEmpty)   // unknown folder id → empty, no crash
    }
}
