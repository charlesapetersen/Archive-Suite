import ArchiveCore
import ArchiveCoreUI
import SwiftUI

struct InspectorDisclosure<Content: View>: View {
    let title: String
    let id: String
    let hasWarning: Bool
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

    init(_ title: String, id: String, hasWarning: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.id = id
        self.hasWarning = hasWarning
        self.content = content
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            content().padding(.top, 5)
        } label: {
            Button { expanded.toggle() } label: {
                if hasWarning {
                    Label(title, systemImage: "exclamationmark.triangle")
                } else {
                    Text(title)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        }
        .onChange(of: hasWarning, initial: true) { _, warning in
            if warning { expanded = true }
        }
    }
}

struct InspectorCollectionRecord: View {
    let file: URL
    let root: URL?
    @State private var record: CollectionSettingsRecord?

    var body: some View {
        // The task resolves the record before giving it any space in the inspector.
        VStack(alignment: .leading, spacing: 0) {
            if let record {
                InspectorDisclosure("Collection record", id: "ar.inspector.collection",
                                    hasWarning: record.documentIsNewer || record.documentUnreadable) {
                    CollectionRecordContent(record: record, id: "ar.collectionRecord")
                }
            }
        }
        .task(id: [file.path, root?.path ?? ""]) {
            record = nil
            let file = file, root = root
            let found = await Task.detached(priority: .utility) {
                CollectionSettingsRecord.locate(from: file, within: root)
                    .flatMap { CollectionSettingsRecord.load(collectionFolder: $0) }
            }.value
            if !Task.isCancelled { record = found }
        }
    }
}

@MainActor @ViewBuilder
func containerDisclosure(model: NavigationModel, files: [ArchiveFile], undoManager: UndoManager?) -> some View {
    let hasCatalog = model.containerCatalog.rootPath == model.containerTree?.path
    let file = files.count == 1 ? files.first : nil
    let editor = hasCatalog ? file.flatMap { model.containerCatalog.editor(forPath: $0.path) } : nil
    let detail = editor == nil ? nil : file.flatMap { model.containerCatalog.detail(forPath: $0.path) }
    if !files.isEmpty, model.containerTree != nil || model.hasAdditionalArchives {
        InspectorDisclosure("Container", id: "ar.inspector.container",
                            hasWarning: model.containerEditError != nil || !(editor?.warnings.isEmpty ?? true)
                                || !(detail?.disagreements.isEmpty ?? true)) {
            if let file, let editor {
                ContainerSection(detail: detail, editor: editor,
                                 error: model.containerEditError, saving: model.containerEditSaving,
                                 onEdit: { model.editContainerField($0, $1, forPath: file.path, undo: undoManager) },
                                 onName: { model.setContainerStandardName($2, for: $1, field: $0,
                                                                          forPath: file.path, undo: undoManager) },
                                 onShowWarning: { model.selectContainerWarning($0) })
                    .id(file.path)
            } else if let file, let row = model.containerRow(for: file.path), model.hasAdditionalArchives {
                Grid(alignment: .leading) {
                    ForEach(row.summary, id: \.field) { value in
                        GridRow {
                            Text(value.field.label).foregroundStyle(.secondary)
                            Text(value.text).textSelection(.enabled)
                        }
                    }
                }
            } else if hasCatalog, files.count > 1,
                      files.allSatisfy({ model.archiveStore(containingPath: $0.path) === model.rootStore }) {
                ContainerSelectionSection(count: files.count, error: model.containerEditError,
                                          saving: model.containerEditSaving,
                                          onSet: { model.setContainerFieldForSelection($0, $1, paths: files.map(\.path),
                                                                                       undo: undoManager) })
            }
        }
    }
}
