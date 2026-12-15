import Foundation

// MARK: - Who segments a run (W36.seg-opt-review)
//
// `TaggingMode` answers who tags; `SegmentationApproach` answers who segments
// (execution-plans/segmentation/04-options-build.md Part 3 §1). This file joins the two, and holds the pure
// half of the review of flagged boundaries (§5): the gaps the user is asked about, their answers, and the
// classifications those make. The pipeline half is `OCRProcessor+WindowSegmentation.swift`.

/// How one run's boundaries are decided, from its tagging mode and its segmentation approach.
enum SegmentationPlan: Equatable, Sendable {
    /// No segment-based tagging (no tagging, or copy-source): the approach is not used. A run with collection
    /// segmentation on still gets the full review sheet, as before.
    case noTagging
    /// `automatic` + `manual`: the user segments in the full review sheet, which starts from the OCR model's own
    /// per-page tags, as the app did before the window segmenter. Decided by W36.seg-opt-review (2026-10-11),
    /// because §1 left it open: no screen exists where the user segments and the model then tags everything, so
    /// keeping the sheet the `automatic` mode always had is the one choice that removes no workflow.
    case perPageReview
    /// `autoDate` or `human` + `manual`: the user segments and tags in the combined window
    /// (`ManualSegmentTagView`), the model filling each date when `autoDate`.
    case manualWindow(autoDate: Bool)
    /// Any other approach: the window segmenter proposes, the user answers every flagged gap, and a full-batch
    /// review is available on request.
    case windows(SegmentationApproach)

    static func resolve(tagging: TaggingMode, approach: SegmentationApproach,
                        datingEnabled: Bool? = nil) -> SegmentationPlan {
        let dates = datingEnabled ?? tagging.legacyDatingEnabled
        switch tagging {
        case .copySource:
            return .noTagging
        case .none where !dates:
            return .noTagging
        case .none, .automatic:
            return approach.proposesBoundaries ? .windows(approach) : .perPageReview
        case .autoDate, .human:
            return approach.proposesBoundaries ? .windows(approach) : .manualWindow(autoDate: dates)
        }
    }

    /// Whether the user tags in the combined segment-and-tag window (and with auto dates when true), or nil when
    /// the run is already segmented and goes to the per-document tagging sheet. Live Capture's pre-grouped runs
    /// keep what they always did whatever the approach: `human` in the combined window, `autoDate` on the
    /// phone's groups as they are.
    func combinedWindow(tagging: TaggingMode, preGrouped: Bool, datingEnabled: Bool? = nil) -> Bool? {
        let dates = datingEnabled ?? tagging.legacyDatingEnabled
        if preGrouped { return tagging.isManual && !dates ? false : nil }
        if case .manualWindow(let autoDate) = self { return autoDate }
        return nil
    }

    /// The OCR model's own per-page segmentation is what this plan starts from (only then do its context
    /// options, such as sending the previous page's image, matter).
    var usesPerPageClassifier: Bool { self == .perPageReview }

    /// The full review sheet offers New document / Continuation.
    var reviewShowsDocumentClasses: Bool {
        switch self {
        case .perPageReview, .windows: return true
        case .noTagging, .manualWindow: return false
        }
    }
}

// MARK: - The flagged pass

/// The user's answer to one flagged gap (§5): Split makes page n+1 start a document, Join makes it continue
/// page n. The sheet asks only that, without the model's proposal (W46.seg-check-blind).
enum FlaggedGapAnswer: String, Sendable, Codable, CaseIterable {
    case split, join

    var decision: GapDecision { self == .split ? .new : .continue }

    init(_ decision: GapDecision) { self = decision == .new ? .split : .join }
}

/// An answer as a saved run holds it. A run saved before W46.seg-check-blind can hold `keep`, which accepted the
/// proposal; it resolves to the answer that proposal gives, so a resumed run does not ask again.
enum SavedGapAnswer: String, Sendable, Codable, Equatable {
    case split, join, keep

    init(_ answer: FlaggedGapAnswer) { self = answer == .split ? .split : .join }

    func answer(proposed: GapDecision) -> FlaggedGapAnswer {
        switch self {
        case .split: return .split
        case .join: return .join
        case .keep: return FlaggedGapAnswer(proposed)
        }
    }
}

/// One page in a flagged gap's context, indexed in the run's retained page order.
struct FlaggedContextPage: Identifiable, Equatable, Sendable {
    let id: Int
    let url: URL
    let rotation: Int
}

/// One flagged gap as the pass shows it, with up to three pages on each side.
struct FlaggedGapItem: Identifiable, Equatable, Sendable {
    /// The gap's index in the run's page list (`WindowStagePages`), between `pages[id]` and `pages[id + 1]`.
    let id: Int
    let leftURL: URL
    let rightURL: URL
    let leftRotation: Int
    let rightRotation: Int
    let proposal: GapDecision
    let confidence: Double
    let cue: String
    var answer: FlaggedGapAnswer?
    var contextPages: [FlaggedContextPage] = []

    /// Isolated-pair tools (the old timing packs) have no surrounding page inventory.
    var displayedPages: [FlaggedContextPage] {
        contextPages.isEmpty ? [FlaggedContextPage(id: id, url: leftURL, rotation: leftRotation),
                               FlaggedContextPage(id: id + 1, url: rightURL, rotation: rightRotation)] : contextPages
    }

    var decision: GapDecision? { answer?.decision }
}

/// The pages a run's windows cover: every file not removed, in run order, with its job index.
struct WindowStagePages: Equatable, Sendable {
    let fileIndices: [Int]
    let urls: [URL]
    let photoKinds: [PhotoKind?]
}

enum FlaggedReview {
    /// The gaps to ask about, in run order, with any answer already recorded for this run (`prior`, keyed by
    /// the path of the page after the gap, so a resume that sees the same pages does not ask again).
    static func items(proposals: [GapProposal], pages: WindowStagePages, rotations: [Int],
                      prior: [String: SavedGapAnswer] = [:]) -> [FlaggedGapItem] {
        proposals.filter { $0.flagged && !$0.fixed && $0.gap + 1 < pages.urls.count }.map { p in
            FlaggedGapItem(id: p.gap, leftURL: pages.urls[p.gap], rightURL: pages.urls[p.gap + 1],
                           leftRotation: p.gap < rotations.count ? rotations[p.gap] : 0,
                           rightRotation: p.gap + 1 < rotations.count ? rotations[p.gap + 1] : 0,
                           proposal: p.decision, confidence: p.confidence, cue: p.cue,
                           answer: prior[pages.urls[p.gap + 1].path]?.answer(proposed: p.decision),
                           contextPages: (max(0, p.gap - 2)..<min(pages.urls.count, p.gap + 4)).map { k in
                               FlaggedContextPage(id: k, url: pages.urls[k],
                                                  rotation: k < rotations.count ? rotations[k] : 0)
                           })
        }
    }

    /// "Done" is enabled only when every flagged gap has an answer: the figures assume each one is checked.
    static func isComplete(_ items: [FlaggedGapItem]) -> Bool { items.allSatisfy { $0.answer != nil } }

    /// The answers to record in the run's manifest, keyed as `items(prior:)` reads them.
    static func answersByPage(_ items: [FlaggedGapItem]) -> [String: SavedGapAnswer] {
        Dictionary(items.compactMap { i in i.answer.map { (i.rightURL.path, SavedGapAnswer($0)) } },
                   uniquingKeysWith: { $1 })
    }

    /// Each page's classification, from the proposals and the user's answers: a label photo stays a label, the
    /// first page and every page after a `new` gap starts a document, any other page continues one.
    static func classifications(proposals: [GapProposal], photoKinds: [PhotoKind?],
                                answers: [FlaggedGapItem]) -> [DocumentClassification] {
        let byGap = Dictionary(answers.compactMap { i in i.decision.map { (i.id, $0) } }, uniquingKeysWith: { $1 })
        let decisions = Dictionary(proposals.map { ($0.gap, byGap[$0.gap] ?? $0.decision) },
                                   uniquingKeysWith: { $1 })
        return photoKinds.indices.map { k in
            switch photoKinds[k] {
            case .box: return .boxLabel
            case .folder: return .folderLabel
            case nil:
                guard k > 0 else { return .documentStart }
                return (decisions[k - 1] ?? .new) == .new ? .documentStart : .documentContinuation
            }
        }
    }

    /// The run's count line (§5): "37 checked, 6 changed". Kept in memory only and never sent anywhere.
    static func summary(_ items: [FlaggedGapItem]) -> String? {
        guard !items.isEmpty else { return nil }
        let changed = items.filter { $0.answer != nil && $0.decision != $0.proposal }.count
        return "\(items.count) boundar\(items.count == 1 ? "y" : "ies") checked, \(changed) changed"
    }

    /// The note at the top of the skim (§5), from the shipped figures: "About 1 in 120 pages may still be
    /// wrong without having been flagged; a skim catches them."
    /// Beside a partner only the gaps where the two disagree were flagged, and no figure was measured for the pair.
    static func skimNote(_ approach: SegmentationApproach, partner: SegmentationApproach? = nil,
                         options: SegmentationOptions?) -> String {
        if let partner {
            let name = options?.approach(partner)?.label ?? partner.rawValue
            return "Only the boundaries where \(name) disagreed were flagged. Where both models are wrong together "
                + "nothing was flagged, so skim every boundary."
        }
        guard let f = options?.approach(approach)?.figures?.test else {
            return "Some boundaries may still be wrong without having been flagged; a skim catches them."
        }
        guard f.unflaggedErrorsPer500Pages > 0 else {
            return "No unflagged errors were found in \(f.pages) test pages, but your material may differ; a skim catches them."
        }
        let oneIn = SegmentationRow.twoSignificant(500 / f.unflaggedErrorsPer500Pages)
        return "About 1 in \(oneIn) pages may still be wrong without having been flagged; a skim catches them."
    }
}

// MARK: - Transports for a run

/// The connection chosen for Claude's windows, independent of the preference used to choose it at Start.
enum ClaudeWindowRoute: String, Codable, Sendable {
    case plan, unverifiedClaudeCode, anthropicAPI, openRouter

    var usesCLI: Bool { self == .plan || self == .unverifiedClaudeCode }
}

enum WindowStageTransport {
    struct Missing: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    private enum Route {
        case api, claudeCLI, codexCLI, chatGPTPlan, claudeThroughOpenRouter, local
    }

    private static func route(for provider: WindowProvider, in spec: ApproachSpec,
                              hasKey: (WindowProvider) -> Bool, hasClaudeCLI: Bool, claude: ClaudeRoute,
                              hasChatGPTPlan: Bool, hasCodexCLI: Bool, chatGPT: ChatGPTRoute,
                              boundClaude: ClaudeWindowRoute? = nil) -> Result<Route, Missing> {
        if provider == .local { return .success(.local) }
        let keyed = hasKey(provider)
        if provider == .anthropic, let boundClaude {
            switch boundClaude {
            case .plan, .unverifiedClaudeCode:
                return hasClaudeCLI ? .success(.claudeCLI)
                    : .failure(Missing(description: "Restore the saved Claude Code connection to resume segmentation."))
            case .anthropicAPI:
                return keyed ? .success(.api)
                    : .failure(Missing(description: "Restore the Anthropic API key to resume segmentation."))
            case .openRouter:
                return hasKey(.openrouter) ? .success(.claudeThroughOpenRouter)
                    : .failure(Missing(description: "Restore the OpenRouter API key to resume Claude segmentation."))
            }
        }
        if provider == .anthropic, hasClaudeCLI, claude == .plan || !keyed {
            return .success(.claudeCLI)
        }
        if provider == .openai {
            switch chatGPT.resolve(hasAPIKey: keyed, hasAppSignIn: hasChatGPTPlan, hasCodexCLI: hasCodexCLI) {
            case .apiKey: return .success(.api)
            case .plan: return .success(.chatGPTPlan)
            case .codexCLI: return .success(.codexCLI)
            case nil where chatGPT == .codexCLI:
                return .failure(Missing(description: CodexWindowTransport.binaryMissing))
            case nil where chatGPT == .plan && keyed:
                return .failure(Missing(description:
                    "ChatGPT is set to go by your ChatGPT plan, but ChatGPT is not signed in. Sign in with ChatGPT, or choose By API key."))
            case nil: break
            }
        }
        if keyed { return .success(.api) }

        let includesChatGPT = spec.voters.contains { $0.provider == .openai }
        switch provider {
        case .anthropic:
            // Claude can use OpenRouter outside the mix, which keeps both voters on their own keys or plans.
            if !includesChatGPT, hasKey(.openrouter) { return .success(.claudeThroughOpenRouter) }
            return .failure(Missing(description: includesChatGPT
                ? "Claude needs an Anthropic API key or a signed-in claude."
                : "Claude needs an Anthropic API key, an OpenRouter API key or a signed-in claude."))
        case .gemini: return .failure(Missing(description: "Gemini needs an API key."))
        case .openrouter: return .failure(Missing(description: "GLM-5.3 Flash needs an OpenRouter API key."))
        case .openai: return .failure(Missing(description: "ChatGPT needs an OpenAI API key, Codex as your reader, or a ChatGPT sign-in in Settings › Advanced."))
        case .local: return .success(.local)
        }
    }

    static func selectedClaudeRoute(in spec: ApproachSpec, routes: SegmentationRoutes) -> ClaudeWindowRoute? {
        switch route(for: .anthropic, in: spec, hasKey: routes.hasKey,
                     hasClaudeCLI: routes.hasClaudeCLI, claude: routes.claudeRoute,
                     hasChatGPTPlan: routes.hasChatGPTPlan, hasCodexCLI: routes.hasCodexCLI,
                     chatGPT: routes.chatGPTRoute) {
        case .success(.claudeCLI):
            return routes.claudeBilling == .subscription ? .plan : .unverifiedClaudeCode
        case .success(.api): return .anthropicAPI
        case .success(.claudeThroughOpenRouter): return .openRouter
        default: return nil
        }
    }

    @MainActor
    static func claudeRouteAtStart(in spec: ApproachSpec) -> ClaudeWindowRoute? {
        guard spec.voters.contains(where: { $0.provider == .anthropic }) else { return nil }
        let binary = ClaudeCLIBilling.binaryPath()
        var routes = SegmentationRoutes.current()
        routes.hasClaudeCLI = binary != nil
        // The chooser already displays this sign-in category. Recheck it before sending any windows.
        routes.claudeBilling = ClaudeCLIUsage.shared.billing(for: binary)
        return selectedClaudeRoute(in: spec, routes: routes)
    }

    /// Use the same routing rules before spending on OCR, from the view's credential snapshot.
    static func credentialIssue(_ spec: ApproachSpec, routes: SegmentationRoutes) -> Missing? {
        for voter in spec.voters {
            if case .failure(let missing) = route(
                for: voter.provider, in: spec, hasKey: routes.hasKey,
                hasClaudeCLI: routes.hasClaudeCLI, claude: routes.claudeRoute,
                hasChatGPTPlan: routes.hasChatGPTPlan, hasCodexCLI: routes.hasCodexCLI, chatGPT: routes.chatGPTRoute
            ) { return missing }
        }
        return nil
    }

    /// The transport for an approach's voters, from what the user has: by API key where there is one, else Claude
    /// through the user's own `claude` and ChatGPT through the app sign-in or the explicitly selected Codex CLI.
    /// `gate` meters and pauses the subscription Claude calls.
    static func make(_ spec: ApproachSpec, keys: [WindowProvider: String], claudeBinary: String?,
                     route: ClaudeRoute = .apiKey, claudeBilling: ClaudeCLIBilling = .unknown,
                     chatGPT: ChatGPTAuth? = nil, chatGPTRoute: ChatGPTRoute = .apiKey, codexBinary: String? = nil,
                     gate: PlanRunGate? = nil, checkClaudeBilling: Bool = false, http: APIWindowTransport.HTTP? = nil,
                     localConnection: LocalSegmenter.Connection? = nil,
                     localProbe: (@Sendable (String) async throws -> [String])? = nil,
                     boundClaude: ClaudeWindowRoute? = nil, requiredProviders: Set<WindowProvider>? = nil)
        -> Result<any WindowTransport, Missing> {
        var routes: [WindowProvider: any WindowTransport] = [:]
        var api = APIWindowTransport(keys: keys.filter { !$0.value.isEmpty })
        if let http { api.http = http }
        for voter in spec.voters where routes[voter.provider] == nil {
            let provider = voter.provider
            guard requiredProviders?.contains(provider) != false else { continue }
            switch Self.route(for: provider, in: spec, hasKey: { !(keys[$0] ?? "").isEmpty },
                              hasClaudeCLI: claudeBinary != nil, claude: route,
                              hasChatGPTPlan: chatGPT != nil, hasCodexCLI: codexBinary != nil, chatGPT: chatGPTRoute,
                              boundClaude: boundClaude) {
            case .success(.local):
                guard let localConnection else {
                    return .failure(Missing(description: LocalSegmenter.missingRunConnection))
                }
                var transport = LocalWindowTransport(baseURL: localConnection.baseURL, modelID: localConnection.modelID,
                                                     managedRevision: localConnection.managedRevision)
                if let http { transport.http = http }
                if let localProbe { transport.probe = localProbe }
                routes[provider] = transport
            case .success(.claudeCLI):
                if let claudeBinary {
                    routes[provider] = LocalAgentWindowTransport(binaryPath: claudeBinary, billing: claudeBilling,
                                                                gate: claudeBilling == .subscription ? gate : nil,
                                                                checkBilling: checkClaudeBilling)
                }
            case .success(.codexCLI):
                if let codexBinary {
                    routes[provider] = CodexWindowTransport(binaryPath: codexBinary)
                }
            case .success(.chatGPTPlan):
                if let chatGPT {
                    var transport = ChatGPTPlanWindowTransport(auth: chatGPT)
                    if let http { transport.http = http }
                    routes[provider] = transport
                }
            case .success(.api): routes[provider] = api
            case .success(.claudeThroughOpenRouter): routes[provider] = OpenRouterClaudeWindowTransport(api: api)
            case .failure(let missing): return .failure(missing)
            }
        }
        return .success(RoutingWindowTransport(routes: routes))
    }

    /// Reads credentials and resolves the selected CLI. Never call it from a view body.
    static func current(_ spec: ApproachSpec, defaults: UserDefaults = .standard,
                        claudeBinary: String?, claudeBilling: ClaudeCLIBilling, claudeRoute: ClaudeRoute,
                        chatGPTRoute requestedChatGPTRoute: ChatGPTRoute? = nil,
                        allowChatGPTPlanFallback: Bool = true,
                        gate: PlanRunGate? = nil, checkClaudeBilling: Bool = false,
                        boundClaude: ClaudeWindowRoute? = nil, localConnection: LocalSegmenter.Connection?,
                        requiredProviders: Set<WindowProvider>)
        -> Result<any WindowTransport, Missing> {
        // The model on this Mac must be the shipped one or carry the training kit's manifest (W46.kit-gate).
        if requiredProviders.contains(.local), let localConnection,
           let why = LocalSegmenter.refusal(modelID: localConnection.modelID) {
            return .failure(Missing(description: why))
        }
        let chatGPTRoute = requestedChatGPTRoute ?? ChatGPTRoute.stored(defaults)
        var keys: [WindowProvider: String] = [:]
        for p in requiredProviders where p != .openai || chatGPTRoute != .codexCLI {
            if p == .anthropic, let boundClaude, boundClaude != .anthropicAPI { continue }
            guard let account = p.keychainAccount else { continue }
            keys[p] = KeychainHelper.load(account: account.rawValue) ?? ""
        }
        // Claude's windows with no Anthropic key may go through OpenRouter (W41.app-openrouter-claude): read its key.
        if requiredProviders.contains(.anthropic), keys[.openrouter] == nil,
           boundClaude == .openRouter || (boundClaude == nil && keys[.anthropic]?.isEmpty == true) {
            keys[.openrouter] = KeychainHelper.load(account: LLMProvider.openrouter.rawValue) ?? ""
        }
        return make(spec, keys: keys,
                    claudeBinary: claudeBinary, route: claudeRoute, claudeBilling: claudeBilling,
                    chatGPT: requiredProviders.contains(.openai)
                        && (chatGPTRoute == .plan || (chatGPTRoute == .apiKey && allowChatGPTPlanFallback))
                        && ChatGPTAuth.shared.isSignedIn ? ChatGPTAuth.shared : nil,
                    chatGPTRoute: chatGPTRoute,
                    codexBinary: requiredProviders.contains(.openai) && chatGPTRoute == .codexCLI
                        ? CodexWindowTransport.binaryPath(defaults) : nil,
                    gate: gate, checkClaudeBilling: checkClaudeBilling,
                    localConnection: localConnection,
                    boundClaude: boundClaude, requiredProviders: requiredProviders)
    }
}
