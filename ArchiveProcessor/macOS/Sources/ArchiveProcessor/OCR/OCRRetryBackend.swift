import Foundation

/// A reader chosen for one pass through the failed files. Settings and the run's original snapshot stay independent.
struct OCRRetryBackend: Identifiable, Sendable {
    enum Group: String, CaseIterable {
        case local = "This Mac"
        case subscription = "Subscription"
        case api = "Cloud API"
    }

    let id: String
    let name: String
    let group: Group
    var provider: LLMProvider
    var model: LLMModel
    var apiKey = ""
    var gateway: GatewayConfig?
    var agent: LocalAgentConfig?

    func applying(to original: SessionProcessingConfig) -> SessionProcessingConfig {
        var retry = original
        retry.provider = provider
        retry.model = model
        retry.apiKey = apiKey
        retry.thinkingLevel = .low
        retry.gateway = gateway
        retry.gatewayUpstreamProvider = nil
        retry.localAgent = agent
        retry.visionTextLLM = nil
        retry.cascade = .off
        retry.pageReaders = .empty
        retry.institutionalComputeImport = nil
        return retry
    }

    @MainActor static func available(
        original: SessionProcessingConfig?, staysOnMac: Bool, hasMonthlyLimit: Bool,
        defaults: UserDefaults = .standard, managedRoot: URL = LocalModelSupervisor.defaultRoot
    ) -> [Self] {
        var choices = ManagedOCRModel.allCases.compactMap { model -> Self? in
            guard original?.gateway?.managedOCR != model,
                  let gateway = GatewayConfig.managed(model, defaults, root: managedRoot) else { return nil }
            return Self(id: model.rawValue, name: model.model.name, group: .local,
                        provider: .anthropic, model: gateway.asLLMModel(), gateway: gateway)
        }
        // Every downloaded model that can read an image is offered, Gemma 3 12B included.
        if original?.gateway?.managedModel != LocalModelSupervisor.gemma3_12b.repo,
           let gateway = GatewayConfig.managedGemma(root: managedRoot) {
            choices.append(Self(id: gateway.modelID, name: gateway.displayName, group: .local,
                                provider: .anthropic, model: gateway.asLLMModel(), gateway: gateway))
        }
        for model in LLMProvider.appleVision.models {
            // The macOS on-device model was not helpful on failed pages (owner, 2026-12-15, Round 5), so it is not offered.
            if model.id == OnDeviceModelClient.modelID { continue }
            if original?.provider == .appleVision && original?.model.id == model.id { continue }
            choices.append(Self(id: model.id, name: model.id == OnDeviceModelClient.modelID ? model.displayName : "Apple Vision", group: .local,
                                provider: .appleVision, model: model))
        }
        if let gateway = GatewayConfig.customFromDefaults(defaults),
           gateway.baseURL != original?.gateway?.baseURL || gateway.modelID != original?.gateway?.modelID,
           gateway.isLocalModel || (!staysOnMac && !GatewayConfig.storedKey(localModel: false, allowInteraction: false).isEmpty) {
            choices.append(Self(id: "gateway", name: "\(gateway.displayName) · \(gateway.modelID)",
                                group: gateway.isLocalModel ? .local : .api,
                                provider: .anthropic, model: gateway.asLLMModel(), gateway: gateway))
        }
        guard !staysOnMac else { return choices }
        var agent = LocalAgentConfig.configured(defaults)
        if let binary = LocalAgentClient.resolveBinaryPath(tool: agent.tool, override: agent.binaryPath),
           original?.localAgent?.tool != agent.tool || original?.localAgent?.modelOverride != agent.modelOverride {
            agent.binaryPath = binary
            agent.requiresSubscription = hasMonthlyLimit
            choices.append(Self(id: "subscription", name: "\(agent.tool.displayName) · \(agent.provenanceModelName)",
                                group: .subscription, provider: .anthropic,
                                model: LLMProvider.anthropic.models[0], agent: agent))
        }
        for provider in LLMProvider.allCases where provider != .appleVision {
            guard let key = KeychainHelper.load(account: provider.rawValue, allowInteraction: false), !key.isEmpty
            else { continue }
            for model in provider.models {
                if original?.gateway == nil, original?.localAgent == nil,
                   original?.provider == provider, original?.model.id == model.id { continue }
                if provider == .openrouter && OpenRouterRoute.unavailableSelection(model.id) != nil { continue }
                choices.append(Self(id: "\(provider.rawValue)|\(model.id)",
                                    name: "\(provider.rawValue) · \(model.displayName)", group: .api,
                                    provider: provider, model: model, apiKey: key))
            }
        }
        return choices
    }

    /// A failure a second try with the same reader can clear: a busy or rate-limited service, a timeout.
    static func isTransient(_ result: OCRResult) -> Bool {
        let code = result.errorCode ?? ""
        let message = (result.errorMessage ?? "").lowercased()
        return ["503", "429", "529"].contains(code) || OCRProcessor.isTimeoutError(result)
            || message.contains("high use") || message.contains("high demand") || message.contains("overloaded")
    }

    /// The reader the OCR Failures sheet selects first (W50.beta2-proc-r5-local-pipeline-parity): nil, the original
    /// reader, when every failure is transient; otherwise the strongest other reader on this Mac by measured handwriting
    /// score, then Gemma 3 12B, then Apple Vision. Subscriptions and paid services are never chosen for the user.
    static func defaultChoice(among backends: [Self], failures: [OCRResult?]) -> Self? {
        let results = failures.compactMap { $0 }
        if !results.isEmpty, results.allSatisfy(isTransient) { return nil }
        return backends.compactMap { b in localRank(b).map { (b, $0) } }.max { $0.1 < $1.1 }?.0
    }

    /// Ordered local-only fallback readers for a run on a managed local model: strongest installed local download
    /// first, Gemma 3 12B next, Apple Vision last. Empty when the run is not on a managed local model.
    @MainActor static func localFallbackOrder(
        for original: SessionProcessingConfig?,
        defaults: UserDefaults = .standard,
        managedRoot: URL = LocalModelSupervisor.defaultRoot
    ) -> [Self] {
        guard let original, original.localAgent == nil, original.gateway?.managedOCR != nil else { return [] }
        return available(original: original, staysOnMac: true, hasMonthlyLimit: false,
                         defaults: defaults, managedRoot: managedRoot)
            .filter { $0.group == .local }
            .compactMap { b in localRank(b).map { (b, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    /// How strong a reader on this Mac is for a page the first one failed; nil for anything that leaves the Mac.
    static func localRank(_ b: Self) -> Double? {
        guard b.group == .local else { return nil }
        if let id = b.gateway?.managedOCR?.rawValue ?? b.gateway?.modelID,
           let pick = LocalModelRoute.pick(forModelID: id) { return 1000 + pick.handwrittenNES }
        if b.gateway?.managedModel == LocalModelSupervisor.gemma3_12b.repo { return 500 }
        return b.provider == .appleVision && b.gateway == nil ? 100 : nil
    }
}
