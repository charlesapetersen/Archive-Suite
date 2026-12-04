import ArchiveCore
import ArchiveCoreUI
import Foundation

@MainActor
enum ReaderManualReviewSidecars {
    private struct Marker: Sendable {
        let source: ManualReviewSource
        let field: ContainerField
        let value: String
        let directory: [String]
        let name: String
    }

    private struct MarkerTarget: Hashable {
        let name: UTF8Key
        let field: ContainerField
    }

    private struct ContainerPlan: Sendable {
        let edit: PreparedContainerEdit
        let names: [String]
        let markers: [ManualReviewSource]
    }

    private struct ItemPatch: Sendable {
        let source: ManualReviewSource
        let fields: [CheckableField: String]
    }

    struct ItemPlan: Sendable {
        let edits: [PreparedItemFieldEdit]
        let sources: [ManualReviewSource]
        let rows: [String]
    }

    static func prepareLabels(_ draft: ManualReviewDraft, root: URL, store: ManualReviewStore,
                              model: NavigationModel, undo: UndoManager?) async throws -> ManualReviewPreview {
        guard model.rootStore.root == root, let tree = model.containerTree,
              model.containerCatalog.rootPath == tree.path else {
            throw ManualReviewError.unavailableInput("Reader has no editable container tree for this archive")
        }
        let sources = Dictionary(uniqueKeysWithValues: draft.sources.map { ($0.id, $0) })
        let canonical = model.rootStore.discoveredPathPrefix ?? root.path
        let marks = draft.state.pages.compactMap { page -> Marker? in
            guard let source = sources[page.sourceID] else { return nil }
            let field: ContainerField
            let value: String
            switch page.disposition {
            case .box(let name): (field, value) = (.container, name)
            case .folder(let name): (field, value) = (.folder, name)
            default: return nil
            }
            let path = URL(fileURLWithPath: canonical).appendingPathComponent(source.relativePath).path
            guard let (dir, name) = ContainerCatalog.split(path, under: tree.path) else { return nil }
            return Marker(source: source, field: field, value: value, directory: dir, name: name)
        }
        let plan = try await ManualReviewWork.detached {
            try prepareContainerFiles(marks, root: root, tree: tree.url)
        }
        return ManualReviewPreview(title: "Save Labels to Existing Container Runs",
            rows: plan.rows, warnings: ["The preview uses the filed order and includes affected files outside this review. Undo is available in this Reader window."]) {
            guard try store.open(draft.id).revision == draft.revision, model.rootStore.root == root,
                  model.containerTree?.path == tree.path else { throw ManualReviewError.staleDraft }
            guard !plan.edits.isEmpty else { return plan.rows }
            try await save(model, undo: undo, document: .containers, title: "Reviewed Container Labels") {
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                for edit in plan.edits {
                    try edit.markers.forEach { try $0.verify(in: root) }
                    let names = try NavigationModel.fileNames(in: edit.edit.directory).sorted(by: ContainerOrder.precedes)
                    guard names.map(UTF8Key.init) == edit.names.map(UTF8Key.init) else {
                        throw ManualReviewError.changedInput(edit.edit.directory.lastPathComponent)
                    }
                }
                return try NavigationModel.commitAll(plan.edits.map(\.edit))
            }
            return ["Saved the verified container labels."] + plan.rows
        }
    }

    private nonisolated static func prepareContainerFiles(_ markers: [Marker], root: URL, tree: URL) throws
        -> (edits: [ContainerPlan], rows: [String]) {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let byDirectory = Dictionary(grouping: markers, by: \.directory)
        var plans: [ContainerPlan] = []
        var rows: [String] = []
        for (components, marks) in byDirectory.sorted(by: { $0.key.joined(separator: "/") < $1.key.joined(separator: "/") }) {
            try Task.checkCancellation()
            let directory = try NavigationModel.containerDirectoryURL(tree, components)
            let names = try NavigationModel.fileNames(in: directory).sorted(by: ContainerOrder.precedes)
            var accepted: [Marker] = []
            let edit = try NavigationModel.prepareContainerEdit(at: directory) { file in
                var modified = file
                let proposed = Dictionary(grouping: marks) { MarkerTarget(name: UTF8Key($0.name), field: $0.field) }
                for sameFile in proposed.values {
                    guard let mark = sameFile.first else { continue }
                    guard sameFile.allSatisfy({ $0.value == mark.value }) else {
                        rows.append("\(mark.source.relativePath) — its reviewed pages propose different labels for the same filed run.")
                        continue
                    }
                    guard (try? mark.source.verify(in: root)) != nil,
                          let existing = file.runs.first(where: {
                              $0.start.utf8.elementsEqual(mark.name.utf8) && $0.level == mark.field.homeLevel
                          }) else {
                        rows.append("\(mark.source.relativePath) — the label stays in the review because there is no matching filed run.")
                        continue
                    }
                    let child = ContainerEditTarget.run(start: existing.start, level: existing.level)
                    let prior = existing.fields[mark.field]
                    if prior?.shown == mark.value && prior?.source == .user { continue }
                    guard let next = ContainerEdits.set(mark.field,
                        to: ContainerEdits.userValue(mark.value, confirming: prior, at: Date()),
                        at: child, in: modified) else { continue }
                    modified = next
                    accepted.append(mark)
                    let range = names.filter { name in
                        ContainerResolver.liveRuns(at: name, in: file.runs)
                            .contains { $0.start.utf8.elementsEqual(existing.start.utf8) && $0.level == existing.level }
                    }
                    rows.append("\(mark.source.relativePath) — \(mark.field.label) “\(mark.value)” covers \(range.count) files:\n"
                                + range.joined(separator: "\n"))
                }
                return modified
            }
            if let edit { plans.append(ContainerPlan(edit: edit, names: names, markers: accepted.map(\.source))) }
        }
        if rows.isEmpty { rows.append("No reviewed label changes a matching filed container run.") }
        return (plans, rows)
    }

    nonisolated static func prepareItemFields(_ values: [(ManualReviewSource, ManualReviewDraft.Fields)], root: URL) throws
        -> ItemPlan {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let mapped: [ManualReviewDraft.Field: CheckableField] = [
            .title: .title, .author: .byline, .recipient: .recipient,
            .documentType: .documentKind, .publicationDate: .publicationDate
        ]
        let perSource = Dictionary(grouping: values, by: { $0.0.id })
        var patches: [ItemPatch] = []
        var rows: [String] = []
        for proposals in perSource.values {
            guard let first = proposals.first else { continue }
            let fields = proposals.map { source, fields in
                Dictionary(uniqueKeysWithValues: fields.entries.compactMap { field, entry in
                    mapped[field].map { ($0, entry.value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                })
            }
            guard let entries = fields.first, fields.contains(where: { !$0.isEmpty }) else { continue }
            guard fields.allSatisfy({ $0 == entries }) else {
                rows.append("\(first.0.relativePath) — reviewed groups propose different item fields for the same file.")
                continue
            }
            guard (try? first.0.verify(in: root)) != nil else {
                rows.append("\(first.0.relativePath) — source changed or is unavailable.")
                continue
            }
            patches.append(ItemPatch(source: first.0, fields: entries))
        }
        let folders = Dictionary(grouping: patches, by: {
            $0.source.relativePath.split(separator: "/").dropLast().map(String.init)
        })
        var edits: [PreparedItemFieldEdit] = []
        var sources: [ManualReviewSource] = []
        for (components, patches) in folders {
            let directory = try NavigationModel.containerDirectoryURL(root, components)
            var touched: [ItemPatch] = []
            let edit = try NavigationModel.prepareItemFieldEdit(at: directory) { fields in
                var updated = fields
                for patch in patches {
                    let name = URL(fileURLWithPath: patch.source.relativePath).lastPathComponent
                    var changes: [String] = []
                    for (field, value) in patch.fields.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                        guard fields.values(for: name)[field] != value else { continue }
                        updated.set(field, to: value, for: name)
                        changes.append(value.isEmpty ? "clear \(field.label)" : "\(field.label) = \(value)")
                    }
                    if !changes.isEmpty {
                        rows.append("\(patch.source.relativePath) — \(changes.joined(separator: ", "))")
                        touched.append(patch)
                    }
                }
                return updated
            }
            if let edit { edits.append(edit); sources += touched.map(\.source) }
        }
        return ItemPlan(edits: edits, sources: sources, rows: rows.sorted())
    }

    static func commitItems(_ plan: ItemPlan, root: URL, model: NavigationModel, undo: UndoManager?) async -> [String] {
        guard !plan.edits.isEmpty else { return [] }
        do {
            try await save(model, undo: undo, document: .itemFields, title: "Reviewed Item Fields") {
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                try plan.sources.forEach { try $0.verify(in: root) }
                return try NavigationModel.commitAll(plan.edits)
            }
            return plan.sources.map { "\($0.relativePath) — item fields saved and verified." }
        } catch {
            return ["Item fields — \(error.localizedDescription)"]
        }
    }

    private static func save(_ model: NavigationModel, undo: UndoManager?, document: EditedDocument,
                             title: String, _ work: @escaping @Sendable () throws -> ContainerUndoStep?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            model.runContainerEdit(done: "Reviewed fields saved.", action: title, undo: undo, document: document, work,
                                   completed: { saved in
                if saved { continuation.resume() }
                else {
                    let message = document == .itemFields ? model.itemFieldEditError : model.containerEditError
                    continuation.resume(throwing: ManualReviewError.unavailableInput(message ?? "The save could not be verified"))
                }
            })
        }
    }
}
