import Foundation

/// One archival date at its recorded precision, or a closed interval with independently precise
/// endpoints. Years use astronomical numbering internally: 1 is 1 CE, 0 is 1 BCE, -1 is 2 BCE.
public struct ArchiveDate: Sendable, Hashable, Codable {
    public enum Precision: String, Sendable, Codable, CaseIterable {
        case decade, year, month, day, interval
    }

    public static let supportedYears = -9999...9999

    /// For an interval these components describe its start.
    public let year: Int
    public let month: Int?
    public let day: Int?
    public let precision: Precision

    private indirect enum Extent: Sendable, Hashable {
        case interval(ArchiveDate, ArchiveDate)
    }

    private let extent: Extent?

    public var endpoints: (start: ArchiveDate, end: ArchiveDate)? {
        guard case let .interval(start, end)? = extent else { return nil }
        return (start, end)
    }

    /// Decade shorthand retains its established CE spelling and bounds.
    public init?(decade start: Int) {
        guard (100...9990).contains(start), start % 10 == 0 else { return nil }
        year = start
        month = nil
        day = nil
        precision = .decade
        extent = nil
    }

    /// A year, month or day in the proleptic Gregorian calendar.
    public init?(year: Int, month: Int? = nil, day: Int? = nil) {
        guard Self.supportedYears.contains(year) else { return nil }
        if let month { guard (1...12).contains(month) else { return nil } }
        if let day {
            guard let month, (1...Self.daysIn(month: month, year: year)).contains(day) else { return nil }
        }
        self.year = year
        self.month = month
        self.day = day
        precision = day != nil ? .day : (month != nil ? .month : .year)
        extent = nil
    }

    /// Endpoints are inclusive at their recorded precision. For example, March through June ends on June 30.
    public init?(start: ArchiveDate, end: ArchiveDate) {
        guard start.precision != .interval, end.precision != .interval,
              start.sortKey <= end.endSortKey else { return nil }
        year = start.year
        month = start.month
        day = start.day
        precision = .interval
        extent = .interval(start, end)
    }

    /// Keep short numbers and signed years in a labelled Finder token so existing numeric subjects stay subjects.
    public var requiresWholeDateTag: Bool { precision == .interval || year < 100 }

    /// Codable as the single wire string ("1958-03"), decoded through the strict parser, so a
    /// persisted value can never hold components the failable initialisers would reject.
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let d = ArchiveDate.parse(wireValue: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid ArchiveDate \(s)"))
        }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wireValue)
    }

    /// Chronological order uses the start and retains the established positions for imprecise dates.
    public var sortKey: Int { year * 10_000 + (month ?? 0) * 100 + (day ?? 0) }

    /// Inclusive last day covered by the date, including its implied precision.
    public var endSortKey: Int {
        switch precision {
        case .interval: return endpoints!.end.endSortKey
        case .decade: return (year + 9) * 10_000 + 1231
        case .year: return year * 10_000 + 1231
        case .month: return sortKey + Self.daysIn(month: month!, year: year)
        case .day: return sortKey
        }
    }

    public var wireValue: String {
        switch precision {
        case .interval: return endpoints!.start.wireValue + ".." + endpoints!.end.wireValue
        case .decade: return "\(year)s"
        case .year: return String(year)
        case .month: return String(format: "%d-%02d", year, month!)
        case .day: return String(format: "%d-%02d-%02d", year, month!, day!)
        }
    }

    /// Strict canonical wire spelling. Years have no leading zeros, months and days have two digits,
    /// and intervals have exactly two endpoints separated by two dots.
    public static func parse(wireValue s: String) -> ArchiveDate? {
        let parts = s.components(separatedBy: "..")
        if parts.count == 1 { return parsePoint(parts[0]) }
        guard parts.count == 2, let start = parsePoint(parts[0]), let end = parsePoint(parts[1]) else { return nil }
        return ArchiveDate(start: start, end: end)
    }

    private static func parsePoint(_ s: String) -> ArchiveDate? {
        guard s.allSatisfy(\.isASCII) else { return nil }
        if s.hasSuffix("s") {
            guard let y = parseYear(String(s.dropLast())) else { return nil }
            return ArchiveDate(decade: y)
        }
        let magnitude = s.first == "-" ? s.dropFirst() : s[...]
        let parts = magnitude.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first else { return nil }
        let yearText = (s.first == "-" ? "-" : "") + first
        guard (1...3).contains(parts.count), let y = parseYear(yearText) else { return nil }
        var month: Int?
        var day: Int?
        if parts.count >= 2 { guard let m = twoDigits(parts[1]) else { return nil }; month = m }
        if parts.count == 3 { guard let d = twoDigits(parts[2]) else { return nil }; day = d }
        return ArchiveDate(year: y, month: month, day: day)
    }

    public static func yearDisplay(_ year: Int) -> String {
        if year <= 0 { return "\(1 - year) BCE" }
        if year < 100 { return "\(year) CE" }
        return String(year)
    }

    public var display: String {
        switch precision {
        case .interval: return endpoints!.start.display + " – " + endpoints!.end.display
        case .decade: return "\(year)s"
        case .year: return Self.yearDisplay(year)
        case .month, .day:
            let mon = DocumentTags.monthNames[month! - 1].prefix(3)
            let displayedYear = Self.yearDisplay(year)
            if let day { return "\(mon) \(day), \(displayedYear)" }
            return "\(mon) \(displayedYear)"
        }
    }

    /// Display form suitable for seeding a shared date field, including a parseable interval separator.
    public var entryText: String {
        guard let endpoints else { return display }
        return endpoints.start.display + " .. " + endpoints.end.display
    }

    private static func parseYear(_ s: String) -> Int? {
        guard let y = Int(s), supportedYears.contains(y), String(y) == s else { return nil }
        return y
    }

    private static func twoDigits(_ s: String) -> Int? {
        guard s.count == 2, s.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int(s)
    }

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

/// The two date roles a document can carry (W37.dual-date). `own` is the item's own date (the
/// Year/Month/Day/Decade facets); `sentWith` is the date of the covering letter it was enclosed with.
public enum DateRole: String, Sendable, Codable, CaseIterable {
    case own
    case sentWith = "sent_with"
}

/// The wire spelling of the sent-with date: `Sent With <wireValue>` plus the independent
/// `Sent With Date Uncertain` flag. Exact, case-sensitive title-cased prefix — a lower-cased or
/// malformed lookalike stays an ordinary subject, verbatim.
public enum SentWithTag {
    public static let prefix = "Sent With "
    public static let uncertainToken = "Sent With Date Uncertain"

    public static func token(for date: ArchiveDate) -> String { prefix + date.wireValue }

    /// The date a trimmed token carries, or `nil` when it is not a valid sent-with date token
    /// (including the uncertain flag, which is not a date).
    public static func parse(_ s: String) -> ArchiveDate? {
        guard s.hasPrefix(prefix) else { return nil }
        return ArchiveDate.parse(wireValue: String(s.dropFirst(prefix.count)))
    }
}

/// Inclusive optional bounds in the SPEC sort-key space. Each date role is evaluated on its own.
public struct DateRangeFilter: Sendable, Hashable, Codable {
    public var lower: Int?
    public var upper: Int?

    public init(lower: Int? = nil, upper: Int? = nil) { self.lower = lower; self.upper = upper }

    /// Whole-year bounds: `fromYear` January 1 (key `y*10_000`, so a year-only value of that year is
    /// inside) through the end of `toYear`.
    public init(fromYear: Int?, toYear: Int?) {
        // Old saved filters can contain any Int. Years beyond the model have the same effect
        // as the immediately preceding or following year, without overflowing the key arithmetic.
        let minimum = ArchiveDate.supportedYears.lowerBound - 1
        let maximum = ArchiveDate.supportedYears.upperBound + 1
        lower = fromYear.map { min(max($0, minimum), maximum) * 10_000 }
        upper = toYear.map { min(max($0, minimum), maximum) * 10_000 + 1231 }
    }

    /// The year component of a sort key, including dates earlier than 1 CE.
    public static func year(forSortKey key: Int) -> Int {
        let (year, remainder) = key.quotientAndRemainder(dividingBy: 10_000)
        return remainder < 0 ? year - 1 : year
    }

    public var isUnbounded: Bool { lower == nil && upper == nil }

    public func contains(_ key: Int) -> Bool {
        if let lower, key < lower { return false }
        if let upper, key > upper { return false }
        return true
    }

    /// A partial date or an interval matches if any day it covers is in the requested bounds.
    public func overlaps(_ date: ArchiveDate) -> Bool {
        if let lower, let upper, lower > upper { return false }
        if let lower, date.endSortKey < lower { return false }
        if let upper, date.sortKey > upper { return false }
        return true
    }

    /// The roles whose own value lies inside the range, in `DateRole` order; empty when none does.
    public func matchingRoles(_ keys: [DateRole: Int]) -> [DateRole] {
        DateRole.allCases.filter { role in keys[role].map(contains) ?? false }
    }
}
