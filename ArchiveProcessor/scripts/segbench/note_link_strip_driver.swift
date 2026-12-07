// Headless benchmark for crop OCR. The caller chooses bands without reference boxes.
import CoreGraphics
import Foundation
import ImageIO
import ProcessorCore
import UniformTypeIdentifiers

struct StripRequest: Decodable {
    let id: Int
    let page: Int
    let box: RectIn
    let image: Bool
    let ocr: Bool?
}

struct CapturedPage: Encodable {
    let index: Int
    let lines: [LineIn]
    let markers: [SiteIn]
    let raised_labels: [SiteIn]
    let rules: [CGFloat]
    let transform: [CGFloat]
}

struct StripResult: Encodable {
    let id: Int
    let page: Int
    let bounds: RectIn
    let width: Int
    let height: Int
    let scan_width: Int
    let scan_height: Int
    let lines: [LineIn]
    let markers: [SiteIn]
    let elapsed_ms: Double
    let transform: [CGFloat]
}

@main
struct NoteLinkStripDriver {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 5, let pdf = CGPDFDocument(URL(fileURLWithPath: args[2]) as CFURL) else {
            fputs("Usage: note_link_strip capture|capture-pages|crop <pdf> <request-json-or-dash> <output-json>\n", stderr)
            exit(2)
        }
        let output = URL(fileURLWithPath: args[4])
        switch args[1] {
        case "capture":
            try capturePages(Array(0..<pdf.numberOfPages), pdf: pdf, output: output)
        case "capture-pages":
            let indices = try JSONDecoder().decode([Int].self,
                from: Data(contentsOf: URL(fileURLWithPath: args[3])))
            try capturePages(indices, pdf: pdf, output: output)
        case "crop":
            let jobs = try JSONDecoder().decode([StripRequest].self,
                from: Data(contentsOf: URL(fileURLWithPath: args[3])))
            let results = try jobs.map { job in
                try autoreleasepool { try strip(job, pdf: pdf, output: output) }
            }
            try JSONEncoder().encode(results).write(to: output, options: .atomic)
        default:
            exit(2)
        }
    }

    static func capturePages(_ indices: [Int], pdf: CGPDFDocument, output: URL) throws {
        var pages: [CapturedPage] = []
        var unread: [Int] = []
        for index in indices {
            try autoreleasepool {
                guard index >= 0, index < pdf.numberOfPages, let page = pdf.page(at: index + 1) else {
                    unread.append(index)
                    return
                }
                // A recognition error should fail the measurement. An absent page keeps
                // the matcher's ordinary unread guard.
                guard let evidence = try PrintedNoteLinks.read(page, index: index) else {
                    unread.append(index)
                    return
                }
                let t = evidence.toPDF
                pages.append(CapturedPage(index: index, lines: evidence.lines.map(line),
                                          markers: evidence.markers.map(site),
                                          raised_labels: evidence.raisedLabels.map(site),
                                          rules: evidence.rules, transform: [t.a, t.b, t.c, t.d, t.tx, t.ty]))
            }
        }
        let data = try JSONEncoder().encode(pages)
        let object = try JSONSerialization.jsonObject(with: data)
        try JSONSerialization.data(withJSONObject: ["pages": object, "unread": unread])
            .write(to: output, options: .atomic)
    }

    static func strip(_ job: StripRequest, pdf: CGPDFDocument, output: URL) throws -> StripResult {
        let start = CFAbsoluteTimeGetCurrent()
        guard let page = pdf.page(at: job.page + 1) else { throw CocoaError(.coderInvalidValue) }
        let crop = page.getBoxRect(.cropBox)
        let turned = page.rotationAngle % 180 != 0
        let size = turned ? CGSize(width: crop.height, height: crop.width) : crop.size
        let scale = 300.0 / 72.0
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        let scan = CGRect(x: 0, y: 0, width: width, height: height)
        let requested = job.box.rect.applying(CGAffineTransform(scaleX: CGFloat(width), y: CGFloat(height)))
        let pixels = requested.integral.intersection(scan)
        guard width > 0, height > 0, !pixels.isEmpty,
              let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw CocoaError(.coderInvalidValue) }
        let inPoints = page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                rotate: 0, preserveAspectRatio: true)
        let draw = inPoints.concatenating(CGAffineTransform(scaleX: CGFloat(width) / size.width,
                                                            y: CGFloat(height) / size.height))
        let normalized = CGAffineTransform(a: CGFloat(width), b: 0, c: 0, d: -CGFloat(height), tx: 0, ty: CGFloat(height))
        let toPDF = normalized.concatenating(draw.inverted())
        let bounds = CGRect(origin: .zero, size: pixels.size)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.translateBy(x: -pixels.minX, y: pixels.maxY - CGFloat(height))
        context.concatenate(draw)
        context.clip(to: crop)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw CocoaError(.coderInvalidValue) }
        let lines: [LineIn]
        let markers: [SiteIn]
        if job.ocr ?? true {
            let read = try PrintedNoteLinks.read(image, index: job.page)
            lines = read.lines.map(line)
            markers = read.markers.map(site)
        } else {
            lines = []
            markers = []
        }
        if job.image {
            let url = output.deletingLastPathComponent().appendingPathComponent("strip-\(job.id).png")
            guard let png = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(png, image, nil)
            guard CGImageDestinationFinalize(png) else { throw CocoaError(.fileWriteUnknown) }
        }
        return StripResult(id: job.id, page: job.page, bounds: RectIn(pixels),
                           width: image.width, height: image.height, scan_width: width, scan_height: height,
                           lines: lines, markers: markers,
                           elapsed_ms: 1000 * (CFAbsoluteTimeGetCurrent() - start),
                           transform: [toPDF.a, toPDF.b, toPDF.c, toPDF.d, toPDF.tx, toPDF.ty])
    }

    static func line(_ line: PrintedNoteLinks.Line) -> LineIn { LineIn(text: line.text, box: RectIn(line.box)) }
    static func site(_ site: PrintedNoteLinks.Site) -> SiteIn { SiteIn(label: site.label.value, box: RectIn(site.box)) }
}
