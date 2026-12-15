#if DEBUG
import ArchiveCore
import ProcessorCore
import XCTest

final class ManualTaggingDateEntryTests: XCTestCase {
    func testUnambiguousNumericDateInBothCollectionOrders() {
        for dayFirst in [true, false] {
            for input in ["1-30-1958", "30/1/1958", "1958-1-30", "30 January 1958"] {
                XCTAssertEqual(ManualTaggingDateEntry.read(input, dayFirst: dayFirst),
                               .date(ArchiveDate(year: 1958, month: 1, day: 30)!, note: nil), input)
            }
        }
    }

    func testAmbiguousNumericDateUsesCollectionOrderWhenYearIsExplicit() {
        XCTAssertEqual(ManualTaggingDateEntry.read("2/04/1958", dayFirst: false),
                       .date(ArchiveDate(year: 1958, month: 2, day: 4)!, note: nil))
        XCTAssertEqual(ManualTaggingDateEntry.read("2/04/1958", dayFirst: true),
                       .date(ArchiveDate(year: 1958, month: 4, day: 2)!, note: nil))
    }

    func testAmbiguousAbbreviatedDateKeepsYearWithReason() {
        for dayFirst in [true, false] {
            let reading = ManualTaggingDateEntry.read("2/04/58", dayFirst: dayFirst)
            guard case .date(let date, let note) = reading else { return XCTFail("\(reading)") }
            XCTAssertEqual(date.wireValue, "1958")
            XCTAssertTrue(note?.contains("Year only") == true)
            XCTAssertTrue(note?.contains("month first or day first") == true)
        }
        XCTAssertEqual(ManualTaggingDateEntry.read("1958", dayFirst: false),
                       .date(ArchiveDate(year: 1958)!, note: nil))
        XCTAssertTrue(ManualTaggingDateEntry.yearOnlyHint(for: nil).contains("if known"))
    }

    func testReaderRulesStillHandleHistoricalDatesAndImpossibleDays() {
        for input in ["", "44 BCE", "1775..1783", "1950s", "February 1958", "31 February 1958", "1-0-1958"] {
            let reading = ManualTaggingDateEntry.read(input, dayFirst: false)
            if input == "1-0-1958" {
                guard case .unreadable = reading else { return XCTFail("\(reading)") }
            } else {
                XCTAssertEqual(reading, DateFieldEntry.archiveDate(input))
            }
        }
        XCTAssertEqual(ManualTaggingDateEntry.read("2-31-1958", dayFirst: false),
                       DateFieldEntry.archiveDate("31 February 1958"))
    }
}
#endif
