import ProcessorCore
import SwiftUI

/// A wizard choice and the measured estimates used to compare and provision it.
struct SetupReader {
    var choice: QuickStartChoice?
    var tool = LocalAgentTool(rawValue: UserDefaults.standard.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
    var unsupportedSubscription = false
    var provider = LLMProvider.gemini

    var suggestedModelID: String?
    var selectedPlanID: String?

    static func unknownFigures(for mode: QuickStartChoice) -> String {
        switch mode {
        case .subscription: "Time and weekly use unknown"
        case .cloudAPI: "Time and cost unknown"
        case .fastFree, .higherAccuracyMac: "Time unknown"
        }
    }

    /// Warning shown before Finish saves a reader that exceeds the user's stated limits (S-317).
    static func overLimitConfirmationMessage(for estimate: Suggestion?) -> String? {
        guard let estimate, !estimate.withinLimits else { return nil }
        return "“\(estimate.name)” is outside your limits (\(estimate.figures)). Save this setup anyway, or cancel to adjust your limits or reader."
    }

    /// Persist the Limits-step local model space answer regardless of which reader is finished (S-330).
    static func saveLocalModelBudget(_ budgetGB: Double, omissions: String? = nil, defaults d: UserDefaults = .standard) {
        d.set(budgetGB, forKey: DefaultsKeys.localAIWeightBudget)
        if let omissions {
            d.set(omissions, forKey: DefaultsKeys.localAIOmissions)
        }
    }

    /// Coherent Review-step recommendations: only a within-limits plan is automatic (S-317),
    /// and each reader-mode card derives from the selected or frontier plan so figures never disagree (S-315).
    struct ReviewState {
        var automatic: Suggestion?
        var cards: [QuickStartChoice: Suggestion] = [:]
        var selected: Suggestion?
        var frontier: [Suggestion] = []
        var mode: QuickStartChoice? { automatic?.mode }

        static func resolve(
            options: [Suggestion],
            reader: SetupReader,
            step: AdvisorWizard.Step,
            suggest: (_ mode: QuickStartChoice?, _ tool: LocalAgentTool?, _ provider: LLMProvider?, _ selectedPlanID: String?) -> Suggestion?
        ) -> ReviewState {
            let frontier = options.filter(\.withinLimits)
            let automatic = frontier.first
            var result = ReviewState(automatic: automatic, frontier: step == .review ? frontier : [])
            if let mode = reader.choice, step.rawValue >= AdvisorWizard.Step.review.rawValue {
                if mode == .subscription && step.rawValue >= AdvisorWizard.Step.connection.rawValue {
                    if !reader.unsupportedSubscription { result.selected = suggest(mode, reader.tool, nil, nil) }
                } else {
                    result.selected = suggest(mode, nil, mode == .cloudAPI ? reader.provider : nil, reader.selectedPlanID)
                }
            } else {
                result.selected = automatic
            }
            if step == .review {
                for mode in QuickStartChoice.allCases {
                    if let selected = result.selected, selected.mode == mode {
                        result.cards[mode] = selected
                    } else if let frontierMatch = frontier.first(where: { $0.mode == mode }) {
                        result.cards[mode] = frontierMatch
                    } else {
                        result.cards[mode] = suggest(mode, nil, nil, nil)
                    }
                }
            }
            return result
        }
    }

    struct Suggestion {
        let mode: QuickStartChoice
        let candidate: SettingsSolver.Cand
        let pages: Int
        var local: ManagedOCRModel?
        var provider: LLMProvider?
        var modelID: String?
        let withinLimits: Bool
        let weeklyPercent: Double?
        var subscriptionName: String?
        var roughWeeklyUse = false
        var planID: String { plan?.id ?? candidate.id }
        var plan: SettingsSolver.ReadingPlan?
        var readers: [PageKindName: String] = [:]

        var assignment: PageKindRouting.Assignment? {
            let fallback: PageKindRouting.Candidate
            if let local { fallback = .init(provider: .appleVision, modelID: local.rawValue, route: .managedGateway) }
            else if mode == .fastFree { fallback = .init(provider: .appleVision, modelID: LLMModel.appleVisionModels[0].id) }
            else if let provider, let modelID { fallback = .init(provider: provider, modelID: modelID) }
            else { return nil }
            return .init(defaultReader: fallback, readers: readers)
        }

        var kindSummary: String? {
            guard let plan, !readers.isEmpty else { return nil }
            let labels: [PageKindName: String] = [.typewritten: "Typewritten", .printed: "Printed", .handwritten: "Handwritten"]
            let assignments = SettingsSolver.routedKinds.compactMap { kind -> String? in
                guard let route = plan.byKind[kind]?.route, let label = labels[kind] else { return nil }
                return "\(label) — \(route.name)"
            }
            return (assignments + ["Uncertain, unclassified or PDF pages — " + name]).joined(separator: " · ")
        }

        var name: String {
            if let subscriptionName { return subscriptionName }
            if let local { return local.pick.displayName }
            return provider?.models.first { $0.id == modelID }?.displayName ?? candidate.route.name
        }

        var figures: String {
            let pace = candidate.hours * 3600 / Double(max(1, pages))
            let seconds = pace.formatted(.number.precision(.fractionLength(pace < 10 ? 1 : 0)))
            let duration = SettingsSheetWords.hours(candidate.hours)
            let time = candidate.hours < 1.0 / 60 ? "Under a minute" : "About " + duration
            // An uncalibrated weekly share rests on SubscriptionTier's assumed page allowances, which have no provider source.
            return "\(time) (\(seconds) s/page) · \(SettingsSolver.money(candidate.usd)) · "
                + (roughWeeklyUse && weeklyPercent != nil
                    ? "roughly " + SettingsSheetWords.weeklyFigure(weeklyPercent) + " (assumed allowance)"
                    : SettingsSheetWords.weeklyFigure(weeklyPercent))
        }
    }

    private static func subscriptionRoute(_ tool: LocalAgentTool, profile: WritingProfile,
                                          answers: SettingsAnswers) -> (route: String, model: String) {
        switch tool {
        case .claude: return ("claude-sonnet5.5", "claude-sonnet-5-5")
        case .codex: return ("gpt-6.2-astra-chatgpt", "gpt-6.2-astra")
        // Routes measured through `agy` with the app's request (`helium-app-request-96.md`, `hydrogen-app-request-96.md`).
        // The model is saved as the CLI's `--model` (`agy models` id): Hebrew, tabular handwriting, and hard low-resource
        // non-Latin scripts route to `gemini-4-hydrogen-low`; otherwise default to `gemini-helium-low`.
        case .gemini:
            let pick = profile.geminiSubscriptionRoute(mix: answers.mix, strata: answers.strata)
            return (pick.routeID, pick.modelID)
        }
    }

    private static func readingScore(_ route: SettingsRouteTable.Route, answers: SettingsAnswers) -> Double? {
        guard let overall = route.strict("overall") ?? route.figure("overall") else { return nil }
        var scores = answers.mix.sorted(by: { $0.key < $1.key }).map { kind, share in
            (route.figure(kind == "handwritten" ? "hands16" : kind) ?? overall, share)
        }
        scores += answers.strata.sorted(by: { $0.key < $1.key }).map { stratum, share in
            (route.publicStrict(stratum) ?? overall, share)
        }
        let total = scores.reduce(0) { $0 + $1.1 }
        return total > 0 ? scores.reduce(0) { $0 + $1.0 * $1.1 } / total : overall
    }

    private static func subscriptionSuggestion(table: SettingsRouteTable, resources inputResources: SettingsResources,
                                               answers input: SettingsAnswers, profile: WritingProfile,
                                               state: SettingsSolver.SolveState,
                                               tool: LocalAgentTool?, timing: SetupProcessEstimate) -> Suggestion? {
        let tier = input.subscriptionTier ?? .low
        var answers = input
        // Price the hypothetical subscription even when the limit excludes it; the caller shows the overrun.
        answers.weeklyPlanLimit = nil
        answers.subscriptionTier = tier
        answers.allowsSetupPreview = true
        let pages = Double(answers.pages)
        let tools = tool.map { [$0] } ?? LocalAgentSpec.onboardable.map(\.tool)
        let estimates = tools.compactMap { tool -> Suggestion? in
            let spec = subscriptionRoute(tool, profile: profile, answers: answers)
            guard let route = table.stage("reading")?.route(spec.route), !route.lowerScoring,
                  let seconds = route.secondsPerUnit, seconds > 0,
                  let score = readingScore(route, answers: answers) else { return nil }
            var resources = inputResources
            resources.keys = []
            resources.plans = Set(route.needs.plan)
            let solver = SettingsSolver(table: table, pairs: nil, resources: resources, answers: answers)
            var candidate = solver.cand(route, stage: "reading", value: score, units: pages)
            guard candidate.blockers.isEmpty, let weekly = solver.weeklyPercent(route, units: pages) else { return nil }
            candidate.hours = timing.hours(readerHours: candidate.hours, mode: .subscription,
                                           tool: tool, answers: answers, table: table, models: [])
            return Suggestion(mode: .subscription, candidate: candidate, pages: answers.pages, modelID: spec.model,
                              withinLimits: state.fits(candidate), weeklyPercent: weekly,
                              subscriptionName: tool.displayName, roughWeeklyUse: solver.calibratedWeeklyRate(route) == nil)
        }
        guard let first = estimates.first else { return nil }
        if tool != nil { return first }
        let count = Double(estimates.count)
        let weekly = pages * 100 / Double(tier.averageCapacity)
        let candidate = SettingsSolver.Cand(route: first.candidate.route,
            value: estimates.reduce(0) { $0 + $1.candidate.value } / count, usdPer1000: 0, usd: 0,
            hours: estimates.reduce(0) { $0 + $1.candidate.hours } / count, bucket: .net,
            blockers: [], weeklyPoints: weekly, comparisonID: "subscription-estimate")
        return Suggestion(mode: .subscription, candidate: candidate, pages: answers.pages, withinLimits: state.fits(candidate),
                          weeklyPercent: weekly, subscriptionName: "AI subscription (rough estimate)", roughWeeklyUse: true)
    }

    static func suggestion(table: SettingsRouteTable, resources: SettingsResources, answers input: SettingsAnswers,
                           profile: WritingProfile, available: Set<LocalAIPlan.Model>,
                           localOnly: Bool, mode requested: QuickStartChoice? = nil,
                           tool: LocalAgentTool? = nil, provider requestedProvider: LLMProvider? = nil,
                           timing: SetupProcessEstimate = .init(), defaultShare: Double = 0,
                           selectedPlanID: String? = nil) -> Suggestion? {
        let options = readingOptions(table: table, resources: resources, answers: input, profile: profile,
                                     available: available, localOnly: localOnly, mode: requested, tool: tool,
                                     provider: requestedProvider, timing: timing, defaultShare: defaultShare, selectedPlanID: selectedPlanID)
        return options.first { $0.planID == selectedPlanID } ?? options.first
    }

    /// Recommended point followed by the fastest, most accurate and least expensive distinct feasible points.
    static func readingOptions(table: SettingsRouteTable, resources: SettingsResources, answers input: SettingsAnswers,
                               profile: WritingProfile, available: Set<LocalAIPlan.Model>, localOnly: Bool,
                               mode requested: QuickStartChoice? = nil, tool: LocalAgentTool? = nil,
                               provider requestedProvider: LLMProvider? = nil, timing: SetupProcessEstimate,
                               defaultShare: Double, selectedPlanID: String? = nil) -> [Suggestion] {
        guard let routes = table.stage("reading")?.routes else { return [] }
        var answers = input
        answers.onlyRoutes = [:]
        answers.staysOnMac = localOnly
        answers.interactiveReadingPrices = true
        let state = SettingsSolver.SolveState(ceiling: answers.ceilingUSD ?? .infinity,
                                             hours: answers.hours, weeklyPlanLimit: input.weeklyPlanLimit ?? .infinity)
        if requested == .subscription {
            return subscriptionSuggestion(table: table, resources: resources, answers: answers, profile: profile,
                                          state: state, tool: tool, timing: timing).map { [$0] } ?? []
        }
        let previewPlan = answers.subscriptionTier != nil || answers.weeklyPlanLimit != nil || !resources.plans.isEmpty
        let proxy = requested == nil && previewPlan
            ? subscriptionSuggestion(table: table, resources: resources, answers: answers, profile: profile,
                                     state: state, tool: nil, timing: timing) : nil
        var resources = resources
        resources.plans.removeAll()
        if requested == .cloudAPI {
            guard !localOnly else { return [] }
            if let requestedProvider { resources.keys.insert(requestedProvider.rawValue.lowercased()) }
        }
        let solver = SettingsSolver(table: table, pairs: nil, resources: resources, answers: answers)
        let readers = Dictionary(uniqueKeysWithValues: available.compactMap { model -> (String, ManagedOCRModel)? in
            guard model.batchReader, let reader = model.reader else { return nil }
            return (reader.benchmarkRouteID, reader)
        })
        var prototypes: [Suggestion] = []
        for route in routes where route.offered && !route.lowerScoring && route.stages == nil {
            guard let seconds = route.secondsPerUnit, seconds > 0,
                  let score = readingScore(route, answers: answers) else { continue }
            let local = readers[route.id]
            let parts = route.appRoute(keys: resources.keys)?.split(separator: "|", maxSplits: 1).map(String.init) ?? []
            let provider = parts.count == 2 ? LLMProvider.allCases.first { $0.rawValue.lowercased() == parts[0] } : nil
            let direct = provider?.models.first { $0.id == parts.last }?.id
            let mode: QuickStartChoice
            if route.id == "apple-vision" { mode = .fastFree }
            else if local != nil { mode = .higherAccuracyMac }
            else if (route.family == .cloud || route.family == .plan),
                    direct != nil, solver.access(route).viaKey { mode = .cloudAPI }
            else { continue }
            if localOnly && mode != .higherAccuracyMac && mode != .fastFree { continue }
            if let requested, mode != requested,
               !(requested == .higherAccuracyMac && mode == .fastFree) { continue }
            if mode == .cloudAPI, let requestedProvider, provider != requestedProvider { continue }

            // If this material has no comparable script sample, keep the broad-coverage
            // reader in preference to a specialist when both occupy the same tier.
            if (profile.vertical || profile.nonLatin), answers.strata.isEmpty, local == .lightOnOCR3_4B,
               available.contains(.qwenVL) || available.contains(.qwen9) { continue }
            let candidate = solver.cand(route, stage: "reading", value: score, units: Double(answers.pages))
            guard candidate.blockers.isEmpty else { continue }
            prototypes.append(Suggestion(mode: mode, candidate: candidate, pages: answers.pages, local: local,
                                         provider: provider, modelID: direct, withinLimits: true, weeklyPercent: 0))
        }

        let byID = Dictionary(uniqueKeysWithValues: prototypes.map { ($0.candidate.id, $0) })
        let builtIn = prototypes.filter { $0.mode == .fastFree }
        let local = prototypes.filter { $0.mode == .higherAccuracyMac }
        let cloud = Dictionary(grouping: prototypes.filter { $0.mode == .cloudAPI }, by: \.provider)
        let groups = [builtIn, local] + cloud.values.sorted {
            ($0.first?.provider?.rawValue ?? "") < ($1.first?.provider?.rawValue ?? "")
        }
        var plans: [SettingsSolver.ReadingPlan] = []
        let routeByKind: Bool
        if #available(macOS 26, *) { routeByKind = answers.strata.isEmpty }
        else { routeByKind = false }
        for defaults in groups where !defaults.isEmpty {
            let mode = defaults[0].mode
            if let requested, mode != requested { continue }
            let options = mode == .higherAccuracyMac ? defaults + builtIn : defaults
            let readers = options.filter { option in
                guard let provider = option.provider, let modelID = option.modelID else { return true }
                return PageKindRouting.model(.init(provider: provider, modelID: modelID)) != nil
            }.map(\.candidate)
            plans += solver.readingPlans(readers: readers, defaults: defaults.map(\.candidate),
                                         defaultShare: defaultShare, routeByKind: routeByKind) { _, readHours, visionShare in
                timing.hours(readerHours: readHours, mode: mode, answers: answers, table: table,
                             models: available, visionShare: visionShare)
            }
        }
        if let proxy {
            let c = proxy.candidate
            plans.append(.init(fallback: c, byKind: [:], accuracy: c.value, hours: c.hours,
                               usd: c.usd, weeklyPoints: c.weeklyPoints))
        }
        func suggestion(_ plan: SettingsSolver.ReadingPlan) -> Suggestion? {
            if plan.fallback.id == proxy?.candidate.id { return proxy }
            guard let template = byID[plan.fallback.id] else { return nil }
            let base = template.candidate
            let candidate = SettingsSolver.Cand(route: base.route, value: plan.accuracy, usdPer1000: base.usdPer1000,
                usd: plan.usd, hours: plan.hours, bucket: base.bucket, blockers: [], weeklyPoints: plan.weeklyPoints)
            let readers = plan.byKind.compactMapValues { c -> String? in
                guard c.id != base.id, let reader = byID[c.id] else { return nil }
                if reader.mode == .fastFree { return LLMModel.appleVisionModels[0].id }
                return reader.local?.rawValue ?? reader.modelID
            }
            return Suggestion(mode: template.mode, candidate: candidate, pages: answers.pages, local: template.local,
                              provider: template.provider, modelID: template.modelID, withinLimits: plan.fits(state),
                              weeklyPercent: 0, plan: plan, readers: readers)
        }
        let frontier = SettingsSolver.readingFrontier(plans.filter { $0.fits(state) })
        let preferred = SettingsSolver.preferredReadingPlan(frontier, preference: input.preference)
        let balanced = SettingsSolver.preferredReadingPlan(frontier, preference: .lessTime)
        let cheapest = SettingsSolver.preferredReadingPlan(frontier, preference: .lowerCost)
        let fastest = frontier.min { ($0.hours, -$0.accuracy, $0.usd) < ($1.hours, -$1.accuracy, $1.usd) }
        if frontier.isEmpty {
            if let selectedPlanID, let selected = plans.first(where: { $0.id == selectedPlanID }),
               let estimate = suggestion(selected) { return [estimate] }
            let over = requested == .higherAccuracyMac && input.preference == .bestMeasured
                ? SettingsSolver.readingFrontier(plans).first
                : plans.min { ($0.usd, $0.hours, -$0.accuracy) < ($1.usd, $1.hours, -$1.accuracy) }
            return over.flatMap(suggestion).map { [$0] } ?? []
        }
        var displayed: Set<String> = []
        let selected = selectedPlanID.flatMap { id in plans.first { $0.id == id } }
        return [preferred, fastest, balanced, frontier.first, cheapest, selected].compactMap { point in
            guard let point, displayed.insert(point.id).inserted else { return nil }
            return suggestion(point)
        }
    }

    mutating func select(_ mode: QuickStartChoice, suggestion: Suggestion?, pinPlan: Bool = false) {
        choice = mode
        suggestedModelID = nil
        selectedPlanID = nil
        unsupportedSubscription = false
        guard suggestion?.mode == mode else { return }
        suggestedModelID = suggestion?.modelID
        if pinPlan { selectedPlanID = suggestion?.planID }
        if mode == .cloudAPI, let provider = suggestion?.provider { self.provider = provider }
    }

    @MainActor static func currentMode() -> QuickStartChoice? {
        switch ReaderChoice.current() {
        case .managed: return .higherAccuracyMac
        case .localAgent: return .subscription
        default: return nil
        }
    }

    /// Skipping Features keeps the saved toggles. An active grouping service still
    /// needs to follow the new reader, even with a separate Advanced estimate.
    @MainActor func apply(local: ManagedOCRModel?, features: SetupFeatures? = nil,
                          languages: [String] = [], languagesAnswered: Bool = false,
                          defaults d: UserDefaults = .standard) {
        let previous = SetupFeatures(savedIn: d)
        applyReader(local: local, defaults: d)
        SettingsAdvisor.applyReaderLanguages(languages, answered: languagesAnswered, defaults: d)
        features?.save(d)
        guard (features ?? previous).groupsDocuments,
              choice != nil || !previous.groupsDocuments,
              let mode = choice ?? Self.currentMode() else { return }
        let approach: SegmentationApproach
        switch mode {
        case .higherAccuracyMac:
            approach = ManagedSpecialist.segmenter.state == .installed ? .local : .manual
            d.removeObject(forKey: DefaultsKeys.localSegmenterPartner)
        case .subscription where tool == .codex && !d.bool(forKey: DefaultsKeys.overrideBreakConnection):
            approach = .openai
        case .subscription where tool == .claude:
            d.set(ClaudeRoute.plan.rawValue, forKey: DefaultsKeys.segmentationClaudeRoute)
            approach = .claude
        default: approach = .manual
        }
        d.set(approach.rawValue, forKey: DefaultsKeys.segmentationApproach)
    }

    @MainActor private func applyReader(local: ManagedOCRModel?, defaults d: UserDefaults) {
        switch choice {
        case .none: return
        case .higherAccuracyMac:
            if let local { ReaderChoice.managed(local).apply(d) }
        case .fastFree:
            ReaderChoice.appleVision.apply(d)
            d.set(false, forKey: DefaultsKeys.visionUseLLMJudgment)
            d.set(false, forKey: DefaultsKeys.ocrPostCorrection)
        case .subscription:
            LocalAgentConfig.selectTool(tool, in: d)
            if let suggestedModelID { d.set(suggestedModelID, forKey: DefaultsKeys.localAgentModel) }
            d.set(false, forKey: DefaultsKeys.batchMode)
            ReaderChoice.localAgent.apply(d)
        case .cloudAPI:
            ReaderChoice.direct(provider, suggestedModelID ?? ModelSelectionStore.shared.model(for: provider).id).apply(d)
        }
    }
}

struct SetupReaderChoices: View {
    @Binding var reader: SetupReader
    let recommended: QuickStartChoice?
    let estimates: [QuickStartChoice: SetupReader.Suggestion]
    let selectedEstimate: SetupReader.Suggestion?
    let configure: Bool
    let localOnly: Bool
    let weeklyPlanLimit: Double?
    @Binding var modelBudget: Double
    @Binding var modelOmissions: String
    let keys: [String]
    let refreshKeys: () -> Void
    var connectionEdited: () -> Void = {}
    let select: (QuickStartChoice) -> Void
    @State private var showKeyWizard = false
    @State private var showSubscription = false
    @State private var installedCLIs: Set<LocalAgentTool>?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if configure { connection }
            else {
                Text("Choose a reader mode").font(.headline).accessibilityAddTraits(.isHeader)
                if localOnly {
                    Text("Keep pages on this Mac is on. To use a subscription or API key, turn it off on the Limits page.")
                        .font(.callout).accessibilityIdentifier("ap.quickStart.privacy")
                }
                card(.fastFree, "Apple Vision")
                card(.higherAccuracyMac, "Local AI on this Mac")
                card(.subscription, "AI subscriptions")
                card(.cloudAPI, "API keys")
            }
        }
        .sheet(isPresented: $showKeyWizard) {
            ProviderKeyWizard { showKeyWizard = false; refreshKeys() }
        }
        .sheet(isPresented: $showSubscription, onDismiss: {
            Task { await detectInstalledCLIs() }
        }) {
            LocalAgentWizard(specs: LocalAgentSpec.onboardable.filter { $0.tool == reader.tool }) {
                showSubscription = false
                refreshKeys()
            }
        }
    }

    @ViewBuilder private var connection: some View {
        switch reader.choice {
        case .higherAccuracyMac:
            if selectedEstimate?.local == nil {
                Text("Include page reading and allow enough space for a reader, or go back and choose another connection.")
                    .accessibilityIdentifier("ap.quickStart.localReader")
            }
            LocalAIPlanner(inWizard: true, budget: $modelBudget, omissions: $modelOmissions)
        case .subscription:
            Picker("Subscription", selection: Binding<LocalAgentTool?>(get: {
                reader.unsupportedSubscription ? nil : reader.tool
            }, set: {
                reader.unsupportedSubscription = $0 == nil
                if let tool = $0 { reader.tool = tool }
                reader.suggestedModelID = nil
                connectionEdited()
            })) {
                ForEach(LocalAgentSpec.onboardable) { spec in
                    Text(spec.tool == .codex ? "ChatGPT (Codex CLI)" : spec.displayName).tag(Optional(spec.tool))
                }
                Text("Other subscription").tag(nil as LocalAgentTool?)
            }
            .accessibilityIdentifier("ap.quickStart.subscription")
            if reader.unsupportedSubscription {
                Text("Archive Processor can use subscriptions through Claude Code, Codex CLI or Antigravity CLI. Choose one of those or go back and choose another reader.")
                    .font(.callout)
                    .accessibilityIdentifier("ap.quickStart.unsupportedSubscription")
            } else {
                Text(subscriptionInstallation)
                    .font(.callout)
                    .accessibilityIdentifier("ap.quickStart.subscriptionInstallation")
                    .task { await detectInstalledCLIs() }
                if selectedEstimate == nil {
                    Text("This subscription has no estimate that matches your settings. Choose another subscription or go back to change the reader.")
                        .font(.callout)
                }
                Text("Check your sign-in before processing. A tool signed in with an API key can charge per page.")
                if weeklyPlanLimit != nil {
                    Text("The weekly budget guides recommendations. Check available usage before running the batch.")
                        .font(.callout)
                }
                if reader.tool == .gemini {
                    Text(LocalAgentSpec.geminiModelGuidance)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.quickStart.geminiModelGuidance")
                }
                Button("Set up \(reader.tool.displayName)…") { showSubscription = true }
                    .accessibilityIdentifier("ap.quickStart.subscriptionSetup")
            }
        case .cloudAPI:
            Picker("Provider", selection: Binding(get: { reader.provider }, set: {
                reader.provider = $0
                reader.suggestedModelID = nil
                connectionEdited()
            })) {
                ForEach(LLMProvider.allCases.filter { $0 != .appleVision }, id: \.self) { provider in
                    Text(provider.rawValue).tag(provider)
                }
            }
            Text(keys.isEmpty ? "No saved keys" : "Saved keys · " + keys.map(MacInventory.keyLabel).joined(separator: ", "))
            Button("Set up API keys…") { showKeyWizard = true }.accessibilityIdentifier("ap.quickStart.addKey")
        case .fastFree:
            Text("The built-in reader is ready to use.")
        case nil: EmptyView()
        }
    }

    private var subscriptionInstallation: String {
        guard let installedCLIs else { return "Looking for installed subscription tools…" }
        let tool = reader.tool
        return installedCLIs.contains(tool) ? "\(tool.displayName) is installed." : "\(tool.displayName) was not found."
    }

    private func detectInstalledCLIs() async {
        let scan = await LocalAgentDiscovery.shared.scan(refresh: true)
        guard !Task.isCancelled else { return }
        var installed = scan.installed
        let defaults = UserDefaults.standard
        if let tool = LocalAgentTool(rawValue: defaults.string(forKey: DefaultsKeys.localAgentTool) ?? ""),
           scan.binary(for: tool, override: defaults.string(forKey: DefaultsKeys.localAgentBinaryPath) ?? "") != nil {
            installed.insert(tool)
        }
        installedCLIs = installed
    }

    private func card(_ mode: QuickStartChoice, _ name: String) -> some View {
        let blocked = localOnly && (mode == .subscription || mode == .cloudAPI)
        let estimate = estimates[mode]
        let status: String?
        if blocked {
            status = "Pages stay on this Mac"
        } else if let estimate {
            status = estimate.withinLimits ? nil : "Outside your limits"
        } else {
            status = "No matching estimate"
        }
        let suggested = mode == recommended && status == nil
        let chosen = mode == (reader.choice ?? recommended)
        let figures = blocked ? nil : estimate?.figures ?? SetupReader.unknownFigures(for: mode)
        let detail = [status, figures].compactMap { $0 }.joined(separator: " · ")
        return Button {
            select(mode)
        } label: {
            HStack {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.accentColor)
                    .opacity(status == nil ? 1 : 0.60)
                Text(name).font(.headline)
                    .foregroundStyle(status == nil ? Color.primary : Color.secondary)
                Spacer()
                if suggested { Text("Recommended").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                Text(detail).font(.callout).monospacedDigit()
                    .foregroundStyle(status == nil ? Color.secondary : Color.primary)
            }
            .padding(12)
            .background(suggested ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(status == nil ? 0.06 : 0.03),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? Color.accentColor : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityLabel(name + (suggested ? ", Recommended" : "") + ", " + detail)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("ap.quickStart.choice." + mode.rawValue)
    }
}
