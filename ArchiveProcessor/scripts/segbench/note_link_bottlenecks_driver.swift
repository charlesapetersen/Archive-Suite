// Diagnostic dump driver for W49.note-link-bottlenecks: dumps Vision accurate lines,
// fast-pass superscript candidates (with filter drop reasons), rules, and isSingleColumn
// for a PDF (either all pages or selected 0-based page indices).
// Usage: note_link_diag <pdf_path> <out_json_path> [page_idx ...]
import CoreGraphics
import Foundation
import Vision

struct RectD: Codable { let x, y, w, h: Double }
struct LineD: Codable { let text: String; let box: RectD }
struct CandD: Codable {
    let label: String
    let box: RectD
    let line_h: Double
    let accepted: Bool
    let drop_reason: String   // "ok", "margin", "height", "baseline", "prefix_short", "prefix_digit", "gap", "no_letter", "no_row", "leading"
}
struct PageDiag: Codable {
    let index: Int
    let is_single_column: Bool
    let lines: [LineD]
    let candidates: [CandD]
    let rules: [Double]
}

func readingBox(_ b: CGRect) -> CGRect { CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) }
func toRectD(_ r: CGRect) -> RectD { RectD(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)) }

func isSingleCol(_ lines: [(String, CGRect)]) -> Bool {
    var splitRows = 0
    for (i, line) in lines.enumerated() where line.1.width >= 0.18 {
        for next in lines.dropFirst(i + 1) {
            if next.1.minY > line.1.midY { break }
            let gap = max(line.1.minX - next.1.maxX, next.1.minX - line.1.maxX)
            if next.1.width >= 0.18, gap >= 0.035 {
                splitRows += 1
                if splitRows == 3 { return false }
                break
            }
        }
    }
    return true
}

func separatorRows(in image: CGImage) -> [Double] {
    let width = min(image.width, 1000)
    let height = max(1, min(1800, image.height * width / image.width))
    guard width >= 64, height >= 30,
          let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
          let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let stride = ctx.bytesPerRow
    var rows: [Double] = []
    for y in (height * 34 / 100)..<min(height - 3, height * 94 / 100) {
        var start = 0
        let row = data + y * stride
        for x in width / 20..<width * 19 / 20 {
            if row[x] < 155 { if start == 0 { start = x } }
            else if start != 0 {
                let len = x - start
                if len >= width * 6 / 100, len <= width * 85 / 100,
                   (start..<x).filter({ row[$0 - 3 * stride] > 205 && row[$0 + 3 * stride] > 205 }).count * 4 >= len * 3 {
                    let ratio = Double(y) / Double(height)
                    if rows.last.map({ ratio - $0 > 0.006 }) ?? true { rows.append(ratio) }
                    break
                }
                start = 0
            }
        }
    }
    return rows
}

func parseLabel(_ text: Substring) -> String? {
    let s = String(text).precomposedStringWithCompatibilityMapping
    if let n = Int(s), (1...999).contains(n), String(n) == s { return s }
    if ["*", "†", "‡", "§"].contains(s) { return s }
    return nil
}

@main
struct DiagMain {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else { exit(2) }
        let pdfURL = URL(fileURLWithPath: args[1])
        let outURL = URL(fileURLWithPath: args[2])
        guard let doc = CGPDFDocument(pdfURL as CFURL) else { exit(1) }
        let n = doc.numberOfPages
        let indices: [Int] = args.count > 3 ? args.dropFirst(3).compactMap(Int.init) : Array(0..<n)
        var out: [PageDiag] = []

        for idx in indices where idx >= 0 && idx < n {
            autoreleasepool {
                guard let page = doc.page(at: idx + 1) else { return }
                let crop = page.getBoxRect(.cropBox)
                let turned = page.rotationAngle % 180 != 0
                let size = turned ? CGSize(width: crop.height, height: crop.width) : crop.size
                guard size.width > 0, size.height > 0 else { return }
                let scale = min(300.0 / 72.0, 3600 / max(size.width, size.height))
                let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
                let inPts = page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
                let draw = inPts.concatenating(CGAffineTransform(scaleX: CGFloat(w) / size.width, y: CGFloat(h) / size.height))
                guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.concatenate(draw); ctx.clip(to: crop); ctx.drawPDFPage(page)
                guard let img = ctx.makeImage() else { return }

                func obs(_ lvl: VNRequestTextRecognitionLevel) -> [VNRecognizedTextObservation] {
                    let req = VNRecognizeTextRequest()
                    req.revision = VNRecognizeTextRequestRevision3
                    req.recognitionLevel = lvl
                    req.automaticallyDetectsLanguage = true
                    req.usesLanguageCorrection = false
                    try? VNImageRequestHandler(cgImage: img).perform([req])
                    return req.results ?? []
                }

                let lines: [(String, CGRect)] = obs(.accurate).compactMap { o in
                    guard let s = o.topCandidates(1).first?.string else { return nil }
                    let b = readingBox(o.boundingBox)
                    return b.width > 0 && b.height > 0 ? (s, b) : nil
                }.sorted { $0.1.minY != $1.1.minY ? $0.1.minY < $1.1.minY : $0.1.minX < $1.1.minX }

                var cands: [CandD] = []
                for o in obs(.fast) {
                    guard let cand = o.topCandidates(1).first, o.confidence >= 0.2,
                          o.topRight.x > o.topLeft.x,
                          abs(o.topRight.y - o.topLeft.y) < o.boundingBox.height * 0.5 else { continue }
                    let text = cand.string
                    let line = readingBox(o.boundingBox)
                    for m in text.matches(of: #/[0-9¹²³⁴⁵⁶⁷⁸⁹⁰]+|[*†‡§]/#) {
                        let following = text[m.range.upperBound...].first
                        guard let label = parseLabel(m.output), following?.isLetter != true, following?.isNumber != true,
                              let hit = try? cand.boundingBox(for: m.range)?.boundingBox else { continue }
                        let box = readingBox(hit)
                        guard box.width > 0, box.height > 0 else { continue }
                        let prefix = text[..<m.range.lowerBound]
                        var reason = "ok"
                        if !(line.minY > 0.045 && line.maxY < 0.96) { reason = "margin" }
                        else if box.height > 0.65 * line.height { reason = "height" }
                        else if box.maxY > line.minY + 0.65 * line.height { reason = "baseline" }
                        else if prefix.isEmpty { reason = "leading" }
                        else if let nb = prefix.lastIndex(where: { !$0.isWhitespace }) {
                            if prefix[nb].isNumber { reason = "prefix_digit" }
                            else if prefix[nb].isLetter && prefix[...nb].reversed().prefix(while: \.isLetter).count < 4 { reason = "prefix_short" }
                            else if !prefix.contains(where: \.isLetter) { reason = "no_letter" }
                            else if let host = try? cand.boundingBox(for: nb..<text.index(after: nb))?.boundingBox,
                                    hit.minX - host.maxX >= hit.width * 1.5 { reason = "gap" }
                            else if lines.firstIndex(where: { $0.1.insetBy(dx: -0.01, dy: -0.005).contains(CGPoint(x: box.midX, y: box.midY)) }) == nil {
                                reason = "no_row"
                            }
                        } else { reason = "no_letter" }
                        cands.append(CandD(label: label, box: toRectD(box), line_h: Double(line.height), accepted: reason == "ok", drop_reason: reason))
                    }
                }
                let rules = separatorRows(in: img)
                out.append(PageDiag(index: idx, is_single_column: isSingleCol(lines),
                                    lines: lines.map { LineD(text: $0.0, box: toRectD($0.1)) },
                                    candidates: cands, rules: rules))
            }
        }
        let enc = JSONEncoder()
        try enc.encode(out).write(to: outURL)
        print("DIAG DONE pages=\(out.count)")
    }
}
