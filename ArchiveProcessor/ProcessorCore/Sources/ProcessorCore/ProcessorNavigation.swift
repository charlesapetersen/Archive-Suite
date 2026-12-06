import ArchiveCore

/// Canonical key equivalents, shared by the event routing and the menu bar.
public enum ProcessorNavigationShortcut: CaseIterable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Self(rawValue: 1)
        public static let shift = Self(rawValue: 2)
        public static let control = Self(rawValue: 4)
        public static let option = Self(rawValue: 8)
    }

    case processFiles, liveCapture, previousSection, nextSection, previousControlTab, nextControlTab
    case previousItem, nextItem, extendPreviousItem, extendNextItem, preview, remove, find, escape

    public var key: Character {
        switch self {
        case .processFiles: "1"
        case .liveCapture: "2"
        case .previousSection, .previousItem: "["
        case .nextSection, .nextItem: "]"
        case .previousControlTab, .nextControlTab: "\t"
        case .extendPreviousItem: "\u{f700}" // AppKit's Up Arrow function key.
        case .extendNextItem: "\u{f701}"
        case .preview: " "
        case .remove: "\u{7f}"
        case .find: "f"
        case .escape: "\u{1b}"
        }
    }

    public var modifiers: Modifiers {
        switch self {
        case .previousSection, .nextSection: [.command, .shift]
        case .previousControlTab: [.control, .shift]
        case .nextControlTab: .control
        case .extendPreviousItem, .extendNextItem: .shift
        case .preview, .escape: []
        default: .command
        }
    }

    public var action: WindowNavigationAction {
        switch self {
        case .processFiles: .showSection(0)
        case .liveCapture: .showSection(1)
        case .previousSection, .previousControlTab: .previousSection
        case .nextSection, .nextControlTab: .nextSection
        case .previousItem: .previousItem
        case .nextItem: .nextItem
        case .extendPreviousItem: .extendPreviousItem
        case .extendNextItem: .extendNextItem
        case .preview: .preview
        case .remove: .remove
        case .find: .find
        case .escape: .escape
        }
    }

    public var requiresContentFocus: Bool {
        switch self {
        case .preview, .extendPreviousItem, .extendNextItem: true
        default: false
        }
    }

    private var repeats: Bool {
        switch self {
        case .previousItem, .nextItem, .extendPreviousItem, .extendNextItem: true
        default: false
        }
    }

    private var isAllowedWhileEditing: Bool {
        switch self {
        case .processFiles, .liveCapture, .previousSection, .nextSection, .escape: true
        default: false
        }
    }

    public static func match(key: Character, modifiers: Modifiers, editingText: Bool,
                             isRepeat: Bool = false) -> Self? {
        let normalized: Character
        switch key {
        case "{" where modifiers.contains(.shift): normalized = "["
        case "}" where modifiers.contains(.shift): normalized = "]"
        case "\u{8}": normalized = "\u{7f}"
        case "\u{19}" where modifiers == [.control, .shift]: normalized = "\t"
        default: normalized = key
        }
        guard let shortcut = allCases.first(where: { $0.key == normalized && $0.modifiers == modifiers }),
              !editingText || shortcut.isAllowedWhileEditing,
              !isRepeat || shortcut.repeats else { return nil }
        return shortcut
    }
}

public enum ProcessorNavigation {
    /// Walk the visible order. With no current selection, forward starts at the top and backward at the end.
    public static func neighbor<Item: Equatable>(in items: [Item], from current: Item?, by offset: Int,
                                                 wrapping: Bool = false) -> Item? {
        guard !items.isEmpty else { return nil }
        guard let current, let index = items.firstIndex(of: current) else {
            return offset > 0 ? items.first : items.last
        }
        let next = index + offset
        if items.indices.contains(next) { return items[next] }
        return wrapping ? items[(next % items.count + items.count) % items.count] : nil
    }

    /// Replacing a removed first page with the next retained page preserves the original group breaks.
    public static func retainedBoundaries(_ boundaries: [Bool], keeping indices: [Int]) -> [Bool] {
        var previous = -1
        return indices.map { index in
            defer { previous = index }
            return boundaries[(previous + 1)...index].contains(true)
        }
    }
}
