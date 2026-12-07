import XCTest
import ArchiveCore

/// W40.suite-date-design — the suite's one typed date field lives in Core, so every app types a date by the same
/// rules. Not `@testable`: this checks the public surface another app sees. The full rules are tested in Archive
/// Notes (`DateFieldEntryTests`, `DateFieldTypedEntryTests`, `DateFieldCalendarEntryTests`).
final class DateFieldEntryCoreTests: XCTestCase {

    private func written(_ text: String) -> (DateFieldEntry.Commit, ArchiveDate.Precision?) {
        let (typed, calendar) = DateFieldEntry.resolve(text, calendar: .standard)
        return DateFieldEntry.commit(typed: typed, calendar: calendar, storedDate: nil)
    }

    /// The commit is year-month-day numbers, unpadded; each app pads it as it stores it (Notes: `Item.normalizedDate`).
    func testEachPrecisionWritesItsNumbers() {
        XCTAssertEqual(written("1968").0, .write("1968"))
        XCTAssertEqual(written("1968").1, .year)
        XCTAssertEqual(written("March 1968").0, .write("1968-3"))
        XCTAssertEqual(written("March 1968").1, .month)
        XCTAssertEqual(written("12 March 1968").0, .write("1968-3-12"))
        XCTAssertEqual(written("1968-03-12").1, .day)
        XCTAssertEqual(written("1960s").1, .decade)
    }

    func testEmptyClearsAndUnreadableKeeps() {
        XCTAssertEqual(written("").0, .write(nil))
        XCTAssertEqual(written("68").0, .write("68"), "an unqualified year is CE")
        // W40.fix-reader-date-fields review: a month written as 0 was read as no month, dropping a typed day.
        for text in ["1968-00", "1968-00-12", "0/1968"] { XCTAssertEqual(written(text).0, .keep, text) }
        XCTAssertEqual(written("1968-1-12").0, .write("1968-1-12"))
        XCTAssertNotNil(GregorianDay.daysInMonth(year: 1968, month: 2))
        XCTAssertFalse(GregorianDay.isValidDay(year: 2026, month: 2, day: 31))
    }

    func testSeedTextRoundTrips() {
        let seed = DateFieldEntry.seedText(storedDate: "1968-03-12", precision: .day, active: nil)
        XCTAssertEqual(written(seed.text).0, .write("1968-3-12"))
    }

    func testNotesHebrewEntryRejectsAnOversizedYear() {
        for text in ["1 Tishri \(Int.max)", "\(Int.max)-7-1", "20000-7-1", String(Int.max)] {
            let (typed, calendar) = DateFieldEntry.resolve(text, calendar: .hebrew)
            guard case .unreadable(let hint) = typed else {
                XCTFail("Expected a validation hint for \(text)")
                continue
            }
            XCTAssertTrue(hint.contains("outside the years Notes can store"), hint)
            XCTAssertEqual(DateFieldEntry.commit(typed: typed, calendar: calendar, storedDate: "2024-10-03").0,
                           .keep)
        }
    }

    func testNotesDateEntryKeepsValidCalendarDays() {
        let examples: [(String, DisplayCalendar, String)] = [
            ("1 Tishri 5785", .hebrew, "2024-10-3"),
            ("1 Adar II 5784", .hebrew, "2024-3-11"),
            ("1 Muharram 0001", .islamic, "622-7-19"),
            ("29 February 1968", .standard, "1968-2-29"),
            ("29 February 1500", .standard, "1500-2-29"),
        ]
        for (text, calendar, expected) in examples {
            let resolved = DateFieldEntry.resolve(text, calendar: calendar)
            let (commit, precision) = DateFieldEntry.commit(typed: resolved.typed, calendar: resolved.calendar,
                                                            storedDate: nil)
            XCTAssertEqual(commit, .write(expected), text)
            XCTAssertEqual(precision, .day, text)
        }
        let partial = DateFieldEntry.resolve("March 1968", calendar: .hebrew)
        XCTAssertEqual(partial.calendar, .standard)
        XCTAssertEqual(DateFieldEntry.commit(typed: partial.typed, calendar: partial.calendar, storedDate: nil).0,
                       .write("1968-3"))
    }

    func testNotesDateEntryUsesEachCalendarsStoredYearLimit() throws {
        let stored = CalendarDay(year: 9999, month: 12, day: 31)
        for calendar in DisplayCalendar.allCases {
            let last = try XCTUnwrap(calendar.display(stored: stored))
            if calendar == .hebrew { XCTAssertGreaterThan(last.year, 9999) }
            let seed = DateFieldEntry.seedText(storedDate: "9999-12-31", precision: .day, active: calendar)
            XCTAssertEqual(seed.calendar, calendar)
            let resolved = DateFieldEntry.resolve(seed.text, calendar: seed.calendar)
            XCTAssertEqual(DateFieldEntry.commit(typed: resolved.typed, calendar: resolved.calendar, storedDate: nil).0,
                           .write("9999-12-31"), seed.text)

            let year = last.year + 1
            XCTAssertNil(calendar.monthsInYear(year), calendar.displayName)
            XCTAssertNil(calendar.lastDayOfMonth(year: Int.max, month: 12), calendar.displayName)
            XCTAssertNil(calendar.stored(from: CalendarDay(year: year, month: 1, day: 1)), calendar.displayName)
        }
    }

    // MARK: archiveDate (W40.processor-date-field)

    private func date(_ text: String) -> ArchiveDate? {
        if case .date(let d, _) = DateFieldEntry.archiveDate(text) { return d }
        return nil
    }

    func testArchiveDateReadsEachPrecision() {
        XCTAssertEqual(date("1968")?.wireValue, "1968")
        XCTAssertEqual(date("1960s")?.wireValue, "1960s")
        XCTAssertEqual(date("1960's")?.precision, .decade)
        XCTAssertEqual(date("March 1968")?.wireValue, "1968-03")
        XCTAssertEqual(date("1968-3")?.wireValue, "1968-03")
        XCTAssertEqual(date("12 March 1968")?.wireValue, "1968-03-12")
        XCTAssertEqual(date("March 12th, 1968")?.wireValue, "1968-03-12")
        XCTAssertEqual(date("1968/03/12")?.wireValue, "1968-03-12")
        XCTAssertEqual(date("29 Feb 1968")?.wireValue, "1968-02-29")
    }

    /// The stored wire value is the seed text, and reads back to the same date.
    func testWireValueRoundTrips() {
        for wire in ["1958", "1950s", "1958-03", "1958-03-12", "1000-01-01", "9999-12-31", "100"] {
            XCTAssertEqual(date(wire)?.wireValue, wire, wire)
        }
    }

    func testImpossibleDayIsCoarsenedWithANote() {
        guard case .date(let d, let note) = DateFieldEntry.archiveDate("31 February 1968") else {
            return XCTFail("a month with an impossible day is still a month")
        }
        XCTAssertEqual(d.wireValue, "1968-02")
        XCTAssertEqual(note, "February 1968 has 29 days — the day is ignored.")
        guard case .date(_, let none) = DateFieldEntry.archiveDate("1968-02-29") else { return XCTFail() }
        XCTAssertNil(none)
    }

    func testEmptyAndUnreadable() {
        XCTAssertEqual(DateFieldEntry.archiveDate("  "), .empty)
        for text in ["12/3/1968", "Smarch 1968", "1968-13", "10000", "0 1968", "1968-03-00"] {
            guard case .unreadable(let why) = DateFieldEntry.archiveDate(text) else {
                return XCTFail("\(text) must not be written")
            }
            XCTAssertFalse(why.isEmpty, text)
        }
        guard case .unreadable(let why) = DateFieldEntry.archiveDate("12345") else { return XCTFail() }
        XCTAssertEqual(why, "Write a year from 10000 BCE to 9999 CE.")
    }
}
