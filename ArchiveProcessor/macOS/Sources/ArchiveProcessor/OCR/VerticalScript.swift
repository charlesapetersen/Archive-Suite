import CoreGraphics
import Foundation
import ImageIO
import Vision

/// W50.rc-proc-vertical-cjk-warning (owner, 2026-12-09: "Queue for 1.0. This is important.") — Apple Vision reads
/// no vertical columns: on N7's 40 Meiji spreads it returned 61 of 15,347 characters
/// (`segbench-results/bench-corpus/ext-n7-apple-vision.md`), and the page said only that no text came back. When
/// Vision reads almost nothing on a page, this asks Vision's text-region detector whether the page is set in
/// columns: a page of vertical columns gives long text lines once it is turned a quarter, and few upright. A page
/// stored sideways gives the same geometry, so the turned page is then also read: a sideways page of a script Vision
/// knows reads well that way, a vertical page does not. Such a page gets `message` on its result and a line in the
/// run summary that names readers measured on vertical print.
///
/// Measured before shipping (`segbench-results/vertical-script-check.md`): all 40 N7 spreads called vertical under
/// both the default and Japanese settings, and none of 1,335 readings of horizontal, non-CJK and blank pages; it
/// misses vertical pages whose columns sit close enough to read as rows, or that are sparse.
enum VerticalScript {
    /// Vision's reading is checked only when it kept at most this many non-space characters.
    static let checkAtOrBelow = 40
    /// The turned page's long text lines, summed and counted in page heights: the "visibly dense" floor.
    static let minimumTurnedLines = 3.0
    /// How many times the upright page's line length the turned page's must be.
    static let minimumRatio = 2.0
    /// The turned read counts only lines Vision is at least this sure of: with Japanese named, Vision reads rotated
    /// kanji as up to 231 characters of low-confidence noise (at most 15 above this floor on N7), while a sideways
    /// Greek print page kept 251 (`segbench-results/vertical-script-check.md`, "Pages stored sideways").
    static let turnedReadConfidence: Float = 0.5

    /// What the page's result says. It is written into the output PDF's text page and the run's journal, so it
    /// carries the reason only; the readers and settings path, which change, are `advice`, shown in the app.
    static let message = "This page looks like vertical Japanese or Chinese, which Apple Vision cannot read."

    /// The readers the bench measured on the 40 N7 spreads, as the app shows them: Claude Sonnet 5.5 82.48% NES,
    /// Qwen3-VL 8B on this Mac 70.57% (`ext-n7-claude-sonnet.md`, `ext-n7-qwen3-vl-8b.md`). NES is a similarity
    /// score, not a share of characters.
    static let advice = "On vertical Meiji print, Claude Sonnet 5.5 scored 82% and Qwen3-VL 8B, which runs on this Mac, 71%. "
        + "Choose a reader under Settings › Processing › Reader and process the page again."

    /// A file's row when Vision kept a few characters of a vertical page.
    static let rowNote = "Looks like vertical Japanese or Chinese, which Apple Vision cannot read"

    /// A failed file's row: why, and what to do.
    static let failureHint = "Why failed: " + advice

    /// The run summary's line for `count` such files.
    static func summary(files count: Int) -> String {
        (count == 1 ? "1 file looks like" : "\(count) files look like")
            + " vertical Japanese or Chinese, which Apple Vision cannot read. " + advice
    }

    /// Whether `result` is a page this check called vertical: read to nothing (the message) or to a few characters
    /// (the flag).
    static func marks(_ result: OCRResult) -> Bool {
        result.readPoorly?.verticalScript == true || result.errorMessage == message
    }

    /// Whether Vision's reading, `keptCharacters` long, is short enough to check.
    static func needsCheck(keptCharacters: Int) -> Bool { keptCharacters <= checkAtOrBelow }

    /// The verdict from the two line lengths, in page sides of each frame.
    static func looksVertical(upright: Double, turned: Double) -> Bool {
        turned >= minimumTurnedLines && turned >= minimumRatio * upright
    }

    /// Whether `image`, shown upright by `orientation`, looks like a page of vertical text columns. `languages` are
    /// the reading's, for the turned read that rules out a page stored sideways.
    static func looksVertical(_ image: CGImage, orientation: CGImagePropertyOrientation, languages: [String]) -> Bool {
        guard let upright = lineLength(image, orientation: orientation, turned: false),
              let turned = lineLength(image, orientation: orientation, turned: true),
              looksVertical(upright: upright, turned: turned) else { return false }
        // A horizontal page stored a quarter turn off has the same geometry. Read it turned: a script Vision knows
        // then reads, and vertical columns turned a quarter do not.
        guard let turnedCharacters = characters(image, orientation: quarterTurn(orientation), languages: languages,
                                                confidentAtLeast: turnedReadConfidence) else { return false }
        return needsCheck(keptCharacters: turnedCharacters)
    }

    /// The summed length of Vision's long text rectangles (at least four times as long as tall) in page sides of the
    /// frame read, or nil when the request fails. `turned` reads the page a quarter turn from upright.
    static func lineLength(_ image: CGImage, orientation: CGImagePropertyOrientation, turned: Bool) -> Double? {
        let frame = turned ? quarterTurn(orientation) : orientation
        let request = VNDetectTextRectanglesRequest()
        do { try VNImageRequestHandler(cgImage: image, orientation: frame, options: [:]).perform([request]) } catch {
            return nil
        }
        // Normalised boxes are in the upright frame of `frame`; its pixel sides swap when it is sideways.
        let sideways = [.left, .leftMirrored, .right, .rightMirrored].contains(frame)
        let width = Double(sideways ? image.height : image.width), height = Double(sideways ? image.width : image.height)
        guard width > 0, height > 0 else { return nil }
        let total = (request.results ?? []).reduce(0.0) { sum, box in
            let w = box.boundingBox.width * width, h = box.boundingBox.height * height
            return w > 4 * h ? sum + w : sum
        }
        return total / width
    }

    /// How many non-space characters Vision's accurate recognizer reads from `image` shown by `frame`, in lines it is
    /// at least `confidentAtLeast` sure of, or nil when the request fails.
    static func characters(_ image: CGImage, orientation frame: CGImagePropertyOrientation, languages: [String],
                           confidentAtLeast: Float = 0) -> Int? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if !languages.isEmpty { request.recognitionLanguages = languages }
        request.automaticallyDetectsLanguage = languages.isEmpty
        do { try VNImageRequestHandler(cgImage: image, orientation: frame, options: [:]).perform([request]) } catch {
            return nil
        }
        return (request.results ?? []).reduce(0) { sum, line in
            guard let top = line.topCandidates(1).first, top.confidence >= confidentAtLeast else { return sum }
            return sum + top.string.filter { !$0.isWhitespace }.count
        }
    }

    /// `orientation` followed by a further quarter turn: the same stored pixels shown sideways.
    static func quarterTurn(_ orientation: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .right
        case .right: return .down
        case .down: return .left
        case .left: return .up
        case .upMirrored: return .leftMirrored
        case .leftMirrored: return .downMirrored
        case .downMirrored: return .rightMirrored
        case .rightMirrored: return .upMirrored
        @unknown default: return .right
        }
    }
}
