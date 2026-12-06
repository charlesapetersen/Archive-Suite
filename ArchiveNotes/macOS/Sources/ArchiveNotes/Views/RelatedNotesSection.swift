import SwiftUI
import ArchiveCore
import ArchiveNotesCore

struct RelatedNoteRow: Identifiable {
    let id: UUID
    let target: ItemSummary?

    static func resolve(_ ids: [UUID], in summaries: [ItemSummary]) -> [Self] {
        let wanted = Set(ids)
        let matches = Dictionary(summaries.lazy.filter { wanted.contains($0.id) }.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        return ids.map { Self(id: $0, target: matches[$0]) }
    }
}

/// Existing library summaries supply live labels for the source note's outgoing UUIDs.
struct RelatedNotesSection: View {
    @ObservedObject var model: NotesModel
    let source: UUID
    let ids: [UUID]
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Related notes")
                .font(.subheadline.bold())
                .accessibilityIdentifier("an.detail.related.heading")
            ForEach(RelatedNoteRow.resolve(ids, in: model.allItems)) { row in
                HStack(spacing: 6) {
                    Button {
                        open(row.id)
                    } label: {
                        if let target = row.target {
                            RelatedNoteLabel(item: target)
                        } else {
                            Text(model.isIndexReady ? "Note unavailable" : "Locating note…")
                                .foregroundStyle(.secondary)
                                .help(row.id.uuidString.lowercased())
                        }
                    }
                    .buttonStyle(RelatedNoteLinkStyle())
                    .disabled(row.target == nil)
                    .accessibilityIdentifier("an.detail.related.\(row.id.uuidString.lowercased())")
                    Spacer(minLength: 0)
                    Button {
                        Task { await model.removeRelatedNote(row.id, from: source) }
                    } label: {
                        Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove related link")
                    .accessibilityLabel("Remove related link")
                    .accessibilityIdentifier("an.detail.related.remove.\(row.id.uuidString.lowercased())")
                }
            }
        }
    }
}

private struct RelatedNoteLinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Make the gap between the title and date part of the link's hit area.
            .contentShape(Rectangle())
            .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct RelatedNotePicker: View {
    @ObservedObject var model: NotesModel
    let source: ItemSummary
    let onAdd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var excluded: Set<UUID>?
    @State private var query = ""
    @State private var selection: UUID?
    @State private var limit = 50
    @State private var saving = false
    @State private var error: String?
    @FocusState private var searchFocused: Bool

    var body: some View {
        let matches = matchingItems
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Related Note").font(.headline)
            TextField("Search by title", text: $query)
                .focused($searchFocused)
                .accessibilityIdentifier("an.related.search")
            List(selection: $selection) {
                ForEach(matches.prefix(limit)) { item in
                    RelatedNoteLabel(item: item)
                        .tag(item.id)
                        .accessibilityIdentifier("an.related.candidate.\(item.id.uuidString.lowercased())")
                }
                if matches.count > limit {
                    Button("Show more results") { limit += 50 }
                }
            }
            .overlay {
                if matches.isEmpty && error == nil {
                    Text(excluded == nil ? "Loading…" : "No matching notes or extracts.")
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    guard let selection else { return }
                    saving = true
                    error = nil
                    Task {
                        if await model.addRelatedNote(selection, to: source.id) {
                            onAdd()
                            dismiss()
                        } else {
                            error = model.statusMessage ?? "Couldn’t add the related note."
                        }
                        saving = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!matches.prefix(limit).contains { $0.id == selection })
                .accessibilityIdentifier("an.related.add")
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .padding(20)
        .frame(width: 430, height: 340)
        .onAppear { searchFocused = true }
        .onChange(of: query) {
            selection = nil
            limit = 50
        }
        .task {
            if let ids = await model.loadRelatedNoteIDs(for: source.id) {
                excluded = Set(ids + [source.id])
            } else {
                error = "Couldn’t load the note’s related links."
            }
        }
    }

    private var matchingItems: [ItemSummary] {
        guard var seen = excluded else { return [] }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var matches: [ItemSummary] = []
        for item in model.allItems where term.isEmpty || item.relatedDisplayTitle.localizedStandardContains(term) {
            guard seen.insert(item.id).inserted else { continue }
            matches.append(item)
            if matches.count > limit { break }
        }
        return matches
    }
}

private struct RelatedNoteLabel: View {
    let item: ItemSummary
    @AppStorage(DisplayCalendarSettings.enabledKey) private var calendarsEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.relatedDisplayTitle).lineLimit(2)
            if let date = item.displayDate(calendarsEnabled: calendarsEnabled) {
                Text(date).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension ItemSummary {
    var relatedDisplayTitle: String {
        if !title.isEmpty { return title }
        return kind == .note ? "Untitled note" : "Untitled extract"
    }
}
