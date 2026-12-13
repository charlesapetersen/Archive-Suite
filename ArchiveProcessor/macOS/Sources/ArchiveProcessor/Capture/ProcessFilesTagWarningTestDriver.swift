#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import Foundation
import AppKit
import PDFKit
import ArchiveCore
import ProcessorCore

/// Headless, $0 self-test of the Process Files OUTPUT-WARNING contract (W23.m5 + W23.h5-fu), gated by
/// `PROCESSFILES_TAGWARN_TEST=1` (does nothing in normal use). Synthetic files in a temp dir — no OCR, no
/// network, no cost, no GUI, and it never opens the corpus.
///
/// What has to be true for the warning to be worth anything:
///   1. The VERDICT is real — a tag write the filesystem refuses returns `false` (and the file really is
///      untagged), while a write that lands returns `true` and the tags are readable back off disk.
///   2. The seam did not become a new way to guess a colour — the `GeneratedTags` overload keeps a subject
///      tag that is literally "Red" searchable and label-less, while the app's own colour still lands.
///   3. The RECORD is keyed by the INPUT file (the one name `organizeOutput`'s move + renumber cannot
///      invalidate) and self-heals — a later successful re-write clears an earlier failure, so a rotation
///      regen or review retry does not leave a warning about work that is now fine.
///   4. Merge keeps the record honest — one merged PDF now covers every page, so its successful tag write
///      RESOLVES each page's earlier tag failure, while a placeholder page copied into the merge stays
///      recorded against the photo it came from.
///   5. The SUMMARY says so — silence when clean, names when not, and it never claims a file is untagged
///      and un-embedded in the same breath unless both are true.
///   6. `PDFGenerator`'s image-page outcome is really WIRED to the placeholder record (W23.h5-fu).
///   7. A read-append-rewrite reproduces the label the FRESH write intended (W23.m5-fu) — the two sites
///      that re-apply tags read back off disk take the colour from the page's classification, so a
///      subject tag "Red" is never promoted to the box label and a real box/folder never loses one.
///   8. A RECLASSIFICATION takes back only what the app added (W23.m5-fu2) — all three review-flow
///      re-tag sites drop the OLD classification's words and no others, so a page whose genuine subject
///      is "Box"/"Red"/"Folder" keeps it, while a demoted box label really does lose the app's own.
///
/// Writes a PASS/FAIL report to `PROCESSFILES_TAGWARN_TEST_OUT` (or a temp file) + NSLog. Test scaffolding.
@MainActor
enum ProcessFilesTagWarningTestDriver {
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["PROCESSFILES_TAGWARN_TEST"] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    static func run() async {
        let fm = FileManager.default
        var results: [String] = []
        func check(_ name: String, _ ok: Bool) {
            results.append("\(ok ? "PASS" : "FAIL"): \(name)")
            NSLog("TAGWARN \(ok ? "PASS" : "FAIL"): \(name)")
        }

        // W40.suite-item-types: with no colour chosen (the default) a box or folder is its token alone.
        ItemTypeColourSetting.driverOverride = ItemTypeColors.none
        check("no colour chosen: box and folder labels get no colour",
              OCRProcessor.authoritativeColor(for: .boxLabel) == nil
              && OCRProcessor.authoritativeColor(for: .folderLabel) == nil)
        check("...but keep their item-type token",
              OCRProcessor.structureTag(for: .boxLabel) == "Box"
              && OCRProcessor.structureTag(for: .folderLabel) == "Folder")
        check("...and a promotion to a box adds the token alone",
              OCRProcessor.reclassifiedTags(["1948"], from: .documentStart, to: .boxLabel) == ["Box", "1948"])
        check("a colour chosen for a type is any Finder colour, written beside the token",
              { ItemTypeColourSetting.driverOverride = ItemTypeColors(box: .green)
                return OCRProcessor.authoritativeColor(for: .boxLabel) == "Green"
                    && OCRProcessor.authoritativeColor(for: .folderLabel) == nil }())
        // The rest of this driver proves the label mechanics with the colours the app used to fix.
        ItemTypeColourSetting.driverOverride = .redBoxPurpleFolder

        let tmp = fm.temporaryDirectory.appendingPathComponent("APTagWarn-\(UUID().uuidString)",
                                                               isDirectory: true)
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer {
            // Clear every immutable flag first, or the temp tree cannot be removed. (`FileManager`'s
            // enumerator is unavailable from an async context, so walk the paths it already knows.)
            let allPaths = (try? fm.subpathsOfDirectory(atPath: tmp.path)) ?? []
            for p in allPaths {
                try? fm.setAttributes([.immutable: false],
                                      ofItemAtPath: tmp.appendingPathComponent(p).path)
            }
            try? fm.removeItem(at: tmp)
        }

        func tagsOf(_ u: URL) -> [String] {
            if case .success(let names, _) = TagReading.read(u) { return names }
            return []
        }
        /// A cleared label reads back as 0 or absent depending on the write path; both mean "no colour".
        func labelOf(_ u: URL) -> Int {
            if case .success(_, let label) = TagReading.read(u) { return label ?? 0 }
            return -1
        }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                      samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        func makeJPEG(_ name: String, in dir: URL) -> URL {
            let u = dir.appendingPathComponent(name)
            if let d = bitmap?.representation(using: .jpeg, properties: [:]) { try? d.write(to: u) }
            return u
        }
        func writeOnePagePDF(_ url: URL) {
            var mediaBox = CGRect(x: 0, y: 0, width: 72, height: 72)
            guard let consumer = CGDataConsumer(url: url as CFURL),
                  let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return }
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
        }

        // --- 1. The verdict is real. `uchg` is the permission class the old `_ = try?` erased. ---
        let verdictDir = tmp.appendingPathComponent("verdict", isDirectory: true)
        try? fm.createDirectory(at: verdictDir, withIntermediateDirectories: true)
        let writable = verdictDir.appendingPathComponent("writable.pdf")
        writeOnePagePDF(writable)
        let wroteOK = OCRProcessor.writeOutputTags(["1948", "Correspondence"], to: writable, stampUnread: true)
        check("a tag write that lands is reported succeeded", wroteOK)
        check("...and the tags it claims are genuinely ON DISK",
              tagsOf(writable).contains("1948") && tagsOf(writable).last == "Unread")

        let locked = verdictDir.appendingPathComponent("locked.pdf")
        writeOnePagePDF(locked)
        try? fm.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        let lockedVerdict = OCRProcessor.writeOutputTags(["1948"], to: locked, stampUnread: true)
        check("a tag write the filesystem refuses is reported FAILED, not swallowed", lockedVerdict == false)
        check("...and the refusal was real — the file carries no tags", tagsOf(locked).isEmpty)
        try? fm.setAttributes([.immutable: false], ofItemAtPath: locked.path)

        // --- 2. The seam never guesses a colour (the `GeneratedTags` overload stays authoritative). ---
        let redDoc = verdictDir.appendingPathComponent("redscare.pdf")
        writeOnePagePDF(redDoc)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Red", "1948"]), to: redDoc,
                                         stampUnread: true)
        check("a subject tag that is literally \"Red\" survives as a searchable tag",
              tagsOf(redDoc).contains("Red") && tagsOf(redDoc).contains("1948"))
        check("...and is NOT promoted to a Finder colour label", labelOf(redDoc) == 0)
        let boxPDF = verdictDir.appendingPathComponent("boxlabel.pdf")
        writeOnePagePDF(boxPDF)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Box"], colorTag: "Red"), to: boxPDF,
                                         stampUnread: true)
        check("the app's OWN colour still writes the Finder RED label", labelOf(boxPDF) == 6)
        check("...and \"Red\" appears exactly once in its tags",
              tagsOf(boxPDF).filter { $0 == "Red" }.count == 1)

        // --- 3. The record is keyed by the INPUT file and self-heals. The key matters: `organizeOutput`
        // both MOVES and RENUMBERS every output ("000003 Box 12.pdf"), so an output name or URL recorded
        // during the run names a file that no longer exists by the time the summary is written. ---
        let recorder = OCRProcessor()
        let photo = verdictDir.appendingPathComponent("IMG_2043.jpg")
        recorder.recordTagWrite(succeeded: false, forSource: photo)
        recorder.recordTagWrite(succeeded: false, forSource: photo)
        check("a repeated failure is recorded exactly once", recorder.untaggedOutputs == ["IMG_2043.jpg"])
        check("the record names the INPUT file, which organizeOutput's renumbering cannot invalidate",
              recorder.untaggedOutputs.allSatisfy { !$0.contains(".pdf") })
        recorder.recordTagWrite(succeeded: true, forSource: photo)
        check("a later successful re-write CLEARS the earlier failure", recorder.untaggedOutputs.isEmpty)
        recorder.recordImagePage(.placeholder, forSource: photo)
        check("a placeholder image page is recorded", recorder.placeholderOutputs == ["IMG_2043.jpg"])
        recorder.recordImagePage(.embedded, forSource: photo)
        check("...and a regen that embeds the scan clears it", recorder.placeholderOutputs.isEmpty)
        recorder.recordTagWrite(succeeded: false, forSource: photo)
        recorder.recordImagePage(.placeholder, forSource: photo)
        recorder.forgetOutputWarnings(forSources: [photo])
        check("excluding a file from the run drops both of its warnings",
              recorder.untaggedOutputs.isEmpty && recorder.placeholderOutputs.isEmpty)
        recorder.recordTagWrite(succeeded: false, forSource: photo)
        recorder.clearOutputWarnings()
        check("a new run starts with both records empty",
              recorder.untaggedOutputs.isEmpty && recorder.placeholderOutputs.isEmpty)

        // S-120: exercise the completion summary's formatter and the actual opt-in run log.
        let firstFolder = tmp.appendingPathComponent("dirA", isDirectory: true)
        let secondFolder = tmp.appendingPathComponent("dirB", isDirectory: true)
        for folder in [firstFolder, secondFolder] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let firstPDF = firstFolder.appendingPathComponent("doc.pdf")
        let secondPDF = secondFolder.appendingPathComponent("doc.pdf")
        writeOnePagePDF(firstPDF)
        writeOnePagePDF(secondPDF)
        check("S-120 two same-named PDFs open in distinct scratch folders",
              PDFDocument(url: firstPDF)?.pageCount == 1 && PDFDocument(url: secondPDF)?.pageCount == 1)

        let noteRecorder = OCRProcessor()
        noteRecorder.jobs = [firstPDF, secondPDF].map { source in
            var job = OCRJob(sourceURL: source)
            job.status = .succeeded
            return job
        }
        let unread = NoteLinkReport(unreadPages: [1])
        let unreadDetails = unread.details() ?? "missing unread-page details"
        let firstWarning = "dirA/doc.pdf: \(unreadDetails)"
        func noteSummary() -> String {
            NoteLinkReport.warningSuffix(noteRecorder.namedNoteLinkWarnings)
        }
        func noteLog(in folder: URL) -> String {
            noteRecorder.writeLogFile(outputDirectory: folder, enabled: true)
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            guard let log = files.first(where: { $0.lastPathComponent.hasPrefix("ArchiveProcessor_Log_") }) else {
                return ""
            }
            return (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        }
        noteRecorder.recordNoteLinks(unread, forSource: firstPDF)
        check("S-120 the first PDF's unread scan reaches the summary", noteSummary().contains(unreadDetails))
        noteRecorder.recordNoteLinks(.init(), forSource: secondPDF)
        check("S-120 a clean second PDF leaves the first warning in the summary", noteSummary().contains(firstWarning))
        check("S-120 a clean second PDF leaves the first warning in the log", noteLog(in: firstFolder).contains(firstWarning))

        noteRecorder.recordNoteLinks(unread, forSource: firstPDF)
        noteRecorder.forgetOutputWarnings(forSources: [secondPDF])
        check("S-120 excluding the second PDF leaves the first warning in the summary", noteSummary().contains(firstWarning))
        check("S-120 excluding the second PDF leaves the first warning in the log", noteLog(in: secondFolder).contains(firstWarning))

        let failed = NoteLinkReport(failure: .patchFailed)
        let secondWarning = "dirB/doc.pdf: \(NoteLinkReport.Failure.patchFailed.message)"
        noteRecorder.recordNoteLinks(failed, forSource: secondPDF)
        let bothNotes = noteSummary()
        check("S-120 both warnings retain their details and get distinct names in the summary",
              bothNotes.contains("2 output PDFs") && bothNotes.contains(firstWarning) && bothNotes.contains(secondWarning))
        let bothNotesLog = noteLog(in: tmp)
        check("S-120 the log uses the same distinct names", bothNotesLog.contains(firstWarning) && bothNotesLog.contains(secondWarning))

        let sharedParentName = tmp.appendingPathComponent("other/dirA/doc.pdf")
        noteRecorder.jobs.append(OCRJob(sourceURL: sharedParentName))
        check("S-120 a repeated parent folder name adds the next distinguishing folder",
              noteRecorder.namedNoteLinkWarnings.first?.name == "\(tmp.lastPathComponent)/dirA/doc.pdf")
        noteRecorder.jobs.removeLast()

        let firstAlias = URL(fileURLWithPath: "\(firstFolder.path)/../dirA/doc.pdf")
        noteRecorder.recordNoteLinks(.init(), forSource: firstAlias)
        check("S-120 a clean pass through a standardized path clears only its own warning",
              noteRecorder.noteLinkWarnings.map(\.report) == [failed])
        let secondAlias = URL(fileURLWithPath: "\(secondFolder.path)/../dirB/doc.pdf")
        noteRecorder.forgetOutputWarnings(forSources: [secondAlias])
        check("S-120 excluding the warned PDF through a standardized path clears its warning", noteSummary().isEmpty)

        noteRecorder.recordNoteLinks(unread, forSource: firstPDF)
        noteRecorder.jobs.removeLast()
        check("S-120 an unambiguous name needs no folder", noteRecorder.namedNoteLinkWarnings.first?.name == "doc.pdf")

        // --- 3b. THE WIRING. A verdict nothing reads is worth nothing, so drive a REAL production tag
        // site (`applyBoxFolderLabelTags`, the box/folder pass) against an output the filesystem refuses
        // and prove the record fills — the seam and the record are actually connected. ---
        let wireDir = tmp.appendingPathComponent("wiring", isDirectory: true)
        try? fm.createDirectory(at: wireDir, withIntermediateDirectories: true)
        let wireSource = wireDir.appendingPathComponent("boxphoto.jpg")
        let wireOutput = wireDir.appendingPathComponent("boxphoto.pdf")
        writeOnePagePDF(wireOutput)
        try? fm.setAttributes([.immutable: true], ofItemAtPath: wireOutput.path)
        let wired = OCRProcessor()
        wired.taggingMode = .none            // → the box/folder colour pass runs
        var boxJob = OCRJob(sourceURL: wireSource)
        boxJob.result = OCRResult(text: "BOX 12", classification: .boxLabel,
                                  errorMessage: nil, errorCode: nil)
        wired.jobs = [boxJob]
        wired.outputURLMap = [wireSource: wireOutput]
        wired.applyBoxFolderLabelTags(enableTagging: false)
        check("a production tag site records the refusal (the wiring)",
              wired.untaggedOutputs == ["boxphoto.jpg"])
        check("...and the end-of-run summary carries it", OCRProcessor.outputWarningSuffix(
                untagged: wired.untaggedOutputs, placeholders: wired.placeholderOutputs)
                .contains("boxphoto.jpg"))
        try? fm.setAttributes([.immutable: false], ofItemAtPath: wireOutput.path)
        wired.applyBoxFolderLabelTags(enableTagging: false)
        check("...and re-running it once the file is writable clears the warning",
              wired.untaggedOutputs.isEmpty && tagsOf(wireOutput).contains("Box"))

        // Copy-source marking can add a label without repairing an earlier copy failure.
        wired.taggingMode = .copySource
        let copied = ["1983", "Mixed CASE Subject", "Unread", "Unread"]
        check("seed the label PDF with verbatim copied tags",
              OCRProcessor.writeOutputTags(copied, to: wireOutput, stampUnread: false))
        wired.recordTagWrite(succeeded: false, forSource: wireSource)
        for _ in 0..<2 { wired.applyBoxFolderLabelTags(enableTagging: false) }
        check("repeated label marking keeps copied spelling and occurrences and adds the marker once",
              tagsOf(wireOutput).sorted() == (copied + ["Box", "Red"]).sorted())
        check("successful label marking does not clear a failed source-tag copy",
              wired.untaggedOutputs == ["boxphoto.jpg"])

        let conflicting = ["Box", "Mixed CASE Subject", "Folder"]
        check("seed copied tags with conflicting type tokens",
              OCRProcessor.writeOutputTags(conflicting, to: wireOutput, stampUnread: false))
        for _ in 0..<2 { wired.applyBoxFolderLabelTags(enableTagging: false) }
        let markedTags = tagsOf(wireOutput)
        check("the confirmed collection type takes precedence without losing any copied names",
              markedTags.sorted() == (conflicting + ["Red"]).sorted()
              && DocumentTags.parse(raw: markedTags, labelNumber: nil).itemType == .box)

        let beforeReview = ["Box", "Red", "Sent With 1983", "Mixed CASE Subject"]
        check("seed a label PDF with copied tokens that resemble generated tags",
              OCRProcessor.writeOutputTags(beforeReview, to: wireOutput, stampUnread: false))
        wired.jobs[0].appliedTags = beforeReview
        wired.updateClassification(at: 0, to: .folderLabel, rewriteHeader: false)
        wired.applyBoxFolderLabelTags(enableTagging: false)
        let afterReview = tagsOf(wireOutput)
        check("a reclassified label keeps copied type, colour and Sent With tokens",
              afterReview.sorted() == (beforeReview + ["Folder", "Purple"]).sorted()
              && DocumentTags.parse(raw: afterReview, labelNumber: nil).itemType == .folder)

        // --- 3c. A step that ATTEMPTS no tag write must not read as a success. `handleOCRResult`
        // regenerates the PDF on a post-run retry and (outside copy-source) does not re-tag it, so if
        // "no attempt" were recorded as `true`, that retry would silently clear a warning about a file
        // that is still untagged. Drive the real production path: a retry-shaped second pass through
        // `handleOCRResult` in a non-copy-source mode must leave the standing warning alone.
        let retryDir = tmp.appendingPathComponent("retry", isDirectory: true)
        try? fm.createDirectory(at: retryDir, withIntermediateDirectories: true)
        let retrySource = makeJPEG("IMG_9001.jpg", in: retryDir)
        let retrier = OCRProcessor()
        retrier.taggingMode = .automatic          // NOT copy-source → no tag write in handleOCRResult
        retrier.jobs = [OCRJob(sourceURL: retrySource)]
        retrier.recordTagWrite(succeeded: false, forSource: retrySource)   // the tagging phase's verdict
        let retryModel = LLMModel(id: "test-model", displayName: "Test Model", provider: .gemini,
                                  supportsThinking: false, returnsMd: false,
                                  inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 0)
        _ = await retrier.handleOCRResult(
            OCRResult(text: "retried text", classification: nil, errorMessage: nil, errorCode: nil),
            index: 0, jobID: retrier.jobs[0].id, url: retrySource, model: retryModel,
            outputDirectory: retryDir)
        check("a retry that re-writes the PDF without re-tagging leaves the warning standing",
              retrier.untaggedOutputs == ["IMG_9001.jpg"])
        check("...and that retry really did produce a fresh output", retrier.outputURLMap[retrySource] != nil)

        // --- 4. Merge keeps the record honest. ---
        // Two component PDFs: one whose tag write failed, one carrying a placeholder image page. After the
        // merge BOTH are deleted, so neither may still be named — but the placeholder pages are copied into
        // the merged PDF, so that half has to move across rather than vanish.
        let mergeDir = tmp.appendingPathComponent("merge", isDirectory: true)
        try? fm.createDirectory(at: mergeDir, withIntermediateDirectories: true)
        let src1 = mergeDir.appendingPathComponent("source-1.jpg")
        let src2 = mergeDir.appendingPathComponent("source-2.jpg")
        let page1 = mergeDir.appendingPathComponent("page-1.pdf")
        let page2 = mergeDir.appendingPathComponent("page-2.pdf")
        writeOnePagePDF(page1); writeOnePagePDF(page2)
        // A user-set Quality can be present on the component even though it was not part of the
        // Processor's generated `appliedTags` list. The merge must carry it before retiring page-1.
        _ = OCRProcessor.writeOutputTags(["Q2", "User-rated"], to: page1, stampUnread: true)
        let merger = OCRProcessor()
        merger.taggingMode = .automatic
        var job1 = OCRJob(sourceURL: src1)
        job1.appliedTags = ["1948", "Correspondence"]
        merger.jobs = [job1, OCRJob(sourceURL: src2)]
        merger.segments = [DocumentSegment(pdfURLs: [src1, src2])]
        merger.outputURLMap = [src1: page1, src2: page2]
        merger.recordTagWrite(succeeded: false, forSource: src1)
        merger.recordImagePage(.placeholder, forSource: src2)
        merger.recordNoteLinks(.init(unreadPages: [1]), forSource: src2)
        let unrelated = firstFolder.appendingPathComponent(src2.lastPathComponent)
        merger.recordNoteLinks(.init(unreadPages: [1]), forSource: unrelated)
        await merger.performDocumentMerging(files: [src1, src2], outputDirectory: mergeDir)
        let mergedURL = merger.outputURLMap[src1]
        check("merge produced one durable output",
              mergedURL != nil && mergedURL == merger.outputURLMap[src2]
              && fm.fileExists(atPath: mergedURL?.path ?? "/nonexistent"))
        check("merge RESOLVES a page's earlier tag failure — the merged PDF's own write covers it",
              merger.untaggedOutputs.isEmpty)
        check("merge KEEPS the placeholder warning against the page it belongs to",
              merger.placeholderOutputs == ["source-2.jpg"])
        check("merge REPLACES a page file's unread-scan notice with the merged file's own (W49.proc-s074-unseen-opener)",
              !merger.noteLinkWarnings.contains { $0.source == src2.standardizedFileURL })
        check("S-120 merge cleanup leaves an unrelated input's same-name warning",
              merger.noteLinkWarnings.contains { $0.source == unrelated.standardizedFileURL && $0.report.unreadPages == [1] })
        check("merge carries an existing user-set Quality from the first component",
              mergedURL.map { tagsOf($0).contains("Q2") } == true)

        // --- 5. The summary. Silence when clean; specific when not; truncated past three. ---
        check("no warning at all when both records are empty",
              OCRProcessor.outputWarningSuffix(untagged: [], placeholders: []).isEmpty)
        let oneUntagged = OCRProcessor.outputWarningSuffix(untagged: ["A.pdf"], placeholders: [])
        check("an untagged output is named, and the warning says tag search will miss it",
              oneUntagged.contains("A.pdf") && oneUntagged.contains("NOT be tagged")
              && oneUntagged.contains("Reader will not find it"))
        check("...and it does not also claim a missing scan", !oneUntagged.contains("placeholder"))
        let onePlaceholder = OCRProcessor.outputWarningSuffix(untagged: [], placeholders: ["B.pdf"])
        check("a placeholder output is named, and the warning says the source was NOT touched",
              onePlaceholder.contains("B.pdf") && onePlaceholder.contains("placeholder, not the scan")
              && onePlaceholder.contains("NOT touched"))
        check("...and it does not also claim a tag failure", !onePlaceholder.contains("NOT be tagged"))
        let many = OCRProcessor.outputWarningSuffix(
            untagged: ["A.pdf", "B.pdf", "C.pdf", "D.pdf", "E.pdf"], placeholders: [])
        check("five untagged files report the count, three names and a remainder",
              many.contains("5 files' output") && many.contains("A.pdf, B.pdf, C.pdf +2 more")
              && !many.contains("D.pdf"))
        let both = OCRProcessor.outputWarningSuffix(untagged: ["A.pdf"], placeholders: ["B.pdf"])
        check("both failures on one run are reported together",
              both.contains("A.pdf") && both.contains("B.pdf"))

        // --- 6. The W23.h5-fu wiring: a real `PDFGenerator` outcome drives the placeholder record. ---
        let genDir = tmp.appendingPathComponent("pdfgen", isDirectory: true)
        try? fm.createDirectory(at: genDir, withIntermediateDirectories: true)
        let gen = PDFGenerator()
        let ocr = OCRResult(text: "page text", classification: nil, errorMessage: nil, errorCode: nil)
        let stubModel = LLMModel(id: "test-model", displayName: "Test Model", provider: .gemini,
                                 supportsThinking: false, returnsMd: false,
                                 inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 0)
        let wiring = OCRProcessor()
        let realJPEG = makeJPEG("real.jpg", in: genDir)
        let realOut = genDir.appendingPathComponent("real.pdf")
        if let outcome = try? gen.generate(imageURL: realJPEG, result: ocr, model: stubModel,
                                           outputURL: realOut) {
            wiring.recordImagePage(outcome, forSource: realJPEG)
        }
        check("a decodable image records NO placeholder warning", wiring.placeholderOutputs.isEmpty)
        let junk = genDir.appendingPathComponent("corrupt.jpg")
        try? Data("this is not a JPEG".utf8).write(to: junk)
        let junkOut = genDir.appendingPathComponent("corrupt.pdf")
        if let outcome = try? gen.generate(imageURL: junk, result: ocr, model: stubModel, outputURL: junkOut) {
            wiring.recordImagePage(outcome, forSource: junk)
        }
        check("an undecodable image records the placeholder warning (the wiring)",
              wiring.placeholderOutputs == ["corrupt.jpg"])
        check("...and the PDF was still written with both pages — nothing is withheld",
              PDFDocument(url: junkOut)?.pageCount == 2)
        check("...and the source image was NOT touched", fm.fileExists(atPath: junk.path))
        let wiredSuffix = OCRProcessor.outputWarningSuffix(untagged: wiring.untaggedOutputs,
                                                           placeholders: wiring.placeholderOutputs)
        check("the end-of-run summary names exactly that file", wiredSuffix.contains("corrupt.jpg")
              && !wiredSuffix.contains("real.jpg"))

        // --- 7. W23.m5-fu — a READ-APPEND-REWRITE reproduces the label the FRESH write intended. ---
        // Both remaining rewrite sites re-apply an array of tag NAMES read back off the PDF. Detection
        // over those names stamped Finder label 6 on any document whose subject is literally "Red" —
        // and the Reader reads a red label as a BOX photo. The other half matters just as much: a
        // genuine box/folder PDF has to KEEP its label through the rewrite, which is exactly why
        // "make the colour authoritative" alone (with no colour to pass) is NOT the fix.
        let colourDir = tmp.appendingPathComponent("colour", isDirectory: true)
        try? fm.createDirectory(at: colourDir, withIntermediateDirectories: true)
        /// One processor holding a single job, wired the way the pre-grouped Live Capture path leaves it.
        func wiredProcessor(source: URL, output: URL,
                            classification: DocumentClassification?,
                            taggingMode: TaggingMode = .automatic) -> OCRProcessor {
            let p = OCRProcessor()
            p.taggingMode = taggingMode
            var job = OCRJob(sourceURL: source)
            job.classification = classification
            p.jobs = [job]
            p.outputURLMap = [source: output]
            return p
        }

        // 7a. `applyCaptureQualityTags` — phone Quality is applied after tagging.
        let redSource = colourDir.appendingPathComponent("IMG_7001.jpg")
        let redPDF = colourDir.appendingPathComponent("redscare.pdf")
        writeOnePagePDF(redPDF)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Red", "1948"]), to: redPDF,
                                         stampUnread: true)
        let redCapture = wiredProcessor(source: redSource, output: redPDF,
                                        classification: .documentStart)
        redCapture.preGroupedQualities = ["Q3"]
        redCapture.applyCaptureQualityTags()
        check("a phone-quality rewrite does NOT promote the subject tag \"Red\" to a Finder label",
              labelOf(redPDF) == 0)
        check("...and it writes the phone's Q3 as Quality",
              tagsOf(redPDF).contains("Q3"))
        check("...and \"Red\" is still a searchable subject tag", tagsOf(redPDF).contains("Red"))

        let boxSource = colourDir.appendingPathComponent("IMG_7002.jpg")
        let boxLabelPDF = colourDir.appendingPathComponent("box12.pdf")
        writeOnePagePDF(boxLabelPDF)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Box"], colorTag: "Red"),
                                         to: boxLabelPDF, stampUnread: true)
        let boxCapture = wiredProcessor(source: boxSource, output: boxLabelPDF,
                                        classification: .boxLabel)
        boxCapture.preGroupedQualities = ["Q2"]
        boxCapture.applyCaptureQualityTags()
        check("a genuine box label KEEPS its red Finder label through that rewrite",
              labelOf(boxLabelPDF) == 6)
        check("...with Q2 added and \"Red\" still present exactly once",
              tagsOf(boxLabelPDF).contains("Q2")
              && tagsOf(boxLabelPDF).filter { $0 == "Red" }.count == 1)

        // The Mac's internal Q0 clear marker must clear a prior Quality without becoming a Finder tag.
        let clearSource = colourDir.appendingPathComponent("IMG_7005.jpg")
        let clearPDF = colourDir.appendingPathComponent("unrated.pdf")
        writeOnePagePDF(clearPDF)
        _ = OCRProcessor.writeOutputTags(["History", "Q2"], to: clearPDF, stampUnread: true)
        let clearCapture = wiredProcessor(source: clearSource, output: clearPDF,
                                          classification: .documentStart)
        clearCapture.preGroupedQualities = ["Q0"]
        clearCapture.applyCaptureQualityTags()
        check("the explicit zero-quality setting clears Quality without writing Q0",
              !tagsOf(clearPDF).contains(where: DocumentTags.isRatingToken)
              && tagsOf(clearPDF).contains("History"))

        // Copy-source/no-tagging calls intentionally pass their received tag names through verbatim.
        // The Quality field from the phone is not a copied source tag, so it must be applied before
        // that path too.
        let copySource = colourDir.appendingPathComponent("IMG_7006.jpg")
        let copyPDF = colourDir.appendingPathComponent("copysource-quality.pdf")
        writeOnePagePDF(copyPDF)
        _ = OCRProcessor.writeOutputTags(["History", "Q1"], to: copyPDF, stampUnread: false)
        let copyCapture = wiredProcessor(source: copySource, output: copyPDF,
                                         classification: .documentStart, taggingMode: .copySource)
        copyCapture.preGroupedQualities = ["Q2"]
        copyCapture.applyCaptureQualityTags()
        check("copy-source applies the phone Q2",
              tagsOf(copyPDF).contains("Q2")
              && tagsOf(copyPDF).contains("History"))

        // The Mac-only Q0 clear must be equally effective on copy-source output, whose non-stamping
        // write passes received names through verbatim. It removes the old Quality but never emits Q0.
        let copyClearSource = colourDir.appendingPathComponent("IMG_7006-clear.jpg")
        let copyClearPDF = colourDir.appendingPathComponent("copysource-unrated.pdf")
        writeOnePagePDF(copyClearPDF)
        _ = OCRProcessor.writeOutputTags(["History", "Q2"], to: copyClearPDF, stampUnread: false)
        let copyClearCapture = wiredProcessor(source: copyClearSource, output: copyClearPDF,
                                              classification: .documentStart, taggingMode: .copySource)
        copyClearCapture.preGroupedQualities = ["Q0"]
        copyClearCapture.applyCaptureQualityTags()
        check("copy-source clears an existing Quality without writing Q0",
              !tagsOf(copyClearPDF).contains(where: DocumentTags.isRatingToken)
              && tagsOf(copyClearPDF).contains("History")
              && !tagsOf(copyClearPDF).contains("Q0"))

        // W49.proc-quality-no-tagging (owner, 2026-11-27): "No tagging" keeps the phone's rating, as Live
        // Capture does. It replaces only the Q token, verbatim: no Unread, other tags and the label untouched.
        let noTagSource = colourDir.appendingPathComponent("IMG_7007.jpg")
        let noTagPDF = colourDir.appendingPathComponent("none-quality.pdf")
        writeOnePagePDF(noTagPDF)
        _ = OCRProcessor.writeOutputTags(["History", "Q1"], to: noTagPDF, stampUnread: false)
        let noTagLabelBefore = labelOf(noTagPDF)
        let noTagCapture = wiredProcessor(source: noTagSource, output: noTagPDF,
                                          classification: .documentStart, taggingMode: .none)
        noTagCapture.preGroupedQualities = ["Q3"]
        noTagCapture.applyCaptureQualityTags()
        check("no-tagging writes the phone's Q3 in place of the old rating, verbatim",
              tagsOf(noTagPDF) == ["History", "Q3"] && labelOf(noTagPDF) == noTagLabelBefore
              && noTagCapture.jobs[0].appliedTags.contains("Q3"))

        // An untagged no-tagging output with no phone rating to add gets no Finder write at all.
        let noTagClearSource = colourDir.appendingPathComponent("IMG_7007-clear.jpg")
        let noTagClearPDF = colourDir.appendingPathComponent("none-unrated.pdf")
        writeOnePagePDF(noTagClearPDF)
        let noTagClearCapture = wiredProcessor(source: noTagClearSource, output: noTagClearPDF,
                                               classification: .documentStart, taggingMode: .none)
        noTagClearCapture.preGroupedQualities = ["Q0"]
        noTagClearCapture.applyCaptureQualityTags()
        check("no-tagging with a phone Q0 leaves an untagged output untagged",
              tagsOf(noTagClearPDF).isEmpty && noTagClearCapture.untaggedOutputs.isEmpty)

        // A pre-OCRed input's output IS the user's own PDF; no-tagging never writes to it.
        let noTagOwnPDF = colourDir.appendingPathComponent("none-own.pdf")
        writeOnePagePDF(noTagOwnPDF)
        _ = OCRProcessor.writeOutputTags(["Mine"], to: noTagOwnPDF, stampUnread: false)
        let noTagOwnCapture = wiredProcessor(source: noTagOwnPDF, output: noTagOwnPDF,
                                             classification: .documentStart, taggingMode: .none)
        noTagOwnCapture.preGroupedQualities = ["Q2"]
        noTagOwnCapture.applyCaptureQualityTags()
        check("no-tagging leaves a pre-OCRed source PDF untouched", tagsOf(noTagOwnPDF) == ["Mine"])

        // W19.q6: both Process Files manual flows hand their human decision to the late Capture
        // boundary. Without this, its imported Q3 would overwrite a Q1 selection or re-add Q3
        // after the operator explicitly chose Unrated.
        let manualTagSource = colourDir.appendingPathComponent("IMG_7008.jpg")
        let manualTagPDF = colourDir.appendingPathComponent("manual-tag-quality.pdf")
        writeOnePagePDF(manualTagPDF)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Manual"], quality: 1),
                                         to: manualTagPDF, stampUnread: true)
        let manualTagCapture = wiredProcessor(source: manualTagSource, output: manualTagPDF,
                                              classification: .documentStart)
        manualTagCapture.preGroupedQualities = ["Q3"]
        manualTagCapture.recordManualQualityIntent(1, for: [manualTagSource])
        manualTagCapture.applyCaptureQualityTags()
        check("the Manual Tagging sheet's Q1 survives an imported phone Q3",
              tagsOf(manualTagPDF).contains("Q1")
              && !tagsOf(manualTagPDF).contains(where: { $0 == "Q3" || $0.hasPrefix("P") }))

        let manualSegSource = colourDir.appendingPathComponent("IMG_7009.jpg")
        let manualSegPDF = colourDir.appendingPathComponent("manual-seg-unrated.pdf")
        writeOnePagePDF(manualSegPDF)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Manual"], quality: 0),
                                         to: manualSegPDF, stampUnread: true)
        let manualSegCapture = wiredProcessor(source: manualSegSource, output: manualSegPDF,
                                              classification: .documentStart)
        manualSegCapture.preGroupedQualities = ["Q3"]
        manualSegCapture.recordManualQualityIntent(0, for: [manualSegSource])
        manualSegCapture.applyCaptureQualityTags()
        check("the Manual Segmentation sheet's Unrated choice clears an imported phone Q3",
              tagsOf(manualSegPDF).contains("Manual")
              && !tagsOf(manualSegPDF).contains(where: DocumentTags.isRatingToken))

        // W49.proc-catalogue-cutover: the catalogue record's rating comes from the run's typed fields (the phone
        // intent, then the generated tags), not from scraping `job.appliedTags`, and follows the Finder rules above.
        func ratingProcessor(_ names: [String], phone: [String?], mode: TaggingMode = .automatic,
                             generated: [Int] = []) -> (OCRProcessor, [URL]) {
            let sources = names.map { colourDir.appendingPathComponent($0) }
            let p = OCRProcessor()
            p.taggingMode = mode
            p.jobs = sources.map { OCRJob(sourceURL: $0) }
            p.preGroupedQualities = phone
            for (source, quality) in zip(sources, generated) {
                p.appliedGeneratedTags[source] = GeneratedTags(subjectTags: ["Rated"], quality: quality)
            }
            return (p, sources)
        }
        let (phoneRated, phoneSources) = ratingProcessor(["IMG_7101.jpg"], phone: ["Q3"])
        phoneRated.jobs[0].appliedTags = ["History", "Q1"]
        check("the catalogue rating is the phone's Q3, not a stale rating left in the job's tag list",
              phoneRated.catalogueQuality(of: phoneSources) == "Q3")
        let (cleared, clearedSources) = ratingProcessor(["IMG_7102.jpg"], phone: ["Q0"], generated: [2])
        check("a phone Q0 clears the catalogue rating, as it clears the Finder one",
              cleared.catalogueQuality(of: clearedSources) == nil)
        let (generatedOnly, generatedSources) = ratingProcessor(["IMG_7103.jpg"], phone: [], generated: [2])
        check("with no phone rating the catalogue takes the generated tags' Q2",
              generatedOnly.catalogueQuality(of: generatedSources) == "Q2")
        let (noTagRating, noTagSources) = ratingProcessor(["IMG_7104.jpg"], phone: ["Q3"], mode: .none)
        check("a no-tagging run carries the phone's rating into the catalogue, as Live Capture does",
              noTagRating.catalogueQuality(of: noTagSources) == "Q3")
        check("...but a pre-OCRed run carries none",
              noTagRating.catalogueQuality(of: noTagSources, preOCRed: true) == nil)
        let (multi, multiSources) = ratingProcessor(["IMG_7105.jpg", "IMG_7106.jpg"], phone: ["Q0", "Q1"])
        check("a merged document takes the first page, in order, that has a rating",
              multi.catalogueQuality(of: multiSources) == "Q1")

        // Fresh Processor re-tags do not contain a quality because OCR never emits one; retain the
        // existing user setting rather than silently dropping it as an unknown subject.
        let retagPDF = colourDir.appendingPathComponent("retag-quality.pdf")
        writeOnePagePDF(retagPDF)
        _ = OCRProcessor.writeOutputTags(["Original", "Q2"], to: retagPDF, stampUnread: true)
        _ = OCRProcessor.writeOutputTags(["Retagged"], to: retagPDF, stampUnread: true)
        check("a fresh re-tag preserves an existing Q2 and writes only a Q rating token",
              tagsOf(retagPDF).contains("Q2") && tagsOf(retagPDF).contains("Retagged")
              && !tagsOf(retagPDF).contains(where: { $0.hasPrefix("P") }))

        // 7b. `exportOriginalImages` — the dual output's image mirrors its PDF's tags.
        // W16.cfg6: the export size is injected, not poked into a process-global. This driver used to
        // set `OCRProcessor.exportedImageMB = 5` and restore it in a `defer` — precisely the pattern the
        // item deletes, because a crash between the two left a real run exporting at 5 MB.
        let exportRunConfig = SessionProcessingConfig(
            provider: .gemini, model: LLMProvider.gemini.models[0], thinkingLevel: .low, apiKey: "",
            taggingMode: .automatic, rotationMode: .off, mergeDocuments: false,
            outputDirectory: colourDir,
            customOCRPrompt: "", imageScale: 1, standardImageMB: 3,
            tagVocabulary: [], gateway: nil,
            outputImageFile: true,        // → exportOriginals
            pdfImageMB: 2,
            exportedImageMB: 5,           // a tiny synthetic JPEG takes the pristine byte-copy path
            textColumns: 1)
        let exportSource = makeJPEG("IMG_7003.jpg", in: colourDir)
        // Name the PDF off the source's base and the exported image WOULD be the source itself, which
        // the same-file guard skips; a distinct base is what a real run's dedup'd output looks like.
        let exportPDF = colourDir.appendingPathComponent("page-7003.pdf")
        writeOnePagePDF(exportPDF)
        _ = OCRProcessor.writeOutputTags(["Red", "1948", "Q3"], to: exportPDF, stampUnread: true)
        let exporter = wiredProcessor(source: exportSource, output: exportPDF,
                                      classification: .documentStart)
        exporter.exportOriginals = true
        await exporter.exportOriginalImages(runConfig: exportRunConfig)
        let exportedImage = colourDir.appendingPathComponent("page-7003.jpg")
        check("the dual output's image was written", fm.fileExists(atPath: exportedImage.path))
        check("...and it mirrors the PDF's tags",
              tagsOf(exportedImage).contains("Red") && tagsOf(exportedImage).contains("1948")
              && tagsOf(exportedImage).contains("Q3"))
        check("...without inventing a Finder colour from the subject tag \"Red\"",
              labelOf(exportedImage) == 0)

        let folderSource = makeJPEG("IMG_7004.jpg", in: colourDir)
        let folderPDF = colourDir.appendingPathComponent("page-7004.pdf")
        writeOnePagePDF(folderPDF)
        _ = OCRProcessor.writeOutputTags(GeneratedTags(subjectTags: ["Folder"], colorTag: "Purple"),
                                         to: folderPDF, stampUnread: true)
        let folderExporter = wiredProcessor(source: folderSource, output: folderPDF,
                                            classification: .folderLabel)
        folderExporter.exportOriginals = true
        await folderExporter.exportOriginalImages()
        let folderImage = colourDir.appendingPathComponent("page-7004.jpg")
        check("a folder label's exported image carries the PURPLE label, matching its PDF",
              labelOf(folderImage) == 3)
        check("...and its tags match the PDF's", tagsOf(folderImage).contains("Folder"))

        // 7c. The rule itself: the colour comes from the classification, and from nothing else.
        check("box → Red, folder → Purple, ordinary document → no colour",
              OCRProcessor.authoritativeColor(for: .boxLabel) == "Red"
              && OCRProcessor.authoritativeColor(for: .folderLabel) == "Purple"
              && OCRProcessor.authoritativeColor(for: .documentStart) == nil
              && OCRProcessor.authoritativeColor(for: .documentContinuation) == nil
              && OCRProcessor.authoritativeColor(for: nil) == nil)
        var resultOnlyJob = OCRJob(sourceURL: colourDir.appendingPathComponent("IMG_7005.jpg"))
        resultOnlyJob.result = OCRResult(text: "BOX 13", classification: .boxLabel,
                                         errorMessage: nil, errorCode: nil)
        check("a job carrying its classification only on the OCR result still resolves its colour",
              OCRProcessor.authoritativeColor(forJob: resultOnlyJob) == "Red")

        // --- 8. W23.m5-fu2 — a RECLASSIFICATION takes back only what the app added. ---
        // The three review flows cleared the way with `removeAll { $0 == "Red" || … || $0 == "Folder" }`,
        // so a document whose genuine SUBJECT is one of those words lost it the moment anyone changed the
        // classification. 8a is the rule in isolation; 8b drives the real production functions.

        // 8a. The pure rule. The structure word is the companion of the colour, and between them they are
        // the complete set a classification contributes — so they are the complete set it may take back.
        check("box → \"Box\", folder → \"Folder\", ordinary document → no structure tag",
              OCRProcessor.structureTag(for: .boxLabel) == "Box"
              && OCRProcessor.structureTag(for: .folderLabel) == "Folder"
              && OCRProcessor.structureTag(for: .documentStart) == nil
              && OCRProcessor.structureTag(for: .documentContinuation) == nil
              && OCRProcessor.structureTag(for: nil) == nil)
        check("demoting a box label drops the words the app added for it",
              OCRProcessor.reclassifiedTags(["Box", "1948", "Red"],
                                            from: .boxLabel, to: .documentStart) == ["1948"])
        check("...and promoting one adds them back in the FRESH write's shape (subject first, colour last)",
              OCRProcessor.reclassifiedTags(["1948"], from: .documentStart, to: .boxLabel)
              == ["Box", "1948", "Red"])
        check("a folder label round-trips through box and back with nothing gained or lost",
              OCRProcessor.reclassifiedTags(
                OCRProcessor.reclassifiedTags(["Folder", "1948", "Purple"],
                                              from: .folderLabel, to: .boxLabel),
                from: .boxLabel, to: .folderLabel) == ["Folder", "1948", "Purple"])
        // The defect itself, in both directions.
        check("a genuine SUBJECT tag \"Box\" survives a reclassification the app never added it for",
              OCRProcessor.reclassifiedTags(["Box", "1948"], from: .documentStart, to: .documentContinuation)
              == ["Box", "1948"])
        check("...and \"Red\" survives being demoted from a folder label",
              OCRProcessor.reclassifiedTags(["Folder", "Red", "Purple"],
                                            from: .folderLabel, to: .documentStart) == ["Red"])
        check("a page that is BOTH a box label and about boxes keeps the operator's copy",
              OCRProcessor.reclassifiedTags(["Box", "Box", "1948", "Red"],
                                            from: .boxLabel, to: .documentStart) == ["Box", "1948"])
        check("a reclassification between two ordinary kinds takes nothing at all",
              OCRProcessor.reclassifiedTags(["Red", "Purple", "Box", "Folder"],
                                            from: .documentStart, to: .documentContinuation)
              == ["Red", "Purple", "Box", "Folder"])
        check("an unclassified page promoted to a box gains exactly one Box and one Red",
              OCRProcessor.reclassifiedTags([], from: nil, to: .boxLabel) == ["Box", "Red"])
        check("stripping a word the page never carried is a harmless no-op",
              OCRProcessor.reclassifiedTags(["1948"], from: .boxLabel, to: .folderLabel)
              == ["Folder", "1948", "Purple"])

        // 8b. THE WIRING — all THREE real reclassification sites, against real files on disk. A rule
        // nothing calls is worth nothing, and the sites are the whole point: each one both strips and
        // re-adds, so each has to be shown keeping the operator's word AND landing the right label.
        let reclassDir = tmp.appendingPathComponent("reclass", isDirectory: true)
        try? fm.createDirectory(at: reclassDir, withIntermediateDirectories: true)

        /// One processor holding a single already-tagged job, wired as the tagging phase leaves it.
        func reclassProcessor(_ base: String, tags: GeneratedTags,
                              classification: DocumentClassification?) -> (OCRProcessor, URL, URL) {
            let source = reclassDir.appendingPathComponent("\(base).jpg")
            let output = reclassDir.appendingPathComponent("\(base).pdf")
            writeOnePagePDF(output)
            _ = OCRProcessor.writeOutputTags(tags, to: output, stampUnread: true)
            let p = OCRProcessor()
            p.taggingMode = .automatic        // stampsUnread → a real-tagging rewrite, label written
            var job = OCRJob(sourceURL: source)
            job.classification = classification
            job.result = OCRResult(text: "", classification: classification,
                                   errorMessage: nil, errorCode: nil)
            job.appliedTags = tags.allTags
            p.jobs = [job]
            p.outputURLMap = [source: output]
            return (p, source, output)
        }

        // 8b-i. `updateClassification` — the file pane's inline edit. documentStart → continuation adds
        // and removes nothing, which is the purest form of the defect: the old strip deleted a subject
        // tag "Box" on a change that had no business touching any tag at all.
        let (inline, _, inlinePDF) = reclassProcessor(
            "boxphoto", tags: GeneratedTags(subjectTags: ["Box", "1948"]),
            classification: .documentStart)
        inline.updateClassification(at: 0, to: .documentContinuation)
        check("an inline reclassification KEEPS a subject tag that is merely the word \"Box\"",
              tagsOf(inlinePDF).contains("Box") && tagsOf(inlinePDF).contains("1948"))
        check("...and the model agrees with the disk", inline.jobs[0].appliedTags.contains("Box"))
        check("...and no Finder colour was invented for it", labelOf(inlinePDF) == 0)

        // The other direction — a REAL box label demoted must lose the words the app gave it.
        let (demote, _, demotePDF) = reclassProcessor(
            "box12", tags: GeneratedTags(subjectTags: ["Box"], colorTag: "Red"),
            classification: .boxLabel)
        demote.updateClassification(at: 0, to: .documentStart)
        check("demoting a real box label DOES take back the app's own \"Box\" and \"Red\"",
              !tagsOf(demotePDF).contains("Box") && !tagsOf(demotePDF).contains("Red"))
        check("...and clears its red Finder label", labelOf(demotePDF) == 0)

        // Promotion onto a page whose SUBJECT collides with the colour word, then straight back again:
        // the app's copy is the one that comes and goes, the operator's is the one that stays.
        let (promote, _, promotePDF) = reclassProcessor(
            "redscare", tags: GeneratedTags(subjectTags: ["Red", "1948"]),
            classification: .documentStart)
        promote.updateClassification(at: 0, to: .boxLabel)
        check("promoting a \"Red Scare\" page to a box label lands the red label and the Box tag",
              labelOf(promotePDF) == 6 && tagsOf(promotePDF).contains("Box"))
        check("...carrying BOTH the app's colour word and the operator's subject tag",
              tagsOf(promotePDF).filter { $0 == "Red" }.count == 2)
        promote.updateClassification(at: 0, to: .documentStart)
        check("...and demoting it again leaves exactly the operator's own tags",
              tagsOf(promotePDF).filter { $0 == "Red" }.count == 1
              && tagsOf(promotePDF).contains("1948") && !tagsOf(promotePDF).contains("Box"))
        check("...with the label cleared, not left red", labelOf(promotePDF) == 0)

        // Which classification the strip reads matters as much as what it strips. The OCR pass writes
        // BOTH `job.classification` and `result.classification`, but a site that set only the result
        // would leave the strip reading nil — and then a demoted box label would keep the app's own
        // "Box"/"Red" forever, the very tag-rot this item is about, just in the other direction.
        let (resultOnly, _, resultOnlyPDF) = reclassProcessor(
            "box13", tags: GeneratedTags(subjectTags: ["Box"], colorTag: "Red"),
            classification: .boxLabel)
        resultOnly.jobs[0].classification = nil          // classification lives only on the OCR result
        check("a job classified only on its OCR result resolves the same way",
              OCRProcessor.taggedClassification(of: resultOnly.jobs[0]) == .boxLabel)
        resultOnly.updateClassification(at: 0, to: .documentStart)
        check("...so demoting it still takes back the app's own \"Box\" and \"Red\"",
              !tagsOf(resultOnlyPDF).contains("Box") && !tagsOf(resultOnlyPDF).contains("Red")
              && labelOf(resultOnlyPDF) == 0)

        // 8b-ii. `applyReviewEdits` — the collection review. A photo OF a folder, promoted to a box label.
        let (collection, collectionSrc, collectionPDF) = reclassProcessor(
            "folderphoto", tags: GeneratedTags(subjectTags: ["Folder", "1948"]),
            classification: .documentStart)
        collection.collectionReviewItems = [
            CollectionReviewItem(fileIndex: 0, fileName: collectionSrc.lastPathComponent,
                                 fileURL: collectionSrc, classification: .boxLabel,
                                 collectionName: "Box 12")
        ]
        collection.applyReviewEdits(files: [collectionSrc], runConfig: nil)
        check("the collection review KEEPS a subject tag that is merely the word \"Folder\"",
              tagsOf(collectionPDF).contains("Folder") && tagsOf(collectionPDF).contains("1948"))
        check("...while still marking the page a box label, in red",
              tagsOf(collectionPDF).contains("Box") && labelOf(collectionPDF) == 6)
        check("...and it really did re-segment the run", collection.collectionSegments.count == 1)

        // 8b-iii. `applyDocumentReviewEdits` — the per-collection document review. This site never
        // guarded its re-add with `contains`, so it is the one that could double a word; prove it does
        // not, and that the operator's "Red" is not what the demotion takes.
        let (docReview, docSrc, docPDF) = reclassProcessor(
            "redmemo", tags: GeneratedTags(subjectTags: ["Red", "Correspondence"], colorTag: "Purple"),
            classification: .folderLabel)
        docReview.jobs[0].appliedTags.insert("Folder", at: 0)   // as the folder-label pass leaves it
        _ = OCRProcessor.writeOutputTags(docReview.jobs[0].appliedTags, to: docPDF,
                                         appColor: "Purple", colorIsAuthoritative: true, stampUnread: true)
        docReview.documentReviewItems = [
            DocumentReviewItem(fileIndex: 0, fileName: docSrc.lastPathComponent,
                               fileURL: docSrc, classification: .documentStart)
        ]
        docReview.applyDocumentReviewEdits(runConfig: nil)
        check("the document review takes back the folder label's own \"Folder\" and \"Purple\"",
              !tagsOf(docPDF).contains("Folder") && !tagsOf(docPDF).contains("Purple"))
        check("...without touching the operator's subject tag \"Red\"",
              tagsOf(docPDF).contains("Red") && tagsOf(docPDF).contains("Correspondence"))
        check("...and that surviving \"Red\" is NOT promoted back to the box label",
              labelOf(docPDF) == 0)

        // --- 9. S-269: Copy Source Tags must report unreadable source tags instead of silent success. ---
        do {
            let s269Dir = tmp.appendingPathComponent("s269", isDirectory: true)
            let stateRoot = s269Dir.appendingPathComponent("state", isDirectory: true)
            try? fm.createDirectory(at: stateRoot, withIntermediateDirectories: true)
            let savedEnv = ["BATCHRESUME_TEST", "ARCHIVEPROC_TEST_STATE_ROOT", "TEXTLAYER_TEST"]
                .map { ($0, ProcessInfo.processInfo.environment[$0]) }
            setenv("BATCHRESUME_TEST", "1", 1)
            setenv("ARCHIVEPROC_TEST_STATE_ROOT", stateRoot.path, 1)
            setenv("TEXTLAYER_TEST", "1", 1)
            defer {
                for (k, v) in savedEnv { if let v { setenv(k, v, 1) } else { unsetenv(k) } }
            }

            func runChmod(_ args: [String]) -> Bool {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/chmod")
                p.arguments = args
                do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
            }
            func denyReadExtAttr(_ url: URL) -> Bool {
                runChmod(["+a", "everyone deny readextattr", url.path])
            }
            func clearACL(_ url: URL) {
                _ = runChmod(["-N", url.path])
            }
            func makeTaggedPDF(_ name: String, tags: [String], in dir: URL) -> URL {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let u = dir.appendingPathComponent(name)
                writeOnePagePDF(u)
                if !tags.isEmpty {
                    _ = OCRProcessor.writeOutputTags(tags, to: u, stampUnread: false)
                }
                return u
            }

            let srcDir = s269Dir.appendingPathComponent("inputs", isDirectory: true)
            try? fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
            let sampleImg = makeJPEG("page.jpg", in: srcDir)
            let model = LLMModel.appleVisionModels[0]
            let sampleOCR = OCRResult(text: "Archive letter text.", classification: .documentStart,
                                      errorMessage: nil, errorCode: nil)

            // 9a. Process Files (`writeOutput` + `recordOutputWrite` + `completeRun` with catalogue enabled):
            // refused source-tag read after input validation, vs readable tagged and genuinely untagged controls.
            let deniedPDF = makeTaggedPDF("denied.pdf", tags: ["1948", "Correspondence", "Q2"], in: srcDir)
            let readablePDF = makeTaggedPDF("readable.pdf", tags: ["1948", "Correspondence", "Q2"], in: srcDir)
            let untaggedPDF = makeTaggedPDF("untagged.pdf", tags: [], in: srcDir)
            let aclApplied = denyReadExtAttr(deniedPDF)
            defer { clearACL(deniedPDF) }
            check("S-269 fixture: denied PDF stays readable as a PDF while refusing only tag xattr reads",
                  aclApplied && PDFDocument(url: deniedPDF)?.pageCount == 1
                    && (try? MacOSTagger.readTags(from: deniedPDF)) == nil)

            func runWriteOutputRoute(name: String, source: URL) async -> (processor: OCRProcessor, outDir: URL, workingTags: [String], filedPDF: URL?, companion: CatalogueRecord?) {
                let outDir = s269Dir.appendingPathComponent("write-\(name)", isDirectory: true)
                try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
                try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
                let p = OCRProcessor()
                defer {
                    p.catalogueRunLease = nil
                    try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
                }
                p.taggingMode = .copySource
                p.passSourceTags = true
                p.rotationMode = .off
                p.jobs = [OCRJob(sourceURL: source)]
                p.jobs[0].status = .succeeded
                p.jobs[0].result = sampleOCR
                _ = await p.beginCatalogueRun(outputRoot: outDir, sources: [source])
                let dest = p.catalogueRun?.workingRoot.appendingPathComponent(source.lastPathComponent)
                    ?? outDir.appendingPathComponent(source.lastPathComponent)
                let req = p.outputWriteRequest(imageURL: sampleImg, source: source, outputURL: dest,
                                               result: sampleOCR, model: model, runConfig: nil)
                let written = OCRProcessor.writeOutput(req)
                p.recordOutputWrite(written, request: req, jobIndex: 0)
                let workingTags = tagsOf(dest)
                await p.completeRun(.init(outputDirectory: outDir, enableTagging: false,
                                          enableCollectionSegmentation: false, preOCRed: false,
                                          exportingImages: false, stampsUnread: false,
                                          incrementalSkipped: 0, clearsPendingRun: false))
                let filedPDF = outDir.appendingPathComponent(source.lastPathComponent)
                let compURL = outDir.appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: source.lastPathComponent))
                let comp = (try? Data(contentsOf: compURL)).flatMap { try? CatalogueRecord(json: $0) }
                return (p, outDir, workingTags, fm.fileExists(atPath: filedPDF.path) ? filedPDF : nil, comp)
            }

            let deniedRun = await runWriteOutputRoute(name: "denied", source: deniedPDF)
            check("S-269 writeOutput: refused source-tag read leaves output untagged, warns in status, and does NOT claim Source tags copied",
                  deniedRun.filedPDF != nil
                    && deniedRun.workingTags.isEmpty
                    && deniedRun.companion?.documents.first?.fields?.subjects == nil
                    && deniedRun.processor.statusMessage.contains("denied.pdf")
                    && !deniedRun.processor.statusMessage.contains("Source tags copied."))

            let readableRun = await runWriteOutputRoute(name: "readable", source: readablePDF)
            let readableCompSubjects: [String]? = {
                if case .value(let v) = readableRun.companion?.documents.first?.fields?.subjects?.current { return v }
                return nil
            }()
            check("S-269 writeOutput control: readable tagged PDF copies tags to output and catalogue and reports Source tags copied",
                  readableRun.filedPDF != nil
                    && Set(readableRun.workingTags) == Set(["1948", "Correspondence", "Q2"])
                    && readableCompSubjects == ["Correspondence"]
                    && readableRun.processor.statusMessage.contains("Source tags copied.")
                    && !readableRun.processor.statusMessage.contains("⚠️"))

            let untaggedRun = await runWriteOutputRoute(name: "untagged", source: untaggedPDF)
            check("S-269 writeOutput control: genuinely untagged PDF produces no warning and reports Source tags copied",
                  untaggedRun.filedPDF != nil
                    && untaggedRun.workingTags.isEmpty
                    && untaggedRun.processor.statusMessage.contains("Source tags copied.")
                    && !untaggedRun.processor.statusMessage.contains("⚠️"))

            // 9b. Pre-OCRed Process Files (`copySourceTagsFromInputPDFs` + `completeRun`):
            let preOut = s269Dir.appendingPathComponent("preocred-denied", isDirectory: true)
            try? fm.createDirectory(at: preOut, withIntermediateDirectories: true)
            let preOutputPDF = preOut.appendingPathComponent("denied.pdf")
            writeOnePagePDF(preOutputPDF)
            let preProc = OCRProcessor()
            preProc.taggingMode = .copySource
            preProc.passSourceTags = true
            preProc.jobs = [OCRJob(sourceURL: deniedPDF)]
            preProc.jobs[0].status = .succeeded
            preProc.outputURLMap[deniedPDF] = preOutputPDF
            preProc.copySourceTagsFromInputPDFs([deniedPDF])
            await preProc.completeRun(.init(outputDirectory: preOut, enableTagging: false,
                                            enableCollectionSegmentation: false, preOCRed: true,
                                            exportingImages: false, stampsUnread: false,
                                            incrementalSkipped: 0, clearsPendingRun: false))
            check("S-269 copySourceTagsFromInputPDFs: refused read warns and does NOT claim Source tags copied",
                  tagsOf(preOutputPDF).isEmpty
                    && preProc.statusMessage.contains("denied.pdf")
                    && !preProc.statusMessage.contains("Source tags copied."))

            let preReadOut = s269Dir.appendingPathComponent("preocred-readable", isDirectory: true)
            try? fm.createDirectory(at: preReadOut, withIntermediateDirectories: true)
            let preReadOutputPDF = preReadOut.appendingPathComponent("readable.pdf")
            writeOnePagePDF(preReadOutputPDF)
            let preReadProc = OCRProcessor()
            preReadProc.taggingMode = .copySource
            preReadProc.passSourceTags = true
            preReadProc.jobs = [OCRJob(sourceURL: readablePDF)]
            preReadProc.jobs[0].status = .succeeded
            preReadProc.outputURLMap[readablePDF] = preReadOutputPDF
            preReadProc.copySourceTagsFromInputPDFs([readablePDF])
            await preReadProc.completeRun(.init(outputDirectory: preReadOut, enableTagging: false,
                                                enableCollectionSegmentation: false, preOCRed: true,
                                                exportingImages: false, stampsUnread: false,
                                                incrementalSkipped: 0, clearsPendingRun: false))
            check("S-269 copySourceTagsFromInputPDFs control: readable tagged PDF copies tags and reports Source tags copied",
                  Set(tagsOf(preReadOutputPDF)) == Set(["1948", "Correspondence", "Q2"])
                    && preReadProc.statusMessage.contains("Source tags copied.")
                    && !preReadProc.statusMessage.contains("⚠️"))

            // 9c. Saved-run route (`resumeRun` with cached completed result & taggingMode = .copySource):
            func runResumeRoute(name: String, source: URL) async -> (processor: OCRProcessor, outPDF: URL, companion: CatalogueRecord?) {
                let outDir = s269Dir.appendingPathComponent("resume-\(name)", isDirectory: true)
                try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
                try? fm.removeItem(at: OCRProcessor.pendingRunURL)
                try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
                let outPDF = outDir.appendingPathComponent(source.lastPathComponent)
                writeOnePagePDF(outPDF)
                let seed = OCRProcessor()
                seed.taggingMode = .copySource
                seed.passSourceTags = true
                seed.rotationMode = .off
                var cfg = SessionProcessingConfig.fromProcessFilesRunStart()
                cfg.taggingMode = .copySource
                cfg.rotationMode = .off
                cfg.mergeDocuments = false
                cfg.visionTextLLM = nil
                var run = OCRProcessor.PendingRun(
                    provider: .appleVision, model: model, thinkingLevel: nil,
                    fileURLs: [source], outputDirectory: outDir,
                    enableTagging: TaggingMode.copySource.enablesTagging, enableCollectionSegmentation: false,
                    confirmCollectionIDs: false, reviewDocumentSegmentation: false, preOCRedInput: false,
                    previousTextCharCount: 0, sendPreviousImage: false, customPrompt: nil, startedAt: Date(),
                    gatewayConfig: nil, completedResults: ["0": sampleOCR], runFingerprint: nil, exportOriginals: false,
                    localAgent: nil,
                    runtimeConfig: seed.makePendingRunSnapshot(imageScale: 1, gatewayConfig: nil, runConfig: cfg))
                run.completedOutputPaths = ["0": outPDF.path]
                run.runFingerprint = OCRProcessor.pendingRunFingerprintV2(run)
                _ = OCRProcessor._testWritePendingRun(run, to: OCRProcessor.pendingRunURL)
                let resumed = OCRProcessor()
                defer {
                    resumed.catalogueRunLease = nil
                    try? fm.removeItem(at: OCRProcessor.pendingRunURL)
                    try? fm.removeItem(at: OCRProcessor.pendingCatalogueURL)
                }
                await resumed.resumeRun(apiKey: "")
                let finalPDF = resumed.outputURLMap[source] ?? outPDF
                let compURL = finalPDF.deletingLastPathComponent()
                    .appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: finalPDF.lastPathComponent))
                let comp = (try? Data(contentsOf: compURL)).flatMap { try? CatalogueRecord(json: $0) }
                return (resumed, finalPDF, comp)
            }

            let resumeDenied = await runResumeRoute(name: "denied", source: deniedPDF)
            check("S-269 resumeRun: refused source-tag read leaves output untagged, warns, and does NOT claim Source tags copied",
                  tagsOf(resumeDenied.outPDF).isEmpty
                    && resumeDenied.companion?.documents.first?.fields?.subjects == nil
                    && resumeDenied.processor.statusMessage.contains("denied.pdf")
                    && !resumeDenied.processor.statusMessage.contains("Source tags copied."))

            let resumeReadable = await runResumeRoute(name: "readable", source: readablePDF)
            let resumeCompSubjects: [String]? = {
                if case .value(let v) = resumeReadable.companion?.documents.first?.fields?.subjects?.current { return v }
                return nil
            }()
            check("S-269 resumeRun control: readable tagged PDF copies tags to output/catalogue and reports Source tags copied",
                  (Set(tagsOf(resumeReadable.outPDF)) == Set(["1948", "Correspondence", "Q2"])
                    || resumeCompSubjects == ["Correspondence"])
                    && Set(resumeReadable.processor.jobs.first?.appliedTags ?? []) == Set(["1948", "Correspondence", "Q2"])
                    && resumeReadable.processor.statusMessage.contains("Source tags copied.")
                    && !resumeReadable.processor.statusMessage.contains("⚠️"))
        }

        let passed = results.allSatisfy { $0.hasPrefix("PASS") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let outPath = ProcessInfo.processInfo.environment["PROCESSFILES_TAGWARN_TEST_OUT"]
            .map { URL(fileURLWithPath: $0) }
            ?? fm.temporaryDirectory.appendingPathComponent("archiveprocessor-tagwarn-result.txt")
        try? Data(report.utf8).write(to: outPath, options: .atomic)
        NSLog("TAGWARN DONE: \(passed ? "ALL PASS" : "SOME FAILED") → \(outPath.path)")
    }
}

#endif
