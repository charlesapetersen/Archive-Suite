import SwiftUI
import ProcessorCore
import ArchiveCore

/// Settings › Advanced (W49.proc-settings-redesign-core, §5.5): the lower-scoring and experimental choices (owner call
/// 15, all kept, off by default), the optional heavy downloads, custom endpoints and the raw fields, and the tuning
/// switches. Each group says why it is here; any of them in use is named on Settings › Processing.
struct SettingsAdvancedTab: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.splitFacingPages) private var splitFacingPages = false
    @AppStorage(DefaultsKeys.facingSpreadOrder) private var facingSpreadOrder: FacingSpread.Order = .leftToRight
    @AppStorage(DefaultsKeys.offerExperimentalRoutes) private var offerExperimental = false
    @AppStorage(DefaultsKeys.ocrPostCorrection) private var ocrPostCorrection = false
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.selectedThinking) private var selectedThinking: ThinkingLevel = .low
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL = ""
    @AppStorage(DefaultsKeys.gatewayModelID) private var gatewayModelID = ""
    @AppStorage(DefaultsKeys.gatewayDisplayName) private var gatewayDisplayName = ""
    @AppStorage(DefaultsKeys.gatewayInputCost) private var gatewayInputCost: Double = -1
    @AppStorage(DefaultsKeys.gatewayOutputCost) private var gatewayOutputCost: Double = -1
    @AppStorage(DefaultsKeys.gatewayUpstreamProvider) private var gatewayUpstreamProvider: LLMProvider = .anthropic
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalModel = false
    @AppStorage(DefaultsKeys.gatewayLocalEscalates) private var gatewayLocalEscalates = false
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    @AppStorage(DefaultsKeys.localAgentModel) private var localAgentModel = ""
    @AppStorage(DefaultsKeys.customOCRPrompt) private var customOCRPrompt = ""
    @AppStorage(DefaultsKeys.ocrCascadeRoute) private var ocrCascadeRoute = ""
    @AppStorage(DefaultsKeys.ocrCascadeOnDisagreement) private var ocrCascadeOnDisagreement = false
    @AppStorage(DefaultsKeys.visionFastRecognition) private var visionFastRecognition = false
    @AppStorage(DefaultsKeys.visionMinimumConfidence) private var visionMinimumConfidence: Double = 0
    @AppStorage(DefaultsKeys.visionCustomVocabulary) private var visionCustomVocabulary = ""
    @AppStorage(DefaultsKeys.preOCRedInput) private var preOCRedInput = false
    @AppStorage(DefaultsKeys.sendPreviousImage) private var sendPreviousImage = false
    @AppStorage(DefaultsKeys.imageResolutionPercent) private var imageScale: Double = 100
    @AppStorage(DefaultsKeys.standardImageSizeMB) private var standardImageSizeMB: Double = 3.0
    @AppStorage(DefaultsKeys.ocrWorkerCount) private var ocrWorkerCount: Int = 4
    @AppStorage(DefaultsKeys.writeLogFile) private var writeLogEnabled = false
    @ObservedObject private var modelStore = ModelSelectionStore.shared
    @State private var keyed: Set<LLMProvider> = []
    @State private var showManageModels = false
    @State private var processingOptions: AdvisorWizard.AdvancedTab?
    @State private var server: LocalModelRoute.Server = .lmStudio
    @State private var pickID = ""
    @State private var checkStatus: String?
    @State private var checking = false
    @AppStorage(DefaultsKeys.outputImageFile) private var outputImageFile = false
    @AppStorage(DefaultsKeys.exportedImageSizeMB) private var exportedImageSizeMB = 3.0
    @AppStorage(DefaultsKeys.overrideBreakConnection) private var overrideConnection = false
    @State private var routes = SegmentationRoutes.none
    @State private var showConnection = false
    @State private var inspectSignIn = false
    @State private var confirmReset = false
    @State private var gatewayExpanded = false
    @State private var cliExpanded = false
    @State private var localSegExpanded = false
    @State private var clusterExpanded = false
    @State private var visionTuningExpanded = false
    @State private var downloadsExpanded = false
    @State private var historicalDatesExpanded = false

    private typealias SizingBounds = SessionProcessingConfig.Bounds
    private var selectedModel: LLMModel { modelStore.model(for: selectedProvider) }
    private let memoryGB = LocalModelRoute.thisMacMemoryGB
    private var picks: [LocalModelRoute.Pick] { LocalModelRoute.picks(memoryGB: memoryGB) }
    private var pick: LocalModelRoute.Pick? { picks.first { $0.id == pickID } ?? picks.first }

    private var exportSection: some View {
        Section("Additional output") {
            Toggle("Also export a separate JPEG image", isOn: $outputImageFile)
                .accessibilityIdentifier("ap.settings.outputImageFile")
                .id(SettingsSearchDestination.jpeg)
            if outputImageFile {
                HStack {
                    Slider(value: $exportedImageSizeMB, in: SizingBounds.imageMB, step: 0.5) { Text("Exported image target") }
                        .accessibilityIdentifier("ap.settings.exportedImageSize")
                    Text("\(exportedImageSizeMB.formatted()) MB").monospacedDigit()
                }
            }
        }
        .disabled(preOCRedInput)
    }

    private var breakConnection: some View {
        Section {
            FormDisclosure(title: "Document break connection", identifier: "ap.settings.breakOverride", isExpanded: $showConnection) {
                Toggle("Override the reader connection for ChatGPT", isOn: $overrideConnection)
                    .accessibilityIdentifier("ap.settings.overrideConnection")
                if overrideConnection {
                    ChatGPTPlanControls(routes: $routes, canInspectSavedSignIn: inspectSignIn)
                        .onAppear {
                            routes.hasOpenAIKey = keyed.contains(.openai)
                            routes.hasCodexCLI = CodexWindowTransport.binaryPath() != nil
                            routes.chatGPTRoute = ChatGPTRoute.stored()
                            inspectSignIn = KeychainHelper.exists(account: KeychainChatGPTCredentialStore.account)
                        }
                }
            }
        }
    }

    private var processingSection: some View {
        Section("Processing options") {
            HStack {
                Button("Batch settings…") { processingOptions = .batch }
                    .accessibilityIdentifier("ap.settings.openBatchSettings")
                Button("Per-stage models…") { processingOptions = .advisor }
                    .accessibilityIdentifier("ap.settings.openStageModels")
                Button("Range charts…") { processingOptions = .range }
                    .accessibilityIdentifier("ap.settings.openRangeCharts")
            }
            .buttonStyle(.bordered)
        }
    }

    private var datesSection: some View {
        Section("Dates") {
            FormDisclosure(title: "Historical dates", identifier: "ap.settings.historicalDates.disclosure",
                           scrollID: SettingsSearchDestination.historicalDates, isExpanded: $historicalDatesExpanded) {
                HistoricalDateSettings()
                    .id(scope.effectiveScope == .collection ? scope.folder : nil)
            }
            VStack(alignment: .leading, spacing: 2) {
                Picker(selection: Binding(get: { scope.resolve(.dateImageEveryDocument).value.bool ?? false },
                                          set: { scope.set(.dateImageEveryDocument, .bool($0)) })) {
                    Text("Only when the text has no year").tag(false)
                    Text("Every document").tag(true)
                } label: {
                    HelpLabel("Stamp and image dates", help: "When Dating is on, the app can look for dates in page images, such as received stamps. Choosing Every document adds a reading even when the text already contains a year.")
                }
                .accessibilityIdentifier("ap.settings.dateImage")
                LayeredSourceLine(key: .dateImageEveryDocument)
            }
            .id(SettingsSearchDestination.stampDates)
        }
    }

    var body: some View {
        Form {
            processingSection
            datesSection
            exportSection
            breakConnection
            experimentalSection
            downloadsSection
            endpointsSection
            tuningSection
            Section {
                HStack {
                    Spacer()
                    Button("Restore Advanced Tuning Defaults…") { confirmReset = true }
                        .accessibilityIdentifier("ap.settings.advanced.resetAll")
                }
                .id(SettingsSearchDestination.restoreAdvanced)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            keyed = Set(LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) })
            SessionProcessingConfig.normalizeSizingDefaults()
            gatewayExpanded = useGateway && gatewayManagedModel.isEmpty
            cliExpanded = useLocalAgent
            localSegExpanded = (UserDefaults.standard.string(forKey: DefaultsKeys.localSegmenterBaseURL) ?? LocalSegmenter.defaultBaseURL) != LocalSegmenter.defaultBaseURL
                || (UserDefaults.standard.string(forKey: DefaultsKeys.localSegmenterModelID) ?? LocalSegmenter.defaultModelID) != LocalSegmenter.defaultModelID
            clusterExpanded = (scope.resolve(.cluster).value.bool ?? false)
                || (scope.resolve(.fineTuning).value.string ?? FineTuningAnswer.no.rawValue) != FineTuningAnswer.no.rawValue
            visionTuningExpanded = visionFastRecognition || visionMinimumConfidence > 0 || !visionCustomVocabulary.isEmpty
            downloadsExpanded = scope.resolve(.placeHandOnImage).value.bool == true
        }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in
            keyed = Set(LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) })
        }
        .onChange(of: standardImageSizeMB) { _, _ in SessionProcessingConfig.normalizeSizingDefaults() }
        .onChange(of: ocrWorkerCount) { _, _ in SessionProcessingConfig.normalizeSizingDefaults() }
        .sheet(isPresented: $showManageModels) { ManageModelsView() }
        .sheet(item: $processingOptions) { tab in
            let target = scope.effectiveScope == .collection ? scope.folder.map(SettingsAdvisor.Target.collection) : nil
            SettingsAdvisorSheet(target: target ?? .general, initialAdvancedTab: tab) { _ in
                processingOptions = nil
                scope.reload()
            }
        }
        .confirmationDialog("Restore Advanced tuning defaults?", isPresented: $confirmReset) {
            Button("Restore Defaults", role: .destructive) {
                for g in SettingsAdvanced.groups {
                    SettingsAdvanced.reset(g)
                    // The Output tab's PDF form shares the searchable key: only a per-format list is this tab's.
                    if SettingsAdvanced.changed(g, resolver: scope.resolver) {
                        g.layered.forEach(scope.reset)
                    }
                }
            }
        } message: {
            Text("Resets Advanced tuning, including any custom OCR prompt and CLI settings. "
                 + "Clears overrides in the selected scope. Gateway settings stay saved.")
        }
    }

    private func whyHelp(_ id: String, _ base: String? = nil) -> String {
        let reason = SettingsAdvanced.group(id)?.why.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let whySentence = reason.isEmpty ? "" : "Why Advanced: \(reason)."
        if let base, !base.isEmpty {
            return whySentence.isEmpty ? base : "\(base)\n\n\(whySentence)"
        }
        return whySentence
    }

    // MARK: 1. Lower-scoring and experimental

    @ViewBuilder private var experimentalSection: some View {
        Section("Lower-scoring and experimental choices") {
            Toggle(isOn: $offerExperimental) {
                HelpLabel("Offer lower-scoring and experimental choices",
                          help: whyHelp("experimental", "Adds these choices to the Reader menu, Advisor and Re-OCR for manual selection."))
            }
            .accessibilityIdentifier("ap.settings.offerExperimental")
            .id(SettingsSearchDestination.experimental)
            Toggle(isOn: $splitFacingPages) {
                HelpLabel("Split facing pages",
                          help: "Checks photographs and 2-up PDFs in standard Process Files runs for an open binding. You can keep any proposed split whole. The untouched photograph or source PDF is preserved even if you usually turn original retention off.")
            }
            .accessibilityIdentifier("ap.settings.splitFacingPages")
            if splitFacingPages {
                Picker("Binding order", selection: $facingSpreadOrder) {
                    ForEach(FacingSpread.Order.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .accessibilityIdentifier("ap.settings.facingSpreadOrder")
                Text("Each accepted spread adds one page to read. Batch jobs, already-OCRed input, resumed runs, capture handoffs, and runs that copy source tags or export separate originals keep pages whole.")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(isOn: $ocrPostCorrection) {
                HelpLabel("Correct OCR against the page image",
                          help: whyHelp("post-correction", "Sends the image and its text to OpenRouter for one paid check per eligible page. Some readings can get worse."),
                          handbook: .imageCorrection)
            }
            .accessibilityIdentifier("ap.settings.postCorrection")
            if ocrPostCorrection && !keyed.contains(.openrouter) {
                Text("Save an OpenRouter key in Settings › APIs to use this stage.")
                    .font(.caption).foregroundStyle(.primary)
            }
            if ocrPostCorrection, useGateway || useLocalAgent {
                Text("Not used while the Reader is a gateway or your AI subscription: those pages stay on that route.")
                    .font(.caption).foregroundStyle(.primary)
            }
            if ocrPostCorrection {
                SheetDisclosure("Which pages qualify", identifier: "ap.settings.postCorrection.details") {
                    Text("Uses Qwen3.6 27B via OpenRouter (Chutes) with your OpenRouter key, in standard Process Files runs with a direct API or Apple Vision. Batch jobs, gateway and CLI reads, imported text, multi-page PDF rebuilds, custom OCR prompts and pages read in regions are excluded. The collection's sharing settings can block this step.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            LayeredToggle(key: .dateLocalImage) {
                HelpLabel("Search page images for dates on this Mac (Qwen3-VL 8B)", help: whyHelp("date-local-image"))
            }
            LayeredToggle(key: .lowConfidenceNames) {
                HelpLabel("Find names on this Mac (every result marked low confidence)", help: whyHelp("low-confidence-names"))
            }
            Group {
                if ManagedGemma.supportedArchitecture {
                    LayeredToggle(key: .scanNewspapersDocLayoutYOLO) {
                        HelpLabel("Find scanned newspapers' columns with DocLayout-YOLO",
                                  help: whyHelp("scan-newspapers", "+4.6 points on 15 scanned newspapers; photographed newspapers keep PP-DocLayoutV3."))
                    }
                    if scope.resolve(.scanNewspapersDocLayoutYOLO).value.bool == true {
                        ScanNewspaperLayoutDownloadRow()
                    }
                } else {
                    Text("The scanned-newspaper layout helper requires Apple silicon.")
                        .font(.caption)
                }
            }
            .id(SettingsSearchDestination.scannedNewspapers)
        }
    }

    // MARK: 2. Optional heavy downloads

    @ViewBuilder private var downloadsSection: some View {
        Section {
            FormDisclosure(title: "Optional heavy downloads", identifier: "ap.settings.downloads.disclosure",
                           scrollID: SettingsSearchDestination.downloads, isExpanded: $downloadsExpanded) {
                if ManagedGemma.supportedArchitecture {
                    LayeredToggle(key: .placeHandOnImage) {
                        HelpLabel("Place handwritten text directly on the page image",
                                  help: whyHelp("place-hand", "Places each handwritten line's reading on the page image with hand-blla-ctc, so it can be searched and selected there. Handwritten pages already get a full text page either way."))
                    }
                    HandPlacerDownloadRow()
                } else {
                    Text("The handwriting placer requires Apple silicon.")
                        .font(.caption)
                }
            }
        }
    }

    // MARK: 3. Custom endpoints, backends, and cluster

    @ViewBuilder private var endpointsSection: some View {
        Section("Backends, custom endpoints & cluster") {
            FormDisclosure(title: "Custom gateway & local server", identifier: "ap.settings.gateway.disclosure",
                           scrollID: SettingsSearchDestination.endpoints, isExpanded: $gatewayExpanded) {
                Text(useGateway && !gatewayManagedModel.isEmpty
                     ? "The Reader is a model the app runs itself (Settings › Models). These fields are for your own server or gateway, kept for when you choose it again."
                     : useGateway ? "The Reader is this gateway now." : "Choose the gateway as the Reader in Settings › Processing to read with it.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(isOn: $gatewayLocalModel) {
                    HelpLabel("The gateway is a model on this Mac", help: "Use LM Studio, Ollama or mlx-vlm on this Mac. Reads one page at a time for free.", handbook: .localModels)
                }
                .accessibilityIdentifier("ap.settings.localModel")
                if gatewayLocalModel { localServerRows }
                SettingsField("Gateway URL") {
                    TextField("Gateway URL", text: $gatewayBaseURL, prompt: Text("https://…/v1"))
                        .onSubmit { gatewayBaseURL = GatewayConfig.normalizedBaseURL(gatewayBaseURL) }
                }
                .help("The gateway's base address, ending at the API version, e.g. https://aiapi-prod.stanford.edu/v1. The app adds /chat/completions itself.")
                SettingsField("Model ID") {
                    TextField("Model ID", text: $gatewayModelID, prompt: Text("The model name the gateway expects"))
                }
                SettingsField("Display name") {
                    TextField("Display name", text: $gatewayDisplayName, prompt: Text("Shown in PDF headers"))
                }
                SettingsField("Input $/1M tokens") {
                    TextField("Input $/1M tokens", value: Binding(get: { gatewayInputCost >= 0 ? gatewayInputCost : nil },
                                                                   set: { gatewayInputCost = $0 ?? -1 }),
                              format: .number, prompt: Text("For the cost estimate"))
                }
                SettingsField("Output $/1M tokens") {
                    TextField("Output $/1M tokens", value: Binding(get: { gatewayOutputCost >= 0 ? gatewayOutputCost : nil },
                                                                    set: { gatewayOutputCost = $0 ?? -1 }),
                              format: .number, prompt: Text("For the cost estimate"))
                }
                Picker(selection: $gatewayUpstreamProvider) {
                    ForEach(LLMProvider.allCases.filter { $0 != .appleVision }) { Text($0.rawValue).tag($0) }
                } label: {
                    HelpLabel("Cost profile", help: "Which provider's per-image token cost the estimate assumes. Set it to the model family your gateway fronts: a Gemini-class model uses about 6.7× more image tokens than Anthropic. Estimate only; it does not change the request.")
                }
                HStack {
                    Button { applyOpenAIGatewayPreset() } label: { Label("Fill in OpenAI preset", systemImage: "sparkles") }
                    HelpButton(text: "Fills in OpenAI’s public API address, \(Self.openAIGatewayPresetModel.displayName), and its pricing. The model supports reasoning and uses its OpenAI default. To choose a reasoning level, read with an OpenAI key directly instead. Enter your OpenAI key under Gateway in Settings › APIs. For a different gateway, enter the URL and model ID it provides.")
                        .accessibilityIdentifier("ap.settings.openAIPresetHelp")
                }
            }

            FormDisclosure(title: "Command-line agent (CLI) overrides", identifier: "ap.settings.cli.disclosure",
                           help: whyHelp("cli-fields"), isExpanded: $cliExpanded) {
                SettingsField("CLI path") {
                    TextField("CLI path", text: $localAgentBinaryPath, prompt: Text("Optional — auto-detected if blank"))
                }
                SettingsField("CLI model") {
                    TextField("CLI model", text: $localAgentModel, prompt: Text("Optional — the CLI's default if blank"))
                }
                if localAgentTool == .gemini {
                    Text(LocalAgentSpec.geminiModelGuidance)
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.settings.cli.geminiModelGuidance")
                }
            }

            FormDisclosure(title: "Local segmenter server", identifier: "ap.settings.localSegmenter.disclosure",
                           help: whyHelp("local-segmenter"), isExpanded: $localSegExpanded) {
                LocalSegmenterControls()
            }

            FormDisclosure(title: "Institutional computing & cluster (Slurm / HPC)", identifier: "ap.settings.cluster.disclosure",
                           help: "Configure Slurm/HPC cluster access, GPUs per job, and model fine-tuning options for the Setup Wizard.",
                           isExpanded: $clusterExpanded) {
                LayeredToggle(key: .cluster) {
                    HelpLabel("I can use a computing cluster (Slurm / HPC)",
                              help: "Shared university or institutional computers with GPUs that take jobs through a queue (such as Slurm). Enables cluster import controls and cluster options in the Setup Wizard.")
                }
                if scope.resolve(.cluster).value.bool == true {
                    let gpus = max(1, min(16, scope.resolve(.gpusPerJob).value.int ?? 1))
                    Stepper(value: Binding(get: { gpus },
                                           set: { scope.set(.gpusPerJob, .int($0)) }), in: 1...16) {
                        LabeledContent("GPUs per cluster job", value: "\(gpus)")
                    }
                }
                let fineTuning = FineTuningAnswer(rawValue: scope.resolve(.fineTuning).value.string ?? "") ?? .no
                Picker(selection: Binding(get: { fineTuning },
                                          set: { scope.set(.fineTuning, .string($0.rawValue)) })) {
                    Text("No").tag(FineTuningAnswer.no)
                    Text("Yes, with a coding assistant on this Mac").tag(FineTuningAnswer.codingAgent)
                    Text("Yes, on a computing cluster").tag(FineTuningAnswer.cluster)
                } label: {
                    HelpLabel("Model fine-tuning on corrections",
                              help: "Once you have corrected enough pages, a reader can be trained on your material. Most historians leave this set to No.")
                }
            }

            Button("Manage custom models…") { showManageModels = true }
                .id(SettingsSearchDestination.customModels)

            VStack(alignment: .leading, spacing: 4) {
                HelpLabel("Custom OCR prompt",
                          help: whyHelp("custom-prompt", "Extra instructions appended to the OCR prompt — e.g. “This collection is 1950s legal correspondence.”"))
                TextEditor(text: $customOCRPrompt).font(.caption).frame(height: 50)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityIdentifier("ap.settings.customPrompt")
            }
            .id(SettingsSearchDestination.customPrompt)
        }
    }

    @ViewBuilder private var localServerRows: some View {
        if !gatewayBaseURL.isEmpty, !LocalModelRoute.isLoopback(gatewayBaseURL) {
            Text("The Gateway URL is not on this Mac. Turn off the local-model option to use a remote gateway.")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text(LocalModelRoute.recommendationNote(memoryGB: memoryGB))
            .font(.caption).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("ap.settings.localModelRecommendation")
        Picker("Server", selection: $server) {
            ForEach(LocalModelRoute.Server.allCases) { Text($0.rawValue).tag($0) }
        }
        if !picks.isEmpty {
            Picker("Model", selection: Binding(get: { pick?.id ?? "" }, set: { pickID = $0 })) {
                ForEach(picks) { p in
                    Text(p.id == picks.first?.id ? "\(p.name), \(p.precision) (recommended)" : "\(p.name), \(p.precision)")
                        .tag(p.id)
                }
            }
        }
        HStack {
            Button { fillLocalServer() } label: { Label("Fill in \(server.rawValue) preset", systemImage: "desktopcomputer") }
                .disabled(pick == nil)
                .accessibilityIdentifier("ap.settings.localModelFill")
            Button(checking ? "Checking…" : "Check server") { Task { await checkLocalServer() } }
                .disabled(checking || gatewayBaseURL.isEmpty)
        }
        if let checkStatus {
            Text(checkStatus).font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        Toggle(isOn: $gatewayLocalEscalates) {
            HelpLabel("Send pages it fails to the escalation model", help: "A page the local model loops on, cuts off or cannot answer is read again by the escalation model below, in the cloud, at that model's price. Off, such a page fails and stays on this Mac.")
        }
        .accessibilityIdentifier("ap.settings.localModelEscalates")
    }

    // MARK: 4. Tuning and diagnostics

    @ViewBuilder private var tuningSection: some View {
        Section("Pipeline tuning and diagnostics") {
            Picker(selection: $selectedThinking) {
                ForEach(ThinkingLevel.allCases) { Text($0.rawValue).tag($0) }
            } label: {
                HelpLabel("Thinking level", help: whyHelp("thinking"))
            }
            .accessibilityIdentifier("ap.settings.thinking")
            .id(SettingsSearchDestination.tuning)
            if !selectedModel.supportsThinking {
                Text("The Reader's model has no thinking level; this applies to the models that support it.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(LocalAgentSpec.geminiThinkingGuidance)
                    .font(.caption2)
                    .foregroundStyle(selectedThinking == .high ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.thinkingGuidance")
            }
            cascadeRows
            FormDisclosure(title: "Apple Vision tuning", identifier: "ap.settings.visionTuning.disclosure",
                           help: whyHelp("vision-tuning"), scrollID: SettingsSearchDestination.visionTuning,
                           isExpanded: $visionTuningExpanded) {
                Toggle("Fast recognition", isOn: $visionFastRecognition)
                    .accessibilityIdentifier("ap.settings.visionFastRecognition")
                HStack {
                    Text("Minimum confidence")
                    Spacer()
                    Text("\(Int((visionMinimumConfidence * 100).rounded()))%")
                }
                Slider(value: $visionMinimumConfidence, in: 0...1, step: 0.05)
                    .accessibilityIdentifier("ap.settings.visionMinimumConfidence")
                TextEditor(text: $visionCustomVocabulary)
                    .font(.caption).frame(height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityIdentifier("ap.settings.visionCustomVocabulary")
                Text("Custom vocabulary — one word per line or comma-separated.").font(.caption2).foregroundStyle(.secondary)
            }
            Toggle(isOn: $preOCRedInput) {
                HelpLabel("PDFs that already have text",
                          help: whyHelp("pre-ocred", "Process PDFs that already contain text, from a prior run or another tool: no reading calls; the embedded text is used for tagging and collection ID. Off, a dropped multi-page PDF is split into its pages, each is read again, and one PDF is rebuilt."))
            }
            .accessibilityIdentifier("ap.settings.preOCRed")
            .id(SettingsSearchDestination.preOCRed)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    SearchableFormatControls(
                        forms: SettingsSheetModel.FormsRow(entries: scope.resolve(.searchableFor).value.strings ?? [],
                                                           source: scope.resolve(.searchableFor).settingsSourceLabel),
                        setEntries: { scope.set(.searchableFor, .strings($0)) })   // side effect: the Output PDF form's per-format editor
                    HelpButton(text: whyHelp("searchable"))
                }
            }
            .id(SettingsSearchDestination.searchable)
            Toggle(isOn: $sendPreviousImage) {
                HelpLabel("Send previous page image",
                          help: whyHelp("previous-image", "Gives the model the previous page's image as context for document breaks (about twice the image cost). Used only when the reader's own per-page tags find the breaks (Automatic tagging with Full manual breaks). Gemini and Anthropic only."))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    HelpLabel("Image send size", help: whyHelp("image-size"))
                    Spacer()
                    Text("\(Int(imageScale))% of standard").foregroundStyle(.primary)
                }
                Slider(value: $imageScale, in: 5...100, step: 5)
                    .accessibilityIdentifier("ap.settings.imageScale")
                HStack {
                    Text("Standard image size")
                    Spacer()
                    TextField("Standard image size", value: $standardImageSizeMB, format: .number.precision(.fractionLength(0...1)))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder).frame(width: 52).multilineTextAlignment(.trailing)
                    Text("MB")
                    Stepper("Standard image size", value: $standardImageSizeMB, in: SizingBounds.imageMB, step: 0.5).labelsHidden()
                }
            }
            .disabled(preOCRedInput)
            .id(SettingsSearchDestination.imageSize)
            workersRow
                .id(SettingsSearchDestination.workers)
            Toggle(isOn: $writeLogEnabled) {
                HelpLabel("Write a processing log file",
                          help: whyHelp("log-file", "After a run, write a plain-text log to the output folder summarizing it and listing any files that failed, with the reason."))
            }
            .accessibilityIdentifier("ap.settings.logFile")
            .id(SettingsSearchDestination.log)
        }
    }

    /// Where a page the run's model fails goes (`OCRCascade`, W41.app-ocr-cascade). Off by default.
    @ViewBuilder private var cascadeRows: some View {
        Picker(selection: $ocrCascadeRoute) {
            Text("Off").tag("")
            // Keyed by route ID: a model ID alone is not unique across providers.
            ForEach(OCRCascade.candidates.map { (OCRCascade.routeID(for: $0), $0) }, id: \.0) { routeID, m in
                Text("\(m.provider.rawValue) · \(m.displayName)").tag(routeID)
            }
        } label: {
            HelpLabel("Escalate failed pages to",
                      help: whyHelp("cascade", "Retry failed readings with a second model using that provider’s API key."),
                      handbook: .reading)
        }
        .accessibilityIdentifier("ap.settings.cascadeRoute")
        .id(SettingsSearchDestination.cascade)
        if let target = OCRCascade(routeID: ocrCascadeRoute).escalationModel {
            if !useAppleVision, !useGateway, !useLocalAgent,
               OCRCascade.routeID(for: target) == OCRCascade.routeID(for: selectedModel) {
                Text("That is the Reader's own model, so nothing is escalated.").font(.caption)
            } else if !keyed.contains(target.provider) {
                Text("No \(target.provider.rawValue) key is saved: escalated pages will fail until one is.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        if OCRCascade(routeID: ocrCascadeRoute).escalationModel != nil || ocrCascadeOnDisagreement {
            Toggle(isOn: $ocrCascadeOnDisagreement) {
                HelpLabel("Also escalate pages whose word count disagrees with Apple Vision's",
                          help: "Apple Vision checks word counts locally. Large differences trigger a retry with the selected model.",
                          handbook: .reading)
            }
            .accessibilityIdentifier("ap.settings.cascadeDisagreement")
        }
    }

    /// Apple Vision sizes its workers from the Mac's performance cores and the Local Agent runs
    /// `LocalAgentConfig.defaultConcurrencyCap` CLI calls at once, so neither reads the stepper; show what the run will use.
    @ViewBuilder private var workersRow: some View {
        if useAppleVision {
            LabeledContent("Parallel OCR workers", value: "\(VisionClient.recommendedConcurrency), one per performance core")
                .accessibilityIdentifier("ap.settings.ocrWorkersFixed")
        } else if useLocalAgent {
            LabeledContent("Parallel OCR workers", value: "\(LocalAgentConfig.defaultConcurrencyCap), set by the CLI cap")
                .accessibilityIdentifier("ap.settings.ocrWorkersFixed")
        } else {
            HStack {
                HelpLabel("Parallel OCR workers: \(ocrWorkerCount)",
                          help: whyHelp("workers", "More workers read faster (roughly halving the time from 4 to 8) but raise the chance of rate-limit errors, which are retried with backoff. 4 is safe; 6–8 is usually fine."))
                Spacer()
                Stepper("Parallel OCR workers", value: $ocrWorkerCount, in: SizingBounds.ocrWorkers).labelsHidden()
                    .accessibilityIdentifier("ap.settings.ocrWorkers")
            }
        }
    }

    private func fillLocalServer() {
        guard let pick else { return }
        gatewayBaseURL = server.baseURL
        gatewayModelID = pick.modelID(for: server)
        gatewayDisplayName = pick.displayName
        gatewayInputCost = 0
        gatewayOutputCost = 0
        checkStatus = nil
    }

    private func checkLocalServer() async {
        checking = true
        defer { checking = false }
        do {
            let models = try await LocalModelRoute.listModels(baseURL: gatewayBaseURL)
            checkStatus = LocalModelRoute.checkSummary(models: models, modelID: gatewayModelID)
        } catch {
            checkStatus = "Nothing answered at \(gatewayBaseURL): start the server, or check its address. (\(error.localizedDescription))"
        }
    }

    /// Start with the same default OpenAI model and prices as a direct OpenAI key.
    private func applyOpenAIGatewayPreset() {
        let model = Self.openAIGatewayPresetModel
        gatewayLocalModel = false
        gatewayBaseURL = OpenAICompatibleClient.openAIBaseURL
        gatewayDisplayName = "OpenAI"
        gatewayUpstreamProvider = .openai
        gatewayModelID = model.id
        gatewayInputCost = model.inputCostPer1M
        gatewayOutputCost = model.outputCostPer1M
    }

    static var openAIGatewayPresetModel: LLMModel { LLMModel.openaiModels[0] }
}

/// The `local` approach's server and model (W41.app-local-seg), with a check that the server answers. Settings ›
/// Advanced: raw fields, whose defaults are the measured ones.
struct LocalSegmenterControls: View {
    @AppStorage(DefaultsKeys.localSegmenterBaseURL) private var baseURL = LocalSegmenter.defaultBaseURL
    @AppStorage(DefaultsKeys.localSegmenterModelID) private var modelID = LocalSegmenter.defaultModelID
    @State private var checkResult: String?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Server", text: $baseURL, prompt: Text("Use the downloaded model"))
                .textFieldStyle(.roundedBorder).controlSize(.small)
                .accessibilityIdentifier("ap.segmentation.local.server")
            TextField("Model", text: $modelID, prompt: Text(LocalSegmenter.defaultModelID))
                .textFieldStyle(.roundedBorder).controlSize(.small)
                .accessibilityIdentifier("ap.segmentation.local.model")
            if let note = Self.modelNote(modelID) {
                Text(note).font(.caption2).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.segmentation.local.modelNote")
            }
            if LocalSegmenter.Connection.stored().managedRevision == nil {
                HStack {
                    Button(checking ? "Checking…" : "Check server") { check() }
                        .controlSize(.small).disabled(checking)
                        .accessibilityIdentifier("ap.segmentation.local.check")
                    if let checkResult {
                        Text(checkResult).font(.caption2).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(LocalSegmenter.startHint).font(.caption2).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Show the refusal reason or what a custom model's gate measured.
    static func modelNote(_ typed: String, read: (URL) -> Data? = { try? Data(contentsOf: $0) },
                          published: Bool = LocalSegmenter.defaultWeightsPublished) -> String? {
        let id = typed.trimmingCharacters(in: .whitespaces)
        if id.isEmpty || id == LocalSegmenter.defaultModelID {
            return published ? nil : LocalSegmenter.unpublishedDefaultMessage
        }
        if let refused = LocalSegmenter.refusal(modelID: id, read: read, published: published) { return refused }
        return LocalSegmenter.loadedManifest(modelID: id, read: read)
            .map { "Your model is a trained model " + LocalSegmenter.gateClause($0) + "." }
    }

    private func check() {
        checking = true
        // What a run would use: the same trimming and defaults.
        let connection = LocalSegmenter.Connection.stored()
        let url = connection.baseURL, model = connection.modelID
        Task {
            let text: String
            do {
                let models = try await LocalModelRoute.listModels(baseURL: url)
                // mlx-vlm downloads a model it does not list yet on its first request, so an unlisted one is no fault
                // yet; the run loads it before the first window and stops with the server's reason if it cannot.
                if models.contains(model) {
                    text = "The server answers and has \(model). Ready."
                } else if ManagedGemma.supportedArchitecture {
                    text = "The server answers but does not list \(model). A run first tries to load it (downloading about "
                        + "2.7 GB if needed) and stops with the reason if it cannot."
                } else {
                    text = "The server answers but does not list \(model). "
                        + "A run asks the server to load it and reports any error."
                }
            } catch {
                text = "No server answers at \(url): \(error.localizedDescription)"
            }
            await MainActor.run { checkResult = text; checking = false }
        }
    }
}

/// The bounds are edited as a pair so a partial change cannot save an inverted or unintended range.
private struct HistoricalDateSettings: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @State private var draft: String?
    @FocusState private var editingRange: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Years to look for", text: Binding(
                get: { draft ?? shownRange },
                set: { draft = $0 }
            ), prompt: Text("e.g. 1400...2030"))
                .focused($editingRange)
                .onSubmit(applyRange)
                .onChange(of: editingRange) { _, focused in if !focused { applyRange() } }
                .accessibilityIdentifier("ap.settings.dateYearRange")
            if let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               ArchiveDatePolicy.parseYearRange(draft) == nil {
                Text("Enter two years in order, separated by three dots, such as 100 BCE...200 CE.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Leave blank to use the inherited range or the standard dating limits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LayeredSourceLine(key: .dateYearRange)
            Toggle("Read Old Style dual years", isOn: Binding(
                get: { scope.resolve(.dateOldStyleDualYears).value.bool ?? false },
                set: { scope.set(.dateOldStyleDualYears, .bool($0)) }
            ))
            .help("Read a consecutive abbreviated pair such as 1741/2 as 1742 when both years are in range.")
            .accessibilityIdentifier("ap.settings.dateOldStyleDualYears")
            LayeredSourceLine(key: .dateOldStyleDualYears)
        }
    }

    private var shownRange: String {
        let stored = scope.resolve(.dateYearRange).value.string ?? ""
        guard let years = ArchiveDatePolicy.parseYearRange(stored), years.lowerBound <= 0 else { return stored }
        let first = ArchiveDate(year: years.lowerBound)?.display ?? String(years.lowerBound)
        let last = ArchiveDate(year: years.upperBound)?.display ?? String(years.upperBound)
        return "\(first)...\(last)"
    }

    private func applyRange() {
        guard let draft else { return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scope.reset(.dateYearRange)
        } else if let years = ArchiveDatePolicy.parseYearRange(draft) {
            scope.set(.dateYearRange, .string("\(years.lowerBound)...\(years.upperBound)"))
        } else {
            return
        }
        if scope.problem == nil { self.draft = nil }
    }
}
