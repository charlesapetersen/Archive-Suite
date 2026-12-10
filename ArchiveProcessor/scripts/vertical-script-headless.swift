import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

// W50.rc-proc-vertical-cjk-warning — the real VisionClient and VerticalScript on rendered pages: vertical Japanese and
// Chinese get the vertical message, horizontal Japanese and Chinese, an English page, a sideways English page and a
// blank page do not. The app-domain types below are the minimal shape VisionClient returns (as vision-ocr-headless).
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
struct VerticalScriptHeadlessDriver {
    static func main() async {
        var results: [String] = []
        func check(_ name: String, _ condition: Bool) { results.append("\(condition ? "PASS" : "FAIL"): \(name)") }
        func note(_ text: String) { results.append("NOTE: \(text)") }
        let fm = FileManager.default
        // VERTICAL_SCRIPT_KEEP names a folder that keeps the rendered pages, to look at them.
        let keep = ProcessInfo.processInfo.environment["VERTICAL_SCRIPT_KEEP"]
        let root = keep.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? fm.temporaryDirectory.appendingPathComponent("APVerticalScript-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { if keep == nil { try? fm.removeItem(at: root) } }

        // 1. The rule.
        typealias V = VerticalScript
        check("1 a short reading is checked, a longer one is not", V.needsCheck(keptCharacters: 0)
              && V.needsCheck(keptCharacters: V.checkAtOrBelow) && !V.needsCheck(keptCharacters: V.checkAtOrBelow + 1))
        check("1 long turned lines and short upright ones are vertical", V.looksVertical(upright: 1, turned: 6))
        check("1 too little text turned is not", !V.looksVertical(upright: 0, turned: V.minimumTurnedLines - 0.1))
        check("1 a turned page not far longer than upright is not",
              !V.looksVertical(upright: 4, turned: 4 * V.minimumRatio - 0.1))
        check("1 four quarter turns come back", [CGImagePropertyOrientation.up, .right, .down, .left, .upMirrored,
              .leftMirrored, .downMirrored, .rightMirrored].allSatisfy { o in
                  V.quarterTurn(V.quarterTurn(V.quarterTurn(V.quarterTurn(o)))) == o && V.quarterTurn(o) != o })
        check("1 the page's message gives the reason only; the advice names the readers and where to choose them",
              !V.message.contains("Sonnet") && V.advice.contains("Claude Sonnet 5.5") && V.advice.contains("Qwen3-VL 8B")
              && V.advice.contains("Settings › Processing › Reader") && V.failureHint.hasPrefix("Why failed: "))
        check("1 the summary counts files and carries the advice", V.summary(files: 1).hasPrefix("1 file looks like")
              && V.summary(files: 3).hasPrefix("3 files look like") && V.summary(files: 3).hasSuffix(V.advice))
        check("1 marks: the message or the flag", V.marks(OCRResult(text: nil, errorMessage: V.message))
              && V.marks(OCRResult(text: "明", readPoorly: ReadQualityFlag(visionConfidence: 0.9, verticalScript: true)))
              && !V.marks(OCRResult(text: nil, errorMessage: "Apple Vision found no text meeting the confidence threshold."))
              && !V.marks(OCRResult(text: "a", readPoorly: ReadQualityFlag(visionConfidence: 0.5))))
        let flag = ReadQualityFlag(visionConfidence: 0.99, verticalScript: true)
        check("1 a vertical flag is the most concerning", ReadQualityFlag.worst([ReadQualityFlag(visionConfidence: 0.1), flag]) == flag)
        let legacy = #"{"visionConfidence":0.5}"#
        check("1 a flag saved before decodes as not vertical",
              (try? JSONDecoder().decode(ReadQualityFlag.self, from: Data(legacy.utf8)))?.verticalScript == nil)

        // 2. The real Vision reader on rendered pages, with the shipped default settings and with Japanese named.
        let ja = "明治十年九月、内務省衛生局は虎列刺病の流行に就て各府県へ達を発し、予防の心得を広く人民に示すべしと命じたり。"
            + "病毒は飲食の不潔より伝はるもの多ければ、井戸の水を煮沸し、腐敗せる魚肉を食ふこと勿れ。"
        let zh = "光緒二十年夏，廣州疫氣大作，死者相枕藉。地方官設局施藥，延醫診治，然民間多信巫祝，不肯就醫。"
            + "紳士集議，以為宜清溝渠，禁售腐肉，並勸居民勤於灑掃，庶幾疫癘可息。"
        let en = "The committee met on the fourth of March to consider the report of the subcommittee on archives. "
            + "Members agreed that the papers should be catalogued before any were lent to the university library. "
        let pages: [(name: String, text: String, font: String, vertical: Bool, sideways: Bool, expectVertical: Bool)] = [
            ("vertical-japanese", ja, "HiraMinProN-W3", true, false, true),
            ("vertical-chinese", zh, "STSongti-TC-Regular", true, false, true),
            ("horizontal-japanese", ja, "HiraMinProN-W3", false, false, false),
            ("horizontal-chinese", zh, "STSongti-TC-Regular", false, false, false),
            ("english", en, "Times-Roman", false, false, false),
            ("sideways-english", en, "Times-Roman", false, true, false),
            // Stored a quarter turn off, a horizontal page has a vertical page's geometry; the turned read rules it out.
            ("sideways-horizontal-japanese", ja, "HiraMinProN-W3", false, true, false),
            ("blank", "", "Times-Roman", false, false, false),
        ]
        for page in pages {
            let url = root.appendingPathComponent("\(page.name).jpg")
            guard render(page.text, font: page.font, vertical: page.vertical, sideways: page.sideways, at: url) else {
                check("2 \(page.name) renders", false); continue
            }
            for languages in [["en-US"], ["ja-JP"]] {
                let settings = VisionOCRSettings(languages: languages, usesFastRecognition: false, minimumConfidence: 0,
                                                 customWords: [])
                let name = "\(page.name) (\(languages[0]))"
                do {
                    let result = try await VisionClient(settings: settings).ocr(imageURL: url)
                    let said = result.errorMessage == VerticalScript.message || result.readPoorly?.verticalScript == true
                    check("2 \(name) \(page.expectVertical ? "says it is vertical" : "is not called vertical")",
                          said == page.expectVertical)
                    if page.expectVertical, result.text != nil {
                        check("2 \(name) keeps the few characters Vision read and flags them",
                              result.errorMessage == nil && result.readPoorly?.verticalScript == true)
                    }
                    note("\(name): \((result.text ?? "").count) characters, \(result.errorCode ?? "no error")")
                } catch {
                    check("2 \(name) does not throw", false)
                }
            }
        }

        let passed = !results.contains { $0.hasPrefix("FAIL") }
        print((passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n"))
        exit(passed ? 0 : 1)
    }

    /// A 2400 x 3200 page of `text` repeated, set in vertical columns right to left or in horizontal lines, stored
    /// turned a quarter when `sideways` (with no orientation tag, as a scanner writes a page fed sideways).
    private static func render(_ text: String, font: String, vertical: Bool, sideways: Bool, at url: URL) -> Bool {
        let w = 2400, h = 3200
        let (cw, ch) = sideways ? (h, w) : (w, h)
        guard let context = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
        if sideways { context.translateBy(x: CGFloat(cw), y: 0); context.rotate(by: .pi / 2) }
        if !text.isEmpty {
            var attributes: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: CTFontCreateWithName(font as CFString, 44, nil),
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0.1, alpha: 1)]
            if vertical { attributes[kCTVerticalFormsAttributeName as NSAttributedString.Key] = true }
            // Print's leading: a gap of most of a character between lines or columns. Set solid, a page of CJK is a
            // grid that reads as rows and columns alike, which no printed page is.
            var leading: CGFloat = 80
            let style = withUnsafeBytes(of: &leading) { bytes in
                [CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size,
                                         value: bytes.baseAddress!)].withUnsafeBufferPointer {
                    CTParagraphStyleCreate($0.baseAddress, 1)
                }
            }
            attributes[kCTParagraphStyleAttributeName as NSAttributedString.Key] = style
            let string = NSAttributedString(string: String(repeating: text, count: 10), attributes: attributes)
            let setter = CTFramesetterCreateWithAttributedString(string)
            let frameAttributes: [CFString: Any] = vertical
                ? [kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue] : [:]
            let path = CGPath(rect: CGRect(x: 200, y: 250, width: w - 400, height: h - 500), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path,
                                                 frameAttributes as CFDictionary), context)
        }
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}
