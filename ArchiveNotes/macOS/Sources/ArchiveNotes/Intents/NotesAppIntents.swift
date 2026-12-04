import AppIntents
import AppKit
import ArchiveNotesCore
import Foundation

extension Notification.Name {
    static let notesShortcutSearch = Notification.Name("NotesShortcutSearch")
}

@MainActor
final class NotesShortcutBridge {
    static let shared = NotesShortcutBridge()
    weak var model: NotesModel?
    weak var router: NotesDeepLinkRouter?
    var pendingSearchQuery: String?
}

struct CreateNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New Note in Archive Notes"
    static let description = IntentDescription(
        "Creates a new note in the open Archive Notes library and returns its archivenotes:// link."
    )
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Body")
    var body: String?

    @Parameter(title: "Tags")
    var tags: [String]?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        guard let model = NotesShortcutBridge.shared.model else {
            return .result(value: "", dialog: "Archive Notes is still starting up. Open a library first.")
        }
        guard let id = await model.createNoteFromShortcut(
            title: title,
            body: body ?? "",
            tags: tags ?? []
        ) else {
            return .result(value: "", dialog: "Could not create the note in the current library.")
        }
        let link = "archivenotes://open?id=\(id.uuidString.lowercased())"
        return .result(value: link, dialog: "Created note \"\(title)\".")
    }
}

struct SearchNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Search in Archive Notes"
    static let description = IntentDescription("Searches notes and extracts in Archive Notes.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Query")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        NotesShortcutBridge.shared.pendingSearchQuery = trimmed
        NotificationCenter.default.post(name: .notesShortcutSearch, object: trimmed)
        return .result(dialog: trimmed.isEmpty ? "Cleared search in Archive Notes." : "Searching for \"\(trimmed)\" in Archive Notes.")
    }
}

struct OpenNoteByLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Note in Archive Notes"
    static let description = IntentDescription("Opens a note by UUID or archivenotes:// link.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Note Link or UUID")
    var linkOrID: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        let trimmed = linkOrID.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL?
        if trimmed.lowercased().hasPrefix("archivenotes://") {
            url = URL(string: trimmed)
        } else if let uuid = UUID(uuidString: trimmed) {
            url = URL(string: "archivenotes://open?id=\(uuid.uuidString.lowercased())")
        } else {
            url = nil
        }
        guard let url else {
            return .result(dialog: "Provide a valid note UUID or archivenotes:// link.")
        }
        NotesShortcutBridge.shared.router?.handle(url)
        return .result(dialog: "Opened note in Archive Notes.")
    }
}

struct NotesAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateNoteIntent(),
            phrases: [
                "New note in \(.applicationName)",
                "Create a note in \(.applicationName)",
            ],
            shortTitle: "New Note",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: SearchNotesIntent(),
            phrases: [
                "Search notes in \(.applicationName)",
                "Find in \(.applicationName)",
            ],
            shortTitle: "Search Notes",
            systemImageName: "magnifyingglass"
        )
    }
}
