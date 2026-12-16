import SwiftUI

// MARK: - Collection Review Sheet

struct CollectionReviewSheet: View {
    @ObservedObject var processor: OCRProcessor
    @State private var localHistory = ReviewUndoHistory()
    @FocusState private var focusedName: Int?

    private var history: ReviewUndoHistory {
        processor.collectionNameReview?.history ?? localHistory
    }

    private var hasBoxes: Bool {
        !processor.collectionReviewItems.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review Collection Names")
                        .font(.title2)
                        .fontWeight(.semibold)
                    if hasBoxes {
                        Text("Verify and correct collection names for each box. Files between boxes are automatically assigned to the preceding box's collection.")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    } else {
                        Text("No box labels were identified. Enter a name for this collection.")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                }
                Spacer()
            }
            .padding()

            Divider()

            if hasBoxes {
                // Box list with editable collection names
                GeometryReader { geometry in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(processor.collectionReviewItems) { item in
                                CollectionReviewRow(item: item,
                                                    name: nameBinding(for: item.fileURL, fallback: item.collectionName),
                                                    history: history, focus: $focusedName)
                                    .frame(height: max(260, geometry.size.height - 24))
                            }
                        }
                        .padding(12)
                    }
                }
            } else {
                // No boxes — show collection name text field
                VStack(spacing: 12) {
                    Spacer()
                    Text("Collection Name")
                        .font(.headline)
                    CollectionNameField(prompt: "Enter collection name",
                                            name: nameBinding(for: nil, fallback: processor.noBoxCollectionName),
                                            history: history, focus: $focusedName, fieldID: -1)
                        .frame(maxWidth: 400)
                    let count = processor.collectionNameReview?.proposal?.sourcePaths.count ?? processor.jobs.count
                    Text("All \(count) files will be organized into this collection.")
                        .font(.caption)
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }

            Divider()

            // Footer
            HStack {
                if hasBoxes {
                    Text("\(processor.collectionReviewItems.count) box\(processor.collectionReviewItems.count == 1 ? "" : "es")")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                Spacer()
                Text("Return Ends Editing · ⌘Z Undo · ⇧⌘Z Redo · ⌘. Stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ReviewUndoButtons(history: history, usesKeyboardShortcuts: focusedName == nil)
                ReviewStopButton(processor: processor)
                Button("Confirm and Organize") {
                    processor.confirmCollectionReview()
                }
                .prominentButtonStyle()
                .controlSize(.large)
                .disabled(!processor.canConfirmCollectionReview)
            }
            .padding()
        }
        .frame(minWidth: 700, idealWidth: 1000, maxWidth: .infinity, minHeight: hasBoxes ? 500 : 250, idealHeight: hasBoxes ? 700 : 300, maxHeight: .infinity)
    }

    private func nameBinding(for source: URL?, fallback: String) -> Binding<String> {
        let processor = processor
        let proposal = processor.collectionNameReview?.proposal
        let automaticInput = processor.automaticReview?.choices
        return Binding(
            get: { [weak processor] in processor?.collectionReviewName(for: source) ?? fallback },
            set: { [weak processor] in
                processor?.setCollectionReviewName($0, for: source, proposal: proposal, automaticInput: automaticInput)
            }
        )
    }
}

private struct CollectionNameField: View {
    let prompt: String
    @Binding var name: String
    let history: ReviewUndoHistory
    let focus: FocusState<Int?>.Binding
    let fieldID: Int

    private var editKey: String { "collection-name-\(fieldID)" }

    private var text: Binding<String> {
        Binding(
            get: { name },
            set: { value in
                history.beginFieldEdit(editKey, $name, onReplay: {})
                name = value
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(prompt, text: text)
                .textFieldStyle(.roundedBorder)
                .focused(focus, equals: fieldID)
                .onChange(of: focus.wrappedValue) { previous, current in
                    if previous == fieldID, current != fieldID { history.finishFieldEdit(editKey) }
                }
                .onSubmit {
                    if CollectionSegmenter.isFilingName(name) {
                        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    history.finishFieldEdit(editKey)
                    focus.wrappedValue = nil
                }
            if !CollectionSegmenter.isFilingName(name) {
                Text("Enter one folder name. Slashes, colons, . and .. are reserved.")
                    .accessibilityIdentifier("ap.collectionName.invalid")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
        }
    }
}

struct CollectionReviewRow: View {
    let item: CollectionReviewItem
    let name: Binding<String>
    let history: ReviewUndoHistory
    let focus: FocusState<Int?>.Binding

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ReviewLabelPhoto(url: item.fileURL, rotationDegrees: item.rotationDegrees)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 8) {
                Text(item.fileName)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.fileName)
                CollectionNameField(prompt: "Collection name", name: name,
                                    history: history, focus: focus, fieldID: item.fileIndex)
            }
            .frame(width: 260, alignment: .leading)
        }
        .padding(8)
        .background(Color.red.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
