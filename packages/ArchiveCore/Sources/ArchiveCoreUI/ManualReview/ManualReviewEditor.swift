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
    private let labels: Prepare?
    private let recover: Prepare?
    private let refresh: Prepare?
    private let export: Prepare
    private let read: Read?
    private let sourceDetails: ((ManualReviewDraft, ManualReviewDraft.Page) -> [String])?
    private let archivedRotation: ((ManualReviewDraft, ManualReviewDraft.Page) -> Int)?
    private let keyboardNavigation: Bool
    private let close: () -> Void
    @State private var error: String?
    @State private var saveError: String?
    @State private var reloading = false
    @State private var preview: ManualReviewPreview?
    @State private var results: [String] = []
    @State private var busy = false
    @State private var activeTask: Task<Void, Never>?
    @State private var saver: ManualReviewSaveCoordinator
    @State private var selected: Set<UUID> = []
    @State private var bulkText = ""
    @State private var marker: Marker?
    @State private var correction: Correction?
    @State private var reading: [ReadingKey: String] = [:]
    @State private var showsPageFilter = false
    @State private var pageQuery = ""
    @State private var pagePreview: ManualReviewDraft.Page?
    @State private var pageFilterFocused = false
    @FocusState private var filmstripFocused: Bool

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
                labels: Prepare? = nil, export: @escaping Prepare, recover: Prepare? = nil, read: Read? = nil,
                refresh: Prepare? = nil, sourceDetails: ((ManualReviewDraft, ManualReviewDraft.Page) -> [String])? = nil,
                archivedRotation: ((ManualReviewDraft, ManualReviewDraft.Page) -> Int)? = nil,
                keyboardNavigation: Bool = false, close: @escaping () -> Void) {
        _draft = State(initialValue: draft)
        _saver = State(initialValue: ManualReviewSaveCoordinator(store: store, persistedRevision: draft.revision,
                                                                 debounce: Self.saveDebounce))
        self.store = store
        self.root = root
        self.metadata = metadata
        self.labels = labels
        self.recover = recover
        self.refresh = refresh
        self.export = export
        self.read = read
        self.sourceDetails = sourceDetails
        self.archivedRotation = archivedRotation
        self.keyboardNavigation = keyboardNavigation
        self.close = close
    }

#if DEBUG
    /// A UI test widens the debounce (`-ManualReviewSaveDebounceSeconds`) so an edit is reliably still unsaved
    /// when the test quits.
    private static var saveDebounce: Duration {
        let seconds = UserDefaults.standard.double(forKey: "ManualReviewSaveDebounceSeconds")
        return seconds > 0 ? .milliseconds(Int(seconds * 1000)) : .milliseconds(250)
    }
#else
    private static let saveDebounce = Duration.milliseconds(250)
#endif

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(URL(fileURLWithPath: draft.rootPath).lastPathComponent).font(.headline)
                Spacer()
                Button("Undo") { update { $0.undo() } }.disabled(!draft.canUndo || busy)
                Button("Redo") { update { $0.redo() } }.disabled(!draft.canRedo || busy)
                if let refresh {
                    Button("Review Updated Fields…") { prepare(refresh) }.disabled(busy || draft.state.card != nil)
                }
                if busy {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { cancelActiveTask() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("manualReview.cancel")
                }
                Button("Close") { closeAfterFlush() }
                    .keyboardShortcut(busy || keyboardNavigation ? nil : .cancelAction)
                    .disabled(busy)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .accessibilityIdentifier("manualReview.error")
            }
            if let saveError {
                // Kept until dismissed: the next keystroke must not hide that an earlier edit was not saved.
                HStack {
                    Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        .accessibilityIdentifier("manualReview.saveError")
                    Button("Dismiss") { self.saveError = nil }
                }
            }
            if !draft.skippedInputs.isEmpty {
                DisclosureGroup("Unavailable inputs (\(draft.skippedInputs.count))") {
                    ScrollView { Text(draft.skippedInputs.joined(separator: "\n")).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 85)
                }
            }
            if showsPageFilter {
                NavigationFilter("Filter Review Pages", query: $pageQuery, focus: $pageFilterFocused,
                                 resume: focusFilmstrip, close: closePageFilter)
            }
            filmstrip
            Divider()
            HSplitView {
                pagePane.frame(minWidth: 270, idealWidth: 500)
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let card = draft.state.card { fields(card) } else { outline }
                        }
                        .padding(8)
                    }
                    if draft.state.card != nil {
                        Divider()
                        cardActions.padding(8)
                    }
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
                if let labels, draft.state.pages.contains(where: {
                    switch $0.disposition { case .box, .folder: true; default: false }
                }) {
                    Button("Save Existing Container Labels…") { prepare(labels) }
                        .disabled(busy || draft.state.card != nil)
                }
                if let metadata {
                    Button("Save Changes to Existing Files…") { prepare(metadata) }.disabled(!canPrepare)
                }
                if let recover {
                    Button("Recover Prior Export…") { prepare(recover) }.disabled(busy || draft.state.card != nil)
                }
                Button("Export Reviewed Copies…") { prepare(export) }.disabled(!canPrepare)
            }
        }
        .padding()
        .frame(minWidth: 810, idealWidth: 1000, minHeight: 580, idealHeight: 740)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manualReview.editor")
        .windowNavigation(keyboardNavigation && !busy ? navigation : [:], contentFocused: filmstripFocused,
                          filterFocused: pageFilterFocused)
        .sheet(item: $pagePreview, onDismiss: focusFilmstrip) { page in
            if let source = sourceByID[page.sourceID] {
                VStack {
                    Text(source.relativePath).font(.headline)
                    ReviewPageImage(page: page, source: source, root: root, kind: draft.kind, size: 1500,
                                    baseRotation: archivedRotation?(draft, page) ?? 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Button("Done") { pagePreview = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .padding()
                .frame(minWidth: 640, minHeight: 540)
            }
        }
        .sheet(item: $marker) { proposed in markerSheet(proposed) }
        .sheet(item: $correction) { proposed in correctionSheet(proposed) }
        .sheet(item: $preview) { proposed in previewSheet(proposed) }
        .onDisappear {
            // A title-bar close or a quit skips the Close button's flush. The view is gone, so a failure is told
            // in an alert rather than to it (S-094).
            let coordinator = saver
            Task { @MainActor in
                do { try await coordinator.flush() } catch { ManualReviewQuit.alertUnsaved(error) }
            }
        }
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

    private var visiblePages: [ManualReviewDraft.Page] {
        let query = pageQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return draft.state.pages }
        let sources = sourceByID
        return draft.state.pages.filter {
            sources[$0.sourceID]?.relativePath.localizedStandardContains(query) == true
        }
    }

    private var navigation: WindowNavigation.Actions {
        var actions: WindowNavigation.Actions = [
            .find: {
                filmstripFocused = false
                showsPageFilter = true
                pageFilterFocused = true
            },
        ]
        if let prior = adjacentPage(-1) { actions[.previousItem] = { navigate(to: prior) } }
        if let next = adjacentPage(1) { actions[.nextItem] = { navigate(to: next) } }
        if let page = current, sourceByID[page.sourceID] != nil, visiblePages.contains(where: { $0.id == page.id }) {
            actions[.preview] = { pagePreview = page }
        }
        if showsPageFilter { actions[.escape] = closePageFilter }
        else if !filmstripFocused { actions[.escape] = focusFilmstrip }
        return actions
    }

    private func adjacentPage(_ direction: Int) -> UUID? {
        let pages = visiblePages.filter { page in
            draft.state.card.map { page.disposition == .document($0.documentID) } ?? true
        }
        guard let index = pages.firstIndex(where: { $0.id == draft.state.cursor }) else {
            return (direction > 0 ? pages.first : pages.last)?.id
        }
        let next = index + direction
        return pages.indices.contains(next) ? pages[next].id : nil
    }

    private func navigate(to page: UUID) {
        focusFilmstrip()
        update { $0.select(page) }
    }

    private func focusFilmstrip() {
        pageFilterFocused = false
        filmstripFocused = true
    }

    private func closePageFilter() {
        // Escape belongs to a field editor elsewhere in the review, including a card's text fields.
        if !pageFilterFocused, NSApp.keyWindow?.firstResponder is NSTextView { return }
        showsPageFilter = false
        pageQuery = ""
        focusFilmstrip()
    }

    private var filmstrip: some View {
        let sources = sourceByID
        let visible = Set(visiblePages.map(\.id))
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    if visible.isEmpty { Text("No matching pages").foregroundStyle(.secondary).padding() }
                    ForEach(Array(draft.state.pages.enumerated()), id: \.element.id) { number, page in
                        if visible.contains(page.id), let source = sources[page.sourceID] {
                            let picked = page.id == draft.state.cursor
                            Button {
                                if keyboardNavigation { navigate(to: page.id) }
                                else { update { $0.select(page.id) } }
                            } label: {
                                VStack(spacing: 3) {
                                    ReviewPageImage(page: page, source: source, root: root, kind: draft.kind, size: 100,
                                                    baseRotation: archivedRotation?(draft, page) ?? 0)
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
                            .accessibilityAddTraits(picked ? .isSelected : [])
                            .id(page.id)
                        }
                    }
                }
                .frame(height: 113)
            }
            .focusable(keyboardNavigation)
            .focused($filmstripFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard keyboardNavigation, filmstripFocused, press.modifiers.isEmpty,
                      let page = adjacentPage(press.key == .leftArrow ? -1 : 1) else { return .ignored }
                navigate(to: page)
                return .handled
            }
            .onChange(of: draft.state.cursor, initial: true) { _, cursor in
                if let cursor { proxy.scrollTo(cursor, anchor: .center) }
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private var pagePane: some View {
        if let page = current, let source = sourceByID[page.sourceID] {
            let container = draft.state.container(at: page.id)
            VStack(alignment: .leading, spacing: 6) {
                Text(source.relativePath).lineLimit(2).textSelection(.enabled)
                if let details = sourceDetails?(draft, page), !details.isEmpty {
                    Text(details.joined(separator: " · ")).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Existing fields. " + details.joined(separator: ". "))
                }
                if container.box != nil || container.folder != nil {
                    Text([container.box, container.folder].compactMap { $0 }.joined(separator: " / "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ReviewPageImage(page: page, source: source, root: root, kind: draft.kind, size: 1100,
                                baseRotation: archivedRotation?(draft, page) ?? 0, reading: reading[ReadingKey(page)], showText: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let read {
                    Button("Read with Apple Vision") {
                        let snapshot = draft
                        run {
                            let text = try await read(snapshot, page)
                            try Task.checkCancellation()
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
                let pages = draft.state.pages(in: id)
                if pages.count > 1 { moveMenu(page, except: id) }
                Button("Skip This Page…") {
                    correction = Correction(title: "Skip Page",
                        message: pages.count == 1
                            ? "This is the only page in \(label(id)). Skipping it removes the document from this draft. Undo brings it back."
                            : "Remove this page from \(label(id)). Undo brings it back.",
                        first: .skip(page.id), firstTitle: "Skip Page", second: nil, secondTitle: nil)
                }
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
                            message: "Fields that agree or appear in only one document are kept. Choose which document supplies any conflicting values.",
                            first: .join(id, next, retainingFieldsFrom: id), firstTitle: "Prefer First Document",
                            second: .join(id, next, retainingFieldsFrom: next), secondTitle: "Prefer Second Document")
                    }
                }
            }
        }
    }

    private func fields(_ card: ManualReviewDraft.Card) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Document Fields").font(.headline)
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
            ), placeholder: "Subject", identifier: "manualReview.subject", restoresDraft: true,
               suggestions: { Array(Set(draft.state.orderedDocuments.flatMap { $0.fields.addedSubjects })).sorted() },
               onAdd: { subject in
                   update { next in
                       try next.editCard { try $0.fields.subject(subject, add: true) }
                   }
                   if error != nil { update(keepError: true) { $0.editCard { $0.pendingSubject = subject } } }
               })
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
        }
    }

    private var cardActions: some View {
        HStack {
            Button("Discard Card Edits") { apply(.dismissCard) }
            Spacer()
            Button("Save Document & Continue") { apply(.saveCard) }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("manualReview.saveCard")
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
                Button("Cancel") {
                    if busy {
                        cancelActiveTask()
                    } else {
                        preview = nil
                    }
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("manualReview.preview.cancel")
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Confirm") {
                    run {
                        try await flushSaves()
                        results = try await proposed.confirm()
                        let latest = try store.open(draft.id)
                        await saver.syncPersistedRevision(latest.revision)
                        if latest.revision != draft.revision { draft = latest }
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
        // An edit made while a stale draft is being replaced would be built on the superseded state.
        guard !reloading else { return }
        var next = draft
        do {
            try edit(&next)
            if next.revision != draft.revision {
                draft = next
                selected.formIntersection(ready)
                let coordinator = saver
                Task {
                    await coordinator.enqueue(next) { error in
                        Task { @MainActor in await self.saveFailed(error) }
                    }
                }
            }
            if !keepError { error = nil }
        } catch { self.error = error.localizedDescription }
    }

    /// The error of a save the user may not have seen stays up until dismissed (S-094). After a stale-draft error,
    /// another window has saved this review, so the editor shows that saved draft rather than keep editing a copy
    /// that can no longer be saved.
    private func saveFailed(_ failure: Error) async {
        if (failure as? ManualReviewError) == .staleDraft, await reloadSaved() { return }
        saveError = "This change was not saved: \(failure.localizedDescription)"
    }

    /// Reloads only when the saved draft is not the one this editor last saved. Revisions count edits, so another
    /// window's draft can carry the same number as this one's; and a stale-draft error from elsewhere (the Reader's
    /// archive root changed) leaves the saved draft as this editor saved it, with nothing to reload.
    private func reloadSaved() async -> Bool {
        guard !reloading else { return false }
        reloading = true
        defer { reloading = false }
        let persisted = await saver.currentPersistedRevision()
        guard let latest = try? store.open(draft.id), latest.revision != persisted else { return false }
        await saver.reset(persistedRevision: latest.revision)
        draft = latest
        selected.formIntersection(ready)
        saveError = "Another window changed this review. Its saved version is shown, without your latest change."
        return true
    }

    private struct SaveFailureShown: Error {}

    private func flushSaves() async throws {
        do {
            try await saver.flush()
        } catch {
            await saveFailed(error)
            throw SaveFailureShown()
        }
    }

    private func prepare(_ action: @escaping Prepare) {
        let snapshot = draft
        let ids = targets
        run {
            try await flushSaves()
            let proposal = try await action(snapshot, ids)
            // Cancel pressed while the action finished: open no preview (S-093).
            try Task.checkCancellation()
            if proposal != nil {
                preview = proposal
            }
        }
    }

    private func closeAfterFlush() {
        run {
            try await flushSaves()
            close()
        }
    }

    private func cancelActiveTask() {
        activeTask?.cancel()
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        error = nil
        busy = true
        activeTask = Task { @MainActor in
            defer {
                busy = false
                activeTask = nil
            }
            do {
                try await body()
            } catch is CancellationError {
                self.error = "Operation cancelled."
            } catch is SaveFailureShown {
            } catch {
                if (error as? ManualReviewError) == .staleDraft, await reloadSaved() { return }
                self.error = error.localizedDescription
            }
        }
    }
}

private struct ReviewPageImage: View {
    let page: ManualReviewDraft.Page
    let source: ManualReviewSource
    let root: URL
    let kind: ManualReviewDraft.Kind
    let size: Int
    var baseRotation = 0
    var reading: String? = nil
    var showText = false
    @State private var display: ManualReviewPageDisplay?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 5) {
            if let display {
                GeometryReader { geometry in
                    let rotation = (page.rotation + baseRotation) % 360
                    let turned = rotation % 180 != 0
                    Image(decorative: display.image, scale: 1, orientation: .up)
                        .resizable().scaledToFit()
                        .frame(width: turned ? geometry.size.height : geometry.size.width,
                               height: turned ? geometry.size.width : geometry.size.height)
                        .rotationEffect(.degrees(Double(rotation)))
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                .frame(minHeight: showText ? 180 : 0, maxHeight: .infinity)
                .background(showText ? Color(nsColor: .controlBackgroundColor) : .clear)
                .accessibilityIdentifier("manualReview.image")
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
