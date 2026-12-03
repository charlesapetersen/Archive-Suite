#if DEBUG
import ArchiveCore
import Foundation
import PDFKit
import VisionOCRKit

@MainActor
extension TextLayerTestDriver {
    /// Scratch PDF/A functional check. The same two numbers restart in Chapter 2, which must
    /// link to its own notes, and a repeated marker must make the chapter abstain.
    static func noteLinkChecks(in dir: URL, source: URL) {
        typealias Notes = PrintedNoteLinks
        if CompressedPage.qpdf == nil {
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
            let priorLink = try PDFNoteLinkWriter.append([samePage], to: baseline, budget: PDFChildBudget())
            let withExistingAnnotation = try stagingCopy(priorLink)
            let endnote = Notes.Link(source: 0, marker: CGRect(x: 154, y: 450, width: 7, height: 7),
                                     target: 6, note: CGRect(x: 50, y: 335, width: 180, height: 10))
            let linked = try PDFNoteLinkWriter.append([samePage, endnote], to: withExistingAnnotation,
                                                      budget: PDFChildBudget())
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

            let single = try PDFNoteLinkWriter.append([samePage], to: stagingCopy(source), budget: PDFChildBudget())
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
            let complete = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(book), budget: PDFChildBudget())
            let incomplete = try PDFNoteLinkWriter.linkedCandidate(stagingCopy(book), budget: PDFChildBudget()) { scan, index in
                if index == 2 { throw CocoaError(.fileReadCorruptFile) }
                return try PrintedNoteLinks.read(scan, index: index)
            }
            check("S-074 notice: a complete read reports no unread page, an incomplete one names its PDF page",
                  complete.unreadPages.isEmpty && incomplete.unreadPages == [3])
            let notice = OCRProcessor.unreadScanSuffix([("memo.jpg", incomplete.unreadPages)])
            check("S-074 notice: the run summary names the failed page and says the links may be wrong",
                  notice.contains("memo.jpg: PDF page 3") && notice.contains("may be incomplete or go to the wrong note")
                      && OCRProcessor.unreadScanSuffix([]).isEmpty)
            let recorder = OCRProcessor()
            let input = URL(fileURLWithPath: "/tmp/memo.jpg")
            recorder.recordUnreadScans(incomplete.unreadPages, forSource: input)
            let recorded = recorder.unreadScanOutputs.map(\.pages) == [[3]]
            recorder.recordUnreadScans(complete.unreadPages, forSource: input)
            check("S-074 notice: a later complete write of the same output clears it",
                  recorded && recorder.unreadScanOutputs.isEmpty)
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
                unreadScanNotes: [.init(name: "001_merged.pdf", pages: incomplete.unreadPages)])
            let liveCompleteSummary = LiveCaptureProcessor._testFinalizeUnreadSummary(
                folder: liveWork.appendingPathComponent("out-complete"), pdfURL: livePDF2,
                unreadScanNotes: nil)
            let liveLogNote = LiveCaptureProcessor.unreadScanFilingNote([.init(name: "001_merged.pdf", pages: incomplete.unreadPages)])
            check("S-074 live: finish summary and run note report unread scan pages and stay clean when complete",
                  liveIncompleteSummary.contains("⚠️")
                      && liveIncompleteSummary.contains("001_merged.pdf: PDF page 3")
                      && liveLogNote.contains("001_merged.pdf: PDF page 3")
                      && !liveCompleteSummary.contains("⚠️")
                      && !liveCompleteSummary.contains("note links"))
            let manualIncomplete = ProcessorManualReviewFiling.CommitResult(
                files: [.init(id: UUID(), filename: "00001 Letter.pdf", status: .filed,
                              message: ProcessorManualReviewFiling.unreadScanNotice(for: incomplete.unreadPages),
                              unreadScanPages: incomplete.unreadPages)],
                markerWarning: nil)
            let manualComplete = ProcessorManualReviewFiling.CommitResult(
                files: [.init(id: UUID(), filename: "00001 Letter.pdf", status: .filed,
                              message: ProcessorManualReviewFiling.unreadScanNotice(for: complete.unreadPages),
                              unreadScanPages: complete.unreadPages)],
                markerWarning: nil)
            check("S-074 manual review: commit result reports unread scan pages and stays clean when complete",
                  manualIncomplete.complete
                      && (manualIncomplete.files.first?.message?.contains("scan page 3") ?? false)
                      && (manualIncomplete.unreadScanWarning?.contains("00001 Letter.pdf: PDF page 3") ?? false)
                      && manualComplete.complete
                      && manualComplete.files.first?.message == nil
                      && manualComplete.unreadScanWarning == nil)
            if let keep = ProcessInfo.processInfo.environment["TEXTLAYER_TEST_KEEP"] {
                let dir = URL(fileURLWithPath: keep)
                try FileManager.default.copyItem(at: linked, to: dir.appendingPathComponent("note-links.pdf"))
                try FileManager.default.copyItem(at: assembled, to: dir.appendingPathComponent("note-links-merged.pdf"))
            }
        } catch {
            check("note-link writer and assembly", false, error.localizedDescription)
        }

        func line(_ text: String, at y: CGFloat, height: CGFloat = 0.02) -> Notes.Line {
            Notes.Line(text: text, box: CGRect(x: 0.11, y: y, width: 0.69, height: height))
        }
        func marker(_ s: String, at y: CGFloat) -> Notes.Site {
            Notes.Site(label: Notes.Label(s[...])!, box: CGRect(x: 0.6, y: y, width: 0.01, height: 0.01))
        }
        func page(_ index: Int, _ lines: [Notes.Line], markers: [Notes.Site] = []) -> Notes.Page {
            Notes.Page(index: index, lines: lines, markers: markers, raisedLabels: [], toPDF: .identity)
        }
        let body = [line("A printed sentence with a reference.", at: 0.32),
                    line("Another paragraph follows with a second reference.", at: 0.39)]
        let marks = [marker("1", at: 0.32), marker("2", at: 0.39)]
        let chapter1 = page(0, [line("Chapter One", at: 0.17)] + body, markers: marks)
        let chapter2 = page(2, [line("Chapter Two", at: 0.17)] + body, markers: marks)
        let noteLines = [line("1. A printed citation.", at: 0.32), line("2. A second citation.", at: 0.347)]
        let group1 = page(4, [line("Endnotes", at: 0.16), line("Notes to Chapter One", at: 0.24)] + noteLines)
        let group2 = page(6, [line("Notes to Chapter Two", at: 0.24)] + noteLines)
        let found = Notes.find(in: [chapter1, chapter2, group1, group2])
        check("note markers restart independently across chapter boundaries",
              found.map { [$0.source, $0.target] } == [[0, 4], [0, 4], [2, 6], [2, 6]])
        let duplicate = page(0, chapter1.lines, markers: marks + [marker("2", at: 0.42)])
        check("a duplicate marker abandons the ambiguous chapter",
              Notes.find(in: [duplicate, chapter2, group1, group2]).map(\.source) == [2, 2])
        check("missing page evidence refuses endnotes",
              Notes.find(in: [chapter1, chapter2, group1, group2], unread: [8]).isEmpty)

        let pageNotes = [line("1. A claim supported by this citation.", at: 0.74, height: 0.015),
                         line("2. The source for a second claim.", at: 0.77, height: 0.015)]
        let footnotes = Notes.find(in: [page(0, body + pageNotes, markers: marks)])
        check("same-page footnotes have separate destinations", footnotes.count == 2 &&
            footnotes.allSatisfy { $0.source == $0.target } && footnotes.map(\.note.minY) == [0.74, 0.77])
        let ambiguous = page(0, chapter1.lines + pageNotes, markers: marks)
        check("a plausible local list cannot compete with the same backmatter numbers",
              Notes.find(in: [ambiguous, chapter2, group1, group2]).map(\.source) == [2, 2])
        let weakLocal = page(0, chapter1.lines + [pageNotes[0]],
                             markers: marks + [marker("3", at: 0.45), marker("4", at: 0.5)])
        let moreNotes = page(4, group1.lines + [line("3. Another source.", at: 0.37),
                                               line("4. Another citation.", at: 0.397)])
        check("a local anchor stays ambiguous when too few of that page's markers have local targets",
              Notes.find(in: [weakLocal, chapter2, moreNotes, group2])
                .filter { $0.source == 0 }.count == 3)
        let named = page(0, [line("Chapter One: Early History", at: 0.17)] + body, markers: marks)
        let conflict = page(4, [line("Endnotes", at: 0.16),
                                line("Notes to Chapter One: Recent Events", at: 0.24)] + noteLines)
        check("a contrary chapter title refuses the purported chapter match",
              Notes.find(in: [named, chapter2, conflict, group2]).isEmpty)

        // S-074: three-scan books. An unreadable middle page must not hide the competing backmatter.

        let middle = page(2, [line("An unrelated sentence continues the text.", at: 0.32)])
        let back = page(4, group1.lines)
        let tail = page(4, [line("A closing paragraph without any notes.", at: 0.32)])
        let local = Notes.find(in: [ambiguous, middle, tail])
        check("S-074 complete books keep their results",
              Notes.find(in: [ambiguous, middle, back]).isEmpty &&
                  Notes.find(in: [chapter1, middle, back]).map { [$0.source, $0.target] } == [[0, 4], [0, 4]] &&
                  local.count == 2 && local.allSatisfy { $0.source == 0 && $0.target == 0 })
        check("S-074 an unread page leaves markers with competing backmatter unlinked",
              Notes.find(in: [ambiguous, back], unread: [2]).isEmpty)
        check("S-074 an unread page still refuses endnotes",
              Notes.find(in: [chapter1, back], unread: [2]).isEmpty)
        check("S-074 with no visible notes opener, an unread second-half page keeps lower-page links (owner, 2026-12-02)",
              Notes.find(in: [ambiguous, tail], unread: [2]).count == 2)
        let bare = page(4, Array(group1.lines.prefix(2)))
        check("S-074 an unread backmatter page could hold any number",
              Notes.find(in: [ambiguous, middle, bare], unread: [6]).isEmpty &&
                  Notes.find(in: [ambiguous, bare], unread: [2]).count == 2)
    }
}
#endif
