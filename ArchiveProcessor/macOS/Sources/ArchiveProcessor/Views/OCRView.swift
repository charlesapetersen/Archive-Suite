import SwiftUI
import ArchiveCoreUI
import UniformTypeIdentifiers
import PDFKit
import ImageIO
import ArchiveCore
import ProcessorCore

struct OCRView: View {
    // MARK: - State
    /// Shared processor (injected so the Live Capture tab can stage files into this view).
    @ObservedObject var processor: OCRProcessor
    @ObservedObject var capture: CaptureSession
    let isActive: Bool
    /// False while Scanned PDFs is shown: this view stays mounted underneath, and the menu commands it answers even
    /// from Live Capture (Setup Wizard…, Import Institutional Compute Text…) are then Scanned PDFs' to handle (S-340).
    let inArchivalPhotos: Bool

    // Persisted via @AppStorage (UserDefaults)
    @AppStorage(DefaultsKeys.hideSetupWizardCard) private var hideSetupWizardCard = false
    @AppStorage(DefaultsKeys.splitFacingPages) private var splitFacingPages = false
    @AppStorage(DefaultsKeys.facingSpreadOrder) private var facingSpreadOrder: FacingSpread.Order = .leftToRight
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.selectedThinking) private var selectedThinking: ThinkingLevel = .low
    @AppStorage(DefaultsKeys.ocrPostCorrection) private var ocrPostCorrection = false
    @AppStorage(DefaultsKeys.batchMode) private var batchMode: Bool = false
    @AppStorage(DefaultsKeys.preOCRedInput) private var preOCRedInput: Bool = false
    @AppStorage(DefaultsKeys.skipAlreadyProcessed) private var skipAlreadyProcessed: Bool = false
    @AppStorage(DefaultsKeys.enableCollectionSegmentation) private var enableCollectionSegmentation: Bool = false
    @AppStorage(DefaultsKeys.confirmCollectionIDs) private var confirmCollectionIDs: Bool = false
    @AppStorage(DefaultsKeys.taggingModeRaw) private var taggingModeRaw: String = TaggingMode.automatic.rawValue
    @AppStorage(DefaultsKeys.datingEnabled) private var savedDatingEnabled: Bool?
    private var datingEnabled: Bool { TaggingMode.datingPreference(savedDatingEnabled, taggingRaw: taggingModeRaw) }
    private var taggingMode: TaggingMode { TaggingMode.fromPreference(taggingModeRaw) }
    @AppStorage(DefaultsKeys.segmentationApproach) private var segmentationApproachRaw: String =
        SegmentationApproach.defaultApproach.rawValue
    @AppStorage(DefaultsKeys.localSegmenterPartner) private var localSegmenterPartner = ""
    @ObservedObject private var documentBreaks = ManagedSpecialist.segmenter
    @AppStorage(DefaultsKeys.localSegmenterBaseURL) private var localSegmenterServer = LocalSegmenter.defaultBaseURL
    @AppStorage(DefaultsKeys.localSegmenterModelID) private var localSegmenterModelID = LocalSegmenter.defaultModelID
    @AppStorage(DefaultsKeys.segmentationClaudeRoute) private var segmentationClaudeRoute: ClaudeRoute = .apiKey
    @AppStorage(DefaultsKeys.segmentationChatGPTRoute) private var breakRoute: ChatGPTRoute = .apiKey
    @AppStorage(DefaultsKeys.overrideBreakConnection) private var overrideConnection = false
    private var segmentationChatGPTRoute: ChatGPTRoute {
        overrideConnection ? breakRoute : (useLocalAgent && localAgentTool == .codex ? .codexCLI : .apiKey)
    }
    /// Who segments with the current settings (W36.seg-opt-review).
    private var segmentationPlan: SegmentationPlan {
        SegmentationPlan.resolve(tagging: isMigrationIntake ? .none : taggingMode,
                                 approach: visionLocalAutoDate ? .manual
                                     : SegmentationApproach(rawValue: segmentationApproachRaw) ?? .defaultApproach,
                                 datingEnabled: !isMigrationIntake && datingEnabled)
    }
    /// Which keys / `claude` the segmentation approaches can use; read on appear and on a key change, never
    /// while rendering.
    @State private var segmentationRoutes = SegmentationRoutes.none
    @State private var checkingCodexSignIn = false
    /// Re-renders the estimate once OpenRouter's prices and listing have been read (W41.app-openrouter-unmeasured).
    @State private var openRouterListingRead = 0
    @AppStorage(OpenRouterListing.defaultsKey) private var openRouterListingData: Data?
    /// W46.training-optout-run: what Start says before it runs a way the collection's "must not train" switch hides.
    @State private var trainingWarning: String?
    @State private var monthlyLimitWarning: String?
    @AppStorage(DefaultsKeys.rotationModeRaw) private var rotationModeRaw: String = RotationMode.standard.rawValue
    private var rotationMode: RotationMode { RotationMode(rawValue: rotationModeRaw) ?? .standard }
    @AppStorage(DefaultsKeys.ocrWorkerCount) private var ocrWorkerCount: Int = 4
    /// Derived for compatibility with existing pipeline flags.
    private var enableTagging: Bool { taggingMode.enablesTagging }
    private var classifyPreOCRedInput: Bool { enableTagging || datingEnabled || enableCollectionSegmentation }
    private var hasCaptureGrouping: Bool { captureBoundaries.count == droppedFiles.count && !droppedFiles.isEmpty }

    private var windowSegmentationSpec: ApproachSpec? {
        guard !droppedFiles.isEmpty, !isMigrationIntake, !isPDFOnlyReOCR, preOCRedInput || !hasCaptureGrouping,
              case .windows(let approach) = segmentationPlan,
              let options = SegmentationOptionsStore.shared else { return nil }
        // Pre-OCRed inputs still go through the window stage. A pure PDF rebuild and staged photos
        // that already have their boundaries skip it.
        let partner = SegmentationApproach(rawValue: localSegmenterPartner).flatMap {
            approach == .local && SegmentationOptions.partnerApproaches.contains($0) ? $0 : nil
        }
        return try? options.spec(for: approach, partner: partner)
    }

    private var activeChatGPTWindowRoute: ChatGPTRoute? {
        guard windowSegmentationSpec?.voters.contains(where: { $0.provider == .openai }) == true else { return nil }
        return segmentationChatGPTRoute
    }

    private var segmentationCredentialIssue: String? {
        guard let spec = windowSegmentationSpec else { return nil }
        #if DEBUG
        // The injected test transport handles the whole window request without provider credentials.
        if processor.windowTransportOverride != nil { return nil }
        #endif
        var routes = segmentationRoutes
        routes.claudeRoute = segmentationClaudeRoute
        routes.chatGPTRoute = segmentationChatGPTRoute
        routes.hasClaudeCLI = claudeBinary != nil
        routes.hasCodexCLI = CodexWindowTransport.binaryPath() != nil
        return WindowStageTransport.credentialIssue(spec, routes: routes)?.description
    }

    private var localSegmentationIssue: String? {
        guard windowSegmentationSpec?.voters.contains(where: { $0.provider == .local }) == true else { return nil }
        if localSegmenterServer.trimmingCharacters(in: .whitespaces).isEmpty,
           LocalSegmenter.modelID() == LocalSegmenter.defaultModelID, documentBreaks.state != .installed {
            return documentBreaks.supported ? LocalSegmenter.setupHint : LocalSegmenter.startHint
        }
        return segmentationRoutes.localModelUnavailableReason
    }
    /// A mixed drop tags the images while the multi-page PDFs are rebuilt without tags.
    private var hasMixedReOCR: Bool {
        droppedHasMultiPagePDF && !preOCRedInput
            && droppedFiles.contains { !PDFToImageConverter.isMultiPagePDF($0) }
    }
    private var isPDFOnlyReOCR: Bool { droppedHasMultiPagePDF && !preOCRedInput && !hasMixedReOCR }
    @AppStorage(DefaultsKeys.reviewDocumentSegmentation) private var reviewDocumentSegmentation: Bool = true
    @AppStorage(DefaultsKeys.reviewAllProposedBoundaries) private var reviewAllProposedBoundaries = false
    @AppStorage(DefaultsKeys.sendPreviousImage) private var sendPreviousImage: Bool = false
    @AppStorage(DefaultsKeys.tagVocabulary) private var tagVocabulary: String = ""
    @AppStorage(DefaultsKeys.customOCRPrompt) private var customOCRPrompt: String = ""
    @AppStorage(DefaultsKeys.mergeDocuments) private var mergeDocuments: Bool = false
    @AppStorage(DefaultsKeys.imageResolutionPercent) private var imageScale: Double = 100
    @AppStorage(DefaultsKeys.outputImageFile) private var outputImageFile: Bool = false   // two files (PDF + image) vs one (PDF only)

    // Gateway mode (persisted)
    @AppStorage(DefaultsKeys.useGateway) private var useGateway: Bool = false
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalServer = false
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @ObservedObject private var managedOCR = ManagedLocalOCR.shared
    @State private var confirmOCRDownload = false
    private var gatewayReadsOnThisMac: Bool {
        ManagedOCRModel(rawValue: gatewayManagedModel) != nil
            || GatewayConfig.customReadsOnThisMac(localModel: gatewayLocalServer, baseURL: gatewayBaseURL)
    }
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL: String = ""
    @AppStorage(DefaultsKeys.gatewayModelID) private var gatewayModelID: String = ""
    @AppStorage(DefaultsKeys.gatewayDisplayName) private var gatewayDisplayName: String = ""
    @AppStorage(DefaultsKeys.gatewayInputCost) private var gatewayInputCost: Double = -1
    @AppStorage(DefaultsKeys.gatewayOutputCost) private var gatewayOutputCost: Double = -1
    @AppStorage(DefaultsKeys.gatewayUpstreamProvider) private var gatewayUpstreamProvider: LLMProvider = .anthropic

    // Local Agent CLI backend (persisted; mutually exclusive with the gateway)
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent: Bool = false
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.localAgentModel) private var localAgentModel: String = ""
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    @ObservedObject private var claudeUsage = ClaudeCLIUsage.shared
    /// Re-renders when the login-shell CLI scan lands after this view mounted (S-355).
    @ObservedObject private var agentDiscovery = LocalAgentDiscovery.Observer.shared

    private var claudeBinary: String? {
        ClaudeCLIBilling.binaryPath(tool: localAgentTool, override: localAgentBinaryPath)
    }

    private var localAgentBinary: String? {
        LocalAgentClient.resolveBinaryPath(tool: localAgentTool, override: localAgentBinaryPath)
    }
    // Apple Vision is the no-key, on-device backend selected in Settings.
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision: Bool = false
    @State private var systemReaderAvailable: Bool?
    @AppStorage(DefaultsKeys.visionUseLLMJudgment) private var visionUseLLMJudgment: Bool = false
    @AppStorage(DefaultsKeys.ocrCascadeRoute) private var ocrCascadeRoute: String = ""
    @AppStorage(DefaultsKeys.ocrCascadeOnDisagreement) private var ocrCascadeOnDisagreement: Bool = false
    @AppStorage(DefaultsKeys.wizardReadingAssignment) private var wizardReadingAssignment = ""
    @AppStorage(DefaultsKeys.ocrPageKindRouting) private var ocrPageKindRouting: Bool = false
    /// W41.app-page-kind — each dropped image's kind and the reader it chose.
    @StateObject private var pageKinds = PageKindStore()
    /// W41.app-institutional-compute — the institutional-computing bulk folder the next run takes text from; chosen per run.
    @State private var institutionalComputeImport: InstitutionalComputeImport?

    /// The model for the current provider, read live from the shared store so a change made in the
    /// Settings window updates this window's cost estimate — and the model a run launches with —
    /// immediately, exactly like the `@AppStorage` settings above. (Never re-introduce a `@State`
    /// mirror here: that is what left this window a model behind. See `ModelSelectionStore`.)
    ///
    /// Read-only by design: this window has no model picker, and a setter here would be keyed on the
    /// `@AppStorage` provider — so a future caller changing provider and model together could file the
    /// choice under the outgoing provider. Write via `ModelSelectionStore.saveModel(_:for:)` with an
    /// explicit provider instead.
    private var selectedModel: LLMModel { modelStore.model(for: selectedProvider) }

    @State private var hasConfiguredAPIKey = false
    @State private var outputDirectory: URL?
    @State private var showCostBreakdown = false
    @State private var isImportingClusterText = false
    @State private var clusterImportProblem: String?
    /// A new output collection's advisor sheet (opened on demand; never auto-popped on first file drop).
    @State private var collectionInterview: SettingsAdvisor.Target?
    /// W44 Improve OCR: the files the dialog is open for.
    @State private var improveOCR: ImproveOCRSelection?
    @State private var improveAfterInspection: FlaggedOCRPage?
    @State private var improveOCRMessage: String?

    @Environment(\.openSettings) private var openSettings

    // Transient
    @State private var droppedFiles: [URL] = []
    @State private var preservationSelectionSize: (bytes: Int64, known: Int)?
    /// W47.ct-processor-intake: for each file from a folder read as a tree, its folder below the output folder.
    @State private var droppedSubfolders: [URL: String] = [:]
    @State private var foldersBeyondDepth: [URL] = []
    @State private var flatDotFolders: [URL: String] = [:]
    @State private var showingPendingIntake = false
    /// S-048: which files the last addition left out because the list already held them.
    @State private var repeatedIntakeNote: String?
    @State private var migrationPreview = ProcessFilesMigrationPreview()
    @State private var startsQueuedIntake = false
    @State private var startingMigration = false
    private var isMigrationIntake: Bool { !preOCRedInput && !migrationPreview.groups.isEmpty }
    /// The level map offered at Start for a tree, and why saving it was refused.
    @State private var containerLevels: ContainerLevelsDraft?
    @State private var containerLevelsError: String?
    /// A drop or Add Files whose folders hold folders: whether to read those too is asked first.
    @State private var treeQuestion: TreeQuestion?
    @State private var inputLocationCheck: Task<ProcessorShortcutBridge.Admission, Never>?
    private var checkingInputLocation: Bool { inputLocationCheck != nil }
    /// A tree being read in the background, and the file list's generation: Clear and Start bump it, so a walk that
    /// ends after either adds nothing.
    @State private var readingTree = false
    @State private var intakeGeneration = 0
    /// W49.proc-run-queue-verify: the files the last run started with. The queue starts its next batch only when the
    /// list holds nothing else, so it never replaces files the user listed since.
    @State private var lastRunFiles: Set<URL> = []
    struct TreeQuestion: Identifiable {
        let id = UUID()
        let urls: [URL]
        let sortAll: Bool
        let names: [String]
    }
    /// Whether any dropped file is a multi-page PDF (recomputed on droppedFiles change, so PDFs aren't
    /// re-opened on every render). Combined with `!preOCRedInput` this is the auto re-OCR routing the
    /// pipeline applies — surfaced here only to grey out the (inapplicable) Tagging controls.
    @State private var droppedHasMultiPagePDF = false
    /// Multi-page PDFs among the dropped files and their total pages (recomputed with the flag above).
    /// Re-OCR calls the model once per page, so the cost pane prices those pages separately.
    @State private var droppedPDFFileCount = 0
    @State private var droppedPDFPageCount = 0
    @State private var stagedSelection: Set<URL> = []
    /// Pre-grouped segmentation from a Live Capture handoff (aligned to droppedFiles); empty otherwise.
    @State private var captureBoundaries: [Bool] = []
    @State private var captureTypes: [CaptureGroupType] = []
    /// Minimal on-phone tags from the same handoff (aligned to droppedFiles); empty otherwise.
    @State private var captureQualities: [String?] = []
    @State private var captureYears: [Int?] = []
    @State private var captureHistoricalDates: [ArchiveDate?] = []
    @State private var captureMonths: [Int?] = []
    @State private var captureSubjects: [[String]] = []
    @State private var isTargeted = false
    @Environment(\.scenePhase) private var scenePhase

    // Inline segmentation edit & review navigation
    @State private var editingFileIndex: Int? = nil
    @State private var reviewFocusedIndex: Int = 0
    @State private var fileSelection: Set<URL> = []
    @State private var queueCursor: URL?
    @State private var queueAnchor: URL?
    @State private var filePreview: URL?
    @State private var showsFileFilter = false
    @State private var fileQuery = ""
    @State private var fileFilterFocused = false
    @FocusState private var fileListFocused: Bool

    // Per-item inline-disclosure (Files pane): which row is expanded + action sheet targets.
    @State private var expandedFileID: String?
    @State private var fileRotationRetryTarget: FileRotationRetryTarget?
    @State private var fileTextViewerTarget: FileTextViewerTarget?
    @State private var expandedFlaggedRunID: OCRJob.ID?

    struct FileRotationRetryTarget: Identifiable {
        let jobIndex: Int
        var id: Int { jobIndex }
    }
    struct FileTextViewerTarget: Identifiable {
        let id: OCRJob.ID
        var flaggedPage: FlaggedOCRPage? = nil
    }

    /// Observed, not read directly: `selectedModel` resolves against `provider.models`, which includes
    /// this store's custom models — so adding or deleting one has to re-render this view too.
    @ObservedObject private var customModelStore = CustomModelStore.shared
    @ObservedObject private var modelStore = ModelSelectionStore.shared
    @ObservedObject private var settingsStore = SettingsLayerStore.shared
    private var localAI = LocalAIObservation()

    init(processor: OCRProcessor, capture: CaptureSession, isActive: Bool = true, inArchivalPhotos: Bool = true) {
        self.isActive = isActive
        self.inArchivalPhotos = inArchivalPhotos
        _processor = ObservedObject(wrappedValue: processor)
        _capture = ObservedObject(wrappedValue: capture)
#if DEBUG
        // The UI suite owns this temporary output directory. Never recover the operator's
        // last-selected folder, even though visual tests never start a paid run.
        _outputDirectory = State(initialValue: ProcessorUITestConfiguration.outputDirectory
                                 ?? ModelSelectionStore.savedOutputDirectory())
#else
        _outputDirectory = State(initialValue: ModelSelectionStore.savedOutputDirectory())
#endif
    }

    private var currentGatewayConfig: GatewayConfig? {
        useAppleVision ? nil : GatewayConfig.fromDefaults()
    }
    private var selectedManagedReader: ManagedOCRModel? {
        guard !useAppleVision, !useLocalAgent, useGateway else { return nil }
        return ManagedOCRModel(rawValue: gatewayManagedModel)
    }
    private var managedReaderSetupIssue: String? {
        guard let m = selectedManagedReader else { return nil }
        if let issue = LocalModelStorage.shared.issue { return issue }
        switch managedOCR.state(m) {
        case .installing:
            return "Wait for \(m.model.name) to finish downloading before starting."
        case .removing:
            return "Wait for \(m.model.name) to finish being removed before starting."
        default:
            guard currentGatewayConfig == nil else { return nil }
            if ManagedOCRModel.offered().contains(m) {
                return "Download \(m.model.name) before starting, or choose another reader in Settings › Processing."
            }
            return "\(m.model.name) is not downloaded. Choose another reader in Settings › Processing."
        }
    }
    private var gatewaySetupIssue: String? {
        if let managedReaderSetupIssue { return managedReaderSetupIssue }
        guard !useAppleVision, !useLocalAgent, useGateway, currentGatewayConfig == nil else { return nil }
        return "Set the gateway URL and model in Settings › Advanced before starting."
    }
    private var currentLocalAgentConfig: LocalAgentConfig? {
        useAppleVision ? nil : LocalAgentConfig.fromDefaults()
    }
    private var effectiveProvider: LLMProvider { useAppleVision ? .appleVision : selectedProvider }
    private var effectiveModel: LLMModel {
        // The Mac's reader: Vision, or the on-device model when the reading card chose it (W47.wh-readers-lost-clients).
        useAppleVision ? modelStore.model(for: .appleVision) : (currentGatewayConfig?.asLLMModel() ?? selectedModel)
    }
    private var usesSystemReader: Bool {
        !preOCRedInput && useAppleVision && effectiveModel.id == OnDeviceModelClient.modelID
    }
    private var systemReaderSetupIssue: String? {
        guard usesSystemReader, !(systemReaderAvailable ?? OnDeviceModelClient.isAvailable) else { return nil }
        return "The macOS on-device reader isn’t ready. Check Apple Intelligence in System Settings "
            + "or choose Apple Vision in Settings › Processing."
    }
    private func refreshSystemReaderAvailability() {
        systemReaderAvailable = usesSystemReader ? OnDeviceModelClient.isAvailable : nil
    }
    private var isDirectOCR: Bool {
        !useGateway && !useLocalAgent && !useAppleVision && !preOCRedInput
    }
    private var effectiveBatchMode: Bool {
        batchMode && effectiveProvider.supportsBatch && isDirectOCR
    }
    /// Both reader selection and institutional computing imports apply to direct, non-batch OCR.
    private var allowsPageReaders: Bool { isDirectOCR && !effectiveBatchMode }
    /// W41.app-page-kind applies to a direct API model reading pages one by one: not a paid batch (one model) or pre-OCRed
    /// input. On Apple Vision it is the free split (W49.proc-kind-split-mac): a handwritten page goes to a model
    /// downloaded on this Mac, never to a paid one, since moving a free run's pages to a paid model is not what choosing
    /// Vision asks for. W50.beta2-proc-r5-page-kind-subscription-gateway: it applies to the AI subscription (the CLI's
    /// handwriting model, on the subscription) and to a gateway (a download on this Mac) too, on the same rule.
    private var pageKindsActive: Bool {
        ocrPageKindRouting && (allowsPageReaders || (useAppleVision && !preOCRedInput) || (pageKindRoute != nil && !preOCRedInput))
    }
    /// The route of a run that is neither direct nor Apple Vision: the signed-in CLI, or a gateway (downloaded model,
    /// local server or remote endpoint), as `PageKindRouting` names it.
    private var pageKindRoute: PageKindRouting.Candidate? {
        if useAppleVision { return nil }
        if useLocalAgent, let agent = currentLocalAgentConfig { return PageKindRouting.runCandidate(localAgent: agent) }
        if useGateway, let gateway = currentGatewayConfig { return PageKindRouting.runCandidate(gateway: gateway) }
        return nil
    }
    private var pageKindRunDefault: PageKindRouting.Candidate {
        pageKindRoute ?? .init(provider: effectiveModel.provider, modelID: effectiveModel.id)
    }
    private var pageKindRunModel: LLMModel {
        PageKindRouting.model(pageKindRunDefault) ?? effectiveModel
    }
    /// A subscription's pages cost nothing extra and a page on this Mac is free, so the plan adds to no estimate there.
    private var pageKindPlanPricesOCR: Bool { !useLocalAgent }
    private var pageKindAssignment: PageKindRouting.Assignment? {
        PageKindRouting.Assignment(stored: wizardReadingAssignment)
    }

    private var pageReaderPlan: PageReaderPlan {
        pageKindsActive ? pageKinds.plan(droppedFiles, guidance: .bundled, runDefault: pageKindRunDefault,
                                         assignment: pageKindAssignment) : .empty
    }
    private var visionLocalAutoDate: Bool {
        useAppleVision && !visionUseLLMJudgment && !preOCRedInput && datingEnabled && !taggingMode.llmTags
            && DateRoute.localImageEnabled(settingsStore.resolver(at: outputDirectory).resolve(.dateLocalImage).value)
    }

    private var visionWorkflowIsSupported: Bool {
        !visionTaggingUnavailable && !visionDatingUnavailable && !visionCollectionIDUnavailable
    }
    /// Folder-tree inputs already have a filing destination. Check only files that could use Collection ID
    /// so that a mixed selection can still flag loose images, while rebuilt multi-page PDFs are ignored.
    private var visionCollectionIDUnavailable: Bool {
        guard !isMigrationIntake, useAppleVision, !visionUseLLMJudgment,
              enableCollectionSegmentation, imageFileCount > 0 else { return false }
        let subfolders = plannedSubfolders
        return droppedFiles.contains { file in
            subfolders[file] == nil && (preOCRedInput || !droppedHasMultiPagePDF || !PDFToImageConverter.isMultiPagePDF(file))
        }
    }

    /// The Tagging mode is one transcription-only Apple Vision cannot run, so the Tagging box says so instead of
    /// describing what the mode would do (W40.fix-processor-settings-backend-mismatch).
    private var visionTaggingUnavailable: Bool {
        !isMigrationIntake && !isPDFOnlyReOCR && useAppleVision && !visionUseLLMJudgment && taggingMode.llmTags
    }

    private var visionDatingUnavailable: Bool {
        !isMigrationIntake && !isPDFOnlyReOCR && useAppleVision && !visionUseLLMJudgment
            && datingEnabled && !visionLocalAutoDate
    }

    private var taggingSummary: String {
        if isMigrationIntake { return "Uses the metadata already approved in Migration Kit." }
        if isPDFOnlyReOCR { return "Processing rebuilds a multi-page PDF as one file and keeps its metadata." }

        if visionTaggingUnavailable { return "Automatic subject tags need a text model." }
        if visionDatingUnavailable { return "Dating needs a text model for these files." }
        if hasMixedReOCR { return "Dating and subject tagging apply to images and single-page PDFs in this run." }
        return taggingMode.detail
    }

    /// Whether this run needs the key `readAPIKey()` loads (W40.fix-processor-localagent-key). Apple Vision needs
    /// it only for its LLM judgement. The Local Agent needs none: its CLI signs in with the subscription, and no
    /// route of a Local Agent run reaches the direct provider — the OCR call, classification and tagging take the
    /// CLI first; rotation, the cascade, the refusal fallback, page readers and the institutional import are all
    /// skipped off the direct route; segmentation windows read their own keys.
    private var runNeedsAPIKey: Bool {
        useAppleVision ? usesVisionJudgmentForRun : !useLocalAgent
    }

    private var usesVisionJudgmentForRun: Bool {
        useAppleVision && visionUseLLMJudgment && !isMigrationIntake
    }

    private var apiKeyAccount: String? {
        guard runNeedsAPIKey else { return nil }
        if !useAppleVision && useGateway { return gatewayReadsOnThisMac ? nil : "Gateway" }
        return selectedProvider.rawValue
    }

    /// Direct provider whose key this view can supply to a resumed run.
    private var apiKeyFieldProvider: LLMProvider? {
        apiKeyAccount == selectedProvider.rawValue ? selectedProvider : nil
    }
    private var pendingRunResumeBlockReason: String? {
        processor.pendingRunResumeBlockReason(hasKey: hasConfiguredAPIKey, fieldProvider: apiKeyFieldProvider)
    }
    /// Worded by the interrupted run's own backend (W40.fix-processor-resume-run-key), not the one selected now.
    private var pendingRunResumeCaption: String {
        if let reason = pendingRunResumeBlockReason { return reason }
        switch processor.pendingRunBackend {
        case .localAgent: return "No API key is needed. Click Resume to continue with the CLI configured for this run."
        case .gateway(let gateway):
            return gateway.isLocalModel
                ? "Click Resume to continue with the model on this Mac."
                : "Click Resume to continue through the gateway with its saved key."
        case .appleVision: return "Click Resume to continue with Apple Vision."
        case .direct, nil: return "Click Resume to continue processing remaining files."
        }
    }

    private var standInAPIKey: String? {
#if DEBUG
        if MoneyJourneyFixture.isActive { return MoneyJourneyFixture.dummyKey }
        if PaidBatchUITestFixture.isActive { return PaidBatchUITestFixture.dummyKey }
        if apiKeyAccount == "Gateway", ProcessorUITestConfiguration.usesStandInGateway {
            return GatewayConfig.storedKey(localModel: false)
        }
#endif
        if runNeedsAPIKey && !useAppleVision && useGateway && gatewayReadsOnThisMac {
            return LocalModelRoute.placeholderKey
        }
        return nil
    }

    private func refreshKeyAvailability() {
        hasConfiguredAPIKey = standInAPIKey != nil || (apiKeyAccount.map { KeychainHelper.exists(account: $0) } ?? false)
    }

    private func readAPIKey() -> String {
        standInAPIKey ?? apiKeyAccount.flatMap { KeychainHelper.load(account: $0) } ?? ""
    }

    private func reportUnreadableAPIKey() {
        let account = apiKeyAccount ?? selectedProvider.rawValue
        processor.statusMessage = "Could not read the \(account) API key. Unlock the Keychain or check the key in Settings › APIs, then try again."
    }

    /// Dropped files that go down the image path; multi-page PDFs are re-OCR'd page by page instead.
    private var imageFileCount: Int {
        preOCRedInput ? droppedFiles.count : max(0, droppedFiles.count - droppedPDFFileCount)
    }

    /// The image subset's estimate (nil when every dropped file is a multi-page PDF).
    private var costEstimate: CostEstimate? {
        guard imageFileCount > 0 else { return nil }
        let model = usesVisionJudgmentForRun ? selectedModel : effectiveModel
        let readersDelta = pageKindsActive && pageKindPlanPricesOCR
            ? pageReaderPlan.ocrCostDelta(runModel: pageKindRunModel, imageScale: imageScale / 100.0,
                                          sendPreviousImage: sendPreviousImage && segmentationPlan.usesPerPageClassifier,
                                          contextCharCount: 0) : 0
        let settings = settingsStore.resolver(at: outputDirectory)
        let namesCallShare = EntityRunPolicy.estimatedCallShare(
            taggingMode: taggingMode, gateway: currentGatewayConfig, usesLocalAgent: useLocalAgent,
            usesVision: useAppleVision, setting: { settings.resolve($0).value })
        return CostEstimator.estimate(
            fileCount: imageFileCount,
            model: model,
            enableTagging: !isMigrationIntake && (taggingMode.llmTags || datingEnabled),
            enableCollectionSegmentation: !isMigrationIntake && enableCollectionSegmentation,
            preOCRedInput: preOCRedInput,
            sendPreviousImage: sendPreviousImage && segmentationPlan.usesPerPageClassifier,
            contextCharCount: 0,
            imageScale: imageScale / 100.0,
            rotationMode: rotationMode,
            useGateway: useGateway || useAppleVision,
            imageTokenProvider: useGateway ? gatewayUpstreamProvider : nil,
            visionTextOnly: usesVisionJudgmentForRun,
            classifyPreOCRedInput: classifyPreOCRedInput,
            gatewayRotation: gatewayRotation,
            measuredRoute: DateRoute.measuredRoute(gateway: useGateway ? currentGatewayConfig : nil,
                                                   usesLocalAgent: useLocalAgent),
            dateImageEveryDocument: DateRoute.imageEveryDocument(settings),
            readsCatalogueFacts: !preOCRedInput,
            namesCallShare: namesCallShare,
            oneMetadataCall: UnifiedMetadata.applies(gateway: useGateway ? currentGatewayConfig : nil),
            autoDateOnly: datingEnabled && !taggingMode.llmTags, datingEnabled: datingEnabled
        ).addingOCR(readersDelta)
    }

    /// The separate tagging-related calls shown in the Cost Estimate when they have a price.
    @ViewBuilder private func taggingCallRows(_ est: CostEstimate) -> some View {
        if est.datingCost > 0 {
            HStack {
                Text("Dating:").foregroundStyle(.primary)
                Spacer()
                Text(est.datingFormatted)
            }
        }
        if est.itemFieldCost > 0 {
            HStack {
                Text("Item fields:").foregroundStyle(.primary)
                Spacer()
                Text(est.itemFieldFormatted)
            }
        }
        if est.namesCost > 0 {
            HStack {
                Text("Names:").foregroundStyle(.primary)
                Spacer()
                Text(est.namesFormatted)
            }
        }
    }

    /// Direct per-page calls for the dropped multi-page PDFs, priced with the model that OCRs them.
    private var pdfPageEstimate: CostEstimate? {
        guard !preOCRedInput, droppedPDFPageCount > 0 else { return nil }
        return CostEstimator.estimateDirectPDFPages(
            pageCount: droppedPDFPageCount, model: effectiveModel, imageScale: imageScale / 100.0,
            rotationMode: rotationMode, useGateway: useGateway || useAppleVision,
            imageTokenProvider: useGateway ? gatewayUpstreamProvider : nil, gatewayRotation: gatewayRotation)
    }

    /// The pages the segmentation approach would segment: the image files. A multi-page PDF is rebuilt page by
    /// page with no tagging, so its pages are never segmented (Part 3 §3 wrote `droppedFiles.count +
    /// droppedPDFPageCount`, which also counts each such PDF once as a file and once per page).
    private var segmentationPageCount: Int { imageFileCount }

    /// The chosen approach's row for this run, or nil when there is nothing to segment.
    private var segmentationRow: SegmentationRow? {
        guard segmentationPageCount > 1, windowSegmentationSpec != nil,
              case .windows(let approach) = segmentationPlan,
              let options = SegmentationOptionsStore.shared else { return nil }
        return SegmentationRow.make(approach, options: options, pageCount: segmentationPageCount,
                                    routes: segmentationRoutes.withClaudeBilling(claudeUsage.billing(for: claudeBinary)))
    }

    /// Processing-time estimate for the current batch (LLM/processing time only).
    private var timeEstimate: TimeEstimate? {
        guard !droppedFiles.isEmpty else { return nil }
        let totalPages = imageFileCount + (preOCRedInput ? 0 : droppedPDFPageCount)
        let plan = pageReaderPlan
        // S-312: use the same full-batch SetupProcessEstimate formula as the Setup Wizard and Settings footer
        // for pure Apple Vision and local managed-model runs.
        if !preOCRedInput && useAppleVision && !usesVisionJudgmentForRun && plan.localPageCount == 0 {
            let total = SetupProcessEstimate().visionSeconds(pages: totalPages)
            return TimeEstimate(ocrSeconds: total, rotationSeconds: 0, taggingSeconds: 0,
                                collectionSeconds: 0, totalSeconds: total)
        }
        if !preOCRedInput, let gw = currentGatewayConfig, gw.isLocalModel {
            let defaultPace = LocalModelRoute.secondsPerPage(modelID: gw.modelID)
            let defaultCount = max(0, totalPages - plan.localPageCount - plan.routedVisionPageCount)
            let readSeconds = Double(defaultCount) * defaultPace + plan.localSeconds
            let visionShare = Double(plan.routedVisionPageCount) / Double(max(1, totalPages))
            let runFeatures = SetupFeatures(
                tagging: (!isMigrationIntake && imageFileCount > 0 && taggingMode.llmTags) ? .automatic : .none,
                dating: !isMigrationIntake && imageFileCount > 0 && datingEnabled,
                naming: !isMigrationIntake && imageFileCount > 0 && enableCollectionSegmentation
            )
            let total = SetupProcessEstimate(features: runFeatures).localBatchSeconds(
                pages: totalPages, readSeconds: readSeconds,
                models: localAI.inventory.installed, visionShare: visionShare
            )
            return TimeEstimate(ocrSeconds: readSeconds, rotationSeconds: 0, taggingSeconds: 0,
                                collectionSeconds: 0, totalSeconds: total)
        }
        let model = usesVisionJudgmentForRun ? selectedModel : effectiveModel
        // Warm whole-page reads on the M3 Pro (segbench-results/ocr-time-like-for-like.md).
        let localReading: (secondsPerPage: Double, workers: Int)? = useAppleVision
            ? (usesSystemReader ? 3.97 : 0.19, VisionClient.recommendedConcurrency) : nil
        return TimeEstimator.estimate(
            fileCount: totalPages,
            model: model, rotationMode: rotationMode,
            sequentialOCR: false, enableTagging: !isMigrationIntake && imageFileCount > 0 && (taggingMode.llmTags || datingEnabled)
                && (!useAppleVision || usesVisionJudgmentForRun),
            enableCollectionSegmentation: !isMigrationIntake && imageFileCount > 0 && enableCollectionSegmentation
                && (!useAppleVision || usesVisionJudgmentForRun),
            preOCRedInput: preOCRedInput, useGateway: useGateway || useAppleVision, ocrWorkers: ocrWorkerCount,
            localSecondsPerPage: currentGatewayConfig.flatMap {
                $0.isLocalModel ? LocalModelRoute.secondsPerPage(modelID: $0.modelID) : nil },
            gatewayRotation: gatewayRotation, usesLocalAgent: useLocalAgent,
            routedLocalSeconds: plan.localSeconds, routedLocalPageCount: plan.localPageCount,
            routedVisionPageCount: plan.routedVisionPageCount, parallelLocalReading: localReading)
    }

    private func timeEstimateRow(_ estimate: TimeEstimate) -> some View {
        HStack {
            Text("Est. time:").fontWeight(.medium)
            Spacer()
            Text(estimate.totalFormatted).fontWeight(.medium)
                .accessibilityIdentifier("ap.ocr.timeEstimate")
        }
    }

    /// The run's rotation calls go to the remote gateway's model (W46.rotation-default), as `detectRotation` decides.
    private var gatewayRotation: Bool {
        !useAppleVision && LLMRotationDetector.callsGateway(mode: rotationMode, gateway: currentGatewayConfig,
                                                            usesLocalAgent: useLocalAgent)
    }

    /// A model the app runs itself is free: its zero prices are its own, not the user's gateway fields.
    private var gatewayHasCosts: Bool {
        !gatewayManagedModel.isEmpty || (gatewayInputCost >= 0 && gatewayOutputCost >= 0)
    }

    private var unavailableOpenRouterSelection: String? {
        _ = openRouterListingData
        guard useAppleVision ? visionUseLLMJudgment : !useGateway && !useLocalAgent else { return nil }
        return modelStore.unavailableOpenRouterSelection(for: selectedProvider)
    }

    /// The OpenRouter model used for page reading has no usable estimate.
    private var openRouterUnpriced: Bool {
        openRouterListingRead >= 0 && !useGateway && !useLocalAgent && !useAppleVision
            && OpenRouterRoute.isUnpriced(selectedModel)
    }

    /// The estimate's "Segmentation" line covers window calls in addition to OCR.
    @ViewBuilder private var segmentationCostLine: some View {
        if let row = segmentationRow {
            HStack {
                Text("Segmentation (\(row.label)):").foregroundStyle(.primary)
                Spacer()
                Text(row.costSummary)
                    .accessibilityIdentifier("ap.ocr.segmentationCost")
            }
        }
    }

    // MARK: - Body
    var body: some View {
        HSplitView {
            controlPanel
                .frame(minWidth: 300, maxWidth: 360)
                .padding()

            filePanel
                .frame(minWidth: 420)
                .padding()
        }
#if DEBUG
        .task { await ProcessorUITestConfiguration.driveProgressLayout(processor) }
#endif
        .onAppear {
            refreshKeyAvailability()
            // Read under a headless test launch too: KeychainHelper answers from the test's stand-in keys there, and
            // the routes carry the local segmenter's missing-model reason and the OpenRouter key's presence.
            segmentationRoutes = SegmentationRoutes.currentPreselecting()
            // W41.app-openrouter-unmeasured: with an OpenRouter key, read its prices and listing before an estimate
            // that picks an OpenRouter model shows, so the estimate and price ceiling match the listing.
            if !KeychainHelper.isHeadlessTestMode, selectedProvider == .openrouter || segmentationRoutes.hasOpenRouterKey {
                Task {
                    await OpenRouterListing.refreshAllIfStale()
                    openRouterListingRead += 1
                }
            }
            processor.checkForPendingBatch()
            // Warm the system-tag suggestions if a manual tagging mode is already selected.
            if taggingMode.isManual { SystemTagsProvider.shared.warmUp() }
            // W49.proc-run-queue-verify (S-081): the queue is saved beside the interrupted-run journal.
#if DEBUG
            if let queued = ProcessorUITestConfiguration.queuedPath, processor.runQueue.isEmpty {
                processor.runQueue.enqueue([queued])
                processor.runQueue.togglePause()
            }
#endif
            if Self.savesRunQueue {
                processor.runQueue.persist(in: OCRProcessor.pendingStateDirectoryFromEnvironment)
            }
            advanceRunQueueIfReady()
#if DEBUG
            // XCUITest cannot reliably hand a Finder file promise to the AppKit drop receiver in a
            // headless guest. Feed the scratch URL through the exact same URL admission method instead.
            if droppedFiles.isEmpty, let testURL = ProcessorUITestConfiguration.droppedURL {
                handleDroppedURLs([testURL])
            }
            if droppedFiles.isEmpty, let volume = ProcessorUITestConfiguration.droppedVolume {
                handleDroppedURLs(volume)
            }
            if droppedFiles.isEmpty, processor.statusMessage.isEmpty, let tree = MessageJourneyFixture.inputTree {
                handleDroppedURLs([tree])
            }
            if droppedFiles.isEmpty, let images = ProcessorUITestConfiguration.droppedImages {
                handleDroppedURLs(images)
            }
#endif
        }
        .onDisappear { inputLocationCheck?.cancel() }
        .onChange(of: isActive) { _, active in
            if active {
                advanceRunQueueIfReady()
            } else {
                fileFilterFocused = false
                fileListFocused = false
            }
        }
        .onChange(of: taggingModeRaw) { _, _ in
            if taggingMode.isManual { SystemTagsProvider.shared.warmUp() }
        }
        // W49.proc-run-queue-verify (S-082): every change that can let the queue go on re-runs the advance: a run ending,
        // a review or banner closing, Resume Queue, a batch added or removed.
        // One main-queue turn later, as the first queue did: a review or tagging sheet closes by clearing its flag and
        // resuming the run, which sets `isProcessing` again on its next turn; in between nothing would hold the queue.
        .onChange(of: runQueueConditions) { _, _ in DispatchQueue.main.async { advanceRunQueueIfReady() } }
        // The queue is its own observable object, which this view does not observe: Resume Queue and a batch added
        // or removed arrive here (the publisher fires before the change lands, hence the same turn later).
        .onReceive(processor.runQueue.$queue.removeDuplicates()) { _ in
            DispatchQueue.main.async { advanceRunQueueIfReady() }
        }
        .onChange(of: processor.isProcessing) { _, running in
            if running { lastRunFiles = Set(droppedFiles) }
        }
        .onChange(of: droppedFiles) { _, files in
            // Recompute the multi-page-PDF flag off the main render path (opens PDFs once per change,
            // not per render). Short-circuits at the first multi-page PDF; non-PDFs never open a file.
            let pageCounts = files.compactMap(PDFToImageConverter.multiPagePDFPageCount)
            droppedHasMultiPagePDF = !pageCounts.isEmpty
            droppedPDFFileCount = pageCounts.count
            droppedPDFPageCount = pageCounts.reduce(0, +)
            let sourceFiles = Set(files)
            let sizes = sourceFiles.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
            preservationSelectionSize = (sizes.reduce(0) { $0 + Int64($1) }, sizes.count)
            if pageKindsActive { pageKinds.update(files) }
        }
        .onChange(of: pageKindsActive) { _, active in
            if active { pageKinds.update(droppedFiles) }
        }
        // A download that finishes (or a model removed) while files are listed changes where handwriting goes.
        .onReceive(managedOCR.$states) { _ in
            if pageKindsActive && (useAppleVision || useGateway) { pageKinds.update(droppedFiles) }
        }
        .onChange(of: localSegmenterModelID) { _, _ in
            segmentationRoutes.localModelUnavailableReason = LocalSegmenter.refusal(modelID: LocalSegmenter.modelID())
        }
        .onChange(of: usesSystemReader) { _, _ in refreshSystemReaderAvailability() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemReaderAvailability()
        }
        .onChange(of: "\(gatewayReadsOnThisMac)|\(gatewayBaseURL)|\(gatewayModelID)") { _, _ in
            if pageKindsActive && (useAppleVision || useGateway) { pageKinds.update(droppedFiles) }
        }
        .onChange(of: "\(useGateway)|\(useLocalAgent)|\(localAgentTool)|\(localAgentModel)") { _, _ in
            pageKinds.clearChoices()
            if pageKindsActive { pageKinds.update(droppedFiles) }
        }
        .onChange(of: useAppleVision) { _, _ in
            pageKinds.clearChoices()
            if pageKindsActive { pageKinds.update(droppedFiles) }
        }
        .onChange(of: processor.stagedCaptureFiles) { _, staged in
            guard !staged.isEmpty else { return }
            // Live Capture handed off pre-grouped photos → load them as the input files.
            replaceFiles(with: staged)
            stagedSelection = Set(staged)
            captureBoundaries = processor.stagedCaptureBoundaries
            captureTypes = processor.stagedCaptureTypes
            captureQualities = processor.stagedCaptureQualities
            captureYears = processor.stagedCaptureYears
            captureMonths = processor.stagedCaptureMonths
            captureHistoricalDates = processor.stagedCaptureHistoricalDates
            captureSubjects = processor.stagedCaptureSubjects
            processor.stagedCaptureFiles = []
        }
        .onAppear {
            // Live Capture stages files, THEN switches to this tab — so this view is created after
            // stagedCaptureFiles changed and .onChange won't fire for it. Pick up anything pending.
            let staged = processor.stagedCaptureFiles
            guard !staged.isEmpty else { return }
            replaceFiles(with: staged)
            stagedSelection = Set(staged)
            captureBoundaries = processor.stagedCaptureBoundaries
            captureTypes = processor.stagedCaptureTypes
            captureQualities = processor.stagedCaptureQualities
            captureYears = processor.stagedCaptureYears
            captureMonths = processor.stagedCaptureMonths
            captureHistoricalDates = processor.stagedCaptureHistoricalDates
            captureSubjects = processor.stagedCaptureSubjects
            processor.stagedCaptureFiles = []
        }
        // A route selection in Settings only needs credentials when these files use ChatGPT document breaks.
        .onChange(of: activeChatGPTWindowRoute) { _, route in
            if route != nil { segmentationRoutes = SegmentationRoutes.currentPreselecting() }
        }
        .onChange(of: agentDiscovery.generation) { _, _ in segmentationRoutes = SegmentationRoutes.currentPreselecting() }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in
            segmentationRoutes = SegmentationRoutes.currentPreselecting()
            refreshKeyAvailability()
        }
        .onChange(of: [apiKeyAccount, standInAPIKey]) { _, _ in refreshKeyAvailability() }
        .onReceive(NotificationCenter.default.publisher(for: .startProcessingRequested)) { _ in
            // ⌘R: run the normal Start action, but only when it's actually allowed and no field is being
            // edited — the shortcut is guarded exactly like the Start button.
            guard isActive, !TextEditingGuard.isEditingText, canStartProcessing else { return }
            startProcessing()
        }
        // ⌘., ⌘O and ⇧⌘O (W40.fix-suite-shortcuts) do what the Cancel, Add Files… and Choose… buttons do,
        // and only when that button is on screen and enabled, with no sheet or alert over it (`SheetGuard`).
        // The two panels take no keystroke from a field, so only Stop stands down while one is edited (there
        // ⌘. ends the editing).
        .onReceive(NotificationCenter.default.publisher(for: .stopProcessingRequested)) { _ in
            guard isActive, !TextEditingGuard.isEditingText, !SheetGuard.sheetIsUp,
                  processor.isProcessing || isInReviewMode || isReviewWindowOpen
            else { return }
            processor.requestStop()   // W49.proc-stop-saves-inflight: waits for the pages being read, as the button does
        }
        .onReceive(NotificationCenter.default.publisher(for: .addFilesRequested)) { _ in
            guard isActive, !SheetGuard.sheetIsUp, !isInReviewMode, !isReviewWindowOpen, !processor.isProcessing else { return }
            selectFiles()
        }
        .onReceive(NotificationCenter.default.publisher(for: .chooseOutputFolderRequested)) { _ in
            guard isActive, !SheetGuard.sheetIsUp else { return }
            chooseOutputDirectory()
        }
        .modifier(ImproveOCRHooks(selection: $improveOCR, message: $improveOCRMessage, files: droppedFiles,
                                  canOpen: { isActive && !isInReviewMode && !isReviewWindowOpen && !processor.isProcessing },
                                  openShortcutFiles: admitShortcutURLs,
                                  openMigrationIntake: admitMigrationIntakeFolders))
        .onChange(of: scenePhase) { _, phase in
            // Returning from the Settings window: pick up any changed key / output folder. (The model is
            // no longer re-synced here — it is read live from `ModelSelectionStore`, which also covers the
            // case this never did: Settings open *beside* this window, where a macOS `WindowGroup` sees no
            // scene-phase transition at all.)
            guard phase == .active else { return }
            refreshKeyAvailability()
            segmentationRoutes = SegmentationRoutes.currentPreselecting()
            if let path = UserDefaults.standard.string(forKey: DefaultsKeys.outputDirectory), FileManager.default.fileExists(atPath: path) {
                outputDirectory = URL(fileURLWithPath: path)
            }
        }
        .sheet(item: Binding(get: { processor.facingSpreadProposal }, set: { value in
            if value == nil, processor.facingSpreadProposal != nil, processor.facingSpreadChoice == nil {
                processor.facingSpreadChoice = .keepWhole
            }
        })) { proposal in
            FacingSpreadReviewView(proposal: proposal) { choice in
                if processor.facingSpreadProposal?.id == proposal.id { processor.facingSpreadChoice = choice }
            }
        }
        .sheet(item: $collectionInterview) { target in
            SettingsAdvisorSheet(target: target, files: droppedFiles, pages: droppedFiles.isEmpty ? 1000 : droppedFiles.count) { _ in collectionInterview = nil }
        }
        .reviewWindow(isPresented: $processor.awaitingCollectionConfirmation, title: "Review Collection Names") {
            CollectionReviewSheet(processor: processor)
        }
        .sheet(isPresented: $processor.awaitingRetryDecision) {
            OCRRetrySheet(processor: processor)
        }
        // Per-item rotate-and-re-run uses the run's locked backend and changes only the forced rotation.
        .sheet(item: $fileRotationRetryTarget) { target in
            RotationRetrySheet(
                title: "Rotate & re-run",
                subtitle: processor.isProcessing
                    ? "Re-run OCR for this file before it is filed."
                    : "Re-run OCR and file a new PDF alongside the existing output.",
                backendDescription: processor.retryBackendDescription,
                initialRotation: processor.jobs.indices.contains(target.jobIndex)
                    ? (processor.jobs[target.jobIndex].result?.rotationDegrees ?? 0) : 0,
                onApply: { rotation in
                    Task {
                        guard let outDir = outputDirectory else { return }
                        await processor.retryOne(
                            index: target.jobIndex, outputDirectory: outDir,
                            rotation: rotation)
                    }
                    fileRotationRetryTarget = nil
                },
                onCancel: { fileRotationRetryTarget = nil })
        }
        // Per-item "view text" from the Files pane inline disclosure.
        .sheet(item: $fileTextViewerTarget, onDismiss: {
            guard let page = improveAfterInspection else { return }
            improveAfterInspection = nil
            openImproveOCR(for: page)
        }) { target in
            let job = processor.jobs.first { $0.id == target.id }
            FileTextViewerSheet(
                text: job?.result?.text,
                errorMessage: job?.result?.errorMessage,
                flaggedPage: target.flaggedPage,
                isRebuiltPDF: job.map { processor.reOCRSourceURLs.contains($0.sourceURL) } ?? false,
                onImproveOCR: target.flaggedPage.map { page in
                    {
                        improveAfterInspection = page
                        fileTextViewerTarget = nil
                    }
                },
                onDismiss: { fileTextViewerTarget = nil })
        }
        // Rotation/segmentation review + Segment & Tag open as real, movable, resizable windows filling
        // the screen (not sheets — sheets are anchored/centered and can't be moved).
        .reviewWindow(isPresented: $processor.awaitingDocumentReview,
                      title: processor.reviewRotationOnly ? "Review Rotation" : "Document Segmentation Review",
                      autosaveKey: "Document Segmentation Review") {
            DocumentSegmentReviewSheet(processor: processor)
        }
        .reviewWindow(isPresented: $processor.awaitingBoxFolderConfirmation, title: "Confirm Box & Folder Labels") {
            BoxFolderConfirmSheet(processor: processor)
        }
        .reviewWindow(isPresented: $processor.awaitingManualTagging, title: "Manual Tagging Review",
                      initialSize: CGSize(width: 1150, height: 780)) {
            ManualTaggingReviewView(processor: processor)
        }
        .reviewWindow(isPresented: $processor.awaitingManualSegTag, title: "Segment & Tag") {
            ManualSegmentTagView(processor: processor)
        }
        .modifier(SegmentationStagePresentations(processor: processor))
        .modifier(TrainingWarningPresentation(warning: $trainingWarning) { beginProcessing() })
        .modifier(MonthlyLimitPresentation(warning: $monthlyLimitWarning) {
            runProcessing(confirmedMonthlyLimit: true)
        })
        .alert("Preserve the folder tree?", isPresented: Binding(get: { treeQuestion != nil },
                                                                 set: { if !$0 { treeQuestion = nil } }),
               presenting: treeQuestion) { question in
            Button("Preserve Folder Tree") { answer(question, readSubfolders: true) }
            Button("Only Top-Level Files") { answer(question, readSubfolders: false) }
            Button("Cancel", role: .cancel) { treeQuestion = nil }
        } message: { question in
            Text("Include files in subfolders of “\(question.names.joined(separator: "”, “"))” and put their PDFs in matching output folders?")
        }
        .sheet(item: $containerLevels) { draft in
            ContainerLevelsSheet(draft: draft, error: containerLevelsError, onSave: { edited in
                if let failure = ProcessFilesTree.saveLevels(edited) {
                    containerLevelsError = failure
                    return
                }
                containerLevels = nil
                runProcessing()
            }, onSkip: {
                containerLevels = nil
                runProcessing()
            }, onCancel: { containerLevels = nil },
               intro: enableCollectionSegmentation ? ContainerLevelsSheet.processingIntro
                    : ContainerLevelsSheet.processingIntro + " This uses folder names even with Collection ID off.")
        }
        .modifier(InstitutionalComputeResumePresentation(processor: processor) { mixedPDF in
            let skips = processor.pendingPromptResumeSkips
            processor.pendingPromptResumeSkips = ResumeStageSkips()
            if mixedPDF { resumePendingMixedPDF(readWithoutClusterText: true) }
            else { resumePendingRun(readWithoutClusterText: true, skips: skips) }
        })
        .onChange(of: outputDirectory) { _, newDir in
            ModelSelectionStore.saveOutputDirectory(newDir)
        }
    }

    // MARK: - Control Panel

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            setupPanel
            if !processor.isProcessing && !isInReviewMode {
                Divider()
                runControls
                    .layoutPriority(1)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .importInstitutionalComputeRequested)) { _ in
            guard inArchivalPhotos, !SheetGuard.sheetIsUp, !processor.isProcessing, !isImportingClusterText else { return }
            pickInstitutionalComputeFolder()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAdvisorRequested)) { _ in
            guard inArchivalPhotos, !SheetGuard.sheetIsUp, !processor.isProcessing else { return }
            collectionInterview = outputDirectory.map { .collection($0) } ?? .general
        }
    }

    private var setupPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Pending batch resume
                if let info = processor.pendingBatchInfo {
                    GroupBox("Pending Batch") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(info)
                                .font(.caption)
                            if !hasConfiguredAPIKey {
                                Text("Save your API key in Settings › APIs, then click Resume Batch.")
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                                    .accessibilityIdentifier("ap.ocr.pendingBatchKeyNotice")
                            }
                            HStack {
                                Button("Resume Batch") { resumePendingBatch() }
                                    .prominentButtonStyle()
                                    .disabled(!hasConfiguredAPIKey || processor.isProcessing)
                                Button("Dismiss") { processor.dismissPendingBatch() }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .padding(4)
                    }
                }

                // Pending run resume
                if let info = processor.pendingRunInfo {
                    GroupBox("Interrupted Run") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(info)
                                .font(.caption)
                            Text(pendingRunResumeCaption)
                                .font(.caption2)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ap.ocr.pendingRunCaption")
                            HStack {
                                Button("Resume Run") { resumePendingRun() }
                                    .prominentButtonStyle()
                                    .disabled(processor.isProcessing || !processor.canScheduleProcessing || pendingRunResumeBlockReason != nil)
                                    .accessibilityIdentifier("ap.ocr.resumeRun")
                                if processor.pendingRunTags {
                                    Button("Skip Tagging & Resume") {
                                        resumePendingRun(skips: ResumeStageSkips(tagging: true))
                                    }
                                        .buttonStyle(.bordered)
                                        .disabled(processor.isProcessing || !processor.canScheduleProcessing || pendingRunResumeBlockReason != nil)
                                        .help("Continue the saved run without tagging, going straight on to writing the PDFs.")
                                        .accessibilityIdentifier("ap.ocr.skipTaggingResume")
                                }
                                if processor.pendingRunDates {
                                    Button("Skip Dating & Resume") {
                                        resumePendingRun(skips: ResumeStageSkips(dating: true))
                                    }
                                        .buttonStyle(.bordered)
                                        .disabled(processor.isProcessing || !processor.canScheduleProcessing || pendingRunResumeBlockReason != nil)
                                        .help("Continue the saved run without dating documents. Tagging, if the run has it, still happens.")
                                        .accessibilityIdentifier("ap.ocr.skipDatingResume")
                                }
                                Button("Dismiss") { processor.dismissPendingRun() }
                                    .buttonStyle(.bordered)
                                    .disabled(processor.isProcessing)
                                    .accessibilityIdentifier("ap.ocr.dismissRun")
                            }
                            if let error = processor.pendingRunDismissError {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("ap.ocr.dismissRunError")
                            }
                        }
                        .padding(4)
                    }
                }

                if let info = processor.pendingMixedPDFInfo {
                    GroupBox("Interrupted Mixed PDF Run") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(info).font(.caption)
                            Text("Save the API key in Settings › APIs to resume saved PDF pages. If a page may have been billed without a saved result, review it before dismissing this record.")
                                .font(.caption2).foregroundStyle(.primary)
                            HStack {
                                Button("Resume PDFs") { resumePendingMixedPDF() }
                                    .prominentButtonStyle()
                                    .disabled(processor.isProcessing || !processor.canResumePendingMixedPDF)
                                Button("Dismiss") { processor.dismissPendingMixedPDF() }
                                    .buttonStyle(.bordered)
                                    .disabled(processor.isProcessing || processor.mixedPDFCancellationUnwinding)
                            }
                        }.padding(4)
                    }
                }

                GroupBox("Setup") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Reader:")
                                .font(.caption)
                            Text(setupReaderSummary)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .accessibilityIdentifier("ap.ocr.readerSummary")
                            if let additionalLocalReaders {
                                HelpButton(text: additionalLocalReaders)
                                    .accessibilityIdentifier("ap.ocr.additionalReadersInfo")
                            }
                            Spacer(minLength: 4)
                        }
                        if !isPDFOnlyReOCR {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("Tagging:")
                                    .font(.caption)
                                Text(taggingMode.displayName)
                                    .font(.callout.weight(.medium))
                                    .accessibilityIdentifier("ap.ocr.taggingMode")
                                Spacer(minLength: 4)
                            }
                        }
                        if !isPDFOnlyReOCR && !isMigrationIntake {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("Dating:").font(.caption)
                                Text(datingEnabled ? "On" : "Off")
                                    .font(.callout.weight(.medium))
                                    .accessibilityIdentifier("ap.ocr.dating")
                            }
                        }
                        if isPDFOnlyReOCR || hasMixedReOCR || visionTaggingUnavailable || visionDatingUnavailable {
                            Text(taggingSummary)
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ap.ocr.reOCRExplanation")
                        }
                        if isPDFOnlyReOCR {
                            Text("Document grouping is skipped for a multi-page PDF because it is rebuilt as one file.")
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ap.ocr.segmentationDisabledReason")
                        }
                        HStack(spacing: 8) {
                            if !hideSetupWizardCard {
                                Button("Setup Wizard…") {
                                    collectionInterview = outputDirectory.map { .collection($0) } ?? .general
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(processor.isProcessing || isInReviewMode || isReviewWindowOpen || startingMigration)
                                .accessibilityIdentifier("ap.ocr.advisor")
                                .help("\(setupReaderSummary) · \(settingsStore.resolver(at: outputDirectory).advisorSummary)")
                            }
                            Spacer(minLength: 4)
                            Button("Settings…") { openSettings() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityIdentifier("ap.ocr.openSettings")
                        }
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("ap.ocr.taggingPanel")

                if settingsStore.keepsPreservationCopies, !droppedFiles.isEmpty, let estimate = preservationSelectionSize {
                    let size = ByteCountFormatter.string(fromByteCount: estimate.bytes, countStyle: .file)
                    Text(estimate.known == 0 ? "Untouched original copy size is unavailable for these files."
                         : estimate.known == Set(droppedFiles).count
                           ? "Untouched originals add \(size) for the selected files."
                           : "Untouched originals add \(size) for the files with known sizes.")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("\(estimate.bytes.formatted()) bytes of original files with known sizes. A PDF-only share leaves these files behind.")
                }

                // Cost estimate (collapsed to 2 lines — cost + time — with "Show breakdown", W52.ux-processor-calm)
                costEstimateSection

                if let clusterImportProblem {
                    Text(clusterImportProblem)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.ocr.institutionalComputeProblem")
                }

                if institutionalComputeImport != nil
                    || (allowsPageReaders && !droppedFiles.isEmpty
                        && settingsStore.resolver(at: outputDirectory).resolve(.cluster).value.bool == true) {
                    InstitutionalComputeImportControl(imported: $institutionalComputeImport)
                }

                if unavailableOpenRouterSelection == nil {
                    postCorrectionEstimate
                }

                // Output directory
                GroupBox("Output Folder") {
                    HStack {
                        Text(outputDirectory?.lastPathComponent ?? "Not set")
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose…") { chooseOutputDirectory() }
                            .accessibilityIdentifier("ap.ocr.chooseOutputFolder")
                    }
                    .padding(4)
                }
            }
        }
    }

    /// Concise reader name for the compact Setup summary box.
    private var setupReaderSummary: String {
        if useAppleVision {
            return usesSystemReader ? "macOS on-device model" : "Apple Vision (this Mac)"
        }
        if useLocalAgent {
            return localAgentTool == .codex ? "ChatGPT (Codex CLI)" : localAgentTool.displayName
        }
        if useGateway {
            if let managed = ManagedOCRModel(rawValue: gatewayManagedModel) {
                return managed.model.name + " (this Mac)"
            }
            let name = gatewayDisplayName.isEmpty ? "Gateway" : gatewayDisplayName
            return gatewayReadsOnThisMac ? "\(name) (local)" : "\(name) (gateway)"
        }
        return "\(selectedProvider.rawValue) · \(selectedModel.displayName)"
    }

    private var additionalLocalReaders: String? {
        guard let primary = selectedManagedReader else { return nil }
        let inventory = localAI.inventory
        let others = LocalAIPlan.Model.allCases.compactMap { model -> String? in
            guard inventory.installed.contains(model), !inventory.needsSoftware.contains(model),
                  let reader = model.reader, reader != primary else { return nil }
            return reader.model.name
        }
        return others.isEmpty ? nil : "Also installed · " + others.joined(separator: ", ")
    }

    /// Collapsed 2-line Cost Estimate (cost + time) with an on-demand "Show breakdown" toggle (W52.ux-processor-calm).
    @ViewBuilder private var costEstimateSection: some View {
        if let warning = unavailableOpenRouterSelection, !droppedFiles.isEmpty {
            GroupBox("Cost Estimate") {
                Text(warning)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.ocr.openRouterEstimateUnavailable")
            }
        } else if useAppleVision && !droppedFiles.isEmpty {
            GroupBox("Cost Estimate") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "cpu").foregroundStyle(.secondary)
                        Text(visionUseLLMJudgment && costEstimate != nil
                             ? "Free reading · text steps \(CostEstimate.money((costEstimate?.totalStandard ?? 0) + (segmentationRow?.apiDollars ?? 0)))"
                             : "Free — runs on this Mac")
                            .fontWeight(.medium)
                            .accessibilityIdentifier("ap.ocr.appleVisionCost")
                        Spacer()
                    }
                    if visionWorkflowIsSupported, let estimate = timeEstimate, estimate.totalSeconds > 0 {
                        timeEstimateRow(estimate)
                    }
                    Button(showCostBreakdown ? "Hide breakdown" : "Show breakdown") {
                        showCostBreakdown.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityIdentifier("ap.ocr.costBreakdownToggle")

                    if showCostBreakdown {
                        Divider()
                        Text(visionWorkflowIsSupported
                             ? (visionUseLLMJudgment
                                ? "Vision transcribes locally. The selected LLM receives text only for judgement — never page images."
                                : visionLocalAutoDate
                                  ? "Transcription and dating run on this Mac without an API key."
                                  : "Apple Vision transcribes locally with no API key or network request.")
                             : "Apple Vision can transcribe without an API key. See the message by Start to continue.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if visionUseLLMJudgment && OpenRouterRoute.isUnpriced(selectedModel) {
                            Text(OpenRouterRoute.unpricedEstimateMessage).font(.caption)
                        } else if visionUseLLMJudgment, let est = costEstimate {
                            HStack {
                                Text("Text-only judgement:").foregroundStyle(.primary)
                                Spacer()
                                Text(est.classificationFormatted)
                            }
                            if taggingMode == .automatic {
                                HStack {
                                    Text("Subject tags:").foregroundStyle(.primary)
                                    Spacer()
                                    Text(est.taggingFormatted)
                                }
                            }
                            taggingCallRows(est)
                            if enableCollectionSegmentation {
                                HStack {
                                    Text("Collection ID:").foregroundStyle(.primary)
                                    Spacer()
                                    Text(est.collectionFormatted)
                                }
                            }
                        }
                        segmentationCostLine
                        if pageKindsActive {
                            PageKindBatchControl(store: pageKinds, plan: pageReaderPlan,
                                                 runDefault: pageKindRunDefault, runModel: pageKindRunModel,
                                                 assignment: pageKindAssignment)
                        }
                    }
                }
                .padding(4)
            }
        } else if useLocalAgent && !droppedFiles.isEmpty {
            GroupBox("Cost Estimate") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "terminal").foregroundStyle(.secondary)
                        Text(claudeUsage.costHeadline(binary: localAgentBinary, tool: localAgentTool))
                            .fontWeight(.medium)
                            .accessibilityIdentifier("ap.ocr.localAgentCost")
                        Spacer()
                    }
                    if let t = timeEstimate { timeEstimateRow(t) }
                    Button(showCostBreakdown ? "Hide breakdown" : "Show breakdown") {
                        showCostBreakdown.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityIdentifier("ap.ocr.costBreakdownToggle")
                    if showCostBreakdown {
                        Divider()
                        Text(claudeUsage.costDetail(binary: localAgentBinary, tool: localAgentTool))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("ap.ocr.localAgentPacing")
                        segmentationCostLine
                    }
                }
                .padding(4)
            }
        } else if openRouterUnpriced && !droppedFiles.isEmpty {
            GroupBox("Cost Estimate") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(OpenRouterRoute.unpricedEstimateMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("ap.ocr.openRouterUnpriced")
                    segmentationCostLine
                }
                .padding(4)
            }
        } else if useGateway && !gatewayHasCosts && !droppedFiles.isEmpty {
            GroupBox("Cost Estimate") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Enter model pricing in Settings › Advanced to see cost estimates.")
                        .font(.caption)
                        .foregroundStyle(.primary)
                    segmentationCostLine
                }
                .padding(4)
            }
        } else if managedReaderSetupIssue == nil && (costEstimate != nil || pdfPageEstimate != nil) {
            GroupBox("Cost Estimate") {
                VStack(alignment: .leading, spacing: 4) {
                    let stdTotal = CostEstimate.money(CostEstimator.runTotal(
                        images: costEstimate, directPDFPages: pdfPageEstimate, batch: false)
                        + (segmentationRow?.apiDollars ?? 0))
                    HStack {
                        Text(preOCRedInput ? "Est. cost:" : "Est. cost (\(droppedFiles.count) file\(droppedFiles.count == 1 ? "" : "s")):")
                            .fontWeight(.medium)
                        Spacer()
                        Text(stdTotal)
                            .fontWeight(.medium)
                            .accessibilityIdentifier("ap.ocr.standardTotal")
                    }
                    if effectiveBatchMode && costEstimate != nil {
                        HStack {
                            Text("Batch estimate:")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(CostEstimate.money(CostEstimator.runTotal(
                                images: costEstimate, directPDFPages: pdfPageEstimate, batch: true)
                                + (segmentationRow?.apiDollars ?? 0)))
                                .font(.caption)
                                .accessibilityIdentifier("ap.ocr.batchTotal")
                        }
                    }
                    if let t = timeEstimate {
                        timeEstimateRow(t)
                    }
                    Button(showCostBreakdown ? "Hide breakdown" : "Show breakdown") {
                        showCostBreakdown.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityIdentifier("ap.ocr.costBreakdownToggle")

                    if showCostBreakdown {
                        Divider()
                        if let pdf = pdfPageEstimate {
                            HStack {
                                Text("PDF pages (\(droppedPDFPageCount) in \(droppedPDFFileCount) PDF\(droppedPDFFileCount == 1 ? "" : "s"), direct):")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(pdf.totalStandardFormatted)
                                    .accessibilityIdentifier("ap.ocr.pdfPageCost")
                            }
                            .font(.caption)
                        }
                        if let est = costEstimate {
                            Group {
                                if pdfPageEstimate != nil {
                                    HStack {
                                        Text("Images:")
                                        Spacer()
                                        Text("\(est.fileCount)")
                                    }
                                }
                                if !preOCRedInput {
                                    HStack {
                                        Text("OCR + classification:")
                                        Spacer()
                                        Text(est.ocrFormatted)
                                    }
                                }
                                if preOCRedInput && classifyPreOCRedInput {
                                    HStack {
                                        Text("Classification (text-only):")
                                        Spacer()
                                        Text(est.classificationFormatted)
                                    }
                                }
                                if taggingMode == .automatic {
                                    HStack {
                                        Text("Tagging (~\(max(1, est.fileCount / 3)) segments):")
                                        Spacer()
                                        Text(est.taggingFormatted)
                                    }
                                }
                                taggingCallRows(est)
                                if enableCollectionSegmentation {
                                    HStack {
                                        Text("Collection ID:")
                                        Spacer()
                                        Text(est.collectionFormatted)
                                    }
                                }
                                if est.rotationCost > 0 {
                                    HStack {
                                        Text("Rotation:")
                                        Spacer()
                                        Text(est.rotationFormatted)
                                    }
                                }
                            }
                            .font(.caption)
                        }
                        segmentationCostLine.font(.caption)
                        if !useGateway && !useLocalAgent && !useAppleVision && !preOCRedInput
                            && effectiveModel.measuredModel.provider == .gemini {
                            let range = OCRRefusalFallback.pageCostRange(imageScale: imageScale / 100.0)
                            Text("Pages Gemini refuses are read by a second reader: \(CostEstimate.money(range.lowerBound))–\(CostEstimate.money(range.upperBound)) a page with a key, free with a Claude subscription. Not in the totals.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("ap.ocr.secondReaderCost")
                        }
                        if let line = ContainerLabelCapture.estimateNote(gateway: useGateway ? currentGatewayConfig : nil,
                                                                         preOCRedInput: preOCRedInput) {
                            Text(line)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("ap.ocr.labelReadCost")
                        }
                        if pageKindsActive && !droppedFiles.isEmpty {
                            PageKindBatchControl(store: pageKinds, plan: pageReaderPlan,
                                                 runDefault: pageKindRunDefault, runModel: pageKindRunModel,
                                                 assignment: pageKindAssignment)
                        }
                        let cascade = OCRCascade(routeID: ocrCascadeRoute, onDisagreement: ocrCascadeOnDisagreement)
                        if (!useGateway || currentGatewayConfig?.localEscalates == true) && !useLocalAgent && !preOCRedInput,
                           cascade.applies(to: effectiveModel.provider, model: effectiveModel),
                           let target = cascade.escalationModel,
                           let page = cascade.pageCost(imageScale: imageScale / 100.0) {
                            Text("Pages \(effectiveModel.displayName) fails\(cascade.onDisagreement ? ", or whose word count disagrees with Apple Vision's," : "") are read again by \(target.provider.rawValue) · \(target.displayName): about \(CostEstimate.money(page)) a page. Not in the totals.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("ap.ocr.cascadeCost")
                        }
                        if let t = timeEstimate {
                            Text("Processing time only: OCR \(t.ocrFormatted)\(t.rotationSeconds > 0 ? " · rotation \(t.rotationFormatted)" : "")\((taggingMode.llmTags || datingEnabled) ? " · metadata \(t.taggingFormatted)" : "").")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(useGateway ? "Estimates based on user-provided pricing. Actual gateway costs may differ." : "Estimates calibrated from actual API usage with archival photos.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(4)
            }
        }
    }

    // Keep the run action and its current blocker visible while setup and estimates scroll.
    private var runControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: startProcessing) {
                Label("Start", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .prominentButtonStyle()
            .disabled(!canStartProcessing)
            .accessibilityIdentifier("ap.ocr.start")

            if let reason = startBlockedReason {
                Label(reason, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.ocr.startBlockedReason")
                if !droppedFiles.isEmpty, visionTaggingUnavailable {
                    Button("Use No tagging") { TaggingMode.setPreference(.none) }
                        .accessibilityIdentifier("ap.ocr.useNoTagging")
                }
                if visionDatingUnavailable {
                    Button("Turn Off Dating") { savedDatingEnabled = false }
                        .accessibilityIdentifier("ap.ocr.turnOffDating")
                }
                if visionCollectionIDUnavailable {
                    Button("Turn Off Collection ID") { enableCollectionSegmentation = false }
                        .accessibilityIdentifier("ap.ocr.turnOffCollectionID")
                }
                if let model = selectedManagedReader,
                   reason == managedReaderSetupIssue, LocalModelStorage.shared.issue == nil,
                   currentGatewayConfig == nil,
                   ManagedOCRModel.offered().contains(model) {
                    switch managedOCR.state(model) {
                    case .installing, .removing: EmptyView()
                    default:
                        Button("Download…") { confirmOCRDownload = true }
                            .accessibilityIdentifier("ap.ocr.downloadReader")
                            .confirmationDialog("Download \(model.model.name)?", isPresented: $confirmOCRDownload,
                                                titleVisibility: .visible) {
                                Button("Download") { managedOCR.download(model) }
                            } message: {
                                Text(model.downloadNote)
                            }
                    }
                }
                if reason == systemReaderSetupIssue {
                    Button("Check Again", action: refreshSystemReaderAvailability)
                } else if let issue = localSegmentationIssue, reason == "Segmentation: " + issue,
                   LocalSegmenter.modelID() != LocalSegmenter.defaultModelID {
                    Button("Check Again") {
                        segmentationRoutes.localModelUnavailableReason =
                            LocalSegmenter.refusal(modelID: LocalSegmenter.modelID())
                    }
                }
            }
        }
    }

    @ViewBuilder private var postCorrectionEstimate: some View {
        if ocrPostCorrection, !droppedFiles.isEmpty {
            let notice: String = if let policy = OCRPostCorrection.policyReason(at: outputDirectory, store: settingsStore) {
                "Image correction is skipped. \(policy)"
            } else if visionLocalAutoDate {
                "This run stays on this Mac, so it skips OpenRouter image correction."
            } else if preOCRedInput || isPDFOnlyReOCR || useGateway || useLocalAgent
                        || effectiveBatchMode
                        || !customOCRPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                "This run skips image correction."
            } else if !segmentationRoutes.hasOpenRouterKey {
                "Image correction needs an OpenRouter key in Settings › APIs."
            } else if let model = OCRPostCorrection.model {
                "Image correction via OpenRouter adds about \(CostEstimate.money(OCRPostCorrection.estimatedCost(model: model))) per eligible page, outside the reading estimate."
            } else {
                "The image correction route is unavailable."
            }
            Text(notice)
                .font(.caption2).foregroundStyle(.primary)
                .accessibilityIdentifier("ap.ocr.postCorrectionCost")
        }
    }

    // MARK: - File Panel

    /// Whether the file pane is in an interactive review state
    private var isInReviewMode: Bool {
        processor.awaitingFinalReview
    }

    /// Whether a standalone review window is open over the main window (S-305).
    private var isReviewWindowOpen: Bool {
        processor.activeReviewWindowTitle != nil
    }

    /// Both Start and ⌘R use the same checks and the same explanation.
    private var canStartProcessing: Bool {
        !processor.isProcessing && !isInReviewMode && !isReviewWindowOpen && processor.canScheduleProcessing
            && collectionInterview == nil && startBlockedReason == nil
    }

    /// The first unmet Start condition. While a run is going, the Cancel control takes its place.
    private var startBlockedReason: String? {
        guard !processor.isProcessing else { return nil }
        if isInReviewMode { return "Finish the review on the right before starting another run." }
        if let title = processor.activeReviewWindowTitle {
            return "Review in progress: finish “\(title)” before starting another run."
        }
        if processor.pendingBatchInfo != nil { return "Resume or dismiss the pending batch above first." }
        if processor.pendingRunInfo != nil { return "Resume or dismiss the interrupted run above first." }
        if processor.pendingMixedPDFInfo != nil { return "Resume or dismiss the interrupted PDF run above first." }
        if processor.catalogueStopUnwinding { return "Waiting for the stopped run to finish closing." }
        if checkingInputLocation { return "Checking the selected files’ location…" }
        if startingMigration { return "Verifying the staged Migration Kit images…" }
        if isImportingClusterText { return "Reading institutional computing folder…" }
        if checkingCodexSignIn { return "Checking the Codex CLI sign-in…" }
        if droppedFiles.isEmpty {
            return preOCRedInput ? "Add PDFs or folders containing PDFs." : "Add images, PDFs or folders to process."
        }
        if migrationPreview.isChecking(droppedFiles) && !preOCRedInput { return "Checking the selected folders…" }
        if !stagedSelection.isEmpty,
           capture.hasCompletedHandoff(in: droppedFiles.filter { stagedSelection.contains($0) }) {
            return "This selection includes photos already filed. To process another capture, start from Live Capture."
        }
        if readingTree { return "Reading the folders inside…" }   // W47.ct-processor-intake
        if pageKindsActive, let assignment = pageKindAssignment, assignment.applies(to: pageKindRunDefault),
           !assignment.readers.isEmpty, pageKinds.pending > 0,
           droppedFiles.contains(where: { !PageKindStore.isPDF($0) && pageKinds.kind(for: $0) == nil }) {
            return "Identifying page kinds so each photo goes to its assigned reader…"
        }
        if let error = migrationPreview.error, !preOCRedInput { return error }
        if !isMigrationIntake && !visionWorkflowIsSupported {
            if visionTaggingUnavailable { return "Automatic subject tags need a text model. Choose one in Settings › Processing." }
            if visionDatingUnavailable { return "Dating needs a text model for these files. Choose one in Settings › Processing." }
            return "Identifying collections needs a text model."
        }
        if unavailableOpenRouterSelection != nil {
            return "Choose an available OpenRouter model in Settings › Processing before starting."
        }
        if let systemReaderSetupIssue { return systemReaderSetupIssue }
        if let gatewaySetupIssue { return gatewaySetupIssue }
        if runNeedsAPIKey && !hasConfiguredAPIKey {
            if useGateway && !useAppleVision { return "No gateway key is saved. Add it in Settings (⌘,)." }
            return "No \(selectedProvider.rawValue) API key is saved. Add one in Settings (⌘,)."
        }
        if let localSegmentationIssue { return "Segmentation: " + localSegmentationIssue }
        if let segmentationCredentialIssue {
            return "Segmentation: " + segmentationCredentialIssue + " Change the route or add a key in Settings."
        }
        if outputDirectory == nil { return "Choose an output folder." }
        return nil
    }

    private var canAddFiles: Bool {
        !isInReviewMode && !isReviewWindowOpen && !checkingInputLocation && (!startingMigration || processor.isProcessing) && treeQuestion == nil
    }

    private var filePanel: some View {
        let migrationRequest = migrationPreview.request(for: droppedFiles)
        // The header stays put above the list, so Add Files… and Clear are in reach at any scroll position
        // (it scrolled away with 60 files; W40.fix-processor-visual-polish).
        return VStack(alignment: .leading, spacing: 12) {
            ProcessingQueueBar(store: processor.runQueue, wait: processor.runQueue.wait(runQueueConditions),
                               isActive: isActive)
            HStack {
                Text("Files")
                    .font(.title2)
                    .fontWeight(.semibold)
                Spacer()
                if !isInReviewMode {
                    Button(action: selectFiles) {
                        Label("Add Files…", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canAddFiles)
                    if !droppedFiles.isEmpty || !foldersBeyondDepth.isEmpty || !processor.treeIntakeWarnings.isEmpty {
                        Button("Clear") {
                            guard !processor.isProcessing, !isReviewWindowOpen else { return }
                            replaceFiles(with: []); processor.jobs = []; processor.segments = []; processor.collectionSegments = []; processor.rotationReviewBaseDegrees = [:]; processor.progress = 0; processor.statusMessage = ""; processor.failedFiles = [:]
                        }
                            .buttonStyle(.bordered)
                            .disabled(processor.isProcessing || isReviewWindowOpen || startingMigration)
                    }
                }
            }
            LocalAIProgress(identifier: "ap.ocr.modelProgress")
            if !droppedSubfolders.isEmpty && !preOCRedInput {
                // W47.ct-processor-intake
                Text("Folders kept: each PDF is filed in the same folders inside the output folder.")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("ap.files.treeNote")
            }
            if let repeatedIntakeNote, !droppedFiles.isEmpty {
                Text(repeatedIntakeNote)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("ap.files.repeatNote")
            }
            if processor.isProcessing || isInReviewMode || isReviewWindowOpen {
                activeRunProgress
                    .layoutPriority(1)
            }
            if showsFileFilter {
                NavigationFilter("Filter Files", query: $fileQuery, focus: $fileFilterFocused,
                                 resume: focusFileList, close: closeFileFilter)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if droppedFiles.isEmpty {
                        dropZone
                            .frame(minHeight: 300)
                    } else {
                        if isMigrationIntake { migrationIntakeDetails }
                        fileList
                    }

                    // Segment summary
                    if !processor.segments.isEmpty {
                        Divider()
                        segmentSummary
                    }

                    // Collection summary
                    if !processor.collectionSegments.isEmpty {
                        Divider()
                        collectionSummary
                    }

                    // Review action buttons
                    if processor.awaitingFinalReview {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Review the tags and document breaks before continuing. Arrow keys to navigate, 1-4 to classify, Enter to edit.")
                                .font(.caption)
                                .foregroundStyle(.primary)
                            HStack(spacing: 12) {
                                if let review = processor.automaticReview {
                                    ReviewUndoButtons(history: review.history)
                                }
                                Button(action: { processor.redoTagging() }) {
                                    Label("Redo Segmentation & Tagging", systemImage: "arrow.counterclockwise")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                Button(action: { processor.confirmFinalReview() }) {
                                    Label("Complete", systemImage: "checkmark.circle.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .prominentButtonStyle()
                            }
                        }
                    }

                    // The finished run's summary and inspection actions can scroll with the file list.
                    runSummary
                }
            }
            .accessibilityIdentifier("ap.files.scroll")
        }
        .task(id: migrationRequest) {
            await refreshMigrationPreview(for: migrationRequest)
        }
        .sheet(isPresented: Binding(
            get: { editingFileIndex != nil },
            set: { if !$0 { editingFileIndex = nil } }
        )) {
            if let index = editingFileIndex, index < processor.jobs.count {
                SegmentationEditSheet(processor: processor, fileIndex: index, fileName: processor.jobs[index].sourceURL.lastPathComponent) {
                    editingFileIndex = nil
                }
            }
        }
    }

    private func refreshMigrationPreview(for request: ProcessFilesMigrationPreview.Request) async {
        let files = request.files
        let preview = await PDFGenerator.runWorker(priority: .utility) {
            Result { try StagedMigrationBatch(selection: files, groups: ProcessFilesTree.migrationGroups(in: files, verifyPages: false)) }
        }
        guard !Task.isCancelled, migrationPreview.apply(preview, for: request, selection: droppedFiles) else { return }
        if startsQueuedIntake {
            startsQueuedIntake = false
            if isActive && canStartProcessing { startProcessing() }
        }
    }

    private var migrationIntakeDetails: some View {
        // A button, not a `DisclosureGroup`: its triangle has no accessibility action (S-245).
        SheetDisclosure("Approved Migration Kit metadata and containers") {
            ForEach(migrationPreview.groups, id: \.folder) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.record.target).fontWeight(.medium)
                    let fields = group.record.documentFields.merging(group.record.fileFields) { current, _ in current }
                        .merging(group.record.containers) { current, _ in current }
                    ForEach(fields.keys.sorted(), id: \.self) { name in
                        if let fact = fields[name] {
                            let label = ContainerField(rawValue: name)?.label ??
                                name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2",
                                                          options: .regularExpression).capitalized
                            LabeledContent(label,
                                           value: fact.value.display)
                        }
                    }
                }
            }
        }
        .font(.caption)
    }

    private var treeIntakeWarnings: [String] {
        var warnings = ProcessFilesTree.depthWarning(foldersBeyondDepth).map { [$0] } ?? []
        guard !preOCRedInput, !flatDotFolders.isEmpty else { return warnings }
        let flatFolders = Set(droppedFiles.compactMap { file in
            droppedSubfolders[file] == nil ? flatDotFolders[file] : nil
        }).sorted()
        warnings += flatFolders.map { name in
            "The name “\(name)” starts with a dot. Its folder structure is skipped when filing PDFs."
        }
        return warnings
    }

    private var runSummary: some View {
        let warnings = showingPendingIntake ? treeIntakeWarnings : processor.treeIntakeWarnings
        let showStatus = !processor.isProcessing && !processor.statusMessage.isEmpty && !isInReviewMode && !isReviewWindowOpen
        return Group {
            if showStatus || !warnings.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if showStatus {
                        ProgressView(value: processor.progress)
                        Text(processor.statusMessage)
                            .fixedSize(horizontal: false, vertical: true)
                        if processor.didCompleteRun {
                            verticalScriptWarning
                            flaggedOCRWarning
                        }
                    }
                    ForEach(warnings, id: \.self) { warning in
                        Text(warning).textSelection(.enabled)
                    }
                }
                .font(.caption)
                .foregroundStyle(.primary)
            }
        }
    }

    private var activeRunProgress: some View {
        let stage = processor.drainingPages ? nil : processor.stageProgress
        let status = processor.drainingPages ? processor.pageDrainMessage : stage?.label ?? processor.statusMessage
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                ProcessingStageMeter(stage: stage, status: status,
                                     showsProgress: processor.isProcessing && !processor.isWaitingForProcessingReview)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let name = processor.skippableStageName {
                    Button("Skip \(name)") { processor.skipActiveStage() }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .disabled(processor.skipActiveStageRequested)
                        .accessibilityIdentifier("ap.ocr.skipStage")
                }
                if let reviewTitle = processor.activeReviewWindowTitle {
                    Button("Show Review Window") {
                        ReviewWindowRegistry.shared.bringToFront(matching: reviewTitle)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .accessibilityIdentifier("ap.ocr.showReviewWindow")
                }
                Button(processor.drainingPages ? "Stop Now" : "Cancel") { processor.requestStop() }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .accessibilityIdentifier("ap.ocr.cancelRun")
            }
            if processor.isProcessing { PlanPauseCaption() }
        }
        .font(.caption)
        .foregroundStyle(.primary)
    }

    /// W50.rc-proc-vertical-cjk-warning: files Apple Vision could not read because they are set in vertical columns,
    /// with the readers measured on vertical print. Nothing shows when there are none.
    @ViewBuilder private var verticalScriptWarning: some View {
        let displayedSources = Set(droppedFiles)
        let count = FlaggedOCRPage.verticalScriptFiles(in: processor.jobs.filter { displayedSources.contains($0.sourceURL) })
        if count > 0 {
            Text(VerticalScript.summary(files: count))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("ap.ocr.verticalScript")
        }
    }

    @ViewBuilder private var flaggedOCRWarning: some View {
        let displayedSources = Set(droppedFiles)
        let pages = FlaggedOCRPage.pages(in: processor.jobs).filter { displayedSources.contains($0.sourceURL) }
        if let page = pages.first {
            let sourcesByName = Dictionary(grouping: displayedSources, by: \.lastPathComponent)
            if pages.count == 1 {
                Text("This page may have read poorly.")
                Text("The reading had low confidence or disagreed with a second check.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.ocr.flaggedRemediation")
                flaggedPageActions(page, qualified: (sourcesByName[page.sourceURL.lastPathComponent]?.count ?? 0) > 1)
            } else {
                let expanded = expandedFlaggedRunID == processor.completedRunFirstJobID
                Button {
                    expandedFlaggedRunID = expanded ? nil : processor.completedRunFirstJobID
                } label: {
                    Label("\(pages.count) pages may have read poorly",
                          systemImage: expanded ? "chevron.down" : "chevron.right")
                }
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("ap.ocr.flaggedPages")
                Text("These readings had low confidence or disagreed with a second check.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.ocr.flaggedRemediation")
                if expanded {
                    ForEach(pages) { page in
                        let qualified = (sourcesByName[page.sourceURL.lastPathComponent]?.count ?? 0) > 1
                        flaggedPageActions(page, qualified: qualified)
                    }
                }
            }
        }
    }

    private func flaggedPageActions(_ page: FlaggedOCRPage, qualified: Bool) -> some View {
        Button {
            fileTextViewerTarget = FileTextViewerTarget(id: page.jobID, flaggedPage: page)
        } label: {
            Text("Inspect \(page.name(qualified: qualified))")
                .multilineTextAlignment(.leading)
        }
        .accessibilityIdentifier("ap.ocr.inspectFlaggedPage")
    }

    private func openImproveOCR(for page: FlaggedOCRPage) {
        guard !processor.isProcessing, improveOCR == nil else { return }
        guard let pdf = processor.outputURLMap[page.sourceURL], FileManager.default.fileExists(atPath: pdf.path) else {
            improveOCRMessage = "The filed PDF for this page could not be found."
            return
        }
        let sources = processor.completedOCRSourcesByPDF[pdf] ?? []
        let ordinal: Int?
        if sources == [page.sourceURL] {
            ordinal = (page.number ?? 1) - 1
        } else if sources.allSatisfy({ $0.pathExtension.lowercased() != "pdf" }) {
            ordinal = sources.firstIndex(of: page.sourceURL)
        } else {
            ordinal = nil
        }
        Task {
            let pairs = await PDFGenerator.runWorker(priority: .utility) {
                PDFDocument(url: pdf).flatMap { ImproveOCRPageLayout.targets(in: $0) }
            }
            guard !processor.isProcessing, improveOCR == nil, processor.outputURLMap[page.sourceURL] == pdf else { return }
            let textIndex = ordinal.flatMap { index in pairs.flatMap { $0.indices.contains(index) ? $0[index].textIndex : nil } }
            // A merged document can preselect a photo only when every source accounts for exactly one reading page.
            let canTarget = sources.count == 1 || pairs?.count == sources.count
            improveOCR = ImproveOCRSelection(files: [pdf],
                textPages: canTarget ? (textIndex.map { [pdf: [$0]] } ?? [:]) : [:])
        }
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(isTargeted ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor).opacity(0.3))
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.5))
            VStack(spacing: 12) {
                Image(systemName: preOCRedInput ? "doc.text" : "photo.stack")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)   // decorative; the text below says what the zone is for
                Text(checkingInputLocation ? "Checking file location…" : (preOCRedInput ? "Drop PDFs or folders here" : "Drop images, PDFs or folders here"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("or use Add Files…")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            .allowsHitTesting(false)
            if canAddFiles {
                DropReceiver(isTargeted: $isTargeted) { urls in
                    handleDroppedURLs(urls)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("ap.ocr.dropZone")
    }

    /// Segmentation decided on the phone (Live Capture handoff), shown next to each file so the
    /// finished box/folder/start/continuation marks appear before processing and aren't redone.
    private func capturePreGroupedClassification(at index: Int) -> DocumentClassification? {
        guard captureBoundaries.count == droppedFiles.count,
              captureTypes.count == droppedFiles.count,
              index < droppedFiles.count else { return nil }
        switch captureTypes[index] {
        case .box: return .boxLabel
        case .folder: return .folderLabel
        case .document: return captureBoundaries[index] ? .documentStart : .documentContinuation
        }
    }

    /// Review shortcuts index the visible drop, while the running standard route holds only image jobs.
    private func reviewJobIndex(for rowIndex: Int) -> Int? {
        guard droppedFiles.indices.contains(rowIndex),
              !processor.reOCRSourceURLs.contains(droppedFiles[rowIndex]) else { return nil }
        return processor.jobs.firstIndex { $0.sourceURL == droppedFiles[rowIndex] }
    }

    /// W41.app-page-kind — the row's kind and reader, with its menu; nothing when kind routing is off.
    @ViewBuilder private func pageKindLine(_ url: URL) -> some View {
        if pageKindsActive {
            PageKindRowLine(store: pageKinds, url: url, guidance: .bundled, runDefault: pageKindRunDefault,
                            runModel: pageKindRunModel, assignment: pageKindAssignment)
                .padding(.trailing, 8)
        }
    }

    private var fileList: some View {
        let visibleFiles = filteredFiles
        let fileIndices = indicesByFile
        let facing = processor.facingSpreadsByOriginal
        let jobsBySource = Dictionary(processor.jobs.map { ($0.sourceURL, $0) }, uniquingKeysWith: { _, last in last })
        let documentTags = documentTagsBySource(jobsBySource)
        return ZStack {
            ScrollViewReader { scrollProxy in
                LazyVStack(alignment: .leading, spacing: 2) {
                    if visibleFiles.isEmpty {
                        Text("No matching files").foregroundStyle(.secondary).padding()
                    }
                    ForEach(visibleFiles, id: \.self) { url in
                        let index = fileIndices[url] ?? 0
                        let pair = facing[url] ?? []
                        let pageJobs = pair.compactMap { jobsBySource[$0] }
                        let rowJob = pageJobs.first(where: { $0.status == .failed }) ?? pageJobs.first ?? jobsBySource[url]
                        let job = rowJob.map { processor.automaticReviewPreview(for: $0) }
                        let tags = pair.isEmpty ? documentTags[url] : Self.spreadDocumentTags(pair, in: documentTags)
                        let itemID = job?.id.uuidString ?? url.path
                        FileRowView(
                            url: url,
                            job: job,
                            appliedTags: tags ?? job?.appliedTags ?? [],
                            showTags: tags != nil || processor.awaitingFinalReview,
                            isFocused: isInReviewMode ? index == reviewFocusedIndex : fileSelection.contains(url),
                            isReOCRSource: processor.reOCRSourceURLs.contains(url) || !pair.isEmpty,
                            isReadingFiles: (processor.isProcessing || isReviewWindowOpen) && !isInReviewMode,
                            willAutoFallback: processor.willAutoFallback(rowJob),
                            actions: ItemActionHandler { action, id in performFileAction(action, on: id) },
                            isExpanded: expandedFileID == itemID,
                            presetClassification: capturePreGroupedClassification(at: index)
                        )
                        .overlay(alignment: .bottomTrailing) {
                            if pair.isEmpty { pageKindLine(url) }
                            else { Text("2 reading pages").font(.caption).foregroundStyle(.secondary).padding(.trailing, 8) }
                        }
                        .contentShape(Rectangle())
                        .id(url)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("ap.files.row.\(url.lastPathComponent)")
                        .accessibilityAddTraits((isInReviewMode ? index == reviewFocusedIndex : fileSelection.contains(url))
                                                ? .isSelected : [])
                        .onTapGesture(count: 2) {
                            if isInReviewMode, let jobIndex = reviewJobIndex(for: index) {
                                editingFileIndex = jobIndex
                            }
                        }
                        .onTapGesture(count: 1) {
                            fileListFocused = true
                            if isInReviewMode {
                                reviewFocusedIndex = index
                            } else {
                                selectQueuedFile(url, modifiers: NSEvent.modifierFlags)
                                if !NSEvent.modifierFlags.contains(.command) {
                                    expandedFileID = (expandedFileID == itemID) ? nil : itemID
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onChange(of: currentFile) { _, file in
                    if let file { withAnimation { scrollProxy.scrollTo(file, anchor: .center) } }
                }
                .onChange(of: processor.awaitingFinalReview) { _, entering in
                    // Reset review focus each time a review begins — otherwise a smaller second run leaves
                    // reviewFocusedIndex out of range, so no row shows the focus ring and the 1–4
                    // classification keys silently do nothing. Covers all entry paths (run/batch/resume).
                    if entering {
                        reviewFocusedIndex = droppedFiles.indices.first {
                            reviewJobIndex(for: $0) != nil
                        } ?? 0
                    }
                }
            }
            if canAddFiles {
                DropReceiver(isTargeted: .constant(false)) { urls in
                    handleDroppedURLs(urls)
                }
            }
        }
        .focusable(isActive)
        .focused($fileListFocused)
        .filePreviewSheet($filePreview, onDismiss: focusFileList)
        .windowNavigation(isActive ? fileNavigation : [:], contentFocused: fileListFocused, filterFocused: fileFilterFocused)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard fileListFocused, press.isUnmodifiedNavigationKey else { return .ignored }
            moveFile(press.key == .upArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(.return) {
            guard let jobIndex = focusedReviewJobIndex else { return .ignored }
            editingFileIndex = jobIndex
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "1")) { press in
            guard press.isUnmodifiedNavigationKey, let jobIndex = focusedReviewJobIndex else { return .ignored }
            processor.editReviewClassification(at: jobIndex, to: .documentStart)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "2")) { press in
            guard press.isUnmodifiedNavigationKey, let jobIndex = focusedReviewJobIndex else { return .ignored }
            processor.editReviewClassification(at: jobIndex, to: .documentContinuation)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "3")) { press in
            guard press.isUnmodifiedNavigationKey, let jobIndex = focusedReviewJobIndex else { return .ignored }
            processor.editReviewClassification(at: jobIndex, to: .boxLabel)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "4")) { press in
            guard press.isUnmodifiedNavigationKey, let jobIndex = focusedReviewJobIndex else { return .ignored }
            processor.editReviewClassification(at: jobIndex, to: .folderLabel)
            return .handled
        }
    }

    /// Project document tags onto their first source before the file-name filter is applied.
    /// An empty entry suppresses a continuation's tags. Sources outside document segments keep their own tags.
    private func documentTagsBySource(_ jobs: [URL: OCRJob]) -> [URL: [String]] {
        var tags: [URL: [String]] = [:]
        for segment in processor.segments where !segment.isBox && !segment.isFolder {
            guard let first = segment.pdfURLs.first else { continue }
            let firstTags = jobs[first].map { processor.automaticReviewPreview(for: $0).appliedTags } ?? []
            let remaining = segment.pdfURLs.dropFirst()
            tags[first] = firstTags.isEmpty
                ? remaining.lazy.compactMap { jobs[$0]?.appliedTags }.first { !$0.isEmpty } ?? []
                : firstTags
            for source in remaining { tags[source] = [] }
        }
        return tags
    }

    /// The Files pane represents both reading pages of a split scan with one photo row.
    private static func spreadDocumentTags(_ pages: [URL], in tags: [URL: [String]]) -> [String]? {
        let documentPages = pages.compactMap { tags[$0] }
        guard !documentPages.isEmpty else { return nil }
        var seen = Set<String>()
        return documentPages.joined().filter { seen.insert($0).inserted }
    }

    private var indicesByFile: [URL: Int] {
        Dictionary(droppedFiles.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }

    private var filteredFiles: [URL] {
        let query = fileQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? droppedFiles : droppedFiles.filter { $0.lastPathComponent.localizedStandardContains(query) }
    }

    private var currentFile: URL? {
        if isInReviewMode {
            return droppedFiles.indices.contains(reviewFocusedIndex) ? droppedFiles[reviewFocusedIndex] : nil
        }
        return queueCursor
    }

    private var focusedReviewJobIndex: Int? {
        guard isInReviewMode, fileListFocused, let currentFile, filteredFiles.contains(currentFile) else { return nil }
        return reviewJobIndex(for: reviewFocusedIndex)
    }

    private var fileNavigation: WindowNavigation.Actions {
        var actions: WindowNavigation.Actions = [
            .find: {
                fileListFocused = false
                showsFileFilter = true
                fileFilterFocused = true
            },
        ]
        let order = filteredFiles
        if ProcessorNavigation.neighbor(in: order, from: currentFile, by: -1) != nil {
            actions[.previousItem] = { moveFile(-1) }
        }
        if ProcessorNavigation.neighbor(in: order, from: currentFile, by: 1) != nil {
            actions[.nextItem] = { moveFile(1) }
        }
        if let file = currentFile, order.contains(file) {
            actions[.preview] = { filePreview = file }
            if !isInReviewMode && !fileSelection.isEmpty {
                actions[.extendPreviousItem] = { moveFile(-1, extending: true) }
                actions[.extendNextItem] = { moveFile(1, extending: true) }
            }
        }
        if !removableFiles.isEmpty { actions[.remove] = removeQueuedFiles }
        if showsFileFilter { actions[.escape] = closeFileFilter }
        else if !fileListFocused { actions[.escape] = focusFileList }
        return actions
    }

    private var removableFiles: Set<URL> {
        let conditions = processor.runQueueConditions
        guard canAddFiles, !readingTree, !conditions.runActive, !conditions.runHeld,
              !conditions.draining, !conditions.recoveryPending else { return [] }
        return fileSelection.intersection(filteredFiles).subtracting(lastRunFiles)
    }

    private func removeQueuedFiles() {
        let removing = removableFiles
        guard !removing.isEmpty, !TextEditingGuard.isEditingText else { return }

        // Keep phone metadata aligned and retain a group's start when its first photo is removed.
        let kept = droppedFiles.indices.filter { !removing.contains(droppedFiles[$0]) }
        if !captureBoundaries.isEmpty {
            let keptCapture = kept.filter { captureBoundaries.indices.contains($0) }
            captureTypes = retainedValues(captureTypes, at: keptCapture)
            captureQualities = retainedValues(captureQualities, at: keptCapture)
            captureYears = retainedValues(captureYears, at: keptCapture)
            captureMonths = retainedValues(captureMonths, at: keptCapture)
            captureHistoricalDates = retainedValues(captureHistoricalDates, at: keptCapture)
            captureSubjects = retainedValues(captureSubjects, at: keptCapture)
            captureBoundaries = ProcessorNavigation.retainedBoundaries(captureBoundaries, keeping: keptCapture)
        }
        stagedSelection.subtract(removing)
        droppedSubfolders = droppedSubfolders.filter { !removing.contains($0.key) }
        flatDotFolders = flatDotFolders.filter { !removing.contains($0.key) }
        droppedFiles = kept.map { droppedFiles[$0] }
        fileSelection.subtract(removing)
        if let queueCursor, removing.contains(queueCursor) { self.queueCursor = nil }
        if let queueAnchor, removing.contains(queueAnchor) { self.queueAnchor = queueCursor }
        expandedFileID = nil
        if droppedFiles.isEmpty {
            replaceFiles(with: [])
            closeFileFilter()
        }
    }

    private func retainedValues<T>(_ values: [T], at indices: [Int]) -> [T] {
        guard values.count == captureBoundaries.count else { return [] }
        return indices.map { values[$0] }
    }

    private func selectQueuedFile(_ file: URL, modifiers: NSEvent.ModifierFlags = []) {
        if modifiers.contains(.command) {
            if fileSelection.remove(file) != nil {
                queueCursor = filteredFiles.first { fileSelection.contains($0) }
                queueAnchor = queueCursor
                return
            }
            fileSelection.insert(file)
            queueAnchor = file
        } else if modifiers.contains(.shift), let queueAnchor,
                  let anchor = filteredFiles.firstIndex(of: queueAnchor), let end = filteredFiles.firstIndex(of: file) {
            fileSelection = Set(filteredFiles[min(anchor, end)...max(anchor, end)])
        } else {
            fileSelection = [file]
            queueAnchor = file
        }
        queueCursor = file
    }

    private func moveFile(_ direction: Int, extending: Bool = false) {
        guard let next = ProcessorNavigation.neighbor(in: filteredFiles, from: currentFile, by: direction) else { return }
        focusFileList()
        if isInReviewMode, let index = indicesByFile[next] {
            reviewFocusedIndex = index
        } else {
            selectQueuedFile(next, modifiers: extending ? .shift : [])
        }
    }

    private func focusFileList() {
        fileFilterFocused = false
        fileListFocused = !droppedFiles.isEmpty
    }

    private func closeFileFilter() {
        guard fileFilterFocused || !TextEditingGuard.isEditingText else { return }
        showsFileFilter = false
        fileQuery = ""
        focusFileList()
    }

    // MARK: - Per-item actions (Files pane inline disclosure)

    private func performFileAction(_ action: ItemAction, on itemID: String) {
        guard let jobIndex = processor.jobs.firstIndex(where: { $0.id.uuidString == itemID }) else { return }
        if processor.reOCRSourceURLs.contains(processor.jobs[jobIndex].sourceURL)
            || processor.completedFacingPages.contains(processor.jobs[jobIndex].sourceURL) {
            guard action == .viewText else { return }
        }
        switch action {
        case .retry:
            guard !isReviewWindowOpen, !processor.isProcessing || isInReviewMode else { return }
            guard let outDir = outputDirectory else { return }
            // Prevent re-entrant retries while this job is already being OCR'd.
            guard processor.jobs[jobIndex].status != .processing else { return }
            Task {
                await processor.retryOne(
                    index: jobIndex, outputDirectory: outDir)
            }
        case .changeRotation:
            guard !isReviewWindowOpen, !processor.isProcessing || isInReviewMode else { return }
            fileRotationRetryTarget = FileRotationRetryTarget(jobIndex: jobIndex)
        case .viewText:
            fileTextViewerTarget = FileTextViewerTarget(id: processor.jobs[jobIndex].id)
        case .reclassify:
            guard !isReviewWindowOpen else { return }
            editingFileIndex = jobIndex
        case .revealFiles:
            break
        }
    }

    private var segmentSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Document Segments (\(processor.segments.count))")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(processor.segments.enumerated()), id: \.offset) { index, seg in
                    HStack(spacing: 6) {
                        if seg.isBox {
                            Circle().fill(.red).frame(width: 8, height: 8)
                        } else if seg.isFolder {
                            Circle().fill(.purple).frame(width: 8, height: 8)
                        } else {
                            Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                        }
                        Text("Segment \(index + 1): \(seg.pdfURLs.count) page\(seg.pdfURLs.count == 1 ? "" : "s")")
                            .font(.caption)
                        if seg.isBox { Text("(Box)").font(.caption).foregroundStyle(.red) }
                        if seg.isFolder { Text("(Folder)").font(.caption).foregroundStyle(.purple) }
                        Spacer()
                    }
                }
            }
        }
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var collectionSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Collections (\(processor.collectionSegments.count))")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(processor.collectionSegments.enumerated()), id: \.offset) { _, seg in
                    HStack(spacing: 6) {
                        Circle().fill(.orange).frame(width: 8, height: 8)
                        Text("\(seg.collectionName): \(seg.fileURLs.count) file\(seg.fileURLs.count == 1 ? "" : "s")")
                            .font(.caption)
                        Spacer()
                    }
                }
            }
        }
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Actions

    private func handleDroppedURLs(_ urls: [URL]) {
        admit(urls, sortAll: true)
    }

    private func admitShortcutURLs(_ urls: [URL]) async -> ProcessorShortcutBridge.Admission {
        guard let check = admit(urls, sortAll: true) else {
            return .refused((isInReviewMode || isReviewWindowOpen) ? "Finish the current review and try again."
                            : "Finish the current file selection and try again.")
        }
        return await check.value
    }

    /// W52.proc-migration-wizard-ui: hand staged Migration Kit folders directly into Process Files as a clean batch.
    /// Validates every folder's migration-intake.json and admission gates BEFORE touching any current selection.
    private func admitMigrationIntakeFolders(_ folders: [URL]) async -> ProcessorShortcutBridge.Admission {
        guard !folders.isEmpty else { return .refused("No staged folders were provided.") }
        guard canAddFiles else {
            return .refused((isInReviewMode || isReviewWindowOpen) ? "Finish the current review and try again."
                            : "Finish the current file selection and try again.")
        }
        let generation = intakeGeneration
        let check = Task { () -> ProcessorShortcutBridge.Admission in
            defer { inputLocationCheck = nil }
            // 1. Verify every staged folder contains a valid migration-intake.json (never silently fall back to bare OCR).
            struct IntakeError: LocalizedError {
                let message: String
                var errorDescription: String? { message }
            }
            let validated: Result<ProcessFilesTree.Intake, Error> = await PDFGenerator.runWorker(priority: .userInitiated) {
                Result {
                    var orderedFiles: [URL] = []
                    for folder in folders {
                        guard let record = try MigrationIntake.read(in: folder) else {
                            throw IntakeError(message: "Missing migration-intake.json in “\(folder.lastPathComponent)”.")
                        }
                        let pageURLs = record.imageURLs(in: folder)
                        guard !pageURLs.isEmpty,
                              pageURLs.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
                            throw IntakeError(message: "Staged images are missing in “\(folder.lastPathComponent)”.")
                        }
                        orderedFiles.append(contentsOf: pageURLs)
                    }
                    let groups = try ProcessFilesTree.migrationGroups(in: orderedFiles, verifyPages: false)
                    guard groups.count == folders.count,
                          try StagedMigrationBatch(selection: orderedFiles, groups: groups) != nil else {
                        throw StagedMigrationBatch.Failure.incompleteSelection
                    }
                    return ProcessFilesTree.Intake(files: orderedFiles, subfolders: [:],
                                                   foldersBeyondDepth: [], flatDotFolders: [:])
                }
            }
            let intake: ProcessFilesTree.Intake
            switch validated {
            case .success(let value): intake = value
            case .failure(let error):
                return .refused("Could not load staged Migration Kit folders. \(error.localizedDescription)")
            }

            // 2. Confirm cloud-drive / location use BEFORE modifying the existing selection.
            let approved = await CloudDriveWarning.confirmUse(of: folders)
            guard !Task.isCancelled, generation == intakeGeneration else {
                return .refused("The file selection was cancelled.")
            }
            guard approved else { return .refused("The location was not approved.") }
            guard !isInReviewMode, !isReviewWindowOpen else { return .refused("Finish the current review and try again.") }

            // 3. Give the staged images their own batch. Active or held runs already have a separate queue.
            let conditions = processor.runQueueConditions
            if !conditions.runActive && !conditions.runHeld {
                guard droppedFiles.isEmpty else {
                    return .refused("Clear the current file list in Process Files when you’re ready, then send the staged migration again.")
                }
                if preOCRedInput { preOCRedInput = false }
            }
            return add(intake)
        }
        inputLocationCheck = check
        return await check.value
    }

    /// W47.ct-processor-intake: a folder holding folders is read as a tree only when the user says so; otherwise, and
    /// for every other drop, its own files as before (`ProcessFilesTree.collect`).
    @discardableResult
    private func admit(_ urls: [URL], sortAll: Bool) -> Task<ProcessorShortcutBridge.Admission, Never>? {
        guard canAddFiles, !urls.isEmpty else { return nil }
        let generation = intakeGeneration
        let check = Task { () -> ProcessorShortcutBridge.Admission in
            defer { inputLocationCheck = nil }
            let approved = await CloudDriveWarning.confirmUse(of: urls)
            guard !Task.isCancelled, generation == intakeGeneration else {
                return .refused("The file selection was cancelled.")
            }
            guard approved else { return .refused("The location was not approved.") }
            guard !isInReviewMode, !isReviewWindowOpen else { return .refused("Finish the current review and try again.") }
            // W49.proc-run-queue: files dropped or added while a run is active are queued, by `add`, once their folders
            // are read the way the idle intake reads them (S-083).
            return admitCheckedURLs(urls, sortAll: sortAll)
        }
        inputLocationCheck = check
        return check
    }

    /// The headless test drivers make their own processors and keep their queue in memory; the window's is saved.
    private static var savesRunQueue: Bool {
#if DEBUG
        if ProcessInfo.processInfo.environment["ARCHIVEPROC_HEADLESS"] == "1", !ProcessorUITestConfiguration.isActive {
            return false
        }
#endif
        return true
    }

    /// The processor's half of the advance decision, and the view's: intake in progress, and files listed since the
    /// last run started (`ProcessingRunQueue.advance`).
    private var runQueueConditions: ProcessingRunQueue.AdvanceConditions {
        var conditions = processor.runQueueConditions
        conditions.intakeBusy = checkingInputLocation || treeQuestion != nil || readingTree
            || collectionInterview != nil || startingMigration
        conditions.listHasNewFiles = !Set(droppedFiles).isSubset(of: lastRunFiles)
        return conditions
    }

    private func advanceRunQueueIfReady() {
        guard isActive, let next = processor.runQueue.advance(runQueueConditions) else { return }
        let check = processor.runQueue.checkFiles(for: next)
        if !check.identityChanged.isEmpty {
            let changed = check.identityChanged.count
            let first = check.identityChanged[0].lastPathComponent
            processor.statusMessage = "Queued batch “\(next.label)” was not started: \(changed) file\(changed == 1 ? "" : "s") "
                + "changed source identity since being queued (first: \(first)). Re-add the files from the intended archive."
            return
        }
        let files = check.admitted
        replaceFiles(with: [])
        if !check.missing.isEmpty {
            let gone = check.missing.count
            processor.statusMessage = "Queued batch “\(next.label)”: \(gone) file\(gone == 1 ? " is" : "s are") no longer "
                + "where \(gone == 1 ? "it was" : "they were") and \(gone == 1 ? "was" : "were") left out."
        }
        add(ProcessFilesTree.Intake(files: files, subfolders: next.subfolders,
                                    foldersBeyondDepth: next.foldersBeyondDepth, flatDotFolders: next.flatDotFolders))
        if !preOCRedInput && !files.isEmpty {
            startsQueuedIntake = true
        } else if canStartProcessing {
            startProcessing()
        }
    }

    private func admitCheckedURLs(_ urls: [URL], sortAll: Bool) -> ProcessorShortcutBridge.Admission {
        let holding = urls.filter(ProcessFilesTree.hasSubfolders)
        guard holding.isEmpty else {
            treeQuestion = TreeQuestion(urls: urls, sortAll: sortAll, names: holding.map(\.lastPathComponent))
            return .awaitingFolderChoice
        }
        return add(ProcessFilesTree.collect(urls, accept: isImageFile, sortAll: sortAll, readSubfolders: false))
    }

    @discardableResult
    private func add(_ given: ProcessFilesTree.Intake) -> ProcessorShortcutBridge.Admission {
        let noFiles = "No supported files were found in the selection."
        let conditions = processor.runQueueConditions
        if conditions.runActive || conditions.runHeld {
            // W49.proc-run-queue: queued behind the run, without the files it or a waiting batch already has (S-083).
            // A run waiting in manual tagging has `isProcessing` false, and its list is not to be added to either.
            let result = processor.runQueue.enqueue(given.files, activeURLs: droppedFiles, subfolders: given.subfolders,
                                                    flatDotFolders: given.flatDotFolders,
                                                    foldersBeyondDepth: given.foldersBeyondDepth)
            repeatedIntakeNote = result.skipped.isEmpty ? nil : Self.repeatedIntakeNote(result.skipped, queued: true)
            if result.addedCount > 0 { return .queued(result.addedCount) }
            return .refused(repeatedIntakeNote ?? noFiles)
        }
        // S-048: a file already in the list, however it is named, is not listed or read a second time.
        let (intake, repeated) = ProcessFilesTree.withoutRepeats(given, listed: droppedFiles)
        repeatedIntakeNote = repeated.isEmpty ? nil : Self.repeatedIntakeNote(repeated)
        showingPendingIntake = true
        droppedFiles.append(contentsOf: intake.files)
        droppedSubfolders.merge(intake.subfolders) { $1 }
        flatDotFolders.merge(intake.flatDotFolders) { $1 }
        var seen = Set(foldersBeyondDepth)
        foldersBeyondDepth.append(contentsOf: intake.foldersBeyondDepth.filter { seen.insert($0).inserted })
        guard !intake.files.isEmpty else { return .refused(repeatedIntakeNote ?? noFiles) }
        return .added(intake.files.count)
    }

    private static func repeatedIntakeNote(_ repeated: [URL], queued: Bool = false) -> String {
        let first = repeated[0].lastPathComponent
        let where_ = queued ? "already in this run or the queue" : "already listed"
        return repeated.count == 1 ? "\(where_.prefix(1).uppercased() + where_.dropFirst()), not added again: \(first)."
            : "\(repeated.count) files \(where_), not added again, the first \(first)."
    }

    private func replaceFiles(with files: [URL]) {
        droppedFiles = files
        fileSelection = []
        queueCursor = nil
        queueAnchor = nil
        filePreview = nil
        showsFileFilter = false
        fileQuery = ""
        fileFilterFocused = false
        lastRunFiles = []
        stagedSelection = []
        captureBoundaries = []
        captureTypes = []
        captureQualities = []
        captureYears = []
        captureMonths = []
        captureHistoricalDates = []
        captureSubjects = []
        droppedSubfolders = [:]
        flatDotFolders = [:]
        foldersBeyondDepth = []
        processor.treeIntakeWarnings = []
        repeatedIntakeNote = nil
        migrationPreview.reset()
        startsQueuedIntake = false
        showingPendingIntake = false
        intakeGeneration += 1
        readingTree = false
    }

    /// The answer to `treeQuestion`. Reading a whole tree is done off the main thread.
    private func answer(_ question: TreeQuestion, readSubfolders: Bool) {
        treeQuestion = nil
        guard readSubfolders else {
            add(ProcessFilesTree.collect(question.urls, accept: isImageFile, sortAll: question.sortAll, readSubfolders: false))
            return
        }
        let preOCRed = preOCRedInput, urls = question.urls, sortAll = question.sortAll
        let generation = intakeGeneration
        readingTree = true
        Task {
            let intake = await Task.detached(priority: .userInitiated) {
                ProcessFilesTree.collect(urls, accept: { ProcessFilesTree.isInput($0, preOCRed: preOCRed) }, sortAll: sortAll)
            }.value
            guard generation == intakeGeneration else { return }
            readingTree = false
            add(intake)   // queued if a run has started meanwhile
        }
    }

    private func selectFiles() {
        guard canAddFiles else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        // Include folders so Open can admit the selection instead of just navigating into it.
        panel.allowedContentTypes = [.image, .jpeg, .png, .tiff, .pdf, .folder]
        if panel.runModal() == .OK {
            admit(panel.urls, sortAll: false)   // W47.ct-processor-intake
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select Output Folder"
        panel.message = "Choose a folder for the new PDFs. " + CloudDriveWarning.catalogueAdvice
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outputDirectory = url
    }

    private func pickInstitutionalComputeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Use This Folder"
        panel.message = "Choose the output folder of an institutional-computing run: the folder that holds its _meta folder."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        isImportingClusterText = true
        Task {
            defer { isImportingClusterText = false }
            guard await CloudDriveWarning.confirmUse(of: [folder]) else { return }
            clusterImportProblem = nil
            let result = await Task.detached { Result { try InstitutionalComputeImport.load(folder: folder) } }.value
            switch result {
            case .success(let loaded) where loaded.count == 0:
                clusterImportProblem = "\(folder.lastPathComponent) has no page with an image hash, cluster name and text to match. Use output from the institutional-computing kit."
            case .success(let loaded):
                institutionalComputeImport = loaded
            case .failure(let error):
                clusterImportProblem = error.localizedDescription
            }
        }
    }

    private func isImageFile(_ url: URL) -> Bool {
        // Pre-OCRed input is the PDF-only tagging path. Otherwise accept images AND PDFs: images OCR
        // normally, a multi-page PDF auto-routes to the re-OCR transform, and a single-page PDF is
        // OCR'd like an image. A wrong-type file is still rejected at the door.
        ProcessFilesTree.isInput(url, preOCRed: preOCRedInput)
    }

    private func replaceFilesForResume(_ urls: [URL]) {
        replaceFiles(with: urls)
        if let captureHandoff = OCRProcessor.savedCatalogueRun()?.captureHandoffPhotos {
            stagedSelection = Set(captureHandoff.keys).intersection(urls)
            capture.registerHandoff(Array(stagedSelection))
        }
    }

    private func resumePendingBatch() {
        guard processor.canScheduleProcessing else { return }
        let apiKey = readAPIKey()
        guard !apiKey.isEmpty else { reportUnreadableAPIKey(); return }
        if let urls = processor.pendingBatchFileURLs {
            replaceFilesForResume(urls)
        }
        processor.passSourceTags = false
        processor.taggingMode = taggingMode
        processor.rotationMode = rotationMode
        processor.rotationReviewMode = DefaultsKeys.rotationReviewMode()
        processor.exportOriginals = outputImageFile   // legacy fallback; a v2 runtime snapshot wins on resume
        processor.mergeDocuments = mergeDocuments
        processor.tagVocabulary = tagVocabulary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        processor.scheduleProcessing {
            await processor.resumeBatch(apiKey: apiKey)
        }
    }

    private func resumePendingRun(readWithoutClusterText: Bool = false,
                                  skips: ResumeStageSkips = ResumeStageSkips()) {
        guard processor.canScheduleProcessing else { return }
        let apiKey: String
        if case .direct = processor.pendingRunBackend {
            guard pendingRunResumeBlockReason == nil else { return }
            apiKey = readAPIKey()
            guard !apiKey.isEmpty else { reportUnreadableAPIKey(); return }
        } else {
            apiKey = ""
        }
        guard let key = processor.pendingRunResumeKey(fieldKey: apiKey) else { return }
        if let urls = processor.pendingRunFileURLs {
            replaceFilesForResume(urls)
        }
        processor.passSourceTags = false
        processor.taggingMode = taggingMode
        processor.rotationMode = rotationMode
        processor.rotationReviewMode = DefaultsKeys.rotationReviewMode()
        processor.exportOriginals = outputImageFile   // legacy fallback; a v2 runtime snapshot wins on resume
        processor.mergeDocuments = mergeDocuments
        processor.tagVocabulary = tagVocabulary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        processor.scheduleProcessing {
            await processor.resumeRun(apiKey: key, readWithoutClusterText: readWithoutClusterText, skips: skips)
        }
    }

    private func resumePendingMixedPDF(readWithoutClusterText: Bool = false) {
        guard processor.canScheduleProcessing else { return }
        if let urls = processor.pendingMixedPDFFileURLs { replaceFilesForResume(urls) }
        let apiKey = standInAPIKey ?? "" // The resume record resolves its own provider's saved key.
        processor.scheduleProcessing {
            await processor.resumeMixedPDF(apiKey: apiKey, keyProvider: effectiveProvider,
                                           readWithoutClusterText: readWithoutClusterText)
        }
    }

    /// Start, unless the output collection says its pages must not train and this run would send them where they
    /// may: then the warning asks first (W46.training-optout-run).
    private func startProcessing() {
        guard canStartProcessing else { return }
        if let warning = trainingRunWarning() {
            trainingWarning = warning
            return
        }
        beginProcessing()
    }

    /// The warning for this run, or nil: the output folder's collection, its project and the general layer, as the
    /// run freezes them, and the reader and the segmenter as the run would send their pages.
    private func trainingRunWarning() -> String? {
        guard let outDir = outputDirectory else { return nil }
        var doc: CollectionSettingsDocument?
        if case .document(let d) = CollectionSettingsFile.read(in: outDir) { doc = d }
        let resolver = SettingsLayerStore.shared.resolver(for: doc)
        guard resolver.resolve(.noTraining).value.bool == true else { return nil }
        var resources = SettingsResources(macMemoryGB: SettingsLayerStore.thisMacMemoryGB)
        resources.trainingOff = Set(resolver.resolve(.trainingOff).value.strings ?? [])
        let gatewayKnown = SettingsTraining.gatewayHasKnownTerms(currentGatewayConfig)
        var ways: [(SettingsTraining.RunWay, String)] = [
            (SettingsTraining.readingWay(provider: effectiveProvider, modelID: effectiveModel.id,
                                         gateway: currentGatewayConfig != nil, gatewayKnown: gatewayKnown,
                                         localAgent: currentLocalAgentConfig?.tool),
             "reading and tagging the pages"),
        ]
        // Apple Vision's judgement pass sends its text to the chosen provider on that provider's key.
        if usesVisionJudgmentForRun {
            ways.append((SettingsTraining.readingWay(provider: selectedProvider, modelID: selectedModel.id, gateway: false,
                                                     localAgent: nil), "judging and tagging Vision's text"))
        }
        // The direct-provider path's other readers (`OCRProcessor`: the gateway and the Local Agent are the user's
        // single route): a kind's own reader, the cascade's escalation, and a refused page's second reader.
        let gateway = currentGatewayConfig
        let direct = currentLocalAgentConfig == nil && gateway == nil
        if direct {
            for choice in Set(pageReaderPlan.pages.values.map { "\($0.choice.provider.rawValue)|\($0.choice.modelID)" }).sorted() {
                let parts = choice.split(separator: "|", maxSplits: 1).map(String.init)
                guard let provider = LLMProvider(rawValue: parts[0]) else { continue }
                ways.append((SettingsTraining.readingWay(provider: provider, modelID: parts.count > 1 ? parts[1] : "",
                                                         gateway: false, localAgent: nil), "reading pages of one kind"))
            }
        }
        if direct || (gateway?.isLocalModel == true && gateway?.localEscalates == true),
           let escalation = OCRCascade.fromDefaults().escalationModel {
            ways.append((SettingsTraining.readingWay(provider: escalation.provider, modelID: escalation.id, gateway: false,
                                                     localAgent: nil), "reading the pages the first reader fails"))
        }
        if direct && !useAppleVision {
            ways += SettingsTraining.refusalFallbackWays(
                claudeByPlan: segmentationRoutes.claudeUsesCLI,
                openRouterKey: KeychainHelper.exists(account: LLMProvider.openrouter.rawValue),
                mistralKey: KeychainHelper.exists(account: LLMProvider.mistral.rawValue))
                .map { ($0, "reading a page the first reader refuses") }
        } else if gateway == nil, currentLocalAgentConfig?.tool == .gemini {
            // W52.proc-agy-refusal-fallback: a page Gemini refuses through `agy` goes to the other readers.
            ways += SettingsTraining.refusalFallbackWays(
                claudeByPlan: segmentationRoutes.claudeUsesCLI,
                openRouterKey: KeychainHelper.exists(account: LLMProvider.openrouter.rawValue),
                mistralKey: KeychainHelper.exists(account: LLMProvider.mistral.rawValue),
                codexCLI: CodexWindowTransport.binaryPath() != nil)
                .map { ($0, "reading a page the first reader refuses") }
        }
        var routes = segmentationRoutes
        routes.chatGPTRoute = segmentationChatGPTRoute
        routes.hasCodexCLI = CodexWindowTransport.binaryPath() != nil
        ways += SettingsTraining.segmentationWays(segmentationPlan, routes: routes,
                                                  options: try? SegmentationOptions.loadBundled())
            .map { ($0, "finding where documents begin") }
        return SettingsTraining.runWarning(ways, resources: resources)
    }

    /// W47.ct-processor-intake: the tree's folders for the files listed now (a file removed from the list is not).
    private var plannedSubfolders: [URL: String] {
        guard !droppedSubfolders.isEmpty, !preOCRedInput else { return [:] }
        let listed = Set(droppedFiles)
        return droppedSubfolders.filter { listed.contains($0.key) }
    }

    /// Start, once a tree's level map has been offered for the output folder (W47.ct-processor-intake).
    private func beginProcessing() {
        guard let outDir = outputDirectory else { return }
        if let tree = ProcessFilesTree.treeHoldingOutput(subfolders: plannedSubfolders, outputDirectory: outDir) {
            processor.statusMessage = ProcessFilesTree.overlapMessage(tree)
            return
        }
        if !isMigrationIntake, let draft = ProcessFilesTree.levelsToOffer(files: droppedFiles, subfolders: plannedSubfolders,
                                                      outputDirectory: outDir) {
            containerLevelsError = nil
            containerLevels = draft
            return
        }
        runProcessing()
    }

    private func runProcessing(confirmedMonthlyLimit: Bool = false, verifiedCodexBinary: String? = nil) {
        OCRProcessor.requestNotificationPermissionIfNeeded()
        refreshSystemReaderAvailability()
        guard canStartProcessing, let outDir = outputDirectory else { return }
        // A confirmation sheet may have been open while a key or sign-in changed. Check again
        // before creating the processing task, including when Start is reached by shortcut.
        if windowSegmentationSpec != nil {
            segmentationRoutes = SegmentationRoutes.currentPreselecting()
            if localSegmentationIssue != nil || segmentationCredentialIssue != nil { return }
        }
        if let gatewaySetupIssue {
            processor.statusMessage = gatewaySetupIssue
            return
        }
        let provider = effectiveProvider
        let model = effectiveModel
        let useBatch = effectiveBatchMode
        if let warning = unavailableOpenRouterSelection {
            processor.statusMessage = warning
            return
        }
        // The listing can refresh off the main actor between resolution and the availability check.
        if provider == .openrouter, !useGateway, !useLocalAgent,
           let id = modelStore.selectedModelIDs[provider.rawValue], !id.isEmpty, id != model.id {
            processor.statusMessage = OpenRouterRoute.unavailableMessage(id)
            return
        }
        if !confirmedMonthlyLimit, let limit = settingsStore.resolver(at: outDir).monthlyLimitUSD {
            let pricedModel = usesVisionJudgmentForRun && !isPDFOnlyReOCR ? selectedModel : model
            let usesReader = !preOCRedInput || classifyPreOCRedInput
            guard !usesReader || ProcessFilesMonthlySpend.hasPrice(model: pricedModel, gateway: currentGatewayConfig,
                                                     localAgent: currentLocalAgentConfig,
                                                     claudeBilling: claudeUsage.billing(for: claudeBinary)) else {
                processor.statusMessage = "This reader has no price estimate. Choose a priced or free reader to use the monthly spending limit."
                return
            }
            let spent = settingsStore.spentThisMonthUSD()
            let remaining = ProcessFilesMonthlySpend.remaining(limit: limit, spent: spent)
            let readingCost = useLocalAgent ? 0 : CostEstimator.runTotal(
                images: costEstimate, directPDFPages: pdfPageEstimate, batch: useBatch)
            let estimate = readingCost + (segmentationRow?.apiDollars ?? 0)
            if !ProcessFilesMonthlySpend.fits(estimate, remaining: remaining) {
                let detail = useBatch
                    ? "The app submits the provider batch only if all its requests fit within the remaining budget."
                    : "The app stops before the next paid step that would exceed the limit and saves the results it can resume."
                monthlyLimitWarning = "This run is estimated at \(CostEstimate.money(estimate)). About "
                    + "\(CostEstimate.money(remaining)) remains of this month's \(CostEstimate.money(limit)) limit. \(detail)"
                return
            }
        }
        if segmentationChatGPTRoute == .codexCLI,
           windowSegmentationSpec?.voters.contains(where: { $0.provider == .openai }) == true,
           let binary = CodexWindowTransport.binaryPath(), binary != verifiedCodexBinary {
            let inputFiles = droppedFiles
            let generation = intakeGeneration
            let plan = segmentationPlan
            let partner = localSegmenterPartner
            let warning = trainingRunWarning()
            checkingCodexSignIn = true
            Task {
                do {
                    try await CodexWindowTransport(binaryPath: binary).verifySignIn()
                } catch WindowTransportError.fatal(let message) {
                    checkingCodexSignIn = false
                    processor.statusMessage = message
                    return
                } catch {
                    checkingCodexSignIn = false
                    return
                }
                checkingCodexSignIn = false
                // A changed intake or routing choice needs a new Start and its normal confirmations.
                guard generation == intakeGeneration, droppedFiles == inputFiles, outputDirectory == outDir,
                      segmentationPlan == plan, localSegmenterPartner == partner,
                      segmentationChatGPTRoute == .codexCLI, CodexWindowTransport.binaryPath() == binary,
                      trainingRunWarning() == warning else { return }
                runProcessing(confirmedMonthlyLimit: confirmedMonthlyLimit, verifiedCodexBinary: binary)
            }
            return
        }
        let apiKey = readAPIKey()
        if runNeedsAPIKey && apiKey.isEmpty {
            reportUnreadableAPIKey()
            return
        }

        intakeGeneration += 1   // a tree still being read is not added to a started run
        readingTree = false
        let trimmedPrompt = customOCRPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = SegmentationContext(
            previousTextCharCount: 0,
            sendPreviousImage: !isMigrationIntake && !useAppleVision && sendPreviousImage && segmentationPlan.usesPerPageClassifier,
            customPrompt: trimmedPrompt.isEmpty ? nil : trimmedPrompt,
            imageScale: imageScale / 100.0
        )
        processor.passSourceTags = false
        processor.taggingMode = taggingMode
        processor.rotationMode = rotationMode
        processor.rotationReviewMode = DefaultsKeys.rotationReviewMode()
        // Pre-grouped segmentation only applies when the loaded files match a Live Capture handoff.
        if hasCaptureGrouping {
            processor.preGroupedBoundaries = captureBoundaries
            processor.preGroupedTypes = captureTypes
            processor.preGroupedQualities = captureQualities.count == droppedFiles.count ? captureQualities : []
            processor.preGroupedYears = captureYears.count == droppedFiles.count ? captureYears : []
            processor.preGroupedMonths = captureMonths.count == droppedFiles.count ? captureMonths : []
            processor.preGroupedHistoricalDates = captureHistoricalDates.count == droppedFiles.count ? captureHistoricalDates : []
            processor.preGroupedSubjects = captureSubjects.count == droppedFiles.count ? captureSubjects : []
            processor.exportOriginals = outputImageFile   // two-file output: also emit a sized image
        } else {
            processor.preGroupedBoundaries = []
            processor.preGroupedTypes = []
            processor.preGroupedQualities = []
            processor.preGroupedYears = []
            processor.preGroupedMonths = []
            processor.preGroupedHistoricalDates = []
            processor.preGroupedSubjects = []
            processor.exportOriginals = outputImageFile
        }
        processor.mergeDocuments = mergeDocuments
        processor.pageReaders = pageReaderPlan   // W41.app-page-kind; the run ignores it where it does not apply
        processor.institutionalComputeImport = allowsPageReaders ? institutionalComputeImport : nil   // W41.app-institutional-compute
        processor.plannedOutputSubfolders = plannedSubfolders   // W47.ct-processor-intake
        processor.treeIntakeWarnings = treeIntakeWarnings
        showingPendingIntake = false
        processor.tagVocabulary = tagVocabulary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let gateway = currentGatewayConfig
        let chatGPTWindowRoute = segmentationChatGPTRoute
        let reviewWholeRun: Bool
        if case .windows = segmentationPlan {
            reviewWholeRun = reviewAllProposedBoundaries
        } else {
            reviewWholeRun = reviewDocumentSegmentation
        }
        startingMigration = isMigrationIntake
        processor.scheduleProcessing {
            defer { startingMigration = false }
            await processor.startProcessing(
                files: droppedFiles,
                provider: provider,
                model: model,
                thinkingLevel: !useAppleVision && !useGateway && model.supportsThinking ? selectedThinking : nil,
                apiKey: useAppleVision ? "" : apiKey,
                visionTextAPIKey: usesVisionJudgmentForRun ? apiKey : nil,
                outputDirectory: outDir,
                batchMode: useBatch,
                enableTagging: enableTagging,
                datingEnabled: datingEnabled,
                enableCollectionSegmentation: useAppleVision && !visionUseLLMJudgment ? false : enableCollectionSegmentation,
                confirmCollectionIDs: (!useAppleVision || visionUseLLMJudgment) && confirmCollectionIDs && enableCollectionSegmentation,
                reviewDocumentSegmentation: (!useAppleVision || visionUseLLMJudgment) && reviewDocumentSegmentation && enableCollectionSegmentation,
                reviewFreshDocumentSegmentation: reviewWholeRun,
                preOCRedInput: preOCRedInput,
                skipAlreadyProcessed: skipAlreadyProcessed,
                segmentationContext: context,
                gatewayConfig: gateway,
                localAgent: currentLocalAgentConfig,
                postCorrectionRequested: ocrPostCorrection && !useGateway && !useLocalAgent,
                chatGPTWindowRoute: chatGPTWindowRoute,
                facingSpreadOrder: splitFacingPages ? facingSpreadOrder : nil,
                reviewSpread: { proposal in await processor.askAboutFacingSpread(proposal) }
            )
        }
    }
}

private struct MonthlyLimitPresentation: ViewModifier {
    @Binding var warning: String?
    let start: () -> Void

    func body(content: Content) -> some View {
        content.alert("This run may reach the monthly spending limit",
                      isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } })) {
            Button("Start Within Limit") {
                warning = nil
                start()
            }
            Button("Cancel", role: .cancel) { warning = nil }
        } message: {
            Text(warning ?? "")
        }
    }
}

/// W46.training-optout-run: Start's question when the run would send a collection's pages where they may train a
/// provider's models. Kept out of `OCRView.body` for the type-check reason below.
private struct TrainingWarningPresentation: ViewModifier {
    @Binding var warning: String?
    let runAnyway: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("These pages may train a provider's models",
                   isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } })) {
                Button("Run anyway") {
                    warning = nil
                    runAnyway()
                }
                Button("Cancel", role: .cancel) { warning = nil }
            } message: {
                Text(warning ?? "")
            }
    }
}

/// W40.fix-processor-instcompute-resume-silent: a resume whose cluster folder is gone asks before its pages are
/// bought from the run's model. Kept out of `OCRView.body` for the same type-check reason as the stage's below.
private struct InstitutionalComputeResumePresentation: ViewModifier {
    @ObservedObject var processor: OCRProcessor
    /// Resume again, reading without the cluster's text; true for the interrupted mixed PDF run.
    let readWithModel: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .alert(processor.institutionalComputeResumePrompt?.title ?? "",
                   isPresented: Binding(get: { processor.institutionalComputeResumePrompt != nil }, set: { _ in })) {
                Button("Read with the run's model") {
                    let mixedPDF = processor.institutionalComputeResumePrompt?.mixedPDF ?? false
                    processor.institutionalComputeResumePrompt = nil
                    readWithModel(mixedPDF)
                }
                Button("Stop", role: .cancel) { processor.declineInstitutionalComputeResume() }
            } message: {
                Text(processor.institutionalComputeResumePrompt?.message ?? "")
            }
    }
}

/// The window stage's presentations, kept out of `OCRView.body`: with them inline its modifier chain grew past what
/// the Tart VM's compiler would type-check ("unable to type-check this expression in reasonable time").
private struct SegmentationStagePresentations: ViewModifier {
    @ObservedObject var processor: OCRProcessor

    func body(content: Content) -> some View {
        content
            // W36.seg-opt-review: the flagged pass, and the choice when a window run cannot finish.
            .reviewWindow(isPresented: $processor.awaitingFlaggedReview, title: "Check Flagged Boundaries") {
                FlaggedBoundaryReviewSheet(processor: processor)
            }
            // W36.seg-opt-subscription: the Claude plan's first measurement on this account.
            .alert("Your Claude plan, measured",
                   isPresented: Binding(get: { processor.planCheckPrompt != nil }, set: { _ in })) {
                Button("Go on") { processor.answerPlanCheck(goOn: true) }
                Button("Stop here", role: .cancel) { processor.answerPlanCheck(goOn: false) }
            } message: {
                Text((processor.planCheckPrompt?.message ?? "")
                     + "\n\nLater folders show this figure before they start. Go on with this folder?")
            }
            .alert(processor.windowStopPrompt?.title ?? WindowStopPrompt.defaultTitle,
                   isPresented: Binding(get: { processor.windowStopPrompt != nil }, set: { _ in })) {
                Button("Check the rest myself") { processor.answerWindowStop(.checkMyself) }
                    .keyboardShortcut(.defaultAction)
                if processor.windowStopPrompt?.billedSwitches.contains(.openAI) == true {
                    Button("Use billed OpenAI API") { processor.answerWindowStop(.useBilledAPI(.openAI)) }
                }
                if let claude = processor.windowStopPrompt?.billedSwitches.first(where: { $0 != .openAI }) {
                    Button("Use billed \(claude.name)") { processor.answerWindowStop(.useBilledAPI(claude)) }
                }
                // Stop is offered only when a recovery journal can keep the run's progress.
                if processor.windowStopPrompt?.canResumeLater == true {
                    Button("Stop and resume later", role: .cancel) { processor.answerWindowStop(.stop) }
                }
            } message: {
                Text((processor.windowStopPrompt?.message ?? "")
                     + (processor.windowStopPrompt?.billedSwitches.map { "\n\n" + $0.message }.joined() ?? "")
                     + (processor.windowStopPrompt?.canResumeLater == true
                        ? "\n\nYou can check every boundary the model did not answer yourself, or stop and resume later."
                        : "\n\nYou can check every boundary the model did not answer yourself."))
            }
    }
}
