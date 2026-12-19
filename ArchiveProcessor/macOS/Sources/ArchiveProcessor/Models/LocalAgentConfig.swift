import Foundation
import ProcessorCore

typealias LocalAgentTool = ProcessorCore.LocalAgentTool

/// Snapshot of the Local Agent backend selection, threaded through the run config **alongside**
/// `GatewayConfig?` (Design decision 2 of the local-agent plan). It is additive + optional at the
/// carrier level (`localAgent: LocalAgentConfig?`, default `nil`) so a run snapshot written before
/// this feature decodes byte-for-byte unchanged (the field is simply absent → `nil`) and crash-resume
/// of an in-flight capture — the highest-consequence surface in this app — stays untouched.
///
/// Holds **no API key**: the CLI handles its own sign-in. Mirrors
/// `GatewayConfig`'s plain synthesized `Codable` — back-compat is provided by the *optional at the
/// `PendingRun` level*, not by a custom decoder here. SHARED HOTSPOT: append fields only, and append
/// them as optional / defaulted so older manifests keep decoding.
struct LocalAgentConfig: Codable, Equatable, Sendable {
    /// Which CLI to drive.
    var tool: LocalAgentTool
    /// Absolute path to the resolved CLI binary. Empty ⇒ `LocalAgentClient` resolves it from the
    /// standard install locations at call time (never from `$PATH`, to avoid PATH injection).
    var binaryPath: String
    /// Optional model passed to the CLI (`--model`); nil ⇒ let the CLI use its own default.
    var modelOverride: String?
    /// Requested max concurrent subprocess calls. Subprocess calls bypass the `NetworkSession` HTTP
    /// in-flight limiter, so this path paces itself with a deliberately LOW cap so it never hammers a
    /// personal subscription. Use `effectiveConcurrencyCap` (clamped 1…2) at call sites.
    var concurrencyCap: Int
    /// A run with a monthly spending limit only admits a confirmed Claude subscription for unpriced CLI reads.
    /// Runtime only. Resuming a run checks the collection's current limit.
    var requiresSubscription = false

    private enum CodingKeys: String, CodingKey {
        case tool, binaryPath, modelOverride, concurrencyCap
    }

    /// The cap every app-built config uses: no setting raises it, so estimates and pacing copy read this (S-354).
    static let defaultConcurrencyCap = 1
    /// "one page at a time", for copy that states the cap.
    static var pacingPhrase: String {
        defaultConcurrencyCap == 1 ? "one page at a time" : "at most \(defaultConcurrencyCap) pages at a time"
    }

    init(tool: LocalAgentTool, binaryPath: String = "", modelOverride: String? = nil,
         concurrencyCap: Int = LocalAgentConfig.defaultConcurrencyCap) {
        self.tool = tool
        self.binaryPath = binaryPath
        self.modelOverride = modelOverride
        self.concurrencyCap = concurrencyCap
    }

    /// Concurrency clamped to the safe subscription-paced range (1…2), even if a bad value was stored.
    var effectiveConcurrencyCap: Int { min(2, max(1, concurrencyCap)) }

    /// Durable-provenance labels for a result produced through this CLI. The selected direct-provider
    /// model is only a UI fallback on this backend; it must never be credited in an output PDF or run log.
    var provenanceDisplayName: String { "Local CLI Agent (\(tool.binaryName))" }
    var provenanceModelName: String {
        // This reaches the free-form PDF header. Keep it to one physical line so a Settings value cannot
        // impersonate a later header field or classification marker in the durable text page.
        let model = (modelOverride ?? "")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return model.isEmpty ? "CLI default" : model
    }

    /// Build the Local Agent config from the shared app settings, or nil when the Local Agent backend is
    /// not the selected OCR backend. The single source of truth for `SessionProcessingConfig.fromDefaults`
    /// (Live Capture) and `OCRView.currentLocalAgentConfig` (Process Files), mirroring
    /// `GatewayConfig.fromDefaults`. `useLocalAgent` is the operator's explicit 3-way backend choice
    /// (mutually exclusive with `useGateway`, enforced in Settings), so an enabled toggle ALWAYS yields a
    /// config: the tool defaults to `.claude`, and a blank binary path means "resolve at call time from the
    /// standard install locations" (never `$PATH`). If the CLI is missing / not signed in at call time,
    /// `LocalAgentClient` returns a friendly failure — so an over-eager `nil`/empty guard here (as gateway
    /// uses for its required URL/model) would wrongly silently fall back to a metered path the user didn't pick.
    static func fromDefaults(_ d: UserDefaults = .standard) -> LocalAgentConfig? {
        guard d.bool(forKey: DefaultsKeys.useLocalAgent) else { return nil }
        return configured(d)
    }

    static func configured(_ d: UserDefaults = .standard) -> LocalAgentConfig {
        let tool = LocalAgentTool(rawValue: d.string(forKey: DefaultsKeys.localAgentTool) ?? "") ?? .claude
        let binaryPath = d.string(forKey: DefaultsKeys.localAgentBinaryPath) ?? ""
        let model = d.string(forKey: DefaultsKeys.localAgentModel) ?? ""
        return LocalAgentConfig(tool: tool, binaryPath: binaryPath,
                                modelOverride: model.isEmpty ? nil : model)
    }

    /// Select a subscription CLI tool in `defaults`, clearing any previous tool's CLI path and model
    /// override when the tool changes so switching tools never launches the old binary or passes a
    /// stale `--model` flag.
    static func selectTool(_ tool: LocalAgentTool, in defaults: UserDefaults = .standard) {
        let current = defaults.string(forKey: DefaultsKeys.localAgentTool) ?? LocalAgentTool.claude.rawValue
        if current != tool.rawValue {
            defaults.removeObject(forKey: DefaultsKeys.localAgentBinaryPath)
            defaults.removeObject(forKey: DefaultsKeys.localAgentModel)
        }
        defaults.set(tool.rawValue, forKey: DefaultsKeys.localAgentTool)
    }
}
