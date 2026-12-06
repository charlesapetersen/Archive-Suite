import AppKit
import cmark_gfm
import cmark_gfm_extensions

/// Uses cmark's source positions for GitHub-flavored constructs Foundation omits or normalizes.
/// Foundation still supplies the attributed runs the editor uses for ordinary Markdown.
enum MarkdownSourceExtensions {
    struct Prepared {
        let markdown: String
        private let tokenPrefix: String
        private let replacements: [Replacement]

        var hasReplacements: Bool { !replacements.isEmpty }

        var hasTaskMarkers: Bool {
            replacements.contains {
                if case .task = $0 { return true }
                return false
            }
        }

        func isBlockPlaceholder(_ text: String) -> Bool {
            hasReplacements && text.hasPrefix("<!-- \(tokenPrefix)")
        }

        fileprivate init(markdown: String, tokenPrefix: String = "", replacements: [Replacement] = []) {
            self.markdown = markdown
            self.tokenPrefix = tokenPrefix
            self.replacements = replacements
        }

        func consumeTaskMarker(in text: inout String, inList: Bool) -> Bool? {
            guard !replacements.isEmpty, text.hasPrefix(tokenPrefix),
                  let tokenEnd = text.firstIndex(of: "Z"),
                  let index = Int(text[text.index(text.startIndex, offsetBy: tokenPrefix.count)..<tokenEnd]),
                  replacements.indices.contains(index),
                  case let .task(marker, empty) = replacements[index] else { return nil }
            let tail = text[text.index(after: tokenEnd)...]
            guard inList else {
                text = marker + tail
                return nil
            }
            // Leave the source space in place during parsing so an opening emphasis delimiter after
            // the checkbox still behaves like one. The editor draws the checkbox separately.
            let content = tail.first == " " || tail.first == "\t" ? tail.dropFirst() : tail
            text = empty && content.isEmpty ? "\u{00A0}" : String(content)
            return marker != "[ ]"
        }

        /// Restore editable source and references after Foundation has styled their surrounding text.
        /// A missing protected block or reference requires the existing raw-editor fallback.
        func restoreSource(in styled: NSMutableAttributedString, fontSize: CGFloat) -> Bool {
            guard !replacements.isEmpty else { return true }
            let pattern = try! NSRegularExpression(pattern: "\(tokenPrefix)([0-9]+)Z")
            let text = styled.string as NSString
            let full = NSRange(location: 0, length: text.length)
            let matches = pattern.matches(in: styled.string, range: full)
            var restored = 0
            for match in matches.reversed() {
                guard let index = Int(text.substring(with: match.range(at: 1))),
                      replacements.indices.contains(index) else { return false }
                let range = match.range
                switch replacements[index] {
                case .task(let marker, _):
                    styled.replaceCharacters(in: range, with: marker)
                case .block(let kind, let source):
                    let comment = NSRange(location: max(0, range.location - 5), length: range.length + 9)
                    guard range.location >= 5, NSMaxRange(comment) <= text.length,
                          text.substring(with: comment) == "<!-- \(text.substring(with: range)) -->" else { return false }
                    styled.replaceCharacters(in: comment, with: kind.styled(source, fontSize: fontSize))
                    restored += 1
                case .footnote(let marker, let defined):
                    var attrs = styled.attributes(at: range.location, effectiveRange: nil)
                    attrs[.noteFootnoteReference] = marker
                    if defined {
                        let size = (attrs[.font] as? NSFont)?.pointSize ?? fontSize
                        attrs[.baselineOffset] = size * 0.23
                        attrs[.foregroundColor] = NSColor.linkColor
                    }
                    styled.replaceCharacters(in: range, with: NSAttributedString(string: marker, attributes: attrs))
                    restored += 1
                }
            }
            let expected = replacements.filter {
                if case .task = $0 { return false }
                return true
            }.count
            return restored == expected && !styled.string.contains(tokenPrefix)
        }
    }

    fileprivate enum Replacement {
        case task(marker: String, empty: Bool)
        case block(kind: MarkdownSourceBlock, source: String)
        case footnote(marker: String, defined: Bool)
    }

    private struct Edit {
        let range: NSRange
        let replacement: Replacement
    }

    private static let registered: Void = cmark_gfm_core_extensions_ensure_registered()
    private static let taskPrefix = try! NSRegularExpression(
        pattern: #"^(?:[-+*]|[0-9]{1,9}[.)])[ \t]+(\[[ xX]\])(?:[ \t]|$)"#
    )
    private static let tableDelimiter = try! NSRegularExpression(
        pattern: #"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#
    )

    /// Source offsets of real inline images, so combined Markdown can keep paths in code and escaped text literal.
    static func imageOffsets(in markdown: String) -> Set<Int> {
        guard markdown.contains("!["), let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES) else { return [] }
        defer { cmark_parser_free(parser) }
        _ = registered
        cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension("table"))
        let byteCount = markdown.utf8.count
        markdown.withCString { cmark_parser_feed(parser, $0, byteCount) }
        guard let root = cmark_parser_finish(parser) else { return [] }
        defer { cmark_node_free(root) }
        guard let iterator = cmark_iter_new(root) else { return [] }
        defer { cmark_iter_free(iterator) }

        let source = SourceLines(markdown)
        var offsets: Set<Int> = []
        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { break }
            guard event == CMARK_EVENT_ENTER, let node = cmark_iter_get_node(iterator),
                  cmark_node_get_type(node) == CMARK_NODE_IMAGE,
                  let offset = source.offset(line: Int(cmark_node_get_start_line(node)),
                                             byteColumn: Int(cmark_node_get_start_column(node)))
            else { continue }
            offsets.insert(offset)
        }
        return offsets
    }

    static func prepare(_ markdown: String) -> Prepared {
        let hasTasks = markdown.contains("[ ]") || markdown.contains("[x]") || markdown.contains("[X]")
        let hasTables = markdown.contains("|") && markdown.contains("-")
        let hasFootnotes = markdown.contains("[^")
        guard hasTasks || hasTables || hasFootnotes else {
            return Prepared(markdown: markdown)
        }

        let source = SourceLines(markdown)
        var prefix: String
        repeat {
            prefix = "AN" + UUID().uuidString.replacingOccurrences(of: "-", with: "") + "K"
        } while markdown.contains(prefix)
        let footnotes = hasFootnotes ? MarkdownFootnoteSyntax.probe(markdown, lines: source.ranges, tokenPrefix: prefix) : nil
        let input = footnotes?.input ?? markdown
        let addedLines = footnotes?.addedLines ?? 0
        _ = registered
        guard let parser = cmark_parser_new(hasFootnotes ? CMARK_OPT_FOOTNOTES : 0) else {
            return Prepared(markdown: markdown)
        }
        defer { cmark_parser_free(parser) }
        if hasTables { cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension("table")) }
        let byteCount = input.utf8.count
        input.withCString { cmark_parser_feed(parser, $0, byteCount) }
        guard let root = cmark_parser_finish(parser) else { return Prepared(markdown: markdown) }
        defer { cmark_node_free(root) }
        guard let iterator = cmark_iter_new(root) else { return Prepared(markdown: markdown) }
        defer { cmark_iter_free(iterator) }

        var edits: [Edit] = []
        var referenceMarkers: [(range: NSRange, marker: String)] = []
        var definitions: [(line: Int, end: Int, marker: String)] = []
        var containers: [(line: Int, end: Int)] = []
        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { break }
            guard event == CMARK_EVENT_ENTER, let node = cmark_iter_get_node(iterator) else { continue }
            let start = Int(cmark_node_get_start_line(node)) - addedLines
            let end = Int(cmark_node_get_end_line(node)) - addedLines
            guard start > 0 else { continue }
            let topLevel = cmark_node_parent(node) == root
            let kind = cmark_node_get_type(node)
            if topLevel, kind == CMARK_NODE_LIST || kind == CMARK_NODE_BLOCK_QUOTE {
                containers.append((start, end))
            }
            let column = Int(cmark_node_get_start_column(node))
            switch kind {
            case CMARK_NODE_ITEM where hasTasks:
                if let edit = taskEdit(source: source, line: start, column: column) { edits.append(edit) }
            case CMARK_NODE_FOOTNOTE_REFERENCE:
                if !isInsideLinkOrImage(node), let line = source.tail(line: start, byteColumn: column),
                   let match = MarkdownFootnoteSyntax.markerPattern.firstMatch(
                       in: line.text, range: NSRange(location: 0, length: line.length)
                   ), match.range.location == 0 {
                    let marker = (line.text as NSString).substring(with: match.range)
                    referenceMarkers.append((NSRange(location: line.offset, length: match.range.length), marker))
                }
            case CMARK_NODE_FOOTNOTE_DEFINITION:
                if let marker = footnotes?.definitions[start] { definitions.append((start, end, marker)) }
            default:
                guard hasTables, String(cString: cmark_node_get_type_string(node)) == "table" else { continue }
                if topLevel {
                    if let edit = source.table(start: start, end: end) { edits.append(edit) }
                } else {
                    var container = node
                    while let parent = cmark_node_parent(container), parent != root { container = parent }
                    let first = Int(cmark_node_get_start_line(container)) - addedLines
                    let last = Int(cmark_node_get_end_line(container)) - addedLines
                    if let edit = source.block(start: first, end: last, kind: .nested) { edits.append(edit) }
                }
            }
        }
        var definitionNames: Set<String> = []
        for definition in definitions {
            // cmark relocates definitions to the document root. Their original lines still identify
            // definitions inside a container, where the whole source block needs to stay together.
            if let container = containers.first(where: { $0.line <= definition.line && $0.end >= definition.line }),
               let edit = source.block(start: container.line, end: container.end, kind: .nested) {
                edits.append(edit)
            } else if let edit = source.block(start: definition.line, end: definition.end,
                                              kind: .footnote(marker: definition.marker)) {
                edits.append(edit)
                definitionNames.insert(MarkdownFootnoteSyntax.identifier(definition.marker))
            }
        }
        for reference in referenceMarkers {
            let defined = definitionNames.contains(MarkdownFootnoteSyntax.identifier(reference.marker))
            edits.append(Edit(range: reference.range, replacement: .footnote(marker: reference.marker, defined: defined)))
        }
        return replacing(edits, in: markdown, prefix: prefix)
    }

    private static func isInsideLinkOrImage(_ node: UnsafeMutablePointer<cmark_node>) -> Bool {
        var ancestor = cmark_node_parent(node)
        while let parent = ancestor {
            let kind = cmark_node_get_type(parent)
            if kind == CMARK_NODE_LINK || kind == CMARK_NODE_IMAGE { return true }
            ancestor = cmark_node_parent(parent)
        }
        return false
    }

    private static func taskEdit(source: SourceLines, line: Int, column: Int) -> Edit? {
        guard let line = source.tail(line: line, byteColumn: column),
              let match = taskPrefix.firstMatch(in: line.text, range: NSRange(location: 0, length: line.length))
        else { return nil }
        let markerRange = match.range(at: 1)
        let body = line.text as NSString
        let marker = body.substring(with: markerRange)
        let tail = body.substring(from: NSMaxRange(markerRange))
        return Edit(range: NSRange(location: line.offset + markerRange.location, length: markerRange.length),
                    replacement: .task(marker: marker, empty: tail.allSatisfy(\.isWhitespace)))
    }

    private static func replacing(_ edits: [Edit], in markdown: String, prefix: String) -> Prepared {
        guard !edits.isEmpty else { return Prepared(markdown: markdown) }
        let ns = markdown as NSString
        var output = ""
        var cursor = 0
        var replacements: [Replacement] = []
        for edit in edits.sorted(by: {
            $0.range.location == $1.range.location
                ? $0.range.length > $1.range.length
                : $0.range.location < $1.range.location
        }) {
            guard edit.range.location >= cursor else { continue }
            output += ns.substring(with: NSRange(location: cursor, length: edit.range.location - cursor))
            let token = "\(prefix)\(replacements.count)Z"
            if case .block = edit.replacement { output += "<!-- \(token) -->" }
            else { output += token }
            replacements.append(edit.replacement)
            cursor = NSMaxRange(edit.range)
        }
        output += ns.substring(from: cursor)
        return Prepared(markdown: output, tokenPrefix: prefix, replacements: replacements)
    }

    private struct SourceLines {
        let text: NSString
        let ranges: [NSRange]

        init(_ markdown: String) {
            text = markdown as NSString
            var lines: [NSRange] = []
            var start = 0
            var i = 0
            while i < text.length {
                let character = text.character(at: i)
                if character == 0x0A || character == 0x0D {
                    lines.append(NSRange(location: start, length: i - start))
                    if character == 0x0D, i + 1 < text.length, text.character(at: i + 1) == 0x0A { i += 1 }
                    start = i + 1
                }
                i += 1
            }
            lines.append(NSRange(location: start, length: text.length - start))
            ranges = lines
        }

        func offset(line: Int, byteColumn: Int) -> Int? {
            guard line > 0, line <= ranges.count, byteColumn > 0 else { return nil }
            let range = ranges[line - 1]
            let value = text.substring(with: range)
            guard let byte = value.utf8.index(value.utf8.startIndex, offsetBy: byteColumn - 1,
                                             limitedBy: value.utf8.endIndex),
                  let start = String.Index(byte, within: value) else { return nil }
            return range.location + start.utf16Offset(in: value)
        }

        func tail(line: Int, byteColumn: Int) -> (text: String, offset: Int, length: Int)? {
            guard let offset = offset(line: line, byteColumn: byteColumn) else { return nil }
            let length = NSMaxRange(ranges[line - 1]) - offset
            return (text.substring(with: NSRange(location: offset, length: length)), offset, length)
        }

        func block(start: Int, end: Int, kind: MarkdownSourceBlock) -> Edit? {
            guard start > 0, end >= start, end <= ranges.count else { return nil }
            var last = end
            while last > start, text.substring(with: ranges[last - 1]).allSatisfy(\.isWhitespace) { last -= 1 }
            let range = NSUnionRange(ranges[start - 1], ranges[last - 1])
            return Edit(range: range, replacement: .block(kind: kind, source: text.substring(with: range)))
        }

        func table(start: Int, end: Int) -> Edit? {
            guard start > 0, end > start, end <= ranges.count else { return nil }
            // When the table interrupts a paragraph, cmark reports the paragraph's first line as
            // the table start. The delimiter identifies the header and leaves the prose outside it.
            let delimiter = (start..<end).first { index in
                let line = text.substring(with: ranges[index])
                return tableDelimiter.firstMatch(in: line, range: NSRange(location: 0, length: ranges[index].length)) != nil
            }
            return block(start: delimiter ?? start, end: end, kind: .table)
        }
    }
}
