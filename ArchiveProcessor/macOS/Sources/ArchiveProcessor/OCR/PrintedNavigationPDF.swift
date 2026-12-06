import CoreGraphics
import Foundation
import ProcessorCore

/// Converts Core's book-page coordinates into destinations in the finished PDF.
struct PrintedNavigationPDF {
    struct Link {
        let source: Int
        let rect: CGRect
        let target: Int
    }

    struct Bookmark: Equatable {
        let title: String
        let page: Int
        var children: [Bookmark] = []
    }

    var links: [Link] = []
    var bookmarks: [Bookmark] = []
    var unread: Set<Int> = []

    static func find(in evidence: [PrintedNoteLinks.Page], scanIndices: [Int], scanFrames: [Int: CGRect] = [:],
                     locatorBoxes: (Int, [PrintedNavigation.SourceSpan], CGAffineTransform) throws -> [CGRect?]) throws -> Self {
        let byPage = Dictionary(uniqueKeysWithValues: evidence.map { ($0.index, $0) })
        // A separate OCR text page is not a printed page. Omitted or unread scans still
        // occupy their book position. Map resolved pages back to physical PDF indices.
        let toPage = scanFrames.mapValues { frame in
            CGAffineTransform(a: frame.width, b: 0, c: 0, d: frame.height, tx: frame.minX, ty: frame.minY)
        }
        let pages = scanIndices.enumerated().compactMap { index, physical -> PrintedNavigation.Page? in
            guard let scan = byPage[physical] else { return nil }
            // The solver looks for folios at the edge of the scan, even when it is centered on US Letter.
            let toScan = toPage[physical]?.inverted() ?? .identity
            return PrintedNavigation.Page(index: index, lines: scan.lines.map {
                .init(text: $0.text, box: $0.box.applying(toScan))
            })
        }
        let result = PrintedNavigation.find(in: pages, pageCount: scanIndices.count)
        var navigation = Self()
        var outline = result.outline[...]
        func readLevel(_ depth: Int) -> [Bookmark] {
            var entries: [Bookmark] = []
            while let entry = outline.first, entry.depth == depth {
                outline.removeFirst()
                entries.append(Bookmark(title: entry.title, page: scanIndices[entry.pageIndex], children: readLevel(depth + 1)))
            }
            return entries
        }
        navigation.bookmarks = readLevel(0)

        for page in result.pages {
            try Task.checkCancellation()
            let source = scanIndices[page.pageIndex]
            guard let scan = byPage[source] else { continue }
            let lineToPage = toPage[source] ?? .identity
            switch page.kind {
            case .contents:
                for entry in page.entries {
                    guard let target = entry.references.first?.targets.first?.pageIndex else { continue }
                    for line in entry.sourceLines {
                        navigation.links.append(Link(source: source, rect: line.box.applying(lineToPage.concatenating(scan.toPDF)),
                                                     target: scanIndices[target]))
                    }
                }
            case .index:
                if let heading = page.heading {
                    navigation.bookmarks.append(Bookmark(title: heading.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                                          page: source))
                }
                let located = page.entries.flatMap(\.references).compactMap { ref -> (spans: [PrintedNavigation.SourceSpan], target: Int)? in
                    // A printed range is one locator. Its click starts at the first folio.
                    guard let target = ref.targets.first?.pageIndex, !ref.source.isEmpty else { return nil }
                    return (ref.source, scanIndices[target])
                }
                guard !located.isEmpty else { continue }
                let boxes: [CGRect?]
                do {
                    boxes = try locatorBoxes(source, located.flatMap(\.spans), lineToPage)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    navigation.unread.insert(source)
                    continue
                }
                var remaining = boxes[...]
                for locator in located {
                    let count = locator.spans.count
                    let rects = remaining.prefix(count).compactMap { $0 }
                    guard remaining.count >= count else {
                        navigation.unread.insert(source)
                        break
                    }
                    remaining.removeFirst(count)
                    guard rects.count == count else {
                        navigation.unread.insert(source)
                        continue
                    }
                    navigation.links.append(Link(source: source, rect: rects.reduce(.null) { $0.union($1) },
                                                 target: locator.target))
                }
            }
        }
        return navigation
    }
}
