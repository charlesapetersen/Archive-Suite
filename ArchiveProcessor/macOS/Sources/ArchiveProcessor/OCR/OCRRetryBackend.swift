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
        for model in LLMProvider.appleVision.models {
            if model.id == OnDeviceModelClient.modelID && !OnDeviceModelClient.isAvailable { continue }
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
}
