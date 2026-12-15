import ArchiveCore
import Foundation

/// Manual review uses the suite's typed-date rules plus the collection's order for year-last numbers.
public enum ManualTaggingDateEntry {
    public static func read(_ text: String, dayFirst: Bool) -> DateFieldEntry.Reading {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = input.wholeMatch(of: /([0-9]{1,2})\s*[-\/.]\s*([0-9]{1,2})\s*[-\/.]\s*([0-9]{4})/),
           let first = Int(match.1), let second = Int(match.2) {
            let parts = DateRoute.$dayFirst.withValue(dayFirst) { DateRoute.numericMonthDay(first, second) }
            if parts.month == 0 || parts.day == 0 {
                return .unreadable("Enter a month and day greater than zero.")
            }
            return DateFieldEntry.archiveDate("\(match.3)-\(parts.month)-\(parts.day)")
        }
        if let match = input.wholeMatch(of: ambiguousShortDate),
           let year = shortYear(match) {
            return .date(year, note: ambiguityHint(String(match.output.0), year: year.year))
        }
        return DateFieldEntry.archiveDate(text)
    }

    /// Recovered suggestions can hold only a year even when their evidence quotes a numeric date.
    public static func yearOnlyHint(for decision: DateRoute.Decision?) -> String {
        guard let decision else { return "Year only. Add a month or day if known." }
        if let quote = decision.quote,
           let year = decision.year,
           let match = quote.matches(of: ambiguousShortDate).first(where: { shortYear($0)?.year == year }) {
            return ambiguityHint(String(match.output.0), year: year)
        }
        switch decision.evidenceClass {
        case .estimate: return "Year only. Inferred from nearby documents."
        case .inherited: return "Year only. Taken from the covering letter."
        case .folder: return "Year only. Taken from the folder date."
        default: return "Year only. The date estimate supplied a year."
        }
    }

    private static var ambiguousShortDate: Regex<(Substring, Substring, Substring, Substring)> {
        /\b([0-9]{1,2})\s*[-\/.]\s*([0-9]{1,2})\s*[-\/.]\s*([0-9]{2})\b/
    }

    private static func shortYear(_ match: Regex<(Substring, Substring, Substring, Substring)>.Match) -> ArchiveDate? {
        guard let first = Int(match.output.1), let second = Int(match.output.2), let year = Int(match.output.3),
              (1...12).contains(first), (1...12).contains(second), first != second else { return nil }
        // The Processor's dating route reads an abbreviated year as 19YY.
        return ArchiveDate(year: 1900 + year)
    }

    private static func ambiguityHint(_ text: String, year: Int) -> String {
        "Year only (\(year)). “\(text)” could be month first or day first. Spell out the month to keep the full date."
    }
}
