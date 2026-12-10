#if DEBUG
import CoreGraphics
import ProcessorCore
import XCTest

/// W52.proc-note-link-def-and-router: note definitions that the pinned matcher could not read.
final class PrintedNoteLinkDefinitionTests: XCTestCase {
    private typealias NoteLinks = PrintedNoteLinks

    private func line(_ text: String, y: CGFloat, x: CGFloat = 0.10, width: CGFloat = 0.75,
                      height: CGFloat = 0.022) -> NoteLinks.Line {
        NoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: width, height: height))
    }

    private func site(_ label: String, y: CGFloat, x: CGFloat = 0.40) -> NoteLinks.Site {
        NoteLinks.Site(label: NoteLinks.Label(label[...])!, box: CGRect(x: x, y: y, width: 0.01, height: 0.01))
    }

    private func page(_ index: Int, _ lines: [NoteLinks.Line], markers: [NoteLinks.Site] = [],
                      raised: [NoteLinks.Site] = [], rules: [CGFloat] = []) -> NoteLinks.Page {
        let ordered = lines.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
        return NoteLinks.Page(index: index, lines: ordered, markers: markers, raisedLabels: raised,
                              toPDF: .identity, rules: rules)
    }

    private func bodyLines(from top: CGFloat, to bottom: CGFloat, x: CGFloat = 0.10, width: CGFloat = 0.75,
                           height: CGFloat = 0.022) -> [NoteLinks.Line] {
        stride(from: top, to: bottom, by: 0.03).map {
            line("Body text of an ordinary printed paragraph line.", y: $0, x: x, width: width, height: height)
        }
    }

    // MARK: Footnote numbers that OCR lost

    private func labelLessFootnotePage(markers: [String]) -> NoteLinks.Page {
        let notes = ["#Ret. 1, P. 61.", "#Re. 18, P. 1142.", "#Bef. 222, D. 52."].enumerated().map { i, text in
            line(text, y: 0.85 + CGFloat(i) * 0.016, x: 0.15, width: 0.2, height: 0.015)
        }
        let marks = markers.enumerated().map { i, label in site(label, y: 0.30 + CGFloat(i) * 0.2) }
        return page(0, bodyLines(from: 0.10, to: 0.82) + notes, markers: marks, rules: [0.84])
    }

    func testLabelLessFootnoteStartsPairWithConsecutiveMarkersInReadingOrder() {
        let links = NoteLinks.find(in: [labelLessFootnotePage(markers: ["21", "22", "23"])])
        XCTAssertEqual(links.map { [$0.marker.minY, $0.note.minY] },
                       [[0.30, 0.85], [0.50, 0.866], [0.70, 0.882]].map { $0.map { CGFloat($0) } })
    }

    func testLabelLessFootnotesNeedConsecutiveMarkersAndOneStartEach() {
        XCTAssertTrue(NoteLinks.find(in: [labelLessFootnotePage(markers: ["21", "23", "24"])]).isEmpty)
        XCTAssertTrue(NoteLinks.find(in: [labelLessFootnotePage(markers: ["21", "22"])]).isEmpty)
    }

    // MARK: A raised note number that disagrees with the line text

    func testRaisedLabelCutShortOfTheLineTextIsSettledByTheBodyMarker() {
        let footnotes = [
            line("25 Derek Price, Big Science, Little Science (New York, 1963).", y: 0.85, height: 0.015),
            line("6 Mathematically speaking, an input-output matrix.", y: 0.87, height: 0.015),
        ]
        let p = page(0, bodyLines(from: 0.10, to: 0.82) + footnotes,
                     markers: [site("25", y: 0.30), site("26", y: 0.60)],
                     raised: [site("2", y: 0.85, x: 0.10), site("26", y: 0.87, x: 0.10)], rules: [0.84])
        XCTAssertEqual(NoteLinks.find(in: [p]).map(\.note.minY), [0.85, 0.87])
    }

    // MARK: A 2-up spread carries both halves' footnote rules

    func testEachHalfOfASpreadUsesItsOwnFootnoteRule() {
        let left = bodyLines(from: 0.10, to: 0.76, x: 0.05, width: 0.38)
            + [line("25 A note in the left half of the spread.", y: 0.80, x: 0.05, width: 0.38, height: 0.015)]
        let right = bodyLines(from: 0.10, to: 0.56, x: 0.55, width: 0.38)
            + [line("27 A note in the right half of the spread.", y: 0.60, x: 0.55, width: 0.38, height: 0.015)]
            + stride(from: 0.62, to: 0.9, by: 0.016).map {
                line("continuing the right-hand note in small type", y: $0, x: 0.55, width: 0.38, height: 0.015)
            }
        let p = page(0, left + right, markers: [site("25", y: 0.30, x: 0.20), site("27", y: 0.30, x: 0.70)],
                     rules: [0.58, 0.78])
        let links = NoteLinks.find(in: [p]).sorted { $0.marker.minX < $1.marker.minX }
        XCTAssertEqual(links.map(\.note.minY), [0.80, 0.60])
    }

    // MARK: Per-article Notes sections

    private func notesPage(_ index: Int, count: Int, headingY: CGFloat = 0.40) -> NoteLinks.Page {
        let heading = line("NOTES", y: headingY, x: 0.40, width: 0.12, height: 0.014)
        let notes = (1...count).map { n in
            line("\(n). A citation for note \(n) of this piece.", y: headingY + 0.04 + CGFloat(n) * 0.03, height: 0.016)
        }
        return page(index, bodyLines(from: 0.10, to: headingY - 0.03) + [heading] + notes)
    }

    private func bodyPage(_ index: Int, _ labels: [String]) -> NoteLinks.Page {
        page(index, bodyLines(from: 0.10, to: 0.90),
             markers: labels.enumerated().map { site($1, y: 0.20 + CGFloat($0) * 0.15) })
    }

    func testEachArticleLinksToItsOwnNotesSection() {
        let book = [bodyPage(0, ["1", "2"]), bodyPage(1, ["3"]), notesPage(2, count: 3),
                    bodyPage(3, ["1"]), bodyPage(4, ["2"]), notesPage(5, count: 2)]
        let links = NoteLinks.find(in: book)
        XCTAssertEqual(links.map { [$0.source, $0.target] }, [[0, 2], [0, 2], [1, 2], [3, 5], [4, 5]])
        XCTAssertEqual(links.map(\.note.minY), [0.47, 0.50, 0.53, 0.47, 0.50].map { CGFloat($0) })
    }

    func testAPieceWhoseHeadingWasNotReadNeverTakesTheNextPiecesNotes() {
        // Piece B (pages 3–4) has no readable Notes heading; its numbers restart in piece C (pages 5–6).
        let book = [bodyPage(0, ["1", "2"]), notesPage(1, count: 2),
                    bodyPage(2, ["1", "2", "3"]), bodyPage(3, ["4", "5", "6"]),
                    bodyPage(4, ["1", "2"]), bodyPage(5, ["3", "4"]), notesPage(6, count: 4)]
        let links = NoteLinks.find(in: book)
        XCTAssertEqual(links.filter { $0.target == 6 }.map(\.source), [4, 4, 5, 5])
        XCTAssertFalse(links.contains { [2, 3].contains($0.source) })
    }

    func testChapterHeadingsInsideOneBackmatterKeepTheBackmatterPath() {
        // Two Notes headings with no marked body between them are one backmatter, not two articles.
        let body = (0..<8).map { bodyPage($0, $0 == 6 ? ["1", "2"] : []) }
        let back = [notesPage(8, count: 2, headingY: 0.10), notesPage(9, count: 2, headingY: 0.10)]
        let links = NoteLinks.find(in: body + back)
        XCTAssertTrue(links.allSatisfy { $0.target == 8 }, "\(links.map { [$0.source, $0.target] })")
    }
}
#endif
