import SwiftUI
import ArchiveCore

/// Provider credentials and settings for per-use API charges.
struct SettingsAPIsTab: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.preOCRedInput) private var preOCRedInput = false
    @AppStorage(DefaultsKeys.batchMode) private var batchMode = false
    @State private var savedKeyAccounts: Set<String> = []
    @State private var failedKeyAccounts: Set<String> = []
    @State private var keyToEdit: APIKeyAccount?
    @State private var showKeyWizard = false

    private struct APIKeyAccount: Identifiable {
        let id: String
    }

    private static let keyAccounts = [
        LLMProvider.gemini, .anthropic, .openai, .mistral, .openrouter
    ].map(\.rawValue).map(APIKeyAccount.init(id:)) + [APIKeyAccount(id: "Gateway")]

    static func configuredAccounts(saved: Set<String>, saveFailed: Set<String>) -> [String] {
        keyAccounts.map(\.id).filter { saved.contains($0) || saveFailed.contains($0) }
    }

    static func unconfiguredAccounts(saved: Set<String>, saveFailed: Set<String>) -> [String] {
        keyAccounts.map(\.id).filter { !saved.contains($0) && !saveFailed.contains($0) }
    }

    var body: some View {
        Form {
            apiKeySection
            spendingSection
        }
        .formStyle(.grouped)
        .onAppear { refreshCredentialStatus() }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in refreshCredentialStatus() }
        .sheet(isPresented: $showKeyWizard) { ProviderKeyWizard { showKeyWizard = false } }
        .sheet(item: $keyToEdit) { account in
            APIKeyEditor(account: account.id, hasSavedKey: savedKeyAccounts.contains(account.id))
        }
    }

    private func refreshCredentialStatus() {
        savedKeyAccounts = Set(Self.keyAccounts.map(\.id).filter { KeychainHelper.exists(account: $0) })
        failedKeyAccounts = Set(Self.keyAccounts.map(\.id).filter { UserDefaults.standard.bool(forKey: "keySaveFailed_\($0)") })
    }

    // MARK: API keys

    @ViewBuilder private var apiKeySection: some View {
        let configured = Self.configuredAccounts(saved: savedKeyAccounts, saveFailed: failedKeyAccounts).map(APIKeyAccount.init(id:))
        let unconfigured = Self.unconfiguredAccounts(saved: savedKeyAccounts, saveFailed: failedKeyAccounts).map(APIKeyAccount.init(id:))
        Section {
            Text("Your API keys are encrypted in the macOS Keychain and only accessed by Archive Processor.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.settings.keychainNote")
            HStack {
                Button { showKeyWizard = true } label: {
                    Label("Guided key setup…", systemImage: "wand.and.stars")
                }
                .accessibilityIdentifier("ap.settings.guidedKeySetup")
                .id(SettingsSearchDestination.keys)
                if !unconfigured.isEmpty {
                    Menu {
                        ForEach(unconfigured) { account in
                            Button(account.id) { keyToEdit = account }
                        }
                    } label: {
                        Label("Add API Key…", systemImage: "plus")
                    }
                    .menuStyle(.borderedButton)
                    .fixedSize()
                    .accessibilityIdentifier("ap.settings.addAPIKey")
                }
            }
            ForEach(configured) { account in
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
            HelpLabel("API keys (stored in the macOS Keychain)", help: "Guided key setup walks you through creating and checking a key. To enter a key you already have, choose Add API Key…. One provider is enough.")
        }
    }

    enum KeyChip: String { case saveFailed, validated, saved, none }

    static func keyChip(hasKey: Bool, validated: Bool, saveFailed: Bool) -> KeyChip {
        if saveFailed { return .saveFailed }
        guard hasKey else { return .none }
        return validated ? .validated : .saved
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
        if useAppleVision { return "Your selected reader processes pages on this Mac." }
        if useLocalAgent { return "Not used: the CLI runs on your subscription, so there is no batch discount." }
        if useGateway { return "Not used: the API gateway has no batch endpoint." }
        if preOCRedInput { return "Not used for pre-OCRed input." }
        if !selectedProvider.supportsBatch { return "Not used: \(selectedProvider.rawValue) has no batch API here." }
        return nil
    }

    @ViewBuilder private var spendingSection: some View {
        Section("Data use and spending") {
            LayeredToggle(key: .noTraining) {
                HelpLabel("Exclude routes that may train on your pages", help: "Pages go only where the provider's terms say uploads do not train its models; a route that may train, or whose terms depend on your account, is not offered.")
            }
            .id(SettingsSearchDestination.training)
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
                        .font(.callout).foregroundStyle(.primary)
                }
            }
            .id(SettingsSearchDestination.spending)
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
                HelpLabel("Use overnight batch pricing (about half price)", help: "Batch jobs are queued and returned later — minutes to hours — at about half the price. Available when the selected API supports batching and the input still needs reading.\n\nGemini batch jobs occasionally stay pending; if one does not finish within a few hours, cancel and retry, or turn this off.")
            }
            .disabled(batchUnavailableReason != nil)
            .accessibilityIdentifier("ap.settings.batchMode")
            .id(SettingsSearchDestination.batchPricing)
            if let reason = batchUnavailableReason {
                Text(reason)
                    .font(.caption2).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.batchModeUnavailable")
            }
        }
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
        switch SettingsAPIsTab.keyChip(hasKey: hasKey, validated: validated, saveFailed: saveFailed) {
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
