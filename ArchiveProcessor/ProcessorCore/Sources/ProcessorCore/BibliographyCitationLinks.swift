import CoreGraphics
import Foundation

/// Links parenthetical author-date citations (e.g. "(Tversky and Kahneman 1981, pp. 453-458)")
/// to their matching bibliography entries using only already-read text-layer lines (zero extra Vision/ML).
public enum BibliographyCitationLinks {
    public struct Entry: Equatable, Sendable {
        public let pageIndex: Int
        public let leadKey: String
        public let year: String          // e.g. "1981" or "1981a"
        public let bareYear: String      // e.g. "1981"
        public let searchText: String    // folded lowercased entry header for co-author disambiguation
        public let box: CGRect           // normalized top-left origin
        public let toPDF: CGAffineTransform
        /// The year is printed in parentheses, "Berlin, I. (1958)." (author-date with a comma before the year).
        public let yearInParentheses: Bool
    }

    /// W49.proc-note-link-rules-verify (S-092): what the bibliography says about how its citations read.
    struct Index {
        var byExact: [String: [Entry]] = [:]
        var byBare: [String: [Entry]] = [:]
        /// Most entries print the year in parentheses, the style whose body citations read "(Berlin, 1958)". In the
        /// other author-date style a citation reads "(Berlin 1958)", and "(Berlin, 1958)" is a place and a date.
        var commaCitations = false
        /// Words printed as a place of publication ("Berlin: Springer", "Washington, DC:"): a citation led by one may be
        /// the place, not the author.
        var imprintPlaces: Set<String> = []
        /// The folded authors (before the first comma or period) of entry headers that could not be parsed: their
        /// entries are not in the index, so a citation of one of them could be matched to another of that name.
        var unparsedHeaders: [String] = []
    }

    public static func find(in pages: [PrintedNoteLinks.Page], unread: Set<Int> = []) -> [PrintedNoteLinks.Link] {
        let ordered = pages.sorted { $0.index < $1.index }
        guard ordered.count >= 2,
              let (bibStart, openerLine) = bibliographyOpener(in: ordered) else { return [] }
        // Abstain when any bibliography page is unread (partial reference list could hide disambiguating entries).
        let startPageIndex = ordered[bibStart].index
        guard !unread.contains(where: { $0 >= startPageIndex }) else { return [] }

        let parsed = parseEntries(in: ordered, start: bibStart, openerLine: openerLine)
        let entries = parsed.entries
        guard entries.count >= 2 else { return [] }

        // Index by (leadKey, year) and (leadKey, bareYear) for O(1) lookup with exact ambiguity checking.
        var index = Index(imprintPlaces: parsed.imprintPlaces, unparsedHeaders: parsed.unparsedHeaders)
        for entry in entries {
            index.byExact["\(entry.leadKey)|\(entry.year)", default: []].append(entry)
            index.byBare["\(entry.leadKey)|\(entry.bareYear)", default: []].append(entry)
        }
        index.commaCitations = entries.filter(\.yearInParentheses).count * 2 > entries.count

        let bodyPages = ordered[..<bibStart]
        var links: [PrintedNoteLinks.Link] = []
        for page in bodyPages {
            let cols = PrintedNoteLinks.splitColumns(in: page)
            let regions = cols.isEmpty ? [page] : cols
            for col in regions {
                links += citations(in: col, sourcePage: page, index: index)
            }
        }
        return links
    }

    // MARK: - Bibliography Section Detection & Parsing

    private static let bibHeadings: Set<String> = [
        "references", "bibliography", "works cited", "literature cited",
        "selected bibliography", "references cited", "reference list",
    ]

    private static let stopHeadings: Set<String> = [
        "index", "appendix", "appendices", "copyright and use", "about the author",
    ]

    private static func bibliographyOpener(in pages: [PrintedNoteLinks.Page]) -> (Int, Int)? {
        let half = max(1, pages.count / 2)
        var hits: [(Int, Int)] = []
        for i in half..<pages.count {
            let lines = pages[i].lines
            for j in lines.indices {
                let line = lines[j]
                guard (0.04...0.85).contains(line.box.minY),
                      bibHeadings.contains(foldKey(line.text)),
                      isIsolated(j, in: lines) else { continue }
                hits.append((i, j))
            }
        }
        return hits.count == 1 ? hits.first : nil
    }

    private static func isIsolated(_ i: Int, in lines: [PrintedNoteLinks.Line]) -> Bool {
        let box = lines[i].box
        let before = i == 0 ? box.minY : box.minY - lines[i - 1].box.maxY
        let after = i + 1 == lines.count ? 1 - box.maxY : lines[i + 1].box.minY - box.maxY
        return before >= box.height * 0.4 && after >= box.height * 0.35
    }

    private static func parseEntries(in pages: [PrintedNoteLinks.Page], start: Int, openerLine: Int)
        -> (entries: [Entry], imprintPlaces: Set<String>, unparsedHeaders: [String]) {
        var entries: [Entry] = []
        var imprintPlaces = Set<String>()
        var unparsedHeaders: [String] = []
        var lastAuthorPrefix = ""

        for i in start..<pages.count {
            let page = pages[i]
            let cols = PrintedNoteLinks.splitColumns(in: page)
            let regions = cols.isEmpty ? [page] : cols
            for (cIdx, col) in regions.enumerated() {
                let drop = (i == start && cIdx == 0) ? openerLine + 1 : 0
                let bodyLines = Array(col.lines.dropFirst(min(drop, col.lines.count)))
                    .filter { (0.06...0.96).contains($0.box.midY) }
                guard !bodyLines.isEmpty else { continue }

                let xs = bodyLines.map(\.box.minX).sorted()
                let leftMargin = xs[xs.count / 10]
                let heights = bodyLines.map(\.box.height).sorted()
                let medH = heights[heights.count / 2]

                // Group lines into hanging-indent / paragraph-separated bibliography entries.
                var groups: [[PrintedNoteLinks.Line]] = []
                for (idx, line) in bodyLines.enumerated() {
                    if stopHeadings.contains(foldKey(line.text)), isIsolated(idx, in: bodyLines) {
                        return (entries, imprintPlaces, unparsedHeaders)
                    }
                    let atLeft = line.box.minX <= leftMargin + 0.018
                    let hasGap = idx > 0 && (line.box.minY - bodyLines[idx - 1].box.maxY) >= medH * 0.35
                    let prevIndented = idx > 0 && bodyLines[idx - 1].box.minX > leftMargin + 0.018
                    let trimmed = line.text.trimmingCharacters(in: .whitespaces)
                    let startsEntryText = trimmed.first?.isUppercase == true ||
                        trimmed.hasPrefix("—") || trimmed.hasPrefix("---") || trimmed.hasPrefix("___")
                    if groups.isEmpty || (atLeft && startsEntryText && (prevIndented || hasGap || idx == 0 || looksLikeAuthorStart(trimmed))) {
                        groups.append([line])
                    } else {
                        groups[groups.count - 1].append(line)
                    }
                }

                for group in groups {
                    guard let firstLine = group.first else { continue }
                    let rawJoined = group.prefix(4).map(\.text).joined(separator: " ")
                    var header = rawJoined.trimmingCharacters(in: .whitespaces)
                    // Repeated-author dash ("———. 1985.") inherits previous entry's author.
                    if let dashMatch = header.prefixMatch(of: #/^(?:[—–_-]{2,})\.?\s*/#), !lastAuthorPrefix.isEmpty {
                        header = lastAuthorPrefix + " " + String(header[dashMatch.range.upperBound...])
                    }
                    imprintPlaces.formUnion(imprintPlaceWords(in: header))
                    guard let parsed = parseEntryHeader(header) else {
                        let trimmed = header.trimmingCharacters(in: .whitespaces)
                        if looksLikeAuthorStart(trimmed),
                           let lead = trimmed.split(whereSeparator: { $0 == "," || $0 == "." }).first {
                            unparsedHeaders.append(foldKey(String(lead)))
                        }
                        continue
                    }
                    if !parsed.authorPrefix.isEmpty {
                        lastAuthorPrefix = parsed.authorPrefix
                    }
                    entries.append(Entry(
                        pageIndex: page.index,
                        leadKey: parsed.leadKey,
                        year: parsed.year,
                        bareYear: parsed.bareYear,
                        searchText: foldKey(header),
                        box: firstLine.box,
                        toPDF: page.toPDF,
                        yearInParentheses: parsed.yearInParentheses
                    ))
                }
            }
        }
        return (entries, imprintPlaces, unparsedHeaders)
    }

    /// S-092: the place of publication in an entry header: a sentence after the year and the title that opens with
    /// "Place:" or "Place, DC:" before a publisher ("Oxford: Clarendon", "New York: Knopf"). A title's own colon
    /// ("Truman: A Life") is the first sentence after the year and is not read as a place.
    private static func imprintPlaceWords(in header: String) -> Set<String> {
        guard let year = header.firstMatch(of: #/\b(?:1[5-9][0-9]{2}|20[0-9]{2})[a-z]?\)?\.?/#) else { return [] }
        let sentences = header[year.range.upperBound...].components(separatedBy: ". ")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var places = Set<String>()
        for sentence in sentences.dropFirst() {
            guard let m = sentence.prefixMatch(of: #/((?:[A-ZÀ-ÖØ-Þ][a-zà-öø-ÿ'’]+\s)*[A-ZÀ-ÖØ-Þ][a-zà-öø-ÿ'’]+)(?:,\s*[A-Z]\.?\s?[A-Z]\.?)?\s*:\s+\p{Lu}/#)
            else { continue }
            let place = String(m.1)
            places.insert(foldKey(place))
            if let last = place.split(separator: " ").last { places.insert(foldKey(String(last))) }
        }
        return places
    }

    private static func looksLikeAuthorStart(_ text: String) -> Bool {
        // "Surname, First" or "World Bank. 2004" or "Tversky, A., and D. Kahneman"
        if text.prefixMatch(of: #/^[A-ZÀ-ÖØ-Þ][A-Za-zÀ-ÖØ-öø-ÿ'’-]+(?: [A-ZÀ-ÖØ-Þ][A-Za-zÀ-ÖØ-öø-ÿ'’-]+){0,2},\s+/#) != nil {
            return true
        }
        if text.prefixMatch(of: #/^[A-ZÀ-ÖØ-Þ][A-Za-zÀ-ÖØ-öø-ÿ'’&.\- ]{2,40}\.?\s+\(?(?:1[5-9]|20)[0-9]{2}[a-z]?\)?/#) != nil {
            return true
        }
        return false
    }

    private static func parseEntryHeader(_ text: String)
        -> (leadKey: String, year: String, bareYear: String, authorPrefix: String, yearInParentheses: Bool)? {
        // Find first plausible publication year (1500..2099) with optional single-letter suffix (1981a).
        guard let ym = text.firstMatch(of: #/\b(1[5-9][0-9]{2}|20[0-9]{2})([a-z])?\b/#) else {
            return nil
        }
        let bareYear = String(ym.1)
        let suffix = ym.2.map(String.init) ?? ""
        let year = bareYear + suffix
        let beforeYear = String(text[..<ym.range.lowerBound])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "([.,:;")))
        guard !beforeYear.isEmpty, beforeYear.count <= 140 else { return nil }

        // Lead key: surname before first comma (e.g. "Tversky, Amos" -> "tversky"), or corporate author phrase.
        let leadRaw: String
        if let comma = beforeYear.firstIndex(of: ",") {
            leadRaw = String(beforeYear[..<comma])
        } else if let period = beforeYear.firstIndex(of: ".") {
            leadRaw = String(beforeYear[..<period])
        } else {
            leadRaw = beforeYear
        }
        let leadKey = foldKey(leadRaw)
        guard leadKey.count >= 2, leadKey.contains(where: \.isLetter) else { return nil }
        let inParentheses = text[..<ym.range.lowerBound].last == "("
        return (leadKey, year, bareYear, beforeYear, inParentheses)
    }

    // MARK: - Body Citation Scanning

    private static func citations(
        in col: PrintedNoteLinks.Page,
        sourcePage: PrintedNoteLinks.Page,
        index: Index
    ) -> [PrintedNoteLinks.Link] {
        guard !col.lines.isEmpty else { return [] }
        // Concatenate lines in reading order with tracked UTF-16/String offsets to support wrapped citations.
        var joined = ""
        var spans: [(line: PrintedNoteLinks.Line, start: Int, end: Int)] = []
        var cursor = 0
        for line in col.lines {
            let t = line.text
            let len = t.count
            spans.append((line: line, start: cursor, end: cursor + len))
            joined += t
            joined += " "
            cursor += len + 1
        }

        let chars = Array(joined)
        var links: [PrintedNoteLinks.Link] = []
        var pos = 0
        while pos < chars.count {
            guard chars[pos] == "(" else { pos += 1; continue }
            // Find matching ')' without nested '(' within 240 chars.
            var close = pos + 1
            var foundClose = -1
            while close < min(chars.count, pos + 240) {
                if chars[close] == "(" { break }
                if chars[close] == ")" { foundClose = close; break }
                close += 1
            }
            guard foundClose > pos + 5 else { pos += 1; continue }

            let insideStart = pos + 1
            let inside = String(chars[insideStart..<foundClose])
            // Split grouped citations on ';', tracking exact character offset for each clause.
            var clauseStart = insideStart
            let parts = inside.split(separator: ";", omittingEmptySubsequences: false)
            let isStandalone = parts.count == 1
            // S-092: a group in which a "Name, Year" clause names no entry ("(Berlin, 1958; Cuba, 1962)") reads as
            // places and dates: none of its "Name, Year" clauses is linked.
            let placesAndDates = !isStandalone && parts.contains { part in
                let clause = part.trimmingCharacters(in: .whitespaces)
                return isCommaYearClause(clause) && matchCitationClause(clause, index: index) == nil
            }
            for part in parts {
                let partStr = String(part)
                let leadingWS = partStr.prefix(while: \.isWhitespace).count
                let trimmed = partStr.trimmingCharacters(in: .whitespaces)
                if !(placesAndDates && isCommaYearClause(trimmed)),
                   let match = matchCitationClause(trimmed, index: index, isStandalone: isStandalone) {
                    let absStart = clauseStart + leadingWS + match.relOffset
                    let absEnd = absStart + match.relLen
                    if let box = subBox(for: absStart..<absEnd, in: spans) {
                        links.append(PrintedNoteLinks.Link(
                            source: sourcePage.index,
                            marker: box.applying(sourcePage.toPDF),
                            target: match.entry.pageIndex,
                            note: match.entry.box.applying(match.entry.toPDF)
                        ))
                    }
                }
                clauseStart += partStr.count + 1 // +1 for ';'
            }
            pos = foundClose + 1
        }
        return links
    }

    /// "Berlin, 1958" or "see Berlin, 1958a": a single name, a comma, then a year (S-092).
    private static func isCommaYearClause(_ clause: String) -> Bool {
        clause.firstMatch(of: #/^(?:[a-z.,\s]+\s)?[A-ZÀ-ÖØ-Þ][A-Za-zÀ-ÖØ-öø-ÿ'’\-]+,\s*(1[5-9][0-9]{2}|20[0-9]{2})[a-z]?(?![0-9A-Za-z])/#) != nil
    }

    private static func matchCitationClause(
        _ clause: String,
        index: Index,
        isStandalone: Bool = false
    ) -> (entry: Entry, relOffset: Int, relLen: Int)? {
        guard clause.count >= 5, !clause.contains("="), !clause.contains("<"), !clause.contains(">"), !clause.contains("%") else {
            return nil
        }
        var working = clause
        var offset = 0
        if let sig = working.lowercased().prefixMatch(of: #/^(?:(?:see(?:\s+also)?|cf\.?|e\.g\.?,?|for\s+example,?|cited\s+in|compare|following|esp\.?|also)\s+)+/#) {
            let dropCount = working.distance(from: working.startIndex, to: sig.range.upperBound)
            working = String(working.dropFirst(dropCount))
            offset += dropCount
        }
        // Match "<Author(s)>[,]? <year>[a-z]?..."
        guard let m = working.prefixMatch(of: #/^([A-ZÀ-ÖØ-Þ][A-Za-zÀ-ÖØ-öø-ÿ'’.\-&,\s]{1,75}?)[,\s]+(1[5-9][0-9]{2}|20[0-9]{2})([a-z])?(?![0-9A-Za-z])/#) else {
            return nil
        }
        let authorChunk = String(m.1).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",")))
        let bareYear = String(m.2)
        let suffix = m.3.map(String.init) ?? ""
        let year = bareYear + suffix
        guard !authorChunk.isEmpty, authorChunk.contains(where: \.isLetter) else { return nil }
        // Exclude non-author parenthetical labels ("Figure 2", "Table 1", "Chapter 3", "April 1945", "March 1919")
        let lowerChunk = foldKey(authorChunk)
        let nonAuthors: Set<String> = [
            "january", "february", "march", "april", "may", "june", "july", "august",
            "september", "october", "november", "december", "spring", "summer", "fall", "winter",
            "chapter", "figure", "table", "section", "part", "volume", "vol", "no", "page", "pages", "p", "pp",
            "circa", "ca", "born", "died", "established", "founded", "published", "reprinted",
        ]
        if nonAuthors.contains(lowerChunk) { return nil }

        // Extract lead author key and optional co-author tokens for disambiguation.
        let (leadKey, coAuthors) = parseCitationAuthors(authorChunk)
        guard leadKey.count >= 2 else { return nil }
        // S-092: "(Berlin, 1958)" is a citation only where the bibliography's style writes one so; where the lead is
        // printed in the bibliography as a place of publication, or an entry header naming it could not be parsed (its
        // entry is not in the index), the clause is not linked.
        if isCommaYearClause(working) {
            guard index.commaCitations else { return nil }
            // An unqualified "Berlin, 1958" could equally be a place and date.
            if isStandalone, offset == 0, suffix.isEmpty, m.range.upperBound == working.endIndex { return nil }
        }
        if index.imprintPlaces.contains(leadKey) { return nil }
        if index.unparsedHeaders.contains(leadKey) { return nil }
        let byExact = index.byExact
        let byBare = index.byBare

        let candidates: [Entry]
        if !suffix.isEmpty {
            candidates = byExact["\(leadKey)|\(year)"] ?? []
        } else {
            candidates = byExact["\(leadKey)|\(bareYear)"] ?? byBare["\(leadKey)|\(bareYear)"] ?? []
        }
        guard !candidates.isEmpty else { return nil }

        var narrowed = candidates
        if !coAuthors.isEmpty {
            let withCo = narrowed.filter { entry in
                coAuthors.allSatisfy { entry.searchText.contains($0) }
            }
            if !withCo.isEmpty { narrowed = withCo }
        }
        // Strict zero-ambiguity rule: link ONLY when exactly one bibliography entry matches.
        guard narrowed.count == 1, let chosen = narrowed.first else { return nil }
        let matchedLen = working.distance(from: m.range.lowerBound, to: m.range.upperBound)
        return (chosen, offset, matchedLen)
    }

    private static func parseCitationAuthors(_ chunk: String) -> (leadKey: String, coAuthors: [String]) {
        // Strip trailing "et al." / "et al"
        var s = chunk.replacing(#/(?i)\s+et\s+al\.?$/#, with: "")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",")))
        // Split on " and " / " & "
        let parts = s.replacingOccurrences(of: " & ", with: " and ")
            .components(separatedBy: " and ")
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ","))) }
            .filter { !$0.isEmpty }
        if parts.count >= 2 {
            // "Tversky and Kahneman" or "Smith, Jones, and Lee"
            let firstList = parts[0].split(separator: ",").map { foldKey(String($0)) }.filter { !$0.isEmpty }
            let lead = firstList.first ?? foldKey(parts[0])
            let extras = Array(firstList.dropFirst()) + parts.dropFirst().map { foldKey($0) }.filter { !$0.isEmpty }
            return (lead, extras)
        }
        // Single author or corporate author ("World Bank", "Kahneman")
        s = parts.first ?? s
        return (foldKey(s), [])
    }

    private static func subBox(for range: Range<Int>, in spans: [(line: PrintedNoteLinks.Line, start: Int, end: Int)]) -> CGRect? {
        guard let span = spans.first(where: { $0.start <= range.lowerBound && range.lowerBound < $0.end }) else {
            return nil
        }
        let lineLen = max(1, span.end - span.start)
        let localStart = max(0, range.lowerBound - span.start)
        let localEnd = min(lineLen, max(localStart + 1, range.upperBound - span.start))
        let fracStart = CGFloat(localStart) / CGFloat(lineLen)
        let fracEnd = CGFloat(localEnd) / CGFloat(lineLen)
        let b = span.line.box
        return CGRect(
            x: b.minX + b.width * fracStart,
            y: b.minY,
            width: max(0.01, b.width * (fracEnd - fracStart)),
            height: b.height
        )
    }

    private static func foldKey(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}
