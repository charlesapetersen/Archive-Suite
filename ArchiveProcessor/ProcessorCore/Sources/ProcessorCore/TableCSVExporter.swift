import CoreGraphics
import Foundation

/// W49.proc-table-csv: extracts tabular data from a form or table page into RFC 4180 CSV.
///
/// Extraction runs in priority order:
/// 1. Explicit Markdown pipe tables (`| Col A | Col B |`) from OCR text.
/// 2. Explicit HTML `<table>` markup (`<tr>`, `<th>`, `<td>`, `colspan`) from OCR text.
/// 3. Geometric 2-D column-cluster reconstruction from normalized top-left Vision/PDF lines
///    (only when `>= 2` columns and `>= 2` multi-column rows are detected, so single-column prose
///    abstains cleanly).
public enum TableCSVExporter {
    public enum Source: String, Equatable, Sendable {
        case markdownTable
        case htmlTable
        case geometricColumns
    }

    public struct Result: Equatable, Sendable {
        public let csv: String
        public let rows: [[String]]
        public let rowCount: Int
        public let columnCount: Int
        public let source: Source

        public init(csv: String, rows: [[String]], source: Source) {
            self.csv = csv
            self.rows = rows
            self.rowCount = rows.count
            self.columnCount = rows.map(\.count).max() ?? 0
            self.source = source
        }
    }

    /// Extracts a table as RFC 4180 CSV from OCR text and/or normalized top-left page lines.
    /// Returns `nil` when no confident table structure is present (e.g. ordinary prose).
    public static func extract(
        text: String,
        lines: [PrintedNoteLinks.Line] = [],
        includeUTF8BOM: Bool = false
    ) -> Result? {
        if let mdRows = parseMarkdownTable(from: text) {
            let norm = normalizeRows(mdRows)
            return Result(csv: serializeCSV(norm, includeBOM: includeUTF8BOM), rows: norm, source: .markdownTable)
        }
        if let htmlRows = parseHTMLTable(from: text) {
            let norm = normalizeRows(htmlRows)
            return Result(csv: serializeCSV(norm, includeBOM: includeUTF8BOM), rows: norm, source: .htmlTable)
        }
        if let geoRows = parseGeometricTable(from: lines) {
            let norm = normalizeRows(geoRows)
            return Result(csv: serializeCSV(norm, includeBOM: includeUTF8BOM), rows: norm, source: .geometricColumns)
        }
        return nil
    }

    /// W49.proc-table-csv-verify: the CSV that goes with an output PDF, beside it under the same name.
    public static func csvURL(for pdf: URL) -> URL {
        pdf.deletingPathExtension().appendingPathExtension("csv")
    }

    /// W49.proc-table-csv-verify (S-085): one CSV for a merged document, its pages' tables in page order. A page whose
    /// first row repeats the first page's header (a table continued over the page) gives its rows only. Nil when no page
    /// has a table.
    public static func combine(_ pages: [String]) -> String? {
        let tables = pages.map { $0.hasPrefix("\u{FEFF}") ? String($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
        guard let first = tables.first else { return nil }
        let header = first.prefix { $0 != "\n" }
        // A header with a quoted field may hold a line break: never cut one.
        let dropsHeader = !header.contains("\"")
        var out = first.hasSuffix("\n") ? first : first + "\n"
        for table in tables.dropFirst() {
            var body = Substring(table)
            if dropsHeader, body.prefix(while: { $0 != "\n" }) == header {
                body = body.dropFirst(header.count).drop(while: { $0 == "\n" })
            }
            guard !body.isEmpty else { continue }
            out += String(body)
            if !body.hasSuffix("\n") { out += "\n" }
        }
        return out
    }

    /// RFC 4180 CSV serialization (double-quote fields containing `,`, `"`, `\n`, or `\r`).
    public static func serializeCSV(_ rows: [[String]], includeBOM: Bool = false) -> String {
        let prefix = includeBOM ? "\u{FEFF}" : ""
        let body = rows.map { row in
            row.map(escapeCSVField).joined(separator: ",")
        }.joined(separator: "\n")
        return prefix + body + (body.isEmpty ? "" : "\n")
    }

    private static func escapeCSVField(_ field: String) -> String {
        let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func normalizeRows(_ rows: [[String]]) -> [[String]] {
        let width = rows.map(\.count).max() ?? 0
        guard width >= 2 else { return rows }
        return rows.map { row in
            if row.count == width { return row }
            return row + Array(repeating: "", count: width - row.count)
        }
    }

    // MARK: - 1. Markdown Pipe Tables

    private static func parseMarkdownTable(from text: String) -> [[String]]? {
        let rawLines = text.components(separatedBy: .newlines)
        var bestBlock: [[String]] = []
        var current: [[String]] = []

        func flush() {
            if current.count >= 2, (current.map(\.count).max() ?? 0) >= 2 {
                if current.count > bestBlock.count { bestBlock = current }
            }
            current.removeAll(keepingCapacity: true)
        }

        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("|") else {
                flush()
                continue
            }
            let cells = splitPipeRow(trimmed)
            guard cells.count >= 2 else {
                flush()
                continue
            }
            // Skip Markdown alignment separator rows like `| --- | :---: | ---: |`.
            if cells.allSatisfy({ isMarkdownSeparatorCell($0) }) {
                continue
            }
            current.append(cells)
        }
        flush()
        return bestBlock.count >= 2 ? bestBlock : nil
    }

    private static func splitPipeRow(_ line: String) -> [String] {
        var s = line
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
        var cells: [String] = []
        var buf = ""
        var escaped = false
        for ch in s {
            if escaped {
                buf.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(buf.trimmingCharacters(in: .whitespaces))
                buf.removeAll(keepingCapacity: true)
            } else {
                buf.append(ch)
            }
        }
        if escaped { buf.append("\\") }
        cells.append(buf.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func isMarkdownSeparatorCell(_ cell: String) -> Bool {
        let t = cell.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        return t.allSatisfy { $0 == "-" || $0 == ":" || $0 == "=" } && t.contains("-")
    }

    // MARK: - 2. HTML Tables

    private static func parseHTMLTable(from text: String) -> [[String]]? {
        let lower = text.lowercased()
        guard lower.contains("<table"), lower.contains("<tr") else { return nil }
        var rows: [[String]] = []
        for trMatch in text.matches(of: #/(?is)<tr\b[^>]*>(.*?)</tr>/#) {
            let inner = String(trMatch.1)
            var row: [String] = []
            for cellMatch in inner.matches(of: #/(?is)<t[dh]\b([^>]*)>(.*?)</t[dh]>/#) {
                let attrs = String(cellMatch.1)
                let rawCell = String(cellMatch.2)
                let cleaned = decodeHTMLEntities(stripHTMLTags(rawCell))
                    .replacing(#/\s+/#, with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let colspan = parseColspan(attrs)
                row.append(cleaned)
                if colspan > 1 {
                    for _ in 1..<colspan { row.append("") }
                }
            }
            if !row.isEmpty { rows.append(row) }
        }
        let maxCols = rows.map(\.count).max() ?? 0
        return rows.count >= 2 && maxCols >= 2 ? rows : nil
    }

    private static func parseColspan(_ attrs: String) -> Int {
        guard let m = attrs.firstMatch(of: #/(?i)colspan\s*=\s*["']?([0-9]+)["']?/#),
              let n = Int(m.1), (1...20).contains(n) else { return 1 }
        return n
    }

    private static func stripHTMLTags(_ s: String) -> String {
        s.replacing(#/<[^>]+>/#, with: " ")
    }

    private static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    // MARK: - 3. Geometric Column-Cluster Table Reconstruction

    private static func parseGeometricTable(from lines: [PrintedNoteLinks.Line]) -> [[String]]? {
        let usable = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard usable.count >= 4 else { return nil }

        // Group lines into visual rows by overlapping vertical center.
        let sorted = usable.sorted { a, b in
            if abs(a.box.midY - b.box.midY) <= max(a.box.height, b.box.height) * 0.55 {
                return a.box.minX < b.box.minX
            }
            return a.box.midY < b.box.midY
        }
        var visualRows: [[PrintedNoteLinks.Line]] = []
        for ln in sorted {
            if let lastIdx = visualRows.indices.last {
                let row = visualRows[lastIdx]
                let rowMidY = row.map(\.box.midY).reduce(0, +) / CGFloat(row.count)
                let rowH = row.map(\.box.height).max() ?? ln.box.height
                if abs(ln.box.midY - rowMidY) <= max(rowH, ln.box.height) * 0.55 {
                    visualRows[lastIdx].append(ln)
                    continue
                }
            }
            visualRows.append([ln])
        }
        for i in visualRows.indices {
            visualRows[i].sort { $0.box.minX < $1.box.minX }
        }

        // Require at least 2 multi-cell rows (>= 2 horizontally separated cells) to distinguish
        // a real table/form from single-column prose.
        let multiCellRows = visualRows.filter { row in
            guard row.count >= 2 else { return false }
            return zip(row, row.dropFirst()).contains { $1.box.minX - $0.box.maxX >= 0.015 }
        }
        guard multiCellRows.count >= 2 else { return nil }

        // Cluster cell left-edges (`minX`) into column anchors (tolerance 0.045 normalized width).
        let allStarts = multiCellRows.flatMap { $0.map(\.box.minX) }.sorted()
        var clusters: [[CGFloat]] = []
        for x in allStarts {
            if let last = clusters.last, abs(x - (last.reduce(0, +) / CGFloat(last.count))) <= 0.045 {
                clusters[clusters.count - 1].append(x)
            } else {
                clusters.append([x])
            }
        }
        let colAnchors = clusters.filter { $0.count >= 2 }.map { $0.reduce(0, +) / CGFloat($0.count) }
        guard colAnchors.count >= 2 else { return nil }

        // Project every visual row into the discovered column bins.
        var tableRows: [[String]] = []
        for row in visualRows {
            var cells = Array(repeating: "", count: colAnchors.count)
            for item in row {
                let bestCol = colAnchors.indices.min {
                    abs(item.box.minX - colAnchors[$0]) < abs(item.box.minX - colAnchors[$1])
                } ?? 0
                let piece = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if cells[bestCol].isEmpty {
                    cells[bestCol] = piece
                } else {
                    cells[bestCol] += " " + piece
                }
            }
            if cells.contains(where: { !$0.isEmpty }) {
                tableRows.append(cells)
            }
        }
        let populatedMultiRows = tableRows.filter { $0.filter({ !$0.isEmpty }).count >= 2 }.count
        return tableRows.count >= 2 && populatedMultiRows >= 2 ? tableRows : nil
    }
}
