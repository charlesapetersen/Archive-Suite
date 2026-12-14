import CoreGraphics
import Foundation
import ProcessorCore
import Vision
import VisionOCRKit

extension PrintedNoteLinks {
    /// Converts already-read `TextLayer.Lines` (normalized, top-left origin) into `PrintedNoteLinks.Line`s so
    /// note-linking reuses the accurate Vision pass from searchable-PDF construction (W49.note-link-processing-cost).
    static func lines(from vision: TextLayer.Lines) -> [Line] {
        vision.lines.compactMap { pl -> Line? in
            guard pl.box.width > 0, pl.box.height > 0, !pl.text.isEmpty else { return nil }
            return Line(text: pl.text, box: pl.box)
        }.sorted { precedes($0.box, $1.box) }
    }

    /// Accurate Vision reads headings and note text (skipped when `cachedLines` is reused from OCR/TextLayer).
    /// Fast Vision locates individual superscript characters. Capped at 280 DPI / 3,200 px.
    static func read(_ page: CGPDFPage, index: Int, cachedLines: [Line]? = nil, findNotes: Bool = true,
                     recognize: ((CGImage, VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation])? = nil) throws -> Page? {
        if !findNotes, let cachedLines, !cachedLines.isEmpty {
            guard let geometry = geometry(of: page) else { return nil }
            return Page(index: index, lines: cachedLines, markers: [], raisedLabels: [], toPDF: geometry.toPDF)
        }
        guard let rendered = raster(page) else { return nil }
        return try read(rendered.image, index: index, toPDF: rendered.toPDF, cachedLines: cachedLines, findNotes: findNotes,
                        recognize: recognize)
    }

    private struct ScanGeometry {
        let crop: CGRect
        let bitmap: CGRect
        let draw: CGAffineTransform
        let toPDF: CGAffineTransform
    }

    private static func geometry(of page: CGPDFPage) -> ScanGeometry? {
        let crop = page.getBoxRect(.cropBox)
        let turned = page.rotationAngle % 180 != 0
        let size = turned ? CGSize(width: crop.height, height: crop.width) : crop.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let scale = min(280.0 / 72.0, 3200 / max(size.width, size.height))
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        let bitmap = CGRect(x: 0, y: 0, width: width, height: height)
        // Quartz centers a smaller page without enlarging it. Orient the crop in PDF points
        // first, then scale explicitly so Vision sees the scan at the planned density.
        let inPoints = page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                rotate: 0, preserveAspectRatio: true)
        let draw = inPoints.concatenating(CGAffineTransform(scaleX: CGFloat(width) / size.width,
                                                            y: CGFloat(height) / size.height))
        let normalized = CGAffineTransform(a: CGFloat(width), b: 0, c: 0, d: -CGFloat(height), tx: 0, ty: CGFloat(height))
        return ScanGeometry(crop: crop, bitmap: bitmap, draw: draw, toPDF: normalized.concatenating(draw.inverted()))
    }

    private static func raster(_ page: CGPDFPage) -> (image: CGImage, toPDF: CGAffineTransform)? {
        guard let geometry = geometry(of: page),
              let context = CGContext(data: nil, width: Int(geometry.bitmap.width), height: Int(geometry.bitmap.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return nil
        }
        context.saveGState()
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(geometry.bitmap)
        context.restoreGState()
        context.concatenate(geometry.draw)
        context.clip(to: geometry.crop)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return (image, geometry.toPDF)
    }

    static func observations(_ image: CGImage, mode: VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = mode
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    private static func accurateOrFastObservations(
        _ image: CGImage,
        recognize: (CGImage, VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation] = observations
    ) throws -> [VNRecognizedTextObservation] {
        do {
            return try recognize(image, .accurate)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // S-290: environments where .accurate Vision fails (e.g., VMs without a Neural Engine or
            // transient e5rt failures) can still read printed lines with .fast Vision rather than
            // emitting a spurious "PDF page 1 could not be read" warning on healthy single-page scans.
            try Task.checkCancellation()
            return try recognize(image, .fast)
        }
    }

    /// Re-read only detected index pages for substring geometry. Use a matching Vision line near
    /// the original box, including when cached OCR came from the image before PDF assembly.
    static func locatorBoxes(on page: CGPDFPage, for spans: [PrintedNavigation.SourceSpan],
                             lineToPage: CGAffineTransform) throws -> [CGRect?] {
        guard let rendered = raster(page) else { return spans.map { _ in nil } }
        let lines = try accurateOrFastObservations(rendered.image).compactMap { observation in
            observation.topCandidates(1).first.map { (text: $0, box: readingBox(observation.boundingBox)) }
        }
        let byText = Dictionary(grouping: lines, by: { $0.text.string })
        return spans.map { span in
            let box = span.line.box.applying(lineToPage)
            let matches = byText[span.line.text, default: []].filter { candidate in
                let overlap = candidate.box.intersection(box)
                return !overlap.isNull && overlap.width >= box.width * 0.6 && overlap.height >= box.height * 0.6
            }
            guard matches.count == 1, let candidate = matches.first?.text,
                  let range = Range(span.utf16Range, in: candidate.string),
                  let hit = try? candidate.boundingBox(for: range)?.boundingBox else { return nil }
            return readingBox(hit).applying(rendered.toPDF)
        }
    }

    static func read(_ image: CGImage, index: Int, toPDF: CGAffineTransform = .identity,
                     cachedLines: [Line]? = nil, findNotes: Bool = true,
                     recognize: ((CGImage, VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation])? = nil) throws -> Page {
        let recognize = recognize ?? observations
        let lines: [Line]
        if let cachedLines, !cachedLines.isEmpty {
            lines = cachedLines
        } else {
            lines = try accurateOrFastObservations(image, recognize: recognize).compactMap { observation -> Line? in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                let box = readingBox(observation.boundingBox)
                guard box.width > 0, box.height > 0 else { return nil }
                return Line(text: text, box: box)
            }.sorted { precedes($0.box, $1.box) }
        }
        guard findNotes, !lines.isEmpty else { return Page(index: index, lines: lines, markers: [], raisedLabels: [], toPDF: toPDF) }

        var body: [Site] = []
        var leading: [Site] = []
        for observation in try recognize(image, .fast) {
            guard let candidate = observation.topCandidates(1).first,
                  observation.topRight.x > observation.topLeft.x,
                  abs(observation.topRight.y - observation.topLeft.y) < observation.boundingBox.height * 0.5 else { continue }
            let sites = raisedSites(text: candidate.string, box: readingBox(observation.boundingBox),
                                    confidence: observation.confidence, lines: lines) { range in
                guard let hit = try? candidate.boundingBox(for: range)?.boundingBox else { return nil }
                return readingBox(hit)
            }
            body += sites.body
            leading += sites.leading
        }
        // Group by the accurate line before sorting horizontally: a second marker on the same
        // printed line can sit a few pixels higher even when it comes later in reading order.
        func row(_ site: Site) -> Int {
            lines.firstIndex { $0.box.insetBy(dx: -0.045, dy: -max(0.006, $0.box.height * 0.5)).contains(
                CGPoint(x: site.box.midX, y: site.box.midY)) } ?? lines.count
        }
        let located = body.map { (site: $0, row: row($0)) }.filter { $0.row < lines.count }
        let markers = located.sorted { $0.row != $1.row ? $0.row < $1.row : $0.site.box.minX < $1.site.box.minX }.map(\.site)
        return Page(index: index, lines: lines, markers: markers, raisedLabels: leading, toPDF: toPDF,
                    rules: body.isEmpty ? [] : separatorRows(in: image))
    }

    /// A thin printed rule can be the only break when the preceding page's note continues
    /// beneath it. Require a long continuous stroke, with white space above and below.
    private static func separatorRows(in image: CGImage) -> [CGFloat] {
        let width = min(image.width, 1000)
        let height = max(1, min(1800, image.height * width / image.width))
        guard width >= 64, height >= 30,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        context.setFillColor(gray: 1, alpha: 1)
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.fill(rect)
        context.draw(image, in: rect)
        let stride = context.bytesPerRow
        var rows: [CGFloat] = []
        for y in (height * 25 / 100)..<min(height - 3, height * 94 / 100) {
            var start = 0
            let row = data + y * stride
            for x in width / 20..<width * 19 / 20 {
                if row[x] < 155 {
                    if start == 0 { start = x }
                } else if start != 0 {
                    let length = x - start
                    if length >= width * 6 / 100, length <= width * 85 / 100,
                       (start..<x).filter({ row[$0 - 3 * stride] > 205 && row[$0 + 3 * stride] > 205 }).count * 4 >= length * 3 {
                        let ratio = CGFloat(y) / CGFloat(height)
                        if rows.last.map({ ratio - $0 > 0.006 }) ?? true { rows.append(ratio) }
                        break
                    }
                    start = 0
                }
            }
        }
        return rows
    }

    private static func readingBox(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    private static func precedes(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minY != b.minY ? a.minY < b.minY : a.minX < b.minX
    }

    /// `unread` names the scan pages whose evidence is missing. An incomplete read links no endnotes,
    /// and the backmatter it can still see withholds the lower-page matches a complete read would refuse.
}
