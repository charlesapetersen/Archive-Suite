// ItemSummaryDisplay.swift — pure, deterministic rendering helpers for the item-list cells (W6-S3).
// Kept out of the view so the formatting is unit-testable without a window server. All formatting is
// locale-independent (fixed English month abbreviations), matching the app's en_US_POSIX date
// convention (SPEC; Reader W3.f6 pinned the same locale for PDF dates).

import Foundation
import ArchiveCore
import ArchiveNotesCore

extension ItemSummary {
    /// Human-readable date for the Date column. `nil` when the item has no date (cell shows "—").
    var displayDate: String? { Self.displayDate(date, precision: datePrecision) }

    private static func displayDate(_ date: String?, precision: Item.DatePrecision?) -> String? {
        guard let date, !date.isEmpty else { return nil }
        if let shared = Item.archiveDate(date, precision: precision) { return shared.display }
        // Keep showing older hand-written fields, including Julian days that Core's wire omits.
        switch precision {
        case .decade:
            return "\(date)s"                                  // "1970" → "1970s"
        case .year, .none:
            return date                                        // "1970"
        case .month:
            let p = date.split(separator: "-")
            guard p.count >= 2, let m = Int(p[1]), let name = Self.monthName(m) else { return date }
            return "\(name) \(p[0])"                            // "1970-03" → "Mar 1970"
        case .day:
            let p = date.split(separator: "-")
            guard p.count >= 3, let m = Int(p[1]), let name = Self.monthName(m), let d = Int(p[2])
            else { return date }
            return "\(name) \(d), \(p[0])"                      // "1970-03-05" → "Mar 5, 1970"
        case .interval:
            return date
        }
    }

    /// The sent-with (covering letter) date for display, e.g. "Mar 12, 1958" — nil when none (W37).
    var displaySentWith: String? { sentWith?.display }

    /// The Date column's text. The own date leads; a sent-with date is always labelled so it is never
    /// read as the item's own date: "Nov 3, 1957 · sent with Mar 12, 1958" when both exist, and
    /// "Sent with Mar 12, 1958" when the row sorts by that fallback because it has no own date.
    var dateColumnText: String? { dateColumnText(calendarsEnabled: false) }

    /// W24.cal1-toggle: the calendar the dates are shown in — the item's choice when Settings allows
    /// it, else nil (as stored). Only day-precision dates convert; a year or month is left as stored,
    /// since a Gregorian month does not map onto one month of another calendar.
    func activeCalendar(calendarsEnabled: Bool) -> DisplayCalendar? {
        guard calendarsEnabled, let displayCalendar, displayCalendar != .standard else { return nil }
        return displayCalendar
    }

    /// `displayDate`, in the item's display calendar when Settings allows it and the date is a day the
    /// calendar can show; otherwise exactly `displayDate`.
    func displayDate(calendarsEnabled: Bool) -> String? {
        if let cal = activeCalendar(calendarsEnabled: calendarsEnabled), datePrecision == .day, let date,
           let shown = DisplayCalendarSettings.shown(isoDay: date, in: cal) {
            return shown
        }
        return displayDate
    }

    /// `displaySentWith`, converted the same way as the own date.
    func displaySentWith(calendarsEnabled: Bool) -> String? {
        if let cal = activeCalendar(calendarsEnabled: calendarsEnabled), let s = sentWith, s.precision == .day,
           let m = s.month, let d = s.day,
           let shown = DisplayCalendarSettings.shown(year: s.year, month: m, day: d, in: cal) {
            return shown
        }
        return displaySentWith
    }

    func displayAdditionalDate(_ date: DateValue, calendarsEnabled: Bool) -> String {
        if date.precision == .day, let cal = activeCalendar(calendarsEnabled: calendarsEnabled),
           let shown = DisplayCalendarSettings.shown(isoDay: date.date, in: cal) {
            return shown
        }
        return Self.displayDate(date.date, precision: date.precision) ?? date.date
    }

    /// `dateColumnText` with both dates shown through `displayDate(calendarsEnabled:)`. While the list shows its own
    /// Sent-with column (`sentWithColumnShown`, W40.suite-date-design), the Date column is the item's own date alone.
    func dateColumnText(calendarsEnabled: Bool, sentWithColumnShown: Bool = false) -> String? {
        if sentWithColumnShown { return displayDate(calendarsEnabled: calendarsEnabled) }
        switch (displayDate(calendarsEnabled: calendarsEnabled), displaySentWith(calendarsEnabled: calendarsEnabled)) {
        case let (own?, sent?): return "\(own) · sent with \(sent)"
        case let (nil, sent?):  return "Sent with \(sent)"
        case let (own, nil):    return own
        }
    }

    /// Whether the value the row sorts by is speculative (italic): the own date's flag, or the
    /// sent-with flag when the sent-with fallback is what sorts it.
    var sortDateUncertain: Bool { sortsBySentWith ? sentWithUncertain : dateUncertain }

    /// Quality rendered on the canonical three-star scale, or "—" when unrated/invalid.
    var qualityStars: String {
        guard let q = quality, (1...3).contains(q) else { return "—" }
        return String(repeating: "★", count: q) + String(repeating: "☆", count: 3 - q)
    }

    /// Comma-joined subjects for the Tags column (read-only here).
    var displayTags: String {
        managedTags
            .joined(separator: ", ")
    }

    /// Distinct-source-note count for the "Sources" column (W7-S4), rendered as a plain integer for a
    /// segmented extract and **blank** when there are no note-passage sources — so a plain note or a
    /// source-less extract shows nothing rather than a distracting "0". Extracts feature this column;
    /// in a notes list every cell is naturally blank.
    var sourcesText: String { sourceNoteCount > 0 ? String(sourceNoteCount) : "" }

    /// Fixed English month abbreviations (1...12); nil for out-of-range so the caller degrades to the
    /// raw stored date rather than crashing on corrupt front-matter.
    private static func monthName(_ m: Int) -> String? {
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                     "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard (1...12).contains(m) else { return nil }
        return names[m - 1]
    }
}
