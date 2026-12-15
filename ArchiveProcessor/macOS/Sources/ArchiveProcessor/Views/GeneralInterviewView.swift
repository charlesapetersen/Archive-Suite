import ProcessorCore
import SwiftUI

/// The recommendation is independent of the user's selection. Changing a
/// limit recomputes it without silently replacing a chosen reader.
struct SetupReader {
    var choice: QuickStartChoice?
    var tool = LocalAgentTool(rawValue: UserDefaults.standard.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
    var provider = LLMProvider.gemini

    static func recommendation(_ model: SettingsSheetModel, localOnly: Bool = false) -> QuickStartChoice {
        if localOnly { return .higherAccuracyMac }
        // Evaluate possible connections, including ones the user could add here.
        // These hypothetical keys are never saved or used for Advanced estimates.
        var answers = model.answers
        answers.onlyRoutes = [:]
        answers.staysOnMac = false
        var resources = model.resources
        resources.keys.formUnion(["gemini", "openai", "anthropic", "mistral", "openrouter"])
        resources.cluster = false
        let solver = SettingsSolver(table: model.table, pairs: OCRPairMatrix.bundled, resources: resources, answers: answers)
        let solution = solver.solve()
        guard let route = solution.pick("reading", "all")?.route else { return .subscription }
        if route.family == .plan || solver.access(route).viaPlan { return .subscription }
        if route.family == .cloud { return .cloudAPI }
        return .higherAccuracyMac
    }

    @MainActor func localReader(for answers: CollectionInterviewAnswers) -> ManagedOCRModel? {
        let inventory = LocalAIInventory()
        let plan = inventory.savedPlan()
        return answers.writingProfile.batchReader(in: plan, installed: inventory.installed,
            handwritten: (answers.documentKindShares["handwritten"] ?? 0) > 0)?.reader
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
        guard (features ?? previous).tagging.enablesTagging,
              choice != nil || !previous.tagging.enablesTagging,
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
            d.set(false, forKey: DefaultsKeys.batchMode)
            ReaderChoice.localAgent.apply(d)
        case .cloudAPI:
            ReaderChoice.direct(provider, ModelSelectionStore.shared.model(for: provider).id).apply(d)
        }
    }
}

struct SetupReaderChoices: View {
    @Binding var reader: SetupReader
    let recommendation: QuickStartChoice
    let answers: CollectionInterviewAnswers
    let keys: [String]
    let refreshKeys: () -> Void
    @State private var showKeyWizard = false
    @State private var showSubscription = false
    @State private var installedCLIs: Set<LocalAgentTool>?
    @ObservedObject private var ocr = ManagedLocalOCR.shared
    @AppStorage(DefaultsKeys.localAIWeightBudget) private var budget = 10.0
    @AppStorage(DefaultsKeys.localAIOmissions) private var omissions = LocalAIPlan.Capability.alternatives.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("We compare your pages, budget and time across possible connections. Select a reader for all collections, or keep your current reader by leaving the choices unchecked.")
            card(.higherAccuracyMac, "Local AI on this Mac", "Read privately with models stored on this Mac or an external drive.")
            card(.subscription, "AI subscriptions", "Allow pages to leave this Mac through a signed-in command-line tool.")
            card(.cloudAPI, "API keys", "Allow pages to leave this Mac for a provider that charges by usage.")
            card(.fastFree, "Apple Vision", "Use the built-in reader.")
            switch reader.choice {
            case .higherAccuracyMac:
                let _ = (budget, omissions)
                if let local = reader.localReader(for: answers) {
                    Text("Reader · " + local.pick.displayName + (ocr.state(local) == .installed ? "" : " · Download before processing."))
                } else {
                    Text("Include page reading and allow enough space for a batch reader, or choose another mode.")
                }
                Text("Storage choices are saved now. You can download here or when you finish setup.").font(.callout)
                LocalAISettings(inWizard: true)
            case .subscription:
                Picker("Subscription", selection: $reader.tool) {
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
                Button("Set up \(reader.tool.displayName)…") { showSubscription = true }
                    .accessibilityIdentifier("ap.quickStart.subscriptionSetup")
            case .cloudAPI:
                Picker("Provider", selection: $reader.provider) {
                    ForEach(LLMProvider.allCases.filter { $0 != .appleVision }, id: \.self) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
                Text(keys.isEmpty ? "No saved keys" : "Saved keys · " + keys.map(MacInventory.keyLabel).joined(separator: ", "))
                Button("Set up API keys…") { showKeyWizard = true }.accessibilityIdentifier("ap.quickStart.addKey")
            default: EmptyView()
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
        let suggested = mode == recommendation
        let chosen = mode == reader.choice
        return Button {
            reader.choice = chosen ? nil : mode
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
