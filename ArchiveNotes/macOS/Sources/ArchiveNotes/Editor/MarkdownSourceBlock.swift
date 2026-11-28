import AppKit

/// Table and footnote blocks retain their full Markdown source as editable text. The table
/// renderer adjusts spacing with attributes so empty, excess and escaped cells stay on disk.
enum MarkdownSourceBlock {
    case table
    case footnote(marker: String)
    case nested

    func styled(_ source: String, fontSize: CGFloat) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: fontSize)
        let text = NSMutableAttributedString(string: source, attributes: [
            .font: font,
            .foregroundColor: NSColor.textColor,
            .noteBlockKind: BlockKind.plain,
            .noteVerbatimMarkdown: true
        ])
        let full = NSRange(location: 0, length: text.length)
        switch self {
        case .table:
            styleTable(text, range: full, fontSize: fontSize)
        case .footnote(let marker):
            let range = (source as NSString).range(of: marker)
            if range.location != NSNotFound {
                text.addAttributes([
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .noteFootnoteDefinition: marker
                ], range: range)
            }
        case .nested:
            text.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular),
                              range: full)
        }
        return text
    }

    private struct Cell {
        let range: NSRange
        let divider: Int
    }

    private func styleTable(_ text: NSMutableAttributedString, range: NSRange, fontSize: CGFloat) {
        let source = text.string as NSString
        let bodyFont = NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
        let headerFont = NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .semibold)
        text.addAttribute(.font, value: bodyFont, range: range)
        var rows: [[Cell]] = []
        var widths: [CGFloat] = []
        var offset = 0
        var row = 0
        while offset < source.length {
            var contentsEnd = 0
            var lineEnd = 0
            source.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd,
                                for: NSRange(location: offset, length: 0))
            let line = NSRange(location: offset, length: contentsEnd - offset)
            if row == 0 {
                text.addAttributes([.font: headerFont, .backgroundColor: NSColor.quaternaryLabelColor], range: line)
            } else if row == 1 {
                text.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: line)
            }
            let cells = cells(in: source, line: line)
            rows.append(cells)
            // Ignore the delimiter row when choosing widths. Its runs of hyphens are formatting.
            if row != 1 {
                for (column, cell) in cells.enumerated() {
                    let width = cellWidth(source, cell, font: row == 0 ? headerFont : bodyFont)
                    if column == widths.count { widths.append(width) }
                    else { widths[column] = max(widths[column], width) }
                }
            }
            offset = lineEnd
            row += 1
        }

        // Space the dividers with display attributes so the original cells remain editable.
        for (row, cells) in rows.enumerated() {
            for (column, cell) in cells.enumerated() where column < widths.count {
                let divider = NSRange(location: cell.divider, length: 1)
                text.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: divider)
                let width = cellWidth(source, cell, font: row == 0 ? headerFont : bodyFont)
                let padding = min(max(0, widths[column] - width), 180)
                if padding > 0, cell.divider > 0 {
                    let beforeDivider = source.rangeOfComposedCharacterSequence(at: cell.divider - 1)
                    text.addAttribute(.kern, value: padding, range: beforeDivider)
                }
            }
        }
    }

    /// GFM treats a backslash-escaped pipe as cell content, including inside code spans.
    private func cells(in text: NSString, line: NSRange) -> [Cell] {
        var cells: [Cell] = []
        var start = line.location
        var escaped = false
        for index in line.location..<NSMaxRange(line) {
            let character = text.character(at: index)
            if character == 0x7C, !escaped {
                let range = NSRange(location: start, length: index - start)
                let leadingPipe = start == line.location
                    && text.substring(with: range).allSatisfy(\.isWhitespace)
                if !leadingPipe { cells.append(Cell(range: range, divider: index)) }
                start = index + 1
            }
            escaped = character == 0x5C && !escaped
        }
        return cells
    }

    private func cellWidth(_ text: NSString, _ cell: Cell, font: NSFont) -> CGFloat {
        (text.substring(with: cell.range) as NSString).size(withAttributes: [.font: font]).width
    }
}
