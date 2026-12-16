import CryptoKit
import Foundation
import ImageIO
import VisionOCRKit

/// W47.wh-read-flag-readers (owner, 2026-11-19, call 15): the read-poorly flag for a reader other than Apple Vision.
/// After the reader's page, Apple Vision reads the same image (on this Mac, for nothing) and the two texts are
/// compared as the bench scores a reading against truth (`similarity`, the bench's NES). A page whose disagreement
/// reaches the reader's own cut is flagged. Each cut was fitted by `scripts/segbench/post_read_flag.py report`
/// (`app_readers` in `segbench-results/post-read-flag.json`) for at most 5% false alarms among that reader's readings
/// at 70 NES or above, on the sets named in `measuredOn`. The bench counts hits and false alarms on answered
/// readings and requires a held-out poor answer caught to recommend a cut.
///
/// The check skips failed or blank reader replies and failed Vision passes. A completed Vision pass with no text counts
/// as total disagreement, as in the fit. A newspaper page read in regions, and one read whole, each have their own
/// comparison and cut (below).
enum ReadQualityDisagreement {
    /// The route a page was read by, as far as a rule needs it.
    struct Route: Equatable, Sendable {
        var provider: LLMProvider
        var modelID: String
        /// Read through the user's OpenAI-compatible gateway (`GatewayConfig`), and whether that is a model on this Mac.
        var gateway = false
        var local = false
    }

    struct Rule: Equatable, Sendable {
        /// The reader's name in the run summary.
        let reader: String
        /// Flag when the disagreement is at or above this (midway between the fitted cut and the next lower
        /// disagreement seen, so the fitted pages flag exactly as they did in the fit).
        let flagAtOrAbove: Double
        /// What the cut was measured on, in the run summary's words.
        let measuredOn: String
        /// The bench reader it was fitted for (`post_read_flag.py`'s key).
        let benchReaderID: String
        /// Poor answers caught at the fitted cut on the benchmark pages.
        let measuredCatch: String
    }

    /// The enabled rule for a route, if any.
    static func rule(for route: Route) -> Rule? {
        guard route.provider != .appleVision else { return nil }
        let id = route.modelID.lowercased()
        if route.gateway {
            if !route.local { return id == LLMRotationDetector.gatewayModel ? gemini37Gateway : nil }
            if id.contains("thinking") { return nil }   // a reasoning variant is another reader
            if id.contains("lightonocr") { return lightOnOCR }
            if id.contains("qwen3.5-9b") || id.contains("qwen3.5:9b") { return qwenMac }
            if id.contains("qwen3-vl-8b") || id.contains("qwen3-vl:8b") { return qwenVL8Mac }
            return nil
        }
        // A measured model through OpenRouter on its maker's endpoint is the route the bench read it on.
        if route.provider == .openrouter,
           let maker = OpenRouterRoute.makerRoutes.first(where: { $0.model.id.lowercased() == id })?.maker {
            return direct[maker.provider]?[maker.id]
        }
        return direct[route.provider]?[id]
    }

    /// Select the route that wrote the retained text, even if the run's main reader has a different cut.
    private static func rule(for result: OCRResult, primary: Route?) -> Rule? {
        // Imported text was read elsewhere. An app reader used for classification supplies no cut.
        guard result.imported == nil else { return nil }
        if let second = result.secondReader {
            guard let provider = LLMProvider(rawValue: second.provider), let id = second.modelID else { return nil }
            return rule(for: Route(provider: provider, modelID: id))
        }
        return primary.flatMap { rule(for: $0) }
    }

    // MARK: The fitted rules (post-read-flag.json `app_readers`)

    // The Mac rules were measured on the 4- and 8-bit MLX builds. Other builds of the same model are
    // assumed to read alike. Gemini 3.7 Flash's cut was fitted on both plain and damaged photographs.
    static let lightOnOCR = Rule(reader: "LightOnOCR-3", flagAtOrAbove: 0.6481,
                                 measuredOn: "96 plain photographs, read on this Mac", benchReaderID: "lightonocr-3-4b-mlx8",
                                 measuredCatch: "caught 8 of 11 poor readings")
    static let qwenMac = Rule(reader: "Qwen3.5 9B", flagAtOrAbove: 0.6754,
                              measuredOn: "96 plain photographs, read on this Mac", benchReaderID: "qwen3.5-9b-mlx4",
                              measuredCatch: "caught 3 of 8 poor readings")
    static let qwenVL8Mac = Rule(reader: "Qwen3-VL 8B", flagAtOrAbove: 0.7013,
                                 measuredOn: "96 plain photographs, read on this Mac", benchReaderID: "qwen3-vl-8b-mlx4",
                                 measuredCatch: "caught 1 of 3 poor readings")
    static let gemini37Gateway = Rule(reader: "Gemini 3.7 Flash", flagAtOrAbove: 0.9764,
                                     measuredOn: "96 plain photographs and 480 damaged copies of 48 of them",
                                     benchReaderID: "gemini3.7-flash",
                                     measuredCatch: "caught 0 of 3 poor plain readings and 20 of 53 poor damaged readings")

    /// Direct routes measured on the 96 plain photographs. The bench read GPT-5.4 mini on OpenAI's
    /// OpenRouter endpoint. Owner calls 17 and 24 leave seven readers without a cut after zero measured catches.
    static let direct: [LLMProvider: [String: Rule]] = [
        .gemini: [
            "gemini-3.5-flash": plain("Gemini 3.5 Flash", 0.6847, "gemini3.5-flash", caught: 2, poor: 4),
            "gemini-3.1-flash-lite": plain("Gemini 3.1 Flash Lite", 0.6978, "gemini3.1-flash-lite", caught: 1, poor: 5),
        ],
        .openai: ["gpt-5.4-mini": plain("GPT-5.4 mini", 0.6721, "gpt5.4-mini", caught: 1, poor: 4)],
        .openrouter: [
            "qwen/qwen3-vl-235b-a22b-instruct": plain("Qwen3-VL 235B", 0.7106, "qwen3-vl-235b", caught: 2, poor: 5),
            "qwen/qwen3.5-9b": plain("Qwen3.5 9B", 0.6979, "qwen3.5-9b", caught: 1, poor: 5),
        ],
    ]

    private static func plain(_ reader: String, _ cut: Double, _ key: String, caught: Int, poor: Int) -> Rule {
        Rule(reader: reader, flagAtOrAbove: cut, measuredOn: "96 plain photographs", benchReaderID: key,
             measuredCatch: "caught \(caught) of \(poor) poor readings")
    }

    static var all: [Rule] { [lightOnOCR, qwenMac, qwenVL8Mac, gemini37Gateway] + direct.values.flatMap(\.values) }

    // MARK: The check

    /// What Vision made of the page: its text, no text at all, or a failure (the image did not load, the request
    /// failed), which says nothing about the reader.
    enum VisionReading: Equatable, Sendable {
        case text(String)
        case nothing
        case failed
    }

    /// Whether the reading under way can show the flag (W49.proc-s248-verify): `performOCRCall` sets it off for Live
    /// Capture and Improve OCR, which never read `readPoorly`, so neither pays a Vision pass, whole page or region by
    /// region (`PageReaders.reader`), for a flag it drops. Nested readers (cascade, refusal, a local fallback) inherit it.
    @TaskLocal static var enabled = true

    /// Test seam: Vision's reading of an image (headless tests draw no real page). nil in production.
    nonisolated(unsafe) static var visionOverride: (@Sendable (URL, Int) -> VisionReading)?

    static func addingFlag(to result: OCRResult, route: Route?, imageURL: URL) async -> OCRResult {
        guard let flag = await check(result, route: route, imageURL: imageURL) else { return result }
        var flagged = result
        flagged.readPoorly = flag
        return flagged
    }

    /// The flag for `result` from `imageURL`, or nil: no rule for its reader, a reading the check does
    /// not cover (see the type's note), a page already flagged, or a reading close enough to Vision's. Vision reads the
    /// image with the settings every cut was fitted with (`VisionOCRSettings.default`), whatever the run's own are.
    static func check(_ result: OCRResult, route: Route?, imageURL: URL) async -> ReadQualityFlag? {
        guard enabled, !Task.isCancelled, result.errorMessage == nil, result.readPoorly == nil else { return nil }
        if readWholeAsNewspaper(result) {
            guard result.imported == nil, let text = result.text, !normalized(text).isEmpty,
                  route?.provider != .appleVision || route?.gateway == true || result.secondReader != nil,
                  let vision = await tileVisionText(imageURL, rotationDegrees: result.rotationDegrees) else { return nil }
            return assessWhole(readerText: text, tileText: vision)
        }
        if (result.newspaperLayout?.regions ?? 0) > 0 {
            guard result.imported == nil, let text = result.text, !normalized(text).isEmpty,
                  let check = result.newspaperLayout?.visionCheck, check.compared(text) else { return nil }
            return assessRegions(disagreement: check.disagreement)
        }
        guard let rule = rule(for: result, primary: route),
              let text = result.text, !normalized(text).isEmpty else { return nil }
        switch await visionReading(imageURL, rotationDegrees: result.rotationDegrees) {
        case .text(let vision): return assess(readerText: text, visionText: vision, rule: rule)
        case .nothing: return assess(readerText: text, visionText: nil, rule: rule)
        case .failed: return nil
        }
    }

    private static func visionReading(_ imageURL: URL, rotationDegrees: Int) async -> VisionReading {
        if let visionOverride { return visionOverride(imageURL, rotationDegrees) }
        let reader = PageReaders.visionReader(rotationDegrees: rotationDegrees)
        guard let read = try? await reader.read(PageReaderInput(imageURL: imageURL)).detail else { return .failed }
        // W50.rc-proc-vertical-cjk-warning: a page Vision could not read because it is set in vertical columns is no
        // check on another reader; the cuts were never fitted on vertical script, and the other reader is the remedy.
        if VerticalScript.marks(read) { return .failed }
        if let text = read.text, !text.isEmpty { return .text(text) }
        return read.errorCode == "vision_no_text" ? .nothing : .failed
    }

    // MARK: Newspaper pages read in regions (W49.proc-read-flag-newspaper-app; owner, 2026-12-09)

    /// A newspaper page read in regions comes out region by region, so it is compared with Vision reading the same
    /// images the plan handed the reader (regions, then outside crops), joined in that order: one cut for every reader
    /// but Vision, pooled over 27 region readers on 15 scanned newspapers (`segbench-results/post-read-flag-newspaper.md`).
    /// The evidence stays in the measurement card, not the run summary (owner, 2026-12-09).
    static let newspaperRegionCut = 0.45

    /// What the region comparison found, kept on the page's layout record until the flag is decided. It holds a digest
    /// of the text it was compared with, so a page whose text a later reader replaced is never flagged by it.
    struct RegionVisionCheck: Codable, Equatable, Sendable {
        let disagreement: Double
        let textDigest: String

        init(visionText: String, readerText: String) {
            disagreement = normalized(visionText).isEmpty ? 1 : 1 - similarity(visionText, readerText)
            textDigest = Self.digest(readerText)
        }

        func compared(_ text: String) -> Bool { textDigest == Self.digest(text) }

        private static func digest(_ text: String) -> String {
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// Vision's reading of a plan's images in the order sent, joined as `NewspaperPageReader.combine` joins the
    /// reader's: "" when it read nothing on any of them, nil when one failed or the read was cancelled (no check).
    static func regionVisionText(_ images: [URL]) async -> String? {
        let started = ContinuousClock.now
        var texts: [String] = []
        for image in images {
            guard !Task.isCancelled else { return nil }
            switch await visionReading(image, rotationDegrees: 0) {
            case .text(let text): texts.append(text)
            case .nothing: continue
            case .failed: return nil
            }
        }
        NSLog("[OCR] read-poorly check: Vision read \(images.count) newspaper region images in \(started.duration(to: .now))")
        return texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func assessRegions(disagreement d: Double) -> ReadQualityFlag? {
        guard d >= newspaperRegionCut else { return nil }
        return ReadQualityFlag(visionConfidence: nil, disagreement: d, reader: "newspaper regions")
    }

    // MARK: Newspaper pages read whole (W49.proc-read-flag-newspaper-whole-app; owner, 2026-12-09)

    /// Vision reads a whole newspaper page poorly (21.8 strict NES on the 15 scans), so a newspaper page read whole is
    /// compared with Vision reading the page cut into 3 x 3 equal tiles, by NewsBench's bag-of-words F1, which ignores
    /// order (the tiles' order is not the reading's): one cut for every reader but Vision, pooled over 12 whole-page
    /// readers on 15 scanned newspapers (`segbench-results/post-read-flag-newspaper-whole.md`). The evidence stays in the
    /// measurement card, not the run summary (owner, 2026-12-09).
    static let newspaperWholeCut = 0.20
    static let newspaperTileGrid = 3

    /// A newspaper page whose text was read whole: one the layout stage sent whole (a detector missing or failing, a
    /// region that could not be read, the spending limit), one whose kind was uncertain, or one read by a reader that
    /// reads newspapers whole (`NewspaperPageReader.newspaperReadWhole`).
    static func readWholeAsNewspaper(_ result: OCRResult) -> Bool {
        if result.newspaperReadWhole == true { return true }
        guard let layout = result.newspaperLayout else { return false }
        return layout.regions == 0 && layout.fallback != nil
    }

    /// `post_read_flag_newspaper_whole.tiles`: the grid's pixel boxes row by row, edges at Python's `round(w * i / g)`
    /// (half to even), so the last row and column take the remainder and the tiles cover the image once.
    static func tileBoxes(width: Int, height: Int, grid: Int) -> [CGRect] {
        func edges(_ n: Int) -> [Int] { (0...grid).map { Int((Double(n) * Double($0) / Double(grid)).rounded(.toNearestOrEven)) } }
        let xs = edges(width), ys = edges(height)
        return (0..<grid).flatMap { r in
            (0..<grid).map { c in CGRect(x: xs[c], y: ys[r], width: xs[c + 1] - xs[c], height: ys[r + 1] - ys[r]) }
        }
    }

    /// Vision's reading of the page's tiles (upright, at the run's turn), joined: "" when it read nothing on any of
    /// them, nil when the image could not be cut, a tile failed or the read was cancelled (no check).
    static func tileVisionText(_ imageURL: URL, rotationDegrees: Int) async -> String? {
        let started = ContinuousClock.now
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ap-newspaper-tiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let grid = newspaperTileGrid
        // One decoded page at a time, on the layout stage's queue: a large scan's copy is a few hundred megabytes.
        guard !Task.isCancelled, let tiles = try? await NewspaperPageReader.queue.run({
            try cutTiles(imageURL, rotationDegrees: rotationDegrees, grid: grid, into: directory)
        }) else { return nil }
        var texts: [String] = []
        for tile in tiles {
            guard !Task.isCancelled else { return nil }
            switch await visionReading(tile, rotationDegrees: 0) {
            case .text(let text): texts.append(text)
            case .nothing: continue
            case .failed: return nil
            }
        }
        NSLog("[OCR] read-poorly check: Vision read \(tiles.count) newspaper tiles in \(started.duration(to: .now))")
        return texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private enum TileFailure: Error { case image }

    private static func cutTiles(_ imageURL: URL, rotationDegrees: Int, grid: Int, into directory: URL) throws -> [URL] {
        // The layout stage's size limit, checked before the page is decoded.
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Double, let height = props[kCGImagePropertyPixelHeight] as? Double,
              width * height <= 80_000_000,
              let oriented = ImageEncoding.orientedCGImage(url: imageURL),
              let image = ImageEncoding.rotate(oriented, byDegreesClockwise: rotationDegrees) else { throw TileFailure.image }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ProcessorScratch.excludeFromBackup(directory)
        return try tileBoxes(width: image.width, height: image.height, grid: grid).enumerated().map { index, box in
            guard let crop = image.cropping(to: box) else { throw TileFailure.image }
            let url = directory.appendingPathComponent("tile-\(index).png")
            try NewspaperPagePlan.write(crop, to: url)
            return url
        }
    }

    /// The flag for a newspaper page read whole whose tiles Vision read as `tileText` ("" counts as total disagreement).
    static func assessWhole(readerText: String, tileText: String) -> ReadQualityFlag? {
        let d = tileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 1 : 1 - bagOfWordsF1(tileText, readerText)
        guard d >= newspaperWholeCut else { return nil }
        return ReadQualityFlag(visionConfidence: nil, disagreement: d, reader: "newspaper read whole")
    }

    /// NewsBench's bag-of-words F1 (`ocr_scorers._nb_bow_f1`, from its score.py): the words are the runs of ASCII
    /// letters and digits in the lowercased text, repeats counted. Python lowercases and matches by code point.
    static func bagOfWordsF1(_ reference: String, _ hypothesis: String) -> Double {
        let r = newsBenchWords(reference), h = newsBenchWords(hypothesis)
        guard !r.isEmpty else { return h.isEmpty ? 1 : 0 }
        var left: [String: Int] = [:]
        for word in r { left[word, default: 0] += 1 }
        var overlap = 0
        for word in h where (left[word] ?? 0) > 0 {
            left[word]! -= 1
            overlap += 1
        }
        let p = h.isEmpty ? 0 : Double(overlap) / Double(h.count), recall = Double(overlap) / Double(r.count)
        return p + recall > 0 ? 2 * p * recall / (p + recall) : 0
    }

    static func newsBenchWords(_ text: String) -> [String] {
        var words: [String] = [], word = String.UnicodeScalarView()
        for u in text.lowercased().unicodeScalars {
            if (0x30...0x39).contains(u.value) || (0x61...0x7A).contains(u.value) {
                word.append(u)
            } else if !word.isEmpty {
                words.append(String(word))
                word = String.UnicodeScalarView()
            }
        }
        if !word.isEmpty { words.append(String(word)) }
        return words
    }

    // MARK: The comparison

    /// The flag for a reading by `rule`'s reader whose page Vision read as `visionText` (nil: Vision read nothing,
    /// which the fit counted as total disagreement), or nil when the two agree closely enough.
    static func assess(readerText: String, visionText: String?, rule: Rule) -> ReadQualityFlag? {
        let d = visionText.map { 1 - similarity($0, readerText) } ?? 1
        guard d >= rule.flagAtOrAbove else { return nil }
        return ReadQualityFlag(visionConfidence: nil, disagreement: d, reader: rule.reader,
                               measuredOn: rule.measuredOn, measuredCatch: rule.measuredCatch)
    }

    /// The bench's NES of `hypothesis` against `reference` (`ocr_panel_score.score`, stratum S0): both normalized, then
    /// 1 minus their edit distance over the longer length, counted in grapheme clusters.
    static func similarity(_ reference: String, _ hypothesis: String) -> Double {
        let a = Array(normalized(reference)), b = Array(normalized(hypothesis))
        let n = max(a.count, b.count)
        guard n > 0 else { return 1 }
        return 1 - Double(editDistance(a, b)) / Double(n)
    }

    /// `ocr_panel_score.normal` with nothing kept and no hyphen joining: NFKC, bidi controls dropped, typographic
    /// quotes, dashes and table bars unified, a dash opening a line counted as a bullet, whitespace collapsed. Python
    /// works on code points, so every step here does too (a mark after a space or a quote stays its own).
    static func normalized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for u in text.precomposedStringWithCompatibilityMapping.unicodeScalars where !bidiControls.contains(u.value) {
            scalars.append(contentsOf: typography[u.value].map { $0.unicodeScalars } ?? String(u).unicodeScalars)
        }
        let s = String(scalars)
        let bulleted = lineBullet.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "* ")
        // Python's str.split(): runs of whitespace code points (its isspace, which adds the four separators 1C-1F).
        var words: [String.UnicodeScalarView] = [], word = String.UnicodeScalarView()
        for u in bulleted.unicodeScalars {
            if u.properties.isWhitespace || (0x1C...0x1F).contains(u.value) {
                if !word.isEmpty { words.append(word); word = String.UnicodeScalarView() }
            } else {
                word.append(u)
            }
        }
        if !word.isEmpty { words.append(word) }
        return words.map(String.init).joined(separator: " ")
    }

    private static let bidiControls: Set<UInt32> = Set([0x200E, 0x200F] + Array(0x202A...0x202E) + Array(0x2066...0x2069))
    private static let typography: [UInt32: String] = [0x2018: "'", 0x2019: "'", 0x201C: "\"", 0x201D: "\"", 0x2013: "-",
                                                       0x2014: "-", 0x2212: "-", 0x7C: " ", 0x2022: "*"]
    /// Python's `(?m)^`: the start of the text or just after a line feed, and no other line break.
    // swiftlint:disable:next force_try
    private static let lineBullet = try! NSRegularExpression(pattern: #"(?:\A|(?<=\n))\s*-\s+(?=\S)"#)

    /// Levenshtein distance; characters are numbered first so the inner loop compares integers.
    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var ids: [Character: Int] = [:]
        func number(_ s: [Character]) -> [Int] {
            s.map { c in
                if let id = ids[c] { return id }
                ids[c] = ids.count
                return ids.count - 1
            }
        }
        let x = number(a), y = number(b)
        var prev = Array(0...y.count), cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            let xi = x[i - 1]
            for j in 1...y.count {
                cur[j] = xi == y[j - 1] ? prev[j - 1] : 1 + min(prev[j - 1], prev[j], cur[j - 1])
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }
}
