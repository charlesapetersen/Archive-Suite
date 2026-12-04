import AppIntents
import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ReaderShortcutBridge {
    static let shared = ReaderShortcutBridge()
    weak var router: DeepLinkRouter?
    var pendingFolderURL: URL?
    var pendingSearchQuery: String?

    func flushIfReady() {
        guard let nav = router?.nav else { return }
        if let folder = pendingFolderURL {
            pendingFolderURL = nil
            nav.adoptChosenRoot(folder)
        }
        if let query = pendingSearchQuery {
            pendingSearchQuery = nil
            nav.filterSearchText = query
        }
    }
}

struct OpenFolderInReaderIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Folder in Archive Reader"
    static let description = IntentDescription("Opens an archive folder in Archive Reader.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Folder", supportedTypeIdentifiers: ["public.folder"])
    var folder: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let url = folder.fileURL else {
            return .result(dialog: "Could not access the selected folder.")
        }
        NSApp.activate(ignoringOtherApps: true)
        if let nav = ReaderShortcutBridge.shared.router?.nav {
            nav.adoptChosenRoot(url)
        } else {
            ReaderShortcutBridge.shared.pendingFolderURL = url
        }
        return .result(dialog: "Opened \(url.lastPathComponent) in Archive Reader.")
    }
}

struct SearchReaderIntent: AppIntent {
    static let title: LocalizedStringResource = "Search in Archive Reader"
    static let description = IntentDescription("Searches the active archive folder in Archive Reader.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Query")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nav = ReaderShortcutBridge.shared.router?.nav {
            nav.filterSearchText = trimmed
        } else {
            ReaderShortcutBridge.shared.pendingSearchQuery = trimmed
        }
        return .result(dialog: trimmed.isEmpty ? "Cleared search in Archive Reader." : "Searching for \"\(trimmed)\" in Archive Reader.")
    }
}

struct RevealLinkInReaderIntent: AppIntent {
    static let title: LocalizedStringResource = "Reveal Archive Link in Reader"
    static let description = IntentDescription("Opens an archivereader:// link in Archive Reader.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Archive Reader Link")
    var link: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "archivereader" else {
            return .result(dialog: "Expected an archivereader:// link.")
        }
        NSApp.activate(ignoringOtherApps: true)
        ReaderShortcutBridge.shared.router?.handle(url)
        return .result(dialog: "Revealed item in Archive Reader.")
    }
}

struct ReaderAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SearchReaderIntent(),
            phrases: [
                "Search in \(.applicationName)",
                "Find documents in \(.applicationName)",
            ],
            shortTitle: "Search Archive",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: OpenFolderInReaderIntent(),
            phrases: [
                "Open folder in \(.applicationName)",
            ],
            shortTitle: "Open Folder",
            systemImageName: "folder"
        )
    }
}
