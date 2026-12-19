// CompressedDocument.swift — Vision OCR's whole-document searchable PDF for a host app (W52.proc-pdf-kit-surface,
// Stage 1 of execution-plans/scanned-pdf-mode.md). `CompressedPage`'s sibling: one PDF or image file in, one compressed
// searchable PDF out, by the engine's own pipeline (`SearchablePDF.makeSearchablePDF`) — rebuild and compress the pages,
// recognise them (or take the host's own lines), write the text layer, carry the outline, page labels and title, copy
// born-digital pages through (C29) and reuse a scan's own JBIG2 streams (C37). Nothing here writes PDF/A metadata.
//
// The settings are always the caller's `Prefs.Snapshot` (from `Prefs.Snapshot.defaults`); nothing reads or writes this
// package's saved preferences.

import CoreGraphics
import Foundation
import ImageIO
import PDFKit

public enum CompressedDocument {
    /// How the run ended, as the engine reported it.
    public enum Outcome: Sendable, Equatable {
        case succeeded, failed, cancelled
    }

    /// One handwritten page's reading, published on a page of its own after that page (hw-qwen).
    public struct TextPage: Sendable, Equatable {
        /// 1-based page of the source the reading belongs to.
        public let page: Int
        public let text: String
        public init(page: Int, text: String) {
            self.page = page
            self.text = text
        }
    }

    /// What one `write` did. The notes are the engine's own sentences, each at most once per document, for the host's
    /// run report: nil when the event did not happen.
    public struct Result: Sendable {
        public let outcome: Outcome
        /// The engine's last word on the file: the success line (with its size note and anything it carried or left
        /// behind), or why it failed.
        public let message: String
        /// The pages really came out through the JBIG2 assembly (A9.2), not merely that it was asked for.
        public let usedJBIG2: Bool
        /// Ink outside the recognised words stored at a lower resolution (C28).
        public let shrunkTextPageNote: String?
        /// Born-digital pages rasterised and re-read anyway (C29).
        public let digitalTextPageNote: String?
        /// Born-digital pages copied through untouched (C29).
        public let passedThroughNote: String?
        /// Lines the recogniser read only as a garbled box (C53).
        public let unreadLineNote: String?
        /// A shipped model reader failed and pages kept Vision's reading (C57).
        public let modelFallbackNote: String?
        /// Recognition gave up on its helper process and read in-process (R40); one entry per event.
        public let helperFallbacks: [String]
        /// The input's size, and the published file's on success (nil otherwise).
        public let beforeBytes: Int64?
        public let afterBytes: Int64?
    }

    public enum Failure: LocalizedError {
        /// `output` is the input itself; the engine never writes over the source.
        case outputIsInput
        /// `lines` name a page the document does not have (1-based, as the engine numbers them).
        case linesOutOfRange([Int])
        /// `textPages` name a page twice, or one the document does not have.
        case textPagesInvalid(String)

        public var errorDescription: String? {
            switch self {
            case .outputIsInput: return "the output would replace the original"
            case .linesOutOfRange(let pages):
                return "the reading names page(s) " + pages.map(String.init).joined(separator: ", ")
                    + ", which the document does not have"
            case .textPagesInvalid(let why): return "the text pages could not be added: \(why)"
            }
        }
    }

    /// Whether the recognition helper (`visionocr-recognise`) the engine would use is present: inside the host app's
    /// Resources, or the suite's override. Without it, `write(useHelper: true)` reads in-process.
    public static var isHelperAvailable: Bool { Recogniser.helperPath() != nil }

    /// True if any page carries selectable text (stops at the first). False for a file that will not open.
    public static func hasEmbeddedText(in url: URL, password: String? = nil) -> Bool {
        Flattener.hasEmbeddedText(url, password: password)
    }

    /// True only when the file looks born digital (C17, the question Vision OCR asks before warning): most of up to
    /// four sampled pages carry substantial text and no page-sized scan. A previously OCR'd scan, or a scan with one
    /// born-digital cover, answers false. False for a file that will not open.
    public static func hasDigitalText(in url: URL, password: String? = nil) -> Bool {
        Flattener.hasDigitalText(url, password: password)
    }

    /// The 1-based pages the rebuild copies through as born digital (C29), and the short pages it rasterises although
    /// they carry exact text. Both empty for a file that will not open (a limit: indistinguishable from "none").
    public static func digitalPageRoutes(in url: URL, password: String? = nil)
        -> (passThrough: [Int], rasterisedExact: [Int]) {
        Flattener.digitalPageRoutes(in: url, password: password)
    }

    /// Whether any of the 1-based `pages` carries a reader's mark (a highlight, note or drawing) that keeping highlights
    /// and notes would carry over (`Annotations.anyCopiableMark`; links and form fields are not marks). True for a file
    /// that will not open or stays locked, since its marks cannot be read; false for an empty `pages`.
    public static func hasCopiableMarks(in url: URL, password: String? = nil, onPages pages: [Int]) -> Bool {
        Annotations.anyCopiableMark(in: url, password: password, onPages: pages)
    }

    /// Whether `write` with these arguments re-renders the pages (`SearchablePDF.willRebuild`): to strip an old text
    /// layer, or because JBIG2 needs bitmaps. `rebuild: true` alone does not say so — a file with no text layer and no
    /// JBIG2 (off, Grayscale, or the tools missing) keeps its pages. Pass the answer to `renderPage(_:rebuild:)`.
    public static func willRebuild(file: URL, rebuild: Bool = true, rebuildMode: Flattener.Mode = .auto,
                                   password: String? = nil, options: Prefs.Snapshot = .defaults) -> Bool {
        var settings = options
        settings.mode = .searchablePDF
        return SearchablePDF.willRebuild(hasEmbeddedText: Flattener.hasEmbeddedText(file, password: password),
                                         rebuild: rebuild, settings: settings, mode: rebuildMode)
    }

    /// The resolution the rebuild renders `page` at: its images' own (`Flattener.rebuildDPI`).
    public static func rebuildDPI(of page: PDFPage) -> Double { Flattener.rebuildDPI(of: page) }

    /// `page` rendered to 8-bit grey at the rebuild's own resolution, the pixels host lines for `write` are normalised
    /// to (top-left origin): the whole sheet (media box) when the pages are rebuilt, the shown part (crop box) when not —
    /// the same geometry the engine's own recognition reads on each route. `rebuild` must be `willRebuild(file:…)`'s
    /// answer for the run, not the `rebuild` flag handed to `write`. Nil for a page too large to render
    /// (`Flattener.maximumPageMegapixels`) or one that does not draw.
    public static func renderPage(_ page: PDFPage, rebuild: Bool = true) -> CGImage? {
        let box = rebuild ? Flattener.fullBox(of: page) : Flattener.displayBox(of: page)
        let scale = Flattener.rebuildDPI(of: page) / 72.0
        let wide = (box.width * scale).rounded(), high = (box.height * scale).rounded()
        guard wide.isFinite, high.isFinite, wide >= 1, high >= 1,
              wide * high <= Double(Flattener.maximumPageMegapixels) * 1_000_000
        else { return nil }
        let width = Int(wide), height = Int(high)
        guard let grey = Flattener.renderGrey(page, box: box, scale: scale, width: width, height: height,
                                              from: rebuild ? .mediaBox : .cropBox),
              let provider = CGDataProvider(data: Data(grey) as CFData)
        else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Writes `file` (a PDF or an image) to `output` as a compressed searchable PDF, the way Vision OCR writes its own.
    ///
    /// - `rebuild`: rebuild the page images (and so compress them, and replace any old text layer); false keeps the
    ///   pages and only adds the layer.
    /// - `options`: every setting the run depends on, from `Prefs.Snapshot.defaults`; `options.useJBIG2` asks for the
    ///   JBIG2 route, `photoDetail` / `imageDetail` size the picture layers.
    /// - `control`: cancel from any thread; cancelling stops the children (jbig2, qpdf, the helper) by process group.
    /// - `useHelper`: recognition may run in the helper process (worth it only when files run side by side).
    /// - `lines`: the host's own reading, 1-based page to lines normalised to `renderPage(_:rebuild:)`'s image; written
    ///   as the layer in place of recognition, which then reads nothing. Nil: the engine recognises the pages.
    ///   A page with no entry gets an empty layer (a born-digital passthrough page needs none); a key outside the
    ///   document's pages throws before anything runs.
    /// - `inkBoxes`: where a page's words really are when `lines` are not on them, for the picture layering.
    /// - `textPages` (with `lines` only): handwritten readings published on a page of their own after their page,
    ///   headed with `textPageReader`; any order, an empty reading is skipped, a page named twice or out of range throws.
    ///
    /// - `recognised` / `onPageRecognised` (without `lines` only; W52.proc-pdf-resume-helper): each page the engine
    ///   recognises is handed to `onPageRecognised` (1-based page, an opaque encoding) as soon as it is read, helper
    ///   or not, so a host can journal a long file page by page; a later run of the same file with the same settings
    ///   passes those back in `recognised` and only the other pages are recognised. An entry that does not decode is
    ///   recognised again. A page handed back keeps its words only: a shipped model reader's text page or fallback
    ///   note from the earlier run is not repeated (Scanned PDFs mode runs with model readers off).
    ///
    /// `output` must be a path the caller reserved: an existing file there is replaced (atomically, never left
    /// half-written); a failure or cancellation publishes nothing. Synchronous, seconds a page: never on the main
    /// thread. `progress` is called on the working thread.
    public static func write(file: URL, output: URL, rebuild: Bool = true, rebuildMode: Flattener.Mode = .auto,
                             password: String? = nil, options: Prefs.Snapshot = .defaults, control: RunControl,
                             useHelper: Bool = false, lines: [Int: TextLayer.Lines]? = nil,
                             inkBoxes: [Int: TextLayer.Lines]? = nil, textPages: [TextPage] = [],
                             textPageReader: String = "",
                             recognised: [Int: Data] = [:],
                             onPageRecognised: ((Int, Data) -> Void)? = nil,
                             progress: @escaping (String, Double) -> Void = { _, _ in }) throws -> Result {
        assert(!Thread.isMainThread, "CompressedDocument.write on the main thread")
        guard !sameFile(file, output) else { throw Failure.outputIsInput }
        var settings = options
        settings.mode = .searchablePDF

        var outcome: Outcome = .failed
        var message = ""
        var usedJBIG2 = false
        var shrunk: String?, digital: String?, passed: String?, unread: String?, model: String?
        var fallbacks: [String] = []
        let before = byteCount(file)
        // The engine refuses a page the reading never reported (`missingPages`, there to catch its own loop skipping
        // one). A host page with no entry is one the host chose to leave without a layer — a born-digital passthrough
        // page, or a blank — so it is handed in as read and empty.
        var hostLines = lines?.mapValues(\.observations)
        var hostTextPages: [SearchableWriter.TextPage] = []
        if hostLines != nil {
            // An unopenable file (locked without its password, damaged, missing) has no page count to check against:
            // only the plainly wrong keys throw, and the engine then reports the real reason it cannot read the file.
            let pageCount = self.pageCount(of: file, password: password)
            let inDocument = { (page: Int) in page >= 1 && pageCount.map { page <= $0 } ?? true }
            let outside = (hostLines ?? [:]).keys.filter { !inDocument($0) }.sorted()
            guard outside.isEmpty else { throw Failure.linesOutOfRange(outside) }
            if let pageCount { for page in 1...pageCount where hostLines?[page] == nil { hostLines?[page] = [] } }
            // `insertTextPages` wants them ascending, once each, in range; an empty reading would draw no page.
            let kept = textPages.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { $0.page < $1.page }
            if let bad = kept.first(where: { !inDocument($0.page) }) {
                throw Failure.textPagesInvalid("page \(bad.page) is not in the document")
            }
            if let twice = zip(kept, kept.dropFirst()).first(where: { $0.page == $1.page }) {
                throw Failure.textPagesInvalid("page \(twice.0.page) has two readings")
            }
            hostTextPages = kept.map { SearchableWriter.TextPage(page: $0.page, text: $0.text) }
        }
        SearchablePDF.makeSearchablePDF(
            file: file, output: output, rebuild: rebuild, rebuildMode: rebuildMode, password: password,
            settings: settings, control: control, useHelper: useHelper,
            lines: hostLines,
            inkBoxes: inkBoxes?.compactMapValues { $0.isEmpty ? nil : $0.observations.map(\.boundingBox) },
            textPages: hostTextPages,
            textPageReader: textPageReader,
            recognised: recognised.compactMapValues { try? JSONDecoder().decode([SearchableWriter.Observation].self, from: $0) },
            onPageRecognised: { page, observations in
                guard let onPageRecognised, let data = try? recognisedEncoder.encode(observations) else { return }
                onPageRecognised(page, data)
            },
            progress: progress,
            fellBack: { fallbacks.append($0) },
            tookJBIG2Route: { usedJBIG2 = true },
            shrunkTextPageNote: { shrunk = $0 },
            digitalTextPageNote: { digital = $0 },
            passedThroughNote: { passed = $0 },
            unreadLineNote: { unread = $0 },
            modelFallbackNote: { model = $0 },
            report: { result, text in
                switch result {
                case .succeeded: outcome = .succeeded
                case .failed: outcome = .failed
                case .cancelled: outcome = .cancelled
                }
                message = text
            })
        return Result(outcome: outcome, message: message, usedJBIG2: usedJBIG2, shrunkTextPageNote: shrunk,
                      digitalTextPageNote: digital, passedThroughNote: passed, unreadLineNote: unread,
                      modelFallbackNote: model, helperFallbacks: fallbacks, beforeBytes: before,
                      afterBytes: outcome == .succeeded ? byteCount(output) : nil)
    }

    /// Sorted keys, so one page's recognition always encodes to the same bytes (as the helper writes it, R46).
    private static let recognisedEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }()

    /// Recognises every page of `file` and writes its text to `target` as `format` (plain text, JSON or JSON Lines,
    /// Vision OCR's own shapes), atomically. A plain render of each page, not the rebuild's pixels. Throws on an
    /// unreadable page or a cancellation (and then writes nothing). Synchronous: never on the main thread.
    /// `sourcePath` is the name the output gives the file (default `file`'s path); `digitalPages` (1-based) keep their
    /// own text, unread (see `Recogniser.extract`).
    public static func extractText(from file: URL, to target: URL, format: Prefs.TextFormat,
                                   password: String? = nil, options: Prefs.Snapshot = .defaults,
                                   sourcePath: String? = nil, digitalPages: Set<Int> = [],
                                   control: RunControl,
                                   progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }) throws {
        assert(!Thread.isMainThread, "CompressedDocument.extractText on the main thread")
        guard !sameFile(file, target) else { throw Failure.outputIsInput }
        var settings = options
        settings.mode = .text
        settings.textFormat = format
        try Recogniser.extract(from: file, to: target, settings: settings, password: password,
                               sourcePath: sourcePath, digitalPages: digitalPages, isCancelled: { control.isCancelled }, onPage: progress)
    }

    /// When both exist, the same file by device and inode, which also catches a case-insensitive volume's `A.pdf`
    /// against `a.pdf` and a hard link (`stat(2)`, never a cached resource value). Otherwise the same path, its folder
    /// resolved by `realpath(3)`: Foundation's `standardizedFileURL` and `resolvingSymlinksInPath` both collapse `..`
    /// lexically, which takes `link/..` to the link's own folder rather than where the link points.
    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        var sa = stat(), sb = stat()
        if stat(a.path, &sa) == 0, stat(b.path, &sb) == 0 {
            return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino
        }
        func real(_ url: URL) -> String {
            let folder = url.deletingLastPathComponent().path
            guard let resolved = realpath(folder, nil) else { return url.standardizedFileURL.path }
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved)).appendingPathComponent(url.lastPathComponent).path
        }
        return real(a) == real(b)
    }

    /// The pages the engine will see: a PDF's, or an image's frames (`Flattener.wrapImage` makes one page of each);
    /// nil when it cannot open the file — a PDF locked without its password (never read as an image: the engine does
    /// not), or neither a readable PDF nor an image.
    private static func pageCount(of file: URL, password: String?) -> Int? {
        if let doc = Flattener.open(file, password: password) { return doc.pageCount > 0 ? doc.pageCount : nil }
        guard PDFDocument(url: file) == nil,
              let count = CGImageSourceCreateWithURL(file as CFURL, nil).map(CGImageSourceGetCount), count > 0
        else { return nil }
        return count
    }

    private static func byteCount(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }
}
