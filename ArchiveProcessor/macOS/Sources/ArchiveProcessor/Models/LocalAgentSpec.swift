import Foundation

/// Per-CLI configuration that drives the guided Local Agent onboarding wizard (`LocalAgentWizard`) —
/// Each subscription CLI supplies its setup and sign-in instructions. The wizard shares the Settings validator.
struct LocalAgentSpec: Identifiable, Sendable {
    var id: String { tool.rawValue }
    let tool: LocalAgentTool
    var displayName: String { tool.displayName }

    let blurb: String                 // plain-language what/why, shown on the intro step
    let installURL: URL               // deep link to install the CLI
    let docsURL: URL?                 // deeper docs (auth / entitlement)
    let entitlementNote: String       // the common "signed in but not authorized" gotcha

    var billingNote: String? {
        tool == .claude ? "If Claude Code uses an API key, it bills that key." : nil
    }

    // MARK: - Specs

    static let claude = LocalAgentSpec(
        tool: .claude,
        blurb: "Use your existing Claude subscription (Pro/Max, or a Team/Enterprise seat with Claude Code enabled) to read your archive photos — no API key and no per-token cost. Requires the Claude Code CLI installed and signed in.",
        installURL: URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!,
        docsURL: URL(string: "https://docs.claude.com/en/docs/claude-code/overview")!,
        entitlementNote: "A personal Pro/Max subscription works directly. A Team/Enterprise seat must have Claude Code enabled by the workspace admin."
    )

    static let gemini = LocalAgentSpec(
        tool: .gemini,
        blurb: "Use Gemini CLI to read your archive photos with your Google sign-in.",
        installURL: URL(string: "https://github.com/google-gemini/gemini-cli")!,
        docsURL: URL(string: "https://developers.google.com/gemini-code-assist/docs/gemini-cli")!,
        entitlementNote: "Sign in with a Google account that has access to Gemini CLI. For a work or school account, your administrator may need to enable access."
    )

    static let codex = LocalAgentSpec(
        tool: .codex,
        blurb: "Use your ChatGPT account to read your archive photos through Codex CLI.",
        installURL: URL(string: "https://developers.openai.com/codex/cli/")!,
        docsURL: URL(string: "https://developers.openai.com/codex/auth/")!,
        entitlementNote: "Use a ChatGPT account with Codex access."
    )

    static let onboardable: [LocalAgentSpec] = [.claude, .gemini, .codex]
}
