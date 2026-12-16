import SwiftUI
import ArchiveCore
import ProcessorCore

/// Settings › Processing (W49.proc-settings-redesign-core, `processor-settings-redesign.md` §5.1): the scope bar, the
/// workflow presets and privacy, the reader, documents and tagging, dates and spending, and the estimate.
struct SettingsProcessingTab: View {
    var showAdvanced: () -> Void

    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalModel = false
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL = ""
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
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
    @AppStorage(DefaultsKeys.macItemFields) private var macItemFields = true
    @AppStorage(DefaultsKeys.batchMode) private var batchMode = false
    @AppStorage(DefaultsKeys.preOCRedInput) private var preOCRedInput = false
    @AppStorage(DefaultsKeys.segmentationApproach) private var segmentationApproachRaw = SegmentationApproach.defaultApproach.rawValue
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.segmentationChatGPTRoute) private var breakRoute: ChatGPTRoute = .apiKey
    @AppStorage(DefaultsKeys.overrideBreakConnection) private var overrideConnection = false
    private var chatGPTRoute: ChatGPTRoute {
        overrideConnection ? breakRoute : (useLocalAgent && localAgentTool == .codex ? .codexCLI : .apiKey)
    }
    @AppStorage(DefaultsKeys.outputDirectory) private var outputPath = ""
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = AppAppearance.defaultValue
    @ObservedObject private var modelStore = ModelSelectionStore.shared

    @State private var keyed: Set<LLMProvider> = []
    @State private var segmentationRoutes = SegmentationRoutes.none
    @State private var showNewProject = false
    @State private var newProjectName = ""
    @State private var interview: SettingsAdvisor.Target?
    @State private var projectToAsk: UUID?
    @State private var defaultsTick = 0
    @State private var scopeExpanded = false
    @State private var heldExpanded = false
    @State private var historicalDatesExpanded = false

    @AppStorage(DefaultsKeys.datingEnabled) private var savedDatingEnabled: Bool?
    private var datingEnabled: Bool { TaggingMode.datingPreference(savedDatingEnabled, taggingRaw: taggingModeRaw) }
    private var taggingMode: TaggingMode { TaggingMode.fromPreference(taggingModeRaw) }
    private var segmentationPlan: SegmentationPlan {
        SegmentationPlan.resolve(tagging: taggingMode,
                                 approach: SegmentationApproach(rawValue: segmentationApproachRaw) ?? .defaultApproach,
                                 datingEnabled: datingEnabled)
    }
    private var isDirect: Bool { !useAppleVision && !useGateway && !useLocalAgent }
    /// W50.beta2-proc-r5-local-pipeline-parity: a model downloaded to this Mac also sends handwritten pages to a stronger download.
    private var readsWithDownload: Bool { useGateway && !useAppleVision && !useLocalAgent && ManagedOCRModel(rawValue: gatewayManagedModel) != nil }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                scopeSection
                privacyAndSetupSection
                Section {
                    WorkflowPresetRow(keyed: keyed)
                        .id(SettingsSearchDestination.presets)
                } header: {
                    HelpLabel("Workflow preset", help: "A preset fills the choices below. You can change those choices afterwards. The highlighted preset matches your current choices.")
                }
                AdvancedInUseBanner(showAdvanced: showAdvanced).id(defaultsTick)
                readingSection
                documentsSection
                datesSection
                spendingSection
                appearanceSection
            }
            .formStyle(.grouped)
            // On a view of its own: two sheets on one view present only one (the scope section holds New project's).
            .sheet(item: $interview) { target in
                SettingsAdvisorSheet(target: target) { _ in interview = nil; scope.reload() }
            }
            Divider()
            SettingsEstimateFooter()
        }
        .onAppear {
            reloadKeys()
            scopeExpanded = isScopeCustomized
        }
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

    // MARK: Scope (collapsed until customized, W52.ux-processor-calm)

    private var isScopeCustomized: Bool {
        !scope.heldKeys.isEmpty
            || scope.doc?.projectID != nil
            || scope.problem != nil
            || scope.store.lastProblem != nil
    }

    private var scopeSummaryTitle: String {
        if let folder = scope.folder {
            if !scope.heldKeys.isEmpty {
                return "Scope: \(folder.lastPathComponent) (\(scope.heldKeys.count) custom)"
            }
            if scope.doc?.projectID != nil {
                return "Scope: \(folder.lastPathComponent) (project)"
            }
            return "Scope: \(folder.lastPathComponent) (inheriting defaults)"
        }
        return "Scope: General defaults"
    }

    @ViewBuilder private var scopeSection: some View {
        Section {
            // A button, not a `DisclosureGroup`: its triangle has no accessibility action (S-245). Only its header
            // carries the search's scroll ID: a second row with the same ID in the Form drew the header twice and
            // dropped the Editing picker (measured in the macOS 27.2 VM).
            FormDisclosure(title: scopeSummaryTitle, identifier: "ap.settings.scopeDisclosure",
                           help: "Each output folder is a collection with its own settings, kept in its hidden “.archivesuite/collection-settings.json”. Anything you leave unchanged inherits live from its project and your general defaults. API keys are never written there.",
                           scrollID: SettingsSearchDestination.scope, isExpanded: $scopeExpanded) {
                if let folder = scope.folder {
                    Picker("Editing", selection: $scope.scope) {
                        Text("General defaults").tag(SettingsScopeModel.Scope.general)
                        Text("Collection: \(folder.lastPathComponent)").tag(SettingsScopeModel.Scope.collection)
                    }
                    .accessibilityIdentifier("ap.settings.scope")
                    if scope.effectiveScope == .collection { collectionRows(folder) }
                } else {
                    Text("Choose an output folder in Process Files. Each output folder is a collection with its own settings; until then you edit your general defaults.")
                        .font(.caption).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Rows with a source line under them follow this choice; the others apply to every run on this Mac.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = scope.problem ?? scope.store.lastProblem {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .sheet(isPresented: $showNewProject, onDismiss: {
            if let id = projectToAsk { projectToAsk = nil; interview = .project(id) }
        }) {
            NameEntrySheet(title: "New Project",
                           message: "A project groups similar collections so they can share answers. A collection in it uses the project's answers unless it has its own.",
                           placeholder: "Project name", confirmLabel: "Create", name: $newProjectName) { name in
                guard let project = scope.store.addProject(named: name) else { return }
                scope.updateCollection { $0.projectID = project.id }
                projectToAsk = project.id
            }
        }
    }

    @ViewBuilder private func collectionRows(_ folder: URL) -> some View {
        HStack {
            Picker("Project", selection: Binding(
                get: { scope.doc?.projectID.flatMap { scope.store.project($0) != nil ? $0 : nil } },
                set: { id in scope.updateCollection { $0.projectID = id } })) {
                Text("None").tag(UUID?.none)
                ForEach(scope.store.projects) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .accessibilityIdentifier("ap.settings.project")
            Button("New project…") { newProjectName = ""; showNewProject = true }
        }
        if let id = scope.doc?.projectID, scope.store.project(id) == nil {
            Text("The project “\(scope.doc?.projectName ?? "")” is not on this Mac, so your general settings apply.")
                .font(.caption).foregroundStyle(.primary)
        }
        LabeledContent("Questions about this material") {
            HStack {
                Button(scope.heldKeys.isEmpty ? "Answer…" : "Answer again…") { interview = .collection(folder) }
                if let id = scope.doc?.projectID, scope.store.project(id) != nil {
                    Button("Project questions…") { interview = .project(id) }
                }
            }
        }
        let held = scope.heldKeys
        if held.isEmpty {
            Text("This collection has no settings of its own yet: everything comes from "
                 + (scope.resolver.project != nil ? "its project and " : "") + "your general defaults.")
                .font(.caption).foregroundStyle(.primary)
                .accessibilityIdentifier("ap.settings.collection.none")
        } else {
            FormDisclosure(title: "\(held.count) setting\(held.count == 1 ? "" : "s") held by this collection",
                           identifier: "ap.settings.collection.held", isExpanded: $heldExpanded) {
                ForEach(held, id: \.self) { key in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(key.label)
                            Text(key.describe(scope.resolve(key).value)).font(.caption).foregroundStyle(.primary)
                        }
                        Spacer()
                        UseInheritedSettingButton(key: key)
                    }
                }
            }
        }
        if scope.runCount > 0 {
            Text("\(scope.runCount) batch\(scope.runCount == 1 ? "" : "es") recorded with the settings each one used.")
                .font(.caption).foregroundStyle(.primary)
        }
    }

    // MARK: Privacy and setup

    private var grayOffMac: Bool {
        ReaderChoice.grayOffMac(staysOnMac: scope.resolve(.staysOnMac).value.bool == true)
    }

    private var privacyAndSetupSection: some View {
        Section {
            LayeredToggle(key: .staysOnMac) {
                HelpLabel("Keep pages on this Mac", help: "Keep page images on this Mac by choosing a local reader. Apple Vision’s separate text-only option can still send extracted text to a cloud model.")
            }
            .id(SettingsSearchDestination.keepPages)
            if grayOffMac {
                // A preset or model change can select a different reader without changing this switch.
                let _ = gatewayManagedModel
                let isLocal = ReaderChoice.current(store: modelStore).readsOnThisMac(
                    gatewayLocal: GatewayConfig.customReadsOnThisMac(localModel: gatewayLocalModel, baseURL: gatewayBaseURL))
                Label {
                    Text(isLocal
                         ? "Cloud and subscription readers are unavailable while this is on."
                         : "The selected reader sends page images off this Mac. Choose a reader on this Mac or turn this off.")
                        .accessibilityIdentifier("ap.settings.readerOffMacGrayed")
                } icon: {
                    Image(systemName: isLocal ? "lock.shield" : "exclamationmark.triangle")
                        .accessibilityHidden(true)
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            }
            Button("Open Setup Wizard…") {
                interview = scope.effectiveScope == .collection
                    ? scope.folder.map(SettingsAdvisor.Target.collection) ?? .general : .general
            }
            .accessibilityIdentifier("ap.settings.setupQuestions")
            .id(SettingsSearchDestination.setup)
        }
    }

    // MARK: Reading

    @ViewBuilder private var readingSection: some View {
        Section("Reading") {
            SettingsReaderPicker(keyed: keyed, grayOffMac: grayOffMac)
            // Shown only where it applies: a dimmed switch measured 1.25:1 in the accessibility audit.
            // W49.proc-kind-split-mac: Apple Vision has the split too, to a reader downloaded on this Mac.
            if isDirect || useAppleVision || readsWithDownload || ocrPageKindRouting {
            Toggle(isOn: $ocrPageKindRouting) {
                HelpLabel("Use a different reader for handwritten pages", help: "Before a run, this Mac tells each dropped photo's kind with Apple Vision, free (about 0.6 s a page). Typed, printed and form pages keep the reader above; a handwritten page goes to the best measured handwriting reader you have a key or a download for. With a downloaded model or Apple Vision above, that is a stronger reader downloaded on this Mac (Settings › Models), so the pages never leave it and cost nothing; it takes about 35 s a page, one page at a time. A page whose kind is unsure keeps the reader above. You can change the reader for one page in the file list, and the estimate follows. Needs macOS 26.")
            }
            .accessibilityIdentifier("ap.settings.pageKindRouting")
            }
            if !isDirect && !useAppleVision && !readsWithDownload {
                Text("Handwritten pages go to a second reader only with a cloud reader, a model downloaded to this Mac or Apple Vision above.")
                    .font(.caption2).foregroundStyle(.primary)
            }
            if ReaderChoice.current(store: modelStore) == .appleVision {
                Toggle(isOn: $visionPhotoRetry) {
                    HelpLabel("Re-read hard-to-read photos", help: "Pilot for Process Files with standard Apple Vision settings. The OvisOCR3 download in Settings › Models can re-read up to five printed or typewritten photos per run on this Mac. The limit carries over when you resume. If a re-read fails, the Apple Vision text is kept. This option requires cloud text and image correction to be off.")
                }
                .accessibilityIdentifier("ap.settings.visionPhotoRetry")
            }
            if useAppleVision { appleVisionRows }
        }
    }

    @ViewBuilder private var appleVisionRows: some View {
        SettingsField("Languages") {
            TextField("Languages", text: $visionLanguages, prompt: Text("Auto-detect or enter en-US, fr-FR"))
                .accessibilityIdentifier("ap.settings.visionLanguages")
        }
        Toggle(isOn: $visionUseLLMJudgment) {
            HelpLabel("Use a cloud model for the text-only steps", help: "Sends only the text Apple Vision read, never the image, to the model chosen here for classification, document breaks, dates and tags. Add its key in Settings › Accounts.")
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
        Section("Dates and names") {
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
            FormDisclosure(title: "Historical dates", identifier: "ap.settings.historicalDates.disclosure",
                           isExpanded: $historicalDatesExpanded) {
                HistoricalDateSettings()
                    .id(scope.effectiveScope == .collection ? scope.folder : nil)
            }
            if datingEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    Picker(selection: Binding(get: { scope.resolve(.dateImageEveryDocument).value.bool ?? false },
                                              set: { scope.set(.dateImageEveryDocument, .bool($0)) })) {
                        Text("Only when the text has no year").tag(false)
                        Text("Every document").tag(true)
                    } label: {
                        HelpLabel("Stamp and image dates", help: "When the page image is searched for a date, such as a received stamp. Every document also finds stamp dates on documents whose text already has a year, at one more call each.")
                    }
                    .accessibilityIdentifier("ap.settings.dateImage")
                    LayeredSourceLine(key: .dateImageEveryDocument)
                }
            }
        }
    }

    // MARK: Privacy, spending and the app

    private var monthCeiling: Binding<Double> {
        Binding(get: { scope.resolve(.monthCeilingUSD).value.double ?? 0 },
                set: { scope.set(.monthCeilingUSD, .double(max(0, $0))) })
    }

    private var batchCeiling: Binding<Double> {
        Binding(get: { scope.resolve(.batchCeilingUSD).value.double ?? 0 },
                set: { scope.set(.batchCeilingUSD, .double(max(0, $0))) })
    }

    /// Why the batch switch cannot apply to this run, or nil when it can (the pipeline batches only `batchMode &&
    /// provider.supportsBatch` off the gateway and the Local Agent).
    private var batchUnavailableReason: String? {
        if useAppleVision { return "Not used: Apple Vision reads every page on this Mac, with nothing to batch." }
        if useLocalAgent { return "Not used: the CLI runs on your subscription, so there is no batch discount." }
        if useGateway { return "Not used: the API gateway has no batch endpoint." }
        if preOCRedInput { return "Not used for pre-OCRed input." }
        if !selectedProvider.supportsBatch { return "Not used: \(selectedProvider.rawValue) has no batch API here." }
        return nil
    }

    @ViewBuilder private var spendingSection: some View {
        Section("Privacy and spending") {
            LayeredToggle(key: .noTraining) {
                HelpLabel("Exclude routes that may train on your pages", help: "Pages go only where the provider's terms say uploads do not train its models; a route that may train, or whose terms depend on your account, is not offered.")
            }
            .id(SettingsSearchDestination.spending)
            let habit = MoneyHabit(rawValue: scope.resolve(.moneyHabit).value.string ?? "") ?? .none
            VStack(alignment: .leading, spacing: 2) {
                Picker(selection: Binding(get: { habit }, set: { scope.set(.moneyHabit, .string($0.rawValue)) })) {
                    Text("Spend nothing").tag(MoneyHabit.none)
                    Text("A limit for each batch").tag(MoneyHabit.perBatch)
                    Text("A limit for each month").tag(MoneyHabit.perMonth)
                    Text("No limit").tag(MoneyHabit.noCeiling)
                } label: {
                    HelpLabel("Spending limit", help: "The most the app's picks may cost. A run that would pass the limit asks before it starts. Spent this month: \(scope.store.monthSpend().summary).")
                }
                .accessibilityIdentifier("ap.settings.moneyHabit")
                LayeredSourceLine(key: .moneyHabit)
                if habit == .none {
                    Text("A specific amount you enter for a project or collection replaces this default there.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if habit == .perMonth {
                LabeledContent("Most to spend in a month") {
                    TextField("Month limit", value: monthCeiling, format: .currency(code: "USD"))
                        .textFieldStyle(.roundedBorder).frame(width: 100).multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("ap.settings.monthCeiling")
                }
                Text("Spent this month: \(scope.store.monthSpend().summary).")
                    .font(.caption2).foregroundStyle(.primary)
                    .accessibilityIdentifier("ap.settings.monthSpent")
            } else if habit == .perBatch {
                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent("Most to spend on a batch") {
                        TextField("Batch limit", value: batchCeiling, format: .currency(code: "USD"))
                            .textFieldStyle(.roundedBorder).frame(width: 100).multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("ap.settings.batchCeiling")
                    }
                    LayeredSourceLine(key: .batchCeilingUSD)
                }
            }
            Toggle(isOn: $batchMode) {
                HelpLabel("Use overnight batch pricing (about half price)", help: "Batch jobs are queued and returned later — minutes to hours — at about half the price. Not available with Apple Vision, the command-line agent, a gateway, pre-OCRed input or a provider without a batch API.\n\nGemini batch jobs occasionally stay pending; if one does not finish within a few hours, cancel and retry, or turn this off.")
            }
            .disabled(batchUnavailableReason != nil)
            .accessibilityIdentifier("ap.settings.batchMode")
            if let reason = batchUnavailableReason {
                Text(reason)
                    .font(.caption2).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.batchModeUnavailable")
            }
        }
    }

    // MARK: Appearance (folded from 1-control Appearance tab, W52.ux-processor-calm)

    @ViewBuilder private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("ap.settings.appearance")
            .id(SettingsSearchDestination.appearance)
        }
    }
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
