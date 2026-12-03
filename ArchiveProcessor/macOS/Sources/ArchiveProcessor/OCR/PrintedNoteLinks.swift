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
    /// Fast Vision locates individual superscript characters. Capped at 220 DPI / 2,600 px to halve peak bitmap RAM.
    static func read(_ page: CGPDFPage, index: Int, cachedLines: [Line]? = nil) throws -> Page? {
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
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return nil
        }
        context.saveGState()
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bitmap)
        context.restoreGState()
        context.concatenate(draw)
        context.clip(to: crop)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        let normalized = CGAffineTransform(a: CGFloat(width), b: 0, c: 0, d: -CGFloat(height), tx: 0, ty: CGFloat(height))
        return try read(image, index: index, toPDF: normalized.concatenating(draw.inverted()), cachedLines: cachedLines)
    }

    static func read(_ image: CGImage, index: Int, toPDF: CGAffineTransform = .identity,
                     cachedLines: [Line]? = nil) throws -> Page {
        func observations(_ mode: VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation] {
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.revision = VNRecognizeTextRequestRevision3
            request.recognitionLevel = mode
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results ?? []
        }

        let lines: [Line]
        if let cachedLines, !cachedLines.isEmpty {
            lines = cachedLines
        } else {
            lines = try observations(.accurate).compactMap { observation -> Line? in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                let box = readingBox(observation.boundingBox)
                guard box.width > 0, box.height > 0 else { return nil }
                return Line(text: text, box: box)
            }.sorted { precedes($0.box, $1.box) }
        }
        guard !lines.isEmpty else { return Page(index: index, lines: [], markers: [], raisedLabels: [], toPDF: toPDF) }

        var body: [Site] = []
        var leading: [Site] = []
        for observation in try observations(.fast) {
            guard let candidate = observation.topCandidates(1).first,
                  observation.confidence >= 0.2,
                  observation.topRight.x > observation.topLeft.x,
                  abs(observation.topRight.y - observation.topLeft.y) < observation.boundingBox.height * 0.5 else { continue }
            let text = candidate.string
            let line = readingBox(observation.boundingBox)
            guard line.minY > 0.045, line.maxY < 0.96 else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            // W49.proc-footnote-links-recovery: Vision .fast often isolates tiny superscripts into their
            // own mini-observation (h/obs == 1.0, empty prefix). Compare against the enclosing accurate line.
            if let soloLabel = Label(trimmed[...]) {
                // Guard against Vision .fast misreading opening/closing double quotes (") as "11".
                let minConf: Float = trimmed == "11" ? 0.50 : 0.30
                let soloBox = line
                if observation.confidence >= minConf,
                   let hostLine = lines.first(where: { acc in
                       soloBox.midX >= acc.box.minX - 0.015 &&
                       soloBox.midX <= acc.box.maxX + 0.045 &&
                       soloBox.minY >= acc.box.minY - 0.5 * acc.box.height &&
                       soloBox.maxY <= acc.box.minY + 0.72 * acc.box.height &&
                       soloBox.height <= 0.62 * acc.box.height
                   }) {
                    if soloBox.minX <= hostLine.box.minX + 0.025 {
                        leading.append(Site(label: soloLabel, box: soloBox))
                    } else if hostLine.text.contains(where: \.isLetter) {
                        body.append(Site(label: soloLabel, box: soloBox))
                    }
                    continue
                }
            }
            // A digit must terminate a token. Splitting a mangled word like "an2lysis" can create
            // a convincing small box over an ordinary letter, particularly in deteriorated scans.
            for match in text.matches(of: #/[0-9¹²³⁴⁵⁶⁷⁸⁹⁰]+|[*†‡§]/#) {
                let following = text[match.range.upperBound...].first
                guard let label = Label(match.output), following?.isLetter != true, following?.isNumber != true,
                      let hit = try? candidate.boundingBox(for: match.range)?.boundingBox else { continue }
                let box = readingBox(hit)
                let isUnicodeSuper = match.output.allSatisfy { "¹²³⁴⁵⁶⁷⁸⁹⁰".contains($0) }
                let isSymbol = label.number == nil
                let maxHeightRatio: CGFloat = (isUnicodeSuper || isSymbol) ? 0.82 : 0.68
                let maxBottomRatio: CGFloat = (isUnicodeSuper || isSymbol) ? 0.80 : 0.68
                guard box.width > 0, box.height > 0,
                      box.height <= maxHeightRatio * line.height,
                      box.maxY <= line.minY + maxBottomRatio * line.height else { continue }
                let prefix = text[..<match.range.lowerBound]
                if prefix.isEmpty {
                    if following?.isWhitespace == true || following == "." || following == ")" {
                        leading.append(Site(label: label, box: box))
                    }
                } else if let neighbor = prefix.lastIndex(where: { !$0.isWhitespace }) {
                    let prevChar = prefix[neighbor]
                    // W49.proc-footnote-links-recovery: allow short host words (>= 2 letters) and post-number
                    // superscripts (e.g. "1914⁶") when clearly raised above the baseline.
                    let letterRun = prevChar.isLetter ? prefix[...neighbor].reversed().prefix(while: \.isLetter).count : 0
                    let strictlyRaised = isUnicodeSuper || isSymbol ||
                        (box.height <= 0.65 * line.height && box.maxY <= line.minY + 0.65 * line.height)
                    let hostOK: Bool
                    if prevChar.isNumber {
                        hostOK = strictlyRaised
                    } else if prevChar.isLetter {
                        hostOK = letterRun >= 2
                    } else {
                        hostOK = prefix.contains(where: \.isLetter) || isUnicodeSuper || isSymbol
                    }
                    guard hostOK,
                          let host = try? candidate.boundingBox(for: neighbor..<text.index(after: neighbor))?.boundingBox,
                          hit.minX - host.maxX < max(hit.width * 1.6, 0.006) else { continue }
                    body.append(Site(label: label, box: box))
                }
            }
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
