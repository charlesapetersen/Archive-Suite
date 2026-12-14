import AppIntents
import AppKit
import ArchiveCore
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
    static let title: LocalizedStringResource = "New Note in Archive Notebook"
    static let description = IntentDescription(
        "Creates a new note in the open Archive Notebook library and returns its archivenotes:// link."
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
            return .result(value: "", dialog: "Archive Notebook is still starting up. Open a library first.")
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
    static let title: LocalizedStringResource = "Search in Archive Notebook"
    static let description = IntentDescription("Searches notes and extracts in Archive Notebook.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Query")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        NotesShortcutBridge.shared.pendingSearchQuery = trimmed
        NotificationCenter.default.post(name: .notesShortcutSearch, object: trimmed)
        return .result(dialog: trimmed.isEmpty ? "Cleared search in Archive Notebook." : "Searching for \"\(trimmed)\" in Archive Notebook.")
    }
}

struct OpenNoteByLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Note in Archive Notebook"
    static let description = IntentDescription("Opens a note by UUID or archivenotes:// link.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Note Link or UUID")
    var linkOrID: String

    private enum OpenError: Error, CustomLocalizedStringResourceConvertible {
        case invalidDestination
        case routerUnavailable

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .invalidDestination:
                "Provide a valid note UUID or archivenotes:// link."
            case .routerUnavailable:
                "Open the Notes window in Archive Notebook, then run the shortcut again."
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        let trimmed = linkOrID.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination: DurableLink?
        if let id = UUID(uuidString: trimmed) {
            destination = .notesOpen(id: id, block: nil)
        } else {
            destination = URL(string: trimmed).flatMap(DurableLink.init(url:))
        }
        guard case .notesOpen(let id, let block) = destination else {
            throw OpenError.invalidDestination
        }
        guard let router = NotesShortcutBridge.shared.router else {
            throw OpenError.routerUnavailable
        }
        router.enqueueOpen(id: id, block: block)
        return .result(dialog: "Sent the open request to Archive Notebook.")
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
