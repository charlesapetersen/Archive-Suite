import AppKit
import ArchiveNotesCore

/// Main-actor bridge between Markdown strings and styled `NSAttributedString`.
/// Parsing creates AppKit attributes and attachments, so it runs on the main actor.
///
/// - `parse(markdown:)` — Markdown → styled `NSAttributedString` (read path)
/// - `serialize(_:)` — styled `NSAttributedString` → CommonMark (write path, NET-NEW)
///
/// Round-trip policy (00-overview §6): the supported subset is idempotent —
/// `serialize(parse(md))` == `normalize(md)`, and a second round-trip is a no-op.
/// Unsupported visual styling is dropped on serialize; **text is never dropped**.
///
/// Block headers (`<!-- block: … -->`) are parsed into `BlockHeaderAttachment` chips
/// in styled mode and serialized back verbatim. Raw mode shows them as plain text.
enum MarkdownBridge {

    struct ParseOutcome {
        let attributed: NSAttributedString
        let failed: Bool
    }

    // MARK: - Image regex

    /// Matches `![alt](path)` inline image references in Markdown text. The grammar — pattern,
    /// emitter and label escaping together — belongs to `InlineImageMarkdown`
    /// (W3.notes-thumb-line-duplicates-fu1).
    private static var imagePattern: NSRegularExpression { InlineImageMarkdown.pattern }

    /// Placeholder prefix used to protect image refs from Apple's Markdown parser.
    private static let imageTokenPrefix = "\u{FFFC}IMG:"

    private struct ImageRef {
        let alt: String
        let path: String
        let token: String
    }

    // MARK: - Parse (Markdown → styled NSAttributedString)

    /// Parse a Markdown string into a styled `NSAttributedString` with our custom
    /// `noteBlockKind` / `noteInlineCode` / `noteImageRelPath` / `noteBlockSource`
    /// attributes stamped for the serializer.
    ///
    /// Block headers (`<!-- block: … -->`) become non-editable chip attachments.
    /// If `assetStore` is provided, inline images are loaded as thumbnails; otherwise
    /// they get a missing-asset placeholder (rel-path is always preserved).
    @MainActor
    static func parse(markdown: String, fontSize: CGFloat = 14,
                       assetStore: EditorAssetStore? = nil,
                       onRevealBlock: (@Sendable (SourceAnchor) -> Void)? = nil,
                       onPreviewBlock: ((SourceAnchor, NSView) -> Void)? = nil,
                       onJumpBlock: (@Sendable (SourceAnchor) -> Void)? = nil,
                       passageSummaries: [ItemSummary] = []) -> NSAttributedString {
        parseWithStatus(markdown: markdown, fontSize: fontSize, assetStore: assetStore,
                        onRevealBlock: onRevealBlock, onPreviewBlock: onPreviewBlock,
                        onJumpBlock: onJumpBlock, passageSummaries: passageSummaries).attributed
    }

    /// The raw→styled switch needs the hard-failure bit. Other render paths retain the
    /// longstanding plain-text fallback through `parse(markdown:)`.
    @MainActor
    static func parseWithStatus(markdown: String, fontSize: CGFloat = 14,
                                assetStore: EditorAssetStore? = nil,
                                onRevealBlock: (@Sendable (SourceAnchor) -> Void)? = nil,
                                onPreviewBlock: ((SourceAnchor, NSView) -> Void)? = nil,
                                onJumpBlock: (@Sendable (SourceAnchor) -> Void)? = nil,
                                passageSummaries: [ItemSummary] = []) -> ParseOutcome {
        if markdown.isEmpty {
            return ParseOutcome(attributed: NSAttributedString(string: ""), failed: false)
        }

        // Split into blocks using the storage-layer BlockParser
        let (leadingText, blocks) = BlockParser.parse(markdown)

        // If no block headers, parse the whole thing as a single body
        // `parse` hands back text with its header-line escapes removed (W40.fix-notes-block-marker-in-text).
        if blocks.isEmpty {
            let parsed = parseSingleBodyWithStatus(leadingText ?? markdown, fontSize: fontSize, assetStore: assetStore)
            guard !parsed.failed else { return parsed }
            let text = parsed.attributed as? NSMutableAttributedString
                ?? NSMutableAttributedString(attributedString: parsed.attributed)
            restoreEmptyLines(in: text)
            return ParseOutcome(attributed: text, failed: false)
        }

        let result = NSMutableAttributedString()
        var failed = false

        // Leading text before the first block header
        if let leading = leadingText, !leading.isEmpty {
            let parsed = parseSingleBodyWithStatus(leading, fontSize: fontSize, assetStore: assetStore)
            result.append(parsed.attributed)
            failed = failed || parsed.failed
        }

        // Each block: chip attachment + body
        for block in blocks {
            endLine(of: result, fontSize: fontSize)
            let chipStr = buildChipAttributedString(
                block: block, fontSize: fontSize, onReveal: onRevealBlock,
                onPreview: onPreviewBlock, onJump: onJumpBlock, passageSummaries: passageSummaries
            )
            result.append(chipStr)

            // Parse the block body (the markdown after the header)
            if !block.markdown.isEmpty {
                let bodyParsed = parseSingleBodyWithStatus(
                    block.markdown, fontSize: fontSize, assetStore: assetStore
                )
                result.append(bodyParsed.attributed)
                failed = failed || bodyParsed.failed
            }
        }

        restoreEmptyLines(in: result)
        return ParseOutcome(attributed: result, failed: failed)
    }

    /// W40.fix-notes-chip-inline-layout — end the last line of `text` so the chip appended next begins one.
    /// A parsed body ends without a line break (Apple's parser drops trailing newlines, and the styler writes
    /// separators only BETWEEN blocks), and a chip takes the width left on its line, so a chip after a short
    /// passage or an image line was laid out beside it with its name cut short. The break is a trailing block
    /// separator of the line it ends, which `serializeParagraph` drops, so the saved Markdown is unchanged.
    @MainActor
    private static func endLine(of text: NSMutableAttributedString, fontSize: CGFloat) {
        // The last UTF-16 unit, not `text.string` as a Swift String: this runs once per block, and a note can
        // be a megabyte with hundreds of them. LF and CR are `BlockParser`'s only line terminators.
        guard text.length > 0 else { return }
        let last = (text.string as NSString).character(at: text.length - 1)
        guard last != 0x0A, last != 0x0D else { return }
        let previous = text.attributes(at: text.length - 1, effectiveRange: nil)
        var attributes = MarkdownStyler.separatorAttributes(after: previous, bodyFont: NSFont.systemFont(ofSize: fontSize))
        attributes[.noteChipLineEnd] = true
        text.append(NSAttributedString(string: "\n", attributes: attributes))
    }

    @MainActor
    static let sourceChipParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 6
        style.paragraphSpacing = 6
        return style.copy() as! NSParagraphStyle
    }()

    /// Build an `NSAttributedString` containing a single chip attachment character
    /// for a block header.
    @MainActor
    private static func buildChipAttributedString(
        block: Block, fontSize: CGFloat,
        onReveal: (@Sendable (SourceAnchor) -> Void)?,
        onPreview: ((SourceAnchor, NSView) -> Void)? = nil,
        onJump: (@Sendable (SourceAnchor) -> Void)? = nil,
        passageSummaries: [ItemSummary] = []
    ) -> NSAttributedString {
        let anchor = block.source ?? SourceAnchor()
        let box = SourceAnchorBox(
            anchor: anchor,
            kind: block.kind,
            unknownHeaderFields: block.unknownHeaderFields,
            headerless: block.headerless
        )
        let attachment = BlockHeaderAttachment(sourceBox: box)
        attachment.onReveal = onReveal
        attachment.onPreview = onPreview
        attachment.onJump = onJump
        // W7-S3: for a note-passage (extract) chip, resolve the source note's CURRENT title/date and
        // whether it still exists, so the chip prefers the live label and greys a removed source.
        if anchor.notePassageTarget != nil, !passageSummaries.isEmpty {
            attachment.passageLiveLabel = NotePassageResolve.chipLabel(anchor: anchor, among: passageSummaries)
            attachment.passageSourceMissing = NotePassageResolve.isSourceMissing(anchor: anchor, among: passageSummaries)
        }

        let attachStr = NSMutableAttributedString(attachment: attachment)
        let range = NSRange(location: 0, length: attachStr.length)
        attachStr.addAttribute(.noteBlockSource, value: box, range: range)
        // Stamp plain block kind so serializer doesn't try to interpret chip as formatted text
        attachStr.addAttribute(.noteBlockKind, value: BlockKind.plain, range: range)
        attachStr.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize), range: range)

        // Add newline after chip so body text starts on the next line
        let newline = NSAttributedString(string: "\n", attributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.textColor,
            .noteBlockKind: BlockKind.plain
        ])
        attachStr.append(newline)
        if block.kind != .freeform {
            // Cover the whole paragraph, including its existing newline. The spacing is display only.
            attachStr.addAttribute(.paragraphStyle, value: sourceChipParagraphStyle,
                                   range: NSRange(location: 0, length: attachStr.length))
        }
        return attachStr
    }

    /// Parse a single body segment (no block headers) into styled attributed string.
    @MainActor
    private static func parseSingleBody(_ markdown: String, fontSize: CGFloat = 14,
                                         assetStore: EditorAssetStore? = nil) -> NSAttributedString {
        parseSingleBodyWithStatus(markdown, fontSize: fontSize, assetStore: assetStore).attributed
    }

    @MainActor
    private static func parseSingleBodyWithStatus(_ markdown: String, fontSize: CGFloat = 14,
                                                   assetStore: EditorAssetStore? = nil) -> ParseOutcome {
        if markdown.isEmpty {
            return ParseOutcome(attributed: NSAttributedString(string: ""), failed: false)
        }

        // Protect source-bearing Markdown before doing the usual image extraction. Images in
        // those source blocks are part of the editable Markdown text.
        let extensions = MarkdownSourceExtensions.prepare(markdown)
        let (cleaned, imageRefs) = extractImageReferences(extensions.markdown)

        // Use Apple's CommonMark parser (AttributedString API) for semantic attributes.
        // Source positions are needed to count blank lines past the first (W49.notes-keep-blank-lines) and so Apple
        // keeps adjacent CommonMark HTML blocks as distinct runs rather than coalescing them (W49.notes-html-block-starts).
        let countsBlankLines = hasTwoBlankLines(cleaned)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible,
            appliesSourcePositionAttributes: countsBlankLines || cleaned.contains("<")
        )

        func rawFallback() -> ParseOutcome {
            return ParseOutcome(attributed: NSAttributedString(string: markdown, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize),
                .foregroundColor: NSColor.textColor,
                .noteBlockKind: BlockKind.plain,
                .noteVerbatimMarkdown: true
            ]), failed: true)
        }
        guard let semantic = try? AttributedString(markdown: cleaned, options: options) else { return rawFallback() }

        let styled = MarkdownStyler.style(semantic, fontSize: fontSize,
                                          sourceLines: countsBlankLines ? cleaned.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) : nil,
                                          extensions: extensions.hasReplacements ? extensions : nil)

        if !imageRefs.isEmpty {
            restoreImageAttachments(in: styled, refs: imageRefs, assetStore: assetStore)
        }
        guard extensions.restoreSource(in: styled, fontSize: fontSize) else { return rawFallback() }

        return ParseOutcome(attributed: styled, failed: false)
    }

    /// Whether `markdown` has two blank lines in a row anywhere (lines of spaces and tabs count as blank).
    private static func hasTwoBlankLines(_ markdown: String) -> Bool {
        var newlines = 0
        for unit in markdown.utf8 {
            switch unit {
            case 0x0A:
                newlines += 1
                if newlines == 3 { return true }
            case 0x20, 0x09, 0x0D: continue
            default: newlines = 0
            }
        }
        return false
    }

    /// The `&nbsp;` marker for an empty line, the U+00A0 Apple's parser reads it as.
    static let emptyLineMarker = "&nbsp;"

    /// W49.notes-keep-blank-lines — turn each line that is `&nbsp;` alone back into the empty line it was written
    /// for. Markdown has no empty paragraph or empty list item (`- ` alone is no item), so the serializer writes an
    /// empty line beside a block, or an empty item, as `&nbsp;`, which reads back as a U+00A0 line. That character
    /// is deleted, and the newline after it is the line. An empty item at the very end has no newline after it: its
    /// kind goes on the newline before it, as `.noteNextLineKind`. A U+00A0 the operator typed alone on a line goes
    /// the same way; it showed nothing. One in code, inline code or raw HTML is text and stays. At the end of the
    /// text it is deleted and the newlines before it are the lines; before a chip, the newline `endLine` adds after
    /// it is the line (W49.notes-keep-trailing-lines). A quote's empty last lines are written the same way.
    @MainActor
    private static func restoreEmptyLines(in text: NSMutableAttributedString) {
        let string = text.string as NSString
        var location = string.length
        func isNewline(_ i: Int) -> Bool { let c = string.character(at: i); return c == 0x0A || c == 0x0D }
        while location > 0 {
            let found = string.range(of: "\u{00A0}", options: .backwards, range: NSRange(location: 0, length: location))
            guard found.location != NSNotFound else { return }
            let i = found.location
            location = i
            guard i == 0 || isNewline(i - 1) else { continue }
            let attrs = text.attributes(at: i, effectiveRange: nil)
            guard attrs[.noteInlineCode] as? Bool != true, attrs[.noteRawHTML] as? Bool != true,
                  attrs[.noteVerbatimMarkdown] as? Bool != true else { continue }
            let kind = attrs[.noteBlockKind] as? BlockKind ?? .plain
            switch kind {
            case .plain, .listItem, .blockquote: break   // a quote's empty last lines (W49.notes-keep-trailing-lines)
            default: continue
            }
            if i + 1 < text.length {
                guard isNewline(i + 1) else { continue }
                text.deleteCharacters(in: NSRange(location: i, length: 1))
            } else if i > 0 {
                text.deleteCharacters(in: NSRange(location: i, length: 1))
                if case .listItem = kind {
                    text.addAttribute(.noteNextLineKind, value: kind, range: NSRange(location: i - 1, length: 1))
                }
            }
        }
    }

    // MARK: - Insert block (seam for W4)

    /// Insert a source block at the given location in the text storage.
    /// Returns the attributed string to insert (chip + newline, plus the thumbnail line when the
    /// anchor carries one).
    ///
    /// W3.notes-thumb-line-duplicates — this is the ONE place a block's `![display](thumb)` line is
    /// authored. `serializeBlockHeader` no longer emits it (it did so on every save, over a body that
    /// already held the same line), so a pasted thumbnail that is not written into the body here would
    /// have no rendered form at all: the chip draws the label and its buttons, never the image
    /// (`BlockHeaderChipView.setupSubviews`), and `thumb:` is a header field nothing renders. Built
    /// through `parseSingleBody` on purpose, so an inserted thumbnail is the same attachment the reload
    /// path produces — same containment check, same cache key — rather than a second construction of
    /// one that could drift.
    @MainActor
    static func buildInsertableBlock(
        kind: Block.Kind = .readerPage,
        anchor: SourceAnchor,
        unknownHeaderFields: [(String, String)] = [],
        fontSize: CGFloat = 14,
        assetStore: EditorAssetStore? = nil,
        onReveal: (@Sendable (SourceAnchor) -> Void)? = nil,
        onPreview: ((SourceAnchor, NSView) -> Void)? = nil,
        onJump: (@Sendable (SourceAnchor) -> Void)? = nil,
        passageSummaries: [ItemSummary] = []
    ) -> NSAttributedString {
        let safeAnchor = BlockParser.sanitizedHeaderSource(anchor)
        let block = Block(
            kind: kind, source: safeAnchor, markdown: "",
            unknownHeaderFields: unknownHeaderFields
        )
        let chip = buildChipAttributedString(
            block: block, fontSize: fontSize, onReveal: onReveal,
            onPreview: onPreview, onJump: onJump, passageSummaries: passageSummaries
        )
        guard let thumb = safeAnchor.thumbRef, !thumb.isEmpty else { return chip }

        let combined = NSMutableAttributedString(attributedString: chip)
        combined.append(parseSingleBody(
            InlineImageMarkdown.emit(alt: safeAnchor.display ?? "", path: thumb),
            fontSize: fontSize, assetStore: assetStore
        ))
        return combined
    }

    // MARK: - Image extraction (pre-parse)

    /// Replace `![alt](path)` with unique placeholder tokens, returning the cleaned
    /// text and an ordered list of image references.
    private static func extractImageReferences(_ markdown: String) -> (String, [ImageRef]) {
        let nsString = markdown as NSString
        let matches = imagePattern.matches(in: markdown,
                                           range: NSRange(location: 0, length: nsString.length))
        if matches.isEmpty { return (markdown, []) }

        var refs: [ImageRef] = []
        var result = ""
        var lastEnd = 0

        for match in matches {
            let fullRange = match.range
            let alt = InlineImageMarkdown.unescapeAlt(nsString.substring(with: match.range(at: 1)))
            let path = InlineImageMarkdown.decodeDestination(nsString.substring(with: match.range(at: 2)))
            let token = "\(imageTokenPrefix)\(refs.count)\u{FFFC}"
            refs.append(ImageRef(alt: alt, path: path, token: token))

            result += nsString.substring(with: NSRange(location: lastEnd,
                                                        length: fullRange.location - lastEnd))
            result += token
            lastEnd = fullRange.location + fullRange.length
        }

        if lastEnd < nsString.length {
            result += nsString.substring(from: lastEnd)
        }

        return (result, refs)
    }

    /// Replace placeholder tokens in the styled result with actual image attachments.
    @MainActor
    private static func restoreImageAttachments(in styled: NSMutableAttributedString,
                                                 refs: [ImageRef],
                                                 assetStore: EditorAssetStore?) {
        // Process in reverse so ranges stay valid
        for ref in refs.reversed() {
            let tokenRange = (styled.string as NSString).range(of: ref.token)
            guard tokenRange.location != NSNotFound else { continue }

            // W23.m3 — the reference is untrusted input, so the store's containment verdict decides
            // whether any bytes are read at all. A refused reference renders as a distinct "Blocked"
            // placeholder (never another item's image), with the rel-path preserved either way.
            let resolution = assetStore?.resolve(ref.path) ?? .missing
            let thumbnail: NSImage? = switch resolution {
            case .resolved(let url):
                // W23.m11 — the thumbnail is cached under the resolved canonical URL, never under
                // `ref.path`. Two notes each owning a different `assets/x.png` is ordinary, and the
                // cache is app-wide, so a reference-shaped key served note A's image to note B.
                InlineImageAttachment.loadThumbnail(from: url)
            case .missing, .outOfBounds:
                nil
            }

            let attachment = InlineImageAttachment(
                relativePath: ref.path, altText: ref.alt, thumbnail: thumbnail,
                placeholder: resolution == .outOfBounds ? .outOfBounds : .missing
            )
            let attachStr = NSMutableAttributedString(attachment: attachment)
            attachStr.addAttribute(.noteImageRelPath, value: ref.path,
                                   range: NSRange(location: 0, length: attachStr.length))

            // Keep the token's paragraph layout even if the image is the item's only character.
            let tokenAttributes = styled.attributes(at: tokenRange.location, effectiveRange: nil)
            for key in [NSAttributedString.Key.noteBlockKind, .paragraphStyle] {
                if let value = tokenAttributes[key] {
                    attachStr.addAttribute(key, value: value, range: NSRange(location: 0, length: attachStr.length))
                }
            }

            styled.replaceCharacters(in: tokenRange, with: attachStr)
        }
    }

    // MARK: - Serialize (styled NSAttributedString → CommonMark)

    /// Serialize a styled `NSAttributedString` (with our custom attributes) back to CommonMark.
    /// Text is never dropped; only unmodeled visual styling is lost.
    ///
    /// Block-header chip characters (`noteBlockSource` attr) are serialized as
    /// `<!-- block: kind ... -->` headers — each emitted at the
    /// start of a line, the only form `BlockParser.parse` will read back as a header. The CR residual
    /// this used to carry is CLOSED: `BlockParser`'s line-start test compares unicode SCALARS now, so a
    /// body ending in CR or CRLF already begins a line and nothing is appended to it
    /// (`W3.notes-cr-line-start`).
    @MainActor
    static func serialize(_ attributed: NSAttributedString) -> String {
        if attributed.length == 0 { return "" }

        // Walk the attributed string, splitting on chip boundaries
        var result = ""
        var i = 0
        let fullLen = attributed.length
        var afterHeaderlessChip = false

        while i < fullLen {
            // Check for a block-header chip at this position
            if let box = attributed.attribute(.noteBlockSource, at: i,
                                              effectiveRange: nil) as? SourceAnchorBox {
                afterHeaderlessChip = box.headerless
                // W3.notes-chip-header-needs-a-line-break — a header must BEGIN A LINE. `BlockParser
                // .parse` only recognises `<!-- block:` at a line start (`BlockParser.swift:56-58`),
                // and `serializeBodySegment` joins paragraphs with `\n` without a trailing one — so
                // every body butts straight up against the next header, and on reload the two blocks
                // merge into one with the second chip degraded to literal text. That silently strips
                // a pasted passage's provenance anchor. `BlockParser.serialize` guards exactly this on
                // the storage side; this is the editor side of the same rule — so it asks the same
                // authority what ends a line (`hasSuffix("\n")` is false for a CRLF-terminated body,
                // which appended a blank line on every save: `W3.notes-cr-line-start`).
                if !result.isEmpty, !BlockParser.endsWithLineTerminator(result) { result += "\n" }

                // Emit the block header
                result += serializeBlockHeader(box)
                i += 1 // skip the chip attachment character

                // Skip the newline after chip if present
                if i < fullLen, (attributed.string as NSString).character(at: i) == 0x0A { // '\n'
                    i += 1
                }
                continue
            }

            // Find the extent of non-chip content
            var end = i + 1
            while end < fullLen {
                if attributed.attribute(.noteBlockSource, at: end,
                                        effectiveRange: nil) is SourceAnchorBox {
                    break
                }
                end += 1
            }

            // Serialize this body segment
            let bodyRange = NSRange(location: i, length: end - i)
            let bodyStr = serializeBodySegment(attributed, range: bodyRange, afterHeaderlessChip: afterHeaderlessChip)
            // W40.fix-notes-block-marker-in-text — a typed line that reads as a header is text, so it is
            // written escaped, as `BlockParser.serialize` writes it, or the save would split the block there.
            if afterHeaderlessChip {
                result += BlockParser.serializeHeaderlessBody(bodyStr)
            } else {
                let midLine = !result.isEmpty && !BlockParser.endsWithLineTerminator(result)
                result += BlockParser.escapingHeaderLines(bodyStr, skippingFirstLine: midLine)
            }
            afterHeaderlessChip = false
            i = end
        }

        return result
    }

    /// Serialize a `SourceAnchorBox` back to the `<!-- block: ... -->` header format.
    ///
    /// W3.notes-thumb-line-duplicates — the thumbnail leaves here as the `thumb:` FIELD only. This used
    /// to *also* emit `![display](thumb)` from `box.thumbRef`, while the same line was already sitting
    /// in the block BODY: `BlockParser.parseSegment` leaves it there and `parse` renders it as the
    /// inline image the operator actually sees. So every save wrote it twice, the extra copy came back
    /// as body on the next load, and the note grew one line per autosave without bound. The line now
    /// has exactly one home — the body — authored once by `buildInsertableBlock` and carried from then
    /// on by `serializeBodySegment`. Deleting the image in the editor now sticks, too; it used to
    /// reappear on the next save.
    private static func serializeBlockHeader(_ box: SourceAnchorBox) -> String {
        // The degraded block's body supplies its own opener. Serialize them together once we have
        // the body, since a typed closer can make that visible opener look like a source header.
        if box.headerless { return "" }
        let block = Block(
            kind: box.kind,
            source: box.anchor,
            markdown: "",
            unknownHeaderFields: box.unknownHeaderFields
        )
        // Reuse BlockParser.serialize for the header — markdown is "", so it emits the header alone
        // with no trailing content.
        return BlockParser.serialize(leadingText: nil, blocks: [block])
    }

    /// Serialize a body segment (no chips) using the existing paragraph/inline logic.
    private static func serializeBodySegment(_ attributed: NSAttributedString, range: NSRange,
                                             afterHeaderlessChip: Bool) -> String {
        let body = attributed.attributedSubstring(from: range)
        if body.length == 0 { return "" }
        let sub = afterHeaderlessChip ? preservingClosedHeaderlessComment(in: body) : body

        var paragraphs = collectParagraphs(sub)
        // W49.notes-keep-blank-lines — an empty list item on the last line, kept on the newline before it, is one
        // more paragraph with no text.
        if NSMaxRange(range) == attributed.length,
           let kind = attributed.attribute(.noteNextLineKind, at: attributed.length - 1, effectiveRange: nil) as? BlockKind,
           case .listItem = kind, [0x0A, 0x0D].contains((attributed.string as NSString).character(at: attributed.length - 1)) {
            paragraphs.append(Para(range: NSRange(location: sub.length, length: 0), kind: kind))
        }
        var lines: [String] = []
        var listState: [Int: (ordered: Bool, ordinal: Int)] = [:]
        var previousKind: BlockKind?

        for (index, para) in paragraphs.enumerated() {
            var kind = para.kind
            if case .listItem(let ordered, let depth, let ordinal, let checked) = kind {
                // Nested lists have independent numbering. Returning to a parent drops deeper state;
                // changing marker type starts a new list at that level. Preserve the first ordinal.
                listState = listState.filter { $0.key <= depth }
                let previous = listState[depth]
                let next = ordered && previous?.ordered == true ? (previous!.ordinal + 1) : ordinal
                listState[depth] = (ordered, next)
                kind = .listItem(ordered: ordered, depth: depth, ordinal: next, checked: checked)
            } else {
                listState.removeAll()
            }
            // W49.notes-keep-trailing-lines — a segment ends at a chip or at the end of the note. Before a chip its
            // last block is followed, as by another block: the chip's header is what comes next in the file.
            let isLast = index == paragraphs.count - 1
            let line = serializeParagraph(sub, range: para.range, kind: kind,
                                          followed: !isLast || NSMaxRange(range) < attributed.length,
                                          endsNote: isLast && NSMaxRange(range) == attributed.length)
            // W40.fix-notes-editor-lines — two blocks of different kinds are written a blank line apart, as the
            // Styler reads them, whatever newlines sit between them in the editor (it shows them one newline
            // apart). A list item or a quote followed directly by text would otherwise take that text in as a
            // lazy continuation line. List items stay tight.
            if let previous = previousKind, let last = lines.indices.last, !lines[last].hasSuffix("\n"),
               Self.blankLineBetween(previous, kind) {
                lines[last] += "\n"
            }
            previousKind = kind
            lines.append(line)
            if let separator = trailingSeparatorRange(sub, in: para.range), separator.length > 1 {
                listState.removeAll()
            }
        }

        return lines.joined(separator: "\n")
    }

    /// A typed closer makes the preceding lines part of a visible Markdown HTML comment on reopen.
    /// Serialize those lines as raw text now so paragraph escapes do not appear as extra characters.
    private static func preservingClosedHeaderlessComment(in body: NSAttributedString) -> NSAttributedString {
        let text = body.string
        guard let closer = BlockParser.headerlessCloser(in: text) else { return body }
        let lineEnd = text[closer.upperBound...].firstIndex(where: BlockParser.isLineBreak) ?? text.endIndex
        let comment = NSRange(text.startIndex..<lineEnd, in: text)
        let raw = NSMutableAttributedString(attributedString: body)
        raw.addAttributes([.noteRawHTML: true, .noteBlockHTML: true, .noteBlockKind: BlockKind.plain], range: comment)
        raw.removeAttribute(.noteHardLineBreak, range: comment)
        return raw
    }

    /// Whether a blank line goes between a block of kind `a` and the next, of kind `b`: always, except between
    /// list items (and between two runs of one kind, which `collectParagraphs` cut from one).
    static func blankLineBetween(_ a: BlockKind, _ b: BlockKind) -> Bool {
        switch (a, b) {
        case (.listItem, .listItem): return false
        default: return !sameBlockFamily(a, b)
        }
    }

    private static func sameBlockFamily(_ a: BlockKind, _ b: BlockKind) -> Bool {
        switch (a, b) {
        case (.plain, .plain), (.blockquote, .blockquote), (.codeBlock, .codeBlock), (.heading, .heading): return true
        default: return false
        }
    }

    /// A paragraph as determined by noteBlockKind attribute spans.
    private struct Para {
        let range: NSRange
        let kind: BlockKind
    }

    /// Collect contiguous runs that share the same noteBlockKind identity.
    /// Each list item with a different ordinal is a separate paragraph.
    private static func collectParagraphs(_ attributed: NSAttributedString) -> [Para] {
        var result: [Para] = []
        let fullRange = NSRange(location: 0, length: attributed.length)

        attributed.enumerateAttribute(.noteBlockKind, in: fullRange) { value, range, _ in
            let kind = (value as? BlockKind) ?? .plain
            if case .heading = kind {
                // W40.fix-notes-editor-lines — a heading is one line. Two headings of one level next to each other
                // (read from the file, or one split with Return) share a kind and arrive here as one run, which
                // was written as one heading with the second line as text below it.
                let text = attributed.string as NSString
                func endsHeading(at i: Int) -> Bool {
                    [0x0A, 0x0D].contains(text.character(at: i))
                        && attributed.attribute(.noteHTMLLineBreak, at: i, effectiveRange: nil) == nil
                }
                var start = range.location
                var i = range.location
                while i < NSMaxRange(range) {
                    let boundary = endsHeading(at: i)
                    i += 1
                    guard boundary else { continue }
                    // A run of newlines stays with the line it ends.
                    while i < NSMaxRange(range), endsHeading(at: i) { i += 1 }
                    if i < NSMaxRange(range) {
                        result.append(Para(range: NSRange(location: start, length: i - start), kind: kind))
                        start = i
                    }
                }
                result.append(Para(range: NSRange(location: start, length: NSMaxRange(range) - start), kind: kind))
                return
            }
            guard case .listItem = kind else {
                result.append(Para(range: range, kind: kind))
                return
            }
            // W40.fix-notes-return-list-quote — `EditorTextView.insertNewline` gives every new unordered item
            // ordinal 1, so typed items share one kind and arrive here as one run. Each typed line break in a
            // list item starts the next item, so the run is cut after each one (the newline stays with the
            // item it ends, which `serializeParagraph` drops). A separator inside one item's run is read from
            // the file and is the item's second paragraph (the Styler writes one newline between paragraphs
            // of a list), not a new item, so it is left as it was.
            let text = attributed.string as NSString
            var start = range.location
            var i = range.location
            while i < NSMaxRange(range) {
                let ch = text.character(at: i)
                guard ch == 0x0A || ch == 0x0D else { i += 1; continue }
                let width = ch == 0x0D && i + 1 < NSMaxRange(range) && text.character(at: i + 1) == 0x0A ? 2 : 1
                i += width
                // W49.notes-keep-blank-lines — a newline alone is an empty item, kept: a second paragraph of an item
                // has text, so even a separator ends one there.
                let empty = i - width == start
                let isSeparator = attributed.attribute(.noteBlockSeparator, at: i - width, effectiveRange: nil) as? Bool == true
                if (!isSeparator && isTypedLineBreak(attributed, at: i - width, in: range)) || (isSeparator && empty) {
                    result.append(Para(range: NSRange(location: start, length: i - start), kind: kind))
                    start = i
                }
            }
            if start < NSMaxRange(range) {
                result.append(Para(range: NSRange(location: start, length: NSMaxRange(range) - start), kind: kind))
            }
        }

        return result
    }

    // MARK: - Paragraph serialization

    /// `followed`: another block of this text comes after this one, so a newline ending it is the boundary to that
    /// block rather than an empty line (a chip's header after it counts). `endsNote`: nothing comes after it, so every
    /// newline ending it is an empty line.
    private static func serializeParagraph(_ storage: NSAttributedString,
                                           range: NSRange,
                                           kind: BlockKind,
                                           followed: Bool,
                                           endsNote: Bool = false) -> String {
        // W3.notes-editor-blankline-collapse — a block separator at the END of this paragraph is
        // not part of its text: it separates this block from the next, and `serializeBodySegment`'s
        // join already writes one of its newlines. Emitting the rest AFTER the decorated construct
        // is what keeps a code fence closed (inside `trimmed` it would land between the last code
        // line and the closing ```) and a heading's `#` on a line of its own.
        // A separator in the MIDDLE of a paragraph is a different thing — two same-kind blocks that
        // `collectParagraphs` merged, which is the common two-plain-paragraphs case — and it
        // serializes verbatim through `serializeInlineRuns`. That IS the blank line.
        var contentRange = range
        var separatorSuffix = ""
        if let separator = trailingSeparatorRange(storage, in: range) {
            contentRange = NSRange(location: range.location, length: separator.location - range.location)
            separatorSuffix = String((storage.string as NSString).substring(with: separator).dropFirst())
        }

        if case .plain = kind {
            let plain = plainLines(storage, range: contentRange)
            // W49.notes-keep-blank-lines — the empty lines after the text, before the next block, which the Styler
            // reads as one newline whatever the file holds. All the newlines left after a one-newline separator are
            // such lines; with no separator, the last newline is the boundary. They are written as breaks ending in
            // an `&nbsp;` line, which `restoreEmptyLines` reads back as empty. A paragraph with no text at all is that
            // line. Before a chip the same holds (W49.notes-keep-trailing-lines): the one-newline separator there is
            // `endLine`'s, which the reopen puts back after the marker.
            // At the end of the note nothing follows, so every newline after the text is an empty line, a separator
            // left there by a deleted block too; the marker on the last line is deleted on reading
            // (`restoreEmptyLines`), which leaves those newlines.
            let oneNewlineSeparator = separatorSuffix.isEmpty && contentRange.length < range.length
            // The text after an image's line opens with that boundary (`leading`), written before it as always
            // (W49 review: a chip's text opens with its thumbnail line, and the guard here dropped its Returns).
            // After an HTML block the first of those newlines is the blank line that ends it (W49.notes-lines-after-html).
            if endsNote, !plain.endsInOpenHTML {
                let empty = plain.trailingBreaks + (range.length - contentRange.length)
                if empty > 0 {
                    return plain.leading + plain.lines + emptyLines(empty, afterBlockHTML: plain.endsInBlockHTML) + emptyLineMarker
                }
            }
            // An empty line read back after an HTML block is an `&nbsp;` paragraph of its own, which leaves only its
            // separator beside the block's: the newlines past the first are those empty lines.
            if followed, plain.endsInBlockHTML, separatorSuffix.isStackedAfterHTMLBlock {
                let empty = plain.trailingBreaks + separatorSuffix.count
                return plain.leading + plain.lines + emptyLines(empty, afterBlockHTML: true) + emptyLineMarker
            }
            if followed, !plain.endsInOpenHTML, separatorSuffix.isEmpty {
                let empty = oneNewlineSeparator ? plain.trailingBreaks : plain.trailingBreaks - 1
                if plain.lines.isEmpty, plain.leading.isEmpty, empty >= 0 {
                    return String(repeating: "\\\n", count: empty) + emptyLineMarker
                }
                if empty > 0 {
                    return plain.leading + plain.lines + emptyLines(empty, afterBlockHTML: plain.endsInBlockHTML) + emptyLineMarker
                }
            }
            return plain.leading + plain.lines + separatorSuffix
        }
        // W40.fix-notes-return-list-quote — a quote's paragraphs, typed or read from the file, are cut the
        // same way and every line is marked: an unmarked line after `> q` is a lazy continuation that reads
        // back as `q r`, and one after a blank line leaves the quote.
        if case .blockquote = kind {
            let plain = plainLines(storage, range: contentRange)
            let leading = plain.leading
            var lines = plain.lines
            guard !lines.isEmpty else { return "\(leading)> \(separatorSuffix)" }
            // W49.notes-keep-trailing-lines — the empty quote lines after its text are kept as text's are, as breaks
            // ending in an `&nbsp;` quote line, counted the same way.
            let oneNewlineSeparator = separatorSuffix.isEmpty && contentRange.length < range.length
            let empty = plain.endsInOpenHTML ? 0
                : endsNote ? plain.trailingBreaks + (range.length - contentRange.length)
                : followed && plain.endsInBlockHTML && separatorSuffix.isStackedAfterHTMLBlock   // as text's, above
                    ? plain.trailingBreaks + separatorSuffix.count
                : followed && separatorSuffix.isEmpty ? (oneNewlineSeparator ? plain.trailingBreaks : plain.trailingBreaks - 1)
                : 0
            if empty > 0 {
                lines += emptyLines(empty, afterBlockHTML: plain.endsInBlockHTML) + emptyLineMarker
                separatorSuffix = ""
            }
            let quoted = lines.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }
            return leading + quoted.joined(separator: "\n") + separatorSuffix
        }

        // Get the inline-serialized content for this paragraph
        let inlineContent = serializeInlineRuns(storage, range: contentRange)
        // Strip trailing newline if present (CRLF is one Character)
        let trimmed = ["\n", "\r\n", "\r"].contains(inlineContent.last)
            ? String(inlineContent.dropLast())
            : inlineContent

        switch kind {
        case .heading(let level):
            let prefix = String(repeating: "#", count: min(level, 6))
            return "\(prefix) \(trimmed)\(separatorSuffix)"

        case .blockquote:
            return "> \(trimmed)\(separatorSuffix)"   // written above

        case .codeBlock(let hint):
            let language = hint ?? ""
            // CommonMark forbids backticks in a backtick fence's info string. Leave a space after
            // a tilde fence so a language starting with a tilde cannot extend the opening fence.
            let marker: Unicode.Scalar = language.unicodeScalars.contains("`") ? "~" : "`"
            let info = marker == "~" ? " \(language)" : language
            // A closing fence can be as long as the opening one or longer. Make the fence longer
            // than any run of its marker in the code, including indented fence lines.
            var runLength = 0
            var longestRun = 0
            for scalar in trimmed.unicodeScalars {
                if scalar == marker {
                    runLength += 1
                    longestRun = max(longestRun, runLength)
                } else {
                    runLength = 0
                }
            }
            let fence = String(repeating: String(marker), count: max(3, longestRun + 1))
            return "\(fence)\(info)\n\(trimmed)\n\(fence)\(separatorSuffix)"

        case .listItem(let ordered, let depth, let ordinal, let checked):
            let indent = String(repeating: "    ", count: depth)
            let bullet = ordered ? "\(ordinal). " : "- "
            let checkbox = checked.map { $0 ? "[x] " : "[ ] " } ?? ""
            // An empty item is `&nbsp;`: `- ` alone is no item (W49.notes-keep-blank-lines).
            let content = trimmed.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\u{00A0}" }) ? emptyLineMarker
                : preservedSource(storage, range: contentRange) == nil ? escapingBlockStart(trimmed) : trimmed
            return "\(indent)\(bullet)\(checkbox)\(content)\(separatorSuffix)"

        case .plain:
            return trimmed + separatorSuffix
        }
    }

    /// W40.fix-notes-return-paragraph — plain text, with each Return the operator typed written as a
    /// paragraph break. A typed paragraph inherits `.plain` from the one above it, so `collectParagraphs`
    /// hands both over as one run, and a bare `\n` between them is a CommonMark soft break: on reopen the
    /// two read back as one paragraph. So the text is cut at every newline that is neither a Styler
    /// separator (those serialize verbatim, and already are the blank line) nor a hard break read from the
    /// file, and the pieces are joined by a blank line. Each piece goes through `serializeInlineRuns` on its
    /// own, so bold or a link spanning a Return closes before the break instead of enclosing it. Empty
    /// pieces (Returns in a row, or one ending the run, which the join to the next block already ends) are
    /// dropped: Markdown has no form for an empty paragraph.
    /// Two newlines read from the file are not typed ones either: those inside raw HTML (a headerless chip's
    /// unclosed opener is one), which a blank line would end. One separator IS cut: the single newline
    /// `endLine` puts before a chip, once text typed after it has made it the middle of the run.
    /// W40.fix-notes-return-list-quote — a block separator in the middle of the run (two paragraphs of one
    /// kind) is cut as well, so that every piece is a paragraph start, and each piece's start is escaped: a
    /// typed line beginning with four spaces, `2. ` or `---` would otherwise open a code block, list or rule.
    /// A separator BEGINNING the run is the one after a block with no kind (an inline image's line) and comes
    /// back as `leading`, verbatim: it is that boundary, and cutting it would join the two. (A one-newline
    /// separator there is `endLine`'s before a chip, cut as before.)
    ///
    /// W40.fix-notes-editor-lines — the text is written so that it reopens with the lines the operator saw.
    /// Cutting it at every newline and joining the pieces with one blank line wrote one Return as a blank line
    /// and three as one, so after a reselect a typed blank line was gone and a deleted one came back. Now each
    /// run of newlines between two lines of text is written by its count: one is a hard break (`\` at the end
    /// of the line), two a paragraph break, and each one past two a hard break opening the next paragraph,
    /// which reads back as one more empty line (the Styler's separator, then the breaks). A run at the start
    /// that holds a typed newline (extra blank lines after a heading or a list) is written as breaks opening
    /// the paragraph; a run at the end is the boundary to what follows, which `serializeBodySegment` writes.
    /// The newline `endLine` puts before a chip counts as two: it ended a block.
    /// `trailingBreaks` is the count of newlines after the last line of text (or, with no text, of typed ones), and
    /// `endsInBlockHTML` whether that text ends in an HTML block a blank line ends, `endsInOpenHTML` in one it does not.
    /// W49.notes-lines-after-html — only an HTML block keeps a line break after it as its own text; after HTML inside a
    /// paragraph (`a <b>x</b>`) the lines are written as after any text. After the block, the newlines that follow are
    /// written as a paragraph break (the blank line that ends the block, read back as one newline) and a hard break for
    /// each one more.
    private static func plainLines(_ storage: NSAttributedString,
                                   range: NSRange) -> (leading: String, lines: String, trailingBreaks: Int, endsInBlockHTML: Bool,
                                                            endsInOpenHTML: Bool) {
        let text = storage.string as NSString
        let end = range.location + range.length
        // The width of the newline at `k` (CRLF is one), or 0 for any other character. Raw HTML's newlines are
        // the file's own and stay inside the text.
        func newlineWidth(_ k: Int) -> Int {
            let c = text.character(at: k)
            guard c == 0x0A || c == 0x0D,
                  storage.attribute(.noteRawHTML, at: k, effectiveRange: nil) as? Bool != true,
                  storage.attribute(.noteHTMLLineBreak, at: k, effectiveRange: nil) == nil,
                  storage.attribute(.noteVerbatimMarkdown, at: k, effectiveRange: nil) as? Bool != true else { return 0 }
            return c == 0x0D && k + 1 < end && text.character(at: k + 1) == 0x0A ? 2 : 1
        }
        var leading = ""
        var lines = ""
        var breaks = 0          // newlines since the last line of text
        var previousEndsInBlockHTML = false
        var previousEndsInVerbatim = false
        // An HTML block that a blank line does not end (an unclosed comment, a headerless chip's opener): everything
        // after it is its text, so its Returns are dropped as before (W49 review: written, `&nbsp;` showed as text).
        var previousEndsInOpenHTML = false
        var i = range.location
        var start = i
        func emit(_ upTo: Int) {
            let piece = NSRange(location: start, length: upTo - start)
            let serialized = serializeInlineRuns(storage, range: piece)
            // A line of spaces alone is an empty line: written, it would end the paragraph (a blank line), and
            // leave the break before it as a literal backslash.
            guard !serialized.allSatisfy({ $0 == " " || $0 == "\t" }) else { return }
            // Beside an HTML block a hard break is not one: the block can interrupt the paragraph, or swallow the
            // backslash as its own text. Before one the run is written as a paragraph break, as it was before; after
            // one, as a paragraph break and a hard break for each newline more (W49.notes-lines-after-html).
            let source = preservedSource(storage, range: piece)
            if !lines.isEmpty {
                // A source block is one newline from the text on either side, so each newline past that one is an
                // empty line, written as a blank line more (S-078, W49.notes-s078-verify: before one, it was lost).
                if previousEndsInVerbatim || source == .markdown {
                    lines += String(repeating: "\n", count: max(breaks + 1, 2))
                } else {
                    lines += source == .html || previousEndsInOpenHTML ? "\n\n"
                        : previousEndsInBlockHTML ? emptyLines(max(breaks, 1), afterBlockHTML: true)
                        : breaks == 1 ? "\\\n" : "\n\n" + String(repeating: "\\\n", count: max(breaks - 2, 0))
                }
            } else if breaks > 0, source == nil {
                lines += String(repeating: "\\\n", count: breaks)
            }
            lines += source == nil ? escapingBlockStart(serialized) : serialized
            previousEndsInVerbatim = storage.attribute(.noteVerbatimMarkdown, at: upTo - 1, effectiveRange: nil) as? Bool == true
            let endsInBlockHTML = storage.attribute(.noteBlockHTML, at: upTo - 1, effectiveRange: nil) as? Bool == true
            previousEndsInOpenHTML = endsInBlockHTML && !htmlBlockEndsAtABlankLine(storage, endingAt: upTo - 1)
            previousEndsInBlockHTML = endsInBlockHTML && !previousEndsInOpenHTML
            breaks = 0
        }
        while i < end {
            let width = newlineWidth(i)
            guard width > 0 else { i += 1; continue }
            emit(i)
            if i == range.location {
                // A run opening the text. Separators alone are the boundary after a block with no kind (an inline
                // image's line), kept as they are; a one-newline separator is `endLine`'s before a chip, dropped.
                // Typed newlines beside such separators are blank lines after that block, written as breaks.
                var j = i
                var typed = 0
                var separators = ""
                while j < end, case let w = newlineWidth(j), w > 0 {
                    if storage.attribute(.noteBlockSeparator, at: j, effectiveRange: nil) as? Bool == true {
                        separators += text.substring(with: NSRange(location: j, length: w))
                    } else {
                        typed += 1
                    }
                    j += w
                }
                // The join to the line above already writes one of its newlines (W49.notes-keep-blank-lines: written
                // whole, it was one blank line more than the editor showed, which a reopen now shows).
                if (separators as NSString).length > 1 { leading = String(separators.dropFirst()) }
                breaks = typed
                i = j
                start = j
                continue
            }
            // `endLine`'s newline ends a block: a paragraph break, unless the chip's own newline follows it (the
            // chip deleted), which is the second.
            let endsBlock = storage.attribute(.noteChipLineEnd, at: i, effectiveRange: nil) as? Bool == true
                && !(i + width < end && newlineWidth(i + width) > 0)
            breaks += endsBlock ? 2 : 1
            i += width
            start = i
        }
        emit(end)
        return (leading, lines, breaks, previousEndsInBlockHTML || previousEndsInVerbatim, previousEndsInOpenHTML)
    }

    /// Whether the HTML block ending at `last` is one a blank line ends (CommonMark kinds 6 and 7), or one whose own
    /// end (`-->`, `?>`, `>`, `]]>`, `</pre>` …) its text holds (W49.notes-html-block-starts). `MarkdownStyler` stamps
    /// each CommonMark HTML block with a distinct `.noteHTMLBlockID`, so this judges only the last block's opening
    /// line rather than mistaking an opener line inside a `<div>` block for a separate unclosed block.
    private static func htmlBlockEndsAtABlankLine(_ storage: NSAttributedString, endingAt last: Int) -> Bool {
        var block = NSRange(location: 0, length: 0)
        let searchRange = NSRange(location: 0, length: last + 1)
        if storage.attribute(.noteHTMLBlockID, at: last, longestEffectiveRange: &block, in: searchRange) == nil {
            storage.attribute(.noteBlockHTML, at: last, longestEffectiveRange: &block, in: searchRange)
        }
        let html = (storage.string as NSString).substring(with: block).lowercased()
        let content = Substring(html).drop(while: { $0 == " " || $0 == "\t" })
        let type1 = ["script", "pre", "style", "textarea"]
        let closers: [String]
        if content.hasPrefix("<!--") { closers = ["-->"] }
        else if content.hasPrefix("<![cdata[") { closers = ["]]>"] }
        else if content.hasPrefix("<!"), content.dropFirst(2).first?.isLetter == true { closers = [">"] }
        else if content.hasPrefix("<?") { closers = ["?>"] }
        else if type1.contains(where: { name in
            content.hasPrefix("<" + name) && content.dropFirst(name.count + 1).first.map { $0 == ">" || $0.isWhitespace } != false
        }) { closers = type1.map { "</\($0)>" } }   // any of the four ends it
        else { closers = [] }
        guard !closers.isEmpty else { return true }
        // The end may share the opener's characters (`<!-->`, `<?>`), or appear on a later line of the same block.
        return closers.contains(where: { content.dropFirst(1).contains($0) })
    }

    /// `count` newlines ending a line of text, each a hard break; after an HTML block the first is the blank line that
    /// ends the block instead (W49.notes-lines-after-html).
    private static func emptyLines(_ count: Int, afterBlockHTML: Bool) -> String {
        guard afterBlockHTML, count > 0 else { return String(repeating: "\\\n", count: count) }
        return "\n\n" + String(repeating: "\\\n", count: count - 1)
    }

    private enum PreservedSource: Equatable { case html, markdown }

    /// The first non-blank character can carry source that must be emitted verbatim.
    private static func preservedSource(_ storage: NSAttributedString, range: NSRange) -> PreservedSource? {
        let text = storage.string as NSString
        var i = range.location
        while i < NSMaxRange(range), [0x20, 0x09].contains(text.character(at: i)) { i += 1 }
        guard i < NSMaxRange(range) else { return nil }
        let attrs = storage.attributes(at: i, effectiveRange: nil)
        if attrs[.noteVerbatimMarkdown] as? Bool == true { return .markdown }
        if attrs[.noteRawHTML] as? Bool == true { return .html }
        return nil
    }

    /// W40.fix-notes-return-list-quote — `serialized` begins a Markdown paragraph (or a list item's or quote's
    /// text). Escape what would open another block there: four columns of leading whitespace (an indented code
    /// block; its first character is written as an entity, which keeps every space), `>`, a `-` or `+` list
    /// marker, a `---` rule, a `~~~` fence, `1. ` / `1) `, and a `#` behind leading spaces. `#`, `*`, `_` and
    /// `` ` `` at the very start are already escaped by `escapeMarkdown`.
    private static func escapingBlockStart(_ serialized: String) -> String {
        let chars = Array(serialized)
        var i = 0
        var columns = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" {
            columns = chars[i] == "\t" ? columns + 4 - columns % 4 : columns + 1
            i += 1
        }
        guard i < chars.count else { return serialized }
        if columns >= 4 {
            return (chars[0] == "\t" ? "&#9;" : "&#32;") + String(chars.dropFirst())
        }
        let line = chars[i...].prefix { $0 != "\n" && $0 != "\r" }
        let endsMarker: (Int) -> Bool = { $0 >= line.endIndex || line[$0] == " " || line[$0] == "\t" }
        let escapeAt: Int?
        switch chars[i] {
        case ">", "#":
            escapeAt = i
        case "-", "+":
            // A line of `-` alone is a rule (three or more) or, after a hard break, a setext underline (any count).
            let isRule = chars[i] == "-" && line.allSatisfy { $0 == "-" || $0 == " " || $0 == "\t" }
            escapeAt = endsMarker(i + 1) || isRule ? i : nil
        case "<":
            // The writer emits these inline tags alongside their content. A typed tag is
            // already escaped by escapeMarkdown.
            escapeAt = InlineTagStyle.startsWithFormattingTag(String(line[i...])) ? nil : i
        case "~":
            escapeAt = line.prefix(3).allSatisfy { $0 == "~" } && line.count >= 3 ? i : nil
        case "=":
            // W40.fix-notes-editor-lines — after a hard break a line of `=` underlines the lines above as a heading.
            escapeAt = line.allSatisfy { $0 == "=" || $0 == " " || $0 == "\t" } ? i : nil
        case "0"..."9":
            var j = i
            while j < line.endIndex, j - i < 9, line[j].isASCII, line[j].isNumber { j += 1 }
            escapeAt = j < line.endIndex && (line[j] == "." || line[j] == ")") && endsMarker(j + 1) ? j : nil
        default:
            escapeAt = nil
        }
        guard let at = escapeAt else { return serialized }
        return String(chars[..<at]) + "\\" + String(chars[at...])
    }

    private static func isTypedLineBreak(_ storage: NSAttributedString, at i: Int, in range: NSRange) -> Bool {
        if storage.attribute(.noteHardLineBreak, at: i, effectiveRange: nil) as? Bool == true { return false }
        if storage.attribute(.noteRawHTML, at: i, effectiveRange: nil) as? Bool == true { return false }
        if storage.attribute(.noteHTMLLineBreak, at: i, effectiveRange: nil) != nil { return false }
        var separator = NSRange(location: 0, length: 0)
        if storage.attribute(.noteBlockSeparator, at: i, longestEffectiveRange: &separator, in: range) as? Bool == true {
            return separator.length == 1
        }
        return true
    }

    /// The run of block-separator whitespace at the very end of `range`, if the paragraph ends in
    /// one. `longestEffectiveRange` is bounded by `range`, so this can never reach into the next
    /// paragraph's separator.
    private static func trailingSeparatorRange(_ storage: NSAttributedString,
                                               in range: NSRange) -> NSRange? {
        guard range.length > 0 else { return nil }
        var effective = NSRange(location: 0, length: 0)
        let last = range.location + range.length - 1
        guard storage.attribute(.noteBlockSeparator, at: last,
                                longestEffectiveRange: &effective, in: range) as? Bool == true else {
            return nil
        }
        return effective
    }

    // MARK: - Inline run serialization

    private static func serializeInlineRuns(_ storage: NSAttributedString,
                                            range: NSRange) -> String {
        var result = InlineWriter()
        var emittedThrough = range.location
        let text = storage.string as NSString
        storage.enumerateAttributes(in: range) { attrs, runRange, _ in
            guard runRange.location >= emittedThrough else { return }
            var runText = text.substring(with: runRange)

            // Skip block-header chip characters (already handled by the caller)
            if attrs[.noteBlockSource] is SourceAnchorBox {
                return
            }

            // Check for inline image attachment — emit ![alt](path)
            if let relPath = attrs[.noteImageRelPath] as? String {
                let alt: String
                if let attach = attrs[.attachment] as? InlineImageAttachment {
                    alt = attach.altText
                } else {
                    alt = ""
                }
                result.append(InlineImageMarkdown.emit(alt: alt, path: relPath))
                return
            }

            if let lineBreak = attrs[.noteHTMLLineBreak] as? String, runText.allSatisfy({ $0 == "\n" }) {
                result.append(String(repeating: lineBreak, count: runText.count))
                return
            }

            // A hard break read from the file goes back as one, outside any emphasis around it. At the start or
            // end of a paragraph (a Return typed beside it, or the text after it deleted) a `\` would be read
            // as a literal backslash, so it writes nothing there.
            if attrs[.noteHardLineBreak] as? Bool == true, !runText.isEmpty, runText.allSatisfy({ $0 == "\n" }) {
                // Beside another newline (a separator the deleted text left behind) is the same edge.
                let text = storage.string as NSString
                let isNewline: (Int) -> Bool = { let c = text.character(at: $0); return c == 0x0A || c == 0x0D }
                let atEdge = runRange.location == range.location || NSMaxRange(runRange) == NSMaxRange(range)
                    || isNewline(runRange.location - 1) || isNewline(NSMaxRange(runRange))
                if !atEdge { result.append(String(repeating: "\\\n", count: runText.count)) }
                return
            }

            // Check for inline code (belt-and-suspenders: custom attr + mono font)
            let isCode = attrs[.noteInlineCode] as? Bool == true

            // Check for bold/italic from font traits
            let font = attrs[.font] as? NSFont
            let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
            let bold = traits.contains(.boldFontMask)
            let italic = traits.contains(.italicFontMask)
            let htmlBold = bold ? attrs[.noteHTMLBold] as? String : nil
            let htmlItalic = italic ? attrs[.noteHTMLItalic] as? String : nil
            let isBold = bold && htmlBold == nil
            let isItalic = italic && htmlItalic == nil

            // Check for link
            let linkURL = attrs[.link]

            // Check block kind to avoid double-escaping code blocks
            let blockKind = attrs[.noteBlockKind] as? BlockKind
            let inCodeBlock: Bool
            if case .codeBlock = blockKind { inCodeBlock = true } else { inCodeBlock = false }

            // Raw HTML is the file's own text, written as it is: escaped, it gained a backslash before each `\`,
            // `*`, `_`, `[` and `]` on every save (W40.fix-notes-editor-lines review).
            if inCodeBlock || attrs[.noteRawHTML] as? Bool == true || attrs[.noteVerbatimMarkdown] as? Bool == true {
                result.append(runText)
                return
            }
            var piece = ""
            var isFootnote = false
            if attrs[.noteFootnoteReference] != nil {
                var markerRange = NSRange()
                _ = storage.attribute(.noteFootnoteReference, at: runRange.location,
                                      longestEffectiveRange: &markerRange, in: range)
                let marker = text.substring(with: markerRange)
                if MarkdownFootnoteSyntax.containsOnlyMarkers(marker) {
                    runText = marker
                    emittedThrough = NSMaxRange(markerRange)
                    isFootnote = true
                }
            }
            if isFootnote {
                piece = runText
            } else if isCode {
                piece = wrapInlineCode(runText)
            } else {
                var inner = escapeMarkdown(runText)

                if let url = linkURL {
                    let urlStr: String
                    if let u = url as? URL {
                        urlStr = u.absoluteString
                    } else if let s = url as? String {
                        urlStr = s
                    } else {
                        urlStr = String(describing: url)
                    }
                    inner = "[\(inner)](\(urlStr))"
                } else {
                    var delimiter = ""
                    if isBold && isItalic {
                        delimiter = "***"
                    } else if isBold {
                        if case .heading = blockKind {
                            // heading text: no extra bold wrap
                        } else {
                            delimiter = "**"
                        }
                    } else if isItalic {
                        delimiter = "*"
                    }
                    if !delimiter.isEmpty { inner = wrapEmphasis(inner, in: delimiter) }
                }

                piece = inner
            }
            let tags = [
                InlineTagStyle.underline.isOn(attrs) ? "u" : nil,
                InlineTagStyle.highlight.isOn(attrs) ? "mark" : nil,
                htmlBold, htmlItalic, attrs[.noteHTMLScript] as? String
            ].compactMap { $0 }
            result.append(piece, tags: tags, struck: InlineTagStyle.strikethrough.isOn(attrs))
        }
        return result.finished()
    }

    /// Keep a single strike span across font/link runs so an internal space stays inside
    /// the delimiters. HTML handles spans whose serialized edges can interfere with Markdown
    /// delimiter matching, for example a struck link next to a word.
    private struct InlineWriter {
        private var text = ""
        private var pending = TagWriter()
        private var struck = false

        mutating func append(_ piece: String, tags: [String] = [], struck: Bool = false) {
            if self.struck != struck {
                flush()
                self.struck = struck
            }
            if struck, piece.contains(where: \.isNewline) {
                for character in piece {
                    if character.isNewline {
                        flush()
                        text.append(character)
                    } else {
                        pending.append(String(character), tags: tags)
                    }
                }
            } else {
                pending.append(piece, tags: tags)
            }
        }

        mutating func finished() -> String {
            flush()
            return text
        }

        private mutating func flush() {
            let piece = pending.finished()
            pending = TagWriter()
            guard struck,
                  let first = piece.firstIndex(where: { !$0.isWhitespace }),
                  let last = piece.lastIndex(where: { !$0.isWhitespace }) else {
                text += piece
                return
            }
            if piece[first].isLetter || piece[first].isNumber,
               piece[last].isLetter || piece[last].isNumber {
                text += MarkdownBridge.wrapEmphasis(piece, in: "~~")
            } else {
                text += "\(piece[..<first])<s>\(piece[first...last])</s>\(piece[piece.index(after: last)...])"
            }
        }
    }

    /// Write inline HTML around the stretches that have the style, outside each run's link, code and emphasis.
    /// A tag
    /// opens and closes where the style starts and ends, not around each run: bold inside underline writes its edge
    /// spaces outside `**`, they reopen as runs of their own, and tags around each run changed the text on the
    /// second save. Tags close before a newline (one closed on the next line is an HTML block there) and around an
    /// image, a hard break and raw text, which do not take the style back from the file.
    private struct TagWriter {
        private var text = ""
        private var openTags: [String] = []

        mutating func append(_ piece: String, tags: [String]) {
            guard !tags.isEmpty else {
                transition(to: [])
                text += piece
                return
            }
            if !piece.contains(where: \.isNewline) {
                transition(to: tags)
                text += piece
                return
            }
            for ch in piece {
                if ch.isNewline {
                    transition(to: [])
                } else {
                    transition(to: tags)
                }
                text.append(ch)
            }
        }

        mutating func finished() -> String {
            transition(to: [])
            return text
        }

        private mutating func transition(to tags: [String]) {
            let common = zip(openTags, tags).prefix { $0.0 == $0.1 }.count
            for tag in openTags.dropFirst(common).reversed() { text += "</\(tag)>" }
            for tag in tags.dropFirst(common) { text += "<\(tag)>" }
            openTags = tags
        }
    }

    // MARK: - Escaping

    /// Escape CommonMark metacharacters in plain text runs.
    private static func escapeMarkdown(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            switch ch {
            case "\\", "*", "_", "`", "[", "]", "~":
                result.append("\\")
                result.append(ch)
            case "<":
                // A typed `<u>` or `<mark>` is text, not underline or highlight (W40.notes-underline-highlight), and
                // a typed `<b>` or `<https://…>` is not HTML or a link. Only a `<` that could open one is escaped; one
                // ending the run is, because the next run's text follows it.
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                if next.map({ ($0.isASCII && $0.isLetter) || "/!?".contains($0) }) ?? true { result.append("\\") }
                result.append(ch)
            case "&":
                // A typed `&nbsp;` or `&amp;` is text, not the character it names (W49.notes-keep-blank-lines: an
                // `&nbsp;` line is the serializer's empty line).
                if isEntity(chars, at: i) { result.append("\\") }
                result.append(ch)
            case "#":
                if i == 0 {
                    result.append("\\")
                }
                result.append(ch)
            default:
                result.append(ch)
            }
        }
        return result
    }

    /// Whether `chars` hold an HTML entity reference at `i` (`&name;`, `&#123;`, `&#x1F;`), which CommonMark reads as
    /// the character it names. A run ending mid-reference is not one; the next run's text is escaped on its own.
    private static func isEntity(_ chars: [Character], at i: Int) -> Bool {
        var j = i + 1
        var numeric = false
        if j < chars.count, chars[j] == "#" {
            numeric = true
            j += 1
            if j < chars.count, chars[j] == "x" || chars[j] == "X" { j += 1 }
        }
        let start = j
        while j < chars.count, j - start < 32, chars[j].isASCII,
              numeric ? chars[j].isHexDigit : (chars[j].isLetter || chars[j].isNumber) {
            j += 1
        }
        return j > start && j < chars.count && chars[j] == ";"
    }

    /// Wrap text in emphasis delimiters with any spaces at its edges moved outside them. CommonMark neither opens
    /// emphasis before a space nor closes it after one, so a bold "Day " written as `**Day **` came back as
    /// literal asterisks (W40.fix-notes-bold-space). A run that is only spaces is written plain.
    private static func wrapEmphasis(_ text: String, in delimiter: String) -> String {
        guard let first = text.firstIndex(where: { !$0.isWhitespace }),
              let last = text.lastIndex(where: { !$0.isWhitespace }) else { return text }
        return "\(text[..<first])\(delimiter)\(text[first...last])\(delimiter)\(text[text.index(after: last)...])"
    }

    /// Wrap text in inline code delimiters, choosing `` over ` if the text contains backticks.
    private static func wrapInlineCode(_ text: String) -> String {
        if text.contains("`") {
            return "`` \(text) ``"
        }
        return "`\(text)`"
    }
}

private extension String {
    /// A trailing separator of newlines only, past the first: an empty line read back after an HTML block, whose
    /// `&nbsp;` paragraph left only its separator beside the block's (W49.notes-lines-after-html).
    var isStackedAfterHTMLBlock: Bool { !isEmpty && allSatisfy(\.isNewline) }
}
