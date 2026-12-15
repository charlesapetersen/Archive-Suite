import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI
import ProcessorCore

/// The Process Files review, with a scan pane and editable metadata for one document at a time.
struct ManualTaggingReviewView: View {
    @ObservedObject var processor: OCRProcessor
    @State private var selectedImage: Int?
    @State private var showPreview = false
    @State private var zoom: CGFloat = 1
    @State private var resetZoom = 0
    @State private var localHistory = ReviewUndoHistory()
    @FocusState private var canvasFocused: Bool
    @FocusState private var expandedPreviewFocused: Bool

    private var focusedImage: Int {
        selectedImage ?? currentImages.firstIndex { !$0.isContext } ?? 0
    }

    private var history: ReviewUndoHistory { processor.manualTaggingReview?.history ?? localHistory }
    private var count: Int { processor.manualTagSegments.count }
    private var isLast: Bool { processor.currentManualIndex >= count - 1 }
    /// W37: the current card's dates can be saved — no unreadable typed date, no invalid Sent-with value
    /// (Next/Finish refuse otherwise).
    private var currentDatesValid: Bool {
        guard processor.currentManualIndex < count else { return true }
        return processor.manualTagSegments[processor.currentManualIndex].datesAreValid
    }
    private var currentImages: [ManualTagImage] {
        guard processor.currentManualIndex < count else { return [] }
        return processor.manualTagSegments[processor.currentManualIndex].images
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Segment \(min(processor.currentManualIndex + 1, count)) of \(count)")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()

            Divider()

            if processor.currentManualIndex < count {
                let cardIdx = processor.currentManualIndex
                let draft = reviewDraft(at: cardIdx)
                HSplitView {
                    scanPane
                        .frame(minWidth: 300, idealWidth: 720)
                        .focusable()
                        .focusEffectDisabled()
                        .focused($canvasFocused)
                        .onKeyPress(.leftArrow) { moveFocusedImage(-1); return .handled }
                        .onKeyPress(.rightArrow) { moveFocusedImage(1); return .handled }
                    ManualTagSegmentView(
                        segment: cardBinding(at: cardIdx),
                        history: history,
                        draft: draft,
                        dayFirst: DateRoute.dayFirstSetting(processor.activeResolvedSettings?.values),
                        onReplay: { [processor] in processor.revisitManualTaggingCard(cardIdx, revising: [cardIdx]) },
                        coverOptions: processor.manualCoverOptions(forCardAt: cardIdx),
                        onSelectCover: { chooseCover($0, at: cardIdx) }
                    )
                    .id(processor.manualTagSegments[cardIdx].id)
                    .frame(minWidth: 350, idealWidth: 400)
                }
                .accessibilityHidden(showPreview)
                .disabled(showPreview)
            } else {
                Spacer()
            }

            Divider()

            HStack {
                Button("Back") {
                    history.finishFieldEdit()
                    processor.previousManualSegment()
                }
                    .disabled(processor.currentManualIndex == 0)
                Spacer()
                ReviewUndoButtons(history: history, usesKeyboardShortcuts: false)
                    .disabled(!currentDatesValid)
                ReviewStopButton(processor: processor)
                Button(isLast ? "Finish" : "Next") {
                    history.finishFieldEdit()
                    processor.advanceManualSegment()
                }
                    .disabled(!currentDatesValid)
                    .prominentButtonStyle()
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: [])
                if processor.manualTaggingReview?.reopened == true, !isLast {
                    Button("Review Collection Names") {
                        history.finishFieldEdit()
                        processor.finishManualTagging()
                    }
                    .disabled(!currentDatesValid)
                }
            }
            .padding()
        }
        .frame(minWidth: 700, idealWidth: 1150, maxWidth: .infinity, minHeight: 480, idealHeight: 750, maxHeight: .infinity)
        .overlay {
            if showPreview, focusedImage < currentImages.count {
                quickLookOverlay
            }
        }
        .onKeyPress(.escape) {
            guard showPreview else { return .ignored }
            showPreview = false
            canvasFocused = true
            return .handled
        }
        .onKeyPress(characters: ["z", "Z"]) { press in
            guard currentDatesValid, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            return history.handleKey(press)
        }
        .windowNavigation(pageNavigation, contentFocused: canvasFocused || expandedPreviewFocused)
        .onAppear {
            SystemTagsProvider.shared.warmUp()
            canvasFocused = true
        }
        .onChange(of: processor.currentManualIndex) { _, _ in
            selectedImage = nil
            fitScan()
            showPreview = false
            canvasFocused = true
        }
    }

    private func reviewDraft(at index: Int) -> ReviewUndoHistory.Draft {
        let id = processor.manualTagSegments[index].id
        return ReviewUndoHistory.Draft(id: id, prepareReplay: { [weak processor] in
            processor?.canSetManualTaggingCard(id, at: index) == true
        })
    }

    private func cardBinding(at index: Int) -> Binding<ManualTagSegment> {
        let initial = processor.manualTagSegments[index]
        return Binding(
            get: { [weak processor] in
                guard let processor, processor.manualTagSegments.indices.contains(index),
                      processor.manualTagSegments[index].id == initial.id else { return initial }
                return processor.manualTagSegments[index]
            },
            set: { [weak processor] value in
                guard let processor, processor.canSetManualTaggingCard(initial.id, at: index) else { return }
                processor.manualTagSegments[index] = value
            }
        )
    }

    private func chooseCover(_ cover: Int?, at index: Int) {
        history.finishFieldEdit()
        let cardID = processor.manualTagSegments[index].id
        let old = processor.manualTagSegments.map(\.enclosureOfSegmentIndex)
        processor.setManualEnclosureCover(cover, forCardAt: index)
        let new = processor.manualTagSegments.map(\.enclosureOfSegmentIndex)
        let changed = old.indices.filter { old[$0] != new[$0] }
        guard !changed.isEmpty else { return }
        let previous = Dictionary(uniqueKeysWithValues: changed.map { ($0, old[$0]) })
        let selected = Dictionary(uniqueKeysWithValues: changed.map { ($0, new[$0]) })
        let choice: Binding<[Int: Int?]> = Binding(
            get: { [processor] in
                Dictionary(uniqueKeysWithValues: changed.filter { processor.manualTagSegments.indices.contains($0) }
                    .map { ($0, processor.manualTagSegments[$0].enclosureOfSegmentIndex) })
            },
            set: { [processor] in
                guard processor.canSetManualTaggingCard(cardID, at: index),
                      changed.allSatisfy(processor.manualTagSegments.indices.contains) else { return }
                processor.restoreManualEnclosureCovers($0)
            }
        )
        history.record(choice, from: previous, to: selected, draftScope: reviewDraft(at: index)) { [processor] in
            processor.revisitManualTaggingCard(index, revising: changed)
        }
        if !processor.persistManualTaggingProgress(completed: false, cardIndices: changed, revisingSavedCardsOnly: true) {
            processor.stopAfterReviewSaveFailure()
        }
    }

    private var pageNavigation: WindowNavigation.Actions {
        guard !currentImages.isEmpty else { return [:] }
        var commands: WindowNavigation.Actions = [
            .previousItem: { moveFocusedImage(-1) },
            .nextItem: { moveFocusedImage(1) },
            .preview: {
                showPreview.toggle()
                if !showPreview { canvasFocused = true }
            },
        ]
        if showPreview { commands[.escape] = { showPreview = false; canvasFocused = true } }
        return commands
    }

    private func moveFocusedImage(_ delta: Int) {
        let n = focusedImage + delta
        if currentImages.indices.contains(n) { selectImage(n) }
    }

    private func selectImage(_ index: Int) {
        if focusedImage != index {
            selectedImage = index
            fitScan()
        }
        if showPreview { expandedPreviewFocused = true }
        else { canvasFocused = true }
    }

    private func fitScan() {
        zoom = 1
        resetZoom += 1
    }

    private func stepZoom(_ factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.15)) {
            zoom = ZoomableImageView.clampZoom(zoom * factor)
        }
    }

    private var imageCaption: String {
        let image = currentImages[focusedImage]
        return image.isContext ? "Context — previous box/folder (not tagged)" : "Active document"
    }

    private var scanPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if currentImages.indices.contains(focusedImage) {
                scanHeader
                    .padding(10)
                if showPreview { Color.clear }
                else { scan }
                if currentImages.count > 1 {
                    filmstrip
                }
            } else {
                ContentUnavailableView("No scan available", systemImage: "photo")
            }
        }
    }

    private var zoomPercent: String {
        Double(zoom).formatted(.percent.precision(.fractionLength(0)))
    }

    private var scanHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(imageCaption)
                    .font(.callout.weight(.semibold))
                    .accessibilityIdentifier("ap.manual.scan.role")
                Text(currentImages[focusedImage].url.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Button("Zoom out", systemImage: "minus.magnifyingglass") { stepZoom(1 / 1.3) }
                .labelStyle(.iconOnly)
                .keyboardShortcut("-", modifiers: .command)
                .help("Zoom out (⌘−)")
                .accessibilityIdentifier("ap.manual.zoom.out")
            Button { fitScan() } label: {
                Text(zoomPercent).monospacedDigit()
            }
            .keyboardShortcut("0", modifiers: .command)
            .help("Fit scan to window (⌘0)")
            .accessibilityLabel("Fit scan to window, \(zoomPercent)")
            .accessibilityIdentifier("ap.manual.zoom.fit")
            Button("Zoom in", systemImage: "plus.magnifyingglass") { stepZoom(1.3) }
                .labelStyle(.iconOnly)
                .keyboardShortcut("+", modifiers: .command)
                .help("Zoom in (⌘+)")
                .background {
                    Button("") { stepZoom(1.3) }
                        .keyboardShortcut("=", modifiers: .command)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
                .accessibilityIdentifier("ap.manual.zoom.in")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }

    private var scan: some View {
        let image = currentImages[focusedImage]
        return ZoomableImageView(url: image.url, rotationDegrees: image.rotationDegrees, zoom: $zoom,
                                 anchorTopOnLoad: false, resetToken: resetZoom, anchorTopOnZoom: false,
                                 commandScrollZoom: true)
            .id(image.id)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(imageCaption)
            .accessibilityIdentifier("ap.manual.scan")
    }

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(currentImages.enumerated()), id: \.element.id) { index, image in
                        let pageNumber = index + (currentImages.first?.isContext == true ? 0 : 1)
                        let label = image.isContext ? "Context" : "Page \(pageNumber)"
                        Button { selectImage(index) } label: {
                            VStack(spacing: 3) {
                                ArchiveThumbnail(url: image.url, maxSize: 160, rotationDegrees: image.rotationDegrees)
                                    .frame(width: 56, height: 45)
                                    .accessibilityHidden(true)
                                Text(label).font(.caption)
                            }
                            .padding(4)
                            .frame(minWidth: 86)
                            .background(focusedImage == index ? Color.accentColor.opacity(0.20) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(image.url.lastPathComponent)
                        .accessibilityAddTraits(focusedImage == index ? .isSelected : [])
                        .accessibilityIdentifier("ap.manual.scan.page.\(index)")
                        .id(index)
                    }
                }
                .padding(6)
            }
            .onAppear { proxy.scrollTo(focusedImage) }
            .onChange(of: focusedImage) { _, index in proxy.scrollTo(index) }
        }
    }

    private var quickLookOverlay: some View {
        VStack(spacing: 0) {
            scanHeader.padding(12)
            scan
            Button("Close Preview") { showPreview = false; canvasFocused = true }
                .padding(10)
        }
        .background(.regularMaterial)
        .focusable()
        .focused($expandedPreviewFocused)
        .onAppear { expandedPreviewFocused = true }
        .onKeyPress(.leftArrow) { moveFocusedImage(-1); return .handled }
        .onKeyPress(.rightArrow) { moveFocusedImage(1); return .handled }
    }
}

struct ManualTagSegmentView: View {
    @Binding var segment: ManualTagSegment
    let history: ReviewUndoHistory
    let draft: ReviewUndoHistory.Draft
    let dayFirst: Bool
    let onReplay: () -> Void
    let coverOptions: [OCRProcessor.ManualCoverOption]
    let onSelectCover: (Int?) -> Void

    private func readDate(_ text: String) -> DateFieldEntry.Reading {
        ManualTaggingDateEntry.read(text, dayFirst: dayFirst)
    }

    private var ownDate: Binding<ArchiveDate?> {
        Binding(get: { segment.ownDate }, set: { date in
            history.beginFieldEdit("date-\(draft.id)", $segment.reviewDate, draftScope: draft, onReplay: onReplay)
            segment.ownDate = date
        })
    }

    private var sentWith: Binding<String> {
        Binding(get: { segment.sentWith }, set: { date in
            history.beginFieldEdit("sentWith-\(draft.id)", $segment.sentWith, draftScope: draft, onReplay: onReplay)
            segment.sentWith = date
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Tags for the active document")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if let filename = segment.images.first(where: { !$0.isContext })?.url.lastPathComponent {
                    Text(filename)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                // Date (W40.processor-date-field): the own date in one typed field, the covering letter's a level below.
                GroupBox("Date") {
                    VStack(alignment: .leading, spacing: 8) {
                        TypedDateField(label: "Date", date: ownDate,
                                       unreadable: $segment.dateTextUnreadable,
                                       fallbackText: TypedDateTags.rawText(segment.dateComponents),
                                       read: readDate,
                                       yearOnlyHint: ManualTaggingDateEntry.yearOnlyHint(for: segment.datingFill?.decision),
                                       placeholder: "e.g. 1-30-1958 or 1958",
                                       accessibilityID: "ap.date.own",
                                       onEditFinished: { history.finishFieldEdit("date-\(draft.id)") })
                        Toggle("Date uncertain", isOn: history.tracking($segment.dateUncertain, draftScope: draft, onReplay: onReplay))
                        if segment.dateLoading {
                            ProgressView("Estimating date…").controlSize(.small)
                        }
                        // W37.dual-date + W49.proc-manual-repoint-relation — the covering letter and its date.
                        SentWithDateSection(
                            sentWith: sentWith,
                            uncertain: history.tracking($segment.sentWithUncertain, draftScope: draft, onReplay: onReplay),
                            unreadable: $segment.sentWithTextUnreadable,
                            emptyMeaning: segment.enclosureOfSegmentIndex != nil
                                ? "Empty: the covering letter's own date is used (none if it is undated)."
                                : "Leave it empty for an item that was not enclosed with a letter.",
                            startsExpanded: segment.enclosureOfSegmentIndex != nil,
                            read: readDate,
                            onEditFinished: { history.finishFieldEdit("sentWith-\(draft.id)") }
                        ) {
                            if !coverOptions.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "paperclip")
                                        Picker("Covering letter:", selection: Binding<Int?>(
                                            get: { segment.enclosureOfSegmentIndex },
                                            set: { onSelectCover($0) }
                                        )) {
                                            Text("Not an enclosure").tag(Int?.none)
                                            ForEach(coverOptions) { option in
                                                let suffix = option.dateSummary.map { " (\($0))" } ?? ""
                                                Text("Segment \(option.displayIndex) — \(option.fileName)\(suffix)")
                                                    .tag(Int?.some(option.segmentIndex))
                                            }
                                        }
                                        .pickerStyle(.menu)
                                        .frame(maxWidth: 420)
                                        .accessibilityIdentifier("ap.manual.enclosureCoverPicker")
                                    }
                                    if let cover = segment.enclosureCoverName, segment.enclosureOfSegmentIndex != nil {
                                        Text(segment.enclosureOfSegmentIndex == segment.proposedEnclosureOfSegmentIndex
                                             ? "Proposed: enclosure sent with “\(cover)”. Choose another letter above or Not an enclosure."
                                             : "Enclosure sent with “\(cover)”.")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else if let cover = segment.enclosureCoverName, segment.enclosureOfSegmentIndex != nil {
                                HStack(spacing: 8) {
                                    Image(systemName: "paperclip")
                                    Text("Proposed: enclosure sent with the letter starting “\(cover)”.")
                                        .font(.caption)
                                    Button("Not an enclosure") { onSelectCover(nil) }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    .padding(6)
                    .id(segment.id)   // a new segment seeds its own fields
                }

                // Subjects
                GroupBox("Subject tags") {
                    VStack(alignment: .leading, spacing: 4) {
                        ManualSubjectField(tags: history.tracking($segment.subjectTags, draftScope: draft, onReplay: onReplay))
                            .frame(minHeight: 24)
                    }
                    .padding(6)
                }

                GroupBox("Quality") {
                    QualityPicker(quality: history.tracking($segment.quality, draftScope: draft, onReplay: onReplay))
                        .padding(6)
                }
            }
            .padding()
        }
    }

}

/// The suite-wide human Quality control. `0` is intentionally shown as Unrated and emits no Finder
/// token; values 1...3 become Q1...Q3 through `GeneratedTags.allTags`.
struct QualityPicker: View {
    @Binding var quality: Int

    var body: some View {
        Picker("Quality", selection: $quality) {
            Text("0 — Unrated").tag(0)
            ForEach(1...3, id: \.self) { value in
                Text("\(value) — Q\(value)").tag(value)
            }
        }
    }
}
