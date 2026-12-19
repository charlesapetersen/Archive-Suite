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

    func testAShortUnheadedPieceRestartingAtOneNeverTakesTheNextPiecesNotes() {
        // A review with markers 1–3 and no Notes heading sits between article A and article B.
        let book = [bodyPage(0, ["1", "2"]), notesPage(1, count: 2),
                    bodyPage(2, ["1", "2", "3"]),
                    bodyPage(3, ["1", "2"]), bodyPage(4, ["3", "4", "5"]), notesPage(5, count: 5)]
        let links = NoteLinks.find(in: book)
        XCTAssertFalse(links.contains { $0.source == 2 }, "\(links.map { [$0.source, $0.target] })")
        XCTAssertEqual(links.filter { $0.target == 5 }.map(\.source), [3, 3, 4, 4, 4])
    }

    func testAnEarlierNotesHeadingNeverSendsAChapteredBackmatterThroughTheArticlePath() {
        // A preface with its own short Notes, then two chapters whose numbers restart, then one backmatter
        // whose chapter blocks restart at 1. The backmatter's restart sends the book back to the chapter path.
        func chapter(_ index: Int, _ number: Int, _ labels: [String]) -> NoteLinks.Page {
            page(index, [line("Chapter \(number)", y: 0.10, x: 0.40, width: 0.15, height: 0.016)]
                    + bodyLines(from: 0.16, to: 0.90),
                 markers: labels.enumerated().map { site($1, y: 0.25 + CGFloat($0) * 0.15) })
        }
        let preface = page(0, bodyLines(from: 0.10, to: 0.40) + [line("NOTES", y: 0.45, x: 0.40, width: 0.12, height: 0.014)]
                              + [line("1. A preface note.", y: 0.50, height: 0.016), line("2. Another one.", y: 0.53, height: 0.016)],
                           markers: [site("1", y: 0.20), site("2", y: 0.30)])
        let back = page(9, [line("NOTES", y: 0.08, x: 0.40, width: 0.12, height: 0.014),
                            line("Chapter 1", y: 0.14, x: 0.40, width: 0.15, height: 0.016),
                            line("1. First chapter, note one.", y: 0.20, height: 0.016),
                            line("2. First chapter, note two.", y: 0.23, height: 0.016),
                            line("Chapter 2", y: 0.30, x: 0.40, width: 0.15, height: 0.016),
                            line("1. Second chapter, note one.", y: 0.36, height: 0.016),
                            line("2. Second chapter, note two.", y: 0.39, height: 0.016)])
        let book = [preface, chapter(1, 1, ["1"]), bodyPage(2, ["2"]), bodyPage(3, []), bodyPage(4, []),
                    chapter(5, 2, ["1"]), bodyPage(6, ["2"]), bodyPage(7, []), bodyPage(8, []), back]
        for link in NoteLinks.find(in: book) where link.target == 9 {
            let secondChapter = link.note.minY > 0.30
            XCTAssertEqual(secondChapter, link.source >= 5, "page \(link.source) -> note at \(link.note.minY)")
        }
    }

    // MARK: Target-gated routing for the optional marker pass

    func testUnlinkedTargetsOfferOnlyPagesWhoseParsedNotesWait() {
        // Page 0: notes 1 and 2 parsed, OCR found only marker 1. Page 1: no notes at all.
        let footnotes = [line("1. The first note.", y: 0.85, height: 0.015), line("2. The second note.", y: 0.87, height: 0.015)]
        let withNotes = page(0, bodyLines(from: 0.10, to: 0.82) + footnotes, markers: [site("1", y: 0.30)], rules: [0.84])
        let plain = page(1, bodyLines(from: 0.10, to: 0.90))
        XCTAssertEqual(NoteLinks.find(in: [withNotes, plain]).count, 1)
        XCTAssertEqual(NoteLinks.unlinkedTargets(in: [withNotes, plain]).mapValues { $0.map(\.value).sorted() },
                       [0: ["2"]])
        let backmatter = NoteLinks.backmatterRouting(in: [withNotes, plain])
        XCTAssertNil(backmatter.startsAtPage)
        XCTAssertTrue(backmatter.unlinkedTargets.isEmpty)
    }

    func testUnlinkedTargetsBoundAMissingEndnoteByItsLinkedNeighbours() {
        // Note 3's marker was not read; it can only lie between the pages of notes 2 and 4.
        let book = [bodyPage(0, ["1"]), bodyPage(1, ["2"]), bodyPage(2, []), bodyPage(3, ["4"]), bodyPage(4, ["5"]),
                    notesPage(5, count: 5)]
        XCTAssertEqual(NoteLinks.find(in: book).count, 4)
        XCTAssertEqual(NoteLinks.unlinkedTargets(in: book).mapValues { $0.map(\.value).sorted() },
                       [1: ["3"], 2: ["3"], 3: ["3"]])
    }

    func testChapterRestartDoesNotHideAnUnlinkedTargetWithTheSameNumber() {
        func chapter(_ index: Int, _ number: Int) -> NoteLinks.Page {
            page(index, [line("Chapter \(number)", y: 0.10, x: 0.40, width: 0.15)]
                    + bodyLines(from: 0.16, to: 0.90), markers: [site("1", y: 0.25)])
        }
        let backmatter = page(8, [
            line("NOTES", y: 0.08, x: 0.40, width: 0.12, height: 0.014),
            line("Chapter 1", y: 0.14, x: 0.40, width: 0.15, height: 0.016),
            line("1. First chapter, note one.", y: 0.20),
            line("2. First chapter, note two.", y: 0.24),
            line("3. First chapter, note three.", y: 0.28),
            line("Chapter 2", y: 0.40, x: 0.40, width: 0.15, height: 0.016),
            line("1. Second chapter, note one.", y: 0.47),
            line("2. Second chapter, note two.", y: 0.51),
            line("3. Second chapter, note three.", y: 0.55),
        ])
        let book = [chapter(0, 1), bodyPage(1, ["2"]), bodyPage(2, ["3"]), bodyPage(3, []),
                    chapter(4, 2), bodyPage(5, []), bodyPage(6, ["3"]), bodyPage(7, []), backmatter]
        XCTAssertEqual(NoteLinks.find(in: book).count, 5)
        XCTAssertEqual(NoteLinks.unlinkedTargets(in: book).mapValues { $0.map(\.value).sorted() },
                       [4: ["2"], 5: ["2"], 6: ["2"]])
        let routing = NoteLinks.backmatterRouting(in: book)
        XCTAssertEqual(routing.startsAtPage, 8)
        XCTAssertEqual(routing.mappedDefinitions, 6)
        XCTAssertEqual(routing.unlinkedTargets.mapValues { $0.map(\.value).sorted() },
                       [4: ["2"], 5: ["2"], 6: ["2"]])
    }

    func testABookWithoutNotesOffersNoTargets() {
        XCTAssertTrue(NoteLinks.unlinkedTargets(in: (0..<6).map { bodyPage($0, $0 == 2 ? ["4"] : []) }).isEmpty)
    }

    func testChapterHeadingsInsideOneBackmatterKeepTheBackmatterPath() {
        // Two Notes headings with no marked body between them are one backmatter, not two articles.
        let body = (0..<8).map { bodyPage($0, $0 == 6 ? ["1", "2"] : []) }
        let back = [notesPage(8, count: 2, headingY: 0.10), notesPage(9, count: 2, headingY: 0.10)]
        let links = NoteLinks.find(in: body + back)
        XCTAssertTrue(links.allSatisfy { $0.target == 8 }, "\(links.map { [$0.source, $0.target] })")
    }

    // MARK: S-281 — Shared body + Notes opening page

    func testMidPageNotesOpenerRoutesMissingBodyMarkerAboveHeadingAndExcludesDefinitions() {
        let headingY: CGFloat = 0.45
        let heading = line("NOTES", y: headingY, x: 0.40, width: 0.12, height: 0.014)
        let notes = (1...3).map { n in
            line("\(n). Endnote \(n) entry text.", y: headingY + 0.04 + CGFloat(n) * 0.03, height: 0.016)
        }
        let openerLines = bodyLines(from: 0.14, to: headingY - 0.04) + [heading] + notes

        // With marker 3 above the Notes heading, all three link to page 5.
        let linkedOpener = page(5, openerLines, markers: [site("3", y: 0.25)])
        let linkedBook = [bodyPage(0, ["1"]), bodyPage(1, ["2"]), bodyPage(2, []), bodyPage(3, []), bodyPage(4, []),
                          linkedOpener]
        XCTAssertEqual(NoteLinks.find(in: linkedBook).map { [$0.source, $0.target] }, [[0, 5], [1, 5], [5, 5]])

        // Removing marker 3 above the heading (and placing a stray "3" below the heading in the definitions)
        // keeps the definition-zone marker excluded from matching while offering label 3 on page 5 for recovery.
        let unlinkedOpener = page(5, openerLines, markers: [site("3", y: headingY + 0.13)])
        let unlinkedBook = [bodyPage(0, ["1"]), bodyPage(1, ["2"]), bodyPage(2, []), bodyPage(3, []), bodyPage(4, []),
                            unlinkedOpener]
        XCTAssertEqual(NoteLinks.find(in: unlinkedBook).map { [$0.source, $0.target] }, [[0, 5], [1, 5]])
        let expectedTargets: [Int: [String]] = [1: ["3"], 2: ["3"], 3: ["3"], 4: ["3"], 5: ["3"]]
        let routing = NoteLinks.backmatterRouting(in: unlinkedBook)
        XCTAssertEqual(routing.startsAtPage, 5)
        XCTAssertEqual(routing.mappedDefinitions, 3)
        XCTAssertEqual(routing.unlinkedTargets.mapValues { $0.map(\.value).sorted() }, expectedTargets)
        XCTAssertEqual(NoteLinks.unlinkedTargets(in: unlinkedBook).mapValues { $0.map(\.value).sorted() },
                       expectedTargets)

        // A notes-only opening page (only a running header above NOTES) adds no gratuitous body search on page 5.
        let notesOnlyOpener = page(5, [line("NOTES", y: 0.05, x: 0.42, width: 0.10, height: 0.012),
                                       line("NOTES", y: 0.10, x: 0.40, width: 0.12, height: 0.014)]
                                   + (1...3).map { n in
                                       line("\(n). Endnote \(n) entry text.", y: 0.16 + CGFloat(n) * 0.03, height: 0.016)
                                   })
        let notesOnlyBook = [bodyPage(0, ["1"]), bodyPage(1, ["2"]), bodyPage(2, []), bodyPage(3, []), bodyPage(4, []),
                             notesOnlyOpener]
        let notesOnlyExpected: [Int: [String]] = [1: ["3"], 2: ["3"], 3: ["3"], 4: ["3"]]
        XCTAssertEqual(NoteLinks.backmatterRouting(in: notesOnlyBook).unlinkedTargets.mapValues { $0.map(\.value).sorted() },
                       notesOnlyExpected)
        XCTAssertEqual(NoteLinks.unlinkedTargets(in: notesOnlyBook).mapValues { $0.map(\.value).sorted() },
                       notesOnlyExpected)
    }
}
#endif
