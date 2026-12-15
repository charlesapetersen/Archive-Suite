import Foundation

/// Persisted in LocalAgentConfig. Keep existing raw values stable so interrupted runs can resume.
public enum LocalAgentTool: String, Codable, Sendable, CaseIterable {
    case claude
    case gemini
    case codex

    public var binaryName: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .gemini: return "Gemini CLI"
        case .codex: return "OpenAI Codex CLI"
        }
    }

    public var loginInstruction: String {
        switch self {
        case .claude: return "Run claude auth login in Terminal and sign in with your Claude subscription."
        case .gemini: return "Run gemini in Terminal and choose Login with Google."
        case .codex: return "Run codex login in Terminal and sign in with your ChatGPT account."
        }
    }

    /// Direct headless invocations. Prompt and document paths travel on stdin.
    public func arguments(model: String?, claudeSystemPrompt: String) -> [String] {
        var args: [String]
        switch self {
        case .claude:
            args = ["-p", "--output-format", "stream-json", "--verbose", "--allowedTools", "Read",
                    "--no-session-persistence", "--append-system-prompt", claudeSystemPrompt]
        case .gemini:
            // A pipe on stdin selects headless mode and supplies the query.
            args = ["--output-format", "json"]
        case .codex:
            // A Finder launch needn't start in a Git repo. Keep tool execution read-only.
            args = ["-a", "never", "exec", "--skip-git-repo-check", "--sandbox", "read-only", "--json"]
        }
        if let model, !model.isEmpty { args += ["--model", model] }
        if self == .codex { args.append("-") }
        return args
    }

    /// Claude can still use credentials saved by Claude Code itself. Its billing check accounts for that.
    public var inheritedCredentialVariables: [String] {
        switch self {
        case .claude: return ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN"]
        case .gemini: return ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .codex: return ["OPENAI_API_KEY", "OPENAI_ACCESS_TOKEN", "OPENAI_BASE_URL", "CODEX_API_KEY"]
        }
    }

    /// Gemini returns a JSON response. Codex streams events, where only a completed agent message is an answer.
    public func headlessAnswer(stdout: String) -> String? {
        switch self {
        case .claude:
            return nil  // ClaudeStreamOutput handles billing, limits and full result events.
        case .gemini:
            return Self.jsonObject(stdout)?["response"] as? String
        case .codex:
            return stdout.split(whereSeparator: \.isNewline).reversed().lazy
                .compactMap { Self.jsonObject(String($0)) }
                .compactMap { event -> String? in
                    guard event["type"] as? String == "item.completed",
                          let item = event["item"] as? [String: Any],
                          item["type"] as? String == "agent_message" else { return nil }
                    return item["text"] as? String
                }.first
        }
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}
