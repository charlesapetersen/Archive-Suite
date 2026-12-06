import SwiftUI
import AppKit
import ArchiveNotesCore

/// Bridges the off-main `ZoteroClient` actor to SwiftUI and surfaces a
/// clipboard-detected Zotero link to the UI (00-overview §D.5).
///
/// Never blocks: availability is refreshed on a cancellable `Task`; clipboard
/// detection is a pure, synchronous parse. The pasteboard is only re-read when
/// the caller asks (on editor appear / app-activate) — there is **no** background
/// timer — and a `changeCount` gate skips redundant parses.
@MainActor
final class ZoteroStatusModel: ObservableObject {

    /// Last known backend. Drives whether the (S5) "auto-fill" affordance is offered;
    /// link-only attach + chip-open are always available regardless of this value.
    @Published private(set) var backend: ZoteroClient.Backend = .unavailable

    /// A recognized Zotero clipboard candidate. Each editor filters this shared value against its own
    /// selected note's attachments; caching selection-specific dedup here would mix the two windows.
    @Published private(set) var clipboardRef: ZoteroRef?

    private let client: ZoteroClient
    private var availabilityTask: Task<Void, Never>?
    private var lastChangeCount = -1
    @Published private(set) var isRefreshingCitations = false

    init(client: ZoteroClient = ZoteroClient()) {
        self.client = client
    }

    /// Refresh backend availability off the main actor. Cancels any in-flight probe
    /// so rapid re-triggers coalesce to the latest result.
    func refreshAvailability() {
        availabilityTask?.cancel()
        // Integration disabled (Options ▸ Zotero) → never probe; report unavailable so the
        // auto-fill affordance stays hidden. Link attach + chip-open remain available regardless.
        guard ZoteroSettingsStore.current.enabled else {
            backend = .unavailable
            return
        }
        availabilityTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.client.availability()
            if Task.isCancelled { return }
            self.backend = result
        }
    }

    /// Re-read the pasteboard and update `clipboardRef`. Cheap + synchronous; skips
    /// work when the pasteboard hasn't changed since the last read.
    func refreshClipboard() {
        // Detection off, or the whole integration disabled → never surface a banner.
        let settings = ZoteroSettingsStore.current
        guard settings.enabled, settings.clipboardDetect else {
            if clipboardRef != nil { clipboardRef = nil }
            return
        }
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount == lastChangeCount { return }
        lastChangeCount = pasteboard.changeCount
        let string = pasteboard.string(forType: .string)
        clipboardRef = ZoteroClipboardDetect.detect(pasteboardString: string)
    }

    /// Fetch the metadata that the Auto-fill confirmation needs. Citation failure is deliberately
    /// non-fatal: title/date are still useful, and a prior durable citation must remain intact.
    /// The style is captured at command time so the citation request observes the current Settings value.
    func fetchAutoFillData(for ref: ZoteroRef) async throws -> (csl: ZoteroCSLItem, citation: String?) {
        let settings = ZoteroSettingsStore.current
        guard settings.enabled else { throw ZoteroClient.ClientError.off }
        let csl = try await client.fetchCSL(ref)
        let citation = try? await client.fetchCitation(ref, styleID: settings.styleID)
        return (csl, citation)
    }

    func fetchCitation(for ref: ZoteroRef) async throws -> String {
        let settings = ZoteroSettingsStore.current
        guard settings.enabled else { throw ZoteroClient.ClientError.off }
        return try await client.fetchCitation(ref, styleID: settings.styleID)
    }

    /// Refresh runs once at a time across both Notes windows, with one style for the whole selection.
    func withCitationRefresh(_ run: (ZoteroClient, String) async -> Void) async throws {
        guard !isRefreshingCitations else { return }
        let settings = ZoteroSettingsStore.current
        guard settings.enabled else { throw ZoteroClient.ClientError.off }
        isRefreshingCitations = true
        defer { isRefreshingCitations = false }
        await run(client, settings.styleID)
    }

    /// Clear the detected clipboard link (after the user attaches or dismisses it).
    func dismissClipboardRef() {
        clipboardRef = nil
    }
}
