import AppKit

// MARK: - Custom attribute keys

extension NSAttributedString.Key {
    /// Paragraph-level block kind: `BlockKind` value.
    static let noteBlockKind = NSAttributedString.Key("an.blockKind")
    /// Inline code run marker (Bool).
    static let noteInlineCode = NSAttributedString.Key("an.inlineCode")
    /// Relative asset path on an inline-image attachment char (String).
    static let noteImageRelPath = NSAttributedString.Key("an.imageRelPath")
    /// Source anchor on a block-header chip char (SourceAnchorBox).
    static let noteBlockSource = NSAttributedString.Key("an.blockSource")
    /// Ephemeral identity for a source block whose optional pasted-page thumbnail is still rendering.
    /// It is deliberately presentation-only: the Markdown serializer ignores it, so it can never
    /// become a durable note field.
    static let notePendingThumbnailID = NSAttributedString.Key("an.pendingThumbnailID")
    /// The same, for a Zotero source block whose citation is still being fetched
    /// (W40.fix-notes-zotero-fetch). Presentation-only as well.
    static let notePendingCitationID = NSAttributedString.Key("an.pendingCitationID")
    /// The whitespace the Styler inserts BETWEEN two blocks (Bool). Not the operator's text: the
    /// serializer reads it to tell a paragraph break from a newline someone typed
    /// (`W3.notes-editor-blankline-collapse`).
    static let noteBlockSeparator = NSAttributedString.Key("an.blockSeparator")
    /// A CommonMark hard line break read from the file (`a\` or two spaces, then a newline) (Bool). Any
    /// other newline in plain text is a Return the operator typed, which the serializer writes as a
    /// paragraph break (`W40.fix-notes-return-paragraph`); this one is written back as a hard break.
    static let noteHardLineBreak = NSAttributedString.Key("an.hardLineBreak")
    /// Raw HTML read from the file, a headerless chip's unclosed `<!-- block:` opener included (Bool). Its
    /// newlines are its own, so the serializer writes them as they are rather than as paragraph breaks.
    static let noteRawHTML = NSAttributedString.Key("an.rawHTML")
    /// Raw HTML that is an HTML block of its own (`<div>…`, `<!-- … -->` on its line), not HTML inside a paragraph
    /// (Bool, set beside `noteRawHTML`). Only a blank line ends such a block, so a line break after it would be its
    /// text (W49.notes-lines-after-html).
    static let noteBlockHTML = NSAttributedString.Key("an.blockHTML")
    /// Distinct per-block ordinal stamped on each `.blockHTML` run (Int, W49.notes-html-block-starts). With source
    /// positions on, Apple emits each CommonMark HTML block as its own run instead of coalescing adjacent ones, so
    /// the serializer can inspect only the last block rather than mistaking an opener line inside a `<div>` block
    /// for a separate unclosed HTML block.
    static let noteHTMLBlockID = NSAttributedString.Key("an.htmlBlockID")
    /// Distinguishes adjacent inline tags so recognized tags can sit next to literal HTML.
    static let noteInlineHTMLID = NSAttributedString.Key("an.inlineHTMLID")
    /// Editable source within a Markdown table or footnote definition.
    static let noteVerbatimMarkdown = NSAttributedString.Key("an.verbatimMarkdown")
    /// Used only while styling a temporary block marker.
    static let noteSourcePlaceholder = NSAttributedString.Key("an.sourcePlaceholder")
    static let noteFootnoteReference = NSAttributedString.Key("an.footnoteReference")
    static let noteFootnoteDefinition = NSAttributedString.Key("an.footnoteDefinition")
    static let noteHTMLBold = NSAttributedString.Key("an.htmlBold")
    static let noteHTMLItalic = NSAttributedString.Key("an.htmlItalic")
    static let noteHTMLScript = NSAttributedString.Key("an.htmlScript")
    static let noteHTMLLineBreak = NSAttributedString.Key("an.htmlLineBreak")
    /// The newline `MarkdownBridge.endLine` puts before a chip (Bool), which ends a block's text. Where text has
    /// come to follow it (typed above the chip, or the chip left out of a passage) it is a paragraph break, not
    /// a line break (W40.fix-notes-editor-lines).
    static let noteChipLineEnd = NSAttributedString.Key("an.chipLineEnd")
    /// Highlighted text (Bool), written `<mark>…</mark>` (W40.notes-underline-highlight). The background colour is
    /// only how it shows: code and the block kinds set and clear `.backgroundColor` themselves, so the serializer
    /// reads this key. Underline needs no key of its own: it is `.underlineStyle`, written `<u>…</u>`.
    static let noteHighlight = NSAttributedString.Key("an.highlight")
    /// The block kind of the empty last line, on the newline before it (`BlockKind`, W49.notes-keep-blank-lines).
    /// That line has no character of its own, so a list toggled on it lived only in the typing attributes and was
    /// gone once the caret moved. Read from the file's `- &nbsp;` at the end, written back as that, and only
    /// meaningful on the last character of the text.
    static let noteNextLineKind = NSAttributedString.Key("an.nextLineKind")
}

// MARK: - Underline and highlight (W40.notes-underline-highlight)

/// Inline styles shared by the editor and the Markdown bridge. Foundation hands HTML tags back as
/// individual inline-HTML runs.
enum InlineTagStyle {
    case underline
    case highlight
    case strikethrough

    static let highlightColor = NSColor.systemYellow.withAlphaComponent(0.4)
    private static let pairedTagNames = ["u", "mark", "s", "del", "strike", "b", "strong", "i", "em", "sup", "sub"]
    private static let strippingLiterals = ["<u>", "</u>", "<mark>", "</mark>"]

    static func startsWithFormattingTag(_ text: String) -> Bool {
        pairedTagNames.contains { text.hasPrefix("<\($0)>") } || ["<br>", "<br/>", "<br />"].contains {
            text.hasPrefix($0)
        }
    }

    /// Whether `chars` hold an underline or highlight tag at `i`, for search and passage matching.
    nonisolated static func tagLength(in chars: [Character], at i: Int) -> Int? {
        guard chars[i] == "<" else { return nil }
        for tag in strippingLiterals {
            let end = i + tag.count
            if end <= chars.count, String(chars[i..<end]).lowercased() == tag { return tag.count }
        }
        return nil
    }

    /// `markdown` with the tags removed, for the search index. A `\`-escaped tag is typed text and stays.
    nonisolated static func strippingTags(_ markdown: String) -> String {
        guard markdown.contains("<") else { return markdown }
        let chars = Array(markdown)
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                out.append(chars[i]); out.append(chars[i + 1]); i += 2
            } else if let length = tagLength(in: chars, at: i) {
                i += length
            } else {
                out.append(chars[i]); i += 1
            }
        }
        return out
    }

    /// A raw-HTML run made only of these tags, open or closed, in any case. Anything else stays raw HTML.
    private static let tagAlternatives = pairedTagNames.joined(separator: "|")
    private static let tagRunPattern = try! NSRegularExpression(
        pattern: "^(?:</?(?:\(tagAlternatives))>|<br[ \t]*/?>)+$", options: .caseInsensitive
    )
    private static let tagPattern = try! NSRegularExpression(
        pattern: "<(/?)(\(tagAlternatives))>|(<br[ \t]*/?>)", options: .caseInsensitive
    )

    func apply(to storage: NSMutableAttributedString, range: NSRange) {
        switch self {
        case .underline:
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .highlight:
            storage.addAttribute(.noteHighlight, value: true, range: range)
            storage.addAttribute(.backgroundColor, value: Self.highlightColor, range: range)
        case .strikethrough:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        }
    }

    func remove(from storage: NSMutableAttributedString, range: NSRange) {
        switch self {
        case .underline:
            storage.removeAttribute(.underlineStyle, range: range)
        case .highlight:
            storage.removeAttribute(.noteHighlight, range: range)
            storage.removeAttribute(.backgroundColor, range: range)
            // Code under the highlight keeps its own background.
            storage.enumerateAttributes(in: range) { attrs, r, _ in
                let inCodeBlock: Bool
                if case .codeBlock? = attrs[.noteBlockKind] as? BlockKind { inCodeBlock = true } else { inCodeBlock = false }
                if inCodeBlock || attrs[.noteInlineCode] as? Bool == true {
                    storage.addAttribute(.backgroundColor, value: NSColor.quaternaryLabelColor, range: r)
                }
            }
        case .strikethrough:
            storage.removeAttribute(.strikethroughStyle, range: range)
        }
    }

    func isOn(_ attrs: [NSAttributedString.Key: Any]) -> Bool {
        switch self {
        case .underline: return (attrs[.underlineStyle] as? Int ?? 0) != 0
        case .highlight: return attrs[.noteHighlight] as? Bool == true
        case .strikethrough: return (attrs[.strikethroughStyle] as? Int ?? 0) != 0
        }
    }

    /// Show the highlight again where a code or block-kind change cleared `.backgroundColor` under it.
    static func restoreHighlight(in storage: NSMutableAttributedString, range: NSRange) {
        storage.enumerateAttribute(.noteHighlight, in: range) { value, r, _ in
            if value as? Bool == true { storage.addAttribute(.backgroundColor, value: highlightColor, range: r) }
        }
    }

    /// Style balanced, attribute-free formatting tags in one paragraph. Keep unknown tags and
    /// unpaired source visible. HTML is never loaded into a browser or HTML document importer.
    static func applyTags(in text: NSMutableAttributedString) {
        let string = text.string as NSString
        var opens: [(name: String, range: NSRange)] = []
        var pairs: [(name: String, open: NSRange, close: NSRange)] = []
        var breaks: [(range: NSRange, replacement: NSAttributedString)] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, run, _ in
            if attrs[.noteBlockSeparator] as? Bool == true { opens.removeAll(); return }
            guard attrs[.noteRawHTML] as? Bool == true, attrs[.noteBlockHTML] as? Bool != true else { return }
            let runText = string.substring(with: run)
            let local = NSRange(location: 0, length: (runText as NSString).length)
            guard tagRunPattern.firstMatch(in: runText, range: local) != nil else { return }
            let raw = runText as NSString
            for match in tagPattern.matches(in: runText, range: local) {
                let tag = NSRange(location: run.location + match.range.location, length: match.range.length)
                if match.range(at: 3).location != NSNotFound {
                    var breakAttrs = attrs
                    breakAttrs.removeValue(forKey: .noteRawHTML)
                    breakAttrs.removeValue(forKey: .noteInlineHTMLID)
                    breakAttrs[.noteHTMLLineBreak] = raw.substring(with: match.range)
                    breaks.append((tag, NSAttributedString(string: "\n", attributes: breakAttrs)))
                    continue
                }
                let name = raw.substring(with: match.range(at: 2)).lowercased()
                if match.range(at: 1).length == 0 {
                    opens.append((name, tag))
                } else if opens.last?.name == name, let open = opens.popLast()?.range {
                    // Keep an empty pair visible. It has no text on which to retain its formatting.
                    if tag.location > NSMaxRange(open) { pairs.append((name, open, tag)) }
                }
            }
        }
        guard !pairs.isEmpty || !breaks.isEmpty else { return }
        text.beginEditing()
        for pair in pairs {
            let start = NSMaxRange(pair.open)
            applyHTMLTag(pair.name, to: text, range: NSRange(location: start, length: pair.close.location - start))
        }
        let removal = NSAttributedString(string: "")
        let edits = pairs.flatMap { [($0.open, removal), ($0.close, removal)] } + breaks
        for (range, replacement) in edits.sorted(by: { $0.0.location > $1.0.location }) {
            text.replaceCharacters(in: range, with: replacement)
        }
        text.endEditing()
    }

    private static func applyHTMLTag(_ name: String, to storage: NSMutableAttributedString, range: NSRange) {
        switch name {
        case "u": InlineTagStyle.underline.apply(to: storage, range: range)
        case "mark": InlineTagStyle.highlight.apply(to: storage, range: range)
        case "s", "del", "strike": InlineTagStyle.strikethrough.apply(to: storage, range: range)
        case "sup", "sub":
            storage.addAttributes([.noteHTMLScript: name, .superscript: name == "sup" ? 1 : -1], range: range)
        case "b", "strong", "i", "em":
            let bold = name == "b" || name == "strong"
            let trait: NSFontTraitMask = bold ? .boldFontMask : .italicFontMask
            storage.addAttribute(bold ? .noteHTMLBold : .noteHTMLItalic, value: name, range: range)
            storage.enumerateAttribute(.font, in: range) { value, fontRange, _ in
                guard let font = value as? NSFont else { return }
                storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait),
                                     range: fontRange)
            }
        default: break
        }
    }
}

// MARK: - BlockKind (paragraph-level semantic)

/// Semantic paragraph kind stamped by the Styler, read by the serializer.
enum BlockKind: Sendable, Hashable {
    case plain
    case heading(Int)        // 1–6
    case blockquote
    case codeBlock(String?)  // optional language hint
    case listItem(ordered: Bool, depth: Int, ordinal: Int, checked: Bool? = nil)
}

// MARK: - Styler (semantic → visual via AttributedString)

/// Converts an `AttributedString` (from Apple's Markdown parser, which carries
/// `presentationIntent` / `inlinePresentationIntent`) into a visually styled
/// `NSMutableAttributedString` stamped with our custom keys.
enum MarkdownStyler {

    /// Parse an `AttributedString` with Apple's semantic attributes into an
    /// `NSMutableAttributedString` with visual styles + our custom keys.
    ///
    /// **Block boundaries are re-materialised here as text** (`W3.notes-editor-blankline-collapse`).
    /// Apple's Markdown parser models them as `presentationIntent` identity ONLY — the parsed
    /// characters of `"A\n\nB"` are `"AB"`, with no separator at all — so concatenating the runs
    /// glued every note's paragraphs together, in the editor's own display AND in what the editor
    /// then serialized back to disk (measured end-to-end through `NotesModel.setBody`). Restoring
    /// the separator here fixes both faces at once, and is why the serializer can keep emitting a
    /// paragraph's text verbatim.
    @MainActor
    /// `sourceLines`: the Markdown's lines, when it was parsed with source positions (W49.notes-keep-blank-lines).
    static func style(_ source: AttributedString, fontSize: CGFloat = 14,
                      sourceLines: [Substring]? = nil,
                      extensions: MarkdownSourceExtensions.Prepared? = nil) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let bodyFont = NSFont.systemFont(ofSize: fontSize)
        var previous: (intent: PresentationIntent?, attrs: [NSAttributedString.Key: Any])?
        var previousEndLine: Int?
        var htmlRunID = 0
        var taskStates: [Int: Bool] = [:]
        let hasTaskMarkers = extensions?.hasTaskMarkers == true

        for run in source.runs {
            var runText = String(source[run.range].characters)
            var attrs = buildAttributes(run: run, fontSize: fontSize, bodyFont: bodyFont)
            if extensions?.isBlockPlaceholder(runText) == true { attrs[.noteSourcePlaceholder] = true }
            if hasTaskMarkers, let extensions {
                let kind = attrs[.noteBlockKind] as? BlockKind
                if case .listItem(let ordered, let depth, let ordinal, _)? = kind,
                   let listID = run.presentationIntent?.components.first(where: {
                       if case .listItem = $0.kind { return true }
                       return false
                   })?.identity {
                    if let checked = extensions.consumeTaskMarker(in: &runText, inList: true) {
                        taskStates[listID] = checked
                    }
                    if let checked = taskStates[listID] {
                        attrs[.noteBlockKind] = BlockKind.listItem(ordered: ordered, depth: depth,
                                                                 ordinal: ordinal, checked: checked)
                    }
                } else {
                    _ = extensions.consumeTaskMarker(in: &runText, inList: false)
                }
            }
            if attrs[.noteRawHTML] as? Bool == true {
                htmlRunID += 1
                let key: NSAttributedString.Key = attrs[.noteBlockHTML] as? Bool == true ? .noteHTMLBlockID : .noteInlineHTMLID
                attrs[key] = htmlRunID
            }

            if let previous, previous.intent != run.presentationIntent {
                dropRawHTMLLineEnd(result)
                let separator = previous.attrs[.noteBlockHTML] as? Bool == true ? "\n"
                    : blockSeparator(from: previous.intent, to: run.presentationIntent)
                let extra = extraBlankLines(after: previous, endLine: previousEndLine, before: run, attrs: attrs,
                                            sourceLines: sourceLines)
                let extraText = NSAttributedString(string: String(repeating: "\n", count: extra), attributes: [
                    .font: bodyFont, .foregroundColor: NSColor.textColor, .noteBlockKind: BlockKind.plain
                ])
                // A code block's text ends with its own newline, which already is the one newline to what follows
                // (W40.fix-notes-editor-lines: a second showed a blank line that came back after Backspace).
                let endsLine = result.length > 0 && (result.string as NSString).character(at: result.length - 1) == 0x0A
                // Extra blank lines go with the text side of the boundary, where the serializer counts them as typed
                // lines: before the separator after text, after it otherwise.
                let afterPlain = previous.attrs[.noteBlockKind] as? BlockKind == .plain
                if afterPlain { result.append(extraText) }
                if !(separator == "\n" && endsLine) {
                    result.append(NSAttributedString(string: separator,
                                                     attributes: separatorAttributes(after: previous.attrs,
                                                                                     bodyFont: bodyFont)))
                }
                if !afterPlain { result.append(extraText) }
            }

            result.append(NSAttributedString(string: runText, attributes: attrs))
            previous = (run.presentationIntent, attrs)
            if let end = run.markdownSourcePosition?.endLine { previousEndLine = end }
        }
        dropRawHTMLLineEnd(result)
        InlineTagStyle.applyTags(in: result)

        return result
    }

    /// Apple ends an HTML block's run with the newline that closes its last line. Where a separator follows,
    /// or the text ends, that newline is not the file's text: the serializer keeps raw HTML's newlines as
    /// they are (`W40.fix-notes-return-paragraph`), so it would come back as one more blank line on each save.
    private static func dropRawHTMLLineEnd(_ result: NSMutableAttributedString) {
        let last = result.length - 1
        guard last >= 0, (result.string as NSString).character(at: last) == 0x0A,
              result.attribute(.noteRawHTML, at: last, effectiveRange: nil) as? Bool == true else { return }
        result.deleteCharacters(in: NSRange(location: last, length: 1))
    }

    /// W49.notes-keep-blank-lines — the empty lines a file holds between two blocks beyond the one Markdown reads
    /// there. Markdown reads any number of blank lines as one boundary, so a file with several between a heading
    /// and its text showed one newline. Each blank line past the first is one more empty line, as the serializer
    /// writes a typed one. Counted from the source lines, which `MarkdownBridge` asks the parser for only when the
    /// text has two blank lines in a row. Not inside a list or between two quotes, where blank lines are the
    /// block's own (a loose list, a second quote), and not beside raw HTML, which keeps its own newlines.
    /// Every line between the two blocks must be blank: a line with no run of its own (a link reference definition,
    /// a rule, a setext underline) is not an empty line (W49 review).
    private static func extraBlankLines(after previous: (intent: PresentationIntent?, attrs: [NSAttributedString.Key: Any]),
                                        endLine: Int?, before run: AttributedString.Runs.Run,
                                        attrs: [NSAttributedString.Key: Any], sourceLines: [Substring]?) -> Int {
        guard let sourceLines, let endLine, let startLine = run.markdownSourcePosition?.startLine else { return 0 }
        let blank = startLine - endLine - 1
        guard blank >= 2, startLine - 1 <= sourceLines.count,
              sourceLines[endLine..<(startLine - 1)].allSatisfy({ $0.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" } }),
              previous.attrs[.noteRawHTML] as? Bool != true || previous.attrs[.noteSourcePlaceholder] as? Bool == true,
              attrs[.noteRawHTML] as? Bool != true || attrs[.noteSourcePlaceholder] as? Bool == true
        else { return 0 }
        switch (previous.attrs[.noteBlockKind] as? BlockKind ?? .plain, attrs[.noteBlockKind] as? BlockKind ?? .plain) {
        case (.listItem, .listItem), (.blockquote, .blockquote): return 0
        default: return blank - 1
        }
    }

    /// The text that separates two adjacent blocks (W40.fix-notes-editor-lines): only two paragraphs of text (or of one quote) are a blank line apart. A
    /// heading, list, quote or code block is one newline from what borders it, which is what a Return typed
    /// there makes: Markdown writes those boundaries the same with or without a blank line, so a blank line
    /// shown there came back after every Backspace that deleted it. An HTML block is one newline from what follows
    /// it too (W49.notes-lines-after-html; `style` checks it, as Apple marks it on the run, not in the intent): the
    /// blank line that ends it in the file showed as an empty line, so one Return typed after it came back as two.
    private static func blockSeparator(from previous: PresentationIntent?,
                                       to next: PresentationIntent?) -> String {
        let a = previous.map(blockKind(from:)) ?? .plain
        let b = next.map(blockKind(from:)) ?? .plain
        switch (a, b) {
        case (.plain, .plain), (.blockquote, .blockquote): return "\n\n"
        default: return "\n"
        }
    }

    /// Block-level attributes only. The separator belongs to the block it FOLLOWS (so it serializes
    /// as that paragraph's trailing newline), but it must not inherit that block's last INLINE run:
    /// a `\n\n` carrying `.link`, `.noteInlineCode` or a bold font would be serialized inside the
    /// construct — `"…**bold**"` would come back as `"**bold\n\n**"`.
    static func separatorAttributes(after attrs: [NSAttributedString.Key: Any],
                                            bodyFont: NSFont) -> [NSAttributedString.Key: Any] {
        var separatorAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: NSColor.textColor,
            .noteBlockSeparator: true
        ]
        separatorAttrs[.noteBlockKind] = attrs[.noteBlockKind]
        if let paragraphStyle = attrs[.paragraphStyle] { separatorAttrs[.paragraphStyle] = paragraphStyle }
        return separatorAttrs
    }

    /// A list item's paragraph style. Its text starts one marker width in per level, and the marker
    /// (`ListMarkers`, drawn by `EditorTextView`) sits in the space before it (W40.fix-notes-editor-lines: no
    /// marker was drawn at all, so a list showed only a 4-point indent).
    static func listParagraphStyle(depth: Int) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        let indent = CGFloat(depth + 1) * ListMarkers.levelWidth
        ps.headIndent = indent
        ps.firstLineHeadIndent = indent
        return ps
    }

    private static func buildAttributes(
        run: AttributedString.Runs.Run,
        fontSize: CGFloat,
        bodyFont: NSFont
    ) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.textColor
        ]

        // Determine block kind from presentationIntent
        let kind: BlockKind
        if let intent = run.presentationIntent {
            kind = blockKind(from: intent)
        } else {
            kind = .plain
        }
        attrs[.noteBlockKind] = kind

        // Apply block-level visuals and determine base font
        var font = bodyFont
        switch kind {
        case .heading(let level):
            let sizes: [CGFloat] = [0, 28, 24, 20, 17, 15, 14]
            let size = level >= 1 && level <= 6 ? sizes[level] : fontSize
            font = NSFont.boldSystemFont(ofSize: size)

        case .blockquote:
            attrs[.foregroundColor] = NSColor.secondaryLabelColor
            let ps = NSMutableParagraphStyle()
            ps.headIndent = 20
            ps.firstLineHeadIndent = 20
            attrs[.paragraphStyle] = ps

        case .codeBlock:
            font = NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
            attrs[.backgroundColor] = NSColor.quaternaryLabelColor

        case .listItem(_, let depth, _, _):
            attrs[.paragraphStyle] = listParagraphStyle(depth: depth)

        case .plain:
            break
        }

        // Apply inline styles from inlinePresentationIntent
        if let inlineIntent = run.inlinePresentationIntent {
            if inlineIntent.contains(.stronglyEmphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
            if inlineIntent.contains(.emphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            if inlineIntent.contains(.strikethrough) {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if inlineIntent.contains(.code) {
                font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
                attrs[.noteInlineCode] = true
                attrs[.backgroundColor] = NSColor.quaternaryLabelColor
            }
            if inlineIntent.contains(.lineBreak) {
                attrs[.noteHardLineBreak] = true
            }
            if inlineIntent.contains(.blockHTML) || inlineIntent.contains(.inlineHTML) {
                attrs[.noteRawHTML] = true
            }
            if inlineIntent.contains(.blockHTML) { attrs[.noteBlockHTML] = true }
        }

        attrs[.font] = font

        // Handle links
        if let link = run.link {
            attrs[.link] = link
        }

        return attrs
    }

    // MARK: - Block kind extraction

    private static func blockKind(from intent: PresentationIntent) -> BlockKind {
        for component in intent.components {
            switch component.kind {
            case .header(level: let level):
                return .heading(level)
            case .codeBlock(languageHint: let hint):
                return .codeBlock(hint)
            case .blockQuote:
                return .blockquote
            case .listItem(ordinal: let ordinal):
                let depth = listDepth(intent)
                let ordered = isOrdered(intent)
                return .listItem(ordered: ordered, depth: depth, ordinal: ordinal)
            default:
                continue
            }
        }
        return .plain
    }

    private static func listDepth(_ intent: PresentationIntent) -> Int {
        var depth = 0
        for component in intent.components {
            switch component.kind {
            case .orderedList, .unorderedList:
                depth += 1
            default:
                break
            }
        }
        return max(depth - 1, 0)
    }

    private static func isOrdered(_ intent: PresentationIntent) -> Bool {
        for component in intent.components {
            if case .orderedList = component.kind { return true }
            if case .unorderedList = component.kind { return false }
        }
        return false
    }
}
