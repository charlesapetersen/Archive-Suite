import Foundation
import ArchiveCore
import ProcessorCore

extension EntityExtractor {
    /// W46.local-field-inputs: use the longer window where the measured 8B can supply a sender, on model OCR.
    /// Vision-derived text already omits that field under the existing policy.
    static func cap(gatewayConfig: GatewayConfig?, textSource: EntityRunPolicy.TextSource) -> Int {
        guard gatewayConfig?.isLocalModel == true else { return textCap }
        if gatewayConfig?.managedOCR == .qwen3VL8B, textSource == .reader { return textCap }
        return macTextCap
    }

    // MARK: The call

    /// The reply needs room for several names with quotes; reasoning models spend some first.
    static let maxTokens = 2048
    static let timeout: TimeInterval = 120

    /// One document through the chosen route. A failed call or an unparsable reply gives a `.failed` result with no
    /// names: there is no fallback to another route (09-entities.md §3, Fallback).
    static func extract(text: String, decision: EntityRunPolicy.Run, provider: LLMProvider, model: LLMModel,
                        apiKey: String, gatewayConfig: GatewayConfig?) async -> EntityResult {
        if decision.usesLocalFinder {
            let fields = LocalNameFinder.extract(text)
            return EntityResult(decision: decision, outcome: .extracted(fields))
        }
        let window = cap(gatewayConfig: gatewayConfig, textSource: decision.textSource)
        let raw: String
        do {
            raw = try await LLMTextClient.complete(prompt: prompt(text: text, cap: window), provider: provider, model: model,
                                                   thinkingLevel: nil, apiKey: apiKey, gatewayConfig: gatewayConfig,
                                                   localAgent: nil, maxTokens: maxTokens, timeout: timeout)
        } catch {
            return EntityResult(decision: decision, outcome: .failed("the call failed"))
        }
        guard let fields = parse(raw, documentText: text, cap: window) else {
            return EntityResult(decision: decision, outcome: .failed("the reply was not a JSON object"))
        }
        return EntityResult(decision: decision, outcome: .extracted(fields))
    }
}

/// One document's names as the sidecar records them. Codable so Live Capture's staging manifest keeps it for a
/// segment the rotation review regenerates (W46.ent-feature-live): the regenerated sidecar carries the same names, with
/// no second call.
struct EntityResult: Equatable, Sendable, Codable {
    enum Outcome: Equatable, Sendable, Codable {
        case extracted(EntityExtractor.Fields)
        case failed(String)
    }

    let decision: EntityRunPolicy.Run
    let outcome: Outcome
}

/// Whether the entity feature runs on a document, and how (09-entities.md §3; owner call 11, 2026-11-06; owner,
/// walkthrough 2026-11-13: on every route only when the collection ranks names).
enum EntityRunPolicy {
    /// The tagging call's `format` values the feature runs on: the app has no correspondence classifier, and the
    /// stage runs on correspondence only (rule ent-correspondence-only). On the 138 correspondence documents the
    /// tagging call names one of these for 134 (`segbench-results/ent-feature.md`).
    static let correspondenceFormats: Set<String> = [
        "letter", "memo", "memorandum", "telegram", "cable", "cablegram", "postcard", "telex",
    ]

    enum Family: Equatable, Sendable {
        /// A hosted model through a key or the gateway.
        case cloud
        /// A model served on this Mac (the gateway's local-model route).
        case mac
        /// A Local Agent plan CLI: the stage has no plan row (09-entities.md §9, profile 3).
        case plan
    }

    enum TextSource: String, Equatable, Sendable, Codable {
        /// Apple Vision read at least one of the document's pages.
        case vision
        /// Every page was read by a model.
        case reader
        /// The run did not say who read a page.
        case unknown
    }

    enum PageKind: Equatable, Sendable {
        case typedOrPrinted, handwritten, unknown

        init(_ kind: String?) {
            switch kind.flatMap(PageKindName.init(rawValue:))?.routingKind {
            case .typewritten, .printed, .forms: self = .typedOrPrinted
            case .handwritten: self = .handwritten
            default: self = .unknown
            }
        }
    }

    struct Inputs: Equatable, Sendable {
        var family: Family
        /// The collection interview ranks names (`SettingsPriority.names`).
        var namesRanked: Bool
        /// The user chose "No names" for the stage (`override.entities.<part>` = `none`).
        var routeNone: Bool = false
        var lowConfidenceNames: Bool = false
        /// The tagging call's `format`.
        var format: String?
        var textSource: TextSource
        var pageKinds: [PageKind]
        var route: String
    }

    struct Run: Equatable, Sendable, Codable {
        let route: String
        let textSource: TextSource
        /// Why the sender is not written, when it is not: never from Apple Vision text (rule ent-vision-hands).
        let senderWithheld: String?
        var usesLocalFinder = false
    }

    enum Decision: Equatable, Sendable {
        case run(Run)
        case skip(String)
    }

    static func decide(_ i: Inputs) -> Decision {
        if i.routeNone { return .skip("the user chose no names") }
        if i.family == .plan && !i.lowConfidenceNames {
            return .skip("a Local Agent plan has no measured names route")
        }
        // On every route, as on this Mac: the call costs money on a cloud route and nothing reads unshown names
        // (owner, walkthrough 2026-11-13).
        if !i.namesRanked { return .skip("names are not ranked, and they are read only when they are") }
        let correspondence = i.format.map {
            correspondenceFormats.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        } ?? false
        guard correspondence else {
            return .skip("not correspondence")
        }
        if i.lowConfidenceNames {
            guard i.textSource == .reader else { return .skip("local name roles need a model’s reading") }
            return .run(Run(route: "This Mac · Apple NLTagger", textSource: i.textSource,
                            senderWithheld: nil, usesLocalFinder: true))
        }
        if i.family == .mac, !(i.textSource == .vision || i.textSource == .reader) {
            return .skip("the reader of a page is unknown")
        }
        switch i.textSource {
        case .reader:
            // A model read every page: the cloud route on any kind; on the Mac, typed and printed only (owner call 11).
            if i.family == .mac, !i.pageKinds.allSatisfy({ $0 == .typedOrPrinted }) {
                return .skip("on this Mac names are read on typed and printed pages only")
            }
        case .vision, .unknown:
            // Apple Vision text (or none known): never on handwriting, so every page must be known typed or printed.
            if i.pageKinds.contains(.handwritten) { return .skip("Apple Vision text on a handwritten page") }
            if i.pageKinds.isEmpty || i.pageKinds.contains(.unknown) {
                return .skip("Apple Vision text on a page of unknown kind")
            }
        }
        let withheld: String? = i.textSource == .reader ? nil : "never from Apple Vision text"
        return .run(Run(route: i.route, textSource: i.textSource, senderWithheld: withheld))
    }

    /// Whether the catalogue leaves out the tagging call's `author_name` on a document the feature did not run on. The
    /// tagging call reads the same text, so where that is Apple Vision's (or its reader is unknown, as in `decide`)
    /// its sender is withheld for the same reason the feature's is: rule ent-vision-hands holds on every catalogue record
    /// (owner, walkthrough 2026-11-13; through Vision text 8 of 17 senders matched, `ent-robust.md` §Reading). The
    /// recipient and place remain eligible for catalogue evidence.
    static func withholdsTaggingSender(_ i: Inputs) -> Bool { i.textSource != .reader }

    /// The tagging reply used for catalogue fields, with the sender omitted where
    /// `withholdsTaggingSender` says so. The output PDFs' tags are not touched (they carry no sender).
    static func catalogueTags(_ tags: GeneratedTags, withholdingSender: Bool) -> GeneratedTags {
        guard withholdingSender else { return tags }
        var t = tags
        t.authorName = nil
        return t
    }
}

extension EntityRunPolicy {
    private static func namesRanked(_ setting: (SettingsKey) -> SettingsValue?) -> Bool {
        setting(.priorities)?.strings?.contains(SettingsPriority.names.rawValue) == true
    }

    private static func routeDisabled(handwritten: Bool, setting: (SettingsKey) -> SettingsValue?) -> Bool {
        let part = handwritten ? "correspondence-handwritten" : "correspondence-typed"
        return setting(SettingsSheetModel.overrideKey("entities"))?.string == "none"
            || setting(.override(stage: "entities", part: part))?.string == "none"
    }

    /// Before tagging tells us the format, use the mixed item-field bench as a proxy for the correspondence mix:
    /// 141 letters, memos or telegrams in its base and clippings strata and 16 in its handwritten stratum, out
    /// of 299 documents (`segbench-results/item-fields-retruth.md`). The Vision OCR backend does not provide a
    /// page kind, so its text cannot pass the policy's known-typed-page check.
    static func estimatedCallShare(taggingMode: TaggingMode, gateway: GatewayConfig?, usesLocalAgent: Bool,
                                   usesVision: Bool, setting: (SettingsKey) -> SettingsValue?) -> Double {
        guard taggingMode == .automatic, !usesLocalAgent, !usesVision, gateway?.isLocalModel != true,
              namesRanked(setting), setting(.lowConfidenceNames)?.bool != true else { return 0 }
        let typed = routeDisabled(handwritten: false, setting: setting) ? 0.0 : 141.0
        let handwritten = routeDisabled(handwritten: true, setting: setting) ? 0.0 : 16.0
        return (typed + handwritten) / 299.0
    }

    /// The policy's inputs for one document before the tagging reply gives its `format`: the route's family, who read
    /// each page (Apple Vision or a model), each page's kind, whether the collection ranks names and whether the user
    /// chose no names for the stage. `results` holds each page's OCR result (nil when the run has none for it);
    /// `runProvider` is the run's OCR provider, the reader of a page that names none. Process Files
    /// (`OCRProcessor.entityInputs`) and Live Capture (`LiveCaptureProcessor.liveEntities`) both read it, so the two
    /// pipelines decide alike.
    static func inputs(results: [OCRResult?], runProvider: String?, settings values: [String: ResolvedSetting],
                       provider: LLMProvider, model: LLMModel, gateway: GatewayConfig?,
                       localAgent: LocalAgentConfig?) -> Inputs {
        let family: Family = localAgent != nil ? .plan : (gateway?.isLocalModel == true ? .mac : .cloud)
        let kinds = results.map { PageKind($0?.pageReader?.readingKind?.rawValue ?? $0?.pageReader?.kind) }
        let readers: [String?] = results.map { r in
            guard let r else { return nil }
            if let second = r.secondReader { return second.provider }
            if let page = r.pageReader { return page.provider }
            if r.imported != nil { return "imported" }
            return runProvider
        }
        let source: TextSource
        if readers.contains(LLMProvider.appleVision.rawValue) {
            source = .vision
        } else if readers.isEmpty || readers.contains(where: { $0 == nil }) {
            source = .unknown
        } else {
            source = .reader
        }
        let setting = { (key: SettingsKey) in values[key.rawValue]?.value }
        // "No names" on the Names card is stored for the whole stage (`SettingsSheetModel.overrideKey`); a per-part key
        // is read too. Any other route chosen there is not read: the names call takes the run's text route.
        let routeNone = routeDisabled(handwritten: kinds.contains(.handwritten), setting: setting)
        // With a gateway set, LLMTextClient calls the gateway's model, whatever the provider and model say.
        let modelName = gateway?.displayName ?? model.displayName
        let route = (family == .mac ? "this Mac" : (gateway != nil ? "Gateway" : provider.rawValue)) + " · " + modelName
        return Inputs(family: family, namesRanked: namesRanked(setting), routeNone: routeNone,
                      lowConfidenceNames: setting(.lowConfidenceNames)?.bool == true, format: nil,
                      textSource: source, pageKinds: kinds, route: route)
    }
}
