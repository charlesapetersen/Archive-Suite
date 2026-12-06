import ArchiveCore
import Foundation
import Testing

struct HistoricalDateTests {
    @Test func erasAndPartialEndpointsRoundTrip() throws {
        for (wire, display) in [
            ("-43", "44 BCE"), ("0-02-29", "Feb 29, 1 BCE"), ("1", "1 CE"), ("98-03", "Mar 98 CE"),
            ("-43-03-15..1", "Mar 15, 44 BCE – 1 CE"), ("1958-03..1958-06", "Mar 1958 – Jun 1958")
        ] {
            let date = try #require(ArchiveDate.parse(wireValue: wire))
            #expect(date.display == display)
            #expect(try JSONDecoder().decode(ArchiveDate.self, from: JSONEncoder().encode(date)) == date)
            #expect(DateFieldEntry.archiveDate(date.entryText) == .date(date, note: nil))
        }
        #expect(DateFieldEntry.filterYear("44 BC") == -43)
        #expect(DateFieldEntry.filterYear("1 BCE") == 0)
        #expect(DateFieldEntry.filterYear("68 CE") == 68)
        #expect(DateFieldEntry.filterYear("0 BCE") == nil)
        #expect(ArchiveDatePolicy.parseYearRange("44 BCE ... 68 CE") == -43...68)
        for input in ["-0", "-99999", "01", "-43-02-29", "1958-06..1958-03", "1775...1783", "1775 .. .1783", "1775. ..1783", "1775..", "..1783", "1..2..3"] {
            #expect(ArchiveDate.parse(wireValue: input) == nil, Comment(rawValue: input))
            if input != "01" {
                guard case .unreadable = DateFieldEntry.archiveDate(input) else {
                    Issue.record("Unsafe typed input accepted: \(input)")
                    continue
                }
            }
        }
        guard case .unreadable = DateFieldEntry.archiveDate("1958-02-30..1958-03"),
              case .unreadable = DateFieldEntry.archiveDate("1500-02-29..1500-03") else {
            Issue.record("An invalid endpoint widened the interval")
            return
        }
    }

    @Test func sortAndOverlapUseChronologicalOrderAndBothInclusiveEnds() throws {
        let values = try ["-43-12-31", "0-01-01", "1", "23", "1958-03..1958-06"]
            .map { try #require(ArchiveDate.parse(wireValue: $0)) }
        #expect(values.map(\.sortKey) == values.map(\.sortKey).sorted())
        let interval = values[4]
        for (query, expected) in [("1958-02-28", false), ("1958-03-01", true), ("1958-05-15", true),
                                  ("1958-06-30", true), ("1958-07-01", false)] {
            let bounds = try #require(AdvancedSearchText.dateBounds(op: .between, from: query, to: query))
            #expect(bounds.overlaps(interval) == expected)
        }
        let crossEra = try #require(ArchiveDate.parse(wireValue: "-43..23"))
        #expect(DateRangeFilter(fromYear: 0, toYear: 0).overlaps(crossEra))
        #expect(!DateRangeFilter(fromYear: 1, toYear: 0).overlaps(crossEra))
        #expect(!DateRangeFilter(fromYear: Int.max, toYear: nil).overlaps(crossEra))
        #expect(!DateRangeFilter(fromYear: nil, toYear: Int.min).overlaps(crossEra))
        #expect(DateRangeFilter.year(forSortKey: values[0].sortKey) == -43)
        let bounds = DateRangeFilter(fromYear: 0, toYear: 0)
        #expect(!bounds.overlaps(values[0]) && !bounds.overlaps(values[2]))
        #expect(AdvancedSearchText.boundText(values[0].sortKey, upper: false) == "Dec 31, 44 BCE")
    }

    @Test func legacyFinderFacetsAndNumericSubjectsSurviveHistoricalDateEdits() throws {
        let range = try #require(ArchiveDate.parse(wireValue: "1775..1783"))
        let original = DocumentTags.parse(raw: ["1968", "3 March", "44", "Date 1958-13", "Sent With 23"], labelNumber: nil)
        let edit = TagEditing.delta(for: .setDate(range), given: original)
        #expect(edit.add == ["Date 1775..1783"])
        #expect(edit.remove == ["1968", "3 March"])
        let edited = DocumentTags.parse(raw: original.raw.filter { !edit.remove.contains($0) } + edit.add, labelNumber: nil)
        #expect(edited.ownDate == range)
        #expect(edited.displayDate == "1775 – 1783")
        #expect(edited.subjects == ["44", "Date 1958-13"])
        #expect(edited.sentWith?.display == "23 CE")
        #expect(TagEditing.delta(for: .setDate(nil), given: edited).remove == edit.add)
        #expect(TagEditing.delta(for: .setDate(range), given: edited).isEmpty)
        let generated = GeneratedTags(year: "1968", historicalDate: range)
        #expect(generated.machineDate == "1775..1783")
        #expect(generated.allTags == edit.add)
    }

    @Test func aDemotedWholeDateDoesNotMaskAReplacement() throws {
        let original = DocumentTags.parse(raw: ["Date 1", "Date 2", "Sent With - Love"], labelNumber: nil)
        let replacement = try #require(ArchiveDate(year: 1958))
        let edit = TagEditing.userDelta(for: .setDate(replacement), given: original)
        #expect(edit.remove == ["Date 2"])
        let edited = DocumentTags.parse(raw: original.raw.filter { !edit.remove.contains($0) } + edit.add, labelNumber: nil)
        #expect(edited.ownDate == replacement)
        #expect(edited.subjects.contains("Date 1"))
        #expect(!edited.sentWithIsAmbiguous)
        #expect(TagEditing.userDelta(for: .setYear(Int.min), given: original).isEmpty)
    }
}
