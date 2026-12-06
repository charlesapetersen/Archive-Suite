import Foundation

/// Settings for reading dates from archival text and folder labels. Stored dates keep their existing precision
/// and valid year range regardless of the collection in which they are displayed.
public struct ArchiveDatePolicy: Equatable, Sendable {
    public static let yearRangeKey = "dateYearRange"
    public static let oldStyleKey = "dateOldStyleDualYears"
    public static let supportedYears = 100...9999
    public static let defaultYears = 1800...2030

    /// A nil range uses each inference route's default. It is distinct from explicitly choosing that same range.
    public let yearRange: ClosedRange<Int>?
    public let oldStyleDualYears: Bool
    public let dayFirst: Bool

    public var years: ClosedRange<Int> { yearRange ?? Self.defaultYears }

    public init(yearRange: ClosedRange<Int>? = nil, oldStyleDualYears: Bool = false, dayFirst: Bool = false) {
        self.yearRange = yearRange.flatMap {
            Self.supportedYears.contains($0.lowerBound) && Self.supportedYears.contains($0.upperBound) ? $0 : nil
        }
        self.oldStyleDualYears = oldStyleDualYears
        self.dayFirst = dayFirst
    }

    public static func parseYearRange(_ text: String) -> ClosedRange<Int>? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "...")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, parts.allSatisfy({ $0.first != "0" && $0.allSatisfy { ("0"..."9").contains($0) } }),
              let lo = Int(parts[0]), let hi = Int(parts[1]), lo <= hi,
              supportedYears.contains(lo), supportedYears.contains(hi) else { return nil }
        return lo...hi
    }

    /// The later year in an explicit, adjacent abbreviated pair, such as 1741/2 or 1699/00. A year in
    /// the British Old Style dual-year period is required. The notation changes the year alone.
    public func oldStyleYear(_ text: String) -> Int? {
        guard oldStyleDualYears else { return nil }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, (1...2).contains(parts[1].count),
              let early = Int(parts[0]), (1000...1751).contains(early),
              parts[0] == String(early), let end = Int(parts[1]), end >= 0 else { return nil }
        let later = early + 1
        let modulus = parts[1].count == 1 ? 10 : 100
        guard later % modulus == end, parts[1].allSatisfy({ ("0"..."9").contains($0) }),
              years.contains(early), years.contains(later) else { return nil }
        return later
    }
}

/// Western month names used on the international fixture trees. Use Gregorian calendars so the input language
/// determines spelling and the calendar does not change the month numbers.
public enum ArchiveMonthNames {
    private static let names: [String: Int] = {
        var result: [String: Int] = [:]
        for language in ["en", "fr", "de", "es", "it", "ru"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: language)
            formatter.calendar = Calendar(identifier: .gregorian)
            for symbols in [formatter.monthSymbols, formatter.shortMonthSymbols,
                            formatter.standaloneMonthSymbols, formatter.shortStandaloneMonthSymbols] {
                for (i, name) in (symbols ?? []).enumerated() where name.count >= 3 {
                    result[key(name)] = i + 1
                }
            }
        }
        result["sept"] = 9
        return result
    }()

    /// A regex fragment without capture groups. Longest names first so an abbreviation cannot hide a full name.
    public static let pattern = "(?:" + names.keys.sorted { ($0.count, $0) > ($1.count, $1) }
        .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + #")\.?"#

    public static func month(_ text: String) -> Int? { names[key(text)] }

    private static func key(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}
