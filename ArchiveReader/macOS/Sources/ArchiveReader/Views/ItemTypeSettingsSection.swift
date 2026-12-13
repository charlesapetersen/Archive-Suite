import SwiftUI
import ArchiveCore

/// Options ▸ Item types (W40.suite-item-types). Box and Folder are item types, tagged `Box` and `Folder`;
/// colour is the user's display choice and is never written to a file.
struct ItemTypeSettingsSection: View {
    /// Bumped after a write so the pickers re-read UserDefaults.
    @State private var revision = 0

    var body: some View {
        Section {
            ForEach(ItemType.allCases, id: \.self) { type in
                colourPicker("\(type.displayName) marker", selection: markerBinding(type))
                    .accessibilityIdentifier("ar.settings.itemTypeMarker.\(type.rawValue.lowercased())")
            }
        } header: {
            Text("Item types")
        } footer: {
            Text("A box or folder photo is tagged “Box” or “Folder”. The marker colour is how the list shows "
               + "each type; with none, the list shows the type's name. Nothing here writes to your files.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .id(revision)
    }

    private func colourPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            Text("None").tag(0)
            ForEach(FinderLabel.allCases, id: \.self) { label in
                Text(label.tokenName).tag(label.rawValue)
            }
        }
    }

    private func markerBinding(_ type: ItemType) -> Binding<Int> {
        Binding(
            get: { ItemTypePreferences.markerColours().colour(for: type)?.rawValue ?? 0 },
            set: { ItemTypePreferences.setMarkerColour(FinderLabel(labelNumber: $0), for: type); revision += 1 })
    }

}
