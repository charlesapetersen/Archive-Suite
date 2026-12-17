import SwiftUI

/// The one reader a run uses (W49.proc-settings-redesign-core, §5.1): Apple Vision or the macOS on-device model on this
/// Mac, the command-line agent on its own sign-in, the configured gateway, a model the app runs itself, or a provider's
/// model by API key. It stands for the four mutually exclusive backend flags and the per-provider model, so no code path
/// can see two at once. A managed model is the gateway flag with `DefaultsKeys.gatewayManagedModel` set
/// (W49.proc-managed-local-ocr); the user's own gateway fields stay as they were, for when they choose it again.
enum ReaderChoice: Hashable {
    case appleVision
    case onDevice
    case localAgent
    case gateway
    case managed(ManagedOCRModel)
    case direct(LLMProvider, String)

    var tag: String {
        switch self {
        case .appleVision: return "appleVision"
        case .onDevice: return "onDevice"
        case .localAgent: return "localAgent"
        case .gateway: return "gateway"
        case .managed(let m): return "managed|\(m.rawValue)"
        case .direct(let p, let id): return "direct|\(p.rawValue)|\(id)"
        }
    }

    init?(tag: String) {
        switch tag {
        case "appleVision": self = .appleVision
        case "onDevice": self = .onDevice
        case "localAgent": self = .localAgent
        case "gateway": self = .gateway
        case let t where t.hasPrefix("managed|"):
            guard let m = ManagedOCRModel(rawValue: String(t.dropFirst("managed|".count))) else { return nil }
            self = .managed(m)
        default:
            let parts = tag.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3, parts[0] == "direct", let p = LLMProvider(rawValue: parts[1]) else { return nil }
            self = .direct(p, parts[2])
        }
    }

    /// The reader the stored flags name.
    @MainActor static func current(_ d: UserDefaults = .standard, store: ModelSelectionStore = .shared) -> ReaderChoice {
        if d.bool(forKey: DefaultsKeys.useAppleVision) {
            return store.model(for: .appleVision).id == OnDeviceModelClient.modelID ? .onDevice : .appleVision
        }
        if d.bool(forKey: DefaultsKeys.useLocalAgent) { return .localAgent }
        if d.bool(forKey: DefaultsKeys.useGateway) { return ManagedOCRModel.stored(d).map { .managed($0) } ?? .gateway }
        let provider = LLMProvider(rawValue: d.string(forKey: DefaultsKeys.selectedProvider) ?? "") ?? .gemini
        let p = provider == .appleVision ? .gemini : provider
        // The store's fallback keeps the id a member of the menu; only an OpenRouter model that has left the listing
        // keeps its own id, shown as unavailable, so the run's stop is not a surprise.
        if store.unavailableOpenRouterSelection(for: p) != nil, let id = store.selectedModelIDs[p.rawValue] {
            return .direct(p, id)
        }
        return .direct(p, store.model(for: p).id)
    }

    /// Whether this reader keeps every page image on this Mac: Apple Vision, the on-device model, a model the app runs,
    /// and the gateway only when it is the user's own server marked local. The CLI and every API reader send pages away.
    func readsOnThisMac(gatewayLocal: Bool) -> Bool {
        switch self {
        case .appleVision, .onDevice, .managed: return true
        case .gateway: return gatewayLocal
        case .localAgent, .direct: return false
        }
    }

    /// Whether the Reader menu and the Cloud preset gray out readers off this Mac (W49.proc-stays-on-mac-gray-cloud,
    /// owner 2026-11-26: grayed, not offered with a warning). The switch is on by default, so the UI suite, whose
    /// journeys choose cloud readers, sees them offered unless a test passes `-APUITestKeepPagesOnMac`.
    @MainActor static func grayOffMac(staysOnMac: Bool) -> Bool {
#if DEBUG
        if ProcessorUITestConfiguration.offersOffMacReaders { return false }
#endif
        return staysOnMac
    }

    /// Keep a fresh install local and ready to run without starting a download or changing an existing reader.
    @MainActor static func prepareFirstRun(_ d: UserDefaults = .standard,
                                           offered: [ManagedOCRModel] = ManagedOCRModel.offered().filter(\.canBeDefaultReader),
                                           isInstalled: (ManagedOCRModel) -> Bool = { ManagedLocalOCR.shared.state($0) == .installed }) {
        let keys = [DefaultsKeys.useAppleVision, DefaultsKeys.useLocalAgent, DefaultsKeys.useGateway, DefaultsKeys.selectedProvider]
        guard keys.allSatisfy({ d.object(forKey: $0) == nil }) else { return }
        if d.object(forKey: DefaultsKeys.taggingModeRaw) == nil {
            d.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
        }
        if let reader = offered.first(where: isInstalled) {
            ReaderChoice.managed(reader).apply(d)
        } else {
            ReaderChoice.appleVision.apply(d)
        }
    }

    /// Write the flags and model for this reader. Apple Vision has nothing to batch, so it turns batch mode off.
    @MainActor func apply(_ d: UserDefaults = .standard, store: ModelSelectionStore = .shared) {
        func flags(vision: Bool, agent: Bool, gateway: Bool) {
            d.set(vision, forKey: DefaultsKeys.useAppleVision)
            d.set(agent, forKey: DefaultsKeys.useLocalAgent)
            d.set(gateway, forKey: DefaultsKeys.useGateway)
            d.set("", forKey: DefaultsKeys.gatewayManagedModel)
        }
        if case .managed(let model) = self, !model.canBeDefaultReader { return }
        d.removeObject(forKey: DefaultsKeys.wizardReadingAssignment)
        switch self {
        case .appleVision, .onDevice:
            let id = self == .onDevice ? OnDeviceModelClient.modelID : LLMModel.appleVisionModels[0].id
            if let m = LLMProvider.appleVision.models.first(where: { $0.id == id }) { store.setModel(m, for: .appleVision) }
            flags(vision: true, agent: false, gateway: false)
            d.set(false, forKey: DefaultsKeys.batchMode) // side effect: local readers cannot use API batch pricing
        case .localAgent:
            flags(vision: false, agent: true, gateway: false)
        case .gateway:
            flags(vision: false, agent: false, gateway: true)
        case .managed(let m):
            flags(vision: false, agent: false, gateway: true)
            d.set(m.rawValue, forKey: DefaultsKeys.gatewayManagedModel)
            d.set(false, forKey: DefaultsKeys.batchMode) // side effect: local readers cannot use API batch pricing
        case .direct(let p, let id):
            flags(vision: false, agent: false, gateway: false)
            d.set(p.rawValue, forKey: DefaultsKeys.selectedProvider)
            if let m = p.models.first(where: { $0.id == id }) { store.setModel(m, for: p) }
        }
    }
}

/// The Reader row: one grouped menu over every reader, with what the chosen one needs below it.
struct SettingsReaderPicker: View {
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalModel = false
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @ObservedObject private var managedOCR = ManagedLocalOCR.shared
    @AppStorage(DefaultsKeys.gatewayDisplayName) private var gatewayDisplayName = ""
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL = ""
    @AppStorage(DefaultsKeys.gatewayModelID) private var gatewayModelID = ""
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.offerExperimentalRoutes) private var offerExperimental = false
    @AppStorage(OpenRouterListing.defaultsKey) private var openRouterListingData: Data?
    @ObservedObject private var modelStore = ModelSelectionStore.shared
    @ObservedObject private var customModelStore = CustomModelStore.shared
    /// Providers with a saved key, read on appear and on a key change, never while drawing.
    let keyed: Set<LLMProvider>
    /// "Keep pages on this Mac" is on: readers that send pages away are grayed out (`ReaderChoice.grayOffMac`).
    var grayOffMac = false
    @State private var openRouterPricesRead = 0

    private var choice: ReaderChoice {
        _ = (useAppleVision, useGateway, useLocalAgent, selectedProvider, gatewayManagedModel)
        return ReaderChoice.current(store: modelStore)
    }

    private var selection: Binding<String> {
        Binding(get: { choice.tag }, set: { ReaderChoice(tag: $0)?.apply(store: modelStore) })
    }

    private var unavailableOpenRouterSelection: String? {
        _ = openRouterListingData
        guard case .direct(let p, _) = choice else { return nil }
        return modelStore.unavailableOpenRouterSelection(for: p)
    }

    private var customGatewayIsLocal: Bool {
        GatewayConfig.customReadsOnThisMac(localModel: gatewayLocalModel, baseURL: gatewayBaseURL)
    }

    private var gatewayName: String {
        if gatewayBaseURL.isEmpty || gatewayModelID.isEmpty { return "Gateway (set up in Advanced)" }
        let name = gatewayDisplayName.isEmpty ? "Gateway" : gatewayDisplayName
        return customGatewayIsLocal ? "\(name) (local server on this Mac)" : "\(name) (gateway)"
    }

    var body: some View {
        Picker(selection: selection) {
            Section("This Mac — free, offline") {
                Text("Apple Vision (on this Mac)").tag(ReaderChoice.appleVision.tag)
                if offerExperimental || choice == .onDevice {
                    Text("macOS on-device model (experimental)").tag(ReaderChoice.onDevice.tag)
                }
                ForEach(ManagedOCRModel.allCases.filter(\.canBeDefaultReader)) { m in
                    if managedOCR.state(m) == .installed || choice == .managed(m) {
                        Text(managedOCR.state(m) == .installed ? m.pick.displayName : "\(m.pick.displayName) — not downloaded")
                            .tag(ReaderChoice.managed(m).tag)
                    }
                }
                if customGatewayIsLocal { Text(gatewayName).tag(ReaderChoice.gateway.tag) }
            }
            // Grayed, not hidden, while pages stay on this Mac: a reader already chosen keeps its name in the menu.
            Section("Subscription — no per-page fee") {
                Text("\(localAgentTool.displayName) on its own sign-in").tag(ReaderChoice.localAgent.tag)
                    .selectionDisabled(grayOffMac)
            }
            Section("Cloud API — pay per page") {
                if !customGatewayIsLocal { Text(gatewayName).tag(ReaderChoice.gateway.tag).selectionDisabled(grayOffMac) }
                if let id = unavailableOpenRouterSelection.flatMap({ _ in modelStore.selectedModelIDs[LLMProvider.openrouter.rawValue] }) {
                    Text("\(id) (unavailable)").tag(ReaderChoice.direct(.openrouter, id).tag).selectionDisabled(grayOffMac)
                }
                let cloudProviders = LLMProvider.allCases.filter { $0 != .appleVision }
                let keyedProviders = cloudProviders.filter { keyed.contains($0) }
                let unkeyedProviders = cloudProviders.filter { !keyed.contains($0) }
                ForEach(keyedProviders) { p in
                    ForEach(p.models) { m in
                        Text(directLabel(p, m)).tag(ReaderChoice.direct(p, m.id).tag).selectionDisabled(grayOffMac)
                    }
                }
                // Keep the currently selected unkeyed model visible at the top level so Picker displays its title.
                if case .direct(let p, let id) = choice, !keyed.contains(p),
                   let currentModel = p.models.first(where: { $0.id == id }) {
                    Text(directLabel(p, currentModel)).tag(ReaderChoice.direct(p, currentModel.id).tag).selectionDisabled(grayOffMac)
                }
                // A Picker selects only its own rows: a tagged row inside a nested Menu draws disabled (S-220), so the
                // submenu's rows are buttons that apply the reader, which the row above then shows as the selection.
                if !unkeyedProviders.isEmpty {
                    Menu("More cloud models…") {
                        ForEach(unkeyedProviders) { p in
                            Section(p.rawValue) {
                                ForEach(p.models) { m in
                                    Button(directLabel(p, m)) { ReaderChoice.direct(p, m.id).apply(store: modelStore) }
                                        .disabled(grayOffMac)
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            HelpLabel("Reader", help: readerHelp)
        }
        .accessibilityIdentifier("ap.settings.readerPicker")
        .id(SettingsSearchDestination.reading)
        if case .direct(let p, _) = choice {
            if !keyed.contains(p) {
                Text("No \(p.rawValue) key is saved yet: add one in Settings › APIs before you start a run.")
                    .font(.caption).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.readerNeedsKey")
            }
            if p == .openrouter { openRouterModelNote }
        } else if choice == .gateway {
            Text(gatewayBaseURL.isEmpty || gatewayModelID.isEmpty
                 ? "Set the gateway's address and model in Settings › Advanced › Custom endpoints."
                 : "The gateway's address, model and prices are in Settings › Advanced; its key is in Settings › APIs.")
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.settings.gatewayHome")
        } else if case .managed(let m) = choice {
            Text(LocalModelStorage.shared.issue ?? (managedOCR.state(m) == .installed
                 ? "Read on this Mac by the app itself, one page at a time, with no key and no charge. Its download and removal are in Settings › Models."
                 : "\(m.model.name) is not in the current folder. Check Settings › Models or choose a different reader."))
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.settings.managedOCRHome")
        } else if choice == .localAgent {
            Text("Set up or check the command-line agent in Settings › Subscriptions.")
                .font(.caption).foregroundStyle(.primary)
                .accessibilityIdentifier("ap.settings.localAgentHome")
        }
    }

    private var readerHelp: String {
        let overview = "Choose the reader that turns page images into text. Readers can run on this Mac, use a subscription sign-in, or charge for use through an API key. The estimate below follows your choice."
        if grayOffMac {
            return overview + "\n\nKeep pages on this Mac is on in Settings › General. It disables readers that send page images off this Mac."
        }
        return overview
    }

    private func directLabel(_ p: LLMProvider, _ m: LLMModel) -> String {
        var label = "\(p.rawValue) · \(m.displayName)"
        if customModelStore.isCustom(m) { label += " (custom)" }
        if !grayOffMac && !keyed.contains(p) { label += " — add key in APIs" }
        return label
    }

    private var openRouterModelNote: some View {
        let model = modelStore.model(for: .openrouter)
        return VStack(alignment: .leading, spacing: 4) {
            Text(unavailableOpenRouterSelection
                 ?? (openRouterPricesRead >= 0
                     ? (OpenRouterRoute.forModel(model.id)?.settingsNote ?? OpenRouterRoute.unmeasuredNote(model))
                     : ""))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(unavailableOpenRouterSelection == nil
                                         ? "ap.settings.openRouterRoute" : "ap.settings.openRouterUnavailable")
            if unavailableOpenRouterSelection == nil {
                Link("Reading benchmarks", destination: Handbook.Section.reading.url)
            }
        }
        .font(.caption)
        .task {
            await OpenRouterListing.refreshAllIfStale()
            openRouterPricesRead += 1
        }
    }
}
