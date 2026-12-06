#if DEBUG
import CoreGraphics
import Foundation
import ProcessorCore
import XCTest

final class PrintedNavigationFixtureTests: XCTestCase {
    private struct Book: Decodable {
        let id: String
        let pages: [Page]
        let notes: [Anchor]?
        let citations: [Anchor]?
        let unreadVariant: Unread?
        let navigation: [Section]?
    }

    private struct Page: Decodable {
        let index: Int
        let folio: String?
        let lines: [Line]
        let markers: [Marker]?
    }

    private struct Line: Decodable {
        let id: String
        let text: String
        private let bounds: Bounds
        var box: CGRect { bounds.rect }

        enum CodingKeys: String, CodingKey { case id, text, bounds = "box" }
    }

    private struct Marker: Decodable {
        let id: String
        let label: String
        private let bounds: Bounds
        var box: CGRect { bounds.rect }

        enum CodingKeys: String, CodingKey { case id, label, bounds = "box" }
    }

    private struct Bounds: Decodable {
        let rect: CGRect

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let values = try container.decode([CGFloat].self)
            guard values.count == 4 else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected x, y, width, height")
            }
            rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        }
    }

    private struct Anchor: Decodable {
        let from: String
        let to: String
    }

    private struct Unread: Decodable {
        let pages: Set<Int>
        let notes: [Anchor]
    }

    private struct Section: Decodable {
        enum Kind: String, Decodable { case contents, index }

        struct Entry: Decodable {
            let lines: [String]
            let title: String
            let targets: [Target]
            let see: String?
        }

        struct Target: Decodable {
            let folio: String
            let page: Int?
            let alternatives: [Int]?
        }

        let kind: Kind
        let heading: String
        let entries: [Entry]
    }

    private func books() throws -> [Book] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "printed-navigation", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode([Book].self, from: Data(contentsOf: url))
    }

    func testFixtureAnchorsGeometryAndNavigationTruth() throws {
        let books = try books()
        XCTAssertEqual(books.count, 7)
        XCTAssertEqual(Set(books.map(\.id)).count, books.count)
        let navigation = books.compactMap(\.navigation)
        XCTAssertEqual(navigation.count, 3)
        XCTAssertEqual(navigation.flatMap { $0 }.filter { $0.kind == .contents }.count, 2)
        XCTAssertEqual(navigation.flatMap { $0 }.filter { $0.kind == .index }.count, 1)
        for book in books {
            XCTAssertEqual(book.pages.map(\.index), Array(book.pages.indices), book.id)
            let entries = book.pages.flatMap { page in
                page.lines.map { ($0.id, $0.box) } + (page.markers ?? []).map { ($0.id, $0.box) }
            }
            XCTAssertEqual(Set(entries.map(\.0)).count, entries.count, book.id)
            for (id, box) in entries {
                XCTAssertTrue(box.width > 0 && box.height > 0 && CGRect(x: 0, y: 0, width: 1, height: 1).contains(box),
                              "\(book.id)/\(id)")
            }
            for page in book.pages {
                if let folio = page.folio {
                    XCTAssertTrue(page.lines.contains {
                        ($0.box.minY < 0.1 || $0.box.maxY > 0.9) && $0.text.split(separator: " ").contains(Substring(folio))
                    }, "\(book.id) page \(page.index): printed folio \(folio)")
                }
                for marker in page.markers ?? [] {
                    XCTAssertTrue(page.lines.contains { $0.box.contains(marker.box) }, "\(book.id)/\(marker.id)")
                }
            }
            for section in book.navigation ?? [] {
                let page = try XCTUnwrap(book.pages.first { $0.lines.contains { $0.id == section.heading } }, book.id)
                let lineIDs = Set(page.lines.map(\.id))
                XCTAssertFalse(section.entries.isEmpty, book.id)
                for entry in section.entries {
                    XCTAssertFalse(entry.title.isEmpty, book.id)
                    XCTAssertFalse(entry.lines.isEmpty, entry.title)
                    XCTAssertTrue(Set(entry.lines).isSubset(of: lineIDs.subtracting([section.heading])), entry.title)
                    if let see = entry.see {
                        XCTAssertEqual(section.kind, .index)
                        XCTAssertTrue(section.entries.contains { $0.title == see }, entry.title)
                        XCTAssertTrue(entry.targets.isEmpty, entry.title)
                    } else {
                        XCTAssertFalse(entry.targets.isEmpty, entry.title)
                    }
                    for target in entry.targets {
                        let folioPages = book.pages.filter { $0.folio == target.folio }.map(\.index)
                        if let index = target.page {
                            XCTAssertEqual(folioPages, [index], entry.title)
                            XCTAssertNotEqual(index, page.index, entry.title)
                            XCTAssertNil(target.alternatives, entry.title)
                        } else {
                            XCTAssertGreaterThan(folioPages.count, 1, entry.title)
                            XCTAssertEqual(target.alternatives, folioPages, entry.title)
                        }
                    }
                }
            }
        }
    }

    func testPrintedContentsAndIndexReplay() throws {
        for book in try books() {
            let pages = book.pages.map { page in
                PrintedNavigation.Page(index: page.index, lines: page.lines.map { .init(text: $0.text, box: $0.box) })
            }
            let result = PrintedNavigation.find(in: pages, pageCount: pages.count)
            let expected = book.navigation ?? []
            XCTAssertEqual(result.pages.count, expected.count, book.id)
            for (actual, section) in zip(result.pages, expected) {
                XCTAssertEqual(actual.kind.rawValue, section.kind.rawValue, book.id)
                let original = book.pages[actual.pageIndex].lines
                XCTAssertEqual(original.first { $0.box == actual.heading?.box }?.id, section.heading, book.id)
                XCTAssertEqual(actual.entries.count, section.entries.count, book.id)
                for (entry, truth) in zip(actual.entries, section.entries) {
                    XCTAssertEqual(entry.title, truth.title, book.id)
                    XCTAssertEqual(entry.see, truth.see, truth.title)
                    XCTAssertEqual(entry.sourceLines.compactMap { line in
                        original.first { $0.box == line.box && $0.text == line.text }?.id
                    }, truth.lines, truth.title)
                    let targets = entry.references.flatMap(\.targets)
                    XCTAssertEqual(targets.map { $0.folio.label }, truth.targets.map(\.folio), truth.title)
                    XCTAssertEqual(targets.map(\.pageIndex), truth.targets.map(\.page), truth.title)
                }
            }
        }
    }

    func testPrintedNotesAndBibliographyReplay() throws {
        for book in try books() {
            let pages = try book.pages.map { page in
                let markers = try (page.markers ?? []).map {
                    PrintedNoteLinks.Site(label: try XCTUnwrap(PrintedNoteLinks.Label($0.label[...])), box: $0.box)
                }
                return PrintedNoteLinks.Page(index: page.index,
                    lines: page.lines.map { .init(text: $0.text, box: $0.box) },
                    markers: markers, raisedLabels: [], toPDF: .identity)
            }
            try check(PrintedNoteLinks.find(in: pages), anchors: book.notes ?? [], book: book, markers: true)
            try check(BibliographyCitationLinks.find(in: pages), anchors: book.citations ?? [], book: book, markers: false)
            if book.id == "mixed-frontmatter-body-and-two-column-index" {
                let indexPage = try XCTUnwrap(pages.last)
                XCTAssertEqual(PrintedNoteLinks.splitColumns(in: indexPage).count, 2)
            }
            if let unread = book.unreadVariant {
                XCTAssertTrue(unread.pages.isSubset(of: Set(pages.map(\.index))), book.id)
                let readable = pages.filter { !unread.pages.contains($0.index) }
                try check(PrintedNoteLinks.find(in: readable, unread: unread.pages), anchors: unread.notes,
                          book: book, markers: true)
            }
        }
    }

    private func check(_ links: [PrintedNoteLinks.Link], anchors: [Anchor], book: Book, markers: Bool) throws {
        struct Site {
            let page: Int
            let box: CGRect
        }
        var lines: [String: Site] = [:]
        var sites: [String: Site] = [:]
        for page in book.pages {
            for line in page.lines { lines[line.id] = Site(page: page.index, box: line.box) }
            for marker in page.markers ?? [] { sites[marker.id] = Site(page: page.index, box: marker.box) }
        }
        XCTAssertEqual(links.count, anchors.count, book.id)
        for (link, anchor) in zip(links, anchors) {
            let source = try XCTUnwrap((markers ? sites : lines)[anchor.from], book.id)
            let target = try XCTUnwrap(lines[anchor.to], book.id)
            XCTAssertEqual(link.source, source.page, book.id)
            XCTAssertEqual(link.target, target.page, book.id)
            XCTAssertEqual(link.marker.minY, source.box.minY, accuracy: 0.0001, "\(book.id)/\(anchor.from)")
            XCTAssertEqual(link.note.minY, target.box.minY, accuracy: 0.0001, "\(book.id)/\(anchor.to)")
            if markers {
                XCTAssertEqual(link.marker.minX, source.box.minX, accuracy: 0.0001, anchor.from)
                XCTAssertEqual(link.marker.width, source.box.width, accuracy: 0.0001, anchor.from)
                XCTAssertEqual(link.marker.height, source.box.height, accuracy: 0.0001, anchor.from)
            } else {
                XCTAssertTrue(source.box.contains(link.marker), anchor.from)
            }
            XCTAssertEqual(link.note.minX, target.box.minX, accuracy: 0.0001, anchor.to)
        }
    }
}
#endif
