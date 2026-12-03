import CoreGraphics
import ProcessorCore
import XCTest

final class PrintedNoteLinksTests: XCTestCase {
    private func line(_ text: String, at y: CGFloat, height: CGFloat = 0.02) -> PrintedNoteLinks.Line {
        PrintedNoteLinks.Line(text: text, box: CGRect(x: 0.11, y: y, width: 0.69, height: height))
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
}
