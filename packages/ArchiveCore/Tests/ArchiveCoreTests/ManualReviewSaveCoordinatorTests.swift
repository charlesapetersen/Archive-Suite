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

    /// S-094: a flush that waits on another's save must read the revision that save published, or it saves the
    /// newer draft against a stale expected revision and reports a false stale-draft error.
    @Test func overlappingFlushesBothLand() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mr-save-overlap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdf)
        let source = try ManualReviewSource(root: root, relativePath: "sample.pdf")
        let first = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [0])
        let store = ManualReviewStore(directory: root.appendingPathComponent("drafts"))
        for iteration in 0..<50 {
            var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: [first])
            try store.save(draft, replacing: nil)
            let coordinator = ManualReviewSaveCoordinator(store: store, persistedRevision: draft.revision,
                                                          debounce: .seconds(60))
            try draft.apply(.start(first.id))
            try draft.apply(.endDocument)
            await coordinator.enqueue(draft)
            let earlier = Task { try await coordinator.flush() }
            await Task.yield()
            draft.editCard { $0.pendingSubject = "Iteration \(iteration)" }
            await coordinator.enqueue(draft)
            let later = Task { try await coordinator.flush() }
            try await earlier.value
            try await later.value
            try await coordinator.flush()
            #expect(await coordinator.currentPersistedRevision() == draft.revision)
            #expect(try store.open(draft.id).revision == draft.revision)
        }
    }

    /// S-094: after another window saved the same revision number, the editor reloads and resets; the stale draft
    /// is dropped rather than saved over that window's change, and the next edit saves.
    @Test func resetDropsTheStaleDraftAtTheSameRevision() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mr-save-reset-\(UUID().uuidString)", isDirectory: true)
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
                                                      debounce: .seconds(60))
        var other = draft
        try other.apply(.skip(first.id))
        try store.save(other, replacing: 0)

        try draft.apply(.start(first.id))
        #expect(draft.revision == other.revision)
        await coordinator.enqueue(draft)
        await #expect(throws: ManualReviewError.staleDraft) { try await coordinator.flush() }

        var reloaded = try store.open(draft.id)
        await coordinator.reset(persistedRevision: reloaded.revision)
        try await coordinator.flush()
        #expect(try store.open(draft.id).state.pages.first?.disposition == .skipped)
        try reloaded.apply(.restore(first.id))
        await coordinator.enqueue(reloaded)
        try await coordinator.flush()
        #expect(try store.open(draft.id).revision == reloaded.revision)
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
