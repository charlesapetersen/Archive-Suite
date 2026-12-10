import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

// W50.rc-proc-vertical-cjk-warning — the shipped VisionClient and VerticalScript on a list of real pages, to count the
// vertical-columns check's catches and false alarms (`segbench-results/vertical-script-check.md`). Reads a TSV of
// `set<TAB>image path`, writes one TSV row a page and setting to stdout:
// set, file, languages, kept characters, checked, upright, turned, verdict, error code, milliseconds, and, where the
// geometry fired, the turned read's non-space characters at confidence floors 0, 0.5 (the shipped cue) and 0.8 as
// `a/b/c`. The line lengths are recomputed for the report only when the page was checked. Pages are opened read-only.
// Arguments: list.tsv chunk-index chunk-count [blank-folder]. With a blank folder, chunk 0 first renders and reads
// four blank pages there (white, grained paper, a ruled border with a page number, a scanner's dark edge).
enum DocumentClassification: Sendable {}

struct OCRResult: Sendable {
    var text: String?
    var classification: DocumentClassification?
    var rotationDegrees: Int?
    var errorMessage: String?
    var errorCode: String?
    var readPoorly: ReadQualityFlag? = nil
    var visionLineConfidence: Double? = nil
}

enum OCRError: Error { case imageLoadFailed }

@main
struct VerticalScriptCheck {
    /// Japanese named as well as the shipped default, for the sets with Japanese or Chinese on them.
    static func settings(for set: String) -> [VisionOCRSettings] {
        let cjk = ["N7", "pub-omnidoc", "cjk"].contains { set.hasPrefix($0) }
        return [VisionOCRSettings.default]
            + (cjk ? [VisionOCRSettings(languages: ["ja-JP"], usesFastRecognition: false, minimumConfidence: 0,
                                        customWords: [])] : [])
    }

    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 4, let index = Int(args[2]), let count = Int(args[3]),
              let list = try? String(contentsOfFile: args[1], encoding: .utf8) else {
            FileHandle.standardError.write("usage: list.tsv chunk-index chunk-count [blank-folder]\n".data(using: .utf8)!)
            exit(2)
        }
        var jobs = list.split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }.enumerated().filter { $0.offset % count == index }.map(\.element)
        if index == 0, args.count > 4 { jobs = renderBlanks(in: URL(fileURLWithPath: args[4])) + jobs }
        for (set, path) in jobs {
            let url = URL(fileURLWithPath: path)
            for settings in settings(for: set) {
                let start = Date()
                var fields: [String]
                do {
                    let result = try await VisionClient(settings: settings).ocr(imageURL: url)
                    let kept = (result.text ?? "").filter { !$0.isWhitespace }.count
                    let vertical = result.errorMessage == VerticalScript.message || result.readPoorly?.verticalScript == true
                    var upright = "", turned = "", turnedCharacters = ""
                    if VerticalScript.needsCheck(keptCharacters: kept), let image = load(url) {
                        let up = VerticalScript.lineLength(image.0, orientation: image.1, turned: false)
                        let side = VerticalScript.lineLength(image.0, orientation: image.1, turned: true)
                        upright = up.map { String(format: "%.2f", $0) } ?? "nil"
                        turned = side.map { String(format: "%.2f", $0) } ?? "nil"
                        // The turned read that rules out a page stored sideways, recorded where the geometry fired.
                        if let up, let side, VerticalScript.looksVertical(upright: up, turned: side) {
                            // All lines, then only those Vision is at least half and at least 0.8 sure of.
                            turnedCharacters = [0, 0.5, 0.8].map { floor -> String in
                                VerticalScript.characters(image.0, orientation: VerticalScript.quarterTurn(image.1),
                                                          languages: settings.languages, confidentAtLeast: floor)
                                    .map(String.init) ?? "nil"
                            }.joined(separator: "/")
                        }
                    }
                    fields = ["\(kept)", VerticalScript.needsCheck(keptCharacters: kept) ? "1" : "0", upright, turned,
                              vertical ? "vertical" : "-", result.errorCode ?? "", turnedCharacters]
                } catch {
                    fields = ["", "", "", "", "error", "\(error)", ""]
                }
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                // Columns: set, file, languages, kept, checked, upright, turned, verdict, code, ms, turned characters.
                let turnedCharacters = fields.removeLast()
                print(([set, url.lastPathComponent, settings.languages.joined(separator: ",")] + fields
                       + ["\(ms)", turnedCharacters]).joined(separator: "\t"))
                fflush(stdout)
            }
        }
    }

    static func load(_ url: URL) -> (CGImage, CGImagePropertyOrientation)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let raw = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation]
        let orientation = ((raw as? NSNumber)?.uint32Value).flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        return (image, orientation)
    }

    /// Four 2400 x 3200 pages with no text.
    static func renderBlanks(in folder: URL) -> [(String, String)] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var generator = SystemRandomNumberGenerator()
        return ["white", "grain", "ruled", "edge"].compactMap { kind in
            let w = 2400, h = 3200
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(red: kind == "white" ? 1 : 0.93, green: kind == "white" ? 1 : 0.9,
                                         blue: kind == "white" ? 1 : 0.82, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            switch kind {
            case "grain":
                for _ in 0..<60_000 {
                    let g = CGFloat.random(in: 0.55...0.85, using: &generator)
                    context.setFillColor(CGColor(gray: g, alpha: 0.5))
                    context.fill(CGRect(x: Int.random(in: 0..<w, using: &generator), y: Int.random(in: 0..<h, using: &generator),
                                        width: 3, height: 3))
                }
            case "ruled":
                context.setStrokeColor(CGColor(gray: 0.2, alpha: 1)); context.setLineWidth(6)
                context.stroke(CGRect(x: 180, y: 220, width: w - 360, height: h - 440))
                context.setLineWidth(2); context.stroke(CGRect(x: 200, y: 240, width: w - 400, height: h - 480))
                let number = NSAttributedString(string: "八", attributes: [
                    kCTFontAttributeName as NSAttributedString.Key: CTFontCreateWithName("HiraMinProN-W3" as CFString, 40, nil)])
                context.textPosition = CGPoint(x: 120, y: h / 2)
                CTLineDraw(CTLineCreateWithAttributedString(number), context)
            case "edge":
                context.setFillColor(CGColor(gray: 0.08, alpha: 1))
                context.fill(CGRect(x: w - 220, y: 0, width: 220, height: h))
                context.fill(CGRect(x: 0, y: 0, width: w, height: 90))
            default: break
            }
            let url = folder.appendingPathComponent("blank-\(kind).jpg")
            guard let image = context.makeImage(),
                  let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            return CGImageDestinationFinalize(destination) ? ("blank", url.path) : nil
        }
    }
}
