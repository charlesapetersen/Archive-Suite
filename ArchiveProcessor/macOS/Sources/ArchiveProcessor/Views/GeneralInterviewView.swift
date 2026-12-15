import ArchiveCoreUI
import ProcessorCore
import SwiftUI

/// Part 1 on first launch, or a standalone edit of general defaults.
struct GeneralInterviewView: View {
    var firstLaunch = false
    var onDone: () -> Void

    @ObservedObject private var store = SettingsLayerStore.shared
    @ObservedObject private var managedOCR = ManagedLocalOCR.shared
    @ObservedObject private var itemFields = ManagedSpecialist.publication
    @ObservedObject private var storage = LocalAIStorageStatus.shared
    @State private var material = QuickStartMaterial(SettingsLayerStore.shared.general)
    @State private var tool = LocalAgentTool(rawValue: UserDefaults.standard.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
    @State private var availableGB = 0.0
    @State private var separateVolume = false
    @State private var budgetGB = 8.0
    @State private var answers = GeneralInterviewAnswers(from: SettingsLayerStore.shared.general)
    /// Read once when the sheet opens, not on every redraw.
    @State private var inventory = MacInventory(chip: "this Mac", memoryGB: SettingsLayerStore.thisMacMemoryGB, keys: [],
                                                claudePath: nil, claudeSignedIn: nil, chatGPTSignedIn: false)
    @State private var readOnce = false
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

    private static func freeGB(at location: URL) -> Double {
#if DEBUG
        if ProcessorUITestConfiguration.standsInManagedDownload { return 30 }
#endif
        let values = try? location.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Double(values?.volumeAvailableCapacity ?? 0) / 1_000_000_000
    }

    private func refreshSpace() throws {
        let location = try LocalModelStorage.shared.externalRoot() ?? URL.applicationSupportDirectory
        separateVolume = !LocalModelStorage.sharesRuntimeVolume(location)
        availableGB = Self.freeGB(at: location)
    }

    private var softwareGB: Double {
        LocalModelSupervisor.runtimeInstalled ? 0 : ManagedOCRModel.softwareGB
    }

    private var plan: QuickStartDownloads {
        let offered = ManagedOCRModel.offered()
        var sizes: [QuickStartDownloads.Model: Double] = [:]
        var installed: Set<QuickStartDownloads.Model> = []
        for model in QuickStartDownloads.Model.allCases {
            let state: ManagedLocalOCR.State
            if let page = model.pageModel {
                guard offered.contains(page) else { continue }
                state = managedOCR.state(page)
            } else {
                guard ManagedSpecialist.publication.supported else { continue }
                state = itemFields.state
            }
            guard state != .removing else { continue }
            sizes[model] = model.model.downloadGB
            if state == .installed { installed.insert(model) }
        }
        return QuickStartDownloads(profile: material.writing.writingProfile, budgetGB: budgetGB,
                                   availableGB: availableGB, softwareGB: separateVolume || !installed.isEmpty ? 0 : softwareGB,
                                   sizes: sizes, installed: installed)
    }

    private var canRunHigherAccuracyMac: Bool { ManagedOCRModel.offered().contains(where: \.canBeDefaultReader) }
    private var appliesReader: Bool { firstLaunch || userChangedChoice }
    private var needsReader: Bool { appliesReader && choice == .higherAccuracyMac && plan.reader == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(firstLaunch ? "Part 1 of 3 · Quick Start" : "Quick Start").font(.title2).fontWeight(.semibold)
                    .accessibilityIdentifier("ap.quickStart.title")
                Text("Choose how Archive Processor should read your pages. You can change any of this later in Settings.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            Divider()

            ScrollView {
                options.padding(.horizontal, 20).padding(.vertical, 14)
            }
            Divider()
            HStack {
                Button("Skip: free, on this Mac") { skip() }
                    .accessibilityIdentifier("ap.quickStart.skip")
                    .help("Starts with Apple Vision and no tagging. No model will download.")
                Spacer()
                if !firstLaunch { Button("Cancel") { onDone() }.keyboardShortcut(.cancelAction) }
                Button(firstLaunch ? "Save and continue" : "Save") { save() }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!material.valid || needsReader)
                    .accessibilityIdentifier("ap.generalInterview.save")
            }
            .padding(16)
        }
        .frame(width: 600, height: 620)
        .interactiveDismissDisabled(firstLaunch)
        .onAppear {
            guard !readOnce else { return }
            readOnce = true
            inventory = Self.readMac()
            storage.refresh()
            try? refreshSpace()
            let installed = ManagedOCRModel.offered().contains { $0.canBeDefaultReader && managedOCR.state($0) == .installed }
            budgetGB = installed ? 0 : min(8, sliderMaximum)
            choice = initialChoice()
        }
        .onChange(of: storage.issue) { _, issue in
            // Save may be disabled until a reader fits. Update the slider on reconnect
            // without waiting for Save or increasing the user's download budget.
            guard issue == nil else { availableGB = 0; return }
            try? refreshSpace()
            budgetGB = min(budgetGB, sliderMaximum)
        }
        .sheet(isPresented: $showKeyWizard) {
            ProviderKeyWizard {
                showKeyWizard = false
                inventory = Self.readMac()
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            QuickStartWritingView(material: $material, choice: choice, offersLocalModels: canRunHigherAccuracyMac)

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
            ) {
                if choice == .higherAccuracyMac { downloadOptions }
            }

            choiceCard(.subscription, title: "Cloud Readers via AI subscriptions",
                       subtitle: "Send pages to Claude, ChatGPT or Gemini through a signed-in command-line tool.",
                       symbol: "person.crop.circle") {
                if choice == .subscription { subscriptionOptions }
            }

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
    }

    private var higherAccuracySubtitle: String {
        guard canRunHigherAccuracyMac else { return "Requires an Apple silicon Mac with at least 16 GB of memory." }
        return plan.subtitle
    }

    private var freeTenthsGB: Double { (availableGB * 10).rounded(.down) / 10 }
    private var sliderMaximum: Double { min(24, freeTenthsGB) }

    private var downloadOptions: some View {
        let limit = sliderMaximum
        let selection = plan
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Disk space")
                Slider(value: Binding(get: { min(budgetGB, limit) }, set: {
                    budgetGB = ($0 * 10).rounded() / 10
                    userChangedChoice = true
                }), in: 0...max(1, limit))
                    .disabled(limit < 1)
                    .accessibilityLabel("Disk space in GB")
                    .accessibilityIdentifier("ap.quickStart.disk")
                Text("\(min(budgetGB, limit).formatted()) GB").monospacedDigit()
                Text("(\(freeTenthsGB.formatted()) GB free)").foregroundStyle(.secondary)
            }
            if let issue = storage.issue {
                Text(issue).fixedSize(horizontal: false, vertical: true)
                Button("Check Again") { storage.refresh() }
            } else if !selection.downloads.isEmpty {
                Text(separateVolume
                     ? "Download on save · about \(selection.requiredGB.formatted()) GB in the model folder"
                     : "Download on save · about \(selection.requiredGB.formatted()) GB including shared software")
                    .fontWeight(.medium)
                if separateVolume && softwareGB > 0 {
                    Text("Allow another \(softwareGB.formatted()) GB on this Mac for shared software.")
                }
                Text(selection.downloads.map(\.label).joined(separator: " · "))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.quickStart.downloads")
                Text("From Hugging Face. Follow progress or cancel in Settings › Models.")
            } else if selection.reader == nil {
                Text("A new batch reader needs up to 7.3 GB including shared software.")
            } else {
                Text("No new downloads.")
            }
        }.font(.caption)
    }

    private var subscriptionOptions: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("Subscription", selection: $tool) {
                Text("Claude Code").tag(LocalAgentTool.claude)
                Text("ChatGPT (Codex CLI)").tag(LocalAgentTool.codex)
                Text("Gemini CLI").tag(LocalAgentTool.gemini)
            }
            .accessibilityIdentifier("ap.quickStart.subscription")
            .onChange(of: tool) { _, _ in userChangedChoice = true }
            Text("Install and sign in to \(tool.displayName), then verify in Settings › Accounts. Check billing first. A tool signed in with an API key can charge per page.")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
        }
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
        if firstLaunch { return .fastFree }
        let current = ReaderChoice.current()
        switch current {
        case .managed:
            return canRunHigherAccuracyMac ? .higherAccuracyMac : nil
        case .direct:
            return .cloudAPI
        case .localAgent: return .subscription
        case .gateway:
            return nil
        case .appleVision: return .fastFree
        case .onDevice: return nil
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
        let shouldApplyReader = appliesReader
        let selection = plan
        if shouldApplyReader && choice == .higherAccuracyMac {
            let wasSeparate = separateVolume
            do { try refreshSpace() } catch { problem = error.localizedDescription; return }
            guard selection.reader != nil, wasSeparate == separateVolume, availableGB >= selection.requiredGB else {
                budgetGB = min(budgetGB, sliderMaximum)
                problem = "Free space changed. Please check the download list again."
                return
            }
            if separateVolume, !selection.downloads.isEmpty, Self.freeGB(at: .applicationSupportDirectory) < softwareGB {
                problem = "Free up space on this Mac for the shared software."
                return
            }
        }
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
            case .subscription, .cloudAPI:
                answers.staysOnMac = false
                answers.staysOnMacChosen = true
                answers.touch(.staysOnMac)
                if selected == .cloudAPI && answers.moneyHabit == .none {
                    answers.setMoneyHabit(.noCeiling)
                }
            }
        }

        var layer = store.general
        answers.apply(to: &layer, inventory: inventory)
        material.apply(to: &layer)
        guard write(layer) else { return }
        defer { onDone() }

        guard shouldApplyReader, let selected = choice else { return }
        let d = UserDefaults.standard
        switch selected {
        case .fastFree:
            Self.useVisionOnly(d)
        case .higherAccuracyMac:
            for model in selection.downloads {
                if let page = model.pageModel { managedOCR.download(page) }
                else { itemFields.download() }
            }
            if let reader = selection.reader?.pageModel { ReaderChoice.managed(reader).apply(d) }
        case .subscription:
            if (LocalAgentTool(rawValue: d.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude) != tool {
                // An override for a different CLI could run the wrong program and bill the wrong account.
                d.removeObject(forKey: DefaultsKeys.localAgentBinaryPath)
                d.removeObject(forKey: DefaultsKeys.localAgentModel)
            }
            d.set(tool.rawValue, forKey: DefaultsKeys.localAgentTool)
            d.set(false, forKey: DefaultsKeys.batchMode)
            ReaderChoice.localAgent.apply(d)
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
        Self.useVisionOnly(.standard)
        onDone()
    }

    private static func useVisionOnly(_ d: UserDefaults) {
        ReaderChoice.appleVision.apply(d)
        d.set(false, forKey: DefaultsKeys.enableCollectionSegmentation)
        d.set(false, forKey: DefaultsKeys.ocrPostCorrection)
        d.set(false, forKey: DefaultsKeys.visionUseLLMJudgment)
        d.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
    }

    @discardableResult private func write(_ layer: SettingsLayer) -> Bool {
        if store.replaceGeneral(layer) {
            Self.startWithAppleVision()
            return true
        }
        problem = store.lastProblem ?? "Your answers could not be saved."
        return false
    }
}
