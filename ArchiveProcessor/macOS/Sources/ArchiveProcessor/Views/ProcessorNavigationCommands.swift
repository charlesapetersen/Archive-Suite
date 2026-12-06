import AppKit
import ArchiveCore
import ArchiveCoreUI
import ProcessorCore
import SwiftUI

struct ProcessorNavigationCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            NavigationMenuItem("Process Files", .processFiles)
            NavigationMenuItem("Live Capture", .liveCapture)
            Divider()
            NavigationMenuItem("Previous Section", .previousSection)
            NavigationMenuItem("Next Section", .nextSection)
        }
        CommandMenu("Go") {
            NavigationMenuItem("Previous Item", .previousItem)
            NavigationMenuItem("Next Item", .nextItem)
            Divider()
            NavigationMenuItem("Quick Look (Space)", .preview)
            NavigationMenuItem("Find in Current View…", .find)
        }
    }
}

struct NavigationMenuItem: View {
    @ObservedObject private var navigation = WindowNavigation.shared
    private let title: String
    private let shortcut: ProcessorNavigationShortcut

    init(_ title: String, _ shortcut: ProcessorNavigationShortcut) {
        self.title = title
        self.shortcut = shortcut
    }

    var body: some View {
        Button(title) {
            guard navigation.available.contains(shortcut.action) else { return }
            navigation.perform(shortcut.action)
        }
        // Space activates the focused control. Only the content-scoped event handler offers Quick Look.
        .keyboardShortcut(shortcut == .preview ? nil : KeyboardShortcut(KeyEquivalent(shortcut.key),
                                                                       modifiers: shortcut.menuModifiers))
        .disabled(!navigation.available.contains(shortcut.action))
    }
}

/// AppKit delivers keys from both SwiftUI scenes and the standalone review windows here, before
/// legacy review shortcuts can interpret a modified bracket or digit as a plain key.
enum ProcessorNavigationKeys {
    @MainActor static func handle(_ event: NSEvent) -> NSEvent? {
        guard let window = WindowNavigation.frontWindow,
              event.window == nil || event.window === window,
              let key = event.charactersIgnoringModifiers?.first else { return event }
        let modifiers = ProcessorNavigationShortcut.Modifiers(event.modifierFlags)
        let editing = TextEditingGuard.isEditingText
        guard let shortcut = ProcessorNavigationShortcut.match(key: key, modifiers: modifiers, editingText: editing)
        else { return event }
        // Let the input method finish or cancel composition before acting on a window shortcut.
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true {
            return event
        }
        let navigation = WindowNavigation.shared
        if event.isARepeat, ProcessorNavigationShortcut.match(key: key, modifiers: modifiers, editingText: editing,
                                                              isRepeat: true) == nil {
            return shortcut != .preview && shortcut != .escape && navigation.available.contains(shortcut.action)
                ? nil : event
        }
        return navigation.perform(shortcut.action, requiresContentFocus: shortcut.requiresContentFocus,
                                  requiresFilterFocus: shortcut == .escape && editing) ? nil : event
    }
}

private extension ProcessorNavigationShortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
    }
}

private extension ProcessorNavigationShortcut {
    var menuModifiers: EventModifiers {
        var flags: EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}

extension KeyPress {
    var isUnmodifiedNavigationKey: Bool {
        modifiers.intersection([.command, .control, .option, .shift]).isEmpty
    }
}
