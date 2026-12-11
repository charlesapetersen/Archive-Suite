import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import ImageIO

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
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(processor.collectionReviewItems) { item in
                            CollectionReviewRow(item: item, name: nameBinding(for: item.fileURL, fallback: item.collectionName),
                                                history: history, focus: $focusedName)
                        }
                    }
                    .padding()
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
        .onAppear {
            DispatchQueue.main.async {
                if let window = NSApp.keyWindow {
                    window.styleMask.insert(.resizable)
                }
            }
        }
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
    @State private var loadedImage: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            // Thumbnail
            thumbnail
                .frame(width: 180, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            // Filename
            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Box")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.red.opacity(0.15))
                    .foregroundStyle(.primary)
                    .clipShape(Capsule())
            }
            .frame(minWidth: 180, alignment: .leading)

            Spacer(minLength: 0)

            // Collection name (editable)
            CollectionNameField(prompt: "Collection name", name: name,
                                history: history, focus: focus, fieldID: item.fileIndex)
                .frame(idealWidth: 280, maxWidth: 280)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color.red.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var thumbnail: some View {
        Group {
            if let loadedImage {
                Image(nsImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.1))
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
            }
        }
        // Decode off the main thread so the collection-review pane fills without stalling.
        // Keyed on URL + rotation so it re-renders if either changes; shows the CORRECTED orientation.
        .task(id: "\(item.fileURL.path)#\(item.rotationDegrees)") {
            loadedImage = await Self.loadThumbnailAsync(url: item.fileURL, maxSize: 500, rotationDegrees: item.rotationDegrees)
        }
    }

    private static func loadThumbnailAsync(url: URL, maxSize: Int, rotationDegrees: Int) async -> NSImage? {
        let base: NSImage?
        if url.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFKit.PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
            base = page.thumbnail(of: NSSize(width: maxSize, height: maxSize), for: .mediaBox)
        } else {
            base = await ArchiveThumbnail.loadImageThumbnail(url: url, maxSize: maxSize)
        }
        guard let img = base else { return nil }
        // Bake in the correction so the box label displays upright (matches the PDF/exported output).
        guard rotationDegrees % 360 != 0,
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let rotated = ImageEncoding.rotate(cg, byDegreesClockwise: rotationDegrees) else { return img }
        return NSImage(cgImage: rotated, size: NSSize(width: rotated.width, height: rotated.height))
    }
}

