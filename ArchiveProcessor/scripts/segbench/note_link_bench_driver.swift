// Standalone headless whole-book benchmark runner for PrintedNoteLinks (W49.proc-note-links-whole-books).
// Compiles directly against the shipped ProcessorCore/PrintedNoteLinks.swift and macOS/OCR/PrintedNoteLinks.swift.
// Usage: note_link_bench <pdf_path> <out_json_path>
import CoreGraphics
import Darwin
import Foundation
import ProcessorCore

struct RectJSON: Codable {
    let x: Double, y: Double, w: Double, h: Double
    init(_ r: CGRect) { x = Double(r.minX); y = Double(r.minY); w = Double(r.width); h = Double(r.height) }
}

struct SiteJSON: Codable {
    let label: String
    let box: RectJSON
}

struct PageJSON: Codable {
    let index: Int
    let read_ms: Double
    let line_count: Int
    let is_single_column: Bool
    let markers: [SiteJSON]
    let raised_labels: [SiteJSON]
    let rules_count: Int
}

struct LinkJSON: Codable {
    let source: Int
    let target: Int
    let marker_pdf: RectJSON
    let note_pdf: RectJSON
    let marker_norm: RectJSON
    let note_norm: RectJSON
}

struct ReportJSON: Codable {
    let page_count: Int
    let read_pages: Int
    let unread_pages: [Int]
    let total_read_ms: Double
    let find_ms: Double
    let total_ms: Double
    let peak_rss_mb: Double
    let pages: [PageJSON]
    let links: [LinkJSON]
}

func peakRSSMB() -> Double {
    var ru = rusage()
    getrusage(RUSAGE_SELF, &ru)
    // On macOS, ru_maxrss is in bytes.
    return Double(ru.ru_maxrss) / (1024.0 * 1024.0)
}

@main
struct NoteLinkBenchMain {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else {
            fputs("Usage: note_link_bench <pdf_path> <out_json_path>\n", stderr)
            exit(2)
        }
        let pdfURL = URL(fileURLWithPath: args[1])
        let outURL = URL(fileURLWithPath: args[2])
        guard let doc = CGPDFDocument(pdfURL as CFURL) else {
            fputs("Failed to open PDF: \(pdfURL.path)\n", stderr)
            exit(1)
        }
        let n = doc.numberOfPages
        let tStart = CFAbsoluteTimeGetCurrent()
        var pages: [PrintedNoteLinks.Page] = []
        var pageLogs: [PageJSON] = []
        var unread: [Int] = []
        var totalReadMs = 0.0

        for i in 0..<n {
            let t0 = CFAbsoluteTimeGetCurrent()
            autoreleasepool {
                if let cgPage = doc.page(at: i + 1), let p = try? PrintedNoteLinks.read(cgPage, index: i) {
                    let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                    totalReadMs += ms
                    pages.append(p)
                    pageLogs.append(PageJSON(
                        index: i,
                        read_ms: (ms * 100).rounded() / 100,
                        line_count: p.lines.count,
                        is_single_column: p.isSingleColumn,
                        markers: p.markers.map { SiteJSON(label: $0.label.value, box: RectJSON($0.box)) },
                        raised_labels: p.raisedLabels.map { SiteJSON(label: $0.label.value, box: RectJSON($0.box)) },
                        rules_count: p.rules.count
                    ))
                } else {
                    let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                    totalReadMs += ms
                    unread.append(i)
                }
            }
            if (i + 1) % 50 == 0 || i + 1 == n {
                fputs("  read \(i + 1)/\(n) pages (rss=\(String(format: "%.1f", peakRSSMB())) MB)\n", stderr)
            }
        }

        let tFind0 = CFAbsoluteTimeGetCurrent()
        let found = PrintedNoteLinks.find(in: pages, unread: Set(unread))
        let findMs = (CFAbsoluteTimeGetCurrent() - tFind0) * 1000.0
        let totalMs = (CFAbsoluteTimeGetCurrent() - tStart) * 1000.0

        let byIndex = Dictionary(uniqueKeysWithValues: pages.map { ($0.index, $0) })
        let linkLogs = found.map { lk -> LinkJSON in
            let sInv = byIndex[lk.source]?.toPDF.inverted() ?? .identity
            let tInv = byIndex[lk.target]?.toPDF.inverted() ?? .identity
            return LinkJSON(
                source: lk.source,
                target: lk.target,
                marker_pdf: RectJSON(lk.marker),
                note_pdf: RectJSON(lk.note),
                marker_norm: RectJSON(lk.marker.applying(sInv)),
                note_norm: RectJSON(lk.note.applying(tInv))
            )
        }

        let report = ReportJSON(
            page_count: n,
            read_pages: pages.count,
            unread_pages: unread,
            total_read_ms: (totalReadMs * 100).rounded() / 100,
            find_ms: (findMs * 100).rounded() / 100,
            total_ms: (totalMs * 100).rounded() / 100,
            peak_rss_mb: (peakRSSMB() * 10).rounded() / 10,
            pages: pageLogs,
            links: linkLogs
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(report).write(to: outURL)
        print("DONE pages=\(n) read=\(pages.count) links=\(found.count) total_ms=\(Int(totalMs)) peak_rss_mb=\(String(format: "%.1f", report.peak_rss_mb))")
    }
}
