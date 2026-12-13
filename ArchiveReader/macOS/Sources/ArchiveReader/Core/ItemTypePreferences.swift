// ItemTypePreferences.swift — W40.suite-item-types: the Reader's two item-type colour settings.
//
// A Box or Folder item is its `Box`/`Folder` tag (SPEC/tag-format.md §Item type). Colour is the user's:
// - the list marker's colour per type (Options ▸ Item types), none by default, when a type glyph is shown;
// Legacy colour-to-type conversion belongs to the adoption tool. Reader colours are display settings only.
// Both live app-side in UserDefaults, never in the corpus; choosing them writes nothing to any file.

import AppKit
import Combine
import ArchiveCore

enum ItemTypePreferences {
    /// The list marker's colour per type, as Finder label numbers (0 or absent: none).
    static let markerBoxKey = "ar.itemTypeMarker.box"
    static let markerFolderKey = "ar.itemTypeMarker.folder"
    /// Posted on the main thread after either setting changes, so the list re-reads its rows.
    static let didChange = Notification.Name("ArchiveReader.itemTypePreferencesDidChange")

    static func markerColours(_ d: UserDefaults = .standard) -> ItemTypeColors {
        ItemTypeColors(box: FinderLabel(labelNumber: d.integer(forKey: markerBoxKey)),
                       folder: FinderLabel(labelNumber: d.integer(forKey: markerFolderKey)))
    }

    static func setMarkerColour(_ colour: FinderLabel?, for type: ItemType, _ d: UserDefaults = .standard) {
        d.set(colour?.rawValue ?? 0, forKey: type == .box ? markerBoxKey : markerFolderKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// A display colour for a Finder label, for the list marker and Options.
    static func nsColor(_ label: FinderLabel) -> NSColor {
        switch label {
        case .gray: return .systemGray
        case .green: return .systemGreen
        case .purple: return .systemPurple
        case .blue: return .systemBlue
        case .yellow: return .systemYellow
        case .red: return .systemRed
        case .orange: return .systemOrange
        }
    }
}
