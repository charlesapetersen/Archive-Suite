import Foundation

/// A source anchor identifying the provenance of a block (00-overview §3.3).
public struct SourceAnchor: Sendable, Equatable {
    public var link: String?
    public var display: String?
    public var page: Int?
    public var thumbRef: String?
    public var zoteroSelect: String?
    public var noteRef: String?
    /// W49.notes-block-ids: optional stable UUID of the source block inside `noteRef` so
    /// extracts survive block reordering or insertion in the source note.
    public var sourceBlockId: UUID?

    public init(link: String? = nil, display: String? = nil, page: Int? = nil, thumbRef: String? = nil,
                zoteroSelect: String? = nil, noteRef: String? = nil, sourceBlockId: UUID? = nil) {
        self.link = link
        self.display = display
        self.page = page
        self.thumbRef = thumbRef
        self.zoteroSelect = zoteroSelect
        self.noteRef = noteRef
        self.sourceBlockId = sourceBlockId
    }
}

/// A content block with optional provenance (00-overview §3.2, §6).
public struct Block: Sendable {
    public enum Kind: String, Sendable {
        case freeform
        case readerPage = "reader-page"
        case readerDoc = "reader-doc"
        case zoteroItem = "zotero-item"
        case zoteroAttachment = "zotero-attachment"
        case notePassage = "note-passage"
    }

    public var kind: Kind
    /// W49.notes-block-ids: optional durable per-block GUID serialized as `id: <uuid>` in the
    /// block header comment. Remains `nil` on legacy blocks until assigned so existing `.md`
    /// files round-trip byte-for-byte unchanged.
    public var blockId: UUID?
    public var source: SourceAnchor?
    public var markdown: String
    public var unknownHeaderFields: [(String, String)]
    /// The block was read from an incomplete or malformed header. Its markdown includes the raw opener.
    public var headerless = false

    public init(kind: Kind, blockId: UUID? = nil, source: SourceAnchor? = nil, markdown: String,
                unknownHeaderFields: [(String, String)], headerless: Bool = false) {
        self.kind = kind
        self.blockId = blockId
        self.source = source
        self.markdown = markdown
        self.unknownHeaderFields = unknownHeaderFields
        self.headerless = headerless
    }

    /// Returns a copy guaranteed to have a stable `blockId`, preserving any existing ID.
    public func ensuringBlockId() -> (block: Block, id: UUID) {
        if let existing = blockId { return (self, existing) }
        let fresh = UUID()
        var copy = self
        copy.blockId = fresh
        return (copy, fresh)
    }

    /// Resolves a target block index in `blocks`, preferring durable `blockId` and falling back
    /// to the legacy 0-based `fallbackIndex` (`#block-<n>`) when `blockId` is absent or unmatched.
    public static func resolveTargetIndex(
        in blocks: [Block],
        blockId: UUID?,
        fallbackIndex: Int?
    ) -> Int? {
        if let blockId, let idx = blocks.firstIndex(where: { $0.blockId == blockId }) {
            return idx
        }
        if let fallbackIndex, blocks.indices.contains(fallbackIndex) {
            return fallbackIndex
        }
        return nil
    }
}

extension Block: Equatable {
    public static func == (lhs: Block, rhs: Block) -> Bool {
        lhs.kind == rhs.kind &&
        lhs.blockId == rhs.blockId &&
        lhs.headerless == rhs.headerless &&
        lhs.source == rhs.source &&
        lhs.markdown == rhs.markdown &&
        lhs.unknownHeaderFields.count == rhs.unknownHeaderFields.count &&
        zip(lhs.unknownHeaderFields, rhs.unknownHeaderFields)
            .allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

// MARK: - Parser & serializer

public enum BlockParser {
    private static let headerMarker = "<!-- block:"

    /// Parse the body text (everything after the front-matter closing `---`) into
    /// optional leading text + an ordered list of blocks per §6.
    public static func parse(_ body: String) -> (leadingText: String?, blocks: [Block]) {
        if body.isEmpty { return (nil, []) }

        var positions: [String.Index] = []
        var search = body.startIndex

        while search < body.endIndex,
              let range = body.range(of: headerMarker, range: search..<body.endIndex) {
            if isAtLineStart(range.lowerBound, in: body) { positions.append(range.lowerBound) }
            search = range.upperBound
        }

        if positions.isEmpty {
            return (unescapingHeaderLines(body), [])
        }

        let leadingText: String? = positions[0] == body.startIndex
            ? nil
            : unescapingHeaderLines(String(body[body.startIndex..<positions[0]]))

        var blocks: [Block] = []
        for i in 0..<positions.count {
            let start = positions[i]
            let end = i + 1 < positions.count ? positions[i + 1] : body.endIndex
            let segment = String(body[start..<end])
            blocks.append(parseSegment(segment))
        }

        return (leadingText, blocks)
    }

    /// Serialize blocks back to body text.
    ///
    /// A block header is only recognized by `parse` at the **start of a line**, so every header must
    /// begin on its own line. A block body (or the leading text) that does not end in a newline —
    /// e.g. a partial-paragraph passage snapshot (W7 extracts) — would otherwise butt directly up
    /// against the next `<!-- block:` and be silently merged into one block on reload. We therefore
    /// insert a single separating newline before a header whenever the preceding text lacks one. The
    /// final block is left untouched (no spurious trailing newline), so a single-block or already
    /// newline-terminated body round-trips byte-for-byte.
    ///
    /// "Lacks one" is decided by `endsWithLineTerminator`, not `hasSuffix("\n")` — see the line-
    /// terminator section below (`W3.notes-cr-line-start`).
    ///
    /// Text is written through `escapingHeaderLines`, so a line of it that reads as a header stays text.
    public static func serialize(leadingText: String?, blocks: [Block]) -> String {
        var out = escapingHeaderLines(leadingText ?? "")
        if !blocks.isEmpty, !out.isEmpty, !endsWithLineTerminator(out) { out += "\n" }
        for (i, block) in blocks.enumerated() {
            if block.headerless {
                out += serializeHeaderlessBody(block.markdown)
            } else {
                out += serializeHeader(block)
                out += escapingHeaderLines(block.markdown)
            }
            if i + 1 < blocks.count, !block.markdown.isEmpty, !endsWithLineTerminator(block.markdown) {
                out += "\n"
            }
        }
        return out
    }

    /// An open header can round-trip as-is (W40.e6). Once its visible text contains a closer, put
    /// that text in an explicit freeform block and escape the opener so even field-shaped prose
    /// stays visible. Reuse the same serialization for the editor's headerless chip and the store.
    public static func serializeHeaderlessBody(_ markdown: String) -> String {
        if headerlessCloser(in: markdown) != nil {
            let block = Block(kind: .freeform, source: nil, markdown: markdown, unknownHeaderFields: [])
            return serializeHeader(block) + escapingHeaderLines(markdown)
        }
        return escapingHeaderLines(markdown, skippingFirstLine: true)
    }

    public static func headerlessCloser(in markdown: String) -> Range<String.Index>? {
        guard markdown.range(of: headerMarker, options: .anchored) != nil else { return nil }
        return markdown.range(of: "-->")
    }

    // MARK: - Line terminators (W3.notes-cr-line-start)

    /// A line here may be terminated by LF, CR LF or a lone CR, and the tests below compare unicode
    /// SCALARS rather than `Character`s on purpose.
    ///
    /// Swift merges `CR LF` into a SINGLE `"\r\n"` grapheme, so `"\r\n" == "\n"` is **false** and
    /// `"…\r\n".hasSuffix("\n")` is **false**. Every `Character`-level test in this file was therefore
    /// blind to CR-terminated text in four separate ways: a header after CR or CRLF was not recognized
    /// as a header at all, the terminator closing a header line leaked into the block body,
    /// CR-separated header fields did not split, and `serialize`'s separator guard appended a second
    /// newline (a blank line inserted into the operator's note on the next save).
    ///
    /// The lone-CR case is also why this could not be patched at the caller: any `\n` appended after a
    /// `\r` merges into that same grapheme, so the header stays unrecognized however careful the
    /// producer is. Reachable by pasting CR-delimited text into the editor, and now by reading one off
    /// disk too: `FrontMatterCodec.decode` used to normalize `\r\n` (never a lone `\r`) over the whole
    /// file, and since `W3.notes-cr-line-start-fu1` it normalizes nothing — every terminator reaching
    /// this parser is whatever the operator actually typed.
    private static func isLineTerminator(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r"
    }

    /// True for the `Character`s that are exactly one line break: `"\n"`, `"\r"`, and the merged
    /// `"\r\n"` grapheme.
    public static func isLineBreak(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy(isLineTerminator)
    }

    /// True if `text` already ends a line, so a header written straight after it begins one.
    public static func endsWithLineTerminator(_ text: String) -> Bool {
        guard let last = text.unicodeScalars.last else { return false }
        return isLineTerminator(last)
    }

    /// Split `text` into lines, treating LF, CR LF and a lone CR as ONE terminator each. Empty lines
    /// are kept, and the elements are `Substring`s of `text`, so a caller can slice the ORIGINAL bytes
    /// back out: a line's `endIndex` is its terminator, and `text.index(after:)` steps over the whole
    /// `"\r\n"` grapheme. `FrontMatterCodec.splitFrontMatter` uses that to find the front-matter fence
    /// without rewriting the body (W3.notes-cr-line-start-fu1) — it asks here rather than re-deriving
    /// the terminator test, which is how the four bugs above came to exist in the first place.
    public static func splitLines(_ text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false, whereSeparator: { isLineBreak($0) })
    }

    /// True if `text` carries a line terminator ANYWHERE — the test for a value that is supposed to be a
    /// single line and is not. Scalar-level, so it catches a lone `"\r"` and the merged `"\r\n"` grapheme
    /// alike. `SourceBlockPaster` uses it on a pasted link's `rel` (W3.notes-paste-url-line-split): a
    /// terminator can also arrive percent-encoded (`rel=A.pdf%0D`), where no amount of splitting or
    /// trimming the pasted TEXT will remove it, and the result is a source anchor naming a path that
    /// cannot exist. Asked here rather than re-derived there, for the reason in `splitLines`.
    public static func containsLineTerminator(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isLineTerminator)
    }

    /// Fold metadata that is about to enter the line-based block-header grammar into one safe line.
    /// This deliberately applies only to header FIELD values, never to the operator's block markdown.
    /// `splitLines` remains the single authority for LF / CR LF / lone-CR handling; joining with one
    /// space preserves the readable pieces without allowing a value to mint another header field.
    /// An embedded HTML-comment closer is separated visibly so it cannot end the header early.
    public static func sanitizedHeaderFieldValue(_ value: String) -> String {
        let singleLine = containsLineTerminator(value)
            ? splitLines(value).joined(separator: " ")
            : value
        return singleLine.replacingOccurrences(of: "-->", with: "-- >")
    }

    /// The same invariant for every string field of a source anchor. `MarkdownBridge` uses this at
    /// the one seam that authors a thumbnail body line, so `display` and `thumbRef` cannot be safe in
    /// the header while still breaking the `![display](thumb)` line beside it.
    public static func sanitizedHeaderSource(_ source: SourceAnchor) -> SourceAnchor {
        SourceAnchor(
            link: source.link.map(sanitizedUnquotedHeaderFieldValue),
            display: source.display.map(sanitizedHeaderFieldValue),
            page: source.page,
            thumbRef: source.thumbRef.map(sanitizedUnquotedHeaderFieldValue),
            zoteroSelect: source.zoteroSelect.map(sanitizedUnquotedHeaderFieldValue),
            noteRef: source.noteRef.map(sanitizedUnquotedHeaderFieldValue),
            sourceBlockId: source.sourceBlockId
        )
    }

    /// `parseHeader` trims unquoted values. Match that canonical form on the first write, including
    /// when a boundary terminator folded to a boundary space, so save one and save two are identical.
    private static func sanitizedUnquotedHeaderFieldValue(_ value: String) -> String {
        sanitizedHeaderFieldValue(value).trimmingCharacters(in: .whitespaces)
    }

    /// True if `index` begins a line within `body` (the start of `body` counts).
    private static func isAtLineStart(_ index: String.Index, in body: String) -> Bool {
        guard let previous = body[..<index].unicodeScalars.last else { return true }
        return isLineTerminator(previous)
    }

    // MARK: - Header-line escape (W40.fix-notes-block-marker-in-text)

    /// A line of TEXT that begins with `<!-- block:` would be read back as a header: the line left the
    /// text and the block split in two. So a line that begins with any number of backslashes and then the
    /// marker is written with one MORE backslash, and read back with one fewer. That is a bijection on every
    /// string, so the operator's own `\<!-- block:` survives too, and one backslash before `<` is
    /// CommonMark's escape for it, so `MarkdownBridge` renders the written form as the typed text.
    ///
    /// `skippingFirstLine` is for text that does not begin a line where it is written, and for a headerless
    /// block, whose first line is the unclosed opener that must be read back as one.
    public static func escapingHeaderLines(_ text: String, skippingFirstLine: Bool = false) -> String {
        rewritingHeaderLines(text, skippingFirstLine: skippingFirstLine, escape: true)
    }

    /// The inverse of `escapingHeaderLines`. `parse` applies it to every piece of text it returns.
    public static func unescapingHeaderLines(_ text: String) -> String {
        rewritingHeaderLines(text, skippingFirstLine: false, escape: false)
    }

    private static let headerMarkerScalars = Array(headerMarker.unicodeScalars)
    private static let headerMarkerUTF8 = Array(headerMarker.utf8)

    private static func rewritingHeaderLines(_ text: String, skippingFirstLine: Bool, escape: Bool) -> String {
        // Bytes, not `Character`s: `"<!-- block:\u{301}"` holds the marker for `parse`, but its last
        // Character is not ":". The marker is ASCII, so its UTF-8 bytes are its scalars. No marker at all is
        // the common, byte-identical path.
        guard text.utf8.firstRange(of: headerMarkerUTF8) != nil else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        var atLineStart = !skippingFirstLine
        while i < scalars.count {
            if atLineStart {
                var k = i
                while k < scalars.count, scalars[k] == "\\" { k += 1 }
                if scalars[k...].starts(with: headerMarkerScalars) {
                    if escape { out.append("\\") } else if k > i { i += 1 }
                }
            }
            out.append(scalars[i])
            atLineStart = isLineTerminator(scalars[i])
            i += 1
        }
        return String(out)
    }

    // MARK: - Internal

    private static func parseSegment(_ text: String) -> Block {
        guard let closeRange = text.range(of: "-->"),
              let (kind, blockId, source, unknownFields) = parseHeader(text[..<closeRange.lowerBound]) else {
            // The opener on the first line has no backslash, so unescaping leaves it alone.
            return Block(kind: .freeform, source: nil, markdown: unescapingHeaderLines(text),
                         unknownHeaderFields: [], headerless: true)
        }

        var mdStart = closeRange.upperBound
        // Consume exactly ONE terminator, whichever form it takes — `index(after:)` steps over the
        // whole `"\r\n"` grapheme, which is one line break, not two.
        if mdStart < text.endIndex, isLineBreak(text[mdStart]) {
            mdStart = text.index(after: mdStart)
        }
        let markdown = mdStart < text.endIndex ? unescapingHeaderLines(String(text[mdStart...])) : ""

        return Block(kind: kind, blockId: blockId, source: source, markdown: markdown, unknownHeaderFields: unknownFields)
    }

    private static func parseHeader(_ raw: Substring) -> (Block.Kind, UUID?, SourceAnchor?, [(String, String)])? {
        let fieldLines = raw.dropFirst("<!--".count).split(whereSeparator: isLineBreak)

        var kind: Block.Kind = .freeform
        var blockId: UUID?
        var link: String?, display: String?, thumbRef: String?, zoteroSel: String?, noteRef: String?
        var page: Int?
        var sourceBlockId: UUID?
        var unknownFields: [(String, String)] = []
        let knownBlockFields: Set<String> = ["id", "link", "display", "page", "thumb", "zotero", "note", "source_block_id"]

        for line in fieldLines {
            let fieldLine = line.trimmingCharacters(in: .whitespaces)
            if fieldLine.isEmpty { continue }
            // A prose line before a later closer invalidates the header. Keep the entire segment as text.
            guard let colonIdx = fieldLine.firstIndex(of: ":"), colonIdx != fieldLine.startIndex else { return nil }
            let key = fieldLine[..<colonIdx].trimmingCharacters(in: .whitespaces)
            let val = fieldLine[fieldLine.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)

            if key == "block" {
                kind = Block.Kind(rawValue: val) ?? .freeform
            } else if knownBlockFields.contains(key) {
                let unq = unquote(val)
                switch key {
                case "id":              blockId = UUID(uuidString: unq)
                case "link":            link = unq
                case "display":         display = unq
                case "page":            page = Int(unq)
                case "thumb":           thumbRef = unq
                case "zotero":          zoteroSel = unq
                case "note":            noteRef = unq
                case "source_block_id": sourceBlockId = UUID(uuidString: unq)
                default: break
                }
            } else {
                unknownFields.append((key, val))
            }
        }

        let hasSource = link != nil || display != nil || page != nil ||
            thumbRef != nil || zoteroSel != nil || noteRef != nil || sourceBlockId != nil
        let source: SourceAnchor? = hasSource
            ? SourceAnchor(link: link, display: display, page: page,
                           thumbRef: thumbRef, zoteroSelect: zoteroSel, noteRef: noteRef,
                           sourceBlockId: sourceBlockId)
            : nil

        return (kind, blockId, source, unknownFields)
    }

    private static func serializeHeader(_ block: Block) -> String {
        var parts: [String] = ["<!-- block: \(block.kind.rawValue)"]

        if let id = block.blockId {
            parts.append("     id: \(id.uuidString.lowercased())")
        }
        if let source = block.source {
            let src = sanitizedHeaderSource(source)
            if let v = src.link          { parts.append("     link: \(v)") }
            if let v = src.display       { parts.append("     display: \(quote(v))") }
            if let v = src.page          { parts.append("     page: \(v)") }
            if let v = src.thumbRef      { parts.append("     thumb: \(v)") }
            if let v = src.zoteroSelect  { parts.append("     zotero: \(v)") }
            if let v = src.noteRef       { parts.append("     note: \(v)") }
            if let v = src.sourceBlockId { parts.append("     source_block_id: \(v.uuidString.lowercased())") }
        }
        for (k, v) in block.unknownHeaderFields {
            parts.append("     \(k): \(sanitizedUnquotedHeaderFieldValue(v))")
        }

        if parts.count == 1 {
            return parts[0] + " -->\n"
        }
        return parts.dropLast().joined(separator: "\n") + "\n" + parts.last! + " -->\n"
    }

    /// `unquote` already decodes these two escapes. Encode them in the opposite order so a display
    /// containing a literal backslash beside a quote round-trips instead of changing on every save.
    private static func quote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2 && t.hasPrefix("\"") && t.hasSuffix("\"") {
            return String(t.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return t
    }
}
