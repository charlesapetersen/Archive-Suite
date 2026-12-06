import Foundation

// MARK: - The approach chooser's rows (W36.seg-opt-chooser)

/// What the user has that an approach's voters can run on. Read once by the view (the Keychain is never read in a
/// view body) and passed in, so the row text is a pure function the headless test can drive.
struct SegmentationRoutes: Equatable, Sendable {
    var hasAnthropicKey = false
    var hasGeminiKey = false
    var hasOpenAIKey = false
    var hasOpenRouterKey = false
    var hasClaudeCLI = false
    var hasCodexCLI = false
    var claudeBilling: ClaudeCLIBilling = .unknown
    /// Which way Claude goes when both an Anthropic key and `claude` exist (W36.seg-opt-subscription).
    var claudeRoute: ClaudeRoute = .apiKey
    /// The signed-in ChatGPT account (Sign in with ChatGPT), or nil (W36.seg-opt-siwc).
    var chatGPTAccount: String?
    /// A ChatGPT registration is saved whose tokens went bad: offer to forget it, so another account can sign in.
    var chatGPTStale = false
    /// How the user wants ChatGPT to propose document breaks.
    var chatGPTRoute: ChatGPTRoute = .apiKey
    /// The plan's share, measured on this account by earlier runs.
    var planCalibration = PlanCalibrationStore()
    /// This Mac's memory, which decides whether the model on this Mac is recommended (W41.app-local-seg).
    var memoryGB: Double = LocalModelRoute.thisMacMemoryGB
    /// The online approach the 2B on this Mac is checked against, or nil (`SegmentationApproach.storedLocalPartner`).
    var localPartner: SegmentationApproach?
    /// W46.training-optout-run: the general layer's "pages must not train" switch and the keys and plans the user says
    /// do not train (`SettingsResources.trainingOff`), which the default segmenter is picked under.
    var noTraining = false
    var trainingOff: Set<String> = []
    /// W50.rc-local-seg-gate: why the local 2B model cannot run yet (e.g., default weights not yet published on
    /// Hugging Face), or nil when available. Populated live by `current(_:)`.
    var localModelUnavailableReason: String? = nil

    static let none = SegmentationRoutes()

    /// The CLI's sign-in is separate from the direct Anthropic key saved in Processor.
    var claudeUsesCLI: Bool { hasClaudeCLI && (!hasAnthropicKey || claudeRoute == .plan) }

    func withClaudeBilling(_ billing: ClaudeCLIBilling) -> Self {
        var routes = self
        routes.claudeBilling = billing
        return routes
    }

    /// W41.app-openrouter-claude: Claude's windows go through OpenRouter, on Anthropic's own endpoint: no Anthropic key
    /// and no `claude`, but an OpenRouter key. Not in the mix (`canRun(_:approach:)`): its ChatGPT half is GPT-6.1 Sol
    /// through Codex, not a measured OpenRouter route, so the mix stays on the keys and plans. Claude as the 2B's
    /// partner is Claude alone, so it may.
    var claudeThroughOpenRouter: Bool { !hasAnthropicKey && !hasClaudeCLI && hasOpenRouterKey }
    /// The route is the user's to choose only when both exist.
    var offersClaudeRouteChoice: Bool { hasClaudeCLI && hasAnthropicKey }
    var hasChatGPTPlan: Bool { chatGPTAccount != nil }
    private var resolvedChatGPTRoute: ChatGPTRoute? {
        chatGPTRoute.resolve(hasAPIKey: hasOpenAIKey, hasAppSignIn: hasChatGPTPlan, hasCodexCLI: hasCodexCLI)
    }
    var chatGPTByPlan: Bool { resolvedChatGPTRoute == .plan }
    var chatGPTUsesCodex: Bool { resolvedChatGPTRoute == .codexCLI }

    /// Reads the Keychain and looks for the CLIs. Never call it from a view body.
    static func current(_ defaults: UserDefaults = .standard,
                        chatGPTRoute requestedChatGPTRoute: ChatGPTRoute? = nil,
                        localModelID: String? = nil) -> SegmentationRoutes {
        // The path override belongs to whichever CLI the OCR backend uses; it names `claude` only when that is it.
        let chatGPTRoute = requestedChatGPTRoute ?? ChatGPTRoute.stored(defaults)
        let chatGPT = chatGPTRoute == .codexCLI ? nil : ChatGPTAuth.shared.store.load(allowInteraction: false)
        return SegmentationRoutes(
            hasAnthropicKey: KeychainHelper.exists(account: LLMProvider.anthropic.rawValue),
            hasGeminiKey: KeychainHelper.exists(account: LLMProvider.gemini.rawValue),
            hasOpenAIKey: KeychainHelper.exists(account: LLMProvider.openai.rawValue),
            hasOpenRouterKey: KeychainHelper.exists(account: LLMProvider.openrouter.rawValue),
            hasClaudeCLI: ClaudeCLIBilling.binaryPath(defaults) != nil,
            hasCodexCLI: CodexWindowTransport.binaryPath(defaults) != nil,
            claudeRoute: ClaudeRoute.stored(defaults),
            chatGPTAccount: chatGPT?.isUsable == true ? (chatGPT?.email ?? "ChatGPT account") : nil,
            chatGPTStale: chatGPT?.isUsable == false,
            chatGPTRoute: chatGPTRoute,
            planCalibration: PlanCalibrationStore.load(defaults),
            localPartner: SegmentationApproach.storedLocalPartner(defaults),
            localModelUnavailableReason: LocalSegmenter.refusal(modelID: localModelID ?? LocalSegmenter.modelID(defaults)))
    }

    /// `current()` for the views that show the chooser: once the keys are read, an unsaved approach is
    /// preselected from them (`SegmentationApproach.preselect`, W41.app-seg-default). Never from a view body.
    @MainActor
    static func currentPreselecting(_ defaults: UserDefaults = .standard) -> SegmentationRoutes {
        var routes = current(defaults)
        let general = SettingsLayerStore.shared.resolver(for: nil)
        routes.noTraining = general.resolve(.noTraining).value.bool ?? false
        routes.trainingOff = Set(general.resolve(.trainingOff).value.strings ?? [])
        SegmentationApproach.preselect(routes, defaults: defaults)
        return routes
    }

    func hasKey(_ p: WindowProvider) -> Bool {
        switch p {
        case .anthropic: return hasAnthropicKey
        case .gemini: return hasGeminiKey
        case .openai: return hasOpenAIKey
        case .openrouter: return hasOpenRouterKey
        case .local: return false   // needs none
        }
    }

    /// A voter can run by API key, Claude through the user's own `claude`, ChatGPT through the user's ChatGPT plan,
    /// and the model on this Mac when its configured weights are available (W50.rc-local-seg-gate).
    func canRun(_ p: WindowProvider) -> Bool {
        if p == .openai { return resolvedChatGPTRoute != nil }
        return (p == .local && localModelUnavailableReason == nil)
            || hasKey(p)
            || (p == .anthropic && hasClaudeCLI)
    }

    /// `canRun(_:)` for one approach's voter: Claude outside the mix also runs on an OpenRouter key
    /// (`claudeThroughOpenRouter`).
    func canRun(_ p: WindowProvider, approach: SegmentationApproach) -> Bool {
        canRun(p) || (p == .anthropic && approach != .mix && claudeThroughOpenRouter)
    }
}

/// One approach's row, scaled to the run: the five figures of Part 3 §3 and the cost of §4, as the user reads
/// them. Built only from `options.json`'s `figures.test` and cost, so the app never shows a number the bench did
/// not measure (`execution-plans/segmentation/04-options-build.md` Part 3 §3–4).
struct SegmentationRow: Equatable, Sendable {
    let approach: SegmentationApproach
    let label: String
    let pageCount: Int
    /// nil for manual, which proposes nothing.
    let rightWithNoChecking: String?
    let toCheck: String
    let rightAfterChecking: String
    let unshownErrors: String
    /// One line per way of paying, in order: dollars by API key, the share of the Claude plan, the ChatGPT plan.
    let costLines: [String]
    /// What qualifies the dollars: a scheduled price change, or prices read more than 90 days ago.
    let priceNotes: [String]
    /// The dollars this approach adds to the run by API key: 0 for manual, nil when it is paid by the plan only
    /// or cannot run (a run's total never includes an approach it cannot use).
    let apiDollars: Double?
    /// The same footnote on every row, built from the file.
    let footnote: String
    /// Why it cannot run, or nil. A row with a reason is shown greyed out.
    let unavailableReason: String?
    /// The providers whose key would make it runnable (offered through the key wizard).
    let missingKeys: [WindowProvider]
    /// What else the user should read before choosing it: for the model on this Mac, its Mac figures, whether this
    /// Mac's memory suits it, and where it learned.
    var notes: [String] = []
    var costUnconfirmed = false

    var canRun: Bool { unavailableReason == nil }

    /// The cost panes' one-line figure: $0 for manual, the dollars by API key, or "your plan" when only the
    /// user's own `claude` can run it.
    var costSummary: String {
        if !approach.proposesBoundaries { return CostEstimate.money(0) }
        if canRun && costUnconfirmed { return "billing unconfirmed" }
        if let d = apiDollars { return CostEstimate.money(d) }
        return canRun ? "your plan" : "—"
    }

    // MARK: Building

    /// - Parameters:
    ///   - pageCount: the pages the run will segment (`N`).
    ///   - today: the day the prices are judged against, in the user's own time zone (tests pass a fixed day).
    ///
    /// There is no batch figure: the engine sends every window interactively, so §4's "batch beside list" has
    /// nothing to describe until a batch route exists.
    static func make(_ approach: SegmentationApproach, options: SegmentationOptions, pageCount: Int,
                     routes: SegmentationRoutes, today: Date = Date(),
                     requiredProviders: Set<WindowProvider>? = nil) -> SegmentationRow {
        let n = max(0, pageCount)
        let entry = options.approach(approach)
        let label = entry?.label ?? approach.rawValue
        let footnote = footnote(options, figures: entry?.figures?.test)
        guard let entry, entry.available, let fig = entry.figures?.test else {
            return SegmentationRow(approach: approach, label: label, pageCount: n, rightWithNoChecking: nil,
                                   toCheck: "", rightAfterChecking: "", unshownErrors: "", costLines: [],
                                   priceNotes: [],
                                   apiDollars: nil, footnote: footnote,
                                   unavailableReason: entry?.reason ?? "Not measured yet.", missingKeys: [])
        }

        let checks = max(1, Int((fig.flaggedPer100Pages * Double(n) / 100).rounded()))
        let toCheck = approach.proposesBoundaries
            ? "about \(checks) boundar\(checks == 1 ? "y" : "ies") to check"
            : "about \(checks) boundar\(checks == 1 ? "y" : "ies") to judge"
        let unshown: String
        if fig.unflaggedErrors == 0 || fig.unflaggedErrorsPer500Pages <= 0 {
            unshown = "none in \(fig.pages) test pages"
        } else {
            unshown = "about 1 in \(twoSignificant(500 / fig.unflaggedErrorsPer500Pages)) pages"
        }

        // Which providers this approach needs, and which of them the user can reach.
        let providers = providerOrder(entry).filter { requiredProviders?.contains($0) != false }
        let missing = providers.filter { !routes.canRun($0, approach: approach) }
        let missingKeys = missing.filter {
            $0 != .local && !routes.hasKey($0) && ($0 != .openai || routes.chatGPTRoute != .codexCLI)
        }
        let reason: String?
        if missing.isEmpty {
            reason = nil
        } else if missing == [.local], let localReason = routes.localModelUnavailableReason {
            reason = localReason
        } else {
            reason = "Needs " + missing.map { needPhrase($0, approach: approach, routes: routes) }.joined(separator: " and ") + "."
        }

        let (lines, notes, dollars, costUnconfirmed) = approach.proposesBoundaries
            ? costLines(entry, pageCount: n, routes: routes, today: today, approach: approach,
                        requiredProviders: requiredProviders)
            : (["No cost"], [], 0, false)

        // The 2B checked against an online model (W46.seg-review-rule): the 2B's boundaries, the partner's cost, and
        // only the gaps where the two disagree to check. No figure was measured for the pair on the test boxes.
        if approach == .local, let partner = routes.localPartner {
            var alone = routes
            alone.localPartner = nil
            let other = make(partner, options: options, pageCount: n, routes: alone, today: today,
                             requiredProviders: requiredProviders)
            let why = [reason, other.unavailableReason.map { "Its second model, \(other.label): " + $0.prefix(1).lowercased() + $0.dropFirst() }]
                .compactMap { $0 }
            return SegmentationRow(
                approach: approach, label: "\(label), checked against \(other.label)", pageCount: n,
                rightWithNoChecking: fig.pagesExactNoReview.map { "about \(percent($0)) of pages" },
                toCheck: "only the boundaries where the two disagree (or one gave no answer): about 1 to 17 in every 100 pages on the seven "
                    + "boxes measured",
                rightAfterChecking: "not measured for the pair",
                unshownErrors: "not measured for the pair; where both are wrong together nothing is flagged",
                costLines: lines + other.costLines.map { "\(other.label): \($0)" },
                priceNotes: notes + other.priceNotes,
                apiDollars: why.isEmpty ? other.apiDollars : nil,
                footnote: footnote,
                unavailableReason: why.isEmpty ? nil : why.joined(separator: " "),
                missingKeys: missingKeys + other.missingKeys,
                notes: LocalSegmenter.notes(memoryGB: routes.memoryGB, mac: entry.mac, partner: other.label) + other.notes,
                costUnconfirmed: other.costUnconfirmed)
        }

        return SegmentationRow(
            approach: approach, label: label, pageCount: n,
            rightWithNoChecking: fig.pagesExactNoReview.map { "about \(percent($0)) of pages" },
            toCheck: toCheck,
            rightAfterChecking: "about \(percent(fig.pagesExactAfterReview)) of pages",
            unshownErrors: unshown, costLines: lines, priceNotes: notes,
            // An approach that cannot run adds nothing to a run's total; its row still shows what it would cost.
            apiDollars: reason == nil ? dollars : nil, footnote: footnote,
            unavailableReason: reason, missingKeys: missingKeys,
            notes: (entry.figuresNote.map { [$0] } ?? [])
                + (providers.contains(.local) ? LocalSegmenter.notes(memoryGB: routes.memoryGB, mac: entry.mac,
                                                                     onlineReachable: SegmentationOptions.partnerApproaches.contains {
                                                                         let a = $0
                                                                         return SegmentationRow.providers(a, options: options).allSatisfy { routes.canRun($0, approach: a) }
                                                                     }) : []),
            costUnconfirmed: costUnconfirmed)
    }

    /// Why the text-only Gemini window is the pick when Gemini is the only key, and what the image window buys over it:
    /// the two tie on the settings solver's paired comparison (seg-pair-ties.md), so the cheaper one is picked (owner,
    /// W46.seg-text-tier-default). The price is a ratio, which the 2027 doubling of both leaves as it is.
    static func geminiTierNote(_ approach: SegmentationApproach, options: SegmentationOptions) -> String? {
        guard approach == .gemini || approach == .geminiText,
              let text = options.approach(.geminiText), let image = options.approach(.gemini), text.available, image.available,
              let tf = text.figures?.test, let gf = image.figures?.test,
              let tc = text.cost?.total.listUSDPer1000Pages, let gc = image.cost?.total.listUSDPer1000Pages,
              gf.flaggedPer100Pages < tf.flaggedPer100Pages, tc > 0, gc / tc >= 1.5 else { return nil }
        let ratio = Int((gc / tc).rounded())
        let buys = String(format: "about %.0f fewer boundaries to check in every 100 pages", tf.flaggedPer100Pages - gf.flaggedPer100Pages)
            + ", at about " + (ratio == 2 ? "twice" : "\(ratio) times") + " the price"
        return approach == .geminiText
            ? "When Gemini is the only key, the app picks this one: it is as good as Gemini with the images within the "
                + "measurements' margin of error, for about half the price. Gemini with the images leaves \(buys)."
            : "Against Gemini on the text alone, the images leave \(buys). The two are as good within the measurements' "
                + "margin of error, so when Gemini is the only key the app picks the cheaper text alone."
    }

    static func all(options: SegmentationOptions, pageCount: Int, routes: SegmentationRoutes,
                    today: Date = Date()) -> [SegmentationRow] {
        SegmentationApproach.allCases.map {
            make($0, options: options, pageCount: pageCount, routes: routes, today: today)
        }
    }

    // MARK: Cost (Part 3 §4)

    /// The notional dollars of an approach's Claude windows for `pageCount` pages: what the plan's share is
    /// scaled by. nil when the approach has no Claude voter or the file has no figure.
    static func planNotionalUSD(_ approach: SegmentationApproach, options: SegmentationOptions?,
                                pageCount: Int) -> Double? {
        guard let tokens = options?.approach(approach)?.tokensPer1000Pages else { return nil }
        let claude = tokens.values.filter { t in
            WindowVoter.catalog.first(where: { $0.modelID == t.model })?.provider == .anthropic
        }.compactMap(\.subscriptionRouteNotionalUSDPer1000Pages)
        guard !claude.isEmpty else { return nil }
        return claude.reduce(0, +) * Double(max(0, pageCount)) / 1000
    }

    /// Each model priced on its own. A Claude model goes by the Claude plan when `claude` is installed and either
    /// there is no Anthropic key or the user chose the plan; every other model is priced by API key at list
    /// price, including one whose key the user does not have yet, so a greyed-out row still says what the key
    /// would cost. The plan line is the notional figure until a run has measured this account, then the share.
    /// ChatGPT by its plan has no meter an app can read (usage.md), so its line is the token figure and the notional
    /// API price of the same calls, labelled approximate, with "Using ChatGPT plan".
    private static func costLines(_ entry: SegmentationOptions.Approach, pageCount n: Int,
                                  routes: SegmentationRoutes, today: Date,
                                  approach: SegmentationApproach,
                                  requiredProviders: Set<WindowProvider>?) -> ([String], [String], Double?, Bool) {
        let models = (entry.cost?.perModel ?? [:]).sorted { $0.key < $1.key }
        let day = dayString(today)
        var apiList = 0.0, anyAPI = false
        var notes: [String] = []
        var planNotional = 0.0, anyPlan = false
        var chatGPTTokens = 0.0, chatGPTNotional = 0.0, anyChatGPTPlan = false
        var anyLocal = false
        var claudeCLIUSD = 0.0, claudeCLIKey = false, costUnconfirmed = false
        for (key, cost) in models {
            let tokens = entry.tokensPer1000Pages?[key]
            // problems() refuses a model outside the catalog, so this never skips in a shipped file.
            guard let provider = WindowVoter.catalog.first(where: { $0.modelID == tokens?.model })?.provider,
                  requiredProviders?.contains(provider) != false
            else { continue }
            // problems() refuses a price on a model on this Mac: it is never priced, only said to be free.
            if provider == .local {
                anyLocal = true
                continue
            }
            if provider == .anthropic, routes.claudeUsesCLI {
                let notional = (tokens?.subscriptionRouteNotionalUSDPer1000Pages ?? 0) * Double(n) / 1000
                switch routes.claudeBilling {
                case .subscription:
                    anyPlan = true
                    planNotional += notional
                case .apiKey:
                    claudeCLIKey = true
                    claudeCLIUSD += notional
                case .unknown:
                    costUnconfirmed = true
                }
                continue
            }
            if provider == .openai, routes.chatGPTByPlan || routes.chatGPTUsesCodex {
                anyChatGPTPlan = true
                chatGPTTokens += (tokens?.appTokensPer1000Pages ?? 0) * Double(n) / 1000
                chatGPTNotional += cost.listUSDPer1000Pages * Double(n) / 1000
                continue
            }
            anyAPI = true
            if provider == .anthropic, approach != .mix, routes.claudeThroughOpenRouter {
                notes.append("Claude: through your OpenRouter key on Anthropic's endpoint, at OpenRouter's listed price "
                             + "(until it is read, up to a tenth above Anthropic's, which this figure uses)")
            }
            var list = cost.listUSDPer1000Pages
            if let change = cost.priceChange {
                // `after_2026_12_31`: the old price holds through that day, the new one from the next.
                if day > change.date {
                    list = change.total.listUSDPer1000Pages
                } else {
                    notes.append("\(providerName(provider)): introductory price until \(longDate(change.date))")
                }
            }
            apiList += list * Double(n) / 1000
            if let read = cost.priceRead, let age = daysBetween(read, day), age > 90 {
                notes.append("\(providerName(provider)) prices as of \(longDate(read))")
            }
        }
        var lines: [String] = []
        if anyLocal { lines.append("none: it runs on this Mac") }
        if anyAPI { lines.append("about \(dollars(apiList)) by API key at list price") }
        if claudeCLIKey {
            lines.append("Claude Code API key: about \(dollars(claudeCLIUSD)) at list price")
        }
        if costUnconfirmed {
            lines.append("Claude Code billing could not be confirmed. Requests may incur charges.")
        }
        if anyPlan {
            if let share = routes.planCalibration.estimate(notionalUSD: planNotional),
               let date = routes.planCalibration.lastMeasured {
                lines.append("Claude plan: \(share); measured on your account, \(PlanShareText.measuredDate(date))")
            } else {
                lines.append("Claude plan: uses about as much of your plan as \(dollars(planNotional)) of API calls "
                             + "at list price; measured on your account after the first run")
            }
        }
        if anyChatGPTPlan {
            let tokenText = chatGPTTokens > 0 ? "about \(tokenCount(chatGPTTokens)) tokens, " : ""
            let routeName = routes.chatGPTUsesCodex ? "Using ChatGPT plan through Codex CLI" : "Using ChatGPT plan"
            lines.append("ChatGPT plan: \(tokenText)roughly \(dollars(chatGPTNotional)) "
                         + "of API calls at list price (approximate). \(routeName)")
        }
        let total = anyAPI || claudeCLIKey ? apiList + claudeCLIUSD : anyLocal && !anyPlan && !anyChatGPTPlan ? 0 : nil
        return (lines, notes, total, costUnconfirmed)
    }

    // MARK: Formatting

    static func footnote(_ o: SegmentationOptions, figures: SegmentationOptions.Figures? = nil) -> String {
        let test = o.approaches.compactMap { $0.figures?.test }.first
        let pages = test.map { " (\($0.pages) pages)" } ?? ""
        var text = "Measured once on two boxes\(pages) of one archive, \(longDate(o.measured)). Your material may differ."
        if let x = figures?.exactness {
            text += " Document figures cover the same \(x.resolvedDocPages) of \(x.docPages) document pages: "
                + "documents beside unknown boundaries are left out. Checking counts every flagged boundary."
            if let b = x.noReview {
                text += " Across all document pages, the no-checking result is between \(percent(b.allDocPagesLow)) "
                    + "and \(percent(b.conditionalUpper)), depending on those unknown boundaries."
            }
            text += " After-checking figures assume every known boundary is corrected perfectly."
        }
        return text
    }

    /// Whole percent, from a fraction.
    static func percent(_ f: Double) -> String { "\(Int((f * 100).rounded()))%" }

    /// Two significant figures: 121 → 120, 181.5 → 180, 47.3 → 47, 8.04 → 8.
    static func twoSignificant(_ v: Double) -> String {
        guard v > 0, v.isFinite else { return "0" }
        let magnitude = pow(10, floor(log10(v)) - 1)
        let r = (v / magnitude).rounded() * magnitude
        return r >= 10 ? String(Int(r.rounded())) : String(format: "%.1f", r).replacingOccurrences(of: ".0", with: "")
    }

    /// 6.9 million → "6.9M", 48,000 → "48K", 900 → "900".
    static func tokenCount(_ v: Double) -> String {
        if v >= 1_000_000 { return twoSignificant(v / 1_000_000) + "M" }
        if v >= 1_000 { return twoSignificant(v / 1_000) + "K" }
        return twoSignificant(v)
    }

    static func dollars(_ v: Double) -> String {
        if v > 0 && v < 0.01 { return "under $0.01" }
        return "$" + String(format: "%.2f", v)
    }

    /// The providers an approach's voters are reached through, in voter order.
    static func providers(_ approach: SegmentationApproach, options: SegmentationOptions?) -> [WindowProvider] {
        options?.approach(approach).map(providerOrder) ?? []
    }

    private static func providerOrder(_ e: SegmentationOptions.Approach) -> [WindowProvider] {
        var out: [WindowProvider] = []
        for name in e.voters ?? [] {
            if case .success(let v) = WindowVoter.resolve(name), !out.contains(v.provider) { out.append(v.provider) }
        }
        return out
    }

    private static func providerName(_ p: WindowProvider) -> String {
        switch p {
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .openai: return "ChatGPT"
        case .openrouter: return "GLM-5.3 Flash"
        case .local: return "The model on this Mac"
        }
    }

    private static func needPhrase(_ p: WindowProvider, approach: SegmentationApproach, routes: SegmentationRoutes) -> String {
        switch p {
        case .anthropic:
            // Claude outside the mix also runs on an OpenRouter key (W41.app-openrouter-claude).
            return approach == .mix ? "an Anthropic API key, or the claude tool installed and signed in"
                : "an Anthropic or OpenRouter API key, or the claude tool installed and signed in"
        case .gemini: return "a Gemini API key"
        case .openai:
            if routes.chatGPTRoute == .codexCLI { return "Codex CLI installed and signed in to ChatGPT" }
            return "an OpenAI API key, Sign in with ChatGPT, or a signed-in Codex CLI selected in Accounts"
        case .openrouter: return "an OpenRouter API key"
        case .local: return "mlx-vlm running on this Mac"
        }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The user's own calendar day, so a price changes at their midnight rather than UTC's.
    static func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func daysBetween(_ from: String, _ to: String) -> Int? {
        guard let a = dayFormatter.date(from: from), let b = dayFormatter.date(from: to) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    /// `2026-12-31` → `31 Dec 2026`; anything else comes back unchanged.
    static func longDate(_ s: String) -> String {
        guard let d = dayFormatter.date(from: s) else { return s }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMM yyyy"
        return f.string(from: d)
    }
}

/// The bundled figures, decoded once. nil when the file is missing or does not decode (a build defect the
/// engine test catches); the chooser then shows only Manual.
enum SegmentationOptionsStore {
    static let shared: SegmentationOptions? = try? SegmentationOptions.loadBundled()
}
