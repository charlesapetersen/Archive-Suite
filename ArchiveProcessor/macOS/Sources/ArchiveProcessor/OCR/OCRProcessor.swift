import Foundation
import UserNotifications
import ArchiveCore
import ProcessorCore


@MainActor
class OCRProcessor: ObservableObject {
    @Published var jobs: [OCRJob] = []
    /// W49.proc-run-queue: background FIFO queue for batches added while a run is active.
    let runQueue = ProcessingQueueStore(identity: ProcessFilesTree.fileIdentity)
    @Published var isProcessing = false {
        didSet {
            if !isProcessing {
                monthlySpend = nil
                paidRequestScope = nil
                localFallbackPassPending = false
            }
            updateRunActivity()
        }
    }
    /// True while an automatic local fallback reader pass is still scheduled after the current pass (S-326).
    @Published var localFallbackPassPending = false

    /// Whether a failed row should display the quiet "Set aside" note instead of its failure reason (S-326).
    /// Only true while reading on a route that genuinely has an automatic local fallback pass still ahead
    /// and the job's error is eligible for that pass.
    func willAutoFallback(_ job: OCRJob?) -> Bool {
        guard isProcessing, activeReviewWindowTitle == nil,
              localFallbackPassPending,
              let job, job.status == .failed,
              !reOCRSourceURLs.contains(job.sourceURL) else { return false }
        return OCRLocalFallback.shouldRetry(errorCode: job.result?.errorCode, hasText: false)
    }
    /// W49.proc-run-queue-verify: what the processor contributes to the queue's advance decision. A run waiting on a
    /// sheet has `isProcessing` false (manual tagging and segmentation set it so, S-080), so each wait holds the queue
    /// as final review does; an interrupted run or pending batch holds it as it holds Start (S-079).
    /// Title of the currently open standalone review window, if any (S-305).
    var activeReviewWindowTitle: String? {
        if awaitingDocumentReview {
            return reviewRotationOnly ? "Review Rotation" : "Document Segmentation Review"
        }
        if awaitingBoxFolderConfirmation { return "Confirm Box & Folder Labels" }
        if awaitingManualTagging { return "Manual Tagging Review" }
        if awaitingManualSegTag { return "Segment & Tag" }
        if awaitingCollectionConfirmation { return "Review Collection Names" }
        if awaitingFlaggedReview { return "Check Flagged Boundaries" }
        return nil
    }

    var isWaitingForProcessingReview: Bool {
        awaitingFinalReview || awaitingManualTagging || awaitingManualSegTag || awaitingDocumentReview
            || awaitingFlaggedReview || awaitingRetryDecision || awaitingCollectionConfirmation
            || awaitingBoxFolderConfirmation || windowStopPrompt != nil || planCheckPrompt != nil
    }

    var runQueueConditions: ProcessingRunQueue.AdvanceConditions {
        ProcessingRunQueue.AdvanceConditions(
            runActive: isProcessing,
            runHeld: awaitingFinalReview || awaitingManualTagging || awaitingManualSegTag || awaitingDocumentReview
                || awaitingFlaggedReview || awaitingRetryDecision || awaitingCollectionConfirmation
                || awaitingBoxFolderConfirmation || catalogueStopUnwinding || scheduledProcessingID != nil,
            draining: drainingPages,
            recoveryPending: pendingBatchInfo != nil || pendingRunInfo != nil || pendingMixedPDFInfo != nil)
    }
    /// W49.proc-resume-standard-runs: while a run works App Nap is held off, and in its main OCR pass idle sleep too, so
    /// a laptop left alone does not stall a long run mid-page. A run waiting on a review sheet lets the Mac idle-sleep.
    /// Closing the lid still sleeps; the run's saved pages then resume.
    var runActivity: NSObjectProtocol?
    var runActivityHoldsSleep = false
    /// W49.proc-resume-standard-runs: a quit is waiting for the pages being read to be saved. The OCR loops start no
    /// new page while it is set; when the last one is saved the run stops (its manifest kept) and the app quits.
    @Published var quitWhenPagesSaved = false
    /// W49.proc-stop-saves-inflight: Stop asked in the main OCR pass waits the same way, so a reading already bought is
    /// saved rather than read (and paid for) again on Resume Run; the run then stops and the app stays open.
    @Published var stopWhenPagesSaved = false
    var unavailableOpenRouterRunMessage: String?
    var monthlySpend: ProcessFilesMonthlySpend?
    var monthlyStopMessage: String?
    var paidRequestScope: PaidRequests?
    weak var runMetrics: StageMetrics?
    /// Either wait: the OCR loops start no new page while it holds.
    var drainingPages: Bool { quitWhenPagesSaved || stopWhenPagesSaved }
    /// Whether the run is in its main OCR pass, the one stage a quit or Stop can wait on (`performOCRPhase`, its resume
    /// twin, and the mixed-PDF route while its recovery record keeps each page).
    var ocrPhaseActive = false { didSet { updateRunActivity() } }
    /// The pass `ocrPhaseActive` belongs to (`beginDrainablePass`).
    var drainablePass: UUID?
    /// What that pass waits for: pages being read, or (W49.proc-quit-waits-batch-submit) a paid batch's create reply.
    enum DrainablePassKind { case pages, batchSubmission }
    var drainablePassKind = DrainablePassKind.pages
    /// Every processor that has run, so the app's quit can ask about those still working.
    static var processorsThatRan: [WeakProcessor] = []
    struct WeakProcessor { weak var processor: OCRProcessor? }
    @Published private var displayedProgress: Double = 0
    /// A mixed Process Files run has two sequential routes. Each route continues reporting its own
    /// 0…1 progress; map that fraction into its share of the one run's progress bar.
    var progressRange: (start: Double, span: Double)?
    /// Sources rebuilt by the pure multi-page route must never enter the standard per-item tag/retry path.
    var reOCRSourceURLs: Set<URL> = []
    var _activePendingMixedPDF: PendingMixedPDF?
    @Published var pendingMixedPDFInfo: String?
    @Published var mixedPDFCancellationUnwinding = false
    var progress: Double {
        get { displayedProgress }
        set {
            if let progressRange {
                displayedProgress = progressRange.start + newValue * progressRange.span
            } else {
                displayedProgress = newValue
            }
        }
    }
    @Published var stageProgress: ProcessingStageProgress? {
        didSet {
            if oldValue?.stage != stageProgress?.stage {
                StageMetrics.current?.transition(to: stageProgress.map { String(describing: $0.stage) })
            }
        }
    }
    /// W50.beta2-proc-r5-progress-and-skip-stage: the optional post-OCR stage now running, which Skip can end without
    /// stopping the run; its name is the button's.
    @Published var skippableStageName: String?
    /// Set by Skip while that stage runs: the stage stops asking for more work and the run goes on to write the PDFs.
    var skipActiveStageRequested = false
    /// Set by the buttons on an interrupted run's card: which optional stages the resumed run passes over.
    var resumeSkips = ResumeStageSkips()
    /// Carries a card's Skip choice across `institutionalComputeResumePrompt` so confirming it keeps the skip (S-298).
    var pendingPromptResumeSkips = ResumeStageSkips()
    /// False when the interrupted run has no tagging pass (only dating, or neither), so its card leaves out Skip Tagging.
    @Published var pendingRunTags = true
    /// False when the interrupted run has no dating pass, so its card leaves out Skip Dating (S-300).
    @Published var pendingRunDates = false
    var detectedContainerLabels: [String: ContainerLabelGemma.Detection]?
    /// Set when `prepareLocalContainerLabels` could not start or complete label reading (S-303).
    var containerLabelStageWarning: String?
    /// Set when Split facing pages is enabled on a route that keeps pages whole (S-308).
    var facingSpreadSkipNotice: String?
    var upfrontCollectionExtractions: [String: String] = [:]
    var upfrontCollectionClusters: [String: [String: String]] = [:]
    @Published var statusMessage = ""
    /// A new run replaces the jobs. A standalone retry keeps their IDs and can update its warning.
    @Published var completedRunFirstJobID: OCRJob.ID?
    var didCompleteRun: Bool {
        guard let completedRunFirstJobID else { return false }
        return jobs.first?.id == completedRunFirstJobID
    }
    /// The run's intake warnings, kept with its status when the user switches tabs.
    @Published var treeIntakeWarnings: [String] = []
    /// Source paths and their last failure, retained independently of the visible job rows.
    @Published var failedFiles: [String: ProcessFileFailure] = [:]
    @Published var segments: [DocumentSegment] = []
    @Published var collectionSegments: [CollectionSegment] = []

    @Published var pendingBatchInfo: String?

    /// When true, copy macOS tags from source images to output PDFs instead of LLM tagging
    var passSourceTags = false
    /// Immutable Process Files settings retained for post-run per-item retries. Fresh runs set this once
    /// before any work starts; W16.cfg5 will populate it from resume state. MainActor isolation keeps the
    /// snapshot and all retry consumers serialized.
    var activeRunConfig: SessionProcessingConfig?
    /// The optional correction stage for this Process Files run; its credential never enters a journal.
    var activePostCorrection: OCRPostCorrection?

    // MARK: Live Capture staging (set by LiveCaptureView, consumed by OCRView → startProcessing)
    /// Ordered captured photo URLs waiting to be loaded as the input file list.
    @Published var stagedCaptureFiles: [URL] = []
    weak var captureSession: CaptureSession?
    /// Parallel to the staged/loaded files: whether each starts a new group, and its type.
    var stagedCaptureBoundaries: [Bool] = []
    var stagedCaptureTypes: [CaptureGroupType] = []
    /// Parallel minimal on-phone tags: per-photo quality ("Q1"…"Q3") and the group's year/month.
    var stagedCaptureQualities: [String?] = []
    var stagedCaptureYears: [Int?] = []
    var stagedCaptureMonths: [Int?] = []
    var stagedCaptureHistoricalDates: [ArchiveDate?] = []
    /// Mac-operator subjects per file (from the Live Capture tag card; empty entry = untagged).
    var stagedCaptureSubjects: [[String]] = []
    /// Active pre-grouped segmentation for the current run (empty = use LLM segmentation).
    var preGroupedBoundaries: [Bool] = []
    var preGroupedTypes: [CaptureGroupType] = []
    /// Active pre-grouped phone tags for the current run (parallel to the loaded files; empty = none).
    var preGroupedQualities: [String?] = []
    var preGroupedYears: [Int?] = []
    var preGroupedMonths: [Int?] = []
    var preGroupedHistoricalDates: [ArchiveDate?] = []
    var preGroupedSubjects: [[String]] = []
    /// Live Capture: also emit each page's original image (renamed + tagged) alongside its PDF.
    var exportOriginals = false

    /// When true, merge continuation pages into single multi-page PDFs
    var mergeDocuments = false
    /// Optional controlled vocabulary for subject tags (one per line)
    var tagVocabulary: [String] = []
    /// How tags are assigned (automatic / auto-date / human / copy-source / none). Set from the UI before a run.
    /// Whether a write stamps the trailing "Unread" tag is decided per call from `taggingMode.stampsUnread`
    /// (or from the run's own `SessionProcessingConfig`), never by ambient state — W16.cfg6-fu deleted the
    /// `MacOSTagger.stampUnread` global this property's `didSet` used to arm.
    var taggingMode: TaggingMode = .automatic
    /// How image rotation is detected. Set from the UI before a run.
    var rotationMode: RotationMode = .standard
    /// The next run's per-page readers (W41.app-page-kind), set by the file list just before Start; frozen into the
    /// run's config and cleared there. Ignored by batch runs, the gateway and the Local Agent.
    var pageReaders: PageReaderPlan = .empty
    /// The next run's institutional-computing import (W41.app-institutional-compute), set by the Files tab just before Start; frozen
    /// into the run's config and cleared there, where the page readers apply.
    var institutionalComputeImport: InstitutionalComputeImport? = nil
    /// The next run's tree (W47.ct-processor-intake): for each source from a folder Process Files read as a tree, the
    /// folder below the output folder its output goes in ("Glotzer papers/Box 17/Folder 8"). Set by the Files tab just
    /// before Start; taken into `outputSubfolders` and cleared there. A source not listed goes in the output folder.
    var plannedOutputSubfolders: [URL: String] = [:]
    /// The running run's tree, keyed by the source's standardized path. Frozen into the resume snapshot, so a resumed
    /// run files each output where it began to.
    var outputSubfolders: [String: String] = [:]
    /// The sources (standardized paths) whose tree folder could not be made (a file or link in its place), so their output went in the
    /// output folder itself; named in the run's summary. Reset with the other output warnings.
    var outputsOutsideTheirTree: [String] = []
    /// The dedicated rotation pass before tagging and segmentation. Set from the UI before a run.
    var rotationReviewMode: RotationReviewMode = .off
    // MARK: - Per-run configuration
    //
    // W16.cfg5 moved every production run/diagnostic to explicit `SessionProcessingConfig` values, and
    // W16.cfg6 deleted the six mutable `nonisolated(unsafe)` statics (`rotationModeForRun`,
    // `standardImageMB`, `ocrWorkerCount`, `pdfImageMB`, `textColumns`, `exportedImageMB`) plus their
    // `loadStandardImageMB()` loader that used to answer when no snapshot was supplied.
    //
    // Nothing process-global remains. A consumer either receives an injected `SessionProcessingConfig`
    // — which is what every production path does — or falls back through the run's own retained
    // snapshot to `SessionProcessingConfig.runSizing()`, a pure read of the same UserDefaults keys the
    // loader used. That closes the failure this item exists for: a test driver could leave a static
    // mutated when a crash skipped its `defer` restore, and a later *real* run would then write PDFs at
    // the wrong embedded-image size or column count with nothing to indicate it.

    /// Cosmetic status suffix shown while a (typically free-tier) key is being rate-limited (429), so a
    /// paced bulk job doesn't look stalled. The actual backoff/retry is handled in NetworkSession.
    static var rateLimitSuffix: String {
        if let t = NetworkSession.lastRateLimitedAt, Date().timeIntervalSince(t) < 12 {
            return " · pacing to your key's rate limit"
        }
        return ""
    }

    /// The resolution slider is a **size target**, not a dimension %: `sizeFraction` (0–1) × the
    /// standard size gives a target upload size. W49.proc-ocr-scale-by-pixels (owner, 2026-11-25): the target is
    /// checked against the JPEG the page would be sent as (full scale, 2,048 px cap), not the input file's bytes,
    /// so an uncompressed TIFF/PNG is not over-shrunk; only a JPEG over the target is scaled down, by
    /// ~√(target/encoded) (`OCRUploadScale`). Never upscales. A file that cannot be decoded keeps the old
    /// fallback: the fraction as a dimension scale. Direct and batch OCR both call this, so they send the same bytes.
    ///
    /// `standardImageMB` is **required** (W16.cfg6): every caller — Live Capture, Process Files,
    /// resumes, retries, Tools diagnostics — supplies its own run's value, so no two concurrent runs
    /// can read one another's size target and none can silently inherit a stale process-global.
    nonisolated static func targetDimensionScale(
        forFileAt url: URL,
        sizeFraction: Double,
        standardImageMB: Double
    ) -> Double {
        let targetBytes = max(0.01, sizeFraction) * standardImageMB * 1_000_000
        guard let sourceLongEdge = ImageEncoding.pixelLongEdge(url: url),
              var fullScale = ImageEncoding.loadImageAsJPEG(url: url) else {
            return min(1.0, sizeFraction)   // unreadable image → treat the fraction as a dimension scale
        }
        // A small upright JPEG goes up as its own bytes, so a high-quality one over the target is judged by the JPEG
        // it would be re-encoded as: a scale just under 1 makes the encoder re-encode (one pixel short on the long
        // edge), and that is the ceiling when the re-encode fits.
        var ceiling = 1.0
        if Double(fullScale.count) > targetBytes, ImageEncoding.sendsOwnBytesAtFullScale(url: url),
           let reencoded = ImageEncoding.loadImageAsJPEG(url: url, scale: 1.0.nextDown), reencoded.count < fullScale.count {
            fullScale = reencoded
            ceiling = 1.0.nextDown
        }
        return min(ceiling, OCRUploadScale.dimensionScale(
            sourceLongEdge: sourceLongEdge, encodedLongEdge: min(sourceLongEdge, ImageEncoding.maxOCRDimension),
            encodedBytes: fullScale.count, targetBytes: targetBytes))
    }

    /// Source URLs the user removed during segmentation review; excluded from segments, tagging, and output.
    var removedSourceURLs: Set<URL> = []
    /// W49.proc-s047-cover-select (owner call 33) — this run's document-review cover choices, enclosure
    /// first-page path → cover first-page path ("" = left blank). Saved to the pending run or batch when the
    /// review closes; `effectiveEnclosureCovers` merges them over a resumed manifest's.
    @Published var enclosureCoverChoices: [String: String] = [:]
    /// The run's files while the whole-run document review is open (its rows are aligned with them by
    /// `fileIndex`), so the review can preview the segments it would make; empty otherwise.
    @Published var documentReviewFiles: [URL] = []

    /// Review state for collection confirmation flow
    @Published var collectionReviewItems: [CollectionReviewItem] = []
    @Published var awaitingCollectionConfirmation = false
    @Published var noBoxCollectionName: String = "Uncategorized"
    var collectionConfirmationContinuation: CheckedContinuation<CollectionReviewAction, Never>?

    /// Document segmentation review state
    @Published var documentReviewItems: [DocumentReviewItem] = []
    @Published var awaitingDocumentReview = false
    @Published var currentReviewCollectionName: String = ""
    /// Whether the document review sheet should offer New-Document / Continuation options
    /// (only meaningful when merging or tagging by segment).
    @Published var reviewShowsDocumentClasses = true
    /// When true, the shared review sheet is the dedicated rotation-review pass: it shows ONLY the
    /// rotation control (no classification/box-folder radios). When false it's the segmentation/
    /// tagging review, which shows classification only (rotation is a separate step, applied for display).
    @Published var reviewRotationOnly = false
    /// Starting rotation per file for the current run's rotation review, captured once so re-entering
    /// the review keeps "0°" anchored to the original orientation rather than the last edited angle (S-327).
    @Published var rotationReviewBaseDegrees: [URL: Int] = [:]
    /// Fixed for the pass so turning an uncertain page leaves its row available for further edits and Undo.
    var rotationReviewFileIndices: Set<Int>?
    var documentReviewContinuation: CheckedContinuation<Void, Never>?
    var earlyPageReview: EarlyPageReview?
    // Present consecutive reviews together while every output is still held. The baseline is needed
    // to restore the original uncertainty when Undo restores the original angle.
    var pendingRotationReviewBaseline: [Int: (jobID: UUID, degrees: Int, unsure: Bool?)]?
    var heldRotationReview: HeldRotationReview?

    /// Final box/folder confirmation review state (shown after document segmentation review)
    @Published var boxFolderConfirmItems: [DocumentReviewItem] = []
    @Published var awaitingBoxFolderConfirmation = false
    var boxFolderConfirmContinuation: CheckedContinuation<Void, Never>?

    /// The review of flagged boundaries (W36.seg-opt-review): one flagged gap at a time, page n beside page
    /// n+1. Done resumes with true; a cancelled run resumes with false.
    @Published var flaggedGapItems: [FlaggedGapItem] = []
    @Published var flaggedGapFocus = 0
    @Published var awaitingFlaggedReview = false
    @Published var flaggedReviewApproachName = ""
    /// The online model the 2B was checked against (W46.seg-review-rule): the flagged gaps are where the two disagree.
    @Published var flaggedReviewPartnerName: String?
    var flaggedReviewContinuation: CheckedContinuation<Bool, Never>?
    var windowBoundaryReview: WindowBoundaryReview?
    var pendingWindowGapRecord: ReviewCorrections.GapRequest?
    /// The skim after the flagged pass: the note at its top, and the files whose boundary before them the
    /// user answered (marked as checked). Empty outside that skim.
    @Published var reviewSkimNote: String? = nil
    @Published var reviewCheckedFileIndices: Set<Int> = []
    /// A window run that hit a usage limit or an error: check the rest yourself, or stop.
    @Published var windowStopPrompt: WindowStopPrompt? = nil
    var windowStopContinuation: CheckedContinuation<WindowStopChoice, Never>?
    /// The Claude plan's first measurement on this account: the folder's share, and whether to go on.
    @Published var planCheckPrompt: PlanCheckPrompt? = nil
    /// A resume whose cluster folder is gone, waiting for the operator (W40.fix-processor-instcompute-resume-silent).
    @Published var institutionalComputeResumePrompt: InstitutionalComputeResumePrompt? = nil
    var institutionalComputeReloadTask: Task<InstitutionalComputeImport?, Never>?
    var planCheckContinuation: CheckedContinuation<Bool, Never>?
    /// "37 boundaries checked, 6 changed", added to the run's closing status. Never sent anywhere.
    var segmentationCheckSummary: String?
#if DEBUG
    /// The answers the UI test's flagged pass returned (`_uiTestShowFlaggedReview`).
    @Published var uiTestFlaggedResult: String?
#endif
    /// A headless driver's approach for the next run, in place of the stored setting (which a run otherwise
    /// takes, as Process Files does). Nil in normal use.
    var segmentationApproach: SegmentationApproach?
    /// The connection for this Process Files run, or nil if an older journal did not record one.
    var activeChatGPTWindowRoute: ChatGPTRoute?
    var activeClaudeWindowRoute: ClaudeWindowRoute?
    var activeLocalWindowConnection: LocalSegmenter.Connection?
    var isResumingWindowSegmentation = false
    /// Test seams for `SegmentationReviewTestDriver`: a recorded transport instead of the Keychain's keys, and a
    /// manifest save that never reaches the operator's real pending-run file. Nil in normal use.
    var windowTransportOverride: (any WindowTransport)?
    var pendingRunSaveOverride: ((PendingRun) -> Void)?
    /// Test-only hook for inspecting paid-batch post-OCR progress saves without touching Application Support.
    var pendingBatchSaveOverride: ((PendingBatch) -> Void)?
    /// `SegmentationProofDriver`'s seam: the real transports from keys it was handed, given the stage's own plan
    /// gate, instead of the Keychain read. Nil in normal use.
    var windowTransportFactory: ((ApproachSpec, PlanRunGate) -> Result<any WindowTransport, WindowStageTransport.Missing>)?

    /// Manual (human) tagging review state — sequential, one segment at a time (autoDate mode)
    @Published var manualTagSegments: [ManualTagSegment] = []
    @Published var currentManualIndex = 0
    @Published var awaitingManualTagging = false
    var manualTaggingContinuation: CheckedContinuation<Void, Never>?
    var manualTaggingReview: ManualTaggingReview?

    /// Fully-manual segmentation + tagging review state (the approach Manual, with tagging human or autoDate).
    /// Progressive "consume-as-you-go": the user reviews rotation + box/folder, identifies each
    /// document segment by marking where it ends, then tags it — the tagged pages then drop out.
    /// `manualSegImages` is the immutable ordered backing store; all session state below indexes
    /// into it (array indices are stable for the session; `fileIndex` is used only at apply-back).
    @Published var manualSegImages: [ManualSegImage] = []
    /// Array indices assigned to a completed (tagged) segment — dropped from the viewer.
    @Published var manualSegConsumed: Set<Int> = []
    /// Array indices flagged for removal (file ops deferred to Finish, so restore is a pure toggle).
    @Published var manualSegRemoved: Set<Int> = []
    /// The document segments the user has already identified and tagged.
    @Published var manualSegCompleted: [CompletedManualSegment] = []
    /// The photo currently shown large (an index into `manualSegImages`).
    @Published var manualSegFocus = 0
    /// The pending segment currently open in the tag card (array-index range), or nil while browsing.
    @Published var manualSegTaggingRange: ClosedRange<Int>? = nil
    /// The editable tag data for the pending segment shown in the tag card.
    @Published var manualSegDraftTags = SegmentTagData()
    var manualSegRestoredTags: [[Int]: SegmentTagData] = [:]
    var manualSegDraftID: UUID?
    var manualSegDraftIsRestored = false
    var manualSegDateSuggestion: DateRoute.Decision??
    @Published var awaitingManualSegTag = false
    /// When true (autoDate with the approach Manual), each segment's date is fetched from the LLM on demand.
    @Published var manualSegAutoDate = false
    /// True while the tag card's date fetch is in flight.
    @Published var manualSegDateFetching = false
    /// Pre-OCRed run: output PDFs ARE the source files, so rotation must not regenerate them.
    var manualSegPreOCRed = false
    var manualSegContinuation: CheckedContinuation<Void, Never>?
    var segmentTagCollectionReview: CollectionNameReview?
    // LLM params captured for on-demand date fetching during manual segmentation.
    var manualSegProvider: LLMProvider = .gemini
    var manualSegModel: LLMModel?
    var manualSegThinking: ThinkingLevel?
    var manualSegApiKey: String = ""

    /// Interactive workflow pause states
    @Published var awaitingFinalReview = false           // After tagging, before completion
    @Published var automaticReview: AutomaticReview?
    enum FinalReviewAction { case complete, redoTagging, reopen(CollectionPageReviewPhase) }
    var finalReviewContinuation: CheckedContinuation<FinalReviewAction, Never>?

    /// Retry dialog state
    enum RetryAction {
        case retry(OCRRetryBackend?)
        case continueWithout
    }
    @Published var failedFileIndices: [Int] = []
    @Published var awaitingRetryDecision = false
    var retryContinuation: CheckedContinuation<RetryAction, Never>?

    /// Maps source image URL → output PDF URL (for tagging the output, not the source)
    var outputURLMap: [URL: URL] = [:]
    /// Source order in each filed PDF, used to preselect a photo in Improve OCR.
    var completedOCRSourcesByPDF: [URL: [URL]] = [:]
    /// Position evidence for the current run's component PDFs, keyed by the written derivative.
    var outputNoteScans: [URL: PDFNoteLinkWriter.Scan] = [:]
    var regeneratedOutputsAwaitingNoteLinks: [URL: URL] = [:]  // source → generated PDF
    /// W49.proc-unified-pipeline-2 — outputs whose reading is saved in `pending_run.json` and whose PDF is not written
    /// yet, by reserved output path. `materializeDeferredOutputs` writes each one once, after the reviews.
    var deferredOutputs: [URL: DeferredOutput] = [:]
    /// Set by a route whose readings are journaled before its post-OCR stages run (a standard run and its resume);
    /// `handleOCRResult` then holds the PDF back. Cleared when the outputs are written.
    var defersOutputWrites = false
    var catalogueRun: ProcessorCatalogueRun?
    var catalogueRunLease: ProcessorCatalogueRun.Lease?
    /// Stop can release a read-only pass's lease before its reader returns. Keep this window's run state
    /// reserved until the cancelled task finishes its own cleanup.
    @Published var catalogueStopUnwinding = false
    var completedFacingSpreads: [URL: [URL]] = [:]
    @Published var facingSpreadProposal: FacingSpreadProposal?
    var facingSpreadChoice: FacingSpreadProposal.Choice?
    var catalogueMergeInputs: [URL: [CatalogueMergeInput]] = [:]
    var catalogueDocumentFields: [URL: ProcessorCatalogueRecord.DocumentFields] = [:]
    var catalogueFilingWarning = ""
    /// W37.dual-date — the `GeneratedTags` last applied to each source page this run (every page of a
    /// segment), so a post-tagging reclassification can refresh an enclosure's `Sent With` from its
    /// cover's CURRENT own date. Reset with `segments` at each run start.
    var appliedGeneratedTags: [URL: GeneratedTags] = [:]
    var enclosureDateReviews: [URL: EnclosureDateReview] = [:]
    /// Cached lowercased paths of all values in `outputURLMap`, maintained by `uniqueOutputURL`
    /// and cleared alongside `outputURLMap = [:]` resets. Avoids O(n) set-rebuild per call.
    var _takenOutputPaths = Set<String>()
    /// Maps source image URL → its per-page EXPORTED original image URL (dual output), captured by
    /// `exportOriginalImages` BEFORE document merging repoints `outputURLMap` to a single merged PDF.
    /// Threaded into `CollectionSegmenter.organizeOutput` so a merged doc's per-page images get filed
    /// into the collection folder (they can't be recovered from the merged PDF's name alone).
    var exportedImageMap: [URL: URL] = [:]
    /// Maps original PDF source URL → temporary JPEG URL (for cleanup)
    var pdfToImageMap: [URL: URL] = [:]
    /// W23.m5 — the INPUT files whose output artifact (PDF / exported JPEG / merged PDF) had its
    /// Finder-tag write THROW, by source file name. The bytes are complete and the file still counts as
    /// processed — the owner's recorded decision for the equivalent Live Capture case (W3.cap-r1): tags
    /// are re-derivable, so withholding "done" over metadata would help nobody. What a tag failure DOES
    /// cost is findability: the Reader's tag-driven triage silently omits an untagged file, so it must
    /// be said out loud at the end of the run instead of discarded into a `try?`.
    /// Keyed by SOURCE, not by output: `CollectionSegmenter.organizeOutput` both moves AND renumbers
    /// outputs after tagging (`000003 Box 12.pdf`), so any output name or URL recorded during the run is
    /// a file that no longer exists by the time the summary is written. The input name never changes,
    /// and it is what the operator recognizes.
    /// Maintained by `recordTagWrite(succeeded:forSource:)`: a later successful re-write clears the
    /// entry, so a rotation-regen or review retry self-heals the record.
    var untaggedOutputs: [String] = []
    /// Inputs whose source Finder tags could not be read in Copy Source Tags mode (S-269).
    /// Self-heals on a later successful read; cleared on run start and review exclusion.
    var sourceTagReadFailures: [String] = []
    /// W23.h5-fu — the INPUT files whose output PDF carries the visible PLACEHOLDER image page instead
    /// of the scan (`PDFGenerator.ImagePageOutcome.placeholder`). Unlike Live Capture this path never
    /// trashes the source image, so nothing is lost — but "didn't throw" is not "the scan is in there",
    /// and only the operator can decide to re-shoot or re-run. Same source key, same self-healing.
    /// The source name is the RIGHT key here twice over: after a merge the placeholder page lives inside
    /// a combined PDF, and the page to re-run is identified by the photo it came from.
    var placeholderOutputs: [String] = []
    /// W42.int-s5 — outputs whose image page carries no searchable layer, with the reason (`recordTextLayer`).
    var textPageOnlyOutputs: [(name: String, reason: String)] = []
    /// W42.int-s5-searchable — searchable-form pages whose layer is not placed on the words, and pages chosen for that
    /// form but written with a text page, each with why, for the run log.
    var searchableFormNotes: [(name: String, note: String)] = []
    /// Printed-note linking warnings by standardized input URL (the first input for a merged output).
    var noteLinkWarnings: [(source: URL, report: NoteLinkReport)] = []
    /// W49.proc-table-csv-verify (S-085): outputs whose table CSV could not be written, by INPUT name, with the reason.
    var tableCSVFailures: [(name: String, reason: String)] = []
    /// The table CSVs this processor wrote, so a rewrite may replace them and a merge reads and retires only these.
    var writtenTableCSVs: Set<URL> = []
    /// Tagging issues by first input page. Total failures are left out of the tagged count. A successful text
    /// fallback keeps its tags and carries the image failure through to the status and log. Each tagging pass
    /// resets the issues. The source URL distinguishes inputs that have the same file name.
    var taggingCallFailures: [(source: URL, reason: String, usedTextFallback: Bool)] = []
    /// Segments omitted by a resume or mid-run Skip Tagging in the current run (S-299).
    var skippedTaggingSegmentCount = 0
    /// Both kinds of issue by input file name, for the automatic review's retry warning.
    var taggingFailureNames: [(name: String, reason: String)] {
        taggingCallFailures.map { ($0.source.lastPathComponent, $0.reason) }
    }

    var unrecoveredTaggingFailureNames: [(name: String, reason: String)] {
        taggingCallFailures.filter { !$0.usedTextFallback }.map { ($0.source.lastPathComponent, $0.reason) }
    }

    var taggingTextFallbackNames: [(name: String, reason: String)] {
        taggingCallFailures.filter { $0.usedTextFallback }.map { ($0.source.lastPathComponent, $0.reason) }
    }
    /// The model used for the current processing run (for PDF regeneration headers)
    var currentModel: LLMModel?
    /// Gateway configuration for the current run (nil = direct API mode)
    var currentGateway: GatewayConfig?
    /// Local Agent (subscription-auth CLI) backend for the current run, or nil when using an API key /
    /// gateway. The instance-side mirror of the `localAgent` carrier in `PendingRun` / the run builder —
    /// set alongside `currentGateway` and read at the client-construction sites, which prefer it when set.
    var currentLocalAgent: LocalAgentConfig?
    var processingTask: Task<Void, Never>?
    @Published var scheduledProcessingID: UUID?

    /// Stored batch context for cancellation
    struct BatchContext: Sendable {
        let batchId: String
        let apiKey: String
        let model: LLMModel
        let thinkingLevel: ThinkingLevel?
        let provider: LLMProvider
    }
    var activeBatch: BatchContext?
    /// Durable client-side state for the active paid batch. Unlike `activeBatch` (which only carries
    /// credentials needed for cancellation), this mirrors the crash-safe on-disk journal and advances
    /// after every submitted Gemini chunk and every materialized result.
    var activePendingBatch: PendingBatch?
    /// Set true when batch polling exits WITHOUT the batch reaching a terminal state (a transient
    /// network error streak, or the safety timeout). Signals callers to KEEP the pending batch (so it
    /// stays resumable) instead of deleting it, and tells pollBatchUntilComplete not to mark every
    /// still-processing file as failed. A completed batch always resets this to false.
    var batchPollInterrupted = false

    // MARK: What the submit path remembers after Stop has closed the journal (W16.bat3-fu2)

    /// Every server-side job THIS submission created, in creation order — the money count, kept somewhere
    /// `cancel()` cannot reach.
    ///
    /// `activePendingBatch.submittedChunkIds` is the same list, but it is the wrong place to count from on
    /// the one path that needs the number: `cancel()` nils `activePendingBatch`, and a Stop pressed
    /// mid-submit is precisely how `performBatchOCR`'s catch is reached, so counting there reported **0
    /// jobs created** on a batch that had already been billed for several. Appended by
    /// `recordSubmittedBatchChunk(_:)` — the one place a created job is first known — *before* its ID is
    /// validated or journaled, because a job whose ID could not be used is still a job that was paid for.
    /// Cleared at the top of `performBatchOCR`, so it never carries a previous run's total.
    var paidJobsCreatedThisSubmission: [String] = []
    /// The last thing `reportInterruptedPaidBatch(_:cancelRun:)` told the operator, or nil if it has not
    /// spoken since this submission began.
    ///
    /// The mutators explain their own failures precisely (W16.bat3-fu), but `performBatchOCR`'s catch then
    /// overwrote `statusMessage` with a generic summary — so the explanation was true at the mutator and
    /// gone by the time it reached the operator. Recording it here lets the summary lead with the cause
    /// instead of replacing it. Cleared alongside `paidJobsCreatedThisSubmission`.
    var lastPaidBatchInterruptionReport: String?
    /// The journal `cancel()` closed, kept ADDRESSABLE so a job created after the Stop can still be
    /// recorded in it (W16.bat5-fu).
    ///
    /// `paidJobsCreatedThisSubmission` above remembers the late job's ID in *memory*, which is enough to
    /// count it and warn about it — and not enough to do anything with it. A Gemini submission creates its
    /// server-side jobs one at a time, so a chunk created between `cancel()`'s snapshot and the Stop is
    /// billed with its ID written nowhere durable: the app can then neither cancel nor collect it, and the
    /// operator's only recourse is the provider console. This is an ADDRESS (identity), never a copy of the
    /// journal — the append re-reads the file and writes what is really there, so nothing that happened to
    /// the journal after Stop can be rolled back by a stale snapshot.
    ///
    /// Set by `cancel()` immediately before it nils `activePendingBatch`; cleared when a new submission
    /// installs a journal of its own. Consulted only while `activePendingBatch == nil`, and only after the
    /// on-disk journal is confirmed to BE this batch — see `appendChunkIdToClosedPaidBatchJournal(_:)`.
    var closedPaidBatchJournalAddress: ClosedPaidBatchJournalAddress?
    /// The exact batch whose already-fetched results are still being turned into PDFs. A Stop in this
    /// window must keep the journal even when server cancellation confirms: those PDFs have no durable
    /// completion record until `handleOCRResult` returns to the main actor. This is an identity, not a
    /// Boolean, so a late task from an older batch cannot make a newer batch's Stop retain the wrong file.
    /// `processBatchResults` sets and clears it around the full materialization window.
    var batchResultMaterializationAddress: ClosedPaidBatchJournalAddress?

    // MARK: Cancel-path seams (W16.bat2-fu — so the WIRING is testable, not just the rule)
    /// The in-flight server-side batch cancellation `cancel()` spawned, retained so a headless driver
    /// can await it (`BatchCancelWiringContract`). Production never reads it.
    ///
    /// ⚠️ NOT a supersession handle, despite looking like one: nothing cancels or clears it, so a
    /// cancellation spawned for run A can still complete during run B and write `statusMessage` +
    /// `checkForPendingBatch()` into it. Pre-existing — the unretained `Task {}` this replaced had exactly the
    /// same hazard — and tracked with the related message-ordering defect as **W16.bat6**. Do NOT "fix" it by
    /// cancelling this task: abandoning a server-side cancellation half-done is how a paid job stays alive
    /// while the operator is told it stopped.
    var batchCancellationTask: Task<Void, Never>?
    /// How `cancel()` obtains the provider's per-chunk canceller. The default builds the live batch
    /// client for the batch's own provider; the wiring driver swaps in a stub, which is what lets the
    /// whole Stop path be exercised with no network, no key and no cent. Instance-scoped on purpose —
    /// a global would leak between runs (cf. W16.cfg6).
    var makeBatchChunkCanceller: @MainActor (BatchContext) -> BatchChunkCanceller = {
        OCRProcessor.liveBatchChunkCanceller(for: $0)
    }
    /// How `cancel()` turns the journal it is *allowed* to delete into the act of deleting it.
    /// Injectable so the WIRING can be checked without deleting anything: `BatchCancelWiringContract`
    /// replaces the *doing* and asserts which journal was *asked for*. The body below is no longer beyond
    /// reach, though — since W16.bat2-fu2 the journal directory is redirectable under test, and
    /// `BatchJournalPathContract` (driver section 16) runs this exact closure against a real journal file in
    /// the harness's own temp directory. Neuter it to `{ }` and that section reddens.
    var makeBatchJournalDeleter: @MainActor (BatchCancellationJournal) -> (@MainActor () -> Void) = {
        journal in
        switch journal {
        case .paidBatchJournal: return { OCRProcessor.deletePendingBatch() }
        }
    }

    // MARK: - Batch Persistence

    struct PendingBatch: Codable {
        static let currentLifecycleVersion = 1

        var batchId: String
        let provider: LLMProvider
        let model: LLMModel
        let thinkingLevel: ThinkingLevel?
        let fileURLs: [URL]
        let outputDirectory: URL
        let enableTagging: Bool
        let enableCollectionSegmentation: Bool
        let sendPreviousImage: Bool
        let submittedAt: Date
        let confirmCollectionIDs: Bool
        let reviewDocumentSegmentation: Bool
        let customPrompt: String?
        let taggingMode: TaggingMode
        var savedDatingEnabled: Bool? = nil
        /// Nil identifies a legacy sorted-input fingerprint. Version 2 preserves input order because
        /// provider result IDs are index-based. Unknown versions fail closed without deleting the paid job.
        let fingerprintVersion: Int?
        /// Content fingerprint of this run's identity (ordered inputs for v2; sorted inputs only for
        /// legacy manifests) + destination + settings that change what lands on disk. Lets resume reject
        /// a torn/tampered job without stranding pre-v2 paid batches.
        let runFingerprint: String?
        /// Whether this run also emits a sized original image beside each PDF (dual output). Persisted at
        /// submit time so a resume after relaunch restores the SAME dual-output behavior the run was
        /// started with, rather than reading the live @AppStorage (which the user may have toggled since).
        /// Optional for backward-compat: a manifest written before this field decodes it as nil, and resume
        /// falls back to the live setting. NOT part of `runFingerprint` — a runtime knob, not run identity.
        let exportOriginals: Bool?

        /// Version 1 turns the old submit-once manifest into a durable paid-batch journal. Nil denotes a
        /// legacy manifest, whose comma-separated `batchId` remains readable exactly as before.
        var lifecycleVersion: Int?
        /// The run's OCR cascade (W41.app-ocr-cascade), so a resumed batch escalates to the route it was
        /// submitted with, never to whatever Settings hold now. Nil reads as off.
        var cascade: OCRCascade? = nil
        /// The settings layers as they resolved when the batch was submitted (W46.settings-layers): a record of
        /// what produced it, read by nothing that decides how the batch runs, so outside both fingerprints.
        var resolvedSettings: ResolvedSettingsSnapshot? = nil
        /// Ordered server-side job IDs acknowledged so far. Gemini can create several paid jobs for one
        /// local run; each ID is appended and atomically saved immediately after its create response.
        var submittedChunkIds: [String]
        /// Terminal chunks whose results have been completely materialized and durably associated with
        /// their source indices. A resume skips these instead of downloading/creating their PDFs again.
        var consumedChunkIds: [String]
        /// False while a multi-chunk submission is still being constructed. A crash in that window keeps
        /// every acknowledged ID recoverable without guessing whether an unacknowledged POST succeeded.
        var submissionComplete: Bool
        /// Per-file progress is journaled before a chunk is marked consumed. This closes the crash window
        /// where half a chunk had written PDFs but the old in-memory-only Set forgot them on relaunch.
        var completedResults: [String: OCRResult]
        var completedOutputPaths: [String: String]?
        /// SHA-256 over the complete v1 journal (excluding this field). It protects the evolving
        /// ID/result/output associations in addition to the legacy immutable run fingerprint.
        var lifecycleFingerprint: String?
        /// PDF work completed before the image batch was submitted. Image indices remain contiguous.
        var mixedPDFOutcomes: [MixedPDFOutcome]?
        var newspaperManifest: NewspaperBatch.Manifest? = nil
        var newspaperParts: [String: OCRResult]? = nil
        /// The batch's tree (W47.ct-processor-intake, `OCRProcessor.outputSubfolders`); nil reads as none.
        var outputSubfolders: [String: String]? = nil

        /// The run's segmenter and optional local-model partner, captured before submission.
        /// Older batches have no recorded choice and resume with Manual.
        var segmentationApproach: SegmentationApproach? = nil
        var segmentationPartner: SegmentationApproach? = nil
        var chatGPTWindowRoute: ChatGPTRoute? = nil
        var claudeWindowRoute: ClaudeWindowRoute? = nil
        var localWindowConnection: LocalSegmenter.Connection? = nil
        var segmentationWindows: [WindowKey: WindowAnswer]? = nil
        var segmentationAnswers: [String: SavedGapAnswer]? = nil
        /// W49.proc-s047-cover-select: the covers named in document review (`OCRProcessor.enclosureCoverChoices`).
        var enclosureCovers: [String: String]? = nil
        /// True after the poll ended and every OCR result and output path was recorded.
        var resultsCollected: Bool? = nil
        /// Links that could not be saved in the paid ledger when the provider returned the job ID.
        var paidRequestLinks: [String: UUID]? = nil
        /// Whether the run showed the whole-run page review (the Documents switch at Start), so Resume Batch skips it
        /// only when the user turned it off (owner call 30, W40.fix-processor-resume-reviews). Nil reads as on. A
        /// review choice, not run identity: outside both fingerprints.
        var reviewWholeRun: Bool? = nil
        /// W49.proc-resume-later-steps: automatic tagging answers kept across a crash or quit on a paid batch, keyed
        /// by `taggingProgressKey`. Outside both fingerprints (run progress after OCR, rewritten as it goes).
        var taggingProgress: [String: SavedSegmentTags]? = nil
        /// W49.proc-resume-later-steps: collection identification, Auto-date prefetches, and confirmed review answers
        /// kept across a crash or quit. Outside both fingerprints.
        var postOCRProgress: PostOCRResumeProgress? = nil
        /// S-275: recorded source file identities (volume/dev/inode + SHA-256) keyed by file index, covered
        /// by `lifecycleFingerprint` and verified on resume so a replacement archive at the same path is refused.
        var sourceIdentities: [String: SourceFileIdentity]? = nil

        var datingEnabled: Bool { savedDatingEnabled ?? (enableTagging && taggingMode.legacyDatingEnabled) }

        var usesWindowSegmentation: Bool {
            guard enableTagging || datingEnabled,
                  case .windows = SegmentationPlan.resolve(tagging: taggingMode,
                                                          approach: segmentationApproach ?? .manual,
                                                          datingEnabled: datingEnabled)
            else { return false }
            return true
        }

        /// True when the paid batch runs post-OCR stages whose LLM or review answers should survive a crash or quit
        /// (W49.proc-resume-later-steps), so the journal stays alive until `runPostOCRStages` finishes.
        var keepsPostOCRProgress: Bool {
            usesWindowSegmentation || enableTagging || datingEnabled || enableCollectionSegmentation
        }

        init(batchId: String, provider: LLMProvider, model: LLMModel, thinkingLevel: ThinkingLevel?,
             fileURLs: [URL], outputDirectory: URL, enableTagging: Bool,
             enableCollectionSegmentation: Bool = false, sendPreviousImage: Bool, submittedAt: Date,
             confirmCollectionIDs: Bool = false,
             reviewDocumentSegmentation: Bool = false, customPrompt: String? = nil,
             taggingMode: TaggingMode = .automatic, fingerprintVersion: Int? = 2,
             runFingerprint: String? = nil,
             exportOriginals: Bool? = nil,
             lifecycleVersion: Int? = nil,
             submittedChunkIds: [String]? = nil,
             consumedChunkIds: [String] = [],
             submissionComplete: Bool = true,
             completedResults: [String: OCRResult] = [:],
             completedOutputPaths: [String: String]? = nil,
             lifecycleFingerprint: String? = nil,
             mixedPDFOutcomes: [MixedPDFOutcome]? = nil) {
            self.batchId = batchId; self.provider = provider; self.model = model
            self.thinkingLevel = thinkingLevel; self.fileURLs = fileURLs
            self.outputDirectory = outputDirectory; self.enableTagging = enableTagging
            self.enableCollectionSegmentation = enableCollectionSegmentation
            self.sendPreviousImage = sendPreviousImage; self.submittedAt = submittedAt
            self.confirmCollectionIDs = confirmCollectionIDs
            self.reviewDocumentSegmentation = reviewDocumentSegmentation
            self.customPrompt = customPrompt
            self.taggingMode = taggingMode
            self.fingerprintVersion = fingerprintVersion
            self.runFingerprint = runFingerprint
            self.exportOriginals = exportOriginals
            self.lifecycleVersion = lifecycleVersion
            self.submittedChunkIds = submittedChunkIds ?? Self.parseChunkIDs(batchId)
            self.consumedChunkIds = consumedChunkIds
            self.submissionComplete = submissionComplete
            self.completedResults = completedResults
            self.completedOutputPaths = completedOutputPaths
            self.lifecycleFingerprint = lifecycleFingerprint
            self.mixedPDFOutcomes = mixedPDFOutcomes
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            batchId = try c.decode(String.self, forKey: .batchId)
            provider = try c.decode(LLMProvider.self, forKey: .provider)
            model = try c.decode(LLMModel.self, forKey: .model)
            thinkingLevel = try c.decodeIfPresent(ThinkingLevel.self, forKey: .thinkingLevel)
            fileURLs = try c.decode([URL].self, forKey: .fileURLs)
            outputDirectory = try c.decode(URL.self, forKey: .outputDirectory)
            enableTagging = try c.decode(Bool.self, forKey: .enableTagging)
            enableCollectionSegmentation = try c.decodeIfPresent(Bool.self, forKey: .enableCollectionSegmentation) ?? false
            sendPreviousImage = try c.decode(Bool.self, forKey: .sendPreviousImage)
            submittedAt = try c.decode(Date.self, forKey: .submittedAt)
            confirmCollectionIDs = try c.decodeIfPresent(Bool.self, forKey: .confirmCollectionIDs) ?? false
            reviewDocumentSegmentation = try c.decodeIfPresent(Bool.self, forKey: .reviewDocumentSegmentation) ?? false
            customPrompt = try c.decodeIfPresent(String.self, forKey: .customPrompt)
            taggingMode = try c.decodeIfPresent(TaggingMode.self, forKey: .taggingMode) ?? .automatic
            savedDatingEnabled = try c.decodeIfPresent(Bool.self, forKey: .savedDatingEnabled)
            fingerprintVersion = try c.decodeIfPresent(Int.self, forKey: .fingerprintVersion)
            runFingerprint = try c.decodeIfPresent(String.self, forKey: .runFingerprint)
            exportOriginals = try c.decodeIfPresent(Bool.self, forKey: .exportOriginals)
            lifecycleVersion = try c.decodeIfPresent(Int.self, forKey: .lifecycleVersion)
            submittedChunkIds = try c.decodeIfPresent([String].self, forKey: .submittedChunkIds)
                ?? Self.parseChunkIDs(batchId)
            consumedChunkIds = try c.decodeIfPresent([String].self, forKey: .consumedChunkIds) ?? []
            submissionComplete = try c.decodeIfPresent(Bool.self, forKey: .submissionComplete) ?? true
            completedResults = try c.decodeIfPresent([String: OCRResult].self, forKey: .completedResults) ?? [:]
            completedOutputPaths = try c.decodeIfPresent([String: String].self, forKey: .completedOutputPaths)
            lifecycleFingerprint = try c.decodeIfPresent(String.self, forKey: .lifecycleFingerprint)
            mixedPDFOutcomes = try c.decodeIfPresent([MixedPDFOutcome].self, forKey: .mixedPDFOutcomes)
            outputSubfolders = try c.decodeIfPresent([String: String].self, forKey: .outputSubfolders)
            segmentationApproach = try c.decodeIfPresent(SegmentationApproach.self, forKey: .segmentationApproach)
            segmentationPartner = try c.decodeIfPresent(SegmentationApproach.self, forKey: .segmentationPartner)
            chatGPTWindowRoute = try c.decodeIfPresent(ChatGPTRoute.self, forKey: .chatGPTWindowRoute)
            claudeWindowRoute = try c.decodeIfPresent(ClaudeWindowRoute.self, forKey: .claudeWindowRoute)
            localWindowConnection = try c.decodeIfPresent(LocalSegmenter.Connection.self, forKey: .localWindowConnection)
            segmentationWindows = try c.decodeIfPresent([WindowKey: WindowAnswer].self, forKey: .segmentationWindows)
            segmentationAnswers = try c.decodeIfPresent([String: SavedGapAnswer].self, forKey: .segmentationAnswers)
            enclosureCovers = try c.decodeIfPresent([String: String].self, forKey: .enclosureCovers)
            resultsCollected = try c.decodeIfPresent(Bool.self, forKey: .resultsCollected)
            paidRequestLinks = try c.decodeIfPresent([String: UUID].self, forKey: .paidRequestLinks)
            reviewWholeRun = try c.decodeIfPresent(Bool.self, forKey: .reviewWholeRun)
            newspaperManifest = try c.decodeIfPresent(NewspaperBatch.Manifest.self, forKey: .newspaperManifest)
            newspaperParts = try c.decodeIfPresent([String: OCRResult].self, forKey: .newspaperParts)
            cascade = try c.decodeIfPresent(OCRCascade.self, forKey: .cascade)
            // A record only: one this build cannot read never blocks resuming the paid batch.
            resolvedSettings = (try? c.decodeIfPresent(ResolvedSettingsSnapshot.self, forKey: .resolvedSettings)) ?? nil
            taggingProgress = (try? c.decodeIfPresent([String: SavedSegmentTags].self, forKey: .taggingProgress)) ?? nil
            postOCRProgress = (try? c.decodeIfPresent(PostOCRResumeProgress.self, forKey: .postOCRProgress)) ?? nil
            sourceIdentities = try c.decodeIfPresent([String: SourceFileIdentity].self, forKey: .sourceIdentities)
        }

        static func parseChunkIDs(_ value: String) -> [String] {
            value.split(separator: ",", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        var effectiveChunkIds: [String] {
            lifecycleVersion == Self.currentLifecycleVersion
                ? submittedChunkIds
                : Self.parseChunkIDs(batchId)
        }
    }






    // MARK: - Non-Batch Run Persistence

    /// Durable outcome of a multi-page PDF processed before the image subset. The exact output URL
    /// and original position let resume restore the full run without sending that PDF to image OCR.
    struct MixedPDFOutcome: Codable {
        let originalIndex: Int
        let sourceURL: URL
        let result: OCRResult
        let succeeded: Bool
        let outputURL: URL?
        var pdfLayerLogNotes: [String]? = nil
    }

    /// What a standard Process Files run froze at Start, so a resumed run applies it before rebuilding output or making
    /// another OCR call and relaunch-time UserDefaults and UI state cannot change the rest of an in-flight job: every
    /// setting, as the run's one `ResolvedRunConfig` (W49.proc-settings-config-unify), and what its file list gave it.
    /// Settings fields read and write `config` through the dynamic member lookup; nothing here keeps a second copy.
    ///
    /// The backend and destination a resume uses are the `PendingRun`'s own fields, the ones it checks the key against
    /// (`ResolvedRunConfig.resumed(identity:)`). An unknown schema version fails closed (the manifest is kept, not resumed).
    @dynamicMemberLookup
    struct PendingRunSnapshot: Codable {
        static let currentSchemaVersion = 2

        let schemaVersion: Int
        var config: ResolvedRunConfig

        /// Live Capture handoff metadata, parallel to `PendingRun.fileURLs` when populated.
        let preGroupedBoundaries: [Bool]
        let preGroupedTypes: [CaptureGroupType]
        let preGroupedQualities: [String?]
        let preGroupedYears: [Int?]
        let preGroupedMonths: [Int?]
        let preGroupedSubjects: [[String]]
        var preGroupedHistoricalDates: [ArchiveDate?]? = nil

        /// The run's per-page readers (W41.app-page-kind), so a resumed run reads each page with the reader it was
        /// planned for. Nil reads as none.
        var pageReaders: PageReaderPlan? = nil

        /// The institutional-computing bulk folder the run imports text from (W41.app-institutional-compute), reloaded on resume.
        /// Nil reads as none.
        var institutionalComputeFolder: String? = nil
        var chatGPTWindowRoute: ChatGPTRoute? = nil
        var claudeWindowRoute: ClaudeWindowRoute? = nil
        var localWindowConnection: LocalSegmenter.Connection? = nil

        /// The run's tree (W47.ct-processor-intake, `OCRProcessor.outputSubfolders`), so a resumed run files each output
        /// in the folder it began to. Nil reads as none: every output in the output folder.
        var outputSubfolders: [String: String]? = nil

        subscript<T>(dynamicMember keyPath: WritableKeyPath<ResolvedRunConfig, T>) -> T {
            get { config[keyPath: keyPath] }
            set { config[keyPath: keyPath] = newValue }
        }

        var passSourceTags: Bool { config.taggingMode == .copySource }
        var exportOriginals: Bool { config.outputImageFile }
        var visionTextProvider: LLMProvider? { config.visionText?.provider }
        var visionTextModel: LLMModel? { config.visionText?.model }
    }

    struct PendingRun: Codable {
        var facingSpreadDigest: String? = nil
        let provider: LLMProvider
        let model: LLMModel
        let thinkingLevel: ThinkingLevel?
        let fileURLs: [URL]
        let outputDirectory: URL
        let enableTagging: Bool
        let enableCollectionSegmentation: Bool
        let confirmCollectionIDs: Bool
        let reviewDocumentSegmentation: Bool
        let preOCRedInput: Bool
        let previousTextCharCount: Int
        let sendPreviousImage: Bool
        let customPrompt: String?
        let startedAt: Date
        let gatewayConfig: GatewayConfig?
        /// Per-file OCR result keyed by the file's index string. Stores EVERY completed result —
        /// INCLUDING failures (`text == nil`) — because `saveResultToPendingRun` is called for every
        /// finished file. Resume therefore treats a persisted failure as "already attempted" and does
        /// NOT re-OCR it in the main pass (`remainingIndices` keys off presence in this map, not on
        /// success); a failed file is re-OCR'd only by the explicit retry loops (`retryHighUseFailures`
        /// / interactive retry) after the main pass.
        var completedResults: [String: OCRResult]
        /// The EXACT output-PDF path this run assigned to each completed index (same index string key as
        /// `completedResults`), recorded in COMPLETION order in the original pass. Resume reuses these
        /// verbatim instead of re-deriving output paths in index order — re-derivation would swap the
        /// source→output association for two inputs sharing a base filename across folders (B7): the file
        /// on disk carries one source's OCR/tags but tagging would then stamp the other source's tags onto
        /// it. Optional for backward-compat: manifests written before this field decode it as nil, and
        /// resume falls back to the legacy index-order derivation ONLY for those legacy manifests.
        var completedOutputPaths: [String: String]? = nil
        /// Integrity fingerprint. Legacy manifests hash their sorted input set + a few flat settings;
        /// v2 manifests hash ordered inputs, all persisted/runtime configuration, and the evolving
        /// index→result/output associations. Optional only for pre-fingerprint backward compatibility.
        var runFingerprint: String? = nil
        /// Whether this run also emits a sized original image beside each PDF (dual output). Persisted so a
        /// resume restores the SAME dual-output behavior the run was started with instead of reading the
        /// live @AppStorage. Optional for backward-compat: a manifest written before this field decodes as
        /// nil and resume falls back to the live setting. Duplicated inside (and covered by) the v2
        /// runtime snapshot; retained here for legacy decoding.
        var exportOriginals: Bool? = nil
        /// The Local Agent (subscription-auth CLI) backend this run started with, or nil when the run
        /// uses an API key / gateway (the normal case). Additive + optional so a manifest written
        /// before this feature decodes byte-for-byte unchanged (absent → nil) and crash-resume of an
        /// in-flight run is untouched (Design decision 2 of the local-agent plan). Trailing/defaulted,
        /// exactly like the back-compat fields above. Covered by the v2 fingerprint when present.
        var localAgent: LocalAgentConfig? = nil
        /// Complete v2 runtime snapshot. Nil only for a manifest written by an older build; legacy resumes
        /// intentionally retain the historical live-setting fallback because the original values were
        /// never recorded and cannot be reconstructed.
        var runtimeConfig: PendingRunSnapshot? = nil
        var mixedPDFOutcomes: [MixedPDFOutcome]? = nil
        /// Nil when off. Reserve the original index on disk before each optional local read.
        var visionPhotoRetryIndices: [Int]? = nil
        /// W36.seg-opt-review: the window answers and the flagged-gap answers (keyed by the path of the page
        /// after the gap) so far, so a resume asks neither the model nor the user again. Outside the
        /// fingerprint: they are the run's own progress after OCR, rewritten as it goes, and only ever a
        /// proposal the user reviews before anything is written.
        var segmentationWindows: [WindowKey: WindowAnswer]? = nil
        var segmentationAnswers: [String: SavedGapAnswer]? = nil
        /// W49.proc-s047-cover-select: the covers named in document review, enclosure first-page path → cover
        /// first-page path ("" = left blank). Outside the fingerprint, like the gap answers: a review answer.
        var enclosureCovers: [String: String]? = nil
        /// The settings layers as they resolved when the run started (W46.settings-layers): a record of what
        /// produced it, read by nothing that decides how the run goes, so outside the fingerprint. A resume keeps it.
        var resolvedSettings: ResolvedSettingsSnapshot? = nil
        /// W49.proc-unified-pipeline-1: each automatically tagged segment's answers so far, keyed by
        /// `taggingProgressKey`, so a crash or quit during tagging does not buy them again. Outside the fingerprint for
        /// the reason the window answers are: the run's own progress after OCR, rewritten as it goes.
        var taggingProgress: [String: SavedSegmentTags]? = nil
        /// W49.proc-resume-later-steps: collection identification, Auto-date prefetches, and confirmed review answers
        /// kept across a crash or quit. Outside the fingerprint.
        var postOCRProgress: PostOCRResumeProgress? = nil
        /// Whether the run showed the whole-run page review (the Documents switch at Start), so Resume skips it only
        /// when the user turned it off (owner call 30, W40.fix-processor-resume-reviews). Nil reads as on. A review
        /// choice, not run identity: outside the fingerprint.
        var reviewWholeRun: Bool? = nil
        /// S-275: recorded source file identities (volume/dev/inode + SHA-256) keyed by file index, covered
        /// by `PendingRunIdentityV2` and verified on resume so a replacement archive at the same path is refused.
        var sourceIdentities: [String: SourceFileIdentity]? = nil
    }





    /// Tracks the active non-batch run for incremental saves. Nil when not running.
    var activePendingRun: PendingRun?

    /// In-memory snapshot of the CURRENT Process-Files run's parameters, captured at run start so the
    /// completion tail can log an accurate history entry (cost + counts) even on the paths that clear
    /// `activePendingRun` before the tail. Nil when not running; NEVER persisted (the history log itself
    /// lives in `ProcessingHistoryStore`). See `Models/ProcessingHistory.swift`.
    var activeRunHistory: RunHistorySnapshot?
    /// The run summary's line for the box and folder labels the last `recordContainerLabels` read through the gateway
    /// (W47.ct-label-cost); nil when it made no call.
    var containerLabelSpendNote: String?

    /// The settings layers frozen at this run's start (W46.settings-layers), copied into its pending run or batch.
    var activeResolvedSettings: ResolvedSettingsSnapshot?
    /// This start's collection record, until the run is committed and it is written; nil once written or on a resume.
    var activeRunToRecord: PendingCollectionRecord?



    @Published var pendingRunInfo: String?
    @Published var pendingRunDismissError: String?
    /// The backend the interrupted run recorded (W40.fix-processor-resume-run-key). `resumeRun` replays the
    /// record's own backend, so the Interrupted Run box asks for that backend's key, not the one the field holds.
    /// Set beside `pendingRunInfo` by `checkForPendingBatch`; nil when the record cannot be verified.
    @Published var pendingRunBackend: PendingRunBackend?

    enum PendingRunBackend: Equatable {
        case localAgent
        case appleVision
        case gateway(GatewayConfig)
        case direct(LLMProvider)
    }












    // MARK: - PDF Input Conversion



    // MARK: - Pre-OCRed PDF Processing







    // MARK: - Phase 1 (Batch): Batch OCR




    // MARK: - Phase 1: OCR


    // MARK: Sequential OCR (when previous text context is needed)


    // MARK: Parallel OCR (when no previous text context is needed)


    // MARK: Shared OCR helpers






    // MARK: - Retry High-Use Failures



    // MARK: - Phase 3: Tagging



    // MARK: - Live Capture phone tags (quality + date)











    // MARK: - Fully-manual segmentation + tagging (human mode)


    // MARK: Manual segmentation — derived state






    /// Finish is allowed only when every document has been tagged or removed (boxes/folders may remain).
    var manualSegCanFinish: Bool { manualSegTaggingRange == nil && manualSegRemainingDocCount == 0 }

    // MARK: Manual segmentation — UI intents











    // MARK: - Segment JSON


    // MARK: - Document Merging


    // MARK: - Phase 4: Collection Segmentation





    // MARK: - Document Segmentation Review








    // MARK: - Box/Folder Final Confirmation





    // MARK: - Failed OCR Retry





    // MARK: - Log

    // MARK: - Resolution Test


    // MARK: - Notifications



}
