import Foundation
import AppKit
import PDFKit
import CoreText
import ImageIO
import ArchiveCore
import ProcessorCore
import VisionOCRKit

/// W37.dual-date — the optional source-document date lines of a newly generated PDF's OCR-text header
/// (`Document date: …` / `Sent with: …`). Display strings (`ArchiveDate.display`). These are the
/// document's own dates, distinct from the provider line's OCR processing date, and are an output-time
/// snapshot: the live value is always the Finder tags. Parsed back out by Core `PDFHeaderParser`.
struct PDFSourceDates: Sendable, Equatable {
    var documentDate: String?
    var sentWith: String?
    /// W46.date-route-header — the evidence behind a non-explicit document date (`DateRoute.Decision.headerEvidence`).
    var dateEvidence: String? = nil
    /// W47.item-fields-build — the filled item fields (`ItemFieldResult.headerFields`), after the evidence line.
    var itemFields = PDFItemFields()

    var isEmpty: Bool { documentDate == nil && sentWith == nil && dateEvidence == nil && itemFields.isEmpty }

    /// Whether `line` is fitted to one physical line, like provenance: the evidence and item-field lines quote the
    /// document, so they must never wrap into the body.
    static func isFitted(_ line: String) -> Bool {
        line.hasPrefix(PDFHeaderParser.dateEvidencePrefix)
            || PDFHeaderParser.isItemFieldLine(line)
    }

    /// The header lines, in SPEC order, each with Core's exact prefix.
    var headerLines: [String] {
        var lines: [String] = []
        if let documentDate { lines.append(PDFHeaderParser.documentDatePrefix + documentDate) }
        if let sentWith { lines.append(PDFHeaderParser.sentWithPrefix + sentWith) }
        if let dateEvidence { lines.append(PDFHeaderParser.dateEvidencePrefix + dateEvidence) }
        return lines + itemFields.headerLines
    }
}

struct PDFGenerator {
    enum WriteStage: Sendable {
        case buildingSearchableText
        case writingFile
    }

    /// PDFKit and the external tools run off the main actor. Stop must reach that worker and await its cleanup.
    static func runWorker<T: Sendable>(priority: TaskPriority = .userInitiated,
                                       _ operation: @escaping @Sendable () -> T) async -> T {
        let worker = Task.detached(priority: priority) { autoreleasepool(invoking: operation) }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func runWorker<T: Sendable>(priority: TaskPriority = .userInitiated,
                                       _ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await runWorker(priority: priority) { Result { try operation() } }.get()
    }

    static let imagePlaceholderPrefix = "Original image could not be embedded ("

    /// W23.h5 — what the written PDF's **image page** actually contains. `generate` succeeds either way (the
    /// 2-page archival contract and `PDFTextExtractor`'s `pageCount >= 2` heuristic are preserved on purpose),
    /// so a caller that only checks "did it throw / does the file exist" cannot tell the two apart. It must:
    /// the placeholder PDF holds **no scan**, which means the source image is still the ONLY copy of the page.
    /// Any caller that retires a source on success (Live Capture finalize) MUST keep the source when this is
    /// `.placeholder`. The bytes are real and the file still counts as filed — only the deletion is withheld.
    enum ImagePageOutcome: Equatable {
        /// The source image was decoded and embedded — the PDF carries the actual scan.
        case embedded
        /// The source image could not be decoded/embedded; the image page is the visible placeholder.
        case placeholder

        var isPlaceholder: Bool { self == .placeholder }
    }

    /// What `generateOutput` wrote: the image page's verdict and its searchable layer's (W42.int-s5).
    struct Output: Sendable, Equatable {
        var imagePage: ImagePageOutcome
        var layer: TextLayerOutcome
        /// The median line slope the image page was turned level by (`ReadingCopy`); nil when it was left as it was.
        var straightenedDegrees: Double? = nil
        /// The form written (W42.int-s5-searchable); a page the searchable form cannot hold is written as a pair.
        var form: OutputForm = .imageAndText
        /// Why a page chosen for the searchable form was written as a pair; nil otherwise.
        var formFallback: String? = nil
        /// W42.int-s5-compress: why a searchable page was written uncompressed (through Quartz, its image as embedded);
        /// nil when it was compressed, or is not searchable.
        var compression: String? = nil
        /// What the compressor said of a compressed page, for the run log (ink outside the words stored finer or
        /// coarser, `CompressedPage`); nil otherwise.
        var compressedNote: String? = nil
        var noteLinks = NoteLinkReport()
        /// For a later merge, in the coordinates of the scan actually written to this PDF.
        var noteScan: PDFNoteLinkWriter.Scan?

        var layerLogNotes: [String] {
            let noLayer = layer.route == .textPage
                ? layer.reason.map { "no searchable text on the image: \($0)" } : nil
            return [noLayer].compactMap { $0 } + Self.searchableFormLogNotes(
                layer, formFallback: formFallback, compression: compression, compressedNote: compressedNote)
        }

        static func searchableFormLogNotes(_ layer: TextLayerOutcome, formFallback: String?,
                                           compression: String?, compressedNote: String?) -> [String] {
            var notes: [String] = []
            if layer.route == .unplaced {
                notes.append("its text is on the image but not placed on the words: \(layer.reason ?? "unknown")")
            }
            if let formFallback { notes.append("written with a text page instead: \(formFallback)") }
            if let compression { notes.append("written uncompressed: \(compression)") }
            if let compressedNote { notes.append("compressed: \(compressedNote)") }
            return notes
        }
    }

    @discardableResult
    func generate(imageURL: URL, result: OCRResult, model: LLMModel, outputURL: URL,
                  originalFileName: String? = nil, gatewayDisplayName: String? = nil,
                  localAgentDisplayName: String? = nil, localAgentModelName: String? = nil,
                  pdfImageMB: Double = 0, textColumns: Int = 1,
                  sourceDates: PDFSourceDates? = nil, pageKind: OCRPageKind? = nil,
                  textLayer: TextLayerOptions? = .standard, sourceFormat: String? = nil,
                  photographed: Bool? = nil) throws -> ImagePageOutcome {
        try generateOutput(imageURL: imageURL, result: result, model: model, outputURL: outputURL,
                           originalFileName: originalFileName, gatewayDisplayName: gatewayDisplayName,
                           localAgentDisplayName: localAgentDisplayName, localAgentModelName: localAgentModelName,
                           pdfImageMB: pdfImageMB, textColumns: textColumns, sourceDates: sourceDates,
                           pageKind: pageKind, textLayer: textLayer, sourceFormat: sourceFormat,
                           photographed: photographed).imagePage
    }

    /// `generate`, saying also what the image page's searchable layer came to. `textLayer` nil writes no layer.
    /// `sourceFormat` is the input's own format (`OutputForm.format(ofExtension:)`; nil: `imageURL`'s), which with the
    /// page's kind picks the form from `textLayer.searchableFor` (W42.int-s5-searchable). `photographed`: whether the image
    /// is a camera's photo, for the compressed page's stencil (`CompressedPage.write`, W42.stroke-weight-processor); nil
    /// judges it from `imageURL`'s own tags. A caller whose `imageURL` is a copy that lost them says so itself.
    func generateOutput(imageURL: URL, result: OCRResult, model: LLMModel, outputURL: URL,
                        originalFileName: String? = nil, gatewayDisplayName: String? = nil,
                        localAgentDisplayName: String? = nil, localAgentModelName: String? = nil,
                        pdfImageMB: Double = 0, textColumns: Int = 1,
                        sourceDates: PDFSourceDates? = nil, pageKind: OCRPageKind? = nil,
                        textLayer: TextLayerOptions? = .standard, sourceFormat: String? = nil,
                        photographed: Bool? = nil, catalogueIdentity: CataloguePDFIdentity? = nil,
                        linkPrintedNotes: Bool = true, linkPrintedNavigation: Bool = false,
                        deferNoteLinks: Bool = false, textPageNotice: String? = nil,
                        onStage: (WriteStage) -> Void = { _ in }) throws -> Output {
        try Task.checkCancellation()
        let pdfDocument = PDFDocument()
        let outcome: ImagePageOutcome
        var layer = TextLayerOutcome.textPage("no layer asked for")
        let kind = TextLayerRule.kind(explicit: pageKind, result: result)
        let chosen = textLayer.map { OutputForm.form(format: sourceFormat ?? OutputForm.format(ofExtension: imageURL.pathExtension),
                                                     kind: kind, searchableFor: $0.searchableFor) } ?? .imageAndText
        var form = OutputForm.imageAndText
        var formFallback: String?
        var straightened: Double?
        // The searchable page's image and the lines its layer was written from, for its compression.
        var searchable: (image: ImagePageData, lines: TextLayer.Lines?, ink: TextLayer.Lines?)?
        var visionInk: TextLayer.Lines?
        var imageFrame: CGRect?
        var placedLayer: (lines: TextLayer.Lines, frame: CGRect, unplaced: Int)?
        if let image = makeImagePageData(imageURL: imageURL, rotationDegrees: result.rotationDegrees, targetMB: pdfImageMB,
                                         straighten: textLayer?.straighten == true),
           let plain = PDFDocument(data: image.pdf)?.page(at: 0) {
            imageFrame = image.frame
            straightened = image.straightenedDegrees
            if let textLayer {
                try Task.checkCancellation()
                onStage(.buildingSearchableText)
                var layered: (lines: TextLayer.Lines?, outcome: TextLayerOutcome)?
                var placementKind = TextLayerRule.placementKind(kind, result: result)
                if chosen == .searchable {
                    formFallback = OutputForm.searchableRefusal(reading: result.text,
                                                                handwritten: TextLayerRule.isHand(placementKind))
                    if formFallback == nil, placementKind == nil {
                        // Only an Every page rule selects an unknown kind. Check the reading copy before omitting
                        // its text page. The check affects placement only, never the source kind or PDF header.
                        let handwritten = image.decoded().flatMap { PageKindClassifier.handwritingForPlacement($0) }
                        if handwritten == true {
                            placementKind = .handwritten
                            formFallback = OutputForm.handKeepsTextPage
                        } else if handwritten == nil {
                            formFallback = OutputForm.unknownKeepsTextPage
                        }
                    }
                    if formFallback == nil {
                        let s = searchableImagePage(image, reading: result.text ?? "")
                        visionInk = s.ink
                        if s.lines != nil {
                            layered = (s.lines, s.outcome)
                            form = .searchable
                            searchable = (image, s.lines, s.ink)
                        } else { formFallback = s.outcome.reason }
                    }
                }
                if layered == nil {
                    layered = layeredImagePage(image, reading: result.text, kind: placementKind,
                                               options: textLayer, visionInk: &visionInk)
                }
                if let layered {
                    layer = layered.outcome
                    if let lines = layered.lines { placedLayer = (lines, image.frame, layer.unplaced) }
                }
            }
            pdfDocument.insert(plain, at: 0)
            outcome = .embedded
        } else {
            if chosen == .searchable { formFallback = "the image could not be embedded" }
            // The source image couldn't be decoded/embedded. Insert a visible placeholder rather than
            // silently emitting a 1-page (text-only) PDF — that preserves the 2-page archival contract,
            // keeps PDFTextExtractor's pageCount>=2 heuristic valid, and surfaces the failure.
            pdfDocument.insert(makePlaceholderImagePage(note: "\(Self.imagePlaceholderPrefix)\(imageURL.lastPathComponent))."), at: 0)
            outcome = .placeholder
            layer = .textPage("the image could not be embedded")
        }

        try Task.checkCancellation()
        onStage(.writingFile)
        let header = headerBlock(result: result, model: model, originalFileName: originalFileName,
                                 gatewayDisplayName: gatewayDisplayName, localAgentDisplayName: localAgentDisplayName,
                                 localAgentModelName: localAgentModelName,
                                 sourceDates: catalogueIdentity == nil ? sourceDates : nil, pageKind: pageKind,
                                 straightenedDegrees: straightened)

        let isLabel = result.classification == .boxLabel || result.classification == .folderLabel
        let scanEligible = !outcome.isPlaceholder && !isLabel && Self.allowsNoteScan(for: result, pageKind: pageKind)
        let linkThisPage = linkPrintedNotes && !deferNoteLinks && scanEligible
        let navigateThisPage = linkPrintedNavigation && !deferNoteLinks && scanEligible
        let imageLines = scanEligible && (linkPrintedNotes || linkPrintedNavigation)
            ? visionInk.map(PrintedNoteLinks.lines(from:)) ?? [] : []
        let compressedScan = Self.noteScan(imageLines, eligible: scanEligible)

        // The searchable form has no text page: its header goes to the XMP (`PDFHeaderCarrier`).
        var pageHeaders: [String?]?
        var compression: String?
        if form == .searchable {
            pageHeaders = [header.carried]
            if let searchable {
                let written = writeCompressedSearchable(searchable.image, lines: searchable.lines, ink: searchable.ink,
                                                        unplaced: layer.route == .unplaced, reading: result.text ?? "",
                                                        header: header.carried,
                                                        photographed: photographed ?? CompressedPage.isCameraPhoto(imageURL),
                                                        catalogueIdentity: catalogueIdentity,
                                                        linkPrintedNotes: linkThisPage, linkPrintedNavigation: navigateThisPage,
                                                        noteScan: compressedScan,
                                                        to: outputURL)
                compression = written.why
                if written.why == nil {
                    return Output(imagePage: outcome, layer: layer, straightenedDegrees: straightened, form: form,
                                  compressedNote: written.note, noteLinks: written.noteLinks,
                                  noteScan: compressedScan)
                }
            }
        } else {
            pdfDocument.insert(textPage(header: header, result: result, textColumns: textColumns, notice: textPageNotice),
                               at: pdfDocument.pageCount)
        }

        try Task.checkCancellation()
        let archivalScan = Self.noteScan(Self.pageLines(imageLines, in: imageFrame), eligible: scanEligible)
        let noteLinks = try Self.writeArchival(pdfDocument, to: outputURL, pageHeaders: pageHeaders,
                                               catalogueIdentity: catalogueIdentity,
                                               linkPrintedNotes: linkThisPage, linkPrintedNavigation: navigateThisPage,
                                               placedLayer: placedLayer,
                                               imageRead: searchable == nil ? nil
                                                   : imageFrame.map { (lines: imageLines, frame: $0) })
        return Output(imagePage: outcome, layer: layer, straightenedDegrees: straightened, form: form,
                      formFallback: formFallback, compression: compression, noteLinks: noteLinks,
                      noteScan: archivalScan)
    }

    static func allowsNoteScan(for result: OCRResult, pageKind: OCRPageKind? = nil) -> Bool {
        Self.allowsNoteLinks(kind: pageKind?.rawValue ?? result.pageReader?.readingKind?.rawValue
                             ?? result.pageReader?.kind ?? result.imported?.kind, classification: nil)
    }

    private static func allowsNoteLinks(kind: String?, classification: String?) -> Bool {
        let kindName = kind.flatMap(PageKindName.init(rawValue:))
        return PrintedNoteLinks.eligible(pageKind: kindName) && kind != "photograph"
            && kindName != .registers
            && classification != DocumentClassification.boxLabel.displayName
            && classification != DocumentClassification.folderLabel.displayName
    }

    private static func noteScan(_ lines: [PrintedNoteLinks.Line], eligible: Bool) -> PDFNoteLinkWriter.Scan? {
        if !eligible { return .skip }
        return lines.isEmpty ? nil : .cached(lines)
    }

    /// Vision reads the image before it is centered on a letter page. Translate those boxes into the PDF raster's
    /// normalized top-left coordinates. Compressed pages fill their canvas and use the original image boxes.
    private static func pageLines(_ lines: [PrintedNoteLinks.Line], in imageFrame: CGRect?) -> [PrintedNoteLinks.Line] {
        guard let imageFrame else { return [] }
        let transform = CGAffineTransform(a: imageFrame.width, b: 0, c: 0, d: imageFrame.height,
                                          tx: imageFrame.minX, ty: imageFrame.minY)
        return lines.map { .init(text: $0.text, box: $0.box.applying(transform)) }
    }

    /// W42.int-s5-compress — the searchable page written to `url` as Vision OCR writes its own (`CompressedPage`: the
    /// image rebuilt as JBIG2 or MRC layers, no Quartz in the path) with `lines` as its layer, and finished as PDF/A-2b
    /// without a redraw (`SearchableArchival`). The page is the image's own area of the pair's letter page. An
    /// unplaced layer's lines are not on the words, so `ink` supplies the positions Vision already read. `why`
    /// nil when written (with the engine's `note` on it, if any); otherwise why not, and nothing is written (the caller
    /// writes the page uncompressed). A `photographed` page keeps the photo's stroke weight in its stencil, as the
    /// engine's own camera route does. Off the main thread.
    private func writeCompressedSearchable(_ image: ImagePageData, lines: TextLayer.Lines?, ink: TextLayer.Lines?,
                                           unplaced: Bool, reading: String, header: String?, photographed: Bool,
                                           catalogueIdentity: CataloguePDFIdentity?, linkPrintedNotes: Bool,
                                           linkPrintedNavigation: Bool,
                                           noteScan: PDFNoteLinkWriter.Scan?,
                                           to url: URL) -> (why: String?, note: String?, noteLinks: NoteLinkReport) {
        let missing = CompressedPage.missingTools
        guard missing.isEmpty else { return (missing.joined(separator: " and ") + " not found", nil, .init()) }
        guard let lines else { return ("the layer's lines were not kept", nil, .init()) }
        guard !Thread.isMainThread else { return ("written on the main thread", nil, .init()) }
        guard let cg = image.decoded(), cg.width > 0 else { return ("the image could not be decoded", nil, .init()) }
        let size = CGSize(width: 612 * image.frame.width, height: 792 * image.frame.height)
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ap-compressed-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        let page = dir.appendingPathComponent("page.pdf")
        let budget = PDFChildBudget()
        var note: String?
        do {
            try Task.checkCancellation()
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            ProcessorScratch.excludeFromBackup(dir)
            let positions = unplaced ? (ink ?? TextLayer.visionLines(of: cg)) : nil
            note = try CompressedPage.write(image: cg, lines: lines, ink: positions,
                                            pageSize: size, photographed: photographed, to: page, budget: budget).first
        } catch { return (error.localizedDescription, nil, .init()) }
        // The same test the uncompressed page passed: there is no text page, so the layer must lose nothing.
        guard let doc = PDFDocument(url: page), doc.pageCount == 1, let made = doc.page(at: 0),
              OutputForm.holds(made.string ?? "", every: reading) else {
            return ("the compressed page does not hold every word of the reading", nil, .init())
        }
        let box = made.bounds(for: .mediaBox)
        guard abs(box.width - size.width) < 0.5, abs(box.height - size.height) < 0.5 else {
            return ("the compressed page is not the image's size", nil, .init())
        }
        do {
            let noteLinks = try SearchableArchival.write([page], pageHeaders: [header], to: url, budget: budget,
                                                         catalogueIdentity: catalogueIdentity,
                                                         linkPrintedNotes: linkPrintedNotes, linkPrintedNavigation: linkPrintedNavigation,
                                                         noteScans: [0: noteScan].compactMapValues { $0 })
            return (nil, note, noteLinks)
        } catch {
            return (error.localizedDescription, nil, .init())
        }
    }

    // MARK: - PDF/A output (W42.int-s5)

    /// Writes `document`'s pages to `url` as one PDF/A-2b file, through CoreGraphics' own PDF/A writer
    /// (`kCGPDFContextCreatePDFA`: XMP `pdfaid` part 2, conformance B, an sRGB output intent). Not
    /// `PDFDocument.write`, which re-emits the page image with `/Interpolate true` (PDF/A-2 6.2.8) and so can never
    /// conform. Quartz draws the visible pages and keeps embedded JPEG bytes. New OCR gets its own stream after
    /// that pass. A document that already holds native OCR goes through object-level copying.
    /// Written atomically, as PDFKit's write replaced the file: a regenerated output never stands half-written, and it
    /// does not keep the old file's Finder tags (the regenerations re-apply them).
    /// `pageHeaders`: one entry per page for a file with searchable pages (`PDFHeaderCarrier`), nil for pairs only.
    /// Returns any warning from the note-link pass.
    @discardableResult
    static func writeArchival(_ document: PDFDocument, to url: URL, pageHeaders: [String?]? = nil,
                              catalogueIdentity: CataloguePDFIdentity? = nil, linkPrintedNotes: Bool = false,
                              linkPrintedNavigation: Bool = false,
                              placedLayer: (lines: TextLayer.Lines, frame: CGRect, unplaced: Int)? = nil,
                              imageRead: (lines: [PrintedNoteLinks.Line], frame: CGRect)? = nil) throws -> NoteLinkReport {
        let count = document.pageCount
        let scan = imageRead.flatMap { noteScan(pageLines($0.lines, in: $0.frame), eligible: true) }
        if hasGlyphlessOCR(document) {
            // Work from the unmodified document's representation so qpdf can copy its
            // font, OCR, and image streams. PDFKit may redraw a modified document.
            let dir = try stagingDirectory(in: url.deletingLastPathComponent())
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source.pdf")
            guard placedLayer == nil, document.write(to: source),
                  let copy = PDFDocument(url: source), copy.pageCount == count,
                  (0..<count).allSatisfy({ index in
                      guard let original = document.page(at: index), let copied = copy.page(at: index) else { return false }
                      return original.string == copied.string
                          && original.pageRef.map(TextLayer.hasGlyphlessOCR) == copied.pageRef.map(TextLayer.hasGlyphlessOCR)
                  }) else { throw PDFError.writeFailed }
            let budget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(count))
            return try SearchableArchival.write([source], pageHeaders: pageHeaders ?? Array(repeating: nil, count: count),
                to: url, budget: budget, catalogueIdentity: catalogueIdentity,
                linkPrintedNotes: linkPrintedNotes, linkPrintedNavigation: linkPrintedNavigation,
                noteScans: [0: scan].compactMapValues { $0 })
        }
        return try writeQuartz(to: url, pageCount: count, pageHeaders: pageHeaders, catalogueIdentity: catalogueIdentity,
                               linkPrintedNotes: linkPrintedNotes, linkPrintedNavigation: linkPrintedNavigation,
                               noteScans: [0: scan].compactMapValues { $0 }, placedLayer: placedLayer) { context in
            for index in 0..<count {
                try Task.checkCancellation()
                autoreleasepool { drawArchivalPage(document.page(at: index)?.pageRef, in: context) }
            }
        }
    }

    /// The bounded header-edit API still returns bytes. The main output and merge paths write to URLs.
    static func archivalData(_ document: PDFDocument, pageHeaders: [String?]? = nil,
                             catalogueIdentity: CataloguePDFIdentity? = nil) -> Data? {
        do {
            let dir = try stagingDirectory(in: FileManager.default.temporaryDirectory)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("out.pdf")
            try writeArchival(document, to: url, pageHeaders: pageHeaders, catalogueIdentity: catalogueIdentity)
            return try Data(contentsOf: url)
        } catch { return nil }
    }

    /// A private, same-volume directory for unverified bytes.
    static func stagingDirectory(in parent: URL) throws -> URL {
        let dir = parent
            .appendingPathComponent(".archiveprocessor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        ProcessorScratch.excludeFromBackup(dir)
        return dir
    }

    /// Publish a verified candidate in one filesystem operation. Process Files reserves a fresh name.
    static func installArchival(_ candidate: URL, at destination: URL, replacingExisting: Bool = true) throws {
        try Task.checkCancellation()
        let result = replacingExisting ? rename(candidate.path, destination.path)
            : renamex_np(candidate.path, destination.path, UInt32(RENAME_EXCL))
        guard result == 0 else { throw PDFError.writeFailed }
    }

    /// The PDF already has its final header and Finder metadata. Patch a private copy before publication.
    static func linkRegeneratedOutput(_ output: URL, source: URL, scan: PDFNoteLinkWriter.Scan?,
                                      linkPrintedNotes: Bool, linkPrintedNavigation: Bool) throws -> NoteLinkReport {
        try Task.checkCancellation()
        let properties = try output.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink == false,
              !OutputFileSafety.isSameFile(output, source), !OutputFileSafety.isFiledCatalogue(at: output) else {
            throw PDFError.writeFailed
        }
        let fm = FileManager.default
        let staging = try stagingDirectory(in: output.deletingLastPathComponent())
        defer { try? fm.removeItem(at: staging) }
        let base = staging.appendingPathComponent("before-links.pdf")
        try fm.copyItem(at: output, to: base)
        let pageCount = CGPDFDocument(base as CFURL)?.numberOfPages ?? 1
        let budget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(pageCount))
        let linked = try PDFNoteLinkWriter.linkedCandidate(base, budget: budget, scans: [0: scan].compactMapValues { $0 },
                                                          notes: linkPrintedNotes, navigation: linkPrintedNavigation)
        if linked.url != base {
            guard fm.contentsEqual(atPath: base.path, andPath: output.path),
                  !OutputFileSafety.isSameFile(output, source), !OutputFileSafety.isFiledCatalogue(at: output) else {
                throw PDFError.writeFailed
            }
            try OutputFileSafety.copyExtendedAttributes(from: output, to: linked.url)
            try installArchival(linked.url, at: output)
        }
        return linked.report
    }

    @discardableResult
    private static func writeQuartz(to url: URL, pageCount: Int, pageHeaders: [String?]?,
                                    catalogueIdentity: CataloguePDFIdentity?, linkPrintedNotes: Bool = false,
                                    linkPrintedNavigation: Bool = false,
                                    noteScans: [Int: PDFNoteLinkWriter.Scan] = [:],
                                    placedLayer: (lines: TextLayer.Lines, frame: CGRect, unplaced: Int)? = nil,
                                    draw: (CGContext) throws -> Void) throws -> NoteLinkReport {
        guard pageCount > 0, pageHeaders == nil || pageHeaders?.count == pageCount else { throw PDFError.writeFailed }
        let dir = try stagingDirectory(in: url.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: dir) }
        let raw = dir.appendingPathComponent("quartz.pdf")
        try drawQuartz(to: raw, draw: draw)
        var candidate = try ArchivalFinish.finishFile(raw, rewritten: dir.appendingPathComponent("finished.pdf"),
                                                      expectedPages: pageCount, pageHeaders: pageHeaders,
                                                      catalogueIdentity: catalogueIdentity)
        if let placedLayer {
            let layered = dir.appendingPathComponent("layered.pdf")
            let unplaced = try TextLayer.overlayFirstPage(of: candidate, lines: placedLayer.lines,
                imageFrame: placedLayer.frame, to: layered)
            guard unplaced == placedLayer.unplaced else { throw PDFError.writeFailed }
            candidate = layered
        }
        let budget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(pageCount))
        let output = linkPrintedNotes || linkPrintedNavigation
            ? try PDFNoteLinkWriter.linkedCandidate(candidate, budget: budget, scans: noteScans,
                                                    notes: linkPrintedNotes, navigation: linkPrintedNavigation)
            : (url: candidate, report: NoteLinkReport())
        try installArchival(output.url, at: url)
        return output.report
    }

    // Close and release the file-backed context before the repair opens the file.
    private static func drawQuartz(to url: URL, draw: (CGContext) throws -> Void) throws {
        let info: [CFString: Any] = [kCGPDFContextCreatePDFA: true, kCGPDFContextCreator: "Archive Processor"]
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: nil, info as CFDictionary) else {
            throw PDFError.writeFailed
        }
        defer { context.closePDF() }
        try draw(context)
    }

    private static func drawArchivalPage(_ page: CGPDFPage?, in context: CGContext) {
        // Bare PDFPage() fallbacks become a blank letter page, as they did in the buffered writer.
        var box = page.map(drawnBox(of:)) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let boxData = withUnsafeBytes(of: &box) { Data($0) } as CFData
        context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
        if let page {
            context.saveGState()
            // The page's own transform preserves its display turn and offset media box.
            context.concatenate(page.getDrawingTransform(.mediaBox, rect: box, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            context.restoreGState()
        }
        context.endPDFPage()
    }

    /// The page as drawn, at the origin: its media box, turned by its /Rotate.
    private static func drawnBox(of page: CGPDFPage) -> CGRect {
        let media = page.getBoxRect(.mediaBox)
        let quarter = ((page.rotationAngle % 360) + 360) % 360 % 180 != 0
        return CGRect(x: 0, y: 0, width: quarter ? media.height : media.width, height: quarter ? media.width : media.height)
    }

    // MARK: - Searchable layer (W42.int-s5)

    /// What the run tells the image page: the placement switch (`placeHandOnImage`, `05-placement.md` §2) and the
    /// straightening switch (`straightenReadingCopy`, `01-reading-copy.md` §3). Placement is off by default (owner,
    /// 2026-11-24, W49.proc-pipeline-prune-ok 1), straightening on.
    struct TextLayerOptions: Codable, Sendable, Equatable {
        var placeHandOnImage = false
        var straighten = true
        /// W42.int-s5-searchable: the `format/kind` pairs written in the searchable form (`OutputForm.form`).
        var searchableFor: [String] = []
        static let standard = TextLayerOptions()

        init(placeHandOnImage: Bool = false, straighten: Bool = true, searchableFor: [String] = []) {
            self.placeHandOnImage = placeHandOnImage
            self.straighten = straighten
            self.searchableFor = searchableFor
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            placeHandOnImage = try c.decodeIfPresent(Bool.self, forKey: .placeHandOnImage) ?? false
            straighten = try c.decodeIfPresent(Bool.self, forKey: .straighten) ?? true
            searchableFor = try c.decodeIfPresent([String].self, forKey: .searchableFor) ?? []
        }

        /// The switches as a run's frozen settings hold them (`ResolvedSettingsSnapshot.values`); a key absent
        /// (no settings snapshot) is its built-in default.
        static func from(_ values: [String: ResolvedSetting]) -> TextLayerOptions {
            func flag(_ key: SettingsKey) -> Bool { values[key.rawValue]?.value.bool ?? key.defaultValue.bool ?? false }
            let searchable: [String]
            if case .strings(let list)? = values[SettingsKey.searchableFor.rawValue]?.value { searchable = list }
            else if case .strings(let list) = SettingsKey.searchableFor.defaultValue { searchable = list }
            else { searchable = [] }
            return TextLayerOptions(placeHandOnImage: flag(.placeHandOnImage), straighten: flag(.straightenReadingCopy),
                                    searchableFor: searchable)
        }
    }

    /// The image page with its searchable layer, or nil (and why) when it gets none. Never worse than the plain page:
    /// any failure keeps the image page without a layer, and the text page carries the text either way.
    private func layeredImagePage(_ image: ImagePageData, reading: String?, kind: PageKindName?,
                                  options: TextLayerOptions, visionInk: inout TextLayer.Lines?)
        -> (lines: TextLayer.Lines?, outcome: TextLayerOutcome) {
        let reading = reading.flatMap { $0.isEmpty ? nil : $0 }
        let requireAligned: Bool
        switch TextLayerRule.decide(kind: kind, reading: reading, placeHandOnImage: options.placeHandOnImage,
                                    handPlacerInstalled: HandPlacer.isInstalled()) {
        case .textPage(let why): return (nil, .textPage(why))
        case .placeHands: return handLayeredPage(image, reading: reading ?? "")
        case .place(let r): requireAligned = r
        }
        // The engine's Vision reading stalls on the main thread (W42.int-s3); a caller there gets no layer.
        guard !Thread.isMainThread else { return (nil, .textPage("written on the main thread")) }
        guard let cg = image.decoded(), cg.width > 0,
              let vision = TextLayer.visionLines(of: cg, reading: reading) else {
            return (nil, .textPage("Vision could not read the image"))
        }
        guard !vision.isEmpty else { return (nil, .textPage("Vision found no lines")) }
        visionInk = vision
        let lines = TextLayer.aligned(vision, reading: reading, aspect: Double(cg.height) / Double(cg.width))
        if requireAligned, lines.placement != .aligned {
            return (nil, .textPage("the page's kind is unknown and the reading did not align with Vision's lines"))
        }
        guard let written = writeLayer(image, lines: lines) else {
            return (nil, .textPage("the layer could not be written"))
        }
        let route: TextLayerRoute = lines.placement == .aligned ? .visionLinesAligned : .visionOwn
        return (lines, TextLayerOutcome(route: route, reason: nil, lines: lines.lines.count, unplaced: written.unplaced))
    }

    /// Writes the reading on the image, using Vision's line positions when they can hold all the text.
    /// If Vision misses words or lines, keep the full reading as a searchable, unplaced layer and preserve the
    /// original line positions for the compressor.
    private func searchableImagePage(_ image: ImagePageData, reading: String)
        -> (outcome: TextLayerOutcome, lines: TextLayer.Lines?, ink: TextLayer.Lines?) {
        var why = "Vision found no lines"
        var ink: TextLayer.Lines?
        if Thread.isMainThread { why = "written on the main thread" }
        else if let cg = image.decoded(), cg.width > 0 {
            ink = TextLayer.visionLines(of: cg, reading: reading)
            if let vision = ink, !vision.isEmpty {
                why = "the reading did not align with Vision's lines"
                let lines = TextLayer.aligned(vision, reading: reading, aspect: Double(cg.height) / Double(cg.width))
                // The placed layer must hold every word because this form has no separate text page.
                if lines.placement == .aligned {
                    if let written = writeLayer(image, lines: lines), written.unplaced == 0,
                       OutputForm.holds(written.page.string ?? "", every: reading) {
                        return (TextLayerOutcome(route: .visionLinesAligned, reason: nil,
                                                               lines: lines.lines.count, unplaced: 0), lines, vision)
                    }
                    why = "some of the reading's words are not on Vision's lines"
                }
            }
        }
        let lines = OutputForm.unplacedLines(reading)
        let unplacedLayer = TextLayer.lines(lines)
        guard !lines.isEmpty, let written = writeLayer(image, lines: unplacedLayer),
              written.unplaced == 0, OutputForm.holds(written.page.string ?? "", every: reading) else {
            return (.textPage("the reading could not be written as a layer"), nil, nil)
        }
        return (TextLayerOutcome(route: .unplaced, reason: why, lines: lines.count, unplaced: written.unplaced),
                unplacedLayer, ink)
    }

    /// W42.int-s5-hands — a handwritten page's layer from the hand placer: its lines when the page passes the gate
    /// (`HandPlacer.gate`, 0.9), else the text page alone, named with the confidence; the text page is written either
    /// way. Never worse than the plain page.
    private func handLayeredPage(_ image: ImagePageData, reading: String) -> (lines: TextLayer.Lines?, outcome: TextLayerOutcome) {
        switch handPlacement(image, reading: reading) {
        case .failure(let failure): return (nil, .textPage(failure.reason))
        case .success(let placed):
            if let refusal = TextLayerRule.handPlacementRefusal(placed, reading: reading) {
                return (nil, Self.handOutcome(placed, reason: refusal, unplaced: 0))
            }
            guard let written = writeLayer(image, lines: placed.lines) else {
                return (nil, .textPage("the layer could not be written"))
            }
            // The writer can sort columns or omit a line after alignment. Check the actual layer as read back.
            guard written.unplaced == 0, TextLayerRule.preservesReadingOrder(reading, placed: written.page.string ?? "") else {
                return (nil, Self.handOutcome(placed, reason: TextLayerRule.orderReason, unplaced: written.unplaced))
            }
            return (placed.lines, Self.handOutcome(placed, reason: nil, unplaced: 0))
        }
    }

    private struct HandFailure: Error { let reason: String }

    /// The hand placer run on the image page as drawn, or why it could not run.
    private func handPlacement(_ image: ImagePageData, reading: String) -> Result<HandPlacer.Placement, HandFailure> {
        guard !Thread.isMainThread else { return .failure(HandFailure(reason: "written on the main thread")) }
        guard let cg = image.decoded(), cg.width > 0 else {
            return .failure(HandFailure(reason: "the image could not be decoded for the handwriting placer"))
        }
        do {
            let placed = try LocalModelSupervisor.runExternalModelSync(named: "hand-placer", isCancelled: { Task.isCancelled }) { cancelled in
                try HandPlacer.place(image: cg, reading: reading, isCancelled: cancelled)
            }
            return .success(placed)
        } catch {
            return .failure(HandFailure(reason: "handwriting: \(error.localizedDescription)"))
        }
    }

    /// A hand placement's outcome: placed (`reason` nil) or sent to the text page by the gate.
    private static func handOutcome(_ placed: HandPlacer.Placement, reason: String?, unplaced: Int) -> TextLayerOutcome {
        TextLayerOutcome(route: reason == nil ? .handBllaCtc : .textPage, reason: reason,
                         lines: reason == nil ? placed.lines.lines.count : 0, unplaced: unplaced,
                         handConfidence: placed.confidence, handSeconds: placed.seconds, handPeakMB: placed.peakMB)
    }

    /// The image page with `lines` written over it as its invisible layer, read back into memory; nil on any failure.
    private func writeLayer(_ image: ImagePageData, lines: TextLayer.Lines) -> (page: PDFPage, unplaced: Int)? {
        guard !Task.isCancelled else { return nil }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ap-layer-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            ProcessorScratch.excludeFromBackup(dir)
            let plainURL = dir.appendingPathComponent("image.pdf"), layeredURL = dir.appendingPathComponent("layered.pdf")
            try image.pdf.write(to: plainURL)
            let unplaced = try TextLayer.write(imagePage: plainURL, lines: lines, imageFrame: image.frame, to: layeredURL)
            guard let page = PDFDocument(data: try Data(contentsOf: layeredURL))?.page(at: 0) else { return nil }
            return (page, unplaced)
        } catch { return nil }
    }

    // MARK: - Image Page

    /// The image page as a one-page PDF, the pixels it shows and where they sit on the page.
    struct ImagePageData {
        var pdf: Data
        /// Decodes the embedded image, as drawn (oriented and turned): what the layer's lines are read from.
        var decoded: () -> CGImage?
        /// Where the image sits on the page, normalised, top-left origin.
        var frame: CGRect
        /// The median line slope the image was turned level by (`ReadingCopy`); nil when it was left as it was.
        var straightenedDegrees: Double? = nil
    }

    /// `straighten` (W42.int-s5, `straightenReadingCopy`): when the oriented, turned image's lines slope by a median of
    /// 1 degree or more, the page shows it turned level on a canvas that holds all of it, encoded once toward the
    /// target like any re-encoded page. A level page, an unreadable angle, or a call on the main thread (Vision reads
    /// the angle) leaves the page as it would be without the switch.
    private func makeImagePageData(imageURL: URL, rotationDegrees: Int = 0, targetMB: Double = 0,
                                   straighten: Bool = false) -> ImagePageData? {
        guard let imageSource = CGImageSourceCreateWithURL(imageURL as CFURL, nil) else { return nil }

        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let sourceType = CGImageSourceGetType(imageSource) as? String
        let noRotation = rotationDegrees == 0 || rotationDegrees % 360 == 0

        // Is the source already within the PDF image-size target? (targetMB <= 0 means no limit.)
        let underTarget: Bool = {
            guard targetMB > 0 else { return true }
            let size = ((try? FileManager.default.attributesOfItem(atPath: imageURL.path))?[.size] as? NSNumber)?.intValue ?? Int.max
            return Double(size) <= targetMB * 1_000_000
        }()

        let jpegData: Data
        let embedWidth: Int
        let embedHeight: Int
        let colorSpace: String

        // The verbatim fast path embeds the original JPEG bytes with a /ColorSpace derived from the
        // file header. Only take it for definitively RGB/Gray JPEGs — CMYK/YCCK/unknown headers can
        // disagree with the DCTDecode stream's component count and render page 1 with wrong colors,
        // so those fall through to the decode+re-encode path where /ColorSpace matches the real image.
        let headerColorModel = properties?[kCGImagePropertyColorModel] as? String
        let fastPathColorSafe = headerColorModel == (kCGImagePropertyColorModelRGB as String)
            || headerColorModel == (kCGImagePropertyColorModelGray as String)

        // The image as the page shows it: decoded, EXIF orientation resolved, the app's rotation applied.
        func orientedImage() -> CGImage? {
            guard let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else { return nil }
            let baseImage: CGImage
            if sourceType == "public.jpeg" && orientation == 1 {
                baseImage = cgImage
            } else {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceThumbnailMaxPixelSize: max(cgImage.width, cgImage.height),
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                guard let oriented = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) else { return nil }
                baseImage = oriented
            }
            return noRotation ? baseImage : ImageEncoding.rotate(baseImage, byDegreesClockwise: rotationDegrees)
        }
        func components(_ image: CGImage) -> String {
            switch image.colorSpace?.numberOfComponents ?? 3 {
            case 1: return "/DeviceGray"
            case 4: return "/DeviceCMYK"
            default: return "/DeviceRGB"
            }
        }

        var decoded: CGImage?
        if straighten, !Thread.isMainThread, let image = orientedImage() {
            decoded = image
            if let turn = ReadingCopy.straighteningTurn(for: image), let level = ReadingCopy.straightened(image, by: turn),
               let enc = ImageEncoding.encodeToTargetMB(level, targetMB: targetMB, quality: 0.90),
               var page = imagePageData(jpeg: enc.data, width: enc.width, height: enc.height, colorSpace: components(level)) {
                page.straightenedDegrees = turn
                return page
            }
        }

        if noRotation && sourceType == "public.jpeg" && orientation == 1 && underTarget && fastPathColorSafe {
            // Verbatim fast path: unrotated, normal-orientation JPEG already within target → embed the
            // original bytes as-is (no decode, no re-encode). Dims/color-model come from the file header.
            guard let data = try? Data(contentsOf: imageURL),
                  let w = properties?[kCGImagePropertyPixelWidth] as? Int,
                  let h = properties?[kCGImagePropertyPixelHeight] as? Int else { return nil }
            jpegData = data
            embedWidth = w
            embedHeight = h
            colorSpace = Self.pdfColorSpace(forColorModel: headerColorModel)
        } else {
            // Decode, resolve EXIF orientation, apply any LLM rotation, then encode toward the PDF image
            // size target (targetMB <= 0 → full-resolution encode at quality 0.90, i.e. prior behavior).
            guard let finalImage = decoded ?? orientedImage() else { return nil }

            // Size toward the target on the FINAL oriented/rotated image (so the long edge is correct).
            guard let enc = ImageEncoding.encodeToTargetMB(finalImage, targetMB: targetMB, quality: 0.90) else { return nil }
            jpegData = enc.data
            embedWidth = enc.width
            embedHeight = enc.height

            // Detect color space from the final (possibly rotated) image; dimensions may be downscaled
            // but the component count is preserved, so the embedded /ColorSpace stays correct.
            colorSpace = components(finalImage)
        }

        return imagePageData(jpeg: jpegData, width: embedWidth, height: embedHeight, colorSpace: colorSpace)
    }

    /// The one-page PDF that shows `jpeg` (`width` x `height` pixels) centred on a letter page.
    private func imagePageData(jpeg jpegData: Data, width embedWidth: Int, height embedHeight: Int,
                               colorSpace: String) -> ImagePageData? {
        guard !jpegData.isEmpty, embedWidth > 0, embedHeight > 0 else { return nil }

        // Calculate positioning centered on letter-size page
        let pageWidth = 612.0
        let pageHeight = 792.0
        let scale = min(pageWidth / Double(embedWidth), pageHeight / Double(embedHeight))
        let drawWidth = Double(embedWidth) * scale
        let drawHeight = Double(embedHeight) * scale
        let drawX = (pageWidth - drawWidth) / 2
        let drawY = (pageHeight - drawHeight) / 2

        // Build a minimal PDF with JPEG bytes embedded via DCTDecode
        let pdfBytes: Data = buildPDFWithJPEG(
            jpegData: jpegData, colorSpace: colorSpace,
            imageWidth: embedWidth, imageHeight: embedHeight,
            pageWidth: pageWidth, pageHeight: pageHeight,
            drawX: drawX, drawY: drawY,
            drawWidth: drawWidth, drawHeight: drawHeight
        )

        let embedded = jpegData
        let frame = CGRect(x: drawX / pageWidth, y: (pageHeight - drawY - drawHeight) / pageHeight,
                           width: drawWidth / pageWidth, height: drawHeight / pageHeight)
        return ImagePageData(pdf: pdfBytes, decoded: {
            guard let src = CGImageSourceCreateWithData(embedded as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        }, frame: frame)
    }

    /// Maps a CGImageSource color model (kCGImagePropertyColorModel*) to the PDF /ColorSpace name.
    /// Equivalent to the decoded-image `numberOfComponents` mapping used on the slow path
    /// (Gray→1, CMYK→4, RGB/other→3), but derived from the file header without a full decode.
    private static func pdfColorSpace(forColorModel model: String?) -> String {
        guard let model else { return "/DeviceRGB" }
        if model == (kCGImagePropertyColorModelGray as String) { return "/DeviceGray" }
        if model == (kCGImagePropertyColorModelCMYK as String) { return "/DeviceCMYK" }
        return "/DeviceRGB"
    }

    /// Constructs raw PDF bytes with the JPEG data embedded as a DCTDecode image stream.
    /// This avoids decompressing the JPEG to a bitmap — the PDF size ≈ JPEG size + ~1 KB overhead.
    private func buildPDFWithJPEG(
        jpegData: Data, colorSpace: String,
        imageWidth: Int, imageHeight: Int,
        pageWidth: Double, pageHeight: Double,
        drawX: Double, drawY: Double,
        drawWidth: Double, drawHeight: Double
    ) -> Data {
        // Content stream: transform matrix then draw image
        let contentStream = String(format: "q %.4f 0 0 %.4f %.4f %.4f cm /Im0 Do Q",
                                   drawWidth, drawHeight, drawX, drawY)
        let contentBytes = Data(contentStream.utf8)

        var pdf = Data()
        func append(_ s: String) { pdf.append(Data(s.utf8)) }
        var offsets: [Int] = []

        append("%PDF-1.4\n%\u{E2}\u{E3}\u{CF}\u{D3}\n")

        // 1: Catalog
        offsets.append(pdf.count)
        append("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")

        // 2: Pages
        offsets.append(pdf.count)
        append("2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n")

        // 3: Page
        offsets.append(pdf.count)
        append("3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(Int(pageWidth)) \(Int(pageHeight))] /Contents 5 0 R /Resources << /XObject << /Im0 4 0 R >> >> >>\nendobj\n")

        // 4: Image XObject — raw JPEG with DCTDecode filter
        offsets.append(pdf.count)
        append("4 0 obj\n<< /Type /XObject /Subtype /Image /Width \(imageWidth) /Height \(imageHeight) /ColorSpace \(colorSpace) /BitsPerComponent 8 /Filter /DCTDecode /Length \(jpegData.count) >>\nstream\n")
        pdf.append(jpegData)
        append("\nendstream\nendobj\n")

        // 5: Content stream
        offsets.append(pdf.count)
        append("5 0 obj\n<< /Length \(contentBytes.count) >>\nstream\n")
        pdf.append(contentBytes)
        append("\nendstream\nendobj\n")

        // Cross-reference table
        let xrefOffset = pdf.count
        append("xref\n0 6\n")
        append("0000000000 65535 f \n")
        for offset in offsets {
            append(String(format: "%010d 00000 n \n", offset))
        }

        // Trailer
        append("trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n")

        return pdf
    }

    // MARK: - Text Page

    /// The text page alone, as a one-page PDF: what Improve OCR puts in place of an old text page
    /// (`ReOCRIncrementalWriter`), made exactly as `generate` makes it. Nil when PDFKit cannot serialize it.
    func textPageData(result: OCRResult, model: LLMModel, originalFileName: String? = nil,
                      gatewayDisplayName: String? = nil, localAgentDisplayName: String? = nil,
                      localAgentModelName: String? = nil, textColumns: Int = 1,
                      sourceDates: PDFSourceDates? = nil, pageKind: OCRPageKind? = nil,
                      straightenedDegrees: Double? = nil) -> Data? {
        let header = headerBlock(result: result, model: model, originalFileName: originalFileName,
                                 gatewayDisplayName: gatewayDisplayName, localAgentDisplayName: localAgentDisplayName,
                                 localAgentModelName: localAgentModelName, sourceDates: sourceDates, pageKind: pageKind,
                                 straightenedDegrees: straightenedDegrees)
        let doc = PDFDocument()
        doc.insert(textPage(header: header, result: result, textColumns: textColumns), at: 0)
        // PDFKit, not `archivalData`: PDFKit writes the page's own `/Rotate 0`, so the page shows upright in a file whose
        // page tree passes a turn down to its pages, and a page with no image has nothing PDFKit's write breaks PDF/A on.
        return doc.dataRepresentation()
    }

    /// A text page's header block (SPEC/tag-format.md §"Page-2 header"), ending in its blank separator, with the lines
    /// fitted to one line each. `carried` is the same block as the searchable form's XMP carries it (`PDFHeaderCarrier`).
    struct HeaderBlock {
        var text: String
        var fitRanges: [NSRange]
        var carried: String { PDFHeaderCarrier.storable(text.trimmingCharacters(in: .newlines)) }
    }

    func headerBlock(result: OCRResult, model: LLMModel, originalFileName: String? = nil,
                     gatewayDisplayName: String? = nil, localAgentDisplayName: String? = nil,
                     localAgentModelName: String? = nil, sourceDates: PDFSourceDates? = nil,
                     pageKind: OCRPageKind? = nil, straightenedDegrees: Double? = nil) -> HeaderBlock {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "d MMMM yyyy"
        let dateStr = dateFormatter.string(from: Date())

        var headerLine = "Extracted text."
        var provenanceRange: NSRange?
        if let fileName = originalFileName { headerLine += "\n" + Self.headerFileName(fileName) }
        // Keep actual-reader precedence, then sanitize both display positions for every backend.
        // A custom gateway/CLI label cannot inject another separator or a Kind/header line.
        let providerName: String
        let modelName: String
        if let imported = result.imported {
            providerName = imported.headerSource; modelName = imported.headerModel
        } else if let reader = result.secondReader {
            providerName = reader.provider; modelName = reader.model
        } else if let routed = result.pageReader, routed.isRouted || routed.reason == .lowVisionConfidence {
            providerName = routed.provider; modelName = routed.model
        } else if let localName = localAgentDisplayName {
            providerName = localName; modelName = localAgentModelName ?? "CLI default"
        } else if let gwName = gatewayDisplayName {
            providerName = gwName; modelName = model.displayName
        } else {
            providerName = model.provider.rawValue; modelName = model.displayName
        }
        let correction = result.imageCorrectionApplied == true ? " + Qwen3.6 27B image correction (OpenRouter)" : ""
        let metaLine = "\(ImportedReading.headerComponent(providerName)) · \(ImportedReading.headerComponent(modelName))\(correction) · \(dateStr)"
        provenanceRange = NSRange(location: headerLine.utf16.count + 1, length: metaLine.utf16.count)
        headerLine += "\n\(metaLine)"
        if let classification = result.classification {
            headerLine += "\nClassification: \(classification.displayName)"
        }
        // Kind is distinct from segmentation classification. Validate imported freeform kinds;
        // missing/unknown (including "mixed") stays absent, never guessed printed.
        if let kind = pageKind ?? result.pageReader?.headerKind
            ?? result.imported?.kind.flatMap(OCRPageKind.init(rawValue:)) {
            headerLine += "\n\(PDFHeaderParser.kindPrefix)\(kind.rawValue)"
        }
        // W37.dual-date — the document's own date / covering-letter date, after Classification and
        // before the blank separator, only when known at render time (see `PDFSourceDates`).
        var fitRanges = provenanceRange.map { [$0] } ?? []
        for line in sourceDates?.headerLines ?? [] {
            // W46.date-route-header, W47.item-fields-build: these quote the document, fitted to one line like provenance.
            if PDFSourceDates.isFitted(line) {
                fitRanges.append(NSRange(location: headerLine.utf16.count + 1, length: line.utf16.count))
            }
            headerLine += "\n\(line)"
        }
        if let degrees = straightenedDegrees, let line = PDFHeaderParser.straighteningLine(degrees: degrees) {
            headerLine += "\n" + line
        }
        headerLine += "\n\n"
        return HeaderBlock(text: headerLine, fitRanges: fitRanges)
    }

    private func textPage(header: HeaderBlock, result: OCRResult, textColumns: Int, notice: String? = nil) -> PDFPage {
        layoutTextPage(headerLine: header.text, fitRanges: header.fitRanges, bodyText: notice ?? Self.textPageBody(result),
                       textColumns: textColumns)
    }

    /// The body the generated text page actually carries, including a placeholder if OCR returned no text.
    static func textPageBody(_ result: OCRResult) -> String {
        if let text = result.text, !text.isEmpty { return text }
        var message = "No text returned by model."
        if let error = result.errorMessage { message += "\n\n\(error)" }
        if let code = result.errorCode { message += "\n\nError code: \(code)" }
        return message
    }

    /// The source-name line as written: the source's file name, its control characters made spaces; every other
    /// character, a U+00A0 included, kept as it is.
    static func headerFileName(_ fileName: String) -> String {
        fileName.components(separatedBy: .controlCharacters).joined(separator: " ")
    }

    /// Lays out one text page: `headerLine` (ending in its blank separator) above `bodyText`. Each of `fitRanges`
    /// (a whole header line) is shrunk until it fits on one line, so the parser reads it back as one line.
    func layoutTextPage(headerLine: String, fitRanges: [NSRange], bodyText: String, textColumns: Int) -> PDFPage {
        let headerParaStyle = NSMutableParagraphStyle()
        headerParaStyle.lineSpacing = 4
        headerParaStyle.paragraphSpacing = 2
        headerParaStyle.lineBreakMode = .byCharWrapping

        let bodyParaStyle = NSMutableParagraphStyle()
        bodyParaStyle.lineSpacing = 4
        bodyParaStyle.paragraphSpacing = 6
        bodyParaStyle.lineBreakMode = .byCharWrapping

        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let bodyFont = NSFont(name: "Georgia", size: 11) ?? NSFont.systemFont(ofSize: 11)

        let headerAttr: [NSAttributedString.Key: Any] = [
            .font: headerFont,
            .foregroundColor: NSColor.darkGray,
            .paragraphStyle: headerParaStyle
        ]
        let bodyAttr: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: NSColor.black,
            .paragraphStyle: bodyParaStyle
        ]

        let headerString = NSMutableAttributedString(string: headerLine, attributes: headerAttr)
        let bodyString = NSAttributedString(string: bodyText, attributes: bodyAttr)

        let pageWidth: CGFloat = 612
        let margin: CGFloat = 54
        let fullTextWidth = pageWidth - 2 * margin
        // Freeform gateway/CLI/cluster labels can wrap across several extracted lines. Fit every
        // provenance line, preserving its full display labels in the same single-line grammar.
        for range in fitRanges {
            // SF's optical metrics change with point size: a one-shot ratio measured at 11pt
            // can still wrap at the smaller font. Re-measure the actual fitted font before layout.
            var pointSize = headerFont.pointSize
            for _ in 0..<8 {
                let meta = headerString.attributedSubstring(from: range)
                let width = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(meta), nil, nil, nil))
                if width <= fullTextWidth * 0.98 { break }
                pointSize *= fullTextWidth * 0.98 / width
                headerString.addAttribute(.font,
                    value: NSFont.systemFont(ofSize: pointSize, weight: .semibold), range: range)
            }
        }
        let cols = SessionProcessingConfig.clampTextColumns(textColumns)

        // --- Measure the header (always single-column, full width) ---
        let headerFS = CTFramesetterCreateWithAttributedString(headerString as CFAttributedString)
        let headerRange = CFRangeMake(0, headerString.length)
        let headerMeasured = CTFramesetterSuggestFrameSizeWithConstraints(
            headerFS, headerRange, nil, CGSize(width: fullTextWidth, height: .greatestFiniteMagnitude), nil)
        var headerHeight = ceil(headerMeasured.height) + 4
        for _ in 0..<50 {
            let r = CGRect(x: 0, y: 0, width: fullTextWidth, height: headerHeight)
            let f = CTFramesetterCreateFrame(headerFS, headerRange, CGPath(rect: r, transform: nil), nil)
            let v = CTFrameGetVisibleStringRange(f)
            if v.location + v.length >= headerString.length { break }
            headerHeight += 24
        }

        // --- Measure + lay out the body in N columns ---
        let columnGap: CGFloat = cols > 1 ? 18 : 0
        let columnWidth = (fullTextWidth - columnGap * CGFloat(cols - 1)) / CGFloat(cols)

        let bodyFS = CTFramesetterCreateWithAttributedString(bodyString as CFAttributedString)
        let bodyFullRange = CFRangeMake(0, bodyString.length)

        // For single-column, measure the same way as before (one frame, grow until all visible).
        // For multi-column, flow text through column frames of a fixed height, adding rows of
        // columns until all text is placed. Use letter-page-body-height as the column height.
        let bodyHeight: CGFloat
        if cols == 1 {
            let bodyMeasured = CTFramesetterSuggestFrameSizeWithConstraints(
                bodyFS, bodyFullRange, nil, CGSize(width: columnWidth, height: .greatestFiniteMagnitude), nil)
            var h = ceil(bodyMeasured.height) + 4
            for _ in 0..<200 {
                let r = CGRect(x: 0, y: 0, width: columnWidth, height: h)
                let f = CTFramesetterCreateFrame(bodyFS, bodyFullRange, CGPath(rect: r, transform: nil), nil)
                let v = CTFrameGetVisibleStringRange(f)
                if v.location + v.length >= bodyString.length { break }
                h += 24
            }
            bodyHeight = h
        } else {
            // Multi-column: flow through fixed-height column frames.
            // Each "row" of columns is one letter-page-body-height tall.
            let rowHeight: CGFloat = 792 - 2 * margin - headerHeight
            let maxRowHeight = max(rowHeight, 200)
            var charIndex = 0
            var totalRows = 0
            while charIndex < bodyString.length {
                totalRows += 1
                for _ in 0..<cols {
                    if charIndex >= bodyString.length { break }
                    let remaining = CFRangeMake(charIndex, bodyString.length - charIndex)
                    let colRect = CGRect(x: 0, y: 0, width: columnWidth, height: maxRowHeight)
                    let colFrame = CTFramesetterCreateFrame(bodyFS, remaining, CGPath(rect: colRect, transform: nil), nil)
                    let visible = CTFrameGetVisibleStringRange(colFrame)
                    if visible.length == 0 { charIndex = bodyString.length; break }
                    charIndex += visible.length
                }
            }
            bodyHeight = maxRowHeight * CGFloat(totalRows)
        }

        let totalTextHeight = headerHeight + bodyHeight
        let pageHeight = max(792, totalTextHeight + 2 * margin)
        let pageSize = CGSize(width: pageWidth, height: pageHeight)

        let pdfData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return PDFPage()
        }

        context.beginPDFPage(nil)
        context.setFillColor(CGColor.white)
        context.fill(CGRect(origin: .zero, size: pageSize))

        // --- Draw the header (single-column, full width, at the top) ---
        let headerOriginY = pageHeight - margin - headerHeight
        let headerRect = CGRect(x: margin, y: headerOriginY, width: fullTextWidth, height: headerHeight)
        let headerFrame = CTFramesetterCreateFrame(headerFS, headerRange, CGPath(rect: headerRect, transform: nil), nil)
        CTFrameDraw(headerFrame, context)

        // --- Draw the body columns ---
        if cols == 1 {
            let bodyOriginY = headerOriginY - bodyHeight
            let bodyRect = CGRect(x: margin, y: bodyOriginY, width: columnWidth, height: bodyHeight)
            let bodyFrame = CTFramesetterCreateFrame(bodyFS, bodyFullRange, CGPath(rect: bodyRect, transform: nil), nil)
            CTFrameDraw(bodyFrame, context)
        } else {
            let rowHeight: CGFloat = 792 - 2 * margin - headerHeight
            let maxRowHeight = max(rowHeight, 200)
            var charIndex = 0
            var currentRow = 0
            while charIndex < bodyString.length {
                let rowTopY = headerOriginY - CGFloat(currentRow) * maxRowHeight
                for col in 0..<cols {
                    if charIndex >= bodyString.length { break }
                    let remaining = CFRangeMake(charIndex, bodyString.length - charIndex)
                    let colX = margin + CGFloat(col) * (columnWidth + columnGap)
                    let colRect = CGRect(x: colX, y: rowTopY - maxRowHeight, width: columnWidth, height: maxRowHeight)
                    let colFrame = CTFramesetterCreateFrame(bodyFS, remaining, CGPath(rect: colRect, transform: nil), nil)
                    CTFrameDraw(colFrame, context)
                    let visible = CTFrameGetVisibleStringRange(colFrame)
                    if visible.length == 0 { charIndex = bodyString.length; break }
                    charIndex += visible.length
                }
                currentRow += 1
            }
        }

        context.endPDFPage()
        context.closePDF()

        return pdfPageFromData(pdfData) ?? PDFPage()
    }

    private func pdfPageFromData(_ data: NSMutableData) -> PDFPage? {
        guard let doc = PDFDocument(data: data as Data) else { return nil }
        return doc.page(at: 0)
    }

    /// A letter-size placeholder used when the original image can't be decoded/embedded, so the
    /// output PDF still has an image page (preserving the 2-page contract) and the failure is visible.
    private func makePlaceholderImagePage(note: String) -> PDFPage {
        let pageSize = CGSize(width: 612, height: 792)
        let pdfData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return PDFPage()
        }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor.white)
        context.fill(CGRect(origin: .zero, size: pageSize))
        let attr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.gray
        ]
        let noteString = NSAttributedString(string: note, attributes: attr)
        let fs = CTFramesetterCreateWithAttributedString(noteString as CFAttributedString)
        let rect = CGRect(x: 54, y: pageSize.height - 120, width: pageSize.width - 108, height: 80)
        let frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, noteString.length), CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, context)
        context.endPDFPage()
        context.closePDF()
        return pdfPageFromData(pdfData) ?? PDFPage()
    }

    // MARK: - Multi-page Document Merging

    /// Merge multiple individual per-page PDFs into a single multi-page PDF, their pages in order: a pair's
    /// image1, text1, image2, text2, ..., and a searchable source's one page (W42.int-s5-searchable), whose header the
    /// merged file's XMP carries in its place (`PDFHeaderCarrier`), so a document may mix the two forms.
    /// Throws `PDFError.sourceUnreadable` if any source PDF cannot be loaded (fail-loud
    /// to prevent silent page-drop in this no-undo path).
    /// Returns any warning from the merged file's note-link pass.
    @discardableResult
    func mergeDocumentPDFs(sourcePDFs: [URL], outputURL: URL, catalogueIdentity: CataloguePDFIdentity? = nil,
                           linkPrintedNotes: Bool = true, linkPrintedNavigation: Bool = false,
                           firstPageScans: [URL: PDFNoteLinkWriter.Scan] = [:])
        throws -> NoteLinkReport {
        try Task.checkCancellation()
        let (sources, pageHeaders, scans) = try Self.mergeMetadata(
            sourcePDFs, scansNeeded: linkPrintedNotes || linkPrintedNavigation, firstPageScans: firstPageScans)
        let pageCount = sources.reduce(0) { $0 + $1.count }
        let needsObjectCopy = sources.contains(where: \.needsObjectCopy)
        if pageHeaders != nil || needsObjectCopy {
            do {
                let budget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(pageCount))
                return try SearchableArchival.write(sourcePDFs,
                                                    pageHeaders: pageHeaders ?? Array(repeating: nil, count: pageCount),
                                                    to: outputURL, budget: budget, catalogueIdentity: catalogueIdentity,
                                                    linkPrintedNotes: linkPrintedNotes, linkPrintedNavigation: linkPrintedNavigation,
                                                    noteScans: scans)
            } catch {
                try Task.checkCancellation()
                if needsObjectCopy { throw error }
                NSLog("ArchiveProcessor: merge through qpdf failed (%@); merging through Quartz", "\(error)")
            }
        }
        return try Self.writeQuartz(to: outputURL, pageCount: pageCount, pageHeaders: pageHeaders,
                                    catalogueIdentity: catalogueIdentity, linkPrintedNotes: linkPrintedNotes,
                                    linkPrintedNavigation: linkPrintedNavigation, noteScans: scans) { context in
            for source in sources {
                try Task.checkCancellation()
                try autoreleasepool {
                    // Reopen one source at a time and refuse a changed page count or carrier.
                    guard let doc = PDFDocument(url: source.url), !doc.isLocked, doc.pageCount == source.count,
                          doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:)) == source.carried,
                          !Self.needsObjectCopy(doc) else {
                        throw PDFError.sourceUnreadable(source.url)
                    }
                    for index in 0..<source.count {
                        try Task.checkCancellation()
                        try autoreleasepool {
                            guard let page = doc.page(at: index) else { throw PDFError.sourceUnreadable(source.url) }
                            Self.drawArchivalPage(page.pageRef, in: context)
                        }
                    }
                }
            }
        }
    }

    private struct MergeSource {
        let url: URL
        let count: Int
        let carried: [String?]?
        let needsObjectCopy: Bool
    }

    private static func hasGlyphlessOCR(_ document: PDFDocument) -> Bool {
        (0..<document.pageCount).contains { document.page(at: $0)?.pageRef.map(TextLayer.hasGlyphlessOCR) == true }
    }

    static func needsObjectCopy(_ document: PDFDocument) -> Bool {
        (0..<document.pageCount).contains { index in
            guard let page = document.page(at: index) else { return false }
            return !page.annotations.isEmpty || page.pageRef.map(TextLayer.hasGlyphlessOCR) == true
        }
    }

    private static func mergeMetadata(
        _ sourcePDFs: [URL], scansNeeded: Bool, firstPageScans: [URL: PDFNoteLinkWriter.Scan]
    ) throws -> ([MergeSource], [String?]?, [Int: PDFNoteLinkWriter.Scan]) {
        var sources: [MergeSource] = []
        var headers: [String?] = []
        var scans: [Int: PDFNoteLinkWriter.Scan] = [:]
        var openImage: URL?
        for (n, url) in sourcePDFs.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let doc = PDFDocument(url: url), !doc.isLocked else { throw PDFError.sourceUnreadable(url) }
                let count = doc.pageCount
                let carried = doc.documentRef.flatMap(PDFHeaderCarrier.pages(of:))
                // A list that does not fit would be read as pairs and its headers lost.
                if let carried, carried.count != count { throw PDFError.sourceUnreadable(url) }
                let roles = carried.map { PDFPageRole.roles(carried: $0, pageCount: count) } ?? PDFPageRole.pairs(count)
                if n < sourcePDFs.count - 1, roles.last == .image, openImage == nil { openImage = url }
                if scansNeeded {
                    for index in roles.indices where roles[index] != .text {
                        let mergedIndex = headers.count + index
                        // Header fallback also gates PDFs written before a resumed run could retain in-memory lines.
                        let header: PDFPageHeader?
                        if roles[index] == .searchable {
                            header = carried?[index].flatMap { PDFHeaderParser.parse($0).header }
                        } else if roles.indices.contains(index + 1), roles[index + 1] == .text {
                            header = doc.page(at: index + 1).flatMap { PDFHeaderParser.parse($0).header }
                        } else {
                            header = nil
                        }
                        if !allowsNoteLinks(kind: header?.kind?.rawValue, classification: header?.classification) {
                            scans[mergedIndex] = .skip
                        } else if index == 0 {
                            scans[mergedIndex] = firstPageScans[url]
                        }
                    }
                }
                sources.append(MergeSource(url: url, count: count, carried: carried, needsObjectCopy: needsObjectCopy(doc)))
                headers.append(contentsOf: carried ?? Array(repeating: nil, count: count))
            }
        }
        let pageHeaders: [String?]? = headers.contains { $0 != nil } ? headers : nil
        // A carried list would pair a trailing image with the next source's page.
        if pageHeaders != nil, let openImage { throw PDFError.sourceUnreadable(openImage) }
        return (sources, pageHeaders, scans)
    }
}

enum PDFError: Error {
    case writeFailed
    case sourceUnreadable(URL)
}
