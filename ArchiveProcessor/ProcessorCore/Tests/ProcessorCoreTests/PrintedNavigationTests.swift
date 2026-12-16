#if DEBUG
import CoreGraphics
import Foundation
import ProcessorCore
import XCTest

final class PrintedNavigationTests: XCTestCase {
    typealias Navigation = PrintedNavigation
    typealias Line = Navigation.Line

    private func line(_ text: String, y: CGFloat, x: CGFloat = 0.12, width: CGFloat = 0.70) -> Line {
        Line(text: text, box: CGRect(x: x, y: y, width: width, height: 0.018))
    }

    private func folio(_ text: String, page: Int, top: Bool = false) -> Navigation.Page {
        .init(index: page, lines: [line(text, y: top ? 0.07 : 0.92, x: 0.48, width: 0.03)])
    }

    private func find(_ pages: [Navigation.Page], count: Int = 20) -> Navigation.Result {
        Navigation.find(in: pages, pageCount: count)
    }

    private func target(_ label: String, in result: Navigation.Result) throws -> Int? {
        result.folios.pageIndex(for: try XCTUnwrap(Navigation.Folio(label)))
    }

    func testCanonicalFoliosKeepRomanAndArabicDistinct() throws {
        let roman = try XCTUnwrap(Navigation.Folio("ⅳ"))
        let arabic = try XCTUnwrap(Navigation.Folio("４"))
        XCTAssertEqual(roman.label, "iv")
        XCTAssertEqual(arabic.label, "4")
        XCTAssertNotEqual(roman, arabic)
        for invalid in ["0", "01", "-1", "IC", "IIII", "civil", "1a", "100000", " 1"] {
            XCTAssertNil(Navigation.Folio(invalid), invalid)
        }
    }

    func testRomanFrontmatterAndArabicBodyIncludingAlternatingRunningHeaders() throws {
        let book = find([
            .init(index: 6, lines: [line("LOCAL HISTORIES   2", y: 0.06), line("In the province", y: 0.16)]),
            folio("iv", page: 3),
            .init(index: 5, lines: [line("1   HISTORIES OF THE PORT", y: 0.06), line("At the port", y: 0.16)]),
            folio("ii", page: 1),
            .init(index: 8, lines: [line("4", y: 0.06, x: 0.09, width: 0.02),
                                    line("LOCAL HISTORIES", y: 0.06, x: 0.32, width: 0.42),
                                    line("The list is incomplete", y: 0.17)]),
        ])
        XCTAssertEqual(try target("ii", in: book), 1)
        XCTAssertEqual(try target("iii", in: book), 2)
        XCTAssertEqual(try target("iv", in: book), 3)
        XCTAssertEqual(try target("1", in: book), 5)
        XCTAssertEqual(try target("3", in: book), 7)
        XCTAssertEqual(try target("4", in: book), 8)
        XCTAssertNil(try target("i", in: book))
        XCTAssertNil(try target("5", in: book))
    }

    func testInsertionShiftsOffsetAndOmittedFoliosStayUnresolved() throws {
        let book = find([
            folio("1", page: 2), folio("3", page: 4), folio("5", page: 7), folio("7", page: 9),
            folio("10", page: 11), folio("11", page: 12),
        ])
        XCTAssertEqual(try target("2", in: book), 3)
        XCTAssertNil(try target("4", in: book))
        XCTAssertEqual(try target("6", in: book), 8)
        XCTAssertNil(try target("8", in: book))
        XCTAssertNil(try target("9", in: book))
        XCTAssertEqual(try target("10", in: book), 11)
    }

    func testRestartOverlapAndUncorroboratedDuplicateAbstain() throws {
        let book = find([
            folio("1", page: 2), folio("4", page: 5), folio("3", page: 8), folio("5", page: 10),
            folio("2", page: 13),
        ])
        XCTAssertEqual(try target("1", in: book), 2)
        XCTAssertNil(try target("2", in: book))
        XCTAssertNil(try target("3", in: book))
        XCTAssertNil(try target("4", in: book))
        XCTAssertEqual(try target("5", in: book), 10)
    }

    func testConflictingMarginEvidenceBreaksAnOtherwiseMatchingRun() throws {
        let book = find([
            folio("1", page: 3), folio("2", page: 4),
            .init(index: 6, lines: [line("4", y: 0.06, x: 0.48, width: 0.03),
                                    line("8", y: 0.93, x: 0.48, width: 0.03)]),
            folio("5", page: 7), folio("7", page: 9),
        ])
        XCTAssertEqual(try target("2", in: book), 4)
        XCTAssertNil(try target("3", in: book))
        XCTAssertNil(try target("4", in: book))
        XCTAssertEqual(try target("6", in: book), 8)
        XCTAssertNil(try target("8", in: book))
    }

    func testOneFolioOrEmbeddedNumbersCannotEstablishOffset() throws {
        let book = find([
            .init(index: 1, lines: [line("Memorandum 1", y: 0.07), line("Chapter 1", y: 0.3)]),
            .init(index: 2, lines: [line("Memorandum 2", y: 0.07), line("Chapter 2", y: 0.3)]),
            .init(index: 3, lines: [line("1", y: 0.11, x: 0.48, width: 0.03), line("List of claims", y: 0.134)]),
            folio("2", page: 4),
        ])
        XCTAssertNil(try target("1", in: book))
        XCTAssertNil(try target("2", in: book))
    }

    func testContentsProducesOutlineFromDottedDetachedAndRightAlignedLocators() throws {
        let book = find([
            .init(index: 0, lines: [
                line("The salt accounts", y: 0.31, width: 0.45),
                line("iv", y: 0.25, x: 0.79, width: 0.03),
                line("Preface … . . iii", y: 0.21),
                line("Table of Contents", y: 0.12, width: 0.4),
                line("and the missing ledgers . . . 1", y: 0.333, x: 0.15, width: 0.67),
                line("List of maps", y: 0.25, width: 0.3),
                line("Claims for the next year 3", y: 0.40, x: 0.16, width: 0.66),
                line("Last chapter … 4", y: 0.46),
            ]),
            folio("iii", page: 2), folio("iv", page: 3), folio("1", page: 5), folio("4", page: 8),
        ])
        let section = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(section.kind, .contents)
        XCTAssertEqual(section.heading?.text, "Table of Contents")
        XCTAssertEqual(section.entries.map(\.title), [
            "Preface", "List of maps", "The salt accounts and the missing ledgers", "Claims for the next year", "Last chapter",
        ])
        XCTAssertEqual(book.outline.map(\.pageIndex), [2, 3, 5, 7, 8])
        XCTAssertEqual(book.outline.map(\.depth), [0, 0, 0, 1, 0])
        let detached = try XCTUnwrap(section.entries[1].references.first?.source.first)
        XCTAssertEqual(detached.line.text, "iv")
        XCTAssertEqual(detached.utf16Range, NSRange(location: 0, length: 2))
        XCTAssertEqual(section.entries[2].sourceLines.count, 2)
    }

    func testContentsSupportsPagePrefixAndRangeWithLowerPageAsOutlineTarget() throws {
        let book = find([
            .init(index: 0, lines: [line("Contents", y: 0.12), line("Introduction .... Page 1", y: 0.3),
                                    line("A local history .... 7–9", y: 0.4)]),
            folio("1", page: 2), folio("9", page: 10),
        ])
        let entries = try XCTUnwrap(book.pages.first).entries
        XCTAssertEqual(entries.map(\.title), ["Introduction", "A local history"])
        XCTAssertEqual(entries[1].references.first?.targets.map(\.pageIndex), [8, 9, 10])
        XCTAssertEqual(book.outline.map(\.pageIndex), [2, 8])
    }

    func testContentsUsesChapterTitlesWhenLocatorsFollowSynopses() throws {
        let book = find([
            .init(index: 0, lines: [
                line("Contents", y: 0.1),
                line("CHAPTER I.", y: 0.18, x: 0.39, width: 0.22),
                line("THE OLD ROAD.", y: 0.21, x: 0.32, width: 0.36),
                line("The sources of the early survey and the surviving sketches", y: 0.25),
                line("of crossings in winter ... 1–3", y: 0.27, x: 0.15, width: 0.67),
                line("CHAPTER II.", y: 0.38, x: 0.38, width: 0.24),
                line("ALONG THE RIVER.", y: 0.41, x: 0.30, width: 0.40),
                line("Several attempts to build locks and to reduce the toll", y: 0.45),
                line("between the two towns", y: 0.47, x: 0.15, width: 0.50),
                line("4–7", y: 0.49, x: 0.75, width: 0.07),
            ]),
            folio("1", page: 2), folio("7", page: 8),
        ])
        let section = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(section.entries.map(\.title), ["THE OLD ROAD", "ALONG THE RIVER"])
        XCTAssertEqual(section.entries.map { $0.sourceLines.count }, [4, 5])
        XCTAssertEqual(book.outline.map(\.pageIndex), [2, 5])
    }

    func testContentsContinuationAndUnresolvedParent() throws {
        let book = find([
            .init(index: 0, lines: [line("Contents", y: 0.12), line("First ...... 1", y: 0.3),
                                    line("Section ...... 5", y: 0.35, x: 0.15, width: 0.67), line("Second ...... 7", y: 0.4)]),
            .init(index: 1, lines: [line("Third ... 8", y: 0.25), line("Fourth ... 9", y: 0.3), line("Fifth ... 10", y: 0.35)]),
            .init(index: 2, lines: [line("Fee ... 8", y: 0.25), line("Rent ... 7", y: 0.3), line("Total ... 15", y: 0.35)]),
            folio("5", page: 9), folio("10", page: 14),
        ])
        XCTAssertEqual(book.pages.map(\.pageIndex), [0, 1])
        XCTAssertNil(book.pages.last?.heading)
        XCTAssertEqual(book.outline.map(\.depth), [0, 0, 0, 0, 0])
        XCTAssertEqual(book.outline.map(\.pageIndex), [9, 11, 12, 13, 14])
    }

    func testIndexReadsColumnsSubentriesWrappedTitlesAndCrossReferencesInOrder() throws {
        let book = find([
            folio("10", page: 1), folio("17", page: 8),
            .init(index: 16, lines: [
                line("Subject Index", y: 0.13),
                line("Accounts, 10–12, 17", y: 0.25, width: 0.35),
                line("balances, 15", y: 0.28, x: 0.15, width: 0.23),
                line("Council, correspondence", y: 0.32, width: 0.35),
                line("with other clerks, 13", y: 0.345, x: 0.15, width: 0.32),
                line("Harbours:", y: 0.39, width: 0.17),
                line("foreign, 15", y: 0.415, x: 0.15, width: 0.21),
                line("Registers, 14", y: 0.25, x: 0.56, width: 0.30),
                line("Salines, 11", y: 0.28, x: 0.56, width: 0.28),
                line("16, 17", y: 0.304, x: 0.60, width: 0.10),
                line("Vats. See Salines", y: 0.345, x: 0.56, width: 0.28),
            ]),
        ])
        let section = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(section.kind, .index)
        XCTAssertEqual(section.entries.map(\.title), [
            "Accounts", "balances", "Council, correspondence with other clerks", "Harbours", "foreign", "Registers", "Salines", "Vats",
        ])
        XCTAssertEqual(section.entries.map(\.depth), [0, 1, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(section.entries[0].references.map { $0.targets.map(\.pageIndex) }, [[1, 2, 3], [8]])
        XCTAssertEqual(section.entries[6].references.flatMap(\.targets).map(\.pageIndex), [2, 7, 8])
        XCTAssertEqual(section.entries.last?.see, "Salines")
        XCTAssertTrue(book.outline.isEmpty)
    }

    func testIndexWrapsLocatorOnlyLinesAndKeepsUnnumberedParents() throws {
        let book = find([
            folio("1", page: 4), folio("7", page: 10),
            .init(index: 17, lines: [line("Index", y: 0.1),
                                     line("Accounts of the port and inland duties,", y: 0.26),
                                     line("1–2,", y: 0.284, x: 0.15, width: 0.13),
                                     line("5, 6.", y: 0.308, x: 0.15, width: 0.13),
                                     line("Santos, Maria", y: 0.36, width: 0.22),
                                     line("correspondence, 7", y: 0.386, x: 0.16, width: 0.23),
                                     line("Treasury, 4", y: 0.42, width: 0.44)]),
        ])
        let entries = try XCTUnwrap(book.pages.first).entries
        XCTAssertEqual(entries.map(\.title), ["Accounts of the port and inland duties", "Santos, Maria", "correspondence", "Treasury"])
        XCTAssertEqual(entries.map(\.depth), [0, 0, 1, 0])
        XCTAssertEqual(entries[0].references.flatMap(\.targets).map(\.pageIndex), [4, 5, 8, 9])
        XCTAssertTrue(entries[1].references.isEmpty)
    }

    func testIndexReferencesKeepExactSourceRangesAndAbbreviatedEndpoints() throws {
        let book = find([
            folio("123", page: 1), folio("202", page: 80), folio("iv", page: 82), folio("vi", page: 84),
            .init(index: 95, lines: [line("Index", y: 0.1), line("École, 123–5; 198–02", y: 0.25),
                                     line("Funds, iv–vi", y: 0.3),
                                     line("Stocks, 172–1", y: 0.35)]),
        ], count: 100)
        let entries = try XCTUnwrap(book.pages.first).entries
        XCTAssertEqual(entries.map(\.title), ["École", "Funds"])
        let refs = entries[0].references
        XCTAssertEqual(refs.map { $0.targets.map { $0.folio.number } }, [[123, 124, 125], [198, 199, 200, 201, 202]])
        XCTAssertEqual(refs.map { $0.targets.map(\.pageIndex) }, [[1, 2, 3], [76, 77, 78, 79, 80]])
        XCTAssertEqual(refs.map { ref in ref.source.map { ($0.line.text as NSString).substring(with: $0.utf16Range) } },
                       [["123–5"], ["198–02"]])
        XCTAssertEqual(entries[1].references[0].targets.map(\.pageIndex), [82, 83, 84])
    }

    func testProseTablesAndMisplacedHeadingsDoNotBecomeNavigation() {
        let book = find([
            .init(index: 0, lines: [line("Table IV. Annual accounts", y: 0.15),
                line("Fees ... 3", y: 0.25), line("Debts ... 5", y: 0.30), line("Total ... 8", y: 0.35)]),
            .init(index: 1, lines: [line("Contents", y: 0.12), line("Table 1. Receipts", y: 0.2),
                line("Fees ... 3", y: 0.25), line("Debts ... 5", y: 0.30), line("Total ... 8", y: 0.35)]),
            .init(index: 2, lines: [line("Index", y: 0.12),
                line("Accounts, 1", y: 0.25), line("Budget, 3", y: 0.30), line("Costs, 8", y: 0.35)]),
            .init(index: 17, lines: [line("Notes on the index of prices", y: 0.12),
                line("Accounts, 1", y: 0.25), line("Budget, 3", y: 0.30), line("Costs, 8", y: 0.35)]),
            .init(index: 18, lines: [line("Index", y: 0.12),
                line("Output, 3", y: 0.25), line("Imports, 5", y: 0.30), line("Debts, 8", y: 0.35)]),
            .init(index: 19, lines: [line("Index", y: 0.12), line("The archives hold several accounts.", y: 0.25),
                line("Dates vary in the identifying documents.", y: 0.30), line("Please see the register.", y: 0.35)]),
        ])
        XCTAssertTrue(book.pages.isEmpty)
    }

    func testDuplicateAndOutOfBoundsPageIndicesCannotAnchorLinks() throws {
        let book = find([folio("1", page: -1), folio("2", page: 0), folio("3", page: 1),
                         folio("8", page: 1), folio("4", page: 2)], count: 2)
        XCTAssertNil(try target("2", in: book))
        XCTAssertNil(try target("3", in: book))
    }
}
#endif
