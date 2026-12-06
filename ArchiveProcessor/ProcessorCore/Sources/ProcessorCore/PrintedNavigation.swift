import CoreGraphics
import Foundation

/// Finds printed navigation using existing Vision lines. All boxes use normalized, upright
/// page coordinates with a top-left origin. All page indices are zero-based physical PDF pages.
public enum PrintedNavigation {
    public typealias Line = PrintedNoteLinks.Line

    public struct Page: Sendable {
        public let index: Int
        public let lines: [Line]

        public init(index: Int, lines: [Line]) {
            self.index = index
            self.lines = lines
        }
    }

    public enum Kind: String, Sendable { case contents, index }

    public struct SourceSpan: Equatable, Sendable {
        public let line: Line
        /// Range in the original Vision line, so a caller with per-token geometry can place
        /// distinct annotations for multiple locators on the same line.
        public let utf16Range: NSRange
    }

    public struct Target: Equatable, Sendable {
        public let folio: Folio
        public let pageIndex: Int?
    }

    public struct Reference: Equatable, Sendable {
        public let source: [SourceSpan]
        /// In printed order. A range includes both endpoints and each intervening folio.
        public let targets: [Target]
    }

    public struct Entry: Equatable, Sendable {
        public let title: String
        public let depth: Int
        public let sourceLines: [Line]
        public let references: [Reference]
        public let see: String?
    }

    public struct SectionPage: Equatable, Sendable {
        public let kind: Kind
        public let pageIndex: Int
        /// Nil for pages continuing a previously detected section.
        public let heading: Line?
        public let entries: [Entry]
    }

    public struct OutlineEntry: Equatable, Sendable {
        public let title: String
        public let depth: Int
        public let pageIndex: Int
    }

    public struct Result: Sendable {
        public let pages: [SectionPage]
        public let folios: FolioMap

        /// Resolved contents entries in reading order. A missing outline parent promotes its children.
        public var outline: [OutlineEntry] {
            var parents: [Int] = []
            var entries: [OutlineEntry] = []
            for page in pages where page.kind == .contents {
                if page.heading != nil { parents.removeAll() }
                for entry in page.entries {
                    while let last = parents.last, last >= entry.depth { parents.removeLast() }
                    guard let pageIndex = entry.references.first?.targets.first?.pageIndex else { continue }
                    entries.append(OutlineEntry(title: entry.title, depth: parents.count, pageIndex: pageIndex))
                    parents.append(entry.depth)
                }
            }
            return entries
        }
    }

    /// Supply the final page count even when some Vision pages are missing. Duplicate page
    /// indices break folio runs. Body pages with no OCR can still fall within a corroborated run.
    public static func find(in pages: [Page], pageCount: Int) -> Result {
        let grouped = Dictionary(grouping: pages.filter { (0..<max(0, pageCount)).contains($0.index) }, by: \.index)
        let ambiguousPages = grouped.keys.filter { (grouped[$0]?.count ?? 0) > 1 }
        let ordered = grouped.values.compactMap { items -> Page? in
            guard items.count == 1, let page = items.first else { return nil }
            let lines = page.lines.filter {
                $0.box.width > 0 && $0.box.height > 0 && CGRect(x: 0, y: 0, width: 1, height: 1).contains($0.box)
                    && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.sorted(by: lineOrder)
            return Page(index: page.index, lines: lines)
        }.sorted { $0.index < $1.index }

        let navigation = sectionPages(in: ordered, pageCount: pageCount)
        let map = makeFolioMap(from: ordered, excluding: navigation, ambiguousPages: ambiguousPages)
        return Result(pages: navigation.map { page in
            SectionPage(kind: page.kind, pageIndex: page.pageIndex, heading: page.heading, entries: page.entries.map { entry in
                Entry(title: entry.title, depth: entry.depth, sourceLines: entry.lines, references: entry.references.map { reference in
                    Reference(source: reference.source, targets: reference.folios.map { folio in
                        let target = map.pageIndex(for: folio)
                        return Target(folio: folio, pageIndex: target == page.pageIndex ? nil : target)
                    })
                }, see: entry.see)
            })
        }, folios: map)
    }

    static func lineOrder(_ lhs: Line, _ rhs: Line) -> Bool {
        if lhs.box.midY != rhs.box.midY { return lhs.box.midY < rhs.box.midY }
        if lhs.box.minX != rhs.box.minX { return lhs.box.minX < rhs.box.minX }
        return lhs.text < rhs.text
    }
}
