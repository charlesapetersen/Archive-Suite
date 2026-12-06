import SwiftUI

/// The left navigation sidebar. A navigable folder tree rooted at the archive root — selecting a
/// folder scopes the list to that subtree; "All Files" clears the scope. A Smart Folders section
/// (saved searches) sits above it. Read-only navigation: it only sets the in-memory filter's
/// `pathPrefix` (or applies a saved search as a base scope) — it never writes anything to disk.
///
/// Selection uses a real `@State` (`List` + `OutlineGroup` drive it natively and reliably) plus a
/// **two-way sync**: clicking a row performs the action, and any *external* change (filter-bar
/// "Clear", `restoreViewState` on launch, scope exit) is mirrored back into the highlight. A
/// computed `Binding` was tried instead but its `set` did not fire for `OutlineGroup` tree rows —
/// clicks moved the highlight without scoping the list — so the two-way `@State` is the robust
/// form. `setFolderScope`'s no-op guard makes the sync loop-safe.
///
/// Smart folders are a **durable highlight**: selecting one enters a base scope that persists until
/// the user selects a folder / All Files (which exits the scope). The sidebar reflects this —
/// the smart-folder row stays highlighted while the scope is active.
struct SidebarView: View {
    @ObservedObject var model: NavigationModel
    static let allFilesTag = "\u{0}ALL"
    static let smartPrefix = "SS:"

    @State private var selection: String?
    var keyboardFocus: FocusState<Bool>.Binding

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(model.savedSearches.searches) { s in
                    SidebarItemRow(name: s.name, systemImage: "folder.badge.gearshape",
                        count: model.smartFolderCounts[s.id])
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(s.name)
                        .accessibilityValue(model.smartFolderCounts[s.id].map { "\($0) documents" } ?? "Counting")
                        .tag(SidebarView.smartPrefix + s.id.uuidString)
                        .accessibilityIdentifier("ar.sidebar.smart")
                        .contextMenu {
                            Button("Edit Smart Folder…") { model.editSmartFolder(s) }
                                .accessibilityIdentifier("ar.sidebar.smart.edit")
                            Button("Rename…") { model.renamingSearch = s }
                            Button("Delete", role: .destructive) { model.deleteSmartFolder(s.id) }
                        }
                }
                .onMove { from, to in model.savedSearches.move(fromOffsets: from, toOffset: to) }
                if let n = model.savedSearches.unreadableNotice {
                    UnreadableSmartFoldersNotice(count: n) { model.savedSearches.dismissUnreadableNotice() }
                }
            } header: {
                HStack {
                    Text("Smart Folders")
                    Spacer()
                    Button { model.showingSaveDialog = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain)
                        .help("Save the current filters as a smart folder")
                }
                // The list lays its header out at the row's full width but 4 pt in, so it ran 3 pt past its
                // cell (W40.fix-reader-narrow-window, VM layout guard); the inset keeps the + inside.
                .padding(.trailing, 8)
            }

            Section {
                SidebarItemRow(name: "All Files", systemImage: "tray.full", count: model.hasAdditionalArchives ? model.archiveFolderTrees.reduce(0) { $0 + $1.fileCount } : model.folderTree?.fileCount)
                    .tag(SidebarView.allFilesTag)
                    .accessibilityIdentifier("ar.sidebar.allFiles")
                if model.hasAdditionalArchives {
                    OutlineGroup(model.archiveFolderTrees, children: \.childrenOrNil) { node in
                        let isRoot = model.archiveFolderTrees.contains(where: { $0.path == node.path })
                        folderRow(node, isRoot: isRoot)
                    }
                    ForEach(model.additionalRoots.filter { $0.store.root == nil }, id: \.id) { entry in
                        Label(entry.savedName, systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                            .help("Archive folder unavailable")
                            .contextMenu { Button("Remove Archive Folder") { model.removeArchive(entry) } }
                    }
                } else if let root = model.folderTree {
                    OutlineGroup(root.children, children: \.childrenOrNil) { folderRow($0, isRoot: false) }
                }
            } header: {
                HStack {
                    Text(model.hasAdditionalArchives ? "Archives" : "Folders")
                    if model.hasAdditionalArchives {
                        Spacer()
                        Button { model.chooseRoot(adding: true) } label: { Image(systemName: "plus") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add Archive Folder")
                            .help("Add another archive folder")
                            .accessibilityIdentifier("ar.sidebar.addArchive")
                    }
                }
                .padding(.trailing, 8)
            }
        }
        .listStyle(.sidebar)
        .focused(keyboardFocus)
        .onAppear { syncSelectionFromModel() }
        .onChange(of: selection) { _, new in applySelection(new) }
        .onChange(of: model.filter.pathPrefix) { _, _ in syncSelectionFromModel() }
        .onChange(of: model.scope?.id) { _, _ in syncSelectionFromModel() }
    }

    private func folderRow(_ node: FolderNode, isRoot: Bool) -> some View {
        SidebarItemRow(name: node.name, systemImage: isRoot ? "archivebox" : "folder", count: node.fileCount)
            .tag(node.path)
            .help(node.path)
            .accessibilityIdentifier(isRoot ? "ar.sidebar.archive" : "ar.sidebar.folder")
            .contextMenu {
                if isRoot {
                    Button(ReaderCommand.revealInFinder.title) { model.revealFolderInFinder(node.path) }
                    if let entry = model.additionalRoots.first(where: { $0.store.discoveredPathPrefix == node.path }) {
                        Toggle("Use Catalogue Companions for This Folder", isOn: Binding(
                            get: { entry.library.usesCatalogue },
                            set: { model.setCatalogueMode($0, for: entry) }
                        ))
                    }
                    Button("Remove Archive Folder") {
                        if let entry = model.additionalRoots.first(where: { $0.store.discoveredPathPrefix == node.path }) {
                            model.removeArchive(entry)
                        } else {
                            model.removePrimaryArchive()
                        }
                    }
                    .disabled(node.path == model.rootStore.discoveredPathPrefix && !model.canChangePrimaryArchive)
                } else {
                    folderMenu(node.path)
                }
            }
    }

    /// A folder's right-click menu (W49.reader-ux-gaps-small).
    @ViewBuilder private func folderMenu(_ path: String) -> some View {
        Button(ReaderCommand.revealInFinder.title) { model.revealFolderInFinder(path) }
            .accessibilityIdentifier("ar.sidebar.folder.reveal")
        Button("Exclude Folder") { model.excludeFolder(path) }
            .accessibilityIdentifier("ar.sidebar.folder.exclude")
        Button(ReaderCommand.containerLevels.title) { model.openContainerLevels(forFolder: path) }
            .accessibilityIdentifier("ar.sidebar.folder.containerLevels")
            .disabled(model.archiveStore(containingPath: path) !== model.rootStore)
    }

    /// Perform the action for a newly-clicked row: enter a smart-folder scope, or scope to a folder.
    private func applySelection(_ new: String?) {
        guard new != modelSelection else { return }
        if let new, new.hasPrefix(SidebarView.smartPrefix) {
            let id = String(new.dropFirst(SidebarView.smartPrefix.count))
            if let s = model.savedSearches.searches.first(where: { $0.id.uuidString == id }) {
                model.applyScope(s)
            }
        } else {
            model.setFolderScope(new == nil || new == SidebarView.allFilesTag ? nil : new)
        }
    }

    /// Mirror the model's scope / folder into the sidebar highlight. When a smart folder is the
    /// active scope, highlight it; otherwise highlight the folder / All Files.
    private func syncSelectionFromModel() {
        if selection != modelSelection { selection = modelSelection }
    }

    private var modelSelection: String {
        model.scope.map { SidebarView.smartPrefix + $0.id.uuidString }
            ?? (model.filter.pathPrefix ?? SidebarView.allFilesTag)
    }
}

/// The same count row for ordinary folders and smart folders, also rendered by the headless guard.
struct SidebarItemRow: View {
    let name: String
    let systemImage: String
    let count: Int?

    var body: some View {
        HStack {
            Label(name, systemImage: systemImage)
            Spacer(minLength: 6)
            if let count {
                Text("\(count)").foregroundStyle(.primary).font(.caption).monospacedDigit()
            }
        }
    }
}

/// Says once that smart folders could not be read by this build (W40.reader-smart-folders-keep). They are kept,
/// unread, beside the list (`SavedSearchStore.unreadableKey`), so nothing is lost; dismissing only hides this.
struct UnreadableSmartFoldersNotice: View {
    let count: Int
    let dismiss: () -> Void

    static func message(_ count: Int) -> String {
        switch count {
        case 0: return "Your Smart Folders could not be read by this version. They are kept, not deleted."
        case 1: return "1 Smart Folder could not be read by this version. It is kept, not deleted."
        default: return "\(count) Smart Folders could not be read by this version. They are kept, not deleted."
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(Self.message(count)).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .help("Hide this notice")
                .accessibilityLabel("Hide this notice")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ar.sidebar.smart.unreadable")
    }
}
