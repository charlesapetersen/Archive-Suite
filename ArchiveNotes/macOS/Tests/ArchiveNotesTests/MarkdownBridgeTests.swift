import Testing
import Foundation
import AppKit
@testable import ArchiveNotes
import ArchiveNotesCore

@Suite("MarkdownBridgeTests — W3-S2 attributed↔Markdown bridge")
struct MarkdownBridgeTests {

    // MARK: - Parse basics

    @Test @MainActor
    func parseEmptyString() {
        let result = MarkdownBridge.parse(markdown: "")
        #expect(result.length == 0)
    }

    @Test @MainActor
    func parsePlainText() {
        let result = MarkdownBridge.parse(markdown: "Hello world")
        #expect(result.string.contains("Hello world"))
        // Should have noteBlockKind stamped
        let kind = result.attribute(.noteBlockKind, at: 0, effectiveRange: nil) as? BlockKind
        #expect(kind != nil)
    }

    /// `BlockKind` crosses the AppKit bridge as an NSAttributedString attribute value. It must be Hashable so
    /// that bridge never falls back to Objective-C's slow boxed `-hash` path during Markdown styling.
    @Test @MainActor
    func blockKindAttributeValueIsHashable() {
        let kind = BlockKind.listItem(ordered: true, depth: 1, ordinal: 2)
        let attributed = NSMutableAttributedString(string: "item")
        attributed.addAttribute(.noteBlockKind, value: kind, range: NSRange(location: 0, length: attributed.length))

        #expect(attributed.attribute(.noteBlockKind, at: 0, effectiveRange: nil) as? BlockKind == kind)
        #expect(Set([kind, kind, BlockKind.plain]).count == 2)
    }

    // MARK: - Serialize basics

    @Test @MainActor
    func serializeEmptyAttributedString() {
        let result = MarkdownBridge.serialize(NSAttributedString())
        #expect(result == "")
    }

    @Test @MainActor
    func serializePlainTextRoundTrip() {
        let md = "Hello world"
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)
        #expect(serialized.trimmingCharacters(in: .whitespacesAndNewlines) == md)
    }

    // MARK: - Per-construct idempotency tests

    @Test @MainActor
    func heading1() {
        assertNormalized("# Heading One", expected: "# Heading One")
    }

    @Test @MainActor
    func heading2() {
        assertNormalized("## Heading Two", expected: "## Heading Two")
    }

    @Test @MainActor
    func heading3() {
        assertNormalized("### Heading Three", expected: "### Heading Three")
    }

    @Test @MainActor
    func heading4() {
        assertNormalized("#### Heading Four", expected: "#### Heading Four")
    }

    @Test @MainActor
    func heading5() {
        assertNormalized("##### Heading Five", expected: "##### Heading Five")
    }

    @Test @MainActor
    func heading6() {
        assertNormalized("###### Heading Six", expected: "###### Heading Six")
    }

    @Test @MainActor
    func boldText() {
        assertNormalized("Some **bold** text", expected: "Some **bold** text")
    }

    @Test @MainActor
    func italicText() {
        assertNormalized("Some *italic* text", expected: "Some *italic* text")
    }

    @Test @MainActor
    func boldItalicText() {
        assertNormalized("Some ***bold italic*** text", expected: "Some ***bold italic*** text")
    }

    @Test @MainActor
    func inlineCode() {
        assertNormalized("Use `code` here", expected: "Use `code` here")
    }

    @Test @MainActor
    func linkText() {
        assertNormalized("[Click here](https://example.com)", expected: "[Click here](https://example.com)")
    }

    @Test @MainActor
    func unorderedList() {
        assertNormalized("- Item one\n- Item two\n- Item three",
                         expected: "- Item one\n- Item two\n- Item three")
    }

    @Test @MainActor
    func orderedList() {
        // Apple normalizes ordinal numbering
        assertNormalized("1. First\n2. Second\n3. Third",
                         expected: "1. First\n2. Second\n3. Third")
    }

    @Test @MainActor
    func orderedListRenumbersFromFirst() async throws {
        let edited = NSMutableAttributedString(string: "First\nSecond\nThird")
        for (range, ordinal) in [(NSRange(location: 0, length: 6), 5),
                                 (NSRange(location: 6, length: 7), 9),
                                 (NSRange(location: 13, length: 5), 3)] {
            edited.addAttribute(.noteBlockKind, value: BlockKind.listItem(ordered: true, depth: 0, ordinal: ordinal),
                                range: range)
        }
        let serialized = MarkdownBridge.serialize(edited)
        #expect(serialized == "5. First\n6. Second\n7. Third")
        assertNormalized(serialized, expected: serialized)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("list-scratch-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteStore(root: root)
        let item = try FrontMatterCodec.decode("---\nid: \(UUID())\ntitle: List scratch\n---\n\(serialized)")
        _ = try await store.create(item)
        let loaded = try await store.load(item.id)
        #expect(loaded.trailingBodyRaw?.trimmingCharacters(in: .whitespacesAndNewlines) == serialized)
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: loaded.trailingBodyRaw ?? "")) == serialized)
    }

    @Test @MainActor
    func nestedListMixed() {
        let markdown = "5. Parent\n    - Child bullet\n        1. Deep one\n        9. Deep two\n6. Next parent\n    1. Child one\n    7. Child two\n\nAfter list.\n\n8. Separate"
        let expected = "5. Parent\n    - Child bullet\n        1. Deep one\n        2. Deep two\n6. Next parent\n    1. Child one\n    2. Child two\n\nAfter list.\n\n8. Separate"
        assertNormalized(markdown, expected: expected)
    }

    @Test @MainActor
    func listContinuationIsNotAnotherItem() {
        for markdown in ["1. First  \n   continuation\n2. Second", "1. First\n\n   continuation\n2. Second"] {
            let serialized = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: markdown))
            #expect(serialized.contains("continuation"))
            #expect(serialized.contains("2. Second"), "got \(serialized.debugDescription)")
            #expect(!serialized.contains("2. continuation") && !serialized.contains("3. Second"))
        }
    }

    @Test @MainActor
    func blockquote() {
        assertNormalized("> A quoted line", expected: "> A quoted line")
    }

    @Test @MainActor
    func codeBlock() {
        assertNormalized("```\nlet x = 1\n```", expected: "```\nlet x = 1\n```")
    }

    @Test @MainActor
    func codeBlockWithLanguage() {
        assertNormalized("```swift\nlet x = 1\n```", expected: "```swift\nlet x = 1\n```")
    }

    @Test(arguments: [("```", "swift"), ("  `````  ", "swift"), ("  ~~~~~  ", "~lang`part")]) @MainActor
    func styledSavesPreserveLiteralCodeFences(_ literalFence: String, _ language: String) async throws {
        let code = "let before = 1\n\(literalFence)\nlet after = 2"
        let markdown = "~~~~~~ \(language)\n\(code)\n~~~~~~\n\nOriginal prose."
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("code-fence-scratch-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteStore(root: root)
        let item = try FrontMatterCodec.decode("---\nid: \(UUID())\ntitle: Fence scratch\n---\n\(markdown)")
        _ = try await store.create(item)

        var prose = "Original prose."
        for replacement in ["First edit.", "Second edit."] {
            let loaded = try await store.load(item.id)
            let body = try #require(loaded.trailingBodyRaw)
            let styled = NSMutableAttributedString(attributedString: MarkdownBridge.parse(markdown: body))
            let proseRange = (styled.string as NSString).range(of: prose)
            try #require(proseRange.location != NSNotFound)
            #expect(styled.attribute(.noteBlockKind, at: proseRange.location, effectiveRange: nil) as? BlockKind == .plain)
            styled.replaceCharacters(in: proseRange, with: replacement)
            let saved = try await store.saveBody(MarkdownBridge.serialize(styled), basedOn: body, for: item.id)
            #expect(saved.recoveredDraft == nil)

            let reopenedItem = try await store.load(item.id)
            let reopened = MarkdownBridge.parse(markdown: try #require(reopenedItem.trailingBodyRaw))
            let codeRange = (reopened.string as NSString).range(of: code)
            #expect(codeRange.location != NSNotFound, "Reopened text: \(reopened.string.debugDescription)")
            if codeRange.location != NSNotFound {
                #expect(reopened.attribute(.noteBlockKind, at: codeRange.location, effectiveRange: nil) as? BlockKind == .codeBlock(language))
            }
            let reopenedProse = (reopened.string as NSString).range(of: replacement)
            try #require(reopenedProse.location != NSNotFound)
            #expect(reopened.attribute(.noteBlockKind, at: reopenedProse.location, effectiveRange: nil) as? BlockKind == .plain)
            prose = replacement
        }
    }

    // MARK: - Mixed document

    @Test @MainActor
    func mixedDocument() {
        let md = """
        # Title

        Some **bold** and *italic* text.

        - List item one
        - List item two

        > A quote

        ```
        code
        ```
        """
        let parsed = MarkdownBridge.parse(markdown: md)
        let serialized = MarkdownBridge.serialize(parsed)
        // Text must never be lost
        #expect(serialized.contains("Title"))
        #expect(serialized.contains("bold"))
        #expect(serialized.contains("italic"))
        #expect(serialized.contains("List item one"))
        #expect(serialized.contains("List item two"))
        #expect(serialized.contains("A quote"))
        #expect(serialized.contains("code"))
    }

    // MARK: - Second round-trip is a no-op

    @Test @MainActor
    func secondRoundTripIsNoOp() {
        let inputs = [
            "# Heading",
            "Some **bold** and *italic* text",
            "- Item one\n- Item two",
            "1. First\n2. Second",
            "> Quote text",
            "Use `inline code` here",
            "Plain paragraph text",
        ]

        for input in inputs {
            let firstParse = MarkdownBridge.parse(markdown: input)
            let firstSerialize = MarkdownBridge.serialize(firstParse)
            let secondParse = MarkdownBridge.parse(markdown: firstSerialize)
            let secondSerialize = MarkdownBridge.serialize(secondParse)
            #expect(firstSerialize == secondSerialize,
                    "Second round-trip should be no-op for: \(input)")
        }
    }

    // MARK: - Unknown styling drops, text preserved

    @Test @MainActor
    func unknownVisualStylingIsDroppedTextPreserved() {
        // Build an NSAttributedString with unsupported styling (underline)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor.textColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .noteBlockKind: BlockKind.plain
        ]
        let styled = NSAttributedString(string: "Underlined text", attributes: attrs)
        let serialized = MarkdownBridge.serialize(styled)
        // Text is preserved; underline styling is dropped (no Markdown equivalent)
        #expect(serialized.contains("Underlined text"))
        // Should NOT contain any markdown formatting markers for the underline
        #expect(!serialized.contains("**"))
        #expect(!serialized.contains("*Underlined"))
    }

    // MARK: - Apple parser semantic snapshot

    @Test @MainActor
    func applesParserSemanticSnapshot() {
        // Pin that Apple's parser produces presentationIntent for headings
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: "# Test Heading", options: options) else {
            Issue.record("Apple's markdown parser failed on a simple heading")
            return
        }

        var foundHeading = false
        for run in parsed.runs {
            if let intent = run.presentationIntent {
                for component in intent.components {
                    if case .header(level: 1) = component.kind {
                        foundHeading = true
                    }
                }
            }
        }
        #expect(foundHeading, "Apple parser must produce .header(level: 1) for '# Test Heading'")
    }

    @Test @MainActor
    func applesParserBoldSnapshot() {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: "Normal **bold** text", options: options) else {
            Issue.record("Apple parser failed")
            return
        }

        var foundBold = false
        for run in parsed.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.stronglyEmphasized) {
                foundBold = true
            }
        }
        #expect(foundBold, "Apple parser must produce .stronglyEmphasized for **bold**")
    }

    // MARK: - Block kind attribute stamped correctly

    @Test @MainActor
    func headingBlockKindStamped() {
        let parsed = MarkdownBridge.parse(markdown: "# Test")
        guard parsed.length > 0 else {
            Issue.record("Parsed heading is empty")
            return
        }
        let kind = parsed.attribute(.noteBlockKind, at: 0, effectiveRange: nil) as? BlockKind
        if case .heading(1) = kind {
            // pass
        } else {
            Issue.record("Expected .heading(1), got \(String(describing: kind))")
        }
    }

    @Test @MainActor
    func inlineCodeKindStamped() {
        let parsed = MarkdownBridge.parse(markdown: "Use `code` here")
        let text = parsed.string
        guard let codeStart = text.range(of: "code") else {
            Issue.record("Could not find 'code' in parsed output")
            return
        }
        let nsRange = NSRange(codeStart, in: text)
        let isCode = parsed.attribute(.noteInlineCode, at: nsRange.location, effectiveRange: nil) as? Bool
        #expect(isCode == true, "Inline code should be stamped with .noteInlineCode")
    }

    // MARK: - Text never dropped (the critical invariant)

    @Test @MainActor
    func textNeverDroppedOnRoundTrip() {
        let complexMd = """
        # Main Title

        First paragraph with **bold**, *italic*, and `code`.

        ## Subtitle

        - List A
        - List B

        1. One
        2. Two

        > A quote with *emphasis*

        [A link](https://example.com)

        ```swift
        let x = 42
        ```

        Final paragraph.
        """

        let parsed = MarkdownBridge.parse(markdown: complexMd)
        let serialized = MarkdownBridge.serialize(parsed)

        // Every text fragment must survive
        let mustContain = [
            "Main Title", "First paragraph", "bold", "italic", "code",
            "Subtitle", "List A", "List B", "One", "Two",
            "A quote", "emphasis", "A link", "example.com",
            "let x = 42", "Final paragraph"
        ]

        for fragment in mustContain {
            #expect(serialized.contains(fragment),
                    "Text fragment '\(fragment)' must survive round-trip")
        }
    }

    // MARK: - W8-S1: attributed-side structural idempotency

    /// For a table of canonical Markdown inputs: `attributed → md → attributed'` preserves the
    /// *rendered* attributes (bold/italic/inline-code/block-kind/link) character-for-character.
    /// The existing `secondRoundTripIsNoOp` covers the string side (`md → attributed → md'`); this
    /// pins the attributed side so a serializer drift that changes styling can't slip through.
    @Test @MainActor
    func attributedIdempotentForSupportedSubset() {
        let canonical = [
            "# Heading One",
            "Some **bold** text",
            "Some *italic* text",
            "Some ***bold italic*** text",
            "Use `code` here",
            "[Click here](https://example.com)",
            "> A quoted line",
        ]
        for md in canonical {
            let a1 = MarkdownBridge.parse(markdown: md)
            let md1 = MarkdownBridge.serialize(a1)
            let a2 = MarkdownBridge.parse(markdown: md1)
            #expect(renderedFingerprint(a1) == renderedFingerprint(a2),
                    "attributed→md→attributed not stable for: \(md)")
        }
    }

    @Test @MainActor
    func strikethroughOnStyledTextSurvivesSave() {
        let font = NSFont.systemFont(ofSize: 14)
        let result = NSMutableAttributedString()
        let base: [NSAttributedString.Key: Any] = [.font: font, .noteBlockKind: BlockKind.plain]
        result.append(NSAttributedString(string: "Start ", attributes: base))
        var mid = base
        mid[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        result.append(NSAttributedString(string: "middle", attributes: mid))
        result.append(NSAttributedString(string: " end", attributes: base))

        let serialized = MarkdownBridge.serialize(result)
        #expect(serialized == "Start ~~middle~~ end")
        let reopened = MarkdownBridge.parse(markdown: serialized)
        #expect(reopened.string == "Start middle end")
        #expect(reopened.attribute(.strikethroughStyle, at: 6, effectiveRange: nil) as? Int == 1)
    }

    @Test @MainActor
    func strikethroughSpansNestedEmphasisAndKeepsLiteralTildes() {
        let source = #"A ~~one **two** three~~ and \~literal\~ B"#
        let styled = MarkdownBridge.parse(markdown: source)
        #expect(styled.string == "A one two three and ~literal~ B")
        #expect(MarkdownBridge.serialize(styled) == source)
        let html = MarkdownBridge.parse(markdown: "A<del>!</del>B")
        #expect(html.string == "A!B")
        #expect(MarkdownBridge.serialize(html) == "A<s>!</s>B")
    }

    @Test @MainActor
    func checkboxSyntaxIsRecognizedOnlyAtTheStartOfAListItem() {
        let source = "- [ ] unchecked despite [x] in the label\n    - [X] **nested**\n- \\[x] escaped\n\n`[x]`"
        let styled = MarkdownBridge.parse(markdown: source)
        let markers = ListMarkers.markers(in: styled, range: NSRange(location: 0, length: styled.length))
        #expect(markers.map(\.text) == ["☐", "☑", "•"])
        #expect(styled.string.contains("unchecked despite [x] in the label"))
        #expect(styled.string.contains("[x] escaped"))
        let written = MarkdownBridge.serialize(styled)
        #expect(written.contains("- [ ] unchecked despite \\[x\\] in the label"))
        #expect(written.contains("    - [x] **nested**"))
        #expect(MarkdownBridge.parse(markdown: written).string == styled.string)
    }

    /// Inline images round-trip through the bridge as a RELATIVE `assets/…` reference (never
    /// rewritten to an absolute or `file://` path).
    @Test @MainActor
    func imageReferenceStaysRelativeThroughBridge() {
        let md = "Before ![cap](assets/pic.png) after"
        let serialized = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))
        #expect(serialized.contains("](assets/pic.png)"))
        #expect(!serialized.contains("](/"))
        #expect(!serialized.contains("file://"))
    }

    // MARK: - Helpers

    /// A per-character fingerprint of the rendered (not semantic) attributes we model, for
    /// structural-idempotency comparison of two attributed strings.
    @MainActor
    private func renderedFingerprint(_ s: NSAttributedString) -> [String] {
        var out: [String] = []
        let ns = s.string as NSString
        for i in 0..<s.length {
            let ch = ns.substring(with: NSRange(location: i, length: 1))
            let attrs = s.attributes(at: i, effectiveRange: nil)
            let traits = (attrs[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            let bold = traits.contains(.boldFontMask)
            let italic = traits.contains(.italicFontMask)
            let code = (attrs[.noteInlineCode] as? Bool) == true
            let kind = (attrs[.noteBlockKind] as? BlockKind) ?? .plain
            let link = attrs[.link] != nil
            out.append("\(ch)|b\(bold)|i\(italic)|c\(code)|k\(kind)|l\(link)")
        }
        return out
    }

    // MARK: - W3.notes-editor-blankline-collapse — block boundaries are TEXT, not just intent

    /// The defect this table exists for: Apple's Markdown parser represents a block boundary as
    /// `presentationIntent` identity and emits **no separator characters**, so the styler's
    /// run-concatenation glued every block together. Measured on `deba3a9`, through
    /// `NotesModel.loadBody` → bridge → `setBody`: `"Para one.\n\nPara two.\n"` reached disk as
    /// `"Para one.Para two."` — not a lost blank line but a lost WORD boundary, on the first autosave
    /// of any note with two paragraphs, and shown that way in the editor too.
    ///
    /// Each row is asserted as an exact fixed point rather than by `contains`, because the failure
    /// mode was a *missing separator* — a `contains` assertion sees nothing wrong with glued text.
    @Test @MainActor
    func blockBoundariesSurviveTheRoundTrip() {
        let cases: [(name: String, md: String, want: String)] = [
            ("two paragraphs", "Para one.\n\nPara two.", "Para one.\n\nPara two."),
            ("three paragraphs", "One.\n\nTwo.\n\nThree.", "One.\n\nTwo.\n\nThree."),
            ("heading then two paragraphs", "# Head\n\nBody one.\n\nBody two.",
             "# Head\n\nBody one.\n\nBody two."),
            ("paragraph, list, paragraph", "Body.\n\n- a\n- b\n\nAfter.", "Body.\n\n- a\n- b\n\nAfter."),
            ("ordered list then paragraph", "1. one\n2. two\n\nAfter list.", "1. one\n2. two\n\nAfter list."),
            ("nested list stays tight", "- a\n    - nested\n- b", "- a\n    - nested\n- b"),
            ("blockquote then paragraph", "> Quoted.\n\nAfter quote.", "> Quoted.\n\nAfter quote."),
            ("code block then paragraph", "```swift\nlet x = 1\n```\n\nAfter code.",
             "```swift\nlet x = 1\n```\n\nAfter code."),
            ("paragraph then code block", "Before.\n\n```\ncode\n```", "Before.\n\n```\ncode\n```"),
            ("image on its own line", "Para.\n\n![Doc](assets/p1.png)\n\nAfter image.",
             "Para.\n\n![Doc](assets/p1.png)\n\nAfter image."),
            // The separator is inserted at a block boundary, so it must not be swept into the
            // preceding INLINE construct — a `\n\n` that inherited `.link` or a bold font would
            // serialize as `**bold\n\n**` and corrupt the markup, not just the whitespace.
            ("paragraph ending in bold", "Ends in **bold**\n\nNext para.", "Ends in **bold**\n\nNext para."),
            ("paragraph ending in a link", "Ends in a [link](https://e.com)\n\nNext para.",
             "Ends in a [link](https://e.com)\n\nNext para.")
        ]

        for (name, md, want) in cases {
            let once = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))
            #expect(once == want, "\(name): got \(once.debugDescription), want \(want.debugDescription)")
            let twice = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: once))
            #expect(twice == once, "\(name): not a fixed point — \(twice.debugDescription)")
        }
    }

    /// The editor's own face of the same defect: the styled string the text view DISPLAYS carried no
    /// separator either, so a two-paragraph note rendered as one run-on line. Asserted on the parse
    /// output directly, because `serialize` could be made to re-invent a boundary the user never sees.
    @Test @MainActor
    func parsedDisplayTextKeepsTheParagraphBreak() {
        #expect(MarkdownBridge.parse(markdown: "Para one.\n\nPara two.").string == "Para one.\n\nPara two.")
        #expect(MarkdownBridge.parse(markdown: "- a\n- b").string == "a\nb")
    }

    /// A single line break inside one paragraph is a CommonMark *soft* break, and rendering it as a
    /// space is correct — pinned so the block-separator work above is not "fixed" into breaking it.
    @Test @MainActor
    func softBreakInsideAParagraphStaysASpace() {
        assertNormalized("Line one.\nLine two.", expected: "Line one. Line two.")
    }

    // MARK: - W40.fix-notes-return-paragraph — a typed Return is a paragraph break

    /// Text typed into the styled editor carries the typing attributes of the character before the caret,
    /// so it is `.plain` like the paragraph it follows. Built that way here, as `W40.d9` typed it in the VM.
    @MainActor
    private func typing(_ text: String, after md: String, at location: Int? = nil) -> NSMutableAttributedString {
        let storage = NSMutableAttributedString(attributedString: MarkdownBridge.parse(markdown: md))
        let at = location ?? storage.length
        var attrs = storage.attributes(at: max(at - 1, 0), effectiveRange: nil)
        for key in [NSAttributedString.Key.noteBlockSeparator, .noteHardLineBreak, .noteRawHTML, .noteBlockHTML, .noteChipLineEnd] {
            attrs.removeValue(forKey: key)   // as `EditorTextView.typingAttributes` strips them
        }
        storage.insert(NSAttributedString(string: text, attributes: attrs), at: at)
        return storage
    }

    /// The defect, measured by `W40.d9`: two Returns typed after a note's last paragraph were written one
    /// newline apart, which Markdown reads as one paragraph, so the reopened note showed one. Each Return is a
    /// line break now (W40.fix-notes-editor-lines: written as a paragraph break, it reopened as a blank line).
    @Test @MainActor
    func typedReturnsReopenAsTyped() {
        let saved = MarkdownBridge.serialize(typing("\nTyped by hand.\nQuit straight after.",
                                                    after: "Has no source blocks."))
        #expect(saved == "Has no source blocks.\\\nTyped by hand.\\\nQuit straight after.")
        let reopened = MarkdownBridge.parse(markdown: saved)
        #expect(reopened.string == "Has no source blocks.\nTyped by hand.\nQuit straight after.")
        #expect(MarkdownBridge.serialize(reopened) == saved, "reopening must not rewrite the note")
    }

    /// Returns in a row are kept: a paragraph break, then a hard break for each one past two
    /// (W40.fix-notes-editor-lines; they collapsed to one paragraph break). A Return ending the text is an empty
    /// last line, kept as a break ending in an `&nbsp;` line (W49.notes-keep-trailing-lines; it was dropped).
    @Test @MainActor
    func repeatedReturnsAreKeptAndTrailingOnesToo() {
        #expect(MarkdownBridge.serialize(typing("\n\n\nB\n", after: "A")) == "A\n\n\\\nB\\\n&nbsp;")
        #expect(MarkdownBridge.serialize(typing("\n", after: "A")) == "A\\\n&nbsp;")
        #expect(MarkdownBridge.parse(markdown: "A\n\n\\\nB\\\n&nbsp;").string == "A\n\n\nB\n")
    }

    /// A Return typed inside bold closes the emphasis before the break, rather than enclosing a blank line.
    @Test @MainActor
    func returnInsideBoldClosesTheEmphasis() {
        #expect(MarkdownBridge.serialize(typing("\n", after: "**onetwo**", at: 3)) == "**one**\\\n**two**")
    }

    /// A paragraph typed between existing blocks leaves the heading and list intact, and the blocks keep
    /// their separators (`W3.notes-editor-blankline-collapse`).
    @Test @MainActor
    func typedReturnBetweenExistingBlocks() {
        let storage = typing("\nTwo.", after: "# Head\n\nOne.\n\n- a\n- b", at: ("Head\n\nOne." as NSString).length)
        #expect(MarkdownBridge.serialize(storage) == "# Head\n\nOne.\n\nTwo.\n\n- a\n- b")
    }

    /// A hard line break read from the file is not a typed Return: it goes back as a hard break, and either
    /// spelling of one reads back the same.
    @Test @MainActor
    func hardLineBreakRoundTrips() {
        for md in ["Line one\\\nLine two", "Line one  \nLine two"] {
            let saved = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))
            #expect(saved == "Line one\\\nLine two", "\(md.debugDescription): got \(saved.debugDescription)")
            #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: saved)) == saved)
        }
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: "**a**\\\n**b**")) == "**a**\\\n**b**")
    }

    /// Text typed just above a chip follows the single separator `endLine` puts before it; that newline is
    /// then a paragraph break too, or the typed paragraph would join the one above it.
    @Test @MainActor
    func paragraphTypedAboveAChip() {
        let md = "Intro.\n<!-- block: freeform -->\nBody."
        let parsed = MarkdownBridge.parse(markdown: md)
        #expect(parsed.string.hasPrefix("Intro.\n\u{FFFC}"))
        let saved = MarkdownBridge.serialize(typing("New.\n", after: md, at: 7))
        #expect(saved == "Intro.\n\nNew.\n<!-- block: freeform -->\nBody.", "got \(saved.debugDescription)")
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md)) == md)
    }

    /// A hard break left at the end of a paragraph, by a Return typed beside it or the text after it deleted,
    /// writes no bare backslash: there it would read back as a literal `\`. At the end of the note it is the empty
    /// last line, written with the `&nbsp;` line (W49.notes-keep-trailing-lines). Beside a separator it is one more
    /// empty line, written as a break opening the next paragraph, which reads back as one
    /// (W40.fix-notes-editor-lines).
    @Test @MainActor
    func hardBreakAtAParagraphEdgeWritesNoBackslash() {
        let md = "Line one\\\nLine two"
        #expect(MarkdownBridge.serialize(typing("\n", after: md, at: ("Line one\n" as NSString).length))
                == "Line one\n\nLine two")
        let storage = NSMutableAttributedString(attributedString: MarkdownBridge.parse(markdown: md))
        storage.deleteCharacters(in: NSRange(location: 9, length: storage.length - 9))
        #expect(MarkdownBridge.serialize(storage) == "Line one\\\n&nbsp;")
        #expect(MarkdownBridge.parse(markdown: MarkdownBridge.serialize(storage)).string == storage.string)

        // The same beside a separator the deleted text leaves behind, after the break or before it.
        let after = NSMutableAttributedString(attributedString: MarkdownBridge.parse(markdown: "Line one\\\nLine two\n\nNext"))
        after.deleteCharacters(in: NSRange(location: 9, length: ("Line two" as NSString).length))
        #expect(MarkdownBridge.serialize(after) == "Line one\n\n\\\nNext", "got \(MarkdownBridge.serialize(after).debugDescription)")
        #expect(MarkdownBridge.parse(markdown: MarkdownBridge.serialize(after)).string == after.string)
        let before = NSMutableAttributedString(attributedString: MarkdownBridge.parse(markdown: "Prev\n\nLine one\\\nLine two"))
        before.deleteCharacters(in: NSRange(location: 6, length: ("Line one" as NSString).length))
        #expect(MarkdownBridge.serialize(before) == "Prev\n\n\\\nLine two", "got \(MarkdownBridge.serialize(before).debugDescription)")
        #expect(MarkdownBridge.parse(markdown: MarkdownBridge.serialize(before)).string == before.string)
    }

    /// Newlines inside raw HTML are the file's own. A headerless chip's unclosed opener is raw HTML, and a
    /// blank line inside it, or inside a `<div>`, would end it.
    @Test @MainActor
    func rawHTMLNewlinesAreKept() {
        for md in ["<!-- block: reader-doc\n     link: x", "<div>\nx\n</div>", "a <span\nclass=x>b</span>"] {
            let saved = MarkdownBridge.serialize(MarkdownBridge.parse(markdown: md))
            #expect(!saved.contains("\n\n"), "\(md.debugDescription): got \(saved.debugDescription)")
            #expect(saved.hasPrefix(md.components(separatedBy: "\n")[0] + "\n"))
        }
        // Raw HTML's own trailing newline is not written as an extra line.
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: "<!-- block: reader-doc\n     link: x"))
                == "<!-- block: reader-doc\n     link: x")
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: "<!--\nnote\n-->\n\nafter")) == "<!--\nnote\n-->\n\nafter")
    }

    /// A lone CR, as pasted text can carry, is a line break like LF; CRLF is one break, not two.
    @Test @MainActor
    func carriageReturnsAreLineBreaks() {
        #expect(MarkdownBridge.serialize(typing("\rB\r\nC", after: "A")) == "A\\\nB\\\nC")
    }

    // MARK: - W40.fix-notes-return-list-quote — Returns in quotes and lists, and typed block syntax

    /// A Return typed in a quote was written `> q\nr`, a lazy continuation that reopened as `q r`.
    @Test @MainActor
    func returnTypedInAQuoteStaysInTheQuote() {
        let saved = MarkdownBridge.serialize(typing("\nr", after: "> q"))
        #expect(saved == "> q\\\n> r", "got \(saved.debugDescription)")
        let reopened = MarkdownBridge.parse(markdown: saved)
        #expect(reopened.string == "q\nr")
        #expect(MarkdownBridge.serialize(typing("\n\nr", after: "> q")) == "> q\n>\n> r")
        #expect(MarkdownBridge.serialize(reopened) == saved, "reopening must not rewrite the note")
    }

    /// A quote's second paragraph read from the file stayed in the quote neither: it was written after a bare
    /// blank line, outside it.
    @Test @MainActor
    func quoteWithTwoParagraphsRoundTrips() {
        assertNormalized("> q\n>\n> r\n\nAfter.", expected: "> q\n>\n> r\n\nAfter.")
        assertNormalized("> Line one\\\n> Line two", expected: "> Line one\\\n> Line two")
    }

    /// Typed through the real text view: every new unordered item gets ordinal 1, so two typed items share a
    /// kind, and the second used to be written without its marker, as a continuation of the first.
    @Test @MainActor
    func typedUnorderedItemsKeepTheirMarkers() throws {
        let tv = EditorTextView()
        let storage = try #require(tv.textStorage)
        storage.setAttributedString(MarkdownBridge.parse(markdown: "- a"))
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertNewline(nil)
        tv.insertText("b", replacementRange: tv.selectedRange())
        tv.insertNewline(nil)
        tv.insertText("c", replacementRange: tv.selectedRange())
        let saved = MarkdownBridge.serialize(storage)
        #expect(saved == "- a\n- b\n- c", "got \(saved.debugDescription)")
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: saved)) == saved)
    }

    /// The same defect on the serializer alone, for both list kinds: items of one kind in one run are still
    /// written one per line, numbered in order.
    @Test @MainActor
    func listItemsOfOneKindAreWrittenSeparately() {
        for (md, typed, expected) in [("- a", "\nb\nc", "- a\n- b\n- c"), ("1. a", "\nb", "1. a\n2. b")] {
            let saved = MarkdownBridge.serialize(typing(typed, after: md))
            #expect(saved == expected, "\(md.debugDescription): got \(saved.debugDescription)")
        }
    }

    /// A typed line is a paragraph now, so what opens a block at a paragraph start is escaped there, and the
    /// reopened note shows the text as typed.
    @Test @MainActor
    func typedBlockSyntaxIsEscaped() {
        let cases: [(String, String)] = [
            ("    code", "&#32;   code"), ("\tx", "&#9;x"), ("2. b", "2\\. b"), ("10) b", "10\\) b"),
            ("---", "\\---"), ("- - -", "\\- - -"), ("- a", "\\- a"), ("+ a", "\\+ a"), ("> q", "\\> q"),
            ("~~~", "\\~\\~\\~"), ("  # h", "  \\# h"), ("-5 degrees", "-5 degrees"), ("2.5 kg", "2.5 kg"),
            ("1234567890. x", "1234567890. x")
        ]
        for (line, written) in cases {
            // At the start of a paragraph (two Returns) and of a line after a hard break (one), where a list, a
            // rule or a setext underline would interrupt the paragraph (W40.fix-notes-editor-lines).
            for (typed, gap) in [("\n\n", "\n\n"), ("\n", "\\\n")] {
                let saved = MarkdownBridge.serialize(typing(typed + line, after: "A"))
                #expect(saved == "A" + gap + written, "\(line.debugDescription): got \(saved.debugDescription)")
                let reopened = MarkdownBridge.parse(markdown: saved)
                let shown = line.hasPrefix("  #") ? "# h" : line
                #expect(reopened.string == "A" + typed + shown, "\(line.debugDescription): reopened \(reopened.string.debugDescription)")
            }
            let saved = MarkdownBridge.serialize(typing("\n" + line, after: "A"))
            let reopened = MarkdownBridge.parse(markdown: saved)
            #expect(MarkdownBridge.serialize(reopened) == MarkdownBridge.serialize(MarkdownBridge.parse(markdown:
                MarkdownBridge.serialize(reopened))), "\(line.debugDescription) must settle")
        }
        // The same at the start of a quote's or a list item's text.
        #expect(MarkdownBridge.serialize(typing("\n2. b", after: "> q")) == "> q\\\n> 2\\. b")
        #expect(MarkdownBridge.serialize(typing("\n===", after: "A")) == "A\\\n\\===")
        #expect(MarkdownBridge.parse(markdown: "A\\\n\\===").string == "A\n===")
        #expect(MarkdownBridge.serialize(typing("\n---", after: "- a")) == "- a\n- \\---")
        // Raw HTML at a piece start is the file's own and stays as it was.
        #expect(MarkdownBridge.serialize(MarkdownBridge.parse(markdown: "<div>\nx\n</div>")) == "<div>\nx\n</div>")
    }

    /// Typed through the real text view: at the start of a paragraph the caret follows the Styler's separator,
    /// whose flag the typed text used to inherit, so a Return typed there was not written as a break.
    @Test @MainActor
    func returnTypedAtTheStartOfAParagraphInTheEditor() throws {
        let tv = EditorTextView()
        let storage = try #require(tv.textStorage)
        storage.setAttributedString(MarkdownBridge.parse(markdown: "A\n\nB"))
        tv.setSelectedRange(NSRange(location: 3, length: 0))
        tv.insertText("X\nY", replacementRange: tv.selectedRange())
        #expect(tv.string == "A\n\nX\nYB")
        #expect(MarkdownBridge.serialize(storage) == "A\n\nX\\\nYB")
    }

    /// Assert that parse→serialize produces the expected normalized form,
    /// and that a second round-trip is identical (fixed-point after one pass).
    @MainActor
    private func assertNormalized(_ input: String, expected: String) {
        let parsed = MarkdownBridge.parse(markdown: input)
        let serialized = MarkdownBridge.serialize(parsed)
        let trimmed = serialized.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedTrimmed = expected.trimmingCharacters(in: .whitespacesAndNewlines)

        #expect(trimmed == expectedTrimmed,
                "Normalized output mismatch.\n  Input: \(input)\n  Got:   \(trimmed)\n  Want:  \(expectedTrimmed)")

        // Second round-trip must be a no-op
        let secondParse = MarkdownBridge.parse(markdown: serialized)
        let secondSerialize = MarkdownBridge.serialize(secondParse)
        #expect(serialized == secondSerialize,
                "Second round-trip should be no-op for: \(input)")
    }
}
