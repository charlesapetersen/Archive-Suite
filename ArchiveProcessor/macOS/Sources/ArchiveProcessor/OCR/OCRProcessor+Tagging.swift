import Foundation
import ArchiveCore
import UserNotifications
import PDFKit
import ProcessorCore
import os
import VisionOCRKit

extension OCRProcessor {
    /// Resolve every output setting consumed after the main OCR pass. An explicit config wins, then the
    /// retained fresh/resumed-run snapshot. W16.cfg6 replaced the last resort — which used to be the
    /// deleted `exportedImageMB`/`pdfImageMB`/`textColumns` statics — with a pure `runSizing()` read,
    /// evaluated only when neither snapshot exists.
    func lateRunOutputSettings(
        for explicitRunConfig: SessionProcessingConfig?
    ) -> (
        pdfImageMB: Double,
        textColumns: Int,
        exportedImageMB: Double,
        stampUnread: Bool,
        taggingMode: TaggingMode,
        mergeDocuments: Bool,
        exportOriginals: Bool
    ) {
        let runConfig = explicitRunConfig ?? activeRunConfig
        let pdf = Self.pdfGenerationSettings(for: runConfig)
        let runTaggingMode = runConfig?.taggingMode ?? taggingMode
        return (
            pdf.imageMB,
            pdf.textColumns,
            runConfig?.exportedImageMB ?? SessionProcessingConfig.runSizing().exportedImageMB,
            runTaggingMode.stampsUnread,
            runTaggingMode,
            runConfig?.mergeDocuments ?? mergeDocuments,
            runConfig?.outputImageFile ?? exportOriginals
        )
    }

    // MARK: - W23.m5 — the ONE audited tag-write seam for every Process Files output

    /// Apply Finder tags to ONE output artifact and report whether the write actually landed.
    ///
    /// Every Process Files tag write goes through here. Before W23.m5 each site was its own
    /// `_ = try? MacOSTagger.applyTags(…)`, which swallowed every xattr / coordination / verification /
    /// permission / filesystem failure and then populated `jobs[].appliedTags` **as though the output
    /// were tagged** — so the UI and the model reported tags that are absent on disk, and the Reader
    /// silently omitted the file from tag-driven triage. The bytes were always fine; only the silence
    /// was the bug.
    ///
    /// `nonisolated` because two of the call sites (`exportOriginalImages`, `handleOCRResult`) do their
    /// tag I/O inside a detached task; they return the verdict to the main actor, which records it.
    /// Parameters mirror `MacOSTagger.applyTags` exactly so no site changes its write semantics —
    /// this commit records failures, it does not re-decide what gets written.
    ///
    /// Returns `true` when the write succeeded (including a legitimate no-op — copy-source mode with
    /// no tags to write); `false` only when the primitive threw.
    nonisolated static func writeOutputTags(
        _ tags: [String], to url: URL,
        stampUnread: Bool, preservingCopiedTags: Bool = false, addingDateSuggestion: Bool = false
    ) -> Bool {
        do {
            _ = try MacOSTagger.applyTags(tags, to: url,
                                          stampUnread: stampUnread, preservingCopiedTags: preservingCopiedTags,
                                          addingDateSuggestion: addingDateSuggestion)
            return true
        } catch {
            os_log(.error, "Finder-tag write FAILED for %{public}@: %{public}@",
                   url.lastPathComponent, error.localizedDescription)
            return false
        }
    }
    nonisolated static func writeOutputTags(
        _ generatedTags: GeneratedTags, to url: URL, stampUnread: Bool
    ) -> Bool {
        writeOutputTags(generatedTags.allTags, to: url, stampUnread: stampUnread)
    }

    // MARK: - W23.m5-fu2 — a reclassification takes back what the APP added, not every word that looks like it

    /// A classification contributes only the explicit Box or Folder token.
    nonisolated static func structureTag(for classification: DocumentClassification?) -> String? {
        switch classification {
        case .boxLabel: return ItemType.box.tokenName
        case .folderLabel: return ItemType.folder.tokenName
        default: return nil            // ordinary document, or not classified → no structure tag
        }
    }

    /// Read before changing either field. A failed retry can leave the classification
    /// on the job alone, and an imported result can have it only on the result.
    nonisolated static func taggedClassification(of job: OCRJob) -> DocumentClassification? {
        job.classification ?? job.result?.classification
    }

    /// Remove only the single token contributed by the previous classification.
    /// Another occurrence may be a genuine subject. Keep all other names verbatim.
    nonisolated static func reclassifiedTags(_ tags: [String],
                                             from old: DocumentClassification?,
                                             to new: DocumentClassification?) -> [String] {
        var out = tags
        if let word = structureTag(for: old), let idx = out.lastIndex(of: word) {
            out.remove(at: idx)
        }
        if let structure = structureTag(for: new) {
            // The parser takes the last marker. A subject may itself be "Folder" or "Box".
            let last = out.lastIndex { $0 == "Box" || $0 == "Folder" }
            out.insert(structure, at: last.map { $0 + 1 } ?? 0)
        }
        return out
    }

    /// Main-actor convenience: write, then record the verdict against the INPUT file that produced this
    /// output. Use this at every main-actor tag site; the detached sites call `writeOutputTags` and hand
    /// the Bool to `recordTagWrite(succeeded:forSource:)` themselves.
    @discardableResult
    func tagOutput(_ tags: [String], at url: URL, source: URL,
                   stampUnread: Bool) -> Bool {
        // W49.proc-unified-pipeline-2 — an output not written yet takes its tags when it is
        // (`materializeDeferredOutputs`). Each write is the whole list, so the last one held is the file's.
        if deferredOutputs[url] != nil {
            deferredOutputs[url]?.tags = .init(tags: tags, stampUnread: stampUnread)
            return true
        }
        let ok = Self.writeOutputTags(tags, to: url, stampUnread: stampUnread)
        recordTagWrite(succeeded: ok, forSource: source)
        return ok
    }
    @discardableResult
    func tagOutput(_ generatedTags: GeneratedTags, at url: URL, source: URL, stampUnread: Bool) -> Bool {
        tagOutput(generatedTags.allTags, at: url, source: source, stampUnread: stampUnread)
    }

    /// Record (or clear) one input's tag-write verdict. Self-healing by design: a rotation regen or a
    /// review retry that re-tags that input's output successfully REMOVES its earlier failure, so the
    /// end-of-run warning only ever names work that is still untagged on disk.
    func recordTagWrite(succeeded: Bool, forSource source: URL) {
        untaggedOutputs = Self.updatedOutputWarnings(untaggedOutputs,
                                                     name: source.lastPathComponent, present: !succeeded)
    }
    /// Record (or clear) whether reading an input's Finder tags succeeded in Copy Source Tags mode (S-269).
    func recordSourceTagRead(succeeded: Bool, forSource source: URL) {
        sourceTagReadFailures = Self.updatedOutputWarnings(sourceTagReadFailures,
                                                           name: source.lastPathComponent, present: !succeeded)
    }
    /// Record (or clear) whether one input's output PDF holds the placeholder image page rather than the
    /// scan (W23.h5-fu). Same self-healing semantics: a regen that embeds the image clears it.
    func recordImagePage(_ outcome: PDFGenerator.ImagePageOutcome, forSource source: URL) {
        placeholderOutputs = Self.updatedOutputWarnings(placeholderOutputs,
                                                        name: source.lastPathComponent,
                                                        present: outcome.isPlaceholder)
    }
    /// A later write of the same output replaces its previous note-link warning.
    func recordNoteLinks(_ report: NoteLinkReport, forSource source: URL) {
        let source = source.standardizedFileURL
        noteLinkWarnings.removeAll { $0.source == source }
        if report.hasWarning { noteLinkWarnings.append((source, report)) }
    }

    /// A rotation or restore can write before the final document boundaries are known.
    func recordRegeneratedNoteLinks(_ report: NoteLinkReport, scan: PDFNoteLinkWriter.Scan?,
                                    forSource source: URL, output: URL, deferred: Bool) {
        recordNoteLinks(report, forSource: source)
        if deferred {
            outputNoteScans[output] = scan
            regeneratedOutputsAwaitingNoteLinks[source] = output
        }
    }
    /// W49.proc-table-csv-verify (S-085): record one output's CSV write: the CSVs this processor wrote, and the
    /// input whose CSV failed (a later write of the same output replaces the entry).
    func recordTableCSV(_ write: TableCSVWrite, beside pdf: URL, forSource source: URL) {
        let csv = TableCSVExporter.csvURL(for: pdf)
        let name = source.lastPathComponent
        tableCSVFailures.removeAll { $0.name == name }
        switch write {
        case .written: writtenTableCSVs.insert(csv)
        case .noTable: writtenTableCSVs.remove(csv)
        case .failed(let reason):
            writtenTableCSVs.remove(csv)
            tableCSVFailures.append((name, reason))
        }
    }
    /// The end-of-run note for CSVs that could not be written.
    nonisolated static func tableCSVSuffix(_ failures: [(name: String, reason: String)]) -> String {
        guard !failures.isEmpty else { return "" }
        let n = failures.count
        let named = failures.prefix(3).map { "\($0.name): \($0.reason)" }.joined(separator: "; ")
            + (n > 3 ? "; +\(n - 3) more" : "")
        return " ⚠️ The table CSV for \(n) output PDF\(n == 1 ? "" : "s") could not be written (\(named))."
    }
    /// Insert-once / remove semantics for the two warning records, order-preserving. Pure + `static`
    /// so the headless driver can prove the self-healing without standing up a processor.
    /// Two inputs with the SAME basename from different folders collapse to one entry — deliberate:
    /// this is an operator warning keyed to a recognizable name, not a per-file ledger, and the name is
    /// still the right thing to go looking for.
    nonisolated static func updatedOutputWarnings(
        _ names: [String], name: String, present: Bool
    ) -> [String] {
        var out = names
        if present {
            if !out.contains(name) { out.append(name) }
        } else {
            out.removeAll { $0 == name }
        }
        return out
    }
    /// Drop every warning recorded against `sources` — used when an output is removed from the run
    /// altogether (review exclusion), so the summary can't name work that no longer exists.
    func forgetOutputWarnings(forSources sources: [URL]) {
        let gone = Set(sources.map { $0.lastPathComponent })
        untaggedOutputs.removeAll { gone.contains($0) }
        sourceTagReadFailures.removeAll { gone.contains($0) }
        placeholderOutputs.removeAll { gone.contains($0) }
        textPageOnlyOutputs.removeAll { gone.contains($0.name) }
        searchableFormNotes.removeAll { gone.contains($0.name) }
        tableCSVFailures.removeAll { gone.contains($0.name) }
        let goneSources = Set(sources.map(\.standardizedFileURL))
        noteLinkWarnings.removeAll { goneSources.contains($0.source) }
        taggingCallFailures.removeAll { goneSources.contains($0.source.standardizedFileURL) }
    }
    /// Reset both records at the start of a run.
    func clearOutputWarnings() {
        untaggedOutputs = []
        sourceTagReadFailures = []
        placeholderOutputs = []
        textPageOnlyOutputs = []
        searchableFormNotes = []
        noteLinkWarnings = []
        outputNoteScans = [:]
        regeneratedOutputsAwaitingNoteLinks = [:]
        tableCSVFailures = []
        taggingCallFailures = []
        skippedTaggingSegmentCount = 0
        outputsOutsideTheirTree = []
        facingSpreadSkipNotice = nil
        containerLabelStageWarning = nil   // S-352: a run cancelled before `completeRun` must not leave its warning
    }

    /// W42.int-s5 — a page whose image page got no searchable layer, and why, for the run log (05-placement.md §3:
    /// "named in the run report"). Not a warning: its text is on the text page. A later write of the same output
    /// replaces the entry; a placed layer removes it.
    /// W42.int-s5-searchable: `formFallback` (a page chosen for the searchable form, written as a pair) and an unplaced
    /// layer are named too, in their own list; W42.int-s5-compress: so is a searchable page written uncompressed
    /// (`compression`, why), and what the compressor said of a compressed one (`compressedNote`).
    func recordTextLayer(_ outcome: TextLayerOutcome, formFallback: String? = nil, compression: String? = nil,
                         compressedNote: String? = nil, forSource source: URL) {
        let name = source.lastPathComponent
        textPageOnlyOutputs.removeAll { $0.name == name }
        searchableFormNotes.removeAll { $0.name == name }
        if outcome.route == .textPage, let reason = outcome.reason { textPageOnlyOutputs.append((name, reason)) }
        let notes = PDFGenerator.Output.searchableFormLogNotes(
            outcome, formFallback: formFallback, compression: compression, compressedNote: compressedNote)
        searchableFormNotes.append(contentsOf: notes.map { (name, $0) })
    }

    /// The end-of-run warning text for both records, or "" when everything landed cleanly.
    ///
    /// Appended to the "Done. N succeeded, M failed." status line — deliberately NOT only to the batch
    /// log, which is opt-in and defaults to OFF (the same reasoning recorded at the multi-page-routing
    /// warning). Both records hold INPUT file names, which is what the operator recognizes and the only
    /// name that survives `organizeOutput`'s move + renumber. Names up to three; the log lists them all.
    nonisolated static func outputWarningSuffix(untagged: [String], placeholders: [String]) -> String {
        var suffix = ""
        if !untagged.isEmpty {
            let n = untagged.count
            suffix += " ⚠️ \(n) file\(n == 1 ? "'s" : "s'") output could NOT be tagged"
                    + " (\(namesForWarning(untagged))) — \(n == 1 ? "it is" : "they are") in the output"
                    + " folder, but \(n == 1 ? "carries" : "carry") NO Finder tags, so tag searches in the"
                    + " Reader will not find \(n == 1 ? "it" : "them"). Re-run \(n == 1 ? "it" : "them"),"
                    + " or check the output folder's permissions."
        }
        if !placeholders.isEmpty {
            let n = placeholders.count
            suffix += " ⚠️ \(n) output PDF\(n == 1 ? "" : "s") could NOT embed the original image"
                    + " (from \(namesForWarning(placeholders))) — \(n == 1 ? "its" : "their") image page is"
                    + " a placeholder, not the scan. The source image\(n == 1 ? " was" : "s were") NOT"
                    + " touched; re-run \(n == 1 ? "it" : "them") to get the image into the archive."
        }
        return suffix
    }
    /// End-of-run warning for inputs whose Finder tags could not be read in Copy Source Tags mode (S-269).
    nonisolated static func sourceTagReadWarningSuffix(_ failed: [String]) -> String {
        guard !failed.isEmpty else { return "" }
        let n = failed.count
        return " ⚠️ Source tags could NOT be read for \(n) file\(n == 1 ? "" : "s")"
            + " (\(namesForWarning(failed))) — \(n == 1 ? "its" : "their") output was left without copied"
            + " source tags. Check source file permissions and re-run \(n == 1 ? "it" : "them")."
    }
    /// Use the shortest distinguishing input path when another input shares the filename, even if
    /// that input had no warnings. The input stays recognizable after the output is moved or renamed.
    var namedNoteLinkWarnings: [(name: String, report: NoteLinkReport)] {
        guard !noteLinkWarnings.isEmpty else { return [] }
        let sources = Set(jobs.map { $0.sourceURL.standardizedFileURL }).union(noteLinkWarnings.map(\.source))
        let sourcesByName = Dictionary(grouping: sources, by: \.lastPathComponent)
        return noteLinkWarnings.map { warning in
            let name = warning.source.lastPathComponent
            let peers = sourcesByName[name, default: []].filter { $0 != warning.source }
            guard !peers.isEmpty else { return (name, warning.report) }

            let components = warning.source.pathComponents
            let peerComponents = peers.map(\.pathComponents)
            for length in 2..<components.count {
                let suffix = components.suffix(length)
                if !peerComponents.contains(where: { $0.suffix(length) == suffix }) {
                    return (suffix.joined(separator: "/"), warning.report)
                }
            }
            return (warning.source.path, warning.report)
        }
    }

    /// W49.proc-fix-s042 / S-299 — the end-of-run tagging count: documents whose call failed are named, and
    /// segments passed over by Skip Tagging are reported as skipped rather than counted as tagged.
    nonisolated static func taggedSegmentsSuffix(
        segments: Int,
        failures: [(name: String, reason: String)],
        skipped: Int = 0
    ) -> String {
        let skippedCount = min(max(0, skipped), segments)
        if skippedCount > 0 {
            if skippedCount >= segments && failures.isEmpty {
                return " Tagging skipped for \(segments) segment\(segments == 1 ? "" : "s")."
            }
            let tagged = max(0, segments - failures.count - skippedCount)
            let skippedNote = "tagging skipped for \(skippedCount) segment\(skippedCount == 1 ? "" : "s")"
            guard !failures.isEmpty else {
                return " \(tagged) of \(segments) segments tagged (\(skippedNote))."
            }
            let n = failures.count
            let reasons = Array(NSOrderedSet(array: failures.map(\.reason))) as? [String] ?? []
            return " \(tagged) of \(segments) segments tagged (\(skippedNote)). ⚠️ \(n) document\(n == 1 ? "'s tagging call" : "s' tagging calls")"
                + " failed (\(namesForWarning(failures.map(\.name)))): \(reasons.prefix(2).joined(separator: "; ")) —"
                + " \(n == 1 ? "it was" : "they were") filed with no subject tags from the model. Re-run"
                + " \(n == 1 ? "it" : "them") to tag \(n == 1 ? "it" : "them")."
        }
        guard !failures.isEmpty else { return " \(segments) segment\(segments == 1 ? "" : "s") tagged." }
        let n = failures.count
        let reasons = Array(NSOrderedSet(array: failures.map(\.reason))) as? [String] ?? []
        return " \(segments - n) of \(segments) segments tagged. ⚠️ \(n) document\(n == 1 ? "'s tagging call" : "s' tagging calls")"
            + " failed (\(namesForWarning(failures.map(\.name)))): \(reasons.prefix(2).joined(separator: "; ")) —"
            + " \(n == 1 ? "it was" : "they were") filed with no subject tags from the model. Re-run"
            + " \(n == 1 ? "it" : "them") to tag \(n == 1 ? "it" : "them")."
    }
    nonisolated static func namesForWarning(_ names: [String]) -> String {
        let shown = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? "\(shown) +\(names.count - 3) more" : shown
    }

    nonisolated static func taggingTextFallbackSuffix(_ named: [(name: String, reason: String)]) -> String {
        guard !named.isEmpty else { return "" }
        let reasons = Array(NSOrderedSet(array: named.map(\.reason))) as? [String] ?? []
        return " ⚠️ Used text-only metadata for \(namesForWarning(named.map(\.name))): "
            + reasons.prefix(2).joined(separator: "; ") + "."
    }

    /// Mark collection label PDFs when full tagging is disabled or source tags are copied.
    /// The normal tagging pass handles labels in the automatic modes.
    func applyBoxFolderLabelTags(
        enableTagging: Bool,
        runConfig: SessionProcessingConfig? = nil
    ) {
        guard !enableTagging || passSourceTags else { return }
        applyBoxFolderLabelTagsUnconditionally(runConfig: runConfig)
    }
    /// Apply the label tags. Manual tagging also calls this because it skips automatic tagging.
    private func applyBoxFolderLabelTagsUnconditionally(
        runConfig: SessionProcessingConfig? = nil
    ) {
        let outputSettings = lateRunOutputSettings(for: runConfig)
        for job in jobs {
            guard let classification = job.result?.classification,
                  let marker = Self.structureTag(for: classification),
                  let outputPDF = outputURLMap[job.sourceURL] else { continue }
            let tags = GeneratedTags(subjectTags: [marker])
            if outputSettings.taggingMode == .copySource {
                let marked = Self.writeOutputTags(tags.allTags, to: outputPDF,
                                                  stampUnread: false, preservingCopiedTags: true)
                // Adding label tags does not retry a failed source-tag copy.
                if !marked { recordTagWrite(succeeded: false, forSource: job.sourceURL) }
            } else {
                tagOutput(tags, at: outputPDF, source: job.sourceURL, stampUnread: outputSettings.stampUnread)
            }
        }
    }
    /// Phone-supplied year for the file at `index`, as a "YYYY" tag; nil if none.
    private func phoneYearTag(at index: Int) -> String? {
        guard index >= 0, index < preGroupedYears.count, let y = preGroupedYears[index] else { return nil }
        return String(y)
    }
    /// Phone-supplied month for the file at `index`, as an Month tag (e.g. "3 March"); nil if none.
    private func phoneMonthTag(at index: Int) -> String? {
        guard index >= 0, index < preGroupedMonths.count, let m = preGroupedMonths[index] else { return nil }
        return GeneratedTags.monthTag(m)
    }
    func captureHistoricalDate(at index: Int) -> ArchiveDate? {
        preGroupedHistoricalDates.indices.contains(index) ? preGroupedHistoricalDates[index] : nil
    }

    /// A Mac-entered date remains a user fact when a staged capture is processed without generated tags.
    func applyCaptureHistoricalDatesWithoutTagging(runConfig: SessionProcessingConfig?) {
        guard lateRunOutputSettings(for: runConfig).taggingMode == .none else { return }
        for index in preGroupedHistoricalDates.indices where jobs.indices.contains(index) {
            let job = jobs[index]
            guard Self.structureTag(for: Self.taggedClassification(of: job)) == nil,
                  let date = preGroupedHistoricalDates[index], let outputPDF = outputURLMap[job.sourceURL],
                  !OutputFileSafety.isSameFile(outputPDF, job.sourceURL),
                  var tokens = try? MacOSTagger.readTags(from: outputPDF) else { continue }
            let values = TagEditing.dateTokens(for: date)
            guard !values.allSatisfy(tokens.contains) else { continue }
            tokens.append(contentsOf: values)
            if tagOutput(tokens, at: outputPDF, source: job.sourceURL, stampUnread: false) {
                jobs[index].appliedTags.append(contentsOf: values)
            }
        }
    }
    /// Rating supplied by the current phone wire or a prior Live Capture Mac card.
    private func phoneQuality(at index: Int) -> Int {
        guard index >= 0, index < preGroupedQualities.count,
              let raw = preGroupedQualities[index] else { return 0 }
        return DocumentTags.parseQuality(raw) ?? 0
    }
    /// A manual Process Files decision supersedes the imported phone rating before the late Capture
    /// boundary runs. Preserve it in the already-aligned handoff array as a canonical Q token (or the
    /// internal-only `Q0` clear marker) so that the final boundary cannot restore phone Q3 over a human
    /// Q1/Q0 choice. `Q0` never leaves the Mac or becomes a Finder tag.
    func recordManualQualityIntent(_ quality: Int, for sourceURLs: [URL]) {
        guard !preGroupedQualities.isEmpty else { return }
        let ratingIntent = DocumentTags.qualityTag(for: quality) ?? "Q0"
        for sourceURL in sourceURLs {
            guard let jobIndex = jobs.firstIndex(where: { $0.sourceURL == sourceURL }),
                  jobIndex < preGroupedQualities.count else { continue }
            preGroupedQualities[jobIndex] = ratingIntent
        }
    }
    /// Live Capture: layer each page's phone-set Quality rating onto whatever the tagging phase applied.
    /// macOS tag application replaces, so read → replace the rating intent → re-apply; also record the
    /// canonical token in the job's appliedTags so document merging carries it. No-op outside a
    /// pre-grouped run.
    ///
    /// Contract (owner, 2026-11-27, W49.proc-quality-no-tagging): "No tagging" still writes the phone's
    /// rating, because a person set it, exactly as Live Capture's `writesFinderTags` does. A session staged
    /// for later keeps the ratings a live one keeps. That write is verbatim (no `Unread`, label untouched),
    /// adds only the Q token, is skipped when it would change nothing, and never touches a pre-OCRed input
    /// whose output is the user's own file. `catalogueQuality` follows the same rule for the record.
    func applyCaptureQualityTags(runConfig: SessionProcessingConfig? = nil) {
        guard !preGroupedQualities.isEmpty else { return }
        let settings = lateRunOutputSettings(for: runConfig)
        let noTagging = settings.taggingMode == .none
        let stampUnread = settings.stampUnread
        for i in jobs.indices where i < preGroupedQualities.count {
            guard let raw = preGroupedQualities[i]?.trimmingCharacters(in: .whitespaces),
                  ["Q0", "Q1", "Q2", "Q3"].contains(raw),
                  let outputPDF = outputURLMap[jobs[i].sourceURL] else { continue }
            if noTagging, OutputFileSafety.isSameFile(outputPDF, jobs[i].sourceURL) { continue }
            guard var tags = try? MacOSTagger.readTags(from: outputPDF) else { continue }
            let tagsOnDisk = tags
            // Copy-source and no-tagging are verbatim by contract. Apply only canonical Q tokens.
            tags.removeAll { DocumentTags.isRatingToken($0) }
            if stampUnread {
                tags.append(raw)   // Q0 is an internal clear marker consumed by MacOSTagger.
            } else if raw != "Q0" {
                tags.append(raw)
            }
            // Use the run’s stamping mode to keep Unread last on real-tagging outputs.
            if !(noTagging && tags == tagsOnDisk) {
                tagOutput(tags, at: outputPDF, source: jobs[i].sourceURL, stampUnread: stampUnread)
            }
            jobs[i].appliedTags.removeAll { DocumentTags.isRatingToken($0) }
            if raw != "Q0" {
                jobs[i].appliedTags.append(raw)
            }
        }
    }

    /// Exclude one item from review and remove only output that the Processor itself generated.
    /// Pre-OCRed inputs deliberately map `outputURLMap[source] = source`; detach that mapping without
    /// deleting the user's original PDF or a same-basename source sidecar.
    @discardableResult
    func discardGeneratedOutput(for sourceURL: URL) -> Bool {
        guard let outputURL = outputURLMap[sourceURL] else { return true }
        if OutputFileSafety.isSameFile(outputURL, sourceURL) {
            outputURLMap[sourceURL] = nil
            return true
        }
        do {
            try OutputFileSafety.removeGeneratedOutput(outputURL, for: sourceURL)
            outputURLMap[sourceURL] = nil
            deferredOutputs[outputURL] = nil   // a held-back output is now never written
            // W23.m5 — the output is gone; drop any warning that would name it at the end of the run.
            forgetOutputWarnings(forSources: [sourceURL])
            return true
        } catch {
            statusMessage = "Could not remove generated output for \(sourceURL.lastPathComponent): \(error.localizedDescription)"
            return false
        }
    }
    /// Live Capture dual output: write each page's original image next to its PDF (same base name),
    /// tagged identically, so the final folder holds BOTH the image and the PDF. Runs before merge/
    /// organization so `outputURLMap` is still per-page; `organizeOutput` moves the sibling image too.
    func exportOriginalImages(runConfig: SessionProcessingConfig? = nil) async {
        let outputSettings = lateRunOutputSettings(for: runConfig)
        guard outputSettings.exportOriginals else { return }
        let exportedMB = outputSettings.exportedImageMB
        // Snapshot the work on the main actor… The exported image is always a .jpg sized toward the
        // exported-image target (independent of the source/camera size).
        var imageMap: [URL: URL] = [:]
        var reservedImagePaths = Set<String>()
        let work: [(src: URL, img: URL, pdf: URL, rot: Int, source: URL)] = jobs.compactMap { job in
            guard let pdfURL = outputURLMap[job.sourceURL],
                  FileManager.default.fileExists(atPath: job.sourceURL.path) else { return nil }
            // For PDF inputs, export from the converted temp JPEG (the same page image the PDF embeds),
            // not the raw .pdf — matching every PDFGenerator call site.
            let src = pdfToImageMap[job.sourceURL] ?? job.sourceURL
            // The exported image's name matches the PER-PAGE PDF (base + .jpg) at this point — i.e. BEFORE
            // merge repoints outputURLMap to a single merged PDF. Record it keyed by the original source so
            // organizeOutput can file a merged doc's per-page images into the collection folder.
            let preferred = pdfURL.deletingPathExtension().appendingPathExtension("jpg")
            let img = OutputFileSafety.reserveUniqueDestination(
                preferred: preferred,
                allowedExisting: src,
                reservedPaths: &reservedImagePaths
            )
            imageMap[job.sourceURL] = img
            // Snapshot the final (post-review) rotation so the exported .jpg matches the rotated PDF.
            return (src: src, img: img, pdf: pdfURL, rot: job.result?.rotationDegrees ?? 0,
                    source: job.sourceURL)
        }
        guard !work.isEmpty else { return }
        exportedImageMap = imageMap
        // Capture the run's stamping mode on the MainActor — the detached task below must not touch
        // the @MainActor `taggingMode` (same pattern as `exportedMB` above).
        let isStamping = outputSettings.stampUnread
        // …then encode the sized JPEGs + mirror the PDF's tags OFF the main thread, so the UI never
        // stalls on large files. writeSizedJPEG copies already-small unrotated JPEGs byte-for-byte.
        // W23.m5 — the detached worker can't touch the main-actor record, so it returns one verdict per
        // exported image and the main actor files them below.
        let verdicts: [(source: URL, ok: Bool)] = await Task.detached(priority: .utility) {
            var verdicts: [(source: URL, ok: Bool)] = []
            for w in work {
                // Never write onto the source itself: when the output dir == the input dir and the source
                // is a same-base .jpg, the exported-image path equals the original photo, and writeSizedJPEG
                // would delete/overwrite the irreplaceable original. Skip — the pristine original stays in
                // place as the image half of the dual output, and organizeOutput's moveSiblingImages step
                // relocates it non-destructively. Prove filesystem identity rather than comparing path text:
                // case-sensitive volumes may hold distinct `Photo.JPG` and `photo.jpg` files.
                if OutputFileSafety.isSameFile(w.img, w.src) { continue }
                guard ImageEncoding.writeSizedJPEG(from: w.src, to: w.img, targetMB: exportedMB, rotationDegrees: w.rot) else { continue }
                // Mirror the PDF's tags onto the image (applyTags re-stamps the trailing "Unread"
                // in real-tagging modes, so the image always matches the PDF, ending with "Unread").
                // An unreadable PDF is itself an untagged-image outcome — record it rather than
                // skipping silently, which is what left this half of the dual output invisible.
                guard let tags = try? MacOSTagger.readTags(from: w.pdf) else {
                    verdicts.append((w.source, false))
                    continue
                }
                verdicts.append((w.source, Self.writeOutputTags(tags, to: w.img, stampUnread: isStamping)))
            }
            return verdicts
        }.value
        for v in verdicts { recordTagWrite(succeeded: v.ok, forSource: v.source) }
    }
    /// Automatic (LLM) tagging with the redo-review loop. Extracted so the standard and
    /// pre-OCRed pipelines share one implementation.
    func performAutomaticTaggingWithReview(
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        files: [URL],
        runConfig: SessionProcessingConfig? = nil,
        resumingFrozenReview: Bool = false,
        reviewCollections: (@MainActor (AutomaticReview) async -> CollectionReviewAction)? = nil
    ) async -> CollectionReviewAction {
        let retainsEarlierPages = earlyPageReview?.nextReview == .automatic || windowBoundaryReview?.retainsTaggingReview == true
        var openedReview: AutomaticReview?
        defer { if !retainsEarlierPages, automaticReview === openedReview { automaticReview = nil } }
        if retainsEarlierPages || reviewCollections != nil {
            guard beginAutomaticReview(files: files, throughCollectionNames: reviewCollections != nil,
                                       resumingFrozenReview: resumingFrozenReview) else { return .stop }
        }
        let staged = automaticReview?.buffersEffects == true ? automaticReview : nil
        openedReview = staged
        if let staged, !registerAutomaticCollectionReview(staged, files: files) { return .stop }

        @MainActor
        func tagCandidate(reuseAnswersOnly: Bool = false) async {
            statusMessage = "Found \(segments.count) segments. Generating tags…"
            await performTaggingPhase(provider: provider, model: model, apiKey: apiKey,
                                      outputDirectory: outputDirectory,
                                      runConfig: runConfig, frozenAnswersOnly: resumingFrozenReview,
                                      reuseAnswersOnly: reuseAnswersOnly)
        }

        if let staged, retainsEarlierPages || staged.choices.explicitTaggingClassifications != nil {
            let classes = resumingFrozenReview ? staged.choices.classifications
                : staged.choices.explicitTaggingClassifications ?? [:]
            prepareAutomaticTaggingCandidate(staged, files: files,
                                             classifications: classes)
        }
        await tagCandidate()
        guard !Task.isCancelled else { return .stop }
        if staged == nil {
            beginAutomaticReview(files: files)
            openedReview = automaticReview
        }

        while !Task.isCancelled {
            let action: FinalReviewAction
            if staged?.choices.acceptedForCollection == true {
                action = .complete
            } else {
                statusMessage = "Review tags and segmentation. Click Complete to finalize, or Redo to re-tag."
                if !taggingCallFailures.isEmpty {
                    let n = taggingCallFailures.count
                    statusMessage += " ⚠️ \(n) document\(n == 1 ? "'s tagging call" : "s' tagging calls") failed"
                        + " (\(Self.namesForWarning(taggingFailureNames.map(\.name)))): Redo asks again."
                }
                isProcessing = false
                awaitingFinalReview = true
                action = await withCheckedContinuation { finalReviewContinuation = $0 }
            }

            guard !Task.isCancelled else { return .stop }
            isProcessing = true
            switch action {
            case .complete:
                guard let staged else {
                    applyAutomaticReview(runConfig: runConfig)
                    return .confirm
                }
                guard persistAutomaticCollectionPhase(staged, files: files) else { return .stop }
                if let reviewCollections {
                    switch await reviewCollections(staged) {
                    case .reopenAutomatic:
                        collectionSegments = []
                        continue
                    case .reopen(let phase): return .reopen(phase)
                    case .stop, .reopenManual: return .stop
                    case .confirm: break
                    }
                }
                guard !Task.isCancelled else { return .stop }
                if staged.taggedClassifications != staged.choices.classifications {
                    prepareAutomaticTaggingCandidate(staged, files: files, classifications: staged.choices.classifications)
                    await tagCandidate(reuseAnswersOnly: staged.skippedTaggingKeys != nil)
                }
                guard !Task.isCancelled, !stopIfMonthlyReadDeclined() else { return .stop }
                if !retainsEarlierPages {
                    installAutomaticClassifications(staged)
                    publishAutomaticTaggingCandidate(staged, runConfig: runConfig)
                }
                return .confirm
            case .reopen(let phase):
                return .reopen(phase)
            case .redoTagging:
                if let staged {
                    guard persistExplicitAutomaticRetag(staged, files: files) else { return .stop }
                    staged.tagAttempts = [:]
                    prepareAutomaticTaggingCandidate(staged, files: files, classifications: staged.choices.classifications)
                } else {
                    applyAutomaticReview(runConfig: runConfig)
                    rebuildSegments(files: files)
                    enclosureDateReviews = [:]
                    for i in jobs.indices { jobs[i].appliedTags = [] }
                }
                forgetTaggingProgress()   // Explicit re-tag is the only way to re-ask unchanged inputs.
                await tagCandidate()
                guard !Task.isCancelled else { return .stop }
                if staged == nil {
                    beginAutomaticReview(files: files)
                    openedReview = automaticReview
                }
            }
        }
        return .stop
    }
    /// Manual (human-in-the-loop) tagging. Presents each non-box/folder segment sequentially
    /// for the user to enter subject tags (and, in `.human` mode, the date). In `.autoDate`
    /// mode the date is prefetched from the LLM while the user tags, so they never wait on
    /// the network. Box/folder segments still receive their item-type tokens.
    @discardableResult
    func performManualTaggingPhase(
        mode: TaggingMode,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil,
        reviewCollections: (@MainActor (CollectionNameReview) async -> CollectionReviewAction)? = nil
    ) async -> Bool {
        skippedTaggingSegmentCount = 0
        let stampUnread = lateRunOutputSettings(for: runConfig).stampUnread
        let dropsDating = resumeSkips.dropsDating(datesOnly: false)
        let datingEnabled = !dropsDating && (runConfig?.datingEnabled ?? mode.legacyDatingEnabled)
        let window = windowBoundaryReview.flatMap { $0.retainsTaggingReview ? $0 : nil }
        let topology = window.map { _ in WindowManualTopology(segments) }
        // S-300: Skip Tagging & Resume passes over manual tagging (including retained-window manual tagging)
        // and records the skipped count for completeRun (S-299).
        if let skipped = resumeSkips.consume(datesOnly: false) {
            skippedTaggingSegmentCount = segments.count
            statusMessage = skipped
            if let window {
                window.manualTopology = topology
                window.taggingReview = nil
                manualTaggingReview = nil
                guard await freezeRetainedWindow() else { return false }
            }
            applyBoxFolderLabelTagsUnconditionally(runConfig: runConfig)
            return true
        }
        let datingRotationKey = datingEnabled ? windowDatingRotationKey : nil
        func hasCurrentDatingInput(_ card: SavedManualTagCard) -> Bool {
            !datingEnabled || card.datingRotationKey == nil || card.datingRotationKey == datingRotationKey
        }

        // Build one manual-tag entry per taggable (non-box/folder) segment.
        func rotation(for url: URL) -> Int {
            jobs.first(where: { $0.sourceURL == url })?.result?.rotationDegrees ?? 0
        }
        var manual: [ManualTagSegment] = []
        for (i, seg) in segments.enumerated() where !seg.isBox && !seg.isFolder {
            var images: [ManualTagImage] = []
            // Context: the nearest preceding box/folder label (shown first, never tagged).
            if let ctxSeg = segments[0..<i].last(where: { $0.isBox || $0.isFolder }),
               let ctxURL = ctxSeg.pdfURLs.first {
                images.append(ManualTagImage(url: ctxURL, rotationDegrees: rotation(for: ctxURL), isContext: true))
            }
            for url in seg.pdfURLs {
                images.append(ManualTagImage(url: url, rotationDegrees: rotation(for: url), isContext: false))
            }
            // Pre-fill the phone's date (Live Capture); when present, skip the LLM date prefetch.
            let phoneFileIdx = seg.pdfURLs.first.flatMap { url in jobs.firstIndex(where: { $0.sourceURL == url }) }
            let phoneYear = phoneFileIdx.flatMap { phoneYearTag(at: $0) }
            let phoneMonth = phoneFileIdx.flatMap { phoneMonthTag(at: $0) }
            let historical = phoneFileIdx.flatMap { captureHistoricalDate(at: $0) }
            let prefilledQuality = phoneFileIdx.map { phoneQuality(at: $0) } ?? 0
            // W37: seed the segmenter's PROPOSED enclosure relation for the owner to confirm, re-point, or clear.
            let coverIndex = Self.validCoverIndex(of: i, in: segments)
            manual.append(ManualTagSegment(
                segmentIndex: i,
                images: images,
                year: historical?.wireValue ?? phoneYear ?? "",
                month: historical == nil ? phoneMonth ?? "" : "",
                subjectTags: ["Unread"],
                quality: prefilledQuality,
                dateLoading: datingEnabled && phoneYear == nil && phoneMonth == nil && historical == nil,
                enclosureOfSegmentIndex: coverIndex,
                proposedEnclosureOfSegmentIndex: coverIndex,
                enclosureCoverName: coverIndex.flatMap { segments[$0].pdfURLs.first?.lastPathComponent }
            ))
        }
        guard !manual.isEmpty else {
            if let window {
                window.manualTopology = topology
                window.taggingReview = nil
                manualTaggingReview = nil
                if let reviewCollections {
                    guard case .confirm = await reviewCollections(window.collectionNames) else { return false }
                }
                guard await freezeRetainedWindow() else { return false }
            }
            applyBoxFolderLabelTagsUnconditionally(runConfig: runConfig)
            return true
        }

        let pagePaths = manualTaggingPagePaths(for: manual)
        guard pagePaths.count == manual.count else { return false }
        let segmentFirstPaths = pagePaths.compactMap(\.first)
        let savedManual = savedPostOCRProgress.manualTagging.flatMap {
            $0.matches(pagePaths) && $0.windowTopology == topology ? $0 : nil
        }
        if window != nil, savedPostOCRProgress.fullSegmentationReview?.windowTaggingPhase == .frozen,
           savedManual?.completed != true {
            stopAfterFrozenReviewMismatch()
            return false
        }
        if let savedManual {
            var segByFirstPath: [String: Int] = [:]
            for card in manual {
                if let path = segments[card.segmentIndex].pdfURLs.first?.standardizedFileURL.path {
                    segByFirstPath[path] = card.segmentIndex
                }
            }
            for idx in manual.indices {
                let firstPath = segmentFirstPaths[idx]
                guard let card = savedManual.cards[firstPath] else { continue }
                let keepsDating = hasCurrentDatingInput(card)
                if keepsDating || card.dateEdited {
                    manual[idx].year = card.year
                    manual[idx].month = card.month
                    manual[idx].day = card.day
                    manual[idx].dateUncertain = card.dateUncertain
                }
                manual[idx].dateEdited = card.dateEdited
                manual[idx].sentWith = card.sentWith
                manual[idx].sentWithUncertain = card.sentWithUncertain
                manual[idx].subjectTags = card.subjectTags
                manual[idx].quality = card.quality
                if keepsDating, let standing = card.standingDating {
                    manual[idx].datingFill = DateRoute.CardFill(
                        decision: standing, fields: manual[idx].dateComponents, dateUncertain: manual[idx].dateUncertain
                    )
                }
                if card.dateEdited || (keepsDating && (savedManual.completed || savedManual.reopenedCard != nil
                    || !card.year.isEmpty || card.standingDating != nil)) {
                    manual[idx].dateLoading = false
                }
                if card.enclosureCoverFirstPagePath.isEmpty {
                    manual[idx].enclosureOfSegmentIndex = nil
                    manual[idx].enclosureCoverName = nil
                } else if let coverSeg = segByFirstPath[card.enclosureCoverFirstPagePath],
                          coverSeg < manual[idx].segmentIndex {
                    manual[idx].enclosureOfSegmentIndex = coverSeg
                    manual[idx].enclosureCoverName = segments[coverSeg].pdfURLs.first?.lastPathComponent
                }
            }
        }

        let review: ManualTaggingReview?
        if let window, let topology {
            // A redo of a split can restore the exact original cards after another grouping was reviewed.
            if let ids = window.manualCardIDs[topology], ids.count == manual.count {
                for (index, id) in ids.enumerated() { manual[index].id = id }
            } else {
                window.manualCardIDs[topology] = manual.map(\.id)
            }
            let sameCards = manualTagSegments.count == manual.count
                && zip(manualTagSegments, manual).allSatisfy { current, candidate in
                    current.segmentIndex == candidate.segmentIndex && current.images.count == candidate.images.count
                        && zip(current.images, candidate.images).allSatisfy { existing, preview in
                            existing.url == preview.url && existing.isContext == preview.isContext
                        }
                }
            if window.manualTopology == topology, let retained = window.taggingReview,
               retained.pagePaths == pagePaths, sameCards {
                if heldRotationReview?.history === window.history {
                    var refreshed = manualTagSegments
                    let datingChanged = window.manualDatingRotationKey != datingRotationKey
                    for index in manual.indices {
                        for image in manual[index].images.indices {
                            refreshed[index].images[image].rotationDegrees = manual[index].images[image].rotationDegrees
                        }
                        if datingChanged {
                            // The rebuilt card carries only evidence saved for the selected angle.
                            refreshed[index].datingFill = manual[index].datingFill
                            refreshed[index].dateInheritance = nil
                            if !refreshed[index].dateEdited {
                                refreshed[index].year = manual[index].year
                                refreshed[index].month = manual[index].month
                                refreshed[index].day = manual[index].day
                                refreshed[index].dateUncertain = manual[index].dateUncertain
                                refreshed[index].dateLoading = manual[index].dateLoading
                            }
                        }
                    }
                    manualTagSegments = refreshed
                }
                review = retained
            } else {
                manualTagSegments = manual
                review = ManualTaggingReview(pagePaths: pagePaths, history: window.history,
                                             collectionNames: window.collectionNames)
            }
            window.manualTopology = topology
            window.manualDatingRotationKey = datingRotationKey
            window.taggingReview = review
        } else {
            manualTagSegments = manual
            review = reviewCollections.map { _ in ManualTaggingReview(pagePaths: pagePaths) }
        }
        let hasStaleDating = savedManual?.cards.values.contains { !hasCurrentDatingInput($0) && !$0.dateEdited } == true
        if hasStaleDating, let window, let savedManual {
            if savedPostOCRProgress.fullSegmentationReview?.windowTaggingPhase == .frozen {
                stopAfterFrozenReviewMismatch()
                return false
            }
            if savedManual.completed {
                // Re-reading a date reopens the cards until Finish, even if every card is saved before a quit.
                let sources = window.retainedPages?.jobs.map(\.sourceURL) ?? []
                guard mutatePostOCRProgress(sources: sources, requireSave: true, { progress in
                    progress.manualTagging?.completed = false
                }) else {
                    stopAfterReviewSaveFailure()
                    return false
                }
            }
        }
        review?.reopened = !hasStaleDating && savedManual?.reopenedCard != nil
            && savedManual?.cards.count == pagePaths.count
        manualTaggingReview = review
        defer {
            if window == nil, manualTaggingReview === review { manualTaggingReview = nil }
        }
        var showCards = savedManual?.completed != true || hasStaleDating
        currentManualIndex = savedManual?.reopenedCard.flatMap { pagePaths.firstIndex(of: $0) }
            ?? savedManual.flatMap { saved in manual.indices.first { saved.cards[segmentFirstPaths[$0]] == nil } }
            ?? 0
        let cardBySegment = Dictionary(uniqueKeysWithValues: manualTagSegments.indices.map {
            (manualTagSegments[$0].segmentIndex, $0)
        })
        func settleDates() {
            // Covers precede their enclosures. Save the resolved dates with the accepted cards.
            for idx in manualTagSegments.indices {
                refreshManualCardDate(at: idx, cardBySegment: cardBySegment, allowRuleFallback: datingEnabled)
            }
        }
        if !showCards { settleDates() }

        reviewLoop: while !Task.isCancelled {
            if showCards {
                var dateTask: Task<Void, Never>?
                if datingEnabled, review?.reopened != true {
                    StageMetrics.current?.transition(to: "datingReview")
                    dateTask = Task { [weak self] in
                        await self?.prefetchManualDates(provider: provider, model: model, apiKey: apiKey)
                    }
                }

                statusMessage = "Manual tagging: \(manual.count) segment\(manual.count == 1 ? "" : "s")."
                isProcessing = false
                awaitingManualTagging = true
                await withCheckedContinuation { manualTaggingContinuation = $0 }
                dateTask?.cancel()
                if dateTask != nil { StageMetrics.current?.transition(to: nil) }
                guard !Task.isCancelled, window?.rewind == nil else { return false }
                isProcessing = true
                settleDates()
                guard persistManualTaggingProgress(completed: true) else {
                    stopAfterReviewSaveFailure()
                    return false
                }
            }

            guard let review, let reviewCollections else { break }
            switch await reviewCollections(review.collectionNames) {
            case .confirm: break reviewLoop
            case .reopenManual: showCards = true
            case .stop, .reopen, .reopenAutomatic: return false
            }
        }
        guard !Task.isCancelled else { return false }
        if window != nil {
            guard await freezeRetainedWindow() else { return false }
        }

        // Collection Names has settled. Apply the labels and the accepted cards' tags and catalogue fields.
        applyBoxFolderLabelTagsUnconditionally(runConfig: runConfig)
        for m in manualTagSegments where m.segmentIndex < segments.count {
            let seg = segments[m.segmentIndex]
            var tags = m.ownDateTags
            tags.subjectTags = m.subjectTags
            tags.quality = m.quality
            // W37 + W49.proc-manual-repoint-relation: honor either the kept proposal or a cover re-pointed
            // by the owner in the manual sheet (validated: earlier non-label document, never chained).
            let coverIndex = m.enclosureOfSegmentIndex.flatMap { c in
                resolvedManualCoverIndex(c, for: m.segmentIndex, cardBySegment: cardBySegment)
            }
            EnclosureDates.resolveManual(entry: m.sentWith, uncertain: m.sentWithUncertain,
                                         cover: coverIndex.flatMap { cardBySegment[$0] }.map { manualTagSegments[$0].ownDateTags },
                                         into: &tags)
            let coverSourceURL = coverIndex.flatMap { segments[$0].pdfURLs.first }
            // The late Live-Capture boundary runs after this phase. Save the manual decision into
            // its aligned handoff array so it cannot re-apply the incoming phone P value afterwards.
            recordManualQualityIntent(m.quality, for: seg.pdfURLs)
            // W46.date-route-other-paths: the route's evidence, while the card still holds the date it filled.
            let dating = m.standingDating
            rememberCatalogueFields(tags, segment: seg, dateIsUserSet: m.dateEdited || mode == .human,
                                    subjectsAreUserSet: true, dating: dating)
            let proposedCover = Self.validCoverIndex(of: m.segmentIndex, in: segments)
            let review = EnclosureDateReview(
                inheritance: dating == nil ? nil : m.dateInheritance,
                decision: dating,
                manual: .init(sentWith: m.sentWith,
                              uncertain: m.sentWithUncertain,
                              rejectedCover: coverIndex == nil && proposedCover != nil,
                              chosenCoverSource: coverIndex != proposedCover ? coverSourceURL : nil)
            )

            for sourceURL in seg.pdfURLs {
                appliedGeneratedTags[sourceURL] = tags
                enclosureDateReviews[sourceURL] = review
                if let outputPDF = outputURLMap[sourceURL] {
                    // Manual tagging modes are real-tagging modes; follow the run's mode.
                    tagOutput(tags, at: outputPDF, source: sourceURL, stampUnread: stampUnread)
                }
                if let jobIndex = jobs.firstIndex(where: { $0.sourceURL == sourceURL }) {
                    jobs[jobIndex].appliedTags = tags.allTags
                }
            }
        }
        return true
    }
    /// Sequentially prefetch LLM date estimates for the manual-tag segments, filling any
    /// date fields the user hasn't already edited.
    private func prefetchManualDates(
        provider: LLMProvider,
        model: LLMModel,
        apiKey: String
    ) async {
        guard !Task.isCancelled else { return }
        // Gather segments still needing a date (main actor); skip already-dated ones (incl. Live
        // Capture pre-fills). W46.date-route-other-paths: each one's dating-route input, as Process Files reads it
        // (its own text, the neighbouring documents, its first page images).
        let jobBySource = Dictionary(jobs.indices.map { (jobs[$0].sourceURL, $0) }, uniquingKeysWith: { first, _ in first })
        let localImage = activeRunConfig?.dateLocalImage == true
        let imageEveryDocument = activeResolvedSettings?.values[SettingsKey.dateImageEveryDocument.rawValue]?
            .value.bool ?? false
        let datePolicy = DateRoute.policySetting(activeResolvedSettings?.values)
        let dayFirst = datePolicy.dayFirst
        let savedPrefetches = savedPostOCRProgress.autoDatePrefetches ?? [:]
        let cardBySegment = Dictionary(uniqueKeysWithValues: manualTagSegments.indices.map {
            (manualTagSegments[$0].segmentIndex, $0)
        })
        var work: [(idx: Int, input: DateRoute.Input?, key: String?, sources: [URL])] = []
        // W47.ct-folder-date-live: each dated card's folder run's confirmed date, step 3b, as Process Files takes it.
        var runsByFolder: [URL: [ContainerRun]] = [:]
        var folderDates: [Int: ContainerFolderDate] = [:]
        func applyPrefetchedDecision(_ decision: DateRoute.Decision?, at idx: Int) {
            guard idx < manualTagSegments.count else { return }
            // Keep the proposal available if Undo later removes the user's override.
            if let decision {
                manualTagSegments[idx].dateInheritance = .init(base: decision, folder: folderDates[idx])
            }
            // W40.processor-date-field: one typed field, so the estimate fills it only while nothing has
            // been typed there — never a month or day beside a year the user typed meanwhile.
            if manualTagSegments[idx].dateComponents == TypedDateTags.Components(),
               !manualTagSegments[idx].dateTextUnreadable, !manualTagSegments[idx].dateEdited {
                if let decision {
                    manualTagSegments[idx].setDate(fromRoute: decision)
                } else {
                    manualTagSegments[idx].dateUncertain = true
                }
            }
            manualTagSegments[idx].dateLoading = false
            refreshManualCardDate(at: idx, cardBySegment: cardBySegment, allowRuleFallback: true)
            let thisSegIndex = manualTagSegments[idx].segmentIndex
            for enclosure in manualTagSegments.indices
            where manualTagSegments[enclosure].enclosureOfSegmentIndex == thisSegIndex
                  && !manualTagSegments[enclosure].dateLoading {
                refreshManualCardDate(at: enclosure, cardBySegment: cardBySegment, allowRuleFallback: true)
            }
        }
        for idx in manualTagSegments.indices {
            let segIndex = manualTagSegments[idx].segmentIndex
            guard segIndex < segments.count else { continue }
            let hasYear = !manualTagSegments[idx].year.isEmpty
            if hasYear, windowBoundaryReview == nil || manualTagSegments[idx].dateInheritance != nil {
                manualTagSegments[idx].dateLoading = false
                continue
            }
            let input = datingInput(for: segIndex, in: segments, jobBySource: jobBySource, localImage: localImage)
            if input != nil { folderDates[idx] = confirmedFolderDate(for: segments[segIndex], runsByFolder: &runsByFolder) }
            if let input {
                let key = Self.autoDatePrefetchKey(
                    localImage: localImage, provider: provider, model: model,
                    dayFirst: dayFirst, imageEveryDocument: imageEveryDocument, input: input, datePolicy: datePolicy
                )
                if let cached = savedPrefetches[key] {
                    applyPrefetchedDecision(cached, at: idx)
                    continue
                }
                if !hasYear { work.append((idx, input, key, segments[segIndex].pdfURLs)) }
            } else if !hasYear {
                work.append((idx, nil, nil, segments[segIndex].pdfURLs))
            }
            if hasYear { manualTagSegments[idx].dateLoading = false }
        }
        guard !work.isEmpty else { return }
        let backend = DateRoute.Backend(provider: provider, model: model, apiKey: apiKey, gateway: currentGateway,
                                        localAgent: currentLocalAgent)
        let maxConcurrent = min(6, work.count)
        // A document with no text can still use the opt-in local image pass.
        let task: @Sendable ((idx: Int, input: DateRoute.Input?, key: String?, sources: [URL])) async -> (Int, DateRoute.Decision?, String?, [URL]) = { w in
            guard let input = w.input else { return (w.idx, nil, w.key, w.sources) }
            if localImage { return (w.idx, await DateRoute.runLocal(input, dayFirst: dayFirst, policy: datePolicy), w.key, w.sources) }
            return (w.idx, await DateRoute.run(input, backend: backend, imageEveryDocument: imageEveryDocument,
                                               dayFirst: dayFirst, policy: datePolicy), w.key, w.sources)
        }

        // Date concurrently (bounded) and apply each result on the main actor as it arrives (only filling fields
        // the user hasn't already set).
        await withTaskGroup(of: (Int, DateRoute.Decision?, String?, [URL]).self) { group in
            var next = 0
            while next < maxConcurrent {
                let w = work[next]
                group.addTask { await task(w) }
                next += 1
            }
            for await (idx, decision, key, sources) in group {
                if Task.isCancelled { break }
                if let decision, let key,
                   (localImage ? decision.imageNote != DateRoute.imageFailed
                               : Self.answeredForResume(names: nil, dating: decision, fields: nil)) {
                    persistAutoDatePrefetch(decision, key: key, sources: sources)
                }
                applyPrefetchedDecision(decision, at: idx)
                if next < work.count {
                    let w = work[next]
                    group.addTask { await task(w) }
                    next += 1
                }
            }
        }
    }
    /// W49.proc-manual-repoint-relation: earlier document cards that may serve as the covering letter for
    /// `cardIndex` in the manual tag sheet (earlier segment, not a box/folder label, never itself an enclosure).
    struct ManualCoverOption: Identifiable, Equatable {
        let segmentIndex: Int
        let displayIndex: Int    // 1-based card ordinal for display
        let fileName: String
        let dateSummary: String?
        var id: Int { segmentIndex }
    }

    func manualCoverOptions(forCardAt cardIndex: Int) -> [ManualCoverOption] {
        guard manualTagSegments.indices.contains(cardIndex) else { return [] }
        let targetSeg = manualTagSegments[cardIndex].segmentIndex
        guard targetSeg < segments.count,
              !segments[targetSeg].isBox, !segments[targetSeg].isFolder else { return [] }
        var options: [ManualCoverOption] = []
        for idx in 0..<cardIndex {
            let card = manualTagSegments[idx]
            let s = card.segmentIndex
            guard s < targetSeg, s < segments.count,
                  !segments[s].isBox, !segments[s].isFolder,
                  card.enclosureOfSegmentIndex == nil,
                  let name = segments[s].pdfURLs.first?.lastPathComponent else { continue }
            let dateSummary = card.ownDate?.display ?? (card.year.isEmpty ? nil : card.year)
            options.append(ManualCoverOption(segmentIndex: s, displayIndex: idx + 1,
                                             fileName: name, dateSummary: dateSummary))
        }
        return options
    }

    /// W49.proc-manual-repoint-relation: set, re-point, or clear the covering letter of `cardIndex`.
    /// Rejects self, later segments, box/folder labels, and chained enclosures; clears any later card
    /// that pointed at `cardIndex` if `cardIndex` itself becomes an enclosure, and refreshes inherited dates.
    func setManualEnclosureCover(_ coverSegmentIndex: Int?, forCardAt cardIndex: Int) {
        guard manualTagSegments.indices.contains(cardIndex) else { return }
        let segIndex = manualTagSegments[cardIndex].segmentIndex
        let validated = coverSegmentIndex.flatMap { c in
            resolvedManualCoverIndex(c, for: segIndex, cardBySegment: nil)
        }
        manualTagSegments[cardIndex].enclosureOfSegmentIndex = validated
        manualTagSegments[cardIndex].enclosureCoverName = validated.flatMap {
            segments[$0].pdfURLs.first?.lastPathComponent
        }
        if validated != nil {
            // Prevent chains: a card that becomes an enclosure cannot remain another card's cover.
            for later in (cardIndex + 1)..<manualTagSegments.count
            where manualTagSegments[later].enclosureOfSegmentIndex == segIndex {
                manualTagSegments[later].enclosureOfSegmentIndex = nil
                manualTagSegments[later].enclosureCoverName = nil
                refreshManualCardDate(at: later)
            }
        }
        refreshManualCardDate(at: cardIndex)
    }

    /// Undo a cover choice together with any links that it displaced.
    func restoreManualEnclosureCovers(_ covers: [Int: Int?]) {
        for (index, cover) in covers {
            manualTagSegments[index].enclosureOfSegmentIndex = cover
            manualTagSegments[index].enclosureCoverName = cover.flatMap { segments[$0].pdfURLs.first?.lastPathComponent }
        }
        for index in covers.keys.sorted() { refreshManualCardDate(at: index) }
    }

    func revisitManualTaggingCard(_ index: Int, revising changed: [Int]) {
        guard manualTagSegments.indices.contains(index) else { return }
        let review = manualTaggingReview
        if let review, !review.pagePaths.indices.contains(index) {
            stopAfterReviewSaveFailure()
            return
        }
        let returningFromNames = awaitingCollectionConfirmation && review != nil
        let returningFromSkim = canReplayManualWindowCandidate()
        let reopenedCard = returningFromNames || returningFromSkim || review?.reopened == true
            ? review?.pagePaths[index] : nil
        if !manualTagSegments[index].dateEdited, !manualTagSegments[index].dateTextUnreadable,
           manualTagSegments[index].dateComponents == TypedDateTags.Components(),
           manualTagSegments[index].datingFill == nil,
           let prefetched = manualTagSegments[index].dateInheritance {
            manualTagSegments[index].setDate(fromRoute: prefetched.base)
        }
        refreshManualCardDate(at: index)
        let segmentIndex = manualTagSegments[index].segmentIndex
        let enclosures = manualTagSegments.indices.filter { manualTagSegments[$0].enclosureOfSegmentIndex == segmentIndex }
        for enclosure in enclosures { refreshManualCardDate(at: enclosure) }
        guard persistManualTaggingProgress(completed: false, cardIndices: Array(Set(changed + enclosures)),
                                           revisingSavedCardsOnly: reopenedCard == nil, reopenedCard: reopenedCard) else {
            stopAfterReviewSaveFailure()
            return
        }
        currentManualIndex = index
        if returningFromSkim {
            guard persistRetainedWindowSelection(.tagging) else { return }
            closeDocumentReview()
        }
        if returningFromNames {
            review?.reopened = true
            awaitingCollectionConfirmation = false
            let continuation = collectionConfirmationContinuation
            collectionConfirmationContinuation = nil
            continuation?.resume(returning: .reopenManual)
        }
    }

    func canSetManualTaggingCard(_ id: UUID, at index: Int) -> Bool {
        guard manualTagSegments.indices.contains(index), manualTagSegments[index].id == id else { return false }
        if awaitingFlaggedReview, windowBoundaryReview?.retainsTaggingReview == true,
           windowBoundaryReview?.history.isReplaying == true {
            guard returnToWindowSkim() else { return false }
        }
        return awaitingManualTagging
            || (awaitingCollectionConfirmation && manualTaggingReview?.history.isReplaying == true)
            || canReplayManualWindowCandidate()
    }

    private func resolvedManualCoverIndex(_ candidate: Int, for segmentIndex: Int,
                                          cardBySegment: [Int: Int]?) -> Int? {
        guard segmentIndex < segments.count, candidate >= 0, candidate < segmentIndex,
              !segments[segmentIndex].isBox, !segments[segmentIndex].isFolder,
              !segments[candidate].isBox, !segments[candidate].isFolder else { return nil }
        let coverCard = cardBySegment?[candidate] ?? manualTagSegments.firstIndex(where: { $0.segmentIndex == candidate })
        if let coverCard, manualTagSegments[coverCard].enclosureOfSegmentIndex != nil { return nil }
        return candidate
    }

    private func refreshManualCardDate(at index: Int, cardBySegment: [Int: Int]? = nil,
                                       allowRuleFallback: Bool = false) {
        guard manualTagSegments.indices.contains(index) else { return }
        let segment = manualTagSegments[index].segmentIndex
        var cover: GeneratedTags?
        var coverDatedByFolder = false
        if let c = manualTagSegments[index].enclosureOfSegmentIndex,
           resolvedManualCoverIndex(c, for: segment, cardBySegment: cardBySegment) == c,
           let coverIndex = cardBySegment?[c] ?? manualTagSegments.firstIndex(where: { $0.segmentIndex == c }),
           !manualTagSegments[coverIndex].dateTextUnreadable {
            cover = manualTagSegments[coverIndex].ownDateTags
            coverDatedByFolder = manualTagSegments[coverIndex].standingDating?.evidenceClass == .folder
        }
        if allowRuleFallback, manualTagSegments[index].dateInheritance == nil,
           let coverYear = cover?.year.flatMap({ Int($0) }), ArchiveDate(year: coverYear) != nil,
           manualTagSegments[index].dateComponents == TypedDateTags.Components(),
           !manualTagSegments[index].dateEdited, !manualTagSegments[index].dateTextUnreadable {
            // With no usable OCR, or when Finish arrives before prefetch, the cover is still evidence.
            // Check the text rule for an own year first and make no further request.
            let policy = DateRoute.policySetting(activeResolvedSettings?.values)
            var base = DateRoute.$datePolicy.withValue(policy) {
                DateRoute.$dayFirst.withValue(policy.dayFirst) {
                    DateRoute.decide(text: DateRoute.ownText(segments[segment]), near: [], traceRaw: nil,
                                     image: nil, imageNote: "not sent: no prefetched image reading")
                }
            }
            base.route = "OCR text and covering letter"
            var runsByFolder: [URL: [ContainerRun]] = [:]
            manualTagSegments[index].dateInheritance = .init(
                base: base, folder: confirmedFolderDate(for: segments[segment], runsByFolder: &runsByFolder))
            manualTagSegments[index].setDate(fromRoute: base)
        }
        manualTagSegments[index].refreshInheritedDate(from: cover, coverDatedByFolder: coverDatedByFolder)
    }
    /// UI: advance to the next manual-tag segment, or finish if on the last one.
    /// W37: refuses while the current card's Sent-with text is not a valid date (the sheet shows why),
    /// so an invalid value can never be carried to the write.
    func advanceManualSegment() {
        if currentManualIndex < manualTagSegments.count,
           !manualTagSegments[currentManualIndex].datesAreValid { return }
        if currentManualIndex < manualTagSegments.count - 1 {
            guard persistManualTaggingCursor(movingTo: currentManualIndex + 1) else { return }
            currentManualIndex += 1
            refreshManualCardDate(at: currentManualIndex)
        } else {
            finishManualTagging()
        }
    }
    /// UI: go back to the previous manual-tag segment.
    func previousManualSegment() {
        if currentManualIndex > 0 {
            guard persistManualTaggingCursor(movingTo: currentManualIndex - 1) else { return }
            currentManualIndex -= 1
            refreshManualCardDate(at: currentManualIndex)
        }
    }
    private func persistManualTaggingCursor(movingTo index: Int) -> Bool {
        let review = manualTaggingReview
        let reopenedCard = review?.reopened == true ? review?.pagePaths[index] : nil
        let cardIndices = manualTagSegments[currentManualIndex].datesAreValid ? [currentManualIndex] : []
        guard persistManualTaggingProgress(completed: false, cardIndices: cardIndices, reopenedCard: reopenedCard) else {
            stopAfterReviewSaveFailure()
            return false
        }
        return true
    }
    /// UI: finish manual tagging and resume the pipeline.
    func finishManualTagging() {
        awaitingManualTagging = false
        manualTaggingContinuation?.resume()
        manualTaggingContinuation = nil
    }
    /// Present the progressive manual segmentation + tagging window (the approach Manual, with tagging human or autoDate).
    /// The user reviews rotation + box/folder, walks the photos in order, marks where each document
    /// segment ends and tags it (the tagged pages then drop out of the viewer). On Finish, the
    /// identified segments are translated back into job classifications, corrected rotations are
    /// baked into the output PDFs, and each segment's tags are applied.
    @discardableResult
    func performManualSegmentAndTag(
        autoDate: Bool,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        outputDirectory: URL,
        preOCRed: Bool,
        files: [URL],
        runConfig: SessionProcessingConfig? = nil,
        reviewCollections: (@MainActor (CollectionNameReview) async -> CollectionReviewAction)? = nil
    ) async -> Bool {
        skippedTaggingSegmentCount = 0
        // S-300: Skip Tagging & Resume passes over Segment & Tag too; rebuild segments from OCR classifications
        // so the run proceeds straight to writing PDFs, and record the skipped count for completeRun (S-299).
        if let skipped = resumeSkips.consume(datesOnly: false) {
            rebuildSegments(files: files)
            skippedTaggingSegmentCount = segments.count
            statusMessage = skipped
            await materializeDeferredOutputs()
            guard !Task.isCancelled else { return false }
            applyBoxFolderLabelTagsUnconditionally(runConfig: runConfig)
            return true
        }
        // Capture params for on-demand LLM date fetching from the UI.
        manualSegAutoDate = autoDate && !resumeSkips.dropsDating(datesOnly: false)
        manualSegProvider = provider
        manualSegModel = model
        manualSegThinking = thinkingLevel
        manualSegApiKey = apiKey
        manualSegPreOCRed = preOCRed

        // Build the ordered image list (excluding already-removed files). Kind + rotation seed from
        // the OCR classifications; both are user-editable in the UI.
        let folderStarts = treeFolderStarts(in: files, excluding: removedSourceURLs)
        let spreadPairs = catalogueRun?.spreadPairs ?? []
        let facingPages = Set(spreadPairs.joined())
        let secondFacingPages = Set(spreadPairs.compactMap(\.last))
        var images: [ManualSegImage] = []
        for (i, url) in files.enumerated() {
            guard !removedSourceURLs.contains(url), i < jobs.count else { continue }
            let cls = jobs[i].result?.classification
            let kind: ManualPhotoKind = facingPages.contains(url) ? .document
                : cls == .boxLabel ? .box : (cls == .folderLabel ? .folder : .document)
            images.append(ManualSegImage(
                fileIndex: i,
                url: url,
                rotationDegrees: jobs[i].result?.rotationDegrees ?? 0,
                kind: kind,
                startsTreeFolder: folderStarts.contains(i),
                isSecondFacingPage: secondFacingPages.contains(url)
            ))
        }
        guard !images.isEmpty else { return true }

        let filePaths = images.map { $0.url.standardizedFileURL.path }
        let savedSeg = savedPostOCRProgress.manualSegmentAndTag?.filePaths == filePaths
            ? savedPostOCRProgress.manualSegmentAndTag : nil
        var restoredRemoved: Set<Int> = []
        var restoredConsumed: Set<Int> = []
        var restoredCompleted: [CompletedManualSegment] = []
        if let savedSeg {
            var indexByPath: [String: Int] = [:]
            for i in images.indices {
                let path = images[i].url.standardizedFileURL.path
                indexByPath[path] = i
                if let kind = savedSeg.kinds[path], !facingPages.contains(images[i].url) {
                    images[i].kind = kind == "box" ? .box : (kind == "folder" ? .folder : .document)
                }
                if let rot = savedSeg.rotations[path] {
                    images[i].rotationDegrees = rot
                }
            }
            for path in savedSeg.removedPaths {
                if let idx = indexByPath[path], !facingPages.contains(images[idx].url) { restoredRemoved.insert(idx) }
            }
            for entry in savedSeg.completedSegments {
                let indices = entry.pagePaths.compactMap { indexByPath[$0] }
                guard !indices.isEmpty, Self.manualSegKeepsFacingPagesTogether(indices, in: images) else { continue }
                var data = SegmentTagData()
                data.year = entry.year
                data.month = entry.month
                data.day = entry.day
                data.dateUncertain = entry.dateUncertain
                data.sentWith = entry.sentWith
                data.sentWithUncertain = entry.sentWithUncertain
                data.subjectTags = entry.subjectTags
                data.quality = entry.quality
                if let standing = entry.standingDating {
                    data.datingFill = DateRoute.CardFill(
                        decision: standing, fields: data.dateComponents, dateUncertain: data.dateUncertain
                    )
                }
                restoredCompleted.append(CompletedManualSegment(indices: indices, tags: data))
                restoredConsumed.formUnion(indices)
            }
        }

        manualSegImages = images
        manualSegConsumed = restoredConsumed
        manualSegRemoved = restoredRemoved
        manualSegCompleted = restoredCompleted
        manualSegRestoredTags = [:]
        manualSegCancelTagging()
        manualSegFocus = manualSegPendingStart ?? 0

        let names = reviewCollections.map { _ in
            CollectionNameReview(history: heldRotationReview?.history ?? ReviewUndoHistory())
        }
        segmentTagCollectionReview = names
        defer {
            if segmentTagCollectionReview === names { segmentTagCollectionReview = nil }
        }
        // An interrupted review that approved only one side must offer the intact pair again.
        var needsReview = savedSeg?.completed != true || (!spreadPairs.isEmpty && manualSegPendingStart != nil)
        while !Task.isCancelled {
            if needsReview {
                statusMessage = "Manual segmentation & tagging: \(images.count) image\(images.count == 1 ? "" : "s")."
                isProcessing = false
                awaitingManualSegTag = true
                await withCheckedContinuation { manualSegContinuation = $0 }
                guard !Task.isCancelled else { return false }
                isProcessing = true
            }
            guard let names, let reviewCollections else { break }
            switch await reviewCollections(names) {
            case .reopenManual:
                needsReview = true
                continue
            case .confirm:
                break
            default:
                return false
            }
            break
        }
        guard !Task.isCancelled else { return false }

        // (a) Removals: drop flagged photos from output, tagging, and segmentation.
        for idx in manualSegRemoved where idx < manualSegImages.count {
            let fileIndex = manualSegImages[idx].fileIndex
            guard fileIndex < jobs.count else { continue }
            let sourceURL = jobs[fileIndex].sourceURL
            if discardGeneratedOutput(for: sourceURL) {
                removedSourceURLs.insert(sourceURL)
                jobs[fileIndex].status = .removed
            }
        }

        // (b) Rotation: bake any corrected rotation into the output PDF by regenerating it. Skipped
        // for pre-OCRed input, where the "output" IS the user's original source PDF (regen would
        // overwrite it). Must run before merge (which deletes per-page PDFs) and before tag apply
        // (regen overwrites the PDF, which would clobber freshly-applied Finder tags).
        let outputSettings = lateRunOutputSettings(for: runConfig)
        if !preOCRed, let model = currentModel {
            // Each regeneration awaits (its layer reads the page with Vision, W42.int-s5), so the review's images
            // and the jobs may change meanwhile: walk a copy, and apply an image only while its job is the same job.
            let (images, removed, reviewed) = (manualSegImages, manualSegRemoved, jobs.map(\.id))
            for idx in images.indices where !removed.contains(idx) {
                let img = images[idx]
                let fileIndex = img.fileIndex
                guard fileIndex < jobs.count, jobs.count == reviewed.count, jobs[fileIndex].id == reviewed[fileIndex],
                      let existing = jobs[fileIndex].result,
                      img.rotationDegrees != existing.rotationDegrees else { continue }
                let updated = OCRResult(text: existing.text, classification: existing.classification,
                                        rotationDegrees: img.rotationDegrees,
                                        errorMessage: existing.errorMessage, errorCode: nil,
                                        enclosure: existing.enclosure,
                                        ocrClassification: .some(existing.ocrClassification), ocrEnclosure: .some(existing.ocrEnclosure),
                                        secondReader: existing.secondReader, pageReader: existing.pageReader, imported: existing.imported,
                                        readPoorly: existing.readPoorly,
                                        imageCorrectionApplied: existing.imageCorrectionApplied)
                jobs[fileIndex].result = updated
                // An output not written yet takes the new rotation when it is, and the journal keeps it for a resume
                // (W49.proc-unified-pipeline-2).
                journalHeldRotation(at: fileIndex)
                if let outputURL = outputURLMap[jobs[fileIndex].sourceURL], deferredOutputs[outputURL] == nil {
                    let imageURL = pdfToImageMap[img.url] ?? img.url
                    let source = jobs[fileIndex].sourceURL
                    do {
                        // W23.h5-fu — the regen re-decides whether the scan embedded; record the fresh
                        // verdict so a rotation fix clears (or raises) the placeholder warning.
                        // Off the main actor: the image page's searchable layer reads it with Vision (W42.int-s5).
                        let (fileName, gatewayName) = (source.lastPathComponent, currentGateway?.displayName)
                        let (agentName, agentModel) = (currentLocalAgent?.provenanceDisplayName, currentLocalAgent?.provenanceModelName)
                        let (imageMB, columns) = (outputSettings.pdfImageMB, outputSettings.textColumns)
                        let layerOptions = textLayerOptions
                        let identity = catalogueWriteIdentity(for: outputURL)
                        let linkNotes = linksPrintedNotes
                        let linkNavigation = linksPrintedNavigation
                        let deferNotes = (linkNotes || linkNavigation) && outputSettings.mergeDocuments
                        if deferNotes { try keepRegeneratedNoteLinkWork([outputURL]) }
                        let output = try await PDFGenerator.runWorker {
                            try PDFGenerator().generateOutput(
                                imageURL: imageURL, result: updated, model: model, outputURL: outputURL,
                                originalFileName: fileName,
                                gatewayDisplayName: gatewayName,
                                localAgentDisplayName: agentName,
                                localAgentModelName: agentModel,
                                pdfImageMB: imageMB,
                                textColumns: columns,
                                textLayer: layerOptions,
                                sourceFormat: OutputForm.format(ofExtension: source.pathExtension),
                                photographed: CompressedPage.isCameraPhoto(source),   // W42.stroke-weight-processor
                                catalogueIdentity: identity, linkPrintedNotes: linkNotes,
                                linkPrintedNavigation: linkNavigation, deferNoteLinks: deferNotes
                            )
                        }
                        guard !Task.isCancelled else { return false }
                        recordImagePage(output.imagePage, forSource: source)
                        recordTextLayer(output.layer, formFallback: output.formFallback, compression: output.compression,
                                    compressedNote: output.compressedNote, forSource: source)
                        recordRegeneratedNoteLinks(output.noteLinks, scan: output.noteScan, forSource: source,
                                                   output: outputURL, deferred: deferNotes)
                    } catch is CancellationError {
                        return false
                    } catch {
                        os_log(.error, "Manual-seg rotation PDF regen failed for %{public}@: %{public}@",
                               source.lastPathComponent, error.localizedDescription)
                    }
                }
            }
        }

        // (c) Write classifications from the user's kinds + completed-segment membership.
        var startArrayIndices = Set<Int>()
        for seg in manualSegCompleted { if let first = seg.indices.first { startArrayIndices.insert(first) } }
        for idx in manualSegImages.indices where !manualSegRemoved.contains(idx) {
            let img = manualSegImages[idx]
            let fileIndex = img.fileIndex
            guard fileIndex < jobs.count else { continue }
            let newCls: DocumentClassification
            switch img.kind {
            case .box: newCls = .boxLabel
            case .folder: newCls = .folderLabel
            case .document: newCls = startArrayIndices.contains(idx) ? .documentStart : .documentContinuation
            }
            jobs[fileIndex].classification = newCls
            if let r = jobs[fileIndex].result {
                jobs[fileIndex].result = OCRResult(text: r.text, classification: newCls,
                                                   rotationDegrees: r.rotationDegrees,
                                                   errorMessage: r.errorMessage, errorCode: nil,
                                                   secondReader: r.secondReader, pageReader: r.pageReader, imported: r.imported,
                                                   readPoorly: r.readPoorly,
                                                   imageCorrectionApplied: r.imageCorrectionApplied)
            }
        }

        // The window settled each page's rotation and class: write the outputs held back for it, once, before
        // the tags below go onto them (W49.proc-unified-pipeline-2).
        await materializeDeferredOutputs()
        guard !Task.isCancelled else { return false }

        // (d) Rebuild segments from the corrected classifications; apply box/folder tokens.
        rebuildSegments(files: files)
        applyBoxFolderLabelTagsUnconditionally(runConfig: runConfig)

        // (e) Apply the saved tags only to the ordered pages they were reviewed for.
        var tagsByPages: [[URL]: SegmentTagData] = [:]
        for seg in manualSegCompleted {
            tagsByPages[seg.indices.map { manualSegImages[$0].url }] = seg.tags
        }

        for seg in segments where !seg.isBox && !seg.isFolder {
            let manualData = tagsByPages[seg.pdfURLs]
            let data = manualData ?? SegmentTagData()
            var gtags = GeneratedTags()
            TypedDateTags.write(data.dateComponents, to: &gtags)
            gtags.dateUncertain = data.dateUncertain
            gtags.subjectTags = data.subjectTags
            gtags.quality = data.quality
            // W37: this mode's boundaries are drawn by the owner, so no segmenter relation exists to
            // propose; only an explicitly typed (valid) Sent-with date is written.
            EnclosureDates.resolveManual(entry: data.sentWith, uncertain: data.sentWithUncertain,
                                         cover: nil, into: &gtags)
            // Only an actually completed manual card supersedes the phone input. A defensively
            // defaulted segment has no human quality decision and keeps the imported rating.
            if manualData != nil { recordManualQualityIntent(data.quality, for: seg.pdfURLs) }
            // W46.date-route-other-paths: the route's evidence, while the card still holds the date it filled.
            let dating = data.standingDating
            rememberCatalogueFields(gtags, segment: seg, dateIsUserSet: dating == nil,
                                    subjectsAreUserSet: manualData != nil, dating: dating)

            for sourceURL in seg.pdfURLs {
                appliedGeneratedTags[sourceURL] = gtags
                enclosureDateReviews[sourceURL] = .init(inheritance: nil, decision: dating,
                                                        manual: .init(sentWith: data.sentWith,
                                                                      uncertain: data.sentWithUncertain,
                                                                      rejectedCover: true))
                if let outputPDF = outputURLMap[sourceURL] {
                    // Manual segment tagging is a real-tagging mode; follow the run's mode.
                    tagOutput(gtags, at: outputPDF, source: sourceURL, stampUnread: outputSettings.stampUnread)
                }
                if let jobIndex = jobs.firstIndex(where: { $0.sourceURL == sourceURL }) {
                    jobs[jobIndex].appliedTags = gtags.allTags
                }
            }
        }
        return true
    }
    /// First array index that is an un-consumed, un-removed document — the start of the pending segment.
    var manualSegPendingStart: Int? {
        manualSegImages.indices.first {
            manualSegImages[$0].kind == .document && !manualSegConsumed.contains($0) && !manualSegRemoved.contains($0)
        }
    }
    /// The last index of the contiguous document run beginning at `start`. A label, consumed image
    /// or change of tree folder ends the run, even when the first page of the new folder was removed.
    func manualSegRunEnd(from start: Int) -> Int {
        var end = start
        var k = start
        while k < manualSegImages.count {
            if k > start, manualSegImages[k].startsTreeFolder { break }
            if manualSegConsumed.contains(k) { break }
            if manualSegImages[k].kind != .document { break }
            if !manualSegRemoved.contains(k) { end = k }
            k += 1
        }
        return end
    }
    private static func manualSegEndsBetweenFacingPages(after index: Int, in images: [ManualSegImage]) -> Bool {
        images.indices.contains(index + 1) && images[index + 1].isSecondFacingPage
    }

    private static func manualSegKeepsFacingPagesTogether(_ indices: [Int], in images: [ManualSegImage]) -> Bool {
        let pages = Set(indices)
        return indices.allSatisfy { index in
            images.indices.contains(index)
                && (!images[index].isSecondFacingPage || pages.contains(index - 1))
                && (!manualSegEndsBetweenFacingPages(after: index, in: images) || pages.contains(index + 1))
        }
    }

    /// The last index shown in the pending segment. Selecting the first side includes its mate.
    var manualSegPendingEnd: Int? {
        guard let start = manualSegPendingStart else { return nil }
        let runEnd = manualSegRunEnd(from: start)
        let end = min(max(manualSegFocus, start), runEnd)
        return end < runEnd && Self.manualSegEndsBetweenFacingPages(after: end, in: manualSegImages) ? end + 1 : end
    }
    /// The array-index range currently highlighted as the pending segment (nil while none).
    var manualSegPendingRange: ClosedRange<Int>? {
        guard let s = manualSegPendingStart, let e = manualSegPendingEnd, s <= e else { return nil }
        return s...e
    }
    /// Number of document photos still awaiting tagging.
    var manualSegRemainingDocCount: Int {
        manualSegImages.indices.filter {
            manualSegImages[$0].kind == .document && !manualSegConsumed.contains($0) && !manualSegRemoved.contains($0)
        }.count
    }
    /// Move the viewer focus to the next/previous non-consumed photo.
    func manualSegAdvanceFocus(_ delta: Int) {
        guard !manualSegImages.isEmpty, delta != 0 else { return }
        var i = manualSegFocus + delta
        while i >= 0 && i < manualSegImages.count {
            if !manualSegConsumed.contains(i) { manualSegFocus = i; return }
            i += delta
        }
    }
    private var canReviseSegmentAndTag: Bool {
        awaitingManualSegTag || (awaitingCollectionConfirmation && segmentTagCollectionReview?.history.isReplaying == true)
    }

    /// Set the focused photo's kind (Box / Folder / Document). No-op on consumed photos.
    @discardableResult
    func manualSegSetKind(_ kind: ManualPhotoKind, at idx: Int) -> Bool {
        guard canReviseSegmentAndTag, manualSegTaggingRange == nil, manualSegImages.indices.contains(idx),
              !manualSegConsumed.contains(idx), kind != manualSegImages[idx].kind,
              kind == .document || !facingPageURLs.contains(manualSegImages[idx].url) else { return false }
        let previous = manualSegImages[idx].kind
        manualSegImages[idx].kind = kind
        guard persistManualSegmentAndTagProgress(completed: false, segments: manualSegCompleted) else {
            manualSegImages[idx].kind = previous
            stopAfterReviewSaveFailure()
            return false
        }
        manualSegFocus = idx
        reopenSegmentAndTagFromCollection()
        return true
    }
    /// Set whether the focused photo is flagged for removal (file ops applied at Finish).
    @discardableResult
    func manualSegSetRemoved(_ removed: Bool, at idx: Int) -> Bool {
        guard canReviseSegmentAndTag, manualSegTaggingRange == nil, manualSegImages.indices.contains(idx),
              !manualSegConsumed.contains(idx), manualSegRemoved.contains(idx) != removed,
              !removed || !facingPageURLs.contains(manualSegImages[idx].url) else { return false }
        let previous = manualSegRemoved
        if removed { manualSegRemoved.insert(idx) } else { manualSegRemoved.remove(idx) }
        guard persistManualSegmentAndTagProgress(completed: false, segments: manualSegCompleted) else {
            manualSegRemoved = previous
            stopAfterReviewSaveFailure()
            return false
        }
        manualSegFocus = idx
        reopenSegmentAndTagFromCollection()
        return true
    }
    /// The exact document pages (a removed photo can be between two included pages).
    func manualSegDocumentPages(in range: ClosedRange<Int>) -> [Int] {
        range.filter { manualSegImages[$0].kind == .document && !manualSegRemoved.contains($0) }
    }
    /// Open the tag card for the current pending segment, seeding the phone date (Live Capture).
    func manualSegEndAndTag() {
        guard awaitingManualSegTag, manualSegTaggingRange == nil, let range = manualSegPendingRange else { return }
        manualSegDraftID = UUID()
        if let restored = manualSegRestoredTags[manualSegDocumentPages(in: range)] {
            manualSegDraftTags = restored
            manualSegDraftIsRestored = true
        } else {
            var seed = SegmentTagData()
            let firstFileIndex = manualSegImages[range.lowerBound].fileIndex
            if let y = phoneYearTag(at: firstFileIndex) { seed.year = y }
            if let mo = phoneMonthTag(at: firstFileIndex) { seed.month = mo }
            if let date = captureHistoricalDate(at: firstFileIndex) { seed.ownDate = date }
            seed.quality = phoneQuality(at: firstFileIndex)
            manualSegDraftTags = seed
        }
        manualSegTaggingRange = range
    }
    /// A recorded card edit can re-enter an unconsumed segment only with its original ordered pages.
    func manualSegReopenDraft(for pages: [Int]) -> Bool {
        guard awaitingManualSegTag, let first = pages.first, let last = pages.last,
              manualSegPendingStart == first, last <= manualSegRunEnd(from: first),
              Self.manualSegKeepsFacingPagesTogether(pages, in: manualSegImages),
              manualSegDocumentPages(in: first...last) == pages else { return false }
        if let current = manualSegTaggingRange, manualSegDocumentPages(in: current) == pages { return true }
        manualSegCancelTagging()
        manualSegFocus = last
        manualSegEndAndTag()
        return manualSegTaggingRange != nil
    }

    func rememberReplayedManualSegDraft() {
        guard let range = manualSegTaggingRange else { return }
        let pages = manualSegDocumentPages(in: range)
        if manualSegRestoredTags[pages] != nil { manualSegRestoredTags[pages] = manualSegDraftTags }
    }

    /// Dismiss the tag card without committing (back to browsing to adjust the segment end).
    func manualSegCancelTagging() {
        manualSegTaggingRange = nil
        manualSegDraftTags = SegmentTagData()
        manualSegDraftID = nil
        manualSegDraftIsRestored = false
        manualSegDateSuggestion = nil
        manualSegDateFetching = false
    }
    /// Commit the pending segment with the drafted tags — its document pages are consumed (drop out).
    func manualSegCommitPendingSegment() -> CompletedManualSegment? {
        guard let range = manualSegTaggingRange else { return nil }
        // W37: never commit an invalid Sent-with value, nor (W40.processor-date-field) a typed date that cannot be
        // read (the card shows the error and disables Save).
        let indices = manualSegDocumentPages(in: range)
        guard manualSegDraftTags.datesAreValid, !indices.isEmpty else { return nil }
        let segment = CompletedManualSegment(indices: indices, tags: manualSegDraftTags)
        return manualSegSetSegmentSaved(segment, saved: true) ? segment : nil
    }
    /// Undo makes the saved pages available again. Redo consumes precisely those pages with the same tags.
    @discardableResult
    func manualSegSetSegmentSaved(_ segment: CompletedManualSegment, saved: Bool) -> Bool {
        guard canReviseSegmentAndTag, let lastPage = segment.indices.last else { return false }
        let updated: [CompletedManualSegment]
        if saved {
            guard manualSegConsumed.isDisjoint(with: segment.indices),
                  Self.manualSegKeepsFacingPagesTogether(segment.indices, in: manualSegImages) else { return false }
            updated = manualSegCompleted + [segment]
        } else {
            guard manualSegCompleted.last?.id == segment.id else { return false }
            updated = Array(manualSegCompleted.dropLast())
        }
        guard persistManualSegmentAndTagProgress(completed: false, segments: updated) else {
            stopAfterReviewSaveFailure()
            return false
        }
        manualSegCancelTagging()
        manualSegCompleted = updated
        if saved {
            manualSegConsumed.formUnion(segment.indices)
            manualSegRestoredTags[segment.indices] = nil
            manualSegFocus = manualSegPendingStart
                ?? manualSegImages.indices.first(where: { !manualSegConsumed.contains($0) })
                ?? lastPage
        } else {
            manualSegConsumed.subtract(segment.indices)
            manualSegRestoredTags[segment.indices] = segment.tags
            manualSegFocus = lastPage
        }
        reopenSegmentAndTagFromCollection()
        return true
    }
    func confirmManualSegTag() {
        guard awaitingManualSegTag, manualSegCanFinish else { return }
        guard persistManualSegmentAndTagProgress(completed: true, segments: manualSegCompleted) else {
            stopAfterReviewSaveFailure()
            return
        }
        awaitingManualSegTag = false
        manualSegRestoredTags = [:]
        manualSegContinuation?.resume()
        manualSegContinuation = nil
    }
    /// UI (autoDate with the approach Manual): fetch the LLM date for the pending segment's pages and fill any
    /// empty date fields in the draft. Idempotent — skips if a date is present or a fetch is in flight.
    func fetchManualSegDate(forIndices indices: [Int]) async {
        await StageMetrics.$current.withValue(runMetrics) {
            await fetchProfiledManualDate(forIndices: indices)
        }
    }

    private func fetchProfiledManualDate(forIndices indices: [Int]) async {
        guard manualSegAutoDate, !manualSegDraftIsRestored, let model = manualSegModel else { return }
        guard manualSegDraftTags.year.isEmpty, !manualSegDateFetching else { return }
        let draftID = manualSegDraftID

        var urls: [URL] = []
        var texts: [String] = []
        var pages: [(url: URL, rotation: Int)] = []
        let localImage = activeRunConfig?.dateLocalImage == true
        for i in indices where manualSegImages.indices.contains(i) && manualSegImages[i].kind == .document
            && !manualSegRemoved.contains(i) {
            let url = manualSegImages[i].url
            urls.append(url)
            texts.append(jobs.first { $0.sourceURL == url }?.result?.text ?? "")
            pages.append((url, manualSegImages[i].rotationDegrees))
        }
        guard !urls.isEmpty else { return }

        // W46.date-route-other-paths: the dating route on the card's pages (its own text and first page images, the
        // rotation the user set) and already confirmed earlier documents in the same folder.
        let segment = DocumentSegment(pdfURLs: urls, texts: texts)
        let near = priorManualDatingDocuments(before: indices.min())
        var decision: DateRoute.Decision? = nil
        if localImage || !segment.combinedText.isEmpty || !near.isEmpty {
            let imageEveryDocument = activeResolvedSettings?.values[SettingsKey.dateImageEveryDocument.rawValue]?
                .value.bool ?? false
            let datePolicy = DateRoute.policySetting(activeResolvedSettings?.values)
            let dayFirst = datePolicy.dayFirst
            let input = DateRoute.Input(text: DateRoute.ownText(segment), near: near,
                                        pages: Array(pages.prefix(DateRoute.imagePages)))
            let key = Self.autoDatePrefetchKey(
                localImage: localImage, provider: manualSegProvider, model: model,
                dayFirst: dayFirst, imageEveryDocument: imageEveryDocument, input: input, datePolicy: datePolicy
            )
            if let cached = savedPostOCRProgress.autoDatePrefetches?[key] {
                decision = cached
            } else {
                manualSegDateFetching = true
                StageMetrics.current?.transition(to: "datingCard")
                defer { StageMetrics.current?.endIfCurrent("datingCard") }
                if localImage {
                    decision = await DateRoute.runLocal(input, dayFirst: dayFirst, policy: datePolicy)
                } else {
                    let backend = DateRoute.Backend(provider: manualSegProvider, model: model, apiKey: manualSegApiKey,
                                                    gateway: currentGateway, localAgent: currentLocalAgent)
                    // The card starts this in a SwiftUI task, outside the suspended Process Files task.
                    let denyDataCollection = OpenRouterDataPolicy.deny(activeResolvedSettings?.values)
                    if let paidRequestScope {
                        decision = await paidRequestScope.run(denyDataCollection: denyDataCollection) {
                            await DateRoute.run(input, backend: backend, imageEveryDocument: imageEveryDocument,
                                                dayFirst: dayFirst, policy: datePolicy)
                        }
                    } else {
                        decision = await OpenRouterDataPolicy.$denyDataCollection.withValue(denyDataCollection) {
                            await DateRoute.run(input, backend: backend, imageEveryDocument: imageEveryDocument,
                                                dayFirst: dayFirst, policy: datePolicy)
                        }
                    }
                }
                guard !Task.isCancelled, draftID == manualSegDraftID else { return }
                manualSegDateFetching = false
                if let fetched = decision,
                   (localImage ? fetched.imageNote != DateRoute.imageFailed
                               : Self.answeredForResume(names: nil, dating: fetched, fields: nil)) {
                    persistAutoDatePrefetch(fetched, key: key, sources: urls)
                }
            }
            // W47.ct-folder-date-live: then the folder run's confirmed date, step 3b, as Process Files takes it.
            var runsByFolder: [URL: [ContainerRun]] = [:]
            if let folder = confirmedFolderDate(for: segment, runsByFolder: &runsByFolder) {
                decision?.inherit(fromFolder: folder)
            }
        }

        guard !Task.isCancelled, draftID == manualSegDraftID else { return }
        manualSegDateSuggestion = .some(decision)
        applyManualSegDateSuggestion()
    }

    /// A suggestion can arrive while the date is being edited. Keep it independent of the user’s
    /// change so undo can restore the suggestion after its request has finished.
    func applyManualSegDateSuggestion() {
        // W40.processor-date-field: the date is one typed field, so the reply fills it only while nothing has been
        // typed there — never a month or day beside a year the user typed meanwhile.
        guard manualSegDraftTags.dateComponents == TypedDateTags.Components(),
              !manualSegDraftTags.dateEdited, !manualSegDraftTags.dateTextUnreadable,
              let decision = manualSegDateSuggestion else { return }
        if let decision {
            manualSegDraftTags.setDate(fromRoute: decision)
        } else {
            manualSegDraftTags.dateUncertain = true
        }
    }
    /// Earlier document boundaries already confirmed in the manual view, in source order.
    private func priorManualDatingDocuments(before index: Int?) -> [DateRoute.Neighbour] {
        guard let index, manualSegImages.indices.contains(index) else { return [] }
        let sourceFolder = manualSegImages[index].url.deletingLastPathComponent()
        let folderStart = (0...index).reversed().first { i in
            let image = manualSegImages[i]
            return image.startsTreeFolder || image.kind != .document || image.url.deletingLastPathComponent() != sourceFolder
        } ?? 0
        let prior = manualSegCompleted.filter {
            guard let first = $0.indices.first, let last = $0.indices.last else { return false }
            return first >= folderStart && last < index
                && manualSegImages[first].url.deletingLastPathComponent() == sourceFolder
        }.sorted { $0.indices[0] > $1.indices[0] }
        return prior.prefix(DateRoute.nearCount).enumerated().map { offset, document in
            let images = document.indices.sorted().prefix(DateRoute.nearPages).map { manualSegImages[$0] }
            let text = images.map { image in
                jobs.indices.contains(image.fileIndex) ? (jobs[image.fileIndex].result?.text ?? "") : ""
            }.joined(separator: "\n\n")
            let distance = offset + 1
            return DateRoute.Neighbour(label: "P\(distance)", dist: distance, text: text,
                                       file: images.first?.url.lastPathComponent)
        }
    }

    /// W47.ct-folder-date: the confirmed date of the folder run `segment` falls in, from the container file of its folder
    /// (`ContainerFolderDate.confirmed`; each folder's file read once through `runsByFolder`, never written). Only for a
    /// file tagged where it already is (the pre-OCRed route, output = source), whose name the runs were set on: a new
    /// output written into a folder with runs would sort into another batch's run, and collection organisation renames
    /// and moves it. Process Files and both manual tagging modes (W47.ct-folder-date-live) take it the same way.
    func confirmedFolderDate(for segment: DocumentSegment,
                             runsByFolder: inout [URL: [ContainerRun]]) -> ContainerFolderDate? {
        guard let first = segment.pdfURLs.first, let output = outputURLMap[first],
              output.standardizedFileURL == first.standardizedFileURL else { return nil }
        let folder = output.deletingLastPathComponent().standardizedFileURL
        let runs = runsByFolder[folder] ?? ContainerFileStore.load(directory: folder).document?.runs ?? []
        runsByFolder[folder] = runs
        return ContainerFolderDate.confirmed(at: output.lastPathComponent, in: runs,
                                             policy: DateRoute.policySetting(activeResolvedSettings?.values))
    }
    func performTaggingPhase(
        provider: LLMProvider,
        model: LLMModel,
        apiKey: String,
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil,
        frozenAnswersOnly: Bool = false,
        reuseAnswersOnly: Bool = false,
        datesOnly: Bool = false,
        preserveExistingTags: Bool = false
    ) async {
        let metrics = StageMetrics.current
        metrics?.transition(to: datesOnly ? "dating" : "tagging")
        defer { metrics?.transition(to: nil) }
        let dropsDating = resumeSkips.dropsDating(datesOnly: datesOnly)   // Skip Dating & Resume on a tagging pass
        let originalDatingEnabled = (runConfig ?? activeRunConfig)?.datingEnabled ?? taggingMode.legacyDatingEnabled
        let originalLocalDating = (runConfig ?? activeRunConfig)?.dateLocalImage == true
        let datingEnabled = !dropsDating && originalDatingEnabled
        let localDating = !dropsDating && originalLocalDating
        let preservesInputDates = preserveExistingTags || (activeRunHistory?.preOCRedInput == true && !datingEnabled)
        let generator = TagGenerator()
        let snapshot = segments
        let total = snapshot.count
        let staged = automaticReview?.buffersEffects == true ? automaticReview : nil
        let previouslySkipped = staged?.skippedTaggingKeys ?? []
        staged?.currentTaggingKeys = []
        staged?.skippedTaggingKeys = nil
        taggingCallFailures = []   // W49.proc-fix-s042: this pass re-tags every segment
        if !datesOnly { skippedTaggingSegmentCount = 0 }
        guard total > 0 else { return }
        // W50.beta2-proc-r5-progress-and-skip-stage: Skip on the interrupted run's card passes this stage over.
        if let skipped = resumeSkips.consume(datesOnly: datesOnly) {
            if !datesOnly { skippedTaggingSegmentCount = total }
            statusMessage = skipped
            return
        }
        if !frozenAnswersOnly && !reuseAnswersOnly {
            skippableStageName = datesOnly ? "Dating" : "Tagging"
        }
        skipActiveStageRequested = false
        stageProgress = .init(datesOnly ? .datingDocuments : .taggingDocuments, completed: 0, total: total)
        defer {
            skippableStageName = nil
            skipActiveStageRequested = false
            stageProgress = nil
        }
        // Capture immutable inputs for the concurrent tasks.
        let vocabulary = tagVocabulary
        let gateway = currentGateway
        let localAgent = currentLocalAgent
        let maxConcurrent = min(6, total)
        let wantsNameAndFieldReads = !datesOnly && catalogueRun != nil && activeRunHistory?.preOCRedInput != true
        // W46.ent-feature: what the names policy reads that is known before a tagging reply gives its `format`.
        let entityBase: [EntityRunPolicy.Inputs] = snapshot.map {
            entityInputs(for: $0, runConfig: runConfig, provider: provider, model: model, gateway: gateway,
                         localAgent: localAgent)
        }
        // W46.ent-feature-owner-calls: where the page text is Apple Vision's, the catalogue omits the tagging call's sender.
        let senderWithheld = entityBase.map(EntityRunPolicy.withholdsTaggingSender)
        // The new finder works on this run's generated output, including PDFs rebuilt from new OCR. Skip it on
        // an in-place input PDF whose existing text layer could be ABBYY.
        let localNameEligible = snapshot.indices.map { i in
            let segment = snapshot[i]
            guard activeRunHistory?.preOCRedInput != true, wantsNameAndFieldReads,
                  entityBase[i].lowConfidenceNames, !segment.isBox, !segment.isFolder,
                  let source = segment.pdfURLs.first, let output = outputURLMap[source] else { return false }
            let hasGeneratedOutput = FileManager.default.fileExists(atPath: output.path)
                || deferredOutputs[output]?.request.source == source
            return !OutputFileSafety.isSameFile(output, source) && hasGeneratedOutput
        }

        // W46.date-route: each document's own text, neighbours and first page images, gathered here; nil for a label,
        // a document with no text, and one whose phone date (Live Capture) wins anyway, so no dating call is made.
        let datingBackend = DateRoute.Backend(provider: provider, model: model, apiKey: apiKey, gateway: gateway,
                                              localAgent: localAgent)
        let imageEveryDocument = activeResolvedSettings?.values[SettingsKey.dateImageEveryDocument.rawValue]?
            .value.bool ?? false
        let datePolicy = DateRoute.policySetting(activeResolvedSettings?.values)
        let dayFirst = datePolicy.dayFirst
        let jobBySource = Dictionary(jobs.indices.map { (jobs[$0].sourceURL, $0) }, uniquingKeysWith: { first, _ in first })
        let datingInputs: [DateRoute.Input?] = snapshot.indices.map { i in
            guard datingEnabled else { return nil }
            if preservesInputDates, let source = snapshot[i].pdfURLs.first, let output = outputURLMap[source],
               let prior = try? MacOSTagger.readTags(from: output),
               DocumentTags.parse(raw: prior, labelNumber: nil).ownDate != nil { return nil }
            return datingInput(for: i, in: snapshot, jobBySource: jobBySource, localImage: localDating)
        }
        // W47.ct-folder-date: the confirmed date of the folder run each dated segment falls in.
        var runsByFolder: [URL: [ContainerRun]] = [:]
        let folderDates: [ContainerFolderDate?] = (0..<total).map { i in
            datingInputs[i] == nil ? nil : confirmedFolderDate(for: snapshot[i], runsByFolder: &runsByFolder)
        }
        let itemFieldRoute = ItemFieldPolicy.route(gateway: gateway, localAgent: localAgent,
                                                   readsCatalogueFacts: wantsNameAndFieldReads,
                                                   macEnabled: runConfig?.macItemFields ?? true)
        let itemFieldInputs = snapshot.map { segment in
            itemFieldRoute.flatMap { route in
                itemFieldInput(for: segment, jobBySource: jobBySource, useConvertedImage: route.isMac)
            }
        }
        // W49.proc-metadata-unified-apply: the one metadata call reads each document's pages, its neighbours and (on the
        // measured route) its page images; nil for a label or a document with no text, which make no call.
        let unified = !datesOnly && UnifiedMetadata.applies(gateway: gateway)
        let unifiedInputs: [UnifiedMetadata.Input?] = (0..<total).map { i in
            let seg = snapshot[i]
            guard unified, !seg.isBox, !seg.isFolder, !seg.combinedText.isEmpty, !seg.pdfURLs.isEmpty else { return nil }
            let near = datingInputs[i]?.near
                ?? DateRoute.neighbours(of: i, in: snapshot) { $0.pdfURLs.first?.lastPathComponent }
            let pages = seg.pdfURLs.map { url in
                (url: url, rotation: jobBySource[url].flatMap { jobs[$0].result?.rotationDegrees } ?? 0)
            }
            return UnifiedMetadata.Input(texts: seg.texts, near: near, pages: pages)
        }
        // The Mac item-field cost note (benchmark figures) stays in Settings' help, never on the run's status line.

        // Precompute neighbor context per segment on the main actor, so the concurrent tasks capture
        // only immutable, Sendable inputs.
        let nearbyBySeg: [[DocumentSegment]] = (0..<total).map { i in
            Array(snapshot[max(0, i - 3)..<i] + snapshot[min(i + 1, total)..<min(i + 4, total)])
        }
        // Subjects the Mac operator entered during Live Capture (per segment). Non-empty → apply
        // directly and skip the LLM tag call for that segment.
        let macSubjectsBySeg: [[String]] = snapshot.map { seg in
            guard let firstURL = seg.pdfURLs.first,
                  let fileIdx = jobs.firstIndex(where: { $0.sourceURL == firstURL }),
                  fileIdx < preGroupedSubjects.count else { return [] }
            return preGroupedSubjects[fileIdx]
        }
        // W49.proc-unified-pipeline-1: a resumed run reuses the answers its manifest kept for an unchanged segment
        // (`taggingProgressKey`), and keeps each new one as it lands.
        func makeProgressKey(for i: Int, datingInput: DateRoute.Input?, withDating: Bool) -> String {
            var context = nearbyBySeg[i].map(\.combinedText) + (datingInput?.near.map(\.text) ?? [])
            if automaticReview?.buffersEffects == true {
                // These answers can be reused after changing the grouping. The dating route also reads neighbor
                // labels and the item-field route reads the individual page texts, not just their joined string.
                context += ["review-inputs"] + snapshot[i].texts
                context += datingInput?.near.map { "\($0.label):\($0.dist):\($0.file ?? ""):\($0.text)" } ?? []
                context += snapshot[i].pdfURLs.map {
                    let rotation = jobBySource[$0].flatMap { jobs[$0].result?.rotationDegrees } ?? 0
                    return "\($0.standardizedFileURL.path):\(rotation)"
                }
            }
            if unifiedInputs[i] != nil { context.append(UnifiedMetadata.progressMark) }
            if datesOnly { context.append("dates-only") }
            if !withDating { context.append("dating-off") }
            return Self.taggingProgressKey(segment: snapshot[i], context: context, provider: provider, model: model)
        }
        let progressKeys: [String] = (0..<total).map { i in
            makeProgressKey(for: i, datingInput: datingInputs[i], withDating: datingEnabled)
        }
        // S-301: Skip Dating & Resume keeps the already-bought tagging answers from the original (dated) pass
        // by also checking the original dated key and stripping dates from any reused answer.
        let datedProgressKeys: [String]? = (dropsDating && originalDatingEnabled) ? (0..<total).map { i in
            let originalInput: DateRoute.Input?
            if preserveExistingTags, let source = snapshot[i].pdfURLs.first, let output = outputURLMap[source],
               let prior = try? MacOSTagger.readTags(from: output),
               DocumentTags.parse(raw: prior, labelNumber: nil).ownDate != nil {
                originalInput = nil
            } else {
                originalInput = datingInput(for: i, in: snapshot, jobBySource: jobBySource, localImage: originalLocalDating)
            }
            return makeProgressKey(for: i, datingInput: originalInput, withDating: true)
        } : nil
        let keys = Set(progressKeys)
        let frozenSkipped = staged?.choices.frozenSkippedTaggingKeys ?? []
        if let frozen = staged?.choices.frozenTagAttempts {
            let answeredKeys = Set(frozen.keys)
            guard answeredKeys.isDisjoint(with: frozenSkipped), answeredKeys.union(frozenSkipped) == keys else {
                stopAfterFrozenReviewMismatch()
                return
            }
        }
        staged?.currentTaggingKeys = keys
        let attempts = progressKeys.map { staged?.tagAttempts[$0] }
        let saved = savedTaggingProgress
        let reused: [SavedSegmentTags?] = snapshot.indices.map { i in
            if let exact = saved[progressKeys[i]] { return exact }
            if let datedKey = datedProgressKeys?[i], let prior = saved[datedKey] {
                return prior.withoutDates()
            }
            return nil
        }
        let indices = snapshot.indices.filter { i in
            !frozenSkipped.contains(progressKeys[i])
                && (!reuseAnswersOnly || (!previouslySkipped.contains(progressKeys[i])
                    && (attempts[i] != nil || reused[i] != nil)))
        }
        // Older frozen journals can replay their successful answers without a second request.
        guard !frozenAnswersOnly || indices.allSatisfy({ attempts[$0] != nil || reused[$0] != nil }) else {
            stopAfterFrozenReviewMismatch()
            return
        }

        // W37.dual-date — an enclosure's `Sent With` date is its covering letter's FINAL own date, which
        // only exists once that cover's result has been applied. Results arrive out of order, so an
        // enclosure's write is deferred until the pool drains, then applied from `finalTagsBySeg`.
        var finalTagsBySeg: [Int: GeneratedTags] = [:]
        var deferredEnclosures: [(index: Int, response: SavedSegmentTags)] = []

        // One segment: its tags, then its date (W46.date-route), then its names when the policy runs the feature on it
        // (the reply's `format` says whether it is correspondence). Mac-tagged segments skip every call.
        // Then its item fields, on the assigned gateway or Mac route. W49.proc-metadata-unified-apply: off this Mac's
        // models, one call answers the tags and the date (and, on the measured route, the names and item fields).
        // Finish the run backend's tag/date/name requests before switching to the Mac's field specialists.
        // A resume or frozen review must never start new calls for an existing answer.
        let batchFields = itemFieldRoute?.isMac == true
        let work: @Sendable (Int) async -> (Int, SavedSegmentTags) = { i in
            if !datesOnly && !macSubjectsBySeg[i].isEmpty && !datingEnabled {
                // The operator's subjects bypass subject inference.

                return (i, SavedSegmentTags(tags: GeneratedTags(subjectTags: macSubjectsBySeg[i]), entities: nil,
                                            dating: nil, fields: nil))
            }
            if let attempt = attempts[i] {
                if let failure = attempt.failure {
                    await MainActor.run {
                        self.recordTaggingCallFailure(failure, segment: snapshot[i],
                                                      usedTextFallback: attempt.usedTextFallback == true)
                    }
                }
                return (i, attempt.response)
            }
            if let kept = reused[i] { return (i, kept) }   // already bought
            if datesOnly || !macSubjectsBySeg[i].isEmpty {
                var dating: DateRoute.Decision?
                if let input = datingInputs[i], !Task.isCancelled {
                    if localDating {
                        dating = await DateRoute.runLocal(input, dayFirst: dayFirst, policy: datePolicy)
                    } else {
                        dating = await DateRoute.run(input, backend: datingBackend, imageEveryDocument: imageEveryDocument,
                                                     dayFirst: dayFirst, policy: datePolicy)
                    }
                }
                let tags = GeneratedTags(subjectTags: datesOnly ? [] : macSubjectsBySeg[i])
                return (i, SavedSegmentTags(tags: tags, entities: nil, dating: dating, fields: nil))
            }
            if let uin = unifiedInputs[i] {
                return (i, await self.unifiedSegment(
                    uin, segment: snapshot[i], backend: datingBackend, vocabulary: vocabulary, dayFirst: dayFirst,
                    datingInput: datingInputs[i], datingEnabled: datingEnabled, imageEveryDocument: imageEveryDocument, datePolicy: datePolicy,
                    itemFieldRoute: itemFieldInputs[i] == nil || batchFields ? nil : itemFieldRoute,
                    names: entityBase[i], readsNames: wantsNameAndFieldReads, localNameEligible: localNameEligible[i]))
            }
            let (tags, failure) = await generator.generateTagsReporting(
                for: snapshot[i], nearbySegments: nearbyBySeg[i],
                provider: provider, model: model, thinkingLevel: nil,
                apiKey: apiKey, vocabulary: vocabulary, gatewayConfig: gateway, localAgent: localAgent,
                dayFirst: dayFirst, datingEnabled: datingEnabled
            )
            if let failure { await MainActor.run { self.recordTaggingCallFailure(failure, segment: snapshot[i]) } }
            var dating: DateRoute.Decision? = nil
            if let input = datingInputs[i], !Task.isCancelled {
                dating = await DateRoute.run(input, backend: datingBackend, imageEveryDocument: imageEveryDocument,
                                             dayFirst: dayFirst, policy: datePolicy)
            }
            var fields: ItemFieldResult? = nil
            if !batchFields, let input = itemFieldInputs[i], let itemFieldRoute, !tags.ocrFailed, !Task.isCancelled {
                fields = await ItemFieldExtractor.extract(input, via: itemFieldRoute)
            }
            var inputs = entityBase[i]
            inputs.format = tags.format
            guard wantsNameAndFieldReads, !Task.isCancelled, case .run(let run) = EntityRunPolicy.decide(inputs),
                  !run.usesLocalFinder || (localNameEligible[i]
                      && !snapshot[i].combinedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
                return (i, SavedSegmentTags(tags: tags, entities: nil, dating: dating, fields: fields))
            }
            let names = await EntityExtractor.extract(text: snapshot[i].combinedText, decision: run,
                                                      provider: provider, model: model, apiKey: apiKey,
                                                      gatewayConfig: gateway)
            return (i, SavedSegmentTags(tags: tags, entities: names, dating: dating, fields: fields))
        }

        var completed = 0
        var acceptedKeys: Set<String> = []
        func accept(_ i: Int, _ response: SavedSegmentTags) async {
            let (rawTags, names, dating, fields) = (response.tags, response.entities, response.dating, response.fields)
            let issue = taggingCallFailures.first { $0.source == snapshot[i].pdfURLs.first }
            staged?.tagAttempts[progressKeys[i]] = AutomaticTaggingAttempt(
                response: response, failure: issue?.reason, usedTextFallback: issue?.usedTextFallback)
            acceptedKeys.insert(progressKeys[i])
            // Kept only when every call answered, so a resume asks a failed one again (the names, item-field
            // and dating calls report a failure as a value); a Mac-tagged segment made no call.
            if reused[i] == nil, attempts[i] == nil, !rawTags.ocrFailed,
               macSubjectsBySeg[i].isEmpty || datingInputs[i] != nil,
               issue == nil,
               Self.answeredForResume(names: names, dating: dating, fields: fields, localDating: localDating,
                                      requiresMacPair: batchFields && itemFieldInputs[i] != nil && macSubjectsBySeg[i].isEmpty) {
                persistTaggingProgress(response, key: progressKeys[i], sources: snapshot[i].pdfURLs)
            }
            // W49.proc-metadata-unified-apply: a document the one call proposes was sent with the one before it
            // waits too; whether that relation holds is settled in folder order once every reply is in.
            if Self.validCoverIndex(of: i, in: snapshot) != nil || response.enclosure?.proposesSentWithPrevious == true {
                deferredEnclosures.append((i, response))
            } else {
                finalTagsBySeg[i] = await applyGeneratedTags(rawTags, toSegmentAt: i, in: snapshot,
                                                       outputDirectory: outputDirectory,
                                                       runConfig: runConfig, entities: names,
                                                       dating: dating, folderDate: folderDates[i],
                                                       itemFields: fields,
                                                       taggingSenderWithheld: senderWithheld[i], datesOnly: datesOnly,
                                                       preserveExistingTags: preservesInputDates)
            }
            guard !Task.isCancelled else { return }
            completed += 1
            progress = 0.7 + (Double(completed) / Double(total)) * 0.3
            stageProgress = .init(datesOnly ? .datingDocuments : .taggingDocuments, completed: completed, total: total)
            statusMessage = stageProgress?.label ?? ""
        }

        var answersAwaitingFields: [Int: SavedSegmentTags] = [:]
        var pendingFields: [(Int, ItemFieldExtractor.Input)] = []
        func receive(_ i: Int, _ answer: SavedSegmentTags) async {
            if batchFields, reused[i] == nil, attempts[i] == nil, macSubjectsBySeg[i].isEmpty,
               !answer.tags.ocrFailed, let input = itemFieldInputs[i] {
                answersAwaitingFields[i] = answer
                pendingFields.append((i, input))
            } else {
                await accept(i, answer)
            }
        }

        let localTaggingBackend = localAgent == nil && !localDating && gateway?.isLocalModel == true
        let localDatesOnly = datesOnly && localDating
        if localTaggingBackend || localDatesOnly {
            let worker = localDatesOnly ? ManagedOCRModel.qwen3VL8B.model : gateway?.managedWorkerModel
            await LocalModelSupervisor.serving.withInstalledStage(worker) {
                for i in indices {
                    guard !Task.isCancelled, !skipActiveStageRequested else { break }
                    let (_, answer) = await work(i)
                    guard !Task.isCancelled, !skipActiveStageRequested else { break }
                    await receive(i, answer)
                }
            }
        } else {
            // Independent network calls still overlap.
            await withTaskGroup(of: (Int, SavedSegmentTags).self) { group in
                var remaining = indices.dropFirst(maxConcurrent).makeIterator()
                for i in indices.prefix(maxConcurrent) {
                    group.addTask { await work(i) }
                }
                for await (i, response) in group {
                    if Task.isCancelled { break }
                    if skipActiveStageRequested { group.cancelAll(); break }
                    await receive(i, response)
                    if !Task.isCancelled, !skipActiveStageRequested, let next = remaining.next() {
                        group.addTask { await work(next) }
                    }
                }
            }
        }
        // The image and text passes retain only bounded text and parsed replies. Complete answers
        // still enter the existing journal as they land, including on a resumed run.
        await ItemFieldExtractor.macBatch(pendingFields.sorted { $0.0 < $1.0 },
                                          shouldContinue: { !skipActiveStageRequested }) { i, fields in
            guard let response = answersAwaitingFields.removeValue(forKey: i) else { return }
            await accept(i, SavedSegmentTags(tags: response.tags, entities: response.entities,
                dating: response.dating, fields: fields, enclosure: response.enclosure))
        }
        // Same cancellation contract as the pool: a cancelled run writes nothing further.
        guard !Task.isCancelled else { return }
        if skipActiveStageRequested || reuseAnswersOnly || !frozenSkipped.isEmpty {
            // Freeze the answers actually applied to this candidate and explicitly journal the omitted inputs.
            staged?.skippedTaggingKeys = keys.subtracting(acceptedKeys)
            if !datesOnly {
                skippedTaggingSegmentCount = snapshot.indices.filter { !acceptedKeys.contains(progressKeys[$0]) }.count
            }
        }
        var related = snapshot
        for (i, response) in deferredEnclosures.sorted(by: { $0.index < $1.index }) {
            guard !Task.isCancelled else { return }
            if response.enclosure?.proposesSentWithPrevious == true { proposeEnclosure(at: i, in: &related) }
            let (raw, names, dating, fields) = (response.tags, response.entities, response.dating, response.fields)
            // A cover that was never applied (absent from `finalTagsBySeg`) yields NO sent-with date —
            // never a neighbour's.
            let cover = Self.validCoverIndex(of: i, in: related).flatMap { finalTagsBySeg[$0] }
            finalTagsBySeg[i] = await applyGeneratedTags(raw, toSegmentAt: i, in: related,
                                                   outputDirectory: outputDirectory,
                                                   runConfig: runConfig, coverTags: cover ?? GeneratedTags(),
                                                   entities: names, dating: dating, folderDate: folderDates[i],
                                                   itemFields: fields, taggingSenderWithheld: senderWithheld[i], datesOnly: datesOnly,
                                                   preserveExistingTags: preservesInputDates)
        }
    }
    /// W49.proc-metadata-unified-apply — the one metadata call proposed that segment `i` was sent with the one before
    /// it, in words the texts hold (closing W37.dual-date's reader limit: the proposal no longer needs the OCR prompt's
    /// `[enclosure]` marker). It becomes a relation as that marker does in `DocumentSegmenter.segment`: only on a
    /// document start with no relation of its own, after a document (never a box or folder label) in the same folder,
    /// chained to the one covering letter, and never where a judgement on the page's relation already stands: the OCR's
    /// own marker (kept or dropped by review), a cover the owner named or left blank in review (owner call 33), a dropped
    /// relation's offered covers, a manual Sent with, or a removed page before it (as `currentSegments` drops a marker
    /// across one). The page's result carries it as its model marker (`OCRResult.proposingEnclosure`), so a later
    /// segmentation of the run, and its review, keep it; the owner can clear it there as any proposal. A later
    /// enclosure that named this document its cover is re-pointed to the one covering letter, as the segmenter chains.
    func proposeEnclosure(at i: Int, in related: inout [DocumentSegment]) {
        guard i > 0, i < related.count, related[i].enclosureOf == nil, related[i].coverCandidates.isEmpty,
              !related[i].isBox, !related[i].isFolder, !related[i - 1].isBox, !related[i - 1].isFolder,
              let first = related[i].pdfURLs.first, let before = related[i - 1].pdfURLs.first,
              first.deletingLastPathComponent() == before.deletingLastPathComponent(),
              effectiveEnclosureCovers[first.path] == nil, enclosureDateReviews[first]?.manual == nil,
              let job = jobs.firstIndex(where: { $0.sourceURL == first }),
              job == 0 || !removedSourceURLs.contains(jobs[job - 1].sourceURL),
              let result = jobs[job].result, result.classification == .documentStart,
              result.enclosure != true, result.ocrEnclosure != true else { return }
        let proposed = result.proposingEnclosure()
        guard proposed.enclosure == true else { return }
        let cover = related[i - 1].enclosureOf ?? (i - 1)
        jobs[job].result = proposed
        for k in i..<related.count where k == i || related[k].enclosureOf == i {
            related[k].enclosureOf = cover
            if k < segments.count, segments[k].pdfURLs == related[k].pdfURLs { segments[k].enclosureOf = cover }
        }
    }
    /// W49.proc-metadata-unified-apply — one document through the one metadata call (`UnifiedMetadata.settle`); a
    /// failed call is reported as a failed tagging call was, and a Mac item-field route (a Local Agent run) still makes
    /// its own calls.
    nonisolated func unifiedSegment(_ input: UnifiedMetadata.Input, segment: DocumentSegment, backend: DateRoute.Backend,
                                    vocabulary: [String], dayFirst: Bool, datingInput: DateRoute.Input?, datingEnabled: Bool = true,
                                    imageEveryDocument: Bool, datePolicy: ArchiveDatePolicy, itemFieldRoute: ItemFieldPolicy.Route?,
                                    names base: EntityRunPolicy.Inputs,
                                    readsNames: Bool, localNameEligible: Bool) async -> SavedSegmentTags {
        var gatewayFields = false
        if case .gateway = itemFieldRoute { gatewayFields = true }
        let (saved, failure, usedTextFallback) = await UnifiedMetadata.settle(
            input, combinedText: segment.combinedText, backend: backend, vocabulary: vocabulary, dayFirst: dayFirst,
            datingInput: datingInput, imageEveryDocument: imageEveryDocument, datePolicy: datePolicy,
            datingEnabled: datingEnabled,
            gatewayItemFields: gatewayFields,
            names: readsNames ? base : nil, localNameEligible: localNameEligible)
        if let failure {
            await MainActor.run {
                self.recordTaggingCallFailure(failure, segment: segment, usedTextFallback: usedTextFallback)
            }
        }
        return saved
    }
    /// W49.proc-unified-pipeline-1 — whether a segment's names, dating and item-field results are answers worth keeping
    /// for a resume: none is a failed call (the dating route reads a failed trace call as an unparsed reply, and a failed
    /// image pass by its note).
    nonisolated static func answeredForResume(names: EntityResult?, dating: DateRoute.Decision?,
                                              fields: ItemFieldResult?, localDating: Bool = false,
                                              requiresMacPair: Bool = false) -> Bool {
        // A partially parsed pair can still contribute fields to this review. Only
        // a full pair should suppress a retry on an interrupted managed run.
        if requiresMacPair {
            guard case .mac(.some, .some) = fields?.outcome else { return false }
        }
        if case .failed = names?.outcome { return false }
        if case .failed = fields?.outcome { return false }
        if let dating, dating.imageNote == DateRoute.imageFailed || (!localDating && !dating.trace.parsed) { return false }
        return true
    }
    /// W49.proc-fix-s042 — one failed tagging call, named by the document's first input page.
    func recordTaggingCallFailure(_ reason: String, segment: DocumentSegment, usedTextFallback: Bool = false) {
        guard !Task.isCancelled, let source = segment.pdfURLs.first,
              !taggingCallFailures.contains(where: { $0.source == source }) else { return }
        taggingCallFailures.append((source, reason, usedTextFallback))
        os_log(.error, "Tagging call failed for %{public}@: %{public}@", source.lastPathComponent, reason)
    }
    /// W46.date-route — what segment `i`'s dating route reads, or nil when no dating call is made: a box or folder
    /// label (an input to folder inheritance, never dated as a document), a document with no text unless the local
    /// image pass is on, or one whose phone date wins anyway. Neighbours are named by their first page's source file,
    /// so the evidence still identifies the source when output PDFs are merged.
    func datingInput(for i: Int, in snapshot: [DocumentSegment], jobBySource: [URL: Int],
                     localImage: Bool = false) -> DateRoute.Input? {
        let seg = snapshot[i]
        guard !seg.isBox, !seg.isFolder, localImage || !seg.combinedText.isEmpty,
              let first = seg.pdfURLs.first else { return nil }
        if let fileIdx = jobBySource[first], phoneYearTag(at: fileIdx) != nil || captureHistoricalDate(at: fileIdx) != nil {
            return nil
        }
        let near: [DateRoute.Neighbour]
        if localImage {
            let folder = first.deletingLastPathComponent()
            let earlier = snapshot[..<i].reversed().prefix(DateRoute.nearCount).prefix {
                !$0.isBox && !$0.isFolder && $0.pdfURLs.first?.deletingLastPathComponent() == folder
            }
            let context = Array(earlier.reversed()) + [seg]
            near = DateRoute.neighbours(of: context.count - 1, in: context) { $0.pdfURLs.first?.lastPathComponent }
        } else {
            near = DateRoute.neighbours(of: i, in: snapshot) { $0.pdfURLs.first?.lastPathComponent }
        }
        let pages = seg.pdfURLs.prefix(DateRoute.imagePages).map { url in
            (url: url, rotation: jobBySource[url].flatMap { jobs[$0].result?.rotationDegrees } ?? 0)
        }
        return DateRoute.Input(text: DateRoute.ownText(seg), near: near, pages: Array(pages))
    }
    /// W47.item-fields-build — what the item-field call reads for one segment: every page's text and source image with
    /// the run's rotation correction, or nil for a label or a document with no text (no call is made).
    func itemFieldInput(for seg: DocumentSegment, jobBySource: [URL: Int],
                        useConvertedImage: Bool) -> ItemFieldExtractor.Input? {
        guard !seg.isBox, !seg.isFolder, !seg.combinedText.isEmpty, !seg.pdfURLs.isEmpty else { return nil }
        let pages = seg.pdfURLs.map { url in
            let image = useConvertedImage ? pdfToImageMap[url] ?? url : url
            return (url: image, rotation: jobBySource[url].flatMap { jobs[$0].result?.rotationDegrees } ?? 0)
        }
        return ItemFieldExtractor.Input(texts: seg.texts, pages: pages)
    }
    /// W46.ent-feature — the names policy's inputs for one segment, before the tagging reply gives its `format`
    /// (`EntityRunPolicy.inputs`, which Live Capture reads too).
    func entityInputs(for segment: DocumentSegment, runConfig: SessionProcessingConfig?, provider: LLMProvider,
                      model: LLMModel, gateway: GatewayConfig?, localAgent: LocalAgentConfig?) -> EntityRunPolicy.Inputs {
        let results = segment.pdfURLs.map { url in jobs.first(where: { $0.sourceURL == url })?.result }
        return EntityRunPolicy.inputs(results: results, runProvider: runConfig?.provider.rawValue,
                                      settings: activeResolvedSettings?.values ?? [:], provider: provider, model: model,
                                      gateway: gateway, localAgent: localAgent)
    }
    /// W37 + W49.proc-manual-repoint-relation: resolve the effective covering segment index for `i` in `snapshot`,
    /// honoring any manual sheet override (`rejectedCover` or `chosenCoverSource`) while validating the target
    /// is still an earlier non-label document segment in `snapshot`.
    func effectiveCoverIndex(of i: Int, in snapshot: [DocumentSegment]) -> Int? {
        guard i < snapshot.count, !snapshot[i].isBox, !snapshot[i].isFolder else { return nil }
        if let first = snapshot[i].pdfURLs.first, let manual = enclosureDateReviews[first]?.manual {
            if manual.rejectedCover { return nil }
            if let chosen = manual.chosenCoverSource {
                guard let c = snapshot.firstIndex(where: { $0.pdfURLs.first == chosen }),
                      c < i, !snapshot[c].isBox, !snapshot[c].isFolder else { return nil }
                return c
            }
        }
        return Self.validCoverIndex(of: i, in: snapshot)
    }

    /// W37 — the covering segment's index when `snapshot[i]` carries a usable enclosure relation: the
    /// cover precedes it, is in range, and is a document (never a box/folder label). `nil` otherwise.
    nonisolated static func validCoverIndex(of i: Int, in snapshot: [DocumentSegment]) -> Int? {
        guard i < snapshot.count, let c = snapshot[i].enclosureOf, c >= 0, c < i,
              !snapshot[i].isBox, !snapshot[i].isFolder,
              !snapshot[c].isBox, !snapshot[c].isFolder else { return nil }
        return c
    }
    /// Apply generated tags to one segment's output PDFs, layering the Live Capture phone date on top
    /// and keeping the document catalogue fields. Runs on the main actor.
    /// W37: `coverTags` non-nil marks an enclosure — its `Sent With` date is taken from the cover's own
    /// (final) date; the cover itself is never touched here. Returns the tags actually applied.
    @discardableResult
    private func applyGeneratedTags(_ rawTags: GeneratedTags, toSegmentAt i: Int, in snapshot: [DocumentSegment],
                                    outputDirectory: URL,
                                    runConfig: SessionProcessingConfig?,
                                    coverTags: GeneratedTags? = nil, entities: EntityResult? = nil,
                                    dating: DateRoute.Decision? = nil, folderDate: ContainerFolderDate? = nil,
                                    itemFields: ItemFieldResult? = nil,
                                    taggingSenderWithheld: Bool = false, datesOnly: Bool = false,
                                    preserveExistingTags: Bool = false) async -> GeneratedTags {
        guard !Task.isCancelled, i < snapshot.count else { return rawTags }
        let segment = snapshot[i]
        if datesOnly && (segment.isBox || segment.isFolder) { return rawTags }
        var prior: DocumentTags?
        if preserveExistingTags, let source = segment.pdfURLs.first, let output = outputURLMap[source],
           let current = try? MacOSTagger.readTags(from: output) {
            prior = DocumentTags.parse(raw: current, labelNumber: nil)
        }
        var tags = rawTags
        let inputDate = prior?.ownDate
        let inheritance = (inputDate == nil ? dating : nil).map { DateRoute.Inheritance(base: $0, folder: folderDate) }
        let coverIndex = Self.validCoverIndex(of: i, in: snapshot)
        let coverSource = coverIndex.flatMap { snapshot[$0].pdfURLs.first }
        let cover = coverIndex.flatMap { _ in coverTags.map { (tags: $0, file: coverSource?.lastPathComponent) } }
        let coverDatedByFolder = coverSource.flatMap { enclosureDateReviews[$0]?.decision?.evidenceClass } == .folder
        let dating = inheritance?.resolve(cover: cover, coverDatedByFolder: coverDatedByFolder)
        dating?.apply(to: &tags)
        if let inputDate {
            TypedDateTags.write(TypedDateTags.components(inputDate), to: &tags)
            tags.dateUncertain = prior?.dateUncertain == true
        }
        var phoneMonth: String?
        var phoneYear: String?
        var captureDate: ArchiveDate?
        if let firstURL = segment.pdfURLs.first,
           let fileIdx = jobs.firstIndex(where: { $0.sourceURL == firstURL }) {
            phoneYear = phoneYearTag(at: fileIdx)
            if let phoneYear {
                tags.historicalDate = nil
                tags.year = phoneYear
                tags.dateUncertain = false
            }
            phoneMonth = phoneMonthTag(at: fileIdx)
            if let phoneMonth, tags.historicalDate == nil, tags.year?.hasSuffix("s") != true { tags.month = phoneMonth }
            captureDate = captureHistoricalDate(at: fileIdx)
            if let captureDate {
                TypedDateTags.write(TypedDateTags.components(captureDate), to: &tags)
                tags.dateUncertain = false
            }
        }
        let review = captureDate == nil && phoneYear == nil && !tags.ocrFailed ? inheritance.map {
            EnclosureDateReview(inheritance: $0, decision: dating, phoneMonth: phoneMonth)
        } : nil
        // W37: the tagger never proposes a sent-with date; only a relation does.
        tags.sentWith = nil
        tags.sentWithUncertain = false
        if let coverTags, coverIndex != nil {
            EnclosureDates.applySentWith(fromCover: coverTags, to: &tags)
        }
        if let prior, let sentWith = prior.sentWith {
            tags.sentWith = sentWith
            tags.sentWithUncertain = prior.sentWithUncertain
        }
        rememberCatalogueFields(EntityRunPolicy.catalogueTags(tags, withholdingSender: taggingSenderWithheld),
                                segment: segment, dateIsUserSet: inputDate != nil || captureDate != nil || phoneYear != nil || phoneMonth != nil,
                                dating: dating, itemFields: itemFields, entities: entities)
        for sourceURL in segment.pdfURLs {
            appliedGeneratedTags[sourceURL] = tags
            enclosureDateReviews[sourceURL] = review
            var tokens = tags.allTags
            if automaticReview?.buffersEffects != true, let outputPDF = outputURLMap[sourceURL] {
                if datesOnly && preserveExistingTags {
                    if inputDate == nil && !tokens.isEmpty {
                        let wrote = Self.writeOutputTags(tokens, to: outputPDF, stampUnread: false, addingDateSuggestion: true)
                        recordTagWrite(succeeded: wrote, forSource: sourceURL)
                    }
                    if let observed = try? MacOSTagger.readTags(from: outputPDF) { tokens = observed }
                } else if !datesOnly || !tokens.isEmpty {
                    tagOutput(tokens, at: outputPDF, source: sourceURL,
                              stampUnread: lateRunOutputSettings(for: runConfig).stampUnread)
                }
            }
            if let jobIndex = jobs.firstIndex(where: { $0.sourceURL == sourceURL }) {
                jobs[jobIndex].appliedTags = tokens
            }
        }
        return tags
    }
    /// W40.fix-processor-review-classification-stale — bring one output's `Classification:` header line to the job's
    /// current class. Every page is rendered with the reader's proposal; the per-page review, the box/folder
    /// confirmation, the final review's edit sheet, Segment & Tag and the window stage change the class afterwards.
    /// Through `OutputFileSafety.replaceGeneratedOutput`, which keeps the file's Finder tags and label. An output it
    /// cannot safely rewrite (such as a pre-OCRed source or an ambiguous match in a merge) is left as it is and logged.
    @discardableResult
    func writeClassificationHeader(forJobAt index: Int, runConfig: SessionProcessingConfig?) -> PDFGenerator.DateEvidenceRewrite {
        guard let work = classificationHeaderWork(forJobAt: index), hasUniqueSourceName(in: work) else {
            return .skipped("no generated output or the source name is shared in the merge")
        }
        return Self.rewriteClassificationHeader(work, textColumns: Self.pdfGenerationSettings(for: runConfig).textColumns)
    }

    /// Prepare the reviewed header off the actor, then publish it and apply the classification together.
    func updateReviewedClassification(at index: Int, to classification: DocumentClassification,
                                      runConfig: SessionProcessingConfig?) async {
        guard !Task.isCancelled, jobs.indices.contains(index) else { return }
        let jobID = jobs[index].id
        if let current = classificationHeaderWork(forJobAt: index), hasUniqueSourceName(in: current),
           !OutputFileSafety.isSameFile(current.outputPDF, current.source),
           let original = try? Data(contentsOf: current.outputPDF) {
            let columns = Self.pdfGenerationSettings(for: runConfig).textColumns
            let proposed = ClassificationHeaderWork(outputPDF: current.outputPDF, source: current.source,
                                                    classification: classification.displayName, text: current.text)
            let outcome = await PDFGenerator.runWorker {
                PDFGenerator().classificationRewrite(of: original, sourceName: proposed.source.lastPathComponent,
                                                      classification: proposed.classification, body: proposed.text,
                                                      textColumns: columns)
            }
            guard !Task.isCancelled, jobs.indices.contains(index), jobs[index].id == jobID,
                  classificationHeaderWork(forJobAt: index) == current, hasUniqueSourceName(in: current),
                  (try? Data(contentsOf: current.outputPDF)) == original else { return }
            _ = Self.applyReviewHeaderRewrite(outcome, to: proposed, original: original, field: "Classification")
        }
        updateClassification(at: index, to: classification, runConfig: runConfig, rewriteHeader: false)
    }

    /// Every output's `Classification:` line brought to its job's class, once the reviews are done and before merge
    /// folds the pages into documents (`writeClassificationHeader`). The files are read off the main actor.
    func writeClassificationHeaders(runConfig: SessionProcessingConfig?) async {
        let work = jobs.indices.compactMap { classificationHeaderWork(forJobAt: $0) }
        guard !work.isEmpty else { return }
        let columns = Self.pdfGenerationSettings(for: runConfig).textColumns
        stageProgress = .init(.writingPDFs)
        defer { stageProgress = nil }
        await PDFGenerator.runWorker {
            for w in work {
                guard !Task.isCancelled else { return }
                _ = Self.rewriteClassificationHeader(w, textColumns: columns)
            }
        }
    }

    /// What one job's header rewrite needs, taken on the main actor; nil when it has no output of its own text.
    private func classificationHeaderWork(forJobAt index: Int) -> ClassificationHeaderWork? {
        guard jobs.indices.contains(index), jobs[index].status != .removed,
              let result = jobs[index].result, result.text?.isEmpty == false else { return nil }
        let source = jobs[index].sourceURL
        // An output not written yet is written with the job's class (W49.proc-unified-pipeline-2): nothing to rewrite.
        guard let outputPDF = outputURLMap[source], !reOCRSourceURLs.contains(source),
              deferredOutputs[outputPDF] == nil else { return nil }
        return ClassificationHeaderWork(outputPDF: outputPDF, source: source,
                                        classification: result.classification?.displayName, text: PDFGenerator.textPageBody(result))
    }

    /// Even if one page's header is unreadable, a second source with the same displayed name makes
    /// selecting a page by that name unsafe.
    private func hasUniqueSourceName(in work: ClassificationHeaderWork) -> Bool {
        func nameKey(_ source: URL) -> String {
            PDFGenerator.squashed(PDFGenerator.headerFileName(source.lastPathComponent))
        }
        let selectedName = nameKey(work.source)
        return !outputURLMap.contains { source, output in
            source != work.source && output == work.outputPDF && nameKey(source) == selectedName
        }
    }

    struct ClassificationHeaderWork: Sendable, Equatable {
        let outputPDF: URL, source: URL, classification: String?, text: String
    }

    nonisolated static func rewriteClassificationHeader(_ w: ClassificationHeaderWork,
                                                        textColumns: Int) -> PDFGenerator.DateEvidenceRewrite {
        // Most pages keep their proposal: settle that from the text page alone, unread bytes.
        if let doc = PDFDocument(url: w.outputPDF), doc.pageCount == 2, PDFPageRole.roles(of: doc) == [.image, .text],
           let page = doc.page(at: 1), let header = PDFHeaderParser.parse(page).header,
           header.classification == w.classification {
            return .unchanged
        }
        guard !OutputFileSafety.isSameFile(w.outputPDF, w.source), let data = try? Data(contentsOf: w.outputPDF) else {
            return .skipped("not a readable generated output")
        }
        let outcome = PDFGenerator().classificationRewrite(of: data, sourceName: w.source.lastPathComponent,
                                                           classification: w.classification, body: w.text,
                                                           textColumns: textColumns)
        guard !Task.isCancelled else { return .skipped("the run stopped") }
        return applyReviewHeaderRewrite(outcome, to: w, original: data, field: "Classification")
    }

    private nonisolated static func applyReviewHeaderRewrite(_ outcome: PDFGenerator.DateEvidenceRewrite,
                                                             to w: ClassificationHeaderWork, original: Data,
                                                             field: String) -> PDFGenerator.DateEvidenceRewrite {
        switch outcome {
        case .rewrite(let new):
            do {
                try OutputFileSafety.replaceGeneratedOutput(w.outputPDF, for: w.source, with: new, replacing: original)
            } catch {
                os_log(.error, "%{public}@ not written to %{public}@: %{public}@",
                       field, w.outputPDF.lastPathComponent, String(describing: error))
                return .skipped(String(describing: error))
            }
        case .skipped(let why):
            os_log(.info, "%{public}@ left as it was in %{public}@: %{public}@", field, w.outputPDF.lastPathComponent, why)
        case .unchanged:
            break
        }
        return outcome
    }

    /// Once collection names are settled, re-read held evidence with the chosen collection's date settings.
    /// Do this on the working outputs, before their tags are copied to exports or merged PDFs.
    func applyChosenCollectionDateOrder(runConfig: SessionProcessingConfig) {
        guard let run = catalogueRun, run.files == nil else { return }
        let settings = activeResolvedSettings?.values
        let rootPolicy = DateRoute.policySetting(settings)
        let outside = outputURLMapOutsideTrees
        var policies: [URL: ArchiveDatePolicy] = [:]
        for collection in collectionsOutsideTrees {
            guard let folder = try? CollectionSegmenter.filingDirectory(named: collection.collectionName, in: run.outputRoot),
                  case let .document(document) = CollectionSettingsFile.read(in: folder) else { continue }
            let policy = DateRoute.policySetting(settings, overriding: document.collection)
            guard policy != rootPolicy else { continue }
            for source in collection.fileURLs {
                if let output = outside[source], run.contains(output) { policies[source] = policy }
            }
        }
        guard !policies.isEmpty else { return }
        reconcileDatesAfterReview(runConfig: runConfig, collectionPolicies: policies)
    }

    private func redatedForCollection(_ segment: DocumentSegment, policies: [URL: ArchiveDatePolicy]) -> DateRoute.Decision? {
        guard !segment.isBox, !segment.isFolder, let first = segment.pdfURLs.first,
              let policy = policies[first], let review = enclosureDateReviews[first], let before = review.decision
        else { return nil }
        // Context-derived dates are reapplied by their inheritance rules, not as standalone document dates.
        guard before.evidenceClass != .folder, before.evidenceClass != .inherited else { return nil }
        let origin = catalogueDocumentFields[first]?.documentDate?.origin
        guard origin == "model" || (origin == nil && review.manual == nil && before.evidenceClass == .none
                                    && review.phoneMonth == nil) else { return nil }
        let rootPolicy = DateRoute.policySetting(activeResolvedSettings?.values)
        let after = DateRoute.redated(before, text: DateRoute.ownText(segment), from: rootPolicy, to: policy)
        guard after.dateTags.allTags != before.dateTags.allTags else { return nil }
        return after
    }

    /// Reapply dates against the current segmentation and any chosen collection orders, using the readings already held.
    /// A former enclosure returns to its standalone date. A typed date or a checked date from the page still stands.
    func reconcileDatesAfterReview(runConfig: SessionProcessingConfig?, collectionPolicies: [URL: ArchiveDatePolicy]? = nil) {
        let outputSettings = lateRunOutputSettings(for: runConfig)
        // Copied Sent With tags belong to the source metadata, independent of this run's grouping.
        guard outputSettings.taggingMode != .copySource,
              jobs.contains(where: { !$0.appliedTags.isEmpty }),
              collectionPolicies != nil || jobs.contains(where: { job in
                  job.result?.enclosure == true || job.appliedTags.contains(where: Self.isSentWithToken)
                      || enclosureDateReviews[job.sourceURL]?.decision?.evidenceClass == .inherited
              }) else { return }
        let segs = collectionPolicies == nil ? currentSegments(files: jobs.map(\.sourceURL)) : segments
        let jobIndexBySource = Dictionary(jobs.indices.map { (jobs[$0].sourceURL, $0) },
                                          uniquingKeysWith: { first, _ in first })

        var redatedCovers = Set<URL>()
        for (i, seg) in segs.enumerated() {
            let coverSource = effectiveCoverIndex(of: i, in: segs).flatMap { c -> URL? in
                guard let source = segs[c].pdfURLs.first, let job = jobIndexBySource[source],
                      !jobs[job].appliedTags.isEmpty else { return nil }
                return source
            }
            let redated = collectionPolicies.flatMap { redatedForCollection(seg, policies: $0) }
            if collectionPolicies != nil, redated == nil, coverSource.map(redatedCovers.contains) != true { continue }
            let coverTags = coverSource.flatMap { appliedGeneratedTags[$0] }
            let coverDatedByFolder = coverSource.flatMap { enclosureDateReviews[$0]?.decision?.evidenceClass } == .folder
            for source in seg.pdfURLs {
                guard let j = jobIndexBySource[source], !jobs[j].appliedTags.isEmpty,
                      let outputURL = outputURLMap[source],
                      collectionPolicies == nil || catalogueRun?.contains(outputURL) == true,
                      !OutputFileSafety.isFiledCatalogue(at: outputURL) else { continue }
                var review = enclosureDateReviews[source]
                let coverName = coverSource?.lastPathComponent
                let cover = coverName == nil ? nil : coverTags
                var tags = appliedGeneratedTags[source] ?? GeneratedTags()
                if let manual = review?.manual {
                    EnclosureDates.resolveManual(entry: manual.sentWith, uncertain: manual.uncertain,
                                                 cover: cover, into: &tags)
                } else {
                    EnclosureDates.applySentWith(fromCover: cover, to: &tags)
                }

                let current = jobs[j].appliedTags
                var updated = current
                var dateChange: DateRoute.Decision?
                if let review, let before = review.decision {
                    let after = redated ?? review.inheritance?.resolve(cover: cover.map { (tags: $0, file: coverName) },
                                                                       coverDatedByFolder: coverDatedByFolder)
                    if let after, after != before,
                       redated != nil || before.evidenceClass == .inherited || after.evidenceClass == .inherited {
                        var date = after.dateTags
                        if let month = review.phoneMonth, date.historicalDate == nil,
                           date.year?.hasSuffix("s") != true { date.month = month }
                        let previous = GeneratedTags(year: tags.year, month: tags.month, day: tags.day,
                                                     dateUncertain: tags.dateUncertain, historicalDate: tags.historicalDate).allTags
                        let structure = Self.structureTag(for: Self.taggedClassification(of: jobs[j]))
                        let start = structure != nil && current.first == structure ? 1 : 0
                        if current.dropFirst(start).prefix(previous.count).elementsEqual(previous) {
                            updated.replaceSubrange(start..<(start + previous.count), with: date.allTags)
                            (tags.year, tags.month, tags.day, tags.dateUncertain) =
                                (date.year, date.month, date.day, date.dateUncertain)
                            tags.historicalDate = date.historicalDate
                            dateChange = after
                        }
                    }
                }

                updated = Self.replacingSentWithTokens(in: updated, with: Self.sentWithTokens(for: tags))
                if updated != current {
                    let wroteTags = tagOutput(updated, at: outputURL, source: source,
                                              stampUnread: outputSettings.stampUnread)
                    // The catalogue still holds the settled date when a Finder tag write raises a warning.
                    guard wroteTags || collectionPolicies != nil else { continue }
                    jobs[j].appliedTags = updated
                }
                if appliedGeneratedTags[source] != nil { appliedGeneratedTags[source] = tags }
                if catalogueRunLease != nil, var fields = catalogueDocumentFields[source] {
                    let updatedFacts = ProcessorCatalogueRecord.documentFields(
                        tags: tags, type: nil, dateIsUserSet: false,
                        subjectsAreUserSet: false, dating: dateChange ?? review?.decision,
                        itemFields: nil, entities: nil)
                    fields.sentWith = updatedFacts.sentWith
                    if dateChange != nil { fields.documentDate = updatedFacts.documentDate }
                    catalogueDocumentFields[source] = fields
                }
                if let dateChange {
                    review?.decision = dateChange
                    if redated != nil {
                        if let inheritance = review?.inheritance {
                            review?.inheritance = .init(base: dateChange, folder: inheritance.folder)
                        }
                        if source == seg.pdfURLs.first { redatedCovers.insert(source) }
                    }
                }
                enclosureDateReviews[source] = review
            }
        }
    }
    /// A trimmed tag that is a VALID `Sent With …` date token or exactly the uncertain flag.
    nonisolated static func isSentWithToken(_ tag: String) -> Bool {
        let t = tag.trimmingCharacters(in: .whitespaces)
        return SentWithTag.parse(t) != nil || t == SentWithTag.uncertainToken
    }
    /// The sent-with tokens `GeneratedTags.allTags` would emit for these tags (empty when no date).
    nonisolated static func sentWithTokens(for tags: GeneratedTags) -> [String] {
        guard let d = tags.sentWith else { return [] }
        return [SentWithTag.token(for: d)] + (tags.sentWithUncertain ? [SentWithTag.uncertainToken] : [])
    }
    /// Replace every sent-with token in `tags` with `replacement`, at the first removed token's position
    /// (else after the leading own-date run, matching `allTags`' order). Everything else is untouched.
    nonisolated static func replacingSentWithTokens(in tags: [String], with replacement: [String]) -> [String] {
        let firstRemoved = tags.firstIndex(where: isSentWithToken)
        var kept = tags.filter { !isSentWithToken($0) }
        guard !replacement.isEmpty else { return kept }
        let insertAt: Int
        if let firstRemoved {
            insertAt = tags[..<firstRemoved].filter { !isSentWithToken($0) }.count
        } else {
            insertAt = kept.prefix(while: isLeadingOwnDateToken).count
        }
        kept.insert(contentsOf: replacement, at: insertAt)
        return kept
    }
    /// The own-date tokens `allTags` emits first: Year (or decade), Month ("3 March", or the older "03 March"),
    /// "Day N", "Date Uncertain".
    private nonisolated static func isLeadingOwnDateToken(_ t: String) -> Bool {
        if t == "Date Uncertain" { return true }
        if DocumentTags.parseDay(t) != nil { return true }
        let digits = t.hasSuffix("s") ? String(t.dropLast()) : t
        if (3...4).contains(digits.count), digits.allSatisfy({ ("0"..."9").contains($0) }) { return true }
        return DocumentTags.parseMonth(t) != nil
    }
    func multiPageSegmentsForMerge(files: [URL]) -> [DocumentSegment] {
        let segs = segments.isEmpty ? currentSegments(files: files) : segments
        return segs.filter { !$0.isBox && !$0.isFolder && $0.pdfURLs.count > 1 }
    }

    /// Both halves share one preservation manifest and always reach the same PDF. An inferred
    /// boundary between them cannot send them to two independent output files.
    func outputMergeSegments(files: [URL], mergeDocuments: Bool) -> [DocumentSegment] {
        var result = mergeDocuments ? multiPageSegmentsForMerge(files: files) : []
        for pair in catalogueRun?.spreadPairs ?? [] {
            if result.contains(where: { segment in
                guard let index = segment.pdfURLs.firstIndex(of: pair[0]), index + 1 < segment.pdfURLs.count else { return false }
                return segment.pdfURLs[index + 1] == pair[1]
            }) { continue }
            result = result.flatMap { segment -> [DocumentSegment] in
                guard segment.pdfURLs.contains(where: pair.contains) else { return [segment] }
                return segment.pdfURLs.split(whereSeparator: pair.contains).filter { $0.count > 1 }.map {
                    DocumentSegment(pdfURLs: Array($0))
                }
            }
            result.append(DocumentSegment(pdfURLs: pair))
        }
        return result
    }

    /// Apply local notes to regenerated outputs that the final review left as separate PDFs.
    func linkRegeneratedStandalones(excluding mergeSources: Set<URL>) async {
        let linkNotes = linksPrintedNotes
        let linkNavigation = linksPrintedNavigation
        guard linkNotes || linkNavigation else { return }
        let savedOutputs = catalogueRun?.regeneratedOutputsAwaitingNoteLinks ?? []
        guard !regeneratedOutputsAwaitingNoteLinks.isEmpty || !savedOutputs.isEmpty else { return }
        for job in jobs {
            guard !Task.isCancelled else { return }
            let source = job.sourceURL
            guard job.status != .removed, !mergeSources.contains(source),
                  let result = job.result, result.classification != .boxLabel, result.classification != .folderLabel,
                  PDFGenerator.allowsNoteScan(for: result),
                  let output = outputURLMap[source],
                  savedOutputs.contains(output) || regeneratedOutputsAwaitingNoteLinks[source] == output,
                  outputNoteScans[output] != .skip else { continue }
            let scan = outputNoteScans[output]
            let report: NoteLinkReport
            do {
                report = try await PDFGenerator.runWorker(priority: .utility) {
                    try PDFGenerator.linkRegeneratedOutput(output, source: source, scan: scan,
                        linkPrintedNotes: linkNotes, linkPrintedNavigation: linkNavigation)
                }
            } catch is CancellationError {
                return
            } catch {
                report = NoteLinkReport(failure: .patchFailed, includesNavigation: linkNavigation)
            }
            guard !Task.isCancelled else { return }
            if outputURLMap[source] == output { recordNoteLinks(report, forSource: source) }
        }
    }

    /// Merge multi-page document segments into single PDFs.
    /// Each segment with >1 page gets combined. Single-page segments keep their own PDFs.
    typealias MergedTagWriter = (_ tags: [String], _ url: URL) throws -> Void

    func performDocumentMerging(
        files: [URL],
        outputDirectory: URL,
        runConfig: SessionProcessingConfig? = nil,
        tagWriter: MergedTagWriter? = nil,
        mergeDocuments: Bool = true
    ) async {
        let multiPageSegments = outputMergeSegments(files: files, mergeDocuments: mergeDocuments)
        defer {
            outputNoteScans.removeAll()
            regeneratedOutputsAwaitingNoteLinks.removeAll()
        }
        let linkNotes = linksPrintedNotes
        let linkNavigation = linksPrintedNavigation
        if linkNotes || linkNavigation {
            await linkRegeneratedStandalones(excluding: Set(multiPageSegments.flatMap(\.pdfURLs)))
        }
        guard !Task.isCancelled, !multiPageSegments.isEmpty else { return }

        statusMessage = "Merging \(multiPageSegments.count) multi-page documents…"
        let stampUnread = lateRunOutputSettings(for: runConfig).stampUnread
        let skippedSources: Set<URL> = (linkNotes || linkNavigation) ? Set(jobs.compactMap { job in
            guard let result = job.result, !PDFGenerator.allowsNoteScan(for: result) else { return nil }
            return job.sourceURL
        }) : []

        func noteScan(for input: CatalogueMergeInput) -> PDFNoteLinkWriter.Scan? {
            outputNoteScans[input.derivative] ?? (skippedSources.contains(input.intake) ? .skip : nil)
        }

        // The component PDFs are still the filing outputs. Keep the missed document-level
        // note pass in the same report that completeRun uses for both status and the run log.
        func recordUnmergedNoteLinks(_ inputs: [CatalogueMergeInput]) {
            guard linkNotes || linkNavigation else { return }
            for input in inputs where outputURLMap[input.intake] == input.derivative && noteScan(for: input) != .skip {
                let source = input.intake.standardizedFileURL
                var report = noteLinkWarnings.first { $0.source == source }?.report ?? .init()
                guard report.failure == nil else { continue }
                report.failure = .mergeUnavailable
                report.includesNavigation = linkNavigation
                recordNoteLinks(report, forSource: source)
            }
        }

        stageProgress = .init(.writingPDFs, completed: 0, total: multiPageSegments.count)
        defer { stageProgress = nil }
        for (segIdx, segment) in multiPageSegments.enumerated() {
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    stageProgress = .init(.writingPDFs, completed: segIdx + 1, total: multiPageSegments.count)
                }
            }
            // Collect the individual output PDFs for this segment
            let mergeInputs: [CatalogueMergeInput] = segment.pdfURLs.compactMap { intake in
                outputURLMap[intake].map { CatalogueMergeInput(intake: intake, derivative: $0) }
            }
            let sourcePDFs = mergeInputs.map(\.derivative)
            guard sourcePDFs.count > 1 else {
                recordUnmergedNoteLinks(mergeInputs)
                continue
            }

            // Name the merged PDF after the first page's OUTPUT (dedup'd) name, not the raw
            // source — two segments sharing a source basename would otherwise overwrite each other.
            let firstOutputPDF = sourcePDFs[0]
            let baseName = firstOutputPDF.deletingPathExtension().lastPathComponent
            let spread = catalogueRun?.facingPages[segment.pdfURLs[0]]?.spread
            let pdfName = segment.pdfURLs.count == 2 && spread != nil
                && catalogueRun?.facingPages[segment.pdfURLs[1]]?.spread.original == spread?.original
                ? String(segment.pdfURLs[0].deletingPathExtension().lastPathComponent.dropLast(" - page 1".count)) + ".pdf"
                : baseName + "_merged.pdf"
            func mergeParent() -> URL {
                outputSubfolders[segment.pdfURLs[0].standardizedFileURL.path] == nil
                    ? catalogueRun?.workingRoot ?? outputDirectory : firstOutputPDF.deletingLastPathComponent()
            }
            do {
                let mergeDirectory = mergeParent()
                let staging = try PDFGenerator.stagingDirectory(in: mergeDirectory)
                defer { try? FileManager.default.removeItem(at: staging) }
                let candidate = staging.appendingPathComponent("merged.pdf")
                // A merged document is a file of its own: its own identity, in the one write (W49.proc-identity-at-write).
                let identity = catalogueWriteIdentity(for: mergeDirectory.appendingPathComponent(pdfName))
                let scans = mergeInputs.reduce(into: [URL: PDFNoteLinkWriter.Scan]()) { scans, input in
                    scans[input.derivative] = noteScan(for: input)
                }
                let noteLinks = try await PDFGenerator.runWorker(priority: .utility) {
                    try PDFGenerator().mergeDocumentPDFs(sourcePDFs: sourcePDFs, outputURL: candidate,
                                                         catalogueIdentity: identity, linkPrintedNotes: linkNotes,
                                                         linkPrintedNavigation: linkNavigation, firstPageScans: scans)
                }
                guard !Task.isCancelled, segment.pdfURLs.compactMap({ outputURLMap[$0] }) == sourcePDFs,
                      mergeParent() == mergeDirectory else { return }

                let mergedURL = OutputFileSafety.reserveUniqueDestination(
                    preferred: mergeDirectory.appendingPathComponent(pdfName),
                    reservedPaths: &_takenOutputPaths)
                try PDFGenerator.installArchival(candidate, at: mergedURL, replacingExisting: false)

                // Apply tags to the merged PDF. Prefer the first page's tags, but fall back to the
                // first page in the segment that actually has tags, so the merged PDF isn't left
                // untagged when only a later page carried tags.
                let segmentJobs = segment.pdfURLs.compactMap { src in jobs.first(where: { $0.sourceURL == src }) }
                // Empty generated tags still mean `Unread` in real-tagging modes. Select a segment job
                // even when its explicit array is empty whenever the adapter is stamping that implicit tag.
                let tagged = segmentJobs.first(where: { !$0.appliedTags.isEmpty })
                    ?? (stampUnread ? segmentJobs.first : nil)
                if let tagged {
                    var tagsToApply = tagged.appliedTags
                    // `appliedTags` is the Processor's generated list, not a record of a later
                    // user-set Finder Quality. Before replacing the component PDFs, carry the first
                    // page's actual rating across if the generated list supplied none. This read must
                    // succeed: losing a rating is worse than leaving the recoverable component PDFs
                    // in place, and the surrounding `do` already has that failure behavior.
                    if !tagsToApply.contains(where: DocumentTags.isRatingToken) {
                        let sourceTags = try MacOSTagger.readTags(from: firstOutputPDF)
                        if let quality = MacOSTagger.canonicalQualityToken(in: sourceTags) {
                            tagsToApply.append(quality)
                        }
                    }
                    if let tagWriter {
                        try tagWriter(tagsToApply, mergedURL)
                    } else {
                        _ = try MacOSTagger.applyTags(tagsToApply, to: mergedURL,
                                                     stampUnread: stampUnread)
                    }
                }

                // W49.proc-table-csv-verify (S-085, S-268): one CSV for the merged document, its pages' tables in
                // page order, read only from CSVs this run wrote: in a catalogue run's working folder, or ones it
                // recorded writing. A read failure on any component CSV aborts the CSV merge so no partial merged
                // CSV replaces the component files; all owned page CSVs survive and the failure is reported.
                let pageCSVs = sourcePDFs.map(TableCSVExporter.csvURL(for:)).filter {
                    catalogueRun?.contains($0) == true || writtenTableCSVs.contains($0)
                }
                var mergedCSVWritten = false
                if exportsTablesAsCSV {
                    var pageCSVTexts: [String] = []
                    var readFailure: String?
                    for csv in pageCSVs {
                        do {
                            pageCSVTexts.append(try String(contentsOf: csv, encoding: .utf8))
                        } catch {
                            let isMissingUnowned = !writtenTableCSVs.contains(csv)
                                && Self.isAbsentRegularFile(csv, error: error)
                            if isMissingUnowned { continue }
                            readFailure = "could not read \(csv.lastPathComponent): \(error.localizedDescription)"
                            break
                        }
                    }
                    if let reason = readFailure {
                        tableCSVFailures.removeAll { $0.name == segment.pdfURLs[0].lastPathComponent }
                        tableCSVFailures.append((segment.pdfURLs[0].lastPathComponent, reason))
                    } else if let combined = TableCSVExporter.combine(pageCSVTexts) {
                        let mergedCSV = TableCSVExporter.csvURL(for: mergedURL)
                        switch Self.writeCSV(combined, beside: mergedURL,
                                             owned: catalogueRun?.contains(mergedCSV) == true || writtenTableCSVs.contains(mergedCSV)) {
                        case .written:
                            writtenTableCSVs.insert(mergedCSV)
                            mergedCSVWritten = true
                        case .failed(let reason):
                            tableCSVFailures.removeAll { $0.name == segment.pdfURLs[0].lastPathComponent }
                            tableCSVFailures.append((segment.pdfURLs[0].lastPathComponent, reason))
                        case .noTable: break
                        }
                    }
                }
                // Retire component PDFs ONLY after tag transfer returned successfully. A read/write/
                // verification failure leaves both the components and merged recovery copy in place,
                // and the unchanged outputURLMap keeps the run retryable instead of silently losing tags.
                // A page's CSV goes with it once the merged document's holds its rows.
                if catalogueRun == nil {
                    for pdfURL in sourcePDFs {
                        try? FileManager.default.removeItem(at: pdfURL)
                    }
                    for csv in pageCSVs where mergedCSVWritten {
                        try? FileManager.default.removeItem(at: csv)
                        writtenTableCSVs.remove(csv)
                    }
                }

                // W23.m5 — every page of this segment is now covered by ONE merged PDF, and the tag
                // write for it is the `try` above (reaching here means it landed). So each page's earlier
                // tag failure is resolved and must be cleared, or the summary would keep naming work that
                // is now correctly tagged. Gated on a write having actually HAPPENED: in a no-tagging run
                // `tagged` is nil and nothing was written, so there is no verdict to record. The
                // PLACEHOLDER record is deliberately NOT cleared either way — those pages are copied into
                // the merged PDF exactly as they were, and the page still to be re-run is identified by
                // the photo it came from, which is what the record already holds.
                if tagged != nil {
                    for pageSource in segment.pdfURLs {
                        recordTagWrite(succeeded: true, forSource: pageSource)
                    }
                }

                // W49.proc-s074-unseen-opener — the merged file's own note-link read replaces its pages' (their files are
                // gone, and their page numbers were theirs), named by its first page's input.
                for contribution in mergeInputs { recordNoteLinks(.init(), forSource: contribution.intake) }
                recordNoteLinks(noteLinks, forSource: segment.pdfURLs[0])

                // Only constituents that actually reached the merge have a page in the result.
                if catalogueRun != nil { catalogueMergeInputs[mergedURL] = mergeInputs }
                for contribution in mergeInputs {
                    outputURLMap[contribution.intake] = mergedURL
                }

                statusMessage = "Merged document \(segIdx + 1)/\(multiPageSegments.count): \(baseName) (\(sourcePDFs.count) pages)"
            } catch is CancellationError {
                return
            } catch {
                recordUnmergedNoteLinks(mergeInputs)
                statusMessage = "Failed to merge \(baseName): \(error.localizedDescription)"
            }
        }
    }
    /// True only when `error` is a missing-file error and `lstat` confirms nothing (not even a dangling symlink)
    /// exists at `url`. Used inside a catalogue run's working folder to distinguish a page that legitimately
    /// generated no table CSV from an unreadable or corrupt CSV file (S-268).
    private nonisolated static func isAbsentRegularFile(_ url: URL, error: Error) -> Bool {
        let nsError = error as NSError
        let isNoSuchFile = (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT))
        guard isNoSuchFile else { return false }
        var st = stat()
        return lstat(url.path, &st) != 0 && errno == ENOENT
    }

    /// Normalize a free-text month to the SPEC Month tag (e.g. "3" or "03" → "3 March").
    /// Returns nil for empty/blank input; passes through unrecognized values unchanged.
    nonisolated static func normalizeMonth(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let n = GeneratedTags.monthNumber(from: trimmed) {
            return GeneratedTags.monthTag(n)
        }
        return trimmed
    }
    /// Normalize a free-text day to SPEC "Day N" format (e.g. "15" → "Day 15").
    /// Returns nil for empty/blank input; passes through unrecognized values unchanged.
    nonisolated static func normalizeDay(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let n = GeneratedTags.dayNumber(from: trimmed) {
            return "Day \(n)"
        }
        return trimmed
    }
}
