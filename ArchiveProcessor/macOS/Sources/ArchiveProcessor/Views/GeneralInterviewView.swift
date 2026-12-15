import ProcessorCore
import SwiftUI

/// A wizard choice and the measured estimates used to compare and provision it.
struct SetupReader {
    var choice: QuickStartChoice?
    var tool = LocalAgentTool(rawValue: UserDefaults.standard.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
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
        var local: ManagedOCRModel?
        var provider: LLMProvider?
        var modelID: String?
        let withinLimits: Bool
        let weeklyPercent: Double?

        var name: String {
            if let local { return local.pick.displayName }
            let provider = mode == .subscription ? .anthropic : provider
            return provider?.models.first { $0.id == modelID }?.displayName ?? candidate.route.name
        }

        var figures: String {
            "\(SettingsSheetWords.hours(candidate.hours)) · \(SettingsSolver.money(candidate.usd)) · "
                + Self.weeklyFigure(weeklyPercent)
        }

        static func weeklyFigure(_ percent: Double?) -> String {
            guard let percent else { return "Weekly use unknown" }
            if percent > 0, percent < 0.1 { return "<0.1% weekly" }
            return "\(percent.formatted(.number.precision(.fractionLength(0...1))))% weekly"
        }
    }

    static func suggestion(table: SettingsRouteTable, resources: SettingsResources, answers input: SettingsAnswers,
                           profile: WritingProfile, available: Set<LocalAIPlan.Model>,
                           localOnly: Bool, mode requested: QuickStartChoice? = nil,
                           tool: LocalAgentTool = .claude, provider requestedProvider: LLMProvider? = nil) -> Suggestion? {
        guard let routes = table.stage("reading")?.routes else { return nil }
        var answers = input
        answers.onlyRoutes = [:]
        answers.staysOnMac = localOnly
        answers.interactiveReadingPrices = true
        var resources = resources
        // A selected connection can show a conditional estimate before sign-in or key setup.
        // Only the automatic choice requires confirmed access and a known estimate under a weekly cap.
        if requested == .subscription {
            guard !localOnly, tool == .claude else { return nil }
            resources.plans.insert("claude")
            answers.weeklyPlanLimit = nil
        }
        if requested == .cloudAPI, let requestedProvider {
            guard !localOnly else { return nil }
            resources.keys.insert(requestedProvider.rawValue.lowercased())
        }
        let solver = SettingsSolver(table: table, pairs: nil, resources: resources, answers: answers)
        let state = SettingsSolver.SolveState(ceiling: answers.ceilingUSD ?? .infinity,
                                             hours: answers.hours, weeklyPlanLimit: input.weeklyPlanLimit ?? .infinity)
        let readers = Dictionary(uniqueKeysWithValues: available.compactMap { model -> (String, ManagedOCRModel)? in
            guard model.batchReader, let reader = model.reader else { return nil }
            return (reader.benchmarkRouteID, reader)
        })
        var suggestions: [Suggestion] = []
        for route in routes where route.offered && !route.lowerScoring && route.stages == nil {
            guard let seconds = route.secondsPerUnit, seconds > 0,
                  let overall = route.strict("overall") ?? route.figure("overall") else { continue }
            let local = readers[route.id]
            let claude = SettingsSheetModel.claudePlanModel(route, solver: solver)
            let parts = route.appRoute(keys: resources.keys)?.split(separator: "|", maxSplits: 1).map(String.init) ?? []
            let provider = parts.count == 2 ? LLMProvider.allCases.first { $0.rawValue.lowercased() == parts[0] } : nil
            let direct = provider?.models.first { $0.id == parts.last }?.id
            let mode: QuickStartChoice
            if route.id == "apple-vision" { mode = .fastFree }
            else if local != nil { mode = .higherAccuracyMac }
            else if claude != nil { mode = .subscription }
            else if route.family == .cloud, direct != nil, solver.access(route).viaKey { mode = .cloudAPI }
            else { continue }
            if localOnly && mode != .higherAccuracyMac && mode != .fastFree { continue }
            if let requested, mode != requested { continue }
            if mode == .cloudAPI, let requestedProvider, provider != requestedProvider { continue }

            // A little handwriting should not make a specialist the reader for every page.
            // Use the mix and historical samples where they have figures for this reader.
            var scores = answers.mix.sorted(by: { $0.key < $1.key }).map { kind, share in
                (route.figure(kind == "handwritten" ? "hands16" : kind) ?? overall, share)
            }
            scores += answers.strata.sorted(by: { $0.key < $1.key }).map { stratum, share in
                (route.publicStrict(stratum) ?? overall, share)
            }
            let total = scores.reduce(0) { $0 + $1.1 }
            let score = total > 0 ? scores.reduce(0) { $0 + $1.0 * $1.1 } / total : overall
            // If this material has no comparable script sample, keep the broad-coverage
            // reader in preference to a specialist when both occupy the same tier.
            if (profile.vertical || profile.nonLatin), answers.strata.isEmpty, local == .lightOnOCR3_4B,
               available.contains(.qwenVL) || available.contains(.qwen9) { continue }
            let candidate = solver.cand(route, stage: "reading", value: score, units: Double(answers.pages))
            let weekly = mode == .subscription ? solver.weeklyRate(route).map { $0 * Double(answers.pages) } : 0
            let fitsWeekly = input.weeklyPlanLimit.map { limit in
                mode != .subscription || (limit > 0 && weekly.map { $0 <= limit + 1e-9 } == true)
            } ?? true
            suggestions.append(Suggestion(mode: mode, candidate: candidate, local: local,
                                          provider: provider, modelID: claude ?? direct,
                                          withinLimits: state.fits(candidate) && fitsWeekly,
                                          weeklyPercent: weekly))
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
        guard suggestion?.mode == mode else { return }
        suggestedModelID = suggestion?.modelID
        if mode == .subscription { tool = .claude }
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
        let previous = SetupFeatures(d)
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
            Picker("Subscription", selection: Binding(get: { reader.tool }, set: {
                reader.tool = $0
                reader.suggestedModelID = nil
                connectionEdited()
            })) {
                Text("Claude Code").tag(LocalAgentTool.claude)
                Text("ChatGPT (Codex CLI)").tag(LocalAgentTool.codex)
                Text("Gemini CLI").tag(LocalAgentTool.gemini)
            }
            .accessibilityIdentifier("ap.quickStart.subscription")
            Text(subscriptionInstallation)
                .font(.callout)
                .accessibilityIdentifier("ap.quickStart.subscriptionInstallation")
                .task { await detectInstalledCLIs() }
            Text("Check your sign-in before processing. A tool signed in with an API key can charge per page.")
            if weeklyPlanLimit != nil {
                Text("The weekly budget guides recommendations. Check available usage before running the batch.")
                    .font(.callout)
            }
            Button("Set up \(reader.tool.displayName)…") { showSubscription = true }
                .accessibilityIdentifier("ap.quickStart.subscriptionSetup")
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
