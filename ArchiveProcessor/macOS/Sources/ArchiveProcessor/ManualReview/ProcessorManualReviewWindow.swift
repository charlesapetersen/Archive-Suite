import AppKit
import ArchiveCore
import ArchiveCoreUI
import SwiftUI
import UniformTypeIdentifiers
import ProcessorCore

@MainActor
struct ProcessorManualReviewWindow: View {
    static let windowID = "manual-review-photos"

    @State private var root: URL?
    @State private var includeSubfolders = false
    @State private var readDuringExport = false
    @State private var store: ManualReviewStore?
    @State private var existing: [ManualReviewDraft] = []
    @State private var current: ManualReviewDraft?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        if let current, let store {
            ManualReviewEditor(draft: current, store: store,
                root: URL(fileURLWithPath: current.rootPath, isDirectory: true), export: { draft, groups in
                    try await makePreview(draft, groups: groups, store: store)
                }, recover: { draft, _ in
                    try await recoverPreview(draft, store: store)
                }, read: { draft, page in
                    let workspace = try ProcessorManualReviewFiling.workspace()
                    let reading = try await ManualReviewWork.detached {
                        try await ProcessorManualReviewOCR.preview(draft: draft, page: page, workspace: workspace)
                    }
                    let suffix = reading.reused ? "Reused Apple Vision reading.\n\n" : ""
                    return suffix + (reading.text ?? reading.message ?? reading.status.textPageNotice ?? "")
                }, keyboardNavigation: true, close: {
                    self.current = nil
                    reload()
                })
                .id(current.id)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("Review Saved Photos").font(.headline)
                Text("Group photos and enter document fields. Review and Apple Vision run on this Mac.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Choose Photo Folder…") { chooseFolder() }.disabled(busy)
                    Text(root?.path ?? "Drop a photo folder here").lineLimit(2).foregroundStyle(.secondary)
                }
                .padding(6)
                .dropDestination(for: URL.self) { urls, _ in
                    guard !busy, let folder = urls.first, urls.count == 1,
                          (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
                    root = folder
                    return true
                }
                Toggle("Include subfolders", isOn: $includeSubfolders).disabled(busy)
                Toggle("Read remaining photos with Apple Vision before exporting", isOn: $readDuringExport).disabled(busy)
                Button("Start Review") { start() }.buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("manualReview.startPhotos")
                    .disabled(root == nil || store == nil || busy)
                if !existing.isEmpty {
                    Divider()
                    Text("Resume Review").font(.headline)
                    ForEach(existing) { draft in
                        Button("\(URL(fileURLWithPath: draft.rootPath).lastPathComponent) · \(draft.state.pages.count) photos · \(draft.state.orderedDocuments.filter(\.finished).count) finished") {
                            resume(draft)
                        }
                        .disabled(busy)
                        .contextMenu {
                            Button("Locate Original Folder…") { relocate(draft) }
                        }
                    }
                }
                if busy { ProgressView().controlSize(.small) }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .frame(minWidth: 430, maxWidth: 650, alignment: .leading)
            .padding(24)
            .task { if store == nil { reload() } }
        }
    }

    private func chooseFolder() {
#if DEBUG
        if let fixture = ProcessorUITestConfiguration.manualReviewInput {
            root = fixture
            return
        }
#endif
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Review Folder"
        guard panel.runModal() == .OK else { return }
        root = panel.url
    }

    private func reload() {
        error = nil
        do {
            let store = try ManualReviewStore(kind: .photos)
            self.store = store
            var damaged = 0
            var drafts: [ManualReviewDraft] = []
#if DEBUG
            // Keep a VM test's resume list independent of drafts left by earlier runs.
            let fixtureRoot = ProcessorUITestConfiguration.manualReviewInput?.standardizedFileURL.path
#endif
            for id in try store.list() {
                do {
                    let draft = try store.open(id)
#if DEBUG
                    if let fixtureRoot, draft.rootPath != fixtureRoot { continue }
#endif
                    drafts.append(draft)
                } catch { damaged += 1 }
            }
            existing = drafts
            if damaged > 0 { error = "\(damaged) saved reviews could not be read. Their draft files were retained." }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func resume(_ draft: ManualReviewDraft) {
        let root = URL(fileURLWithPath: draft.rootPath, isDirectory: true)
        do {
            if let source = draft.sources.first { try source.verifyGrant(in: root) }
            current = draft
        } catch { relocate(draft) }
    }

    private func relocate(_ draft: ManualReviewDraft) {
        guard let store else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Locate Original Folder"
        panel.message = "Choose the original folder if it was moved or is on a volume you have reconnected."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            var located = draft
            try located.locateGrant(folder)
            if located.revision != draft.revision { try store.save(located, replacing: draft.revision) }
            current = located
        } catch { self.error = error.localizedDescription }
    }

    private func start() {
        guard let store, let root else { return }
        let subfolders = includeSubfolders
        let useVision = readDuringExport
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let draft = try await Task.detached(priority: .userInitiated) {
                    try ProcessorManualReviewIntake.make(root: root, includeSubfolders: subfolders, readDuringExport: useVision)
                }.value
                try store.save(draft, replacing: nil)
                current = draft
            } catch { self.error = error.localizedDescription }
        }
    }

    private func makePreview(_ draft: ManualReviewDraft, groups: Set<UUID>,
                             store: ManualReviewStore) async throws -> ManualReviewPreview? {
        let workspace = try ProcessorManualReviewFiling.workspace()
        let existing = try await ManualReviewWork.detached {
            try ProcessorManualReviewFiling.previews(draftID: draft.id, workspace: workspace, includingComplete: true)
        }
        let keys = try Dictionary(uniqueKeysWithValues: groups.map { ($0, try draft.filingKey(for: $0)) })
        var alreadyFiled: [UUID: String] = [:]
        var interrupted: [ProcessorManualReviewFiling.Preview] = []
        for previous in existing {
            let progress = try previous.filingProgress()
            if !progress.complete && previous.publicationStarted { interrupted.append(previous) }
            for (id, key) in progress.filedKeys where keys[id] == key {
                if let item = previous.items.first(where: { $0.id == id }) {
                    alreadyFiled[id] = previous.outputDirectory.appendingPathComponent(item.filename).path
                }
            }
        }
        let remaining = groups.subtracting(alreadyFiled.keys)
        let prior = alreadyFiled.values.sorted().map { "Previously filed — \($0)" }
        guard !remaining.isEmpty else {
            return ManualReviewPreview(title: "Reviewed Photos Already Filed", rows: prior) { prior }
        }
        // A destination receipt can be durable before the workspace ledger records it. Keep
        // overlapping groups on the frozen operation, even if the draft was edited since approval.
        if let pending = interrupted.first(where: { !remaining.isDisjoint(with: $0.reviewKeys.keys) }) {
            return proposal(pending, draft: draft, store: store, recovering: true)
        }
        let remainingKeys = keys.filter { remaining.contains($0.key) }
        if let exact = existing.first(where: { !$0.publicationStarted && $0.reviewKeys == remainingKeys
            && $0.revision == draft.revision }) {
            return proposal(exact, draft: draft, store: store, alreadyFiled: prior)
        }

        guard let destination = chooseExportFolder() else { return nil }
        let preview = try await ManualReviewWork.detached {
            try await ProcessorManualReviewFiling.prepare(draft: draft, groupIDs: remaining,
                                                          destination: destination, workspace: workspace)
        }
        return proposal(preview, draft: draft, store: store, alreadyFiled: prior)
    }

    private func chooseExportFolder() -> URL? {
#if DEBUG
        if let fixture = ProcessorUITestConfiguration.manualReviewOutput { return fixture }
#endif
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Export Folder"
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func recoverPreview(_ draft: ManualReviewDraft, store: ManualReviewStore) async throws -> ManualReviewPreview {
        let workspace = try ProcessorManualReviewFiling.workspace()
        let outstanding = try await ManualReviewWork.detached {
            try ProcessorManualReviewFiling.previews(draftID: draft.id, workspace: workspace)
        }
        if let interrupted = outstanding.first(where: \.publicationStarted) {
            return proposal(interrupted, draft: draft, store: store, recovering: true)
        }
        return ManualReviewPreview(title: "Recover Prior Export", rows: ["No interrupted export for this review."]) { [] }
    }

    private func proposal(_ preview: ProcessorManualReviewFiling.Preview, draft: ManualReviewDraft,
                          store: ManualReviewStore, alreadyFiled: [String] = [],
                          recovering: Bool = false) -> ManualReviewPreview {
        let rows = alreadyFiled + [preview.outputDirectory.path] + preview.items.map { item in
            let labels = [item.box, item.folder].compactMap { $0 }.joined(separator: " / ")
            let fields = item.fields.entries.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key.rawValue): \($0.value.value.isEmpty ? "clear" : $0.value.value)" }
            let subjects = item.fields.addedSubjects.isEmpty ? [] : ["subjects: " + item.fields.addedSubjects.joined(separator: ", ")]
            let details = (fields + subjects).joined(separator: ", ")
            let originals = item.pages.map { page in
                "\(page.relativePath) · \(page.ocr == .read ? "OCR available" : (page.ocrMessage ?? page.ocr.textPageNotice ?? ""))"
            }.joined(separator: "\n")
            return ([item.filename, labels, details].filter { !$0.isEmpty }.joined(separator: " · ")) + "\n" + originals
        }
        var warnings = recovering
            ? ["Resume the previously approved export shown here. After it finishes, choose Export Reviewed Copies again to file any remaining documents or edits."]
            : []
        let noteLinkWarning = NoteLinkReport.warningSuffix(preview.items.map { ($0.filename, $0.noteLinks) })
        if !noteLinkWarning.isEmpty {
            warnings.append(noteLinkWarning.trimmingCharacters(in: .whitespaces))
        }
        let title = recovering ? "Recover Prior Export" : "Export Reviewed Photos"
        return ManualReviewPreview(title: title, rows: rows, warnings: warnings) {
            let saved = try store.open(draft.id)
            guard saved.revision == draft.revision else { throw ManualReviewError.staleDraft }
            let report = try await Task.detached(priority: .userInitiated) {
                if recovering { return try ProcessorManualReviewFiling.recover(preview, draft: saved) }
                return try ProcessorManualReviewFiling.commit(preview, draft: saved)
            }.value
            return alreadyFiled + report.files.map { item in
                let status: String
                switch item.status {
                case .filed: status = "filed and verified"
                case .alreadyFiled: status = "already filed and verified"
                case .blocked: status = "blocked"
                case .retryable: status = "can be retried"
                }
                return "\(item.filename) — \(status)" + (item.message.map { ". \($0)" } ?? ".")
            } + [report.markerWarning].compactMap { $0 }
        }
    }
}
