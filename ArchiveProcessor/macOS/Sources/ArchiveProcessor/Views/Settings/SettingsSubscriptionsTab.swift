import SwiftUI
import ProcessorCore

/// Set up a subscription reader and choose how much of a weekly plan the Setup Wizard can recommend.
struct SettingsSubscriptionsTab: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    @AppStorage(DefaultsKeys.localAgentModel) private var localAgentModel = ""
    @ObservedObject private var claudeUsage = ClaudeCLIUsage.shared
    /// Re-renders when the login-shell CLI scan lands after this view mounted (S-355).
    @ObservedObject private var agentDiscovery = LocalAgentDiscovery.Observer.shared
    @State private var localAgentStatus = ""
    @State private var localAgentChecking = false
    @State private var showLocalAgentWizard = false

    private var claudeBinary: String? { ClaudeCLIBilling.binaryPath(tool: localAgentTool, override: localAgentBinaryPath) }
    private var resolvedBinary: String? {
        LocalAgentClient.resolveBinaryPath(tool: localAgentTool, override: localAgentBinaryPath)
    }

    var body: some View {
        Form {
            subscriptionsSection
            Section("Subscription budget") {
                SubscriptionBudgetField()
                    .id(scope.effectiveScope == .collection ? scope.folder : nil)
                    .id(SettingsSearchDestination.weeklyBudget)
            }
        }
        .formStyle(.grouped)
        .onChange(of: localAgentConfig) { _, _ in localAgentStatus = "" }
        .sheet(isPresented: $showLocalAgentWizard) { LocalAgentWizard { showLocalAgentWizard = false } }
    }

    // MARK: Subscriptions

    private var toolSelection: Binding<LocalAgentTool> {
        Binding(
            get: { localAgentTool },
            set: { Self.selectTool($0) }
        )
    }

    /// Switch the selected CLI tool and clear any path/model override from the previous tool.
    static func selectTool(_ tool: LocalAgentTool, in defaults: UserDefaults = .standard) {
        LocalAgentConfig.selectTool(tool, in: defaults)
    }

    @ViewBuilder private var subscriptionsSection: some View {
        Section("Subscriptions — no per-page fee") {
            Picker(selection: toolSelection) {
                ForEach(LocalAgentTool.allCases, id: \.self) { Text($0.displayName).tag($0) }
            } label: {
                HelpLabel("Command-line agent", help: "Which locally installed CLI reads pages when it is the Reader. Each uses its own sign-in. Claude Code bills its API key if it is signed in with one.")
            }
            .accessibilityIdentifier("ap.settings.localAgentToolPicker")
            .id(SettingsSearchDestination.subscriptions)
            Text(claudeUsage.costHeadline(binary: resolvedBinary, tool: localAgentTool))
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.settings.localAgentStatus")
            HStack {
                if resolvedBinary != nil {
                    Button {
                        runLocalAgentDetectVerify()
                    } label: {
                        Label(localAgentChecking ? "Checking…" : "Detect & Verify", systemImage: "checkmark.seal")
                    }
                    .disabled(localAgentChecking)
                    .help("Checks that the CLI is installed and signed in by running one tiny prompt. It sends no document. Claude Code can charge for the prompt if it is signed in with an API key.")
                }
                Button { showLocalAgentWizard = true } label: {
                    Label("Set up (guided)…", systemImage: "wand.and.stars")
                }
                .accessibilityIdentifier("ap.settings.localAgentGuidedSetup")
                .help("Set up and verify Claude Code, OpenAI Codex CLI, or Antigravity CLI.")
            }
            if !localAgentStatus.isEmpty {
                Text(localAgentStatus).font(.caption).foregroundStyle(.primary)
            }
            Text("The CLI uses its own sign-in. You can override its path and model in Settings › Advanced.")
                .font(.caption2).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if localAgentTool == .gemini {
                Text(LocalAgentSpec.geminiModelGuidance)
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.geminiModelGuidance")
            }
        }
    }

    private var localAgentConfig: LocalAgentConfig {
        LocalAgentConfig(tool: localAgentTool, binaryPath: localAgentBinaryPath,
                         modelOverride: localAgentModel.isEmpty ? nil : localAgentModel)
    }

    /// Run detect-and-verify off the main actor and show the plain-English result. Spawns the CLI only on an explicit
    /// click; sends no document.
    private func runLocalAgentDetectVerify() {
        let config = localAgentConfig
        localAgentChecking = true
        localAgentStatus = ""
        Task { @MainActor in
            let status = await LocalAgentValidator.detectAndVerify(config: config)
            if config == localAgentConfig {
                localAgentStatus = status.message(tool: config.tool)
            }
            localAgentChecking = false
            _ = await claudeUsage.refresh(binary: claudeBinary, force: true)
        }
    }
}

private struct SubscriptionBudgetField: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @State private var draft: String?
    @FocusState private var editing: Bool

    private var savedText: String {
        guard let percent = scope.resolve(.weeklyPlanLimit).value.double, (0...100).contains(percent) else { return "" }
        return percent.formatted(.number.grouping(.never))
    }

    private var enteredPercent: Double? {
        draft.flatMap { AdvisorWizard.subscriptionPercent($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsField("Weekly subscription budget (%)") {
                TextField("Weekly subscription budget (%)", text: Binding(get: { draft ?? savedText }, set: { draft = $0 }),
                          prompt: Text("No limit"))
                    .focused($editing)
                    .onSubmit(apply)
                    .onChange(of: editing) { _, focused in if !focused { apply() } }
                    .accessibilityIdentifier("ap.settings.weeklyPlanLimit")
            }
            if let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, enteredPercent == nil {
                Text("Enter a percentage from 0 to 100, or leave it blank for no limit.")
                    .font(.caption).foregroundStyle(.primary)
            } else {
                Text("The Setup Wizard uses this limit when recommending subscription readers.")
                    .font(.caption).foregroundStyle(.primary)
            }
            LayeredSourceLine(key: .weeklyPlanLimit)
        }
    }

    private func apply() {
        guard let draft else { return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scope.set(.weeklyPlanLimit, .double(-1))
        } else if let percent = enteredPercent {
            scope.set(.weeklyPlanLimit, .double(percent))
        } else {
            return
        }
        if scope.problem == nil { self.draft = nil }
    }
}
