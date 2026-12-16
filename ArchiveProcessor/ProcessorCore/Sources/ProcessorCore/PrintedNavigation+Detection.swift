import CoreGraphics
import Foundation

extension PrintedNavigation {
    struct DraftPage {
        let kind: Kind
        let pageIndex: Int
        let heading: Line?
        let entries: [DraftEntry]
    }

    struct DraftEntry {
        var title: String
        var depth = 0
        var lines: [Line]
        var references: [Locator]
        var see: String? = nil
    }

    struct Locator {
        let source: [SourceSpan]
        let folios: [Folio]
    }

    private struct Row {
        let lines: [Line]
        let box: CGRect
        let text: String
        let lineRanges: [NSRange]

        init(_ fragments: [Line]) {
            lines = fragments.sorted { $0.box.minX < $1.box.minX }
            box = lines.reduce(.null) { $0.union($1.box) }
            var joined = ""
            var ranges: [NSRange] = []
            for (index, line) in lines.enumerated() {
                if index > 0 { joined += line.box.minX - lines[index - 1].box.maxX >= 0.025 ? "  " : " " }
                ranges.append(NSRange(location: joined.utf16.count, length: line.text.utf16.count))
                joined += line.text
            }
            text = joined
            lineRanges = ranges
        }

        func source(for match: NSRange) -> [SourceSpan] {
            return zip(lines, lineRanges).compactMap { line, extent in
                let hit = NSIntersectionRange(match, extent)
                guard hit.length > 0 else { return nil }
                return SourceSpan(line: line, utf16Range: NSRange(location: hit.location - extent.location, length: hit.length))
            }
        }
    }

    static func sectionPages(in pages: [Page], pageCount: Int) -> [DraftPage] {
        var result: [DraftPage] = []
        for page in pages {
            let candidates = page.lines.compactMap { line -> (Kind, Line)? in
                guard (0.04...0.43).contains(line.box.midY) else { return nil }
                switch key(line.text).trimmingCharacters(in: .punctuationCharacters) {
                case "contents", "table of contents", "contents continued", "contents (continued":
                    return page.index <= min(pageCount / 2, max(12, pageCount / 3)) ? (.contents, line) : nil
                case "index", "general index", "subject index", "author index", "name index",
                     "index of names", "index continued", "index (continued":
                    return page.index >= pageCount / 2 ? (.index, line) : nil
                default: return nil
                }
            }
            guard candidates.count < 2 else { continue }
            let opener = candidates.first
            let previous = result.last.flatMap { $0.pageIndex == page.index - 1 ? $0.kind : nil }
            guard let kind = opener?.0 ?? previous else { continue }
            let body = page.lines.filter { line in
                line.box.midY > (opener?.1.box.maxY ?? 0.08) && line.box.midY < 0.965
                    && !isStandaloneMarginFolio(line, on: page.lines)
            }
            let entries = switch kind {
            case .contents: contents(in: rows(body), headed: opener != nil)
            case .index: index(in: columns(body), headed: opener != nil)
            }
            if let entries {
                result.append(DraftPage(kind: kind, pageIndex: page.index, heading: opener?.1, entries: entries))
            }
        }
        return result
    }

    private static func isStandaloneMarginFolio(_ line: Line, on page: [Line]) -> Bool {
        guard line.box.width < 0.10, Folio(clean(line.text)) != nil,
              let first = page.first, let last = page.last else { return false }
        let outermost = (line == first && line.box.midY <= 0.18) || (line == last && line.box.midY >= 0.82)
        return outermost && !page.contains { other in
            other != line && abs(other.box.midY - line.box.midY) <= max(0.003, line.box.height * 0.5)
                && hasLetter(other.text)
        }
    }

    private static func rows(_ lines: [Line]) -> [Row] {
        var groups: [[Line]] = []
        for line in lines {
            if let first = groups.last?.first,
               abs(first.box.midY - line.box.midY) <= max(0.003, min(first.box.height, line.box.height) * 0.5),
               groups[groups.count - 1].allSatisfy({ min($0.box.maxX, line.box.maxX) - max($0.box.minX, line.box.minX) <= 0.004 }) {
                groups[groups.count - 1].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups.map(Row.init)
    }

    private static func columns(_ lines: [Line]) -> [[Row]] {
        // Find persistent whitespace between neighboring columns. A spanning heading, short
        // alphabet divider, or a column ending early should not determine the gutter.
        let body = lines.filter { $0.box.width >= 0.12 }
        let cuts = (15...85).compactMap { step -> CGFloat? in
            let x = CGFloat(step) / 100
            let left = body.filter { $0.box.maxX <= x }
            let right = body.filter { $0.box.minX >= x }
            guard left.count >= 2, right.count >= 2, body.count - left.count - right.count <= body.count / 8 else { return nil }
            let overlap = left.filter { line in
                right.contains { abs(line.box.midY - $0.box.midY) <= max(0.015, line.box.height) }
            }
            return overlap.count >= 2 ? x : nil
        }
        // Use the center of each contiguous gutter, allowing more than two columns.
        var gutters: [[CGFloat]] = []
        for x in cuts {
            if let last = gutters.last?.last, x - last < 0.015 {
                gutters[gutters.count - 1].append(x)
            } else {
                gutters.append([x])
            }
        }
        let boundaries = gutters.map { $0[$0.count / 2] }
        var bins = Array(repeating: [Line](), count: boundaries.count + 1)
        for line in lines {
            if boundaries.contains(where: { line.box.minX < $0 - 0.01 && line.box.maxX > $0 + 0.01 }) { continue }
            let column = boundaries.firstIndex(where: { line.box.midX < $0 }) ?? boundaries.count
            bins[column].append(line)
        }
        return bins.map(rows)
    }

    private static let locatorToken = #"[\p{Nd}ivxlcdmIVXLCDMⅠ-ⅿ]+"#
    // Vision can read a single run of printed leader dots as both periods and ellipses.
    private static let leader = regex(#"(?:\s*[.·•…]){2,}\s*$|…\s*$"#)
    private static let tableCaption = regex(#"(?i)^table\s+(?:[ivxlcdm]+|\d+)\b"#)
    private static let chapterLabel = regex(#"(?i)^(?:chapter|part|book)\s+[ivxlcdm0-9]+\.?$"#)
    private static let stoppedSection = regex(#"(?i)^(?:bibliography|references|endnotes|appendix|chapter\s+\S+)\.?$"#)
    private static let indexLocator = locatorToken + #"(?:\s*[-–—−]\s*"# + locatorToken + ")?"
    private static let contentsTail = regex(#"(?i)(?:\b(?:pages?|pp?\.)\s+)?("# + indexLocator + #")\s*\.?\s*$"#)
    private static let indexList = indexLocator + #"(?:\s*[,;]\s*"# + indexLocator + ")*"
    private static let indexTail = regex(#"^(.+?)(?:\s*[,;]\s*|\s+)("# + indexList + #")[.,;]?\s*$"#)
    private static let wholeIndexList = regex("^(" + indexList + #")[.,;]?\s*$"#)
    private static let locator = regex("(" + locatorToken + #")(?:\s*[-–—−]\s*("# + locatorToken + "))?")
    private static let seeEntry = regex(#"(?i)^(.+?)[.,;]\s+see(?:\s+also)?\s+(.+?)\.?\s*$"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static func firstMatch(_ pattern: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    private static func capture(_ match: NSTextCheckingResult, _ group: Int, in text: String) -> String? {
        guard let range = Range(match.range(at: group), in: text) else { return nil }
        return String(text[range])
    }

    private static func withoutLeader(_ text: String) -> String {
        leader.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: "")
    }

    private static func hasLetter(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    private static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func key(_ text: String) -> String {
        clean(text).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                           locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func possibleTitle(_ text: String) -> Bool {
        hasLetter(text) && text.count <= 180 && firstMatch(tableCaption, in: text) == nil
    }

    private static func close(_ first: Row, _ second: Row) -> Bool {
        let gap = second.box.minY - first.box.maxY
        return gap >= -0.004 && gap <= max(0.008, min(first.box.height, second.box.height) * 0.85)
    }

    private static func joinTitle(_ first: String, _ second: String) -> String {
        first.hasSuffix("-") && second.first?.isLowercase == true
            ? String(first.dropLast()) + second
            : first + " " + second
    }

    private static func depth(at x: CGFloat, margins: inout [CGFloat]) -> Int {
        while let last = margins.last, x < last - 0.012 { margins.removeLast() }
        if margins.last.map({ x > $0 + 0.012 }) ?? true { margins.append(x) }
        return margins.count - 1
    }

    private static func contents(in body: [Row], headed: Bool) -> [DraftEntry]? {
        let rows = body.filter { key($0.text) != "page" }
        if rows.contains(where: { firstMatch(tableCaption, in: $0.text) != nil }) { return nil }
        // A title and its locator can be in one Vision observation or detached boxes on one row.
        let parsed = rows.map { row -> (title: String, reference: Locator, leader: Bool, separated: Bool)? in
            guard firstMatch(chapterLabel, in: row.text) == nil,
                  let tail = firstMatch(contentsTail, in: row.text), let suffix = Range(tail.range, in: row.text),
                  let reference = references(in: row, range: tail.range(at: 1))?.first else { return nil }
            let prefix = String(row.text[..<suffix.lowerBound])
            let dotted = firstMatch(leader, in: prefix) != nil
            let title = clean(withoutLeader(prefix))
            let detachedRange = title.isEmpty && row.box.minX >= 0.65 && reference.folios.count > 1
            guard detachedRange || ((dotted || prefix.last?.isWhitespace == true) && possibleTitle(title)) else { return nil }
            let separated = prefix.suffix(2).count == 2 && prefix.suffix(2).allSatisfy(\.isWhitespace)
            return (title, reference, dotted, separated)
        }
        let candidates = rows.indices.filter { parsed[$0] != nil }
        let aligned = candidates.map { rows[$0].box.maxX }
        let chapters = rows.indices.filter { abs(rows[$0].box.midX - 0.5) < 0.16 &&
            firstMatch(chapterLabel, in: rows[$0].text) != nil }
        var lastLocator = -1
        var entries: [DraftEntry] = []
        var margins: [CGFloat] = []
        var explicit = 0
        for index in candidates {
            guard let hit = parsed[index] else { continue }
            let row = rows[index]
            let peers = aligned.filter { abs($0 - row.box.maxX) <= 0.024 }.count
            guard hit.leader || peers >= 2 else { continue }
            var title = hit.title
            var start = index
            var fragments: [String] = []
            var preceding = index
            while !title.isEmpty, preceding > 0, parsed[preceding - 1] == nil, close(rows[preceding - 1], rows[preceding]),
                  rows[preceding - 1].box.minX <= row.box.minX + 0.012 {
                preceding -= 1
                let prefix = clean(rows[preceding].text)
                guard possibleTitle(prefix), firstMatch(stoppedSection, in: prefix) == nil, prefix.last != ":" else { break }
                fragments.append(prefix)
                if row.box.minX >= rows[preceding].box.minX + 0.012 {
                    title = fragments.reduce(hit.title) { joinTitle($1, $0) }
                    start = preceding
                    break
                }
            }
            let titleX = rows[start].box.minX
            if chapters.count >= 2, let chapter = chapters.last(where: { $0 > lastLocator && $0 < start }) {
                if chapter == start - 1 {
                    start = chapter
                } else if index >= chapter + 3 {
                    // Older contents pages can put the locator after a chapter synopsis.
                    let heading = rows[chapter + 1]
                    var subtitle = clean(heading.text)
                    let possibleTail = rows[chapter + 2]
                    let tailText = clean(possibleTail.text)
                    if abs(possibleTail.box.midX - rows[chapter].box.midX) < 0.08,
                       close(heading, possibleTail), tailText == tailText.uppercased(), possibleTitle(tailText) {
                        subtitle = joinTitle(subtitle, tailText)
                    }
                    if abs(heading.box.midX - rows[chapter].box.midX) < 0.08, possibleTitle(subtitle),
                       rows[(chapter + 2)..<index].contains(where: { $0.box.width >= 0.55 }) {
                        title = subtitle.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
                        start = chapter
                    }
                }
            }
            guard !title.isEmpty else { continue }
            if hit.leader || hit.separated || chapters.contains(start) { explicit += 1 }
            lastLocator = index
            let x = start < index && chapters.contains(start) ? (margins.first ?? titleX) : titleX
            entries.append(DraftEntry(title: title, depth: depth(at: x, margins: &margins),
                                      lines: rows[start...index].flatMap(\.lines), references: [hit.reference]))
        }
        let used = entries.reduce(0) { $0 + $1.lines.count }
        guard entries.count >= (headed ? 2 : 3),
              used * 5 >= rows.reduce(0, { $0 + $1.lines.count }) * (headed ? 3 : 4),
              headed || explicit >= 2 else { return nil }
        let folios = entries.compactMap { $0.references.first?.folios.first }
        guard zip(folios, folios.dropFirst()).allSatisfy({ a, b in
            a.style == b.style ? a.number <= b.number : a.style == .roman
        }), Set(folios).count >= 2 else { return nil }
        return entries
    }

    private static func index(in columns: [[Row]], headed: Bool) -> [DraftEntry]? {
        let allRows = columns.flatMap { $0 }
        if allRows.contains(where: { firstMatch(tableCaption, in: $0.text) != nil || firstMatch(stoppedSection, in: $0.text) != nil }) { return nil }
        var entries: [DraftEntry] = []
        for column in columns { entries += indexEntries(in: column) }
        let mainKeys = entries.filter { $0.depth == 0 }.map {
            key($0.title).trimmingCharacters(in: .punctuationCharacters)
        }
        let comparisons = Array(zip(mainKeys, mainKeys.dropFirst()))
        let ordered = comparisons.count { $0 <= $1 }
        let linked = entries.count { !$0.references.isEmpty }
        let used = entries.reduce(0) { $0 + $1.lines.count }
        let bodyCount = allRows.filter { !isDivider($0) }.reduce(0) { $0 + $1.lines.count }
        guard linked >= (headed ? 2 : 3), Set(mainKeys).count >= 2, ordered * 5 >= comparisons.count * 4,
              used * 5 >= bodyCount * (headed ? 3 : 4) else { return nil }
        return entries
    }

    private static func isDivider(_ row: Row) -> Bool {
        row.box.width < 0.09 && clean(row.text).count == 1 && hasLetter(row.text)
    }

    private static func indexEntries(in rows: [Row]) -> [DraftEntry] {
        let rightEdge = rows.map(\.box.maxX).max() ?? 1
        var entries: [DraftEntry] = []
        var margins: [CGFloat] = []
        var pending: [Row] = []
        var previous: Row?
        for row in rows {
            defer { previous = row }
            if isDivider(row) {
                pending.removeAll()
                continue
            }
            if let match = firstMatch(wholeIndexList, in: row.text),
               let previous, close(previous, row), let extra = references(in: row, range: match.range(at: 1)) {
                if let last = entries.last, !last.references.isEmpty, let origin = last.lines.first,
                   row.box.minX >= origin.box.minX + 0.012,
                   last.lines.suffix(previous.lines.count) == previous.lines[...] {
                    entries[entries.count - 1].lines += row.lines
                    entries[entries.count - 1].references += extra
                    continue
                }
                if let head = pending.first, row.box.minX >= head.box.minX + 0.012 {
                    let title = pending.map { clean($0.text) }.joined(separator: " ")
                        .trimmingCharacters(in: CharacterSet(charactersIn: ",; "))
                    let level = depth(at: head.box.minX, margins: &margins)
                    entries.append(DraftEntry(title: title, depth: level, lines: pending.flatMap(\.lines) + row.lines,
                                              references: extra))
                    pending.removeAll()
                    continue
                }
            }
            guard var entry = indexEntry(for: row) else {
                if let last = pending.last, !close(last, row) { pending.removeAll() }
                if possibleTitle(clean(row.text)) { pending.append(row) } else { pending.removeAll() }
                continue
            }
            var x = row.box.minX
            if let head = pending.first, let tail = pending.last, close(tail, row),
               row.box.minX >= head.box.minX + 0.012 {
                let title = clean(head.text)
                let wraps = !title.hasSuffix(":") && (title.hasSuffix(",") || tail.box.maxX >= rightEdge - 0.028
                    || clean(tail.text).hasSuffix("-"))
                if wraps {
                    for prefix in pending.reversed() { entry.title = joinTitle(clean(prefix.text), entry.title) }
                    entry.lines = pending.flatMap(\.lines) + entry.lines
                    x = head.box.minX
                } else if pending.count == 1 {
                    let level = depth(at: head.box.minX, margins: &margins)
                    entries.append(DraftEntry(title: title.trimmingCharacters(in: CharacterSet(charactersIn: ":")),
                                              depth: level, lines: head.lines, references: []))
                }
            }
            pending.removeAll()
            entry.depth = depth(at: x, margins: &margins)
            entries.append(entry)
        }
        return entries
    }

    private static func indexEntry(for row: Row) -> DraftEntry? {
        if let match = firstMatch(seeEntry, in: row.text),
           let title = capture(match, 1, in: row.text), let see = capture(match, 2, in: row.text),
           possibleTitle(clean(title)) {
            return DraftEntry(title: clean(title), lines: row.lines, references: [], see: clean(see))
        }
        guard let match = firstMatch(indexTail, in: row.text), let head = capture(match, 1, in: row.text),
              let refs = references(in: row, range: match.range(at: 2)) else { return nil }
        let title = clean(withoutLeader(head)).trimmingCharacters(in: CharacterSet(charactersIn: ",; "))
        // Names frequently end with an honorific or initial (e.g. "Darwin, C., 9").
        let explicitSeparator = (row.text as NSString).substring(to: match.range(at: 2).location)
            .trimmingCharacters(in: .whitespaces).hasSuffix(",")
        guard possibleTitle(title), title.count <= 140, !title.hasSuffix("?"),
              !title.hasSuffix(".") || explicitSeparator else { return nil }
        return DraftEntry(title: title, lines: row.lines, references: refs)
    }

    private static func references(in row: Row, range: NSRange) -> [Locator]? {
        var result: [Locator] = []
        for match in locator.matches(in: row.text, range: range) {
            guard let token = capture(match, 1, in: row.text), let start = Folio(token) else { return nil }
            var last = start.number
            if let end = capture(match, 2, in: row.text) {
                // Printed indexes often elide the leading digits (123–5, 198–02).
                let tail = end.precomposedStringWithCompatibilityMapping
                if start.style == .arabic, tail.count < start.label.count,
                   tail.utf8.allSatisfy({ (48...57).contains($0) }), let suffix = Int(tail) {
                    let magnitude = (0..<tail.count).reduce(1) { value, _ in value * 10 }
                    last = (start.number / magnitude) * magnitude + suffix
                    if last < start.number {
                        // A single digit cannot establish a new decade (e.g. OCR "172–1").
                        // A zero-padded suffix at the boundary can explicitly mark a rollover.
                        guard tail.count >= 2, tail.hasPrefix("0"), start.number % magnitude >= magnitude - 10
                        else { return nil }
                        last += magnitude
                    }
                } else {
                    guard let finish = Folio(end), finish.style == start.style else { return nil }
                    last = finish.number
                }
            }
            guard last >= start.number, last - start.number <= 1000, last <= 99_999 else { return nil }
            let folios = (start.number...last).map { Folio(style: start.style, number: $0) }
            result.append(Locator(source: row.source(for: match.range), folios: folios))
        }
        return result.isEmpty ? nil : result
    }
}
