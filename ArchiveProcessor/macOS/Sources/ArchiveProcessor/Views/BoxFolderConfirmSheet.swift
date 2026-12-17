import SwiftUI
import AppKit

/// Final confirmation of every box/folder identification, shown after the document
/// segmentation (rotation) review. The user can reclassify anything that is actually a
/// document. Reclassifications are applied back into jobs by the processor.
struct BoxFolderConfirmSheet: View {
    @ObservedObject var processor: OCRProcessor
    @State private var localHistory = ReviewUndoHistory()
    @State private var focusedID: DocumentReviewItem.ID?
    @FocusState private var keysFocused: Bool
    private var retainedWindow: WindowBoundaryReview? {
        processor.windowBoundaryReview.flatMap { $0.retainsTaggingReview ? $0 : nil }
    }
    private var history: ReviewUndoHistory { processor.earlyPageReview?.history ?? retainedWindow?.history ?? localHistory }

    private func reviewItem(_ item: DocumentReviewItem) -> Binding<DocumentReviewItem> {
        let processor = processor
        if let retainedWindow {
            let current = { [weak processor] in processor?.boxFolderConfirmItems.first { $0.id == item.id } }
            let apply: (DocumentReviewItem) -> Bool = { [weak processor] in processor?.setRetainedWindowLabel($0) ?? false }
            return Binding(
                get: { current() ?? item },
                set: { [weak retainedWindow] edited in
                    guard let retainedWindow, let previous = current(), apply(edited) else { return }
                    retainedWindow.history.recordDecision(labelRowID: item.id,
                                                          undo: { apply(previous) }, redo: { apply(edited) })
                }
            )
        }
        return history.tracking(Binding(
            get: { processor.boxFolderConfirmItems.first { $0.id == item.id } ?? item },
            set: { processor.setBoxFolderReviewItem($0) }
        ), labelRowID: item.id)
    }

    private var boxCount: Int {
        processor.boxFolderConfirmItems.filter { $0.classification == .boxLabel }.count
    }
    private var folderCount: Int {
        processor.boxFolderConfirmItems.filter { $0.classification == .folderLabel }.count
    }

    private var sections: [BoxFolderConfidenceSection: [DocumentReviewItem]] {
        Dictionary(grouping: processor.boxFolderConfirmItems, by: \.labelConfidenceSection)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Confirm Box & Folder Labels")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("Verify each identification. Choose “Not a label” for anything that is actually a document.")
                        .font(.caption)
                    Text("↑ ↓ Move · B or 3 Box · F or 4 Folder · D, X or 1 Not a label · Return Confirm")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(BoxFolderConfidenceSection.allCases, id: \.self) { section in
                            if section == .high { Divider().padding(.vertical, 8) }
                            Text(section.title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            if let items = sections[section] {
                                ForEach(items) { item in
                                    BoxFolderConfirmRow(item: reviewItem(item), isFocused: item.id == focusedID)
                                        .id(item.id)
                                        .simultaneousGesture(TapGesture().onEnded {
                                            focusedID = item.id
                                            reclaimKeys()
                                        })
                                }
                            } else {
                                Text("No labels in this section")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding()
                }
                .onChange(of: focusedID) { _, id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }

            Divider()

            HStack {
                Text("\(boxCount) box\(boxCount == 1 ? "" : "es"), \(folderCount) folder\(folderCount == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.primary)
                Spacer()
                if processor.canReopenSegmentationReview {
                    Button("Back to Segmentation") { processor.reopenSegmentationReview() }
                }
                ReviewUndoButtons(history: history, scope: retainedWindow == nil ? .all : .labelsAndRotation)
                ReviewStopButton(processor: processor)
                Button("Confirm") {
                    processor.confirmBoxFolderReview()
                }
                .prominentButtonStyle()
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [])
            }
            .padding()
        }
        .frame(minWidth: 700, idealWidth: 1000, maxWidth: .infinity, minHeight: 500, idealHeight: 800, maxHeight: .infinity)
        .focusable(true)
        .focusEffectDisabled()
        .focused($keysFocused)
        .onAppear {
            focusedID = focusedID ?? visibleIDs.first
            keysFocused = true
        }
        // Up/Down move between rows; B/3 Box, F/4 Folder, D/X/1 Not a label (document) — matching the digit map in Document Segmentation Review (S-309); Return confirms.
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            move(press.key == .upArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "3bB")) { press in classify(.boxLabel, press) }
        .onKeyPress(characters: CharacterSet(charactersIn: "4fF")) { press in classify(.folderLabel, press) }
        .onKeyPress(characters: CharacterSet(charactersIn: "1dDxX")) { press in classify(.documentStart, press) }
        .onKeyPress(.return) {
            guard keysFocused, !TextEditingGuard.isEditingText else { return .ignored }
            processor.confirmBoxFolderReview()
            return .handled
        }
    }

    static func classification(forKey key: Character) -> DocumentClassification? {
        switch key {
        case "3", "b", "B": return .boxLabel
        case "4", "f", "F": return .folderLabel
        case "1", "d", "D", "x", "X": return .documentStart
        default: return nil
        }
    }

    private var focusedItem: DocumentReviewItem? {
        processor.boxFolderConfirmItems.first { $0.id == focusedID }
    }

    private func classify(_ classification: DocumentClassification, _ press: KeyPress) -> KeyPress.Result {
        guard keysFocused, press.modifiers.subtracting(.shift).isEmpty, !TextEditingGuard.isEditingText,
              let item = focusedItem else { return .ignored }
        let edited = reviewItem(item)
        edited.wrappedValue.classification = classification
        return .handled
    }

    private var visibleIDs: [DocumentReviewItem.ID] {
        BoxFolderConfidenceSection.allCases.flatMap { sections[$0, default: []].map(\.id) }
    }

    private func move(_ offset: Int) {
        let ids = visibleIDs
        guard !ids.isEmpty else { return }
        let current = focusedID.flatMap { ids.firstIndex(of: $0) } ?? (offset > 0 ? -1 : ids.count)
        focusedID = ids[min(max(current + offset, 0), ids.count - 1)]
        reclaimKeys()
    }

    /// A radio button takes first responder without changing `keysFocused`; drop and re-raise it so the keys return.
    private func reclaimKeys() {
        keysFocused = false
        DispatchQueue.main.async { keysFocused = true }
    }
}

struct BoxFolderConfirmRow: View {
    @Binding var item: DocumentReviewItem
    var isFocused = false

    private var rowBackground: Color {
        switch item.classification {
        case .boxLabel: return Color.red.opacity(0.10)
        case .folderLabel: return Color.purple.opacity(0.10)
        default: return Color.gray.opacity(0.08)
        }
    }

    var body: some View {
        HStack(spacing: 16) {
            ReviewLabelPhoto(url: item.fileURL, rotationDegrees: item.rotationDegrees)
                .frame(width: 320, height: 300)

            VStack(alignment: .leading, spacing: 10) {
                Text(item.fileName)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Picker("", selection: Binding(
                    get: { item.classification ?? .documentStart },
                    set: { item.classification = $0 }
                )) {
                    Text("Box").tag(DocumentClassification.boxLabel)
                    Text("Folder").tag(DocumentClassification.folderLabel)
                    Text("Not a label (document)").tag(DocumentClassification.documentStart)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            Spacer()
        }
        .padding(10)
        .background(rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: isFocused ? 2 : 0))
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}
