import SwiftUI

/// Detail-pane "Locations" section (06-viewers §5, W6-S5): every folder the selected item belongs to,
/// each row a shortcut to that folder plus a **Remove** control that runs the delete-last-instance-
/// guarded removal. A replicated item (in ≥2 folders) shows all its homes; removing the *last* one
/// routes through `NotesNavigationModel.removeMembership`, which surfaces the mandatory §3.6
/// confirmation before anything is deleted.
struct LocationsInspector: View {
    @ObservedObject var nav: NotesNavigationModel
    let itemId: UUID

    var body: some View {
        let folders = nav.locations(of: itemId)
        VStack(alignment: .leading, spacing: 4) {
            if folders.isEmpty {
                Text("Not filed in a folder")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("Reachable under All Notes.")
                    .accessibilityIdentifier("an.detail.locations")
            } else if folders.count == 1, let folder = folders.first {
                // Single folder: one quiet line (W52.ux-notes-calm). Keep `an.detail.locations` on the label
                // rather than the HStack so macOS SwiftUI does not shadow `an.locations.remove.<id>`.
                HStack(spacing: 6) {
                    Text("Folder:")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("an.detail.locations")
                    Button(folder.name) { nav.model.setFolderScope(folder.id) }
                        .buttonStyle(.link).font(.caption)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button {
                        Task { await nav.removeMembership(itemId, from: folder.id) }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from “\(folder.name)”")
                    .accessibilityIdentifier("an.locations.remove.\(folder.id.uuidString.lowercased())")
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .foregroundStyle(Color.accentColor)
                    Text("Filed in \(folders.count) folders")
                        .font(.caption).foregroundStyle(.primary)
                }
                // Section marker goes on the HEADER row, NOT the enclosing VStack: an
                // `.accessibilityIdentifier` on a container propagates to every descendant AX element
                // (macOS SwiftUI), which would shadow the per-row `an.locations.remove` button id and make
                // it unreachable to XCUITest (W8-S8 G8). Keeping it here marks the section without clobbering
                // the controls inside it.
                .accessibilityIdentifier("an.detail.locations")
                ForEach(folders) { folder in
                    HStack(spacing: 6) {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Button(folder.name) { nav.model.setFolderScope(folder.id) }
                            .buttonStyle(.link).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button {
                            Task { await nav.removeMembership(itemId, from: folder.id) }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove from “\(folder.name)”")
                        // Folder-specific so the scratch-only W21.vmgui-c-fu test can deterministically
                        // remove both homes of a replicated cited source before the last-instance dialog.
                        .accessibilityIdentifier("an.locations.remove.\(folder.id.uuidString.lowercased())")
                    }
                    .font(.caption)
                }
            }
        }
        // Leading, like the inspector's other sections; with no folder rows to fill the width the
        // block was centred (W40.fix-notes-visual-polish).
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
