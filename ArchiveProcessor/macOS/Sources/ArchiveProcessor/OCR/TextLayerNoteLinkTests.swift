#if DEBUG
import ArchiveCore
import Foundation
import ProcessorCore
import PDFKit
import VisionOCRKit

@MainActor
extension TextLayerTestDriver {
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
            let notice = OCRProcessor.noteLinkWarningSuffix([("memo.jpg", incomplete.report)])
            check("S-074 notice: the run summary names the failed page and says the links may be wrong",
                  notice.contains("memo.jpg: PDF page 3") && notice.contains("may be incomplete or go to the wrong note")
                      && OCRProcessor.noteLinkWarningSuffix([]).isEmpty)
            let recorder = OCRProcessor()
            let input = URL(fileURLWithPath: "/tmp/memo.jpg")
            recorder.recordNoteLinks(incomplete.report, forSource: input)
            let recorded = recorder.noteLinkWarnings.map(\.report.unreadPages) == [[3]]
            recorder.recordNoteLinks(complete.report, forSource: input)
            check("S-074 notice: a later complete write of the same output clears it",
                  recorded && recorder.noteLinkWarnings.isEmpty)
            // W49.proc-s074-notice-live: Live Capture skips per-page linking when merging multiple pages,
            // and both Live Capture and Manual Review surface unread scan pages only for incomplete reads.
            check("S-074 live: per-page note linking is disabled iff doMerge && pageCount > 1",
                  !LiveCaptureProcessor.linkPrintedNotesPerPage(doMerge: true, pageCount: 2)
                      && !LiveCaptureProcessor.linkPrintedNotesPerPage(doMerge: true, pageCount: 5)
                      && LiveCaptureProcessor.linkPrintedNotesPerPage(doMerge: true, pageCount: 1)
                      && LiveCaptureProcessor.linkPrintedNotesPerPage(doMerge: false, pageCount: 3))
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
            let manualIncomplete = ProcessorManualReviewFiling.CommitResult(
                files: [.init(id: UUID(), filename: "00001 Letter.pdf", status: .filed,
                              message: ProcessorManualReviewFiling.noteLinkNotice(for: incomplete.report),
                              unreadScanPages: incomplete.report.unreadPages)],
                markerWarning: nil)
            let manualComplete = ProcessorManualReviewFiling.CommitResult(
                files: [.init(id: UUID(), filename: "00001 Letter.pdf", status: .filed,
                              message: ProcessorManualReviewFiling.noteLinkNotice(for: complete.report),
                              unreadScanPages: complete.report.unreadPages)],
                markerWarning: nil)
            check("S-074 manual review: commit result reports unread scan pages and stays clean when complete",
                  manualIncomplete.complete
                      && (manualIncomplete.files.first?.message?.contains("PDF page 3") ?? false)
                      && (manualIncomplete.noteLinkWarning?.contains("00001 Letter.pdf: PDF page 3") ?? false)
                      && manualComplete.complete
                      && manualComplete.files.first?.message == nil
                      && manualComplete.noteLinkWarning == nil)
            if let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
                let dir = URL(fileURLWithPath: keep)
                try FileManager.default.copyItem(at: linked, to: dir.appendingPathComponent("note-links.pdf"))
                try FileManager.default.copyItem(at: assembled, to: dir.appendingPathComponent("note-links-merged.pdf"))
            }
        } catch {
            check("note-link writer and assembly", false, error.localizedDescription)
        }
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
                  OCRProcessor.noteLinkWarningSuffix([("memo.pdf", failed.report)]).contains("could not be saved and verified"),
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
                  OCRProcessor.noteLinkWarningSuffix([("memo.pdf", noTool.report)]).contains("qpdf"),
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
                          message: ProcessorManualReviewFiling.noteLinkNotice(for: failed.report),
                          noteLinkFailure: failed.report.failure)], markerWarning: nil)
        check("S-112 Manual Review can report a filed PDF with failed links",
              manual.complete && manual.noteLinkWarning?.contains("merged.pdf: the new links could not be saved") == true &&
                  manual.files.first?.message?.contains("the new links could not be saved") == true)
    }
}
#endif
