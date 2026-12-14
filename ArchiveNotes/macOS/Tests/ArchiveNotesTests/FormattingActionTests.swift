import Testing
import Foundation
import AppKit
import Combine
import SwiftUI
@testable import ArchiveNotes

@Suite("FormattingActionTests — W3-S3 formatting toolbar actions")
struct FormattingActionTests {

    // MARK: - Inline formatting

    @Test @MainActor
    func toggleBoldProducesBoldMarkdown() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleBold(tv, fontSize: fs)
        }
        #expect(result.trimmed == "**Hello**")
    }

    @Test @MainActor
    func toggleBoldTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleBold(tv, fontSize: fs)
            EditorFormatting.toggleBold(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func toggleItalicProducesItalicMarkdown() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleItalic(tv, fontSize: fs)
        }
        #expect(result.trimmed == "*Hello*")
    }

    @Test @MainActor
    func toggleItalicTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleItalic(tv, fontSize: fs)
            EditorFormatting.toggleItalic(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func toggleInlineCodeProducesCodeMarkdown() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleInlineCode(tv, fontSize: fs)
        }
        #expect(result.trimmed == "`Hello`")
    }

    @Test @MainActor
    func toggleInlineCodeTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleInlineCode(tv, fontSize: fs)
            EditorFormatting.toggleInlineCode(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func boldAndItalicCombined() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleBold(tv, fontSize: fs)
            EditorFormatting.toggleItalic(tv, fontSize: fs)
        }
        #expect(result.trimmed == "***Hello***")
    }

    // MARK: - Link

    @Test @MainActor
    func applyLinkToSelection() {
        let result = applyToAll("Hello") { tv, _ in
            EditorFormatting.applyLink(tv, url: "https://example.com")
        }
        #expect(result.trimmed.contains("[Hello](https://example.com)"))
    }

    @Test @MainActor
    func removeLinkRestoresPlainText() {
        let result = applyToAll("Hello") { tv, _ in
            EditorFormatting.applyLink(tv, url: "https://example.com")
            // Re-select all after link was applied
            tv.setSelectedRange(NSRange(location: 0, length: tv.string.count))
            EditorFormatting.removeLink(tv)
        }
        // After removing link, text should serialize without link syntax
        #expect(!result.trimmed.contains("["))
        #expect(result.trimmed.contains("Hello"))
    }

    enum FormattingEdit: CaseIterable {
        case bold, italic, inlineCode, linkSelection, insertLink, removeLink
    }

    @Test(arguments: FormattingEdit.allCases) @MainActor
    func formattingEditsScheduleWriteBackAndSupportUndoRedo(_ edit: FormattingEdit) throws {
        let url = "https://example.com/📚/end"
        let tv = makeTextView(edit == .removeLink ? "[Hello](https://example.com) world" : "Hello world")
        let storage = try #require(tv.textStorage)
        let before = MarkdownBridge.serialize(storage)
        var markdown = before
        let view = MarkdownEditorView(markdown: Binding(get: { markdown }, set: { markdown = $0 }),
                                      isRaw: .constant(false))
        let coordinator = view.makeCoordinator()
        // Keep the editor focused in an offscreen window so AppKit does not end editing and flush immediately.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = tv
        try #require(window.makeFirstResponder(tv))
        coordinator.textView = tv
        tv.delegate = coordinator
        coordinator.recordAppliedSerialization()
        let undo = try #require(tv.undoManager)
        undo.groupsByEvent = false
        let word = (tv.string as NSString).range(of: "Hello")
        let insertionPoint = NSMaxRange(word) + 1
        tv.setSelectedRange(edit == .insertLink ? NSRange(location: insertionPoint, length: 0) : word)
        #expect(!coordinator.hasPendingWriteBack)
        #expect(!undo.canUndo)

        undo.beginUndoGrouping()
        switch edit {
        case .bold: EditorFormatting.toggleBold(tv, fontSize: fontSize)
        case .italic: EditorFormatting.toggleItalic(tv, fontSize: fontSize)
        case .inlineCode: EditorFormatting.toggleInlineCode(tv, fontSize: fontSize)
        case .linkSelection: EditorFormatting.applyLink(tv, url: "https://example.com")
        case .insertLink: EditorFormatting.applyLink(tv, url: url)
        case .removeLink: EditorFormatting.removeLink(tv)
        }
        undo.endUndoGrouping()

        let after = MarkdownBridge.serialize(storage)
        #expect(after != before)
        if edit == .insertLink {
            #expect(tv.string == "Hello \(url)world")
            #expect(tv.selectedRange() == NSRange(location: insertionPoint + url.utf16.count, length: 0))
        }
        #expect(coordinator.hasPendingWriteBack)
        if coordinator.hasPendingWriteBack { coordinator.flushWriteBack() }
        #expect(markdown == after)
        #expect(undo.canUndo)

        undo.undo()
        #expect(MarkdownBridge.serialize(storage) == before)
        // Undo and Redo must update the binding even if AppKit flushes write-back immediately.
        #expect(coordinator.hasPendingWriteBack || markdown == before)
        if coordinator.hasPendingWriteBack { coordinator.flushWriteBack() }
        #expect(markdown == before)
        #expect(undo.canRedo)

        undo.redo()
        #expect(MarkdownBridge.serialize(storage) == after)
        #expect(coordinator.hasPendingWriteBack || markdown == after)
        if coordinator.hasPendingWriteBack { coordinator.flushWriteBack() }
        #expect(markdown == after)
    }

    @Test @MainActor
    func linkSheetCompletionCannotEditADisabledEditor() throws {
        let tv = makeTextView("Hello world")
        let storage = try #require(tv.textStorage)
        let before = NSAttributedString(attributedString: storage)
        tv.isEditable = false
        for length in [0, 5] {
            let selection = NSRange(location: 0, length: length)
            tv.setSelectedRange(selection)
            EditorFormatting.applyLink(tv, url: "https://example.com")
            #expect(storage.isEqual(to: before))
            #expect(tv.selectedRange() == selection)
        }
    }

    // MARK: - Block formatting

    @Test @MainActor
    func setHeading1() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.setHeading(tv, level: 1, fontSize: fs)
        }
        #expect(result.trimmed == "# Hello")
    }

    @Test @MainActor
    func setHeading2() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.setHeading(tv, level: 2, fontSize: fs)
        }
        #expect(result.trimmed == "## Hello")
    }

    @Test @MainActor
    func setHeadingThenPlain() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.setHeading(tv, level: 1, fontSize: fs)
            EditorFormatting.setPlain(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func setUnorderedList() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleUnorderedList(tv, fontSize: fs)
        }
        #expect(result.trimmed == "- Hello")
    }

    @Test @MainActor
    func toggleUnorderedListTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleUnorderedList(tv, fontSize: fs)
            EditorFormatting.toggleUnorderedList(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func setOrderedList() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleOrderedList(tv, fontSize: fs)
        }
        #expect(result.trimmed == "1. Hello")
    }

    @Test @MainActor
    func toggleOrderedListTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleOrderedList(tv, fontSize: fs)
            EditorFormatting.toggleOrderedList(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func setBlockquote() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleBlockquote(tv, fontSize: fs)
        }
        #expect(result.trimmed == "> Hello")
    }

    @Test @MainActor
    func toggleBlockquoteTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleBlockquote(tv, fontSize: fs)
            EditorFormatting.toggleBlockquote(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    @Test @MainActor
    func setCodeBlock() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleCodeBlock(tv, fontSize: fs)
        }
        #expect(result.trimmed == "```\nHello\n```")
    }

    @Test @MainActor
    func toggleCodeBlockTwiceIsNoOp() {
        let result = applyToAll("Hello") { tv, fs in
            EditorFormatting.toggleCodeBlock(tv, fontSize: fs)
            EditorFormatting.toggleCodeBlock(tv, fontSize: fs)
        }
        #expect(result.trimmed == "Hello")
    }

    // MARK: - State query

    @Test @MainActor
    func stateReflectsBold() {
        let tv = makeTextView("Hello")
        tv.setSelectedRange(NSRange(location: 0, length: tv.string.count))
        EditorFormatting.toggleBold(tv, fontSize: 14)
        let state = EditorFormatting.currentState(for: tv)
        #expect(state.isBold)
        #expect(!state.isItalic)
    }

    @Test @MainActor
    func stateReflectsHeading() {
        let tv = makeTextView("Hello")
        tv.setSelectedRange(NSRange(location: 0, length: tv.string.count))
        EditorFormatting.setHeading(tv, level: 2, fontSize: 14)
        let state = EditorFormatting.currentState(for: tv)
        #expect(state.headingLevel == 2)
        // Heading bold is structural, not user-toggled
        #expect(!state.isBold)
    }

    @Test @MainActor
    func stateReflectsList() {
        let tv = makeTextView("Hello")
        tv.setSelectedRange(NSRange(location: 0, length: tv.string.count))
        EditorFormatting.toggleUnorderedList(tv, fontSize: 14)
        let state = EditorFormatting.currentState(for: tv)
        #expect(state.isUnorderedList)
    }

    // MARK: - Emphasis with spaces at its edges (W40.fix-notes-bold-space)

    /// A style applied to a selection with a space at either edge writes the space outside the delimiters, and the
    /// text comes back styled with no asterisks in it. `**Day **` is not bold in CommonMark: it was saved that way,
    /// reopened as literal `**Day **`, and escaped to `\*\*Day \*\*` on the next save.
    @Test(arguments: [
        ("bold", "**Day** one", "Day ", true, false),
        ("italic", "*Day* one", "Day ", false, true),
        ("bold italic", "***Day*** one", "Day ", true, true),
    ])
    @MainActor
    func emphasisEndingInSpaceRoundTrips(_ name: String, _ expected: String, _ styled: String,
                                         _ bold: Bool, _ italic: Bool) {
        let tv = makeTextView("Day one")
        tv.setSelectedRange(NSRange(location: 0, length: styled.utf16.count))
        if bold { EditorFormatting.toggleBold(tv, fontSize: fontSize) }
        if italic { EditorFormatting.toggleItalic(tv, fontSize: fontSize) }
        let saved = MarkdownBridge.serialize(tv.textStorage!)
        #expect(saved.trimmed == expected, "\(name)")

        let reopened = MarkdownBridge.parse(markdown: saved, fontSize: fontSize)
        #expect(reopened.string.trimmed == "Day one", "\(name)")
        let traits = NSFontManager.shared.traits(of: reopened.attribute(.font, at: 0, effectiveRange: nil) as! NSFont)
        #expect(traits.contains(.boldFontMask) == bold, "\(name)")
        #expect(traits.contains(.italicFontMask) == italic, "\(name)")
        #expect(MarkdownBridge.serialize(reopened) == saved, "\(name): a second save changes nothing")
    }

    @Test @MainActor
    func boldStartingWithSpaceKeepsTheSpaceOutside() {
        let tv = makeTextView("one day")
        tv.setSelectedRange(NSRange(location: 3, length: 4))
        EditorFormatting.toggleBold(tv, fontSize: fontSize)
        let saved = MarkdownBridge.serialize(tv.textStorage!)
        #expect(saved.trimmed == "one **day**")
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: saved, fontSize: fontSize)) == saved)
    }

    @Test @MainActor
    func boldSpaceAloneWritesNoDelimiters() {
        let tv = makeTextView("one two")
        tv.setSelectedRange(NSRange(location: 3, length: 1))
        EditorFormatting.toggleBold(tv, fontSize: fontSize)
        #expect(MarkdownBridge.serialize(tv.textStorage!).trimmed == "one two")
    }

    // MARK: - View-update publish guard (S-055 / W49.notes-s055-verify)

    @Test @MainActor
    func updateStateDoesNotRepublishUnchangedFormattingState() {
        let tv = makeTextView("Plain text")
        let ctx = FormattingContext()
        ctx.textView = tv
        ctx.updateState()
        var publishes = 0
        let bag = ctx.objectWillChange.sink { _ in publishes += 1 }
        defer { bag.cancel() }

        ctx.updateState()
        #expect(publishes == 0)

        tv.setSelectedRange(NSRange(location: 0, length: 5))
        EditorFormatting.toggleBold(tv, fontSize: fontSize)
        ctx.updateState()
        #expect(publishes == 1)
        #expect(ctx.state.isBold)

        ctx.updateState()
        #expect(publishes == 1)
    }

    @Test @MainActor
    func selectionChangeDuringViewUpdateDefersFormattingStatePublish() async {
        let tv = makeTextView("**Bold** text")
        let ctx = FormattingContext()
        ctx.textView = tv
        let editor = MarkdownEditorView(markdown: .constant("**Bold** text"), isRaw: .constant(false), formatting: ctx)
        let coordinator = MarkdownEditorView.Coordinator(editor)
        coordinator.textView = tv
        coordinator.formattingContext = ctx

        var publishes = 0
        let bag = ctx.objectWillChange.sink { _ in publishes += 1 }
        defer { bag.cancel() }

        coordinator.isInViewUpdate = true
        tv.setSelectedRange(NSRange(location: 0, length: 4))
        coordinator.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: tv))
        // Must not publish synchronously while inside makeNSView / updateNSView.
        #expect(publishes == 0)
        #expect(!ctx.state.isBold)
        coordinator.isInViewUpdate = false

        // Next run-loop turn applies the coalesced update cleanly.
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { cont.resume() }
        }
        #expect(publishes == 1)
        #expect(ctx.state.isBold)
    }

    // MARK: - S-293 — Formatting toolbar Blockquote accessibility label

    @Test @MainActor
    func blockquoteToolbarButtonExposesBlockquoteAccessibilityLabelNotLyrics() throws {
        let quote = try #require(
            FormattingToolbar.allToggleButtonSpecs.first { $0.identifier == "an.editor.toolbar.quote" }
        )
        #expect(quote.accessibilityLabel == "Blockquote")
        #expect(quote.accessibilityLabel != "Lyrics")
        #expect(quote.help.hasPrefix(quote.accessibilityLabel))

        for spec in FormattingToolbar.allToggleButtonSpecs {
            #expect(!spec.accessibilityLabel.isEmpty, "Missing accessibility label for \(spec.identifier)")
            #expect(spec.accessibilityLabel != "Lyrics", "SF Symbol default leaked on \(spec.identifier)")
            #expect(spec.help.hasPrefix(spec.accessibilityLabel), "Label should match tooltip prefix for \(spec.identifier)")
        }

        // Verify the view builds cleanly and its source attaches `.accessibilityLabel(spec.accessibilityLabel)`.
        let toolbar = FormattingToolbar(context: FormattingContext())
        _ = toolbar.body
    }

    // MARK: - Helpers

    private let fontSize: CGFloat = 14

    @MainActor
    private func makeTextView(_ markdown: String) -> EditorTextView {
        let tv = EditorTextView()
        let parsed = MarkdownBridge.parse(markdown: markdown, fontSize: fontSize)
        tv.textStorage?.setAttributedString(parsed)
        return tv
    }

    /// Parse markdown, select all, apply action, serialize, return result.
    @MainActor
    private func applyToAll(_ markdown: String,
                            action: (NSTextView, CGFloat) -> Void) -> String {
        let tv = makeTextView(markdown)
        tv.setSelectedRange(NSRange(location: 0, length: tv.string.count))
        action(tv, fontSize)
        return MarkdownBridge.serialize(tv.textStorage!)
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
