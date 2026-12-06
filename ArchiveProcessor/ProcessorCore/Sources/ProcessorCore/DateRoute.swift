import Foundation
import CoreFoundation
import ArchiveCore

/// W46.date-route — the dating route of `13-stage-rules/08-dating.md` §3, as `segbench/date_route_pipeline.py` measured
/// it (`segbench-results/date-route-pipeline.md`), one dedicated call after the tagging call:
///
///   1. *explicit, from the text*: the trace prompt with the neighbours' dates on the app's own text; the year is
///      explicit when a rule candidate in the document's own text carries it, no `Date Uncertain`;
///   2. *explicit, from the image*: only where the own text has no year candidate (call 7.3), the image pass on the first
///      two pages; its document date counts when that year is written in a date it quoted;
///   3. *cover, stamp, folder*: an established enclosure can take its cover's year with `Date Uncertain`, beside
///      `Sent With`. A stamp read from the page keeps its date with `Date Uncertain` ahead of the folder's confirmed
///      date, including a year the cover took from a folder (W49.folder-date-stamp-first).
///   4. *estimated from neighbours*: the same trace reply, written only when its evidence passes `evidenceCheck`, always
///      with `Date Uncertain`; a reply whose evidence fails writes no year and is not shown (owner call 9).
///
/// `Date Uncertain` is set by the step. The one use of the model's own flag (owner, 2026-11-12,
/// `W46.date-route-owner-ok` (a)): it may ADD `Date Uncertain` to a year step 1 made explicit, never remove it, the year
/// kept. The measured route mirrors the bench (`date_traceable`, `date_scorers`, `date_image`, `date_undated`, and
/// `date_route_pipeline`), checked by `DateRouteTestDriver` on the bench's cases (`segbench/date_route_cases.py`).
/// Whole historical datelines use the shared archive date parser and retain the full value when the bounds permit it.
public enum DateRoute {
    /// What the app sends of a document (`date_traceable.TEXT_CHARS`), of each neighbour (`NEAR_CHARS`), and how many
    /// pages of each are read (`date_undated.DOC_PAGES`, `NEAR_PAGES`); neighbours each side (`NEAR`).
    public static let textChars = 3000
    static let nearChars = 600
    public static let docPages = 4
    public static let nearPages = 2
    public static let nearCount = 3
    /// The years a rule candidate or a reply may carry (`date_traceable.LO`, `HI`).
    @TaskLocal public static var datePolicy = ArchiveDatePolicy()
    static var yearRange: ClosedRange<Int> { datePolicy.years }
    // Preserve the measured image route's wider default. An explicitly configured range applies to every route.
    private static var imageYears: ClosedRange<Int> { datePolicy.yearRange ?? 1500...2030 }

    static var policyPrompt: String {
        var guidance = datePolicy.yearRange.map { "\nOnly give years from \($0.lowerBound) to \($0.upperBound)." } ?? ""
        if let years = datePolicy.yearRange, years.lowerBound <= 0 {
            guidance += "\nNumber BCE years astronomically (1 BCE is 0, 44 BCE is -43); keep the quotation as printed."
        }
        if datePolicy.oldStyleDualYears {
            guidance += "\nFor an explicit Old Style dual year such as 1741/2, use the later year and quote the original notation."
        }
        return guidance
    }
    /// The pages the image pass sends and their long side (`date_image.PAGES`, `LONG_SIDE`).
    public static let imagePages = 2
    public static let imageLongSide = 2400
    /// The measured route on a remote gateway (W46.date-route-pipeline): Gemini 3.7 Flash, temperature 0, reasoning
    /// low, 4,096 tokens (3.7 reasons first).
    public static let gatewayModel = "gemini-3.7-flash"
    public static let maxTokens = 4096
    public static let timeout: TimeInterval = 120

    /// Why the image pass was or was not sent, as the sidecar says it.
    public static let imageSent = "sent"
    public static let imageNotNeeded = "not sent: the text has a year"
    public static let imageNoRoute = "not sent: no measured image route on this backend"
    public static let imageNoPages = "not sent: no page image"
    public static let imageFailed = "failed"

    // MARK: Python-compatible text helpers

    /// `s[:n]` in Python: the first `n` code points.
    public static func scalarPrefix(_ s: String, _ n: Int) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: s.unicodeScalars.prefix(n))
        return String(v)
    }

    /// Python's `str.splitlines()`: every line boundary it knows, `\r\n` as one, no trailing empty line.
    public static func splitLines(_ s: String) -> [String] {
        let breaks: Set<UInt32> = [0x0A, 0x0B, 0x0C, 0x0D, 0x1C, 0x1D, 0x1E, 0x85, 0x2028, 0x2029]
        var lines: [String] = []
        var cur = String.UnicodeScalarView()
        let scalars = Array(s.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if breaks.contains(c.value) {
                lines.append(String(cur))
                cur = String.UnicodeScalarView()
                if c.value == 0x0D, i + 1 < scalars.count, scalars[i + 1].value == 0x0A { i += 1 }
            } else {
                cur.append(c)
            }
            i += 1
        }
        if !cur.isEmpty { lines.append(String(cur)) }
        return lines
    }

    /// Python's `str.strip()` (whitespace by Unicode's definition).
    public static func strip(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func rx(_ pattern: String, _ caseless: Bool = false) -> NSRegularExpression {
        // The patterns are literals; a bad one is a programming error the test driver reports at once.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: caseless ? [.caseInsensitive] : [])
    }

    private static func matches(_ r: NSRegularExpression, _ s: String) -> [NSTextCheckingResult] {
        r.matches(in: s, range: NSRange(s.startIndex..., in: s))
    }

    private static func group(_ m: NSTextCheckingResult, _ i: Int, in s: String) -> String {
        guard let r = Range(m.range(at: i), in: s) else { return "" }
        return String(s[r])
    }

    // MARK: Stage 1, rule candidates (date_traceable.candidates, rule_pick)

    public struct Candidate: Equatable, Sendable {
        public let year: Int
        public let month: Int?
        /// The day of a full or numeric date (W46.date-full-date); nil for a month-year or a bare year.
        public var day: Int? = nil
        public let kind: String
        public let lineNo: Int
        public let line: String
        public let pos: Int
        public var historicalDate: ArchiveDate? = nil

        public init(year: Int, month: Int?, day: Int? = nil, kind: String, lineNo: Int, line: String, pos: Int) {
            self.year = year
            self.month = month
            self.day = day
            self.kind = kind
            self.lineNo = lineNo
            self.line = line
            self.pos = pos
        }
    }

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                                 "october", "november", "december"]
    private static let englishMonth = #"(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?"#
    private static let mon = "(" + ArchiveMonthNames.pattern + "|" + englishMonth + ")"
    private static let yearDigits = #"[1-9]\d{2,3}"#
    private static let y = "(" + yearDigits + #"(?:/[0-9]{1,2})?)(?!/[0-9]{1,2}\b)"#

    private static func printedYear(_ token: String) -> Int? {
        if let year = datePolicy.oldStyleYear(token) { return year }
        if let slash = token.firstIndex(of: "/") {
            // The modern shorthand often names a range. Keep the first printed year as before.
            guard let first = pyInt(String(token[..<slash])), first >= 1800 else { return nil }
            return first
        }
        return pyInt(token)
    }
    private static let yearStart = #"(?:(?<![\d+-])|(?<=\d-))"#
    private static let yearEnd = #"\b(?!\s*(?:b\.?\s*c\.?(?:\s*e\.?)?)\b)"#
    private static let dualYear = rx(yearStart + #"\b("# + yearDigits + #"/[0-9]{1,2})"# + yearEnd + "(?!/)", true)
    private static let forms: [(String, NSRegularExpression)] = [
        ("full", rx(#"\b"# + mon + #"\s+(\d{1,2})(?:st|nd|rd|th)?(?:,\s*|\s+)"# + y + yearEnd, true)),
        ("full", rx(#"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"# + mon + #"(?:,\s*|\s+)"# + y + yearEnd, true)),
        ("numeric", rx(#"\b(\d{1,2})[/.-](\d{1,2})[/.-]([1-9]\d{2,3}|\d{2})"# + yearEnd + "(?!/)", true)),
        ("month", rx(#"\b"# + mon + #",?\s+"# + y + yearEnd, true)),
        ("year", rx(yearStart + #"\b"# + y + yearEnd, true)),
    ]
    // Default collections keep the measured OCR grammar and the neighbour hints it produces.
    private static let defaultForms: [(String, NSRegularExpression)] = {
        let month = "(" + englishMonth + ")"
        let year = #"(1[89]\d\d|20[0-3]\d)"#
        return [
            ("full", rx(#"\b"# + month + #"\s+(\d{1,2})(?:st|nd|rd|th)?,?\s*"# + year + #"\b"#, true)),
            ("full", rx(#"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"# + month + #",?\s*"# + year + #"\b"#, true)),
            ("numeric", rx(#"\b(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})\b"#)),
            ("month", rx(#"\b"# + month + #",?\s+"# + year + #"\b"#, true)),
            ("year", rx(#"\b"# + year + #"\b"#)),
        ]
    }()
    private static let weight = ["full": 3, "numeric": 2, "month": 2, "year": 1]
    private static let explicitEra = rx(#"\s+(?:B\.?C\.?(?:E\.?)?|C\.?E\.?|A\.?D\.?)$"#, true)

    /// Historical forms are read as a single value on a standalone dateline. A year embedded in
    /// prose still uses the existing date rules, so a historical reference cannot override a dateline.
    private static func historicalDateline(_ line: String) -> ArchiveDate? {
        let text = strip(line)
        let value = text.lowercased().hasPrefix("date:") ? strip(String(text.dropFirst(5))) : text
        guard value.contains("..") || value.contains("–") || !matches(explicitEra, value).isEmpty,
              case .date(let date, note: nil) = DateFieldEntry.archiveDate(value),
              date.requiresWholeDateTag else { return nil }
        return date
    }

    private static func date(_ date: ArchiveDate, isWithin years: ClosedRange<Int>) -> Bool {
        years.contains(date.year) && years.contains(date.endpoints?.end.year ?? date.year)
    }

    private static func explicitHistoricalDate(_ line: String, in years: ClosedRange<Int>) -> ArchiveDate? {
        historicalDateline(line).flatMap { date($0, isWithin: years) ? $0 : nil }
    }

    private static func monthOf(_ word: String) -> Int? {
        if let month = ArchiveMonthNames.month(word) { return month }
        var w = word.lowercased()
        while w.hasSuffix(".") { w.removeLast() }
        let head = String(w.prefix(3))
        return months.firstIndex { $0.hasPrefix(head) }.map { $0 + 1 }
    }

    /// Python's `int()` on a regex group: any Unicode decimal digits (`\\d` matches them on both sides), else nil.
    static func pyInt(_ s: String) -> Int? {
        var n = 0
        for c in s.unicodeScalars {
            guard c.properties.numericType == .decimal, let v = c.properties.numericValue else { return nil }
            n = n * 10 + Int(v)
            if n > 1_000_000 { return nil }
        }
        return s.isEmpty ? nil : n
    }

    /// The collection's numeric date order for the dating in this task (owner, 2026-11-24, W49.proc-pipeline-prune-ok 5;
    /// `SettingsKey.numericDatesDayFirst`): false, a numeric date reads month first (US); true, day first.
    @TaskLocal public static var dayFirst = false

    /// The month and day of a numeric date whose parts are `a` then `b`, either order valid: month first unless the
    /// collection's dates are day first (`dayFirst`), and a part that cannot be a month is the day either way.
    static func numericMonthDay(_ a: Int, _ b: Int) -> (month: Int, day: Int) {
        if dayFirst { return (1...12).contains(b) ? (b, a) : (a, b) }
        return (1...12).contains(a) ? (a, b) : (b, a)
    }

    /// Every date printed in the first `limit` characters, in text order. A two-digit numeric year is read as 19YY;
    /// years outside the collection's inference range are dropped. A numeric date is month-first when its first part can be a month, or
    /// day-first when the collection says so (`dayFirst`).
    public static func candidates(_ text: String, limit: Int = textChars) -> [Candidate] {
        let historical = datePolicy.yearRange != nil || datePolicy.oldStyleDualYears
        let patterns = historical ? forms : defaultForms
        let excerpt = scalarPrefix(text, limit)
        var out: [Candidate] = []
        for (n, line) in splitLines(historical ? excerpt.precomposedStringWithCanonicalMapping : excerpt).enumerated() {
            if let historical = historicalDateline(line) {
                guard date(historical, isWithin: yearRange) else { continue }
                var candidate = Candidate(year: historical.year, month: historical.month, day: historical.day, kind: "historical",
                                          lineNo: n, line: scalarPrefix(strip(line), 200), pos: 0)
                candidate.historicalDate = historical
                out.append(candidate)
                continue
            }
            var taken: [(Int, Int)] = []
            for (kind, r) in patterns {
                for m in matches(r, line) {
                    let a0 = m.range.location, b0 = m.range.location + m.range.length
                    if taken.contains(where: { a0 < $0.1 && $0.0 < b0 }) { continue }
                    let g = (1..<m.numberOfRanges).map { group(m, $0, in: line) }
                    var month: Int? = nil, day: Int? = nil
                    let year: Int
                    switch kind {
                    case "full":
                        let d: Int
                        if let n = pyInt(g[0]) {
                            guard let mo = monthOf(g[1]), let yy = printedYear(g[2]) else { continue }
                            d = n; month = mo; year = yy
                        } else {
                            guard let n = pyInt(g[1]), let yy = printedYear(g[2]) else { continue }
                            month = monthOf(g[0]); d = n; year = yy
                        }
                        if !(1...31).contains(d) { continue }
                        day = d
                    case "numeric":
                        guard let a = pyInt(g[0]), let b = pyInt(g[1]), let yv = pyInt(g[2]) else { continue }
                        year = g[2].unicodeScalars.count == 2 ? 1900 + yv : yv
                        if !((1...12).contains(a) && (1...31).contains(b) || (1...12).contains(b) && (1...31).contains(a)) {
                            continue
                        }
                        (month, day) = numericMonthDay(a, b)
                    case "month":
                        guard let yy = printedYear(g[1]) else { continue }
                        month = monthOf(g[0]); year = yy
                    default:
                        guard let yy = printedYear(g[0]) else { continue }
                        year = yy
                    }
                    if !yearRange.contains(year) { continue }
                    taken.append((a0, b0))
                    out.append(Candidate(year: year, month: month, day: day, kind: kind, lineNo: n,
                                         line: scalarPrefix(strip(line), 200), pos: a0))
                }
            }
        }
        // Python's sort is stable; so is this one, by index.
        return out.enumerated().sorted { l, r in
            (l.element.lineNo, l.element.pos, l.offset) < (r.element.lineNo, r.element.pos, r.offset)
        }.map(\.element)
    }

    /// The rule's pick: the first dated form in the first 15 lines, else the year with the highest weighted count
    /// (earliest on a tie, its dated form if any). `nil` with no candidate.
    public static func rulePick(_ cands: [Candidate], headLines: Int = 15) -> Candidate? {
        guard !cands.isEmpty else { return nil }
        let dated = cands.filter { $0.kind != "year" }
        if let first = dated.first(where: { $0.lineNo < headLines }) { return first }
        var w: [Int: Int] = [:]
        for c in cands { w[c.year, default: 0] += weight[c.kind] ?? 0 }
        let top = w.values.max() ?? 0
        guard let best = cands.first(where: { w[$0.year] == top }) else { return nil }
        return cands.first { $0.year == best.year && $0.kind != "year" } ?? best
    }

    /// `rule_pick`'s month: only from a dated form.
    public static func pickMonth(_ c: Candidate?) -> Int? {
        guard let c, c.kind != "year" else { return nil }
        return c.month
    }

    /// `date_route_pipeline.dated_in`: the first dated form (full, numeric or month-year) of `year` written in a quote.
    public static func datedIn(_ quote: String?, year: Int) -> Candidate? {
        guard let quote else { return nil }
        return candidates(quote, limit: quote.unicodeScalars.count).first { $0.year == year && $0.kind != "year" }
    }

    // MARK: OCR-damaged dated forms (W46.date-full-date-ocr-forms; date_route_pipeline.ocr_dated, with_ocr_forms)

    // The dated forms of one known year as OCR damages them, read only where the strict forms give that year no month,
    // or its dated form no day. They never choose a year.
    private static let lookAlike: [UInt32: Unicode.Scalar] = [
        0x0410: "A", 0x0412: "B", 0x0415: "E", 0x041A: "K", 0x041C: "M", 0x041D: "H", 0x041E: "O", 0x0420: "P",
        0x0421: "C", 0x0422: "T", 0x0425: "X", 0x0430: "a", 0x0435: "e", 0x043E: "o", 0x0440: "p", 0x0441: "c",
        0x0442: "t", 0x0443: "y", 0x0445: "x", 0x044F: "R", 0x042F: "R", 0x0131: "i", 0x0130: "I", 0x2022: ".",
        0x00B7: ".",
    ]
    /// 1lth -> 11th
    private static let digitOne = rx(#"(?<=\d)[lI|](?=\d|st|nd|rd|th)"#)

    /// `ocr_month`: a month's full name, its first three letters or "sept"; else, with `near`, a full name of five
    /// letters or more that the word differs from in at most two letters at the same length (NIRCH), when exactly one does.
    static func ocrMonth(_ word: String, near allowNear: Bool = true) -> Int? {
        let w = word.lowercased()
        for (k, m) in months.enumerated() where w == m || w == String(m.prefix(3)) || (w == "sept" && k == 8) {
            return k + 1
        }
        guard allowNear else { return nil }
        let ws = Array(w.unicodeScalars)
        let near = months.indices.filter { k in
            let ms = Array(months[k].unicodeScalars)
            return ms.count >= 5 && ms.count == ws.count && zip(ms, ws).filter { $0 != $1 }.count <= 2
        }
        return near.count == 1 ? near[0] + 1 : nil
    }

    /// `ocr_forms`: a spaced day (APR 2 0 1977), spaces around a numeric date's separators, the same both times
    /// (8 - 3-87, not pp. 3-11. 1977), a two-digit year after a month word (Dec. 70, Sept '69, 9 Oct 75), a misread
    /// month; never the second month of a span (Aug & Sep 61).
    private static func ocrForms(_ year: Int) -> [(String, NSRegularExpression)] {
        let yy = String(format: "%02d", year % 100)
        // A two-digit year stands apart from the day: not November 1915 read as November 19, '15.
        let short = year >= 1800 ? #"|(?:,|\s)\s*[’']?"# + yy + #"|[’']"# + yy : ""
        let yr = #"(?:,?\s*"# + "\(year)" + short + ")"
        let numericYear = year >= 1800 ? "\(year)|\(yy)" : String(year)
        let word = #"(?<![&/])(?<![&/] )([a-z]{3,9})\.?"#
        return [
            ("full", rx(#"\b"# + word + #"\s+([0-3] \d|\d{1,2})(?:st|nd|rd|th)?"# + yr + #"\b"#, true)),
            ("full", rx(#"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"# + word + yr + #"\b"#, true)),
            ("numeric", rx(#"\b(\d{1,2})\s*([/.-])\s*(\d{1,2})\s*\2\s*(?:"# + numericYear + #")\b"#)),
            ("month", rx(#"\b"# + word + #"(?=,?\s)"# + yr + #"\b"#, true)),
        ]
    }

    /// `ocr_dated`: the first dated form of `year` in `text` (its first `limit` characters) as OCR damages it, after
    /// Cyrillic look-alikes, bullets and an l for a 1 inside a number are put right: a candidate of kind "ocr", or nil.
    public static func ocrDated(_ text: String, year: Int, limit: Int? = nil) -> Candidate? {
        var v = String.UnicodeScalarView()
        for c in (limit.map { scalarPrefix(text, $0) } ?? text).unicodeScalars { v.append(lookAlike[c.value] ?? c) }
        let s = replace(digitOne, in: String(v), with: "1")
        let forms = ocrForms(year)
        for (n, line) in splitLines(s).enumerated() {
            var found: [Candidate] = [], taken: [(Int, Int)] = []
            for (k, (kind, r)) in forms.enumerated() {
                for m in matches(r, line) {
                    let a0 = m.range.location, b0 = m.range.location + m.range.length
                    if taken.contains(where: { a0 < $0.1 && $0.0 < b0 }) { continue }
                    let g = (1..<m.numberOfRanges).map { group(m, $0, in: line) }
                    var month: Int?, day: Int?
                    switch kind {
                    case "full":
                        // A near month only with a day and the four-digit year (not Batch 15 for March '15).
                        let near = group(m, 0, in: line).hasSuffix("\(year)")
                        let (dayText, word) = k == 0 ? (g[1], g[0]) : (g[0], g[1])
                        guard let mo = ocrMonth(word, near: near), let dv = pyInt(dayText.replacingOccurrences(of: " ", with: "")),
                              (1...31).contains(dv) else { continue }
                        month = mo; day = dv
                    case "numeric":
                        guard let a = pyInt(g[0]), let b = pyInt(g[2]),
                              (1...12).contains(a) && (1...31).contains(b) || (1...12).contains(b) && (1...31).contains(a)
                        else { continue }
                        (month, day) = numericMonthDay(a, b)
                    default:
                        guard let mo = ocrMonth(g[0], near: false) else { continue }
                        month = mo
                    }
                    taken.append((a0, b0))
                    found.append(Candidate(year: year, month: month, day: day, kind: "ocr", lineNo: n,
                                           line: scalarPrefix(strip(line), 200), pos: a0))
                }
            }
            if let first = found.min(by: { $0.pos < $1.pos }) { return first }
        }
        return nil
    }

    /// `with_ocr_forms`: the month and day of the dated candidate an explicit year rests on; where it gives no month,
    /// the first OCR-tolerant dated form of `year` in `sources`, in order; where it gives a month and no day, the day of
    /// an OCR-tolerant form of the same month on its own line (1lth November 1915).
    static func withOCRForms(_ c: Candidate?, sources: [String], year: Int) -> (month: Int?, day: Int?) {
        let (m, d) = monthDay(c)
        guard let m else {
            for s in sources {
                let o = monthDay(ocrDated(s, year: year, limit: textChars))
                if o.month != nil { return o }
            }
            return (nil, nil)
        }
        if d == nil, let c {
            let o = monthDay(ocrDated(c.line, year: year))
            if o.month == m, let od = o.day { return (m, od) }
        }
        return (m, d)
    }

    /// `date_route_pipeline.month_day`: a dated form's month and day, the day only when that month has it.
    public static func monthDay(_ c: Candidate?) -> (month: Int?, day: Int?) {
        guard let c, c.kind != "year", let m = c.month else { return (nil, nil) }
        guard let d = c.day else { return (m, nil) }
        if c.year < ArchiveDatePolicy.defaultYears.lowerBound {
            return (m, ArchiveDate(year: c.year, month: m, day: d)?.day)
        }
        var parts = DateComponents()
        parts.year = c.year; parts.month = m
        let cal = Calendar(identifier: .gregorian)
        let days = cal.date(from: parts).flatMap { cal.range(of: .day, in: .month, for: $0) }?.count ?? 31
        return (m, (1...days).contains(d) ? d : nil)
    }

    // MARK: The trace prompt ("neigh")

    public struct Neighbour: Equatable, Sendable {
        /// P1 is the document just before, N1 just after.
        public let label: String
        public let dist: Int
        /// Its first `nearPages` pages, joined as `DocumentSegment.combinedText` joins them.
        public let text: String
        /// The output file name of its first page: used to identify the evidence's source.
        public let file: String?
        public var pick: Candidate? { DateRoute.rulePick(DateRoute.candidates(text)) }

        public init(label: String, dist: Int, text: String, file: String?) {
            self.label = label
            self.dist = dist
            self.text = text
            self.file = file
        }
    }

    /// `date_traceable.TRACE`, byte for byte.
    static let traceTemplate = """
    You are dating a document from a historical archive for a scholar who will check your evidence.

    The document's OCR text (id "self"):
    ---
    {text}
    ---

    Nearby documents from the same folder, in folder order (P1 is just before this document, N1 just after), each headed by its id:
    {near}
    {extra}
    Give the year this document was written.
    - If the document prints its own date, use that year and quote the date from "self".
    - Otherwise estimate it from the nearby documents: quote the nearby text that carries the year and give that document's id.
    - Give an interval lo to hi that you are 90% sure contains the year (lo = hi when the document prints its date).
    - date_uncertain is true when this document does not print its own year.
    - A quote must be copied exactly from the document you cite and must contain the year. If nothing supports any year, give "year": null.

    Respond with ONLY a JSON object, for example:
    {"year": 1947, "lo": 1946, "hi": 1948, "date_uncertain": true, "evidence": {"neighbour": "P1", "quote": "March 3, 1947"}}
    """

    private static func ordered(_ near: [Neighbour]) -> [Neighbour] {
        near.enumerated().sorted { (-$0.element.dist, $0.offset) < (-$1.element.dist, $1.offset) }.map(\.element)
    }

    public static func tracePrompt(text: String, near: [Neighbour]) -> String {
        let block = near.isEmpty ? "(none)\n"
            : ordered(near).map { "[\($0.label)]\n\(scalarPrefix($0.text, nearChars))\n---\n" }.joined()
        let lines = ordered(near).compactMap { n -> String? in
            guard let p = n.pick else { return nil }
            return "[\(n.label)] \(p.year) (\"\(p.line)\")"
        }
        let extra = "\nDates a rule found printed in the nearby documents (id, year, the line):\n"
            + (lines.isEmpty ? "(none found)" : lines.joined(separator: "\n")) + "\n"
        // One pass over the template, so text that happens to contain "{near}" is never substituted again.
        var out = ""
        var rest = Substring(traceTemplate)
        let slots = ["{text}": scalarPrefix(text, textChars), "{near}": block, "{extra}": extra]
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            if let (key, value) = slots.first(where: { rest[open...].hasPrefix($0.key) }) {
                out += value
                rest = rest[rest.index(open, offsetBy: key.count)...]
            } else {
                out.append("{")
                rest = rest[rest.index(after: open)...]
            }
        }
        return out + rest + policyPrompt
    }

    /// What the trace prompt gave the model, by the ids it may cite (`context_of(doc, "neigh")`).
    public static func context(text: String, near: [Neighbour]) -> [String: String] {
        var ctx = ["self": scalarPrefix(text, textChars)]
        for n in near {
            ctx[n.label] = scalarPrefix(n.text, nearChars) + (n.pick.map { "\n" + $0.line } ?? "")
        }
        return ctx
    }

    // MARK: The trace reply (parse_trace)

    public struct Trace: Equatable, Sendable, Codable {
        public var parsed = false
        public var year: Int? = nil
        public var lo: Int? = nil
        public var hi: Int? = nil
        /// The model's own flag: `date_uncertain is not False` (missing reads as true).
        public var uncertain = true
        /// `{"neighbour": id, "quote": …}` or `{"region": …}`, as given; nil when the reply cites nothing.
        public var evidence: [String: String]? = nil

        public init(parsed: Bool = false, year: Int? = nil, lo: Int? = nil, hi: Int? = nil,
                    uncertain: Bool = true, evidence: [String: String]? = nil) {
            self.parsed = parsed
            self.year = year
            self.lo = lo
            self.hi = hi
            self.uncertain = uncertain
            self.evidence = evidence
        }
    }

    /// `date_tagging.strip_reasoning`: every closed `<think>` block, then text up to a stray `</think>`.
    public static func stripReasoning(_ raw: String) -> String {
        var s = raw
        while let i = s.range(of: "<think>"), let j = s.range(of: "</think>", range: i.lowerBound..<s.endIndex) {
            s.removeSubrange(i.lowerBound..<j.upperBound)
        }
        if s.range(of: "<think>") == nil, let j = s.range(of: "</think>") { s = String(s[j.upperBound...]) }
        return strip(s)
    }

    public static func replyJSON(_ raw: String?) -> [String: Any]? {
        var s = strip(stripReasoning(raw ?? ""))
        if s.hasPrefix("```") {
            let parts = s.components(separatedBy: "\n")
            s = parts.count > 2 ? parts[1..<(parts.count - 1)].joined(separator: "\n") : ""
        }
        guard let i = s.firstIndex(of: "{"), let j = s.lastIndex(of: "}"), i <= j,
              let data = String(s[i...j]).data(using: .utf8),
              let js = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return js
    }

    private static func isBool(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    private static func traceYear(_ value: Any?) -> Int? {
        if let year = intValue(value) { return year }
        guard let text = value as? String else { return nil }
        return datePolicy.oldStyleYear(strip(text)) ?? DateFieldEntry.filterYear(text)
    }

    /// `date_traceable._int`: a number (truncated) or a four-digit string; never a boolean.
    public static func intValue(_ v: Any?) -> Int? {
        if v == nil || v is NSNull || isBool(v) { return nil }
        if let n = v as? NSNumber {
            let d = n.doubleValue
            return d.isFinite && abs(d) < 1e15 ? Int(d) : nil
        }
        if let s = v as? String {
            let t = strip(s)
            if t.unicodeScalars.count == 4, t.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) { return Int(t) }
        }
        return nil
    }

    private static let shortKey = rx(#"^(?:self|[PN]\d)$"#)

    public static func parseTrace(_ raw: String?) -> Trace {
        guard let js = replyJSON(raw) else { return Trace() }
        var t = Trace(parsed: true)
        var yv = traceYear(js["year"])
        if let v = yv, !yearRange.contains(v) { yv = nil }
        t.year = yv
        var lo = traceYear(js["lo"]), hi = traceYear(js["hi"])
        if let v = yv, !(lo.map { yearRange.contains($0) && $0 <= v } ?? false)
            || !(hi.map { yearRange.contains($0) && v <= $0 } ?? false) { lo = v; hi = v }
        if yv == nil { lo = nil; hi = nil }
        t.lo = lo; t.hi = hi
        t.uncertain = !(isBool(js["date_uncertain"]) && (js["date_uncertain"] as? Bool) == false)
        if let ev = js["evidence"] as? [String: Any] {
            if ev["quote"] == nil, ev.count == 1, let (k, v) = ev.first, let q = v as? String,
               !matches(shortKey, k).isEmpty {
                t.evidence = ["neighbour": k, "quote": q]   // {"P1": "May 2, 1947"}: the same citation, shortened
            } else {
                // Every key, as a string; a JSON null reads as "" (the checker then finds no quote or no such id).
                var e: [String: String] = [:]
                for (k, v) in ev { e[k] = v is NSNull ? "" : str(v) }
                t.evidence = e.isEmpty ? nil : e
            }
        }
        return t
    }

    // MARK: The evidence check (date_scorers.evidence_check)

    private static let ws = rx(#"\s+"#)

    private static func replace(_ r: NSRegularExpression, in s: String, with t: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    static func norm(_ s: String) -> String { replace(ws, in: s, with: "").lowercased() }

    static func normText(_ s: String) -> String {
        String(String.UnicodeScalarView(norm(s).unicodeScalars.filter {
            ![0x2D, 0xAD, 0x2010, 0x2011].contains($0.value)
        }))
    }

    private static let elision = rx(#"\.\.\.|…"#)

    static func quoteIn(_ quote: String, _ text: String) -> Bool {
        let t = Array(normText(text).unicodeScalars)
        var at = 0
        let ns = quote as NSString
        var pieces: [String] = []
        var last = 0
        for m in matches(elision, quote) {
            pieces.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            last = m.range.location + m.range.length
        }
        pieces.append(ns.substring(from: last))
        for part in pieces.map(normText).filter({ !$0.isEmpty }) {
            let p = Array(part.unicodeScalars)
            guard let hit = find(p, in: t, from: at) else { return false }
            at = hit + p.count
        }
        return true
    }

    private static func find(_ p: [Unicode.Scalar], in t: [Unicode.Scalar], from: Int) -> Int? {
        guard !p.isEmpty else { return from <= t.count ? from : nil }
        guard p.count <= t.count else { return nil }
        var i = from
        while i + p.count <= t.count {
            if t[i] == p[0], Array(t[i..<(i + p.count)]) == p { return i }
            i += 1
        }
        return nil
    }

    /// Letters OCR puts for a digit, after lowercasing (`date_scorers.OCR_DIGIT`).
    private static let ocrDigit: [Character: String] = ["0": "o", "1": "il|!]", "2": "z", "5": "s$", "6": "gb", "8": "b",
                                                        "9": "gq"]
    private static let monthRx = #"\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|"#
        + #"oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b\.?"#
    private static let monthNotMay = monthRx.replacingOccurrences(of: "may|", with: "")
    private static let yyEnd = #"(?! ?\d|[\d'’]|s\b)"#

    /// Python's `str.isdigit` on one code point: a decimal or other digit.
    private static func isDigit(_ c: Character) -> Bool {
        guard c.unicodeScalars.count == 1, let t = c.unicodeScalars.first?.properties.numericType else { return false }
        return t == .decimal || t == .digit
    }

    static func damaged(_ ys: String, _ s: String) -> Bool {
        let a = Array(s.unicodeScalars).map(Character.init), y = Array(ys)
        guard a.count >= 4 else { return false }
        for i in 0..<(a.count - 3) {
            if (i > 0 && isDigit(a[i - 1])) || (i + 4 < a.count && isDigit(a[i + 4])) { continue }
            let w = Array(a[i..<(i + 4)])
            let subs = (0..<4).filter { w[$0] != y[$0] }
            if !subs.isEmpty, subs.allSatisfy({ (ocrDigit[y[$0]] ?? "").contains(w[$0]) }),
               subs.count == 1 || (subs.count == 2 && w[0] == y[0] && w[1] == y[1]) {
                return true
            }
        }
        return false
    }

    /// How a quote carries the year: "four digits", "two digits" (inside a date form), "ocr damage", or nil.
    public static func yearInQuote(_ year: Int, _ quote: String) -> String? {
        let ys = String(year), s = norm(quote)
        if quotedDualYear(quote, matching: year) == year { return "Old Style dual year" }
        if let date = historicalDateline(quote) {
            return date.year == year && Self.date(date, isWithin: yearRange) ? "historical date" : nil
        }
        if matches(anyYear, quote).contains(where: { printedYear(group($0, 1, in: quote)) == year }) {
            return "four digits"
        }
        // A two-digit match cannot support a medieval or early-modern year.
        if year < 1800 { return nil }
        let q = replace(ws, in: quote, with: " ").lowercased()
        let yy = String(ys.suffix(2)), y2 = String(ys.prefix(2))
        var forms = [#"(?<!\d)\d{1,2} ?[/.-] ?\d{1,2} ?[/.-] ?'?"# + yy + yyEnd,
                     #"(?<!\d)\d{1,2}(?:st|nd|rd|th)? ?"# + monthRx + #",? ?['’]?"# + yy + yyEnd,
                     monthRx + #" ?\d{1,2}(?:st|nd|rd|th)?, ?['’]?"# + yy + yyEnd,
                     #"(?<![\d'’])['’‘]"# + yy + yyEnd,
                     #"(?<!\d)"# + y2 + #"\d\d ?[-–/] ?"# + yy + yyEnd]
        if (Int(yy) ?? 0) > 31 { forms.append(monthNotMay + #",? ?"# + yy + yyEnd) }
        if forms.contains(where: { !matches(rx($0), q).isEmpty }) { return "two digits" }
        let spacedYear = ys.map(String.init).joined(separator: #"\s*"#)
        if !matches(rx(#"(?<![\d+-])"# + spacedYear + yearEnd, true), quote).isEmpty,
           !matches(dualYear, quote).contains(where: { group($0, 1, in: quote).hasPrefix(ys + "/") }) {
            return "four digits"
        }
        if damaged(ys, s) { return "ocr damage" }
        return nil
    }

    private static let dateRx = rx(#"\b(1[5-9]\d\d|20\d\d)\b|\b\d{1,2}[/.-]\d{1,2}[/.-]\d{2,4}\b|"#
                                   + #"\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)[a-z]*\.? \d{1,2}\b"#, true)

    public struct Check: Equatable, Sendable, Codable {
        /// "valid", "unsupported" or "none".
        public let verdict: String
        public let reason: String

        public init(verdict: String, reason: String) {
            self.verdict = verdict
            self.reason = reason
        }
    }

    public static func evidenceCheck(year: Int?, evidence: [String: String]?, context: [String: String]) -> Check {
        guard let evidence, !evidence.isEmpty else { return Check(verdict: "none", reason: "no evidence cited") }
        guard let year else { return Check(verdict: "unsupported", reason: "no year to support") }
        if let reg = evidence["region"], evidence["quote"] == nil {
            let how = yearInQuote(year, reg)
            if matches(dateRx, reg).isEmpty && how == nil {
                return Check(verdict: "unsupported", reason: "cited region has no date string")
            }
            guard let how else { return Check(verdict: "unsupported", reason: "cited region's date is not the year given") }
            return Check(verdict: "valid", reason: "cited region carries the year" + (how == "four digits" ? "" : " (\(how))"))
        }
        let nb = evidence["neighbour"] ?? "self"
        guard let cited = context[nb] else {
            return Check(verdict: "unsupported", reason: "cited document is not in the context given")
        }
        let quote = evidence["quote"] ?? ""
        if strip(quote).isEmpty { return Check(verdict: "unsupported", reason: "no quote") }
        if !quoteIn(quote, cited) {
            return Check(verdict: "unsupported", reason: "quote is not in the cited document's text")
        }
        guard let how = yearInQuote(year, quote) else {
            return Check(verdict: "unsupported", reason: "quote does not carry the year given")
        }
        return Check(verdict: "valid", reason: "quote found in the cited document and carries the year"
                     + (how == "four digits" ? "" : " (\(how))"))
    }

    // MARK: The image pass (date_image.PROMPT, read; date_undated.own_date)

    /// The image prompt for this task's dating: `imagePrompt`, plus the numeric order when the collection's dates are day
    /// first, so the model's month follows it (the default prompt stays the bench's, byte for byte).
    public static var imagePromptForOrder: String {
        imagePrompt + policyPrompt
            + (dayFirst ? "\nNumeric dates on these pages are written day first (DD/MM/YYYY): 04/07/1962 is 4 July 1962." : "")
    }

    /// `date_image.PROMPT`, byte for byte.
    public static let imagePrompt = "These are the first pages of one archival document, in order (page 1, then page 2 if given). Find every date "
        + "written on them: full dates, a month and year, or a year alone, wherever it is (letterhead, dateline, body, "
        + "signature, stamp, handwriting in a margin). Copy each exactly as it appears, and say where it is. Then give the "
        + "date the document itself was written or sent, if the pages show it; a date merely mentioned in the text is not it.\n"
        + "Respond with ONLY a JSON object:\n"
        + #"{"dates": [{"quote": "<exactly as on the page>", "page": 1, "where": "letterhead|dateline|body|signature|stamp|"#
        + #"margin|other", "kind": "printed|typed|handwritten|stamped", "year": 1968, "month": 3}], "#
        + #""document_date": {"year": 1968, "month": 3, "quote": "<the quote it comes from>"}}"# + "\n"
        + "Use null for an unknown month or year, and \"document_date\": null if the pages do not show the document's own date."

    public struct PageDate: Equatable, Sendable, Codable {
        public let quote: String
        public let page: Int?
        public let place: String
        public let kind: String
        public let year: Int?
        /// The year is written in the quote (a year the model supplied from elsewhere is not).
        public let written: Bool

        /// A stamp (a received stamp, a postmark): placed on a stamp or stamped (`date_route_pipeline.is_stamp`).
        public var isStamp: Bool { place == "stamp" || kind == "stamped" }
    }

    public struct ImageReading: Equatable, Sendable, Codable {
        public var ok = false
        public var docYear: Int? = nil
        public var docMonth: Int? = nil
        public var docQuote = ""
        public var dates: [PageDate] = []

        /// The document's own year when the reply gives one AND it is written in one of the dates it quoted.
        public var ownYear: Int? {
            guard let y = docYear, dates.contains(where: { $0.written && $0.year == y }) else { return nil }
            return y
        }

        /// The quoted date the own year rests on: the document date's quote when it is among them, else the first
        /// written date of that year.
        public var ownEvidence: PageDate? {
            guard let y = ownYear else { return nil }
            let mine = dates.filter { $0.written && $0.year == y }
            return mine.first { DateRoute.strip($0.quote) == DateRoute.strip(docQuote) } ?? mine.first
        }

        /// Second-role dates from the image pass (owner call 9): received stamps, postmarks and other stamped dates, each
        /// with its quote and place, never a second bare year. The bench counts them so (`date_route_pipeline`).
        public var secondRole: [PageDate] {
            dates.filter { $0.written && $0.isStamp }
        }

        /// W46.date-stamp-fallback (`date_route_pipeline.stamp_evidence`): the stamped date a document with no own date
        /// takes, the earliest year of the second-role dates, the first quoted of that year (a document predates the
        /// stamps put on it).
        public var stampEvidence: PageDate? {
            secondRole.reduce(nil) { best, x in
                guard let y = x.year else { return best }
                if let b = best, let by = b.year, by <= y { return b }
                return x
            }
        }
    }

    private static let fence = rx(#"```(?:json)?"#)
    private static let braces = rx(#"\{.*\}"#)
    private static let anyYear = rx(yearStart + y + yearEnd, true)
    private static let numericYY = rx(#"(?<![0-9])[0-9]{1,2}[/.-][0-9]{1,2}[/.-]([0-9]{2})(?![0-9])"#)

    /// The image route's numeric or string year, within the collection range when configured.
    public static func imageYear(_ v: Any?) -> Int? {
        guard let v, !(v is NSNull), !isBool(v) else { return nil }
        let s: String
        if let n = v as? NSNumber {
            let d = n.doubleValue
            s = d == d.rounded() && abs(d) < 1e15 && !"\(n)".contains(".") ? String(Int(d)) : "\(d)"
        } else if let t = v as? String {
            s = t
        } else {
            return nil
        }
        let text = strip(s)
        if let year = datePolicy.oldStyleYear(text) { return year }
        if matches(dualYear, text).first?.range.location == 0 { return nil }
        if let year = DateFieldEntry.filterYear(text), imageYears.contains(year) { return year }
        // The image route accepts year-prefixed model strings such as "1962-04-07".
        let head = String(text.prefix(while: { ("0"..."9").contains($0) }))
        guard let year = Int(head), head == String(year), imageYears.contains(year) else { return nil }
        return year
    }

    private static func quotedDualYear(_ quote: String, matching supplied: Int?) -> Int? {
        let years = Set(matches(dualYear, quote).compactMap { datePolicy.oldStyleYear(group($0, 1, in: quote)) })
        guard !years.isEmpty else { return nil }
        if let supplied {
            // A separate printed year of the same value remains the model's evidence.
            if matches(anyYear, quote).contains(where: { pyInt(group($0, 1, in: quote)) == supplied }) { return nil }
            if years.contains(supplied) { return supplied }
            return years.first { $0 - 1 == supplied }
        }
        guard years.count == 1,
              !matches(anyYear, quote).contains(where: { pyInt(group($0, 1, in: quote)) != nil })
        else { return nil }
        return years.first
    }

    /// Read a quoted image year or a complete day/month/two-digit-year date.
    public static func quotedYear(_ quote: String) -> Int? {
        if let date = historicalDateline(quote) { return Self.date(date, isWithin: imageYears) ? date.year : nil }
        if let year = matches(anyYear, quote).lazy.compactMap({ printedYear(group($0, 1, in: quote)) })
            .first(where: { yearRange.contains($0) }) { return year }
        if let m = matches(numericYY, quote).first, let yy = Int(group(m, 1, in: quote)), imageYears.contains(1900 + yy) {
            return 1900 + yy
        }
        return nil
    }

    static func imageYearInQuote(_ year: Int, _ quote: String) -> Bool {
        if let date = historicalDateline(quote) { return date.year == year && Self.date(date, isWithin: imageYears) }
        if matches(anyYear, quote).contains(where: { printedYear(group($0, 1, in: quote)) == year }) { return true }
        return year >= 1800
            && !matches(rx(#"(?<![0-9])'?"# + String(String(year).suffix(2)) + #"(?![0-9])"#), quote).isEmpty
    }

    /// Python's `str(v or "")`: every falsy JSON value (null, false, 0, "", [], {}) reads as "".
    private static func str(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "" }
        if let n = v as? NSNumber, n.doubleValue == 0 { return "" }
        if let a = v as? [Any], a.isEmpty { return "" }
        if let o = v as? [String: Any], o.isEmpty { return "" }
        if let s = v as? String { return s }
        if isBool(v) { return (v as? Bool) == true ? "True" : "False" }
        return "\(v)"
    }

    public static func readImage(_ raw: String?, requireCompleteResponse: Bool = false) -> ImageReading {
        let s = replace(fence, in: raw ?? "", with: "")
        let dotAll = try? NSRegularExpression(pattern: #"\{.*\}"#, options: [.dotMatchesLineSeparators])
        guard let m = (dotAll ?? braces).firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s), let data = String(s[r]).data(using: .utf8),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ImageReading() }
        if requireCompleteResponse {
            guard d["dates"] is [[String: Any]], d["document_date"] is NSNull || d["document_date"] is [String: Any]
            else { return ImageReading() }
        }
        var out = ImageReading(ok: true)
        for x in (d["dates"] as? [Any]) ?? [] {
            guard let x = x as? [String: Any] else { continue }
            let quote = str(x["quote"])
            let supplied = imageYear(x["year"])
            let yv = quotedDualYear(quote, matching: supplied) ?? supplied ?? quotedYear(quote)
            let place = str(x["where"]).isEmpty ? "other" : str(x["where"])
            let kind = str(x["kind"]).isEmpty ? "?" : str(x["kind"])
            out.dates.append(PageDate(quote: quote, page: intValue(x["page"]), place: place, kind: kind, year: yv,
                                      written: yv.map { imageYearInQuote($0, quote) } ?? false))
        }
        if let dd = d["document_date"] as? [String: Any] {
            let supplied = imageYear(dd["year"])
            out.docQuote = str(dd["quote"])
            out.docYear = quotedDualYear(out.docQuote, matching: supplied) ?? supplied
            if let mo = intValue(dd["month"]), (1...12).contains(mo) { out.docMonth = mo }
        }
        return out
    }

    // MARK: The decision (date_route_pipeline.route)

    public enum EvidenceClass: String, Sendable, Codable {
        /// `folder`: the confirmed date of the folder run the document is in (W47.ct-folder-date).
        case text, image, stamp, estimate, inherited, folder, none
    }

    public struct Decision: Equatable, Sendable, Codable {
        public var year: Int?
        /// The dateline's full historical value, retained as one field across saved runs.
        public var historicalDate: ArchiveDate? = nil
        /// W47.ct-folder-date: a decade's first year (1960 for the 1960s) taken from a folder's range, with no year.
        public var decade: Int? = nil
        public var month: Int?
        /// W46.date-full-date: the day of the date an explicit year rests on, with its month.
        public var day: Int? = nil
        public var dateUncertain: Bool
        public var evidenceClass: EvidenceClass
        public var step: Int?
        public var trace: Trace
        public var check: Check
        /// The id the reply cited ("self", "P1", …) when it cited one.
        public var cited: String?
        /// The quote the year rests on and where it is: for the text, its line; for an estimate, the neighbour's file.
        public var quote: String?
        public var line: Int?
        public var sourceFile: String?
        public var page: Int?
        public var place: String?
        /// Owner call (a): the model's own flag added `Date Uncertain` to an explicit text year.
        public var modelFlagAdded = false
        public var image: ImageReading?
        public var imageNote: String
        /// The route that answered the trace call, and whether it is the measured one (the interval is shown only then).
        public var route = ""
        public var measured = false
        /// W49.proc-metadata-unified-apply: what the one metadata call sent, when it gave the trace; a later re-decision
        /// (the numeric order at Finish, a Live image refresh) checks the quote against the same text.
        public var context: [String: String]? = nil

        public var archiveDate: ArchiveDate? {
            if let historicalDate { return historicalDate }
            if let year { return ArchiveDate(year: year, month: month, day: day) }
            return decade.flatMap(ArchiveDate.init(decade:))
        }
    }

    /// One document's route. `traceRaw` is nil when the call failed; `image` nil when the pass was not sent.
    public static func decide(text: String, near: [Neighbour], traceRaw: String?, image: ImageReading?,
                       imageNote: String, allowStampFallback: Bool = true) -> Decision {
        decide(text: text, near: near, trace: parseTrace(traceRaw), image: image, imageNote: imageNote,
               allowStampFallback: allowStampFallback)
    }

    /// Re-read held evidence locally under a destination collection's settings. Numeric order alone changes
    /// explicit text dates only. Bounds and dual-year changes may also reclassify held image and trace evidence.
    public static func redated(_ decision: Decision, text: String, from previous: ArchiveDatePolicy,
                        to policy: ArchiveDatePolicy) -> Decision {
        let changedBounds = policy.yearRange != previous.yearRange || policy.oldStyleDualYears != previous.oldStyleDualYears
        guard changedBounds || decision.evidenceClass == .text else { return decision }
        var updated = Self.$datePolicy.withValue(policy) {
            Self.$dayFirst.withValue(policy.dayFirst) {
                var trace = decision.trace
                var image = decision.image
                if changedBounds {
                    if let quote = trace.evidence?["quote"], let year = quotedDualYear(quote, matching: trace.year) {
                        trace.year = year; trace.lo = year; trace.hi = year
                    }
                    if let year = trace.year, !yearRange.contains(year) {
                        trace.year = nil; trace.lo = nil; trace.hi = nil
                    }
                    if var reading = image {
                        func recheck(_ year: Int?, quote: String) -> Int? {
                            if let dual = quotedDualYear(quote, matching: year) { return dual }
                            if let year, imageYears.contains(year), imageYearInQuote(year, quote) { return year }
                            return quotedYear(quote)
                        }
                        reading.docYear = recheck(reading.docYear, quote: reading.docQuote)
                        if reading.docYear != image?.docYear { reading.docMonth = nil }
                        reading.dates = reading.dates.map { date in
                            let year = recheck(date.year, quote: date.quote)
                            return PageDate(quote: date.quote, page: date.page, place: date.place, kind: date.kind,
                                            year: year, written: year != nil)
                        }
                        image = reading
                    }
                }
                return decide(text: text, near: [], trace: trace, image: image, imageNote: decision.imageNote,
                              context: decision.context)
            }
        }
        if updated.evidenceClass == .none, decision.evidenceClass == .estimate, let year = decision.year,
           policy.years.contains(year), let quote = decision.quote,
           Self.$datePolicy.withValue(policy, operation: { yearInQuote(year, quote) }) != nil {
            return decision
        }
        updated.route = decision.route
        updated.measured = decision.measured
        return updated
    }

    /// `context` is what the call that gave `tr` sent, by the ids it may cite (the trace prompt's by default; the one
    /// metadata call's window and neighbour openings, W49.proc-metadata-unified-apply).
    public static func decide(text: String, near: [Neighbour], trace tr: Trace, image: ImageReading?,
                       imageNote: String, allowStampFallback: Bool = true,
                       context sent: [String: String]? = nil) -> Decision {
        let cands = candidates(text)
        let own = Set(cands.map(\.year))
        let check = tr.parsed ? evidenceCheck(year: tr.year, evidence: tr.evidence,
                                              context: sent ?? context(text: text, near: near))
            : Check(verdict: "none", reason: "unparsed")
        let cited: String? = tr.evidence.map { $0["neighbour"] ?? "self" }
        var d = Decision(year: nil, month: nil, dateUncertain: true, evidenceClass: .none, step: nil, trace: tr,
                         check: check, cited: cited, image: image, imageNote: imageNote, context: sent)
        let selfText = scalarPrefix(text, textChars)

        func explicitText(_ y: Int) {
            d.year = y; d.dateUncertain = false; d.evidenceClass = .text; d.step = 1
            // The quoted string and its line: the reply's own quote when it cites the document, else the rule's.
            let pick = rulePick(cands.filter { $0.year == y })
            d.historicalDate = pick?.historicalDate
            var dated: Candidate? = nil
            var sources = [text]
            if cited == "self", check.verdict == "valid", let q = tr.evidence?["quote"] {
                d.quote = q
                d.line = lineOf(q, in: selfText) ?? pick.map { $0.lineNo + 1 }
                dated = datedIn(q, year: y)
                sources.insert(q, at: 0)
            } else if let p = pick {
                d.quote = p.line; d.line = p.lineNo + 1
            }
            // W46.date-full-date: the month and day of the reply's own dated quote, else of the rule's dated form;
            // W46.date-full-date-ocr-forms: else of an OCR-damaged form of the year, in the quote, then the text.
            if d.historicalDate == nil { (d.month, d.day) = withOCRForms(dated ?? pick, sources: sources, year: y) }
            // Owner, 2026-11-12 (a): the model's flag may add Date Uncertain to an explicit text year, never remove it.
            if tr.parsed, tr.uncertain { d.dateUncertain = true; d.modelFlagAdded = true }
        }
        func estimate(_ y: Int) {
            d.year = y; d.dateUncertain = true; d.evidenceClass = .estimate; d.step = 4
            d.quote = tr.evidence?["quote"] ?? tr.evidence?["region"]
            d.sourceFile = near.first { $0.label == cited }?.file
            if cited == "self" { d.line = d.quote.flatMap { lineOf($0, in: selfText) } }
        }

        if let y = tr.year, own.contains(y) || check.verdict == "valid", cited == "self" || own.contains(y) {
            explicitText(y)
            return d
        }
        if !cands.isEmpty {
            if let y = tr.year, check.verdict == "valid" { estimate(y); return d }
            // An unparsed or unchecked reply: the rule stage's explicit year stands (08-dating.md, "Fallback").
            if let p = rulePick(cands) {
                d.year = p.year; d.dateUncertain = false; d.evidenceClass = .text; d.step = 1
                d.historicalDate = p.historicalDate
                d.quote = p.line; d.line = p.lineNo + 1
                if p.historicalDate == nil { (d.month, d.day) = withOCRForms(p, sources: [text], year: p.year) }
                if tr.parsed, tr.uncertain { d.dateUncertain = true; d.modelFlagAdded = true }
            }
            return d
        }
        if let image, let y = image.ownYear {
            let ev = image.ownEvidence
            d.quote = ev?.quote; d.page = ev?.page; d.place = ev?.place
            // W46.date-stamp-fallback: a stamped own date dates the stamping, so it is the stamp step, Date Uncertain.
            // W46.p16-stamp-own-date (owner, 2026-11-18): it keeps its month and day, read as an image date's are.
            let stamped = ev?.isStamp == true
            d.year = y; d.dateUncertain = stamped; d.evidenceClass = stamped ? .stamp : .image; d.step = 2
            d.historicalDate = ev.flatMap { explicitHistoricalDate($0.quote, in: imageYears) }.flatMap { $0.year == y ? $0 : nil }
            if d.historicalDate != nil { return d }
            // The month and day of the quoted date the year rests on, unless the reply's document month names another.
            // W46.date-full-date-ocr-forms: an OCR-damaged form in the quote counts too, and a quote of the year with no
            // dated form takes the reply's document month.
            let (m, day) = withOCRForms(datedIn(ev?.quote, year: y), sources: ev.map { [$0.quote] } ?? [], year: y)
            if let m, image.docMonth == nil || image.docMonth == m {
                d.month = m; d.day = day
            } else if m == nil, ev != nil, let dm = image.docMonth {
                d.month = dm
            }
            return d
        }
        // W46.date-stamp-fallback: no own date on the page either, but a stamp or postmark: its year, Date Uncertain,
        // ahead of the neighbour estimate (owner, 2026-11-17; date-stamp-fallback.md), with the month and day it is
        // quoted with when it is the only stamp (W46.p16-stamp-own-date, owner 2026-11-18). A covering document's year still wins (step 3a,
        // `inherit(fromCover:)`).
        if allowStampFallback, let image, let st = image.stampEvidence, let y = st.year {
            d.year = y; d.dateUncertain = true; d.evidenceClass = .stamp; d.step = 2
            d.quote = st.quote; d.page = st.page; d.place = st.place
            // Only where it is the page's only stamped date: the earliest of several is not the page's only date.
            if image.secondRole.count == 1 {
                d.historicalDate = explicitHistoricalDate(st.quote, in: imageYears).flatMap { $0.year == y ? $0 : nil }
                if d.historicalDate == nil {
                    (d.month, d.day) = withOCRForms(datedIn(st.quote, year: y), sources: [st.quote], year: y)
                }
            }
            return d
        }
        if let y = tr.year, check.verdict == "valid" { estimate(y) }
        return d
    }

    /// The 1-based line of the own text that holds the quote (spacing- and case-tolerant), if one does.
    static func lineOf(_ quote: String, in text: String) -> Int? {
        let q = normText(quote)
        guard !q.isEmpty else { return nil }
        for (n, line) in splitLines(text).enumerated() where normText(line).contains(q) { return n + 1 }
        return nil
    }
}
