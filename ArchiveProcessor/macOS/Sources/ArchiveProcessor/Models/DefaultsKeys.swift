import Foundation

/// Single source of truth for the app's `UserDefaults` / `@AppStorage` key strings.
///
/// The Process Files / Settings / Tools / Live Capture views (and the OCR/Capture services) share durable
/// state ONLY through exact key-string equality. Hand-typing the same key as a literal in several files means
/// one typo silently splits a setting — the writer stores under the wrong key and the reader sees the default,
/// with no compiler error. Referencing these constants makes every key compiler-checked and defined once.
///
/// INVARIANT: never change the string value of an existing constant — the value IS the persisted key, so
/// changing it orphans users' saved settings (same rule as the persisted enums in `ProviderModels`). The
/// constant name may be refactored freely; the string must not. Add new keys as needed.
///
/// Intentionally NOT here (dynamic / interpolated keys, handled elsewhere): the per-provider selected-model id
/// (`ModelSelectionStore.modelKey(for:)`, i.e. selectedModelId_<provider>) and the per-account key-wizard
/// prefixes (keyValidated_ / keyOCRTested_ / keySaveFailed_). Keychain account names are not UserDefaults keys.
enum DefaultsKeys {
    static let hideSetupWizardCard = "hideSetupWizardCard"
    static let localAIWeightBudget = "localAIWeightBudgetGB"
    static let localAIOmissions = "localAIOmissions"

    // Provider / model / thinking
    static let selectedProvider = "selectedProvider"
    static let selectedThinking = "selectedThinking"

    // OpenAI-compatible gateway
    static let useGateway = "useGateway"
    static let gatewayBaseURL = "gatewayBaseURL"
    static let gatewayModelID = "gatewayModelID"
    static let gatewayDisplayName = "gatewayDisplayName"
    static let gatewayInputCost = "gatewayInputCost"
    static let gatewayOutputCost = "gatewayOutputCost"
    static let gatewayUpstreamProvider = "gatewayUpstreamProvider"
    static let gatewayLocalModel = "gatewayLocalModel"   // W41.app-local-models: the gateway is a model on this Mac
    static let gatewayLocalEscalates = "gatewayLocalEscalates"   // …and its failed pages may go to the escalation model
    /// W49.proc-managed-local-ocr: the gateway is a model the app downloads and runs itself (`ManagedOCRModel`'s raw
    /// value, empty for none). The fields above, the user's own server, stay as they were.
    static let gatewayManagedModel = "gatewayManagedModel"

    // Local Agent CLI backend (a locally installed, subscription-authenticated CLI — no API key).
    // Additive + opt-in; mutually exclusive with useGateway (the XOR is enforced in SettingsView).
    static let useLocalAgent = "useLocalAgent"
    static let localAgentTool = "localAgentTool"           // LocalAgentTool rawValue (claude/gemini/codex)
    static let localAgentBinaryPath = "localAgentBinaryPath" // optional absolute path override (blank ⇒ auto-detect)
    static let localAgentModel = "localAgentModel"         // optional model override (blank ⇒ CLI default)

    // Apple Vision OCR backend (on-device, no API key). Mutually exclusive with gateway / Local Agent.
    static let useAppleVision = "useAppleVision"
    /// When Apple Vision is the OCR backend, opt in to a separate direct LLM for text-only
    /// classification, segmentation, dates, and generated tags. Disabled keeps the fully-offline
    /// transcription-only workflow.
    static let visionUseLLMJudgment = "visionUseLLMJudgment"
    static let visionLanguages = "visionLanguages"                 // comma-separated BCP-47 tags
    static let readerLanguages = "readerLanguages"                 // canonical WritingCatalog.language IDs for every reader
    static let visionFastRecognition = "visionFastRecognition"
    static let visionMinimumConfidence = "visionMinimumConfidence" // 0...1
    static let visionCustomVocabulary = "visionCustomVocabulary"   // comma/newline-separated words
    static let ocrPostCorrection = "ocrPostCorrection"

    // W41.app-ocr-cascade (`OCRCascade`)
    static let ocrCascadeRoute = "ocrCascadeRoute"                 // "<provider>|<model id>"; empty = off
    static let ocrCascadeOnDisagreement = "ocrCascadeOnDisagreement"
    // W41.app-page-kind (`PageKindRouting`): tell each page's kind, and send handwritten pages to a handwriting
    // reader (the two-way split, owner 2026-11-24); off by default
    static let ocrPageKindRouting = "ocrPageKindRouting"
    static let wizardReadingAssignment = "wizardReadingAssignment"
    static let visionPhotoRetry = "visionPhotoRetry"

    // Input & processing
    static let batchMode = "batchMode"
    static let preOCRedInput = "preOCRedInput"
    static let skipAlreadyProcessed = "skipAlreadyProcessed"   // incremental processing: skip inputs whose output PDF already exists + is newer
    static let ocrWorkerCount = "ocrWorkerCount"
    static let imageResolutionPercent = "imageResolutionPercent"
    static let standardImageSizeMB = "standardImageSizeMB"
    static let pdfImageSizeMB = "pdfImageSizeMB"
    static let textColumns = "textColumns"
    static let exportedImageSizeMB = "exportedImageSizeMB"
    static let outputImageFile = "outputImageFile"
    static let sendPreviousImage = "sendPreviousImage"
    static let customOCRPrompt = "customOCRPrompt"
    static let mergeDocuments = "mergeDocuments"

    // Rotation
    static let rotationModeRaw = "rotationModeRaw"
    static let reviewRotation = "reviewRotation"
    static let splitFacingPages = "splitFacingPages"
    static let facingSpreadOrder = "facingSpreadOrder"

    // Tagging & segmentation
    static let taggingModeRaw = "taggingModeRaw"
    static let datingEnabled = "datingEnabled"
    /// `SegmentationApproach` rawValue: who proposes the run's boundaries (W36.seg-opt-engine). Absent ⇒ manual.
    static let segmentationApproach = "segmentationApproach"
    /// `ClaudeRoute` rawValue: Claude's windows by API key or by the user's own `claude` plan, asked only when both
    /// exist (W36.seg-opt-subscription). Absent ⇒ API key.
    static let segmentationClaudeRoute = "segmentationClaudeRoute"
    /// `ChatGPTRoute` rawValue: ChatGPT's windows by API key, app sign-in, or Codex CLI. Absent ⇒ API key.
    static let overrideBreakConnection = "overrideBreakConnection"
    static let segmentationChatGPTRoute = "segmentationChatGPTRoute"
    /// `SegmentationApproach` rawValue of the online approach the 2B on this Mac is checked against
    /// (`SegmentationOptions.partnerApproaches`, W46.seg-review-rule): the user then checks the gaps where the two
    /// disagree. An option, never a default. Absent, empty or unknown ⇒ none, and the 2B flags by its own level.
    static let localSegmenterPartner = "localSegmenterPartner"
    /// Sign in with ChatGPT's `ext_agent_host_id` for this installation: made once, reused on every sign-in. Not a
    /// secret; the tokens are in the Keychain (`KeychainChatGPTCredentialStore`).
    static let chatGPTHostID = "chatGPTHostID"
    /// OpenAI's "You're using your ChatGPT plan" welcome has been shown (it is shown on the first sign-in only).
    static let chatGPTPlanWelcomeShown = "chatGPTPlanWelcomeShown"
    /// `PlanCalibrationStore` JSON: the plan meter's points per notional dollar, measured on this account.
    static let segmentationPlanCalibration = "segmentationPlanCalibration"
    /// The `local` approach's server and model (W41.app-local-seg): an mlx-vlm server on this Mac, and the repository
    /// it loads the corpus-trained 2B from. Absent ⇒ `LocalSegmenter.defaultBaseURL` / `defaultModelID`.
    static let localSegmenterBaseURL = "localSegmenterBaseURL"
    static let localSegmenterModelID = "localSegmenterModelID"
    static let enableCollectionSegmentation = "enableCollectionSegmentation"
    static let confirmCollectionIDs = "confirmCollectionIDs"
    /// W47.ct-processor-capture — read box and folder label photos into container fields at capture. Absent ⇒ on.
    static let readContainerLabels = "readContainerLabels"
    /// W46.p23-box-folder-turned-photos — Process Files reads the box and folder router at all four turns. Absent ⇒ on.
    static let boxFolderAllTurns = "boxFolderAllTurns"
    /// W49.proc-gemma-request-verify — `ContainerLabelGemma.RequestStyle` rawValue, no UI. Absent ⇒ `current`.
    static let containerLabelGemmaRequest = "containerLabelGemmaRequest"
    static let reviewDocumentSegmentation = "reviewDocumentSegmentation"
    static let reviewAllProposedBoundaries = "reviewAllProposedBoundaries"
    static let macItemFields = "macItemFields"
    static let tagVocabulary = "tagVocabulary"

    // Output & logging
    static let outputDirectory = "outputDirectory"
    static let writeLogFile = "writeLogFile"

    // Live Capture
    static let liveProcessingMode = "liveProcessingMode"
    static let liveRelayDir = "liveRelayDir"         // shared directory root for the file-relay transport
    static let driveClientId = "driveClientId"       // Google OAuth Desktop client id for the cloud relay (secret in Keychain acct "DriveClientSecret")

    // Onboarding / key wizard
    static let hasSeenKeyOnboarding = "hasSeenKeyOnboarding"
    static let keychainExplained = "keychainExplained"
    /// The general interview (W46.settings-interviews) has been shown once, answered or skipped.
    static let hasSeenGeneralInterview = "hasSeenGeneralInterview"
    /// W49.proc-settings-redesign-core: Settings › Advanced › "Offer lower-scoring and experimental choices" — the
    /// Advanced route rows (`RouteTier`) are offered in the pickers and the settings sheet. Absent ⇒ off.
    static let offerExperimentalRoutes = "offerExperimentalRoutes"
    /// The segmentation approach `SegmentationApproach.preselect` saved for the user: the app's pick, not their change.
    static let segmentationApproachPreselected = "segmentationApproachPreselected"

    // Tools
    static let modelTestSelections = "modelTestSelections"


    // Processing history (bounded log of completed Process-Files runs; JSON-encoded [ProcessingRun])
    static let processingHistory = "processingHistory"

    // W52.proc-pdf-settings-wizard: Scanned PDFs mode's own choices, one JSON `ScannedPDFSettings` value
    static let scannedPDFSettings = "scannedPDFSettings"
}
