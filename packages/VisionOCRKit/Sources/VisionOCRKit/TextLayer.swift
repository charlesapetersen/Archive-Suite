// TextLayer.swift — the searchable layer a host app lays on its page image (W42.int-s5, Stage 5 of
// execution-plans/integration/00-plan.md).
//
// Three of the engine's steps, open to the app, so the app's layer and Vision OCR's are one rule
// (`execution-plans/processing-review/13-stage-rules/05-placement.md` §3, print): Vision's lines as the engine reads
// them (`Recogniser.recognisePage`), the chosen reader's words aligned onto them (`Recogniser.alignedReading`, which
// keeps Vision's words on a page where under half of them anchor), and the lab writer drawing one invisible run per
// line (`SearchableWriter.compose`). Which pages get a layer is the app's rule; this only places one.

import CoreGraphics
import Foundation

public enum TextLayer {
    /// What a page's layer was built from.
    public enum Placement: String, Sendable {
        /// Vision's lines with the reader's words aligned onto them (`vision-lines-aligned`); also a reading that
        /// says what Vision says, so the words stay.
        case aligned
        /// Vision's own words: no reading was given, or under half of Vision's words anchored in it (`vision-own`,
        /// the table's fallback).
        case visionOwn
    }

    /// A page's lines as the engine holds them: each line's turn and pasted-up strip travel with it, since the
    /// aligner and the writer order by them. Normalised to the image, top-left origin.
    public struct Lines: @unchecked Sendable {
        let observations: [SearchableWriter.Observation]
        public let placement: Placement
        /// Each line's text and box, for a caller that reports or checks them.
        public var lines: [PageLine] {
            observations.map {
                PageLine(text: $0.text, box: CGRect(x: $0.boundingBox.x, y: $0.boundingBox.y,
                                                    width: $0.boundingBox.width, height: $0.boundingBox.height),
                         confidence: Float($0.confidence))
            }
        }
        /// Every line's words, in Vision's order, for a caller that counts them.
        public var words: [String] { observations.flatMap { $0.text.split(whereSeparator: \.isWhitespace).map(String.init) } }
        public var isEmpty: Bool { observations.isEmpty }
    }

    /// Vision's lines on `image` as the engine reads them (in bands, split at column gutters).
    /// Synchronous and seconds a page: call it off the main thread.
    public static func visionLines(of image: CGImage, languageCorrection: Bool = true,
                                   fitToGutters: Bool = false,
                                   isCancelled: () -> Bool = { false }) -> Lines? {
        visionLines(of: image, reading: nil, languageCorrection: languageCorrection,
                    fitToGutters: fitToGutters, isCancelled: isCancelled)
    }

    /// When a reading is available, use Vision's model for its predominant script where supported.
    public static func visionLines(of image: CGImage, reading: String?, languageCorrection: Bool = true,
                                   fitToGutters: Bool = false,
                                   isCancelled: () -> Bool = { false }) -> Lines? {
        assert(!Thread.isMainThread, "TextLayer.visionLines on the main thread")
        var settings = EnginePageKind.settings
        settings.languageCorrection = languageCorrection
        let script = reading.flatMap(OCRScriptLayout.Script.predominant)
        if let reading, let script {
            let language = script.language(for: reading)
            if let available = Recogniser.supportedLanguages(fast: settings.fast).first(where: {
                $0 == language || $0.hasPrefix(language + "-")
            }) {
                settings.languages = available
            }
        }
        guard var read = try? Recogniser.recognisePage(image, settings: settings,
                                                       keepRightToLeft: script == .arabic || script == .hebrew,
                                                       isCancelled: { isCancelled() || Task.isCancelled }) else { return nil }
        if fitToGutters, !isCancelled(), !Task.isCancelled {
            read = Recogniser.fittedToGutters(read, of: image, isCancelled: { isCancelled() || Task.isCancelled })
        }
        if let script, script.ratio(in: read.map(\.text).joined(separator: "\n")) < 0.25 {
            // Vision can return Latin guesses when it has no model for the script.
            // Such guesses cannot provide reliable line boxes for the supplied text.
            read = []
        }
        return Lines(observations: read, placement: .visionOwn)
    }

    /// Lines from plain text and boxes, for a check or a caller with lines of its own (no turn, no strip).
    public static func lines(_ lines: [PageLine]) -> Lines {
        Lines(observations: lines.map {
            SearchableWriter.Observation(boundingBox: .init(x: $0.box.minX, y: $0.box.minY,
                                                            width: $0.box.width, height: $0.box.height),
                                         text: $0.text, confidence: Double($0.confidence))
        }, placement: .visionOwn)
    }

    /// `lines` with `reading`'s words aligned onto them. A nil or empty reading, or one under half of whose words
    /// anchor (the aligner's own guard), keeps Vision's words. `aspect` is the image's height over its width.
    public static func aligned(_ lines: Lines, reading: String?, aspect: Double) -> Lines {
        if let reading, OCRScriptLayout.Script.predominant(in: reading) == .cjk {
            // A CJK transcription often uses paragraph breaks where Vision uses
            // line/column breaks. Compare the continuous text before splitting words.
            let ordered = SearchableWriter.layers(lines.observations,
                in: CGRect(x: 0, y: 0, width: 1, height: aspect), joinHyphenated: false)
                .flatMap(\.lines).map(\.text).joined(separator: "\n")
            if continuousCJKMatches(ordered, reading: reading) {
                return Lines(observations: lines.observations, placement: .aligned)
            }
        }
        let words = reading.map(Recogniser.modelWords) ?? []
        guard !lines.isEmpty, !words.isEmpty else { return Lines(observations: lines.observations, placement: .visionOwn) }
        let after = Recogniser.alignedReading(of: lines.observations, from: words, aspect: aspect)
        let changed = zip(lines.observations, after).contains { $0.text != $1.text }
        // Unchanged lines are either a reading that says what Vision says or one the aligner's guard refused; the
        // two are told apart by the share of Vision's words the reading holds, the guard's own half.
        return Lines(observations: after, placement: changed || sharesHalf(lines.words, words) ? .aligned : .visionOwn)
    }

    public static func continuousCJKMatches(_ extracted: String, reading: String) -> Bool {
        guard OCRScriptLayout.Script.predominant(in: reading) == .cjk,
              !reading.unicodeScalars.contains(where: OCRScriptLayout.isHangul) else { return false }
        let expected = ignoringCJKBreaks(Recogniser.modelText(reading))
        return !expected.isEmpty && ignoringCJKBreaks(extracted) == expected
    }

    private static func ignoringCJKBreaks(_ text: String) -> String {
        func joins(_ character: Character) -> Bool {
            character.unicodeScalars.contains { OCRScriptLayout.isCJK($0) || (0x3000...0x303F).contains($0.value) }
        }
        var result = ""
        for part in text.split(whereSeparator: \.isWhitespace) {
            if let previous = result.last, let next = part.first, !joins(previous) || !joins(next) {
                result.append(" ")
            }
            result.append(contentsOf: part)
        }
        return result
    }

    /// Whether at least half of `vision`'s words are among `reading`'s, compared as the aligner compares them.
    static func sharesHalf(_ vision: [String], _ reading: [String]) -> Bool {
        let keys = vision.map(Recogniser.alignmentKey).filter { !$0.isEmpty }
        guard !keys.isEmpty else { return false }
        var pool: [String: Int] = [:]
        for w in reading { pool[String(Recogniser.alignmentKey(w)), default: 0] += 1 }
        var held = 0
        for k in keys.map({ String($0) }) where (pool[k] ?? 0) > 0 { pool[k]! -= 1; held += 1 }
        return 2 * held >= keys.count
    }

    /// Writes `imagePage` (a one-page PDF holding the page image) to `destination` with an invisible text layer of
    /// `lines` over it. `imageFrame` is where the image sits on the page, normalised to the page with a top-left
    /// origin (the whole page when the image fills it). Returns how many lines the writer could not place (0 when
    /// every line landed).
    @discardableResult
    public static func write(imagePage: URL, lines: Lines, imageFrame: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                             to destination: URL) throws -> Int {
        try SearchableWriter.compose(visible: imagePage, observations: [1: placed(lines, in: imageFrame)],
                                     to: destination, isCancelled: { Task.isCancelled }).count
    }

    /// Adds the reading to the first page of a freshly written Quartz PDF. Other
    /// page contents and document metadata are kept, including any visible text pages.
    public static func overlayFirstPage(of quartz: URL, lines: Lines, imageFrame: CGRect, to destination: URL) throws -> Int {
        guard let doc = CGPDFDocument(quartz as CFURL), let page = doc.page(at: 1),
              page.rotationAngle == 0 else { throw SearchableWriter.Failure.unreadableSource }
        var skipped: [SearchableWriter.Unplaced] = []
        var layer = GlyphlessPDF()
        let content = SearchableWriter.content(for: 1, observations: placed(lines, in: imageFrame),
            in: page.getBoxRect(.mediaBox), into: &layer, skipped: &skipped)
        layer.finishPage(content)
        for _ in 1..<doc.numberOfPages { layer.finishPage("") }
        try layer.write(over: quartz, to: destination, isCancelled: { Task.isCancelled })
        return skipped.count
    }

    /// A page carrying a native OCR stream must be copied at the PDF object level.
    public static func hasGlyphlessOCR(_ page: CGPDFPage) -> Bool {
        GlyphlessPDF.isPresent(on: page)
    }

    private static func placed(_ lines: Lines, in imageFrame: CGRect) -> [SearchableWriter.Observation] {
        lines.observations.map { o in
            SearchableWriter.Observation(
                boundingBox: .init(x: imageFrame.minX + o.boundingBox.x * imageFrame.width,
                                   y: imageFrame.minY + o.boundingBox.y * imageFrame.height,
                                   width: o.boundingBox.width * imageFrame.width,
                                   height: o.boundingBox.height * imageFrame.height),
                text: o.text, confidence: o.confidence, quarterTurns: o.quarterTurns, region: o.region)
        }
    }
}

// A page's lines saved and read back whole, each line's turn and strip included, so a host that journals a page's
// placement (Scanned PDFs mode's crash-resume, W52.proc-pdf-spreads-and-resume) writes the same layer after a restart
// as it would have written straight through. `Observation`'s own `Codable` is the shape.
extension TextLayer.Placement: Codable {}

extension TextLayer.Lines: Codable {
    private enum CodingKeys: String, CodingKey { case observations, placement }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(observations: try c.decode([SearchableWriter.Observation].self, forKey: .observations),
                  placement: try c.decode(TextLayer.Placement.self, forKey: .placement))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(observations, forKey: .observations)
        try c.encode(placement, forKey: .placement)
    }
}
