import CoreGraphics
import Darwin
import Foundation
import ImageIO
import os
import PDFKit
import UniformTypeIdentifiers
import VisionOCRKit

// Scanned PDFs mode's whole-file engine (W52.proc-pdf-engine; plan `execution-plans/scanned-pdf-mode.md` §4 Stage 4).
// One PDF in, one searchable PDF (or one text file) out, through VisionOCRKit's own whole-document pipeline
// (`CompressedDocument`). Nothing here knows about Archive Reader: no Finder tags, no `Unread`, no header carrier, no
// catalogue identity, no preservation copy and no PDF/A claim. The page reader is handed in, so this file has no
// provider, Keychain or local-model code of its own (`ScannedPDFReaderRoute` supplies `PageReaders.reader`), and the unit
// tests drive it with a fake reader on scratch PDFs.

/// One file in a Scanned PDFs run, as the list shows it.
struct ScannedPDFJob: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case queued, running, succeeded, failed, cancelled
        /// Left alone: the user chose to skip a file that already has selectable text.
        case skipped
        /// Locked, and the password given (if any) does not open it.
        case needsPassword

        /// A status `Retry Failed` puts back in the queue.
        var isRetryable: Bool { self == .failed || self == .cancelled || self == .needsPassword }
    }

    let id: UUID
    let source: URL
    var status: Status = .queued
    /// Where the result was published (set on success only).
    var output: URL?
    var pageCount = 0
    /// 0...1 through the whole file.
    var fraction: Double = 0
    var beforeBytes: Int64?
    var afterBytes: Int64?
    /// The engine's last word on the file: why it failed, or its success line.
    var message = ""
    /// Everything else the run noticed (passed-through pages, unplaced readings, note links), each once.
    var notes: [String] = []

    init(source: URL, id: UUID = UUID()) {
        self.id = id
        self.source = source
    }
}

/// Turning a drop (files and folders) into the PDFs to process.
enum ScannedPDFIntake {
    struct Result: Equatable, Sendable {
        var files: [URL] = []
        /// Dropped or found files that are not PDFs, for the inline notice.
        var ignored: [URL] = []
    }

    static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    /// The PDFs in `urls`, folders expanded (every level; hidden files and packages skipped), in the order dropped and,
    /// inside a folder, in Finder's name order. A file already in `existing`, or met twice (even via `/tmp` vs
    /// `/private/tmp`, a symlink, a hard link or different case on a case-insensitive volume), is listed once.
    static func collect(_ urls: [URL], existing: [URL] = [], fileManager fm: FileManager = .default) -> Result {
        var seen = Set(existing.map(key))
        var result = Result()
        func take(_ url: URL) {
            guard isPDF(url) else { result.ignored.append(url); return }
            if seen.insert(key(url)).inserted { result.files.append(url) }
        }
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else { take(url); continue }
            guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            var found: [URL] = []
            for case let file as URL in walk
            where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                found.append(file)
            }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            found.forEach(take)
        }
        return result
    }

    /// File identity: `dev:ino` when the file exists, else the canonicalized folder + case-folded filename.
    static func key(_ url: URL) -> String {
        var info = stat()
        if stat(url.path, &info) == 0 {
            return "ino:\(info.st_dev):\(info.st_ino)"
        }
        return ScannedPDFDestination.canonicalKey(url)
    }
}

/// Where a file's result goes: `<name>.ocr.pdf` beside the original, or `<name>.pdf` in the chosen folder (a text
/// export takes its format's extension instead); `<name> (2)…` and up when that name is taken. Never the source itself.
enum ScannedPDFDestination {
    static func suffix(for settings: ScannedPDFSettings, beside: Bool) -> String {
        switch settings.outputMode {
        case .searchablePDF: return beside ? ".ocr.pdf" : ".pdf"
        case .extractText: return "." + settings.textFormat.fileExtension
        }
    }

    /// The name `attempt` would take (1 is the plain name).
    static func candidate(for source: URL, in folder: URL, suffix: String, attempt: Int) -> URL {
        let stem = source.deletingPathExtension().lastPathComponent
        let name = attempt <= 1 ? stem + suffix : "\(stem) (\(attempt))" + suffix
        return folder.appendingPathComponent(name)
    }

    /// The first free name for `source`, also free of every path in `reserved` (which it joins). `outputFolder` nil:
    /// beside the original. Keys are canonicalized via `realpath` on the folder and case-folded so two files whose
    /// names differ only by case never reserve the same slot on APFS / exFAT / SMB.
    static func reserve(for source: URL, settings: ScannedPDFSettings, outputFolder: URL?, reserved: inout Set<String>,
                        fileManager fm: FileManager = .default) -> URL {
        let beside = settings.besideOriginal || outputFolder == nil
        let folder = beside ? source.deletingLastPathComponent() : outputFolder!
        let suffix = suffix(for: settings, beside: beside)
        var attempt = 1
        while true {
            let url = candidate(for: source, in: folder, suffix: suffix, attempt: attempt)
            let slot = canonicalKey(url)
            if !sameLocation(url, source), !reserved.contains(slot), !exists(url, fm) {
                reserved.insert(slot)
                return url
            }
            attempt += 1
        }
    }

    /// `lstat`, so a dangling symlink counts as taken.
    static func exists(_ url: URL, _ fm: FileManager = .default) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || fm.fileExists(atPath: url.path)
    }

    /// Canonical folder via `realpath(3)` plus case-folded filename, matching case-insensitive volumes safely.
    static func canonicalKey(_ url: URL) -> String {
        let folder = url.deletingLastPathComponent().path
        let resolvedFolder: String
        if let raw = realpath(folder, nil) {
            defer { free(raw) }
            resolvedFolder = String(cString: raw)
        } else {
            resolvedFolder = url.deletingLastPathComponent().standardizedFileURL.path
        }
        return URL(fileURLWithPath: resolvedFolder)
            .appendingPathComponent(url.lastPathComponent.lowercased()).path
    }

    /// True if `a` and `b` denote the same existing file (`dev:ino`) or the same canonical case-folded path.
    static func sameLocation(_ a: URL, _ b: URL) -> Bool {
        var sa = stat(), sb = stat()
        if stat(a.path, &sa) == 0, stat(b.path, &sb) == 0 {
            return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino
        }
        return canonicalKey(a) == canonicalKey(b)
    }
}

/// One page's reading by the run's reader.
struct ScannedPDFPageReading: Sendable {
    var text: String?
    /// The reader (or the page-kind check) found handwriting: the reading is also published on a text page of its own
    /// after the page, as Vision OCR's hand route does.
    var handwritten = false
    /// The reader's own words for a page it did not read (a refusal, a cut-off reply). Fails the file: a published
    /// book never silently lacks a page.
    var failure: String?
    /// Pre-placed Vision lines when the built-in reader read this page directly, avoiding a second Vision pass.
    var visionLines: TextLayer.Lines?
    /// The reader that produced this page's reading when per-page-kind routing is active.
    var readerName: String?

    init(text: String?, handwritten: Bool = false, failure: String? = nil, visionLines: TextLayer.Lines? = nil,
         readerName: String? = nil) {
        self.text = text
        self.handwritten = handwritten
        self.failure = failure
        self.visionLines = visionLines
        self.readerName = readerName
    }
}

enum ScannedPDFEngine {
    /// Reads one page: the page as rendered at the rebuild's own resolution, and its 1-based number.
    typealias PageReader = @Sendable (CGImage, Int) async throws -> ScannedPDFPageReading
    /// Synchronous Vision recognition used for both transcription and line placement.
    typealias VisionReader = @Sendable (CGImage, String?, Bool, Bool, () -> Bool) -> TextLayer.Lines?
    /// The optional printed-notes pass on the written file (`PDFNoteLinkWriter`): the file to publish (the input when
    /// the pass added nothing) and any notes for the report.
    typealias Linker = @Sendable (URL) throws -> (url: URL, notes: [String])

    struct Request: Sendable {
        let source: URL
        /// Reserved by `ScannedPDFDestination`; a later name is taken if something appears there meanwhile.
        let destination: URL
        let password: String?
        let settings: ScannedPDFSettings
        /// Recognition may run in the bundled helper (built-in reader only, several files side by side).
        var useHelper = false
        /// Heads a handwritten page's text page.
        var readerName = ""
        /// The exact suffix used when reserving `destination` (e.g. `".ocr.pdf"`, `".pdf"`, `".json"`), so a
        /// collision retry during publish preserves the source's stem without stripping `".ocr.pdf"` twice.
        var destinationSuffix: String? = nil
        /// The approved facing-page spreads to split (`ScannedPDFSpreads`); nil or empty: the pages as they are.
        var spreads: ScannedPDFSpreadPlan? = nil
        /// Where each page a page reader reads is journalled, so a run that stops resumes at the first unread page
        /// (`ScannedPDFCheckpoint`); nil: no journal.
        var checkpoints: ScannedPDFCheckpointStore? = nil
        /// What picks the model behind `readerName` (`ScannedPDFRunRoute.identity`), for the journal's key.
        var readerIdentity = ""
        /// Active per-page-kind reader overrides (kind raw value → tag and route identity), for the journal's key.
        var pageKindReaders: [String: String] = [:]
        /// Classifier version and confidence threshold when `pageKindReaders` is non-empty, for the journal's key.
        var pageKindVersion: String? = nil
        /// Notes the coordinator made before the run (a spread search that could not run), reported with the file's.
        var notes: [String] = []
        /// Override for deterministic tests of recognition failure and cancellation.
        var visionReader: VisionReader = TextLayer.visionLines
    }

    struct Outcome: Sendable {
        var status: ScannedPDFJob.Status
        var output: URL?
        var pageCount = 0
        var beforeBytes: Int64?
        var afterBytes: Int64?
        var message = ""
        var notes: [String] = []
    }

    private enum Stop: Error {
        case failed(String)
        case cancelled
        case needsPassword
    }

    /// The PDF the engine reads and writes from: the source itself, or its split copy (unlocked) when spreads are split.
    private struct Input: Sendable {
        let url: URL
        let password: String?
    }

    /// Runs one file. `reader` nil: the engine's own whole-file recognition reads the pages (in its helper when
    /// `request.useHelper`), and with `request.checkpoints` set each page it finishes is journalled for crash-resume,
    /// helper or not, so one journal serves a file in a multi-file or single-file run (W52.proc-pdf-resume-helper);
    /// Extract text with a checkpoint store reads page by page via `readBuiltInPage` instead (W52.proc-pdf-resume-builtin).
    /// With an explicit `reader`, every non-born-digital
    /// page is rendered one at a time and handed to `reader`. Never on the main thread's work: the blocking engine
    /// calls run on a global queue.
    static func run(_ request: Request, control: RunControl, reader: PageReader?, linker: Linker? = nil,
                    progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Outcome {
        let source = request.source, password = request.password
        let languageCorrection = request.settings.languageCorrection
        let effectiveReader: PageReader?
        if let reader {
            effectiveReader = reader
        } else if request.checkpoints != nil && request.settings.outputMode == .extractText {
            effectiveReader = { image, _ in
                try await readBuiltInPage(image, languageCorrection: languageCorrection, control: control,
                                          visionReader: request.visionReader)
            }
        } else {
            effectiveReader = nil
        }
        var outcome = Outcome(status: .failed)
        let folder = request.destination.deletingLastPathComponent()
        // Created only once writing begins (never during a long OCR pass) in the destination's folder so publish is an
        // atomic rename on the same volume, with a fixed internal filename that cannot collide with PDFNoteLinkWriter.
        let staging = folder.appendingPathComponent(".scannedpdf-" + UUID().uuidString, isDirectory: true)
        var stagingCreated = false
        let ensureStaging: @Sendable () throws -> URL = {
            let fm = FileManager.default
            if !fm.fileExists(atPath: staging.path) {
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                ProcessorScratch.excludeFromBackup(staging)
            }
            let ext = request.destination.pathExtension
            return staging.appendingPathComponent(ext.isEmpty ? "staged" : "staged." + ext)
        }
        // The split copy's folder, beside nothing of the user's: the system's temporary folder, `_NoBackup`.
        var splitWork: URL?
        defer {
            if stagingCreated {
                DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: staging) }
            }
            if let splitWork {
                DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: splitWork) }
            }
        }
        var checkpoint: ScannedPDFCheckpoint?
        do {
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            outcome.beforeBytes = try await blocking { byteCount(source) }
            var opened: (pdf: SendablePDF?, pageCount: Int) = try await blocking {
                let doc = try open(source, password: password)
                let count = doc.pageCount
                // Whole-file built-in recognition opens the file itself; drop our PDFDocument immediately so nothing
                // stays resident across CompressedDocument.write / PDFNoteLinkWriter.
                return (effectiveReader == nil ? nil : SendablePDF(doc: doc), count)
            }
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            var input = Input(url: source, password: password)
            var runNotes: [String] = request.notes

            if let plan = request.spreads, !plan.isEmpty {
                let split = try await splitSpreads(request, plan: plan, control: control)
                splitWork = split.work
                input = Input(url: split.url, password: nil)
                let splitURL = split.url
                opened = try await blocking {
                    let doc = try open(splitURL, password: nil)
                    return (effectiveReader == nil ? nil : SendablePDF(doc: doc), doc.pageCount)
                }
                runNotes.append(split.note)
            }
            outcome.pageCount = opened.pageCount
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }

            // The geometry a page reader's pages are drawn at (and so what a journalled reading belongs to).
            let s = request.settings
            // The built-in reader writing a searchable PDF: the engine recognises the file itself (in its helper when
            // files run side by side, else in this process) and each page it finishes is journalled from there, so a
            // file stopped in a multi-file run resumes alone and the other way round (W52.proc-pdf-resume-helper).
            let journalsRecognition = effectiveReader == nil && request.checkpoints != nil && s.outputMode == .searchablePDF
            let rebuild: Bool
            if effectiveReader != nil || journalsRecognition, s.outputMode == .searchablePDF {
                let file = input.url, filePassword = input.password, snapshot = s.snapshot
                rebuild = try await blocking {
                    CompressedDocument.willRebuild(file: file, rebuild: s.rebuildImages, rebuildMode: s.rebuildMode,
                                                   password: filePassword, options: snapshot)
                }
            } else {
                rebuild = false
            }
            if effectiveReader != nil || journalsRecognition, let store = request.checkpoints {
                let hashed = try await blocking {
                    try ScannedPDFCheckpointKey.hash(source, isCancelled: { control.isCancelled })
                }
                let key = ScannedPDFCheckpointKey(
                    sourceSHA256: hashed.sha256, sourceBytes: hashed.bytes,
                    fingerprint: ScannedPDFCheckpointKey.fingerprint(settings: s, readerName: request.readerName,
                                                                     readerIdentity: request.readerIdentity,
                                                                     pageKindReaders: request.pageKindReaders,
                                                                     pageKindVersion: request.pageKindVersion,
                                                                     spreads: request.spreads, rebuild: rebuild,
                                                                     wholeFileRecognition: journalsRecognition))
                let count = opened.pageCount
                do {
                    checkpoint = try await blocking { try store.open(key, source: source, pageCount: count) }
                } catch {
                    runNotes.append("Progress on this file could not be saved as it went, so an interrupted run would "
                                    + "start it again: \(error.localizedDescription)")
                }
            }
            let journal = checkpoint

            let staged: URL
            var toPublish: URL
            switch request.settings.outputMode {
            case .searchablePDF:
                let written = try await writeSearchable(request, input: input, pdf: opened.pdf,
                                                        pageCount: opened.pageCount, rebuild: rebuild,
                                                        checkpoint: journal,
                                                        makeStaged: {
                                                            let url = try ensureStaging()
                                                            return url
                                                        },
                                                        markStagingCreated: { stagingCreated = true },
                                                        control: control, reader: effectiveReader, progress: progress)
                staged = written.staged
                toPublish = staged
                outcome.message = written.message
                outcome.notes = unique(runNotes + written.notes)
                if let linker, request.settings.linkPrintedNotes || request.settings.linkPrintedNavigation {
                    if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
                    let linked = try await blocking { try linker(staged) }
                    if linked.url != staged {
                        let expected = written.pageCount
                        let linkedURL = linked.url
                        let actual = try await blocking { PDFDocument(url: linkedURL)?.pageCount }
                        guard actual == expected else {
                            throw Stop.failed("The linked PDF did not read back with all \(expected) pages; nothing was saved.")
                        }
                        toPublish = linked.url
                    }
                    outcome.notes = unique(outcome.notes + linked.notes)
                }
            case .extractText:
                let written = try await writeText(request, input: input, pdf: opened.pdf, pageCount: opened.pageCount,
                                                  checkpoint: journal,
                                                  makeStaged: ensureStaging,
                                                  markStagingCreated: { stagingCreated = true },
                                                  control: control, reader: effectiveReader, progress: progress)
                staged = written.staged
                toPublish = staged
                outcome.notes = unique(runNotes + written.notes)
            }
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            let finalStaged = toPublish, preferred = request.destination, suffix = request.destinationSuffix
            let published = try await blocking {
                try publish(finalStaged, preferred: preferred, source: source, suffix: suffix)
            }
            // Published and read back at its written size: only now is the journal of its pages no longer needed.
            checkpoint?.remove()
            checkpoint = nil
            // Remove the now-empty staging folder synchronously before returning so callers see zero leftovers.
            if stagingCreated {
                try? await blocking { try FileManager.default.removeItem(at: staging) }
                stagingCreated = false
            }
            outcome.status = .succeeded
            outcome.output = published
            outcome.afterBytes = try await blocking { byteCount(published) }
            if outcome.message.isEmpty { outcome.message = "Done." }
            progress(1)
        } catch Stop.cancelled {
            outcome.status = .cancelled
            outcome.message = "Cancelled. Nothing was saved for this file."
        } catch is CancellationError {
            outcome.status = .cancelled
            outcome.message = "Cancelled. Nothing was saved for this file."
        } catch Stop.needsPassword {
            outcome.status = .needsPassword
            outcome.message = request.password == nil ? "This PDF is locked. Enter its password and try again."
                : "The password did not open this PDF."
        } catch Stop.failed(let why) {
            outcome.status = .failed
            outcome.message = why
        } catch {
            outcome.status = control.isCancelled || Task.isCancelled ? .cancelled : .failed
            outcome.message = control.isCancelled || Task.isCancelled
                ? "Cancelled. Nothing was saved for this file."
                : error.localizedDescription
        }
        if stagingCreated {
            try? await blocking { try FileManager.default.removeItem(at: staging) }
            stagingCreated = false
        }
        if let work = splitWork {
            try? await blocking { try FileManager.default.removeItem(at: work) }
            splitWork = nil
        }
        return outcome
    }

    // MARK: Spreads

    /// The split copy of the source for `plan`, in a `_NoBackup` folder of its own, and the note that says so. Refuses
    /// a file whose spread to split carries highlights or notes while they are being kept: splitting draws the page
    /// again, and its marks would be lost.
    private static func splitSpreads(_ request: Request, plan: ScannedPDFSpreadPlan, control: RunControl) async throws
        -> (url: URL, work: URL, note: String) {
        let source = request.source, password = request.password
        let pages = plan.pageIndices.map { $0 + 1 }
        if request.settings.preserveAnnotations, request.settings.outputMode == .searchablePDF {
            let marked = try await blocking {
                pages.filter { CompressedDocument.hasCopiableMarks(in: source, password: password, onPages: [$0]) }
            }
            if !marked.isEmpty {
                let one = marked.count == 1
                throw Stop.failed(pageList(marked) + (one ? " is a facing-page spread to split and carries"
                                                          : " are facing-page spreads to split and carry")
                                  + " highlights or notes, which splitting would lose; nothing was saved. Keep "
                                  + (one ? "that spread" : "those spreads") + " whole, or turn off Keep highlights and notes.")
            }
        }
        if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent(ScannedPDFSpreads.workPrefix + UUID().uuidString, isDirectory: true)
        let output = work.appendingPathComponent("split.pdf")
        do {
            try await blocking {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                ProcessorScratch.excludeFromBackup(work)
                try ScannedPDFSpreads.writeSplitCopy(of: source, password: password, plan: plan, to: output, work: work,
                                                     control: control)
            }
        } catch {
            try? FileManager.default.removeItem(at: work)
            if error is CancellationError || control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            if case ScannedPDFSpreads.Failure.needsPassword = error { throw Stop.needsPassword }
            throw Stop.failed(error.localizedDescription)
        }
        let one = pages.count == 1
        let note = pageList(pages) + (one ? " was a facing-page spread, split into its two pages"
                                          : " were facing-page spreads, each split into its two pages")
            + "; the split pages were drawn again from the scan, and the other pages were kept as they were."
        return (output, work, note)
    }

    // MARK: Opening

    /// Carries a `PDFDocument` across serial `blocking` hops for one file; never accessed concurrently. `release()`
    /// drops it once its pages are read, so PDFKit's document and page caches do not stay resident across
    /// `CompressedDocument.write` and `PDFNoteLinkWriter` (W49.proc-s344-verify / S-345).
    private final class SendablePDF: @unchecked Sendable {
        private(set) var doc: PDFDocument?
        init(doc: PDFDocument) {
            self.doc = doc
#if DEBUG
            ScannedPDFEngine.heldDocuments.withLock { $0 += 1 }
#endif
        }
        func release() {
            guard doc != nil else { return }
            doc = nil
#if DEBUG
            ScannedPDFEngine.heldDocuments.withLock { $0 -= 1 }
#endif
        }
        deinit { release() }
    }

#if DEBUG
    /// Opened documents a run still holds, for the unit tests (S-345).
    static let heldDocuments = OSAllocatedUnfairLock(initialState: 0)
#endif

    /// The document, unlocked with `password` when it needs one.
    private static func open(_ url: URL, password: String?) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw Stop.failed("This file could not be opened as a PDF.") }
        if doc.isLocked, !doc.unlock(withPassword: password ?? "") { throw Stop.needsPassword }
        guard doc.pageCount > 0 else { throw Stop.failed("This PDF has no pages.") }
        return doc
    }

    // MARK: Searchable PDF

    private static func writeSearchable(_ request: Request, input: Input, pdf: SendablePDF?, pageCount: Int,
                                        rebuild: Bool, checkpoint: ScannedPDFCheckpoint?,
                                        makeStaged: @escaping @Sendable () throws -> URL,
                                        markStagingCreated: () -> Void,
                                        control: RunControl, reader: PageReader?,
                                        progress: @escaping @Sendable (Double) -> Void) async throws
        -> (staged: URL, message: String, notes: [String], pageCount: Int) {
        let s = request.settings
        let snapshot = s.snapshot
        var lines: [Int: TextLayer.Lines]?
        var inkBoxes: [Int: TextLayer.Lines] = [:]
        var textPages: [CompressedDocument.TextPage] = []
        var textPageReaders: [String] = []
        var notes: [String] = []
        var allDigitalKeptAsIs = false
        let readShare = reader == nil ? 0.0 : 0.7
        if let reader, let pdf {
            let readResult = try await readPages(input, pdf: pdf, pageCount: pageCount, rebuild: rebuild,
                                                 placeLines: true, checkpoint: checkpoint, control: control,
                                                 reader: reader, visionReader: request.visionReader,
                                                 progress: { progress($0 * readShare) })
            pdf.release()
            notes += readResult.notes
            if !rebuild && readResult.pages.isEmpty && readResult.passThroughCount == pageCount {
                allDigitalKeptAsIs = true
            }
            var placed: [Int: TextLayer.Lines] = [:]
            var unplaced: [Int] = []
            for page in readResult.pages {
                guard let text = page.reading.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { continue }
                if let layer = page.aligned {
                    placed[page.number] = layer
                } else {
                    // The reading could not be put on the scan's words: the page keeps Vision's positions only for
                    // the picture layering, and the reading follows the page on a text page of its own.
                    if let ink = page.vision, !ink.isEmpty { inkBoxes[page.number] = ink }
                    if !page.reading.handwritten { unplaced.append(page.number) }
                }
                if page.reading.handwritten || page.aligned == nil {
                    textPages.append(CompressedDocument.TextPage(page: page.number, text: text))
                    let name = page.reading.readerName ?? request.readerName
                    if !name.isEmpty, !textPageReaders.contains(name) { textPageReaders.append(name) }
                }
            }
            lines = placed
            if !unplaced.isEmpty {
                notes.append(pageList(unplaced) + " could not be matched to the words on the scan; the reading follows"
                             + (unplaced.count == 1 ? " that page" : " each of them") + " on a text page.")
            }
        }
        // The engine's own recognition (a multi-file helper run): pages an earlier run finished are handed back, and
        // each page it finishes now is journalled as it arrives (W52.proc-pdf-resume-helper).
        var recognised: [Int: Data] = [:]
        let journal = reader == nil ? checkpoint : nil
        let journalFailure = OSAllocatedUnfairLock<String?>(initialState: nil)
        if let journal {
            recognised = try await blocking {
                var held: [Int: Data] = [:]
                for number in 1...max(pageCount, 1) {
                    if let page = journal.recognised(number) { held[number] = page.recognition }
                }
                return held
            }
            if !recognised.isEmpty {
                notes.append(pageList(Array(recognised.keys)) + (recognised.count == 1 ? " was" : " were")
                             + " read in an earlier run that did not finish, and not read again.")
            }
        }
        var onPageRecognised: (@Sendable (Int, Data) -> Void)?
        if let journal {
            onPageRecognised = { @Sendable (number: Int, data: Data) -> Void in
                guard !control.isCancelled, journalFailure.withLock({ $0 == nil }) else { return }
                do {
                    try journal.save(ScannedPDFRecognisedPage(number: number, recognition: data))
                } catch {
                    let why = error.localizedDescription
                    journalFailure.withLock { $0 = why }
                }
            }
        }
        let saveRecognised = onPageRecognised
        let heldRecognition = recognised
        if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
        let staged = try await blocking { try makeStaged() }
        markStagingCreated()
        let hostLines = lines, ink = inkBoxes.isEmpty ? nil : inkBoxes, extra = textPages
        let textPageReader = textPageReaders.isEmpty ? request.readerName : textPageReaders.joined(separator: " / ")
        let result = try await blocking {
            try CompressedDocument.write(file: input.url, output: staged, rebuild: s.rebuildImages,
                                         rebuildMode: s.rebuildMode, password: input.password, options: snapshot,
                                         control: control, useHelper: reader == nil && request.useHelper,
                                         lines: hostLines, inkBoxes: ink, textPages: extra,
                                         textPageReader: textPageReader,
                                         recognised: heldRecognition, onPageRecognised: saveRecognised,
                                         progress: { _, fraction in
                                             progress(readShare + (1 - readShare) * 0.95 * min(max(fraction, 0), 1))
                                         })
        }
        switch result.outcome {
        case .cancelled: throw Stop.cancelled
        case .failed: throw Stop.failed(result.message.isEmpty ? "The searchable PDF could not be written." : result.message)
        case .succeeded: break
        }
        // What is published must hold every page of the source, plus every text page handed in.
        let expected = pageCount + extra.count
        let madeCount = try await blocking { PDFDocument(url: staged)?.pageCount }
        guard let madeCount, madeCount >= expected else {
            throw Stop.failed("The written PDF did not read back with all \(expected) pages; nothing was saved.")
        }
        notes += [result.passedThroughNote, result.digitalTextPageNote, result.shrunkTextPageNote,
                  result.unreadLineNote, result.modelFallbackNote].compactMap { $0 }
        notes += result.helperFallbacks
        if let failure = journalFailure.withLock({ $0 }) {
            notes.append("Progress on this file stopped being saved as it went, so an interrupted run would read its "
                         + "remaining pages again: \(failure)")
        }
        // When `rebuild` is off and every page was already born-digital, `SearchablePDF` does not run `Flattener` so
        // its `emptyDocumentNote` misreads the skipped `[]` layers as blank pages; report the real reason instead.
        let message: String
        if allDigitalKeptAsIs {
            message = "Done — all \(pageCount) \(pageCount == 1 ? "page already has" : "pages already have") digital text; kept unchanged."
            notes.append("All \(pageCount) \(pageCount == 1 ? "page was" : "pages were") already born digital and passed through unchanged.")
        } else {
            message = result.message
        }
        return (staged, message, unique(notes), madeCount)
    }

    private struct ReadPage {
        let number: Int
        let reading: ScannedPDFPageReading
        let width: Int, height: Int
        /// Vision's lines with the reading's words on them; nil when they would not align (or when placement is skipped).
        let aligned: TextLayer.Lines?
        /// Vision's own lines, for positions.
        let vision: TextLayer.Lines?
    }

    /// Every page not copied through as born digital, rendered and read one at a time (the render held only for its own
    /// page), and optionally placed on Vision's lines.
    /// A page already in `checkpoint` is taken from it rather than drawn and read again; every page read is journalled
    /// there before the next is started.
    private static func readPages(_ input: Input, pdf: SendablePDF, pageCount: Int, rebuild: Bool,
                                  placeLines: Bool, checkpoint: ScannedPDFCheckpoint?, control: RunControl,
                                  reader: PageReader, visionReader: @escaping VisionReader,
                                  progress: @escaping @Sendable (Double) -> Void) async throws
        -> (pages: [ReadPage], passThroughCount: Int, notes: [String]) {
        let source = input.url, password = input.password
        let passThrough = try await blocking {
            Set(CompressedDocument.digitalPageRoutes(in: source, password: password).passThrough)
        }
        let toRead = (1...pageCount).filter { !passThrough.contains($0) }
        var out: [ReadPage] = []
        var resumed: [Int] = []
        var journalFailure: String?
        for (done, number) in toRead.enumerated() {
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            if let checkpoint, let saved = try await blocking({ checkpoint.page(number) }) {
                out.append(ReadPage(number: number,
                                    reading: ScannedPDFPageReading(text: saved.text, handwritten: saved.handwritten,
                                                                   readerName: saved.readerName),
                                    width: saved.width, height: saved.height, aligned: saved.aligned,
                                    vision: saved.vision))
                resumed.append(number)
                progress(Double(done + 1) / Double(max(toRead.count, 1)))
                continue
            }
            let image: CGImage? = try await blocking {
                autoreleasepool {
                    pdf.doc?.page(at: number - 1).flatMap { CompressedDocument.renderPage($0, rebuild: rebuild) }
                }
            }
            guard let image else { throw Stop.failed("Page \(number) could not be drawn for reading.") }
            let reading: ScannedPDFPageReading
            do {
                reading = try await reader(image, number)
            } catch is CancellationError {
                throw Stop.cancelled
            } catch {
                if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
                throw Stop.failed("Page \(number) was not read: \(error.localizedDescription)")
            }
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            if let failure = reading.failure { throw Stop.failed("Page \(number) was not read: \(failure)") }
            let text = reading.text
            let placed: (TextLayer.Lines?, TextLayer.Lines?)
            if placeLines {
                if let preplaced = reading.visionLines {
                    placed = (preplaced.isEmpty ? nil : preplaced, preplaced)
                } else {
                    placed = try await blocking { () -> (TextLayer.Lines?, TextLayer.Lines?) in
                        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (nil, nil) }
                        let vision = autoreleasepool {
                            visionReader(image, text, true, false, { control.isCancelled })
                        }
                        if control.isCancelled { throw Stop.cancelled }
                        let aligned = TextLayer.aligned(vision ?? TextLayer.lines([]), reading: text,
                                                        aspect: Double(image.height) / Double(max(image.width, 1)))
                        return (aligned.placement == .aligned && !aligned.isEmpty ? aligned : nil, vision)
                    }
                }
            } else {
                placed = (nil, nil)
            }
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            let page = ReadPage(number: number, reading: reading, width: image.width, height: image.height,
                                aligned: placed.0, vision: placed.1)
            out.append(page)
            if let checkpoint, journalFailure == nil {
                let saved = ScannedPDFCheckpointPage(number: number, text: reading.text, handwritten: reading.handwritten,
                                                     width: page.width, height: page.height, aligned: page.aligned,
                                                     vision: page.vision, readerName: reading.readerName)
                do {
                    try await blocking { try checkpoint.save(saved) }
                } catch {
                    journalFailure = error.localizedDescription
                }
            }
            progress(Double(done + 1) / Double(max(toRead.count, 1)))
        }
        var notes: [String] = []
        if !resumed.isEmpty {
            notes.append(pageList(resumed) + (resumed.count == 1 ? " was" : " were")
                         + " read in an earlier run that did not finish, and not read again.")
        }
        if let journalFailure {
            notes.append("Progress on this file stopped being saved as it went, so an interrupted run would read its "
                         + "remaining pages again: \(journalFailure)")
        }
        return (out, passThrough.count, notes)
    }

    // MARK: Extract text

    private static func writeText(_ request: Request, input: Input, pdf: SendablePDF?, pageCount: Int,
                                  checkpoint: ScannedPDFCheckpoint?,
                                  makeStaged: @escaping @Sendable () throws -> URL,
                                  markStagingCreated: () -> Void,
                                  control: RunControl, reader: PageReader?,
                                  progress: @escaping @Sendable (Double) -> Void) async throws
        -> (staged: URL, notes: [String]) {
        let s = request.settings
        let snapshot = s.snapshot
        guard let reader, let pdf else {
            let staged = try await blocking { try makeStaged() }
            markStagingCreated()
            do {
                // The source's own path in the output, not a split copy's; born-digital pages keep their own text,
                // as on a reader's route (S-348).
                let file = input.url, filePassword = input.password, shown = request.source.path
                try await blocking {
                    let digital = Set(CompressedDocument.digitalPageRoutes(in: file, password: filePassword).passThrough)
                    try CompressedDocument.extractText(from: file, to: staged, format: s.textFormat,
                                                       password: filePassword, options: snapshot,
                                                       sourcePath: shown, digitalPages: digital,
                                                       control: control,
                                                       progress: { done, total in
                                                           progress(Double(done) / Double(max(total, 1)))
                                                       })
                }
            } catch {
                if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
                throw Stop.failed("The text could not be extracted: \(error.localizedDescription)")
            }
            return (staged, [])
        }
        // Extract text always renders the displayed crop box (matching `Recogniser.extract` and born-digital pages),
        // never `.mediaBox`, and skips Vision line placement for plain `.text` where boxes are unused.
        let needBoxes = s.textFormat != .text
        let readResult = try await readPages(input, pdf: pdf, pageCount: pageCount, rebuild: false,
                                             placeLines: needBoxes, checkpoint: checkpoint, control: control,
                                             reader: reader, visionReader: request.visionReader,
                                             progress: { progress($0 * 0.85) })
        let byNumber = Dictionary(uniqueKeysWithValues: readResult.pages.map { ($0.number, $0) })
        // A born-digital page is not read: its own exact text is the page's text.
        var pages: [TextExport.Page] = []
        let baseShare = readResult.pages.isEmpty ? 0.0 : 0.85
        for number in 1...pageCount {
            if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
            if let page = byNumber[number] {
                pages.append(TextExport.Page(number: number, width: page.width, height: page.height,
                                             text: page.reading.text ?? "", lines: page.aligned?.lines ?? []))
            } else {
                let digital = try await blocking { () -> (Int, Int, String) in
                    autoreleasepool {
                        let p = pdf.doc?.page(at: number - 1)
                        let box = p?.bounds(for: .cropBox) ?? .zero
                        // The crop box as the page is shown: width and height swapped for a quarter turn (S-348).
                        let quarter = (((p?.rotation ?? 0) % 360) + 360) % 180 == 90
                        let (w, h) = quarter ? (box.height, box.width) : (box.width, box.height)
                        return (Int(w.rounded()), Int(h.rounded()), p?.string ?? "")
                    }
                }
                pages.append(TextExport.Page(number: number, width: digital.0, height: digital.1,
                                             text: digital.2, lines: []))
            }
            progress(baseShare + (0.95 - baseShare) * Double(number) / Double(max(pageCount, 1)))
        }
        pdf.release()
        if control.isCancelled || Task.isCancelled { throw Stop.cancelled }
        let body = try TextExport.body(pages, source: request.source, format: s.textFormat)
        let staged = try await blocking { try makeStaged() }
        markStagingCreated()
        try await blocking { try Data(body.utf8).write(to: staged, options: .atomic) }
        return (staged, readResult.notes)
    }

    /// Vision OCR's own text shapes (`Recogniser.extract`), for a reading that did not come from its recogniser.
    enum TextExport {
        struct Page {
            let number: Int
            let width: Int, height: Int
            let text: String
            let lines: [PageLine]
        }

        static func body(_ pages: [Page], source: URL, format: Prefs.TextFormat) throws -> String {
            func object(_ p: Page) -> [String: Any] {
                [
                    "page": p.number, "pageCount": pages.count, "width": p.width, "height": p.height,
                    "source": ["path": source.path, "type": "file"], "text": p.text,
                    "observations": p.lines.map { line in
                        [
                            "text": line.text, "confidence": Double(line.confidence),
                            "boundingBox": ["x": line.box.minX, "y": line.box.minY,
                                            "width": line.box.width, "height": line.box.height],
                        ] as [String: Any]
                    },
                ]
            }
            switch format {
            case .text:
                return pages.map { p in
                    pages.count > 1 ? "==> \(source.path) (page \(p.number)/\(pages.count)) <==\n" + p.text : p.text
                }.joined(separator: "\n") + "\n"
            case .json:
                let data = try JSONSerialization.data(withJSONObject: pages.map(object),
                                                      options: [.prettyPrinted, .sortedKeys])
                return String(decoding: data, as: UTF8.self) + "\n"
            case .jsonl:
                return try pages.map { p in
                    String(decoding: try JSONSerialization.data(withJSONObject: object(p), options: [.sortedKeys]),
                           as: UTF8.self)
                }.joined(separator: "\n") + "\n"
            }
        }
    }

    // MARK: Publishing

    /// Moves the staged file into place without ever replacing anything: an exclusive rename on the destination's
    /// volume (copying onto the destination volume first on `EXDEV`, and falling back to hard-link+unlink or
    /// `FileManager.moveItem` on filesystems that reject `RENAME_EXCL`), taking the next free name if one has appeared
    /// at `preferred` since it was reserved. The published file must read back at the staged size.
    static func publish(_ staged: URL, preferred: URL, source: URL, suffix explicitSuffix: String? = nil) throws -> URL {
        let bytes = byteCount(staged)
        guard let bytes, bytes > 0 else { throw Stop.failed("The written file was empty; nothing was saved.") }
        let fm = FileManager.default
        let folder = preferred.deletingLastPathComponent()
        let name = preferred.lastPathComponent
        let ext = preferred.pathExtension
        let suffix = explicitSuffix ?? (name.hasSuffix(".ocr.pdf") ? ".ocr.pdf" : (ext.isEmpty ? "" : "." + ext))
        let stemSource: URL
        if explicitSuffix != nil {
            stemSource = source
        } else {
            stemSource = folder.appendingPathComponent(String(name.dropLast(suffix.count)) + ".x")
        }
        var localCopy: URL?
        defer { if let localCopy { try? fm.removeItem(at: localCopy) } }
        var active = staged

        func stageOnDestinationVolume() throws {
            guard localCopy == nil else { return }
            let xfer = folder.appendingPathComponent(".scannedpdf-xfer-" + UUID().uuidString)
            localCopy = xfer
            try fm.copyItem(at: staged, to: xfer)
            guard byteCount(xfer) == bytes else {
                throw Stop.failed("The copied file did not read back at its written size; nothing was saved.")
            }
            active = xfer
        }

        for attempt in 1...500 {
            let target = attempt == 1 ? preferred
                : ScannedPDFDestination.candidate(for: stemSource, in: folder, suffix: suffix, attempt: attempt)
            guard !ScannedPDFDestination.sameLocation(target, source) else { continue }
            if renamex_np(active.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                localCopy = nil
                guard byteCount(target) == bytes else {
                    throw Stop.failed("The saved file did not read back at its written size: \(target.path)")
                }
                return target
            }
            var code = errno
            if code == EEXIST { continue }
            if code == EXDEV, localCopy == nil {
                try stageOnDestinationVolume()
                if renamex_np(active.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                    localCopy = nil
                    guard byteCount(target) == bytes else {
                        throw Stop.failed("The saved file did not read back at its written size: \(target.path)")
                    }
                    return target
                }
                code = errno
                if code == EEXIST { continue }
            }
            guard code == ENOTSUP || code == EINVAL else {
                throw Stop.failed("The result could not be saved: \(String(cString: strerror(code))).")
            }
            // Filesystem lacks RENAME_EXCL (e.g. exFAT/FAT32/SMB): try POSIX atomic link+unlink, then moveItem.
            if link(active.path, target.path) == 0 {
                guard byteCount(target) == bytes else {
                    try? fm.removeItem(at: target)
                    throw Stop.failed("The saved file did not read back at its written size: \(target.path)")
                }
                if unlink(active.path) == 0 { localCopy = nil }
                return target
            }
            var linkCode = errno
            if linkCode == EEXIST { continue }
            if linkCode == EXDEV, localCopy == nil {
                try stageOnDestinationVolume()
                if link(active.path, target.path) == 0 {
                    guard byteCount(target) == bytes else {
                        try? fm.removeItem(at: target)
                        throw Stop.failed("The saved file did not read back at its written size: \(target.path)")
                    }
                    if unlink(active.path) == 0 { localCopy = nil }
                    return target
                }
                linkCode = errno
                if linkCode == EEXIST { continue }
            }
            guard linkCode == ENOTSUP || linkCode == EINVAL || linkCode == EPERM else {
                throw Stop.failed("The result could not be saved: \(String(cString: strerror(linkCode))).")
            }
            if ScannedPDFDestination.exists(target, fm) { continue }
            do {
                try fm.moveItem(at: active, to: target)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
            localCopy = nil
            guard byteCount(target) == bytes else {
                throw Stop.failed("The saved file did not read back at its written size: \(target.path)")
            }
            return target
        }
        throw Stop.failed("No free file name was found beside \(preferred.path).")
    }

    // MARK: Helpers

    /// Reads one rendered page with Vision OCR's own line recogniser (with gutter fitting) off the main thread,
    /// returning both the joined text and the pre-placed lines so `readPages` does not run Vision twice.
    static func readBuiltInPage(_ image: CGImage, languageCorrection: Bool = true,
                                control: RunControl,
                                visionReader: @escaping VisionReader = TextLayer.visionLines) async throws
        -> ScannedPDFPageReading {
        if control.isCancelled || Task.isCancelled { throw CancellationError() }
        let lines = try await blocking {
            autoreleasepool {
                visionReader(image, nil, languageCorrection, true, { control.isCancelled })
            }
        }
        if control.isCancelled || Task.isCancelled { throw CancellationError() }
        guard let lines else {
            return ScannedPDFPageReading(text: nil, failure: "Apple Vision could not read this page.")
        }
        let text = lines.lines.map(\.text).joined(separator: "\n")
        return ScannedPDFPageReading(text: text, handwritten: false, visionLines: lines)
    }

    /// Runs a synchronous engine call on a global queue, so the cooperative pool is never held for minutes.
    static func blocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    static func byteCount(_ url: URL) -> Int64? {
        var info = stat()
        return stat(url.path, &info) == 0 ? Int64(info.st_size) : nil
    }

    /// "Page 3", "Pages 3 and 5", "Pages 3, 5 and 9".
    static func pageList(_ pages: [Int]) -> String {
        let names = pages.sorted().map(String.init)
        switch names.count {
        case 0: return "No pages"
        case 1: return "Page " + names[0]
        default: return "Pages " + names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    private static func unique(_ notes: [String]) -> [String] {
        var seen = Set<String>()
        return notes.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
