import Foundation
import SQLite3
import Testing
import ArchiveCore
@testable import ArchiveNotesCore

struct AdditionalDatesTests {
    private func note() -> Item {
        Item(id: UUID(), kind: .note, title: "Enclosure", date: "1900", datePrecision: .year,
             dateUncertain: false, tags: [], zotero: [], roundup: false, created: Date(),
             modified: Date(), schema: 1, blocks: [], unknownFrontMatter: [],
             sentWith: ArchiveDate(year: 1980))
    }

    @Test func frontMatterRoundTripsPrecisionsAndPreservesUnrecognizedEntries() throws {
        let text = """
            ---
            id: \(UUID())
            date: 1900
            date_precision: year
            additional_dates:
              - date: 1950
                precision: decade
              - precision: year
                date: "1950"
                uncertain: true
              - role: sent_with
                date: 1980
                precision: year
                uncertain: yes
              - date: 1958-03
                precision: month
              -
                date: 1500-02-29
                precision: day
              - date: 1950
                precision: year
              - date: 2000-02-30
                precision: day
              - role: received
                date: 1960
                precision: year
              - date: 1965
                precision: year
                evidence: envelope
            ---
            Body
            """
        let item = try FrontMatterCodec.decode(text)
        #expect(item.sortDate == 19000000)
        #expect(item.sentWith == ArchiveDate(year: 1980) && item.sentWithUncertain)
        #expect(item.additionalDates.map(\.wireValue) == ["1950s", "1950", "1958-03", "1500-02-29", "1950"])
        #expect(item.additionalDates.map(\.uncertain) == [false, true, false, false, false])
        #expect(item.unparsedAdditionalDates.map(\.rawLines) == [
            ["  - date: 2000-02-30", "    precision: day"],
            ["  - role: received", "    date: 1960", "    precision: year"],
            ["  - date: 1965", "    precision: year", "    evidence: envelope"],
        ])
        let encoded = FrontMatterCodec.encode(item)
        let reloaded = try FrontMatterCodec.decode(encoded)
        #expect(reloaded.additionalDates == item.additionalDates)
        #expect(reloaded.unparsedAdditionalDates == item.unparsedAdditionalDates)
        #expect(FrontMatterCodec.encode(reloaded) == encoded)
    }

    @Test func yearRangeAdvancedSearchAndSavedRulesUseEveryOwnDate() throws {
        var item = note()
        item.additionalDates = [
            try #require(DateValue(date: "1910", precision: .year)),
            try #require(DateValue(date: "1968-03-02", precision: .day, uncertain: true)),
        ]
        let summary = ItemSummary(item: item, mtime: 0)
        for (year, role, expected) in [(1900, DateRoleChoice.own, true), (1910, .own, true),
                                       (1968, .own, true), (1968, .sentWith, false),
                                       (1980, .own, false), (1980, .either, true), (1940, .either, false)] {
            var filter = NotesFilter()
            let bound = DateRangeFilter(fromYear: year, toYear: year)
            filter.dateFrom = bound.lower
            filter.dateTo = bound.upper
            filter.dateRangeRoles = role
            #expect(filter.matches(summary, folderItemIDs: nil) == expected)
            let search = NotesAdvancedSearch(filter: filter, keyword: "")
            let saved = try JSONDecoder().decode(NotesAdvancedSearch.self, from: JSONEncoder().encode(search))
            #expect(saved.matches(summary, .init()) == expected)
        }

        item.date = nil
        item.sentWith = nil
        let additionalOnly = ItemSummary(item: item, mtime: 0)
        var undated = NotesSearchRule(field: .date, op: .undated)
        undated.dateRole = .own
        #expect(!NotesAdvancedSearch(rules: [undated]).matches(additionalOnly, .init()))
        undated.dateRole = .sentWith
        #expect(NotesAdvancedSearch(rules: [undated]).matches(additionalOnly, .init()))
        let uncertain = NotesSearchRule(field: .uncertainDate)
        #expect(NotesAdvancedSearch(rules: [uncertain]).matches(additionalOnly, .init()))
    }

    @Test func historicalDatesRoundTripThroughFrontMatterAndTheIndex() async throws {
        var original = note()
        original.date = "-43..9"
        original.datePrecision = .interval
        original.sentWith = try #require(ArchiveDate.parse(wireValue: "1958-03..1958-06"))
        original.additionalDates = [
            try #require(DateValue(date: "1775..1783", precision: .interval)),
            try #require(DateValue(date: "77", precision: .year)),
        ]
        let encoded = FrontMatterCodec.encode(original)
        let decoded = try FrontMatterCodec.decode(encoded)
        #expect(FrontMatterCodec.encode(decoded) == encoded)
        #expect(decoded.date == "-43..9" && decoded.datePrecision == .interval)
        #expect(!decoded.dateUncertain && decoded.sortDate == -430_000)
        #expect(decoded.sentWith == original.sentWith)
        #expect(decoded.additionalDates == original.additionalDates)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("historical-dates-\(UUID())")
        let index = NotesIndex(url: dir.appendingPathComponent("index.sqlite"))
        defer { try? FileManager.default.removeItem(at: dir) }
        try await index.open()
        try await index.upsertBatch([NoteIndexRow(item: decoded, mtime: 1)])
        let row = try #require(await index.summary(for: decoded.id))
        #expect(row.sortDate == -430_000)
        #expect(row.additionalDates == original.additionalDates)
        #expect(row.sentWith == original.sentWith)

        let cases: [(Int, DateRoleChoice, Bool)] = [
            (-50, .either, false), (-20, .own, true), (0, .own, true), (9, .own, true),
            (10, .own, false), (77, .own, true), (1779, .own, true), (1900, .either, false),
            (1958, .own, false), (1958, .sentWith, true),
        ]
        for (year, role, expected) in cases {
            let bounds = DateRangeFilter(fromYear: year, toYear: year)
            let filter = NotesFilter(dateFrom: bounds.lower, dateTo: bounds.upper, dateRangeRole: role)
            #expect(filter.matches(row, folderItemIDs: nil) == expected)
            let search = NotesAdvancedSearch(filter: filter, keyword: "")
            let saved = try JSONDecoder().decode(NotesAdvancedSearch.self, from: JSONEncoder().encode(search))
            #expect(saved.matches(row, .init()) == expected)
        }
        var withinSent = NotesSearchRule(field: .date, op: .between)
        withinSent.dateRole = .sentWith
        withinSent.text = "1958-04-15"
        withinSent.text2 = "1958-05-01"
        #expect(NotesAdvancedSearch(rules: [withinSent]).matches(row, .init()))
        await index.close()
    }

    @Test func legacyJulianLeapDayStillMatchesItsMonth() throws {
        var item = note()
        item.additionalDates = [try #require(DateValue(date: "1500-02-29", precision: .day))]
        let row = ItemSummary(item: item, mtime: 0)
        var rule = NotesSearchRule(field: .date, op: .before)
        rule.text = "1500-02"
        #expect(NotesAdvancedSearch(rules: [rule]).matches(row, .init()))
        rule.text = "1500-02-28"
        #expect(!NotesAdvancedSearch(rules: [rule]).matches(row, .init()))
        let exactDay = NotesFilter(dateTo: 15000228)
        #expect(!exactDay.matches(row, folderItemIDs: nil))
        #expect(!NotesAdvancedSearch(filter: exactDay, keyword: "").matches(row, .init()))
    }

    @Test func acceptsIndentlessSequenceAndKeepsItsOpaqueEntry() throws {
        let text = """
            ---
            id: \(UUID())
            additional_dates:
            - date: 1958-03
              precision: month
            - role: received
              date: 1960
              precision: year
            ---
            """
        let item = try FrontMatterCodec.decode(text)
        #expect(item.additionalDates.map(\.date) == ["1958-03"])
        let encoded = FrontMatterCodec.encode(item)
        #expect(encoded.contains("\nadditional_dates:\n- date: 1958-03\n  precision: month"))
        #expect(encoded.contains("\n- role: received\n  date: 1960\n  precision: year\n"))
        #expect(FrontMatterCodec.encode(try FrontMatterCodec.decode(encoded)) == encoded)
    }

    @Test func rowsAreUniqueAndReplacedWithTheItemTransaction() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("item-dates-\(UUID())")
        let url = dir.appendingPathComponent("index.sqlite")
        let index = NotesIndex(url: url)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await index.open()

        var original = note()
        let decade = try #require(DateValue(date: "1950", precision: .decade))
        let year = try #require(DateValue(date: "1950", precision: .year))
        let uncertainYear = try #require(DateValue(date: "1950", precision: .year, uncertain: true))
        original.additionalDates = [year, decade, uncertainYear]
        let old = NoteIndexRow(item: original, mtime: 10)
        try await index.upsertBatch([old])
        #expect(await index.allSummaries().map(\.id) == [original.id])
        #expect(await index.search("Enclosure") == [original.id])
        #expect(await index.summary(for: original.id)?.additionalDates == [uncertainYear, decade])
        #expect(try countDateRows(url) == 2)

        var changed = original
        changed.title = "Dispatch"
        let day = try #require(DateValue(date: "1500-02-29", precision: .day))
        changed.additionalDates = [day]
        let new = NoteIndexRow(item: changed, mtime: 20)
        #if DEBUG
        try await index.executeForTesting("""
            CREATE TRIGGER reject_date BEFORE INSERT ON item_dates
            BEGIN SELECT RAISE(ABORT, 'test date failure'); END;
            """)
        await #expect(throws: NotesIndex.IndexError.self) { try await index.upsertBatch([new]) }
        #expect(await index.search("Enclosure") == [original.id])
        #expect(await index.search("Dispatch").isEmpty)
        #expect(await index.summary(for: original.id)?.additionalDates == [uncertainYear, decade])
        try await index.executeForTesting("DROP TRIGGER reject_date;")
        #endif
        try await index.upsertBatch([new, old])
        #expect(await index.allSummaries().first?.additionalDates == [day])
        #expect(await index.search("Dispatch") == [original.id])
        try await index.deleteItems([original.id])
        #expect(try countDateRows(url) == 0)
        #expect(await index.allSummaries().isEmpty)
        #expect(await index.search("Dispatch").isEmpty)
        await index.close()
    }

    private func countDateRows(_ url: URL) throws -> Int {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try #require(sqlite3_prepare_v2(db, "SELECT count(*) FROM item_dates", -1, &statement, nil) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        return Int(sqlite3_column_int64(statement, 0))
    }
}
