import SwiftUI
import ArchiveCore

/// Subscription sign-ins and API keys. Downloads are in Settings › Models.
struct SettingsAccountsTab: View {
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    @AppStorage(DefaultsKeys.localAgentModel) private var localAgentModel = ""
    @ObservedObject private var claudeUsage = ClaudeCLIUsage.shared
    @State private var savedKeyAccounts: Set<String> = []
    @State private var keyToEdit: APIKeyAccount?
    @State private var localAgentStatus = ""
    @State private var localAgentChecking = false
    @State private var showKeyWizard = false
    @State private var showLocalAgentWizard = false
    @State private var segmentationRoutes = SegmentationRoutes.none
    @State private var hasSavedChatGPTSignIn = false

    private struct APIKeyAccount: Identifiable {
        let id: String
    }

    private static let keyAccounts = [
        LLMProvider.gemini, .anthropic, .openai, .mistral, .openrouter
    ].map(\.rawValue).map(APIKeyAccount.init(id:)) + [APIKeyAccount(id: "Gateway")]

    private var claudeBinary: String? { ClaudeCLIBilling.binaryPath(tool: localAgentTool, override: localAgentBinaryPath) }

    var body: some View {
        Form {
            subscriptionsSection
            apiKeySection
        }
        .formStyle(.grouped)
        .onAppear {
            segmentationRoutes = .none
            refreshCredentialStatus()
        }
        .onChange(of: localAgentConfig) { _, _ in
            localAgentStatus = ""
            refreshCredentialStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in refreshCredentialStatus() }
        .sheet(isPresented: $showLocalAgentWizard) { LocalAgentWizard { showLocalAgentWizard = false } }
        .sheet(isPresented: $showKeyWizard) { ProviderKeyWizard { showKeyWizard = false } }
        .sheet(item: $keyToEdit) { account in
            APIKeyEditor(account: account.id, hasSavedKey: savedKeyAccounts.contains(account.id))
        }
    }

    /// Browsing Accounts and refreshing badges only need item attributes. ChatGPT's account details
    /// are stored with its tokens and are loaded by the plan controls on request.
    private func refreshCredentialStatus() {
        savedKeyAccounts = Set(Self.keyAccounts.map(\.id).filter { KeychainHelper.exists(account: $0) })
        segmentationRoutes.hasOpenAIKey = savedKeyAccounts.contains(LLMProvider.openai.rawValue)
        segmentationRoutes.hasCodexCLI = CodexWindowTransport.binaryPath() != nil
        segmentationRoutes.chatGPTRoute = ChatGPTRoute.stored()
        hasSavedChatGPTSignIn = KeychainHelper.exists(account: KeychainChatGPTCredentialStore.account)
        if !hasSavedChatGPTSignIn {
            segmentationRoutes.chatGPTAccount = nil
            segmentationRoutes.chatGPTStale = false
        }
    }

    // MARK: Subscriptions

    @ViewBuilder private var subscriptionsSection: some View {
        Section("Subscriptions — no per-page fee") {
            Picker(selection: $localAgentTool) {
                ForEach(LocalAgentTool.allCases, id: \.self) { Text($0.displayName).tag($0) }
            } label: {
                HelpLabel("Command-line agent", help: "Which locally installed CLI reads pages when it is the Reader. Each uses its own sign-in. Claude Code bills its API key if it is signed in with one.")
            }
            .accessibilityIdentifier("ap.settings.localAgentToolPicker")
            .id(SettingsSearchDestination.subscriptions)
            Text(claudeUsage.costHeadline(binary: claudeBinary, tool: localAgentTool))
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.settings.localAgentStatus")
            HStack {
                Button {
                    runLocalAgentDetectVerify()
                } label: {
                    Label(localAgentChecking ? "Checking…" : "Detect & Verify", systemImage: "checkmark.seal")
                }
                .disabled(localAgentChecking)
                .help("Checks that the CLI is installed and signed in by running one tiny prompt. It sends no document. Claude Code can charge for the prompt if it is signed in with an API key.")
                Button { showLocalAgentWizard = true } label: {
                    Label("Set up (guided)…", systemImage: "wand.and.stars")
                }
                .accessibilityIdentifier("ap.settings.localAgentGuidedSetup")
                .help("Step-by-step setup for Claude Code or the Gemini CLI: install, sign in with your subscription, verify.")
            }
            if !localAgentStatus.isEmpty {
                Text(localAgentStatus).font(.caption).foregroundStyle(.primary)
            }
            Text("The CLI uses its own sign-in; Archive Processor never asks for its credentials. Its path and model are in Settings › Advanced.")
                .font(.caption2).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("ChatGPT for document breaks")
                    .accessibilityIdentifier("ap.settings.chatGPTPlan")
                ChatGPTPlanControls(routes: $segmentationRoutes, canInspectSavedSignIn: hasSavedChatGPTSignIn)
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

    // MARK: API keys

    @ViewBuilder private var apiKeySection: some View {
        Section {
            Text("Your API keys are encrypted in the macOS Keychain and only accessed by Archive Processor.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.settings.keychainNote")
            Button { showKeyWizard = true } label: {
                Label("Guided key setup…", systemImage: "wand.and.stars")
            }
            .accessibilityIdentifier("ap.settings.guidedKeySetup")
            .id(SettingsSearchDestination.keys)
            ForEach(Self.keyAccounts) { account in
                let hasKey = savedKeyAccounts.contains(account.id)
                LabeledContent(account.id) {
                    HStack {
                        KeyStatusChip(account: account.id, hasKey: hasKey)
                        Button(hasKey ? "Edit…" : "Enter Key…") { keyToEdit = account }
                            .accessibilityLabel(hasKey ? "Edit \(account.id) API key" : "Enter \(account.id) API key")
                            .accessibilityIdentifier("ap.settings.editKey.\(account.id)")
                    }
                }
            }
        } header: {
            HelpLabel("API keys (stored in the macOS Keychain)", help: "Guided key setup walks you through creating and checking a key. To enter a key you already have, choose its provider below. One provider is enough.")
        }
    }

    enum KeyChip: String { case saveFailed, validated, saved, none }

    static func keyChip(hasKey: Bool, validated: Bool, saveFailed: Bool) -> KeyChip {
        if saveFailed { return .saveFailed }
        guard hasKey else { return .none }
        return validated ? .validated : .saved
    }
}

private struct APIKeyEditor: View {
    let account: String
    let hasSavedKey: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var original = ""
    @State private var draft = ""

    private var editedKey: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(account) API key").font(.headline)
            Text("Stored encrypted in the macOS Keychain — never saved in plain text or app preferences.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("\(account) API key", text: $draft,
                        prompt: Text(hasSavedKey ? "Paste a replacement key" : "Not set — paste a key"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("\(account) API key")
                .accessibilityIdentifier("ap.settings.keyEditor.field")
            if !original.isEmpty {
                Text("To remove this key, empty the field and choose Remove Key.").font(.caption)
            } else if hasSavedKey {
                Text("The saved key could not be opened. You can enter a replacement.").font(.caption)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(editedKey.isEmpty && !original.isEmpty ? "Remove Key" : "Save Key", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(editedKey == original)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            original = KeychainHelper.load(account: account) ?? ""
            draft = original
        }
    }

    private func save() {
        let key = editedKey
        guard key != original else { return }
        let ok = key.isEmpty ? KeychainHelper.delete(account: account)
                             : KeychainHelper.save(account: account, password: key)
        UserDefaults.standard.set(!ok, forKey: "keySaveFailed_\(account)")
        if ok { UserDefaults.standard.set(false, forKey: "keyValidated_\(account)") }
        NotificationCenter.default.post(name: .apiKeyChanged, object: nil)
        dismiss()
    }
}

private struct KeyStatusChip: View {
    let hasKey: Bool
    @AppStorage private var validated: Bool
    @AppStorage private var saveFailed: Bool

    init(account: String, hasKey: Bool) {
        self.hasKey = hasKey
        _validated = AppStorage(wrappedValue: false, "keyValidated_\(account)")
        _saveFailed = AppStorage(wrappedValue: false, "keySaveFailed_\(account)")
    }

    var body: some View {
        switch SettingsAccountsTab.keyChip(hasKey: hasKey, validated: validated, saveFailed: saveFailed) {
        case .saveFailed:
            // The words in primary, the warning colour on the icon only: red caption text measured 3.33:1 in the
            // light window's accessibility audit.
            Label {
                Text("Save failed").foregroundStyle(.primary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            .labelStyle(.titleAndIcon).font(.caption)
        case .validated:
            Label("Validated", systemImage: "checkmark.seal.fill")
                .labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.primary)
        case .saved:
            Text("Saved").font(.caption).foregroundStyle(.primary)
        case .none:
            Text("Not set").font(.caption).foregroundStyle(.primary)
        }
    }
}
