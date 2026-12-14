#if DEBUG
import CoreGraphics
import ProcessorCore
import XCTest

final class TextLayerNoteLinkTests: XCTestCase {
    private typealias Notes = PrintedNoteLinks

    private func line(_ text: String, y: CGFloat, x: CGFloat = 0.12, width: CGFloat = 0.70) -> Notes.Line {
        Notes.Line(text: text, box: CGRect(x: x, y: y, width: width, height: 0.02))
    }

    private func page(_ index: Int, _ lines: [Notes.Line], markers: [String] = []) -> Notes.Page {
        let sites = markers.enumerated().map { offset, label in
            Notes.Site(label: Notes.Label(label[...])!,
                       box: CGRect(x: 0.45, y: 0.30 + CGFloat(offset) * 0.05, width: 0.01, height: 0.01))
        }
        return Notes.Page(index: index, lines: lines, markers: sites, raisedLabels: [], toPDF: .identity)
    }

    private func body(markers: [Int: [String]] = [:]) -> [Notes.Page] {
        (11...20).map { folio in
            let header = folio.isMultiple(of: 2) ? "Trade Routes \(folio)" : "\(folio) Trade Routes"
            return page(folio - 11, [line(header, y: 0.06), line("A passage about the trade.", y: 0.28)],
                        markers: markers[folio] ?? [])
        }
    }

    func testSparseUnscopedStartsStillOfferNumbersWithoutLinking() {
        let book = body(markers: [11: ["10"], 12: ["11"]]) + [
            page(10, [line("Notes", y: 0.16),
                      line("Coastal Trading Towns", y: 0.24),
                      line("10. A source for the first passage.", y: 0.32),
                      line("11. A source for the second passage.", y: 0.36),
                      line("Inland Markets", y: 0.48),
                      line("10. A different source with the same number.", y: 0.56)]),
        ]
        let routing = Notes.backmatterRouting(in: book)
        XCTAssertEqual(routing.startsAtPage, 10)
        XCTAssertEqual(routing.unlinkedTargets[0]?.map(\.value).sorted(), ["10", "11"])
        XCTAssertNil(routing.unlinkedTargets[10])
        XCTAssertTrue(Notes.find(in: book).isEmpty)
    }

    func testPageRangeRoutesWithoutBodyMarkersAndReadsMergedFolios() {
        let back = [
            page(10, [line("Notes", y: 0.18), line("1. A source for the opening.", y: 0.35)]),
            page(11, [line("138 / NOTES TO PAGES 11–14", y: 0.08), line("2. A source for the port.", y: 0.21)]),
            page(12, [line("NOTES TO PAGES 15–16 / 139", y: 0.08), line("3. A quotation from the ledger.", y: 0.28)]),
            page(13, [line("140 / NOTES TO PAGES 17–20", y: 0.08), line("4. A source for the final section.", y: 0.28)]),
        ]
        let routing = Notes.backmatterRouting(in: body() + back)
        XCTAssertEqual(routing.startsAtPage, 10)
        XCTAssertEqual(routing.mappedDefinitions, 4)
        XCTAssertEqual(routing.unlinkedTargets[4]?.map(\.value).sorted(), ["3"])
        XCTAssertEqual(routing.unlinkedTargets[0]?.map(\.value).sorted(), ["1", "2"])
        XCTAssertNil(routing.unlinkedTargets[10])
        XCTAssertTrue(Notes.find(in: body() + back).isEmpty)
        let markedBook = body(markers: [15: ["3"]]) + back
        XCTAssertEqual(Notes.find(in: markedBook).map { [$0.source, $0.target] }, [[4, 12]])
        let markedRouting = Notes.backmatterRouting(in: markedBook)
        XCTAssertNil(markedRouting.unlinkedTargets[4])
        XCTAssertEqual(markedRouting.unlinkedTargets[5]?.map(\.value).sorted(), ["3"])
        let ambiguous = body(markers: [15: ["3", "3"]]) + back
        XCTAssertTrue(Notes.find(in: ambiguous).isEmpty)
        XCTAssertEqual(Notes.backmatterRouting(in: ambiguous).unlinkedTargets[4]?.map(\.value).sorted(), ["3"])
        var misread = markedBook
        misread[4] = page(4, [line("815 Trade Routes", y: 0.06)], markers: ["3"])
        XCTAssertEqual(Notes.find(in: misread).map { [$0.source, $0.target] }, [[4, 12]])
    }

    func testDuplicateNotesUseOneBetterReadCopyWithItsOwnGeometry() {
        let ranges = ["11–14", "15–16", "17–20"]
        func copy(start: Int, clean: Bool, sameText: Bool = true) -> [Notes.Page] {
            let openerText = "The customs office recorded the departure and arrival dates of coastal vessels carrying flour, potatoes, butter and wool."
            let sameCitation = "The handwritten shipping register records cargo deliveries and customs duties along the coast."
            let otherCitation = "Published biographies describe poets, musicians, novelists, composers and their families."
            return [page(start, [line("Notes", y: 0.19), line(openerText, y: 0.35)])] +
                ranges.enumerated().map { offset, range in
                    let citation = sameText ? sameCitation : otherCitation
                    let label = offset + 1
                    let prefix = clean || offset != 1 ? "\(label). " : ""
                    return page(start + 1 + offset, [
                        line("Notes to pp. \(range)", y: 0.05),
                        line(prefix + citation, y: clean ? 0.29 : 0.25),
                        line("The merchant's original receipts confirm the dates on the previous line.", y: 0.40),
                    ])
                }
        }
        let front = body(markers: [12: ["1"], 15: ["2"], 18: ["3"]])
        let first = copy(start: 10, clean: false)
        let separator = page(14, [line("Index", y: 0.23)])
        let second = copy(start: 15, clean: true)
        let links = Notes.find(in: front + first + [separator] + second)
        XCTAssertEqual(links.map { [$0.source, $0.target] }, [[1, 16], [4, 17], [7, 18]])
        XCTAssertEqual(links.map(\.note.minY), [0.29, 0.29, 0.29])
        let uncorroborated = copy(start: 15, clean: true, sameText: false)
        XCTAssertEqual(Notes.find(in: front + first + [separator] + uncorroborated).map(\.target), [11, 13])
    }

    func testChapterMentionInLooseProseDoesNotEndTheChapterScope() {
        let prose = [
            line("Merchants used the old coastal route for most shipments", y: 0.16),
            line("of grain because the brokers, as the ledger reproduced in", y: 0.20),
            line("Chapter Two explains, had already made arrangements to", y: 0.24),
            line("pay the higher duties and renew their contracts at the port", y: 0.28),
            line("as soon as the ships arrived.", y: 0.32, width: 0.25),
        ]
        let book = [
            page(0, [line("Chapter 1", y: 0.16, width: 0.15)], markers: ["1"]),
            page(1, prose),
            page(2, [line("The argument continues.", y: 0.30)], markers: ["3"]),
            page(3, [line("Chapter 2", y: 0.16, width: 0.15)], markers: ["1", "2"]),
            page(4, [line("Notes", y: 0.13), line("Chapter 1", y: 0.22, width: 0.15),
                     line("1. The first citation.", y: 0.28), line("2. The second citation.", y: 0.32),
                     line("3. The final citation.", y: 0.36)]),
            page(5, [line("Chapter 2", y: 0.22, width: 0.15),
                     line("1. The opening citation.", y: 0.28), line("2. A later citation.", y: 0.32)]),
        ]
        XCTAssertEqual(Notes.find(in: book).map { [$0.source, $0.target] },
                       [[0, 4], [2, 4], [3, 5], [3, 5]])
        XCTAssertEqual(Notes.backmatterRouting(in: book).unlinkedTargets[2]?.map(\.value).sorted(), ["2"])
    }

    func testNotesOpenerRoutesTheBodyOnItsOwnPage() {
        let front = [
            page(0, [line("An opening paragraph.", y: 0.30)], markers: ["1"]),
            page(1, [line("Another paragraph.", y: 0.30)], markers: ["2"]),
        ]
        let notes = [line("Notes", y: 0.34, width: 0.15), line("1. The first citation.", y: 0.46),
                     line("2. The second citation.", y: 0.50), line("3. The third citation.", y: 0.54)]
        let bodyLine = line("The last paragraph of the body.", y: 0.29)
        let missing = front + [page(2, [bodyLine] + notes)]
        XCTAssertEqual(Notes.backmatterRouting(in: missing).unlinkedTargets[2]?.map(\.value).sorted(), ["3"])
        XCTAssertNil(Notes.backmatterRouting(in: front + [page(2, notes)]).unlinkedTargets[2])
        let links = Notes.find(in: front + [page(2, [bodyLine] + notes, markers: ["3", "3"])])
        XCTAssertEqual(links.map(\.source), [0, 1, 2])
        XCTAssertEqual(links.last?.marker.minY, 0.30)
    }
}
#endif
