import Foundation
import ArchiveCore

/// The Processor's typed date field and the tags it writes (W40.processor-date-field). A date is typed in one field
/// by ArchiveCore `DateFieldEntry`'s rules. Older drafts keep their Year / Month / Day strings and
/// a whole historical date uses the first slot in its canonical form, so it stays intact on resume.
enum TypedDateTags {

    /// The Year / Month / Day strings of a draft (`SegmentTagData`, `ManualTagSegment`).
    struct Components: Equatable {
        var year = ""
        var month = ""
        var day = ""
        var tuple: (String, String, String) { (year, month, day) }
    }

    /// The strings a date is written as. A decade or year carries no month or day; nil clears all three.
    static func components(_ date: ArchiveDate?) -> Components {
        guard let date else { return Components() }
        if date.requiresWholeDateTag { return Components(year: date.wireValue) }
        switch date.precision {
        case .interval, .decade, .year:
            return Components(year: date.wireValue)
        case .month, .day:
            return Components(year: String(date.year),
                              month: date.month.flatMap(GeneratedTags.monthTag) ?? "",
                              day: date.day.map { "Day \($0)" } ?? "")
        }
    }

    /// The own date the strings name: Year "1958" or a decade "1950s"; Month "3 March" (or anything
    /// `GeneratedTags.monthNumber` accepts); Day "Day 12". A day without a month is ignored, as
    /// `GeneratedTags.machineDate` ignores it. `nil` when there is no year, or a present component does not
    /// parse or form a real date (Feb 30): a disputed date is left alone, not silently truncated. A decade
    /// never takes a month or day.
    static func date(year: String?, month: String?, day: String?) -> ArchiveDate? {
        guard let rawYear = year?.trimmingCharacters(in: .whitespaces), !rawYear.isEmpty else { return nil }
        let monthText = month?.trimmingCharacters(in: .whitespaces) ?? ""
        let dayText = day?.trimmingCharacters(in: .whitespaces) ?? ""

        guard let first = ArchiveDate.parse(wireValue: rawYear) else { return nil }
        if first.precision != .year {
            guard monthText.isEmpty, dayText.isEmpty else { return nil }
            return first
        }
        guard !monthText.isEmpty else { return first }

        guard let m = GeneratedTags.monthNumber(from: monthText) else { return nil }
        var d: Int? = nil
        if !dayText.isEmpty {
            guard let n = GeneratedTags.dayNumber(from: dayText) else { return nil }
            d = n
        }
        return ArchiveDate(year: first.year, month: m, day: d)
    }

    static func date(in tags: GeneratedTags) -> ArchiveDate? {
        tags.historicalDate ?? date(year: tags.year, month: tags.month, day: tags.day)
    }

    static func write(_ fields: Components, to tags: inout GeneratedTags) {
        let whole = date(year: fields.year, month: fields.month, day: fields.day)
            .flatMap { $0.requiresWholeDateTag ? $0 : nil }
        tags.historicalDate = whole
        tags.year = whole != nil || fields.year.isEmpty ? nil : fields.year
        tags.month = whole == nil ? OCRProcessor.normalizeMonth(fields.month) : nil
        tags.day = whole == nil ? OCRProcessor.normalizeDay(fields.day) : nil
    }

    /// The text a field shows for stored strings that name no date (an odd auto-date reply, say), so it is
    /// seen and fixed rather than shown as empty.
    static func rawText(_ c: Components) -> String {
        [c.year, c.month, c.day].map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A Mac card carries a whole historical date. Ordinary Live Capture dates retain their existing precision.
    static func liveCaptureReading(_ text: String) -> DateFieldEntry.Reading {
        let reading = DateFieldEntry.archiveDate(text)
        guard case .date(let date, _) = reading else { return reading }
        if date.requiresWholeDateTag { return reading }
        switch date.precision {
        case .interval:
            return reading
        case .decade:
            return .unreadable("Live Capture keeps a year and a month, not a decade — type a year, such as 1968.")
        case .year, .month:
            return reading
        case .day:
            guard let month = date.month, let kept = ArchiveDate(year: date.year, month: month) else { return reading }
            return .date(kept, note: "Live Capture keeps the year and month; the day is not kept.")
        }
    }
}
