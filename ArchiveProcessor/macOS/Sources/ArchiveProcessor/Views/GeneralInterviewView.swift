import ArchiveCoreUI
import SwiftUI

/// Calm 1-screen Quick Start (W52.ux-processor-calm): shown once at first start and again from Settings.
/// Offers 3 historian choices (Fast & Free on this Mac, Higher Accuracy on this Mac, Cloud AI with an API key)
/// plus 1 "Keep untouched originals" toggle. Cluster/Slurm, GPUs/job, ML fine-tuning, and spending caps live in
/// Settings and the Accuracy & Cost Advisor.
struct GeneralInterviewView: View {
    var onDone: () -> Void

    enum QuickStartChoice: String, CaseIterable, Identifiable {
        case fastFree
        case higherAccuracyMac
        case cloudAPI

        var id: String { rawValue }
    }

    @ObservedObject private var store = SettingsLayerStore.shared
    @ObservedObject private var managedOCR = ManagedLocalOCR.shared
    @State private var answers = GeneralInterviewAnswers(from: SettingsLayerStore.shared.general)
    /// Read once when the sheet opens, not on every redraw.
    @State private var inventory = MacInventory(chip: "this Mac", memoryGB: SettingsLayerStore.thisMacMemoryGB, keys: [],
                                                claudePath: nil, claudeSignedIn: nil, chatGPTSignedIn: false)
    @State private var readOnce = false
    /// Run again from Settings after it was answered: Cancel then leaves the answers as they are.
    @State private var rerun = GeneralInterviewAnswers.hasAnswers(SettingsLayerStore.shared.general)
    @State private var choice: QuickStartChoice? = .fastFree
    @State private var userChangedChoice = false
    @State private var showKeyWizard = false
    @State private var problem: String?

    static func readMac() -> MacInventory {
        let d = UserDefaults.standard
        let override = LocalAgentTool(rawValue: d.string(forKey: DefaultsKeys.localAgentTool) ?? "") == .claude
            ? d.string(forKey: DefaultsKeys.localAgentBinaryPath) ?? "" : ""
        return MacInventory.read(exists: KeychainHelper.exists(account:),
                                 claudePath: LocalAgentClient.resolveBinaryPath(tool: .claude, override: override))
    }

    private var recommendedLocalModel: ManagedOCRModel? {
        ManagedOCRModel.offered().filter(\.canBeDefaultReader).first
    }

    private var installedLocalModel: ManagedOCRModel? {
        ManagedOCRModel.allCases.first { $0.canBeDefaultReader && managedOCR.state($0) == .installed }
    }

    private var canRunHigherAccuracyMac: Bool {
        installedLocalModel != nil || recommendedLocalModel != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Quick Start").font(.title2).fontWeight(.semibold)
                    .accessibilityIdentifier("ap.quickStart.title")
                Text("Choose how Archive Processor should read your pages. You can change any of this later in Settings.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Divider()

            VStack(alignment: .leading, spacing: 14) {
                choiceCard(
                    .fastFree,
                    title: "Fast & Free on this Mac",
                    subtitle: "Uses built-in Apple Vision to read typed and printed pages quickly, on this Mac and free of charge.",
                    symbol: "bolt"
                )

                choiceCard(
                    .higherAccuracyMac,
                    title: "Higher Accuracy on this Mac",
                    subtitle: higherAccuracySubtitle,
                    symbol: "desktopcomputer",
                    disabled: !canRunHigherAccuracyMac
                )

                choiceCard(
                    .cloudAPI,
                    title: "Cloud AI with an API key",
                    subtitle: cloudSubtitle,
                    symbol: "cloud"
                ) {
                    if choice == .cloudAPI {
                        HStack(spacing: 8) {
                            if inventory.keys.isEmpty {
                                Text("No API key saved yet.")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Saved keys: \(inventory.keys.map(MacInventory.keyLabel).joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(inventory.keys.isEmpty ? "Add API key…" : "Manage keys…") { showKeyWizard = true }
                                .controlSize(.small)
                                .accessibilityIdentifier("ap.quickStart.addKey")
                        }
                        .padding(.top, 4)
                    }
                }

                Divider()
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Keep untouched originals", isOn: bind(\.keepPreservationCopies, .keepPreservationCopies))
                        .accessibilityIdentifier("ap.generalInterview.keepPreservationCopies")
                    Text("Save an exact copy of each original file in a Preservation folder beside your PDFs.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(CloudDriveWarning.catalogueAdvice)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.quickStart.cloudStorage")

                if let problem {
                    Text(problem).foregroundStyle(.red).font(.caption)
                }
            }
            .padding(20)

            Divider()
            HStack {
                Button("Skip: free, on this Mac") { skip() }
                    .accessibilityIdentifier("ap.quickStart.skip")
                    .help("Starts with Apple Vision on this Mac. Nothing is spent and no page leaves this Mac until you choose otherwise.")
                Spacer()
                if rerun { Button("Cancel") { onDone() }.keyboardShortcut(.cancelAction) }
                Button("Save") { save() }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("ap.generalInterview.save")
            }
            .padding(16)
        }
        .frame(width: 560)
        .onAppear {
            guard !readOnce else { return }
            readOnce = true
            inventory = Self.readMac()
            choice = initialChoice()
        }
        .sheet(isPresented: $showKeyWizard) {
            ProviderKeyWizard {
                showKeyWizard = false
                inventory = Self.readMac()
            }
        }
    }

    private var higherAccuracySubtitle: String {
        if let installed = installedLocalModel {
            return "Uses \(installed.model.name) (already downloaded) on this Mac for handwriting and hard scans. $0, offline."
        }
        if let model = recommendedLocalModel {
            return "Downloads \(model.model.name) for handwriting and hard scans on this Mac. $0, offline. \(model.sizeNote)"
        }
        return "Requires an Apple silicon Mac with at least 16 GB of memory."
    }

    private var cloudSubtitle: String {
        "Send pages to a cloud model to read difficult scans and suggest dates and tags. Uses your own API key."
    }

    @ViewBuilder
    private func choiceCard<Accessory: View>(
        _ option: QuickStartChoice,
        title: String,
        subtitle: String,
        symbol: String,
        disabled: Bool = false,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) -> some View {
        let selected = choice == option
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if !disabled {
                    choice = option
                    userChangedChoice = true
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                        .frame(width: 24)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(title).font(.headline).foregroundStyle(.primary)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityLabel("Selected")
                            }
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityIdentifier("ap.quickStart.choice.\(option.rawValue)")

            accessory()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(selected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 1.5 : 1))
        .opacity(disabled ? 0.55 : 1)
    }

    private func initialChoice() -> QuickStartChoice? {
        guard rerun else { return .fastFree }
        let current = ReaderChoice.current()
        switch current {
        case .managed:
            return canRunHigherAccuracyMac ? .higherAccuracyMac : nil
        case .direct:
            return .cloudAPI
        case .localAgent, .gateway:
            // Preserve subscription CLI or custom gateway unless the user explicitly picks a Quick Start card.
            return nil
        case .appleVision, .onDevice:
            return .fastFree
        }
    }

    /// Owner, 2026-11-23: Apple Vision is the Reader a fresh setup starts with. Only where no reader was ever stored, so
    /// a reader the user already chose, or their own server, is kept. The app calls it at launch (S-232) as well as here.
    static func startWithAppleVision(_ d: UserDefaults = .standard) {
        let readerKeys = [DefaultsKeys.useAppleVision, DefaultsKeys.useLocalAgent, DefaultsKeys.useGateway,
                          DefaultsKeys.selectedProvider]
        guard readerKeys.allSatisfy({ d.object(forKey: $0) == nil }) else { return }
        ReaderChoice.appleVision.apply(d)
        if d.object(forKey: DefaultsKeys.taggingModeRaw) == nil {
            d.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
        }
    }

    static let ledgerLines = 5

    /// "12 Nov · Letters, 40 files · $1.20".
    static func ledgerLine(_ e: SettingsLedgerEntry) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM")
        var what = e.collectionName ?? "a batch"
        if let n = e.files { what += ", \(n) \(n == 1 ? "file" : "files")" }
        let amount = e.request?.basis == .unresolved && e.request?.estimate == nil && e.usd == 0
            ? "amount unknown" : CostEstimate.money(e.usd) + (e.paymentNote.map { " (\($0))" } ?? "")
        return f.string(from: e.date) + " · " + what + " · " + amount
    }

    /// The answerable ways this Mac has: the keys found, the Claude tool, a ChatGPT sign-in.
    static func trainingWaysFound(_ inventory: MacInventory) -> Set<String> {
        var out = Set(inventory.keys.map(SettingsTraining.keyWay))
        if inventory.claudePath != nil { out.insert(SettingsTraining.planWay("claude")) }
        if inventory.chatGPTSignedIn { out.insert(SettingsTraining.planWay("chatgpt")) }
        return out
    }

    private func bind<T>(_ path: WritableKeyPath<GeneralInterviewAnswers, T>, _ key: SettingsKey) -> Binding<T> {
        Binding(get: { answers[keyPath: path] }, set: { answers[keyPath: path] = $0; answers.touch(key) })
    }

    // MARK: Actions

    private func save() {
        let shouldApplyReader = !rerun || userChangedChoice
        if shouldApplyReader, let selected = choice {
            switch selected {
            case .fastFree:
                answers.staysOnMac = true
                answers.staysOnMacChosen = true
                answers.touch(.staysOnMac)
                answers.setMoneyHabit(.none)
            case .higherAccuracyMac:
                answers.staysOnMac = true
                answers.staysOnMacChosen = true
                answers.touch(.staysOnMac)
                answers.setMoneyHabit(.none)
                answers.downloadsAllowed = true
                answers.touch(.downloadsAllowed)
            case .cloudAPI:
                answers.staysOnMac = false
                answers.staysOnMacChosen = true
                answers.touch(.staysOnMac)
                if answers.moneyHabit == .none {
                    answers.setMoneyHabit(.noCeiling)
                }
            }
        }

        var layer = store.general
        answers.apply(to: &layer, inventory: inventory)
        guard write(layer) else { return }

        guard shouldApplyReader, let selected = choice else { return }
        let d = UserDefaults.standard
        switch selected {
        case .fastFree:
            ReaderChoice.appleVision.apply(d)
            d.set(false, forKey: DefaultsKeys.visionUseLLMJudgment)
            d.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
        case .higherAccuracyMac:
            if let installed = installedLocalModel {
                ReaderChoice.managed(installed).apply(d)
            } else if let model = recommendedLocalModel {
                managedOCR.download(model)
                ReaderChoice.managed(model).apply(d)
            }
        case .cloudAPI:
            let order: [LLMProvider] = [.gemini, .anthropic, .openai, .mistral, .openrouter]
            let keyed = Set(LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) })
            let provider = order.first(where: keyed.contains) ?? .gemini
            ReaderChoice.direct(provider, ModelSelectionStore.shared.model(for: provider).id).apply(d)
        }
    }

    private func skip() {
        var layer = store.general
        GeneralInterviewAnswers.skip(inventory, layer: &layer)
        guard write(layer) else { return }
        // Ensure Skip always leaves the app in a consistent Fast & Free on-this-Mac state (never leaving
        // a previously selected cloud reader active while staysOnMac is true).
        let d = UserDefaults.standard
        ReaderChoice.appleVision.apply(d)
        d.set(false, forKey: DefaultsKeys.visionUseLLMJudgment)
        d.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
    }

    @discardableResult private func write(_ layer: SettingsLayer) -> Bool {
        if store.replaceGeneral(layer) {
            Self.startWithAppleVision()
            onDone()
            return true
        }
        problem = store.lastProblem ?? "Your answers could not be saved."
        return false
    }
}
