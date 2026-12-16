import SwiftUI
import ArchiveCoreUI
import ProcessorCore
import UniformTypeIdentifiers
import PDFKit
import ImageIO

// MARK: - Document Segmentation Review Sheet

struct DocumentSegmentReviewSheet: View {
    @ObservedObject var processor: OCRProcessor
    @State private var localHistory = ReviewUndoHistory()
    private var history: ReviewUndoHistory {
        if rotationOnly, let review = processor.heldRotationReview { return review.history }
        return processor.earlyPageReview?.history ?? processor.windowBoundaryReview?.history ?? localHistory
    }
    @State private var thumbnailSize: CGFloat = 400
    @State private var displayedRotation: [DocumentReviewItem.ID: Int] = [:]
    @State private var focusedIndex: Int = 0
    @State private var pagePreview: URL?
    @State private var showsFilter = false
    @State private var query = ""
    @State private var filterFocused = false
    /// Owner call 33: enclosures whose OCR-proposed cover a split or an edit changed, refreshed when a row's class or
    /// removal changes rather than on every redraw.
    @State private var coverOptions: [Int: OCRProcessor.EnclosureCoverOptions] = [:]
    private var coverSignature: [String] {
        ["\(showDocClasses)\(rotationOnly)\(processor.documentReviewFiles.count)"]
            + processor.documentReviewItems.map { "\($0.classification?.rawValue ?? "-")\($0.markedForRemoval)" }
    }
    private func refreshCoverOptions() {
        coverOptions = showDocClasses && !rotationOnly ? processor.enclosureCoverOptions() : [:]
    }
    /// The window itself takes the keys (W40.fix-processor-review-keys): `onKeyPress` reaches only a focused view
    /// or its ancestors, and nothing else in this window is focusable, so without it every key fell through.
    @FocusState private var keysFocused: Bool

    /// Whether New-Document / Continuation options are offered (only when merging or tagging by segment).
    private var showDocClasses: Bool { processor.reviewShowsDocumentClasses }
    /// When true this is the dedicated rotation-review pass — show only the rotation control.
    private var rotationOnly: Bool { processor.reviewRotationOnly }
    private var undoScope: ReviewUndoHistory.Scope {
        rotationOnly && processor.heldRotationReview != nil ? .rotation : .all
    }

    private var removedCount: Int {
        processor.documentReviewItems.filter { $0.markedForRemoval }.count
    }

    private var footerSummary: String {
        let active = processor.visibleDocumentReviewIndices.map { processor.documentReviewItems[$0] }
            .filter { !$0.markedForRemoval }
        if rotationOnly {
            let rotated = active.filter { $0.rotationDegrees % 360 != 0 }.count
            let n = active.count
            return "\(n) page\(n == 1 ? "" : "s")" + (rotated > 0 ? ", \(rotated) rotated" : "")
        }
        var parts: [String] = []
        if showDocClasses {
            let n = active.filter { $0.classification == .documentStart }.count
            let c = active.filter { $0.classification == .documentContinuation }.count
            parts.append("\(n) new document\(n == 1 ? "" : "s")")
            parts.append("\(c) continuation\(c == 1 ? "" : "s")")
        } else {
            let docs = active.filter { $0.classification != .boxLabel && $0.classification != .folderLabel }.count
            parts.append("\(docs) document\(docs == 1 ? "" : "s")")
        }
        let boxes = active.filter { $0.classification == .boxLabel }.count
        let folders = active.filter { $0.classification == .folderLabel }.count
        if boxes > 0 { parts.append("\(boxes) box\(boxes == 1 ? "" : "es")") }
        if folders > 0 { parts.append("\(folders) folder\(folders == 1 ? "" : "s")") }
        if removedCount > 0 { parts.append("\(removedCount) removed") }
        return parts.joined(separator: ", ")
    }

    private func reviewCoverBinding(_ options: OCRProcessor.EnclosureCoverOptions) -> Binding<String> {
        let processor = processor
        let path = options.enclosurePath
        let choice = history.tracking(Binding(
            get: { processor.enclosureCoverChoices[path] },
            set: { processor.setDraftEnclosureCover($0, for: path) }
        ))
        return Binding(
            get: {
                let chosen = processor.enclosureCover(for: path)
                return options.covers.contains { $0.path == chosen } ? chosen : ""
            },
            set: { choice.wrappedValue = $0 }
        )
    }

    private func reviewItem(at index: Int) -> Binding<DocumentReviewItem> {
        let processor = processor
        if rotationOnly, processor.heldRotationReview != nil {
            return Binding(get: { processor.documentReviewItems[index] },
                           set: { processor.selectHeldRotation($0, at: index) })
        }
        return history.tracking(Binding(
            get: { processor.documentReviewItems[index] },
            set: { processor.setDocumentReviewItem($0, at: index) }
        ))
    }

    /// Keep the initial orientation even as the user turns the photo or replays an edit.
    private func captureDisplayedRotation() {
        displayedRotation = Dictionary(uniqueKeysWithValues: processor.documentReviewItems.map { ($0.id, $0.rotationDegrees) })
    }

    private var focusedItem: Binding<DocumentReviewItem> {
        reviewItem(at: focusedIndex)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rotationOnly ? "Review Rotation" : "Document Segmentation Review")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text(rotationOnly
                         ? "0° keeps the starting orientation · ← → or [ ] Rotate · ↑ ↓ Move · Return Confirm"
                         : (showDocClasses
                            ? "Keys: 1=New Doc  2=Continuation  3=Box  4=Folder  X=Remove  \u{2191}\u{2193}=Navigate  Return=Confirm"
                            : "Keys: 3=Box  4=Folder  X=Remove  \u{2191}\u{2193}=Navigate  Return=Confirm"))
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                Spacer()
            }
            .padding()

            Divider()

            // Thumbnail size slider
            HStack(spacing: 8) {
                Image(systemName: "photo.artframe")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Slider(value: $thumbnailSize, in: 60...800, step: 10) { editing in
                    if !editing { reclaimKeys() }
                }
                Image(systemName: "photo.artframe")
                    .font(.body)
                    .foregroundStyle(.secondary)
                Text("\(Int(thumbnailSize))px")
                    .font(.caption2)
                    .foregroundStyle(.primary)
                    .frame(width: 40)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            Divider()

            // W36.seg-opt-review: after the flagged pass, how many errors a skim is for (from the figures).
            if let note = processor.reviewSkimNote, !rotationOnly {
                Label(note, systemImage: "info.circle")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.08))
                    .accessibilityIdentifier("segmentReview.skimNote")
                Divider()
            }

            if showsFilter {
                NavigationFilter("Filter Review Pages", query: $query, focus: $filterFocused,
                                 resume: focusPages, close: closeFilter)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
            }

            // Document list
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if visibleIndices.isEmpty { Text("No matching pages").foregroundStyle(.secondary) }
                        ForEach(visibleIndices, id: \.self) { idx in
                            let options = coverOptions[processor.documentReviewItems[idx].fileIndex]
                            DocumentReviewRow(
                                item: reviewItem(at: idx),
                                thumbnailSize: thumbnailSize,
                                isFocused: idx == focusedIndex,
                                showDocumentClasses: showDocClasses,
                                rotationOnly: rotationOnly,
                                displayedRotation: displayedRotation[processor.documentReviewItems[idx].id] ?? 0,
                                fixedFacingPage: processor.facingPageURLs.contains(processor.documentReviewItems[idx].fileURL),
                                checked: processor.reviewCheckedFileIndices.contains(
                                    processor.documentReviewItems[idx].fileIndex),
                                coverOptions: options,
                                coverChoice: options.map(reviewCoverBinding)
                            )
                            .id(idx)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("ap.segmentReview.page.\(idx + 1)")
                            .accessibilityAddTraits(idx == focusedIndex ? .isSelected : [])
                            // A click anywhere in a row, its radios included, makes it the row the keys act on
                            // and gives the keys back to the window.
                            .simultaneousGesture(TapGesture().onEnded { focusedIndex = idx; reclaimKeys() })
                        }
                    }
                    .padding()
                }
                .onChange(of: rotationOnly) { _, isRotation in
                    if isRotation { captureDisplayedRotation() }
                    focusedIndex = visibleIndices.first ?? 0
                    keysFocused = true
                    scrollProxy.scrollTo(focusedIndex, anchor: .center)
                }
                .onChange(of: focusedIndex) { _, newIndex in
                    withAnimation {
                        scrollProxy.scrollTo(newIndex, anchor: .center)
                    }
                }
            }

            Divider()

            // Footer
            HStack {
                Text(footerSummary)
                    .font(.caption)
                    .foregroundStyle(.primary)
                Spacer()
                ReviewUndoButtons(history: history, scope: undoScope)
                Button("Cancel") {
                    confirmDiscardRun("Your review progress will be lost.") { processor.cancel() }
                }
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                Button("Confirm") {
                    processor.confirmDocumentReview()
                }
                .prominentButtonStyle()
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [])
            }
            .padding()
        }
        .frame(minWidth: 760, idealWidth: 1400, maxWidth: .infinity, minHeight: 480, idealHeight: 980, maxHeight: .infinity)
        .focusable(true)
        .focusEffectDisabled()
        .focused($keysFocused)
        .onAppear {
            focusedIndex = visibleIndices.first ?? 0
            keysFocused = true
            if rotationOnly { captureDisplayedRotation() }
            refreshCoverOptions()
        }
        .windowNavigation(navigation, contentFocused: keysFocused, filterFocused: filterFocused)
        .filePreviewSheet($pagePreview, onDismiss: focusPages)
        .onChange(of: coverSignature) { _, _ in refreshCoverOptions() }
        .onKeyPress(characters: CharacterSet(charactersIn: "zZ")) {
            history.handleKey($0, in: undoScope)
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            move(press.key == .upArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if rotationOnly, visibleIndices.contains(focusedIndex) {
                let delta = press.key == .leftArrow ? 270 : 90
                focusedItem.rotationDegrees.wrappedValue = (focusedItem.rotationDegrees.wrappedValue + delta) % 360
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "1")) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if !rotationOnly, showDocClasses, visibleIndices.contains(focusedIndex) {
                focusedItem.classification.wrappedValue = .documentStart
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "2")) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if !rotationOnly, showDocClasses, visibleIndices.contains(focusedIndex) {
                focusedItem.classification.wrappedValue = .documentContinuation
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "xX")) { press in
            guard keysFocused, press.modifiers.subtracting(.shift).isEmpty else { return .ignored }
            if !rotationOnly, visibleIndices.contains(focusedIndex) {
                focusedItem.markedForRemoval.wrappedValue.toggle()
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "3")) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if !rotationOnly, visibleIndices.contains(focusedIndex) {
                focusedItem.classification.wrappedValue = .boxLabel
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "4")) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if !rotationOnly, visibleIndices.contains(focusedIndex) {
                focusedItem.classification.wrappedValue = .folderLabel
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "[")) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if rotationOnly, visibleIndices.contains(focusedIndex) {
                let current = processor.documentReviewItems[focusedIndex].rotationDegrees
                focusedItem.rotationDegrees.wrappedValue = (current - 90 + 360) % 360
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "]")) { press in
            guard keysFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            if rotationOnly, visibleIndices.contains(focusedIndex) {
                focusedItem.rotationDegrees.wrappedValue = (focusedItem.rotationDegrees.wrappedValue + 90) % 360
            }
            return .handled
        }
        // Return confirms and moves past the dialog; Escape cancels the run. (The window is a bare
        // NSWindow, so the Confirm/Cancel button key-equivalents don't fire — handle keys here.)
        .onKeyPress(.return) {
            guard keysFocused, !TextEditingGuard.isEditingText else { return .ignored }
            processor.confirmDocumentReview()
            return .handled
        }
        .onKeyPress(.escape) {
            guard !TextEditingGuard.isEditingText else { return .ignored }
            if keysFocused {
                confirmDiscardRun("Your review progress will be lost.") { processor.cancel() }
            } else {
                focusPages()
            }
            return .handled
        }
    }

    private var visibleIndices: [Int] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return processor.visibleDocumentReviewIndices.filter {
            query.isEmpty || processor.documentReviewItems[$0].fileName.localizedStandardContains(query)
        }
    }

    private var navigation: WindowNavigation.Actions {
        var commands: WindowNavigation.Actions = [.find: {
                keysFocused = false
                showsFilter = true
                filterFocused = true
            }]
        let order = visibleIndices
        if ProcessorNavigation.neighbor(in: order, from: focusedIndex, by: -1) != nil {
            commands[.previousItem] = { move(-1) }
        }
        if ProcessorNavigation.neighbor(in: order, from: focusedIndex, by: 1) != nil {
            commands[.nextItem] = { move(1) }
        }
        if visibleIndices.contains(focusedIndex) {
            commands[.preview] = { pagePreview = processor.documentReviewItems[focusedIndex].fileURL }
        }
        if showsFilter { commands[.escape] = closeFilter }
        return commands
    }

    private func move(_ offset: Int) {
        if let next = ProcessorNavigation.neighbor(in: visibleIndices, from: focusedIndex, by: offset) {
            focusPages()
            focusedIndex = next
        }
    }

    /// A slider or radio button takes first responder without changing `keysFocused`, which stays true, so setting it
    /// true again does nothing and the keys work for one press at most (W50.beta2-proc-r5-rotation-and-review-keys).
    /// Dropping the flag and raising it on the next turn makes SwiftUI hand the window its focus back.
    private func reclaimKeys() {
        keysFocused = false
        DispatchQueue.main.async { keysFocused = true }
    }

    private func focusPages() {
        filterFocused = false
        keysFocused = true
    }

    private func closeFilter() {
        guard filterFocused || !TextEditingGuard.isEditingText else { return }
        showsFilter = false
        query = ""
        focusPages()
    }
}

struct DocumentReviewRow: View {
    @Binding var item: DocumentReviewItem
    let thumbnailSize: CGFloat
    var isFocused: Bool = false
    var showDocumentClasses: Bool = true
    /// Dedicated rotation-review pass: show only the rotation control, no classification/remove.
    var rotationOnly: Bool = false
    var displayedRotation = 0
    var fixedFacingPage = false
    /// The user answered the flagged boundary before this page (W36.seg-opt-review).
    var checked: Bool = false
    /// W49.proc-s047-cover-select — set on the first page of an enclosure whose OCR-proposed cover no longer
    /// stands: the documents the user may name as its cover, and the choice ("" = none).
    var coverOptions: OCRProcessor.EnclosureCoverOptions? = nil
    var coverChoice: Binding<String>? = nil
    @State private var loadedImage: NSImage?

    private var rowBackground: Color {
        // Rotation-only review: we're checking orientation, not classification — keep every row
        // neutral so box/folder color themes don't distract.
        if rotationOnly { return Color.gray.opacity(0.10) }
        if item.markedForRemoval { return Color.secondary.opacity(0.10) }
        switch item.classification {
        case .boxLabel: return Color.red.opacity(0.12)
        case .folderLabel: return Color.purple.opacity(0.12)
        case .documentStart: return showDocumentClasses ? Color.blue.opacity(0.12) : Color.gray.opacity(0.10)
        case .documentContinuation: return showDocumentClasses ? Color.green.opacity(0.12) : Color.gray.opacity(0.10)
        case .none: return Color.gray.opacity(0.10)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            // Thumbnail (rotated to match current rotation setting)
            thumbnail
                .frame(width: thumbnailSize, height: thumbnailSize)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .opacity(item.markedForRemoval ? 0.4 : 1)

            // Classification radio buttons (hidden in the dedicated rotation-review pass).
            if !rotationOnly {
                VStack(alignment: .leading, spacing: 6) {
                    if showDocumentClasses {
                        radioButton(label: "1 New Document", selected: item.classification == .documentStart) {
                            item.classification = .documentStart
                        }
                        radioButton(label: "2 Continuation", selected: item.classification == .documentContinuation) {
                            item.classification = .documentContinuation
                        }
                    } else {
                        // Segmentation is irrelevant here — a page is either a plain document or a box/folder label.
                        radioButton(label: "Document", selected: item.classification == .documentStart || item.classification == .documentContinuation || item.classification == nil) {
                            item.classification = .documentStart
                        }
                    }
                    radioButton(label: "3 Box", selected: item.classification == .boxLabel) {
                        item.classification = .boxLabel
                    }
                    radioButton(label: "4 Folder", selected: item.classification == .folderLabel) {
                        item.classification = .folderLabel
                    }
                    if checked {
                        Label("Checked", systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .help("You answered the flagged boundary before this page.")
                    }
                }
                .frame(width: 130)
                .disabled(item.markedForRemoval)
            }

            VStack(alignment: .leading, spacing: 8) {
                // Filename
                Text(item.fileName)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .strikethrough(item.markedForRemoval)
                    .frame(minWidth: 180, alignment: .leading)

                if !rotationOnly, let coverOptions, let coverChoice, item.classification == .documentStart {
                    Picker("Sent with:", selection: coverChoice) {
                        Text("No covering letter").tag("")
                        ForEach(coverOptions.covers, id: \.path) { cover in
                            Text(cover.name).tag(cover.path)
                        }
                    }
                    .font(.caption)
                    .frame(maxWidth: 320)
                    .disabled(item.markedForRemoval)
                    .accessibilityIdentifier("enclosureCoverPicker")
                    .help("The OCR read this page as an enclosure, but the letter it came with has changed. "
                          + "Choose the letter it was sent with to give it that letter's date as Sent With, "
                          + "or leave it with no covering letter.")
                }

                // Rotation radio buttons — only in the dedicated rotation-review pass.
                if rotationOnly && fixedFacingPage {
                    Text("Orientation set with facing pages").font(.caption).foregroundStyle(.secondary)
                } else if rotationOnly {
                    HStack(spacing: 8) {
                        Text("Rotate:")
                            .font(.caption)
                            .foregroundStyle(.primary)
                        rotationRadio(label: "0°", degrees: 0)
                        rotationRadio(label: "90°", degrees: 90)
                        rotationRadio(label: "180°", degrees: 180)
                        rotationRadio(label: "270°", degrees: 270)
                    }
                }
            }

            Spacer()

            // Remove / restore button (segmentation review only).
            if !rotationOnly && !fixedFacingPage {
                Button {
                    item.markedForRemoval.toggle()
                } label: {
                    Image(systemName: item.markedForRemoval ? "arrow.uturn.backward.circle" : "trash")
                        .foregroundStyle(item.markedForRemoval ? Color.accentColor : .red)
                        .font(.body)
                }
                .buttonStyle(.plain)
                .help(item.markedForRemoval ? "Restore this photo" : "Remove this photo from output")
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(rowBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isFocused ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func rotationRadio(label: String, degrees: Int) -> some View {
        let absoluteDegrees = ((displayedRotation + degrees) % 360 + 360) % 360
        let selected = ((item.rotationDegrees % 360) + 360) % 360 == absoluteDegrees
        return Button {
            item.rotationDegrees = absoluteDegrees
        } label: {
            HStack(spacing: 3) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? .primary : .secondary)
                    .accessibilityHidden(true)
                    .font(.system(size: 10))
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var thumbnail: some View {
        Group {
            if let loadedImage {
                // Show the entire image (fit, not fill/crop) so nothing is cut off during review.
                Image(nsImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .rotationEffect(.degrees(Double(item.rotationDegrees)))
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
        // Decode off the main thread so filling the review pane never blocks the UI.
        .task(id: item.fileURL) {
            loadedImage = await Self.loadThumbnailAsync(url: item.fileURL, maxSize: 1000)
        }
    }

    /// Decode a thumbnail off the main actor (image case) and return an NSImage on the caller's
    /// actor — prevents a burst of synchronous decodes from beachballing the review pane.
    private static func loadThumbnailAsync(url: URL, maxSize: Int) async -> NSImage? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFKit.PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
            return page.thumbnail(of: NSSize(width: maxSize, height: maxSize), for: .mediaBox)
        }
        return await ArchiveThumbnail.loadImageThumbnail(url: url, maxSize: maxSize)
    }

    private func radioButton(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? .primary : .secondary)
                    .font(.system(size: 12))
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
    }
}

