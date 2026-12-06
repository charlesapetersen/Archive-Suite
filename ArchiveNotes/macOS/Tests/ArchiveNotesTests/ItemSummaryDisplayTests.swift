import Testing
import Foundation
@testable import ArchiveNotes
@testable import ArchiveNotesCore

/// W6-S3: pure item-list cell rendering (`ItemSummary` display helpers).
struct ItemSummaryDisplayTests {

    private func sum(date: String?, precision: Item.DatePrecision?, uncertain: Bool = false,
                     quality: Int? = nil, managedTags: [String] = []) -> ItemSummary {
        let t = Date(timeIntervalSince1970: 0)
        return ItemSummary(id: UUID(), title: "T", kind: .note, date: date, datePrecision: precision,
                           dateUncertain: uncertain, sortDate: nil, quality: quality,
                           created: t, modified: t, mtime: 0, managedTags: managedTags)
    }

    // MARK: displayDate

    @Test func decadeRendersWithSuffix() {
        #expect(sum(date: "1970", precision: .decade).displayDate == "1970s")
    }
    @Test func yearRendersVerbatim() {
        #expect(sum(date: "1970", precision: .year).displayDate == "1970")
        #expect(sum(date: "842", precision: .year).displayDate == "842")   // 3-digit medieval year
    }
    @Test func noPrecisionTreatedAsYear() {
        #expect(sum(date: "1970", precision: nil).displayDate == "1970")
    }
    @Test func monthRendersNameAndYear() {
        #expect(sum(date: "1970-03", precision: .month).displayDate == "Mar 1970")
    }
    @Test func dayRendersNameDayYear() {
        #expect(sum(date: "1970-03-05", precision: .day).displayDate == "Mar 5, 1970")
    }
    @Test func historicalDateLabelsPreserveTheEraAndBothEnds() {
        #expect(sum(date: "-43-03-15", precision: .day).displayDate == "Mar 15, 44 BCE")
        #expect(sum(date: "7", precision: .year).displayDate == "7 CE")
        #expect(sum(date: "-43..7", precision: .interval).displayDate == "44 BCE – 7 CE")
        #expect(DisplayCalendarSettings.shown(isoDay: "-43-03-15", in: .julian) == nil)
    }
    @Test func nilAndEmptyDateReturnNil() {
        #expect(sum(date: nil, precision: nil).displayDate == nil)
        #expect(sum(date: "", precision: .year).displayDate == nil)
    }
    @Test func corruptMonthDegradesToRawDate() {
        // Out-of-range / unparseable month → show the stored string rather than crash.
        #expect(sum(date: "1970-13", precision: .month).displayDate == "1970-13")
        #expect(sum(date: "1970", precision: .month).displayDate == "1970")
    }

    // MARK: qualityStars

    @Test func qualityStarsFilledAndEmpty() {
        #expect(sum(date: nil, precision: nil, quality: 3).qualityStars == "★★★")
        #expect(sum(date: nil, precision: nil, quality: 2).qualityStars == "★★☆")
        #expect(sum(date: nil, precision: nil, quality: 1).qualityStars == "★☆☆")
    }
    @Test func qualityStarsUnratedAndClamped() {
        #expect(sum(date: nil, precision: nil, quality: nil).qualityStars == "—")
        #expect(sum(date: nil, precision: nil, quality: 0).qualityStars == "—")
        #expect(sum(date: nil, precision: nil, quality: 9).qualityStars == "—")
    }

    // MARK: displayTags

    @Test func displayTagsShowsEveryManagedSubject() {
        let s = sum(date: nil, precision: nil,
                    managedTags: ["History", "ArchiveSuite", "Letters"])
        #expect(s.displayTags == "History, ArchiveSuite, Letters")
    }
    @Test func displayTagsEmptyOnlyWhenThereAreNoSubjects() {
        #expect(sum(date: nil, precision: nil, managedTags: ["ArchiveSuite"]).displayTags == "ArchiveSuite")
        #expect(sum(date: nil, precision: nil, managedTags: []).displayTags == "")
    }
}
