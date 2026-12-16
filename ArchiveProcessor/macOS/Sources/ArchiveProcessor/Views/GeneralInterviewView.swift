import ProcessorCore
import SwiftUI

/// A wizard choice and the measured estimates used to compare and provision it.
struct SetupReader {
    var choice: QuickStartChoice?
    var tool = LocalAgentTool(rawValue: UserDefaults.standard.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
    var unsupportedSubscription = false
    var provider = LLMProvider.gemini

    var suggestedModelID: String?

    static func unknownFigures(for mode: QuickStartChoice) -> String {
        switch mode {
        case .subscription: "Time unknown · $0 on subscription · Weekly use unknown"
        case .cloudAPI: "Time and cost unknown · 0% weekly"
        case .fastFree, .higherAccuracyMac: "Time unknown · $0 · 0% weekly"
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
            return "\(time) (\(seconds) s/page) · \(SettingsSolver.money(candidate.usd)) · "
                + (roughWeeklyUse ? "roughly " : "") + SettingsSheetWords.weeklyFigure(weeklyPercent)
        }
    }

    private static func subscriptionRoute(_ tool: LocalAgentTool) -> (route: String, model: String) {
        switch tool {
        case .claude: ("claude-sonnet5.5", "claude-sonnet-5-5")
        case .codex: ("gpt-6.2-astra-chatgpt", "gpt-6.2-astra")
        case .gemini: ("gemini3.5-flash", "gemini-3.5-flash")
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
                                               answers input: SettingsAnswers, state: SettingsSolver.SolveState,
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
            let spec = subscriptionRoute(tool)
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
                           timing: SetupProcessEstimate = .init()) -> Suggestion? {
        guard let routes = table.stage("reading")?.routes else { return nil }
        var answers = input
        answers.onlyRoutes = [:]
        answers.staysOnMac = localOnly
        answers.interactiveReadingPrices = true
        let state = SettingsSolver.SolveState(ceiling: answers.ceilingUSD ?? .infinity,
                                             hours: answers.hours, weeklyPlanLimit: input.weeklyPlanLimit ?? .infinity)
        if requested == .subscription {
            return subscriptionSuggestion(table: table, resources: resources, answers: answers, state: state,
                                          tool: tool, timing: timing)
        }
        let previewPlan = answers.subscriptionTier != nil || answers.weeklyPlanLimit != nil || !resources.plans.isEmpty
        let proxy = requested == nil && previewPlan
            ? subscriptionSuggestion(table: table, resources: resources, answers: answers, state: state,
                                     tool: nil, timing: timing) : nil
        var resources = resources
        resources.plans.removeAll()
        if requested == .cloudAPI {
            guard !localOnly else { return nil }
            if let requestedProvider { resources.keys.insert(requestedProvider.rawValue.lowercased()) }
        }
        let solver = SettingsSolver(table: table, pairs: nil, resources: resources, answers: answers)
        let readers = Dictionary(uniqueKeysWithValues: available.compactMap { model -> (String, ManagedOCRModel)? in
            guard model.batchReader, let reader = model.reader else { return nil }
            return (reader.benchmarkRouteID, reader)
        })
        var suggestions = proxy.map { [$0] } ?? []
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
            if let requested, mode != requested { continue }
            if mode == .cloudAPI, let requestedProvider, provider != requestedProvider { continue }

            // If this material has no comparable script sample, keep the broad-coverage
            // reader in preference to a specialist when both occupy the same tier.
            if (profile.vertical || profile.nonLatin), answers.strata.isEmpty, local == .lightOnOCR3_4B,
               available.contains(.qwenVL) || available.contains(.qwen9) { continue }
            var candidate = solver.cand(route, stage: "reading", value: score, units: Double(answers.pages))
            candidate.hours = timing.hours(readerHours: candidate.hours, mode: mode, answers: answers,
                                           table: table, models: available)
            suggestions.append(Suggestion(mode: mode, candidate: candidate, pages: answers.pages, local: local,
                                          provider: provider, modelID: direct,
                                          withinLimits: state.fits(candidate), weeklyPercent: 0))
        }
        let candidates = suggestions.filter { $0.withinLimits && (requested != nil || $0.mode != .fastFree) }
        let best = solver.choose(candidates.map(\.candidate), state,
                                 tie: { abs($0.value - $1.value) < SettingsSolver.readingFloor },
                                 prefer: { a, b in
            if input.preference == .bestMeasured, a.value != b.value { return a.value > b.value }
            return solver.defaultPrefer(a, b)
        })
        if let best { return candidates.first { $0.candidate.id == best.pick.id } }
        // When the requested choice exceeds a limit, keep its estimate visible with the overrun.
        // For the automatic choice the built-in reader is the fallback when no model fits.
        let usable = suggestions.filter { $0.candidate.blockers.isEmpty && (requested != nil || $0.mode == .fastFree) }
        if requested == .higherAccuracyMac, input.preference == .bestMeasured {
            return usable.max { ($0.candidate.value, -$0.candidate.hours) < ($1.candidate.value, -$1.candidate.hours) }
        }
        return usable.min { ($0.candidate.usd, $0.candidate.hours) < ($1.candidate.usd, $1.candidate.hours) }
    }

    mutating func select(_ mode: QuickStartChoice, suggestion: Suggestion?) {
        choice = mode
        suggestedModelID = nil
        unsupportedSubscription = false
        guard suggestion?.mode == mode else { return }
        suggestedModelID = suggestion?.modelID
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
                          defaults d: UserDefaults = .standard) {
        let previous = SetupFeatures(savedIn: d)
        applyReader(local: local, defaults: d)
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
            if (d.string(forKey: DefaultsKeys.localAgentTool) ?? LocalAgentTool.claude.rawValue) != tool.rawValue {
                d.removeObject(forKey: DefaultsKeys.localAgentBinaryPath)
                d.removeObject(forKey: DefaultsKeys.localAgentModel)
            }
            d.set(tool.rawValue, forKey: DefaultsKeys.localAgentTool)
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
                Text("Archive Processor can use subscriptions through Claude Code, Codex CLI or Gemini CLI. Choose one of those or go back and choose another reader.")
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
        let suggested = mode == recommended
        let chosen = mode == (reader.choice ?? recommended)
        let blocked = localOnly && (mode == .subscription || mode == .cloudAPI)
        let detail = blocked ? "Pages stay on this Mac" : estimates[mode]?.figures ?? SetupReader.unknownFigures(for: mode)
        return Button {
            select(mode)
        } label: {
            HStack {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.accentColor)
                Text(name).font(.headline)
                Spacer()
                if suggested { Text("Recommended").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                Text(detail).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(12)
            .background(suggested ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06),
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
