import SwiftUI
import ArchiveCore
import ProcessorCore

/// Reader, document grouping, tagging, general date choices, and the processing estimate.
struct SettingsProcessingTab: View {
    var showAdvanced: () -> Void

    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(OpenRouterListing.defaultsKey) private var openRouterListingData: Data?
    @AppStorage(DefaultsKeys.visionUseLLMJudgment) private var visionUseLLMJudgment = false
    @AppStorage(DefaultsKeys.visionLanguages) private var visionLanguages = "en-US"
    @AppStorage(DefaultsKeys.ocrPageKindRouting) private var ocrPageKindRouting = false
    @AppStorage(DefaultsKeys.visionPhotoRetry) private var visionPhotoRetry = false
    @AppStorage(DefaultsKeys.taggingModeRaw) private var taggingModeRaw = TaggingMode.automatic.rawValue
    @AppStorage(DefaultsKeys.reviewDocumentSegmentation) private var reviewDocumentSegmentation = true
    @AppStorage(DefaultsKeys.reviewAllProposedBoundaries) private var reviewAllProposedBoundaries = false
    @AppStorage(DefaultsKeys.mergeDocuments) private var mergeDocuments = false
    @AppStorage(DefaultsKeys.enableCollectionSegmentation) private var enableCollectionSegmentation = false
    @AppStorage(DefaultsKeys.confirmCollectionIDs) private var confirmCollectionIDs = false
    @AppStorage(DefaultsKeys.boxFolderAllTurns) private var boxFolderAllTurns = true
    @AppStorage(DefaultsKeys.macItemFields) private var macItemFields = true
    @AppStorage(DefaultsKeys.preOCRedInput) private var preOCRedInput = false
    @AppStorage(DefaultsKeys.segmentationApproach) private var segmentationApproachRaw = SegmentationApproach.defaultApproach.rawValue
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.segmentationChatGPTRoute) private var breakRoute: ChatGPTRoute = .apiKey
    @AppStorage(DefaultsKeys.overrideBreakConnection) private var overrideConnection = false
    private var chatGPTRoute: ChatGPTRoute {
        overrideConnection ? breakRoute : (useLocalAgent && localAgentTool == .codex ? .codexCLI : .apiKey)
    }
    @ObservedObject private var modelStore = ModelSelectionStore.shared

    @State private var keyed: Set<LLMProvider> = []
    @State private var segmentationRoutes = SegmentationRoutes.none
    @State private var defaultsTick = 0

    @AppStorage(DefaultsKeys.datingEnabled) private var savedDatingEnabled: Bool?
    private var datingEnabled: Bool { TaggingMode.datingPreference(savedDatingEnabled, taggingRaw: taggingModeRaw) }
    private var taggingMode: TaggingMode { TaggingMode.fromPreference(taggingModeRaw) }
    private var segmentationPlan: SegmentationPlan {
        SegmentationPlan.resolve(tagging: taggingMode,
                                 approach: SegmentationApproach(rawValue: segmentationApproachRaw) ?? .defaultApproach,
                                 datingEnabled: datingEnabled)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                AdvancedInUseBanner(showAdvanced: showAdvanced).id(defaultsTick)
                readingSection
                documentsSection
                datesSection
            }
            .formStyle(.grouped)
            Divider()
            SettingsEstimateFooter()
        }
        .onAppear { reloadKeys() }
        .onChange(of: chatGPTRoute) { _, _ in reloadKeys() }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in reloadKeys() }
        // The Advanced groups' keys are plain defaults another tab writes: count them again on any change.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)) { _ in defaultsTick += 1 }
    }

    private func reloadKeys() {
        keyed = Set(LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) })
        segmentationRoutes = SegmentationRoutes.currentPreselecting()
    }

    // MARK: Reading

    @ViewBuilder private var readingSection: some View {
        Section("Reading") {
            SettingsReaderPicker(keyed: keyed, grayOffMac: ReaderChoice.grayOffMac(staysOnMac: scope.resolve(.staysOnMac).value.bool == true))
            // Shown only where it applies: a dimmed switch measured 1.25:1 in the accessibility audit.
            // W49.proc-kind-split-mac: Apple Vision has the split too, to a reader downloaded on this Mac.
            // W50.beta2-proc-r5-page-kind-subscription-gateway: every reader has the split now, each on its own terms.
            Toggle(isOn: $ocrPageKindRouting) {
                HelpLabel("Use readers by page kind",
                          help: "This Mac identifies the kind of each photo before reading it. Process Files uses the readers chosen in Setup when they are available. Without a Setup plan it can use a handwriting reader for confidently classified handwritten photos. Uncertain photos and PDF pages use the main reader. You can choose a different reader for a photo in the file list. Requires macOS 26.")
            }
            .accessibilityIdentifier("ap.settings.pageKindRouting")
            if ocrPageKindRouting, useLocalAgent, !useAppleVision {
                Text("\(localAgentTool.displayName) has no measured handwriting model of its own, so handwritten pages stay on its model.")
                    .font(.caption2).foregroundStyle(.primary)
            }
            if ReaderChoice.current(store: modelStore) == .appleVision {
                Toggle(isOn: $visionPhotoRetry) {
                    HelpLabel("Re-read hard-to-read photos", help: "Pilot for Process Files with standard Apple Vision settings. The OvisOCR3 download in Settings › Models can re-read up to five printed or typewritten photos per run on this Mac. The limit carries over when you resume. If a re-read fails, the Apple Vision text is kept. This option requires cloud text and image correction to be off.")
                }
                .accessibilityIdentifier("ap.settings.visionPhotoRetry")
            }
            if useAppleVision { appleVisionRows }
            else if let configured = UserDefaults.standard.stringArray(forKey: DefaultsKeys.readerLanguages),
                    !configured.isEmpty {
                let names = ReaderLanguageSettings.displayNames(for: configured)
                if !names.isEmpty {
                    Text("Languages from Setup: \(names.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("ap.settings.readerLanguages")
                }
            }
        }
    }

    @ViewBuilder private var appleVisionRows: some View {
        SettingsField("Languages") {
            TextField("Languages", text: $visionLanguages, prompt: Text("Auto-detect or enter en-US, fr-FR"))
                .accessibilityIdentifier("ap.settings.visionLanguages")
        }
        Toggle(isOn: $visionUseLLMJudgment) {
            HelpLabel("Use a cloud model for the text-only steps", help: "Sends only the text Apple Vision read, never the image, to the model chosen here for classification, document breaks, dates and tags. Add its key in Settings › APIs.")
        }
        .accessibilityIdentifier("ap.settings.visionUseLLMJudgment")
        if visionUseLLMJudgment {
            Picker("Text model provider", selection: $selectedProvider) {
                ForEach(LLMProvider.allCases.filter { $0 != .appleVision }) { Text($0.rawValue).tag($0) }
            }
            .accessibilityIdentifier("ap.settings.visionJudgmentProviderPicker")
            let unavailable: String? = { _ = openRouterListingData; return modelStore.unavailableOpenRouterSelection(for: selectedProvider) }()
            let savedID = modelStore.selectedModelIDs[selectedProvider.rawValue]
            Picker("Text model", selection: Binding(get: { unavailable != nil ? (savedID ?? "") : modelStore.model(for: selectedProvider).id },
                                                     set: { id in
                if let m = selectedProvider.models.first(where: { $0.id == id }) { modelStore.setModel(m, for: selectedProvider) }
            })) {
                if unavailable != nil, let savedID { Text("\(savedID) (unavailable)").tag(savedID) }
                ForEach(selectedProvider.models) { Text($0.displayName).tag($0.id) }
            }
            .accessibilityIdentifier("ap.settings.visionJudgmentModelPicker")
            if let unavailable {
                Text(unavailable).font(.caption).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.openRouterUnavailable")
            }
        } else {
            let localDating = !preOCRedInput && DateRoute.localImageEnabled(scope.resolve(.dateLocalImage).value)
            if taggingMode.llmTags {
                HStack(alignment: .firstTextBaseline) {
                    Text("Automatic subject tags need a text model.")
                        .font(.caption2).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.settings.visionTaggingConflict")
                    Spacer()
                    Button("Use No tagging") { TaggingMode.setPreference(.none) }
                        .accessibilityIdentifier("ap.settings.visionUseNoTagging")
                }
            }
            if datingEnabled && !localDating {
                Text("Dating needs a text model for the selected reader.")
                    .font(.caption2).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if enableCollectionSegmentation {
                Text("Identifying collections needs a text model.")
                    .font(.caption2).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var fullSegmentationReview: Binding<Bool> {
        if case .windows = segmentationPlan { return $reviewAllProposedBoundaries }
        return $reviewDocumentSegmentation
    }

    // MARK: Documents

    @ViewBuilder private var documentsSection: some View {
        Section("Documents and tagging") {
            Picker(selection: Binding(get: { taggingMode },
                                      set: { TaggingMode.setPreference($0) })) {
                ForEach(TaggingMode.settingsChoices) { Text($0.displayName).tag($0) }
            } label: {
                HelpLabel("Tagging mode", help: taggingMode.detail)
            }
            .accessibilityIdentifier("ap.settings.taggingMode")
            .id(SettingsSearchDestination.tagging)
            SegmentationChooserView(pageCount: 1000, routes: $segmentationRoutes)
            Toggle(isOn: fullSegmentationReview) {
                HelpLabel("Review document breaks before filing", help: "For proposed boundaries, open a full-batch review after any flagged boundaries are checked. You can also choose Review All Pages while checking flags.")
            }
            .disabled(!segmentationPlan.reviewShowsDocumentClasses)
            .accessibilityIdentifier("ap.settings.reviewSegmentation")
            Toggle(isOn: $mergeDocuments) {
                HelpLabel("Merge multi-page documents", help: "Combine a document's continuation pages into one multi-page PDF instead of a separate PDF per page.")
            }
            Toggle(isOn: $enableCollectionSegmentation) {
                HelpLabel("Identify collections from box labels", help: "Read archival collections from box-label photos and file outputs into per-collection folders with sequential names, e.g. “000001 Collection Name.pdf”.")
            }
            .accessibilityIdentifier("ap.settings.identifyCollections")
            if enableCollectionSegmentation {
                Toggle(isOn: $confirmCollectionIDs) {
                    HelpLabel("Confirm before filing", help: "Pause before filing so you can correct the collection names read from the box labels.")
                }
                Toggle(isOn: $boxFolderAllTurns) {
                    HelpLabel("Find sideways box and folder photos", help: "Check each photo turned all four ways when looking for box and folder labels, so a label photographed sideways or upside down is not taken for a document page. A few more pages go to the label reader, which adds a little time to a run.")
                }
                .accessibilityIdentifier("ap.settings.boxFolderAllTurns")
            }
            if taggingMode == .automatic {
                Toggle(isOn: $macItemFields) {
                    HelpLabel("Fill item fields on this Mac", help: "With a Mac model or Local Agent, suggest a kind, byline and publication date for the Reader to check. " + ItemFieldExtractor.macSetup + "\n\n" + ItemFieldExtractor.macCost + ". " + ItemFieldExtractor.macTimingNote)
                }
            }
        }
    }

    // MARK: Dates

    @ViewBuilder private var datesSection: some View {
        Section("Dates") {
            Toggle(isOn: Binding(get: { datingEnabled }, set: { savedDatingEnabled = $0 })) {
                HelpLabel("Dating", help: "Suggest each document’s date automatically. You can still enter dates by hand during manual review.")
            }
            .accessibilityIdentifier("ap.settings.dating")
            .id(SettingsSearchDestination.dating)
            VStack(alignment: .leading, spacing: 2) {
                Picker(selection: Binding(get: { scope.resolve(.numericDatesDayFirst).value.bool ?? false },
                                          set: { scope.set(.numericDatesDayFirst, .bool($0)) })) {
                    Text("MM/DD (US)").tag(false)
                    Text("DD/MM (International)").tag(true)
                } label: {
                    HelpLabel("Numeric dates", help: "How an ambiguous numeric date such as 04/07/1962 is read: 7 April (MM/DD) or 4 July (DD/MM). Kept per collection.")
                }
                .pickerStyle(.radioGroup)
                .accessibilityIdentifier("ap.settings.numericDates")
                LayeredSourceLine(key: .numericDatesDayFirst)
            }
            .id(SettingsSearchDestination.dates)

        }
    }

    // MARK: Appearance (folded from 1-control Appearance tab, W52.ux-processor-calm)
}

/// "N Advanced settings in use — View / Reset" (§5.5): so a setting in the Advanced tab never runs unseen.
struct AdvancedInUseBanner: View {
    var showAdvanced: () -> Void
    @EnvironmentObject private var scope: SettingsScopeModel
    /// Read so a change in the Advanced tab redraws the count.
    @AppStorage(DefaultsKeys.offerExperimentalRoutes) private var offerExperimental = false
    @State private var tick = 0
    @State private var confirmReset = false

    var body: some View {
        let active = SettingsAdvanced.activeGroups(resolver: scope.resolver)
        if !active.isEmpty {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Label("\(active.count) Advanced setting\(active.count == 1 ? "" : "s") in use: "
                          + active.map(\.title).joined(separator: ", "), systemImage: "slider.horizontal.3")
                        .font(.caption).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("View") { showAdvanced() }.controlSize(.small)
                        .accessibilityIdentifier("ap.settings.advancedInUse.view")
                    Button("Restore Defaults…") { confirmReset = true }
                        .controlSize(.small)
                        .help("Puts these Advanced settings back to their defaults.")
                        .accessibilityIdentifier("ap.settings.advancedInUse.reset")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ap.settings.advancedInUse")
                .confirmationDialog("Restore defaults for \(active.count) Advanced setting\(active.count == 1 ? "" : "s")?",
                                    isPresented: $confirmReset) {
                    Button("Restore Defaults", role: .destructive) {
                        for g in active {
                            SettingsAdvanced.reset(g)
                            g.layered.forEach(scope.reset)
                        }
                        tick += 1
                    }
                } message: {
                    Text(active.map(\.title).joined(separator: ", ") + " go back to their defaults, including any text "
                         + "typed in them. Collection choices go back to the settings they inherit.")
                }
            }
            .id(tick)
        }
    }
}
