import AppIntents
import AppKit
import ArchiveCore
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ReaderShortcutBridge {
    static let shared = ReaderShortcutBridge()
    weak var router: DeepLinkRouter?
    private var pendingFolderURL: URL?
    var pendingSearchQuery: String?
    private var pendingRevealLinks: [DurableLink] = []

    func flushIfReady() {
        guard let router, let nav = router.nav else { return }
        if let folder = pendingFolderURL {
            pendingFolderURL = nil
            _ = openFolderRefusal(folder, on: nav)
        }
        if let query = pendingSearchQuery {
            pendingSearchQuery = nil
            nav.filterSearchText = query
        }
        let links = pendingRevealLinks
        pendingRevealLinks.removeAll()
        for link in links { router.reveal(link) }
    }

    func openFolder(_ folder: URL) -> IntentDialog {
        guard let nav = router?.nav else {
            guard CorpusWalker.canonicalRoot(folder) != nil else {
                let refusal = RootFolderStore.RootPickRefusal.unreadable(folder)
                return "\(refusal.message)"
            }
            pendingFolderURL = folder
            return "Archive Reader will try to open \(folder.lastPathComponent) when it is ready."
        }
        pendingFolderURL = nil
        if let refusal = openFolderRefusal(folder, on: nav) { return "\(refusal)" }
        return "Opened \(folder.lastPathComponent) in Archive Reader."
    }

    private func openFolderRefusal(_ folder: URL, on nav: NavigationModel) -> String? {
        guard nav.canChangePrimaryArchive else {
            let message = "Finish the current archive operation before opening another folder."
            nav.statusMessage = message
            nav.announce(message)
            return message
        }
        return nav.adoptChosenRoot(folder)?.message
    }

    func reveal(_ link: DurableLink) -> IntentDialog {
        guard let router, router.nav != nil else {
            pendingRevealLinks.append(link)
            return "Archive Reader will try to follow the link when it is ready."
        }
        flushIfReady()
        if let refusal = router.reveal(link) { return "\(refusal)" }
        return "Sent the link to Archive Reader."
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
        return .result(dialog: ReaderShortcutBridge.shared.openFolder(url))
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
              let target = DurableLink(url: url), case .readerReveal = target else {
            return .result(dialog: "Expected a valid Archive Reader link.")
        }
        NSApp.activate(ignoringOtherApps: true)
        return .result(dialog: ReaderShortcutBridge.shared.reveal(target))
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
