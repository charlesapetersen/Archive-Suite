import Testing
import AppKit
import Foundation
import SwiftUI
@testable import ArchiveNotes
import ArchiveNotesCore

@Suite("EditorBindingTests — W3-S1 editor plumbing")
struct EditorBindingTests {

    // MARK: - EditorTextView basics

    @Test @MainActor
    func textViewUsesTextKit2() {
        let tv = EditorTextView()
        #expect(tv.textLayoutManager != nil, "EditorTextView must use TextKit 2")
    }

    @Test @MainActor
    func textViewUndoEnabled() {
        let tv = EditorTextView()
        #expect(tv.allowsUndo)
    }

    @Test @MainActor
    func textViewFindBarEnabled() {
        let tv = EditorTextView()
        #expect(tv.usesFindBar)
        #expect(tv.isIncrementalSearchingEnabled)
    }

    @Test @MainActor
    func rawModeToggleChangesFont() {
        let tv = EditorTextView()
        tv.applyRawMode(false, fontSize: 14)
        let styledFont = tv.font
        tv.applyRawMode(true, fontSize: 14)
        let rawFont = tv.font
        #expect(styledFont != rawFont, "Raw mode should use a different (monospaced) font")
    }

    @Test @MainActor
    func rawModeFontIsMonospaced() {
        let tv = EditorTextView()
        tv.applyRawMode(true, fontSize: 14)
        let font = tv.font!
        // Monospaced system font has "Menlo" or contains "Mono" in its name,
        // or we can check the font descriptor traits.
        let traits = font.fontDescriptor.symbolicTraits
        #expect(traits.contains(.monoSpace), "Raw-mode font must be monospaced")
    }

    // MARK: - Coordinator write-back

    @Test(arguments: [false, true]) @MainActor
    func largePlainPasteStaysWithItsOriginalStyledBody(switchToRaw: Bool) async throws {
        let first = BindingHolder("First note")
        let second = BindingHolder("Second note")
        let firstID = UUID(), secondID = UUID()
        let flushBox = EditorFlushBox()
        func editor(_ holder: BindingHolder, id: UUID) -> MarkdownEditorView {
            MarkdownEditorView(
                markdown: Binding(get: { holder.markdown }, set: { holder.markdown = $0 }),
                isRaw: Binding(get: { holder.isRaw }, set: { holder.isRaw = $0 }),
                flushBox: flushBox,
                contentID: id
            )
        }
        func findEditor(in view: NSView) -> EditorTextView? {
            if let editor = view as? EditorTextView { return editor }
            return view.subviews.lazy.compactMap { findEditor(in: $0) }.first
        }

        let host = NSHostingView(rootView: editor(first, id: firstID))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        let textView = try #require(findEditor(in: host))
        #expect(textView.string == "First note")
        let flush = try #require(flushBox.flush)
        let marker = "<!-- block: reader-page -->"
        let paste = String(repeating: "Plain text.\n", count: 1_000) + marker
        #expect(paste.count > 10_000)
        textView.setSelectedRange(NSRange(location: 0, length: textView.string.utf16.count))
        textView.insertPlainText(paste)

        if switchToRaw {
            first.isRaw = true
            host.rootView = editor(first, id: firstID)
        } else {
            flush() // The note pane flushes the outgoing editor before binding the next note.
            host.rootView = editor(second, id: secondID)
        }
        host.layoutSubtreeIfNeeded()
        #expect(findEditor(in: host) === textView, "the host must reuse the same AppKit editor")
        #expect(textView.isRichText != switchToRaw, "the switch must finish before the deferred paste can run")
        let shown = switchToRaw ? first.markdown : "Second note"
        let installedExpectedBody = textView.string == shown
        #expect(installedExpectedBody)

        try await Task.sleep(for: .milliseconds(30))
        flushBox.flush?()
        let stillShowsExpectedBody = textView.string == shown
        #expect(stillShowsExpectedBody, "a deferred paste must never mutate the newly installed buffer")
        #expect(textView.textStorage?.containsAttachments == false, "plain paste must never create a chip")
        let destinationWasUnchanged = second.markdown == "Second note" && (!switchToRaw || first.markdown == shown)
        #expect(destinationWasUnchanged)
        let saved = MarkdownBridge.parse(markdown: first.markdown)
        #expect(saved.string.contains(marker), "the original note must save the literal marker")
        #expect(!saved.containsAttachments, "the pasted marker must stay plain text after reopening the note")
    }

    @Test @MainActor
    func coordinatorFlushWritesBackToBinding() {
        let holder = BindingHolder("initial")
        let coordinator = makeCoordinator(holder: holder)
        coordinator.textView?.string = "changed by user"
        coordinator.flushWriteBack()
        #expect(holder.markdown == "changed by user")
    }

    /// W35.vm-mem-fu1: the styled round trip is not byte-lossless, so a focus-loss flush of a note the
    /// user never touched used to rewrite it (trailing newline dropped, `modified` bumped). The flush
    /// must compare against the editor's own serialization at load, and a real edit must still save.
    @Test @MainActor
    func flushOfUneditedStyledNoteDoesNotRewriteIt() {
        let original = "Notes on the Lovelace paper.\n"
        let holder = BindingHolder(original)
        let coordinator = makeCoordinator(holder: holder)
        let tv = coordinator.textView!
        tv.replaceStyledDocument(with: MarkdownBridge.parse(markdown: original))
        coordinator.recordAppliedSerialization()
        #expect(MarkdownBridge.serialize(tv.textStorage!) != original,
                "precondition: this body does not survive the styled round trip byte for byte")

        coordinator.flushWriteBack()
        #expect(holder.markdown == original, "an unedited note must not be written back")

        tv.textStorage!.append(NSAttributedString(string: " More."))
        coordinator.flushWriteBack()
        #expect(holder.markdown != original && holder.markdown.contains("More."), "a real edit must still be written back")

        // Undoing back to the loaded text is an edit relative to what was pushed, so it saves too.
        tv.textStorage!.deleteCharacters(in: NSRange(location: tv.textStorage!.length - 6, length: 6))
        coordinator.flushWriteBack()
        #expect(!holder.markdown.contains("More."), "reverting a pushed edit must write the reverted text")
    }

    @Test @MainActor
    func coordinatorSuppressesProgrammaticWriteBack() {
        let holder = BindingHolder("initial")
        let coordinator = makeCoordinator(holder: holder)
        coordinator.isApplyingProgrammaticChange = true
        coordinator.textView?.string = "programmatic"
        coordinator.flushWriteBack()
        #expect(holder.markdown == "programmatic")
    }

    @Test @MainActor
    func switchModeWithNoEditsLeavesNothingToUndo() {
        let holder = BindingHolder("hello")
        let coordinator = makeCoordinator(holder: holder)
        let tv = coordinator.textView!
        coordinator.switchMode(to: true)
        #expect(coordinator.currentIsRaw == true)
        #expect(tv.undoManager?.canUndo == false, "a switch is not itself an undoable edit")
    }

    // MARK: - Undo across the ⌘/ switch (W49.notes-undo-across-toggle)

    /// Types `text` at the end of the note as one undo group (the test has no event loop to group by),
    /// then saves, as the debounce would.
    @MainActor
    private func type(_ text: String, into coordinator: MarkdownEditorView.Coordinator) {
        let tv = coordinator.textView!
        let um = tv.undoManager!
        um.groupsByEvent = false
        let end = NSRange(location: (tv.string as NSString).length, length: 0)
        tv.setSelectedRange(end)
        um.beginUndoGrouping()
        tv.insertText(text, replacementRange: end)
        um.endUndoGrouping()
        coordinator.flushWriteBack()
    }

    @MainActor
    private func makeStyledCoordinator(holder: BindingHolder) -> MarkdownEditorView.Coordinator {
        let coordinator = makeCoordinator(holder: holder)
        coordinator.textView!.applyRawMode(false, fontSize: 14)
        coordinator.textView!.replaceStyledDocument(with: MarkdownBridge.parse(markdown: holder.markdown))
        coordinator.recordAppliedSerialization()
        return coordinator
    }

    @Test @MainActor
    func styledEditsUndoAfterSwitchToRaw() {
        let holder = BindingHolder("Alpha")
        let coordinator = makeStyledCoordinator(holder: holder)
        let tv = coordinator.textView!
        type(" one", into: coordinator)
        type(" two", into: coordinator)
        #expect(holder.markdown.contains("Alpha one two"))

        holder.isRaw = true
        #expect(coordinator.switchMode(to: true))
        #expect(tv.string.contains("Alpha one two"), "the switch shows the latest text")
        #expect(tv.undoManager?.canUndo == true, "the styled edits stay undoable in raw")

        tv.undoManager!.undo()
        #expect(tv.string.contains("Alpha one") && !tv.string.contains("two"))
        #expect(holder.markdown.contains("Alpha one") && !holder.markdown.contains("two"),
                "an undo after the switch is saved like any edit")
        tv.undoManager!.undo()
        #expect(tv.string.contains("Alpha") && !tv.string.contains("one"))
        #expect(tv.undoManager?.canUndo == false)

        tv.undoManager!.redo()
        #expect(tv.string.contains("Alpha one") && !tv.string.contains("two"), "redo steps forward again")
        #expect(holder.markdown.contains("Alpha one"))
    }

    @Test @MainActor
    func rawEditsUndoAfterSwitchToStyled() {
        let holder = BindingHolder("Alpha")
        holder.isRaw = true
        let coordinator = makeCoordinator(holder: holder)
        coordinator.currentIsRaw = true
        coordinator.recordAppliedSerialization()
        let tv = coordinator.textView!
        type(" **bold**", into: coordinator)
        #expect(holder.markdown == "Alpha **bold**")

        holder.isRaw = false
        #expect(coordinator.switchMode(to: false))
        #expect(tv.string.contains("bold") && !tv.string.contains("**"), "styled view renders the edit")
        tv.undoManager!.undo()
        #expect(!tv.string.contains("bold"), "the raw edit is undone in the styled view")
        #expect(!holder.markdown.contains("bold"))
        #expect(!coordinator.currentIsRaw, "undo does not switch the view back")

        // Typing on top of a carried step, then undoing both and redoing both: the carried redo puts back
        // the exact storage the typing's own redo was recorded against.
        let um = tv.undoManager!
        um.redo()
        #expect(tv.string.contains("bold"))
        type(" more", into: coordinator)
        let typed = tv.string
        um.undo()
        um.undo()
        #expect(!tv.string.contains("bold"))
        um.redo()
        um.redo()
        coordinator.flushWriteBack()
        #expect(tv.string == typed)
        #expect(holder.markdown.contains("bold") && holder.markdown.contains("more"))
    }

    @Test @MainActor
    func undoCrossesSeveralSwitches() {
        let holder = BindingHolder("Start")
        let coordinator = makeStyledCoordinator(holder: holder)
        let tv = coordinator.textView!
        type(" A", into: coordinator)            // styled
        holder.isRaw = true
        #expect(coordinator.switchMode(to: true))
        type(" B", into: coordinator)            // raw
        holder.isRaw = false
        #expect(coordinator.switchMode(to: false))
        type(" C", into: coordinator)            // styled
        holder.isRaw = true
        #expect(coordinator.switchMode(to: true))
        #expect(holder.markdown.contains("Start A B C"))

        let um = tv.undoManager!
        um.undo()
        #expect(holder.markdown.contains("Start A B") && !holder.markdown.contains("C"))
        um.undo()
        #expect(holder.markdown.contains("Start A") && !holder.markdown.contains("B"))
        um.undo()
        #expect(holder.markdown.contains("Start") && !holder.markdown.contains("A"))
        #expect(um.canUndo == false)

        // Back to styled with the undone steps on the redo side: they cross the switch too.
        holder.isRaw = false
        #expect(coordinator.switchMode(to: false))
        #expect(tv.string.contains("Start") && !tv.string.contains("A"), "the text is where the undos left it")
        #expect(um.canUndo == false)
        #expect(um.canRedo == true)
        um.redo()
        #expect(holder.markdown.contains("Start A") && !holder.markdown.contains("B"))
        um.redo()
        #expect(holder.markdown.contains("Start A B") && !holder.markdown.contains("C"))
        um.undo()
        #expect(holder.markdown.contains("Start A") && !holder.markdown.contains("B"), "undo after redo")
        um.redo()
        um.redo()
        #expect(holder.markdown.contains("Start A B C"))
        #expect(um.canRedo == false)

        // A new edit after a carried undo drops the redo side, as for any edit.
        um.undo()
        type(" D", into: coordinator)
        #expect(holder.markdown.contains("Start A B D"))
        #expect(um.canRedo == false)
        um.undo()
        coordinator.flushWriteBack()   // a typing undo saves through the debounce
        #expect(holder.markdown.contains("Start A B") && !holder.markdown.contains("D"))
        um.undo()
        #expect(holder.markdown.contains("Start A") && !holder.markdown.contains("B"),
                "the carried steps are still under the new edit")
    }

    @Test @MainActor
    func switchModePreservesText() {
        let holder = BindingHolder("# Hello\n\nSome **bold** text")
        let coordinator = makeCoordinator(holder: holder)

        // Switch to raw: the binding's markdown string is shown verbatim
        coordinator.switchMode(to: true)
        let rawText = coordinator.textView!.string
        #expect(rawText.contains("Hello"), "Text content must survive raw-mode switch")
        #expect(rawText.contains("bold"), "Text content must survive raw-mode switch")

        // Switch back to styled: text content preserved (bridge may normalize formatting)
        coordinator.switchMode(to: false)
        let styledText = coordinator.textView!.string
        #expect(styledText.contains("Hello"), "Text content must survive styled-mode switch")
        #expect(styledText.contains("bold"), "Text content must survive styled-mode switch")
    }

    @Test @MainActor
    func hardStyledParseFailureKeepsRawSourceAndShowsReason() async {
        let source = "# Original\n\n**Keep this Markdown**"
        let holder = BindingHolder(source)
        var failureMessage: String?
        let coordinator = makeCoordinator(holder: holder) { failureMessage = $0 }
        #expect(coordinator.switchMode(to: true))
        let rawBefore = coordinator.textView?.string
        let markdownBefore = holder.markdown
        #expect(rawBefore?.contains("Keep this Markdown") == true)
        holder.isRaw = false  // the button requested styled mode
        coordinator.forceStyledParseFailureForTesting = true

        #expect(!coordinator.switchMode(to: false))
        #expect(coordinator.currentIsRaw)
        #expect(coordinator.textView?.string == rawBefore)
        #expect(holder.markdown == markdownBefore)
        #expect(failureMessage?.contains("raw text is unchanged") == true)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(holder.isRaw, "a failed switch restores the raw-mode binding")

        coordinator.forceStyledParseFailureForTesting = false
        holder.isRaw = false
        #expect(coordinator.switchMode(to: false))
        #expect(!coordinator.currentIsRaw)
        #expect(failureMessage == nil, "a successful retry clears the banner")
    }

    /// W40.fix-notes-chip-inline-layout — a chip inserted after text on its line (the caret at the end of a
    /// sentence, or right after the image line of the page chip inserted before it) begins a line of its own,
    /// and the saved Markdown is what it was before: one line break before each header, no blank line.
    @Test @MainActor
    func insertedChipsEachBeginALine() {
        let holder = BindingHolder("Existing note text")
        let formatting = FormattingContext()
        formatting.currentItemID = UUID()
        formatting.currentItemKind = .note
        let view = MarkdownEditorView(
            markdown: Binding(get: { holder.markdown }, set: { holder.markdown = $0 }),
            isRaw: Binding(get: { holder.isRaw }, set: { holder.isRaw = $0 }),
            formatting: formatting
        )
        let coordinator = view.makeCoordinator()
        let textView = EditorTextView()
        textView.textStorage?.setAttributedString(MarkdownBridge.parse(markdown: holder.markdown))
        coordinator.textView = textView
        coordinator.parent = view
        coordinator.formattingContext = formatting
        textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))

        for page in 1...2 {
            var anchor = SourceAnchor(link: "archivereader://reveal?root=TEST&rel=Scan.pdf&page=\(page)",
                                      display: "Scan — p. \(page)", page: page)
            anchor.thumbRef = "assets/p\(page)-thumb.png"
            coordinator.insertBlock(anchor: anchor)
        }
        coordinator.flushWriteBack()

        guard let storage = textView.textStorage else { Issue.record("no text storage"); return }
        let text = storage.string as NSString
        var headers = 0
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value is BlockHeaderAttachment else { return }
            headers += 1
            #expect(range.location > 0 && text.character(at: range.location - 1) == 0x0A,
                    "the chip at \(range.location) does not begin a line")
        }
        #expect(headers == 2)
        #expect(holder.markdown.hasPrefix("Existing note text\n<!-- block: reader-page"))
        #expect(!holder.markdown.contains("\n\n<!-- block:"), "a saved header gained a blank line:\n\(holder.markdown)")
    }

    @Test @MainActor
    func sourcePasteKeepsItsStableBlockWhenTheCaretMovesBeforeThumbnailRendering() async {
        let holder = BindingHolder("Existing note text")
        let formatting = FormattingContext()
        formatting.currentItemID = UUID()
        formatting.currentItemKind = .note
        let store = ScratchAssetStore()
        let thumbnailData = Data("scratch thumbnail".utf8)
        let view = MarkdownEditorView(
            markdown: Binding(get: { holder.markdown }, set: { holder.markdown = $0 }),
            isRaw: Binding(get: { holder.isRaw }, set: { holder.isRaw = $0 }),
            formatting: formatting,
            assetStore: store,
            missingThumbnailProvider: { _ in
                try? await Task.sleep(for: .milliseconds(20))
                return thumbnailData
            }
        )
        let coordinator = view.makeCoordinator()
        let textView = EditorTextView()
        textView.textStorage?.setAttributedString(MarkdownBridge.parse(markdown: holder.markdown,
                                                                        assetStore: store))
        coordinator.textView = textView
        coordinator.parent = view
        coordinator.formattingContext = formatting
        coordinator.assetStore = store
        coordinator.missingThumbnailProvider = view.missingThumbnailProvider

        let anchor = SourceAnchor(
            link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Scan.pdf&page=5",
            display: "Scan — p. 5", page: 5
        )
        #expect(coordinator.handleSourceBlockPaste([
            .init(kind: .readerPage, anchor: anchor, thumbnailData: nil)
        ]))

        // The old implementation used this live selection after its await, silently abandoning the
        // paste if the reader kept working. Move it and type before the provider returns.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.insertText("Edited: ", replacementRange: textView.selectedRange())
        try? await Task.sleep(for: .milliseconds(100))
        coordinator.flushWriteBack()

        #expect(holder.markdown.contains("Edited:"))
        #expect(holder.markdown.contains("rel=Scan.pdf&page=5"))
        #expect(holder.markdown.contains("assets/p5-thumb.png"))
        guard let thumbnailURL = store.resolveAsset("assets/p5-thumb.png") else {
            Issue.record("The asynchronous renderer must import its thumbnail into the current scratch note")
            return
        }
        #expect((try? Data(contentsOf: thumbnailURL)) == thumbnailData)
    }

    /// W40.fix-notes-extract-paste-edges: the extract paste had the same write-behind as W9.e2-paste —
    /// its imported images drew "Missing" until the extract was reloaded. Pasted on a private pasteboard,
    /// through the production store, the image must end up shown.
    @Test @MainActor
    func extractPasteShowsItsImagesOnceTheirWritesLand() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorBindingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let noteStore = NoteStore(root: root)
        let item = Item(
            id: UUID(), kind: .extract, title: "Extract host", date: "1980", datePrecision: .year,
            dateUncertain: false, quality: nil, tags: [], zotero: [], roundup: false, created: Date(),
            modified: Date(), schema: 1, blocks: [], unknownFrontMatter: [], trailingBodyRaw: nil
        )
        _ = try await noteStore.create(item)
        let store = ItemAssetStore(store: noteStore, root: root, itemID: item.id)

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let payload = NotesPassagePayload(
            sourceNoteId: UUID(), sourceTitle: "Src", sourceDateDisplay: "1970",
            segments: [.init(sourceBlockIndex: 0, markdown: "![q](assets/q.png) one\n", assetPNGs: ["q.png": png])])
        let pasteboard = NSPasteboard(name: .init("extract-paste-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        #expect(PassagePasteboard.write(payload, to: pasteboard))

        let holder = BindingHolder("")
        let formatting = FormattingContext()
        formatting.currentItemID = item.id
        formatting.currentItemKind = .extract
        let view = MarkdownEditorView(
            markdown: Binding(get: { holder.markdown }, set: { holder.markdown = $0 }),
            isRaw: Binding(get: { holder.isRaw }, set: { holder.isRaw = $0 }),
            formatting: formatting,
            assetStore: store
        )
        let coordinator = view.makeCoordinator()
        let textView = EditorTextView()
        coordinator.textView = textView
        coordinator.parent = view
        coordinator.formattingContext = formatting
        coordinator.assetStore = store

        #expect(coordinator.handlePassagePaste(from: pasteboard))

        func image() -> InlineImageAttachment? {
            guard let storage = textView.textStorage else { return nil }
            var found: InlineImageAttachment?
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                if let image = value as? InlineImageAttachment, image.relativePath == "assets/q.png" { found = image }
            }
            return found
        }
        for _ in 0..<300 where image()?.placeholder != nil || image() == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        await store.awaitPendingWrites()
        #expect(store.resolveAsset("assets/q.png") != nil, "the pasted image's bytes should be on disk")
        let shown = try #require(image(), "the pasted block should carry its inline image")
        #expect(shown.placeholder == nil, "the editor should show the written image, not the Missing placeholder")
    }

    /// W9.e2-paste: `ItemAssetStore` writes a pasted thumbnail's bytes after it returns the reference, so
    /// the chip built at once showed the "Missing" placeholder until the note was reloaded — caught in the
    /// VM by `NotesE2PasteTests`. Both paste paths (a rendered thumbnail and a Reader payload's own) must
    /// end with the real image in the editor, through the production write-behind store.
    @Test(arguments: [false, true]) @MainActor
    func pastedThumbnailShowsTheImageOnceItsWriteLands(payloadCarriesThumbnail: Bool) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorBindingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let noteStore = NoteStore(root: root)
        let item = Item(
            id: UUID(), kind: .note, title: "Thumb host", date: "1980", datePrecision: .year,
            dateUncertain: false, quality: nil, tags: [], zotero: [], roundup: false, created: Date(),
            modified: Date(), schema: 1, blocks: [], unknownFrontMatter: [], trailingBodyRaw: nil
        )
        _ = try await noteStore.create(item)
        let store = ItemAssetStore(store: noteStore, root: root, itemID: item.id)

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try #require(rep.representation(using: .png, properties: [:]))

        let holder = BindingHolder("Existing note text")
        let formatting = FormattingContext()
        formatting.currentItemID = item.id
        formatting.currentItemKind = .note
        let view = MarkdownEditorView(
            markdown: Binding(get: { holder.markdown }, set: { holder.markdown = $0 }),
            isRaw: Binding(get: { holder.isRaw }, set: { holder.isRaw = $0 }),
            formatting: formatting,
            assetStore: store,
            missingThumbnailProvider: { _ in png }
        )
        let coordinator = view.makeCoordinator()
        let textView = EditorTextView()
        textView.textStorage?.setAttributedString(MarkdownBridge.parse(markdown: holder.markdown, assetStore: store))
        coordinator.textView = textView
        coordinator.parent = view
        coordinator.formattingContext = formatting
        coordinator.assetStore = store
        coordinator.missingThumbnailProvider = view.missingThumbnailProvider

        let anchor = SourceAnchor(
            link: "archivereader://reveal?root=7F3A1B2C-4D5E-6F78-9A0B-CDEF01234567&rel=Scan.pdf&page=5",
            display: "Scan — p. 5", page: 5
        )
        #expect(coordinator.handleSourceBlockPaste([
            .init(kind: .readerPage, anchor: anchor, thumbnailData: payloadCarriesThumbnail ? png : nil)
        ]))

        func thumbnail() -> InlineImageAttachment? {
            guard let storage = textView.textStorage else { return nil }
            var found: InlineImageAttachment?
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                if let image = value as? InlineImageAttachment, image.relativePath == "assets/p5-thumb.png" {
                    found = image
                }
            }
            return found
        }
        for _ in 0..<300 where thumbnail()?.placeholder != nil || thumbnail() == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        await store.awaitPendingWrites()
        #expect(store.resolveAsset("assets/p5-thumb.png") != nil, "the thumbnail bytes should be on disk")
        let shown = try #require(thumbnail(), "the pasted block should carry its thumbnail image")
        #expect(shown.placeholder == nil, "the editor should show the written thumbnail, not the Missing placeholder")
    }

    // The `.layoutManager` lint lives in `EditorPerfTests.noLayoutManagerInEditorSources` (W40.a4 removed
    // this file's copy, which searched from the working directory and passed when it found nothing).

    // MARK: - Helpers

    @Test @MainActor
    func serializationDebouncePublishesLatestSnapshot() async throws {
        let holder = BindingHolder("initial")
        let coordinator = makeCoordinator(holder: holder)
        let tv = coordinator.textView!
        tv.string = "first edit"
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        tv.string = "latest edit"
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        #expect(holder.markdown == "initial", "write-back waits for the debounce")
        try await Task.sleep(for: .milliseconds(650))
        #expect(holder.markdown == "latest edit")
        let snapshot = holder.markdown
        tv.string = "pending third edit"
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
        coordinator.flushWriteBack()
        #expect(holder.markdown == "pending third edit")
        #expect(snapshot == "latest edit", "a captured serialized value cannot change with the editor")
        try await Task.sleep(for: .milliseconds(500))
        #expect(holder.markdown == "pending third edit", "cancelled debounce cannot restore the older snapshot")
    }

    @MainActor
    final class BindingHolder {
        var markdown: String
        var isRaw: Bool = false
        init(_ md: String) { self.markdown = md }
    }

    @MainActor
    private func makeCoordinator(holder: BindingHolder,
                                 onParseFailure: ((String?) -> Void)? = nil) -> MarkdownEditorView.Coordinator {
        var view = MarkdownEditorView(
            markdown: Binding(get: { holder.markdown }, set: { holder.markdown = $0 }),
            isRaw: Binding(get: { holder.isRaw }, set: { holder.isRaw = $0 })
        )
        view.onParseFailure = onParseFailure
        let coordinator = view.makeCoordinator()
        let textView = EditorTextView()
        textView.string = holder.markdown
        coordinator.textView = textView
        coordinator.parent = view
        return coordinator
    }
}
