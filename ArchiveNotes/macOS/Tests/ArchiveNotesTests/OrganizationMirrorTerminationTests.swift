import Foundation
import Testing
import ArchiveNotesCore
@testable import ArchiveNotes

@MainActor
struct OrganizationMirrorTerminationTests {
    @Test("Quit settles after editor saves with a stalled mirror write or marker cleanup",
          arguments: [false, true])
    func stalledMirrorDoesNotHangQuit(holdCleanup: Bool) async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("org-mirror-quit-\(UUID().uuidString)", isDirectory: true)
        let root = scratch.appendingPathComponent("library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let index = NotesIndex(url: scratch.appendingPathComponent("index.db"))
        try await index.open()
        let store = OrganizationStore(index: index, mirrorDebounce: .seconds(30))
        try await store.load(storeRoot: root)
        await store.flushPendingMirror()
        let folder = try await store.createFolder(name: "Committed folder")
        #expect(OrganizationFile.load(from: root)?.folders.contains(folder) == false)

        let release = DispatchSemaphore(value: 0)
        if holdCleanup {
            // The write outcome schedules marker cleanup on the queue. Park it before that task runs.
            store.onMirrorOutcome = { [weak store] in
                store?.holdMirrorQueue(until: release)
                store?.onMirrorOutcome = nil
            }
        } else {
            store.holdMirrorQueue(until: release)
        }
        defer { release.signal() }
        let watchdog = DispatchWorkItem { release.signal() }
        var editorSaved = false
        var replies: [Bool] = []
        var reportedTimeout = false
        let allowed = await withCheckedContinuation { done in
            TerminateFlushCoordinator(reply: { allowed in
                #expect(allowed)
                TerminateFlushCoordinator.finishQuit(
                    allowed, organization: store, timeout: .seconds(1),
                    onMirrorTimeout: { reportedTimeout = true },
                    reply: { allowed in
                        replies.append(allowed)
                        if replies.count == 1 { done.resume(returning: allowed) }
                    }
                )
            }).begin(flush: {
                DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(3), execute: watchdog)
                editorSaved = true
                return true
            }, timeout: .seconds(5))
        }
        watchdog.cancel()
        #expect(editorSaved)
        #expect(!allowed)
        #expect(reportedTimeout)
        #expect(store.isMirrorWritePending)
        #expect(OrganizationFile.load(from: root)?.folders.contains(folder) == holdCleanup)
        #expect(try await index.allFolders().contains(folder))
        #expect(try Data(contentsOf: index.organizationRecoveryURL).first == 1)
        #expect(try Data(contentsOf: root.appendingPathComponent(OrganizationFile.appWriterStateName)) == Data([1]))

        // Keep the app open and let the ongoing drain complete. It must not send a second Quit reply.
        release.signal()
        await store.flushPendingMirror()
        #expect(OrganizationFile.load(from: root)?.folders.contains(folder) == true)
        #expect(replies == [false])

        // A later Quit can proceed, and reopening the library keeps the committed graph.
        let retryAllowed = await withCheckedContinuation { done in
            TerminateFlushCoordinator.finishQuit(true, organization: store) { done.resume(returning: $0) }
        }
        #expect(retryAllowed)
        await index.close()
        try await index.open()
        let relaunched = OrganizationStore(index: index)
        try await relaunched.load(storeRoot: root)
        #expect(relaunched.folders.contains(folder))
        await index.close()
    }
}
