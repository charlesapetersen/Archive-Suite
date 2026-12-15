import SwiftUI
import ArchiveCore
import ArchiveCoreUI
import AppKit
import ProcessorCore

/// Native confirmation before discarding an in-progress run from a review dialog. Uses a modal
/// `NSAlert` (not SwiftUI `.alert`) so it works reliably inside the bare review `NSWindow`. The safe
/// choice ("Keep Working") is the default (Return); only an explicit "Discard" click runs `discard`.
@MainActor
func confirmDiscardRun(_ message: String, discard: () -> Void) {
    let alert = NSAlert()
    alert.messageText = "Discard this run?"
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.addButton(withTitle: "Keep Working")   // first button = default (Return)
    alert.addButton(withTitle: "Discard")
    if alert.runModal() == .alertSecondButtonReturn { discard() }
}

/// S-186: Stop from a review sheet the run waits on (Confirm Box & Folder Labels, Review Collection Names, Manual
/// Tagging). Processing ▸ Stop Processing stands down while a sheet is up (`SheetGuard`), so the sheet carries its own
/// Stop, on the same ⌘. (the sheet's window takes the key before the menu). It asks first, then `cancel()`, which
/// releases the waiting review and keeps the run's recovery record: Resume Run carries on from the saved readings.
/// `cancel()` rather than `requestStop()`: the run is parked on the review, and a Stop that waited for pages would
/// leave it parked there.
struct ReviewStopButton: View {
    let processor: OCRProcessor

    @MainActor
    static func informativeText(for processor: OCRProcessor) -> String {
        let lead = "Changes you have not confirmed in this review are lost. "
        if processor.activePendingRun != nil {
            return lead + "The pages already read are kept, and Resume Run carries on from them."
        }
        let collectingPaidBatchLater = processor.activeBatch == nil
            && processor.activePendingBatch?.effectiveChunkIds.isEmpty == false
            && (processor.monthlySpend != nil || processor.activePendingBatch?.keepsPostOCRProgress == true)
        if collectingPaidBatchLater {
            return lead + "The collected batch readings are kept, and Resume Batch carries on from them."
        }
        if processor.activePendingMixedPDF != nil {
            return lead + "The pages already read are kept, and Resume PDFs carries on from them."
        }
        return lead + "This run has no saved recovery record, so stopping ends it without Resume Run."
    }

    var body: some View {
        Button("Stop") {
            let alert = NSAlert()
            alert.messageText = "Stop this run?"
            alert.informativeText = Self.informativeText(for: processor)
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Keep Working")   // first button = default (Return)
            alert.addButton(withTitle: "Stop Run")
            if alert.runModal() == .alertSecondButtonReturn { processor.cancel() }
        }
        .controlSize(.large)
        .keyboardShortcut(".", modifiers: .command)
        .accessibilityIdentifier("ap.review.stop")
    }
}

/// Progressive manual segmentation + tagging (the approach Manual, with tagging human or autoDate). The user walks the
/// photos in order, reviews box/folder identifications, marks where each document segment ends, and
/// tags it — as a segment is tagged its pages drop out of the viewer. Box/folder photos stay as
/// markers. When only boxes/folders remain, Finish resumes the pipeline. Keyboard-first. Rotation is
/// a separate, earlier step (the "Review rotation" pass); images here display already-oriented.
///
/// Keys (image canvas focused):
///   ← / →   previous / next photo    X   remove / restore this photo
///   B / F / D   mark Box / Folder / Document
///   Space   Quick Look preview   + / − / 0 or ⌘↑ / ⌘↓   zoom (drag or scroll to pan when zoomed)
///   ⏎       end the current segment here & tag it
struct ManualSegmentTagView: View {
    @ObservedObject var processor: OCRProcessor
    // Open (and re-show each photo) zoomed to 150% with the top edge anchored, so the first lines are
    // readable immediately; ZoomableImageView top-anchors when zoom > 1. Press 0 to reset this view.
    @State private var zoom: CGFloat = 1.5
    // Set once the user zooms or scrolls; navigation then PRESERVES the zoom/scroll state instead of
    // snapping back to 150%-top. `resetToken` is bumped by "0" to force a re-anchor to the top.
    @State private var viewCustomized = false
    @State private var resetToken = 0
    @State private var showPreview = false
    @State private var localReviewHistory = ReviewUndoHistory()
    @FocusState private var canvasFocused: Bool
    @State private var filterFocused = false
    @State private var showsFilter = false
    @State private var query = ""

    private var reviewHistory: ReviewUndoHistory {
        processor.segmentTagCollectionReview?.history ?? processor.heldRotationReview?.history ?? localReviewHistory
    }

    private var images: [ManualSegImage] { processor.manualSegImages }
    private var count: Int { images.count }
    private var focus: Int { min(max(processor.manualSegFocus, 0), max(0, count - 1)) }
    private var focusImage: ManualSegImage? { focus < count ? images[focus] : nil }
    private var pendingRange: ClosedRange<Int>? { processor.manualSegPendingRange }
    private var tagging: Bool { processor.manualSegTaggingRange != nil }

    // Progress counters.
    private var taggedDocs: Int { processor.manualSegCompleted.count }
    private var remainingPages: Int { processor.manualSegRemainingDocCount }
    private var remainingPageText: String { "\(remainingPages) page\(remainingPages == 1 ? "" : "s") remaining" }
    private var boxCount: Int { images.indices.filter { images[$0].kind == .box && !processor.manualSegRemoved.contains($0) }.count }
    private var folderCount: Int { images.indices.filter { images[$0].kind == .folder && !processor.manualSegRemoved.contains($0) }.count }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if showsFilter && !tagging {
                NavigationFilter("Filter Remaining Photos", query: $query, focus: $filterFocused,
                                 resume: focusCanvas, close: closeFilter)
                    .padding(8)
            }
            canvas.disabled(tagging)
            Divider()
            filmstrip.disabled(tagging)
            Divider()
            controls.disabled(tagging)
        }
        .frame(minWidth: 900, idealWidth: 1500, maxWidth: .infinity, minHeight: 700, idealHeight: 1100, maxHeight: .infinity)
        .overlay {
            if showPreview, let img = focusImage {
                quickLookOverlay(img)
            }
        }
        .overlay(alignment: .trailing) {
            if let draftID = processor.manualSegDraftID {
                ManualSegTagCard(processor: processor, history: reviewHistory, draftID: draftID, onSave: saveCard)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .padding(.trailing, 24)
            }
        }
        .windowNavigation(tagging ? [:] : navigation, contentFocused: canvasFocused, filterFocused: filterFocused)
        .onAppear {
            SystemTagsProvider.shared.warmUp()
            canvasFocused = true
        }
        .onChange(of: tagging) { _, isTagging in
            if !isTagging { canvasFocused = true }
        }
        .onKeyPress(characters: ["z", "Z"]) { press in
            guard !tagging else { return .ignored }
            return reviewHistory.handleKey(press)
        }
    }

    private var visiblePhotos: [Int] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return images.indices.filter {
            !processor.manualSegConsumed.contains($0)
                && (query.isEmpty || images[$0].url.lastPathComponent.localizedStandardContains(query))
        }
    }

    private var navigation: WindowNavigation.Actions {
        if showPreview {
            return [.preview: { showPreview = false }, .escape: { showPreview = false }]
        }
        var commands: WindowNavigation.Actions = [.find: {
                canvasFocused = false
                showsFilter = true
                filterFocused = true
            }]
        let order = visiblePhotos
        if ProcessorNavigation.neighbor(in: order, from: focus, by: -1) != nil {
            commands[.previousItem] = { movePhoto(-1) }
        }
        if ProcessorNavigation.neighbor(in: order, from: focus, by: 1) != nil {
            commands[.nextItem] = { movePhoto(1) }
        }
        if visiblePhotos.contains(focus) {
            commands[.preview] = { focusCanvas(); showPreview = true }
        }
        if showsFilter { commands[.escape] = closeFilter }
        return commands
    }

    private func movePhoto(_ direction: Int) {
        guard let next = ProcessorNavigation.neighbor(in: visiblePhotos, from: focus, by: direction) else { return }
        processor.manualSegFocus = next
        focusCanvas()
    }

    private func focusCanvas() {
        filterFocused = false
        canvasFocused = true
    }

    private func closeFilter() {
        guard filterFocused || !TextEditingGuard.isEditingText else { return }
        showsFilter = false
        query = ""
        focusCanvas()
    }

    // MARK: Header

    // Compact single-row header so the image gets as much vertical space as possible.
    private var header: some View {
        HStack(spacing: 10) {
            Text("Segment & Tag").font(.headline)
            Text(progressLine).font(.caption).foregroundStyle(.primary).lineLimit(1)
                .accessibilityIdentifier("ap.segmentTag.progress")
            Spacer(minLength: 12)
            Text("← → photo · ⏎ end & tag · +/− zoom · Space preview")
                .font(.caption2).foregroundStyle(.primary).lineLimit(1).layoutPriority(-1)
            if !tagging {
                ReviewUndoButtons(history: reviewHistory, usesKeyboardShortcuts: false)
                    .controlSize(.small)
            }
            Button("Cancel") { confirmDiscardRun("Your tagging progress in this review will be lost.") { processor.cancel() } }
                .controlSize(.small)
                .help("Discard this run and return to the file list. (Esc while browsing.)")
            Button("Finish ▸") { processor.confirmManualSegTag() }
                .prominentButtonStyle()
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!processor.manualSegCanFinish)
                .help(processor.manualSegCanFinish
                      ? "Apply all tags and continue."
                      : "Tag or remove every document first (\(remainingPageText)).")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var progressLine: String {
        var parts = ["\(taggedDocs) document\(taggedDocs == 1 ? "" : "s") tagged"]
        if remainingPages > 0 { parts.append(remainingPageText) }
        if boxCount > 0 { parts.append("\(boxCount) box\(boxCount == 1 ? "" : "es")") }
        if folderCount > 0 { parts.append("\(folderCount) folder\(folderCount == 1 ? "" : "s")") }
        return parts.joined(separator: "   ·   ")
    }

    // MARK: Canvas (focusable — receives navigation keys)

    private var canvas: some View {
        ZStack(alignment: .topLeading) {
            if let img = focusImage, !processor.manualSegConsumed.contains(focus) {
                ZoomableImageView(url: img.url, rotationDegrees: img.rotationDegrees, zoom: $zoom,
                                  anchorTopOnLoad: !viewCustomized, resetToken: resetToken,
                                  onUserAdjust: { viewCustomized = true })
                statusBadge(img).padding(10)
            } else {
                ZStack {
                    Color(nsColor: .textBackgroundColor).opacity(0.4)
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("All documents tagged — click Finish ▸").foregroundStyle(.primary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .focusable(true)
        .focused($canvasFocused)
        .onTapGesture { canvasFocused = true }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard canvasFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            movePhoto(press.key == .leftArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(.return) { processor.manualSegEndAndTag(); return .handled }
        .onKeyPress(.escape) {
            if showPreview { showPreview = false; return .handled }
            guard !TextEditingGuard.isEditingText else { return .ignored }
            if !canvasFocused { focusCanvas(); return .handled }
            confirmDiscardRun("Your tagging progress in this review will be lost.") { processor.cancel() }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "xX")) { _ in toggleRemoved(); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "bB")) { _ in setKind(.box); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "fF")) { _ in setKind(.folder); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "dD")) { _ in setKind(.document); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=")) { _ in zoom = min(8, zoom * 1.25); viewCustomized = true; return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "-_")) { _ in zoom = max(1, zoom / 1.25); viewCustomized = true; return .handled }
        // 0 resets to the default view: 150%, top-anchored (clears any custom zoom/scroll).
        .onKeyPress(characters: CharacterSet(charactersIn: "0")) { _ in zoom = 1.5; viewCustomized = false; resetToken += 1; return .handled }
        // ⌘↑ / ⌘↓ are alternative zoom in / out shortcuts (plain ↑/↓ are unused on this canvas).
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            zoom = press.key == .upArrow ? min(8, zoom * 1.25) : max(1, zoom / 1.25)
            viewCustomized = true
            return .handled
        }
    }

    /// The badge shown over the focused image describing its state.
    private func statusBadge(_ img: ManualSegImage) -> some View {
        let removed = processor.manualSegRemoved.contains(focus)
        let inPending = pendingRange?.contains(focus) ?? false
        return HStack(spacing: 6) {
            Text("Photo \(focus + 1) / \(count)")
            Divider().frame(height: 12)
            switch img.kind {
            case .box:
                Image(systemName: "shippingbox.fill"); Text("Box")
            case .folder:
                Image(systemName: "folder.fill"); Text("Folder")
            case .document:
                if removed { Image(systemName: "trash"); Text("Removed") }
                else if inPending { Image(systemName: "doc.text.fill"); Text("In current segment") }
                else { Image(systemName: "doc.text"); Text("Document") }
            }
        }
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.primary)
    }

    // MARK: Filmstrip (remaining photos; pending segment highlighted)

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 8) {
                    ForEach(visiblePhotos, id: \.self) { i in
                        filmstripCell(i).id(i)
                    }
                    if showsFilter && visiblePhotos.isEmpty && remainingPages > 0 {
                        Text("No matching photos").foregroundStyle(.secondary)
                    }
                    if remainingPages == 0 {
                        Text("All documents tagged — click Finish ▸")
                            .font(.caption).foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .frame(height: 116)
            .onChange(of: processor.manualSegFocus) { _, f in
                withAnimation { proxy.scrollTo(f, anchor: .center) }
            }
        }
    }

    private func filmstripCell(_ i: Int) -> some View {
        let img = images[i]
        let isFocus = i == focus
        let inPending = pendingRange?.contains(i) ?? false
        let removed = processor.manualSegRemoved.contains(i)
        let border: Color = isFocus ? .accentColor : (inPending ? Color.accentColor.opacity(0.5) : .secondary.opacity(0.25))
        return VStack(spacing: 2) {
            ArchiveThumbnail(url: img.url, maxSize: 200, rotationDegrees: img.rotationDegrees)
                .frame(width: 74, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(border, lineWidth: isFocus ? 3 : 1.5))
                .overlay(alignment: .topLeading) { kindGlyph(img, removed: removed).padding(3) }
                .opacity(removed ? 0.4 : 1)
            Text("\(i + 1)").font(.caption2).foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
        .onTapGesture { processor.manualSegFocus = i; canvasFocused = true }
    }

    @ViewBuilder
    private func kindGlyph(_ img: ManualSegImage, removed: Bool) -> some View {
        if removed {
            glyph("trash", .red)
        } else if img.kind == .box {
            glyph("shippingbox.fill", .red)
        } else if img.kind == .folder {
            glyph("folder.fill", .purple)
        }
    }

    private func glyph(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.caption2).foregroundStyle(.white)
            .padding(3).background(Circle().fill(color))
    }

    // MARK: Bottom controls

    private var controls: some View {
        HStack(spacing: 12) {
            if let img = focusImage {
                Picker("", selection: kindBinding(img)) {
                    Label("Document", systemImage: "doc.text").tag(ManualPhotoKind.document)
                    Label("Box", systemImage: "shippingbox").tag(ManualPhotoKind.box)
                    Label("Folder", systemImage: "folder").tag(ManualPhotoKind.folder)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                .disabled(processor.manualSegConsumed.contains(focus))

                Button { toggleRemoved() } label: {
                    Image(systemName: processor.manualSegRemoved.contains(focus) ? "arrow.uturn.backward" : "trash")
                }
                .help(processor.manualSegRemoved.contains(focus) ? "Restore (X)" : "Remove (X)")
                .disabled(processor.manualSegConsumed.contains(focus))
            }
            Spacer()
            if let range = pendingRange {
                let pages = processor.manualSegDocumentPages(in: range).count
                Text("Current segment: \(pages) page\(pages == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.primary)
                Button("End segment & tag ▸") { processor.manualSegEndAndTag() }
                    .prominentButtonStyle()
                    .disabled(tagging)
            }
        }
        .padding()
    }

    private func kindBinding(_ img: ManualSegImage) -> Binding<ManualPhotoKind> {
        Binding(get: { img.kind }, set: setKind)
    }

    private func setKind(_ kind: ManualPhotoKind) {
        guard images.indices.contains(focus) else { return }
        let index = focus
        applyBrowsingEdit(from: images[index].kind, to: kind) { [processor] in
            processor.manualSegSetKind($0, at: index)
        }
    }

    private func toggleRemoved() {
        let index = focus
        let removed = processor.manualSegRemoved.contains(index)
        applyBrowsingEdit(from: removed, to: !removed) { [processor] in
            processor.manualSegSetRemoved($0, at: index)
        }
    }

    private func applyBrowsingEdit<Value>(from previous: Value, to value: Value,
                                          apply: @escaping (Value) -> Bool) {
        guard apply(value) else { return }
        if reviewHistory.canRedo { processor.manualSegRestoredTags = [:] }
        reviewHistory.recordDecision(undo: { apply(previous) }, redo: { apply(value) })
    }

    private func saveCard() {
        guard let segment = processor.manualSegCommitPendingSegment() else { return }
        if reviewHistory.canRedo { processor.manualSegRestoredTags = [:] }
        reviewHistory.recordDecision(undo: { [processor] in
            processor.manualSegSetSegmentSaved(segment, saved: false)
        }, redo: { [processor] in
            processor.manualSegSetSegmentSaved(segment, saved: true)
        })
    }

    // MARK: Quick Look preview (Space)

    private func quickLookOverlay(_ img: ManualSegImage) -> some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 8) {
                ArchiveThumbnail(url: img.url, maxSize: 3000, rotationDegrees: img.rotationDegrees)
                    .padding(24)
                Text("\(img.url.lastPathComponent)   ·   Photo \(focus + 1) / \(count)   ·   Space or Esc to close")
                    .font(.caption).foregroundStyle(.white.opacity(0.8)).padding(.bottom, 12)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { showPreview = false; canvasFocused = true }
        .transition(.opacity)
    }

}

// MARK: - Tag card (keyboard-driven; fixed width so it never resizes the viewer)

/// The per-segment tag card, modeled on the Live Capture `SegmentTagCard`. Bound to the
/// processor's `manualSegDraftTags`; Save commits the pending segment, Back returns to browsing.
private struct ManualSegTagCard: View {
    @ObservedObject var processor: OCRProcessor
    let history: ReviewUndoHistory
    let draftID: UUID
    let onSave: () -> Void

    @State private var input = ""
    @State private var suggestions: [String] = []
    @State private var highlighted = -1

    private var draftScope: ReviewUndoHistory.Draft {
        let pages = pageIndices
        return ReviewUndoHistory.Draft(id: draftID) { [processor] in
            processor.manualSegReopenDraft(for: pages)
        }
    }

    private var dateEditKey: String { "segment-\(draftID)-date" }
    private var sentWithEditKey: String { "segment-\(draftID)-sent-with" }

    private func track<Value: Equatable>(_ field: Binding<Value>) -> Binding<Value> {
        let tracked = history.tracking(field, draftScope: draftScope) { [processor] in
            processor.rememberReplayedManualSegDraft()
        }
        return Binding(
            get: { tracked.wrappedValue },
            set: { value in
                guard processor.manualSegDraftID == draftID else { return }
                tracked.wrappedValue = value
            }
        )
    }

    private var subjects: Binding<[String]> {
        track($processor.manualSegDraftTags.subjectTags)
    }

    private var ownDate: Binding<ArchiveDate?> {
        Binding(
            get: { processor.manualSegDraftTags.ownDate },
            set: { date in
                guard processor.manualSegDraftID == draftID else { return }
                history.beginFieldEdit(dateEditKey, $processor.manualSegDraftTags.reviewDate, draftScope: draftScope) { [processor] in
                    processor.applyManualSegDateSuggestion()
                    processor.rememberReplayedManualSegDraft()
                }
                var draft = processor.manualSegDraftTags
                draft.ownDate = date
                draft.dateEdited = true
                processor.manualSegDraftTags = draft
            }
        )
    }

    private var sentWith: Binding<String> {
        Binding(
            get: { processor.manualSegDraftTags.sentWith },
            set: { value in
                guard processor.manualSegDraftID == draftID else { return }
                history.beginFieldEdit(sentWithEditKey, $processor.manualSegDraftTags.sentWith, draftScope: draftScope) { [processor] in
                    processor.rememberReplayedManualSegDraft()
                }
                processor.manualSegDraftTags.sentWith = value
            }
        )
    }

    private func save() {
        history.finishFieldEdit()
        onSave()
    }

    private func discardDraft() {
        history.finishFieldEdit()
        history.discardDraftEdits(for: draftID)
        processor.manualSegCancelTagging()
    }

    private var pageIndices: [Int] {
        processor.manualSegTaggingRange.map { processor.manualSegDocumentPages(in: $0) } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tag this segment").font(.title2).fontWeight(.semibold)
            Text("\(pageIndices.count) page\(pageIndices.count == 1 ? "" : "s"). Subjects become archive tags; a trailing “Unread” tag is added automatically.")
                .font(.caption).foregroundStyle(.primary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pageIndices, id: \.self) { i in
                        if i < processor.manualSegImages.count {
                            let img = processor.manualSegImages[i]
                            ArchiveThumbnail(url: img.url, maxSize: 240, rotationDegrees: img.rotationDegrees)
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                        }
                    }
                }
            }

            // Date first — the user reviews/enters the date (the Date field is focused on open) before subjects. One typed
            // field (W40.processor-date-field), the covering letter's date a level below it.
            HStack(alignment: .top, spacing: 12) {
                TypedDateField(label: "Date", date: ownDate,
                               unreadable: $processor.manualSegDraftTags.dateTextUnreadable,
                               fallbackText: TypedDateTags.rawText(processor.manualSegDraftTags.dateComponents),
                               focusOnAppear: true, accessibilityID: "ap.date.own",
                               onEditFinished: { history.finishFieldEdit(dateEditKey) })
                Toggle("Date uncertain", isOn: track($processor.manualSegDraftTags.dateUncertain))
                    .padding(.top, 14)
            }
            .id(processor.manualSegTaggingRange)   // a new segment seeds its own field
            // W37.dual-date — the covering letter's date, for an enclosure with its own date.
            SentWithDateSection(sentWith: sentWith,
                                uncertain: track($processor.manualSegDraftTags.sentWithUncertain),
                                unreadable: $processor.manualSegDraftTags.sentWithTextUnreadable,
                                onEditFinished: { history.finishFieldEdit(sentWithEditKey) })
                .id(processor.manualSegTaggingRange)
            if processor.manualSegAutoDate {
                HStack(spacing: 6) {
                    if processor.manualSegDateFetching {
                        ProgressView().scaleEffect(0.6)
                        Text("fetching date…").font(.caption2).foregroundStyle(.primary)
                    } else {
                        Text("date auto-filled — edit if needed").font(.caption2).foregroundStyle(.primary)
                    }
                }
            }

            QualityPicker(quality: track($processor.manualSegDraftTags.quality))

            subjectsSection

            Text("↑↓ pick · ⇥ complete · ⏎ add (⏎ on empty saves) · ⌫ delete last · esc back")
                .font(.caption2).foregroundStyle(.primary)

            HStack {
                Button("◂ Back", action: discardDraft)
                Spacer()
                ReviewUndoButtons(history: history, usesKeyboardShortcuts: false)
                Button("Save ▸", action: save)
                    .disabled(!processor.manualSegDraftTags.datesAreValid)
                    .prominentButtonStyle()
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.25)))
        .shadow(radius: 20)
        .padding(.vertical, 24)
        .onKeyPress(characters: ["z", "Z"]) { press in
            guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            return history.handleKey(press)
        }
        .onChange(of: input) { _, _ in recompute() }
        .task(id: processor.manualSegDraftID) {
            await processor.fetchManualSegDate(forIndices: pageIndices)
        }
    }

    private var subjectsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Subjects").font(.callout).fontWeight(.medium)
            FlowLayout(spacing: 6) {
                ForEach(subjects.wrappedValue, id: \.self) { tag in
                    TagChip(tag, font: .systemFont(ofSize: NSFont.smallSystemFontSize)) { subjects.wrappedValue.removeAll { $0 == tag } }
                }
                KeyboardTokenField(
                    text: $input,
                    placeholder: subjects.wrappedValue.isEmpty ? "Add subject…" : "",
                    onMoveUp: { moveHighlight(-1) },
                    onMoveDown: { moveHighlight(1) },
                    onTab: { onTab() },
                    onReturn: { onReturn() },
                    onDeleteWhenEmpty: { deletePrevious() },
                    onEscape: { onEscape() },
                    focusOnAppear: false
                )
                .frame(minWidth: 140, minHeight: 22)
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35)))

            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.element) { idx, s in
                        HStack(spacing: 6) {
                            Image(systemName: "tag").font(.caption2).foregroundStyle(.secondary)
                            Text(s).font(.caption)
                            Spacer()
                            if idx == highlighted { Text("⏎").font(.caption2).foregroundStyle(.primary) }
                        }
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(idx == highlighted ? Color.accentColor.opacity(0.25) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { commit(s) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
            }
        }
    }

    // MARK: Keyboard actions (mirrors Live Capture SegmentTagCard)

    private func recompute() {
        let p = input.trimmingCharacters(in: .whitespaces)
        suggestions = p.isEmpty ? [] : SystemTagsProvider.shared.suggestions(prefix: input, excluding: subjects.wrappedValue, limit: 6)
        highlighted = -1
    }

    private func moveHighlight(_ delta: Int) {
        guard !suggestions.isEmpty else { return }
        if highlighted < 0 { highlighted = delta > 0 ? 0 : suggestions.count - 1 }
        else { highlighted = (highlighted + delta + suggestions.count) % suggestions.count }
    }

    private func commit(_ raw: String) {
        let t = SystemTagsProvider.shared.spelling(of: raw.trimmingCharacters(in: .whitespaces))
        input = ""; suggestions = []; highlighted = -1
        guard !t.isEmpty, !subjects.wrappedValue.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        subjects.wrappedValue.append(t)
        SystemTagsProvider.shared.register([t])
    }

    private func returnCandidate() -> String? {
        if highlighted >= 0, highlighted < suggestions.count { return suggestions[highlighted] }
        let t = input.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private func tabCandidate() -> String? {
        if highlighted >= 0, highlighted < suggestions.count { return suggestions[highlighted] }
        if let first = suggestions.first { return first }
        let t = input.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private func onReturn() -> Bool {
        if let c = returnCandidate() { commit(c); return true }
        save()
        return true   // empty field → save & advance
    }

    private func onTab() -> Bool {
        if let c = tabCandidate() { commit(c); return true }
        return false
    }

    private func deletePrevious() -> Bool {
        guard !subjects.wrappedValue.isEmpty else { return false }
        subjects.wrappedValue.removeLast()
        return true
    }

    private func onEscape() {
        if input.isEmpty { discardDraft() }
        else { input = ""; suggestions = []; highlighted = -1 }
    }
}

// MARK: - Review window presentation (rotation/segmentation review + Segment & Tag)

extension View {
    /// Present `content` in a real, standalone, MOVABLE + resizable window that fills the visible
    /// screen — NOT a SwiftUI `.sheet` (sheets are anchored/centered by AppKit and can't be moved,
    /// and detaching one fights SwiftUI, causing a flash + re-centering). The window is created when
    /// `isPresented` becomes true and closed when it becomes false (driven by the dialog's own
    /// Confirm/Finish actions). No close/minimize button, so it can't be dismissed without resuming
    /// the review's continuation.
    func reviewWindow<C: View>(isPresented: Binding<Bool>, title: String = "Archive Processor",
                               initialSize: CGSize? = nil, @ViewBuilder content: @escaping () -> C) -> some View {
        background(ReviewWindowPresenter(isPresented: isPresented, title: title, initialSize: initialSize, content: content))
    }
}

private struct ReviewWindowPresenter<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let title: String
    let initialSize: CGSize?
    @ViewBuilder var content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.sync(isPresented: isPresented, title: title, initialSize: initialSize, content: content)
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        MainActor.assumeIsolated { coordinator.closeWindow() }   // teardown runs on the main thread
    }

    @MainActor
    final class Coordinator {
        private var window: NSWindow?

        func sync(isPresented: Bool, title: String, initialSize: CGSize?, content: () -> Content) {
            if isPresented {
                guard window == nil else { return }
                let hosting = NSHostingController(rootView: content())
                let w = NSWindow(contentViewController: hosting)
                w.styleMask = [.titled, .resizable]   // titled = draggable title bar; no close/minimize
                w.title = title
                w.isReleasedWhenClosed = false
                if let visible = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame {
                    let size = initialSize.map {
                        CGSize(width: min(visible.width, $0.width), height: min(visible.height, $0.height))
                    } ?? visible.size
                    let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                                       width: size.width, height: size.height)
                    w.setFrame(frame, display: true)
                }
                w.makeKeyAndOrderFront(nil)
                window = w
            } else {
                closeWindow()
            }
        }

        func closeWindow() {
            window?.orderOut(nil)
            window?.close()
            window = nil
        }
    }
}
