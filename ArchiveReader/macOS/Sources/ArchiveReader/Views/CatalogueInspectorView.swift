import ArchiveCore
import ArchiveCoreUI
import SwiftUI

struct CatalogueInspectorView: View {
    let model: NavigationModel
    let paths: [String]
    let physicalPageIndex: Int?
    let isVisible: Bool
    let onClose: () -> Void
    @StateObject private var feed = InspectorFeed()
    @Environment(\.undoManager) private var undoManager
    @Environment(\.inspectorCloseFocus) private var closeFocus
    @State private var chosenPage: Int?
    @State private var addedFields: Set<OptionalField> = []

    var body: some View {
        let rows = model.library.files(atPaths: paths)
        let page = physicalPageIndex ?? chosenPage
        let facts = rows.compactMap { model.catalogueFacts(for: $0, physicalPageIndex: page) }
        let hasDocument = facts.contains { (try? $0.document.get()) != nil }
        let hasFile = facts.contains { (try? $0.file.get()) != nil }
        let visible = Set(OptionalField.allCases.filter { isPopulated($0, in: facts) }).union(addedFields)
        VStack(spacing: 0) {
            HStack {
                Text(rows.count <= 1 ? "Inspector" : "Inspector — \(rows.count) files").font(.headline)
                Spacer()
                Button("Close", action: onClose)
                    .inspectorFocusTarget(closeFocus)
                    .accessibilityIdentifier("ar.tagEditor.done")
            }
            .padding()
            if let row = rows.first, rows.count == 1 {
                Text(row.name).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).padding(.horizontal).padding(.bottom, 8)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let feedback = model.catalogueEditFeedback {
                        Text(feedback).font(.callout).foregroundStyle(.secondary)
                    }
                    if let retry = model.batchRetry {
                        Button("Retry Failed", action: retry)
                            .disabled(model.catalogueEditSaving)
                    }
                    if model.catalogueEditFailures.count > 1 {
                        DisclosureGroup("Files that need attention") {
                            ForEach(Array(model.catalogueEditFailures.enumerated()), id: \.offset) { _, failure in
                                Text(failure).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if model.catalogueEditSaving { ProgressView().controlSize(.small) }
                    if let unavailable = facts.compactMap({ failure($0.file) }).first {
                        Label(message(unavailable), systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                    } else if rows.isEmpty || facts.isEmpty {
                        Text("Catalogue information is unavailable.").foregroundStyle(.secondary)
                    }
                    if rows.count == 1, let row = rows.first, let fact = facts.first,
                       case .failure(.missing(.companion)) = fact.file,
                       let reader = model.catalogueReader, let root = model.rootStore.root,
                       let rootPath = model.rootStore.discoveredPathPrefix,
                       let relative = ReaderCatalogueScan.relativePath(of: row.url, under: rootPath) {
                        CatalogueRepairSection(navigation: model, reader: reader, root: root,
                                               relativePath: relative, revision: fact.revision)
                    }
                    if physicalPageIndex == nil, rows.count == 1,
                       let row = rows.first, row.catalogueDocuments.count > 1 {
                        Picker("Document", selection: $chosenPage) {
                            Text("Choose a document").tag(nil as Int?)
                            ForEach(row.catalogueDocuments.compactMap(\.page).sorted { $0.physicalIndex < $1.physicalIndex },
                                    id: \.id) { page in
                                Text("From page \(page.physicalIndex + 1)").tag(page.physicalIndex as Int?)
                            }
                        }
                        .accessibilityIdentifier("ar.catalogue.document")
                    }
                    if hasDocument {
                        documentSection(facts, page: page, visible: visible).id(page)
                    } else if hasFile, let unavailable = facts.compactMap({ failure($0.document) }).first {
                        Text(message(unavailable)).foregroundStyle(.secondary)
                    }
                    if hasFile {
                        fileSection(facts, visible: visible)
                    }
                    let available = OptionalField.allCases.filter {
                        !visible.contains($0) && ($0.isFileField ? hasFile : hasDocument)
                    }
                    if !available.isEmpty {
                        Menu {
                            ForEach(available, id: \.self) { field in
                                Button(field.rawValue) { addedFields.insert(field) }
                            }
                        } label: {
                            Label("Add Field…", systemImage: "plus")
                        }
                        .accessibilityIdentifier("ar.catalogue.addField")
                    }
                    containerDisclosure(model: model, files: rows, undoManager: undoManager)
                    if rows.count == 1, let row = rows.first {
                        InspectorCollectionRecord(file: row.url, root: model.rootStore.root)
                            .hiddenWithInspector()
                    }
                }
                .padding()
            }
            .disabled(model.catalogueEditSaving)
        }
        .onChange(of: page) { addedFields.removeAll() }
        .onAppear { feed.follow(model, visible: isVisible) }
        .onChange(of: isVisible) { _, visible in feed.follow(model, visible: visible) }
        .modifier(ContainerSetAsideAlert(model: model, window: undoManager.map(ObjectIdentifier.init)))
    }

    private func failure<T>(_ result: Result<T, ItemFacts.Unavailable>) -> ItemFacts.Unavailable? {
        if case .failure(let error) = result { return error }
        return nil
    }

    private func message(_ failure: ItemFacts.Unavailable) -> String {
        switch failure {
        case .legacy: "This folder uses Finder tags."
        case .offline(.pdf): "The PDF is offline."
        case .offline: "Catalogue information is offline."
        case .missing(.companion): "The catalogue companion is missing."
        case .missing(.owner): "The PDF that holds this document’s catalogue fields is missing."
        case .missing: "Catalogue information is missing."
        case .invalid: "Reader couldn’t verify the catalogue information."
        case .ambiguous(.document): "Choose a document in this PDF to see its catalogue fields."
        case .ambiguous: "Reader found more than one possible catalogue match."
        case .newer: "The catalogue companion uses a newer format."
        case .incompleteInventory: "Reader couldn’t check every file in this folder."
        }
    }

    private typealias Document = CatalogueRecord.DocumentFields
    private typealias File = CatalogueRecord.FileFields

    private enum OptionalField: String, CaseIterable {
        case sentWith = "Sent with"
        case publicationDate = "Publication date"
        case kind = "Kind"
        case title = "Title"
        case byline = "Byline"
        case publication = "Publication"
        case sender = "Sender"
        case recipient = "Recipient"
        case sendingPlace = "Sending place"
        case recipientPlace = "Recipient place"
        case itemType = "Item type"
        case colour = "Colour"
        case flagged = "Flagged"
        case ocrPoor = "OCR Poor"

        var isFileField: Bool { self == .colour || self == .flagged || self == .ocrPoor }
    }

    private func isPopulated(_ field: OptionalField, in facts: [ItemFacts]) -> Bool {
        func document<V: Decodable & Sendable>(_ key: KeyPath<Document, CatalogueRecord.Field<V>?>) -> Bool {
            facts.contains { (try? $0.document.get())?.document.fields?[keyPath: key]?.readerValue != nil }
        }
        func file<V: Decodable & Sendable>(_ key: KeyPath<File, CatalogueRecord.Field<V>?>) -> Bool {
            facts.contains { (try? $0.file.get())?.pair.record.fileFields[keyPath: key]?.readerValue != nil }
        }
        return switch field {
        case .sentWith: document(\.sentWith)
        case .publicationDate: document(\.publicationDate)
        case .kind: document(\.documentKind)
        case .title: document(\.title)
        case .byline: document(\.byline)
        case .publication: document(\.publication)
        case .sender: document(\.senders)
        case .recipient: document(\.recipients)
        case .sendingPlace: document(\.sendingPlaces)
        case .recipientPlace: document(\.recipientPlaces)
        case .itemType: document(\.itemType)
        case .colour: file(\.colour)
        case .flagged: file(\.flagged)
        case .ocrPoor: file(\.ocrPoor)
        }
    }

    private func documentSection(_ facts: [ItemFacts], page: Int?, visible: Set<OptionalField>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            entries("Tags", .subjects, \.subjects, facts, page)
            date("Date", .documentDate, \.documentDate, facts, page)
            if facts.count == 1, let enclosure = facts.first?.enclosure {
                switch enclosure {
                case .success(let linked):
                    let name = (linked.owner.pair.occurrence.relativePath as NSString).lastPathComponent
                    let title = linked.document.fields?.title?.readerValue ?? name
                    LabeledContent("Enclosed with", value: title).help(name)
                case .failure(let error):
                    LabeledContent("Enclosed with", value: message(error))
                }
            }
            ForEach(OptionalField.allCases.filter { !$0.isFileField && visible.contains($0) }, id: \.self) { field in
                optionalDocumentField(field, facts, page)
            }
            if facts.count == 1, let fields = ReaderCatalogueFacets.document(facts.first) {
                evidence(for: fields)
            }
        }
    }

    @ViewBuilder private func optionalDocumentField(_ field: OptionalField, _ facts: [ItemFacts], _ page: Int?) -> some View {
        let label = field.rawValue
        switch field {
        case .sentWith: date(label, .sentWith, \.sentWith, facts, page)
        case .publicationDate: date(label, .publicationDate, \.publicationDate, facts, page)
        case .kind: text(label, .documentKind, \.documentKind, facts, page)
        case .title: text(label, .title, \.title, facts, page)
        case .byline: entries(label, .byline, \.byline, facts, page)
        case .publication: text(label, .publication, \.publication, facts, page)
        case .sender: entries(label, .senders, \.senders, facts, page)
        case .recipient: entries(label, .recipients, \.recipients, facts, page)
        case .sendingPlace: entries(label, .sendingPlaces, \.sendingPlaces, facts, page)
        case .recipientPlace: entries(label, .recipientPlaces, \.recipientPlaces, facts, page)
        case .itemType:
            let type = documentValue(\.itemType, facts)
            Menu("Item type — \(type.text { $0.capitalized })") {
                Button("Box") { edit(.itemType, .set(.text("box")), page, facts) }
                Button("Folder") { edit(.itemType, .set(.text("folder")), page, facts) }
                Button("None") { edit(.itemType, .clear, page, facts) }
            }
        case .colour, .flagged, .ocrPoor: EmptyView()
        }
    }

    @ViewBuilder private func evidence(for fields: Document) -> some View {
        let groups = [
            evidenceLines("Date", fields.documentDate), evidenceLines("Sent with", fields.sentWith),
            evidenceLines("Publication date", fields.publicationDate), evidenceLines("Kind", fields.documentKind),
            evidenceLines("Title", fields.title), evidenceLines("Publication", fields.publication),
            evidenceLines("Byline", fields.byline), evidenceLines("Sender", fields.senders),
            evidenceLines("Recipient", fields.recipients), evidenceLines("Sending place", fields.sendingPlaces),
            evidenceLines("Recipient place", fields.recipientPlaces)
        ]
        let lines = groups.flatMap { $0 }
        if !lines.isEmpty {
            DisclosureGroup("Catalogue evidence") {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        .hiddenWithInspector()
                }
            }
        }
    }

    private func evidenceLines<Value: Decodable & Sendable>(_ label: String, _ field: CatalogueRecord.Field<Value>?) -> [String] {
        (field?.evidence ?? []).map { evidence in
            var text = "\(label) · \(evidence.source)"
            if let route = evidence.route, route != evidence.source { text += " · " + route }
            if let quote = evidence.quote, !quote.isEmpty { text += "\n" + quote }
            return text
        }
    }

    private func fileSection(_ facts: [ItemFacts], visible: Set<OptionalField>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let read = fileValue(\.readState, facts)
            Menu("Read state — \(read.text { $0.capitalized })") {
                Button("Read") { fileEdit(.readState, .set(.text("read")), facts) }
                Button("Unread") { fileEdit(.readState, .set(.text("unread")), facts) }
                Button("Neither") { fileEdit(.readState, .clear, facts) }
            }
            let quality = fileValue(\.quality, facts)
            Menu("Quality — \(quality.text { String($0) })") {
                Button("Unrated") { fileEdit(.quality, .clear, facts) }
                ForEach(QualityLevels.all, id: \.self) { quality in
                    Button(String(quality)) { fileEdit(.quality, .set(.rating(quality)), facts) }
                }
            }
            if visible.contains(.colour) {
                let colour = fileValue(\.colour, facts)
                Menu("Colour — \(colour.text { $0.capitalized })") {
                    Button("None") { fileEdit(.colour, .clear, facts) }
                    ForEach(FinderLabel.allCases, id: \.rawValue) { colour in
                        Button(colour.tokenName) { fileEdit(.colour, .set(.text(colour.tokenName.lowercased())), facts) }
                    }
                }
            }
            if visible.contains(.flagged) { flag("Flagged", .flagged, \.flagged, facts) }
            if visible.contains(.ocrPoor) { flag("OCR Poor", .ocrPoor, \.ocrPoor, facts) }
            if fileValue(\.ocrFailed, facts).value == true {
                Label("OCR Failed", systemImage: "exclamationmark.triangle")
            }
        }
    }

    private func text(_ label: String, _ field: CatalogueEdit.DocumentField,
                      _ key: KeyPath<Document, CatalogueRecord.Field<String>?>, _ facts: [ItemFacts], _ page: Int?) -> some View {
        let value = documentValue(key, facts)
        return VStack(alignment: .leading, spacing: 4) {
            CatalogueDraft(label: label, identifier: field.rawValue, initial: value.value ?? "",
                           placeholder: value.placeholder, facts: facts) { value, observed in
                edit(field, value.isEmpty ? .clear : .set(.text(value)), page, observed)
                return nil
            }
            check(field, key, facts, page)
        }
    }

    private func date(_ label: String, _ field: CatalogueEdit.DocumentField,
                      _ key: KeyPath<Document, CatalogueRecord.Field<CatalogueRecord.DateValue>?>,
                      _ facts: [ItemFacts], _ page: Int?) -> some View {
        let value = documentValue(key, facts)
        return VStack(alignment: .leading, spacing: 4) {
            CatalogueDraft(label: label, identifier: field.rawValue, initial: value.value.map { InspectorDateEntry.text($0.date) } ?? "",
                           placeholder: value.placeholder, facts: facts) { string, observed in
                switch InspectorDateEntry.read(string) {
                case .empty:
                    edit(field, .clear, page, observed)
                    return nil
                case .invalid(let hint): return hint
                case .date(_, note: .some): return "Enter a valid day or leave the day out."
                case .date(let date, note: nil):
                    let original = documentValue(key, observed).value
                    if original?.date != date {
                        edit(field, .set(.date(.init(date: date, uncertain: original?.uncertain ?? false))), page, observed)
                    }
                    return nil
                }
            }
            .help("Enter a year, month, day or range, such as 44 BCE, March 1958, or 1775..1783.")
            if let current = value.value {
                Toggle("Uncertain", isOn: Binding(get: { current.uncertain }, set: {
                    edit(field, .set(.date(.init(date: current.date, uncertain: $0))), page, facts)
                }))
                .toggleStyle(.checkbox)
            }
            check(field, key, facts, page)
        }
    }

    private func entries(_ label: String, _ field: CatalogueEdit.DocumentField,
                         _ key: KeyPath<Document, CatalogueRecord.Field<[String]>?>,
                         _ facts: [ItemFacts], _ page: Int?) -> some View {
        let value = documentValue(key, facts)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline)
            let names = value.value ?? []
            ForEach(names.indices, id: \.self) { index in
                CatalogueDraft(label: "\(label) \(index + 1)", identifier: "\(field.rawValue).\(index)",
                               initial: names[index], placeholder: "", facts: facts, showsLabel: false) { string, observed in
                    guard var original = documentValue(key, observed).value, original.indices.contains(index) else {
                        return "This list changed. Review its current values before editing."
                    }
                    if string.isEmpty { original.remove(at: index) }
                    else { original[index] = string }
                    edit(field, original.isEmpty ? .clear : .set(.names(original)), page, observed)
                    return nil
                }
            }
            CatalogueDraft(label: label, identifier: field.rawValue, initial: "",
                           placeholder: value.placeholder.isEmpty ? "Add a value" : value.placeholder,
                           facts: facts, showsLabel: false, clearOnCommit: true, submitOnly: field == .subjects) { string, observed in
                guard !string.isEmpty else { return nil }
                model.updateCatalogueNames(field, paths: paths, physicalPageIndex: page, observed: observed) { names in
                    if field == .subjects, names.contains(where: { isSameTag($0, string) }) { return names }
                    return names + [string]
                }
                return nil
            }
            if field != .subjects { check(field, key, facts, page) }
        }
    }

    @ViewBuilder private func check<V: Decodable & Sendable>(_ field: CatalogueEdit.DocumentField,
                          _ key: KeyPath<Document, CatalogueRecord.Field<V>?>, _ facts: [ItemFacts], _ page: Int?) -> some View {
        let values = facts.compactMap { (try? $0.document.get())?.document.fields?[keyPath: key] }
        let populated = values.filter { $0.readerValue != nil }
        if !populated.isEmpty {
            let checked = populated.allSatisfy(\.isChecked)
            HStack(spacing: 8) {
                Toggle("Checked", isOn: Binding(get: { checked }, set: { edit(field, .check($0), page, facts) }))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("ar.catalogue.check.\(field.rawValue)")
                if let status = Self.itemFieldStatus(for: field, values: populated) {
                    Spacer(minLength: 4)
                    FieldStatusBadge(status)
                        .accessibilityIdentifier("ar.catalogue.status.\(field.rawValue)")
                }
            }
        }
    }

    static func itemFieldStatus<V: Decodable & Sendable>(
        for field: CatalogueEdit.DocumentField,
        values: [CatalogueRecord.Field<V>]
    ) -> FieldStatus? {
        let checkable: CheckableField? = switch field {
        case .documentKind: .documentKind
        case .title: .title
        case .byline: .byline
        case .publication: .publication
        case .publicationDate: .publicationDate
        case .recipientPlaces: .recipientPlace
        default: nil
        }
        guard let checkable, !values.isEmpty else { return nil }
        let statuses = values.compactMap { FieldStatusPolicy.catalogueItemField(checkable, record: $0) }
        guard let first = statuses.first else { return nil }
        if statuses.allSatisfy({ $0.level == first.level }) { return first }
        if let lower = statuses.first(where: { $0.level == .lowerConfidence }) { return lower }
        if let unchecked = statuses.first(where: { $0.level == .unchecked }) { return unchecked }
        return first
    }

    private func flag(_ label: String, _ field: CatalogueEdit.FileField,
                      _ key: KeyPath<File, CatalogueRecord.Field<Bool>?>, _ facts: [ItemFacts]) -> some View {
        let value = fileValue(key, facts)
        return Toggle(value.value == nil ? "\(label) — \(value.placeholder)" : label,
                      isOn: Binding(get: { value.value == true },
                                    set: { fileEdit(field, .set(.flag($0)), facts) }))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("ar.catalogue.\(field.rawValue)")
    }

    private func edit(_ field: CatalogueEdit.DocumentField, _ change: CatalogueEdit.Change,
                      _ page: Int?, _ observed: [ItemFacts]) {
        model.applyCatalogueDocumentField(field, change, paths: paths, physicalPageIndex: page, observed: observed)
    }

    private func fileEdit(_ field: CatalogueEdit.FileField, _ change: CatalogueEdit.Change, _ observed: [ItemFacts]) {
        model.applyCatalogueFileField(field, change, paths: paths, observed: observed)
    }

    private func documentValue<V: Equatable & Decodable & Sendable>(_ key: KeyPath<Document, CatalogueRecord.Field<V>?>,
                                  _ facts: [ItemFacts]) -> SharedCatalogueValue<V> {
        SharedCatalogueValue(facts.map { fact in
            guard let fields = (try? fact.document.get())?.document.fields else { return .unavailable }
            return .init(fields[keyPath: key])
        })
    }

    private func fileValue<V: Equatable & Decodable & Sendable>(_ key: KeyPath<File, CatalogueRecord.Field<V>?>,
                              _ facts: [ItemFacts]) -> SharedCatalogueValue<V> {
        SharedCatalogueValue(facts.map { fact in
            guard let fields = (try? fact.file.get())?.pair.record.fileFields else { return .unavailable }
            return .init(fields[keyPath: key])
        })
    }
}

private enum SharedCatalogueValue<V: Equatable & Decodable & Sendable>: Equatable {
    case value(V), cleared, unassessed, unavailable, mixed

    init(_ field: CatalogueRecord.Field<V>?) {
        guard let field else { self = .unassessed; return }
        switch field.current {
        case .value(let value): self = .value(value)
        case .cleared: self = .cleared
        }
    }

    init(_ values: [Self]) {
        guard let first = values.first else { self = .unavailable; return }
        self = values.allSatisfy { $0 == first } ? first : .mixed
    }

    var value: V? {
        if case .value(let value) = self { return value }
        return nil
    }

    var placeholder: String {
        switch self {
        case .value: ""
        case .cleared: "Cleared"
        case .unassessed: "Unassessed"
        case .unavailable: "Unavailable"
        case .mixed: "Mixed"
        }
    }

    func text(_ format: (V) -> String) -> String { value.map(format) ?? placeholder }
}

private struct CatalogueDraft: View {
    let label: String
    let identifier: String
    let initial: String
    let placeholder: String
    let facts: [ItemFacts]
    var showsLabel = true
    var clearOnCommit = false
    var submitOnly = false
    let apply: (String, [ItemFacts]) -> String?

    @State private var draft = ""
    @State private var observed: [ItemFacts]?
    @State private var edited = false
    @State private var hint: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsLabel { Text(label).font(.subheadline) }
            TextField(label, text: Binding(get: { draft }, set: { draft = $0; edited = true }),
                      prompt: Text(placeholder))
                .accessibilityIdentifier("ar.catalogue.\(identifier)")
                .focused($focused)
                .onSubmit(commit)
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { draft = initial }
        .onChange(of: initial) { _, value in
            if !focused, !edited { draft = value }
        }
        .onChange(of: focused) { _, focused in
            if focused {
                if !edited { observed = facts }
            } else if !submitOnly {
                commit()
            }
        }
    }

    private func commit() {
        guard edited else { return }
        hint = apply(draft, observed ?? facts)
        if hint == nil {
            edited = false
            observed = nil
            if clearOnCommit { draft = "" }
        }
    }
}
