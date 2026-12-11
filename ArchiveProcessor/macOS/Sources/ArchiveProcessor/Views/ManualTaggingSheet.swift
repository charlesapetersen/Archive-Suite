import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

/// Sequential manual tagging — one document segment at a time. Shows all page images in the
/// segment plus editable date fields and an autocompleting subject-tag input. In `.autoDate`
/// mode the date fields are prefilled by the LLM as prefetch results arrive.
///
/// Keys (when the image strip is focused): ← / → cycle the highlighted image; Space opens a
/// Finder-Quick-Look-style large preview (Esc / Space / click closes). Return = Next segment.
struct ManualTaggingSheet: View {
    @ObservedObject var processor: OCRProcessor
    @State private var focusedImage = 0
    @State private var showPreview = false
    @State private var localHistory = ReviewUndoHistory()
    @FocusState private var canvasFocused: Bool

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
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Manual Tagging")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("Segment \(min(processor.currentManualIndex + 1, count)) of \(count)")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                Spacer()
                Text("Scroll below the images to edit tags · ← → image · Space preview")
                    .font(.caption2).foregroundStyle(.primary)
            }
            .padding()

            Divider()

            if processor.currentManualIndex < count {
                let cardIdx = processor.currentManualIndex
                let draft = reviewDraft(at: cardIdx)
                ManualTagSegmentView(
                    segment: cardBinding(at: cardIdx),
                    focusedImage: $focusedImage,
                    history: history,
                    draft: draft,
                    onReplay: { [processor] in processor.revisitManualTaggingCard(cardIdx, revising: [cardIdx]) },
                    coverOptions: processor.manualCoverOptions(forCardAt: cardIdx),
                    onSelectCover: { chooseCover($0, at: cardIdx) }
                )
                .id(processor.manualTagSegments[cardIdx].id)
                .focusable(true)
                .focused($canvasFocused)
                .onKeyPress(.leftArrow) { moveFocusedImage(-1); return .handled }
                .onKeyPress(.rightArrow) { moveFocusedImage(1); return .handled }
                .onKeyPress(.escape) {
                    if showPreview { showPreview = false; return .handled }
                    return .ignored
                }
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
        .frame(minWidth: 800, idealWidth: 1200, maxWidth: .infinity, minHeight: 700, idealHeight: 1000, maxHeight: .infinity)
        .overlay {
            if showPreview, focusedImage < currentImages.count {
                quickLookOverlay
            }
        }
        .onKeyPress(characters: ["z", "Z"]) { press in
            guard currentDatesValid, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            return history.handleKey(press)
        }
        .windowNavigation(pageNavigation, contentFocused: canvasFocused)
        .onAppear {
            SystemTagsProvider.shared.warmUp()
            canvasFocused = true
            DispatchQueue.main.async {
                NSApp.keyWindow?.styleMask.insert(.resizable)
            }
        }
        .onChange(of: processor.currentManualIndex) { _, _ in
            focusedImage = 0
            showPreview = false   // close the preview so it can't index the previous (larger) segment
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
            .previousItem: { moveFocusedImage(-1); canvasFocused = true },
            .nextItem: { moveFocusedImage(1); canvasFocused = true },
            .preview: { showPreview.toggle(); canvasFocused = true },
        ]
        if showPreview { commands[.escape] = { showPreview = false } }
        return commands
    }

    private func moveFocusedImage(_ delta: Int) {
        let n = focusedImage + delta
        if n >= 0 && n < currentImages.count { focusedImage = n }
    }

    /// Finder-Quick-Look-style large preview of the currently highlighted image.
    private var quickLookOverlay: some View {
        let img = currentImages[focusedImage]
        return ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 8) {
                ArchiveThumbnail(url: img.url, maxSize: 3000, rotationDegrees: img.rotationDegrees)
                    .padding(24)
                Text("\(img.url.lastPathComponent)   ·   Image \(focusedImage + 1) / \(currentImages.count)   ·   Space or Esc to close")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.bottom, 12)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { showPreview = false; canvasFocused = true }
        .transition(.opacity)
    }
}

struct ManualTagSegmentView: View {
    @Binding var segment: ManualTagSegment
    @Binding var focusedImage: Int
    let history: ReviewUndoHistory
    let draft: ReviewUndoHistory.Draft
    let onReplay: () -> Void
    let coverOptions: [OCRProcessor.ManualCoverOption]
    let onSelectCover: (Int?) -> Void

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
                // Page images (shown in their corrected rotation; context image first)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 12) {
                            ForEach(Array(segment.images.enumerated()), id: \.element.id) { idx, img in
                                VStack(spacing: 4) {
                                    ArchiveThumbnail(url: img.url, maxSize: 1000, rotationDegrees: img.rotationDegrees)
                                        .frame(width: 560, height: 560)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(imageBorder(img: img, focused: idx == focusedImage))
                                        .id(idx)
                                    if img.isContext {
                                        Text("Context — previous box/folder (not tagged)")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    } else {
                                        Text(img.url.lastPathComponent)
                                            .font(.caption2)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: 560)
                                    }
                                }
                                .onTapGesture { focusedImage = idx }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(height: 600)
                    .onChange(of: focusedImage) { _, newValue in
                        withAnimation { proxy.scrollTo(newValue, anchor: .center) }
                    }
                }

                // Date (W40.processor-date-field): the own date in one typed field, the covering letter's a level below.
                GroupBox("Date") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 12) {
                            TypedDateField(label: "Date", date: ownDate,
                                           unreadable: $segment.dateTextUnreadable,
                                           fallbackText: TypedDateTags.rawText(segment.dateComponents),
                                           accessibilityID: "ap.date.own",
                                           onEditFinished: { history.finishFieldEdit("date-\(draft.id)") })
                            Toggle("Date uncertain", isOn: history.tracking($segment.dateUncertain, draftScope: draft, onReplay: onReplay))
                                .padding(.top, 14)
                            if segment.dateLoading {
                                ProgressView().scaleEffect(0.6)
                                Text("estimating…").font(.caption2).foregroundStyle(.primary)
                                    .padding(.top, 14)
                            }
                            Spacer()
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
                        TagInputField(tags: history.tracking($segment.subjectTags, draftScope: draft, onReplay: onReplay),
                                      placeholder: "Type a subject and press Return…")
                        Text("Suggestions come from Finder tags already in use on your Mac.")
                            .font(.caption2)
                            .foregroundStyle(.primary)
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

    private func imageBorder(img: ManualTagImage, focused: Bool) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .stroke(
                focused ? Color.accentColor : (img.isContext ? Color.orange.opacity(0.6) : Color.secondary.opacity(0.2)),
                style: StrokeStyle(lineWidth: focused ? 3 : (img.isContext ? 2 : 1), dash: img.isContext && !focused ? [6] : [])
            )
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
