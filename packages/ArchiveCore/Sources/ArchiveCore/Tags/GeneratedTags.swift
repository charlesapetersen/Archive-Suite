import Foundation

/// The Processor's tag vocabulary and formatting — the struct that `TagGenerator` builds and
/// `MacOSTagger` writes.  Pure value type, no LLM dependencies.  Moved to ArchiveCore so that
/// Archive Notes (and any future consumer) can read/format the same vocabulary without pulling
/// in Processor's LLM stack.
///
/// The emit order of `allTags` and the title-casing / date-token formatting are the canonical
/// source for `SPEC/tag-format.md §Finder tags (page 1)`.
public struct GeneratedTags: Codable, Sendable {
    public var historicalDate: ArchiveDate?
    public var year: String?             // e.g. "1987"
    public var month: String?            // e.g. "3 March"
    public var day: String?              // e.g. "Day 15"
    public var dateUncertain: Bool
    /// W37.dual-date: the covering letter's date when this document is an enclosure with its own date;
    /// written as one `Sent With …` token. `sentWithUncertain` is independent of `dateUncertain`.
    public var sentWith: ArchiveDate?
    public var sentWithUncertain: Bool
    public var ocrFailed: Bool
    public var subjectTags: [String]
    /// Human-set 0...3 rating. Zero is deliberately represented by the absence of a Finder tag.
    public var quality: Int
    public var colorTag: String?         // the Finder colour the user chose for a Box/Folder item, if any

    // Extended metadata for JSON export
    public var format: String?           // e.g. "letter", "memo", "newspaper article"
    public var authorName: String?
    public var recipientName: String?
    public var authorLocation: String?
    public var recipientLocation: String?
    public var publicationName: String?

    public init(
        year: String? = nil,
        month: String? = nil,
        day: String? = nil,
        dateUncertain: Bool = false,
        sentWith: ArchiveDate? = nil,
        sentWithUncertain: Bool = false,
        ocrFailed: Bool = false,
        subjectTags: [String] = [],
        quality: Int = 0,
        colorTag: String? = nil,
        format: String? = nil,
        authorName: String? = nil,
        recipientName: String? = nil,
        authorLocation: String? = nil,
        recipientLocation: String? = nil,
        publicationName: String? = nil,
        historicalDate: ArchiveDate? = nil
    ) {
        self.historicalDate = historicalDate
        self.year = year
        self.month = month
        self.day = day
        self.dateUncertain = dateUncertain
        self.sentWith = sentWith
        self.sentWithUncertain = sentWithUncertain
        self.ocrFailed = ocrFailed
        self.subjectTags = subjectTags
        self.quality = quality
        self.colorTag = colorTag
        self.format = format
        self.authorName = authorName
        self.recipientName = recipientName
        self.authorLocation = authorLocation
        self.recipientLocation = recipientLocation
        self.publicationName = publicationName
    }

    /// Capitalize only the first letter of each word, preserving the rest (unlike .capitalized which lowercases non-initial letters).
    public static func capitalizeFirstLetters(_ string: String) -> String {
        string.split(separator: " ", omittingEmptySubsequences: false).map { word in
            guard let first = word.first else { return String(word) }
            return String(first).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    public var allTags: [String] {
        var tags: [String] = []
        if ocrFailed {
            tags.append("OCR Failed")
            // Quality is human-set rather than inferred from OCR, so a failed OCR pass must not
            // discard the operator's rating. Keep it before the optional Finder-colour token, as
            // every other GeneratedTags path does.
            if let qualityTag = DocumentTags.qualityTag(for: quality) { tags.append(qualityTag) }
            if let c = colorTag { tags.append(c) }
            return tags
        }
        if let historicalDate {
            tags += TagEditing.dateTokens(for: historicalDate)
        } else {
            if let y = year { tags.append(y) }
            if let m = month { tags.append(Self.capitalizeFirstLetters(m)) }
            if let d = day { tags.append(d) }
        }
        if dateUncertain { tags.append("Date Uncertain") }
        if let sentWith {
            tags.append(SentWithTag.token(for: sentWith))
            if sentWithUncertain { tags.append(SentWithTag.uncertainToken) }
        }
        tags.append(contentsOf: subjectTags.map { Self.capitalizeFirstLetters($0) })
        if let qualityTag = DocumentTags.qualityTag(for: quality) { tags.append(qualityTag) }
        if let c = colorTag { tags.append(c) }
        return tags
    }

    /// Machine-readable date string (ISO 8601 partial), e.g. "1987-03-15", "1987-03", "1987"
    public var machineDate: String? {
        if let historicalDate { return historicalDate.wireValue }
        guard let y = year else { return nil }
        var date = y
        if let m = month, let monthNum = Self.monthNumber(from: m) {
            date += String(format: "-%02d", monthNum)
            if let d = day, let dayNum = Self.dayNumber(from: d) {
                date += String(format: "-%02d", dayNum)
            }
        }
        return date
    }

    /// Parse a month from the Month tag form ("3 March" or "03 March"), a bare number, or a bare name — so
    /// the JSON `date` doesn't silently drop a month the user typed as "March" instead of "3 March".
    public static func monthNumber(from s: String) -> Int? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if let m = DocumentTags.parseMonth(trimmed) { return m.number }
        if let n = Int(trimmed.prefix(2)), (1...12).contains(n) { return n }
        if let n = Int(trimmed), (1...12).contains(n) { return n }
        let lower = trimmed.lowercased()
        let names = ["january", "february", "march", "april", "may", "june",
                     "july", "august", "september", "october", "november", "december"]
        if let idx = names.firstIndex(where: { lower.contains($0) }) { return idx + 1 }
        return nil
    }

    /// Canonical English month names — the single source for building "MM MonthName" date tags.
    public static let englishMonthNames = ["January", "February", "March", "April", "May", "June",
                                           "July", "August", "September", "October", "November", "December"]

    /// Build a month tag for a 1...12 month, with no leading zero ("3 March"; owner, 2026-11-13); nil for an
    /// out-of-range month. `TagEditing.monthToken` writes the same string.
    public static func monthTag(_ month: Int) -> String? {
        guard (1...12).contains(month) else { return nil }
        return "\(month) \(englishMonthNames[month - 1])"
    }

    /// Parse a day-of-month from "Day 15", "day 15", or "15".
    public static func dayNumber(from s: String) -> Int? {
        let digits = s.filter { $0.isNumber }
        guard let n = Int(digits), (1...31).contains(n) else { return nil }
        return n
    }

    /// Coerce a JSON value to a trimmed non-empty String — LLMs often return year/month/day as a
    /// JSON *number* (`"year": 1987`), which `as? String` would drop, spuriously forcing a no-date.
    /// Truncate fractional numbers toward zero and ignore numbers that cannot fit in an Int.
    public static func stringField(_ value: Any?) -> String? {
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        // Foundation can bridge a Double above Int.max to Int.max. Check the Double before that cast.
        if let d = value as? Double {
            guard let i = Int(exactly: d.rounded(.towardZero)) else { return nil }
            // An exact decimal below Int.min can round up to Int.min when bridged to Double.
            if i == Int.min, let decimal = value as? NSDecimalNumber, decimal.decimalValue < Decimal(Int.min) {
                return nil
            }
            return String(i)
        }
        if let i = value as? Int { return String(i) }
        return nil
    }
}
