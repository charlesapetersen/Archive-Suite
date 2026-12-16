import SwiftUI
import ArchiveCoreUI

// MARK: - The review of flagged boundaries (W36.seg-opt-review)

/// One flagged gap at a time, with up to three pages either side in a scrolling strip
/// (execution-plans/segmentation/04-options-build.md Part 3 §5). It asks one question: Split makes the right page
/// start a document, Join makes it continue the left one. The model's proposal, its confidence and its cue are not
/// shown, since a cue usually gives away which way the model leaned (W46.seg-check-blind). An answer is never final
/// until Done, which is enabled only once every flagged gap has one; Escape stops the run.
struct FlaggedBoundaryReviewSheet: View {
    @ObservedObject var processor: OCRProcessor
    @State private var localHistory = ReviewUndoHistory()
    @FocusState private var keyboardFocused: Bool
    @State private var pagePreview: URL?
    @State private var sharedZoom: CGFloat = 1
    @State private var photoZoom: [Int: CGFloat] = [:]

    private let gapWidth: CGFloat = 50
    private let stripSpacing: CGFloat = 6
    private let stripPadding: CGFloat = 8

    private var allPhotosZoom: Binding<CGFloat> {
        Binding(get: { sharedZoom }, set: {
            sharedZoom = $0
            photoZoom.removeAll()
        })
    }

    private var history: ReviewUndoHistory { processor.windowBoundaryReview?.history ?? localHistory }
    private var items: [FlaggedGapItem] { processor.flaggedGapItems }
    private var focus: Int { min(max(0, processor.flaggedGapFocus), max(0, items.count - 1)) }
    private var answered: Int { items.filter { $0.answer != nil }.count }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if items.indices.contains(focus) {
                gap(items[focus])
            } else {
                Spacer()
            }
            Divider()
            footer
        }
        .frame(minWidth: 740, idealWidth: 1200, maxWidth: .infinity, minHeight: 440, idealHeight: 740,
               maxHeight: .infinity)
        .focusable()
        .focused($keyboardFocused)
        .focusEffectDisabled()
        .onAppear { keyboardFocused = true }
        .windowNavigation(navigation, contentFocused: keyboardFocused)
        .filePreviewSheet($pagePreview) { keyboardFocused = true }
        .onKeyPress(characters: ["z", "Z"]) { history.handleKey($0) }
        .onKeyPress(characters: ["s", "S"]) { press in
            guard press.modifiers.subtracting(.shift).isEmpty else { return .ignored }
            answer(.split)
            return .handled
        }
        .onKeyPress(characters: ["j", "J"]) { press in
            guard press.modifiers.subtracting(.shift).isEmpty else { return .ignored }
            answer(.join)
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard press.isUnmodifiedNavigationKey else { return .ignored }
            move(press.key == .leftArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(.escape) {
            confirmDiscardRun("Your answers so far will be lost.") { processor.cancel() }
            return .handled
        }
    }

    private var navigation: WindowNavigation.Actions {
        guard items.indices.contains(focus) else { return [:] }
        let item = items[focus]
        var commands: WindowNavigation.Actions = [
            .previousItem: { move(-1); keyboardFocused = true },
            .nextItem: { move(1); keyboardFocused = true },
        ]
        if let page = item.displayedPages.first(where: { $0.id == item.id + 1 }) {
            commands[.preview] = { pagePreview = page.url }
        }
        return commands
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Check Flagged Boundaries").font(.headline)
                Spacer()
                Text("\(focus + 1) of \(items.count)")
                    .monospacedDigit()
                    .accessibilityIdentifier("flaggedReview.counter")
                Divider().frame(height: 14)
                Text("Zoom all")
                ScanZoomControls(zoom: allPhotosZoom, idPrefix: "flaggedReview.zoom.all", target: "all photos",
                                 usesKeyboardShortcuts: true)
            }
            Text(processor.flaggedReviewPartnerName.map {
                "\(processor.flaggedReviewApproachName) and \($0) did not agree. Does the right page start a new document?"
            } ?? "\(processor.flaggedReviewApproachName) was unsure. Does the right page start a new document?")
            Text("S Split · J Join · ← → Move · ⌘+/−/0 Zoom all · Drag to pan a zoomed photo · Scroll sideways for context")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func gap(_ item: FlaggedGapItem) -> some View {
        GeometryReader { geometry in
            // Fit the central pair and its gap across the viewport. Each context photo uses the same
            // canvas dimensions so navigating to another gap does not change the size of a page.
            let pairWidth = geometry.size.width - gapWidth - 2 * (stripSpacing + stripPadding)
            let photoWidth = max(1, floor(pairWidth / 2))
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: stripSpacing) {
                        ForEach(item.displayedPages) { photo in
                            page(photo, item: item)
                                .frame(width: photoWidth, height: geometry.size.height)
                            if photo.id != item.displayedPages.last?.id {
                                contextGap(after: photo, item: item)
                                    .id(photo.id == item.id ? "current-gap" : "gap-\(photo.id)")
                            }
                        }
                    }
                    .padding(.horizontal, stripPadding)
                    .frame(minWidth: geometry.size.width)
                }
                .accessibilityIdentifier("flaggedReview.context")
                .onAppear { scroll.scrollTo("current-gap", anchor: .center) }
                .onChange(of: focus) { _, _ in scroll.scrollTo("current-gap", anchor: .center) }
                .onChange(of: photoWidth) { _, _ in scroll.scrollTo("current-gap", anchor: .center) }
            }
        }
    }

    private func page(_ photo: FlaggedContextPage, item: FlaggedGapItem) -> some View {
        let central = photo.id == item.id || photo.id == item.id + 1
        let zoom = Binding(
            get: { photoZoom[photo.id] ?? sharedZoom },
            set: { photoZoom[photo.id] = $0 }
        )
        return VStack(spacing: 3) {
            ZoomableImageView(url: photo.url, rotationDegrees: photo.rotation, zoom: zoom,
                              anchorTopOnLoad: false, anchorTopOnZoom: false, commandScrollZoom: true,
                              panWithScrollWheel: false, maximumImageSize: 1800, framesImage: true)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(central ? (photo.id == item.id ? "Page before" : "Page after") : "Context")
                        .fontWeight(central ? .semibold : .regular)
                    Text("\(photo.id + 1): \(photo.url.lastPathComponent)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(photo.url.lastPathComponent)
                }
                Spacer()
                ScanZoomControls(zoom: zoom, idPrefix: "flaggedReview.zoom.\(photo.id)")
            }
        }
        .padding(.vertical, 4)
        .font(.caption)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("flaggedReview.page.\(photo.id)")
    }

    private func contextGap(after p: FlaggedContextPage, item: FlaggedGapItem) -> some View {
        let current = p.id == item.id
        // Match both URLs: only an answer on this actual adjacent pair belongs here. Never show proposals.
        let next = item.displayedPages.first { $0.id == p.id + 1 }
        let answer = items.first { $0.leftURL == p.url && $0.rightURL == next?.url }?.answer
        return VStack(spacing: 6) {
            if current {
                Text("Check\nthis gap")
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("flaggedReview.currentGap")
            } else if let answer {
                Text("Your answer:\n\(answer == .split ? "Split" : "Join")")
                    .accessibilityIdentifier("flaggedReview.answer.\(p.id)")
            }
            Rectangle()
                .fill(current ? Color.accentColor : Color.secondary.opacity(0.35))
                .frame(width: current ? 3 : 1, height: current ? 90 : 35)
        }
        .font(.caption)
        .multilineTextAlignment(.center)
        .foregroundStyle(.primary)
        .frame(width: gapWidth)
    }

    /// The chosen answer is drawn accent-filled, the others plain, so the pick reads at a glance and is not
    /// confused with a focus ring (W40.fix-processor-flagged-page-edges).
    private func choice(_ title: String, _ a: FlaggedGapAnswer, _ item: FlaggedGapItem, help: String) -> some View {
        let chosen = item.answer == a
        return Button { answer(a) } label: {
            Label(title, systemImage: chosen ? "checkmark.circle.fill" : "circle")
                .frame(minWidth: 90)
        }
        .buttonStyle(FlaggedChoiceButtonStyle(chosen: chosen))
        .help(help)
        .accessibilityIdentifier("flaggedReview.\(a.rawValue)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var footer: some View {
        HStack {
            Button("Cancel Run", role: .cancel) {
                confirmDiscardRun("Your answers so far will be lost.") { processor.cancel() }
            }
            Button("Previous") { move(-1) }.disabled(focus == 0)
            Button("Next") { move(1) }.disabled(focus >= items.count - 1)
            Spacer()
            if items.indices.contains(focus) {
                choice("Split", .split, items[focus], help: "The right page starts a new document (S)")
                choice("Join", .join, items[focus], help: "The right page continues the left one (J)")
            }
            Spacer()
            Text("\(answered) of \(items.count) answered")
                .font(.caption)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("flaggedReview.answered")
            ReviewUndoButtons(history: history)
            if processor.windowBoundaryReview?.showsSkim == false {
                Button("Review All Pages") { processor.confirmFlaggedReview(reviewAllPages: true) }
                    .disabled(!FlaggedReview.isComplete(items))
                    .accessibilityIdentifier("flaggedReview.reviewAllPages")
            }
            Button("Done") { processor.confirmFlaggedReview() }
                .prominentButtonStyle()
                .disabled(!FlaggedReview.isComplete(items))
                .accessibilityIdentifier("flaggedReview.done")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// Record the answer on the gap in view and move to the next unanswered one.
    private func answer(_ a: FlaggedGapAnswer) {
        guard items.indices.contains(focus) else { return }
        let index = focus
        let item = items[index]
        let processor = processor
        if item.answer != a {
            guard processor.setFlaggedGapAnswer(a, for: item, at: index) else { return }
            history.recordDecision(undo: { [weak processor] in
                processor?.setFlaggedGapAnswer(item.answer, for: item, at: index) ?? false
            }, redo: { [weak processor] in
                processor?.setFlaggedGapAnswer(a, for: item, at: index) ?? false
            })
        }
        guard processor.awaitingFlaggedReview else { return }
        let next = processor.flaggedGapItems.indices.first { $0 > index && processor.flaggedGapItems[$0].answer == nil }
            ?? processor.flaggedGapItems.indices.first { processor.flaggedGapItems[$0].answer == nil }
        if let next { processor.flaggedGapFocus = next }
    }

    private func move(_ d: Int) {
        processor.flaggedGapFocus = min(max(0, focus + d), max(0, items.count - 1))
    }
}

/// Split / Join. `.borderedProminent` would mark the pick, but macOS greys it out whenever the
/// window is not key, which leaves picked and unpicked alike again; this fill holds in either state.
private struct FlaggedChoiceButtonStyle: ButtonStyle {
    let chosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .fontWeight(chosen ? .semibold : .regular)
            .foregroundStyle(chosen ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(shape.fill(chosen ? Color.accentColor : Color(nsColor: .controlColor)))
            .overlay(shape.strokeBorder(chosen ? Color.clear : Color.primary.opacity(0.2), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}
