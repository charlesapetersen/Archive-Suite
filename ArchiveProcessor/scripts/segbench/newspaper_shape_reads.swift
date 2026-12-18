// W46.p24-newspaper-shape-false-positives: the two Apple Vision reads the app can give a page the shape rule calls a
// newspaper. Built by newspaper_shape_reads.py with plain swiftc (no kit sources needed).
//
//   newspaper-shape-reads render <pdf> <page> <out.png>
//   newspaper-shape-reads read <list.tsv> <out-dir>
//
// render: PDFToImageConverter.renderPageImage's steps (visible page, ~2x clamped to a 2048 long edge, white ground,
// the rotation-aware thumbnail), written as PNG.
// read: list rows are "id<TAB>image<TAB>plan-dir" (plan-dir: NewspaperLayoutTestDriver.dumpPlans' copy of the exact
// images NewspaperPagePlan hands a reader, `images` in plan.json in reading order). For each page, VisionClient's
// default request (accurate, language correction, en-US, confidence floor 0, the stored EXIF orientation, Vision's
// own line order, lines joined by "\n") on the whole image, then on every plan image, joined by "\n\n" as
// NewspaperPageReader.combine joins them. Writes <out-dir>/<id>/whole.txt, regions.txt and reads.json (seconds).
// Reads images only.
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

func render(_ pdf: String, _ number: Int, _ out: String) -> Bool {
    // The document must outlive the page's drawing (a page whose document is gone draws nothing).
    guard let document = PDFDocument(url: URL(fileURLWithPath: pdf)), let page = document.page(at: number - 1) else { return false }
    defer { withExtendedLifetime(document) {} }
    let rect = page.bounds(for: .mediaBox)
    let quarter = abs(page.rotation) % 180 == 90
    let w = quarter ? rect.height : rect.width, h = quarter ? rect.width : rect.height
    guard w > 0, h > 0 else { return false }
    let scale = min(2.0, 2048 / max(w, h))
    let size = CGSize(width: max(1, Int(w * scale)), height: max(1, Int(h * scale)))
    guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
    ctx.setFillColor(CGColor.white)
    ctx.fill(CGRect(origin: .zero, size: size))
    guard let thumb = page.thumbnail(of: size, for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil)
    else { return false }
    ctx.draw(thumb, in: CGRect(origin: .zero, size: size))
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest)
}

func vision(_ url: URL) throws -> String {
    let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
        throw NSError(domain: "load", code: 1, userInfo: [NSLocalizedDescriptionKey: url.path])
    }
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    let raw = (props?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = ["en-US"]
    request.automaticallyDetectsLanguage = false
    try VNImageRequestHandler(cgImage: image, orientation: CGImagePropertyOrientation(rawValue: raw) ?? .up, options: [:])
        .perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
}

func read(_ list: String, _ out: String) -> Int32 {
    var failures: Int32 = 0
    let rows = ((try? String(contentsOfFile: list, encoding: .utf8)) ?? "").split(separator: "\n")
    for row in rows {
        let p = row.split(separator: "\t").map(String.init)
        guard p.count == 3 else { print("FAIL bad line \(row)"); failures += 1; continue }
        let dest = URL(fileURLWithPath: out).appendingPathComponent(p[0])
        do {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let planDir = URL(fileURLWithPath: p[2])
            let plan = try JSONSerialization.jsonObject(with: Data(contentsOf: planDir.appendingPathComponent("plan.json")))
                as? [String: Any] ?? [:]
            var t = Date()
            let whole = try vision(URL(fileURLWithPath: p[1]))
            let wholeSeconds = Date().timeIntervalSince(t)
            var record: [String: Any] = ["id": p[0], "whole_seconds": wholeSeconds]
            try whole.write(to: dest.appendingPathComponent("whole.txt"), atomically: true, encoding: .utf8)
            if let images = plan["images"] as? [String], !images.isEmpty {
                t = Date()
                let parts = try images.map { try vision(planDir.appendingPathComponent($0)) }
                record["regions_seconds"] = Date().timeIntervalSince(t)
                record["requests"] = images.count
                try parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
                    .write(to: dest.appendingPathComponent("regions.txt"), atomically: true, encoding: .utf8)
            }
            try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                .write(to: dest.appendingPathComponent("reads.json"))
            print("PASS \(p[0])")
        } catch {
            print("FAIL \(p[0]): \(error)"); failures += 1
        }
    }
    return failures == 0 ? 0 : 1
}

let args = CommandLine.arguments
if args.count == 5, args[1] == "render", let n = Int(args[3]) {
    exit(render(args[2], n, args[4]) ? 0 : 1)
} else if args.count == 4, args[1] == "read" {
    exit(read(args[2], args[3]))
}
FileHandle.standardError.write("usage: render <pdf> <page> <out.png> | read <list.tsv> <out-dir>\n".data(using: .utf8)!)
exit(2)
