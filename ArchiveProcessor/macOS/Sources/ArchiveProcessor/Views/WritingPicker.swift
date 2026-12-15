import ProcessorCore
import SwiftUI

/// Both interviews edit the same answers. Browsing and filtering never touch a settings layer.
struct WritingPicker: View {
    let catalog: WritingCatalog
    @Binding var answers: CollectionInterviewAnswers
    let prefix: String
    @State private var open = false

    private var selected: [String] {
        catalog == .language ? answers.languages : answers.selectedScripts.map(\.rawValue)
    }

    var body: some View {
        let title = catalog == .language ? "Languages" : "Scripts"
        let names = selected.map { catalog.entry($0)?.name ?? $0 }
        let summary = names.isEmpty ? "Any" : names.joined(separator: ", ")
        Button {
            open = true
        } label: {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Text(summary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.caption)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .help(names.isEmpty ? "Search or enter your own name" : summary)
        .accessibilityIdentifier(prefix + "." + catalog.rawValue)
        .popover(isPresented: $open) {
            WritingChoices(catalog: catalog, selected: selected, prefix: prefix, languages: answers.languages) { code in
                if catalog == .language {
                    answers.toggleLanguage(code)
                } else if let script = CollectionScript(rawValue: code) {
                    answers.toggleScript(script)
                }
            }
        }
    }
}

struct WritingChoices: View {
    let catalog: WritingCatalog
    let selected: [String]
    let prefix: String
    var languages: [String] = []
    @State private var showOthers = false
    let toggle: (String) -> Void
    @State var query = ""
    @ViewBuilder private func group(_ title: String, items: [WritingCatalog.Entry]) -> some View {
        if !items.isEmpty {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(items) { item in
                Toggle(item.name, isOn: Binding(get: { selected.contains(item.id) }, set: { _ in toggle(item.id) }))
                    .toggleStyle(.checkbox).padding(.vertical, 3)
                    .accessibilityIdentifier(prefix + "." + catalog.rawValue + "." + item.id)
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool

    var body: some View {
        let id = prefix + "." + catalog.rawValue
        let results = catalog.results(for: query, selected: selected)
        let typical = catalog == .script ? WritingCatalog.typicalScripts(for: languages) : []
        let narrow = query.isEmpty && !typical.isEmpty && !showOthers
        let visible = narrow ? results.filter { typical.contains($0.id) || selected.contains($0.id) } : results
        let choice = catalog.choice(for: query, selected: selected)
        VStack(alignment: .leading, spacing: 8) {
            Text(catalog == .language ? "Languages" : "Scripts and handwriting").font(.headline)
            TextField("Search or enter a name", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .accessibilityIdentifier(id + ".search")
                .onSubmit {
                    if let choice, !selected.contains(choice.id) { toggle(choice.id) }
                    query = ""
                }
                .submitScope()
            Text("Choose one or more, or type a new name and press Return.")
                .font(.callout).foregroundStyle(.secondary)
            if query.isEmpty && !typical.isEmpty {
                Button(narrow ? "Show all scripts" : "Show typical scripts") { showOthers.toggle() }
                    .accessibilityIdentifier(id + ".others")
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let choice, !results.contains(choice) {
                        Button("Use “\(choice.name)”") {
                            toggle(choice.id)
                            query = ""
                        }
                        .buttonStyle(.link)
                        .accessibilityIdentifier(id + ".custom")
                    }
                    group("Measured examples", items: visible.filter { catalog.measured.contains($0.id) })
                    group("Selectable without guidance", items: visible.filter { !catalog.measured.contains($0.id) })
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(query)
            .frame(height: 230)
            Divider()
            HStack {
                Text("\(selected.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.accessibilityIdentifier(id + ".done")
            }
        }
        .padding(14).frame(width: 370)
        .onAppear { searching = true }
    }
}
