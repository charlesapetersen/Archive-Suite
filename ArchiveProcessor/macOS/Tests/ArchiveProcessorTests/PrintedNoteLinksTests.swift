import CoreGraphics
import ProcessorCore
import XCTest

final class PrintedNoteLinksTests: XCTestCase {
    private func line(_ text: String, at y: CGFloat, x: CGFloat = 0.11, height: CGFloat = 0.02) -> PrintedNoteLinks.Line {
        PrintedNoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: 0.69, height: height))
    }

    private func marker(_ s: String, at y: CGFloat) -> PrintedNoteLinks.Site {
        PrintedNoteLinks.Site(label: PrintedNoteLinks.Label(s[...])!, box: CGRect(x: 0.6, y: y, width: 0.01, height: 0.01))
    }

    private func page(_ index: Int, _ lines: [PrintedNoteLinks.Line],
                      markers: [PrintedNoteLinks.Site] = []) -> PrintedNoteLinks.Page {
        PrintedNoteLinks.Page(index: index, lines: lines, markers: markers, raisedLabels: [], toPDF: .identity)
    }

    func testChapterRestartDuplicateAbandonAndUnreadEndnoteRefusal() {
        let body = [line("A printed sentence with a reference.", at: 0.32),
                    line("Another paragraph follows with a second reference.", at: 0.39)]
        let marks = [marker("1", at: 0.32), marker("2", at: 0.39)]
        let chapter1 = page(0, [line("Chapter One", at: 0.17)] + body, markers: marks)
        let chapter2 = page(2, [line("Chapter Two", at: 0.17)] + body, markers: marks)
        let noteLines = [line("1. A printed citation.", at: 0.32), line("2. A second citation.", at: 0.347)]
        let group1 = page(4, [line("Endnotes", at: 0.16), line("Notes to Chapter One", at: 0.24)] + noteLines)
        let group2 = page(6, [line("Notes to Chapter Two", at: 0.24)] + noteLines)

        let found = PrintedNoteLinks.find(in: [chapter1, chapter2, group1, group2])
        XCTAssertEqual(found.map { [$0.source, $0.target] }, [[0, 4], [0, 4], [2, 6], [2, 6]])

        let duplicate = page(0, chapter1.lines, markers: marks + [marker("2", at: 0.42)])
        XCTAssertEqual(PrintedNoteLinks.find(in: [duplicate, chapter2, group1, group2]).map(\.source), [2, 2])

        XCTAssertTrue(PrintedNoteLinks.find(in: [chapter1, chapter2, group1, group2], unread: [8]).isEmpty)
    }

    func testFootnotesCompetitionAndContraryChapterTitle() {
        let body = [line("A printed sentence with a reference.", at: 0.32),
                    line("Another paragraph follows with a second reference.", at: 0.39)]
        let marks = [marker("1", at: 0.32), marker("2", at: 0.39)]
        let chapter1 = page(0, [line("Chapter One", at: 0.17)] + body, markers: marks)
        let chapter2 = page(2, [line("Chapter Two", at: 0.17)] + body, markers: marks)
        let noteLines = [line("1. A printed citation.", at: 0.32), line("2. A second citation.", at: 0.347)]
        let group1 = page(4, [line("Endnotes", at: 0.16), line("Notes to Chapter One", at: 0.24)] + noteLines)
        let group2 = page(6, [line("Notes to Chapter Two", at: 0.24)] + noteLines)
        let pageNotes = [line("1. A claim supported by this citation.", at: 0.74, height: 0.015),
                         line("2. The source for a second claim.", at: 0.77, height: 0.015)]

        let footnotes = PrintedNoteLinks.find(in: [page(0, body + pageNotes, markers: marks)])
        XCTAssertEqual(footnotes.count, 2)
        XCTAssertTrue(footnotes.allSatisfy { $0.source == $0.target })
        XCTAssertEqual(footnotes.map(\.note.minY), [0.74, 0.77])

        let ambiguous = page(0, chapter1.lines + pageNotes, markers: marks)
        XCTAssertEqual(PrintedNoteLinks.find(in: [ambiguous, chapter2, group1, group2]).map(\.source), [2, 2])

        let weakLocal = page(0, chapter1.lines + [pageNotes[0]],
                             markers: marks + [marker("3", at: 0.45), marker("4", at: 0.5)])
        let moreNotes = page(4, group1.lines + [line("3. Another source.", at: 0.37),
                                                line("4. Another citation.", at: 0.397)])
        XCTAssertEqual(
            PrintedNoteLinks.find(in: [weakLocal, chapter2, moreNotes, group2]).filter { $0.source == 0 }.count,
            3
        )

        let named = page(0, [line("Chapter One: Early History", at: 0.17)] + body, markers: marks)
        let conflict = page(4, [line("Endnotes", at: 0.16),
                                line("Notes to Chapter One: Recent Events", at: 0.24)] + noteLines)
        XCTAssertTrue(PrintedNoteLinks.find(in: [named, chapter2, conflict, group2]).isEmpty)
    }

    func testS074UnreadPagesDoNotHideCompetingBackmatter() {
        let body = [line("A printed sentence with a reference.", at: 0.32),
                    line("Another paragraph follows with a second reference.", at: 0.39)]
        let marks = [marker("1", at: 0.32), marker("2", at: 0.39)]
        let chapter1 = page(0, [line("Chapter One", at: 0.17)] + body, markers: marks)
        let noteLines = [line("1. A printed citation.", at: 0.32), line("2. A second citation.", at: 0.347)]
        let group1 = page(4, [line("Endnotes", at: 0.16), line("Notes to Chapter One", at: 0.24)] + noteLines)
        let pageNotes = [line("1. A claim supported by this citation.", at: 0.74, height: 0.015),
                         line("2. The source for a second claim.", at: 0.77, height: 0.015)]
        let ambiguous = page(0, chapter1.lines + pageNotes, markers: marks)
        let middle = page(2, [line("An unrelated sentence continues the text.", at: 0.32)])
        let back = page(4, group1.lines)
        let tail = page(4, [line("A closing paragraph without any notes.", at: 0.32)])

        let local = PrintedNoteLinks.find(in: [ambiguous, middle, tail])
        XCTAssertTrue(PrintedNoteLinks.find(in: [ambiguous, middle, back]).isEmpty)
        XCTAssertEqual(PrintedNoteLinks.find(in: [chapter1, middle, back]).map { [$0.source, $0.target] }, [[0, 4], [0, 4]])
        XCTAssertEqual(local.count, 2)
        XCTAssertTrue(local.allSatisfy { $0.source == 0 && $0.target == 0 })

        XCTAssertTrue(PrintedNoteLinks.find(in: [ambiguous, back], unread: [2]).isEmpty)
        XCTAssertTrue(PrintedNoteLinks.find(in: [chapter1, back], unread: [2]).isEmpty)
        XCTAssertEqual(PrintedNoteLinks.find(in: [ambiguous, tail], unread: [2]).count, 2)

        let bare = page(4, Array(group1.lines.prefix(2)))
        XCTAssertTrue(PrintedNoteLinks.find(in: [ambiguous, middle, bare], unread: [6]).isEmpty)
        XCTAssertEqual(PrintedNoteLinks.find(in: [ambiguous, bare], unread: [2]).count, 2)
    }

    func testPageKindEligibility() {
        XCTAssertFalse(PrintedNoteLinks.eligible(pageKind: .handwritten))
        XCTAssertTrue(PrintedNoteLinks.eligible(pageKind: .printed))
        XCTAssertTrue(PrintedNoteLinks.eligible(pageKind: .typewritten))
        XCTAssertTrue(PrintedNoteLinks.eligible(pageKind: .mixed))
        XCTAssertTrue(PrintedNoteLinks.eligible(pageKind: nil))
    }

    func testFootnoteRecoveryTwoUpSingleRuledTallBareAndContinuation() {
        // 1. Single-footnote ruled page
        let singleRuled = PrintedNoteLinks.Page(
            index: 0,
            lines: [
                line("A body sentence with one footnote.", at: 0.25),
                line("Another body sentence.", at: 0.30),
                line("1. Single footnote below rule.", at: 0.80, height: 0.015),
            ],
            markers: [marker("1", at: 0.25)],
            raisedLabels: [],
            toPDF: .identity,
            rules: [0.78]
        )
        let singleLinks = PrintedNoteLinks.find(in: [singleRuled])
        XCTAssertEqual(singleLinks.count, 1)
        XCTAssertEqual(singleLinks.first?.note.minY, 0.80)

        // 2. Tall footnote block above y = 0.55 with bare "1 Text" anchor and wrapped numeric continuation
        let tallBare = page(
            0,
            [
                line("First paragraph with a reference.", at: 0.14),
                line("Second paragraph with another reference.", at: 0.20),
                line("1 Author, Complete Title (Boston, 1920).", at: 0.36, height: 0.015),
                line("2 vols. covering the earlier period.", at: 0.385, height: 0.015),
                line("3 Second footnote starts cleanly.", at: 0.42, height: 0.015),
            ],
            markers: [marker("1", at: 0.14), marker("3", at: 0.20)]
        )
        let tallLinks = PrintedNoteLinks.find(in: [tallBare])
        XCTAssertEqual(tallLinks.count, 2)
        XCTAssertEqual(tallLinks.map(\.note.minY), [0.36, 0.42])

        // 3. Unnumbered continued footnote below gap followed by numbered footnote + star title note
        let continued = page(
            0,
            [
                line("Article Title with star.", at: 0.14),
                line("Body paragraph with numbered reference.", at: 0.22),
                line("continued from the previous page without a number.", at: 0.70, height: 0.015),
                line("*This article grew out of a lecture.", at: 0.74, height: 0.015),
                line("5. Later archival source.", at: 0.78, height: 0.015),
            ],
            markers: [marker("*", at: 0.14), marker("5", at: 0.22)]
        )
        let contLinks = PrintedNoteLinks.find(in: [continued])
        XCTAssertEqual(contLinks.count, 2)
        XCTAssertEqual(contLinks.map(\.note.minY), [0.74, 0.78])

        // 4. 2-up / 2-column facing pages with independent footnotes per column
        func colLine(_ text: String, x: CGFloat, y: CGFloat, h: CGFloat = 0.02) -> PrintedNoteLinks.Line {
            PrintedNoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: 0.38, height: h))
        }
        func colMarker(_ s: String, x: CGFloat, y: CGFloat) -> PrintedNoteLinks.Site {
            PrintedNoteLinks.Site(label: PrintedNoteLinks.Label(s[...])!, box: CGRect(x: x, y: y, width: 0.01, height: 0.01))
        }
        let twoUp = page(
            0,
            [
                colLine("Left page first line of body text.", x: 0.06, y: 0.20),
                colLine("Right page first line of body text.", x: 0.56, y: 0.20),
                colLine("Left page second line with mark.", x: 0.06, y: 0.24),
                colLine("Right page second line with mark.", x: 0.56, y: 0.24),
                colLine("Left page third line of body text.", x: 0.06, y: 0.28),
                colLine("Right page third line of body text.", x: 0.56, y: 0.28),
                colLine("1. Left page footnote text.", x: 0.06, y: 0.76, h: 0.015),
                colLine("1. Right page footnote text.", x: 0.56, y: 0.76, h: 0.015),
            ],
            markers: [colMarker("1", x: 0.30, y: 0.24), colMarker("1", x: 0.80, y: 0.24)]
        )
        XCTAssertFalse(twoUp.isSingleColumn)
        let twoUpLinks = PrintedNoteLinks.find(in: [twoUp])
        XCTAssertEqual(twoUpLinks.count, 2)
        XCTAssertEqual(twoUpLinks.map(\.note.minX), [0.06, 0.56])
    }

    func testEndnoteRecoveryArticleWideAndTwoUpPageRange() {
        // 1. Article-wide single-sequence endnotes (no Chapter headings) with 1 garbled marker ignored
        let p0 = page(0, [line("Opening paragraph of an unchaptered article.", at: 0.25)],
                      markers: [marker("1", at: 0.25)])
        let p1 = page(1, [line("Middle paragraph with markers two and three.", at: 0.30)],
                      markers: [marker("2", at: 0.30), marker("80", at: 0.35), marker("3", at: 0.40)])
        let p2 = page(2, [
            line("Closing sentence of the article body.", at: 0.16),
            line("NOTES", at: 0.32),
            line("1. First article endnote.", at: 0.40),
            line("2. Second article endnote.", at: 0.44),
            line("3. Third article endnote.", at: 0.48),
        ], markers: [])
        let articleLinks = PrintedNoteLinks.find(in: [p0, p1, p2])
        XCTAssertEqual(articleLinks.count, 3)
        XCTAssertEqual(articleLinks.map { [$0.source, $0.target] }, [[0, 2], [1, 2], [1, 2]])

        // 2. 2-up facing-page monograph with running page-range headers ("Notes to pp. 3-4", "Notes to pp. 5-6")
        func colLine(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat = 0.38, h: CGFloat = 0.018) -> PrintedNoteLinks.Line {
            PrintedNoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: w, height: h))
        }
        func colMarker(_ s: String, x: CGFloat, y: CGFloat) -> PrintedNoteLinks.Site {
            PrintedNoteLinks.Site(label: PrintedNoteLinks.Label(s[...])!, box: CGRect(x: x, y: y, width: 0.01, height: 0.01))
        }
        func spread(_ idx: Int, leftFolio: Int, rightFolio: Int,
                    leftMarks: [PrintedNoteLinks.Site] = [], rightMarks: [PrintedNoteLinks.Site] = []) -> PrintedNoteLinks.Page {
            page(
                idx,
                [
                    colLine("\(leftFolio)", x: 0.04, y: 0.05, w: 0.04),
                    colLine("\(rightFolio)", x: 0.88, y: 0.05, w: 0.04),
                    colLine("Left body line one on folio \(leftFolio).", x: 0.05, y: 0.14),
                    colLine("Right body line one on folio \(rightFolio).", x: 0.52, y: 0.14),
                    colLine("Left body line two on folio \(leftFolio).", x: 0.05, y: 0.20),
                    colLine("Right body line two on folio \(rightFolio).", x: 0.52, y: 0.20),
                    colLine("Left body line three on folio \(leftFolio).", x: 0.05, y: 0.26),
                    colLine("Right body line three on folio \(rightFolio).", x: 0.52, y: 0.26),
                ],
                markers: leftMarks + rightMarks
            )
        }
        let s0 = spread(0, leftFolio: 1, rightFolio: 2)
        let s1 = spread(1, leftFolio: 3, rightFolio: 4,
                        leftMarks: [colMarker("1", x: 0.30, y: 0.14)],
                        rightMarks: [colMarker("2", x: 0.78, y: 0.20)])
        let s2 = spread(2, leftFolio: 5, rightFolio: 6,
                        leftMarks: [colMarker("3", x: 0.30, y: 0.14)])
        let s3 = spread(3, leftFolio: 7, rightFolio: 8)
        let notes0 = page(
            4,
            [
                colLine("Notes to pp. 3-4", x: 0.16, y: 0.05, w: 0.20),
                colLine("Notes to pp. 5-6", x: 0.64, y: 0.05, w: 0.20),
                colLine("1 First bare endnote citation.", x: 0.05, y: 0.14),
                colLine("3 Third bare endnote citation.", x: 0.52, y: 0.14),
                colLine("2 Second bare endnote citation.", x: 0.05, y: 0.20),
                colLine("4 Fourth bare endnote citation.", x: 0.52, y: 0.20),
                colLine("Continuation line for note two.", x: 0.08, y: 0.26),
                colLine("Continuation line for note four.", x: 0.55, y: 0.26),
            ]
        )
        let notes1 = page(
            5,
            [
                colLine("Notes to pp. 7-8", x: 0.16, y: 0.05, w: 0.20),
                colLine("Notes to pp. 9-10", x: 0.64, y: 0.05, w: 0.20),
                colLine("5 Fifth bare endnote citation.", x: 0.05, y: 0.14),
                colLine("6 Sixth bare endnote citation.", x: 0.52, y: 0.14),
                colLine("More text for note five.", x: 0.08, y: 0.20),
                colLine("More text for note six.", x: 0.55, y: 0.20),
                colLine("End of note five.", x: 0.08, y: 0.26),
                colLine("End of note six.", x: 0.55, y: 0.26),
            ]
        )
        let rangedLinks = PrintedNoteLinks.find(in: [s0, s1, s2, s3, notes0, notes1])
        XCTAssertEqual(rangedLinks.count, 3)
        XCTAssertEqual(rangedLinks.map { [$0.source, $0.target] }, [[1, 4], [1, 4], [2, 4]])
        XCTAssertEqual(rangedLinks.map(\.note.minX), [0.05, 0.05, 0.52])
    }

    func testBibliographyCitationLinksAndAbstention() {
        let body0 = page(0, [
            line("Framing effects are robust (Tversky and Kahneman 1981, pp. 453-458).", at: 0.20),
            line("Later studies confirmed this (Smith 1990a; World Bank 2004, p. 12).", at: 0.26),
            line("Wrapped across lines (see also Tversky and Kahneman", at: 0.32),
            line("1981) while ordinary parens (n = 42), (1914-1918), (Figure 2), and", at: 0.35),
            line("ambiguous (Smith 1990) must abstain.", at: 0.38),
        ])
        let body1 = page(1, [
            line("Second body page referencing the second work (Smith 1990b).", at: 0.20),
        ])
        let refs = page(2, [
            line("References", at: 0.14),
            PrintedNoteLinks.Line(text: "Smith, J. 1990a. First paper on institutions.", box: CGRect(x: 0.10, y: 0.22, width: 0.72, height: 0.018)),
            PrintedNoteLinks.Line(text: "Journal of Economics 10: 1-20.", box: CGRect(x: 0.14, y: 0.245, width: 0.65, height: 0.018)),
            PrintedNoteLinks.Line(text: "———. 1990b. Second paper on institutions.", box: CGRect(x: 0.10, y: 0.28, width: 0.72, height: 0.018)),
            PrintedNoteLinks.Line(text: "Tversky, A., and D. Kahneman. 1981. The framing of decisions.", box: CGRect(x: 0.10, y: 0.32, width: 0.75, height: 0.018)),
            PrintedNoteLinks.Line(text: "Science 211: 453-458.", box: CGRect(x: 0.14, y: 0.345, width: 0.60, height: 0.018)),
            PrintedNoteLinks.Line(text: "World Bank. 2004. World Development Report.", box: CGRect(x: 0.10, y: 0.38, width: 0.72, height: 0.018)),
        ])

        let links = BibliographyCitationLinks.find(in: [body0, body1, refs])
        // Expected: Tversky 1981 (line 0), Smith 1990a + World Bank 2004 (line 1), wrapped Tversky 1981 (line 2), Smith 1990b (page 1)
        // Abstained: (n = 42), (1914-1918), (Figure 2), ambiguous (Smith 1990)
        XCTAssertEqual(links.count, 5)
        XCTAssertTrue(links.allSatisfy { $0.target == 2 })
        XCTAssertEqual(links.map(\.note.minY), [0.32, 0.22, 0.38, 0.32, 0.28])

        // Unread bibliography page must abstain cleanly.
        XCTAssertTrue(BibliographyCitationLinks.find(in: [body0, body1, refs], unread: [2]).isEmpty)
    }

    func testNeonEndnoteFixesChapterGeneralizationRunningHeadersAndGapInterpolation() {
        // 1. Running "NOTES" header on every backmatter page (O1) + skipped 0-note chapter (C1)
        //    + Introduction / bare "1" opener / Conclusion / Appendix A (C5) + unread cover p.0 (G1)
        let intro = page(1, [
            line("Introduction", at: 0.16),
            line("Intro body sentence one.", at: 0.30),
            line("Intro body sentence two.", at: 0.36),
        ], markers: [marker("1", at: 0.30), marker("2", at: 0.36)])
        let ch1 = page(2, [
            line("1", at: 0.14, height: 0.022),
            line("The Rise of Institutions", at: 0.18, height: 0.030),
            line("Body text with three notes.", at: 0.32),
            line("Second body sentence.", at: 0.38),
            line("Third body sentence.", at: 0.44),
        ], markers: [marker("1", at: 0.32), marker("2", at: 0.38), marker("3", at: 0.44)])
        let ch2ZeroNotes = page(3, [
            line("Chapter 2", at: 0.16),
            line("A brief interlude chapter with zero notes.", at: 0.32),
        ], markers: [])
        let ch3 = page(4, [
            line("Chapter 3", at: 0.16),
            line("Resumed argument with two notes.", at: 0.32),
            line("Closing line of chapter three.", at: 0.38),
        ], markers: [marker("1", at: 0.32), marker("2", at: 0.38)])
        let appendix = page(5, [
            line("Appendix A", at: 0.16),
            line("Primary document note.", at: 0.32),
            line("Second document note.", at: 0.38),
        ], markers: [marker("1", at: 0.32), marker("2", at: 0.38)])

        // Backmatter has repeating "NOTES" running headers at y=0.06 on 3 pages + dropped anchor #2 in ch1 (gap 1 -> 3)!
        let n1 = page(6, [
            line("NOTES", at: 0.06),
            line("Notes", at: 0.14),
            line("Introduction", at: 0.22),
            line("1. Intro citation one.", at: 0.28),
            line("2. Intro citation two.", at: 0.32),
            line("Chapter 1", at: 0.40),
            line("1. First chapter note.", at: 0.46),
            line("Unanchored OCR line for dropped note two.", at: 0.50),
            line("3. Third chapter note.", at: 0.54),
        ])
        let n2 = page(7, [
            line("NOTES", at: 0.06),
            line("Chapter 3", at: 0.20),
            line("1. Chapter three note one.", at: 0.28),
            line("2. Chapter three note two.", at: 0.32),
        ])
        let n3 = page(8, [
            line("NOTES", at: 0.06),
            line("Appendix A", at: 0.20),
            line("1. Appendix note one.", at: 0.28),
            line("2. Appendix note two.", at: 0.32),
        ])
        let links = PrintedNoteLinks.find(
            in: [intro, ch1, ch2ZeroNotes, ch3, appendix, n1, n2, n3],
            unread: [0]
        )
        // Expected: 2 (intro) + 3 (ch1 including gap-interpolated #2!) + 2 (ch3) + 2 (appendix) = 9 links
        XCTAssertEqual(links.count, 9)
        XCTAssertEqual(links.filter { $0.source == 2 }.count, 3)
        XCTAssertEqual(links.filter { $0.source == 4 }.count, 2)
        XCTAssertEqual(links.filter { $0.source == 5 }.count, 2)

        // 2. Continuous book-wide numbering across chapters (Ch1: 1..2, Ch2: 3..4)
        let cBody1 = page(0, [line("Chapter 1", at: 0.16), line("Text one.", at: 0.30), line("Text two.", at: 0.36)],
                          markers: [marker("1", at: 0.30), marker("2", at: 0.36)])
        let cBody2 = page(1, [line("Chapter 2", at: 0.16), line("Text three.", at: 0.30), line("Text four.", at: 0.36)],
                          markers: [marker("3", at: 0.30), marker("4", at: 0.36)])
        let cNotes = page(2, [
            line("Endnotes", at: 0.16),
            line("1. First continuous note.", at: 0.26),
            line("2. Second continuous note.", at: 0.30),
            line("3. Third continuous note.", at: 0.34),
            line("4. Fourth continuous note.", at: 0.38),
        ])
        let contLinks = PrintedNoteLinks.find(in: [cBody1, cBody2, cNotes])
        XCTAssertEqual(contLinks.count, 4)
        XCTAssertEqual(contLinks.map(\.source), [0, 0, 1, 1])

        // 3. Page-range endnotes with notes starting before 50%, mid-book plate insert (+2 folio shift),
        //    garbled running header ("Notes to pp. 5-6o"), and interpolated missing header page.
        func folioLine(_ text: String, x: CGFloat = 0.05, y: CGFloat, w: CGFloat = 0.65) -> PrintedNoteLinks.Line {
            PrintedNoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: w, height: 0.018))
        }
        let b0 = page(0, [folioLine("1", x: 0.88, y: 0.05, w: 0.04), folioLine("Body page one.", y: 0.20)],
                      markers: [marker("1", at: 0.20)])
        let b1 = page(1, [folioLine("2", x: 0.88, y: 0.05, w: 0.04), folioLine("Body page two.", y: 0.20)],
                      markers: [marker("2", at: 0.20)])
        // Plate insert at index 2 shifts folios by +2 (page 3 has printed folio 5!)
        let b2 = page(2, [folioLine("Illustration Plate", y: 0.50)])
        let b3 = page(3, [folioLine("5", x: 0.88, y: 0.05, w: 0.04), folioLine("Body folio five.", y: 0.20)],
                      markers: [marker("3", at: 0.20)])
        let b4 = page(4, [folioLine("6", x: 0.88, y: 0.05, w: 0.04), folioLine("Body folio six.", y: 0.20)],
                      markers: [marker("4", at: 0.20)])
        let b5 = page(5, [folioLine("7", x: 0.88, y: 0.05, w: 0.04), folioLine("Body folio seven.", y: 0.20)],
                      markers: [marker("5", at: 0.20)])
        let b6 = page(6, [folioLine("8", x: 0.88, y: 0.05, w: 0.04), folioLine("Body folio eight.", y: 0.20)],
                      markers: [])
        // Notes start early (at index 7 of 12 pages) with garbled header on p.8 and missing header on p.9
        let r7 = page(7, [
            folioLine("Notes to pp. 1-2", x: 0.20, y: 0.05, w: 0.30),
            folioLine("1 First note on folio one.", y: 0.16),
            folioLine("2 Second note on folio two.", y: 0.22),
        ])
        let r8 = page(8, [
            folioLine("358 Notes to pp. 5-6", x: 0.20, y: 0.05, w: 0.35),
            folioLine("3 Third note on folio five.", y: 0.16),
            folioLine("4 Fourth note on folio six.", y: 0.22),
        ])
        let r9 = page(9, [
            folioLine("Garbled unreadable header", x: 0.20, y: 0.05, w: 0.35),
            folioLine("5 Fifth note on folio seven.", y: 0.16),
        ])
        let r10 = page(10, [
            folioLine("Notes to pp. 7-8", x: 0.20, y: 0.05, w: 0.30),
            folioLine("6 Sixth note on folio eight.", y: 0.16),
        ])
        let r11 = page(11, [
            folioLine("Subject Index", x: 0.20, y: 0.14, w: 0.30),
            folioLine("1 Index entry should stop.", y: 0.22),
        ])
        let rLinks = PrintedNoteLinks.find(in: [b0, b1, b2, b3, b4, b5, b6, r7, r8, r9, r10, r11])
        XCTAssertEqual(rLinks.count, 5)
        XCTAssertEqual(rLinks.map { [$0.source, $0.target] }, [[0, 7], [1, 7], [3, 8], [4, 8], [5, 9]])
    }

    /// W49.proc-note-link-rules-verify (S-091): a note whose label was not read is placed on its own first line, never
    /// on the line that carries the previous note over; when the lines cannot tell the two apart, no link is made.
    func testMissingNoteLabelSkipsThePreviousNotesContinuation() {
        func noteLine(_ text: String, x: CGFloat, y: CGFloat) -> PrintedNoteLinks.Line {
            PrintedNoteLinks.Line(text: text, box: CGRect(x: x, y: y, width: 0.69, height: 0.018))
        }
        let body = page(0, [line("Chapter One", at: 0.16), line("First reference.", at: 0.30),
                            line("Second reference.", at: 0.36), line("Third reference.", at: 0.42)],
                        markers: [marker("1", at: 0.30), marker("2", at: 0.36), marker("3", at: 0.42)])
        // Notes set with an indented first line: note 1 wraps onto a line set flush left, note 2's label is lost.
        let indented = page(1, [
            line("Endnotes", at: 0.16),
            noteLine("1. A first note that runs on for long enough that it", x: 0.13, y: 0.26),
            noteLine("wraps onto a second line of its own.", x: 0.11, y: 0.29),
            noteLine("The second note, whose number the reading lost.", x: 0.13, y: 0.32),
            noteLine("3. The third note.", x: 0.13, y: 0.35),
        ])
        let links = PrintedNoteLinks.find(in: [body, indented])
        XCTAssertEqual(links.count, 3)
        XCTAssertEqual(links.map(\.note.minY), [0.26, 0.32, 0.35], "marker 2 goes to note 2's first line, not note 1's second")

        // Every line set flush left: the wrapped line and note 2's first line look alike, so marker 2 gets no link.
        let flush = page(1, [
            line("Endnotes", at: 0.16),
            noteLine("1. A first note that runs on for long enough that it", x: 0.11, y: 0.26),
            noteLine("wraps onto a second line of its own.", x: 0.11, y: 0.29),
            noteLine("The second note, whose number the reading lost.", x: 0.11, y: 0.32),
            noteLine("3. The third note.", x: 0.11, y: 0.35),
        ])
        XCTAssertEqual(PrintedNoteLinks.find(in: [body, flush]).map(\.note.minY), [0.26, 0.35])
    }

    func testMissingNoteLabelAbstainsWhenPreviousNoteHasAnIndentedSecondParagraph() {
        let body = page(0, [line("Chapter One", at: 0.16), line("First reference.", at: 0.30),
                            line("Second reference.", at: 0.36), line("Third reference.", at: 0.42)],
                        markers: [marker("1", at: 0.30), marker("2", at: 0.36), marker("3", at: 0.42)])
        let notes = page(1, [
            line("Endnotes", at: 0.16),
            line("1. The first paragraph of note one.", at: 0.26, x: 0.13),
            line("The second paragraph of note one.", at: 0.29, x: 0.13),
            line("The second note, whose number the reading lost.", at: 0.32, x: 0.15),
            line("3. The third note.", at: 0.35, x: 0.13),
        ])

        let links = PrintedNoteLinks.find(in: [body, notes])
        XCTAssertEqual(links.map(\.marker.minY), [0.30, 0.42])
        XCTAssertEqual(links.map(\.note.minY), [0.26, 0.35])
    }

    /// W49.proc-note-link-rules-verify (S-092): a place and a year in parentheses is not a citation, even when the place
    /// is also an author's surname in the bibliography; a real author-year citation of the same entry still links.
    func testPlaceAndYearParenthesisIsNotACitation() {
        let body = page(0, [
            line("The crises of those years (Berlin, 1958; Cuba, 1962) shaped the debate.", at: 0.20),
            line("An old imprint (Washington, 1925) is cited here.", at: 0.26),
            line("Liberty has two concepts (Berlin 1958).", at: 0.32),
        ])
        let refs = page(1, [
            line("References", at: 0.14),
            PrintedNoteLinks.Line(text: "Berlin, Isaiah. 1958. Two Concepts of Liberty. Oxford: Clarendon.",
                                  box: CGRect(x: 0.10, y: 0.22, width: 0.72, height: 0.018)),
            PrintedNoteLinks.Line(text: "Washington, George. 1925. Diaries. Boston: Houghton Mifflin.",
                                  box: CGRect(x: 0.10, y: 0.26, width: 0.72, height: 0.018)),
        ])
        let links = BibliographyCitationLinks.find(in: [body, refs])
        XCTAssertEqual(links.map(\.marker.minY), [0.32], "only (Berlin 1958) is a citation: \(links.map(\.marker))")

        // A citation signal supports the comma form when the bibliography prints years in parentheses.
        let apaBody = page(0, [
            line("The crises of those years (Berlin, 1958; Cuba, 1962) shaped the debate.", at: 0.20),
            line("An old imprint (Washington, 1925) is cited here.", at: 0.26),
            line("Liberty has two concepts (see Berlin, 1958).", at: 0.32),
        ])
        let apaRefs = page(1, [
            line("References", at: 0.14),
            PrintedNoteLinks.Line(text: "Berlin, I. (1958). Two concepts of liberty. Oxford: Clarendon Press.",
                                  box: CGRect(x: 0.10, y: 0.22, width: 0.72, height: 0.018)),
            PrintedNoteLinks.Line(text: "Washington, G. (1925). Diaries. Washington, DC: Government Printing Office.",
                                  box: CGRect(x: 0.10, y: 0.26, width: 0.72, height: 0.018)),
        ])
        XCTAssertEqual(BibliographyCitationLinks.find(in: [apaBody, apaRefs]).map(\.marker.minY), [0.32])
    }

    func testLonePlaceAndYearAbstainsInCommaCitationStyle() {
        let body = page(0, [
            line("A diplomatic crisis (Berlin, 1958) escalated tensions.", at: 0.20),
            line("Compare the arguments (Berlin, 1958; Smith, 1963).", at: 0.26),
            line("For the source, look here (see Berlin, 1958).", at: 0.32),
            line("The later argument adds a distinction (Berlin, 1958a).", at: 0.38),
            line("The definition appears here (Berlin, 1958, p. 12).", at: 0.44),
        ])
        let refs = page(1, [
            line("References", at: 0.14),
            line("Berlin, I. (1958). Two concepts of liberty.", at: 0.22),
            line("Berlin, I. (1958a). Historical inevitability.", at: 0.26),
            line("Smith, J. (1963). Institutions.", at: 0.30),
        ])

        let links = BibliographyCitationLinks.find(in: [body, refs])
        XCTAssertEqual(links.map(\.marker.minY), [0.26, 0.26, 0.32, 0.38, 0.44])
        XCTAssertEqual(links.map(\.note.minY), [0.22, 0.30, 0.22, 0.26, 0.22])
    }
}
