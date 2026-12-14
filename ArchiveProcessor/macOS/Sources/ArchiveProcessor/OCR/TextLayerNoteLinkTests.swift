#if DEBUG
import AppKit
import ArchiveCore
import CoreText
import CPDFium
import Foundation
import ImageIO
import ProcessorCore
import PDFKit
import VisionOCRKit

@MainActor
extension TextLayerTestDriver {
    static func printedNavigationChecks(in dir: URL) {
        guard let qpdf = CompressedPage.qpdf else { return check("printed navigation requires qpdf", false) }
        let book: [[(String, Int, Int)]] = [
            [("Contents", 520, 740), ("The first chapter .......... 1", 100, 590),
             ("An important section .......... 2", 150, 530), ("The last chapter .......... 3", 100, 470)],
            [("ARCHIVE CHAPTER 1", 100, 808), ("The first chapter", 100, 700), ("The first chapter opens here.", 100, 600)],
            [("ARCHIVE CHAPTER 2", 100, 808), ("An important section", 100, 700), ("The second page opens here.", 100, 600)],
            [("ARCHIVE CHAPTER 3", 100, 808), ("The last chapter", 100, 700), ("The last chapter opens here.", 100, 600)],
            [("Index", 620, 740), ("Archives, 1, 3", 100, 590), ("Books, 2", 100, 525), ("Cities, 55", 100, 460)],
        ]
        let work = dir.appendingPathComponent("printed-navigation", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
            let generator = PDFGenerator()
            let model = LLMModel.appleVisionModels[0]
            var parts: [URL] = []
            var unannotated: [URL] = []
            var originals: [Data] = []
            for (index, page) in book.enumerated() {
                let leaf = work.appendingPathComponent(String(index), isDirectory: true)
                try FileManager.default.createDirectory(at: leaf, withIntermediateDirectories: false)
                let image = leaf.appendingPathComponent("page.jpg")
                let pdf = leaf.appendingPathComponent("output.pdf")
                guard makeNavigationScan(page, at: image) else { return check("draw navigation fixture", false) }
                originals.append(try Data(contentsOf: image))
                let result = OCRResult(text: page.map { $0.0 }.joined(separator: "\n"), classification: nil, errorMessage: nil, errorCode: nil)
                let out = try generator.generateOutput(imageURL: image, result: result, model: model, outputURL: pdf,
                                                       pageKind: .typewritten, textLayer: nil, linkPrintedNotes: false,
                                                       linkPrintedNavigation: true)
                check("single printed scan \(index + 1) stays quiet", !out.noteLinks.hasWarning &&
                      PDFDocument(url: pdf)?.outlineRoot == nil)
                unannotated.append(pdf)
                if index == 1 {
                    let note = PrintedNoteLinks.Link(source: 0, marker: CGRect(x: 200, y: 400, width: 8, height: 8),
                                                     target: 0, note: CGRect(x: 100, y: 280, width: 60, height: 12))
                    parts.append(try PDFNoteLinkWriter.append([note], to: pdf, budget: PDFChildBudget(), qpdf: qpdf))
                } else {
                    parts.append(pdf)
                }
            }
            let baseline = work.appendingPathComponent("book-without-navigation.pdf")
            let linked = work.appendingPathComponent("book-with-navigation.pdf")
            try generator.mergeDocumentPDFs(sourcePDFs: parts, outputURL: baseline, linkPrintedNotes: false)
            let report = try generator.mergeDocumentPDFs(sourcePDFs: parts, outputURL: linked, linkPrintedNotes: false,
                                                         linkPrintedNavigation: true)
            guard let plain = PDFDocument(url: baseline), let nav = PDFDocument(url: linked) else {
                return check("navigation outputs open", false)
            }
            func targets(_ document: PDFDocument, from index: Int) -> [Int] {
                document.page(at: index)?.annotations.compactMap { $0.destination?.page.map(document.index(for:)) } ?? []
            }
            check("opt-in leaves default output clear", plain.outlineRoot == nil && targets(plain, from: 0).isEmpty &&
                  targets(plain, from: 8).isEmpty)
            check("Navigation pass completes without warning", !report.hasWarning, report.details() ?? "")
            let contents = targets(nav, from: 0)
            let index = targets(nav, from: 8)
            check("Contents and index navigate to image pages across interleaved OCR pages",
                  contents == [2, 4, 6] && index == [2, 6, 4], "contents \(contents), index \(index)")
            if let entries = nav.outlineRoot {
                let first = entries.numberOfChildren > 0 ? entries.child(at: 0) : nil
                let nested = first.flatMap { $0.numberOfChildren > 0 ? $0.child(at: 0) : nil }
                let last = entries.numberOfChildren > 2 ? entries.child(at: 2) : nil
                check("PDFKit reads the chapter, child and index bookmarks", entries.numberOfChildren == 3
                      && first?.label == "The first chapter" && first?.destination?.page.map(nav.index(for:)) == 2
                      && nested?.label == "An important section" && nested?.destination?.page.map(nav.index(for:)) == 4
                      && last?.label == "Index" && last?.destination?.page.map(nav.index(for:)) == 8, "\(entries)")
            } else {
                check("PDFKit reads the chapter, child and index bookmarks", false)
            }
            let hits = nav.page(at: 8)?.annotations ?? []
            check("Index locators are distinct, invisible, printable link rectangles", hits.count == 3
                  && hits[0].bounds.maxX < hits[1].bounds.minX && hits.allSatisfy {
                      $0.shouldPrint && $0.shouldDisplay && $0.border?.lineWidth == 0 && !$0.hasAppearanceStream
                  })
            check("Printed note survives merged navigation", targets(nav, from: 2) == [2] &&
                  nav.page(at: 2)?.annotations.first?.value(forAnnotationKey: .name) as? String ==
                  plain.page(at: 2)?.annotations.first?.value(forAnnotationKey: .name) as? String)
            check("Every JPEG stream matches the input byte for byte", originals.enumerated().allSatisfy { i, image in
                nav.page(at: 2 * i).map(jpegStreams)?.contains(image) == true
            })
            check("Every PDF text page reads back identically", (0..<plain.pageCount).allSatisfy {
                plain.page(at: $0)?.string == nav.page(at: $0)?.string
            })
            func contentStreams(in pdf: URL) throws -> [[Data]] {
                let budget = PDFChildBudget()
                let json = try SearchableArchival.run(qpdf, ["--json=2", "--json-key=pages", pdf.path], budget: budget)
                guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any],
                      let pages = object["pages"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
                return try pages.map { page in
                    guard let contents = page["contents"] as? [String] else { throw CocoaError(.fileReadCorruptFile) }
                    return try contents.map { ref in
                        let numbers = ref.split(separator: " ").prefix(2).joined(separator: ",")
                        return try SearchableArchival.run(qpdf, [pdf.path, "--show-object=" + numbers, "--raw-stream-data"],
                                                          budget: budget)
                    }
                }
            }
            let baseStreams = try contentStreams(in: baseline)
            let linkedStreams = try contentStreams(in: linked)
            check("Navigation preserves the stored PDF content streams", baseStreams.count == 10 &&
                  baseStreams.allSatisfy { !$0.isEmpty } && baseStreams == linkedStreams)
            let paired = work.appendingPathComponent("paired-book-with-navigation.pdf")
            let pairedReport = try generator.mergeDocumentPDFs(sourcePDFs: unannotated, outputURL: paired,
                                                               linkPrintedNotes: false, linkPrintedNavigation: true)
            if let pairs = PDFDocument(url: paired) {
                check("Quartz pair merge also links contents and index", !pairedReport.hasWarning
                      && targets(pairs, from: 0) == [2, 4, 6] && targets(pairs, from: 8) == [2, 6, 4],
                      pairedReport.details() ?? "")
                check("Quartz pair merge keeps the original JPEG streams", originals.enumerated().allSatisfy { i, image in
                    pairs.page(at: 2 * i).map(jpegStreams)?.contains(image) == true
                })
            } else {
                check("Quartz pair merge opens", false)
            }
            let independent = PDFium.serialized { () -> Bool in
                guard let pdf = linked.path.withCString({ FPDF_LoadDocument($0, nil) }) else { return false }
                defer { FPDF_CloseDocument(pdf) }
                guard let chapter = FPDFBookmark_GetFirstChild(pdf, nil),
                      let subsection = FPDFBookmark_GetFirstChild(pdf, chapter),
                      let idx = FPDF_LoadPage(pdf, 8) else { return false }
                defer { FPDF_ClosePage(idx) }
                var start: Int32 = 0
                var link: FPDF_LINK?
                var pages: [Int32] = []
                while FPDFLink_Enumerate(idx, &start, &link) != 0 {
                    pages.append(FPDFDest_GetDestPageIndex(pdf, FPDFLink_GetDest(pdf, link)))
                }
                return FPDFDest_GetDestPageIndex(pdf, FPDFBookmark_GetDest(pdf, chapter)) == 2
                    && FPDFDest_GetDestPageIndex(pdf, FPDFBookmark_GetDest(pdf, subsection)) == 4
                    && pages == [2, 6, 4]
            }
            check("PDFium independently reads the nested outline and index targets", independent)
            archivalChecks("book with printed navigation", linked)
            if let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
                for pdf in [baseline, linked, paired] {
                    try FileManager.default.copyItem(at: pdf, to: URL(fileURLWithPath: keep).appendingPathComponent(pdf.lastPathComponent))
                }
            }
        } catch {
            check("printed navigation contract", false, error.localizedDescription)
        }
    }

    private static func makeNavigationScan(_ text: [(String, Int, Int)], at url: URL) -> Bool {
        guard let ctx = CGContext(data: nil, width: 1400, height: 870, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return false }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1400, height: 870))
        let font = CTFontCreateWithName("Courier" as CFString, 36, nil)
        for (line, x, y) in text {
            let styled = CFAttributedStringCreate(nil, line as CFString, [kCTFontAttributeName: font] as CFDictionary)!
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(styled), ctx)
        }
        guard let image = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    /// Scratch PDF/A functional check. The same two numbers restart in Chapter 2, which must
    /// link to its own notes, and a repeated marker must make the chapter abstain.
    static func noteLinkChecks(in dir: URL, source: URL) {
        typealias Notes = PrintedNoteLinks
        guard let qpdf = CompressedPage.qpdf else {
            check("note links skipped without qpdf", true)
            return
        }
        do {
            let work = try PDFGenerator.stagingDirectory(in: dir)
            defer { try? FileManager.default.removeItem(at: work) }
            try noteLinkSwitchChecks(in: work)
            var ordinal = 0
            func generated(_ sources: [URL]) throws -> URL {
                ordinal += 1
                let out = work.appendingPathComponent("note-link-source-\(ordinal).pdf")
                try PDFGenerator().mergeDocumentPDFs(sourcePDFs: sources, outputURL: out)
                return out
            }
            func stagingCopy(_ source: URL) throws -> URL {
                let staging = try PDFGenerator.stagingDirectory(in: work)
                let base = staging.appendingPathComponent("baseline.pdf")
                try FileManager.default.copyItem(at: source, to: base)
                return base
            }
            let base = try generated(Array(repeating: source, count: 4))
            let baseline = try stagingCopy(base)
            let original = try Data(contentsOf: baseline)
            let cropMatches: Bool
            if let pdf = CGPDFDocument(baseline as CFURL), let page = pdf.page(at: 1),
               let scan = try PrintedNoteLinks.read(page, index: 0) {
                let entireRaster = CGRect(x: 0, y: 0, width: 1, height: 1).applying(scan.toPDF)
                cropMatches = ReOCRPreservationCheck.sameRect(entireRaster, page.getBoxRect(.cropBox))
            } else {
                cropMatches = false
            }
            check("note detection renders the crop at full raster scale", cropMatches)
            let samePage = Notes.Link(source: 0, marker: CGRect(x: 120, y: 450, width: 7, height: 7),
                                      target: 0, note: CGRect(x: 50, y: 130, width: 180, height: 10))
            let priorLink = try PDFNoteLinkWriter.append([samePage], to: baseline, budget: PDFChildBudget(), qpdf: qpdf)
            let withExistingAnnotation = try stagingCopy(priorLink)
            let endnote = Notes.Link(source: 0, marker: CGRect(x: 154, y: 450, width: 7, height: 7),
                                     target: 6, note: CGRect(x: 50, y: 335, width: 180, height: 10))
            let linked = try PDFNoteLinkWriter.append([samePage, endnote], to: withExistingAnnotation,
                                                      budget: PDFChildBudget(), qpdf: qpdf)
            guard let doc = PDFDocument(url: linked), let scan = doc.page(at: 0) else {
                check("note-link output opens", false)
                return
            }
            let annotations = scan.annotations
            let destinations = annotations.compactMap { $0.destination ?? ($0.action as? PDFActionGoTo)?.destination }
            let indices = destinations.compactMap { $0.page.map(doc.index(for:)) }
            check("native PDF destinations include the existing footnote and the endnote", indices == [0, 6])
            check("the destination places the note below the top of the pane", destinations.last?.point.y == 357)
            check("note links print, have no appearance and have no visible border",
                  annotations.count == 2 && annotations.allSatisfy {
                      $0.type == "Link" && $0.shouldPrint && $0.shouldDisplay &&
                          !$0.hasAppearanceStream && $0.border?.lineWidth == 0
                  })
            check("adding links did not change the input PDF", try Data(contentsOf: baseline) == original)
            let assembled = try generated([source, linked])
            let rebuilt = PDFDocument(url: assembled)
            let mergedDestinations = rebuilt?.page(at: 2)?.annotations.compactMap {
                ($0.destination ?? ($0.action as? PDFActionGoTo)?.destination)?.page
            }
            check("merging pairs keeps links and rebases page destinations",
                  mergedDestinations?.compactMap { rebuilt?.index(for: $0) } == [2, 8])

            let single = try PDFNoteLinkWriter.append([samePage], to: stagingCopy(source), budget: PDFChildBudget(), qpdf: qpdf)
            let reclassified = PDFGenerator().classificationRewrite(of: try Data(contentsOf: single), sourceName: "memo.jpg",
                                                                     classification: "Document Start",
                                                                     body: memo.joined(separator: "\n"), textColumns: 1)
            if case .rewrite(let bytes) = reclassified, let checked = PDFDocument(data: bytes) {
                let kept = checked.page(at: 0)?.annotations.first?.destination
                check("a pair's revised class keeps the footnote link",
                      kept?.page.map(checked.index(for:)) == 0 && kept?.point == destinations.first?.point)
            } else {
                check("a pair's revised class keeps the footnote link", false, "\(reclassified)")
            }
            // W49.proc-s074-unseen-opener: the links stay, and the run names a scan the note-link pass could not read.
            let book = try generated([source, source, source])
            try noteLinkFailureChecks(copy: { try stagingCopy(book) })
            let complete = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(book), budget: PDFChildBudget())
            let incomplete = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(book), budget: PDFChildBudget()) { scan, index in
                if index == 2 { throw CocoaError(.fileReadCorruptFile) }
                return try PrintedNoteLinks.read(scan, index: index)
            }
            check("S-074 notice: a complete read reports no unread page, an incomplete one names its PDF page",
                  complete.report.unreadPages.isEmpty && incomplete.report.unreadPages == [3])
            var failedOnce: Set<Int> = []
            let transient = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(book), budget: PDFChildBudget()) { scan, index in
                if failedOnce.insert(index).inserted { throw CocoaError(.fileReadCorruptFile) }
                return try PrintedNoteLinks.read(scan, index: index)
            }
            check("S-240: a scan whose first read fails once is read again, with no warning",
                  !transient.report.hasWarning && failedOnce == [0, 2, 4], "warning = \(transient.report.details() ?? "none")")
            // S-290: a single-page broadside with no footnotes must not warn "PDF page 1 could not be read" when
            // .accurate Vision is unavailable (e.g. VM without Neural Engine) while .fast Vision reads the page cleanly.
            let broadside = try generated([source])
            let fastFallback = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(broadside), budget: PDFChildBudget()) { scan, index in
                try PrintedNoteLinks.read(scan, index: index) { image, mode in
                    if mode == .accurate {
                        throw NSError(domain: "Foundation._GenericObjCError", code: 0)
                    }
                    return try PrintedNoteLinks.observations(image, mode: mode)
                }
            }
            check("S-290: fallback to fast Vision avoids spurious unread-page warning when accurate Vision fails",
                  !fastFallback.report.hasWarning && fastFallback.report.unreadPages.isEmpty,
                  "warning = \(fastFallback.report.details() ?? "none")")
            let bothFail = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(broadside), budget: PDFChildBudget()) { scan, index in
                try PrintedNoteLinks.read(scan, index: index) { _, _ in
                    throw NSError(domain: "Foundation._GenericObjCError", code: 0)
                }
            }
            check("S-290 control: when both accurate and fast Vision fail, page 1 is still reported unread",
                  bothFail.report.unreadPages == [1], "unread = \(bothFail.report.unreadPages)")
            let recorder = OCRProcessor()
            let input = URL(fileURLWithPath: "/tmp/memo.jpg")
            recorder.recordNoteLinks(incomplete.report, forSource: input)
            let recorded = recorder.noteLinkWarnings.map(\.report.unreadPages) == [[3]]
            recorder.recordNoteLinks(complete.report, forSource: input)
            check("S-074 notice: a later complete write of the same output clears it",
                  recorded && recorder.noteLinkWarnings.isEmpty)
            let liveWork = FileManager.default.temporaryDirectory.appendingPathComponent("s074-live-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: liveWork, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: liveWork) }
            let livePDF1 = liveWork.appendingPathComponent("staged1.pdf")
            let livePDF2 = liveWork.appendingPathComponent("staged2.pdf")
            try FileManager.default.copyItem(at: source, to: livePDF1)
            try FileManager.default.copyItem(at: source, to: livePDF2)
            let liveIncompleteSummary = LiveCaptureProcessor._testFinalizeUnreadSummary(
                folder: liveWork.appendingPathComponent("out-incomplete"), pdfURL: livePDF1,
                unreadScanNotes: [.init(name: "001_merged.pdf", report: incomplete.report)])
            let liveCompleteSummary = LiveCaptureProcessor._testFinalizeUnreadSummary(
                folder: liveWork.appendingPathComponent("out-complete"), pdfURL: livePDF2,
                unreadScanNotes: nil)
            let liveLogNote = LiveCaptureProcessor.noteLinkFilingNote([.init(name: "001_merged.pdf", report: incomplete.report)])
            check("S-074 live: finish summary and run note report unread scan pages and stay clean when complete",
                  liveIncompleteSummary.contains("⚠️")
                      && liveIncompleteSummary.contains("001_merged.pdf: PDF page 3")
                      && liveLogNote.contains("001_merged.pdf: PDF page 3")
                      && !liveCompleteSummary.contains("⚠️")
                      && !liveCompleteSummary.contains("note links"))
            if let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
                let dir = URL(fileURLWithPath: keep)
                try FileManager.default.copyItem(at: linked, to: dir.appendingPathComponent("note-links.pdf"))
                try FileManager.default.copyItem(at: assembled, to: dir.appendingPathComponent("note-links-merged.pdf"))
            }
        } catch {
            check("note-link writer and assembly", false, error.localizedDescription)
        }
    }

    static let printedNoteText = [
        "The first claim cites the archival record¹.",
        "The second claim cites a published account².",
        "The remainder of this paragraph is ordinary text.",
        "1. Financial records from the city archive.",
        "2. A published account of the investigation."
    ]

    /// Landscape ink centered on a portrait letter page leaves different image and PDF coordinates.
    static func drawPrintedNotes(to url: URL, text: [String] = printedNoteText,
                                 baselines: [Int] = [840, 760, 680, 215, 165],
                                 bodyFontSize: CGFloat = 52) throws -> CGImage {
        let width = 1600, height = 1050
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw PDFError.writeFailed }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (line, baseline) in zip(text, baselines) {
            let font = CTFontCreateWithName("Times-Roman" as CFString, baseline > 250 ? bodyFontSize : 35, nil)
            let string = CFAttributedStringCreate(nil, line as CFString,
                                                  [kCTFontAttributeName: font] as CFDictionary)!
            context.textPosition = CGPoint(x: 125, y: baseline)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        guard let image = context.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        else { throw PDFError.writeFailed }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.97] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw PDFError.writeFailed }
        return image
    }

    static func linkAnnotations(in url: URL) throws -> [PDFAnnotation] {
        guard let doc = PDFDocument(url: url) else { throw PDFError.sourceUnreadable(url) }
        return (0..<doc.pageCount).flatMap { doc.page(at: $0)?.annotations.filter { $0.type == "Link" } ?? [] }
    }

    private static func noteLinkSwitchChecks(in work: URL) throws {
        let jpeg = work.appendingPathComponent("printed-notes.jpg")
        let pixels = try drawPrintedNotes(to: jpeg)
        let reading = OCRResult(text: printedNoteText.joined(separator: "\n"), classification: .documentStart,
                                errorMessage: nil, errorCode: nil)
        let model = LLMModel.appleVisionModels[0]
        let generator = PDFGenerator()
        let components = try (1...2).map { ordinal in
            let url = work.appendingPathComponent("switch-part-\(ordinal).pdf")
            _ = try generator.generateOutput(imageURL: jpeg, result: reading, model: model, outputURL: url,
                                             pageKind: .printed, textLayer: nil, linkPrintedNotes: false)
            return url
        }
        try check("S-088 components written with switch off have no links",
                  components.allSatisfy { try linkAnnotations(in: $0).isEmpty })
        let merged = work.appendingPathComponent("switch-off-merge.pdf")
        try generator.mergeDocumentPDFs(sourcePDFs: components, outputURL: merged, linkPrintedNotes: false)
        let mergedCount = try linkAnnotations(in: merged).count
        check("S-088 merge with switch off has no links", mergedCount == 0, "\(mergedCount) /Link annotations")

        let searchable = work.appendingPathComponent("switch-part-searchable.pdf")
        let searchableOutput = try generator.generateOutput(
            imageURL: jpeg, result: reading, model: model, outputURL: searchable, pageKind: .printed,
            textLayer: .init(straighten: false, searchableFor: ["*/*"]), linkPrintedNotes: false)
        let mixed = work.appendingPathComponent("switch-off-mixed-merge.pdf")
        try generator.mergeDocumentPDFs(sourcePDFs: [searchable, components[0]], outputURL: mixed,
                                        linkPrintedNotes: false)
        let mixedLinkCount = try linkAnnotations(in: mixed).count
        check("S-088 a mixed searchable-and-paired merge adds no links with the switch off",
              searchableOutput.form == .searchable && PDFDocument(url: mixed)?.pageCount == 3 && mixedLinkCount == 0)

        let excluded = work.appendingPathComponent("handwritten.pdf")
        _ = try generator.generateOutput(imageURL: jpeg, result: reading, model: model, outputURL: excluded,
                                         pageKind: .handwritten, textLayer: nil, linkPrintedNotes: false)
        let skipped = work.appendingPathComponent("gate-merge.pdf")
        let report = try generator.mergeDocumentPDFs(sourcePDFs: [excluded, components[0]], outputURL: skipped,
                                                      linkPrintedNotes: true)
        let gate = PDFDocument(url: skipped)
        check("S-088 enabled merge skips known handwriting without an unread-page warning",
              gate?.page(at: 0)?.annotations.isEmpty == true
                  && gate?.page(at: 2)?.annotations.contains { $0.type == "Link" } == true
                  && !report.hasWarning)

        guard let letter = PDFDocument(url: components[0]) else { throw PDFError.sourceUnreadable(components[0]) }
        let imageLines = try PrintedNoteLinks.read(pixels, index: 0).lines
        let cold = work.appendingPathComponent("letter-cold.pdf")
        let cached = work.appendingPathComponent("letter-cached.pdf")
        try PDFGenerator.writeArchival(letter, to: cold, linkPrintedNotes: true)
        let height = CGFloat(pixels.height) / CGFloat(pixels.width) * 612 / 792
        let frame = CGRect(x: 0, y: (1 - height) / 2, width: 1, height: height)
        try PDFGenerator.writeArchival(letter, to: cached, linkPrintedNotes: true, imageRead: (imageLines, frame))
        func destinations(in url: URL) throws -> [(bounds: CGRect, page: Int?, point: CGPoint?)] {
            guard let document = PDFDocument(url: url), let page = document.page(at: 0) else {
                throw PDFError.sourceUnreadable(url)
            }
            return page.annotations.filter { $0.type == "Link" }.map { link in
                let target = link.destination ?? (link.action as? PDFActionGoTo)?.destination
                return (link.bounds, target?.page.map(document.index(for:)), target?.point)
            }
        }
        let coldLinks = try destinations(in: cold)
        let cachedLinks = try destinations(in: cached)
        check("S-089 the uncached letter PDF links a printed note", !coldLinks.isEmpty, "\(coldLinks.count) links")
        let destinationsAgree = zip(coldLinks, cachedLinks).allSatisfy { first, second in
            guard let a = first.point, let b = second.point else { return false }
            // A raw-image OCR box and a rasterized PDF OCR box can fit the same ink slightly differently.
            return first.page == 0 && second.page == first.page && abs(a.y - b.y) < 8 && abs(a.x - b.x) < 3
        }
        check("S-089 translated image cache links the same rectangles to the same lines on letter paper",
              coldLinks.map(\.bounds) == cachedLinks.map(\.bounds) && destinationsAgree,
              "uncached \(coldLinks.map { $0.point }), image-cache \(cachedLinks.map { $0.point })")

        let live = work.appendingPathComponent("live", isDirectory: true)
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: false)
        let failed = OCRResult(text: nil, classification: nil, errorMessage: "test request failure", errorCode: "402")
        let segment = LiveCaptureProcessor._testStageNoteLinkSegment(
            [(work.appendingPathComponent("failed.jpg"), failed), (jpeg, reading)], in: live, model: model)
        let survivingLinks = try segment.pdfURLs.flatMap { try linkAnnotations(in: $0) }
        check("S-090 a held OCR failure keeps the segment incomplete with one staged PDF",
              segment.pagesComplete == false && segment.pdfURLs.count == 1)
        check("S-090 surviving staged PDF has note links or a persisted warning",
              !survivingLinks.isEmpty || segment.unreadScanNotes?.contains(where: { $0.report.hasWarning }) == true,
              "\(survivingLinks.count) links, warnings \(String(describing: segment.unreadScanNotes))")

        let second = work.appendingPathComponent("printed-notes-second.jpg")
        try FileManager.default.copyItem(at: jpeg, to: second)
        let pair = [(jpeg, reading), (second, reading)]
        let liveOffDir = work.appendingPathComponent("live-off", isDirectory: true)
        try FileManager.default.createDirectory(at: liveOffDir, withIntermediateDirectories: false)
        let liveOff = LiveCaptureProcessor._testStageNoteLinkSegment(pair, in: liveOffDir, model: model,
                                                                    linkPrintedNotes: false)
        let liveOffLinkCount = try liveOff.pdfURLs.flatMap { try linkAnnotations(in: $0) }.count
        check("S-088 Live Capture merges with the switch off and adds no links",
              liveOff.pagesComplete == true && liveOff.pdfURLs.count == 1
                && liveOffLinkCount == 0 && liveOff.unreadScanNotes == nil)

        let blocked = live.appendingPathComponent("printed-notes_merged.pdf", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        let recovered = LiveCaptureProcessor._testStageNoteLinkSegment(pair, in: live, model: model)
        let restored = try JSONDecoder().decode(LiveCaptureProcessor.StagedSegment.self,
                                               from: JSONEncoder().encode(recovered))
        let warnings = restored.unreadScanNotes ?? []
        check("S-090 an unwritable merge leaves both staged PDFs and persists the note-link warning",
              restored.pagesComplete == true && restored.pdfURLs.count == 2
                && warnings.map(\.name) == restored.pdfURLs.map(\.lastPathComponent)
                && warnings.allSatisfy { $0.report.failure == .mergeUnavailable }
                && LiveCaptureProcessor.noteLinkFilingNote(warnings).contains("could not be assembled"))
    }

    private static func noteLinkFailureChecks(copy: () throws -> URL) throws {
        typealias Notes = PrintedNoteLinks
        func read(_ scan: CGPDFPage, _ index: Int) -> Notes.Page {
            let bounds = scan.getBoxRect(.cropBox)
            let transform = CGAffineTransform(a: bounds.width, b: 0, c: 0, d: -bounds.height,
                                              tx: bounds.minX, ty: bounds.maxY)
            let texts = ["A printed sentence with a reference.", "Another paragraph has a second reference.",
                         "1. The source for the first claim.", "2. The source for the second claim."]
            let lines = zip(texts, [0.32, 0.39, 0.74, 0.77]).map { text, y in
                Notes.Line(text: text, box: CGRect(x: 0.11, y: y, width: 0.69, height: y > 0.7 ? 0.015 : 0.02))
            }
            let markers = zip(["1", "2"], [0.32, 0.39]).compactMap { text, y in
                Notes.Label(text[...]).map { Notes.Site(label: $0, box: CGRect(x: 0.6, y: y, width: 0.01, height: 0.01)) }
            }
            return Notes.Page(index: index, lines: index == 0 ? lines : Array(lines.prefix(2)),
                              markers: index == 0 ? markers : [], raisedLabels: [], toPDF: transform)
        }
        let linked = try PDFNoteLinkWriter.linkedCandidate(copy(), budget: PDFChildBudget(), read: read)
        check("S-112 control: detected links are written", PDFDocument(url: linked.url)?.page(at: 0)?.annotations.count == 2)
        let clean = try PDFNoteLinkWriter.linkedCandidate(copy(), budget: PDFChildBudget()) { _, index in
            Notes.Page(index: index, lines: [], markers: [], raisedLabels: [], toPDF: .identity)
        }
        check("S-112 control: a complete read without matches is quiet",
              !clean.report.hasWarning && PDFDocument(url: clean.url)?.page(at: 0)?.annotations.isEmpty == true)

        let obstructed = try copy()
        let bytes = try Data(contentsOf: obstructed)
        let patch = obstructed.deletingLastPathComponent().appendingPathComponent("note-links.json")
        try Data("occupied".utf8).write(to: patch, options: .withoutOverwriting)
        let failed = try PDFNoteLinkWriter.linkedCandidate(obstructed, budget: PDFChildBudget(), read: read)
        let keptBytes = try Data(contentsOf: failed.url)
        check("S-112 patch failure keeps the usable original PDF",
              failed.url == obstructed && keptBytes == bytes && PDFDocument(url: failed.url)?.pageCount == 6)
        check("S-112 patch failure reaches the run summary",
              failed.report.unreadPages.isEmpty && failed.report.failure == .patchFailed &&
                  NoteLinkReport.warningSuffix([("memo.pdf", failed.report)]).contains("could not be saved and verified"),
              "warning = \(failed.report.details() ?? "none")")

        let expiredBase = try copy()
        let expired = try PDFNoteLinkWriter.linkedCandidate(expiredBase, budget: PDFChildBudget(seconds: 0), read: read)
        check("S-112 expired scan budget keeps the original and names all unread scan pages",
              expired.url == expiredBase && expired.report.unreadPages == [1, 3, 5] && expired.report.failure == .scanTimedOut,
              "warning = \(expired.report.details() ?? "none")")

        let noToolBase = try copy()
        let noTool = try PDFNoteLinkWriter.linkedCandidate(noToolBase, budget: PDFChildBudget(), qpdf: nil, read: read)
        check("S-112 unavailable qpdf keeps the original and reaches the run summary",
              noTool.url == noToolBase &&
                  noTool.report.failure == .missingQPDF &&
                  NoteLinkReport.warningSuffix([("memo.pdf", noTool.report)]).contains("qpdf"),
              "warning = \(noTool.report.details() ?? "none")")

        let partialBase = try copy()
        let partialBudget = PDFChildBudget(seconds: 1)
        let partial = try PDFNoteLinkWriter.linkedCandidate(partialBase, budget: partialBudget) { scan, index in
            // Let the first scan finish with evidence after its deadline. The next scan must never start.
            while (try? partialBudget.check()) != nil { Thread.sleep(forTimeInterval: 0.02) }
            return read(scan, index)
        }
        check("S-112 deadline between scans names only the scan pages still unread",
              partial.url == partialBase && partial.report.unreadPages == [3, 5] && partial.report.failure == .scanTimedOut,
              "warning = \(partial.report.details() ?? "none")")

        do {
            let cancelled = PDFChildBudget(isCancelled: { true })
            _ = try PDFNoteLinkWriter.linkedCandidate(copy(), budget: cancelled, read: read)
            check("S-112 cancellation during scanning escapes the fallback", false)
        } catch is CancellationError {
            check("S-112 cancellation during scanning escapes the fallback", true)
        }
        do {
            var cancelPatch = false
            let budget = PDFChildBudget(isCancelled: { cancelPatch })
            _ = try PDFNoteLinkWriter.linkedCandidate(copy(), budget: budget) { scan, index in
                if index == 4 { cancelPatch = true }
                return read(scan, index)
            }
            check("S-112 cancellation during patching escapes the fallback", false)
        } catch is CancellationError {
            check("S-112 cancellation during patching escapes the fallback", true)
        }

        let recorder = OCRProcessor()
        recorder.recordNoteLinks(failed.report, forSource: obstructed)
        let recorded = recorder.noteLinkWarnings.first?.report.failure == .patchFailed
        recorder.recordNoteLinks(clean.report, forSource: obstructed)
        check("S-112 a later complete pass clears the failed-link warning", recorded && recorder.noteLinkWarnings.isEmpty)

        let live = LiveCaptureProcessor.NoteLinkNotice(name: "merged.pdf", report: failed.report)
        let restored = try JSONDecoder().decode(LiveCaptureProcessor.NoteLinkNotice.self, from: JSONEncoder().encode(live))
        check("S-112 Live Capture retains the failed-link warning after resume",
              LiveCaptureProcessor.noteLinkFilingNote([restored]).contains("merged.pdf: the new links could not be saved"))
        let manual = ProcessorManualReviewFiling.CommitResult(
            files: [.init(id: UUID(), filename: "merged.pdf", status: .filed,
                          message: failed.report.filingNotice,
                          noteLinkFailure: failed.report.failure)], markerWarning: nil)
        check("S-112 Manual Review can report a filed PDF with failed links",
              manual.complete && manual.noteLinkWarning?.contains("merged.pdf: the new links could not be saved") == true &&
                  manual.files.first?.message?.contains("the new links could not be saved") == true)
    }
}
#endif
