import Foundation

/// The app's side of `ScannedPDFSettings`: which reader a fresh setup starts with, and the readers the setup wizard
/// offers. Both read what the Mac already has (downloaded models, saved keys, the subscription CLI, the gateway) and
/// write nothing, so Archival Photos' reader is never changed from here.
extension ScannedPDFSettings {
    /// The reader a fresh setup starts with: an installed local reader the app runs itself, otherwise the built-in one,
    /// the same order as `ReaderChoice.prepareFirstRun`. Nothing is downloaded.
    @MainActor static func freshReaderTag(
        offered: [ManagedOCRModel] = ManagedOCRModel.offered().filter(\.canBeDefaultReader),
        isInstalled: (ManagedOCRModel) -> Bool = { ManagedLocalOCR.shared.state($0) == .installed }
    ) -> String {
        offered.first(where: isInstalled).map { ReaderChoice.managed($0).tag } ?? ReaderChoice.appleVision.tag
    }

    @MainActor static func load(_ d: UserDefaults = .standard) -> ScannedPDFSettings {
        ScannedPDFSettingsStore.load(d) { freshReaderTag() }
    }

    /// The reader this setting names, or nil for a tag the app no longer knows.
    var reader: ReaderChoice? { ReaderChoice(tag: readerTag) }
}

/// One group of the setup wizard's Reader menu.
struct ScannedPDFReaderSection: Identifiable {
    struct Option: Identifiable, Equatable {
        let tag: String
        let label: String
        var id: String { tag }
    }

    let title: String
    let options: [Option]
    /// False for the one group that holds a saved reader this Mac no longer offers, kept only so the menu can name it.
    var offered = true
    /// True for a group of readers that send pages away while Settings › General › "Keep pages on this Mac" is on:
    /// shown, so a reader already chosen keeps its name, but not selectable, as in the Settings Reader menu (S-343).
    var grayed = false
    var id: String { title }

    /// Whether `tag` is a reader these groups offer, the test the wizard's Continue and the Start button make.
    static func offers(_ tag: String, in sections: [ScannedPDFReaderSection]) -> Bool {
        sections.contains { $0.offered && !$0.grayed && $0.options.contains { $0.tag == tag } }
    }

    /// Whether `tag` is listed only in a grayed group: "Keep pages on this Mac" is what stops it.
    static func grayedOffMac(_ tag: String, in sections: [ScannedPDFReaderSection]) -> Bool {
        sections.contains { $0.grayed && $0.options.contains { $0.tag == tag } }
    }

    /// Settings › General › "Keep pages on this Mac", as the Settings Reader menu reads it (`ReaderChoice.grayOffMac`).
    @MainActor static func pagesStayOnMac() -> Bool {
        ReaderChoice.grayOffMac(staysOnMac: SettingsLayerStore.shared.resolver(for: nil).resolve(.staysOnMac).value.bool == true)
    }

    /// The readers this Mac can use now, grouped as the Settings Reader menu groups them: on this Mac, by subscription,
    /// by API key. Cloud models appear only for a provider with a saved key, and the gateway only once it is set up as a
    /// run reads it (`GatewayConfig.customFromDefaults`); the subscription and cloud groups are grayed while pages stay
    /// on this Mac (`grayOffMac`). `current` is kept in the menu even when it is no longer available, so the menu can
    /// show what is chosen.
    @MainActor static func available(current: String, keyed: Set<LLMProvider>,
                                     installed: (ManagedOCRModel) -> Bool = { ManagedLocalOCR.shared.state($0) == .installed },
                                     grayOffMac: Bool = pagesStayOnMac(),
                                     defaults d: UserDefaults = .standard) -> [ScannedPDFReaderSection] {
        let gatewayURL = d.string(forKey: DefaultsKeys.gatewayBaseURL) ?? ""
        let gatewayModel = d.string(forKey: DefaultsKeys.gatewayModelID) ?? ""
        let gatewaySet = !GatewayConfig.normalizedBaseURL(gatewayURL).isEmpty && !gatewayModel.isEmpty
        let gatewayLocal = GatewayConfig.customReadsOnThisMac(localModel: d.bool(forKey: DefaultsKeys.gatewayLocalModel),
                                                              baseURL: gatewayURL)
        let gatewayName = (d.string(forKey: DefaultsKeys.gatewayDisplayName)).flatMap { $0.isEmpty ? nil : $0 } ?? "Gateway"
        let tool = LocalAgentTool(rawValue: d.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude

        var mac: [Option] = ManagedOCRModel.allCases.filter { $0.canBeDefaultReader && installed($0) }
            .map { Option(tag: ReaderChoice.managed($0).tag, label: $0.pick.displayName) }
        mac.append(Option(tag: ReaderChoice.appleVision.tag, label: "Apple Vision (on this Mac)"))
        if d.bool(forKey: DefaultsKeys.offerExperimentalRoutes) {
            mac.append(Option(tag: ReaderChoice.onDevice.tag, label: "macOS on-device model (experimental)"))
        }
        if gatewaySet && gatewayLocal {
            mac.append(Option(tag: ReaderChoice.gateway.tag, label: "\(gatewayName) (local server on this Mac)"))
        }
        let subscription = [Option(tag: ReaderChoice.localAgent.tag, label: "\(tool.displayName) on its own sign-in")]
        var cloud: [Option] = []
        if gatewaySet && !gatewayLocal {
            cloud.append(Option(tag: ReaderChoice.gateway.tag, label: "\(gatewayName) (gateway)"))
        }
        for p in LLMProvider.allCases where p != .appleVision && keyed.contains(p) {
            cloud += p.models.map { Option(tag: ReaderChoice.direct(p, $0.id).tag, label: "\(p.rawValue) · \($0.displayName)") }
        }

        var sections = [
            ScannedPDFReaderSection(title: "This Mac — free, offline", options: mac),
            ScannedPDFReaderSection(title: "Subscription — no per-page fee", options: subscription, grayed: grayOffMac),
        ]
        if !cloud.isEmpty {
            sections.append(ScannedPDFReaderSection(title: "Cloud API — pay per page", options: cloud, grayed: grayOffMac))
        }
        if !sections.contains(where: { $0.options.contains { $0.tag == current } }) {
            sections.append(ScannedPDFReaderSection(title: "No longer available",
                                                    options: [Option(tag: current, label: unavailableLabel(current))],
                                                    offered: false))
        }
        return sections
    }

    /// Providers with a saved key, the same test the Settings window makes. Reads the Keychain, so call it on appear,
    /// never while drawing.
    static func keyedProviders() -> Set<LLMProvider> {
        Set(LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) })
    }

    /// Offered sections from `base`, plus a fallback section when `selected` is non-empty and not among them.
    static func sections(including selected: String, base: [ScannedPDFReaderSection]) -> [ScannedPDFReaderSection] {
        var sections = base.filter(\.offered)
        if !selected.isEmpty, !sections.contains(where: { $0.options.contains { $0.tag == selected } }) {
            sections.append(ScannedPDFReaderSection(title: "No longer available",
                                                    options: [Option(tag: selected, label: unavailableLabel(selected))],
                                                    offered: false))
        }
        return sections
    }

    private static func unavailableLabel(_ tag: String) -> String {
        switch ReaderChoice(tag: tag) {
        case .managed(let m):
            return m.canBeDefaultReader ? "\(m.pick.displayName) — not downloaded" : "\(m.pick.displayName) — not offered as a reader"
        case .direct(let p, let id) where p != .appleVision:
            guard let model = p.models.first(where: { $0.id == id }) else { return "\(p.rawValue) · \(id) — no longer offered" }
            return "\(p.rawValue) · \(model.displayName) — add its key in Settings › APIs"
        case .gateway: return "Gateway — set it up in Settings › Advanced"
        case .onDevice: return "macOS on-device model — experimental readers are off"
        default: return "A reader this Mac no longer offers"
        }
    }
}
