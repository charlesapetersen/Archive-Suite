import ArchiveCore
import AppKit
import SwiftUI

/// An app adapter prepares a concrete list of targets, then commits that frozen proposal.
@MainActor
public struct ManualReviewPreview: Identifiable {
    public let id = UUID()
    public let title: String
    public let rows: [String]
    public let warnings: [String]
    public let confirm: () async throws -> [String]

    public init(title: String, rows: [String], warnings: [String] = [],
                confirm: @escaping () async throws -> [String]) {
        self.title = title
        self.rows = rows
        self.warnings = warnings
        self.confirm = confirm
    }
}

@MainActor
public struct ManualReviewEditor: View {
    public typealias Prepare = @MainActor (ManualReviewDraft, Set<UUID>) async throws -> ManualReviewPreview?
    public typealias Read = @MainActor (ManualReviewDraft, ManualReviewDraft.Page) async throws -> String
    @State private var draft: ManualReviewDraft
    private let store: ManualReviewStore
    private let root: URL
    private let metadata: Prepare?
    private let export: Prepare
    private let read: Read?
    private let close: () -> Void
    @State private var error: String?
    @State private var preview: ManualReviewPreview?
    @State private var results: [String] = []
    @State private var busy = false
    @State private var selected: Set<UUID> = []
    @State private var bulkText = ""
    @State private var marker: Marker?
    @State private var correction: Correction?
    @State private var reading: [ReadingKey: String] = [:]

    private struct Marker: Identifiable {
        let id = UUID()
        let page: UUID
        let isBox: Bool
        var name = ""
    }

    private struct Correction: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let first: ManualReviewDraft.Command
        let firstTitle: String
        let second: ManualReviewDraft.Command?
        let secondTitle: String?
    }

    private struct ReadingKey: Hashable {
        let page: UUID
        let rotation: Int
        init(_ page: ManualReviewDraft.Page) {
            self.page = page.id
            rotation = page.rotation
        }
    }

    public init(draft: ManualReviewDraft, store: ManualReviewStore, root: URL, metadata: Prepare? = nil,
                export: @escaping Prepare, read: Read? = nil, close: @escaping () -> Void) {
        _draft = State(initialValue: draft)
        self.store = store
        self.root = root
        self.metadata = metadata
        self.export = export
        self.read = read
        self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(URL(fileURLWithPath: draft.rootPath).lastPathComponent).font(.headline)
                Spacer()
                Button("Undo") { update { $0.undo() } }.disabled(!draft.canUndo || busy)
                Button("Redo") { update { $0.redo() } }.disabled(!draft.canRedo || busy)
                Button("Close", action: close).keyboardShortcut(.cancelAction).disabled(busy)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .accessibilityIdentifier("manualReview.error")
            }
            if !draft.skippedInputs.isEmpty {
                DisclosureGroup("Unavailable inputs (\(draft.skippedInputs.count))") {
                    ScrollView { Text(draft.skippedInputs.joined(separator: "\n")).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 85)
                }
            }
            filmstrip
            Divider()
            HSplitView {
                pagePane.frame(minWidth: 270, idealWidth: 500)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let card = draft.state.card { fields(card) } else { outline }
                    }
                    .padding(8)
                }
                .frame(minWidth: 310, idealWidth: 350)
            }
            .disabled(busy)
            Divider()
            if !results.isEmpty {
                DisclosureGroup("Save results (\(results.count))", isExpanded: .constant(true)) {
                    ScrollView { Text(results.joined(separator: "\n")).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 75)
                }
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(selectionSummary).foregroundStyle(.secondary)
                Spacer()
                if let metadata {
                    Button("Save Changes to Existing Files…") { prepare(metadata) }.disabled(!canPrepare)
                }
                Button("Export Reviewed Copies…") { prepare(export) }.disabled(!canPrepare)
            }
        }
        .padding()
        .frame(minWidth: 810, idealWidth: 1000, minHeight: 580, idealHeight: 740)
        .accessibilityIdentifier("manualReview.editor")
        .sheet(item: $marker) { proposed in markerSheet(proposed) }
        .sheet(item: $correction) { proposed in correctionSheet(proposed) }
        .sheet(item: $preview) { proposed in previewSheet(proposed) }
    }

    private var sourceByID: [UUID: ManualReviewSource] {
        Dictionary(uniqueKeysWithValues: draft.sources.map { ($0.id, $0) })
    }

    private var current: ManualReviewDraft.Page? {
        draft.state.pages.first { $0.id == draft.state.cursor }
    }

    private var ready: Set<UUID> {
        Set(draft.state.orderedDocuments.filter(\.finished).map(\.id))
    }

    private var targets: Set<UUID> { selected.isEmpty ? ready : selected.intersection(ready) }
    private var canPrepare: Bool { !targets.isEmpty && draft.state.card == nil && !busy }
    private var selectionSummary: String {
        selected.isEmpty ? "\(targets.count) finished documents" : "\(targets.count) selected documents"
    }

    private var filmstrip: some View {
        let sources = sourceByID
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(Array(draft.state.pages.enumerated()), id: \.element.id) { number, page in
                    if let source = sources[page.sourceID] {
                        let picked = page.id == draft.state.cursor
                        Button {
                            update { $0.select(page.id) }
                        } label: {
                            VStack(spacing: 3) {
                                ReviewPageImage(page: page, source: source, root: root, kind: draft.kind, size: 100)
                                    .frame(width: 94, height: 72)
                                Text("\(number + 1) · \(source.relativePath.split(separator: "/").last ?? "")")
                                    .lineLimit(1)
                                Text(disposition(page)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 107)
                            .padding(3)
                            .background(picked ? Color.accentColor.opacity(0.20) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("manualReview.page.\(number + 1)")
                    }
                }
            }
            .frame(height: 113)
        }
        .disabled(busy)
    }

    @ViewBuilder private var pagePane: some View {
        if let page = current, let source = sourceByID[page.sourceID] {
            let container = draft.state.container(at: page.id)
            VStack(alignment: .leading, spacing: 6) {
                Text(source.relativePath).lineLimit(2).textSelection(.enabled)
                if container.box != nil || container.folder != nil {
                    Text([container.box, container.folder].compactMap { $0 }.joined(separator: " / "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ReviewPageImage(page: page, source: source, root: root, kind: draft.kind, size: 1100,
                                reading: reading[ReadingKey(page)], showText: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let read {
                    Button("Read with Apple Vision") {
                        let snapshot = draft
                        run {
                            let text = try await read(snapshot, page)
                            reading[ReadingKey(page)] = text
                        }
                    }
                    .disabled(busy)
                }
                if draft.state.card == nil {
                    HStack {
                        Button("Rotate") { apply(.rotate(page.id)) }
                        Button("Move Earlier") { reorder(page, earlier: true) }
                            .disabled(draft.state.pages.first?.id == page.id)
                        Button("Move Later") { reorder(page, earlier: false) }
                            .disabled(draft.state.pages.last?.id == page.id)
                    }
                }
            }
            .padding(8)
        } else {
            ContentUnavailableView("No pages", systemImage: "doc")
        }
    }

    private var outline: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let page = current { grouping(page) }
            if draft.state.activeDocument != nil {
                Button("End Document & Tag") { apply(.endDocument) }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("manualReview.end")
            }
            Divider()
            Text("Documents").font(.headline)
            ForEach(draft.state.orderedDocuments) { document in
                let pages = draft.state.pages(in: document.id)
                HStack {
                    Toggle(isOn: Binding(get: { selected.contains(document.id) }, set: {
                        if $0 { selected.insert(document.id) } else { selected.remove(document.id) }
                    })) { Text(documentLabel(document)) }
                    .disabled(!document.finished)
                    Spacer()
                    Text("\(pages.count)").foregroundStyle(.secondary)
                    Button("Edit") {
                        if let first = pages.first { update { $0.select(first.id) } }
                        apply(.reopen(document.id))
                    }
                    .disabled(draft.state.activeDocument != nil)
                }
            }
            if !selected.intersection(ready).isEmpty {
                let selection = selected.intersection(ready)
                Divider()
                Text("Subjects for \(selection.count) selected documents").font(.headline)
                let tags = draft.state.orderedDocuments.filter { selection.contains($0.id) }
                    .map { Set($0.fields.addedSubjects.map(tagKey)) }
                if let first = tags.first, tags.dropFirst().contains(where: { $0 != first }) {
                    Text("The draft has mixed subject changes.").font(.caption).foregroundStyle(.secondary)
                }
                TextField("Subject", text: $bulkText)
                HStack {
                    Button("Add to Selected") { bulk(add: true) }
                    Button("Remove from Selected") { bulk(add: false) }
                }
                .disabled(bulkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder private func grouping(_ page: ManualReviewDraft.Page) -> some View {
        switch page.disposition {
        case .unreviewed:
            if draft.state.activeDocument == nil {
                Button("Start Document") { apply(.start(page.id)) }
                    .accessibilityIdentifier("manualReview.start")
                HStack {
                    Button("Box Label…") { marker = Marker(page: page.id, isBox: true) }
                    Button("Folder Label…") { marker = Marker(page: page.id, isBox: false) }
                }
            } else {
                Button("Continue Document") { apply(.continueDocument(page.id)) }
                    .accessibilityIdentifier("manualReview.continue")
            }
            Button("Skip Page") { apply(.skip(page.id)) }
        case .skipped:
            Button("Restore Page") { apply(.restore(page.id)) }
            moveMenu(page, except: nil)
        case .box(let name), .folder(let name):
            Button("Edit Label…") {
                let isBox: Bool
                if case .box = page.disposition { isBox = true } else { isBox = false }
                marker = Marker(page: page.id, isBox: isBox, name: name)
            }
            Button("Remove Label") { apply(.restore(page.id)) }
        case .document(let id):
            if draft.state.activeDocument == nil {
                moveMenu(page, except: id)
                let pages = draft.state.pages(in: id)
                if pages.first?.id != page.id {
                    Button("Split Before This Page…") {
                        let title = label(id)
                        correction = Correction(title: "Split \(title)",
                            message: "The selected page starts the second document. Choose which part keeps the fields.",
                            first: .split(page.id, retainFieldsInNewDocument: false), firstTitle: "Keep with First Part",
                            second: .split(page.id, retainFieldsInNewDocument: true), secondTitle: "Keep with Second Part")
                    }
                }
                let documents = draft.state.orderedDocuments
                if let index = documents.firstIndex(where: { $0.id == id }), index + 1 < documents.count,
                   let last = pages.last, let nextPage = draft.state.pages.firstIndex(where: { $0.id == last.id }),
                   draft.state.pages.dropFirst(nextPage + 1).first(where: { $0.disposition != .skipped })?.disposition
                    == .document(documents[index + 1].id) {
                    let next = documents[index + 1].id
                    Button("Join with Following Document…") {
                        correction = Correction(title: "Join \(label(id)) and \(label(next))",
                            message: "Choose which document’s dates, subjects and other fields the joined document keeps.",
                            first: .join(id, next, retainingFieldsFrom: id), firstTitle: "Keep First Document’s Fields",
                            second: .join(id, next, retainingFieldsFrom: next), secondTitle: "Keep Second Document’s Fields")
                    }
                }
            }
        }
    }

    private func fields(_ card: ManualReviewDraft.Card) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Document Fields").font(.headline)
            ForEach(ManualReviewDraft.Field.allCases, id: \.self) { field in
                let date = [.date, .sentWith, .publicationDate].contains(field)
                TextField(fieldTitle(field), text: Binding(
                    get: { draft.state.card?.dateText[field] ?? draft.state.card?.fields.entries[field]?.value ?? "" },
                    set: { text in update { next in next.editCard {
                        if date { $0.dateText[field] = text }
                        else { $0.fields.entries[field] = .init(value: text, evidencePage: $0.evidencePage) }
                    } } }
                )).accessibilityIdentifier("manualReview.field.\(field.rawValue)")
            }
            Toggle("Date uncertain", isOn: Binding(
                get: { draft.state.card?.fields.uncertain ?? false },
                set: { value in update { $0.editCard { $0.fields.uncertain = value } } }
            ))
            if !card.fields.addedSubjects.isEmpty {
                ForEach(card.fields.addedSubjects, id: \.self) { subject in
                    HStack {
                        Text(subject)
                        Spacer()
                        Button("Remove \(subject)", systemImage: "xmark.circle") {
                            update { try $0.editCard { try $0.fields.subject(subject, add: false) } }
                        }.labelStyle(.iconOnly)
                    }
                }
            }
            SubjectEntryField(draft: Binding(
                get: { draft.state.card?.pendingSubject ?? "" },
                set: { text in update { $0.editCard { $0.pendingSubject = text } } }
            ), placeholder: "Subject", identifier: "manualReview.subject",
               suggestions: { Array(Set(draft.state.orderedDocuments.flatMap { $0.fields.addedSubjects })).sorted() },
               onAdd: { subject in
                   update { next in
                       try next.editCard { try $0.fields.subject(subject, add: true) }
                   }
                   if error != nil { update(keepError: true) { $0.editCard { $0.pendingSubject = subject } } }
               })
            HStack {
                Button("Discard Card Edits") { apply(.dismissCard) }
                Spacer()
                Button("Save Document & Continue") { apply(.saveCard) }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("manualReview.saveCard")
            }
        }
    }

    private func fieldTitle(_ field: ManualReviewDraft.Field) -> String {
        switch field {
        case .title: "Title"
        case .date: "Date"
        case .sentWith: "Sent with"
        case .publicationDate: "Publication date"
        case .author: "Author"
        case .recipient: "Recipient"
        case .documentType: "Document type"
        case .notes: "Notes"
        }
    }

    private func label(_ id: UUID) -> String {
        draft.state.documents[id].map(documentLabel) ?? "document"
    }

    private func documentLabel(_ document: ManualReviewDraft.Document) -> String {
        let title = document.fields.entries[.title]?.value ?? ""
        if !title.isEmpty { return title }
        let first = draft.state.pages(in: document.id).first
        return first.flatMap { sourceByID[$0.sourceID]?.relativePath.split(separator: "/").last.map(String.init) }
            ?? "Document"
    }

    private func disposition(_ page: ManualReviewDraft.Page) -> String {
        switch page.disposition {
        case .unreviewed: "To review"
        case .document(let id): label(id)
        case .box(let name), .folder(let name): name
        case .skipped: "Skipped"
        }
    }

    private func moveMenu(_ page: ManualReviewDraft.Page, except: UUID?) -> some View {
        Menu("Move Page to Document") {
            ForEach(draft.state.orderedDocuments.filter { $0.id != except }) { document in
                Button(documentLabel(document)) {
                    correction = Correction(title: "Move Page",
                        message: "Move this page from \(disposition(page)) to the end of \(documentLabel(document))?",
                        first: .moveToDocument(page.id, document: document.id), firstTitle: "Move Page",
                        second: nil, secondTitle: nil)
                }
            }
        }
        .disabled(draft.state.orderedDocuments.allSatisfy { $0.id == except })
    }

    private func markerSheet(_ proposed: Marker) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(proposed.isBox ? "Box Label" : "Folder Label").font(.headline)
            TextField("Label", text: Binding(get: { marker?.name ?? "" }, set: { marker?.name = $0 }))
            HStack {
                Button("Cancel") { marker = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save Label") {
                    let name = marker?.name ?? ""
                    apply(.marker(proposed.page, isBox: proposed.isBox, name: name))
                    if error == nil { marker = nil }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(marker?.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false)
            }
        }.padding().frame(width: 420)
    }

    private func correctionSheet(_ proposed: Correction) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(proposed.title).font(.headline)
            Text(proposed.message)
            HStack {
                Button("Cancel") { correction = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(proposed.firstTitle) { correction = nil; apply(proposed.first) }
                if let second = proposed.second, let title = proposed.secondTitle {
                    Button(title) { correction = nil; apply(second) }
                }
            }
        }.padding().frame(minWidth: 440)
    }

    private func previewSheet(_ proposed: ManualReviewPreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(proposed.title).font(.headline)
            if let error { Text(error).foregroundStyle(.red) }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(proposed.rows.enumerated()), id: \.offset) { _, row in Text(row).textSelection(.enabled) }
                    ForEach(Array(proposed.warnings.enumerated()), id: \.offset) { _, warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 160, idealHeight: 260, maxHeight: 480)
            HStack {
                Button("Cancel") { preview = nil }.keyboardShortcut(.cancelAction).disabled(busy)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Confirm") {
                    run {
                        results = try await proposed.confirm()
                        preview = nil
                    }
                }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        }.padding().frame(width: 640).interactiveDismissDisabled(busy)
    }

    private func reorder(_ page: ManualReviewDraft.Page, earlier: Bool) {
        guard let index = draft.state.pages.firstIndex(where: { $0.id == page.id }) else { return }
        let other = index + (earlier ? -1 : 1)
        guard draft.state.pages.indices.contains(other) else { return }
        let adjacent = draft.state.pages[other].id
        apply(earlier ? .reorder(page.id, before: adjacent) : .reorder(adjacent, before: page.id))
    }

    private func bulk(add: Bool) {
        apply(.subjects(selected.intersection(ready), text: bulkText, add: add))
        if error == nil { bulkText = "" }
    }

    private func apply(_ command: ManualReviewDraft.Command) { update { try $0.apply(command) } }

    private func update(keepError: Bool = false, _ edit: (inout ManualReviewDraft) throws -> Void) {
        var next = draft
        do {
            try edit(&next)
            if next.revision != draft.revision {
                try store.save(next, replacing: draft.revision)
                draft = next
                selected.formIntersection(ready)
            }
            if !keepError { error = nil }
        } catch { self.error = error.localizedDescription }
    }

    private func prepare(_ action: @escaping Prepare) {
        let snapshot = draft
        let ids = targets
        run {
            let proposal = try await action(snapshot, ids)
            if proposal != nil {
                preview = proposal
            }
        }
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        error = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await body() } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ReviewPageImage: View {
    let page: ManualReviewDraft.Page
    let source: ManualReviewSource
    let root: URL
    let kind: ManualReviewDraft.Kind
    let size: Int
    var reading: String? = nil
    var showText = false
    @State private var display: ManualReviewPageDisplay?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 5) {
            if let display {
                GeometryReader { geometry in
                    let turned = page.rotation % 180 != 0
                    Image(decorative: display.image, scale: 1, orientation: .up)
                        .resizable().scaledToFit()
                        .frame(width: turned ? geometry.size.height : geometry.size.width,
                               height: turned ? geometry.size.width : geometry.size.height)
                        .rotationEffect(.degrees(Double(page.rotation)))
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }.accessibilityIdentifier("manualReview.image")
                if showText, let text = reading ?? display.text, !text.isEmpty {
                    ScrollView {
                        Text(text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }.frame(minHeight: 50, idealHeight: 95, maxHeight: 130)
                }
            } else if let failure {
                if showText { Text(failure).foregroundStyle(.secondary) }
                else { Image(systemName: "exclamationmark.triangle") }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: page.id) {
            display = nil
            failure = nil
            let task = Task.detached(priority: .utility) { [page, source, root, kind, size] in
                try ManualReviewPageDisplay.load(page: page, source: source, root: root, kind: kind, maxPixels: size)
            }
            do {
                let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                if !Task.isCancelled { display = value }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}
