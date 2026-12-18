import Foundation

/// Persisted in LocalAgentConfig. Keep existing raw values stable so interrupted runs can resume.
public enum LocalAgentTool: String, Codable, Sendable, CaseIterable {
    case claude
    case gemini
    case codex

    /// The executable. `.gemini` runs Google's Antigravity CLI (`agy`): Google ended personal Google sign-in for the
    /// Gemini CLI ("no longer supported for Gemini Code Assist for individuals", 2026-12-16). The raw value stays
    /// `gemini`, the name saved settings and run snapshots use.
    public var binaryName: String { self == .gemini ? "agy" : rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .gemini: return "Antigravity CLI"
        case .codex: return "OpenAI Codex CLI"
        }
    }

    public var loginInstruction: String {
        switch self {
        case .claude: return "Run claude auth login in Terminal and sign in with your Claude subscription."
        case .gemini: return "Run agy in Terminal and sign in with your Google account."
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
            // Print mode reading one NDJSON user message from stdin (`stdinPayload`); `-p ""` selects print mode and the
            // stream supplies the prompt. Slash commands are off so page text can't trigger one. Print mode runs tools
            // without asking (measured 2026-12-16: it wrote a file and ran `touch`), so this session's settings deny
            // every command, file write, MCP tool and URL; reading the page image stays allowed.
            args = ["--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands",
                    "--settings", Self.antigravityReadOnlySettings]
        case .codex:
            // A Finder launch needn't start in a Git repo. Keep tool execution read-only.
            args = ["-a", "never", "exec", "--skip-git-repo-check", "--sandbox", "read-only", "--json"]
        }
        if let model, !model.isEmpty { args += ["--model", model] }
        if self == .codex { args.append("-") }
        if self == .gemini { args += ["-p", ""] }
        return args
    }

    /// Session-only `agy` settings (never saved): Deny wins over Ask and Allow.
    /// Verified against `agy` 1.5.22 (2026-12-17): its permission engine defines six resource actions —
    /// `read_file`, `write_file`, `command`, `mcp`, `read_url`, `execute_url` — and has no `--allowedTools`
    /// flag. Denying all five non-`read_file` categories blocks `write_file`, `edit_file`, `run_command`,
    /// MCP tools, URL reads, and browser actions while keeping `read_file` open for the staged page image.
    /// Note: `search_web` is not gated by `permissions.deny` in `agy` 1.5.22; `LocalAgentClient` also
    /// isolates `agy`'s working directory per call and `probe()` verifies that `write_file` is refused.
    public static let antigravityReadOnlySettings =
        #"{"permissions":{"deny":["command(*)","write_file(*)","mcp(*)","read_url(*)","execute_url(*)"]}}"#

    /// What goes on stdin for a prompt: the prompt itself, or for `agy` one stream-json user message carrying it.
    public func stdinPayload(prompt: String) -> String {
        guard self == .gemini else { return prompt }
        let message: [String: Any] = ["event": "user", "message": ["content": prompt]]
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let line = String(data: data, encoding: .utf8) else { return "" }
        return line + "\n"
    }

    /// Claude can still use credentials saved by Claude Code itself. Its billing check accounts for that.
    public var inheritedCredentialVariables: [String] {
        switch self {
        case .claude: return ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN"]
        case .gemini: return ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .codex: return ["OPENAI_API_KEY", "OPENAI_ACCESS_TOKEN", "OPENAI_BASE_URL", "CODEX_API_KEY"]
        }
    }

    /// `agy` streams events ending in `{"event":"result","result":{"status":"SUCCESS","response":…}}`. Codex streams events, where only a completed agent message is an answer.
    public func headlessAnswer(stdout: String) -> String? {
        switch self {
        case .claude:
            return nil  // ClaudeStreamOutput handles billing, limits and full result events.
        case .gemini:
            return stdout.split(whereSeparator: \.isNewline).reversed().lazy
                .compactMap { Self.jsonObject(String($0)) }
                .compactMap { event -> String? in
                    guard event["event"] as? String == "result",
                          let result = event["result"] as? [String: Any],
                          result["status"] as? String == "SUCCESS" else { return nil }
                    return result["response"] as? String
                }.first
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

    /// The text to classify a failed call by. `agy`'s stdout opens with an init event listing its tools, whose names
    /// must not be read as diagnostics, so only its result event's `error` is taken from stdout.
    public func diagnostics(stdout: String, stderr: String) -> String {
        guard self == .gemini else { return stderr + "\n" + stdout }
        let events = stdout.split(whereSeparator: \.isNewline).compactMap { Self.jsonObject(String($0)) }
        // No JSON events at all: a plain-text failure (an older or broken `agy`) is the diagnostic itself.
        if events.isEmpty { return stderr + "\n" + stdout }
        return ([stderr] + resultErrors(stdout: stdout)).joined(separator: "\n")
    }

    /// `agy`'s result events' `error` strings, and nothing else from its output (empty for the other CLIs).
    public func resultErrors(stdout: String) -> [String] {
        guard self == .gemini else { return [] }
        return stdout.split(whereSeparator: \.isNewline).compactMap { Self.jsonObject(String($0)) }
            .filter { $0["event"] as? String == "result" }
            .compactMap { ($0["result"] as? [String: Any])?["error"] as? String }
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}
