// Replay shipped PrintedNoteLinks.find(in:) with VLM-detected markers injected onto accurate Vision pages.
// Usage: note_link_vlm_replay <pages_and_vlm_json> <out_json>
import CoreGraphics
import Foundation
import ProcessorCore

struct RectIn: Codable { let x: Double, y: Double, w: Double, h: Double }
struct LineIn: Codable { let text: String; let box: RectIn }
struct SiteIn: Codable { let label: String; let box: RectIn }
struct PageIn: Codable {
    let index: Int
    let lines: [LineIn]
    let markers: [SiteIn]
    let raised_labels: [SiteIn]
    let rules: [Double]
}
struct LinkOut: Codable {
    let source: Int
    let target: Int
    let marker_norm: RectIn
    let note_norm: RectIn
}
struct ReportOut: Codable {
    let page_count: Int
    let find_ms: Double
    let links: [LinkOut]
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
        let pagesIn = try JSONDecoder().decode([PageIn].self, from: raw)
        let pages: [PrintedNoteLinks.Page] = pagesIn.map { p in
            let lines = p.lines.map {
                PrintedNoteLinks.Line(text: $0.text, box: CGRect(x: $0.box.x, y: $0.box.y, width: $0.box.w, height: $0.box.h))
            }
            let markers: [PrintedNoteLinks.Site] = p.markers.compactMap { m in
                guard let lbl = PrintedNoteLinks.Label(m.label[...]) else { return nil }
                return PrintedNoteLinks.Site(label: lbl, box: CGRect(x: m.box.x, y: m.box.y, width: m.box.w, height: m.box.h))
            }
            let raised: [PrintedNoteLinks.Site] = p.raised_labels.compactMap { m in
                guard let lbl = PrintedNoteLinks.Label(m.label[...]) else { return nil }
                return PrintedNoteLinks.Site(label: lbl, box: CGRect(x: m.box.x, y: m.box.y, width: m.box.w, height: m.box.h))
            }
            return PrintedNoteLinks.Page(
                index: p.index,
                lines: lines,
                markers: markers,
                raisedLabels: raised,
                toPDF: .identity,
                rules: p.rules.map { CGFloat($0) }
            )
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        let found = PrintedNoteLinks.find(in: pages)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let out = ReportOut(
            page_count: pages.count,
            find_ms: (ms * 100).rounded() / 100,
            links: found.map { lk in
                LinkOut(
                    source: lk.source,
                    target: lk.target,
                    marker_norm: RectIn(x: Double(lk.marker.minX), y: Double(lk.marker.minY), w: Double(lk.marker.width), h: Double(lk.marker.height)),
                    note_norm: RectIn(x: Double(lk.note.minX), y: Double(lk.note.minY), w: Double(lk.note.width), h: Double(lk.note.height))
                )
            }
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        try enc.encode(out).write(to: URL(fileURLWithPath: args[2]))
    }
}
