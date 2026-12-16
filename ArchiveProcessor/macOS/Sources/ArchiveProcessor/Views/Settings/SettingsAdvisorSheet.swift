import SwiftUI
import ArchiveCoreUI
import UniformTypeIdentifiers
import ProcessorCore

/// One draft for every entry point, including the Advanced comparisons.
struct SettingsAdvisorSheet: View {
    typealias Tab = AdvisorWizard.AdvancedTab
    let target: SettingsAdvisor.Target
    /// Files already chosen for the batch, measured without asking for them again.
    var files: [URL] = []
    /// The batch the figures are for, until the user changes it.
    var pages: Int = 1000
    var launch: AdvisorWizard.Launch = .standalone
    var initialAdvancedTab: Tab?
    var onDone: (AdvisorWizard.Completion) -> Void

    @ObservedObject private var store = SettingsLayerStore.shared
    @ObservedObject private var modelStore = ModelSelectionStore.shared
    @ObservedObject private var claudeUsage = ClaudeCLIUsage.shared
    @AppStorage(DefaultsKeys.segmentationApproach) private var segmentationRaw = SegmentationApproach.defaultApproach.rawValue
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentToolRaw = LocalAgentTool.claude.rawValue
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    @AppStorage(DefaultsKeys.localAgentModel) private var localAgentModel = ""
    @AppStorage(OpenRouterListing.defaultsKey) private var openRouterListingData: Data?

    @State private var wizard = AdvisorWizard()
    @State private var reader = SetupReader()
    @State private var manuallySelectedReader = false
    @State private var weightBudget = 10.0
    @State private var modelOmissions = ""
    @State private var sampleByPercent = false
    @State private var samplePageCount = String(KindMeasurement.sampleLimit)
    @State private var samplePercent = "10"
    @State private var downloadLater = false
    private var localAI = LocalAIObservation()
    @State private var features = SetupFeatures()
    @State private var inventory: MacInventory?
    @State private var fromInput: String?
    @State private var toInput: String?
    @State private var hoursInput: String?
    @State private var measuredPDFShare = 0.0
    @State private var countSummary: String?
    @State private var pageInput: String?
    @State private var budgetInput: String?
    @State private var weeklyPlanInput: String?
    @State private var loaded = false
    @State private var doc: CollectionSettingsDocument?
    @State private var draft = SettingsAdvisor.Draft(answers: CollectionInterviewAnswers(), pages: 1000)
    @State private var problem: String?
    @State private var applying = false
    /// The Claude plan's sign-in check, still running after Apply saved; Cancel stops it before it switches the reader.
    @State private var planTask: Task<Void, Never>?
    /// Something was saved: Cancel no longer means nothing was.
    @State private var saved = false
    @State private var stoppingMeasurement = false
    @State private var measuredCount = 0
    @State private var measureTotal = 0
    @State private var pickedFiles: [URL]?
    @State private var measureTask: Task<Void, Never>?

    private var isPostIntake: Bool { !files.isEmpty }
    private var base: SettingsResolver {
        var result = SettingsAdvisor.baseResolver(target, store: store, doc: doc)
        if var inventory {
            inventory.claudeSignedIn = claudeUsage.billing(for: inventory.claudePath) == .subscription
            GeneralInterviewAnswers.applyFound(inventory, to: &result.general)
        }
        return result
    }

    private func refreshKeys() {
        inventory = MacInventory.read(exists: KeychainHelper.exists(account:), claudePath: claudeBinary)
    }

    private var claudeBinary: String? {
        ClaudeCLIBilling.binaryPath(tool: LocalAgentTool(rawValue: localAgentToolRaw) ?? .claude, override: localAgentBinaryPath)
    }

    private static let routeTable: SettingsRouteTable? = {
        guard let table = SettingsRouteTable.bundled, table.problems().isEmpty else { return nil }
        return table
    }()

    /// Valid text edits count immediately and use the same values when the user moves on.
    private var previewDraft: SettingsAdvisor.Draft {
        var preview = draft
        if let pageInput, let pages = AdvisorWizard.pages(pageInput) { preview.pages = pages }
        if let hoursInput, let hours = AdvisorWizard.hours(hoursInput) {
            preview.answers.hours = hours
            preview.answers.touch(.hours)
        }
        if let budgetInput, let amount = AdvisorWizard.dollars(budgetInput) { preview.setBudget(amount) }
        if let weeklyPlanInput {
            let percent = AdvisorWizard.subscriptionPercent(weeklyPlanInput)
            if weeklyPlanInput.isEmpty || percent != nil {
                preview.answers.weeklyPlanLimit = percent
                preview.answers.touch(.weeklyPlanLimit)
                if let percent, percent > 0, preview.answers.subscriptionTier == nil {
                    preview.answers.subscriptionTier = .low
                    preview.answers.touch(.subscriptionTier)
                }
            }
        }
        return preview
    }

    private var model: SettingsSheetModel? {
        guard loaded, let table = Self.routeTable else { return nil }
        _ = openRouterListingData
        let billing = claudeUsage.billing(for: claudeBinary)
        var running = SettingsAdvisor.running(
            segmentation: SegmentationApproach(rawValue: segmentationRaw) ?? .defaultApproach,
            useAppleVision: useAppleVision, useGateway: useGateway, useLocalAgent: useLocalAgent,
            provider: selectedProvider, model: modelStore.model(for: selectedProvider), table: table,
            localAgentTool: LocalAgentTool(rawValue: localAgentToolRaw) ?? .claude, localAgentModel: localAgentModel,
            appleVisionModelID: modelStore.model(for: .appleVision).id, claudeBilling: billing)
        if !useAppleVision, !useGateway, !useLocalAgent,
           let warning = modelStore.unavailableOpenRouterSelection(for: selectedProvider) {
            running.readingRouteID = nil
            running.unavailableModelWarning = warning
        }
        let preview = previewDraft
        let calibration = PlanCalibrationStore.load()
        return SettingsSheetModel(table: table, pairs: OCRPairMatrix.bundled,
                                  resolver: SettingsAdvisor.resolver(base, target: target, draft: preview),
                                  macMemoryGB: SettingsLayerStore.thisMacMemoryGB, pages: preview.pages,
                                  month: store.monthSpend(), running: running, claudeBilling: billing,
                                  claudeWeeklyPointsPerUSD: calibration.sevenDayPointsPerUSD ?? calibration.sevenDayBoundPerUSD)
    }

    private var projectName: String? {
        switch target {
        case .project(let id): return store.project(id)?.name
        default: return nil
        }
    }

    private var modelCapabilities: Set<LocalAIPlan.Capability> { LocalAIInventory.enabled(omissions: modelOmissions) }

    private var localPlan: LocalAIPlan {
        localAI.inventory.plan(budgetGB: weightBudget, enabled: modelCapabilities)
    }

    private var processEstimate: SetupProcessEstimate { SetupProcessEstimate(features: features) }

    private var localOnly: Bool {
        let setting = SettingsAdvisor.resolver(base, target: target, draft: draft).resolve(.staysOnMac)
        #if DEBUG
        if ProcessorUITestConfiguration.offersOffMacReaders {
            if case .setByUser = setting.source {} else { return false }
        }
        #endif
        return setting.value.bool == true
    }

    private struct ReadingRecommendations {
        var automatic: SetupReader.Suggestion?
        var cards: [QuickStartChoice: SetupReader.Suggestion] = [:]
        var selected: SetupReader.Suggestion?
        var frontier: [SetupReader.Suggestion] = []
        var mode: QuickStartChoice? { automatic?.mode }
    }

    private func readingRecommendations(plan: LocalAIPlan) -> ReadingRecommendations {
        guard loaded, wizard.advancedTab == nil, let table = Self.routeTable else { return .init() }
        let preview = previewDraft
        let resolver = SettingsAdvisor.resolver(base, target: target, draft: preview)
        let spent = resolver.monthlyLimitUSD == nil ? 0 : store.monthSpend().usd
        let answers = resolver.answers(pages: preview.pages, spentThisMonthUSD: spent)
        let billing = claudeUsage.billing(for: claudeBinary)
        let calibration = PlanCalibrationStore.load()
        let inventory = localAI.inventory
        var resources = SettingsSheetModel.resources(
            resolver: resolver, macMemoryGB: SettingsLayerStore.thisMacMemoryGB, claudeBilling: billing,
            claudeWeeklyPointsPerUSD: calibration.sevenDayPointsPerUSD ?? calibration.sevenDayBoundPerUSD)
        resources.installedReaderIDs = Set(inventory.installed.compactMap { $0.reader?.benchmarkRouteID })
        #if DEBUG
        resources.macMemoryGB = ProcessorUITestConfiguration.managedOCRMemoryGB ?? resources.macMemoryGB
        #endif
        let available = localAI.storage.issue == nil ? plan.selected : []
        let profile = preview.answers.writingProfile
        let timing = processEstimate
        let measured = preview.answers.measurement
        let readable = (measured?.sample ?? 0) - (measured?.unreadable ?? 0)
        let uncertainShare = readable > 0 && !preview.answers.correctedMix
            ? Double((measured?.unsure ?? 0) + (measured?.unclassified ?? 0)) / Double(readable) : 0
        let defaultShare = measuredPDFShare + (1 - measuredPDFShare) * uncertainShare
        func suggest(_ mode: QuickStartChoice? = nil, tool: LocalAgentTool? = nil,
                     provider: LLMProvider? = nil, selectedPlanID: String? = nil) -> SetupReader.Suggestion? {
            SetupReader.suggestion(table: table, resources: resources, answers: answers,
                                   profile: profile, available: available, localOnly: localOnly,
                                   mode: mode, tool: tool, provider: provider, timing: timing,
                                   defaultShare: defaultShare, selectedPlanID: selectedPlanID)
        }
        let options = SetupReader.readingOptions(table: table, resources: resources, answers: answers, profile: profile,
                                                available: available, localOnly: localOnly, timing: timing,
                                                defaultShare: defaultShare)
        var result = ReadingRecommendations(automatic: options.first)
        if wizard.step == .review {
            result.frontier = options.filter(\.withinLimits).sorted { $0.candidate.hours < $1.candidate.hours }
            for mode in QuickStartChoice.allCases { result.cards[mode] = suggest(mode) }
        }
        if let mode = reader.choice, wizard.step.rawValue >= AdvisorWizard.Step.review.rawValue {
            if mode == .subscription && wizard.step.rawValue >= AdvisorWizard.Step.connection.rawValue {
                if !reader.unsupportedSubscription { result.selected = suggest(mode, tool: reader.tool) }
            } else {
                result.selected = suggest(mode, provider: mode == .cloudAPI ? reader.provider : nil,
                                          selectedPlanID: reader.selectedPlanID)
            }
        } else {
            result.selected = result.automatic
        }
        return result
    }

    var body: some View {
        let m = wizard.advancedTab != nil ? model : nil
        let plan = localPlan
        let recommendations = readingRecommendations(plan: plan)
        VStack(spacing: 0) {
            header.disabled(busy || saved)
            Divider()
            if loaded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let tab = wizard.advancedTab {
                            if tab == .batch || (tab == .advisor && initialAdvancedTab == nil) {
                                inputs
                                SettingsAdvisorIntakeNotes(caveats: caveats)
                            }
                            if tab != .batch {
                                if let m { SettingsAdvisorPage(model: m, tab: tab, choose: choose) }
                                else { missingFigures }
                            }
                        } else {
                            AdvisorProgress(step: wizard.step)
                            Text(wizard.step.question)
                                .font(.title2.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier(wizard.step == .review ? "ap.advisor.summary" : "ap.advisor.question")
                            switch wizard.step {
                            case .writing:
                                writingStep
                            case .material:
                                pageField
                                kindsRow
                                AdvisorMaterialChoices(draft: $draft).disabled(busy)
                            case .limits:
                                limitsStep
                            case .review, .connection:
                                SetupReaderChoices(reader: $reader, recommended: recommendations.mode,
                                                   estimates: recommendations.cards, selectedEstimate: recommendations.selected,
                                                   configure: wizard.step == .connection, localOnly: localOnly,
                                                   weeklyPlanLimit: draft.answers.weeklyPlanLimit,
                                                   modelBudget: $weightBudget, modelOmissions: $modelOmissions,
                                                   keys: inventory?.keys ?? [], refreshKeys: refreshKeys,
                                                   connectionEdited: { manuallySelectedReader = true }) { mode in
                                    manuallySelectedReader = true
                                    selectReader(mode, estimate: recommendations.cards[mode])
                                }
                                if wizard.step == .review, recommendations.frontier.count > 1 {
                                    readingFrontier(recommendations)
                                }
                            case .features:
                                FeatureChoicesView(features: $features)
                                if !draft.choices.isEmpty {
                                    Text("Finish saves your Advanced choices for estimates. To switch Process Files to those exact choices, use Apply in Advanced.")
                                        .font(.callout)
                                }
                            }
                        }
                    }
                    .disabled(saved)
                    .padding(wizard.advancedTab == nil ? 24 : 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(wizard.advancedTab?.rawValue ?? wizard.step.question)
            } else { Spacer() }
            Divider()
            footer(m, recommendations: recommendations, plan: plan)
        }
        .frame(minWidth: 760, idealWidth: 800, minHeight: 600, idealHeight: 640)
        .interactiveDismissDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.advisor")
        .onAppear(perform: load)
        .task(id: pickedFiles) {
            guard let urls = pickedFiles else { return }
            defer { pickedFiles = nil }
            guard await CloudDriveWarning.confirmUse(of: urls), !Task.isCancelled else { return }
            measure(urls, expandFolders: true)
        }
        .onDisappear {
            pickedFiles = nil
            stopMeasurement()
            planTask?.cancel()
        }
    }

    private func load() {
        guard !loaded else { return }
        if case .collection(let folder) = target {
            switch CollectionSettingsFile.read(in: folder) {
            case .document(let d): doc = d
            case .missing: doc = nil
            case .unreadable:
                problem = "This collection's settings file could not be read. It will be set aside, not deleted, when you save."
            case .refused(let e): problem = "This collection's settings were left alone: \(e.description)."
            }
        }
        wizard.advancedTab = initialAdvancedTab
        refreshKeys()
        draft = SettingsAdvisor.draft(target, base: base, pages: pages, setupWizard: initialAdvancedTab == nil)
        weightBudget = UserDefaults.standard.object(forKey: DefaultsKeys.localAIWeightBudget) as? Double ?? 10
        reader.provider = selectedProvider == .appleVision ? .gemini : selectedProvider
        loaded = true
    }

    // MARK: Header and footer

    private var directBatch: Bool { initialAdvancedTab != nil && wizard.advancedTab == .batch }

    private var measuring: Bool { measureTask != nil && !stoppingMeasurement }
    private var busy: Bool { !loaded || measuring || pickedFiles != nil || applying }
    private var missingFigures: some View {
        Text("The measured figures are missing from this build. You can still save your answers.")
    }

    private var caveats: [String] {
        SettingsAdvisor.intakeCaveats(draft.answers, runningRouteID: nil)
    }

    private func readerName(_ choice: QuickStartChoice?, estimate: SetupReader.Suggestion?) -> String {
        if let estimate { return estimate.name }
        return switch choice {
        case .higherAccuracyMac: "Local AI on this Mac"
        case .subscription: reader.unsupportedSubscription ? "Choose a supported subscription" : reader.tool.displayName
        case .cloudAPI: reader.provider.models.first { $0.id == reader.suggestedModelID }?.displayName ?? reader.provider.rawValue
        case .fastFree: "Apple Vision"
        case nil: "Choose a reader"
        }
    }

    private func selectReader(_ mode: QuickStartChoice, estimate: SetupReader.Suggestion?) {
        guard !localOnly || mode == .higherAccuracyMac || mode == .fastFree else { return }
        reader.select(mode, suggestion: estimate)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(initialAdvancedTab == nil ? "Setup Wizard" : "Processing Options")
                    .font(.headline)
                Text(SettingsAdvisor.title(target, projectName: projectName))
                    .foregroundStyle(.primary.opacity(0.78)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if wizard.advancedTab != nil {
                Picker("Show", selection: Binding(get: { wizard.advancedTab ?? .advisor },
                                                  set: { wizard.advancedTab = $0 })) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 235)
                .accessibilityIdentifier("ap.advisor.tab")
                if initialAdvancedTab == nil {
                    Button("Back to wizard") {
                        commitInputs()
                        wizard.advancedTab = nil
                    }.disabled(inputProblem != nil)
                        .accessibilityIdentifier("ap.advisor.basic")
                }
            } else {
                Button("Advanced…") {
                    commitInputs()
                    wizard.advancedTab = .advisor
                }
                .disabled(inputProblem != nil)
                .help("Adjust percentages, spending rules and individual choices, or explore the Range charts.")
                .accessibilityIdentifier("ap.advisor.advanced")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func footer(_ m: SettingsSheetModel?, recommendations: ReadingRecommendations, plan: LocalAIPlan) -> some View {
        let local = recommendations.selected?.local
        let mode = wizard.step.rawValue >= AdvisorWizard.Step.review.rawValue ? reader.choice ?? recommendations.mode : recommendations.mode
        let review = wizard.canFinish && wizard.advancedTab == nil && reader.choice == .higherAccuracyMac
            ? LocalAIDownload(plan: plan) : nil
        let pending = review.flatMap { $0.hasWork ? $0 : nil }
        let download = downloadLater ? nil : pending
        let saveByDefault = directBatch || isPostIntake || m.map(SettingsAdvisor.noReadingMatch) != false
        return VStack(alignment: .leading, spacing: 7) {
            if loaded && wizard.advancedTab == nil && wizard.step != .features
                && !(wizard.step == .connection && mode == .subscription && reader.unsupportedSubscription) {
                AdvisorRecommendation(suggestion: recommendations.selected, name: readerName(mode, estimate: recommendations.selected),
                                      mode: mode, limit: previewDraft.answers.weeklyPlanLimit,
                                      storage: mode == .higherAccuracyMac ? plan : nil,
                                      storageLimit: mode == .higherAccuracyMac ? weightBudget : nil)
            }
            if applying {
                Text("Answers saved. Checking your Claude subscription before switching readers…")
            } else if wizard.advancedTab != nil, !directBatch, !saved, let m, let words = SettingsAdvisor.runChangeWords(m) {
                Label("Apply changes Process Files for all collections: \(words).",
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.runChanges")
            }
            if let pending {
                if !pending.plan.downloads.isEmpty {
                    Text("Download about \(LocalAIDownload.size(pending.plan.downloadMB)) to \(pending.destination)")
                        .lineLimit(1).truncationMode(.middle).help(pending.destination)
                        .accessibilityIdentifier("ap.features.downloadSummary")
                } else {
                    Text("Existing models will be reused. This Mac needs their support software.")
                        .accessibilityIdentifier("ap.features.downloadSummary")
                }
                Text(pending.softwareNote).font(.caption)
                Toggle("Download later in Settings › Models", isOn: $downloadLater)
                    .toggleStyle(.checkbox).accessibilityIdentifier("ap.features.downloadLater")
                if downloadLater {
                    Text("Setup will save your choices without starting these downloads.")
                        .font(.caption).foregroundStyle(.primary)
                }
            }
            if let inputProblem { Text(inputProblem).foregroundStyle(.red) }
            if let message = problem {
                Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Link("Guide and benchmarks", destination: Handbook.Section.advisor.url)
                    .accessibilityIdentifier("ap.advisor.bench")
                Spacer()
                Button(saved ? "Close" : launch == .firstLaunch ? "Skip for now" : "Cancel") {
                    stopMeasurement()
                    planTask?.cancel()
                    onDone(AdvisorWizard.dismissal(launch: launch, alreadySaved: saved))
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("ap.advisor.cancel")
                if !saved {
                    if wizard.advancedTab == nil {
                        Button("Back") {
                            if wizard.step == .writing {
                                onDone(AdvisorWizard.dismissal(launch: launch, alreadySaved: false))
                            } else {
                                problem = nil
                                commitInputs()
                                wizard.back()
                            }
                        }
                        .disabled(busy || (wizard.step != .writing && inputProblem != nil))
                        .accessibilityIdentifier("ap.advisor.back")
                    }
                    if wizard.advancedTab != nil {
                        Button("Save answers") { commitInputs(); saveAnswers() }
                            .keyboardShortcut(saveByDefault ? .defaultAction : nil)
                            .disabled(busy || inputProblem != nil)
                            .help("Save answers only. Keep the current reader and document grouping.")
                            .accessibilityIdentifier("ap.advisor.save")
                        if !directBatch {
                            Button(SettingsAdvisor.applyTitle(target)) { commitInputs(); if let updated = model { apply(updated) } }
                                .keyboardShortcut(saveByDefault ? nil : .defaultAction)
                                .disabled(m == nil || busy || inputProblem != nil)
                                .help("Save the answers and use the proposed settings.")
                                .accessibilityIdentifier("ap.advisor.apply")
                        }
                    } else if wizard.canFinish {
                        Button(download == nil ? "Skip features" : "Download & skip features") {
                            finish(skipFeatures: true, estimate: recommendations.selected, download: download)
                        }
                            .accessibilityIdentifier("ap.features.skip")
                        Button(download == nil ? "Finish setup" : "Finish & download") {
                            finish(skipFeatures: false, estimate: recommendations.selected, download: download)
                        }
                            .keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("ap.features.save")
                    } else {
                        Button(wizard.step == .limits ? "See recommendation" : "Next") {
                            problem = nil
                            commitInputs()
                            if wizard.step == .review, reader.choice == nil, let mode = recommendations.mode {
                                selectReader(mode, estimate: recommendations.automatic)
                            }
                            if wizard.step == .limits {
                                let blocked = localOnly && (reader.choice == .cloudAPI || reader.choice == .subscription)
                                if !manuallySelectedReader || blocked {
                                    reader.choice = nil
                                    manuallySelectedReader = false
                                }
                            }
                            wizard.next()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || inputProblem != nil
                                  || (wizard.step == .review && mode == nil)
                                  || (wizard.step == .connection && reader.choice == .subscription
                                      && (reader.unsupportedSubscription || recommendations.selected == nil))
                                  || (wizard.step == .connection && reader.choice == .higherAccuracyMac
                                      && (local == nil || localAI.storage.switching)))
                        .accessibilityIdentifier("ap.advisor.next")
                    }
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder private var writingStep: some View {
        Text("Dates, languages and scripts help us compare your pages with similar examples. Skip anything you’re unsure of.")
        periodAndLanguages
        writingRows
        if !caveats.isEmpty {
            SheetDisclosure("What to check on a sample", identifier: "ap.advisor.advice") {
                SettingsAdvisorIntakeNotes(caveats: caveats)
            }
        } else {
            Link(SettingsAdvisorIntake.guideTitle, destination: SettingsAdvisorIntake.guideURL)
                .accessibilityIdentifier("ap.advisor.historicalOCRGuide")
        }
    }

    private func readingFrontier(_ recommendations: ReadingRecommendations) -> some View {
        let options = recommendations.frontier
        let fastest = options.first?.planID
        let best = options.max { $0.candidate.value < $1.candidate.value }?.planID
        let lowest = options.min { $0.candidate.usd < $1.candidate.usd }?.planID
        let selected = recommendations.selected?.planID
        return VStack(alignment: .leading, spacing: 8) {
            Text("Compare reading plans").font(.headline)
            ForEach(options, id: \.planID) { option in
                let label = option.planID == fastest ? "Fastest" : option.planID == best ? "Best accuracy"
                    : option.planID == lowest ? "Lowest cost" : "Faster with higher accuracy"
                Button {
                    manuallySelectedReader = true
                    selectReader(option.mode, estimate: option)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(label, systemImage: option.planID == selected ? "largecircle.fill.circle" : "circle")
                        Text("\(SettingsSolver.num(option.candidate.value))% estimated accuracy · " + option.figures)
                            .monospacedDigit()
                        Text(option.kindSummary ?? option.name).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(option.planID == selected ? .isSelected : [])
            }
        }
        .accessibilityIdentifier("ap.advisor.readingFrontier")
    }

    private var inputProblem: String? {
        if ![fromInput, toInput].compactMap({ $0 }).allSatisfy(SettingsAdvisor.Draft.validYear) {
            return "Enter years from 1 to 9999, or leave them blank."
        }
        if let pageInput, AdvisorWizard.pages(pageInput) == nil { return "Enter a whole number of pages greater than zero." }
        if let hoursInput, AdvisorWizard.hours(hoursInput) == nil {
            return "Enter a positive time in hours, up to 8760. For half an hour enter 0.5."
        }
        if let budgetInput, !budgetInput.isEmpty, AdvisorWizard.dollars(budgetInput) == nil {
            return "Enter a dollar amount with up to two decimal places, or leave it blank to keep your limit."
        }
        if let weeklyPlanInput, !weeklyPlanInput.isEmpty, AdvisorWizard.subscriptionPercent(weeklyPlanInput) == nil {
            return "Enter a weekly subscription budget from 0 to 100%, or leave it blank for no limit."
        }
        return nil
    }

    private func commitInputs() {
        draft = previewDraft
        weeklyPlanInput = nil
        hoursInput = nil
        pageInput = nil
        budgetInput = nil
    }

    private var pageField: some View {
        HStack {
            Text("Estimated pages")
            TextField("Estimated pages", text: Binding(get: { pageInput ?? String(draft.pages) }, set: { pageInput = $0 }))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 100)
                .accessibilityIdentifier("ap.advisor.pages")
            Text(countSummary ?? "For this estimate only").foregroundStyle(.primary)
        }
    }

    private var budgetField: some View {
        let cap = SettingsAdvisor.resolver(base, target: target, draft: draft).batchSpendingCapUSD
        return HStack {
            TextField("No limit", text: Binding(
                get: { budgetInput ?? cap.map { $0.formatted(.number.grouping(.never)) } ?? "" },
                set: { budgetInput = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 100)
                .accessibilityLabel("Most to spend in US dollars")
                .accessibilityIdentifier("ap.advisor.budget")
            Text("USD per batch · Enter 0 for free options").foregroundStyle(.primary)
        }
    }

    private var weeklyPlanField: some View {
        HStack {
            TextField("No limit", text: Binding(
                get: { weeklyPlanInput ?? draft.answers.weeklyPlanLimit.map { $0.formatted(.number.grouping(.never)) } ?? "" },
                set: { weeklyPlanInput = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 100)
                .accessibilityLabel("Percent of weekly LLM subscription budget")
                .accessibilityIdentifier("ap.advisor.weeklyPlanLimit")
            Text("% per batch").foregroundStyle(.primary)
        }
    }

    private var subscriptionEstimate: some View {
        let answers = previewDraft.answers
        let tier = answers.subscriptionTier
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                weeklyPlanField
                HStack(spacing: 4) {
                    ForEach(SubscriptionTier.allCases, id: \.self) { choice in
                        let selected = tier == choice
                        Button(choice.rawValue.capitalized) {
                            bind(\.subscriptionTier, .subscriptionTier).wrappedValue = choice
                        }
                        .fontWeight(selected ? .semibold : .regular)
                        .tint(selected ? Color.accentColor : nil)
                        .accessibilityLabel("\(choice.rawValue.capitalized) subscription plan tier")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("ap.advisor.subscriptionTier.\(choice.rawValue)")
                    }
                }
                .buttonStyle(.bordered)
                .fixedSize()
            }
            Text(subscriptionEstimateNote(tier: tier, percent: answers.weeklyPlanLimit))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.advisor.subscriptionEstimate")
        }
        .disabled(localOnly)
    }

    private func subscriptionEstimateNote(tier: SubscriptionTier?, percent: Double?) -> String {
        if localOnly { return "Subscription readers are unavailable while Keep pages on this Mac is on." }
        if percent == 0 { return "A 0% budget leaves subscriptions out of the recommendation." }
        guard let tier else {
            return "Choose Low for an entry plan, Medium for a larger allowance, or High for the largest allowance. You’ll choose the subscription later."
        }
        let capacity = tier.averageCapacity
        let weekly = "Rough average across providers: \(capacity.formatted()) pages per week."
        guard let percent else { return weekly }
        let allowance = Int(Double(capacity) * percent / 100)
        return weekly + " This batch can use about \(allowance.formatted()) pages at \(percent.formatted())%."
    }

    private var timeField: some View {
        HStack {
            let range = 1.0...72.0
            Slider(value: Binding(
                get: {
                    let hours = hoursInput.flatMap { AdvisorWizard.hours($0) } ?? draft.answers.hours
                    return min(range.upperBound, max(range.lowerBound, hours))
                },
                set: { hoursInput = $0.formatted(.number.grouping(.never)) }),
                in: range, step: 1) {
                    Text("Time limit in hours")
                } minimumValueLabel: {
                    Text("1 h")
                } maximumValueLabel: {
                    Text("72 h")
                }
                .labelsHidden()
                .frame(minWidth: 180, maxWidth: 300)
                .accessibilityIdentifier("ap.advisor.hoursSlider")
            TextField("Hours", text: Binding(
                get: { hoursInput ?? draft.answers.hours.formatted(.number.grouping(.never)) },
                set: { hoursInput = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 80).accessibilityIdentifier("ap.advisor.hours")
            Text("hours")
        }
    }

    @ViewBuilder private var limitsStep: some View {
        let resolved = SettingsAdvisor.resolver(base, target: target, draft: draft)
        AdvisorPrivacyBanner(isOn: Binding(
            get: { localOnly },
            set: { bind(\.staysOnMac, .staysOnMac).wrappedValue = $0 }))
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 18) {
            GridRow {
                Text("Most to spend")
                budgetField
            }
            GridRow {
                Text("Weekly subscription budget")
                subscriptionEstimate
            }
            if let monthly = resolved.monthlyLimitUSD {
                GridRow {
                    Text("Left this month")
                    Text(max(0, monthly - store.monthSpend().usd).formatted(.currency(code: "USD")))
                }
            }
            GridRow {
                Text("Time limit")
                timeField
            }
            GridRow {
                Text("Space for local models")
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Space for local models", selection: $weightBudget) {
                        Text("None").tag(0.0)
                        Text("10 GB").tag(10.0)
                        Text("20 GB").tag(20.0)
                        Text("32 GB").tag(32.0)
                        if ![0, 10, 20, 32].contains(weightBudget) {
                            Text(weightBudget.formatted() + " GB").tag(weightBudget)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    .accessibilityIdentifier("ap.advisor.diskSpace")
                    Text("This is disk space for downloads. More space can fit additional models. It can change the time to process a batch while the same reader keeps the same reading accuracy.")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            GridRow {
                Text("What to favor")
                priorityPicker
            }
        }
        Text(processEstimate.note).font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("ap.advisor.timeEstimateNote")
    }

    private var priorityPicker: some View {
        Picker("What to favor", selection: bind(\.preference, .preference)) {
            Text("Best accuracy").tag(SettingsPreference.bestMeasured)
            Text("Lower cost").tag(SettingsPreference.lowerCost)
            Text("Less time").tag(SettingsPreference.lessTime)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
        .accessibilityIdentifier("ap.advisor.preference")
    }

    // MARK: Inputs

    private var habit: MoneyHabit {
        SettingsResolver(general: store.general).resolve(.moneyHabit).value.string.flatMap(MoneyHabit.init(rawValue:)) ?? .none
    }

    /// The layers above the target, for "Use inherited limit".
    private var inheritedResolver: SettingsResolver {
        switch target {
        case .collection: return SettingsResolver(general: store.general, project: base.project)
        case .project: return SettingsResolver(general: store.general)
        case .general: return SettingsResolver(general: SettingsLayer(kind: .general, name: "General"))
        }
    }

    private enum BatchLimit: Hashable { case inherited, unlimited, amount }

    private var batchLimit: Binding<BatchLimit> {
        Binding {
            guard draft.answers.isAnswered(.batchCeilingUSD) else { return .inherited }
            return draft.answers.noBatchCeiling ? .unlimited : .amount
        } set: { limit in
            draft.answers.noBatchCeiling = limit == .unlimited
            if limit == .inherited {
                draft.answers.inheritBatchCeiling()
                draft.answers.batchCeilingUSD = inheritedResolver.batchSpendingCapUSD ?? 0
            } else {
                draft.answers.touch(.batchCeilingUSD)
            }
        }
    }

    private func bind<T>(_ path: WritableKeyPath<CollectionInterviewAnswers, T>, _ key: SettingsKey) -> Binding<T> {
        Binding(get: { draft.answers[keyPath: path] }, set: { draft.answers[keyPath: path] = $0; draft.answers.touch(key) })
    }

    /// A value the public test sets are derived from: the mix is written with it.
    private func year(_ input: Binding<String?>, _ path: WritableKeyPath<CollectionInterviewAnswers, Int?>) -> Binding<String> {
        Binding(get: { input.wrappedValue ?? draft.answers[keyPath: path].map(String.init) ?? "" }, set: { text in
            input.wrappedValue = text
            guard SettingsAdvisor.Draft.validYear(text) else { return }
            draft.answers[keyPath: path] = Int(text)
            draft.answers.touch(.period)
            draft.answers.touch(.mix)
        })
    }

    private var inputs: some View {
        SheetBox {
            Text("Batch settings").font(.headline)
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Batch pages")
                        HStack {
                            TextField("Batch pages", value: Binding(get: { draft.pages }, set: { draft.pages = max(1, $0) }),
                                      format: .number)
                                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 90)
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("ap.advisor.pages")
                            Text("For this estimate only").font(.caption2).foregroundStyle(.primary)
                        }
                    }
                    GridRow {
                        Text("Batch spending limit")
                        if target == .general {
                            budgetField
                        } else {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Picker("Batch spending limit", selection: batchLimit) {
                                    Text("Use inherited limit").tag(BatchLimit.inherited)
                                    Text("No limit").tag(BatchLimit.unlimited)
                                    Text("Set an amount").tag(BatchLimit.amount)
                                }
                                .labelsHidden().fixedSize()
                                .accessibilityIdentifier("ap.advisor.batchLimit")
                                if batchLimit.wrappedValue == .amount {
                                    TextField("Most to spend", value: bind(\.batchCeilingUSD, .batchCeilingUSD),
                                              format: .currency(code: "USD"))
                                        .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 100)
                                        .multilineTextAlignment(.trailing)
                                        .accessibilityIdentifier("ap.advisor.batchCeiling")
                                }
                            }
                            if let note = limitNote {
                                Text(note).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        }
                    }
                    GridRow {
                        Text("Percent of weekly LLM subscription budget")
                        weeklyPlanField
                    }
                    GridRow {
                        Text("Time limit")
                        timeField
                    }
                    if !isPostIntake {
                        GridRow {
                            Text("Document types")
                            kindsRow
                        }
                    }
                    GridRow {
                        Text("What to favor")
                        priorityPicker
                    }
                }
                SheetDisclosure("Edit document mix", identifier: "ap.advisor.shares") { sharesRows }
                SheetDisclosure("Writing and layout", identifier: "ap.advisor.writing") { writingRows }
                SheetDisclosure("Dates, languages and priorities",
                                identifier: "ap.advisor.more") { moreRows }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("ap.advisor.inputs")
    }

    private var limitNote: String? {
        var parts: [String] = []
        if batchLimit.wrappedValue == .inherited {
            parts.append(inheritedResolver.batchSpendingCapUSD.map { "Inherited: " + $0.formatted(.currency(code: "USD")) }
                         ?? "No inherited limit.")
        }
        if habit == .perMonth { parts.append("Your monthly limit still applies.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    @ViewBuilder private var kindsRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(draft.answers.documentKindShares.isEmpty && wizard.advancedTab == nil
                     ? "Unsure? Continue with a sample mix of pages." : SettingsAdvisor.mixSummary(draft.answers))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.mix")
                Spacer()
                if measuring {
                    if measureTotal == 0 {
                        ProgressView().controlSize(.small)
                        Text("Finding pages…").font(.caption)
                    } else {
                        ProgressView(value: Double(measuredCount), total: Double(measureTotal)).frame(width: 80)
                        Text("\(measuredCount) of \(measureTotal)").font(.caption).monospacedDigit()
                    }
                    Button("Stop", action: stopMeasurement)
                        .controlSize(.small)
                        .accessibilityIdentifier("ap.advisor.stopMeasurement")
                } else {
                    if stoppingMeasurement {
                        ProgressView().controlSize(.small)
                        Text("Stopping…").font(.caption)
                            .accessibilityIdentifier("ap.advisor.stoppingMeasurement")
                    }
                    if isPostIntake && wizard.advancedTab == nil {
                        Button("Choose folder…") { chooseFiles() }
                            .controlSize(.small)
                            .disabled(stoppingMeasurement)
                    }
                    Button(measureButtonTitle) {
                        if isPostIntake { measure(files) } else { chooseFiles() }
                    }
                        .controlSize(.small)
                        .disabled(stoppingMeasurement || pickedFiles != nil || sampleSize == nil)
                        .help("Check a sample of pages on this Mac for document types.")
                        .accessibilityIdentifier("ap.advisor.measure")
                }
            }
            if wizard.step == .material, wizard.advancedTab == nil {
                HStack {
                    Picker("Sample size", selection: $sampleByPercent) {
                        Text("Fixed count").tag(false)
                        Text("Percentage").tag(true)
                    }
                    .pickerStyle(.segmented).fixedSize()
                    .accessibilityIdentifier("ap.advisor.sampleMode")
                    TextField(sampleByPercent ? "Percent of pages" : "Sample pages",
                              text: sampleByPercent ? $samplePercent : $samplePageCount)
                        .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 58)
                        .accessibilityIdentifier("ap.advisor.sampleSize")
                    Text(sampleByPercent ? "% of pages" : "pages")
                    if sampleSize == nil {
                        Text(sampleByPercent ? "Enter more than 0 and up to 100%." : "Enter a whole number greater than zero.")
                            .foregroundStyle(.red).font(.caption)
                    }
                }
                .disabled(busy)
                Text("Each image or PDF page counts as one page. Folders include their subfolders.")
                    .font(.caption).foregroundStyle(.primary)
            }
            if let measurementText {
                Text(measurementText).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var measureButtonTitle: String {
        if isPostIntake { return "Measure added files" }
        return "Measure files or folder…"
    }

    private var sampleSize: AdvisorWizard.SampleSize? {
        if wizard.advancedTab != nil { return .pages(KindMeasurement.sampleLimit) }
        if sampleByPercent {
            guard let percent = AdvisorWizard.subscriptionPercent(samplePercent), percent > 0 else { return nil }
            return .percent(percent)
        }
        return AdvisorWizard.pages(samplePageCount).map(AdvisorWizard.SampleSize.pages)
    }

    private var measurementText: String? {
        let a = draft.answers
        if let from = a.mixInheritedFrom { return wizard.advancedTab == nil ? nil : "Mix from \(from)" }
        guard let m = a.measurement else { return nil }
        return m.summary + (a.correctedMix ? " · Mix edited" : "")
    }

    @ViewBuilder private var sharesRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(CollectionInterviewAnswers.measuredKinds, id: \.self) { kind in
                percentRow(PageKindName.label(kind), id: kind, value: Binding(
                    get: { draft.answers.measuredShares[kind] ?? 0 },
                    set: { draft.answers.measuredShares[kind] = $0; draft.answers.correctedMix = true; draft.answers.touch(.mix) }))
            }
            ForEach(CollectionInterviewAnswers.unmeasuredKinds, id: \.self) { kind in
                percentRow(CollectionInterviewAnswers.unmeasuredLabel(kind), id: kind, note: "not measured", value: Binding(
                    get: { draft.answers.unmeasuredShares[kind] ?? 0 },
                    set: { draft.answers.unmeasuredShares[kind] = $0; draft.answers.touch(.mix) }))
            }
            Text("Estimate the share for types the app cannot detect.")
                .font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func percentRow(_ label: String, id: String, note: String? = nil, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(label)
            if let note { Text(note).font(.caption2).foregroundStyle(.primary) }
            Spacer()
            TextField(label, value: value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 60)
                .accessibilityIdentifier("ap.advisor.share.\(id)")
            Text("%")
        }
        .frame(maxWidth: 420)
    }

    @ViewBuilder private var moreRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Start from", selection: Binding(get: { draft.answers.startingPoint },
                                                        set: { if let p = $0 { draft.answers.fill(p) } })) {
                    Text("Choose…").tag(SettingsStartingPoint?.none)
                    ForEach(SettingsStartingPoint.allCases, id: \.self) { Text($0.name).tag(SettingsStartingPoint?.some($0)) }
                }
                .fixedSize()
                .help("Fill in editable batch limits.")
            }
            if draft.answers.filled.contains(SettingsKey.batchCeilingUSD.rawValue),
               let note = CollectionInterviewAnswers.moneyNote(point: draft.answers.startingPoint, habit: habit) {
                Text(note).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
            periodAndLanguages
            Text("What matters most").font(.callout.weight(.semibold)).padding(.top, 4)
            ForEach(Array(draft.answers.order.enumerated()), id: \.element) { i, p in
                HStack {
                    Text("\(i + 1).").monospacedDigit()
                    Text(CollectionInterviewAnswers.priorityLabel(p))
                    Spacer()
                    TextField("weight", value: Binding(get: { draft.answers.weights[p] ?? 0 },
                                                       set: { draft.answers.weights[p] = max(0, $0); draft.answers.touch(.priorities) }),
                              format: .number.precision(.fractionLength(0)))
                        .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 50)
                        .accessibilityIdentifier("ap.advisor.weight.\(p.rawValue)")
                    Button { draft.answers.move(p, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(i == 0)
                        .accessibilityLabel("Move \(CollectionInterviewAnswers.priorityLabel(p)) up")
                    Button { draft.answers.move(p, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(i == draft.answers.order.count - 1)
                        .accessibilityLabel("Move \(CollectionInterviewAnswers.priorityLabel(p)) down")
                }
                .frame(maxWidth: 480)
            }
            Text("Set a weight for each priority. Set Names to 0 to skip finding names.")
                .font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            Stepper(value: bind(\.checkingMinutes, .checkingMinutes), in: 0...600, step: 5) {
                Text("Document-break checking: \(Int(draft.answers.checkingMinutes)) min")
            }
            .help("Time you can spend checking uncertain document breaks.")
        }
    }

    @ViewBuilder private var periodAndLanguages: some View {
        HStack(spacing: 4) {
            Text("Approximate years")
            TextField("from", text: year($fromInput, \.periodFrom))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 70)
                .accessibilityLabel("Start year")
            Text("to")
            TextField("to", text: year($toInput, \.periodTo))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 70)
                .accessibilityLabel("End year")
        }
        WritingPicker(catalog: .language, answers: $draft.answers, prefix: "ap.advisor")
            .frame(maxWidth: 420)
    }

    private var writingRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Text runs in vertical columns", isOn: bind(\.verticalText, .verticalText))
                .help("Choose this when you read down each column before moving to the next.")
                .accessibilityIdentifier("ap.advisor.verticalText")
            Toggle("I need to keep the original spelling", isOn: bind(\.diplomaticSpelling, .diplomaticSpelling))
                .help("Turn on if the transcription must keep the original spelling.")
                .accessibilityIdentifier("ap.advisor.diplomaticSpelling")
            AdvisorScriptChoices(answers: $draft.answers)
        }
    }

    // MARK: Choosing, saving and applying

    /// A stage row's or a range mark's choice: a route, or the app's pick again (nil).
    private func choose(_ stage: String, _ routeID: String?) {
        draft.choices[stage] = routeID.map(SettingsAdvisor.Choice.route) ?? .appPick
    }

    private func finish(skipFeatures: Bool, estimate: SetupReader.Suggestion?, download: LocalAIDownload?) {
        let local = estimate?.local
        if localOnly && (reader.choice == .cloudAPI || reader.choice == .subscription) {
            problem = "Keep pages on this Mac is on. Go back and choose a reader that runs here."
            return
        }
        if reader.choice == .subscription && (reader.unsupportedSubscription || estimate == nil) {
            problem = "Go back and choose a supported subscription or a different reader."
            return
        }
        if reader.choice == .higherAccuracyMac && localAI.storage.switching {
            problem = "Wait for the model folder to finish changing, then try again."
            return
        }
        if reader.choice == .higherAccuracyMac && (local == nil || LocalAIStorageStatus.shared.issue != nil) {
            problem = LocalAIStorageStatus.shared.issue ?? "Go back and allow space for a local reader or choose another mode."
            return
        }
        if (skipFeatures ? SetupFeatures(savedIn: .standard) : features).needsModel && (reader.choice == .fastFree ||
            (reader.choice == nil && useAppleVision && !UserDefaults.standard.bool(forKey: DefaultsKeys.visionUseLLMJudgment))) {
            problem = "Dates, Tags and naming need an AI model. Turn them off to use Apple Vision, or go back to choose local AI, a subscription or an API reader."
            return
        }
        func save() -> String? {
            let out = SettingsAdvisor.save(draft, to: target, store: store, doc: doc, choices: true)
            doc = out.doc
            guard out.ok else { return out.problem ?? "Setup could not be saved." }
            var appliedReader = reader
            if let estimate { appliedReader.suggestedModelID = estimate.modelID }
            appliedReader.apply(local: local, features: skipFeatures ? nil : features)
            if let estimate, let assignment = estimate.assignment {
                UserDefaults.standard.set(assignment.stored, forKey: DefaultsKeys.wizardReadingAssignment)
                if !estimate.readers.isEmpty {
                    UserDefaults.standard.set(true, forKey: DefaultsKeys.ocrPageKindRouting)
                    UserDefaults.standard.set(false, forKey: DefaultsKeys.batchMode)
                }
            }
            if reader.choice == .higherAccuracyMac {
                UserDefaults.standard.set(weightBudget, forKey: DefaultsKeys.localAIWeightBudget)
                UserDefaults.standard.set(modelOmissions, forKey: DefaultsKeys.localAIOmissions)
            }
            return nil
        }
        if let download {
            problem = download.confirm(budgetGB: weightBudget, enabled: modelCapabilities, save: save)
        } else {
            problem = save()
        }
        if problem == nil { onDone(.applied) }
    }

    private func saveAnswers() {
        let out = SettingsAdvisor.save(draft, to: target, store: store, doc: doc, choices: false)
        doc = out.doc
        if out.ok { onDone(.savedAnswers) } else { problem = out.problem }
    }

    private func apply(_ m: SettingsSheetModel) {
        let changes = SettingsAdvisor.runChanges(m)
        let out = SettingsAdvisor.save(draft, to: target, store: store, doc: doc, choices: true)
        doc = out.doc
        guard out.ok else { problem = out.problem; return }
        saved = true
        var plan: String?
        for change in changes {
            if case .readingByPlan(let model) = change { plan = model } else { SettingsAdvisor.applyRun(change) }
        }
        guard let plan else { onDone(.applied); return }
        // The plan is switched on only once Claude Code's subscription sign-in is confirmed.
        applying = true
        let binary = claudeBinary
        planTask = Task {
            let billing = await claudeUsage.refresh(binary: binary, force: true)
            applying = false
            guard !Task.isCancelled else { return }
            guard binary == claudeBinary, billing == .subscription else {
                problem = "Your answers and choices are saved, but Claude Code's subscription sign-in could not be confirmed, so the reader is unchanged. Check its sign-in in Settings › Subscriptions."
                return
            }
            SettingsAdvisor.applyRun(.readingByPlan(model: plan))
            onDone(.applied)
        }
    }

    // MARK: Measuring

    private func stopMeasurement() {
        guard let measureTask else { return }
        stoppingMeasurement = true
        measureTask.cancel()
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .pdf, .folder]
        panel.prompt = "Measure"
        panel.message = "Choose photos, PDFs or a folder of files to measure."
        guard panel.runModal() == .OK else { return }
        pickedFiles = panel.urls
    }

    private func measure(_ urls: [URL], expandFolders: Bool = false) {
        // Let an in-flight classifier drain before allowing another measurement.
        guard measureTask == nil, let sampleSize else { return }
        problem = nil
        measuredCount = 0
        measureTotal = 0
        measureTask = Task {
            defer {
                measureTask = nil
                stoppingMeasurement = false
            }
            let sampling = Task.detached(priority: .utility) {
                KindMeasurement.scan(expandFolders ? KindMeasurement.inputFiles(in: urls) : urls, sampleSize: sampleSize)
            }
            let scan = await withTaskCancellationHandler {
                await sampling.value
            } onCancel: {
                sampling.cancel()
            }
            guard !Task.isCancelled else { return }
            let sample = scan.sample
            guard !sample.isEmpty else {
                problem = "No readable PDF pages or supported photos (JPEG, PNG, HEIC or TIFF) were found."
                return
            }
            draft.pages = scan.total
            measuredPDFShare = Double(scan.pdfPages) / Double(max(1, scan.total))
            pageInput = nil
            countSummary = "\(scan.images) images · \(scan.pdfPages) PDF pages"
                + (scan.skippedPDFs > 0 ? " · \(scan.skippedPDFs) unreadable PDFs skipped" : "")
            measureTotal = sample.count
            var outcomes: [PageKindClassifier.Outcome] = []
            for page in sample {
                if Task.isCancelled { return }
                let outcome = await Task.detached(priority: .utility) { await page.classify() }.value
                if Task.isCancelled { return }
                outcomes.append(outcome)
                measuredCount = outcomes.count
            }
            let m = KindMeasurement.tally(outcomes)
            if m.counts.isEmpty {
                let reason: String
                if m.unreadable == m.sample {
                    reason = "The app could not open any of the sampled pages."
                } else if #available(macOS 26, *) {
                    reason = "The app could not tell the kind of document on any of the pages it opened."
                } else {
                    reason = "Measuring kinds of document requires macOS 26 or later."
                }
                problem = "\(reason)\n\(m.summary)"
            } else {
                draft.answers.take(m)
            }
        }
    }
}

/// The Advisor's page for one tab, from a model alone, so the self-test renders exactly what the sheet draws: this
/// batch's totals and the four stage rows, or the Range charts.
struct SettingsAdvisorPage: View {
    let model: SettingsSheetModel
    let tab: SettingsAdvisorSheet.Tab
    var choose: (String, String?) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch tab {
            case .batch: EmptyView()
            case .advisor: advisor
            case .range: SettingsRangeTab(model: model, choose: choose)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var advisor: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(model.totals) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.label).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Text(t.value).font(.title3.weight(.semibold))
                    if let d = t.detail {
                        Text(d).font(.caption2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ap.advisor.totals")
        if !model.toRelax.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("To do better").font(.caption.weight(.semibold))
                ForEach(model.toRelax, id: \.self) { Text("• \($0)").font(.caption).fixedSize(horizontal: false, vertical: true) }
            }
        }
        ForEach(model.cards) { card in
            AdvisorStageRow(card: card, choose: { choose(card.id, $0) })
        }
    }
}

/// One stage's row: the pick with its measured figure, cost and time, the next step up, and a way to choose another.
struct AdvisorStageRow: View {
    let card: SettingsSheetModel.Card
    var choose: (String?) -> Void
    /// The Advanced route rows are listed while Settings › Advanced offers them, and the row's own choice always.
    @AppStorage(DefaultsKeys.offerExperimentalRoutes) private var offerExperimental = false
    private var tier: RouteTier { offerExperimental ? .advanced : .standard }
    private func showsInSummary(_ part: SettingsSheetModel.PartRow) -> Bool {
        part.id == card.parts.first?.id || part.warning || part.id == "checking"
    }

    var body: some View {
        SheetBox {
            HStack(alignment: .firstTextBaseline) {
                Text(card.title).font(.headline)
                Spacer()
                Text(card.weight).font(.caption)
            }
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(card.routeName).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    chip(card.family)
                    if card.isCustom { chip("Your choice") }
                }
                ForEach(card.parts.filter(showsInSummary), content: partFigure)
                Text("Cost \(card.cost) · Time \(card.time) · \(card.weeklyUse) · Memory \(card.memory)").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                if let trainingCost = card.trainingCost {
                    Label { Text(trainingCost).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "lock.shield").foregroundStyle(.orange)
                    }
                    .font(.caption)
                }
                Text(nextStep).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.next.\(card.id)")
                if let now = card.runsNow {
                    Text(now).font(.caption).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.advisor.now.\(card.id)")
                }
                HStack {
                    Menu("Choose another…") {
                        ForEach(card.options.filter { $0.tier <= tier || $0.id == card.routeID }) { o in
                            Button(o.blocked.map { "\(o.name) (\($0))" } ?? o.name) { choose(o.id) }
                                .disabled(o.blocked != nil || o.id == card.routeID)
                        }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("ap.advisor.override.\(card.id)")
                    if card.isCustom || card.hasOverride {
                        Button("Use recommendation") { choose(nil) }
                            .help("Apply clears any saved override for this step, including an inherited one.")
                            .accessibilityIdentifier("ap.advisor.reset.\(card.id)")
                    }
                    Spacer()
                }
                SheetDisclosure("Details and benchmarks", identifier: "ap.advisor.details.\(card.id)") { details }
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("ap.advisor.stage.\(card.id)")
    }

    /// "Next step up: X would give +2.1 points: raise the ceiling by $1.20."
    private var nextStep: String {
        guard let b = card.better.first else { return "Next step up: nothing measured does better here." }
        return "Next step up: \(b.name) would give \(b.gain): \(b.reason)."
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.why).fixedSize(horizontal: false, vertical: true)
            ForEach(card.parts.filter { !showsInSummary($0) }, content: partFigure)
            ForEach(card.labels, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            Link("How this was measured", destination: handbook.url)
                .font(.caption)
                .accessibilityIdentifier("ap.advisor.handbook.\(card.id)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func partFigure(_ part: SettingsSheetModel.PartRow) -> some View {
        let route = part.routeName.flatMap { $0 == card.routeName ? nil : $0 }
        let figure = "\(part.label): \(part.figure)" + (route.map { " · \($0)" } ?? "")
        if part.warning {
            Label { Text(figure).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } else {
            Text(figure).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The Settings Handbook section that writes out how this stage's figures were measured.
    private var handbook: Handbook.Section {
        switch card.id {
        case "reading": return .reading
        case "segmentation": return .documentBreaks
        case "dating", "entities": return .datesAndNames
        default: return .handbook
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}

/// A button that opens the Advisor for Process Files' output folder (the collection), scaled to `pages`.
struct SettingsAdvisorButton: View {
    let title: String
    let pages: Int
    @State private var showing = false

    /// The folder Process Files writes into, resolved as it resolves it.
    static func outputFolder() -> URL? {
        #if DEBUG
        if let folder = ProcessorUITestConfiguration.outputDirectory { return folder }
        #endif
        return ModelSelectionStore.savedOutputDirectory()
    }

    var body: some View {
        Button(title) { showing = true }
            .sheet(isPresented: $showing) {
                SettingsAdvisorSheet(target: Self.outputFolder().map(SettingsAdvisor.Target.collection) ?? .general,
                                     pages: max(1, pages)) { _ in showing = false }
            }
    }
}
