#if DEBUG
import CoreGraphics
import ProcessorCore
import XCTest

final class PrintedNoteLinkBackmatterTests: XCTestCase {
    private typealias NoteLinks = PrintedNoteLinks

    private func line(_ text: String, y: CGFloat, x: CGFloat = 0.08, width: CGFloat = 0.65,
                      height: CGFloat = 0.018) -> NoteLinks.Line {
        NoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: width, height: height))
    }

    private func marker(_ number: String, y: CGFloat, x: CGFloat = 0.36) -> NoteLinks.Site {
        NoteLinks.Site(label: NoteLinks.Label(number[...])!, box: CGRect(x: x, y: y, width: 0.01, height: 0.01))
    }

    private func scan(_ index: Int, _ lines: [NoteLinks.Line], markers: [NoteLinks.Site] = []) -> NoteLinks.Page {
        let readingOrder = lines.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
        return NoteLinks.Page(index: index, lines: readingOrder, markers: markers, raisedLabels: [], toPDF: .identity)
    }

    func testPageRangeOnPairedScansInfersMissingFolioAndTargetsPhysicalPDFPage() {
        // Each scan has a companion OCR page, which is absent from the scan evidence.
        let body = (11...21).map { folio in
            var lines = [line("A body paragraph with a printed reference.", y: 0.30)]
            if folio != 16 {
                lines.insert(line(String(folio), y: 0.05, x: 0.88, width: 0.04), at: 0)
            }
            return scan((folio - 11) * 2, lines, markers: [15, 16, 17].contains(folio) ? [marker("1", y: 0.30)] : [])
        }
        // The same marker number occurs in each range. The missing folio selects the middle destination.
        let notes = ["11–15", "16", "17–21"].enumerated().map { offset, range in
            scan(22 + offset * 2, [
                line("Notes to pp. \(range)", y: 0.05),
                line("1. A citation for this range of pages.", y: 0.24),
            ])
        }

        let links = NoteLinks.find(in: body + notes)
        XCTAssertEqual(links.map { [$0.source, $0.target] }, [[8, 22], [10, 24], [12, 26]])
        XCTAssertEqual(links.map(\.note.minY), [0.24, 0.24, 0.24])
    }

    func testTwoUpPairedScansAlignBothLogicalSlotsAndPreserveNoteHalf() {
        func column(_ lines: [String], x: CGFloat) -> [NoteLinks.Line] {
            zip(lines, [0.05, 0.22, 0.30, 0.38]).map { text, y in
                line(text, y: y, x: x, width: text.count <= 2 ? 0.04 : 0.36)
            }
        }

        let paragraphs = ["The opening line of the paragraph.", "The next line carries the reference.",
                          "The last line ends the paragraph."]
        let body = (0..<4).map { spread in
            let left = column([String(11 + spread * 2)] + paragraphs, x: 0.06)
            let rightFolio = spread == 2 ? "" : String(12 + spread * 2)
            let right = column([rightFolio] + paragraphs, x: 0.56).filter { !$0.text.isEmpty }
            let marks = spread == 2 ? [marker("1", y: 0.30), marker("1", y: 0.30, x: 0.86)] : []
            return scan(spread * 2, left + right, markers: marks)
        }
        let citation = ["1. A citation for this range of pages.", "The citation continues on this line.",
                        "The final line finishes the citation."]
        let notes = [
            scan(8, column(["Notes to pp. 11–14"] + citation, x: 0.06)
                + column(["Notes to pp. 15"] + citation, x: 0.56)),
            scan(10, column(["Notes to pp. 16"] + citation, x: 0.06)
                + column(["Notes to pp. 17–18"] + citation, x: 0.56)),
        ]

        let links = NoteLinks.find(in: body + notes)
        XCTAssertEqual(links.map { [$0.source, $0.target] }, [[4, 8], [4, 10]])
        XCTAssertEqual(links.map(\.marker.minX), [0.36, 0.86])
        XCTAssertEqual(links.map(\.note.minX), [0.56, 0.06])
    }

    private func chapterBook(firstHeading: String, duplicateHeading: String) -> [NoteLinks.Page] {
        let body = [
            line("A body sentence with one reference.", y: 0.34),
            line("Another paragraph carries the second reference.", y: 0.41),
        ]
        let notes = [
            line("1. The first citation in this chapter.", y: 0.36),
            line("2. The second citation in this chapter.", y: 0.41),
        ]
        return [
            scan(0, [line(firstHeading, y: 0.15)] + body, markers: [marker("1", y: 0.34)]),
            scan(2, [line(duplicateHeading, y: 0.15), line("Recent Events", y: 0.20, height: 0.04)] + body,
                 markers: [marker("2", y: 0.41)]),
            scan(4, [line("Chapter 2: Trade Routes", y: 0.15)] + body,
                 markers: [marker("1", y: 0.34), marker("2", y: 0.41)]),
            scan(6, [line("Notes", y: 0.15), line("Notes to Chapter 1: Early History", y: 0.25)] + notes),
            scan(8, [line("Notes to Chapter 2: Trade Routes", y: 0.25)] + notes),
        ]
    }

    func testBareChapterDuplicateIsRemovedBeforeSlicingWhenSameKeyTitleCorroborates() {
        let pages = chapterBook(firstHeading: "Chapter 1: Early History", duplicateHeading: "1")
        let links = NoteLinks.find(in: pages)
        XCTAssertEqual(links.map { [$0.source, $0.target] }, [[0, 6], [2, 6], [4, 8], [4, 8]])
        XCTAssertEqual(links.map(\.note.minY), [0.36, 0.41, 0.36, 0.41])
    }

    func testExplicitContraryDuplicateStillVetoesChapterMap() {
        let pages = chapterBook(firstHeading: "Chapter 1: Early History",
                                duplicateHeading: "Chapter 1: Recent Events")
        XCTAssertTrue(NoteLinks.find(in: pages).isEmpty)
    }

    func testBareDuplicateWithoutSameKeyTitleCorroborationStillVetoesChapterMap() {
        let pages = chapterBook(firstHeading: "Chapter 1", duplicateHeading: "1")
        XCTAssertTrue(NoteLinks.find(in: pages).isEmpty)
    }
}
#endif
