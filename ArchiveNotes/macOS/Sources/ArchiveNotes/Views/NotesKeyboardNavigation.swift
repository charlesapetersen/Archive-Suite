import AppKit
import SwiftUI

enum NotesPaneFocus: Hashable {
    case sidebar, list, editor, inspector, search
}

/// The window's native list responder. Keep a weak reference so closing or changing panes can't leave
/// commands aimed at a detached table.
@MainActor
final class NotesKeyboardFocus {
    weak var table: NSTableView?
    weak var inspector: NSView?

    @discardableResult
    func focusList(in window: NSWindow?) -> Bool {
        guard let window, let table, table.window === window, window.attachedSheet == nil else { return false }
        return window.makeFirstResponder(table)
    }

    @discardableResult
    func focusSidebar(in window: NSWindow?) -> Bool {
        guard let window, window.attachedSheet == nil,
              let root = window.contentView,
              let outline = Self.firstSidebarOutlineView(in: root) else { return false }
        return window.makeFirstResponder(outline)
    }

    @discardableResult
    func focusInspector(in window: NSWindow?) -> Bool {
        guard let window, let inspector, inspector.window === window, window.attachedSheet == nil else { return false }
        return window.makeFirstResponder(inspector)
    }

    private static func firstSidebarOutlineView(in view: NSView) -> NSOutlineView? {
        if let outline = view as? NSOutlineView, !outline.isHiddenOrHasHiddenAncestor {
            return outline
        }
        for subview in view.subviews {
            if let found = firstSidebarOutlineView(in: subview) { return found }
        }
        return nil
    }
}

/// Zero-footprint AppKit responder inside the inspector so Command-4 moves keyboard focus into the
/// inspector reliably even when Full Keyboard Access is off or the panel was just reopened.
struct NotesInspectorFocusAnchor: NSViewRepresentable {
    let focus: NotesKeyboardFocus

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        focus.inspector = view
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        focus.inspector = nsView
    }

    final class AnchorView: NSView {
        override var acceptsFirstResponder: Bool { true }
        override func accessibilityIdentifier() -> String { "an.inspector.focus" }
        override func accessibilityLabel() -> String? { "Inspector" }
        override func accessibilityRole() -> NSAccessibility.Role? { .group }
        override func isAccessibilityElement() -> Bool { true }
    }
}

private struct NotesKeyboardFocusKey: EnvironmentKey {
    static let defaultValue: NotesKeyboardFocus? = nil
}

extension EnvironmentValues {
    var notesKeyboardFocus: NotesKeyboardFocus? {
        get { self[NotesKeyboardFocusKey.self] }
        set { self[NotesKeyboardFocusKey.self] = newValue }
    }
}

enum NotesNavigationCommand: CaseIterable {
    case back, forward, enclosing, allNotes, inbox, previousNote, nextNote, editNote
    case sidebar, list, editor, inspector, librarySearch

    var title: String {
        switch self {
        case .back: "Back"
        case .forward: "Forward"
        case .enclosing: "Enclosing Folder"
        case .allNotes: "All Notes"
        case .inbox: "Inbox"
        case .previousNote: "Previous Note"
        case .nextNote: "Next Note"
        case .editNote: "Edit Selected Note"
        case .sidebar: "Focus Folders"
        case .list: "Focus Notes List"
        case .editor: "Focus Editor"
        case .inspector: "Focus Inspector"
        case .librarySearch: "Search Library"
        }
    }

    var shortcut: KeyboardShortcut? {
        switch self {
        case .back: KeyboardShortcut("[")
        case .forward: KeyboardShortcut("]")
        case .enclosing: KeyboardShortcut(.leftArrow, modifiers: [.command, .option])
        case .allNotes, .inbox, .editNote: nil
        case .previousNote: KeyboardShortcut(.upArrow, modifiers: [.command, .option])
        case .nextNote: KeyboardShortcut(.downArrow, modifiers: [.command, .option])
        case .sidebar: KeyboardShortcut("1")
        case .list: KeyboardShortcut("2")
        case .editor: KeyboardShortcut("3")
        case .inspector: KeyboardShortcut("4")
        case .librarySearch: KeyboardShortcut("f", modifiers: [.command, .option])
        }
    }

    var focusTarget: NotesPaneFocus? {
        switch self {
        case .sidebar: .sidebar
        case .list: .list
        case .editor, .editNote: .editor
        case .inspector: .inspector
        case .librarySearch: .search
        default: nil
        }
    }

    /// Plain Return and Escape are local responder actions. Let the input method finish marked text.
    static func isUnmodified(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .control, .option, .shift]).isEmpty
    }
}

struct NotesNavigationActions {
    var enabled: Set<NotesNavigationCommand>
    var perform: @MainActor (NotesNavigationCommand) -> Void
}

private struct NotesNavigationActionsKey: FocusedValueKey {
    typealias Value = NotesNavigationActions
}

extension FocusedValues {
    var notesNavigationActions: NotesNavigationActions? {
        get { self[NotesNavigationActionsKey.self] }
        set { self[NotesNavigationActionsKey.self] = newValue }
    }
}

struct NotesNavigationCommands: Commands {
    @FocusedValue(\.notesNavigationActions) private var navigation

    var body: some Commands {
        CommandMenu("Go") {
            item(.back)
            item(.forward)
            Divider()
            item(.enclosing)
            item(.allNotes)
            item(.inbox)
            Divider()
            item(.editNote)
            item(.previousNote)
            item(.nextNote)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            item(.sidebar)
            item(.list)
            item(.editor)
            item(.inspector)
        }
        CommandGroup(after: .pasteboard) {
            item(.librarySearch)
        }
    }

    @ViewBuilder private func item(_ command: NotesNavigationCommand) -> some View {
        let button = Button(command.title) { navigation?.perform(command) }
            .disabled(navigation?.enabled.contains(command) != true)
        if let shortcut = command.shortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }
}
