import XCTest
import AppKit
@testable import ArchiveNotes
import ArchiveNotesCore

/// Tests for block-header chip parse → serialize round-trip via `MarkdownBridge`.
/// Exercises the editor-layer block model (chips as NSTextAttachments with `noteBlockSource`
/// attribute), NOT the storage-layer `BlockParser` (tested in `BlockParserTests`).
@MainActor
final class BlockChipTests: XCTestCase {

    /// TextKit asks for the attachment's image as well as its live view. The default
    /// nil-data attachment supplies a folded-document icon which can cover the chip.
    func testViewBackedChipDoesNotDrawAFileIcon() throws {
        let anchors = [
            SourceAnchor(link: "archivereader://reveal?root=TEST&rel=sample.pdf&page=1",
                         display: "sample.pdf — p. 1", page: 1),
            SourceAnchor(display: "Lovelace, 1843", zoteroSelect: "zotero://select/items/ABC123"),
            SourceAnchor.notePassage(sourceNoteId: UUID(), sourceBlockIndex: 0,
                                     sourceTitle: "Source passage", sourceDateDisplay: "")
        ]
        let storage = NSTextContentStorage()
        for anchor in anchors {
            let attachment = BlockHeaderAttachment(sourceBox: SourceAnchorBox(anchor: anchor))
            for width in [CGFloat(200), 320, 600] {
                let image = attachment.image(for: CGRect(x: 0, y: 0, width: width, height: 28),
                                             attributes: [:], location: storage.documentRange.location,
                                             textContainer: nil)
                let fallback = try XCTUnwrap(image)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: 28,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                fallback.draw(in: NSRect(x: 0, y: 0, width: width, height: 28))
                NSGraphicsContext.restoreGraphicsState()
                let visiblePixels = (0..<bitmap.pixelsHigh).reduce(0) { count, y in
                    count + (0..<bitmap.pixelsWide).filter {
                        (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.01
                    }.count
                }
                XCTAssertEqual(visiblePixels, 0, "the image fallback must never cover the live chip")
            }
        }
    }

    func testViewProviderUsesAttachmentBeforeAnyFactorySetup() throws {
        let id = UUID()
        let anchor = SourceAnchor.notePassage(sourceNoteId: id, sourceBlockIndex: 0,
                                             sourceTitle: "Pasted source", sourceDateDisplay: "")
        let attachment = BlockHeaderAttachment(sourceBox: SourceAnchorBox(anchor: anchor, kind: .notePassage))
        XCTAssertTrue(attachment.usesTextAttachmentView, "block chips must opt into view rendering")
        let storage = NSTextContentStorage()
        // View loading may occur during provider initialization, before the factory returns.
        let provider = BlockHeaderViewProvider(textAttachment: attachment, parentView: nil,
                                              textLayoutManager: nil, location: storage.documentRange.location)
        let chip = try XCTUnwrap(provider.view as? BlockHeaderChipView,
                                 "provider must read its already-configured attachment without late setup")
        XCTAssertEqual(chip.uiTestSourceNoteID, id.uuidString.lowercased())
    }

    func testConfiguredChipRendersPixelsWithoutAWindow() throws {
        let anchor = SourceAnchor.notePassage(sourceNoteId: UUID(), sourceBlockIndex: 0,
                                             sourceTitle: "Fresh passage pixel guard", sourceDateDisplay: "")
        let attachment = BlockHeaderAttachment(sourceBox: SourceAnchorBox(anchor: anchor, kind: .notePassage))
        let storage = NSTextContentStorage()
        let provider = BlockHeaderViewProvider(textAttachment: attachment, parentView: nil,
                                              textLayoutManager: nil, location: storage.documentRange.location)
        let chip = try XCTUnwrap(provider.view as? BlockHeaderChipView)
        chip.frame = NSRect(x: 0, y: 0, width: 600, height: 28)
        chip.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(chip.bitmapImageRepForCachingDisplay(in: chip.bounds))
        chip.cacheDisplay(in: chip.bounds, to: bitmap)
        var ink = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.4 { ink += 1 }
            }
        }
        XCTAssertGreaterThan(ink, 50, "the configured chip must draw its label and action, not a blank view")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let artifact = FileManager.default.temporaryDirectory.appendingPathComponent("cand2-chip-\(UUID().uuidString).png")
        try png.write(to: artifact)
        print("ARTIFACT W9.cand2 chip: \(artifact.path)")
    }

    /// W40.fix-notes-chip-first-draw-blank: the note pane builds a new editor for each note
    /// (`.id(bodyEditor.loadedID)`), so the document is loaded before the editor has a window. TextKit makes a
    /// chip's view provider only when it draws the chip's paragraph, so without help the first frame of every
    /// note showed its text under an empty chip slot (VM screen video: 2–5 frames). The chip view must be in
    /// place, its label laid out, after the window's first layout pass, with no draw and no run-loop turn before
    /// it. The window is never ordered in, and this host never draws, so nothing here makes the provider for it.
    func testANewEditorsChipsAreInPlaceAfterItsFirstLayout() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func chips(in view: NSView) -> [BlockHeaderChipView] {
            view.subviews.flatMap { ($0 as? BlockHeaderChipView).map { [$0] } ?? chips(in: $0) }
        }
        func labels(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? labels(in: $0) }
        }
        for (index, title) in ["first.pdf", "second.pdf"].enumerated() {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
            let textView = EditorTextView()
            textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            textView.autoresizingMask = [.width]
            textView.textContainer?.widthTracksTextView = true
            scroll.documentView = textView
            textView.replaceStyledDocument(with: MarkdownBridge.parse(markdown: """
                <!-- block: reader-page
                     link: archivereader://reveal?root=TEST&rel=\(title)&page=1
                     display: "\(title) — p. 1"
                     page: 1 -->
                Body of note \(index).

                """))
            window.contentView = scroll   // as SwiftUI inserts the rebuilt editor
            window.contentView?.layoutSubtreeIfNeeded()

            let installed = chips(in: textView).filter { !$0.frame.isEmpty }
            XCTAssertEqual(installed.count, 1, "note \(index): the chip view must be installed by the first layout")
            let label = try XCTUnwrap(installed.first.flatMap { labels(in: $0).first }, "note \(index): no label")
            XCTAssertEqual(label.stringValue, "\(title) — p. 1")
            XCTAssertGreaterThan(label.frame.width, 0, "note \(index): the chip's label must be laid out, not empty")
        }
    }

    /// W40.fix-notes-chip-inline-layout — a chip takes the width left on its line (`attachmentBounds`), and a
    /// block's parsed body ends without a line break, so a chip after a SHORT last line was laid out beside it:
    /// half a line up, its name cut to "sample.pdf…". Only a last line too long to leave 200 pt hid it. Every
    /// chip after a short passage, an image line or a note-passage block must start its own line at full width.
    func testConsecutiveChipsAfterShortPassagesEachStartTheirOwnLine() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func chips(in view: NSView) -> [BlockHeaderChipView] {
            view.subviews.flatMap { ($0 as? BlockHeaderChipView).map { [$0] } ?? chips(in: $0) }
        }
        var markdown = ""
        for p in 1...3 {
            markdown += "<!-- block: reader-page\n     link: archivereader://reveal?root=TEST&rel=sample.pdf&page=\(p)\n"
                + "     display: \"sample.pdf — p. \(p)\"\n     page: \(p)\n     thumb: assets/p\(p)-thumb.png -->\n"
                + "![sample.pdf — p. \(p)](assets/p\(p)-thumb.png)\n\nPage passage \(p).\n\n"
        }
        markdown += "<!-- block: reader-doc\n     link: archivereader://reveal?root=TEST&rel=a.pdf\n"
            + "     display: \"a.pdf\" -->\nShort.\n\n"
            + "<!-- block: note-passage\n     display: \"Moore on Intel culture — 1968\"\n"
            + "     note: archivenotes://open?id=00000000-0000-4000-8000-000000000001#block-0 -->\nMoore.\n"
        let parsed = MarkdownBridge.parse(markdown: markdown)

        // The text itself: every chip begins a line.
        var headers: [Int] = []
        parsed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: parsed.length)) { value, range, _ in
            if value is BlockHeaderAttachment { headers.append(range.location) }
        }
        XCTAssertEqual(headers.count, 5)
        let text = parsed.string as NSString
        for location in headers where location > 0 {
            XCTAssertEqual(text.character(at: location - 1), 0x0A, "the chip at \(location) does not begin a line")
        }
        // …and the break is not saved: no header gains a blank line above it, and a second load and save
        // writes the same bytes as the first.
        let saved = MarkdownBridge.serialize(parsed)
        XCTAssertFalse(saved.contains("\n\n<!-- block:"), "a saved header gained a blank line above it:\n\(saved)")
        XCTAssertTrue(saved.contains("Page passage 1.\n<!-- block: reader-page"))
        XCTAssertEqual(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: saved)), saved)

        // The layout: one column of full-width chips, each below the last.
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 800))
        let textView = EditorTextView()
        textView.frame = NSRect(x: 0, y: 0, width: 600, height: 800)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        textView.replaceStyledDocument(with: parsed)
        window.contentView = scroll
        window.contentView?.layoutSubtreeIfNeeded()
        let frames = chips(in: textView).filter { !$0.frame.isEmpty }
            .map { $0.convert($0.bounds, to: textView) }.sorted { $0.minY < $1.minY }
        XCTAssertEqual(frames.count, 5, "every chip view must be installed")
        guard let first = frames.first else { return }
        for (k, frame) in frames.enumerated().dropFirst() {
            XCTAssertEqual(frame.minX, first.minX, accuracy: 0.5, "chip \(k) is not at the line start: \(frames)")
            XCTAssertEqual(frame.width, first.width, accuracy: 0.5, "chip \(k) is not full width: \(frames)")
            XCTAssertGreaterThanOrEqual(frame.minY, frames[k - 1].maxY, "chip \(k) overlaps the one above: \(frames)")
        }
    }

    // MARK: - Source chip paragraph spacing

    func testSourceChipParagraphSpacingAndMarkdownBytes() throws {
        let sources: [(Block.Kind, SourceAnchor)] = [
            (.readerDoc, SourceAnchor(link: "archivereader://reveal?root=TEST&rel=sample.pdf", display: "Résumé")),
            (.readerPage, SourceAnchor(link: "archivereader://reveal?root=TEST&rel=sample.pdf&page=2",
                                       display: "Sample page", page: 2)),
            (.zoteroItem, SourceAnchor(display: "Sample citation", zoteroSelect: "zotero://select/items/ABC123")),
            (.zoteroAttachment, SourceAnchor(display: "Sample attachment", page: 3,
                                             zoteroSelect: "zotero://select/items/XYZ789")),
            (.notePassage, .notePassage(sourceNoteId: UUID(), sourceBlockIndex: 0,
                                       sourceTitle: "Source passage", sourceDateDisplay: ""))
        ]
        for (kind, anchor) in sources {
            let header = BlockParser.serialize(leadingText: nil, blocks: [
                Block(kind: kind, source: anchor, markdown: "", unknownHeaderFields: [])
            ])
            let expected = "Before.\n" + header + "After."
            let parsed = MarkdownBridge.parse(markdown: expected)
            XCTAssertEqual(parsed.string, "Before.\n\u{FFFC}\nAfter.")
            let chipStart = "Before.\n".utf16.count
            let inserted = MarkdownBridge.buildInsertableBlock(kind: kind, anchor: anchor)
            for (text, start) in [(parsed, chipStart), (inserted, 0)] {
                let attachment = try XCTUnwrap(text.attribute(.attachment, at: start,
                                                              effectiveRange: nil) as? BlockHeaderAttachment)
                XCTAssertEqual(attachment.sourceBox.kind, kind)
                for offset in start...(start + 1) {
                    let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: offset,
                                                             effectiveRange: nil) as? NSParagraphStyle)
                    XCTAssertEqual(style.paragraphSpacingBefore, 6)
                    XCTAssertEqual(style.paragraphSpacing, 6)
                }
                XCTAssertNil(text.attribute(.noteBlockSource, at: start + 1, effectiveRange: nil))
            }
            XCTAssertNil(parsed.attribute(.paragraphStyle, at: chipStart - 1, effectiveRange: nil))
            XCTAssertNil(parsed.attribute(.paragraphStyle, at: chipStart + 2, effectiveRange: nil))
            let saved = MarkdownBridge.serialize(parsed)
            XCTAssertEqual(Data(saved.utf8), Data(expected.utf8), kind.rawValue)
            XCTAssertEqual(Data(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: saved)).utf8),
                           Data(expected.utf8), kind.rawValue)
            XCTAssertEqual(Data(MarkdownBridge.serialize(inserted).utf8), Data(header.utf8), kind.rawValue)
        }

        let freeform = MarkdownBridge.parse(markdown: "<!-- block: freeform -->\nBody.")
        XCTAssertTrue(freeform.attribute(.attachment, at: 0, effectiveRange: nil) is BlockHeaderAttachment)
        XCTAssertNil(freeform.attribute(.paragraphStyle, at: 0, effectiveRange: nil))
    }

    func testSourceChipSpacingInTextKitLayout() throws {
        let viewport = NSRect(x: 0, y: 0, width: 600, height: 400)
        let window = NSWindow(contentRect: viewport, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let header = "<!-- block: reader-doc\n     display: \"Sample source\" -->\n"

        // Measure the live chip against adjacent TextKit lines, including the empty caret line at note end.
        func gaps(for text: NSAttributedString, chipOffset: Int) throws -> (before: CGFloat, after: CGFloat) {
            let scroll = NSScrollView(frame: viewport)
            let editor = EditorTextView()
            editor.frame = scroll.bounds
            scroll.documentView = editor
            editor.replaceStyledDocument(with: text)
            window.contentView = scroll
            scroll.layoutSubtreeIfNeeded()

            let layout = try XCTUnwrap(editor.textLayoutManager)
            let content = try XCTUnwrap(layout.textContentManager)
            let location = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: chipOffset))
            let fragment = try XCTUnwrap(layout.textLayoutFragment(for: location))
            let chip = try XCTUnwrap(fragment.textAttachmentViewProviders.first?.view as? BlockHeaderChipView)
            XCTAssertTrue(chip.isDescendant(of: editor))
            let frame = chip.convert(chip.bounds, to: editor)
            XCTAssertGreaterThan(frame.height, 0)

            var lines: [CGRect] = []
            layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout, .ensuresExtraLineFragment]) {
                let origin = $0.layoutFragmentFrame.origin
                lines += $0.textLineFragments.map {
                    $0.typographicBounds.offsetBy(dx: origin.x, dy: origin.y + editor.textContainerOrigin.y)
                }
                return true
            }
            let chipLine = chipOffset == 0 ? 0 : 1
            XCTAssertEqual(lines.count, chipLine + 2)
            let nextLine = try XCTUnwrap(lines.indices.contains(chipLine + 1) ? lines[chipLine + 1] : nil)
            let previousEnd = chipLine == 0 ? editor.bounds.minY : lines[chipLine - 1].maxY
            return (frame.minY - previousEnd, nextLine.minY - frame.maxY)
        }

        for (before, after) in [("", "After."), ("Before.\n", "After."), ("Before.\n", "")] {
            let markdown = before + header + after
            let parsed = MarkdownBridge.parse(markdown: markdown)
            let offset = before.utf16.count
            let control = NSMutableAttributedString(attributedString: parsed)
            control.removeAttribute(.paragraphStyle, range: NSRange(location: offset, length: 2))
            let padded = try gaps(for: parsed, chipOffset: offset)
            let unpadded = try gaps(for: control, chipOffset: offset)
            if before.isEmpty {
                // TextKit can suppress spacing before the first paragraph. The editor inset supplies the top gap.
                XCTAssertGreaterThanOrEqual(padded.before, unpadded.before, markdown)
            } else {
                XCTAssertEqual(padded.before - unpadded.before, 6, accuracy: 0.5, markdown)
            }
            XCTAssertEqual(padded.after - unpadded.after, 6, accuracy: 0.5, markdown)
            XCTAssertGreaterThan(padded.before, 0, markdown)
            XCTAssertGreaterThan(padded.after, 0, markdown)
            XCTAssertEqual(Data(MarkdownBridge.serialize(parsed).utf8), Data(markdown.utf8))
        }
    }

    func testTypingAfterSourceChipUsesBodySpacing() throws {
        let editor = EditorTextView()
        let header = "<!-- block: reader-doc -->\n"
        editor.replaceStyledDocument(with: MarkdownBridge.parse(markdown: header))
        let storage = try XCTUnwrap(editor.textStorage)
        // AppKit can seed typing attributes from the chip's newline at the end of a note.
        let caret = NSRange(location: storage.length, length: 0)
        editor.setSelectedRange(caret)
        editor.typingAttributes = storage.attributes(at: caret.location - 1, effectiveRange: nil)
        editor.insertText("New prose.", replacementRange: caret)
        let style = storage.attribute(.paragraphStyle, at: caret.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.paragraphSpacingBefore ?? 0, 0)
        XCTAssertEqual(style?.paragraphSpacing ?? 0, 0)
        XCTAssertEqual(MarkdownBridge.serialize(storage), header + "New prose.")
    }

    // MARK: - Multi-block body

    func testMultiBlockBodyRoundTrip() {
        let md = """
            <!-- block: reader-page
                 link: archivereader://reveal?root=ABC&rel=doc.pdf&page=1
                 display: "Doc p.1"
                 page: 1 -->
            Some annotation text.

            <!-- block: freeform -->
            My freeform notes.

            """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        // Verify the serialized output contains both block headers
        XCTAssertTrue(serialized.contains("<!-- block: reader-page"), "Missing reader-page header")
        XCTAssertTrue(serialized.contains("<!-- block: freeform"), "Missing freeform header")
        XCTAssertTrue(serialized.contains("link: archivereader://reveal?root=ABC&rel=doc.pdf&page=1"),
                       "Missing link field")
        XCTAssertTrue(serialized.contains("display: \"Doc p.1\""), "Missing display field")
        XCTAssertTrue(serialized.contains("page: 1"), "Missing page field")
    }

    // MARK: - Reader-page with all fields

    func testReaderPageWithAllFields() {
        let md = """
            <!-- block: reader-page
                 link: archivereader://reveal?root=X&rel=y.pdf&page=3
                 display: "My Doc - p. 3"
                 page: 3
                 thumb: assets/p3.png -->
            ![My Doc - p. 3](assets/p3.png)

            Content here.

            """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        XCTAssertTrue(serialized.contains("<!-- block: reader-page"))
        XCTAssertTrue(serialized.contains("display: \"My Doc - p. 3\""))
        XCTAssertTrue(serialized.contains("thumb: assets/p3.png"))
        XCTAssertTrue(serialized.contains("![My Doc - p. 3](assets/p3.png)"))
    }

    // MARK: - Zotero block

    func testZoteroBlock() {
        let md = """
            <!-- block: zotero-item
                 zotero: zotero://select/items/ABC123
                 display: "Smith 2020" -->
            Citation note.

            """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        XCTAssertTrue(serialized.contains("<!-- block: zotero-item"))
        XCTAssertTrue(serialized.contains("zotero: zotero://select/items/ABC123"))
        XCTAssertTrue(serialized.contains("display: \"Smith 2020\""))
    }

    // MARK: - Unknown header fields preserved

    func testUnknownFieldsPreservedVerbatim() {
        let md = """
            <!-- block: reader-page
                 link: archivereader://x
                 future_key: some_value
                 another_key: 42 -->
            Content.

            """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        XCTAssertTrue(serialized.contains("future_key: some_value"),
                       "Unknown field future_key should be preserved")
        XCTAssertTrue(serialized.contains("another_key: 42"),
                       "Unknown field another_key should be preserved")
    }

    // MARK: - Absent header → freeform (no chip)

    func testAbsentHeaderBecomesFreeform() {
        let md = "Just plain text with **bold** and *italic*."
        let parsed = MarkdownBridge.parse(markdown: md)

        // No chip attachment should be present
        var foundChip = false
        parsed.enumerateAttribute(.noteBlockSource,
                                   in: NSRange(location: 0, length: parsed.length)) { val, _, _ in
            if val != nil { foundChip = true }
        }
        XCTAssertFalse(foundChip, "Plain text should not produce any block-header chips")

        let serialized = MarkdownBridge.serialize(parsed)
        XCTAssertFalse(serialized.contains("<!-- block:"), "No block header in output")
    }

    // MARK: - Malformed header tolerated

    func testMalformedHeaderTolerated() {
        // Missing close --> in this inline use — BlockParser will try its best
        let md = "<!-- block: reader-page\n     link: archivereader://x -->\nSome text.\n"
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        // Should not crash; should contain something recognizable
        XCTAssertTrue(serialized.contains("reader-page") || serialized.contains("Some text"),
                       "Malformed header should degrade gracefully")
    }

    // MARK: - Chip as first character

    func testChipFirstChar() {
        let md = "<!-- block: freeform -->\nBody text.\n"
        let parsed = MarkdownBridge.parse(markdown: md)

        // The first character should be the chip attachment
        let firstAttr = parsed.attribute(.noteBlockSource, at: 0, effectiveRange: nil)
        XCTAssertNotNil(firstAttr, "First character should be a block-header chip")
    }

    // MARK: - Consecutive chips

    func testConsecutiveChips() {
        let md = """
            <!-- block: reader-page
                 link: archivereader://a
                 display: "A" -->
            <!-- block: reader-page
                 link: archivereader://b
                 display: "B" -->
            Content after B.

            """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        // Both chips should be present
        let displayA = serialized.range(of: "display: \"A\"")
        let displayB = serialized.range(of: "display: \"B\"")
        XCTAssertNotNil(displayA, "Chip A should be in serialized output")
        XCTAssertNotNil(displayB, "Chip B should be in serialized output")
    }

    // MARK: - Chip idempotency (second round-trip is no-op)

    func testSecondRoundTripIsNoOp() {
        let md = """
            <!-- block: reader-page
                 link: archivereader://x
                 display: "Doc p.1"
                 page: 1 -->
            Some text with **bold**.

            """
        let parsed1 = MarkdownBridge.parse(markdown: md)
        let serialized1 = MarkdownBridge.serialize(parsed1)

        let parsed2 = MarkdownBridge.parse(markdown: serialized1)
        let serialized2 = MarkdownBridge.serialize(parsed2)

        XCTAssertEqual(serialized1, serialized2,
                       "Second round-trip should produce identical output")
    }

    // MARK: - W3.notes-thumb-line-duplicates — the thumb line has exactly ONE home

    /// A `thumb:` block's `![display](thumb)` line lives in the block BODY, and a save must not add a
    /// second copy. `serializeBlockHeader` used to emit it from `box.thumbRef` while the body already
    /// held the same line — `BlockParser.parseSegment` leaves it there, which is also what renders it
    /// as the inline image the operator sees — so every save wrote it twice and the extra copy came
    /// back as body on the next load: 1 → 2 → 3 → …, one line per autosave, in the operator's own note.
    ///
    /// This replaces `testThumbLineConsumedIntoChip`, which could not fail on any of that: it asserted
    /// the line appears SOMEWHERE in the output, which is true whether it appears once or ten times.
    /// Its name also claimed a consumption into the chip that has never happened — `BlockHeaderChipView`
    /// draws a label and buttons, never the image — which is exactly why the body must keep the line.
    func testThumbLineIsWrittenOnceAndDoesNotGrowAcrossSaves() {
        let md = """
            <!-- block: reader-page
                 link: archivereader://x
                 display: "Doc"
                 thumb: assets/p1.png -->
            ![Doc](assets/p1.png)

            Body text.

            """
        XCTAssertEqual(occurrences(of: "![Doc](assets/p1.png)", in: md), 1,
                       "fixture precondition: the input holds exactly one thumb line")

        let first = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))
        XCTAssertEqual(occurrences(of: "![Doc](assets/p1.png)", in: first), 1,
                       "The thumb line was emitted twice on the first save:\n\(first)")
        XCTAssertTrue(first.contains("thumb: assets/p1.png"),
                      "The durable thumb REF must stay in the header:\n\(first)")

        let second = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: first))
        XCTAssertEqual(occurrences(of: "![Doc](assets/p1.png)", in: second), 1,
                       "The thumb line grew on the second save:\n\(second)")
        XCTAssertEqual(second, first, "The thumb shape is not a fixed point:\n\(second)")
        XCTAssertEqual(occurrences(of: "Body text.", in: second), 1,
                       "The block body text was duplicated:\n\(second)")
    }

    /// Deleting the thumbnail image in the editor now STICKS. Re-emitting it from `thumbRef` meant the
    /// next save re-created it, so the operator could not remove even a duplicate the app had itself
    /// produced. The `thumb:` ref stays in the header either way — that is the durable provenance, and
    /// deleting a rendered image is not a statement about where the page came from.
    func testDeletingTheThumbImageIsNotUndoneByTheNextSave() {
        let withoutTheImageLine = """
            <!-- block: reader-page
                 link: archivereader://x
                 display: "Doc"
                 thumb: assets/p1.png -->
            Body text.
            """
        let serialized = MarkdownBridge.serialize(
            MarkdownBridge.parse(markdown: withoutTheImageLine))

        XCTAssertFalse(serialized.contains("![Doc](assets/p1.png)"),
                       "A deleted thumbnail image came back on save:\n\(serialized)")
        XCTAssertTrue(serialized.contains("thumb: assets/p1.png"),
                      "The durable thumb REF must survive the deletion:\n\(serialized)")
    }

    /// The pasted-thumbnail path. `buildInsertableBlock` is now the ONE place that authors the
    /// `![display](thumb)` line, so a block inserted with a `thumbRef` must carry it into the body —
    /// otherwise dropping the serializer's copy would have silently left every pasted thumbnail with no
    /// rendered form at all (the chip never draws the image, and `thumb:` is a header field nothing
    /// renders). What it inserts must already be a fixed point, so the first save→reload does not
    /// reshape the note.
    func testInsertedBlockWithAThumbCarriesItsImageLineIntoTheBody() {
        let chip = MarkdownBridge.buildInsertableBlock(
            kind: .readerPage,
            anchor: SourceAnchor(link: "archivereader://x", display: "Doc p.41", page: 41,
                                 thumbRef: "assets/p41-thumb.png"))
        let serialized = MarkdownBridge.serialize(chip)

        XCTAssertEqual(occurrences(of: "![Doc p.41](assets/p41-thumb.png)", in: serialized), 1,
                       "The inserted block lost or doubled its thumbnail line:\n\(serialized)")
        XCTAssertTrue(serialized.contains("thumb: assets/p41-thumb.png"),
                      "The inserted block lost its thumb ref:\n\(serialized)")

        let reloaded = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: serialized))
        XCTAssertEqual(reloaded, serialized,
                       "What insertion produces is not a fixed point:\n\(reloaded)")

        let parsed = BlockParser.parse(serialized).blocks
        XCTAssertEqual(parsed.count, 1, "Inserted block lost on reload:\n\(serialized)")
        XCTAssertEqual(parsed.first?.source?.thumbRef, "assets/p41-thumb.png")
        XCTAssertEqual(parsed.first?.source?.page, 41)
    }

    /// W3.notes-thumb-line-duplicates-fu1 — the same authoring path, with a bracketed document title.
    /// `Moore [draft]` used to emit `![Moore [draft]](…)`, which the image pattern cannot match, so the
    /// first save→reload turned the thumbnail into escaped prose and orphaned the imported asset while
    /// `thumb:` went on claiming a thumbnail existed. The reference must survive, and what insertion
    /// produces must be a fixed point.
    func testInsertedBlockWithABracketedDisplayKeepsItsThumbnail() {
        let chip = MarkdownBridge.buildInsertableBlock(
            kind: .readerPage,
            anchor: SourceAnchor(link: "archivereader://x", display: "Moore [draft]", page: 41,
                                 thumbRef: "assets/p41-thumb.png"))
        let serialized = MarkdownBridge.serialize(chip)

        XCTAssertEqual(occurrences(of: "![Moore \\[draft\\]](assets/p41-thumb.png)", in: serialized), 1,
                       "The bracketed thumbnail line is missing or doubled:\n\(serialized)")

        let reloaded = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: serialized))
        XCTAssertEqual(reloaded, serialized,
                       "A bracketed display is not a fixed point:\n\(reloaded)")

        // The reference itself — not just the text — has to come back as an image.
        let reparsed = MarkdownBridge.parse(markdown: serialized)
        var relPath: String?
        reparsed.enumerateAttribute(.noteImageRelPath,
                                    in: NSRange(location: 0, length: reparsed.length)) { val, _, _ in
            if let p = val as? String { relPath = p }
        }
        XCTAssertEqual(relPath, "assets/p41-thumb.png",
                       "The thumbnail reloaded as prose, not as an image:\n\(serialized)")
        XCTAssertEqual(BlockParser.parse(serialized).blocks.first?.source?.thumbRef,
                       "assets/p41-thumb.png")
    }

    /// The over-fix guard: a block with NO thumb ref gains nothing from the same code path. Passes
    /// against both versions on purpose — it constrains the fix rather than proving it.
    func testInsertedBlockWithoutAThumbAddsNoImageLine() {
        let chip = MarkdownBridge.buildInsertableBlock(
            kind: .readerPage,
            anchor: SourceAnchor(link: "archivereader://x", display: "Doc", page: 2))
        let serialized = MarkdownBridge.serialize(chip)

        XCTAssertFalse(serialized.contains("!["),
                       "A thumb-less block invented an image line:\n\(serialized)")
    }

    // MARK: - Insert block seam

    func testInsertBlockSeam() {
        let anchor = SourceAnchor(
            link: "archivereader://reveal?root=TEST&rel=test.pdf&page=5",
            display: "Test Doc - p. 5",
            page: 5
        )
        let chipStr = MarkdownBridge.buildInsertableBlock(
            kind: .readerPage, anchor: anchor
        )

        // Should have a chip attachment character
        XCTAssertGreaterThan(chipStr.length, 0)
        let box = chipStr.attribute(.noteBlockSource, at: 0,
                                     effectiveRange: nil) as? SourceAnchorBox
        XCTAssertNotNil(box, "Inserted block should carry noteBlockSource attribute")
        XCTAssertEqual(box?.anchor.display, "Test Doc - p. 5")
        XCTAssertEqual(box?.kind, .readerPage)
    }

    // MARK: - Leading text before blocks preserved

    func testLeadingTextPreserved() {
        let md = "Introduction paragraph.\n\n<!-- block: freeform -->\nBlock content.\n"
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        // The leading text should survive
        XCTAssertTrue(serialized.contains("Introduction paragraph"),
                       "Leading text should be preserved")
        XCTAssertTrue(serialized.contains("<!-- block: freeform"),
                       "Block header should be preserved")
    }

    // MARK: - Note-passage block

    func testNotePassageBlock() {
        let md = """
            <!-- block: note-passage
                 note: archivenotes://open?id=abc123#block-2
                 display: "Source Note" -->
            Quoted passage.

            """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)

        XCTAssertTrue(serialized.contains("<!-- block: note-passage"))
        XCTAssertTrue(serialized.contains("note: archivenotes://open?id=abc123#block-2"))
    }

    // MARK: - W3.notes-chip-header-needs-a-line-break — headers must begin a line

    /// A header the serializer emits must start on its OWN LINE, because `BlockParser.parse` only
    /// recognises `<!-- block:` at a line start (`BlockParser.swift:56-58`). A body segment that does
    /// not end in a newline — which is EVERY body, since `serializeBodySegment` joins paragraphs with
    /// `\n` and never appends a trailing one — would otherwise butt straight up against the next
    /// header, so on reload the two blocks merge into one and the second chip degrades to literal
    /// text: the passage loses its provenance anchor. `BlockParser.serialize` guards exactly this
    /// (`:90-101`); this asserts the editor side of the same rule.
    ///
    /// Every other multi-block test here asserts with `contains`, which is blind to where the header
    /// sits on the line — which is why the defect survived a suite that round-trips blocks constantly.
    func testEmittedHeaderAfterABodyStartsOnItsOwnLine() {
        let md = """
            <!-- block: note-passage
                 note: archivenotes://open?id=abc123#block-0
                 display: "Src" -->
            …an early egalitarian culture.
            <!-- block: freeform -->
            My own commentary.
            """
        let serialized = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))

        XCTAssertTrue(headersAllStartALine(serialized),
                      "A header is glued to the end of a body line:\n\(serialized)")
        XCTAssertEqual(BlockParser.parse(serialized).blocks.count, 2,
                       "Reload merged the two blocks into one:\n\(serialized)")
    }

    /// The same rule for the FIRST header, when the note opens with leading prose that has no
    /// trailing newline (`BlockParser.serialize:92` guards this case separately).
    func testEmittedHeaderAfterLeadingProseStartsOnItsOwnLine() {
        let md = "Intro prose.\n<!-- block: freeform -->\nBlock body."
        let serialized = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))

        XCTAssertTrue(headersAllStartALine(serialized),
                      "Header glued to the leading prose:\n\(serialized)")
        let reparsed = BlockParser.parse(serialized)
        XCTAssertEqual(reparsed.blocks.count, 1, "Block lost on reload:\n\(serialized)")
        XCTAssertEqual(reparsed.leadingText?.contains("Intro prose"), true,
                       "Leading prose lost on reload:\n\(serialized)")
    }

    /// parse→serialize→parse must preserve the BLOCK STRUCTURE — count, kind and provenance anchor —
    /// and be a fixed point after one pass. This class had no idempotence test at all before
    /// `W3.notes-chip-header-needs-a-line-break`, which is why two defects in it were found by
    /// accident rather than by the suite.
    ///
    /// The `thumb:` shape was excluded here until `W3.notes-thumb-line-duplicates` was fixed: the
    /// serializer re-emitted the thumb line the body already carried, so that one shape grew a
    /// duplicate `![…](…)` on every pass. It is in the table now, and that is this table's job — the
    /// growth was invisible to every other assertion in the class, all of which use `contains`.
    func testParseSerializeParsePreservesBlockStructureAndIsAFixedPoint() {
        let cases: [(name: String, md: String)] = [
            ("body without a trailing newline", """
                <!-- block: note-passage
                     note: archivenotes://open?id=abc123#block-0
                     display: "Src" -->
                Passage text with no trailing newline.
                <!-- block: freeform -->
                Commentary.
                """),
            ("bodies with blank-line separators", """
                <!-- block: reader-page
                     link: archivereader://reveal?root=ABC&rel=doc.pdf&page=1
                     display: "Doc p.1"
                     page: 1 -->
                Annotation.

                <!-- block: freeform -->
                Notes.

                """),
            ("leading prose then a block", "Intro prose.\n\n<!-- block: freeform -->\nBody.\n"),
            ("consecutive headers, empty first body", """
                <!-- block: reader-page
                     link: archivereader://a
                     display: "A" -->
                <!-- block: reader-page
                     link: archivereader://b
                     display: "B" -->
                Content after B.
                """),
            ("three blocks, formatted bodies", """
                <!-- block: note-passage
                     note: archivenotes://open?id=abc#block-1 -->
                Text with **bold** and *italic*.
                <!-- block: zotero-item
                     zotero: zotero://select/items/ABC123
                     display: "Smith 2020" -->
                > A quoted line
                <!-- block: freeform -->
                Last.
                """),
            // W3.notes-editor-blankline-collapse — a block BODY is ordinary prose, so it can hold
            // more than one paragraph. Before the fix the two paragraphs came back glued
            // ("…one.Body two."), which this table could not see: it compared block kinds and
            // provenance, and one glued block still has both.
            ("multi-paragraph block body", """
                <!-- block: freeform -->
                Body one.

                Body two.
                """),
            // W3.notes-thumb-line-duplicates — the shape this table used to exclude. The body opens
            // with the block's own `![display](thumb)` line, which the serializer also emitted from
            // `thumbRef`: two copies on the first pass, three on the second, unbounded.
            ("thumb block, image line in the body", """
                <!-- block: reader-page
                     link: archivereader://reveal?root=ABC&rel=doc.pdf&page=1
                     display: "Doc p.1"
                     page: 1
                     thumb: assets/p1.png -->
                ![Doc p.1](assets/p1.png)

                Annotation.
                """),
            // …and the same block with nothing but the thumb line, which is what a freshly pasted
            // Reader link becomes once it has been saved.
            ("thumb block, no other body", """
                <!-- block: reader-page
                     link: archivereader://reveal?root=ABC&rel=doc.pdf&page=2
                     display: "Doc p.2"
                     page: 2
                     thumb: assets/p2.png -->
                ![Doc p.2](assets/p2.png)
                """),
        ]

        for (name, md) in cases {
            let want = BlockParser.parse(md).blocks
            let serialized = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))
            let got = BlockParser.parse(serialized).blocks

            XCTAssertTrue(headersAllStartALine(serialized),
                          "\(name): a header does not begin a line:\n\(serialized)")
            XCTAssertEqual(got.count, want.count,
                           "\(name): block count changed on round-trip:\n\(serialized)")
            for (i, pair) in zip(got, want).enumerated() {
                XCTAssertEqual(pair.0.kind, pair.1.kind, "\(name): block \(i) kind changed")
                XCTAssertEqual(pair.0.source, pair.1.source, "\(name): block \(i) provenance changed")
            }

            let second = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: serialized))
            XCTAssertEqual(second, serialized, "\(name): second round-trip is not a fixed point")
        }

        // W3.notes-header-field-terminator — these values begin as in-memory metadata, not as an
        // already-damaged header string. Before the fix, every first serialization below either
        // truncated provenance, injected a field/block, leaked into the body, or failed to settle.
        let dangerousCases: [(name: String, block: Block, expected: Block)] = [
            unsafeHeaderCase(
                name: "link tail after LF",
                source: SourceAnchor(link: "archivereader://reveal?root=G&rel=a.pdf&x=\njunk"),
                expectedSource: SourceAnchor(link: "archivereader://reveal?root=G&rel=a.pdf&x= junk")
            ),
            unsafeHeaderCase(
                name: "link cannot inject note field",
                source: SourceAnchor(link: "archivereader://reveal?root=G&rel=a.pdf&x=\nnote: smuggled"),
                expectedSource: SourceAnchor(link: "archivereader://reveal?root=G&rel=a.pdf&x= note: smuggled")
            ),
            unsafeHeaderCase(
                name: "unquoted fields canonicalize boundary terminators immediately",
                source: SourceAnchor(link: "\rarchivereader://x\r\n"),
                unknown: [("future", "\nvalue\r")],
                expectedSource: SourceAnchor(link: "archivereader://x"),
                expectedUnknown: [("future", "value")]
            ),
            unsafeHeaderCase(
                name: "display CRLF stays one field",
                source: SourceAnchor(display: "Line1\r\nLine2"),
                expectedSource: SourceAnchor(display: "Line1 Line2")
            ),
            unsafeHeaderCase(
                name: "display cannot close comment",
                source: SourceAnchor(display: "A-->LEAK"),
                expectedSource: SourceAnchor(display: "A-- >LEAK")
            ),
            unsafeHeaderCase(
                name: "display cannot mint a second block",
                source: SourceAnchor(display: "Before\n<!-- block: freeform -->\nAfter"),
                unknown: [("future", "Line1\nnote: injected-->tail")],
                expectedSource: SourceAnchor(display: "Before <!-- block: freeform -- > After"),
                expectedUnknown: [("future", "Line1 note: injected-- >tail")]
            ),
            unsafeHeaderCase(
                name: "quoted display escapes symmetrically",
                source: SourceAnchor(display: "A \\\"quoted\\\" \\\\ path"),
                expectedSource: SourceAnchor(display: "A \\\"quoted\\\" \\\\ path")
            ),
        ]

        for (name, block, expected) in dangerousCases {
            let first = BlockParser.serialize(leadingText: nil, blocks: [block])
            let parsed = BlockParser.parse(first)

            XCTAssertEqual(parsed.blocks.count, 1,
                           "\(name): a field split or destroyed the block:\n\(first)")
            XCTAssertEqual(parsed.blocks.first, expected,
                           "\(name): provenance/body did not survive the first serialization:\n\(first)")

            let second = BlockParser.serialize(leadingText: parsed.leadingText, blocks: parsed.blocks)
            XCTAssertEqual(second, first, "\(name): storage serialization is not a fixed point")
            // The editor's established canonical form drops a final body newline. Its own SECOND pass
            // must be stable, and the safe source/body structure must survive that canonicalization.
            let editorFirst = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: first))
            let editorBlocks = BlockParser.parse(editorFirst).blocks
            XCTAssertEqual(editorBlocks.count, 1, "\(name): editor pass split the safe block")
            XCTAssertEqual(editorBlocks.first?.source, expected.source,
                           "\(name): editor pass changed the safe provenance")
            let editorSecond = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: editorFirst))
            XCTAssertEqual(editorSecond, editorFirst, "\(name): editor round-trip is not a fixed point")
        }
    }

    /// `display` is the one source value written into TWO grammars when a pasted block owns a thumb:
    /// the header and the body's Markdown image alt. Sanitizing only `serializeHeader` leaves that body
    /// line split, so this goes through the real insertion seam and requires both spellings to agree.
    func testInsertedThumbSanitizesDisplayInHeaderAndBodyTogether() {
        let expectedDisplay = "Line1 Line2 -- > \\\"quoted\\\" \\\\ path"
        let inserted = MarkdownBridge.buildInsertableBlock(
            kind: .readerPage,
            anchor: SourceAnchor(
                link: "archivereader://x",
                display: "Line1\r\nLine2 --> \\\"quoted\\\" \\\\ path",
                page: 3,
                thumbRef: "assets/p3.png"
            )
        )
        let serialized = MarkdownBridge.serialize(inserted)
        let parsed = BlockParser.parse(serialized)

        XCTAssertEqual(parsed.blocks.count, 1, "The display split its own block:\n\(serialized)")
        XCTAssertEqual(parsed.blocks.first?.source?.display, expectedDisplay)
        XCTAssertEqual(parsed.blocks.first?.markdown,
                       InlineImageMarkdown.emit(alt: expectedDisplay, path: "assets/p3.png"))

        let second = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: serialized))
        XCTAssertEqual(second, serialized, "The inserted thumb block is not a fixed point")
    }

    /// A chip inserted MID-LINE — `buildInsertableBlock` drops one wherever the caret happens to sit
    /// (`MarkdownEditorView.insertBlock`) — still serializes to a header on its own line, so the block
    /// survives the reload. The visible consequence is deliberate: `parse` inserts a newline AFTER a
    /// chip but never before one, so `Foo[chip] bar` reflows to `Foo[chip]⏎bar` on the next load. That
    /// is what the on-disk format requires, and strictly better than the pre-fix behaviour, which
    /// destroyed the chip outright.
    func testChipInsertedMidLineStillSerializesOntoItsOwnLine() {
        let body = NSMutableAttributedString(attributedString: MarkdownBridge.parse(markdown: "Foo bar"))
        let chip = MarkdownBridge.buildInsertableBlock(
            kind: .readerPage,
            anchor: SourceAnchor(link: "archivereader://x", display: "Doc", page: 1))
        body.insert(chip, at: 4)   // "Foo |bar" — mid-line, not at a paragraph boundary

        let serialized = MarkdownBridge.serialize(body)

        XCTAssertTrue(headersAllStartALine(serialized),
                      "Mid-line chip emitted a glued header:\n\(serialized)")
        let reparsed = BlockParser.parse(serialized)
        XCTAssertEqual(reparsed.blocks.count, 1, "Block lost on reload:\n\(serialized)")
        XCTAssertEqual(reparsed.blocks.first?.kind, .readerPage)
        XCTAssertEqual(reparsed.blocks.first?.source?.link, "archivereader://x")
        XCTAssertEqual(reparsed.leadingText?.contains("Foo"), true,
                       "Text before the chip lost:\n\(serialized)")
        XCTAssertEqual(reparsed.blocks.first?.markdown.contains("bar"), true,
                       "Text after the chip lost:\n\(serialized)")
    }

    // MARK: - Helpers

    /// How many times `needle` appears in `haystack`. Counting is the point for
    /// `W3.notes-thumb-line-duplicates`: `contains` is blind to a line written twice, which is how a
    /// defect that doubled a note's thumbnail on every save survived a suite that round-trips blocks
    /// constantly.
    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    private func unsafeHeaderCase(
        name: String,
        source: SourceAnchor,
        unknown: [(String, String)] = [],
        expectedSource: SourceAnchor,
        expectedUnknown: [(String, String)] = []
    ) -> (name: String, block: Block, expected: Block) {
        let body = "Operator body.\n"
        return (
            name,
            Block(kind: .readerPage, source: source, markdown: body, unknownHeaderFields: unknown),
            Block(kind: .readerPage, source: expectedSource, markdown: body,
                  unknownHeaderFields: expectedUnknown)
        )
    }

    /// True when every `<!-- block:` in `md` begins a line — the precondition `BlockParser.parse`
    /// applies before it will treat one as a header at all.
    private func headersAllStartALine(_ md: String) -> Bool {
        var search = md.startIndex
        while search < md.endIndex,
              let r = md.range(of: "<!-- block:", range: search..<md.endIndex) {
            if r.lowerBound != md.startIndex, md[md.index(before: r.lowerBound)] != "\n" {
                return false
            }
            search = r.upperBound
        }
        return true
    }
}
