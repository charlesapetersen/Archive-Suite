import Foundation
import Testing
@testable import ArchiveCore

struct ManualReviewSaveCoordinatorTests {
    @Test func coalescesRapidEditsAndPreservesMonotonicRevisionOrder() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mr-save-coord-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdf)
        let source = try ManualReviewSource(root: root, relativePath: "sample.pdf")
        let first = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [0])
        var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: [first])
        let store = ManualReviewStore(directory: root.appendingPathComponent("drafts"))
        try store.save(draft, replacing: nil)

        let coordinator = ManualReviewSaveCoordinator(store: store, persistedRevision: draft.revision,
                                                      debounce: .milliseconds(40))
        try draft.apply(.start(first.id))
        try draft.apply(.endDocument)
        let earlySnapshot = draft

        for text in ["A", "Ar", "Arc", "Arch", "Archive"] {
            draft.editCard { $0.pendingSubject = text }
            await coordinator.enqueue(draft)
        }
        // Enqueueing an older snapshot out of order must not regress the pending revision.
        await coordinator.enqueue(earlySnapshot)
        try await coordinator.flush()

        let persistedRev = await coordinator.currentPersistedRevision()
        #expect(persistedRev == draft.revision)
        let reopened = try store.open(draft.id)
        #expect(reopened.revision == draft.revision)
        #expect(reopened.state.card?.pendingSubject == "Archive")
    }

    @Test func staleOnDiskDraftThrowsAndSyncRecovers() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mr-save-stale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdf)
        let source = try ManualReviewSource(root: root, relativePath: "sample.pdf")
        let first = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [0])
        var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: [first])
        let store = ManualReviewStore(directory: root.appendingPathComponent("drafts"))
        try store.save(draft, replacing: nil)

        let coordinator = ManualReviewSaveCoordinator(store: store, persistedRevision: draft.revision,
                                                      debounce: .milliseconds(200))
        // Simulate another window saving revision 1 directly to disk.
        var external = draft
        try external.apply(.start(first.id))
        try store.save(external, replacing: 0)

        try draft.apply(.start(first.id))
        await coordinator.enqueue(draft)
        await #expect(throws: ManualReviewError.staleDraft) {
            try await coordinator.flush()
        }
        #expect(await coordinator.currentPersistedRevision() == 0)

        // Syncing to the reloaded draft lets subsequent edits save cleanly.
        var reloaded = try store.open(draft.id)
        await coordinator.syncPersistedRevision(reloaded.revision)
        try reloaded.apply(.endDocument)
        await coordinator.enqueue(reloaded)
        try await coordinator.flush()
        #expect(await coordinator.currentPersistedRevision() == reloaded.revision)
    }
}
