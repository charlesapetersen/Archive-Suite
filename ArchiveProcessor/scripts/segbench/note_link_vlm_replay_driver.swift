// Replay shipped PrintedNoteLinks.find(in:) on cached whole-book evidence.
// Usage: note_link_vlm_replay <pages_and_vlm_json> <out_json>
import CoreGraphics
import Foundation
import ProcessorCore

struct PageIn: Codable {
    let index: Int
    let lines: [LineIn]
    let markers: [SiteIn]
    let raised_labels: [SiteIn]
    let rules: [Double]
    let transform: [Double]?
}
struct BookIn: Codable {
    let pages: [PageIn]
    let unread: Set<Int>
}
struct LinkOut: Codable {
    let source: Int
    let target: Int
    let marker_norm: RectIn?
    let note_norm: RectIn?
    let marker_pdf: RectIn?
    let note_pdf: RectIn?

    init(_ link: PrintedNoteLinks.Link, normalized: Bool) {
        source = link.source
        target = link.target
        marker_norm = normalized ? RectIn(link.marker) : nil
        note_norm = normalized ? RectIn(link.note) : nil
        marker_pdf = normalized ? nil : RectIn(link.marker)
        note_pdf = normalized ? nil : RectIn(link.note)
    }
}
struct ReportOut: Codable {
    let page_count: Int
    let find_ms: Double
    let coordinate_space: String
    let links: [LinkOut]
    /// Page index -> note labels its parsed definitions leave unlinked (W52 target-gated routing).
    let unlinked_targets: [String: [String]]
    let unlinked_endnote_targets: [String: [String]]
    let backmatter_opener_page: Int?
    let backmatter_mapped_definitions: Int
}

@main
struct NoteLinkVLMReplay {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else {
            fputs("Usage: note_link_vlm_replay <in_json> <out_json>\n", stderr)
            exit(2)
        }
        let raw = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        let decoder = JSONDecoder()
        let legacy = try? decoder.decode([PageIn].self, from: raw)
        let book = try legacy.map { BookIn(pages: $0, unread: []) } ?? decoder.decode(BookIn.self, from: raw)
        let pages: [PrintedNoteLinks.Page] = try book.pages.map { p in
            let transform: CGAffineTransform
            if legacy != nil {
                transform = .identity
            } else if let t = p.transform {
                guard t.count == 6 else { throw CocoaError(.coderInvalidValue) }
                transform = CGAffineTransform(a: t[0], b: t[1], c: t[2], d: t[3], tx: t[4], ty: t[5])
                guard t[0] * t[3] != t[1] * t[2] else { throw CocoaError(.coderInvalidValue) }
            } else {
                throw CocoaError(.coderInvalidValue)
            }
            let lines = p.lines.map {
                PrintedNoteLinks.Line(text: $0.text, box: $0.box.rect)
            }
            let markers: [PrintedNoteLinks.Site] = p.markers.compactMap { m in
                guard let lbl = PrintedNoteLinks.Label(m.label[...]) else { return nil }
                return PrintedNoteLinks.Site(label: lbl, box: m.box.rect)
            }
            let raised: [PrintedNoteLinks.Site] = p.raised_labels.compactMap { m in
                guard let lbl = PrintedNoteLinks.Label(m.label[...]) else { return nil }
                return PrintedNoteLinks.Site(label: lbl, box: m.box.rect)
            }
            return PrintedNoteLinks.Page(
                index: p.index,
                lines: lines,
                markers: markers,
                raisedLabels: raised,
                toPDF: transform,
                rules: p.rules.map { CGFloat($0) }
            )
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        guard Set(pages.map(\.index)).count == pages.count else { throw CocoaError(.coderInvalidValue) }
        let found = PrintedNoteLinks.find(in: pages, unread: book.unread)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let backmatter = PrintedNoteLinks.backmatterRouting(in: pages, unread: book.unread)
        let out = ReportOut(
            page_count: pages.count,
            find_ms: (ms * 100).rounded() / 100,
            coordinate_space: legacy == nil ? "pdf_points" : "scan_normalized",
            links: found.map { LinkOut($0, normalized: legacy != nil) },
            unlinked_targets: Dictionary(uniqueKeysWithValues: PrintedNoteLinks.unlinkedTargets(in: pages, unread: book.unread)
                .map { (String($0.key), $0.value.map(\.value).sorted()) }),
            unlinked_endnote_targets: Dictionary(uniqueKeysWithValues: backmatter.unlinkedTargets
                .map { (String($0.key), $0.value.map(\.value).sorted()) }),
            backmatter_opener_page: backmatter.startsAtPage,
            backmatter_mapped_definitions: backmatter.mappedDefinitions
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        try enc.encode(out).write(to: URL(fileURLWithPath: args[2]))
    }
}
