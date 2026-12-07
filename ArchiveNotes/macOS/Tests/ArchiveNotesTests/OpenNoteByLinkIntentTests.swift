import AppKit
import ArchiveCore
import ArchiveNotesCore
import Testing
@testable import ArchiveNotes

@MainActor
@Suite(.serialized)
struct OpenNoteByLinkIntentTests {
    @Test("Malformed note destinations fail even when the shortcut bridge is ready")
    func rejectsMalformedDestinations() async {
        let bridge = NotesShortcutBridge.shared
        let previousRouter = bridge.router
        let router = NotesDeepLinkRouter()
        bridge.router = router
        defer { bridge.router = previousRouter }

        for input in ["archivenotes://open", "archivenotes://open?id=invalid",
                      "archivenotes://search?id=\(UUID())", "archivenotes://new-note?token=\(UUID())"] {
            await #expect(throws: (any Error).self, "\(input)") {
                try await invoke(input)
            }
            #expect(router.pendingOpen == nil)
        }
    }

    @Test("A scratch link fails before the bridge connects, then both input formats reach the router")
    func routesScratchNoteWhenReady() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-shortcut-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteStore(root: root)
        let item = Item(id: UUID(), kind: .note, title: "Shortcut fixture", date: nil,
                        datePrecision: nil, dateUncertain: false, quality: nil, tags: [], zotero: [],
                        roundup: false, created: Date(), modified: Date(), schema: 1, blocks: [],
                        unknownFrontMatter: [], trailingBodyRaw: "Scratch note\n")
        _ = try await store.create(item)

        let bridge = NotesShortcutBridge.shared
        let previousRouter = bridge.router
        bridge.router = nil
        defer { bridge.router = previousRouter }
        let link = DurableLink.notesOpen(id: item.id, block: 3).url.absoluteString

        await #expect(throws: (any Error).self) {
            try await invoke(link)
        }

        let router = NotesDeepLinkRouter()
        bridge.router = router
        #expect(router.pendingOpen == nil)
        try await invoke("  \(item.id.uuidString)\n")
        #expect(router.pendingOpen == .init(id: item.id, block: nil))

        try await invoke(link)
        #expect(router.pendingOpen == .init(id: item.id, block: 3))
        var forwarded: [NotesDeepLinkRouter.PendingOpen] = []
        #expect(!router.forwardPendingOpen(whenIndexReady: false) { forwarded.append($0) })
        #expect(router.forwardPendingOpen(whenIndexReady: true) { forwarded.append($0) })
        #expect(!router.forwardPendingOpen(whenIndexReady: true) { forwarded.append($0) })
        #expect(forwarded == [.init(id: item.id, block: 3)])
    }

    private func invoke(_ input: String) async throws {
        if NSApp == nil {
            NSApplication.shared.setActivationPolicy(.prohibited)
        }
        let intent = OpenNoteByLinkIntent()
        intent.linkOrID = input
        _ = try await intent.perform()
    }
}
