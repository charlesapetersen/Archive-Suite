import Foundation

// MARK: - Facet types
//
// This file classifies a file's macOS Finder tag array into facets for DISPLAY / SORT / FILTER only.
// Parsing NEVER mutates a file and its result must NEVER drive a destructive write — TagWriter always
// operates on the verbatim raw array, not on these interpreted facets. (See CLAUDE.md → Safety.)
//
// Shared contract: lives in ArchiveCore so all Suite apps interpret tags identically.
// See SPEC/tag-format.md for the authoritative tag vocabulary.

/// The read-state facet — the token the fast-path triage toggles.
public enum ReadState: String, Sendable, CaseIterable {
    case read = "Read"
    case unread = "Unread"
}

/// A single-valued date facet, for naming what the last-wins rule set aside.
public enum DateFacet: String, Sendable, CaseIterable {
    case year = "Year", month = "Month", day = "Day", decade = "Decade", historical = "Date", sentWith = "Sent With"
}

/// A date facet that had more than one token on one file. `kept` is the token the facet reads (nil for
/// a malformed `Sent With` with no valid one beside it); `setAside` are the others, verbatim, in file order.
public struct DateAmbiguity: Sendable, Equatable {
    public let facet: DateFacet
    public let kept: String?
    public let setAside: [String]
    public init(facet: DateFacet, kept: String?, setAside: [String]) {
        self.facet = facet; self.kept = kept; self.setAside = setAside
    }

    /// "Two Year tags: 1984 is used, 1980 was set aside."
    public var summary: String {
        let others = setAside.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
        guard let kept else { return "\(facet.rawValue) tag not read as a date: \(others)." }
        let count = setAside.count == 1 ? "Two" : String(setAside.count + 1)
        let verb = setAside.count == 1 ? "was" : "were"
        return "\(count) \(facet.rawValue) tags: \(kept.trimmingCharacters(in: .whitespaces)) is used, \(others) \(verb) set aside."
    }
}

/// A file's tags parsed into facets. `raw` is preserved verbatim and is the source of truth.
public struct DocumentTags: Sendable, Equatable {
    public struct Month: Sendable, Equatable {
        public var number: Int
        public var name: String
        public init(number: Int, name: String) { self.number = number; self.name = name }
    }

    public let raw: [String]          // verbatim tag names, original order — never mutated here
    public let labelNumber: Int?

    public var year: Int?
    public var month: Month?
    public var day: Int?
    public var dateUncertain: Bool
    public var historicalDate: ArchiveDate?
    public var historicalDateToken: String?
    public var decade: Int?           // decade START year, e.g. 1970 (from "1970s"); nil when absent
    public var quality: Int?          // 1...3; nil = unrated (the wire never carries Q0)
    public var readState: ReadState?
    /// The item type (W40.suite-item-types): the `Box`/`Folder` token when the file has one, else what its
    /// Finder label means under the root's `ItemTypeColors` (`itemTypeFromColour`). The token wins.
    public var itemType: ItemType?
    /// The verbatim `Box`/`Folder` token consumed for the type (last wins; an earlier one is a subject).
    public var itemTypeToken: String?
    /// The type the file's Finder label means under the colours `parse` was given; nil without them.
    public var itemTypeFromColour: ItemType?
    /// The file's Finder colour label, if any (display only; it is not the type).
    public var finderLabel: FinderLabel? { FinderLabel(labelNumber: labelNumber) }
    /// Human-set Subject flag, independent of Q1–Q3 importance and execution failure.
    /// The raw subject occurrences and spellings remain intact; this never drives a write.
    public static let poorOCRTag = "OCR Poor"
    public var hasPoorOCR: Bool { raw.contains { isSameTag($0, Self.poorOCRTag) } }

    public var subjects: [String]     // everything not claimed by another facet, verbatim

    // The EXACT verbatim raw token that was consumed for each single-valued date/quality facet
    // (the "last one wins" winner). These — never a facet PREDICATE over all tokens — are what a
    // facet-replacing edit removes, so a subject that merely parses as a facet is never destroyed.
    // `nil` when the facet is absent. (See CORE DIRECTIVE: classification must not drive a write.)
    public var yearToken: String?
    public var monthToken: String?
    public var dayToken: String?
    public var decadeToken: String?   // the verbatim raw token consumed for the decade facet ("1970s")
    public var qualityToken: String?  // canonical Q1...Q3 or current phone P7...P10 wire input

    // W37.dual-date: the covering letter's date, carried as ONE whole-value token ("Sent With 1958-03-12")
    // so its precision never cross-pairs with the item's own Year/Month/Day. Last valid token wins; an
    // earlier one is demoted to a subject (visible, never silently merged). `sentWithUncertain` is
    // independent of `dateUncertain`.
    public var sentWith: ArchiveDate?
    public var sentWithUncertain: Bool
    public var sentWithToken: String?

    /// W40.reader-field-status: the fields whose `Checked <Field>` tag the file carries (`CheckableField`).
    public var checkedFields: Set<CheckableField>

    public init(
        raw: [String], labelNumber: Int?,
        year: Int?, month: Month?, day: Int?, dateUncertain: Bool, decade: Int?,
        quality: Int?, readState: ReadState?, itemType: ItemType?, subjects: [String],
        yearToken: String?, monthToken: String?, dayToken: String?, decadeToken: String?,
        qualityToken: String?,
        sentWith: ArchiveDate? = nil, sentWithUncertain: Bool = false, sentWithToken: String? = nil,
        itemTypeToken: String? = nil, itemTypeFromColour: ItemType? = nil,
        checkedFields: Set<CheckableField> = [],
        historicalDate: ArchiveDate? = nil, historicalDateToken: String? = nil
    ) {
        self.raw = raw; self.labelNumber = labelNumber
        self.year = year; self.month = month; self.day = day
        self.dateUncertain = dateUncertain; self.decade = decade
        // Normalize off-scale values to unrated so `Q0` — which the wire never carries — cannot enter
        // the model through a hand-built value either.
        self.quality = quality.flatMap { (1...3).contains($0) ? $0 : nil }
        self.readState = readState; self.itemType = itemType
        self.itemTypeToken = itemTypeToken; self.itemTypeFromColour = itemTypeFromColour
        self.subjects = subjects
        self.yearToken = yearToken; self.monthToken = monthToken; self.dayToken = dayToken
        self.decadeToken = decadeToken
        self.qualityToken = qualityToken
        self.sentWith = sentWith; self.sentWithUncertain = sentWithUncertain
        self.sentWithToken = sentWithToken
        self.checkedFields = checkedFields
        self.historicalDate = historicalDate
        self.historicalDateToken = historicalDateToken
    }

    /// Chronological sort key. **No epoch limit** (medieval-safe). The item's OWN date sorts; when it
    /// has none, the sent-with (covering letter) date is the fallback (owner, 2026-10-05) — check
    /// `sortsBySentWith` to label it. `nil` when neither exists → the caller sorts undated rows to the end.
    /// Month/day absent count as 0, so a year-only doc sorts just before its January.
    public var sortDate: Int? { ownSortDate ?? sentWith?.sortKey }

    /// Sort key of the item's own date alone (no sent-with fallback).
    public var ownSortDate: Int? {
        historicalDate?.sortKey ?? DocumentTags.sortDateKey(year: year, month: month?.number, day: day, decade: decade)
    }

    /// The primary date, either a whole-value date or the legacy Finder facets.
    public var ownDate: ArchiveDate? {
        if let historicalDate { return historicalDate }
        if let year {
            return ArchiveDate(year: year, month: month?.number, day: day)
        }
        guard month == nil, day == nil else { return nil }
        return decade.flatMap(ArchiveDate.init(decade:))
    }

    /// True when `sortDate` comes from the sent-with fallback, i.e. the item has no own date.
    public var sortsBySentWith: Bool { ownSortDate == nil && sentWith != nil }

    /// Each role's sort key, for a date filter that matches either date (owner, 2026-10-05).
    public var dateKeysByRole: [DateRole: Int] {
        var keys: [DateRole: Int] = [:]
        if let own = ownSortDate { keys[.own] = own }
        if let sent = sentWith { keys[.sentWith] = sent.sortKey }
        return keys
    }

    /// True when a sent-with date needs review: a second valid token was demoted to a subject, or a
    /// `Sent With <digit…>` token is malformed (e.g. `Sent With 1958-13`). A prose subject such as
    /// `Sent With Love` is not a date and does not count.
    public var sentWithIsAmbiguous: Bool { dateAmbiguities.contains { $0.facet == .sentWith } }

    /// Each date facet that had more than one token (W40.fix-reader-date-ambiguity, ledger R-47). The
    /// last-wins rule still reads the file; this only names what it set aside, so the user can review
    /// it. Every token that parses as a date facet is consumed by it, so a date-shaped token left among
    /// `subjects` is exactly one the rule demoted. Facet order is Year, Month, Day, Decade, Sent With.
    /// A Year beside a Decade is not ambiguous: the SPEC has a Year supersede a Decade.
    /// A set-aside token that only repeats the kept one (`" 1980"` beside `"1980"`) is not a second date.
    public var dateAmbiguities: [DateAmbiguity] {
        var setAside: [DateFacet: [String]] = [:]
        for subject in subjects {
            guard let facet = Self.demotedDateFacet(subject) else { continue }
            let kept = winningToken(facet)?.trimmingCharacters(in: .whitespaces)
            if subject.trimmingCharacters(in: .whitespaces) != kept { setAside[facet, default: []].append(subject) }
        }
        return DateFacet.allCases.compactMap { facet in
            setAside[facet].map { DateAmbiguity(facet: facet, kept: winningToken(facet), setAside: $0) }
        }
    }

    /// True when any date facet had more than one token; see `dateAmbiguities`.
    public var dateIsAmbiguous: Bool { !dateAmbiguities.isEmpty }

    private func winningToken(_ facet: DateFacet) -> String? {
        switch facet {
        case .year: return yearToken
        case .month: return monthToken
        case .day: return dayToken
        case .decade: return decadeToken
        case .historical: return historicalDateToken
        case .sentWith: return sentWithToken
        }
    }

    /// The date facet a subject would have filled, or nil. A `Sent With <digit…>` token that is not a
    /// valid date (`Sent With 1958-13`) counts too: it is a date the rule could not read. A prose subject
    /// such as `Sent With Love` does not.
    private static func demotedDateFacet(_ subject: String) -> DateFacet? {
        let s = subject.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix(SentWithTag.prefix) {
            let date = s.dropFirst(SentWithTag.prefix.count)
            let magnitude = date.first == "-" ? date.dropFirst() : date
            return magnitude.first.map { ("0"..."9").contains($0) } == true ? .sentWith : nil
        }
        if parseHistoricalDate(s) != nil { return .historical }
        if parseYear(s) != nil { return .year }
        if parseMonth(s) != nil { return .month }
        if parseDay(s) != nil { return .day }
        if parseDecade(s) != nil { return .decade }
        return nil
    }

    /// Display form of the sent-with date, e.g. "Mar 12, 1958"; `nil` when absent.
    public var displaySentWith: String? { sentWith?.display }

    /// The canonical chronological sort key from already-parsed numeric date components — the single
    /// source of truth for the SPEC sort formula (`year * 10_000 + month * 100 + day`), shared by every
    /// Suite app so a sort key never drifts between them: Reader via `sortDate` (typed facets), Notes via
    /// `Item.sortDate` (a `date:String?` + precision it parses into these components). **No epoch limit**
    /// (medieval-safe). Year wins over decade; absent month/day count as `0` so a year-only doc sorts just
    /// before its January. Returns `nil` when neither a year nor a decade is known → the caller sorts
    /// undated rows to the end. Sort-only (display, never a corpus write) → no file-safety stakes.
    public static func sortDateKey(year: Int?, month: Int?, day: Int?, decade: Int?) -> Int? {
        if let year { return year * 10_000 + (month ?? 0) * 100 + (day ?? 0) }
        if let decade { return decade * 10_000 }
        return nil
    }

    /// When true, the derived date is speculative and should be shown in italics.
    /// (`Date Uncertain` flags a speculative year; the file usually still carries a Year tag.)
    public var dateIsSpeculative: Bool { dateUncertain || (historicalDate == nil && year == nil && decade != nil) }

    /// Tokens for the "File tags" column and the tag cloud: the raw tags minus the WINNING date facets
    /// (yearToken / monthToken / dayToken / `Date Uncertain`), the item-type token and read-state
    /// (`Read`/`Unread`), since those have their own columns. Demoted same-facet tokens (e.g. "1984" when year=1980) stay visible.
    public var topicalTags: [String] {
        let excluded: Set<String> = {
            var s = Set<String>()
            if let t = historicalDateToken { s.insert(t) }
            if let t = yearToken { s.insert(t) }
            if let t = monthToken { s.insert(t) }
            if let t = dayToken { s.insert(t) }
            if let t = decadeToken { s.insert(t) }
            if let t = sentWithToken { s.insert(t) }
            if let t = itemTypeToken { s.insert(t) }
            return s
        }()
        return raw.filter { token in
            let s = token.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { return false }
            if ReadState.allCases.contains(where: { $0.rawValue.caseInsensitiveCompare(s) == .orderedSame }) { return false }
            if s.caseInsensitiveCompare("Date Uncertain") == .orderedSame { return false }
            if s == SentWithTag.uncertainToken { return false }
            if CheckableField(token: s) != nil { return false }
            if excluded.contains(token) { return false }
            return true
        }
    }

    /// Human-readable date for the "Document date" column. `nil` when undated.
    /// Year only → "1980"; +month → "Mar 1980"; +day → "Mar 25, 1980".
    public var displayDate: String? {
        if let historicalDate { return historicalDate.display }
        guard let year else { return decadeToken }
        guard let month else { return String(year) }
        let mon = DocumentTags.monthNames[month.number - 1].prefix(3)
        if let day { return "\(mon) \(day), \(year)" }
        return "\(mon) \(year)"
    }
}

// MARK: - Parsing

extension DocumentTags {
    /// Classify a raw tag array (+ optional Finder label number) into facets.
    /// Order of checks matters: read-state / quality (including the current phone P wire spellings) / month / day
    /// are recognized before the generic bare-number "year" test. `colours` says which Finder colour meant
    /// which item type for material marked before the `Box`/`Folder` tokens (the root's setting); with
    /// `.none`, only a token gives a type.
    public static func parse(raw: [String], labelNumber: Int?, colours: ItemTypeColors = .none) -> DocumentTags {
        var year: Int?
        var month: Month?
        var day: Int?
        var dateUncertain = false
        var decade: Int?
        var quality: Int?
        var readState: ReadState?
        var subjects: [String] = []

        // The verbatim raw token consumed for each single-valued date/quality facet ("last one
        // wins"). When a SECOND token also parses as the same facet, the previous winner is demoted
        // back to a subject so it stays visible AND so a facet edit only ever removes this one token.
        var yearToken: String?
        var monthToken: String?
        var dayToken: String?
        var decadeToken: String?
        var historicalDate: ArchiveDate?
        var historicalDateToken: String?
        var qualityToken: String?
        var sentWith: ArchiveDate?
        var sentWithUncertain = false
        var sentWithToken: String?

        var itemTypeToken: String?
        var tokenType: ItemType?
        var checkedFields = Set<CheckableField>()
        let label = FinderLabel(labelNumber: labelNumber)

        var historicalPosition: Int?
        var yearPosition: Int?
        var decadePosition: Int?
        for (position, token) in raw.enumerated() {
            let s = token.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }

            // Read state — exact whole-string, case-insensitive (never substring).
            if let rs = ReadState.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(s) == .orderedSame }) {
                readState = rs
                continue
            }
            // Sent-with date (W37) — exact title-cased prefix, whole value; before the generic facets.
            if s == SentWithTag.uncertainToken {
                sentWithUncertain = true
                continue
            }
            if let d = SentWithTag.parse(s) {
                if let prev = sentWithToken { subjects.append(prev) }
                sentWith = d; sentWithToken = token
                continue
            }
            // A field check (W40.reader-field-status): `Checked Date`, `Checked Publication`.
            if let f = CheckableField(token: s) {
                checkedFields.insert(f)
                continue
            }
            // Date Uncertain.
            if s.caseInsensitiveCompare("Date Uncertain") == .orderedSame {
                dateUncertain = true
                continue
            }
            // Quality — canonical `Q1`...`Q3` plus current phone `P7`...`P10` wire spellings, aliased on read
            // (`P10`→3, `P9`→2, `P8`→1, `P7`→unrated). ONE facet with ONE last-token-wins winner
            // whichever way it is spelled, so a shadowed token is demoted to a subject and stays
            // visible, and a facet edit still only ever removes this single winner.
            if isRatingToken(s) {
                if let prev = qualityToken { subjects.append(prev) }
                quality = parseQuality(s); qualityToken = token
                continue
            }
            if let date = parseHistoricalDate(s) {
                if let previous = historicalDateToken { subjects.append(previous) }
                historicalDate = date
                historicalDateToken = token
                historicalPosition = position
                continue
            }
            // Month "MM Month".
            if let m = parseMonth(s) {
                if let prev = monthToken { subjects.append(prev) }
                month = m; monthToken = token
                continue
            }
            // Day "Day N".
            if let d = parseDay(s) {
                if let prev = dayToken { subjects.append(prev) }
                day = d; dayToken = token
                continue
            }
            // Decade — "NNNNs" (checked before the bare-number Year test; the trailing 's'
            // means it can't collide with parseYear, so relative order is immaterial).
            if let dec = parseDecade(s) {
                if let prev = decadeToken { subjects.append(prev) }
                decade = dec; decadeToken = token
                decadePosition = position
                continue
            }
            // Year — bare 3–4 digit number (medieval-friendly: 800, 1215, 1980).
            if let y = parseYear(s) {
                if let prev = yearToken { subjects.append(prev) }
                year = y; yearToken = token
                yearPosition = position
                continue
            }
            // Item type — the exact reserved token `Box` / `Folder`; last wins, an earlier one is a subject.
            if let t = ItemType(token: token) {
                if let prev = itemTypeToken { subjects.append(prev) }
                tokenType = t; itemTypeToken = token
                continue
            }
            // A colour-name token that matches the file's actual Finder label is the label's own token,
            // not a subject (a doc about the "Red Scare" with NO red label keeps "Red" as a subject).
            // Exact spelling, as Finder writes it and as a colour edit removes it.
            if let label, label.tokenName == token {
                continue
            }
            // Everything else is a subject — kept verbatim.
            subjects.append(token)
        }

        // A later replacement must win even if a duplicate whole date was left verbatim as a subject.
        if let historicalPosition, let legacyPosition = yearPosition ?? decadePosition,
           legacyPosition > historicalPosition, let token = historicalDateToken {
            subjects.append(token)
            historicalDate = nil
            historicalDateToken = nil
        }
        let fromColour = colours.type(forLabel: labelNumber)
        return DocumentTags(
            raw: raw, labelNumber: labelNumber,
            year: year, month: month, day: day, dateUncertain: dateUncertain, decade: decade,
            quality: quality, readState: readState, itemType: tokenType ?? fromColour, subjects: subjects,
            yearToken: yearToken, monthToken: monthToken, dayToken: dayToken, decadeToken: decadeToken,
            qualityToken: qualityToken,
            sentWith: sentWith, sentWithUncertain: sentWithUncertain, sentWithToken: sentWithToken,
            itemTypeToken: itemTypeToken, itemTypeFromColour: fromColour,
            checkedFields: checkedFields, historicalDate: historicalDate, historicalDateToken: historicalDateToken
        )
    }

    public static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// The current phone Priority wire spelling, `P7`...`P10`. Reader does not write these; this parser
    /// accepts them until W19.q7 changes the phone protocol. Deliberately strict about a zero-padded `P07`:
    /// **EXACT match only** — `P7`, `P8`, `P9`, `P10`, upper or lower case, and nothing else.
    /// ⚠️ An earlier version of this was deliberately LENIENT about zero-padding, on the reasoning that a token
    /// this parser rejects becomes a SUBJECT and so leaks into the Subjects vocabulary. That reasoning inverted
    /// the SPEC's own ranking of the two risks, and the adversarial pass caught it: `Int("07")`/`Int("+7")` mean
    /// the lenient set included `P07`, `P007`, `P010`, `P+7` — **exactly the shape of an archival box/folder
    /// code**. Any such SUBJECT then won the rating facet, and a rating edit REMOVES the facet's token, so
    /// leniency bought a cosmetic vocabulary annoyance at the price of a **destructive write on a real subject**.
    /// Classification must never drive a write. Strict here; the vocabulary can tolerate a stray suggestion.
    public static func parsePriority(_ s: String) -> Int? {
        guard let first = s.first, first == "P" || first == "p" else { return nil }
        let digits = String(s.dropFirst())
        guard let n = Int(digits), (7...10).contains(n), digits == String(n) else { return nil }
        return n
    }

    /// Canonical rating tokens in ascending order. Absence represents unrated; `Q0` is never a token.
    public static let qualityTokens = ["Q1", "Q2", "Q3"]

    /// The tag to WRITE for a rating, and the single place that spells one. `nil` for unrated and for any
    /// off-scale value, because unrated is written as the ABSENCE of a token — the wire never carries `Q0`.
    public static func qualityTag(for quality: Int?) -> String? {
        guard let q = quality, (1...3).contains(q) else { return nil }
        return qualityTokens[q - 1]
    }

    /// Parse the unified Quality facet, 1...3. Current phone `P` values alias on read without rewriting any
    /// bytes: `P8`→1, `P9`→2, `P10`→3, while `P7` is unrated and therefore returns `nil` — as does any
    /// token that is not a rating at all, `Q0` included. Use `isRatingToken` to tell those two apart.
    public static func parseQuality(_ s: String) -> Int? {
        // Case-SENSITIVE and exact: the SPEC's Quality row says "exactly one of `Q1` `Q2` `Q3`", and every
        // token in the contract except Read/Unread is an exact match. Accepting `q2` would consume a
        // fiscal-quarter subject as the rating facet — and a rating edit then removes it from the file.
        if s.count == 2, s.first == "Q", let n = Int(s.dropFirst()), (1...3).contains(n) { return n }
        guard let legacy = parsePriority(s), legacy >= 8 else { return nil }
        return legacy - 7
    }

    /// Whether the token OCCUPIES the rating facet, regardless of what it evaluates to. The phone-wire `P7`
    /// does — it is a recognized rating spelling that happens to mean unrated — which is what keeps it out
    /// of the Subjects vocabulary. A literal `Q0` does NOT, so it stays an ordinary subject.
    public static func isRatingToken(_ s: String) -> Bool {
        parseQuality(s) != nil || parsePriority(s) == 7
    }

    /// "MM Month" where MM is 1...12 and the name matches that month (case-insensitive).
    public static func parseMonth(_ s: String) -> Month? {
        let parts = s.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, let num = oneOrTwoDigits(parts[0]), (1...12).contains(num) else { return nil }
        guard monthNames[num - 1].caseInsensitiveCompare(String(parts[1])) == .orderedSame else { return nil }
        return Month(number: num, name: monthNames[num - 1])
    }

    /// "Day N" where N is 1...31. Written unpadded; a reader also takes one leading zero ("Day 05").
    public static func parseDay(_ s: String) -> Int? {
        let parts = s.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].caseInsensitiveCompare("Day") == .orderedSame,
              let n = oneOrTwoDigits(parts[1]), (1...31).contains(n) else { return nil }
        return n
    }

    /// One or two ASCII digits, nothing else. `Int(_:)` alone also takes a sign and any number of leading
    /// zeros, which let `+12 December`, `0007 July` and `Day 013` fill a facet (W40.e6) — and a facet edit
    /// removes the token it consumed, so a lookalike subject was one edit away from being deleted.
    private static func oneOrTwoDigits(_ s: Substring) -> Int? {
        guard (1...2).contains(s.count), s.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int(s)
    }

    /// Bare integer of 3–4 digits. Display/sort-only; a numeric subject (a box number, a book title
    /// like "1984") can collide here — acceptable because it never affects a write, and the user can
    /// correct a mis-derived facet in the UI.
    public static func parseYear(_ s: String) -> Int? {
        guard (3...4).contains(s.count), s.allSatisfy(\.isNumber), let y = Int(s) else { return nil }
        return y
    }

    /// A decade token "NNNNs": 3–4 digits whose last digit is 0, then a lowercase 's'
    /// (e.g. "1970s", medieval-friendly "970s"). Returns the decade START year (1970).
    /// ASCII digits only: `Int(_:)` also takes a sign, so `-170s` was a decade starting in -170 and `+00s`
    /// one starting in 0 (W40.e6).
    public static func parseDecade(_ s: String) -> Int? {
        guard (4...5).contains(s.count), s.hasSuffix("s") else { return nil }
        let digits = s.dropLast()
        guard digits.allSatisfy({ ("0"..."9").contains($0) }), let y = Int(digits), y % 10 == 0 else { return nil }
        return y
    }

    public static let historicalDatePrefix = "Date "

    public static func parseHistoricalDate(_ token: String) -> ArchiveDate? {
        guard token.hasPrefix(historicalDatePrefix),
              let date = ArchiveDate.parse(wireValue: String(token.dropFirst(historicalDatePrefix.count))),
              date.requiresWholeDateTag else { return nil }
        return date
    }

    /// True if the trimmed token looks like ANY date facet (year, month, day, decade, "Date Uncertain").
    /// Used to keep date-like tokens out of display surfaces (tag cloud, tag filter suggestions) even
    /// when they were demoted to `subjects` during a facet collision.
    public static func isDateFacetLike(_ tag: String) -> Bool {
        let s = tag.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return false }
        if s.caseInsensitiveCompare("Date Uncertain") == .orderedSame { return true }
        if parseHistoricalDate(s) != nil { return true }
        if parseYear(s) != nil { return true }
        if parseMonth(s) != nil { return true }
        if parseDay(s) != nil { return true }
        if parseDecade(s) != nil { return true }
        if s == SentWithTag.uncertainToken || SentWithTag.parse(s) != nil { return true }
        return false
    }
}
