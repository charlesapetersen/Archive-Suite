import AppKit
import ArchiveCore
import ArchiveCoreUI
import SwiftUI

@MainActor
struct ReaderManualReviewSheet: View {
    @ObservedObject var model: NavigationModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undo
    @State private var store: ManualReviewStore?
    @State private var draft: ManualReviewDraft?
    @State private var existing: [ManualReviewDraft] = []
    @State private var selection: ReaderManualReviewIntake.Inventory?
    @State private var folder: ReaderManualReviewIntake.Inventory?
    @State private var folderName = ""
    @State private var root: URL?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        if let draft, let root, let store {
            ManualReviewEditor(draft: draft, store: store, root: root, metadata: { current, groups in
                try await ReaderManualReviewMetadata.prepare(current, groups: groups, root: root, model: model, store: store, undo: undo)
            }, labels: { current, _ in
                try await ReaderManualReviewSidecars.prepareLabels(current, root: root, store: store, model: model, undo: undo)
            }, export: { current, groups in
                try await ReaderManualReviewExport.prepare(current, groups: groups, root: root, store: store, model: model)
            }, refresh: { current, _ in
                try await refreshObservations(current, root: root, store: store)
            }, sourceDetails: { current, page in
                guard let data = current.inputObservations?[page.sourceID],
                      let observation = try? JSONDecoder().decode(ReaderManualReviewObservation.self, from: data) else {
                    return []
                }
                switch observation {
                case .legacy(let raw, let label):
                    let tags = DocumentTags.parse(raw: raw, labelNumber: label)
                    return [tags.displayDate, tags.subjects.isEmpty ? nil : tags.subjects.joined(separator: ", ")]
                        .compactMap { $0 }
                case .adopted(let facts):
                    return facts.first(where: { $0.index == page.physicalIndices.first })?.summary ?? []
                case .unavailable: return []
                }
            }, archivedRotation: { current, page in
                guard let data = current.inputObservations?[page.sourceID],
                      case .adopted(let facts) = try? JSONDecoder().decode(ReaderManualReviewObservation.self, from: data) else {
                    return 0
                }
                return facts.first(where: { $0.index == page.physicalIndices.first })?.rotation ?? 0
            }, close: { dismiss() })
            .id(draft.id)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Review Documents").font(.headline)
                if let failure { Text(failure).foregroundStyle(.red) }
                if let selection, !selection.used.isEmpty {
                    Button("Review Selected PDFs (\(selection.used.count))") { begin(selection) }
                        .accessibilityIdentifier("manualReview.fromSelection").disabled(busy)
                }
                if let folder {
                    Button("Review PDFs in \(folderName) (\(folder.used.count))") { begin(folder) }
                        .accessibilityIdentifier("manualReview.fromFolder")
                        .disabled(busy || folder.used.isEmpty)
                }
                Button("Choose Folder in Archive…") { chooseFolder() }.disabled(busy || root == nil)
                if !existing.isEmpty {
                    Divider()
                    Text("Resume Review").font(.headline)
                    ForEach(existing) { draft in
                        Button("\(URL(fileURLWithPath: draft.rootPath).lastPathComponent) · \(draft.state.pages.count) pages · \(draft.state.orderedDocuments.filter(\.finished).count) finished") {
                            resume(draft)
                        }.disabled(busy)
                    }
                }
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                }
            }
            .padding().frame(minWidth: 450, idealWidth: 520)
            .task { if root == nil { await load() } }
            .interactiveDismissDisabled(busy)
        }
    }

    private func refreshObservations(_ review: ManualReviewDraft, root: URL, store: ManualReviewStore)
        async throws -> ManualReviewPreview {
        let reader = model.catalogueReader
        guard model.rootStore.root == root, reader?.rootInstanceID == review.rootInstanceID else {
            throw ManualReviewError.staleDraft
        }
        let fresh = try await ManualReviewWork.detached {
            try ReaderManualReviewIntake.refreshedObservations(review, root: root, reader: reader)
        }
        let rows = fresh.rows.isEmpty ? ["The filed values match this review’s saved reference."] : fresh.rows
        return ManualReviewPreview(title: "Use Current Archive Fields for Comparison", rows: rows,
            warnings: ["The review will keep your document fields and grouping. This updates the filed values used to check your next save."]) {
            guard model.rootStore.root == root, model.catalogueReader?.rootInstanceID == review.rootInstanceID else {
                throw ManualReviewError.staleDraft
            }
            var updated = review
            updated.refreshInputObservations(fresh.changes)
            if updated.revision != review.revision { try store.save(updated, replacing: review.revision) }
            return rows
        }
    }

    private func load() async {
        guard let root = model.rootStore.root else { return }
        self.root = root
        let prefix = model.rootStore.discoveredPathPrefix ?? root.path
        let chosen = model.selectedFiles
        let paths = chosen.compactMap { row -> String? in
            guard row.fileType == "PDF" else { return nil }
            return ReaderCatalogueScan.relativePath(of: row.url, under: prefix)
                ?? ManualReviewSource.relativePath(of: row.url, in: root)
        }
        selection = .init(used: paths, skipped: chosen.filter { $0.fileType != "PDF" }.map(\.name))
        let layout = ReaderArchiveLayout(grantedRoot: root)
        let fallback = layout.mainRoot
        let candidate = model.scope == nil ? model.filter.pathPrefix : nil
        var visibleFolder = fallback
        if let candidate, let relative = ReaderCatalogueScan.relativePath(of: URL(fileURLWithPath: candidate), under: prefix) {
            visibleFolder = root.appendingPathComponent(relative, isDirectory: true)
        }
        busy = true
        defer { busy = false }
        do {
            let store = try ManualReviewStore(kind: .pdfs)
            self.store = store
            var damaged = 0
            var loaded: [ManualReviewDraft] = []
            for id in try store.list() {
                do {
                    let candidate = try store.open(id)
                    if candidate.rootInstanceID == model.catalogueReader?.rootInstanceID,
                       (try? candidate.sources.first?.verifyGrant(in: root)) != nil {
                        loaded.append(candidate)
                    }
                } catch { damaged += 1 }
            }
            existing = loaded
            if damaged > 0 { failure = "\(damaged) saved reviews could not be read. Their draft files were retained." }
            await count(visibleFolder, root: root)
        } catch { failure = error.localizedDescription }
    }

    private func resume(_ candidate: ManualReviewDraft) {
        guard let store, let root, model.rootStore.root == root else { return }
        do {
            var resumed = candidate
            try resumed.locateGrant(root)
            if resumed.revision != candidate.revision { try store.save(resumed, replacing: candidate.revision) }
            self.draft = resumed
        } catch { failure = error.localizedDescription }
    }

    private func chooseFolder() {
        guard let root else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = root
        panel.prompt = "Review Folder"
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        let canonical = model.rootStore.discoveredPathPrefix.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? root
        let folder: URL
        if chosen.path.utf8.elementsEqual(canonical.path.utf8) || chosen.path.utf8.elementsEqual(root.path.utf8) {
            folder = root
        } else if let relative = ManualReviewSource.relativePath(of: chosen, in: canonical)
                    ?? ManualReviewSource.relativePath(of: chosen, in: root) {
            folder = root.appendingPathComponent(relative, isDirectory: true)
        } else {
            failure = "Choose a folder within the open archive."
            return
        }
        busy = true
        Task {
            failure = nil
            await count(folder, root: root)
            busy = false
        }
    }

    private func count(_ url: URL, root: URL) async {
        do {
            folder = try await Task.detached(priority: .userInitiated) {
                try ReaderManualReviewIntake.inventory(folder: url, root: root)
            }.value
            folderName = url.lastPathComponent
        } catch {
            folder = nil
            failure = error.localizedDescription
        }
    }

    private func begin(_ inventory: ReaderManualReviewIntake.Inventory) {
        guard let store, let root, root == model.rootStore.root else { return }
        let reader = model.catalogueReader
        guard !model.library.usesCatalogue || reader != nil else {
            failure = "Wait for Reader to check the catalogue, then start the review."
            return
        }
        failure = nil
        busy = true
        Task {
            defer {
                busy = false
                if let reader, model.rootStore.root == root,
                   model.catalogueReader?.rootInstanceID == reader.rootInstanceID {
                    model.library.reviseCatalogue(relativePaths: inventory.used.map {
                        CatalogueRecord.companionFilename(forPDFFilename: $0)
                    })
                }
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try ReaderManualReviewIntake.make(root: root, inventory: inventory, reader: reader)
                }.value
                guard model.rootStore.root == root, model.catalogueReader?.rootInstanceID == reader?.rootInstanceID else {
                    throw ManualReviewError.staleDraft
                }
                try store.save(result, replacing: nil)
                draft = result
            } catch { failure = error.localizedDescription }
        }
    }
}

@MainActor
private enum ReaderManualReviewExport {
    struct Receipt: Codable, Sendable {
        let documents: [UUID: Data]
        let proof: SegmentExportDestination.PublicationProof
        let bookmark: Data
    }

    static func prepare(_ draft: ManualReviewDraft, groups: Set<UUID>, root: URL, store: ManualReviewStore,
                        model: NavigationModel) async throws -> ManualReviewPreview? {
        guard model.rootStore.root == root else { throw ManualReviewError.staleDraft }
        let requestedKeys = try Dictionary(uniqueKeysWithValues: groups.map { ($0, try draft.filingKey(for: $0)) })
        var receipts: [Receipt] = []
        var completed: Set<UUID> = []
        var priorPaths: [String] = []
        let prior = try store.exportReceipt(for: draft.id)
        if let prior {
            receipts = try JSONDecoder().decode([Receipt].self, from: prior)
            for receipt in receipts.reversed() {
                let matching = receipt.documents.keys.filter {
                    requestedKeys[$0] != nil && requestedKeys[$0] == receipt.documents[$0] && !completed.contains($0)
                }
                guard !matching.isEmpty else { continue }
                if let recovered = try await reconcile(receipt) {
                    completed.formUnion(matching)
                    priorPaths.append("Previously filed — \(recovered.path)")
                }
            }
        }
        let remaining = groups.subtracting(completed)
        guard !remaining.isEmpty else {
            let rows = priorPaths
            return ManualReviewPreview(title: "Reviewed Copies Already Exported", rows: rows) { rows }
        }
        let keys = requestedKeys.filter { remaining.contains($0.key) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Export Folder"
        guard panel.runModal() == .OK, let parent = panel.url else { return nil }
        let bookmark = try parent.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let previous = receipts.last { $0.documents == keys }
        let operationID = previous?.proof.id ?? UUID()
        let name = previous?.proof.name ?? "Reviewed documents \(operationID.uuidString.prefix(8))"
        let protecting = model.zoteroProtectedFolders([])
        let proposed = try await ManualReviewWork.detached {
            try SegmentPDFExport.prepare(draft: draft, selectedDocuments: remaining, root: root, protectedFolders: protecting)
        }
        let proof = try SegmentExportDestination.freeze(proposed, parent: parent, name: name, operationID: operationID)
        let receipt = Receipt(documents: keys, proof: proof, bookmark: bookmark)
        receipts.append(receipt)
        let savedReceipt = try JSONEncoder().encode(receipts)
        let folder = parent.appendingPathComponent(name, isDirectory: true)
        let pdfName = name + ".pdf"
        let catalogueName = CatalogueRecord.companionFilename(forPDFFilename: pdfName)
        let changes = draft.state.orderedDocuments.filter { remaining.contains($0.id) }
        let fields = changes.enumerated().compactMap { number, document -> String? in
            let values = document.fields.entries.sorted { $0.key.rawValue < $1.key.rawValue }.map { field, value in
                value.value.isEmpty ? "clear \(field.rawValue)" : "\(field.rawValue) = \(value.value)"
            } + document.fields.addedSubjects.map { "add subject “\($0)”" }
              + document.fields.removedSubjects.map { "remove subject “\($0)”" }
            return values.isEmpty ? nil : "Document \(number + 1) — " + values.joined(separator: ", ")
        }
        let rangeRows = proposed.ranges.map { range in
            "Output \(pages(range.output)) · \(range.document) · \(range.sourcePath), source \(pages(range.source))"
        }
        let previousExports = priorPaths
        let rows = previousExports + [folder.appendingPathComponent(pdfName).path,
                                      folder.appendingPathComponent(catalogueName).path] + fields + rangeRows
        return ManualReviewPreview(title: "Export Reviewed PDF and Catalogue", rows: rows, warnings: proposed.warnings) {
            guard try store.open(draft.id).revision == draft.revision, model.rootStore.root == root else {
                throw ManualReviewError.staleDraft
            }
            // A promised name and both prepared digests are durable before the first destination write.
            // A crash after publication can then be resolved without writing that export again.
            let url = try await Task.detached(priority: .userInitiated) {
                try store.publishExport(savedReceipt, for: draft.id, revision: draft.revision, replacing: prior) {
                    try SegmentExportDestination.publishReviewed(proposed, proof: proof, parent: parent)
                }
            }.value
            return previousExports + ["\(url.path) — saved and verified \(proposed.pageCount) PDF pages and the catalogue."]
        }
    }

    private static func reconcile(_ receipt: Receipt) async throws -> URL? {
        try await Task.detached(priority: .userInitiated) {
            var stale = false
            let parent = try URL(resolvingBookmarkData: receipt.bookmark, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &stale)
            guard !stale else { throw ManualReviewError.unavailableInput(receipt.proof.parentPath) }
            return try SegmentExportDestination.reconcile(receipt.proof, parent: parent)
        }.value
    }

    private static func pages(_ range: Range<Int>) -> String {
        range.count == 1 ? "page \(range.lowerBound + 1)" : "pages \(range.lowerBound + 1)–\(range.upperBound)"
    }
}
