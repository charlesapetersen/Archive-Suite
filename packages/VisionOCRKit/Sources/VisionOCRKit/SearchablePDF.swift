import AppKit
import Foundation
import PDFKit

/// Shared searchable-PDF pipeline for Processor and the standalone app.
enum SearchablePDF {
    enum Failure: LocalizedError {
        case unreadable, noTextFound
        /// The destination path is a folder. `replaceItemAt` would delete it and
        /// everything in it, and report success.
        case destinationIsFolder(String)
        /// The file about to be published is not the full length. Carries the
        /// message rather than the counts so there is one copy of the wording —
        /// see `incompleteRefusal`.
        case incompleteResult(String)
        /// The move into place failed **and** the rollback failed, so a complete
        /// copy of the document is sitting beside the user's output under a hidden
        /// name (A4.6). Carries the whole sentence for the same reason
        /// `incompleteResult` does.
        case cannotPublish(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Could not open that PDF to read its text."
            case .noTextFound: return "That PDF turned out to have no extractable text after all."
            case .cannotPublish(let message): return message
            case .destinationIsFolder(let name):
                return "\u{201C}\(name)\u{201D} is a folder, so nothing was written "
                     + "\u{2014} publishing over it would have deleted it."
            case .incompleteResult(let message): return message
            }
        }
    }

    /// Whether JBIG2 encoding will be attempted, which also decides whether the
    /// pages get re-rendered even when there is no text layer to strip.
    static func wantsJBIG2(rebuild: Bool, settings: Prefs.Snapshot,
                                       mode: Flattener.Mode,
                                       available: Bool = JBIG2.isAvailable,
                                       cropWouldBeLost: @autoclosure () -> Bool = false) -> Bool {
        // `cropWouldBeLost` last and behind an autoclosure: answering it means
        // opening the document and reading every page's two boxes, and `&&`
        // short-circuits before it whenever the route was never on offer. A plain
        // `Bool` here made every file in every batch pay for a question only some
        // of them ask — including the ones that are not being rebuilt at all.
        //
        // It is *would be lost*, not *is trimmed*: a trimmed document can take
        // this route whenever the crop box can be put back after the merge, which
        // qpdf 11 and later allow (C23, `JBIG2.setCropBoxes`). Only an older qpdf
        // sends it down the Flate route now.
        rebuild && settings.useJBIG2 && mode.canUseJBIG2 && available && !cropWouldBeLost()
    }

    /// Does this file hide part of any sheet behind a crop box?
    ///
    /// C23. It decides the route, so it is a function rather than a line inside
    /// `makeSearchablePDF`: the same question is asked by the suite, and by
    /// anyone checking why a document came out larger than its neighbour.
    ///
    /// A crop box equal to the media box — 26 of 78 corpus documents write one —
    /// is not a trim and does not count. The comparison is exact rather than
    /// tolerant: `Flattener.cropRegion` already normalises a null, empty or
    /// out-of-page crop to the whole page, so the only thing an epsilon would
    /// buy is a page trimmed by a millionth of a point, which no route
    /// difference can matter to.
    static func hasTrimmedPages(_ file: URL, password: String?) -> Bool {
        guard let doc = Flattener.open(file, password: password) else { return false }
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index) else { continue }
            let sheet = CGRect(origin: .zero, size: Flattener.fullBox(of: page).size)
            if SearchableWriter.cropRegion(of: page, on: sheet) != sheet { return true }
        }
        return false
    }

    /// Whether this file's pages will be re-rendered — the question the Settings
    /// panel answers in prose, extracted so the prose can be checked.
    ///
    /// The panel used to say the rebuild was "only applied to files that already
    /// contain text", which is what the code does when JBIG2 is off and simply
    /// untrue when it is on: JBIG2 is a bilevel codec and needs the pages as
    /// bitmaps, so switching on a *compression* option quietly re-renders every
    /// page — and re-rendering is what turns a colour scan grey.
    static func willRebuild(hasEmbeddedText: Bool, rebuild: Bool,
                                        settings: Prefs.Snapshot,
                                        mode: Flattener.Mode,
                                        jbig2Available: Bool = JBIG2.isAvailable) -> Bool {
        let mustStrip = rebuild && hasEmbeddedText
        return mustStrip || wantsJBIG2(rebuild: rebuild, settings: settings,
                                       mode: mode, available: jbig2Available)
    }

    /// Moves a finished file into place, replacing any previous run's output.
    ///
    /// Internal rather than private for the same reason `makeSearchablePDF` is:
    /// this is the step that touches the user's disk, invariant 2 is about
    /// exactly this step, and it had no test of its own.
    /// Two things this has to get right, and it got both wrong.
    ///
    /// **`replaceItemAt` needs both items on one volume**, and `staged` is always in
    /// `NSTemporaryDirectory()` — the boot volume. So an output folder on an external
    /// drive or a network share worked the first time and failed every time afterwards,
    /// with POSIX 18 (`EXDEV`) surfacing as "The file couldn't be saved in the folder".
    /// Correcting a setting and pressing Start again failed the whole batch. Fixed by
    /// moving the staged file next to its destination *first*, so the atomic replacement
    /// happens within one volume — which is what keeps invariant 2 ("build into scratch,
    /// publish only on success") true for a destination anywhere.
    ///
    /// **And `fileExists` is true for a directory**, which `replaceItemAt` then removes
    /// recursively: a directory named `scan.ocr.pdf` was destroyed, and publish returned
    /// success. Nothing in the pipeline aims at a directory — `uniqueOutputs` compares
    /// output paths against each other, never against what is on disk — but silently
    /// deleting a folder that was never OCR output is not a thing to leave to luck.
    static func publish(_ staged: URL, to output: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: output.path, isDirectory: &isDirectory)
        if exists, isDirectory.boolValue {
            throw Failure.destinationIsFolder(output.lastPathComponent)
        }
        guard exists else {
            try fm.moveItem(at: staged, to: output)
            return
        }
        // A sibling of the destination, so the replacement is same-volume whatever volume
        // that is. The name cannot collide with a real output: `uniqueOutputs` never
        // produces one with this prefix.
        let sibling = output.deletingLastPathComponent()
            .appendingPathComponent(".visionocr-publish-\(UUID().uuidString)")
        do {
            try fm.moveItem(at: staged, to: sibling)
        } catch {
            // The destination's own directory is not writable, or the volume is full.
            // Nothing has been touched, so the previous output survives — which is the
            // half of invariant 2 that matters most here.
            throw error
        }
        do {
            _ = try fm.replaceItemAt(output, withItemAt: sibling)
        } catch {
            // Put the staged file back where the caller left it, so a retry has
            // something to publish and no scratch is orphaned beside the user's file.
            //
            // **And say so if that fails** (A4.6 — my own code, from R59). `try?`
            // here could leave a complete copy of the finished document as an
            // invisible, extension-less `.visionocr-publish-<UUID>` file beside the
            // user's output: same directory, same 0644, so no new audience, but
            // invisible in Finder and it would sync to Dropbox or iCloud unnoticed.
            // A rollback that fails silently is the shape of defect this whole
            // function exists to avoid, so the error names both problems.
            do {
                try fm.moveItem(at: sibling, to: staged)
            } catch let rollback {
                throw Failure.cannotPublish(
                    "could not replace \(output.lastPathComponent) "
                    + "(\(error.localizedDescription)), and the finished copy could "
                    + "not be moved back out of the way either "
                    + "(\(rollback.localizedDescription)). A hidden file named "
                    + "\(sibling.lastPathComponent) is beside it and holds the "
                    + "finished document; delete it or rename it.")
            }
            throw error
        }
    }

    /// Invariant 2's refusal, as one function: the message when `staged` is not
    /// the full length, and nil when it is.
    ///
    /// One copy, because there are two call sites — an early one that fails the
    /// document before spending seconds on the outline rewrite and the annotation
    /// transplant, and `publishVerified` immediately before the user's disk is
    /// touched. Two copies of a refusal is how C20 happened.
    static func incompleteRefusal(_ staged: URL, expecting expected: Int) -> String? {
        let produced = PDFPageCount(staged)
        guard produced != expected else { return nil }
        return "The result had \(produced) pages but the source has \(expected); "
             + "nothing was written."
    }

    /// **CLAUDE.md invariant 2, in one place.** Verifies, and only then publishes.
    ///
    /// It exists because the invariant had no working test. Its sole guardian was
    /// a check asserting that a path *nothing in the test had ever written* did
    /// not exist, so deleting the page-count gate left the suite 862/862 green
    /// (`REVIEW-2026-08-14.md` A11.1). Splitting the verify-then-move pair into a
    /// named function is what lets a check drive it with a deliberately short
    /// file and a good file already at the destination — which is the exact
    /// situation the invariant exists for, and which no check could reach while
    /// the gate was one `guard` in the middle of a 500-line function.
    ///
    /// **It is defence in depth, not the closing of a hole, and saying otherwise
    /// would be this register's own recurring mistake.** A first version of this
    /// comment claimed the landing file "was never the file that was checked".
    /// That is false: the outline branch only adopts `outlined` when
    /// `PDFPageCount(outlined) == expected`, and the annotation branch re-reads
    /// `finished` and refuses on `after != expected`. Every path to `publish`
    /// already verified what it was about to publish. What this adds is a single
    /// named place where the invariant lives — which is what lets one check drive
    /// it with a deliberately short file, and what the mutant
    /// `A11.1-publishVerified-gate` perturbs.
    static func publishVerified(_ staged: URL, expecting expected: Int,
                                            to output: URL) throws {
        if let refusal = incompleteRefusal(staged, expecting: expected) {
            throw Failure.incompleteResult(refusal)
        }
        try publish(staged, to: output)
    }

    /// The whole searchable-PDF pipeline for one file, on a worker thread:
    /// strip any old text layer, recognise, then write the text layer ourselves.
    ///
    /// mac-ocr is used for recognition only. Its own `searchable-pdf` writer
    /// positions each word separately without real spaces, which costs a third
    /// of the words on extraction — see SearchableWriter for the measurements.
    ///
    /// Internal rather than private so the whole pipeline can be tested end to
    /// end. Testing only its parts let a regression ship that failed every run.
    static func makeSearchablePDF(
        file inputFile: URL,
        output: URL,
        rebuild: Bool,
        rebuildMode: Flattener.Mode,
        password: String?,
        settings: Prefs.Snapshot = .current(),
        control: RunControl,
        /// Whether recognition may go to a helper process (R40). Decided by the
        /// batch rather than here: a helper buys process-level parallelism, and
        /// with one file in the batch there is nothing to be parallel *with* —
        /// it would only pay Vision's ~0.20s start-up twice.
        useHelper: Bool = false,
        /// W42.int-s5-compress (`CompressedPage`). A host app's own lines, 1-based page to
        /// lines normalised to the page with a top-left origin: written as the layer in place
        /// of recognition's, with no text page for any page. Nil: recognition reads the pages.
        lines: [Int: [SearchableWriter.Observation]]? = nil,
        /// Where a page's ink is, for the MRC layering, where `lines` are not on it (a host's
        /// unplaced layer); same convention. Nil, or no entry for a page: its layer's lines.
        inkBoxes: [Int: [SearchableWriter.BoundingBox]]? = nil,
        /// W52.proc-pdf-kit-surface (`CompressedDocument`). With `lines`, the host's own
        /// handwritten pages whose reading goes on a page of its own after them, as
        /// recognition's do (hw-qwen), headed with `textPageReader`. Ignored without `lines`:
        /// recognition then decides its own text pages.
        textPages hostTextPages: [SearchableWriter.TextPage] = [],
        textPageReader: String = "",
        /// W42.stroke-weight-processor (`CompressedPage`). The image is a camera's photo though
        /// its file carries no camera tags (a host's own copy of it): it takes the camera route
        /// `cameraExposed` gives a tagged one. False: the tags decide.
        photographed: Bool = false,
        /// W52.proc-pdf-resume-helper. Without `lines`: pages an earlier run already recognised under the same
        /// settings, taken as they are (`Recogniser.recogniseDocument`'s `known`), and each page's recognition as it
        /// arrives, so a host can journal the document page by page. Ignored with `lines`.
        recognised: [Int: [SearchableWriter.Observation]] = [:],
        onPageRecognised: @escaping (Int, [SearchableWriter.Observation]) -> Void = { _, _ in },
        progress: @escaping (String, Double) -> Void,
        /// Called when recognition gave up on its helper process and did the
        /// document in-process instead (R40). Named for that one event rather
        /// than being a general "notice" channel, because the run report counts
        /// these — and a second, unrelated use of a general channel would
        /// silently inflate that count (R41).
        fellBack: @escaping (String) -> Void = { _ in },
        /// Called once, on the files whose pages really came out through
        /// `JBIG2.assemble` (A9.2). Same shape and same reason as `fellBack`: the
        /// run report has to describe the route taken rather than the box ticked,
        /// and `usedJBIG2` used to be a local that never left this function.
        tookJBIG2Route: @escaping () -> Void = { },
        /// Called at most once per document, when pages were published with the ink
        /// outside the recognised words stored at an eighth, or from an image file at
        /// the Photographed pages slider's step (C28, photo-pdf-size). Its own channel for the same reason `fellBack` is: this one is
        /// *logged* and that one is *counted*, and sharing either would make the report
        /// describe something other than what happened (R41).
        shrunkTextPageNote: @escaping (String) -> Void = { _ in },
        /// Called at most once per document, when pages that were already born
        /// digital were rasterised and re-recognised anyway (C29). Its own channel
        /// beside `shrunkTextPageNote` rather than sharing it.
        ///
        /// ⛔ **NOT for R41's reason, and a draft of this said it was.** R41 is about
        /// a *logged* channel against a *counted* one — which is what the comment
        /// above correctly says of `shrunkTextPageNote` against `fellBack` — and
        /// **both of these are logged**. The two closures are byte-identical and are
        /// called at adjacent unconditional `if`s, so one shared `(String) -> Void`
        /// called twice would log both lines and swallow nothing. The claim that
        /// "a shared channel would report one and swallow the other" was a
        /// **fabricated failure mode**, refuted by reading the two call sites; it is
        /// recorded here rather than deleted because a duplicate closure was added on
        /// the strength of it. What the separation is actually worth: it is free, and
        /// either channel may later grow a count or a bar of its own — at which point
        /// R41 *would* apply. Found by the adversarial review of the adoption that
        /// pushed `591d3f3`.
        digitalTextPageNote: @escaping (String) -> Void = { _ in },
        /// W52.proc-pdf-kit-surface. The passthrough's own sentence (the pages copied through,
        /// C29's routing half) on a channel of its own, for a host that reports it apart from
        /// the rasterised pages. Nil: it goes to `digitalTextPageNote`, as it always has.
        passedThroughNote: ((String) -> Void)? = nil,
        /// Called at most once per document, when pages were published with lines
        /// the recogniser read only as a garbled box (C53). Logged, like the two above.
        unreadLineNote: @escaping (String) -> Void = { _ in },
        /// Called at most once per document, when a shipped model reader failed or was
        /// stopped by its memory guard and pages kept Vision's reading (C57). Logged.
        modelFallbackNote: @escaping (String) -> Void = { _ in },
        report: @escaping (Runner.Result.Outcome, String) -> Void
    ) {
        // Shares of the wall clock, measured on a 22-page run: rebuilding and
        // compressing took 5.9s, recognition 12.8s, the text layer 0.7s. Weighting
        // by those keeps the bar roughly linear in time rather than lurching.
        func rebuildShare(_ d: Int, _ t: Int) -> Double { 0.30 * Double(d) / Double(max(t, 1)) }
        func ocrShare(_ d: Int, _ t: Int) -> Double { 0.30 + 0.63 * Double(d) / Double(max(t, 1)) }
        func layerShare(_ d: Int, _ t: Int) -> Double { 0.93 + 0.05 * Double(d) / Double(max(t, 1)) }

        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mac-ocr-gui-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }

        // The pipeline's own intermediates live in here, and nothing named after
        // the user's file ever does. They used to share `scratch` with the
        // rebuild, which keeps the input's own name — so an input called
        // text.pdf *was* the text layer, and the JBIG2 branch deleted the layer
        // it was about to merge (R27). Separating them by directory kills the
        // whole class rather than one name: renaming the intermediates would
        // only move the collision, since a dropped image called rebuilt.png is
        // wrapped to rebuilt.pdf in the same place.
        let work = scratch.appendingPathComponent("work")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            report(.failed, "Could not create a working directory: \(error.localizedDescription)")
            return
        }

        // An image input is wrapped as a one-page PDF first; everything below is
        // PDF-shaped. Without this, dropping a PNG failed with a message that
        // blamed the user's file.
        //
        // Into a directory of its own (photo-pdf-size). Wrapped into `scratch` it was
        // `scratch/<name>.pdf`, the very path the rebuild below writes to, so the
        // rebuild truncated its own source as it wrote it, and every image input
        // reported that its page numbers and title could not be carried across.
        var file = inputFile
        // An image input's all-text pages keep their tone layers finer (`mrcLayers`).
        let fromImage = PDFDocument(url: file) == nil
        // page-kinds-three. A camera's tags make every page of the image a photograph.
        let cameraExposed = fromImage && (photographed || Flattener.cameraExposed(
            CGImageSourceCreateWithURL(inputFile as CFURL, nil)
                .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }))
        if fromImage {
            let input = work.appendingPathComponent("input")
            guard (try? FileManager.default.createDirectory(
                      at: input, withIntermediateDirectories: true)) != nil,
                  let wrapped = Flattener.wrapImage(file, into: input) else {
                report(.failed, "Could not read that file as a PDF or an image.")
                return
            }
            file = wrapped
        }

        // 1. What the reader will see. Rebuilding as images is what removes an
        //    existing text layer; without it mac-ocr's would survive alongside.
        //    JBIG2 needs the per-page bitmaps too, so ask for them in the same
        //    pass rather than rendering everything twice.
        //
        //    `rebuild` gates JBIG2 as well: wanting bitmaps is not permission to
        //    re-render pages the user asked us to leave alone.
        //
        //    C23: a document that hides part of its sheet behind a crop box can
        //    take this route, but **the crop box must not exist while
        //    `qpdf --overlay` runs**. That wraps BOTH the destination's content
        //    and the stamped layer in form XObjects whose `/BBox` is the
        //    destination page's crop box, then centres that box on the media box:
        //    measured on a 612x792 page cropped to 312x400 at (100,100), the page
        //    image came out translated by (50, 96) — exactly the centring — and
        //    everything outside the crop was clipped away for good, so lifting the
        //    trim off the published copy revealed nothing.
        //
        //    So the crop goes on **after** the merge, through
        //    `JBIG2.setCropBoxes`, which is qpdf's own JSON and leaves the
        //    /JBIG2Decode streams alone. An older qpdf has no such option, and
        //    that is now the only case that takes the Flate route for its
        //    geometry — at 2.26x the bytes, measured.
        let canCarryCrop = JBIG2.merger.map { JBIG2.canSetCropBoxes(using: $0, budget: control.pdfChildBudget) } ?? false
        let wantJBIG2 = Self.wantsJBIG2(
            rebuild: rebuild, settings: settings, mode: rebuildMode,
            cropWouldBeLost: !canCarryCrop && Self.hasTrimmedPages(file, password: password))
        var visible = file
        var bitmaps: [Flattener.RebuiltPage] = []
        var encoded: [JBIG2.Page] = []
        let pngDir = scratch.appendingPathComponent("pages")
        // Bilevel PNGs that jbig2enc has already consumed and recognition has
        // still to read. Only these: the JPEGs in the same directory are the
        // picture pages' actual streams and the assembly reads them later.
        var spentBitmaps: [URL] = []
        /// C32. Index into `encoded` → the 1-bit rendering of a page kept in colour
        /// for its spot colour alone (`RebuiltPage.bilevelFallback`).
        var spotFallbacks: [Int: URL] = [:]
        /// C37. What `keptSourceStream` did: nothing, or kept the page's source
        /// stream — with the globals file it decodes against, if it has one.
        enum KeptSource { case notKept, kept(JBIG2.SourceImage) }
        var sourceJBIG2: [Int: JBIG2.SourceImage]?
        let sourceStreams = work.appendingPathComponent("source-streams")
        /// C37. What a kept stream costs its page: its own bytes, and its globals
        /// divided among the pages that decode against them.
        func keptBytes(_ image: JBIG2.SourceImage) -> Double {
            var bytes = Double(fileSize(image.data))
            if let globals = image.globals {
                let users = sourceJBIG2?.values.filter { $0.globals == globals }.count ?? 1
                bytes += Double(fileSize(globals)) / Double(max(users, 1))
            }
            return bytes
        }
        /// C37. Page `index`'s own JBIG2 stream from the user's file. Asked only of
        /// a page `Flattener` found to be that image bit for bit, and it proves the
        /// bytes as well: qpdf and CoreGraphics read the file separately, so the
        /// stream qpdf hands over is decoded again, out of a one-page file of its
        /// own, and must be the image `Flattener` compared. That catches another
        /// page's stream, and globals qpdf could only partly read.
        func keptSourceStream(page index: Int, _ page: Flattener.RebuiltPage) -> KeptSource {
            guard let qpdf = JBIG2.merger, let digest = page.sourceJBIG2Digest else {
                return .notKept
            }
            if sourceJBIG2 == nil {
                sourceJBIG2 = control.adopting { register in
                    JBIG2.sourceImages(in: file, password: password, using: qpdf,
                                       streamsInto: sourceStreams, budget: control.pdfChildBudget, register: register)
                }
            }
            // A placed image is its own size, not the rebuild's.
            let width = page.sourceJBIG2Placement?.width ?? page.pixelWidth
            let height = page.sourceJBIG2Placement?.height ?? page.pixelHeight
            guard let image = sourceJBIG2?[index], image.width == width,
                  image.height == height else { return .notKept }
            var kept = JBIG2.Page(stream: .jbig2(image.data), pixelWidth: width,
                                  pixelHeight: height, boxSize: page.boxSize)
            kept.globals = image.globals
            kept.globalsAreFlate = image.globalsAreFlate
            let check = work.appendingPathComponent("kept-check.pdf")
            defer { try? FileManager.default.removeItem(at: check) }
            guard (try? JBIG2.assemble([kept], to: check)) != nil,
                  let decoded = PDFDocument(url: check)?.page(at: 0)
                      .flatMap(Flattener.sourceBitmap(of:)),
                  Flattener.bitmapDigest(decoded) == digest else { return .notKept }
            return .kept(image)
        }
        /// C23. Where each page's crop box lands on the published sheet, for the
        /// pages whose source hid part of it. Empty on the non-rebuild route,
        /// where `compose` reads the real thing off the user's own file.
        var sourceCropBoxes: [Int: CGRect] = [:]
        /// C29. The 1-based pages of the user's own file that were born digital and
        /// got rasterised and re-recognised anyway, so their exact text came out as
        /// OCR of a picture of itself. Filled on the rebuild route only — the other
        /// route replaces nothing — and reported on the success exit, for A9.2's
        /// reason: a note about a file that failed its page-count gate describes a
        /// document nobody has.
        ///
        /// **Since the routing landed this is the RESIDUE, not the population.**
        /// Every born-digital page the walk names is asked for as a passthrough, so
        /// this list holds only the ones `flatten` could not honour — a page PDFKit
        /// hands over with no `CGPDFPage` behind it, which is the same state
        /// `renderGrey` has a fallback for. Empty on every document measured.
        var digitalTextPages: [Int] = []
        /// C29. The 1-based pages `flatten` copied through unrasterised, read back
        /// off what it actually did rather than off what it was asked for — the two
        /// differ by exactly the residue above, and reporting the request would let
        /// the note claim a passthrough that did not happen.
        var passedThroughPages: [Int] = []

        // Rebuild when there's an old text layer to strip, and also whenever
        // JBIG2 is wanted — it needs the per-page bitmaps.
        // Through `willRebuild`, not a copy of its condition. It was a copy —
        // extracted "so the prose can be checked", asserted against by six
        // checks, and called by nothing. A predicate the product does not use
        // is a duplicate of the thing under test that agrees with it by
        // construction: change the line below and every one of those checks
        // stays green while the Settings panel goes back to lying. U26 had this
        // exact shape with `Prefs.allKeys`.
        if Self.willRebuild(hasEmbeddedText: Flattener.hasEmbeddedText(file, password: password),
                            rebuild: rebuild, settings: settings, mode: rebuildMode) {
            let rebuilt = scratch.appendingPathComponent(file.lastPathComponent)
            // Always, not only for JBIG2. The page bitmaps are what recognition
            // reads now, so the pixels drawn onto the page are exactly the
            // pixels Vision is given — no second rasterisation by anyone, at
            // any resolution, which is the whole of R39 removed rather than
            // worked around. The CoreGraphics route pays one PNG per page for
            // it, on a fallback that only runs when jbig2/qpdf are missing.
            // Except a C32 page published 1-bit: Vision read its colour JPEG, the
            // same render at the same size, and the 1-bit image is its threshold.
            // And a layered scan's 1-bit page (C39): published at its mask's
            // resolution, read from `flatten`'s copy at its images', two renders of
            // one page box, so the observations, fractions of it, fit both.
            try? FileManager.default.createDirectory(at: pngDir,
                                                     withIntermediateDirectories: true)
            // C29. Which pages to keep rather than rasterise, decided BEFORE the
            // rebuild because the rebuild is what acts on it. Asked of `file` and
            // never of the rebuilt copy: the copy is a raster on almost every page,
            // so it reads "not born digital" everywhere and the question can only be
            // put to the original.
            //
            // ⚠️ This walk used to run *after* `flatten`, and the reason recorded
            // there — "a document that throws in `flatten` does not pay for a walk
            // whose answer is discarded" — is spent: the answer is now an input, so
            // it cannot be discarded. The cancellation guard is kept, and for the
            // measured reason it was added: this is a whole-document text
            // extraction, and a 600-page book cancelled at page 3 was paying 600
            // page extractions for a note nobody would ever see. Cancelled here
            // means an empty set, which is the pre-C29 behaviour, and `flatten`
            // breaks out of its own loop on the next line anyway.
            let routes: (passThrough: [Int], rasterisedExact: [Int]) = control.isCancelled
                ? ([], [])
                : Flattener.digitalPageRoutes(in: file, password: password)
            let passThrough = Set(routes.passThrough)
            do {
                bitmaps = try Flattener.flatten(
                    file, to: rebuilt, mode: rebuildMode, password: password,
                    pngDirectory: pngDir, passThrough: passThrough,
                    // C37. Only the compressed build can keep a source's stream.
                    keepSourceJBIG2: wantJBIG2 && JBIG2.isAvailable,
                    findPhotographs: settings.photographsApart,
                    cameraExposed: cameraExposed,
                    findHandwriting: settings.handwritingApart,
                    isCancelled: { control.isCancelled },
                    progress: { d, t in progress("Rebuilding page \(d) of \(t)", rebuildShare(d, t)) },
                    // Compress and discard each page as it is produced. Holding
                    // every bitmap until the end cost ~110 KB per page of
                    // scratch — 60 MB on a 600-page book, for nothing.
                    onPage: wantJBIG2 ? { page in
                        guard let jb = JBIG2.encoder else { return }
                        switch page.content {
                        case .bilevel(let png):
                            var out = scratch.appendingPathComponent(
                                String(format: "s%05d.jbig2", encoded.count))
                            // C37. The source's own stream when the rebuild is
                            // provably its image; otherwise, or on any failure
                            // to read it out, the encoder as before.
                            let kept = page.matchesSourceJBIG2
                                ? keptSourceStream(page: encoded.count, page) : .notKept
                            // adopting, not adopt: one child per page, and an
                            // unpaired adopt held every one of them for the
                            // whole batch.
                            try control.adopting { register in
                                try JBIG2.encode(png: png, to: out, using: jb,
                                                 budget: control.pdfChildBudget, register: register)
                            }
                            // Encoded even so, because the kept stream has to be
                            // no larger than this: 35 of the corpus's 4,353 kept
                            // pages were, by a few hundred bytes each. Globals are
                            // charged by the share of pages that use them.
                            // A placed stream is charged its overlay too: the ink the
                            // page draws over the image, encoded as the page would be.
                            var overlay: (stream: URL, width: Int, height: Int, rect: CGRect)?
                            if case .kept = kept, let o = page.sourceJBIG2Placement?.overlay {
                                let url = scratch.appendingPathComponent(
                                    String(format: "o%05d.jbig2", encoded.count))
                                if (try? control.adopting({ register in
                                    try JBIG2.encode(png: o.png, to: url, using: jb,
                                                     budget: control.pdfChildBudget, register: register)
                                })) != nil {
                                    overlay = (url, o.width, o.height, o.rect)
                                }
                            }
                            var source: JBIG2.SourceImage?
                            if case .kept(let image) = kept,
                               page.sourceJBIG2Placement?.overlay == nil || overlay != nil,
                               keptBytes(image) + Double(overlay.map { fileSize($0.stream) } ?? 0)
                                   <= Double(fileSize(out)) {
                                try? FileManager.default.removeItem(at: out)
                                out = image.data; source = image
                            } else {
                                overlay = nil
                            }
                            // Not deleted here any more: recognition has still
                            // to read it. It goes once the observations are in
                            // hand, which costs ~110 KB a page of scratch until
                            // then — 60 MB on a 600-page book, and no longer
                            // "for nothing".
                            spentBitmaps.append(png)
                            var entry = JBIG2.Page(
                                stream: .jbig2(out), pixelWidth: page.pixelWidth,
                                pixelHeight: page.pixelHeight, boxSize: page.boxSize)
                            entry.globals = source?.globals
                            entry.globalsAreFlate = source?.globalsAreFlate ?? false
                            if source != nil, let placed = page.sourceJBIG2Placement {
                                entry.placement = (placed.rect, placed.width, placed.height,
                                                   placed.flipped)
                                entry.overlay = overlay
                            }
                            encoded.append(entry)
                        case .jpeg(let jpeg):
                            if let fallback = page.bilevelFallback {
                                spotFallbacks[encoded.count] = fallback
                            }
                            encoded.append(JBIG2.Page(
                                stream: .jpeg(jpeg), pixelWidth: page.pixelWidth,
                                pixelHeight: page.pixelHeight, boxSize: page.boxSize,
                                // Carried through, or the merge declares a
                                // three-channel stream as /DeviceGray.
                                isColour: page.isColour))
                        case .passthrough:
                            // C29 (B). An entry with no stream, so this array
                            // stays dense and indexed by page the way `bitmaps`
                            // is. Until 2026-08-25 this appended nothing, and
                            // the gap was what made `encoded.count ==
                            // bitmaps.count` fail below and took the whole
                            // document down the Flate route — measured at 3.13x
                            // the bytes on `1954 - Why.pdf`, nine tenths of it
                            // the MRC re-layering that lives inside the JBIG2
                            // branch rather than the compression itself.
                            //
                            // Density is not a nicety here. The MRC loop reads
                            // `byPage[index + 1]` and `source.page(at: index)`
                            // off this array's own indices, so a short `encoded`
                            // would layer one page's word boxes onto another's
                            // pixels from the passthrough page onward.
                            // `JBIG2.assemble` refuses a page it cannot draw and
                            // `JBIG2.splice` puts it back afterwards, out of the
                            // user's own file.
                            //
                            // 0 pixels because there is no bitmap: `pixelWidth`
                            // and `pixelHeight` size an image XObject, and this
                            // page has none. `boxSize` is real, and is the page
                            // box `Flattener` measured.
                            encoded.append(JBIG2.Page(
                                stream: .passthrough, pixelWidth: 0,
                                pixelHeight: 0, boxSize: page.boxSize))
                        }
                    } : nil)
                visible = rebuilt
                // C23. `compose` reads its boxes from `visible`, which is now the
                // rebuilt copy and carries only a media box — so its "media box
                // for what is kept, crop box for what is shown" was writing the
                // same rectangle twice. These are the source's, in the rebuilt
                // page's own space, keyed the way `compose` numbers pages.
                for (index, page) in bitmaps.enumerated() {
                    if let crop = page.sourceCropBox { sourceCropBoxes[index + 1] = crop }
                }
                // C29. What HAPPENED, read off the array `flatten` returned, not
                // what was asked for a few lines above. The two differ by exactly
                // the pages the passthrough could not be honoured on, and both are
                // reported — the first as a passthrough, the second as the loss this
                // entry was opened for, because a page that fell back to rasterising
                // has had its exact text replaced and invariant 1's words are "must
                // report it". No second walk of the document: the request is already
                // in hand and the outcome is a field on each entry.
                passedThroughPages = bitmaps.enumerated().compactMap { index, page in
                    if case .passthrough = page.content { return index + 1 }
                    return nil
                }
                // Plus the short pages that kept exact text but drew an image, which
                // `bornDigitalVerdict` rebuilds rather than trust (C29, 2026-09-25).
                digitalTextPages = passThrough.subtracting(passedThroughPages)
                    .union(routes.rasterisedExact).sorted()
            } catch {
                // Same as below: a cancelled jbig2 child surfaces here as a
                // throw, and is a cancellation, not a broken file.
                if control.isCancelled { report(.cancelled, "Cancelled."); return }
                report(.failed, "Could not rebuild page images: \(error.localizedDescription)")
                return
            }
        }
        if control.isCancelled { report(.cancelled, "Cancelled."); return }

        // 2. Recognise it. Coordinates must come from the same pages we draw —
        //    and now they provably do: the bitmaps `flatten` produced are the
        //    images Vision reads, rather than a PDF re-rasterised by something
        //    else at a resolution of its own choosing. That round trip is what
        //    R39 was, and what U25's DPI negotiation existed to survive. A raised
        //    1-bit page is read twice, its copy at its images' resolution for the
        //    lines and the page itself for their words (`recognisePage(at:)`, C39).
        let pageTotal = bitmaps.isEmpty ? PDFPageCount(visible) : bitmaps.count
        progress("Recognising page 0 of \(max(pageTotal, 0))", ocrShare(0, pageTotal))
        // `var` only because `adopting` takes a closure and Swift will not let one
        // initialise a `let` declared outside it. Assigned exactly once.
        var byPage: [Int: [SearchableWriter.Observation]] = [:]
        var modelFellBack: [(page: Int, why: String)] = []
        if let lines {
            byPage = lines
        } else { do {
            // `adopting`, not a bare `adopt`: the helper is a child, and quitting
            // the app must not leave it running (U2). One adoption for one
            // process, released structurally on the way out — the pairing the
            // JBIG2 route had to learn after leaking one per page.
            try control.adopting { register in
                byPage = try Recogniser.recogniseDocument(
                    visible: visible, bitmaps: bitmaps, settings: settings,
                    password: password, useHelper: useHelper,
                    isCancelled: { control.isCancelled },
                    onPage: { done, total in
                        progress("Recognising page \(done) of \(max(total, done))",
                                 ocrShare(done, total))
                    },
                    register: register,
                    onFallback: fellBack,
                    onModelFallback: { modelFellBack.append((page: $0, why: $1)) },
                    known: recognised,
                    onPageRecognised: onPageRecognised)
            }
        } catch {
            // A cancellation surfaces here as a throw, exactly as it does from the
            // rebuild above, and is a cancellation rather than a broken file.
            if control.isCancelled { report(.cancelled, "Cancelled."); return }
            report(.failed, "Could not recognise the pages: \(error.localizedDescription)")
            return
        } }
        if control.isCancelled { report(.cancelled, "Cancelled."); return }
        if !modelFellBack.isEmpty {
            let byPage = modelFellBack.sorted { $0.page < $1.page }
            var reasons: [(page: Int, why: String)] = []
            for f in byPage where !reasons.contains(where: { $0.why == f.why }) { reasons.append(f) }
            let pages = byPage.map(\.page)
            modelFallbackNote("The model reader did not read "
                + (pages.count == 1 ? "page \(pages[0]), which keeps" : "\(pages.count) pages ("
                    + pages.prefix(10).map(String.init).joined(separator: ", ")
                    + (pages.count > 10 ? ", …" : "") + "), which keep")
                + " Vision's reading. " + reasons.prefix(3).map { "Page \($0.page): \($0.why)." }
                    .joined(separator: " "))
        }
        // hw-qwen. The handwritten pages whose reading goes on a page of its own, read now,
        // while the files `recognisePage(at:)` left beside the bitmaps are there.
        // A host's own lines are its whole layer: it adds only the text pages it hands in.
        let textPages = lines == nil ? Recogniser.textPages(of: bitmaps) : hostTextPages
        // The bilevel bitmaps have been read and compressed; nothing wants them
        // again. Deliberately not the whole directory — the picture pages' JPEGs
        // sit beside them and are the streams the assembly is about to embed.
        // Their grey renders too, read for words only (C50).
        for png in spentBitmaps {
            try? FileManager.default.removeItem(at: png)
            try? FileManager.default.removeItem(at: png.deletingPathExtension()
                .appendingPathExtension(String(Recogniser.greySuffix.dropFirst())))
            try? FileManager.default.removeItem(at: png.deletingPathExtension()
                .appendingPathExtension(String(Recogniser.readSuffix.dropFirst())))
        }

        // 3. Write the PDF. The destination was reserved up front, so two inputs
        //    with the same base name cannot collide here.
        let staged = work.appendingPathComponent("staged.pdf")

        // Carried out of the annotation step and onto the success line, because that is
        // what the run report keeps. See the transplant call below.
        var marksNote: String?
        // A13.2. Set when every page came back with no observations at all.
        var emptyDocumentNote: String?
        // C35. Set when the outline could not be written after the splice.
        var outlineNote: String?
        // C48. Set when the page labels and title could not be written.
        var infoNote: String?
        // hw-qwen. Which handwritten pages were given a text page.
        var textPageNote: String?

        // Read the expected page count now, while everything still exists. The
        // scratch intermediates get deleted as they're spent, so asking later
        // returned -1 for a file that had just been removed.
        let expected = PDFPageCount(visible)
        guard expected > 0 else {
            report(.failed, "Could not read the rebuilt PDF to check it.")
            return
        }

        // Declared out here so the *success* exit can see it: the report counts
        // files whose published copy carries JBIG2 streams, and a file that took
        // the route and then failed did not publish anything (A9.2).
        var tookJBIG2 = false
        // C28, and out here for A9.2's reason rather than a new one. The layering
        // loop below knows which pages were stored at an eighth, but a document that
        // reaches that loop and then fails its text-layer or page-count gate publishes
        // nothing — and a note about degraded pages in a file that does not exist is
        // the same false claim A9.2 removed from the JBIG2 count.
        var shrunkTextPageMessage: String?

        do {
            // A page the recogniser never reported would compose as a page with
            // no text, pass the page-count check, and publish as a success.
            // `recogniseDocument` records every page it visits, empty array and
            // all, so a gap here means a page was skipped rather than blank —
            // which is now a bug in our own loop rather than in a subprocess's
            // output, and is still worth refusing to publish over.
            let missing = SearchableWriter.missingPages(in: byPage, of: pageTotal)
            if !missing.isEmpty {
                let shown = missing.prefix(5).map(String.init).joined(separator: ", ")
                report(.failed, "The recogniser returned nothing for page(s) "
                    + shown + (missing.count > 5 ? " …" : "")
                    + " of \(pageTotal); nothing was written.")
                return
            }

            // A13.2. `recogniseDocument` records `[]` for a blank page so
            // `missingPages` can tell a skip from a blank (C12) — and nothing
            // checked the *other* side: a document where **every** page came back
            // empty published as a success with `message=""`, 0 characters, no note
            // anywhere.
            //
            // Right for a genuinely blank scan. **Wrong for R56 and R57, both open
            // and both on the default route**: a pale drawing erased, or a page
            // blobbed to solid black, produces exactly this signature, and on a
            // one-page document the user is told it succeeded and told nothing else.
            //
            // The sibling already answers this question — `writeEmbeddedText`
            // reports "N page(s) carry an image with no text and were not read",
            // with the comment "Invariant 1: this path can drop a page, so it says
            // which." Same question, answered in one route and not the other, which
            // is C20's shape. A note on success rather than a failure, because a
            // blank page is a legitimate thing to find and refusing to publish would
            // make an empty scan unprocessable.
            //
            // C29: over the pages that were RECOGNISED, not over all of them. A
            // passed-through page is recorded as `[]` so `missingPages` can tell it
            // from a skip, and reading those empties as "no text was found" would
            // put a false alarm about pale drawings on a page that came out perfect
            // — worst of all on an all-passthrough document, where every entry is
            // empty and nothing was rasterised at all. An empty `recognised` set is
            // that case, and it gets no note: nothing was read because nothing
            // needed reading.
            // A page whose reading follows on a text page (handwriting, or a host's unplaced reading) has text, even
            // with none on the scan (S-348).
            let recognised = Set(byPage.keys).subtracting(passedThroughPages)
            let withTextPage = Set(textPages.map(\.page))
            if !recognised.isEmpty,
               recognised.allSatisfy({ (byPage[$0]?.isEmpty ?? true) && !withTextPage.contains($0) }) {
                // `recognised.count`, not `pageTotal`: the two are the same number on
                // every document with no passthrough page in it — which is every
                // document this string has ever been shown on — and on a mixed one
                // the count that belongs in the sentence is the number of pages the
                // sentence is about.
                emptyDocumentNote = recognised.count == 1
                    ? "no text was found on the page — if it is not blank, the page "
                        + "image may have been reduced to nothing (see the release notes "
                        + "on pale drawings and tonal plates)"
                    : "no text was found on any of its \(recognised.count) pages — if they are "
                        + "not blank, the page images may have been reduced to nothing "
                        + "(see the release notes on pale drawings and tonal plates)"
            }

            // Held locally, not read back off a static: files run concurrently,
            // and a shared static let the next file's compose erase this one's
            // losses before they were reported. See BUGS.md C8.
            var unplaced: [SearchableWriter.Unplaced] = []

            // JBIG2 route: text layer on its own, page images compressed by
            // jbig2enc, merged by qpdf. Roughly a third the size of the
            // CoreGraphics route at the same resolution.
            // Whether the published file carries JBIG2 image streams. The two
            // routes carry the outline across by different means, so this
            // decides which one runs.
            var usedJBIG2 = false

            // Read once. The JBIG2 route writes it into the assembled PDF's
            // catalogue; the Flate route hands it back to PDFKit afterwards.
            let outline = SearchableWriter.readOutline(from: inputFile, password: password)

            // C29 (B). The pages whose pixels are their own, read off `encoded`
            // itself rather than off `passedThroughPages` beside it. The two
            // hold the same numbers — both are derived from `bitmaps`, one page
            // per entry — and deriving the JBIG2 route's copy from the array the
            // route actually assembles means there is no second place for it to
            // be true. Two arrays that must agree is the shape R23, R29 and C20
            // are each made of.
            let carriedThrough = encoded.indices
                .filter { encoded[$0].stream.isPassthrough }
                .map { $0 + 1 }

            // `outline.isEmpty || carriedThrough.isEmpty` was C29 (B)'s one
            // refusal. `JBIG2.splice` runs `qpdf --empty --pages`, which drops
            // the `/Outlines` tree, so an outline written into the
            // assembled file would be lost — and the assembled file has no page
            // for an entry that points AT the passthrough page. Since C35 the
            // outline is written onto the spliced file instead, where every page
            // exists; only a qpdf too old for a JSON update still sends such a
            // document down the Flate route, correct and larger.
            //
            // `encoded.count > carriedThrough.count` because `assemble` refuses
            // an empty page list, and an all-passthrough document would hand it
            // one. That document needs no JBIG2 anyway — there is nothing on it
            // to compress — and since C43 it has its own branch below.
            //
            // C29 (B)'s SECOND refusal, and it prevents a REGRESSION rather than
            // buying bytes: a spliced page arrives with the source's own
            // `/Annots` still on it (measured — `qpdf --empty --pages` carries
            // the key and the `/Highlight` behind it), so `Annotations.transplant`
            // would add a second copy of every mark and then refuse the whole
            // document over its own count check. Its comment there says that case
            // is "not reachable from the pipeline, where a staged rebuild starts
            // with no annotations at all", and the splice is what would have made
            // it reachable. So a document with a reader's mark on a
            // born-digital page keeps today's route, and its marks arrive exactly
            // once. Asked only when there is a passthrough page and only of those
            // pages: it opens the file with PDFKit, and a document with no
            // passthrough page must not pay for a question about none.
            //
            // ⛔ NOT gated on `settings.preserveAnnotations`, and a draft of this
            // was. `preserveAnnotations` is absent from `Prefs.register`'s
            // dictionary, so it reads FALSE by default — and with the guard behind
            // it, the shipped default took the splice whatever was on the page and
            // published the source's own `/Annots` on it, where BOTH routes
            // stripped them before (`compose` draws content, not annotations;
            // `assemble` hand-writes three keys). That is a behaviour change
            // nobody asked for and nothing reports. Found by the adversarial
            // review of this diff.
            //
            // The alternative — stripping `/Annots` off the spliced pages so the
            // transplant is the only writer — is better and is not this commit:
            // it puts another qpdf JSON pass on the publish path, which is where
            // C23 bit twice.
            //
            // C35 lifted the outline refusal wherever qpdf takes a JSON update, the
            // same capability `canCarryCrop` asks about: `JBIG2.setOutline` writes
            // the outline onto the spliced file. Refused, every JSTOR download
            // (born-digital cover, article outline) took the Flate route at 6-9x
            // the bytes.
            if wantJBIG2, encoded.count == expected,
               encoded.count == bitmaps.count,
               outline.isEmpty || carriedThrough.isEmpty || canCarryCrop,
               !Annotations.anyCopiableMark(in: file, password: password,
                                            onPages: carriedThrough),
               encoded.count > carriedThrough.count, let qpdf = JBIG2.merger {
                usedJBIG2 = true
                // C47: counted even when every page is kept as its source drew it and
                // nothing is assembled. Such a file took this route, not the Flate one,
                // and the report's other answer is that its pages are Flate compressed.
                tookJBIG2 = true

                // Re-layer the picture pages now that the recogniser has said
                // where the words are.
                //
                // This has to happen here and not in `flatten`, which runs
                // before OCR and so does not yet know. The alternative — running
                // the recogniser inside `flatten` — would recognise every
                // document twice, and the whole point of doing this after the
                // fact is that the boxes already exist.
                //
                // Every failure is a no-op that leaves the page's existing JPEG
                // in place. MRC is an improvement on a working page, never a
                // requirement, and a page that costs more is a far better
                // outcome than one that fails or draws wrong.
                // C47. The source with the text taken off the pages that keep their
                // own drawing, which the splice below takes them from.
                let textless = work.appendingPathComponent("textless.pdf")
                // `file`, not `inputFile`, for the annotation transplant's reason
                // below: PDFKit cannot open a JPEG, so a dropped image skipped this
                // whole loop and kept its full-size JPEG (photo-pdf-size: 831 KB).
                if let jb = JBIG2.encoder,
                   let source = Flattener.open(file, password: password) {
                    var relayered = 0, savedBytes = 0
                    // What layering saved on each page, for C47 to take back.
                    var layeredSaving: [Int: Int] = [:]
                    // C28. The pages this loop publishes with their tone layers at an
                    // eighth because `pageIsAllText()` accepted them. Collected here
                    // and not inside `mrcLayers`, because the layering is only a
                    // proposal until the `after < before` guard below adopts it — a
                    // page whose layers came out larger keeps its JPEG and loses
                    // nothing, and reporting it would be a false alarm.
                    var shrunkTextPages: [(page: Int, inkOutside: Double?)] = []
                    for index in encoded.indices {
                        if control.isCancelled { break }
                        // Any picture page, grey or colour. A bilevel page is
                        // already cheaper than MRC could be and is skipped.
                        //
                        // R49. Colour pages were excluded here because their
                        // layers had not been measured, and that exclusion was
                        // the whole of a 14x inflation: an Internet Archive scan
                        // of a 1971 monograph renders with its paper at luminance
                        // 148 and a grey-green cast, which reads as colour on the
                        // page, so all 568 text pages were kept in colour — and
                        // colour was exactly the case that could not be layered.
                        // 31 MB in, 437 MB out, every page a full-resolution
                        // three-channel JPEG.
                        //
                        // Layering is the right answer rather than re-routing
                        // those pages: whether that scan's cast is paper or ink
                        // cannot be told from its luminance histogram — measured,
                        // a flat-tinted plate with a dark subject on it is
                        // indistinguishable from it on every tonal signal — so a
                        // detector change would have to guess. This does not
                        // guess. It keeps the page's colour, keeps its
                        // RECOGNISED text at full resolution in the stencil, and is
                        // taken only when it is measurably smaller.
                        //
                        // ⛔ That said "keeps its text at full resolution" until
                        // 2026-08-19, and the qualifier is C28: the stencil holds
                        // only what Vision boxed, so a line the recogniser missed
                        // is stored at the background factor instead — 1/8 on a
                        // page `pageIsAllText()` accepts. Measured over 13 corpus
                        // pages, 7 were losing whole lines that way. Nothing about
                        // this R49 decision changes; the sentence was just wider
                        // than the truth.
                        guard case .jpeg(let existing) = encoded[index].stream,
                              let page = source.page(at: index),
                              let boxes = inkBoxes?[index + 1] ?? byPage[index + 1]?.map({ $0.boundingBox }),
                              !boxes.isEmpty else { continue }
                        // A2.4. `Data(contentsOf:).count` read the whole file
                        // into memory to learn its size, on the per-page path,
                        // while `sizeNote` two hundred lines away answers the
                        // same question from the file's attributes — C20's shape,
                        // with the expensive copy on the hot side. `fileSize`
                        // is the one definition now.
                        let before = fileSize(existing)
                        guard let layers = Flattener.mrcLayers(
                            for: page, boxes: boxes, into: pngDir,
                            stem: String(format: "m%05d", index + 1),
                            backgroundDownsample: settings.photoDetail.downsample,
                            inColour: encoded[index].isColour,
                            fromImage: fromImage ? settings.imageDetail : nil,
                            photographed: cameraExposed)
                        else { continue }
                        let stencil = pngDir.appendingPathComponent(
                            String(format: "m%05d.jbig2", index + 1))
                        // C28. The mark layer's stencil, encoded like the page's.
                        let markStencil = layers.marks.map { _ in
                            pngDir.appendingPathComponent(String(format: "k%05d.jbig2", index + 1))
                        }
                        let pngs = [layers.mask] + (layers.marks.map { [$0.mask] } ?? [])
                        let layered = [stencil, layers.background, layers.foreground]
                            + (layers.marks.map { [$0.tone] } ?? []) + (markStencil.map { [$0] } ?? [])
                        do {
                            try control.adopting { register in
                                try JBIG2.encode(png: layers.mask, to: stencil,
                                                 using: jb, budget: control.pdfChildBudget, register: register)
                            }
                            if let marks = layers.marks, let markStencil {
                                try control.adopting { register in
                                    try JBIG2.encode(png: marks.mask, to: markStencil,
                                                     using: jb, budget: control.pdfChildBudget, register: register)
                                }
                            }
                        } catch {
                            for u in pngs + layered { try? FileManager.default.removeItem(at: u) }
                            continue
                        }
                        for u in pngs { try? FileManager.default.removeItem(at: u) }
                        let after = layered.reduce(0) { $0 + fileSize($1) }
                        // Three layers are not always cheaper than one image —
                        // a page of dense halftone with a caption under it can
                        // come out larger. Keep whichever is smaller rather than
                        // assuming, and say so in the log.
                        guard after < before else {
                            for u in layered { try? FileManager.default.removeItem(at: u) }
                            continue
                        }
                        encoded[index] = JBIG2.Page(
                            stream: .mrc(JBIG2.Page.MRC(
                                mask: stencil,
                                background: layers.background,
                                foreground: layers.foreground,
                                backgroundWidth: layers.backgroundWidth,
                                backgroundHeight: layers.backgroundHeight,
                                foregroundWidth: layers.foregroundWidth,
                                foregroundHeight: layers.foregroundHeight,
                                // The layers', not the page's: a colour page
                                // whose colour render failed is layered in grey.
                                isColour: layers.isColour,
                                // Finer than the page on a layered scan (C39).
                                maskWidth: layers.maskWidth,
                                maskHeight: layers.maskHeight,
                                marks: layers.marks.flatMap { marks in
                                    markStencil.map {
                                        JBIG2.Page.MRC.Marks(tone: marks.tone, mask: $0,
                                                             width: marks.width,
                                                             height: marks.height,
                                                             rect: marks.rect)
                                    }
                                })),
                            pixelWidth: encoded[index].pixelWidth,
                            pixelHeight: encoded[index].pixelHeight,
                            boxSize: encoded[index].boxSize,
                            isColour: encoded[index].isColour)
                        try? FileManager.default.removeItem(at: existing)
                        relayered += 1
                        savedBytes += before - after
                        layeredSaving[index] = before - after
                        if layers.shrunkAsAllText {
                            shrunkTextPages.append((index + 1, layers.inkOutsideText))
                        }
                    }
                    // C32. A page kept in colour only for its spot colour goes back
                    // to 1-bit, its answer before C32, when the colour costs more
                    // than `spotColourPriceLimit` times that. After the layering,
                    // because the layers are what it would cost.
                    for (index, png) in spotFallbacks.sorted(by: { $0.key < $1.key }) {
                        if control.isCancelled { break }
                        let streams: [URL]
                        switch encoded[index].stream {
                        case .jpeg(let u): streams = [u]
                        case .mrc: streams = encoded[index].stream.urls
                        default: continue
                        }
                        let out = pngDir.appendingPathComponent(
                            String(format: "f%05d.jbig2", index + 1))
                        do {
                            try control.adopting { register in
                                try JBIG2.encode(png: png, to: out, using: jb,
                                                 budget: control.pdfChildBudget, register: register)
                            }
                        } catch { continue }
                        let colour = streams.reduce(0) { $0 + fileSize($1) }
                        let bilevel = fileSize(out)
                        guard Flattener.spotColourTooDear(colour: colour,
                                                          bilevel: bilevel) else {
                            try? FileManager.default.removeItem(at: out)
                            continue
                        }
                        if case .mrc = encoded[index].stream { relayered -= 1 }
                        savedBytes += colour - bilevel
                        encoded[index] = JBIG2.Page(
                            stream: .jbig2(out), pixelWidth: encoded[index].pixelWidth,
                            pixelHeight: encoded[index].pixelHeight,
                            boxSize: encoded[index].boxSize)
                        for u in streams { try? FileManager.default.removeItem(at: u) }
                        shrunkTextPages.removeAll { $0.page == index + 1 }
                    }
                    // C47. A page whose own drawing costs no more than what the loops
                    // above made of it keeps that drawing, its text taken out, and is
                    // stamped with the text layer like any other page. A layered scan's
                    // JPX layers came out as a JPEG and a stencil 1.6x their size:
                    // Berendzen 166,716 -> 254,769 B. Only on a sheet the layer lands on
                    // as it lands on the rebuild, which `textlessCopy` decides from the
                    // page's own dictionary. Not C37's pages, whose stream it already
                    // kept or found dearer. And only a page that draws from the copy
                    // exactly what it drew from the source, and reads no text there.
                    if canCarryCrop {
                        var budgets: [Int: Int] = [:]
                        for index in encoded.indices
                        where !bitmaps[index].matchesSourceJBIG2 && !encoded[index].stream.isFromSource {
                            budgets[index + 1] = encoded[index].stream.urls.reduce(0) {
                                $0 + fileSize($1)
                            } + (encoded[index].overlay.map { fileSize($0.stream) } ?? 0)
                        }
                        let stripped = budgets.isEmpty ? [:] : ((try? control.adopting { register in
                            try JBIG2.textlessCopy(of: file, password: password, budgets: budgets,
                                                   to: textless, using: qpdf, budget: control.pdfChildBudget, register: register)
                        }) ?? [:])
                        var kept = 0, keptSaving = 0
                        if !stripped.isEmpty, let copy = PDFDocument(url: textless) {
                            for (number, cost) in stripped.sorted(by: { $0.key < $1.key }) {
                                if control.isCancelled { break }
                                let alike: Bool = autoreleasepool {
                                    guard let a = source.page(at: number - 1),
                                          let b = copy.page(at: number - 1),
                                          (b.string ?? "").trimmingCharacters(
                                              in: .whitespacesAndNewlines).isEmpty
                                    else { return false }
                                    return Flattener.drawsAlike(a, b)
                                }
                                guard alike else { continue }
                                let index = number - 1
                                if case .mrc = encoded[index].stream {
                                    relayered -= 1
                                    savedBytes -= layeredSaving[index] ?? 0
                                }
                                keptSaving += (budgets[number] ?? cost) - cost
                                for u in encoded[index].stream.urls {
                                    try? FileManager.default.removeItem(at: u)
                                }
                                encoded[index] = JBIG2.Page(
                                    stream: .sourcePage, pixelWidth: encoded[index].pixelWidth,
                                    pixelHeight: encoded[index].pixelHeight,
                                    boxSize: encoded[index].boxSize)
                                shrunkTextPages.removeAll { $0.page == number }
                                kept += 1
                            }
                        }
                        if kept > 0 {
                            progress("Kept \(kept) page\(kept == 1 ? "" : "s") as the original "
                                     + "drew \(kept == 1 ? "it" : "them"), saving "
                                     + "\(keptSaving / 1024) KB", layerShare(0, 1))
                        } else {
                            try? FileManager.default.removeItem(at: textless)
                        }
                    }
                    if relayered > 0 {
                        progress("Layered \(relayered) picture page"
                                 + "\(relayered == 1 ? "" : "s"), saving \(savedBytes / 1024) KB",
                                 layerShare(0, 1))
                    }
                    // C28, and it is invariant 1 rather than a nicety. `progress` above
                    // is a transient stage label that never reaches the log; the string
                    // built here goes to the run report, which is the only record that
                    // outlives the window. Held, not sent: the success exit sends it.
                    if !shrunkTextPages.isEmpty {
                        shrunkTextPageMessage = Self.shrunkTextPageSummary(
                            shrunkTextPages, storedAt: fromImage ? settings.imageDetail.fraction : "an eighth")
                    }
                }
                let textLayer = work.appendingPathComponent("text.pdf")
                unplaced = try SearchableWriter.compose(
                    visible: visible, observations: byPage, to: textLayer,
                    drawImages: false, password: password,
                    joinHyphenated: settings.joinHyphenated,
                    // No crop boxes (C42): the merge would centre them on the
                    // media box and move the text. `setCropBoxes` adds them after.
                    isCancelled: { control.isCancelled },
                    progress: { d, t in progress("Writing text layer \(d) of \(t)",
                                                 layerShare(d, t)) })

                // Check the *layer* here, not just the finished file.
                //
                // The guard below compares `produced == expected`, and on this
                // route `produced` is the page count of the images PDF the merge
                // ran on — which comes from `encoded`, already known to match,
                // plus the passthrough pages the splice put back, which is
                // checked where the splice happens. `qpdf --overlay` stamps as many layer pages as
                // it has onto the images and leaves the rest bare, so a text
                // layer that stopped short published a full-length, perfectly
                // valid PDF whose later pages simply had no text, and the
                // page-count check waved it through. Invariant 1: page count is
                // not sufficient verification.
                // Cancellation can arrive between composition and this page-count
                // check. Report it before checking the file.
                if control.isCancelled { report(.cancelled, "Cancelled."); return }
                let layerPages = PDFPageCount(textLayer)
                guard layerPages == expected else {
                    report(.failed, "The text layer covered \(layerPages) of "
                        + "\(expected) pages; nothing was written.")
                    return
                }

                progress("Compressing pages", 0.98)

                // The Flate rebuild was only needed for recognition and for the
                // text layer's geometry; both are done, and it is the largest
                // thing in scratch.
                try? FileManager.default.removeItem(at: visible)

                let imagesOnly = work.appendingPathComponent("images.pdf")
                // Into the catalogue here, not through PDFKit afterwards:
                // qpdf --overlay keeps this file's catalogue, and a PDFKit
                // rewrite would re-encode every image stream and throw the
                // compression away. See BUGS.md R19.
                //
                // C29 (B). Without the passthrough pages, which `assemble`
                // refuses: it hand-writes an image XObject per page and a
                // born-digital page's content is fonts and operators in the
                // user's own file. `splice` puts them back below, so this file is
                // short by exactly `carriedThrough.count` pages and is not what
                // gets published.
                // C35. Not with a passthrough page: this file is short, so the
                // outline's page numbers would land one page out, and the splice
                // would drop it anyway. `setOutline` writes it after the splice.
                // C47. Nor with a page kept as its source drew it, which is spliced
                // the same way; and with no page left to assemble, nothing is.
                let keptSource = encoded.indices.filter {
                    if case .sourcePage = encoded[$0].stream { return true }
                    return false
                }.map { $0 + 1 }
                let fromSource = (carriedThrough + keptSource).sorted()
                let assembled = encoded.filter { !$0.stream.isFromSource }
                if !assembled.isEmpty {
                    try JBIG2.assemble(assembled, outline: fromSource.isEmpty ? outline : [],
                                       to: imagesOnly)
                }
                for page in encoded { for u in page.stream.urls { try? FileManager.default.removeItem(at: u) } }
                // C37. The kept streams and their globals, which the loop above
                // may have shared between pages and so did not own one by one.
                try? FileManager.default.removeItem(at: sourceStreams)
                // C29 (B). The born-digital pages back in their own places,
                // straight out of the user's file: qpdf copies a page object as
                // it stands, so the page keeps its fonts, its own images, its
                // `/Rotate` and its boxes, with nothing scaled and nothing
                // re-encoded. `imagesForLayer` is what the merge runs on.
                // C47. Out of the copy with the kept pages' text taken off when there
                // are any: it holds every other page as the user's file does, and it
                // is decrypted, so it needs no password.
                var imagesForLayer = imagesOnly
                let spliced = work.appendingPathComponent("spliced.pdf")
                if !fromSource.isEmpty {
                    let pagesFrom = keptSource.isEmpty ? file : textless
                    try control.adopting { register in
                        try JBIG2.splice(source: pagesFrom,
                                         password: keptSource.isEmpty ? password : nil,
                                         into: assembled.isEmpty ? pagesFrom : imagesOnly,
                                         passthrough: fromSource,
                                         pageCount: expected, to: spliced,
                                         using: qpdf, budget: control.pdfChildBudget, register: register)
                    }
                    // Invariant 1, and this is the one thing an interleave gets
                    // wrong silently: a page list that names the wrong ranges
                    // produces a perfectly valid PDF whose pages are in the
                    // wrong order. A count that is wrong proves it; a count that
                    // is right does not prove the order, which is what the
                    // published-page-1 check in `Tests/main.swift` is for.
                    let splicedPages = PDFPageCount(spliced)
                    guard splicedPages == expected else {
                        report(.failed, "Putting the original pages back covered "
                            + "\(splicedPages) of \(expected) pages; nothing was "
                            + "written.")
                        return
                    }
                    // C35. Onto the spliced file, before the merge: `overlay` keeps
                    // its base file's catalogue. Best effort, like the Flate route's
                    // `copyOutline`: an outline is worth having, never worth the
                    // OCR, and `setOutline` leaves the file untouched when it fails.
                    // Said, though: the Flate route this replaces kept the outline.
                    do {
                        try control.adopting { register in
                            try JBIG2.setOutline(outline, in: spliced, using: qpdf,
                                                 budget: control.pdfChildBudget, register: register)
                        }
                    } catch {
                        outlineNote = "the original's outline could not be carried "
                            + "across, so this copy has none"
                    }
                    imagesForLayer = spliced
                }
                // Registered so Cancel can interrupt the merge, which is the slow
                // step on a large book and used to leave Cancel looking dead.
                //
                // C29 (B). The passthrough pages are left out of the merge on
                // both sides. They have no observations to stamp — a page that
                // kept its own text must not be given a second layer — and
                // qpdf's stamping is not free: C23 measured it wrapping the
                // destination's content in a form XObject whose `/BBox` is the
                // page's crop box and centring that on the media box, which
                // moved a cropped page by (50, 96). A spliced page carries the
                // source's own crop box, so it is exactly the page that would
                // move.
                let stampedPages = (1...max(expected, 1))
                    .filter { !carriedThrough.contains($0) }
                try control.adopting { register in
                    try JBIG2.overlay(text: textLayer, onto: imagesForLayer,
                                      to: staged, using: qpdf,
                                      pages: carriedThrough.isEmpty ? nil : stampedPages,
                                      budget: control.pdfChildBudget, register: register)
                }
                // C23. Last, and it has to be last — see `setCropBoxes`. Empty
                // for the overwhelming majority of documents, which is a `return`
                // on the first line rather than three more processes.
                //
                // C29 (B). Not for a passthrough page. Its crop box came through
                // the splice on the page object itself, which is the source's own
                // and is right by construction; the rect in this map is measured
                // on the *rebuilt* sheet, whose media box was normalised to the
                // origin, so applying it to a page whose own media box is not at
                // the origin would shift the crop. Passing through means keeping
                // what the source had.
                try control.adopting { register in
                    try JBIG2.setCropBoxes(
                        sourceCropBoxes.filter { !fromSource.contains($0.key) },
                        in: staged, using: qpdf, budget: control.pdfChildBudget, register: register)
                }
                try? FileManager.default.removeItem(at: imagesOnly)
                try? FileManager.default.removeItem(at: spliced)
                try? FileManager.default.removeItem(at: textless)
                try? FileManager.default.removeItem(at: textLayer)
            } else if expected > 0, passedThroughPages == Array(1...expected),
                      outline.isEmpty || canCarryCrop,
                      !Annotations.anyCopiableMark(in: file, password: password,
                                                   onPages: passedThroughPages),
                      let qpdf = JBIG2.merger {
                // C43. Every page passes through, so the source's own pages are the
                // whole output, copied by qpdf as the splice copies them. The Flate
                // route below redraws them through Quartz, which on Surani dropped
                // its Type 3 chart labels and its ToUnicode maps and re-encoded its
                // JPEGs as Flate: 18.4 MB in, 33.1 MB out. The same refusals as the
                // splice, for the same reasons, and read off `passedThroughPages`,
                // not `encoded`, which only the JBIG2 route fills: a grey rebuild or
                // JBIG2 turned off is the same document. `usedJBIG2` because PDFKit's
                // outline copy below would re-encode every image.
                usedJBIG2 = true
                try control.adopting { register in
                    try JBIG2.splice(source: file, password: password, into: file,
                                     passthrough: passedThroughPages, pageCount: expected,
                                     to: staged, using: qpdf, budget: control.pdfChildBudget, register: register)
                }
                do {
                    try control.adopting { register in
                        try JBIG2.setOutline(outline, in: staged, using: qpdf,
                                             budget: control.pdfChildBudget, register: register)
                    }
                } catch {
                    outlineNote = "the original's outline could not be carried "
                        + "across, so this copy has none"
                }
            } else {
                // The Flate route. Same setting, or a user who turned joining on
                // would get it only when jbig2 and qpdf happened to be present —
                // the sibling-site mistake R23, R29 and C20 are all made of.
                unplaced = try SearchableWriter.compose(
                    visible: visible, observations: byPage, to: staged,
                    password: password,
                    joinHyphenated: settings.joinHyphenated,
                    cropBoxes: sourceCropBoxes,
                    isCancelled: { control.isCancelled },
                    progress: { d, t in progress("Writing pages \(d) of \(t)",
                                                 layerShare(d, t)) })
            }

            // Never publish a partial result. Early, so a short result fails
            // before the outline rewrite and the annotation transplant are paid
            // for; the copy that *enforces* the invariant is `publishVerified`,
            // immediately before the move, and reads the file that actually
            // lands rather than this one.
            if control.isCancelled { report(.cancelled, "Cancelled."); return }
            if let refusal = Self.incompleteRefusal(staged, expecting: expected) {
                report(.failed, refusal)
                return
            }

            // A line the writer could not place is reported, not swallowed.
            if !unplaced.isEmpty {
                report(.failed, Self.unplacedSummary(unplaced))
                return
            }
            // Carry the source's outline across, if it has one. CoreGraphics
            // cannot write an outline, so this is a qpdf JSON update (a PDFKit
            // rewrite without qpdf) — done into a separate file and verified
            // before use. Anything unexpected and we publish the composed file
            // untouched, and say so, as the JBIG2 route does: an outline is worth
            // having, never worth risking the OCR for.
            //
            // Only for the Flate route — the JBIG2 route already wrote the
            // outline into the assembled catalogue above, and the fallback's PDFKit
            // pass over it here would undo the compression that route exists for.
            let outlined = work.appendingPathComponent("outlined.pdf")
            var finished = staged
            // The pages the published file has: the source's, and any text pages (hw-qwen).
            var published = expected
            if !usedJBIG2, !outline.isEmpty {
                let copied = control.adopting { register in
                    SearchableWriter.copyOutline(from: inputFile, of: staged, to: outlined,
                                                 password: password, register: register)
                }
                if copied, PDFPageCount(outlined) == expected {
                    finished = outlined
                } else {
                    outlineNote = "the original's outline could not be carried "
                        + "across, so this copy has none"
                }
            }

            // Carry the reader's own marks across, last, onto whichever file is about
            // to be published.
            //
            // **Last, and not earlier**, for two reasons. The outline rewrite above is,
            // without qpdf, a PDFKit re-serialisation, and running it *after* the transplant would
            // re-encode every appearance stream the transplant just carried — the same
            // 4.08x inflation that ruled PDFKit out as the mechanism. And a transplant
            // is only worth doing onto a file that has already passed every other gate.
            //
            // **A failure here fails the document.** `Annotations.transplant` verifies
            // its own work — count and rectangle per page, read back out of the rebuilt
            // file — and throws rather than publishing something it cannot vouch for.
            // That is invariant 1 applied to somebody's marginalia: a file whose
            // highlights silently moved misrepresents their reading of it, and is worse
            // than a file left alone. The catch below reports it and returns, so
            // nothing is published and the input is untouched.
            if settings.preserveAnnotations {
                // `file`, not `inputFile`: an image input was wrapped into a PDF above,
                // and qpdf cannot read a PNG. Passing the original made every image
                // input fail the whole conversion once this setting was on — over a
                // transplant that could never have had anything to do.
                //
                // Not named `report`: that is the outcome callback, and shadowing it
                // here would silently redirect the failure paths below.
                let marks = try Annotations.transplant(
                    from: file, into: finished, password: password,
                    qpdf: JBIG2.merger, scratch: work,
                    isCancelled: { control.isCancelled },
                    // `adopting`, not `adopt`: the pairing is what releases the child.
                    // An unpaired adopt here leaked one descriptor per qpdf pass for the
                    // whole batch — R15's shape, and fatal on a library-sized sweep.
                    adopting: { body in try control.adopting(body) })
                if marks.copiedTotal > 0 || marks.droppedTotal > 0 {
                    progress(marks.summary, layerShare(1, 1))
                    // And onto the outcome, which is what reaches the run report. A
                    // status line is cleared the moment the file finishes, so "left
                    // 3,991 Links" was unrecoverable a second after it was said — thin
                    // for something invariant 1 requires to be reported.
                    marksNote = marks.summary
                }
                // The transplant rewrites the file through qpdf, so the page count is
                // established again rather than assumed to have survived.
                let after = PDFPageCount(finished)
                guard after == expected else {
                    report(.failed, "Carrying the reader's marks changed the page count "
                        + "from \(expected) to \(after); nothing was written.")
                    return
                }
            } else {
                // C45. Off is the default, and the rebuild carries no annotation, so
                // every highlight and note on the source was left without a word.
                // Invariant 1: say so, by type, on the outcome the run report keeps.
                let left = Annotations.leftBehindSummary(
                    Annotations.readersMarks(in: file, password: password))
                if !left.isEmpty { marksNote = left }
            }
            // C48. The printed page numbers and the title, on every route. After the
            // transplant, so its rewrite cannot be the thing that drops them. Best
            // effort, like the outline, and said when it fails.
            if let qpdf = JBIG2.merger {
                do {
                    try control.adopting { register in
                        try JBIG2.carryDocumentInfo(from: file, password: password,
                                                    into: finished, using: qpdf,
                                                    budget: control.pdfChildBudget, register: register)
                    }
                } catch {
                    if control.isCancelled { report(.cancelled, "Cancelled."); return }
                    infoNote = "the original's page numbers and title could not be "
                        + "carried across"
                }
                // hw-qwen. After the labels, which qpdf carries page by page as it inserts, and
                // before the packing, which its rewrite would undo. Verified inside: the count,
                // and each text page's letters read back.
                if !textPages.isEmpty {
                    let withText = work.appendingPathComponent("with-text.pdf")
                    let reader = lines == nil ? settings.model(for: .handwriting).modelReader
                                              : textPageReader
                    let added = try control.adopting { register in
                        try SearchableWriter.insertTextPages(
                            textPages, reader: Prefs.AccurateReader(rawValue: reader)?.name ?? reader,
                            into: finished, pageCount: expected, scratch: work, to: withText,
                            using: qpdf, register: register)
                    }
                    finished = withText
                    published = expected + added
                    textPageNote = Self.textPageSummary(textPages.map(\.page))
                }
                // C47. Last, so no later rewrite unpacks it again.
                control.adopting { register in
                    JBIG2.packObjects(in: finished, using: qpdf, budget: control.pdfChildBudget, register: register)
                }
            }
            // A text page needs qpdf to put it in its place; without it the reading would be lost.
            if !textPages.isEmpty && JBIG2.merger == nil {
                report(.failed, "The handwritten pages' text pages need qpdf, which this copy of the app "
                    + "cannot find; nothing was written.")
                return
            }
            // Last thing before the user's disk is touched.
            //
            // The gate above is several seconds earlier on a long document: `copyOutline`
            // is a qpdf rewrite (without qpdf, a full PDFKit re-serialisation at about
            // 13 ms a page), and the annotation
            // transplant adds three qpdf passes. Measured, a cancel landing in that window
            // published the file and reported **succeeded** — so "failure is reported,
            // never published" and "three gates, then publish" were both false. This does
            // not shorten the window, it stops it from ending in a publish.
            if control.isCancelled { report(.cancelled, "Cancelled."); return }
            try publishVerified(finished, expecting: published, to: output)
        } catch {
            // Cancelling reaches the jbig2 and qpdf children as SIGTERM, so they
            // exit 15 and JBIG2.encode/overlay throw — arriving here, where the
            // run was reported as a failure ("jbig2 exited with code 15") rather
            // than as the cancellation it was. Runner gets this right for
            // mac-ocr; the JBIG2 route did not.
            if control.isCancelled { report(.cancelled, "Cancelled."); return }
            report(.failed, error.localizedDescription)
            return
        }
        // Counted on the success path only: a file that entered the JBIG2 route and
        // then failed published nothing, so counting it would make the report claim
        // a compression no file on disk has (A9.2).
        if tookJBIG2 { tookJBIG2Route() }
        // C28, on the success path for the same reason and immediately beside it, so
        // the two cannot drift apart. This describes pages in the file that just
        // landed.
        if let message = shrunkTextPageMessage { shrunkTextPageNote(message) }
        // C29, on the success path and beside the other two for their reason. Built
        // here rather than held as a string: unlike C28's, this list is complete the
        // moment the rebuild returns, so there is nothing to gain by formatting it
        // early and one thing to lose — a second place that decides when it fires.
        if !digitalTextPages.isEmpty {
            digitalTextPageNote(Self.digitalTextPageSummary(digitalTextPages))
        }
        // C29's routing half. The same channel, because a reader wants both facts in
        // one place and the two lists are disjoint by construction: this one is what
        // was kept, the one above is what the passthrough could not reach.
        if !passedThroughPages.isEmpty {
            (passedThroughNote ?? digitalTextPageNote)(Self.passedThroughPageSummary(passedThroughPages))
        }
        // C53: lines Vision returned only as a garbled box are in the file as junk, so
        // they cannot be found or copied, and invariant 1 says to say so.
        let unreadable = byPage.keys.sorted().compactMap { page -> (page: Int, boxes: Int)? in
            let n = Recogniser.unreadableLines(byPage[page] ?? [])
            return n > 0 ? (page, n) : nil
        }
        if !unreadable.isEmpty { unreadLineNote(Self.unreadLineSummary(unreadable)) }
        // `filter { !$0.isEmpty }`, not `compactMap`: `sizeNote` returns an empty string
        // rather than nil unless the copy grew, so joining on it put a leading " — " in
        // front of the message every ordinary run showed the user.
        report(.succeeded, [sizeNote(from: inputFile, to: output),
                            emptyDocumentNote ?? "", outlineNote ?? "", infoNote ?? "",
                            marksNote ?? "", textPageNote ?? ""]
                             .filter { !$0.isEmpty }.joined(separator: " — "))
    }

    /// hw-qwen. The success line's word on the text pages, so a reader of the file knows why
    /// it has more pages than the original.
    static func textPageSummary(_ pages: [Int]) -> String {
        let list = pages.prefix(10).map(String.init).joined(separator: ", ") + (pages.count > 10 ? ", …" : "")
        return pages.count == 1
            ? "handwritten page \(list) is followed by a page of its text"
            : "\(pages.count) handwritten pages (\(list)) are each followed by a page of their text"
    }

    /// A note when the searchable copy came out **larger** than the original.
    ///
    /// Measured across 40 corpus documents, the app is 1.79x smaller overall
    /// (134.3 MB in, 75.0 MB out) — but 15 of the 40 grew, and the split is by
    /// input size: under 1 MB, 9 of 13 grew. That surprised the person it
    /// happened to, and a surprise on an archival tool is worth a sentence.
    ///
    /// Diagnosed rather than guessed at (BUGS.md R37). The growth is entirely in
    /// the images — on the worst case the text layer is 29 KB of a 249 KB file —
    /// and it is not resolution or a noisy threshold: rendered at the source's
    /// own DPI, our bilevel page carries the same ink to three decimal places
    /// (0.0974 against 0.0973) and is indistinguishable at 1:1. What differs is
    /// the encoder. Such inputs were compressed with **symbol-mode JBIG2**,
    /// which pools repeated glyph shapes and which this app refuses on purpose —
    /// it is the mechanism behind the Xerox scanners that silently swapped
    /// digits. Measured on one such page at 4300x6000: 17 KB theirs, 95 KB ours.
    ///
    /// So this is not a defect to fix by compressing harder; the alternative is
    /// a compression that can alter digits in an archival document. It is a
    /// result to state plainly, so nobody has to wonder.
    /// The failure message for lines `compose` could not place.
    ///
    /// **Counts, pages and reasons — never the text itself.** This string reaches
    /// `report(.failed:)` → `log` → `RunReport.text`, and the report copies the
    /// log *verbatim* into `~/Library/Logs/VisionOCR`, a file whose own docstring
    /// calls it one "that gets mailed to whoever is helping you". It is written by
    /// default and it is also spoken aloud.
    ///
    /// It carried `text.prefix(24)` for up to three lines until A4.1 — 72
    /// characters of the user's document, with the page numbers to find them by.
    /// The page and the reason are what diagnosing an unplaced line actually
    /// needs, and neither identifies content. **Invariant 1 is unaffected**: the
    /// count, the pages and the elision are all still here, so the loss is as
    /// loud as it was. The text was the one part that only the user's own file
    /// could supply.
    static func unplacedSummary(_ lost: [SearchableWriter.Unplaced]) -> String {
        let detail = lost.prefix(3)
            .map { "p\($0.page) (\($0.reason))" }
            .joined(separator: "; ")
        return "\(lost.count) line(s) could not be placed: \(detail)"
            + (lost.count > 3 ? " …" : "")
    }

    /// C28. What the run report says about pages published with the ink outside the
    /// recognised words stored at an eighth.
    ///
    /// **Every accepted page is named, with no threshold on the fraction**, and the
    /// campaign is why. Sorted by `inkOutsideText` the corpus pages that lose content
    /// and the ones that do not interleave — measured over all 73 that the shipped bar
    /// still accepts, 16 of them losing content — so no value of any bar separates
    /// them; and one of the losers, `_1939_Former students` p2's pencilled annotation,
    /// sits at a fraction that prints `0.0000`. A filter here would drop exactly that
    /// page. The number is printed because it is worth having beside a page, not
    /// because anything downstream should branch on it.
    ///
    /// Three at most and then `…`, the shape `unplacedSummary` already uses: this line
    /// goes into a file the user is invited to send to someone, and a 300-page
    /// typescript would otherwise put 300 page numbers in it. The count is the part
    /// that has to be complete, so it leads.
    ///
    /// ⛔ **A4.1 governs this string, and the obvious next enhancement walks into it.**
    /// Everything here reaches `log` → `RunReport.text`, a file the user is invited to
    /// mail to whoever is helping them — so page numbers and a ratio, never content.
    /// "Say which words were lost" is the natural thing to add next and is exactly what
    /// A4.1 took *out* of `unplacedSummary`, which carried 72 characters of the user's
    /// own document. Anything wanting the words belongs behind a debug environment
    /// variable, the way `JOIN_DEBUG` is.
    ///
    /// ⚠️ Deliberately not a failure. The file is whole, its text layer is whole, and
    /// **57 of the 73 measured pages do not lose content** — reporting this as a failed
    /// conversion would be false on most of them. Invariant 1's words are "must report
    /// it", and this is the report. (57 is 73 − 16, not a count of pages that lose
    /// nothing at all: at least six of those 57 lose something visible that is not
    /// content, a pen line smeared and five footnote rules blurred.)
    static func shrunkTextPageSummary(_ pages: [(page: Int, inkOutside: Double?)],
                                                  storedAt fraction: String = "an eighth")
        -> String {
        let detail = pages.prefix(3)
            .map { entry -> String in
                guard let fraction = entry.inkOutside else { return "p\(entry.page)" }
                return String(format: "p%d (%.1f%% of its ink)", entry.page, fraction * 100)
            }
            .joined(separator: "; ")
        // The page list LAST and the trailing `…` after it, which is `unplacedSummary`'s
        // shape and is here for a duller reason than symmetry: with the sentence after
        // the list, a truncated run ended " … ." — an ellipsis and a full stop with a
        // space between them. Found by reading the two branches rather than by running
        // one.
        // "were read as holding", not "held". ⛔ The shorter sentence stated the guard's
        // verdict as a fact and then contradicted itself in its own second clause: if
        // the page held nothing but recognised text there was nothing to miss. On 16 of
        // the 73 measured pages the verdict is simply wrong, which is the entire reason
        // this line exists. Caught by the adversarial review of this diff.
        return "\(pages.count) page(s) were read as holding nothing but recognised text, "
            + "so the rest of the page was stored at \(fraction) — anything the recogniser "
            + "missed on them is degraded: \(detail)"
            + (pages.count > 3 ? " …" : "")
    }

    /// C29. What the run report says about born-digital pages that were rasterised
    /// and re-recognised anyway.
    ///
    /// **Every page it is GIVEN is named, with no threshold applied here**, for the
    /// reason `shrunkTextPageSummary` gives about its fraction: nothing measured
    /// separates a page whose OCR came out as good as its own text from one that came
    /// out `AMFAKAN FOCAX ONCAL ASSOXUTION`, so a bar in this function would drop
    /// pages on a quantity that does not order them.
    ///
    /// ✅ **That bar no longer decides alone, 2026-09-25.** A short page that proves it
    /// holds no picture is passed through, and a short page with exact visible text
    /// that draws an image is rebuilt and named here — `Flattener.bornDigitalVerdict`.
    ///
    /// Three at most and then `…`, the shape `unplacedSummary` and
    /// `shrunkTextPageSummary` already use, and for their reason: this line goes into
    /// a file the user is invited to send to someone, and a 300-page born-digital
    /// report would otherwise put 300 page numbers in it. The count leads, because
    /// the count is the part that has to be complete.
    ///
    /// ⛔ A4.1 governs this string as it governs the other two: page numbers, never
    /// content. "Show what the text was before and after" is the natural next
    /// enhancement and is exactly what A4.1 took *out* of `unplacedSummary`, which
    /// carried 72 characters of the user's own document.
    ///
    /// ⚠️ Deliberately not a failure, and deliberately not a refusal to convert. The
    /// file is whole and its page count is right; what changed is that one text layer
    /// was replaced by a worse one. Invariant 1's words are "must report it", and this
    /// is the report.
    ///
    /// ⛔ **Since the passthrough landed this names the RESIDUE, not the population.**
    /// Every page `Flattener.digitalTextPages` finds is asked for as a passthrough, so
    /// this string is reached by the pages `Flattener.bornDigitalVerdict` calls
    /// `.rasterisedExact`, and by a page `flatten` could not honour — one
    /// PDFKit hands over with no `CGPDFPage` behind it, the same state `renderGrey`
    /// has a fallback for. That page really did lose its exact text, so the wording
    /// stays exactly as it was; what changed is how rare it is. The pages that WERE
    /// kept are `passedThroughPageSummary`'s, and the two lists are disjoint by
    /// construction — one is the request minus the outcome, the other is the outcome.
    static func digitalTextPageSummary(_ pages: [Int]) -> String {
        let detail = pages.prefix(3).map { "p\($0)" }.joined(separator: "; ")
        // The list last and the `…` after it, so a truncated run cannot end
        // " … ." — `shrunkTextPageSummary` records finding that by reading the
        // two branches rather than by running one.
        return "\(pages.count) page(s) already carried text of their own and were "
            + "rasterised and recognised anyway, so on those pages the exact text has "
            + "been replaced by OCR of a picture of it: \(detail)"
            + (pages.count > 3 ? " …" : "")
    }

    /// C29's routing half. What the run report says about born-digital pages the
    /// rebuild **kept** instead of rasterising.
    ///
    /// The same three-then-`…` shape, the same page-numbers-never-content rule (A4.1),
    /// and the count leading for the same reason: the count is the part that has to be
    /// complete. Said even though nothing was lost, because a rebuild is advertised as
    /// removing the old text layer and this is the one place it deliberately does not
    /// — a user comparing before and after should be able to find out why one page's
    /// text is character-for-character the original's while every other page's is OCR.
    ///
    /// ⚠️ It is **not** the fix's own verification and must not be read as one. It says
    /// which pages were asked to be copied through and were; it says nothing about the
    /// bytes that arrived, and `SearchableWriter` draws no text layer over these pages,
    /// so a passthrough that silently produced a blank page would print this same
    /// line. What pins the bytes is `Tests/main.swift`'s C29 block, on the fixture.
    static func passedThroughPageSummary(_ pages: [Int]) -> String {
        let detail = pages.prefix(3).map { "p\($0)" }.joined(separator: "; ")
        return "\(pages.count) page(s) already carried text of their own and were "
            + "copied through unchanged rather than rasterised, so their exact text "
            + "is still exact: \(detail)"
            + (pages.count > 3 ? " …" : "")
    }

    /// C53. What the run report says about pages holding lines the recogniser could
    /// read only as one garbled box (`Recogniser.unreadableLines`). Page numbers and
    /// counts, never content (A4.1), three at most and then `…`, as the summaries
    /// above. Not a failure: the rest of the page is read, and the box's lines are
    /// still in the image.
    static func unreadLineSummary(_ pages: [(page: Int, boxes: Int)]) -> String {
        let detail = pages.prefix(3).map { "p\($0.page) (\($0.boxes))" }.joined(separator: "; ")
        let boxes = pages.reduce(0) { $0 + $1.boxes }
        return "\(boxes) place(s) on \(pages.count) page(s) hold lines the recogniser read "
            + "only as garbled text, so they cannot be found or copied: \(detail)"
            + (pages.count > 3 ? " …" : "")
    }

    /// How many bytes a file holds, without reading it.
    ///
    /// A2.4: the MRC loop asked with `Data(contentsOf:).count` — the whole file
    /// into memory, per page, to compare two sizes — while `sizeNote` asked the
    /// file system. One definition, and the cheap one.
    static func fileSize(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? 0
    }

    static func sizeNote(from input: URL, to output: URL) -> String {
        // PDF in, PDF out, or the comparison is meaningless. The drop box also
        // takes jpg, png, heic and tiff, and a photograph wrapped into a
        // searchable PDF is *always* bigger than the photograph — saying the
        // original "used a stronger compression" would be both wrong and
        // baffling, since the user never chose a compression at all.
        guard input.pathExtension.lowercased() == "pdf" else { return "" }
        let before = fileSize(input), after = fileSize(output)
        guard before > 0, after > before else { return "" }
        // A hair over is not worth a sentence; the searchable copy carries a
        // text layer the original did not have, and that is the product.
        guard Double(after) / Double(before) >= sizeNoteRatio else { return "" }
        return String(format: "the searchable copy is larger than the original "
                      + "(%@ from %@) — the original used a stronger compression "
                      + "than this app will apply to a scan",
                      ByteCountFormatter.string(fromByteCount: Int64(after), countStyle: .file),
                      ByteCountFormatter.string(fromByteCount: Int64(before), countStyle: .file))
    }

    /// How much larger the copy has to be before it is worth saying so.
    ///
    /// 1.25: a searchable copy always costs something the original did not carry,
    /// and reporting every 3% would be noise. The cases this exists for ran
    /// 1.35x to 2.26x.
    static let sizeNoteRatio = 1.25

    /// Guards the JBIG2 route: if the rebuild produced fewer bitmaps than the
    /// PDF has pages (a page that failed to render, say), fall back rather than
    /// assemble a PDF that silently drops pages.
    private static func PDFPageCount(_ url: URL) -> Int {
        PDFDocument(url: url)?.pageCount ?? -1
    }
}
