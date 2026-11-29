import SwiftUI
import ArchiveNotesCore

/// The per-window **templates manager** (06-viewers §6): shown in the item pane when the sidebar
/// "Templates" row (or a folder's "Template ▸ Manage…") is active. Lists every template (both kinds,
/// with a kind glyph) and offers New / Duplicate / Rename / Assign to Folder / Delete via `NotesModel`'s template
/// actions; the selected template's folders and fields are in the inspector (`TemplateInspector`).
/// A name is edited in its row, as a note's title is in the list: Return or a double-click on the row,
/// Rename… or the pencil starts it; Return or a click elsewhere saves, Escape leaves the name as it was
/// (W40.fix-notes-templates, notes-1 row 42).
///
/// Selecting a template opens its body in the detail editor. Selection is owned by the window so
/// the list and detail pane stay bound to the same template.
struct TemplatesManagerView: View {
    @ObservedObject var model: NotesModel
    @ObservedObject var nav: NotesNavigationModel

    @Binding var selected: UUID?
    @EnvironmentObject private var flushRegistry: EditorFlushRegistry
    @State private var showNew = false
    @State private var newName = ""
    @State private var newKind: Item.Kind = .note
    @State private var renameID: UUID?
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var deleteID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List(selection: $selected) {
                ForEach(model.templates) { t in
                    HStack(spacing: 6) {
                        Image(systemName: t.kind == .extract ? "quote.opening" : "doc.text")
                            .foregroundStyle(.secondary)
                        if renameID == t.id {
                            TextField("Template name", text: $renameText)
                                .textFieldStyle(.plain)
                                .focused($renameFocused)
                                .onSubmit { commitRename() }
                                .onExitCommand { cancelRename() }
                        } else {
                            Text(t.name.isEmpty ? "Untitled" : t.name).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(t.kind == .extract ? "Extract" : "Note")
                            .font(.caption).foregroundStyle(.primary)
                    }
                    .tag(t.id)
                    .accessibilityIdentifier("an.template.row.\(t.id.uuidString)")
                }
            }
            // The selection-based menu gives a row its double-click, as the notes list has.
            .contextMenu(forSelectionType: UUID.self) { ids in
                if ids.count == 1, let id = ids.first, let t = model.templates.first(where: { $0.id == id }) {
                    rowMenu(t)
                }
            } primaryAction: { ids in
                if ids.count == 1, let id = ids.first { beginRename(id) }
            }
            .focused($listFocused)
            .onKeyPress(.return) {
                guard renameID == nil, let id = selected else { return .ignored }
                beginRename(id)
                return .handled
            }
            .overlay { if model.templates.isEmpty { emptyState } }
            Divider()
            bottomBar
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: model.templates.map(\.id)) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
            if let renameID, !ids.contains(renameID) { self.renameID = nil }
        }
        // A click elsewhere ends the edit and saves it, as a note's title does.
        .onChange(of: renameFocused) { _, focused in
            if !focused, renameID != nil { commitRename() }
        }
        // File ▸ New Template… asks for a template from this window (W40.fix-notes-templates, notes-1 rows 35, 41).
        .onAppear { takeNewTemplateRequest() }
        .onChange(of: nav.newTemplateRequested) { _, _ in takeNewTemplateRequest() }
        // The sheet asks which kind the template makes; it starts at this window's kind, in view, rather
        // than taking that kind silently (W40.fix-notes-new-note, notes-1 row 43).
        .sheet(isPresented: $showNew) {
            NameEntrySheet(title: "New Template", message: "A template starts each new note or extract made from it.",
                           confirmLabel: "Create", name: $newName,
                           onConfirm: { name in
                               let kind = newKind
                               Task { if let id = await model.createTemplate(name: name, kind: kind) { selected = id } }
                           },
                           accessory: AnyView(kindPicker))
        }
        .confirmationDialog("Delete this template?", isPresented: boolBinding($deleteID),
                            presenting: deleteID) { id in
            Button("Delete Template", role: .destructive) {
                Task {
                    await flushRegistry.flushAll()
                    guard !model.hasFailedTemplateBodySave(id) else { return }
                    await model.deleteTemplate(id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Folders assigned to it fall back to their inherited or Blank template.")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.on.square").foregroundStyle(.secondary)
            Text("Templates").font(.headline)
            Spacer()
            Button { beginNew() } label: { Image(systemName: "plus") }
                .buttonStyle(.borderless).help("New Template")
                .accessibilityIdentifier("an.template.new")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    @ViewBuilder private func rowMenu(_ t: Template) -> some View {
        Button("Duplicate") {
            Task {
                await flushRegistry.flushAll()
                guard !model.hasFailedTemplateBodySave(t.id) else { return }
                if let id = await model.duplicateTemplate(t.id) { selected = id }
            }
        }
        Button("Rename…") { beginRename(t.id) }
        Divider()
        // Assigning from the template as well as from the folder (W40.fix-notes-template-fields, notes-2 row 18).
        TemplateFolderMenu(model: model, templateID: t.id, title: "Assign to Folder")
        Divider()
        Button("Delete", role: .destructive) { deleteID = t.id }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button { beginNew() } label: { Image(systemName: "plus") }.help("New Template")
            Button {
                if let id = selected {
                    Task {
                        await flushRegistry.flushAll()
                        guard !model.hasFailedTemplateBodySave(id) else { return }
                        if let copy = await model.duplicateTemplate(id) { selected = copy }
                    }
                }
            } label: { Image(systemName: "plus.square.on.square") }
                .help("Duplicate").disabled(selected == nil)
            Button {
                if let id = selected { beginRename(id) }
            } label: { Image(systemName: "pencil") }.help("Rename").disabled(selected == nil)
            Button { if let id = selected { deleteID = id } } label: { Image(systemName: "trash") }
                .help("Delete").disabled(selected == nil)
            Spacer()
            Text(selected == nil ? "Select a template to edit it."
                                 : "Its folders and fields are in the inspector. Edits save automatically.")
                .font(.callout).foregroundStyle(.primary)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.bar)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.on.square").font(.title).foregroundStyle(.tertiary)
            Text("No templates yet").foregroundStyle(.primary)
            Text("Create one with +. Assign it to a folder in its inspector, or choose it in a folder’s inspector or its right-click Template menu.")
                .font(.callout).foregroundStyle(.primary).multilineTextAlignment(.center)
        }
        .padding()
    }

    /// Starts editing a template's name in its row, selecting the row as the notes list does.
    private func beginRename(_ id: UUID) {
        guard let t = model.templates.first(where: { $0.id == id }) else { return }
        selected = id
        renameText = t.name
        renameID = id
        // One turn later: the field exists only once the row has redrawn with it.
        DispatchQueue.main.async { if renameID == id { renameFocused = true } }
    }

    /// Saves the edited name; an unchanged or empty name writes nothing. The list gets the keyboard back so
    /// arrow keys and Return go on working there.
    private func commitRename() {
        guard let id = renameID else { return }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        let unchanged = model.templates.first(where: { $0.id == id })?.name == name
        renameID = nil
        listFocused = true
        guard !name.isEmpty, !unchanged else { return }
        Task { await model.renameTemplate(id, to: name) }
    }

    private func cancelRename() {
        renameID = nil
        listFocused = true
    }

    private func takeNewTemplateRequest() {
        guard nav.newTemplateRequested else { return }
        nav.newTemplateRequested = false
        beginNew()
    }

    private func beginNew() { newName = "New Template"; newKind = nav.windowKind; showNew = true }

    private var kindPicker: some View {
        Picker("Makes", selection: $newKind) {
            Text("Notes").tag(Item.Kind.note)
            Text("Extracts").tag(Item.Kind.extract)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("an.template.new.kind")
    }

    private func boolBinding(_ id: Binding<UUID?>) -> Binding<Bool> {
        Binding(get: { id.wrappedValue != nil }, set: { if !$0 { id.wrappedValue = nil } })
    }
}
