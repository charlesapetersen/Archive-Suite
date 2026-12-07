// NotesDeepLinkRouter.swift — parse + dispatch archivenotes:// URLs
// Part of Archive Notes (W4-S5).

import Foundation
import ArchiveCore

/// Routes incoming Notes links once the library index has settled.
@MainActor
final class NotesDeepLinkRouter: ObservableObject {
    /// The most recent deep-link open request, consumed by the navigation layer.
    @Published private(set) var pendingOpen: PendingOpen?

    @Published private(set) var pendingReaderNotes: [ReaderNoteRequest] = []
    private var forwardingReaderNotes = false

    struct PendingOpen: Equatable, Sendable {
        let id: UUID
        let block: Int?
    }

    func handle(_ url: URL) {
        if let request = ReaderNoteRequest.consumeTicket(from: url) {
            pendingReaderNotes.append(request)
            return
        }
        guard case .notesOpen(let id, let block) = DurableLink(url: url) else {
            return
        }
        enqueueOpen(id: id, block: block)
    }

    func enqueueOpen(id: UUID, block: Int?) {
        pendingOpen = PendingOpen(id: id, block: block)
    }

    /// Creation requests are independent and must not overwrite one another while Notes starts.
    func forwardReaderNotes(whenIndexReady: Bool, _ forward: (ReaderNoteRequest) async -> Void) async {
        guard whenIndexReady, !forwardingReaderNotes else { return }
        forwardingReaderNotes = true
        defer { forwardingReaderNotes = false }
        while !pendingReaderNotes.isEmpty {
            let request = pendingReaderNotes.removeFirst()
            await forward(request)
        }
    }

    /// Forwards a pending request once the initial item index is settled, then clears it.
    ///
    /// The readiness gate matters at launch: resolving an otherwise-valid link against the empty
    /// pre-bootstrap list would incorrectly present it as a deleted note. The app supplies the
    /// navigation-model handoff so this parser stays independent of navigation and windows.
    @discardableResult
    func forwardPendingOpen(whenIndexReady: Bool, _ forward: (PendingOpen) -> Void) -> Bool {
        guard whenIndexReady, let pendingOpen else { return false }
        forward(pendingOpen)
        clearPending()
        return true
    }

    /// Discards the pending request without navigating. Used only when the receiving layer explicitly
    /// abandons an already-forwarded request.
    func clearPending() {
        pendingOpen = nil
    }
}
