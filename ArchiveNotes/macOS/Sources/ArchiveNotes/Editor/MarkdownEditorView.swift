import SwiftUI
import AppKit
import ArchiveNotesCore

/// A handle the host view can call to push the editor's pending (debounced) serialize into its
/// `markdown` binding **synchronously** — used before a selection switch so a flush-on-switch captures
/// the last keystrokes even if the 400 ms debounce hasn't fired (W7-S1a). The coordinator populates
/// `flush` in `makeNSView`.
@MainActor
final class EditorFlushBox {
    var flush: (() -> Void)?
    init() {}
}

#if DEBUG
/// W8-S7 §3.3 — a DEBUG-only test seam mirroring `EditorFlushBox`. Driving the styled TextKit-2
/// `NSTextView` through XCUITest is unreliable, so the host exposes hidden controls that call these
/// closures to commit body text / insert at the caret / set a selection without field-editor focus.
/// The coordinator populates them in `makeNSView`. Compiled out of Release.
@MainActor
final class EditorTestBox {
    var replaceMarkdown: ((String) -> Void)?
    var insertMarkdown: ((String) -> Void)?
    var setSelection: ((Int, Int) -> Void)?
    /// Exercise input with the outgoing editor still first responder during a held selection load.
    var focus: (() -> String)?
    /// Returns a DIAGNOSIS, not Void (W9.g4-flake) — the image paste has the same silent-decline shape as
    /// `pastePassage`: `tryPasteImage` answers through a `Bool` this seam used to drop with `_ =`, so a G4
    /// failure could not say whether the paste declined or the bytes never landed.
    var pasteImage: (() -> String)?
    var jumpFirstPassage: (() -> Void)?
    var revealFirstSource: (() -> Void)?
    var previewFirstSource: (() -> Void)?
    var openFirstZotero: (() -> Void)?
    /// The passage copy/paste pair (W14.3's live copy→paste check). ⌘C/⌘V route to the FIRST RESPONDER,
    /// and XCUITest cannot reliably make the styled TextKit-2 text view first responder — the same reason
    /// `setSelection` and `pasteImage` exist. These run the production `copy(_:)`/`paste(_:)` overrides'
    /// own handlers verbatim; only the keystroke is bypassed.
    /// Returns a DIAGNOSIS, not Void — see `pastePassage` below and `uiTestCopyPassage` (W21.vmgui-g13).
    var copyPassage: (() -> String)?
    /// Returns a DIAGNOSIS, not Void (W21.vmgui-g13). `handlePassagePaste` has four silent-decline guards
    /// and reports through a `Bool` that this seam used to throw away with `_ =`, so a UITest could only
    /// ever assert that the BUTTON was clickable — a paste that declined and a paste that imported nothing
    /// were the same observation. Same defect class as W16.bat7: a caller reading a handler's silence as
    /// success. The string names the outcome plus the two pieces of state the decision turns on.
    var pastePassage: (() -> String)?
    init() {}
}
#endif

/// A request to scroll the editor to a note-passage block ordinal (W7-S3 jump-to-source consume side).
/// `token` makes a repeat jump to the SAME block re-fire (the coalescing-counter idiom); `block == nil`
/// means "just reveal the item" (scroll to the top). Equatable so `updateNSView` fires only on a new token.
struct EditorScrollRequest: Equatable {
    let token: Int
    let block: Int?
}

/// NSViewRepresentable wrapping an EditorTextView in an NSScrollView.
/// Two-way binding to a Markdown string, with debounced write-back, freeze-during-edit,
/// undo/find, and a raw-Markdown toggle (⌘/).
struct MarkdownEditorView: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var markdown: String
    @Binding var isRaw: Bool
    var fontSize: CGFloat = 14
    var formatting: FormattingContext?
    var assetStore: EditorAssetStore?
    var rejectImagePaste = false
    /// Reports a hard raw→styled parse failure (or nil after a successful switch). The host
    /// displays a banner; this representable keeps the raw buffer and mode unchanged.
    var onParseFailure: ((String?) -> Void)?
    /// Extract provenance cannot be imported from every rich payload; explain a plain-text fallback.
    var onPasteDegraded: ((String) -> Void)?
    /// Optional flush handle: populated by the coordinator so the host can force a synchronous
    /// write-back of pending edits (W7-S1a autosave flush-on-switch).
    var flushBox: EditorFlushBox?
    /// Called when "Reveal in Reader" is clicked on a block chip.
    var onRevealBlock: (@Sendable (SourceAnchor) -> Void)?
    /// Called when "Preview" is clicked on a block chip. Receives anchor + anchor view for popover.
    var onPreviewBlock: ((SourceAnchor, NSView) -> Void)?
    /// Best-effort renderer for a Reader page paste that arrived without thumbnail data. `nil` keeps
    /// the established text-only degradation and must never prompt or walk an archive.
    var missingThumbnailProvider: (@MainActor @Sendable (SourceAnchor) async -> Data?)?
    /// W7-S3 — called when "Jump to Source" is clicked on a note-passage (extract) chip.
    var onJumpBlock: (@Sendable (SourceAnchor) -> Void)?
    /// W7-S3 — live item summaries used to resolve a note-passage chip's current title + missing state.
    var passageSummaries: [ItemSummary] = []
    /// W14.4(c) — the source `NotesModel.itemsGeneration` at render time. When it changes, a styled
    /// document that carries note-passage chips is re-styled so the chips pick up renamed/deleted
    /// source titles reactively (not only on the next open/select/raw-toggle/paste).
    var passageGeneration: Int = 0
    /// Identity of the body currently loaded in `markdown`. A new item starts at its first block;
    /// ordinary same-item edits and live chip-label refreshes keep their scroll position.
    var contentID: UUID?
    /// Extracts reveal their first provenance chip again after a raw/styled mode change.
    var revealFirstBlockOnModeSwitch = false
    /// TextKit can keep the attachment character but drop its view after raw→styled. The host
    /// recreates the extract editor after a successful switch so the chip gets a fresh view provider.
    var onStyledSwitchApplied: (() -> Void)?
    /// One-shot request to focus the text view when the host's first item finishes loading.
    var focusRequestToken: Int?
    var onFocusApplied: (() -> Void)?
    var onExitEditor: ((NSWindow?) -> Bool)?
    /// W7-S3 — a pending jump-to-source scroll (nil = none). When its token changes, the editor scrolls
    /// the current content to the block's range (or the top when the ordinal is stale / absent).
    var scrollRequest: EditorScrollRequest?
    /// W7-S3 — reports the scroll outcome: `true` if the exact block was found, `false` if the ordinal
    /// was stale (source edited since snapshot) and the editor fell back to the top.
    var onScrollOutcome: ((Bool) -> Void)?
#if DEBUG
    /// DEBUG-only UITest seam (W8-S7 §3.3): populated by the coordinator so the host's hidden UITest
    /// controls can drive the editor (commit / insert / select) without field-editor focus.
    var testBox: EditorTestBox?
#endif

    /// The note-passage block-kind rawValue (`Block.Kind.notePassage`); its presence in the serialized
    /// Markdown is a cheap gate for the W14.4(c) reactive chip refresh (skip re-styling plain notes).
    private static let notePassageMarker = "note-passage"

    @MainActor
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.isInViewUpdate = true
        defer { context.coordinator.isInViewUpdate = false }
        let textView = EditorTextView()
        textView.setAccessibilityIdentifier("an.editor.text")
        textView.delegate = context.coordinator
        textView.configuredFontSize = fontSize
        textView.applyRawMode(isRaw, fontSize: fontSize)
        textView.isEditable = isEnabled

        // Wire formatting context + asset store
        if let fmt = formatting {
            fmt.textView = textView
            fmt.fontSize = fontSize
            fmt.coordinator = context.coordinator
            context.coordinator.formattingContext = fmt
        }
        textView.assetStore = assetStore
        textView.rejectImagePaste = rejectImagePaste
        context.coordinator.assetStore = assetStore
        context.coordinator.onRevealBlock = onRevealBlock
        context.coordinator.onPreviewBlock = onPreviewBlock
        context.coordinator.missingThumbnailProvider = missingThumbnailProvider
        context.coordinator.onJumpBlock = onJumpBlock
        context.coordinator.passageSummaries = passageSummaries
        flushBox?.flush = { [weak coordinator = context.coordinator] in coordinator?.flushWriteBack() }
#if DEBUG
        testBox?.replaceMarkdown = { [weak coordinator = context.coordinator] in
            coordinator?.uiTestReplaceMarkdown($0)
        }
        testBox?.insertMarkdown = { [weak coordinator = context.coordinator] in
            coordinator?.uiTestInsertMarkdown($0)
        }
        testBox?.focus = { [weak textView] in
            guard let textView else { return "noTextView" }
            let focused = textView.window?.makeFirstResponder(textView) == true
            return "editable=\(textView.isEditable) focused=\(focused)"
        }
        testBox?.setSelection = { [weak coordinator = context.coordinator] loc, len in
            coordinator?.uiTestSetSelection(loc, len)
        }
        testBox?.pasteImage = { [weak coordinator = context.coordinator] in
            coordinator?.uiTestPasteImage() ?? "declined:noCoordinator"
        }
        testBox?.jumpFirstPassage = { [weak coordinator = context.coordinator] in
            _ = coordinator?.uiTestJumpFirstPassage()
        }
        testBox?.revealFirstSource = { [weak coordinator = context.coordinator] in
            _ = coordinator?.uiTestRevealFirstSource()
        }
        testBox?.previewFirstSource = { [weak coordinator = context.coordinator] in
            _ = coordinator?.uiTestPreviewFirstSource()
        }
        testBox?.openFirstZotero = { [weak coordinator = context.coordinator] in
            _ = coordinator?.uiTestOpenFirstZotero()
        }
        testBox?.copyPassage = { [weak coordinator = context.coordinator] in
            coordinator?.uiTestCopyPassage() ?? "declined:noCoordinator"
        }
        testBox?.pastePassage = { [weak coordinator = context.coordinator] in
            coordinator?.uiTestPastePassage() ?? "declined:noCoordinator"
        }
#endif
        textView.sourceBlockPasteHandler = { [weak coordinator = context.coordinator] entries in
            coordinator?.handleSourceBlockPaste(entries) ?? false
        }
        textView.zoteroPasteHandler = { [weak coordinator = context.coordinator] refs in
            coordinator?.handleZoteroPaste(refs) ?? false
        }
        textView.passageCopyHandler = { [weak coordinator = context.coordinator] in
            coordinator?.copyPassageIfNote() ?? false
        }
        textView.passagePasteHandler = { [weak coordinator = context.coordinator] in
            coordinator?.handlePassagePaste() ?? false
        }
        textView.plainPasteFallbackHandler = { [weak coordinator = context.coordinator] in
            guard coordinator?.formattingContext?.currentItemKind == .extract else { return }
            coordinator?.parent.onPasteDegraded?("Pasted as plain text; source provenance was not imported.")
        }
        context.coordinator.lastAppliedMarkdown = markdown
        context.coordinator.lastPassageGeneration = passageGeneration

        let scrollView = EditorScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.documentView = textView
        // Let the text view fill the scroll view width.
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                   height: CGFloat.greatestFiniteMagnitude)

        if isRaw {
            textView.string = markdown
        } else {
            let styled = MarkdownBridge.parse(markdown: markdown, fontSize: fontSize,
                                               assetStore: assetStore,
                                               onRevealBlock: onRevealBlock,
                                               onPreviewBlock: onPreviewBlock,
                                               onJumpBlock: onJumpBlock,
                                               passageSummaries: passageSummaries)
            textView.replaceStyledDocument(with: styled)
#if DEBUG
            textView.refreshUITestPassageChipStateSnapshot()
#endif
        }

        context.coordinator.textView = textView
        context.coordinator.lastContentID = contentID
        context.coordinator.recordAppliedSerialization()
        return scrollView
    }

    @MainActor
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        guard let textView = coordinator.textView else { return }
        coordinator.isInViewUpdate = true
        defer { coordinator.isInViewUpdate = false }
        coordinator.parent = self
        textView.onExitEditor = { [weak coordinator] window in
            coordinator?.parent.onExitEditor?(window) == true
        }
        // SwiftUI's .disabled does not disable an AppKit document view automatically. Keep the old
        // body readable during a switch, but refuse input until its identity matches the selection.
        textView.isEditable = isEnabled
        // Keep the block-chip callbacks + live summaries current (the struct is recreated each render).
        coordinator.onRevealBlock = onRevealBlock
        coordinator.onPreviewBlock = onPreviewBlock
        coordinator.missingThumbnailProvider = missingThumbnailProvider
        coordinator.onJumpBlock = onJumpBlock
        coordinator.passageSummaries = passageSummaries
        // Keep the asset store current — it can appear/refresh after makeNSView (W7-S5: the pane creates
        // the item-scoped store in onAppear, once the NotesModel's NoteStore has bootstrapped).
        if coordinator.assetStore !== assetStore {
            coordinator.assetStore = assetStore
            textView.assetStore = assetStore
        }
        textView.rejectImagePaste = rejectImagePaste

        // Font / raw-mode change
        var wantRaw = isRaw
        var rejectedStyledSwitch = false
        if coordinator.currentIsRaw != wantRaw {
            if coordinator.switchMode(to: wantRaw) {
                // switchMode already re-rendered the content in the new representation; record it so the
                // apply guard below doesn't redundantly re-render (which could restart the update loop).
                coordinator.lastAppliedMarkdown = markdown
                coordinator.lastPassageGeneration = passageGeneration
                coordinator.recordAppliedSerialization()
                if revealFirstBlockOnModeSwitch { scrollToTop(scrollView) }
                if !wantRaw && revealFirstBlockOnModeSwitch {
                    DispatchQueue.main.async { onStyledSwitchApplied?() }
                }
            } else {
                wantRaw = coordinator.currentIsRaw
                rejectedStyledSwitch = true
                coordinator.lastAppliedMarkdown = coordinator.parent.markdown
            }
        }
        if coordinator.currentFontSize != fontSize {
            coordinator.currentFontSize = fontSize
            textView.configuredFontSize = fontSize
            textView.applyRawMode(wantRaw, fontSize: fontSize)
            coordinator.formattingContext?.fontSize = fontSize
        }

        // Freeze-during-edit: don't clobber the text storage while the user is typing. Re-apply only
        // when the SOURCE Markdown actually changed — compare against the last-applied source, NOT the
        // rendered `textView.string` (which in styled mode never equals the raw Markdown, so the old
        // guard re-applied on every pass; the ensuing selection-change → @Published formatting-state
        // mutation re-invalidated the view, pinning the main thread at 100% while an unfocused styled
        // note was shown — W8-S8 spindump). Gating on the source makes updateNSView idempotent.
        let isEditing = textView.window?.firstResponder === textView
        let contentChanged = coordinator.lastContentID != contentID
        let markdownChanged = !rejectedStyledSwitch && coordinator.lastAppliedMarkdown != markdown
        // W14.4(c): a rename/delete of a *referenced source note* changes provenance-chip live titles
        // without touching THIS note's Markdown, so the markdown guard above never fires. Re-style
        // (styled mode only) when the shared item set changed so chips show current titles — cheap-
        // gated to documents that actually carry note-passage chips, so a plain note never re-styles
        // on unrelated list changes. Scroll is preserved so a reader who isn't editing stays put.
        let passageChanged = !wantRaw && !markdownChanged
            && coordinator.lastPassageGeneration != passageGeneration
            && markdown.contains(Self.notePassageMarker)
            && coordinator.passageDisplayNeedsRefresh()
        if !passageChanged { coordinator.lastPassageGeneration = passageGeneration }
        // W35.vm-mem-fu1 (VM W21): AppKit keeps an editor first responder after its window resigns key, so
        // a chip-bearing Extracts editor behind the Note window counted as "editing" and never re-styled
        // its chip when the cited source was trashed. Freeze-during-edit is for an editor being TYPED
        // into: a passage-only re-style may proceed in a non-key window with no marked text and no
        // pending write-back, keeping the selection.
        let passageRestyleWhileFocused = isEditing && passageChanged
            && textView.window?.isKeyWindow != true
            && !textView.hasMarkedText() && !coordinator.hasPendingWriteBack
        // Selection changes must install the newly loaded item even if the old editor still has
        // focus. Distinct items may have identical Markdown but different assets or provenance.
        if (!isEditing || contentChanged || passageRestyleWhileFocused),
           markdownChanged || passageChanged || contentChanged {
            let savedSelection = passageRestyleWhileFocused ? textView.selectedRanges : nil
            coordinator.isApplyingProgrammaticChange = true
            if wantRaw {
                textView.string = markdown
            } else {
                let savedOrigin = passageChanged ? scrollView.contentView.bounds.origin : nil
                let styled = MarkdownBridge.parse(markdown: markdown, fontSize: fontSize,
                                                   assetStore: coordinator.assetStore,
                                                   onRevealBlock: coordinator.onRevealBlock,
                                                   onPreviewBlock: coordinator.onPreviewBlock,
                                                   onJumpBlock: coordinator.onJumpBlock,
                                                   passageSummaries: coordinator.passageSummaries)
                textView.replaceStyledDocument(with: styled)
#if DEBUG
                textView.refreshUITestPassageChipStateSnapshot()
#endif
                if let savedSelection {
                    let length = (textView.string as NSString).length
                    textView.selectedRanges = savedSelection.map {
                        let range = $0.rangeValue
                        let location = min(range.location, length)
                        return NSValue(range: NSRange(location: location, length: min(range.length, length - location)))
                    }
                }
                if let savedOrigin {
                    // A chip-label refresh barely changes layout — restore the prior scroll offset so
                    // the reactive re-style is invisible to a reader who isn't editing the extract.
                    scrollView.contentView.scroll(to: savedOrigin)
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
            }
            // Undo entries recorded against the old storage would land at wrong offsets (or out of range),
            // and the whole-note steps a ⌘/ switch carries belong to the body that was there: an editor
            // reused for another body (the template editor has no per-item identity) must not put the old
            // one back on ⌘Z (W49.notes-undo-across-toggle).
            textView.breakUndoCoalescing()
            textView.undoManager?.removeAllActions()
            coordinator.isApplyingProgrammaticChange = false
            coordinator.lastAppliedMarkdown = markdown
            coordinator.lastPassageGeneration = passageGeneration
            coordinator.recordAppliedSerialization()
        }

        if contentChanged, coordinator.lastAppliedMarkdown == markdown {
            coordinator.lastContentID = contentID
            if contentID != nil { scrollToTop(scrollView) }
        }

        // W7-S3 jump-to-source: scroll to the requested block once (per token). The content above has
        // just been (re)applied when the loaded item changed, so the block-ordinal map is current; the
        // host only sets `scrollRequest` once the target item's body is loaded (gated on `loadedID`).
        if !wantRaw, let req = scrollRequest, coordinator.lastScrollToken != req.token,
           coordinator.lastContentID == contentID {
            if isEditing {
                // W49.notes-same-window-jump: a jump into the note being typed in. Freeze-during-edit skipped
                // the re-apply above, so the text view and the model can disagree: an edit still waiting for
                // its write-back, or a body the model reloaded that the view never installed. One turn later
                // (the flush publishes, which a view update may not do): push the edit, install what the model
                // then holds, and scroll against that.
                coordinator.lastScrollToken = req.token
                DispatchQueue.main.async { [weak coordinator] in
                    guard let coordinator, let textView = coordinator.textView,
                          coordinator.lastScrollToken == req.token, !coordinator.currentIsRaw,
                          coordinator.lastContentID == contentID,
                          coordinator.parent.contentID == contentID else { return }
                    coordinator.flushWriteBack()
                    coordinator.installModelMarkdownIfStale()
                    coordinator.parent.scrollToBlock(req, in: textView, coordinator: coordinator,
                                                     contentID: contentID, markdown: coordinator.parent.markdown)
                }
            } else if coordinator.lastAppliedMarkdown == markdown {
                coordinator.lastScrollToken = req.token
                scrollToBlock(req, in: textView, coordinator: coordinator, contentID: contentID, markdown: markdown)
            }
        }
        if let token = focusRequestToken, coordinator.lastFocusToken != token,
           coordinator.pendingFocusToken != token, let contentID,
           let window = textView.window, window.isKeyWindow {
            coordinator.pendingFocusToken = token
            DispatchQueue.main.async { [weak textView, weak coordinator] in
                guard let coordinator else { return }
                defer {
                    if coordinator.pendingFocusToken == token { coordinator.pendingFocusToken = nil }
                }
                guard let textView, coordinator.parent.contentID == contentID,
                      coordinator.parent.focusRequestToken == token,
                      let window = textView.window, window.isKeyWindow else { return }
                // W9.g16-flake: this one-shot request stays armed until it lands (it re-arms on every
                // key-window change), so it can fire seconds after the selection, once the user is typing
                // in another text input (an inspector field, the search field). Taking first responder
                // then diverts the rest of their typing into the note body (seen in the VM: a Zotero link
                // cut off after "zote", the rest in the body). Yield, and settle the request for good.
                if let editing = window.firstResponder as? NSText, editing !== textView {
                    coordinator.lastFocusToken = token
                    coordinator.parent.onFocusApplied?()
                    return
                }
                guard window.makeFirstResponder(textView) else { return }
                coordinator.lastFocusToken = token
                coordinator.parent.onFocusApplied?()
            }
        }
    }

    /// Scrolls the current content to `req`'s block (or the top when the ordinal is stale or absent) and
    /// reports the outcome. The caller has checked that `markdown` is what the text view holds.
    @MainActor
    private func scrollToBlock(_ req: EditorScrollRequest, in textView: EditorTextView, coordinator: Coordinator,
                               contentID: UUID?, markdown: String) {
        let rendered = textView.textStorage ?? NSAttributedString()
        let range = NotePassageResolve.scrollRange(forBlock: req.block, in: rendered)
        let hitExact = (req.block == nil) || (range != nil)
        if let range {
            // Placed now, then again once the new editor's relayout passes are done (each re-lays the whole
            // document, and the viewport comes back at estimated positions), and once more a turn after that,
            // past a resize's place restore (W40.fix-notes-jump-scroll-short).
            if !textView.scrollBlockToTop(range) { textView.scrollRangeToVisible(range) }
            @MainActor func isCurrent() -> Bool {
                coordinator.lastScrollToken == req.token && coordinator.lastContentID == contentID
                    && coordinator.lastAppliedMarkdown == markdown
            }
            textView.whenLayoutSettles { [weak textView] in
                guard let textView, isCurrent() else { return }
                textView.scrollBlockToTop(range)
                DispatchQueue.main.async { [weak textView] in
                    guard let textView, isCurrent() else { return }
                    textView.scrollBlockToTop(range)
                }
            }
        } else {
            textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        onScrollOutcome?(hitExact)
    }

    @MainActor
    private func scrollToTop(_ scrollView: NSScrollView) {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditorView
        weak var textView: EditorTextView? {
            didSet {
                guard oldValue !== textView else { return }
                // AppKit can restore text storage during Undo or Redo without sending textDidChange.
                let center = NotificationCenter.default
                for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                    if let oldManager = oldValue?.undoManager {
                        center.removeObserver(self, name: name, object: oldManager)
                    }
                    if let manager = textView?.undoManager {
                        center.addObserver(self, selector: #selector(NSTextViewDelegate.textDidChange(_:)),
                                           name: name, object: manager)
                    }
                }
            }
        }
        var formattingContext: FormattingContext?
        weak var assetStore: EditorAssetStore?
        var onRevealBlock: (@Sendable (SourceAnchor) -> Void)?
        var onPreviewBlock: ((SourceAnchor, NSView) -> Void)?
        var missingThumbnailProvider: (@MainActor @Sendable (SourceAnchor) async -> Data?)?
        var onJumpBlock: (@Sendable (SourceAnchor) -> Void)?
        var passageSummaries: [ItemSummary] = []
        /// The last scroll token handled by `updateNSView`, so a jump fires once per request (W7-S3).
        var lastScrollToken: Int?
        var isApplyingProgrammaticChange = false
        /// True while `makeNSView` or `updateNSView` is on the stack (W49.notes-s055-verify): any
        /// `textViewDidChangeSelection` fired synchronously by installing/re-styling the document defers
        /// its `@Published` `FormattingContext.state` update out of the SwiftUI view-update pass.
        var isInViewUpdate = false
        private var formattingUpdateQueued = false
        var currentIsRaw = false
        var currentFontSize: CGFloat = 14
        /// The source Markdown last pushed into the text view by makeNSView/updateNSView/switchMode.
        /// The re-apply guard compares against THIS (the source), not the rendered `textView.string`,
        /// so updateNSView is idempotent for an unchanged note (see the guard in updateNSView).
        var lastAppliedMarkdown: String?
        /// The editor's OWN serialization of the content as last installed or pushed (W35.vm-mem-fu1).
        /// The styled round trip is not byte-lossless (it drops a body's trailing newline and adds a
        /// blank line after an image under a block header), so comparing against `parent.markdown`
        /// made the focus-loss flush of an UNTOUCHED note rewrite the file and bump `modified` — the
        /// VM's G16/G17 "byte-for-byte no-write" failures. Comparing against this baseline means only
        /// a real edit (typing, paste, chip insert, undo) is pushed.
        var appliedSerialization: String?
        /// The `passageGeneration` at the last (re)style. Compared in updateNSView so a shared-item-set
        /// change re-styles a chip-bearing document exactly once (W14.4 c).
        var lastPassageGeneration: Int = 0
        var lastContentID: UUID?
        var lastFocusToken: Int?
        var pendingFocusToken: Int?
        private var serializeDebounce: Task<Void, Never>?
        var hasPendingWriteBack: Bool { serializeDebounce != nil }
#if DEBUG
        /// Forces the hard-failure branch without relying on a malformed Markdown string that
        /// Apple's parser may legitimately accept as plain text.
        var forceStyledParseFailureForTesting = false
#endif

        init(_ parent: MarkdownEditorView) {
            self.parent = parent
            self.currentFontSize = parent.fontSize
            self.currentIsRaw = parent.isRaw
        }

        // MARK: NSTextViewDelegate

        nonisolated func textDidChange(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard !isApplyingProgrammaticChange else { return }
                scheduleWriteBack()
            }
        }

        nonisolated func textDidEndEditing(_ notification: Notification) {
            MainActor.assumeIsolated {
                flushWriteBack()
            }
        }

        nonisolated func textViewDidChangeSelection(_ notification: Notification) {
            MainActor.assumeIsolated {
                if isInViewUpdate || isApplyingProgrammaticChange {
                    scheduleFormattingStateUpdate()
                } else {
                    formattingContext?.updateState()
                }
            }
        }

        private func scheduleFormattingStateUpdate() {
            guard !formattingUpdateQueued else { return }
            formattingUpdateQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.formattingUpdateQueued = false
                self.formattingContext?.updateState()
            }
        }

        // MARK: Debounced write-back

        private func scheduleWriteBack() {
            serializeDebounce?.cancel()
            serializeDebounce = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                self?.serializeDebounce = nil
                self?.writeBack()
            }
        }

        func flushWriteBack() {
            serializeDebounce?.cancel()
            serializeDebounce = nil
            writeBack()
        }

        private func currentSerialization() -> String? {
            guard let textView else { return nil }
            if !currentIsRaw, let storage = textView.textStorage {
                // An input method underlines the text it is composing, in the storage. That is not the note's
                // underline (W40.notes-underline-highlight), so a save made mid-composition leaves it out; the
                // composition's commit saves again.
                if textView.hasMarkedText() {
                    let copy = NSMutableAttributedString(attributedString: storage)
                    copy.removeAttribute(.underlineStyle, range: textView.markedRange())
                    return MarkdownBridge.serialize(copy)
                }
                return MarkdownBridge.serialize(storage)
            }
            return textView.string
        }

        func recordAppliedSerialization() {
            appliedSerialization = currentSerialization()
        }

        /// Installs the model's body when it is not what the styled text view last received
        /// (W49.notes-same-window-jump: freeze-during-edit skips that re-apply while the view is focused).
        /// Keeps the selection, clamped; clears undo, whose ranges point into the old storage.
        func installModelMarkdownIfStale() {
            let markdown = parent.markdown
            guard let textView, !currentIsRaw, lastAppliedMarkdown != markdown else { return }
            let savedSelection = textView.selectedRanges
            isApplyingProgrammaticChange = true
            let styled = MarkdownBridge.parse(markdown: markdown, fontSize: currentFontSize,
                                               assetStore: assetStore,
                                               onRevealBlock: onRevealBlock,
                                               onPreviewBlock: onPreviewBlock,
                                               onJumpBlock: onJumpBlock,
                                               passageSummaries: passageSummaries)
            textView.replaceStyledDocument(with: styled)
#if DEBUG
            textView.refreshUITestPassageChipStateSnapshot()
#endif
            textView.undoManager?.removeAllActions()
            let length = (textView.string as NSString).length
            textView.selectedRanges = savedSelection.map {
                let range = $0.rangeValue
                let location = min(range.location, length)
                return NSValue(range: NSRange(location: location, length: min(range.length, length - location)))
            }
            isApplyingProgrammaticChange = false
            lastAppliedMarkdown = markdown
            lastPassageGeneration = parent.passageGeneration
            recordAppliedSerialization()
        }

        private func writeBack() {
            guard let current = currentSerialization() else { return }
            // Unedited since the last install/push: nothing to save, even when `current` is not
            // byte-identical to the stored Markdown (see `appliedSerialization`).
            guard current != appliedSerialization else { return }
            appliedSerialization = current
            lastAppliedMarkdown = current
            if parent.markdown != current {
                parent.markdown = current
            }
        }

        func passageDisplayNeedsRefresh() -> Bool {
            guard let storage = textView?.textStorage else { return false }
            var changed = false
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
                guard let attachment = value as? BlockHeaderAttachment,
                      attachment.sourceBox.anchor.notePassageTarget != nil else { return }
                let anchor = attachment.sourceBox.anchor
                let label = NotePassageResolve.chipLabel(anchor: anchor, among: passageSummaries)
                let missing = NotePassageResolve.isSourceMissing(anchor: anchor, among: passageSummaries)
                if attachment.passageLiveLabel != label || attachment.passageSourceMissing != missing {
                    changed = true
                    stop.pointee = true
                }
            }
            return changed
        }

        // MARK: Raw-mode toggle

        @discardableResult
        func switchMode(to raw: Bool) -> Bool {
            guard let textView else { return false }
            // Flush any pending write-back so we don't lose edits.
            flushWriteBack()
            var carried = CarriedHistory()

            if !raw {
                // Probe before changing display mode. The parser's plain-text fallback preserves
                // characters but would lose Markdown structure on the next styled edit/save.
                let parsed = MarkdownBridge.parseWithStatus(markdown: parent.markdown,
                                                            fontSize: currentFontSize,
                                                            assetStore: assetStore,
                                                            onRevealBlock: onRevealBlock,
                                                            onPreviewBlock: onPreviewBlock,
                                                            onJumpBlock: onJumpBlock,
                                                            passageSummaries: passageSummaries)
#if DEBUG
                let failed = parsed.failed || forceStyledParseFailureForTesting
#else
                let failed = parsed.failed
#endif
                if failed {
                    parent.onParseFailure?("This Markdown could not be shown in styled mode. Your raw text is unchanged; edit it and try again.")
                    // updateNSView is still running. Restore the source binding after this pass,
                    // while retaining currentIsRaw and the raw text storage right now.
                    DispatchQueue.main.async { [weak self] in self?.parent.isRaw = true }
                    return false
                }
                carried = undoHistoryStates()
                currentIsRaw = false
                textView.applyRawMode(false, fontSize: currentFontSize)
                textView.replaceStyledDocument(with: parsed.attributed)
#if DEBUG
                textView.refreshUITestPassageChipStateSnapshot()
#endif
                parent.onParseFailure?(nil)
            } else {
                carried = undoHistoryStates()
                currentIsRaw = raw
                textView.applyRawMode(raw, fontSize: currentFontSize)
                // Entering raw: show the plain Markdown string
                textView.string = parent.markdown
                parent.onParseFailure?(nil)
            }

            // The old view's undo entries hold ranges into the old storage, so they cannot stay. Their
            // states go into the new view's history instead (W49.notes-undo-across-toggle).
            textView.breakUndoCoalescing()
            textView.undoManager?.removeAllActions()
            // The current state is what the new view just installed, byte for byte.
            if !carried.timeline.isEmpty { carried.timeline[carried.current] = parent.markdown }
            registerCarriedUndo(carried)

            // Sync binding
            if parent.isRaw != raw {
                parent.isRaw = raw
            }
            return true
        }

        // MARK: Undo across the raw-mode toggle (W49.notes-undo-across-toggle)

        /// The most steps a ⌘/ switch carries into the other view on each side (undo and redo). Each costs
        /// one undo or redo and one serialization of the note at the switch.
        static let carriedUndoLimit = 100
        /// How long a switch may spend walking the history, so ⌘/ on a long note with a deep history stays
        /// quick. Steps past it are dropped (the oldest undo steps first).
        static let carriedUndoTimeBudget: TimeInterval = 0.3

        /// The note's history as whole-Markdown states, oldest first, and where the note is in it.
        struct CarriedHistory {
            var timeline: [String] = []
            var current = 0
        }

        /// One whole-note undo step: Markdown, or (styled view) the exact storage an undo replaced, so a
        /// redo puts back the very characters later native redo steps were recorded against.
        enum UndoState {
            case markdown(String)
            case storage(NSAttributedString)
        }

        /// Walks the current view's redo stack forward and then its whole undo stack back, and returns the
        /// Markdown after each step, skipping steps that leave it unchanged. The view is left at an older
        /// state; the caller installs `parent.markdown` (flushed already) right after. Returns no history
        /// when the walk runs out of time before it is back past the current state, or does not come back
        /// to it, so the steps are never put on the wrong side.
        private func undoHistoryStates() -> CarriedHistory {
            guard let textView, let manager = textView.undoManager, manager.canUndo || manager.canRedo,
                  let start = currentSerialization() else { return CarriedHistory() }
            let deadline = Date().addingTimeInterval(Self.carriedUndoTimeBudget)
            textView.breakUndoCoalescing()
            isApplyingProgrammaticChange = true
            defer { isApplyingProgrammaticChange = false }
            var redoSteps = 0
            var last = start
            while manager.canRedo, redoSteps < Self.carriedUndoLimit, Date() < deadline {
                manager.redo()
                guard let state = currentSerialization() else { break }
                if state != last { redoSteps += 1; last = state }
            }
            var newestFirst = [last]
            while manager.canUndo, newestFirst.count <= redoSteps + Self.carriedUndoLimit,
                  newestFirst.count <= redoSteps || Date() < deadline {
                manager.undo()
                guard let state = currentSerialization() else { break }
                if state != last { newestFirst.append(state); last = state }
            }
            guard newestFirst.count > redoSteps, newestFirst[redoSteps] == start else { return CarriedHistory() }
            return CarriedHistory(timeline: newestFirst.reversed(), current: newestFirst.count - 1 - redoSteps)
        }

        /// Rebuilds `history` in the new view as whole-note steps, each its own top-level group, so ⌘Z and
        /// ⇧⌘Z walk through the edits made before the switch. The chain is registered as if the note were at
        /// the newest state, then undone (as replay, no saves) to the current one, which leaves the newer
        /// states on the redo side and the view showing the current state.
        private func registerCarriedUndo(_ history: CarriedHistory) {
            let timeline = history.timeline
            guard timeline.count > 1, let manager = textView?.undoManager, manager.groupingLevel == 0 else { return }
            let groupedByEvent = manager.groupsByEvent
            manager.groupsByEvent = false
            defer { manager.groupsByEvent = groupedByEvent }
            for index in 0..<(timeline.count - 1) {
                let state = timeline[index], inverse = timeline[index + 1]
                manager.beginUndoGrouping()
                manager.registerUndo(withTarget: self) {
                    $0.restoreUndoState(.markdown(state), inverse: .markdown(inverse))
                }
                manager.endUndoGrouping()
            }
            guard history.current < timeline.count - 1 else { return }
            isApplyingProgrammaticChange = true
            defer { isApplyingProgrammaticChange = false }
            for _ in history.current..<(timeline.count - 1) where manager.canUndo { manager.undo() }
        }

        /// Installs a whole-note state in the current view and registers `inverse` (by default the exact
        /// state it replaces), so redo, and undo after redo, step back. Outside a switch's own replay it is a
        /// real edit and is pushed to the model at once. A Markdown state the styled view cannot parse is
        /// passed over, as `switchMode` refuses one, rather than saved through the plain-text fallback.
        private func restoreUndoState(_ state: UndoState, inverse: UndoState? = nil) {
            guard let textView, let manager = textView.undoManager, let storage = textView.textStorage else { return }
            let current = inverse ?? (currentIsRaw ? .markdown(textView.string)
                                                   : .storage(NSAttributedString(attributedString: storage)))
            manager.registerUndo(withTarget: self) { $0.restoreUndoState(current) }
            let styled: NSAttributedString?
            switch state {
            case .storage(let attributed):
                styled = attributed
            case .markdown(let markdown) where !currentIsRaw:
                let parsed = MarkdownBridge.parseWithStatus(
                    markdown: markdown, fontSize: currentFontSize, assetStore: assetStore,
                    onRevealBlock: onRevealBlock, onPreviewBlock: onPreviewBlock,
                    onJumpBlock: onJumpBlock, passageSummaries: passageSummaries)
                guard !parsed.failed else { return }
                styled = parsed.attributed
            case .markdown:
                styled = nil
            }
            let before = textView.string as NSString
            let replaying = isApplyingProgrammaticChange
            isApplyingProgrammaticChange = true
            if currentIsRaw {
                switch state {
                case .markdown(let markdown): textView.string = markdown
                case .storage(let attributed): textView.string = attributed.string
                }
            } else if let styled {
                textView.replaceStyledDocument(with: styled)
#if DEBUG
                textView.refreshUITestPassageChipStateSnapshot()
#endif
            }
            isApplyingProgrammaticChange = replaying
            // Typing after this must open a new undo step, not coalesce into one the install replaced.
            textView.breakUndoCoalescing()
            guard !replaying else { return }
            // The caret goes where the two states first differ, as a text undo leaves it near its edit.
            let after = textView.string as NSString
            var caret = 0
            let shorter = min(before.length, after.length)
            while caret < shorter, before.character(at: caret) == after.character(at: caret) { caret += 1 }
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            textView.scrollRangeToVisible(NSRange(location: caret, length: 0))
            flushWriteBack()
        }

        // MARK: Insert block (W4 seam)

        /// Insert a source-block chip at the current caret position. A `pendingCitationID` marks the chip so
        /// `fillPendingCitation` can later give it the citation fetched for it. Returns whether it was inserted.
        @discardableResult
        func insertBlock(kind: Block.Kind = .readerPage, anchor: SourceAnchor,
                         pendingCitationID: String? = nil) -> Bool {
            guard let textView, textView.isEditable, !currentIsRaw else { return false }
            let chipStr = NSMutableAttributedString(attributedString: MarkdownBridge.buildInsertableBlock(
                kind: kind, anchor: anchor, fontSize: currentFontSize, assetStore: assetStore,
                onReveal: onRevealBlock, onPreview: onPreviewBlock
            ))
            if let pendingCitationID {
                chipStr.addAttribute(.notePendingCitationID, value: pendingCitationID,
                                     range: NSRange(location: 0, length: chipStr.length))
            }
            textView.undoManager?.beginUndoGrouping()
            textView.insertText(startingALine(chipStr, in: textView), replacementRange: textView.selectedRange())
            textView.undoManager?.endUndoGrouping()
            scheduleWriteBack()
            return true
        }

        /// Give a Zotero chip inserted with a `pendingCitationID` the citation fetched for it
        /// (W40.fix-notes-zotero-fetch: it showed the bare item key for good). Nothing happens when the user
        /// deleted the chip, switched notes or went raw while Zotero answered.
        func fillPendingCitation(pendingID: String, kind: Block.Kind, anchor: SourceAnchor, itemID: UUID?) {
            guard let textView, let storage = textView.textStorage, !currentIsRaw,
                  formattingContext?.currentItemID == itemID,
                  let range = pendingSourceBlockRange(pendingID: pendingID, key: .notePendingCitationID,
                                                      in: textView) else { return }
            let replacement = MarkdownBridge.buildInsertableBlock(
                kind: kind, anchor: anchor, fontSize: currentFontSize, assetStore: assetStore,
                onReveal: onRevealBlock, onPreview: onPreviewBlock
            )
            storage.replaceCharacters(in: range, with: replacement)
            scheduleWriteBack()
        }

        /// W40.fix-notes-chip-inline-layout — a chip takes the width left on its line, so one inserted after
        /// text on the same line (a caret mid-line, or the image line of the page chip pasted just before it)
        /// was laid out beside that text with its name cut short. Starting it on a line of its own changes no
        /// saved byte: the serializer already writes a header on a new line.
        private func startingALine(_ block: NSAttributedString, in textView: NSTextView) -> NSAttributedString {
            let location = textView.selectedRange().location
            guard location > 0, let storage = textView.textStorage, location <= storage.length else { return block }
            let previous = (storage.string as NSString).substring(with: NSRange(location: location - 1, length: 1))
            guard !BlockParser.endsWithLineTerminator(previous) else { return block }
            let line = NSMutableAttributedString(string: "\n", attributes: [
                .font: NSFont.systemFont(ofSize: currentFontSize),
                .foregroundColor: NSColor.textColor,
                .noteBlockKind: BlockKind.plain
            ])
            line.append(block)
            return line
        }

        // MARK: Zotero-link paste (W40.fix-notes-zotero-paste)

        /// Attach each pasted Zotero link as a Zotero source block, through the same insert (and citation fetch)
        /// as Note ▸ Attach Zotero Link…. Declined, so the paste stays text, where a source block cannot go: raw
        /// Markdown, a read-only editor, or an extract (extracts reference notes only, §D7).
        func handleZoteroPaste(_ refs: [ZoteroRef]) -> Bool {
            // The context inserts through its own coordinator: only when that is this editor, or the
            // paste would vanish (or land in another editor of the same pane).
            guard let textView, textView.isEditable, !currentIsRaw, !refs.isEmpty,
                  let formattingContext, formattingContext.coordinator === self,
                  formattingContext.currentItemKind != .extract else { return false }
            textView.breakUndoCoalescing()
            for ref in refs { formattingContext.insertZoteroBlock(ref) }
            // The clipboard banner offered this same link; it is attached now.
            formattingContext.zoteroStatus?.dismissClipboardRef()
            return true
        }

        // MARK: Source-block paste (W4-S6)

        /// Handle a paste of archive-link entries as source blocks. Payload thumbnails are imported
        /// immediately; a page link without one gets one best-effort asynchronous exact-path render.
        /// Returning `true` claims and inserts provenance synchronously, so an optional render can
        /// never make a user paste disappear. A stable temporary attribute identifies each inserted
        /// chip when its image becomes available, even if the user keeps typing or moves the caret.
        func handleSourceBlockPaste(_ entries: [SourceBlockPaster.PasteEntry]) -> Bool {
            guard let textView, textView.isEditable, !currentIsRaw, !entries.isEmpty else { return false }
            // Extracts reference NOTES only (§D7): a Reader/zotero link paste must not attach an
            // outside-document source block to an extract — decline so it degrades to plain text.
            if formattingContext?.currentItemKind == .extract { return false }

            // Insertion has always capped a multi-link paste at 100. Apply that cap before dispatching
            // asynchronous renders too: work must match what can actually become a source block.
            let boundedEntries = Array(entries.prefix(100))
            guard boundedEntries.contains(where: { $0.thumbnailData == nil }),
                  let missingThumbnailProvider else {
                insertSourceBlocks(boundedEntries, into: textView)
                return true
            }

            // Preserve the durable source immediately. The captured store and item identity make the
            // later optional asset write stay with this same note; a selection switch simply leaves the
            // already-inserted block text-only rather than putting bytes in a different note.
            let targetItemID = formattingContext?.currentItemID
            guard let targetAssetStore = assetStore else {
                insertSourceBlocks(boundedEntries, into: textView)
                return true
            }
            let pendingThumbnailIDs = Dictionary(uniqueKeysWithValues: boundedEntries.indices.compactMap { index in
                boundedEntries[index].thumbnailData == nil ? (index, UUID().uuidString) : nil
            })
            insertSourceBlocks(boundedEntries, into: textView, pendingThumbnailIDs: pendingThumbnailIDs)

            Task { [weak self, weak textView] in
                guard let self, let textView else { return }
                for (index, pendingID) in pendingThumbnailIDs {
                    guard let thumbnailData = await missingThumbnailProvider(boundedEntries[index].anchor),
                          self.textView === textView,
                          !self.currentIsRaw,
                          self.formattingContext?.currentItemKind != .extract,
                          self.formattingContext?.currentItemID == targetItemID,
                          self.assetStore === targetAssetStore,
                          self.pendingSourceBlockRange(pendingID: pendingID, in: textView) != nil,
                          let thumbnailRef = SourceBlockPaster.importThumbnail(
                            thumbnailData, page: boundedEntries[index].anchor.page,
                            assetStore: targetAssetStore
                          ) else { continue }
                    self.hydratePendingSourceBlock(
                        pendingID: pendingID, kind: boundedEntries[index].kind,
                        anchor: boundedEntries[index].anchor, thumbnailRef: thumbnailRef,
                        in: textView
                    )
                    await self.showInlineImagesOnceWritten([thumbnailRef], itemID: targetItemID,
                                                           assetStore: targetAssetStore, in: textView)
                }
            }
            return true
        }

        /// Swap the "Missing" placeholder for the real image once its bytes are on disk (W9.e2-paste).
        ///
        /// `ItemAssetStore.addAsset` returns the reference before a background task writes the bytes, so a
        /// chip built straight after it resolves a file that is not there yet and shows the placeholder.
        /// Nothing re-read it before the note was reloaded: a pasted page link showed "Missing" beside its
        /// chip although the thumbnail was on disk. Only placeholders for these references in this same
        /// note are replaced; the markdown is unchanged, so there is nothing to write back.
        private func showInlineImagesOnceWritten(_ refs: Set<String>, itemID: UUID?,
                                                 assetStore store: EditorAssetStore,
                                                 in textView: EditorTextView) async {
            await store.awaitPendingWrites()
            guard self.textView === textView, !currentIsRaw, self.assetStore === store,
                  formattingContext?.currentItemID == itemID,
                  let storage = textView.textStorage, storage.length > 0 else { return }
            var loaded: [(NSRange, InlineImageAttachment)] = []
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard let image = value as? InlineImageAttachment, image.placeholder == .missing,
                      refs.contains(image.relativePath),
                      case .resolved(let url) = store.resolve(image.relativePath),
                      let thumbnail = InlineImageAttachment.loadThumbnail(from: url) else { return }
                loaded.append((range, InlineImageAttachment(relativePath: image.relativePath,
                                                            altText: image.altText, thumbnail: thumbnail)))
            }
            for (range, image) in loaded {
                storage.addAttribute(.attachment, value: image, range: range)
            }
        }

        /// The synchronous mutation half of source-block paste. Kept separate from the async fallback
        /// preparation so both a rich Reader payload and a rendered plain-text link use the identical
        /// asset import / markdown authoring path.
        private func insertSourceBlocks(_ entries: [SourceBlockPaster.PasteEntry], into textView: EditorTextView,
                                        pendingThumbnailIDs: [Int: String] = [:]) {
            textView.undoManager?.beginUndoGrouping()
            var importedRefs: Set<String> = []
            for (index, var entry) in entries.enumerated() {
                if let thumbData = entry.thumbnailData, let store = assetStore {
                    if let ref = SourceBlockPaster.importThumbnail(
                        thumbData, page: entry.anchor.page, assetStore: store
                    ) {
                        entry.anchor.thumbRef = ref
                        importedRefs.insert(ref)
                    }
                }
                // W3.notes-thumb-line-duplicates — the imported thumbnail's `![…](…)` line is written
                // into the body HERE (the only place that authors it), so pass the store that just
                // took the bytes: it resolves the ref to the very image it wrote.
                let chipStr = NSMutableAttributedString(attributedString: MarkdownBridge.buildInsertableBlock(
                    kind: entry.kind, anchor: entry.anchor, fontSize: currentFontSize,
                    assetStore: assetStore, onReveal: onRevealBlock, onPreview: onPreviewBlock
                ))
                if let pendingID = pendingThumbnailIDs[index] {
                    chipStr.addAttribute(.notePendingThumbnailID, value: pendingID,
                                         range: NSRange(location: 0, length: chipStr.length))
                }
                textView.insertText(startingALine(chipStr, in: textView), replacementRange: textView.selectedRange())
            }
            textView.undoManager?.endUndoGrouping()
            scheduleWriteBack()
            // A Reader payload's own thumbnail has the same write-behind as a rendered one.
            if !importedRefs.isEmpty, let store = assetStore {
                let itemID = formattingContext?.currentItemID
                Task { [weak self, weak textView] in
                    guard let self, let textView else { return }
                    await self.showInlineImagesOnceWritten(importedRefs, itemID: itemID,
                                                           assetStore: store, in: textView)
                }
            }
        }

        /// Replace only the stable, already-inserted placeholder chip with its image-bearing form.
        /// If the user deleted that chip while rendering, the marker is absent and no late mutation occurs.
        private func hydratePendingSourceBlock(pendingID: String, kind: Block.Kind, anchor: SourceAnchor,
                                               thumbnailRef: String, in textView: EditorTextView) {
            guard let storage = textView.textStorage,
                  let placeholderRange = pendingSourceBlockRange(pendingID: pendingID, in: textView) else { return }

            var hydratedAnchor = anchor
            hydratedAnchor.thumbRef = thumbnailRef
            let replacement = MarkdownBridge.buildInsertableBlock(
                kind: kind, anchor: hydratedAnchor, fontSize: currentFontSize, assetStore: assetStore,
                onReveal: onRevealBlock, onPreview: onPreviewBlock
            )
            storage.replaceCharacters(in: placeholderRange, with: replacement)
            scheduleWriteBack()
        }

        /// Locates a pending source block without relying on the current selection. The render task uses
        /// this before importing its asset so deleting the block while it renders leaves neither a late
        /// text mutation nor an orphaned thumbnail asset behind.
        private func pendingSourceBlockRange(pendingID: String,
                                             key: NSAttributedString.Key = .notePendingThumbnailID,
                                             in textView: EditorTextView) -> NSRange? {
            guard let storage = textView.textStorage, storage.length > 0 else { return nil }
            let fullRange = NSRange(location: 0, length: storage.length)
            var placeholderRange: NSRange?
            storage.enumerateAttribute(key, in: fullRange) { value, range, stop in
                if value as? String == pendingID {
                    placeholderRange = range
                    stop.pointee = true
                }
            }
            return placeholderRange
        }

        // MARK: Passage copy / paste (W7-S2)

        /// Copy the current selection as a `com.archivenotes.passage` payload when a NOTE is loaded
        /// (07-extracts §5). Writes plain + system RTF + the passage UTI, so external apps and note
        /// pastes get text/RTF while an extract paste restores full provenance. Returns false (→ the
        /// default RTF/plain copy) when no note is loaded or nothing is selected.
        func copyPassageIfNote() -> Bool {
            guard let textView, !currentIsRaw, let fmt = formattingContext,
                  fmt.currentItemKind == .note, let noteId = fmt.currentItemID else { return false }
            let source = EditorPassageSource(textView: textView, sourceNoteId: noteId,
                                             sourceTitle: fmt.currentItemTitle,
                                             sourceDateDisplay: fmt.currentItemDateDisplay,
                                             assetStore: assetStore)
            guard let payload = ExtractBuilder.passagePayload(fromSelectionIn: source) else { return false }
            return PassagePasteboard.write(payload, rtf: rtfForSelection(textView))
        }

        /// Paste a `com.archivenotes.passage` payload as note-passage block(s) into an EXTRACT editor
        /// (07-extracts §5). Declines (→ falls through to plain paste) unless an extract is loaded and a
        /// passage payload is present; the markdown is coerced to notes-only + rendered exactly as a
        /// saved-then-reloaded extract would render (chip + body).
        func handlePassagePaste(from pasteboard: NSPasteboard = .general) -> Bool {
            guard let textView, textView.isEditable, !currentIsRaw, formattingContext?.currentItemKind == .extract,
                  let payload = PassagePasteboard.read(from: pasteboard) else { return false }
            // Copy the payload's inline-image BYTES into THIS extract's own assets/ (reserve→write,
            // no-overwrite guard) and rewrite refs on collision, so pasted images persist instead of
            // dangling as missing-asset placeholders. Writes go only through the audited ItemAssetStore.
            var importedRefs: Set<String> = []
            let markdown = ExtractBuilder.pastedExtractMarkdown(from: payload) { data, bare in
                guard let ref = try? assetStore?.addAsset(data, preferredName: bare) else { return nil }
                importedRefs.insert(ref)
                return ref
            }
            guard !markdown.isEmpty else { return false }
            let attributed = MarkdownBridge.parse(markdown: markdown, fontSize: currentFontSize,
                                                  assetStore: assetStore,
                                                  onRevealBlock: onRevealBlock,
                                                  onPreviewBlock: onPreviewBlock,
                                                  onJumpBlock: onJumpBlock,
                                                  passageSummaries: passageSummaries)
            textView.undoManager?.beginUndoGrouping()
            textView.insertStyled(attributed, replacementRange: textView.selectedRange())
            textView.undoManager?.endUndoGrouping()
#if DEBUG
            // W9.cand2: a paste inserts chips without a full restyle, so cache them here too.
            textView.refreshUITestPassageChipStateSnapshot()
#endif
            scheduleWriteBack()
            // The copies' bytes land on a background task, so the images just inserted drew "Missing";
            // swap them in once written, as the source-block paste does (W40.fix-notes-extract-paste-edges).
            if let store = assetStore, !importedRefs.isEmpty {
                let itemID = formattingContext?.currentItemID
                Task { [weak self, weak textView] in
                    guard let self, let textView else { return }
                    await self.showInlineImagesOnceWritten(importedRefs, itemID: itemID,
                                                           assetStore: store, in: textView)
                }
            }
            return true
        }

        /// System RTF for the primary selected range (the copy path's rich-text fallback), or nil when
        /// nothing is selected / RTF generation fails.
        private func rtfForSelection(_ textView: NSTextView) -> Data? {
            let sel = textView.selectedRange()
            guard sel.length > 0, let storage = textView.textStorage,
                  sel.location + sel.length <= storage.length else { return nil }
            let sub = storage.attributedSubstring(from: sel)
            return try? sub.data(from: NSRange(location: 0, length: sub.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        }

        // MARK: - DEBUG test seam (W8-S7 §3.3)

#if DEBUG
        /// Replace the whole body from a Markdown string (parsed styled, or raw when in raw mode), then
        /// synchronously write back to the binding so a UITest can assert the saved `.md` immediately.
        func uiTestReplaceMarkdown(_ markdown: String) {
            guard let textView else { return }
            textView.uiTestReplace(with: attributedForTest(markdown))
            flushWriteBack()
        }

        /// Insert a Markdown fragment at the caret (styled, or raw when in raw mode); schedules write-back.
        func uiTestInsertMarkdown(_ markdown: String) {
            guard let textView else { return }
            textView.uiTestInsert(attributedForTest(markdown))
            scheduleWriteBack()
        }

        /// Set the editor selection to a clamped range (supports the extract-from-selection check, G9).
        func uiTestSetSelection(_ location: Int, _ length: Int) {
            textView?.uiTestSetSelection(location: location, length: length)
        }

        /// Drive the real image-paste path from the general pasteboard (G4) without ⌘V focus routing, then
        /// flush so the `![](…)` inline reference is on disk immediately (the asset bytes persist on a
        /// background task, so the file lands shortly after).
        ///
        /// Returns a DIAGNOSIS (W9.g4-flake), like `uiTestPastePassage`: the outcome, and on a decline which
        /// of `tryPasteImage`'s guards said no, re-read afterwards from state the declining path did not
        /// mutate. `store=` is the asset store's target item and `sel=` the pane's selected item — they must
        /// agree, or the bytes went into another note's `assets/`.
        func uiTestPasteImage() -> String {
            guard let textView else { return "declined:noTextView" }
            guard textView.isEditable else { return "declined:disabled" }
            let handled = textView.uiTestPasteImage()
            let store = textView.assetStore
            let target: String
            if let item = store as? ItemAssetStore {
                target = item.itemID.map { String($0.uuidString.prefix(8)) } ?? "noItem"
            } else {
                target = store == nil ? "nil" : "other"
            }
            let sel = formattingContext?.currentItemID.map { String($0.uuidString.prefix(8)) } ?? "nil"
            let state = "store=\(target) sel=\(sel)"
            if handled { flushWriteBack(); return "ok \(state)" }
            if store == nil { return "declined:noAssetStore \(state)" }
            let pb = NSPasteboard.general
            if pb.data(forType: .png) == nil, pb.data(forType: .tiff) == nil {
                return "declined:noImageOnPasteboard \(state)"
            }
            return "declined:addAssetFailed \(state)"
        }

        /// Fire the first note-passage chip's Jump-to-Source callback (G10) — read-only navigation, so no
        /// write-back. Bypasses only the un-hit-testable chip-button gesture; the anchor's real `onJump`
        /// (→ `NotesModel.openItem`) runs verbatim. Returns whether a note-passage chip was found.
        @discardableResult
        func uiTestJumpFirstPassage() -> Bool {
            return textView?.uiTestJumpFirstPassage() ?? false
        }

        /// Fire the first reader-page chip's Reveal-in-Reader callback (G6) — read-only dispatch, so no
        /// write-back. Bypasses only the un-hit-testable chip-button gesture; the anchor's real `onReveal`
        /// (→ `openExternalURL`) runs verbatim. Returns whether a reveal-able source chip was found.
        @discardableResult
        func uiTestRevealFirstSource() -> Bool {
            return textView?.uiTestRevealFirstSource() ?? false
        }

        /// Open the first reader-page chip's preview popover (W9.e2-paste) — read-only, so no write-back.
        @discardableResult
        func uiTestPreviewFirstSource() -> Bool {
            return textView?.uiTestPreviewFirstSource() ?? false
        }

        /// Fire the first Zotero chip's Open-in-Zotero path (G11) — read-only dispatch, so no write-back.
        /// Bypasses only the un-hit-testable chip-button gesture; the same `openExternalURL` dispatch runs.
        /// Returns whether a Zotero chip was found.
        @discardableResult
        func uiTestOpenFirstZotero() -> Bool {
            return textView?.uiTestOpenFirstZotero() ?? false
        }

        /// Run the REAL passage-copy handler (`copy(_:)`'s `passageCopyHandler`) on the current selection
        /// — the copy half of W14.3's live copy→paste. Read-only w.r.t. the store; it only writes the
        /// pasteboard. Returns whether a passage payload was written (false ⇒ the production path would
        /// have fallen through to the plain RTF copy, which is itself the finding).
        /// Returns a DIAGNOSIS for the same reason `uiTestPastePassage` does (W21.vmgui-g13): this is the
        /// OTHER half of the round-trip under test, and it was the remaining silent one. `copyPassageIfNote`
        /// has five declines of its own and reported them through a `Bool` the seam discarded, so G13 could
        /// only assert the copy BUTTON was clickable. That matters here specifically: a copy that succeeds
        /// while embedding no image bytes is indistinguishable from a healthy copy, and it makes the paste
        /// report `ok` while importing nothing. `imgs=` is the count actually written to the pasteboard.
        func uiTestCopyPassage() -> String {
            let wrote = copyPassageIfNote()
            let imgs = PassagePasteboard.read()?.segments.reduce(0) { $0 + $1.assetPNGs.count } ?? -1
            let segs = PassagePasteboard.read()?.segments.count ?? -1
            let state = "segs=\(segs) imgs=\(imgs)"
            if wrote { return "ok \(state)" }
            if textView == nil { return "declined:noTextView \(state)" }
            if currentIsRaw { return "declined:rawMode \(state)" }
            guard let fmt = formattingContext else { return "declined:noFormattingContext \(state)" }
            if fmt.currentItemKind != .note {
                return "declined:itemKindNotNote(\(fmt.currentItemKind.map { "\($0)" } ?? "nil")) \(state)"
            }
            if fmt.currentItemID == nil { return "declined:noCurrentItemID \(state)" }
            // Everything above held, so `passagePayload` returned nil — which it does only for an EMPTY
            // selection (`passageBlocks(fromSelectionIn:)` filters `$0.length > 0`, then `guard
            // !passages.isEmpty`). That points at the selection seam, not at the copy.
            return "declined:emptySelection \(state)"
        }

        /// Run the REAL passage-paste handler (`paste(_:)`'s `passagePasteHandler`) — the paste half of
        /// W14.3, i.e. `ExtractBuilder.pastedExtractMarkdown(from:importingAssetsVia:)` importing the
        /// payload's image bytes into THIS extract's own `assets/`. Flushes the write-back (like
        /// `uiTestPasteImage`) so the `.md` is on disk when the test reads it, instead of waiting out the
        /// autosave debounce.
        ///
        /// Returns a DIAGNOSIS — the outcome, and when it declines, which of `handlePassagePaste`'s four
        /// guards said no (W21.vmgui-g13). Deliberately NOT `@discardableResult`: the whole defect this
        /// closes is a caller reading a handler's silence as success, and `@discardableResult` re-licenses
        /// exactly that for the next caller.
        ///
        /// The production path runs FIRST and unmodified; the guards are only re-read afterwards, to name a
        /// decline that already happened. They are pure reads of state that the declining path did not
        /// mutate, so the re-read cannot disagree with the decision it is describing.
        ///
        /// `kind=` and `store=` are here because they are the two values the outcome actually turns on and
        /// neither is observable from a UITest: `kind` is the guard
        /// (`formattingContext?.currentItemKind == .extract`, set only by `NoteEditorPane`'s
        /// `syncFormattingIdentity()` on `onAppear`/selection-change and never re-synced afterwards), and
        /// `store` is the DESTINATION — `ItemAssetStore.addAsset` picks its directory from `itemID`, which
        /// `refreshAssetStore(for:)` retargets per selection. A paste that reports `ok` with `store=` set to
        /// the SOURCE note's id has imported the bytes into the wrong item's `assets/`, which is
        /// indistinguishable at the filesystem from "no import happened" if you only look where you expected
        /// the bytes to land.
        func uiTestPastePassage() -> String {
            let handled = handlePassagePaste()
            let kind = formattingContext?.currentItemKind.map { "\($0)" } ?? "nil"
            let target = (assetStore as? ItemAssetStore)?.itemID
            // `imgs=` is the observable that makes an `ok` outcome mean something. `ExtractBuilder`'s import
            // loop iterates `passage.pendingAssets` and `continue`s past a nil import, so a payload carrying
            // ZERO image bytes still yields non-empty markdown and `handlePassagePaste` still returns true —
            // `ok` with `imgs=0` is "the paste ran and imported nothing", which is G13's exact symptom and was
            // indistinguishable from a healthy paste without this count. `read()` is side-effect-free.
            let imgs = PassagePasteboard.read()?.segments.reduce(0) { $0 + $1.assetPNGs.count } ?? -1
            let state = "kind=\(kind) store=\(target?.uuidString.prefix(8) ?? "nil") imgs=\(imgs)"
            if handled { flushWriteBack(); return "ok \(state)" }
            if textView == nil { return "declined:noTextView \(state)" }
            if currentIsRaw { return "declined:rawMode \(state)" }
            if formattingContext?.currentItemKind != .extract { return "declined:itemKindNotExtract \(state)" }
            if PassagePasteboard.read() == nil { return "declined:noPassagePayload \(state)" }
            // The only exit left is `pastedExtractMarkdown` returning "". NOT "coerced away":
            // `coercedToNotesOnly` maps blocks 1:1 (a non-note-passage block is REWRITTEN to `.freeform`,
            // never dropped), so `serializedExtractBody`'s `guard !coerced.isEmpty` can only fire on a
            // zero-segment payload — which `passagePayload` forbids — or a `BlockParser.serialize` that
            // returned "". Naming coercion here would send the next reader to code that cannot be the cause.
            return "declined:emptySerializedBody \(state)"
        }

        /// The attributed string a test commit inserts: raw mode → monospaced plain; styled → the same
        /// `MarkdownBridge.parse` the real load path uses (so styling + serialize-back match).
        private func attributedForTest(_ markdown: String) -> NSAttributedString {
            if currentIsRaw {
                return NSAttributedString(string: markdown, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: currentFontSize, weight: .regular),
                    .foregroundColor: NSColor.textColor
                ])
            }
            return MarkdownBridge.parse(markdown: markdown, fontSize: currentFontSize,
                                        assetStore: assetStore, onRevealBlock: onRevealBlock,
                                        onPreviewBlock: onPreviewBlock, onJumpBlock: onJumpBlock,
                                        passageSummaries: passageSummaries)
        }
#endif
    }
}
