import SwiftUI
import AppKit
import ArchiveCore

/// The Options panel (⌘,). Settings persist via `@AppStorage`; the models read them through
/// `AppSettings` at point of use, so changes take effect on the next action.
struct OptionsView: View {
    @AppStorage(SettingsKey.linkFormat) private var linkFormat: LinkFormat = .fileURL
    @AppStorage(SettingsKey.linkNewlines) private var linkNewlines: Int = 1
    @AppStorage(SettingsKey.copyCollapse) private var copyCollapse: Bool = true
    @AppStorage(SettingsKey.copyParagraph) private var copyParagraph: Bool = true
    @AppStorage(SettingsKey.copyDehyphenate) private var copyDehyphenate: Bool = true
    @AppStorage(SettingsKey.copyLayoutParagraph) private var copyLayoutParagraph: Bool = true
    @AppStorage(SettingsKey.copyTitleCase) private var copyTitleCase: Bool = true
    @AppStorage(SettingsKey.copyCleanedOnCommandC) private var copyCleanedOnCommandC: Bool = false
    @AppStorage(SettingsKey.viewerSplit) private var viewerSplit: Double = 0.667
    @AppStorage(SettingsKey.returnOpensSelection) private var returnOpensSelection = false
    @AppStorage(SettingsKey.readFilterDefault) private var readFilterDefault: ReadFilter = .all
    @AppStorage("ar.listFontSize") private var listFontSize: Double = 13
    @AppStorage(DisplayCalendarSettings.enabledKey) private var calendarsEnabled = false
    // Applied app-wide by `AppAppearance.follow()`, which watches this key (W48.appearance-reader).
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = AppAppearance.defaultValue
    /// Holds the navigation window's model, whose root the excluded folders are relative to.
    @EnvironmentObject private var deepLinkRouter: DeepLinkRouter

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            readingAndCopy.tabItem { Label("Reading & Copy", systemImage: "book") }
            advanced.tabItem { Label("Advanced / Library", systemImage: "archivebox") }
        }
        .frame(width: 520, height: 560)
    }

    private var general: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("ar.settings.appearance")
            }
            Section("Navigation defaults") {
                Picker("Default read-state filter", selection: $readFilterDefault) {
                    Text("All").tag(ReadFilter.all)
                    Text("Unread").tag(ReadFilter.unread)
                    Text("Read").tag(ReadFilter.read)
                    Text("No read-state").tag(ReadFilter.noReadState)
                }
            }
            Section("File list") {
                Toggle("Return opens the selection", isOn: $returnOpensSelection)
                    .accessibilityIdentifier("ar.settings.returnOpensSelection")
                VStack(alignment: .leading) {
                    Text("List text size: \(Int(listFontSize)) pt (smaller = more compact rows)")
                    Slider(value: $listFontSize, in: 10...20, step: 1)
                }
            }
            // W24.cal1-reader. Off by default, as in Notes; off, every date reads exactly as tagged.
            Section {
                Toggle("Show dates in other calendars", isOn: $calendarsEnabled)
                    .accessibilityIdentifier("ar.settings.calendars")
            } header: {
                Text("Dates")
            } footer: {
                Text("Lets each document choose a calendar (Julian, French Republican, Hebrew, Islamic…) "
                   + "for its Date column, from the list's right-click menu. Tags always hold the date in "
                   + "ISO 8601; choosing a calendar changes only how it is shown, never the file.")
                    .font(.footnote)
                    .foregroundStyle(.primary.opacity(0.78))
            }
        }
        .formStyle(.grouped)
    }

    private var readingAndCopy: some View {
        Form {
            Section("Copying links") {
                Picker("Link format", selection: $linkFormat) {
                    ForEach(LinkFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Stepper(value: $linkNewlines, in: 0...5) {
                    Text("Blank lines between links: \(linkNewlines)")
                }
            }
            Section("Copying text") {
                // W40.reader-copy-shortcut-swap: which copy ⌘C makes in the page and text panes.
                Toggle("⌘C copies cleaned for prose, ⇧⌘C copies exactly", isOn: $copyCleanedOnCommandC)
                    .accessibilityIdentifier("ar.options.copyCleanedOnCommandC")
                Toggle("Collapse single line breaks into spaces", isOn: $copyCollapse)
                Toggle("Blank line = paragraph break", isOn: $copyParagraph)
                Toggle("Find paragraphs, lists and headings from the layout (indent, gap, marker, short line)",
                       isOn: $copyLayoutParagraph)
                Toggle("Rejoin hyphenated line-splits (wel-/fare → welfare)", isOn: $copyDehyphenate)
                Toggle("Title-case text in capitals (BOX 12 → Box 12; UCLA, M/D kept)", isOn: $copyTitleCase)
            }
            Section("Document viewer") {
                VStack(alignment: .leading) {
                    Text("Default split: image \(Int(viewerSplit * 100))% / text \(Int((1 - viewerSplit) * 100))%")
                    Slider(value: $viewerSplit, in: 0.2...0.8)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var advanced: some View {
        Form {
            TagHistorySettings(nav: deepLinkRouter.nav)
            ItemTypeSettingsSection()
            if let model = deepLinkRouter.nav {
                WorkspaceExclusionsSettings(model: model)
            } else {
                ExclusionsSettings(store: nil, excludedFolders: .shared)
            }
        }
        .formStyle(.grouped)
    }

}

private struct WorkspaceExclusionsSettings: View {
    @ObservedObject var model: NavigationModel
    @State private var selection: UUID?

    var body: some View {
        let entry = model.additionalRoots.first { $0.id == selection && $0.store.root != nil }
        Section("Excluded folders") {
            if model.hasAdditionalArchives {
                Picker("Archive", selection: $selection) {
                    if let url = model.rootStore.root {
                        Text(model.archiveLabel(for: url)).tag(UUID?.none)
                    }
                    ForEach(model.additionalRoots, id: \.id) { root in
                        if let url = root.store.root {
                            Text(model.archiveLabel(for: url)).tag(Optional(root.id))
                        }
                    }
                }
            }
            ExclusionsSettingsContents(store: entry?.store ?? model.rootStore,
                                       excludedFolders: entry?.exclusions ?? model.excludedFolders)
        }
    }
}

private struct ExclusionsSettings: View {
    let store: RootFolderStore?
    let excludedFolders: ExcludedFoldersStore

    var body: some View {
        Section("Excluded folders") {
            ExclusionsSettingsContents(store: store, excludedFolders: excludedFolders)
        }
    }
}

private struct ExclusionsSettingsContents: View {
    let store: RootFolderStore?
    @ObservedObject var excludedFolders: ExcludedFoldersStore

    var body: some View {
        Text("Files in these folders are hidden from the library and not indexed for search.")
            .font(.callout)
            .foregroundStyle(.secondary)
        if excludedFolders.excludedRelativePaths.isEmpty {
            Text("No folders excluded.").foregroundStyle(.tertiary)
        } else {
            ForEach(excludedFolders.excludedRelativePaths, id: \.self) { rel in
                HStack {
                    Image(systemName: "folder.badge.minus").foregroundStyle(.secondary)
                    Text(rel)
                    Spacer()
                    Button(role: .destructive) { excludedFolders.remove(rel) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        ExcludedFolderAddButton(rootStore: store, excludedFolders: excludedFolders)
    }
}

/// Settings ▸ Excluded folders' Add Folder…, observing the root it needs.
private struct ExcludedFolderAddButton: View {
    let rootStore: RootFolderStore?
    let excludedFolders: ExcludedFoldersStore

    var body: some View {
        if let rootStore { Observed(rootStore: rootStore, excludedFolders: excludedFolders) } else { disabled }
    }

    private var disabled: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Add Folder\u{2026}") {}.disabled(true)
                .accessibilityIdentifier("ar.settings.excludedFolders.add")
            Text("Choose an archive folder first (File ▸ Choose Archive Folder…).")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private struct Observed: View {
        @ObservedObject var rootStore: RootFolderStore
        let excludedFolders: ExcludedFoldersStore
        @State private var refusal: String?

        var body: some View {
            if rootStore.root == nil {
                ExcludedFolderAddButton(rootStore: nil, excludedFolders: excludedFolders)
            } else {
                Button("Add Folder\u{2026}") { addExcludedFolder() }
                    .accessibilityIdentifier("ar.settings.excludedFolders.add")
                    .alert("Folder Not Excluded", isPresented: Binding(get: { refusal != nil },
                                                                       set: { if !$0 { refusal = nil } })) {
                        Button("OK", role: .cancel) { refusal = nil }
                    } message: {
                        Text(refusal ?? "")
                    }
            }
        }

        private func addExcludedFolder() {
            // The live root, whose security scope is held: the folder the library is showing.
            guard let rootURL = rootStore.root else { return }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.directoryURL = rootURL
            panel.prompt = "Exclude"
            panel.message = "Choose a subfolder to exclude from the library."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            // BOTH sides resolved, because the relative path stored here is later re-joined to the root
            // and tested against DISCOVERED paths (`ExcludedFoldersStore.isExcludedAbsolute`). The panel
            // and the root need not agree on spelling, and the difference would either discard the
            // exclusion silently or store one that matches nothing. (`W26.symroot-fu1`.)
            let rootPath = rootStore.discoveredPathPrefix ?? CorpusWalker.discoveredPathPrefix(for: rootURL) ?? rootURL.path
            let chosen = CorpusWalker.discoveredPathPrefix(for: url) ?? url.path
            let placement = ExcludedFoldersStore.placement(of: chosen, rootPath: rootPath)
            guard case let .inside(relative) = placement else {
                refusal = ExcludedFoldersStore.refusal(placement, folderName: url.lastPathComponent,
                                                       rootName: rootURL.lastPathComponent)
                return
            }
            excludedFolders.add(relative)
        }
    }
}

private struct TagHistorySettings: View {
    let nav: NavigationModel?
    @State private var confirming = false
    @State private var pruning = false
    @State private var feedback: String?

    var body: some View {
        Section("Tag edit history") {
            Button("Prune Older Tag History…") { confirming = true }
                .disabled(nav?.readStateRoots().isEmpty != false || pruning)
                .confirmationDialog("Prune older tag history for this archive?", isPresented: $confirming) {
                    Button("Prune Older Tag History", role: .destructive) { prune() }
                } message: {
                    Text("This removes eligible older history from Reader’s log. Your current undo history, archive files, and tags are kept.")
                }
            if let feedback { Text(feedback).foregroundStyle(.secondary) }
        }
    }

    private func prune() {
        guard let roots = nav?.readStateRoots(), !roots.isEmpty else { return }
        pruning = true
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try AuditLedger.shared.pruneClosedSegments(in: roots) }
            }.value
            pruning = false
            switch result {
            case .success(0): feedback = "There are no eligible older log files to prune."
            case .success(let count): feedback = "Pruned \(count) older log file\(count == 1 ? "" : "s")."
            case .failure: feedback = "Pruning could not finish. The current undo history is still available."
            }
        }
    }
}
