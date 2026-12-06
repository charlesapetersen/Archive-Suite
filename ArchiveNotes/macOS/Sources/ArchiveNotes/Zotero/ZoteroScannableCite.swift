import AppKit
import ArchiveNotesCore

enum ZoteroScannableCite {
    static let actionTitle = "Copy Scannable Cite"
    static let failureTitle = "Couldn’t copy Scannable Cite"

    /// Five fields in the scanner's order. Braces and pipes in Zotero metadata would break the marker.
    static func marker(identifier: String, creator: String?, title: String?, parsedDate: String?, date: String?) -> String {
        let name = clean(creator) ?? clean(title) ?? "Untitled"
        let parsedYear = parsedDate?.split(separator: "-", omittingEmptySubsequences: false).first
            .flatMap { Int($0) }
            .flatMap { $0 > 0 ? String($0) : nil }
        let year = parsedYear ?? clean(date) ?? "no date"
        return "{ | \(name), \(year) | | |\(identifier)}"
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let text = value.split { $0.isWhitespace || "|{}".contains($0) }.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    @MainActor
    static func copy(_ ref: ZoteroRef) async throws {
        let settings = ZoteroSettingsStore.current
        guard settings.enabled else { throw ZoteroClient.ClientError.off }
        try await copy(ref, using: ZoteroClient.appClient(config: settings.clientConfig), to: .general)
    }

    /// Resolve the item before clearing the board, and protect anything copied while Zotero was answering.
    @MainActor
    static func copy(_ ref: ZoteroRef, using client: ZoteroClient, to pasteboard: NSPasteboard) async throws {
        let changeCount = pasteboard.changeCount
        let marker = try await client.fetchScannableCite(ref)
        try Task.checkCancellation()
        guard pasteboard.changeCount == changeCount else { throw ClipboardError.changed }
        pasteboard.clearContents()
        guard pasteboard.setString(marker, forType: .string) else { throw ClipboardError.writeFailed }
    }

    enum ClipboardError: LocalizedError {
        case changed, writeFailed

        var errorDescription: String? {
            switch self {
            case .changed: "The clipboard changed while Notes looked up the citation. Choose Copy Scannable Cite again."
            case .writeFailed: "Notes couldn’t write to the clipboard. Try copying the citation again."
            }
        }
    }
}
