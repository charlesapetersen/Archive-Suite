import SwiftUI
import ArchiveNotesCore

/// Note-front-matter references, distinct from the editor's insert-source-block command. The link is
/// saved first, so an offline Zotero never prevents attachment. Every write uses the audited model path.
struct NoteZoteroInspector: View {
    @ObservedObject var model: NotesModel
    let itemID: UUID
    @EnvironmentObject private var status: ZoteroStatusModel
    @EnvironmentObject private var flushRegistry: EditorFlushRegistry
    @State private var refs: [ZoteroRef] = []
    @State private var link = ""
    @State private var showingAttachField = false
    @FocusState private var linkFieldFocused: Bool
    @State private var fetching: Set<String> = []
    /// selectLink → why its citation could not be fetched, shown under the chip.
    @State private var failed: [String: String] = [:]
    @State private var saving = false
    @State private var saveError: String?
    @State private var copyError: String?
    @State private var isFetchingAutoFill = false
    @State private var autoFillModel: ZoteroAutoFillModel?
    @State private var autoFillError: String?

    /// Rebuilt per note (`.id(item.id)`). Start from the references read with the note's body, so a note change does not
    /// draw the empty "+ Attach Zotero reference…" state until the task below reads them again (S-233).
    init(model: NotesModel, itemID: UUID) {
        self.model = model
        self.itemID = itemID
        _refs = State(initialValue: model.zoteroSnapshot(for: itemID)?.refs ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if refs.isEmpty && !showingAttachField {
                Button {
                    showingAttachField = true
                    linkFieldFocused = true
                } label: {
                    Text("+ Attach Zotero reference\u{2026}")
                        .font(.caption)
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("an.zotero.note.showAttach")
            } else {
                HStack {
                    Text("Zotero").font(.subheadline.bold())
                    Spacer()
                    if !refs.isEmpty && !showingAttachField {
                        Button {
                            showingAttachField = true
                            linkFieldFocused = true
                        } label: {
                            Text("+ Attach\u{2026}").font(.caption)
                        }
                        .buttonStyle(.link)
                        .accessibilityIdentifier("an.zotero.note.showAttach")
                    }
                }
                ForEach(refs, id: \.selectLink) { ref in
                    HStack {
                        ZoteroChipView(ref: ref, isFetching: fetching.contains(ref.selectLink),
                                       didFail: failed[ref.selectLink] != nil)
                            .contextMenu {
                                Button(ZoteroScannableCite.actionTitle) { copyScannableCite(ref) }
                            }
                            .accessibilityAction(named: Text(ZoteroScannableCite.actionTitle)) { copyScannableCite(ref) }
                        if failed[ref.selectLink] != nil {
                            Button("Retry citation") { fetch(ref) }
                                .font(.caption)
                                .accessibilityIdentifier("an.zotero.retry.\(ref.itemKey)")
                        }
                    }
                    if let reason = failed[ref.selectLink] {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("an.zotero.failure.\(ref.itemKey)")
                    }
                }
                if refs.count == 1 {
                    Button {
                        autoFillFromZotero()
                    } label: {
                        Text(isFetchingAutoFill ? "Fetching Zotero metadata\u{2026}" : "Auto-fill from Zotero\u{2026}")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isFetchingAutoFill)
                    .help("Fill empty title and date from the attached Zotero reference (⌃⌥⌘Z)")
                    .accessibilityIdentifier("an.zotero.note.autoFill")
                }
                if showingAttachField {
                    HStack(spacing: 6) {
                        TextField("zotero://select/\u{2026}", text: $link)
                            .textFieldStyle(.roundedBorder)
                            .focused($linkFieldFocused)
                            .accessibilityLabel("Zotero link")   // the placeholder is not a description (macOS 27 audit)
                            .accessibilityIdentifier("an.zotero.note.link")
                            .onSubmit { attach() }
                            .onExitCommand {
                                link = ""
                                saveError = nil
                                showingAttachField = false
                            }
                        Button("Attach") { attach() }
                            .controlSize(.small)
                            .disabled(saving || ZoteroSelectLink.parse(link) == nil)
                            .accessibilityIdentifier("an.zotero.note.attach")
                    }
                }
            }
            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: model.itemsGeneration) {
            guard let item = await model.itemForZoteroAutoFill(itemID), !Task.isCancelled else { return }
            for ref in item.zotero where refs.first(where: { $0.selectLink == ref.selectLink })?.fetchedAt != ref.fetchedAt {
                failed[ref.selectLink] = nil
            }
            refs = item.zotero
        }
        .sheet(item: $autoFillModel) { sheetModel in
            ZoteroAutoFillSheet(model: sheetModel) { autoFillModel = nil }
        }
        .alert(ZoteroScannableCite.failureTitle, isPresented: Binding(
            get: { copyError != nil },
            set: { if !$0 { copyError = nil } }
        )) {
            Button("OK", role: .cancel) { copyError = nil }
        } message: {
            Text(copyError ?? "")
        }
        .alert("Couldn't auto-fill from Zotero", isPresented: Binding(
            get: { autoFillError != nil },
            set: { if !$0 { autoFillError = nil } }
        )) {
            Button("OK", role: .cancel) { autoFillError = nil }
        } message: {
            Text(autoFillError ?? "")
        }
    }

    private func autoFillFromZotero() {
        guard !isFetchingAutoFill else { return }
        Task { @MainActor in
            _ = await flushRegistry.flushAll()
            guard let item = await model.itemForZoteroAutoFill(itemID), item.kind == .note else { return }
            guard case let .available(reference) = ZoteroAutoFillReferenceResolver.resolve(in: item) else {
                autoFillError = "Auto-fill requires exactly one attached Zotero reference on this note."
                return
            }
            isFetchingAutoFill = true
            defer { isFetchingAutoFill = false }
            do {
                let fetched = try await status.fetchAutoFillData(for: reference.ref)
                autoFillModel = ZoteroAutoFillModel(
                    item: item,
                    csl: fetched.csl,
                    refSelectLink: reference.ref.selectLink,
                    citation: fetched.citation,
                    referenceTarget: reference.target,
                    save: { [weak model = model, item] resolved in
                        guard let model else { throw CancellationError() }
                        try await model.applyZoteroAutoFill(resolved, basedOn: item, target: reference.target)
                    })
            } catch is CancellationError {
                return
            } catch {
                autoFillError = "Zotero metadata could not be fetched. \(error.localizedDescription)"
            }
        }
    }

    private func copyScannableCite(_ ref: ZoteroRef) {
        Task { @MainActor in
            do {
                try await ZoteroScannableCite.copy(ref)
            } catch is CancellationError {
                return
            } catch {
                copyError = error.localizedDescription
            }
        }
    }

    private func attach() {
        guard !saving, let ref = ZoteroSelectLink.parse(link) else { return }
        saving = true
        saveError = nil
        Task { @MainActor in
            let saved = await model.attachZoteroReference(ref, to: itemID)
            saving = false
            guard saved else {
                saveError = "Couldn't attach this reference. Please try again."
                return
            }
            link = ""
            showingAttachField = false
            guard let item = await model.itemForZoteroAutoFill(itemID),
                  let stored = item.zotero.first(where: { $0.selectLink == ref.selectLink }) else { return }
            refs = item.zotero
            if stored.citation == nil { fetch(stored) }
        }
    }

    private func fetch(_ ref: ZoteroRef) {
        guard fetching.insert(ref.selectLink).inserted else { return }
        failed[ref.selectLink] = nil
        Task { @MainActor in
            defer { fetching.remove(ref.selectLink) }
            do {
                let citation = try await status.fetchCitation(for: ref)
                if !(await model.cacheZoteroCitation(citation, for: ref, in: itemID)),
                   let item = await model.itemForZoteroAutoFill(itemID), item.zotero.contains(ref) {
                    failed[ref.selectLink] = "The citation came from Zotero but could not be saved to the note."
                }
            } catch is CancellationError {
                return
            } catch {
                failed[ref.selectLink] = error.localizedDescription
            }
        }
    }
}
