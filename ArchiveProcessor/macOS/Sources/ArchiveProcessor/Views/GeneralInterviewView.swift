import ProcessorCore
import SwiftUI

/// The recommendation is independent of the user's selection. Changing a
/// limit recomputes it without silently replacing a chosen reader.
struct SetupReader {
    var choice: QuickStartChoice?
    var tool = LocalAgentTool(rawValue: UserDefaults.standard.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
    var provider = LLMProvider.gemini

    var suggestedModelID: String?

    struct Suggestion {
        let mode: QuickStartChoice
        let candidate: SettingsSolver.Cand
        var local: ManagedOCRModel?
        var provider: LLMProvider?
        var modelID: String?
        let withinLimits: Bool
    }

    static func suggestion(table: SettingsRouteTable, resources: SettingsResources, answers input: SettingsAnswers,
                           profile: WritingProfile, available: Set<LocalAIPlan.Model>,
                           localOnly: Bool) -> Suggestion? {
        guard let routes = table.stage("reading")?.routes else { return nil }
        var answers = input
        answers.onlyRoutes = [:]
        answers.staysOnMac = localOnly
        answers.interactiveReadingPrices = true
        let solver = SettingsSolver(table: table, pairs: nil, resources: resources, answers: answers)
        let state = SettingsSolver.SolveState(ceiling: answers.ceilingUSD ?? .infinity,
                                             hours: answers.hours, weeklyPlanLimit: answers.weeklyPlanLimit ?? .infinity)
        let readers = Dictionary(uniqueKeysWithValues: available.compactMap { model -> (String, ManagedOCRModel)? in
            guard model.batchReader, let reader = model.reader else { return nil }
            return (reader.benchmarkRouteID, reader)
        })
        var suggestions: [Suggestion] = []
        for route in routes where route.offered && !route.lowerScoring && route.stages == nil {
            guard let seconds = route.secondsPerUnit, seconds > 0,
                  let overall = route.strict("overall") ?? route.figure("overall") else { continue }
            let local = readers[route.id]
            if localOnly && local == nil { continue }
            let claude = SettingsSheetModel.claudePlanModel(route, solver: solver)
            let parts = route.appRoute(keys: resources.keys)?.split(separator: "|", maxSplits: 1).map(String.init) ?? []
            let provider = parts.count == 2 ? LLMProvider.allCases.first { $0.rawValue.lowercased() == parts[0] } : nil
            let direct = provider?.models.first { $0.id == parts.last }?.id
            let mode: QuickStartChoice
            if local != nil { mode = .higherAccuracyMac }
            else if claude != nil { mode = .subscription }
            else if route.family == .cloud, direct != nil, solver.access(route).viaKey { mode = .cloudAPI }
            else { continue }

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
            suggestions.append(Suggestion(mode: mode, candidate: candidate, local: local,
                                          provider: provider, modelID: claude ?? direct,
                                          withinLimits: state.fits(candidate)))
        }
        let candidates = suggestions.filter(\.withinLimits)
        let best = solver.choose(candidates.map(\.candidate), state,
                                 tie: { abs($0.value - $1.value) < SettingsSolver.readingFloor },
                                 prefer: { a, b in
            if input.preference == .bestMeasured, a.value != b.value { return a.value > b.value }
            return solver.defaultPrefer(a, b)
        })
        if let best { return candidates.first { $0.candidate.id == best.pick.id } }
        // Keep local setup available when the target time is too short, with the overrun shown.
        return suggestions.filter { $0.local != nil && $0.candidate.blockers.isEmpty }
            .min { $0.candidate.hours < $1.candidate.hours }
    }

    mutating func select(_ mode: QuickStartChoice, suggestion: Suggestion?) {
        choice = choice == mode ? nil : mode
        suggestedModelID = nil
        guard choice == mode, suggestion?.mode == mode else { return }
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
    let suggestion: SetupReader.Suggestion?
    let local: ManagedOCRModel?
    let configure: Bool
    let weeklyPlanLimit: Double?
    let keys: [String]
    let refreshKeys: () -> Void
    @State private var showKeyWizard = false
    @State private var showSubscription = false
    @State private var installedCLIs: Set<LocalAgentTool>?
    @ObservedObject private var ocr = ManagedLocalOCR.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if configure { connection }
            else {
                Text("Choose a reader for all collections. Leave the choices unchecked to keep your current reader.")
                card(.higherAccuracyMac, "Local AI on this Mac", "Read privately with downloaded models.")
                card(.subscription, "AI subscriptions", "Read with a signed-in command-line tool.")
                card(.cloudAPI, "API keys", "Read with a provider that charges by usage.")
                SheetDisclosure("Other readers", identifier: "ap.quickStart.otherReaders") {
                    card(.fastFree, "Apple Vision", "Read with the built-in reader.")
                }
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
            if let local {
                Text("Reader · " + local.pick.displayName + (ocr.state(local) == .installed ? "" : " · Download before processing."))
                    .accessibilityIdentifier("ap.quickStart.localReader")
            } else {
                Text("Include page reading and allow enough space for a batch reader, or go back and choose another connection.")
            }
            Text("Storage choices are saved now. You can download here or when you finish setup.").font(.callout)
            LocalAISettings(inWizard: true)
        case .subscription:
            Picker("Subscription", selection: Binding(get: { reader.tool }, set: {
                reader.tool = $0
                reader.suggestedModelID = nil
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
            })) {
                ForEach(LLMProvider.allCases.filter { $0 != .appleVision }, id: \.self) { provider in
                    Text(provider.rawValue).tag(provider)
                }
            }
            Text(keys.isEmpty ? "No saved keys" : "Saved keys · " + keys.map(MacInventory.keyLabel).joined(separator: ", "))
            Button("Set up API keys…") { showKeyWizard = true }.accessibilityIdentifier("ap.quickStart.addKey")
        case .fastFree:
            Text("The built-in reader is ready to use.")
        case nil:
            Text("Your current reader will stay selected. Go back to choose another connection.")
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

    private func card(_ mode: QuickStartChoice, _ name: String, _ detail: String) -> some View {
        let suggested = mode == suggestion?.mode
        let chosen = mode == reader.choice
        return Button {
            reader.select(mode, suggestion: suggestion)
        } label: {
            HStack {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline)
                    Text(detail).font(.callout)
                }
                Spacer()
                if suggested { Text("Recommended").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
            }
            .padding(12)
            .background(suggested ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? Color.accentColor : Color.clear, lineWidth: 2))
            .opacity(chosen || suggested ? 1 : 0.72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name + (suggested ? ", Recommended" : ""))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("ap.quickStart.choice." + mode.rawValue)
    }
}
