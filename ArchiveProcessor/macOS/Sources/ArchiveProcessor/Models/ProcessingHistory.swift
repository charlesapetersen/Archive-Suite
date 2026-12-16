import Foundation
import ProcessorCore

// Processing history: a persistent log of completed Process-Files runs, so the operator can see
// what was processed, when, with which model, and roughly what it cost.
//
// Design notes:
// - "Cost" is computed from `CostEstimator` on each run's ACTUAL parameters (real file count, model,
//   batch mode, resolution, rotation/tagging settings). No provider returns per-call token usage, so
//   this is the SAME per-model pricing math the pre-run estimator shows — applied to what actually ran,
//   not a fixed 1,000-file sample. It is a close estimate of real spend, NOT a billed figure; the UI
//   labels it accordingly.
// - Storage: a JSON-encoded array under a single `DefaultsKeys` string
//   in UserDefaults (never the corpus, never a real file). The log is bounded (`maxRuns`) so it can't
//   grow without limit; the oldest entries drop off.
// - This records the **Process Files** pipeline only (the batch "run" with a file list + estimate).
//   Live Capture is a streaming session, not a file-count run, and lives behind the Tier-2 `Capture/`
//   path — session-level history would be a separate follow-up.

/// One completed Process-Files run, persisted for the processing-history view.
struct ProcessingRun: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    /// When the run started.
    var date: Date
    /// Provider display label (a direct provider, a gateway name, or the Local Agent CLI).
    var providerLabel: String
    /// Model display name (a gateway model id or Local Agent override when applicable).
    var modelName: String
    var fileCount: Int
    var succeeded: Int
    var failed: Int
    var batchMode: Bool
    /// Short human label for the pipeline path: "Standard" / "Batch" / "Pre-OCRed" / "Re-OCR PDF".
    var modeLabel: String
    /// USD, estimator-derived on the run's actual parameters (see file header). A close estimate, not billed.
    /// Includes what second readers spent on pages Gemini refused (W41.app-ocr-default-fu1).
    var cost: Double
    /// Pages Gemini refused that a second reader read (`OCRRefusalFallback`). Optional so a run recorded
    /// before this field still decodes.
    var secondReaderPages: Int? = nil
    /// Pages read by the reader their kind chose, or the user chose, instead of the run's model (W41.app-page-kind).
    /// Optional so an older record still decodes.
    var kindRoutedPages: Int? = nil
    /// Pages the agreement rule left as they were, rotation unsure (W46.rotation-default). Optional, as above.
    var rotationUnsurePages: Int? = nil
    /// Pages that probably read poorly (W46.post-read-quality-flag): Apple Vision read them with low confidence, or
    /// another reader's text disagreed with Vision's past its cut (W47.wh-read-flag-readers). Optional, as above.
    var readPoorlyPages: Int? = nil
    /// Pages that entered the newspaper layout stage, including its whole-page fallbacks.
    var newspaperPages: Int? = nil
    /// Image-reading requests made by those pages (regions, fills and fallbacks), across their recorded attempts.
    var newspaperRequests: Int? = nil
    /// Box and folder label requests through the gateway (including failed attempts); their charge is in `cost`.
    var labelReads: Int? = nil
    /// Pages whose optional local Ovis photo reread failed and kept Apple Vision's text (W49.proc-s073-check).
    var failedPhotoRereadPages: Int? = nil
    var stageSummaries: [String]? = nil
    /// Label-confirmation decisions, without source filenames or label text.
    var boxFolderReview: [BoxFolderReviewDecision]? = nil
}

/// Parameters captured at the START of a Process-Files run so the pipeline's completion tails can
/// record an accurate history entry regardless of which terminal path they take (some paths clear
/// `activePendingRun` before the tail, so the config can't be read back there). Purely in-memory.
struct RunHistorySnapshot {
    let startedAt: Date
    let provider: LLMProvider
    let gatewayConfig: GatewayConfig?
    /// The subscription-authenticated CLI that actually produced this run, if any.
    let localAgent: LocalAgentConfig?
    /// Upstream family for a gateway run (drives the estimator's image-token math); nil when not a gateway.
    let imageTokenProvider: LLMProvider?
    let model: LLMModel
    /// A direct LLM used only after Apple Vision transcribed the image locally. Kept separate from
    /// `model` so history never prices the Vision leg as a cloud image request.
    let visionTextProvider: LLMProvider?
    let visionTextModel: LLMModel?
    let batchMode: Bool
    let enableTagging: Bool
    let enableCollectionSegmentation: Bool
    let preOCRedInput: Bool
    let reOCRMultiPagePDF: Bool
    let mixedReOCR: Bool
    let sendPreviousImage: Bool
    let contextCharCount: Int
    let imageScale: Double
    let rotationMode: RotationMode
    var fileCount: Int
    var autoDateOnly = false
    var datingEnabled = true
    /// The dating route's image switch and whether this run reads catalogue facts, for the estimate (W49.proc-fix-s041).
    var dateImageEveryDocument = false
    var readsCatalogueFacts = false
    var namesCallShare = 0.0
    var classifyPreOCRedInput: Bool? = nil
    /// Multi-page PDFs among `fileCount` and their total pages. Those pages go to `model` directly, one
    /// call each, so they are priced apart from the image subset (never at batch rates).
    var pdfFileCount: Int = 0
    var pdfPageCount: Int = 0
    /// The settings run id and the output folder, for the money ledger's line (W46.settings-ledger); nil on a resume
    /// of a run that predates the frozen settings.
    var ledgerRunID: UUID? = nil
    var outputDirectory: URL? = nil
    /// The multi-page PDFs among the files, and whether they have all been read (a mixed run's PDF half is read
    /// before its images; a resume starts after it). What a run that ends early has spent is priced from these.
    var pdfSources: [URL] = []
    var pdfHalfRead = false
    /// Additional region and fill requests already reserved for a paid newspaper batch. Kept independently of
    /// completed jobs, since the provider may bill requests whose parts have not arrived or aggregated yet.
    var newspaperBatchExtraCost: Double = 0
    /// Runtime-only completed region charges, including reads whose result Stop discards.
    var newspaperSpend = NewspaperReadingSpend()
    /// Box and folder label requests through the gateway, each at `ContainerLabelCapture.charge`. In
    /// the history's cost; the ledger has them on a line of their own (`recordContainerLabels`), so `spentSoFar` and
    /// the ledger's share of `makeRun` leave them out.
    var labelCalls = 0
    var labelDollars: Double = 0
    var boxFolderReview: [BoxFolderReviewDecision]? = nil

    mutating func setNamesEstimate(taggingMode: TaggingMode, setting: (SettingsKey) -> SettingsValue?) {
        namesCallShare = EntityRunPolicy.estimatedCallShare(
            taggingMode: taggingMode, gateway: gatewayConfig, usesLocalAgent: localAgent != nil,
            usesVision: provider == .appleVision, setting: setting)
    }

    /// Reserve all expanded batch requests beyond the original request the base estimate already counts.
    /// Each crop keeps its original page's previous-image context; batch discounts apply to these requests only.
    mutating func reserveNewspaperBatch(_ manifest: NewspaperBatch.Manifest?) {
        guard batchMode, localAgent == nil, gatewayConfig == nil else {
            newspaperBatchExtraCost = 0
            return
        }
        newspaperBatchExtraCost = (manifest?.pages ?? []).filter(\.isExpanded).reduce(0) { total, page in
            let price = PageKindRouting.pagePrice(model, imageScale: imageScale,
                sendPreviousImage: sendPreviousImage && page.fileIndex > 0, contextCharCount: 0)
            return total + Double(max(0, page.requestIDs.count - 1)) * price * model.batchDiscount
        }
    }

    /// Cost of this run using the exact same per-model math the pre-run estimator uses: the image subset
    /// at the standard or batch total picked by `batchMode`, plus any direct PDF pages at standard.
    var estimatedCost: Double {
        // A Local Agent consumes the operator's CLI subscription, never this app's API budget.
        guard localAgent == nil else { return 0 }
        let pdfPages = pdfPageCount > 0 ? CostEstimator.estimateDirectPDFPages(
            pageCount: pdfPageCount, model: model, imageScale: imageScale, rotationMode: rotationMode,
            useGateway: gatewayConfig != nil, imageTokenProvider: imageTokenProvider,
            gatewayRotation: gatewayRotation) : nil
        let images = imageEstimate(count: max(0, fileCount - pdfFileCount))
        return CostEstimator.runTotal(images: images, directPDFPages: pdfPages, batch: batchMode) + newspaperBatchExtraCost
    }

    func imageEstimate(count: Int) -> CostEstimate? {
        guard count > 0, localAgent == nil else { return nil }
        let costModel = visionTextModel ?? model
        return CostEstimator.estimate(
            fileCount: count,
            model: costModel,
            enableTagging: enableTagging,
            enableCollectionSegmentation: enableCollectionSegmentation,
            preOCRedInput: preOCRedInput,
            sendPreviousImage: sendPreviousImage,
            contextCharCount: contextCharCount,
            imageScale: imageScale,
            rotationMode: rotationMode,
            useGateway: gatewayConfig != nil,
            imageTokenProvider: imageTokenProvider,
            visionTextOnly: visionTextModel != nil,
            classifyPreOCRedInput: classifyPreOCRedInput,
            gatewayRotation: gatewayRotation,
            measuredRoute: visionTextModel == nil
                && DateRoute.measuredRoute(gateway: gatewayConfig, usesLocalAgent: localAgent != nil),
            dateImageEveryDocument: dateImageEveryDocument,
            readsCatalogueFacts: readsCatalogueFacts,
            namesCallShare: namesCallShare,
            oneMetadataCall: UnifiedMetadata.applies(gateway: gatewayConfig),
            autoDateOnly: autoDateOnly, datingEnabled: datingEnabled
        )
    }

    /// What a run that ends before its success tail has spent (W46.settings-ledger-more): the estimate for the pages
    /// it read (`readSources`, a job with a result or a failure; the PDF half whole once read), plus their second
    /// and routed readers and additional newspaper region/fill/fallback requests. Overcounts a page that failed
    /// before any call, the safe side for a monthly limit. A paid batch retains its entire region reserve even
    /// when no original page has aggregated: these requests are paid independently of local result collection.
    func spentSoFar(readSources: Set<URL>, secondReaders: [SecondReader] = [],
                    pageReaders: [PageReaderRecord] = [], layouts: [NewspaperLayoutRecord] = [],
                    extraProviderRequests: Int = 0) -> Double {
        var part = self
        let pdfRead = pdfHalfRead ? pdfSources : pdfSources.filter { readSources.contains($0) }
        let images = min(readSources.subtracting(pdfSources).count, max(0, fileCount - pdfFileCount))
        part.pdfFileCount = pdfRead.count
        part.pdfPageCount = pdfHalfRead ? pdfPageCount : Self.directPDFPageCount(pdfRead)
        part.fileCount = pdfRead.count + images
        let unreported = newspaperSpend.unreported(layouts: layouts, baseSources: readSources,
                                                   allPDFPagesRead: pdfHalfRead)
        let extraRequestsCost = extraProviderRequestCost(count: extraProviderRequests)
        guard part.fileCount > 0 || newspaperBatchExtraCost > 0 || !secondReaders.isEmpty
                || !pageReaders.isEmpty || !layouts.isEmpty || unreported > 0 || extraRequestsCost > 0 else { return 0 }
        let base = part.fileCount > 0 ? part.estimatedCost : newspaperBatchExtraCost
        let extra = secondReaders.reduce(0) { $0 + ($1.estimatedCost ?? 0) }
            + pageReaders.filter(\.isRouted).reduce(0) { $0 + ($1.estimatedCost ?? 0) - ($1.replacedCost ?? 0) }
            + layouts.reduce(0) { $0 + (newspaperBatchExtraCost > 0
                ? ($1.standardFallbackCost ?? 0) : ($1.estimatedExtraCost ?? 0)) }
            + extraRequestsCost
        return max(0, base + extra + unreported)
    }

    /// Cost of additional provider requests made by the run's own model beyond the one base request per page
    /// (e.g. a Qwen loop/cut-off reread where `providerRequestCount == 2`, S-279).
    private func extraProviderRequestCost(count: Int) -> Double {
        guard count > 0, localAgent == nil, gatewayConfig == nil, visionTextModel == nil, !preOCRedInput else { return 0 }
        return Double(count) * PageKindRouting.pagePrice(
            model, imageScale: imageScale, sendPreviousImage: sendPreviousImage, contextCharCount: contextCharCount)
    }

    /// The run's rotation calls went to the gateway's model (W46.rotation-default).
    private var gatewayRotation: Bool {
        !preOCRedInput && LLMRotationDetector.callsGateway(mode: rotationMode, gateway: gatewayConfig, usesLocalAgent: false)
    }

    /// Page total for the multi-page PDFs a run re-OCRs. A PDF that can no longer be read counts as 2
    /// pages, the fewest a multi-page PDF can have.
    static func directPDFPageCount(_ urls: [URL]) -> Int {
        urls.reduce(0) { $0 + (PDFToImageConverter.multiPagePDFPageCount($1) ?? 2) }
    }

    var providerLabel: String {
        if let localAgent { return localAgent.provenanceDisplayName }
        if let visionTextProvider { return "Apple Vision + \(visionTextProvider.rawValue)" }
        return gatewayConfig?.displayName ?? provider.rawValue
    }

    var modelName: String {
        if let localAgent { return localAgent.provenanceModelName }
        return visionTextModel.map { "Vision + \($0.displayName)" } ?? model.displayName
    }

    var modeLabel: String {
        if mixedReOCR { return "Mixed PDF + images" }
        if reOCRMultiPagePDF { return "Re-OCR PDF" }
        if preOCRedInput { return "Pre-OCRed" }
        return batchMode ? "Batch" : "Standard"
    }

    /// Build the persisted record for this run given its final success count. `failed` is derived so
    /// succeeded + failed always equals the file count (a run either produces output or is a failure).
    /// `secondReaders` are the run's pages a second reader read; their own estimated cost is added to the run's.
    /// `pageReaders` are the run's per-page reader records (W41.app-page-kind); a page read by another model than the
    /// run's adds that model's page price less the run model's. `layouts` adds the newspaper requests beyond
    /// the one whole-page request already counted by the base or second-reader estimate.
    func makeRun(succeeded: Int, secondReaders: [SecondReader] = [], pageReaders: [PageReaderRecord] = [],
                 rotationUnsure: Int = 0, readPoorly: Int = 0, layouts: [NewspaperLayoutRecord] = [],
                 failedPhotoRereads: Int = 0, extraProviderRequests: Int = 0) -> ProcessingRun {
        let ok = max(0, min(succeeded, fileCount))
        let secondReaderCost = secondReaders.reduce(0) { $0 + ($1.estimatedCost ?? 0) }
        let routed = pageReaders.filter(\.isRouted)
        let routedCost = routed.reduce(0) { $0 + ($1.estimatedCost ?? 0) - ($1.replacedCost ?? 0) }
        // Batch region/fill requests are already in estimatedCost's reserve. Only its unbatched whole-page
        // fallbacks are additional; synchronous runs still add every extra reading recorded by their layout.
        let layoutCost = layouts.reduce(0) { $0 + (newspaperBatchExtraCost > 0
            ? ($1.standardFallbackCost ?? 0) : ($1.estimatedExtraCost ?? 0)) }
        let extraRequestsCost = extraProviderRequestCost(count: extraProviderRequests)
        return ProcessingRun(
            date: startedAt,
            providerLabel: providerLabel,
            modelName: modelName,
            fileCount: fileCount,
            succeeded: ok,
            failed: fileCount - ok,
            batchMode: batchMode,
            modeLabel: modeLabel,
            cost: max(0, estimatedCost + secondReaderCost + routedCost + layoutCost + extraRequestsCost
                      + newspaperSpend.unreported(layouts: layouts, baseSources: nil)) + labelDollars,
            secondReaderPages: secondReaders.isEmpty ? nil : secondReaders.count,
            kindRoutedPages: routed.isEmpty ? nil : routed.count,
            rotationUnsurePages: rotationUnsure > 0 ? rotationUnsure : nil,
            readPoorlyPages: readPoorly > 0 ? readPoorly : nil,
            newspaperPages: layouts.isEmpty ? nil : layouts.count,
            newspaperRequests: layouts.isEmpty ? nil : layouts.reduce(0) { $0 + $1.requests },
            labelReads: labelCalls > 0 ? labelCalls : nil,
            failedPhotoRereadPages: failedPhotoRereads > 0 ? failedPhotoRereads : nil,
            boxFolderReview: boxFolderReview
        )
    }
}

extension RunHistorySnapshot {
    /// Build a history snapshot for a RESUMED non-batch run. V2 callers pass values restored from the
    /// immutable runtime snapshot; legacy callers pass the historical live-setting fallbacks because old
    /// manifests never recorded them. `fileCount` is the WHOLE run: resume never
    /// re-charges files already completed, but the recorded cost is the full run's estimate, matching the
    /// pre-run pane the operator saw. Tagging is keyed off the supplied effective mode.
    init(resuming run: OCRProcessor.PendingRun, taggingMode: TaggingMode,
         rotationMode: RotationMode, imageScale: Double, imageTokenProvider: LLMProvider?) {
        let dating = run.runtimeConfig?.config.datingEnabled ?? (run.enableTagging && taggingMode.legacyDatingEnabled)
        self.init(
            startedAt: run.startedAt,
            provider: run.provider,
            gatewayConfig: run.gatewayConfig,
            localAgent: run.localAgent,
            imageTokenProvider: run.gatewayConfig != nil ? imageTokenProvider : nil,
            model: run.model,
            visionTextProvider: run.runtimeConfig?.visionTextProvider,
            visionTextModel: run.runtimeConfig?.visionTextModel,
            batchMode: false,
            enableTagging: (run.enableTagging && taggingMode.llmTags) || dating,
            enableCollectionSegmentation: run.enableCollectionSegmentation,
            preOCRedInput: run.preOCRedInput,
            reOCRMultiPagePDF: false,
            mixedReOCR: run.mixedPDFOutcomes != nil,
            sendPreviousImage: run.sendPreviousImage,
            contextCharCount: run.previousTextCharCount,
            imageScale: imageScale,
            rotationMode: rotationMode,
            fileCount: run.fileURLs.count + (run.mixedPDFOutcomes?.count ?? 0),
            autoDateOnly: dating && !taggingMode.llmTags,
            datingEnabled: dating,
            pdfFileCount: run.mixedPDFOutcomes?.count ?? 0,
            pdfPageCount: Self.directPDFPageCount(run.mixedPDFOutcomes?.map(\.sourceURL) ?? []),
            ledgerRunID: run.resolvedSettings?.runID,
            outputDirectory: run.outputDirectory,
            pdfSources: run.mixedPDFOutcomes?.map(\.sourceURL) ?? [],
            pdfHalfRead: run.mixedPDFOutcomes != nil
        )
        dateImageEveryDocument = run.resolvedSettings?.values[SettingsKey.dateImageEveryDocument.rawValue]?
            .value.bool ?? false
        readsCatalogueFacts = !run.preOCRedInput
        classifyPreOCRedInput = ((run.enableTagging || dating) && taggingMode != .copySource) || run.enableCollectionSegmentation
        setNamesEstimate(taggingMode: taggingMode) { run.resolvedSettings?.values[$0.rawValue]?.value }
    }

    /// Build a history snapshot for a RESUMED batch run from its persisted manifest plus the live
    /// image-scale + rotation mode. A batch run is never a gateway run (the gateway path forces
    /// `batchMode = false`) and carries no previous-text context, so those inputs are fixed.
    init(resuming batch: OCRProcessor.PendingBatch, rotationMode: RotationMode, imageScale: Double) {
        let dating = batch.datingEnabled
        self.init(
            startedAt: batch.submittedAt,
            provider: batch.provider,
            gatewayConfig: nil,
            localAgent: nil,
            imageTokenProvider: nil,
            model: batch.model,
            visionTextProvider: nil,
            visionTextModel: nil,
            batchMode: true,
            enableTagging: (batch.enableTagging && batch.taggingMode.llmTags) || dating,
            enableCollectionSegmentation: batch.enableCollectionSegmentation,
            preOCRedInput: false,
            reOCRMultiPagePDF: false,
            mixedReOCR: batch.mixedPDFOutcomes != nil,
            sendPreviousImage: batch.sendPreviousImage,
            contextCharCount: 0,
            imageScale: imageScale,
            rotationMode: rotationMode,
            fileCount: batch.fileURLs.count + (batch.mixedPDFOutcomes?.count ?? 0),
            autoDateOnly: dating && !batch.taggingMode.llmTags,
            datingEnabled: dating,
            pdfFileCount: batch.mixedPDFOutcomes?.count ?? 0,
            pdfPageCount: Self.directPDFPageCount(batch.mixedPDFOutcomes?.map(\.sourceURL) ?? []),
            ledgerRunID: batch.resolvedSettings?.runID,
            outputDirectory: batch.outputDirectory,
            pdfSources: batch.mixedPDFOutcomes?.map(\.sourceURL) ?? [],
            pdfHalfRead: batch.mixedPDFOutcomes != nil
        )
        readsCatalogueFacts = true
        setNamesEstimate(taggingMode: batch.taggingMode) { batch.resolvedSettings?.values[$0.rawValue]?.value }
        reserveNewspaperBatch(batch.newspaperManifest)
    }
}

/// Durable, bounded log of completed Process-Files runs (JSON in UserDefaults; never the corpus).
final class ProcessingHistoryStore: ObservableObject, @unchecked Sendable {
    static let shared = ProcessingHistoryStore()

    /// Most-recent run first.
    @Published private(set) var runs: [ProcessingRun] = []

    /// Cap so the log can't grow without bound; the oldest runs drop off once exceeded.
    static let maxRuns = 200

    /// Backing store. Production uses `.standard`; the headless self-test injects a throwaway suite so it
    /// never touches the operator's real history (see `ProcessingHistoryTestDriver`).
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// Append a finished run (newest-first) and persist. Trims to `maxRuns`.
    func record(_ run: ProcessingRun) {
        runs.insert(run, at: 0)
        if runs.count > Self.maxRuns {
            runs.removeLast(runs.count - Self.maxRuns)
        }
        persist()
    }

    func clear() {
        runs = []
        persist()
    }

    var totalCost: Double { runs.reduce(0) { $0 + $1.cost } }
    var totalFiles: Int { runs.reduce(0) { $0 + $1.fileCount } }

    // MARK: - Persistence

    private func persist() {
        guard let data = try? JSONEncoder().encode(runs) else { return }
        defaults.set(data, forKey: DefaultsKeys.processingHistory)
    }

    private func load() {
        guard let data = defaults.data(forKey: DefaultsKeys.processingHistory),
              let decoded = try? JSONDecoder().decode([ProcessingRun].self, from: data) else { return }
        runs = decoded
    }
}
