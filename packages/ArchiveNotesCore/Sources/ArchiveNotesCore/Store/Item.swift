import Foundation
import ArchiveCore

/// Preserves an unrecognized YAML key and its raw text for round-trip fidelity.
public struct UnknownKey: Sendable, Equatable {
    public let key: String
    public let rawLines: [String]

    public init(key: String, rawLines: [String]) {
        self.key = key
        self.rawLines = rawLines
    }
}

/// An additional date of the item itself. Keep the precision and uncertainty with the value.
public struct DateValue: Sendable, Equatable {
    public let date: String
    public let precision: ArchiveDate.Precision
    public let uncertain: Bool

    public init?(date: String, precision: ArchiveDate.Precision, uncertain: Bool = false) {
        guard Item.normalizedDate(date, precision: precision) == (date, precision) else { return nil }
        self.date = date
        self.precision = precision
        self.uncertain = uncertain
    }

    /// A year and a decade with the same start year are distinct dates.
    public var wireValue: String { precision == .decade ? "\(date)s" : date }
    var archiveDate: ArchiveDate? { Item.archiveDate(date, precision: precision) }
    public var sortKey: Int? { Item.sortKey(date: date, precision: precision) }

    /// The index and editor show each date once, in file order. Repeated YAML entries stay on disk;
    /// a date is uncertain if any of its entries mark it that way.
    public static func distinct(_ dates: [Self]) -> [Self] {
        var positions: [String: Int] = [:]
        var result: [Self] = []
        for date in dates {
            let key = date.wireValue
            if let position = positions[key] {
                if date.uncertain { result[position] = date }
            } else {
                positions[key] = result.count
                result.append(date)
            }
        }
        return result
    }
}

/// The domain model for a note or extract (00-overview §3.1, §5).
/// Serialized to/from Markdown with YAML front-matter via `FrontMatterCodec`.
public struct Item: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Codable { case note, extract }
    /// Core's precision, so the suite's typed date field (`ArchiveCore.DateFieldEntry`) reads and writes it directly.
    public typealias DatePrecision = ArchiveDate.Precision

    public var id: UUID
    public var kind: Kind
    public var title: String
    public var date: String?
    public var datePrecision: DatePrecision?
    public var dateUncertain: Bool
    public var quality: Int?
    public var tags: [String]
    public var zotero: [ZoteroRef]
    public var roundup: Bool
    public var created: Date
    public var modified: Date
    public var schema: Int

    public var blocks: [Block]

    public var unknownFrontMatter: [UnknownKey]
    /// Raw body text between the front-matter closing `---` and the first block header.
    /// nil when the body starts directly with a `<!-- block:` header (or is empty).
    public var trailingBodyRaw: String?

    /// W37.dual-date: the covering letter's date (front-matter `additional_dates`, role `sent_with`).
    /// `date`/`datePrecision`/`dateUncertain` stay the item's OWN date; this is a second, separately
    /// labelled whole value, so its precision can never cross-pair with the own date's components.
    public var sentWith: ArchiveDate? = nil
    /// Speculative sent-with date — independent of `dateUncertain`. Meaningless without `sentWith`.
    public var sentWithUncertain: Bool = false
    /// Further dates of the note itself. The primary date still controls list sorting.
    public var additionalDates: [DateValue] = []
    /// `additional_dates` entries this build does not understand (another role, a second `sent_with`,
    /// an invalid value), kept verbatim so a save never silently drops owner-written YAML.
    public var unparsedAdditionalDates: [UnknownKey] = []
    /// W24.cal1-toggle: the calendar this item's day-precision dates are SHOWN in (front-matter
    /// `display_calendar`). Display only — `date` and `sentWith` stay the stored ISO 8601 values whatever
    /// this says — and ignored unless Settings ▸ "Show dates in other calendars" is on. nil = as stored.
    public var displayCalendar: DisplayCalendar? = nil
    /// One-way links to other items in the same library, in the author's order.
    public var related: [UUID]

    /// Chronological sort key: the item's OWN date, falling back to the sent-with date when it has none
    /// (owner, 2026-10-05; `sortsBySentWith` labels the fallback). nil when neither exists.
    public var sortDate: Int? { ownSortDate ?? sentWith?.sortKey }

    /// The own date's sort key alone (no sent-with fallback).
    public var ownSortDate: Int? { Self.sortKey(date: date, precision: datePrecision) }

    /// True when `sortDate` comes from the sent-with fallback.
    public var sortsBySentWith: Bool { ownSortDate == nil && sentWith != nil }

    /// Each role's sort key, for a date filter that matches either date (`DateRangeFilter`).
    public static func dateKeysByRole(own: Int?, sentWith: ArchiveDate?) -> [DateRole: Int] {
        var keys: [DateRole: Int] = [:]
        if let own { keys[.own] = own }
        if let sentWith { keys[.sentWith] = sentWith.sortKey }
        return keys
    }

    /// Chronological sort key of a front-matter date. Intervals use their start. Keep the existing
    /// component-based key for older Notes spellings, including Julian-valid dates like 1500-02-29.
    public static func sortKey(date: String?, precision datePrecision: DatePrecision?) -> Int? {
        if let value = archiveDate(date, precision: datePrecision) { return value.sortKey }
        guard let date, !date.hasPrefix("-"), !date.contains("..") else { return nil }
        // Imported dates can bypass the typed parser. Bound each legacy component
        // before applying the shared sort formula.
        switch datePrecision {
        case .decade, .year, .none:
            guard let year = Int(date), ArchiveDate.supportedYears.contains(year) else { return nil }
            // A year and a decade without month or day both sort by their start year.
            return DocumentTags.sortDateKey(year: year, month: nil, day: nil, decade: nil)
        case .month, .day:
            let parts = date.split(separator: "-")
            guard parts.count >= 2,
                  let year = Int(parts[0]), ArchiveDate.supportedYears.contains(year),
                  let month = Int(parts[1]), (1...12).contains(month) else { return nil }
            if datePrecision == .month {
                return DocumentTags.sortDateKey(year: year, month: month, day: nil, decade: nil)
            }
            guard parts.count >= 3, let day = Int(parts[2]), (1...31).contains(day) else { return nil }
            return DocumentTags.sortDateKey(year: year, month: month, day: day, decade: nil)
        case .interval:
            return nil
        }
    }

    public init(id: UUID, kind: Kind, title: String, date: String? = nil, datePrecision: DatePrecision? = nil,
                dateUncertain: Bool, quality: Int? = nil, tags: [String], zotero: [ZoteroRef], roundup: Bool,
                created: Date, modified: Date, schema: Int, blocks: [Block], unknownFrontMatter: [UnknownKey],
                trailingBodyRaw: String? = nil, sentWith: ArchiveDate? = nil, sentWithUncertain: Bool = false,
                additionalDates: [DateValue] = [], unparsedAdditionalDates: [UnknownKey] = [],
                displayCalendar: DisplayCalendar? = nil, related: [UUID] = []) {
        self.id = id
        self.kind = kind
        self.title = title
        self.date = date
        self.datePrecision = datePrecision
        self.dateUncertain = dateUncertain
        self.quality = quality
        self.tags = tags
        self.zotero = zotero
        self.roundup = roundup
        self.created = created
        self.modified = modified
        self.schema = schema
        self.blocks = blocks
        self.unknownFrontMatter = unknownFrontMatter
        self.trailingBodyRaw = trailingBodyRaw
        self.sentWith = sentWith
        self.sentWithUncertain = sentWithUncertain
        self.additionalDates = additionalDates
        self.unparsedAdditionalDates = unparsedAdditionalDates
        self.displayCalendar = displayCalendar
        self.related = related
    }
}

extension Item {
    /// The Core whole-value date a front-matter pair names. Notes stores a decade as its start year
    /// ("1950", precision `decade`). A legacy date without a precision is read as a year only.
    public static func archiveDate(_ date: String?, precision: DatePrecision?) -> ArchiveDate? {
        guard let date else { return nil }
        let precision = precision ?? .year
        let wire = precision == .decade ? date + "s" : date
        guard let value = ArchiveDate.parse(wireValue: wire), value.precision == precision else { return nil }
        return value
    }

    /// The front-matter `(date, precision)` spelling of a Core date — the inverse of `archiveDate`.
    public static func frontMatterDate(_ value: ArchiveDate) -> (date: String, precision: DatePrecision) {
        (value.precision == .decade ? String(value.year) : value.wireValue, value.precision)
    }

    /// Normalize a `(date, precision)` pair into a *self-consistent* one before it is written to
    /// front-matter (W6-S7 date UI). The invariant this enforces: the `date` string always carries
    /// exactly the components its `datePrecision` claims, so `sortDate`/`displayDate` never see a
    /// string too coarse for the precision (which would silently nil the sort key or drop the item to
    /// the end of a chronological list). Rules:
    ///   * no usable year ⟹ `(nil, nil)` (undated — the cell shows "—");
    ///   * `interval` validates both endpoints as one value, keeping their individual precision;
    ///   * `decade` floors the year to its decade ("1975" ⟹ "1970", rendered "1970s");
    ///   * `month`/`day` **downgrade** to the finest precision the string actually specifies when a
    ///     lower field is missing/out-of-range (e.g. `day` precision with no day ⟹ `month`; no month
    ///     ⟹ `year`). Components are zero-padded ("1970-03-05") to match the SPEC date convention.
    ///   * a day the chosen month cannot have is **impossible, not merely out of range**, and
    ///     downgrades the same way ("2026-02-31" ⟹ "2026-02", month precision) — W23.l4. Coarsening
    ///     rather than clamping is deliberate: clamping to Feb 28 would assert a day the source never
    ///     said, while month precision states exactly what is known.
    /// Pure + locale-independent; the single source of truth for the write path and unit-tested directly.
    public static func normalizedDate(_ date: String?,
                               precision: DatePrecision?) -> (date: String?, precision: DatePrecision?) {
        guard let raw = date?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return (nil, nil) }
        if precision == .interval {
            guard let range = archiveDate(raw, precision: .interval) else { return (nil, nil) }
            return frontMatterDate(range)
        }
        guard !raw.contains("..") else { return (nil, nil) }
        let negative = raw.hasPrefix("-")
        let components = negative ? raw.dropFirst() : raw[...]
        let parts = components.split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first,
              let year = Int(negative ? "-" + first : String(first)),
              ArchiveDate(year: year) != nil else { return (nil, nil) }
        let yr = String(year)
        let month = parts.count >= 2 ? Int(parts[1]) : nil
        let day = parts.count >= 3 ? Int(parts[2]) : nil
        let validMonth = month.flatMap { (1...12).contains($0) ? $0 : nil }
        // The day is judged against the (year, month) it sits in — never independently as 1…31, which
        // is what let `2026-02-31` through as a day-precision date (W23.l4). No month ⟹ no day.
        let validDay: Int? = day.flatMap { d in
            guard let m = validMonth else { return nil }
            let valid = year > 0 ? GregorianDay.isValidDay(year: year, month: m, day: d)
                                 : ArchiveDate(year: year, month: m, day: d) != nil
            return valid ? d : nil
        }

        switch precision ?? .year {
        case .decade:
            guard year > 0 else { return (nil, nil) }
            return (String((year / 10) * 10), .decade)
        case .year:
            return (yr, .year)
        case .month:
            if let m = validMonth { return ("\(yr)-\(pad2(m))", .month) }
            return (yr, .year)
        case .day:
            if let m = validMonth, let d = validDay { return ("\(yr)-\(pad2(m))-\(pad2(d))", .day) }
            if let m = validMonth { return ("\(yr)-\(pad2(m))", .month) }
            return (yr, .year)
        case .interval:
            return (nil, nil)
        }
    }

    /// Zero-pad a 1–2 digit component to two digits ("3" → "03"), locale-independent.
    private static func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
