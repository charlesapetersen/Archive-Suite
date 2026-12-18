import Foundation
import ProcessorCore

/// Sends the voter's prompt (c3, c1 with the article-within-issue rule since W47.wh-seg-magazine-c3-apply) on stdin and attaches the window's JPEGs in page order.
struct CodexWindowTransport: WindowTransport {
    let binaryPath: String
    var timeout: TimeInterval = 900

    static let binaryMissing = "Codex CLI was not found. Install it, or set its path in Settings › Advanced."
    static let signInRequired = "Run codex login in Terminal and sign in with your ChatGPT account."
    // Both subprocesses consult the same saved credentials. Codex's forced_login_method
    // can sign the user out on a mismatch, so check the authentication mode with login status.
    private static let authOptions = ["-c", #"cli_auth_credentials_store="auto""#]

    static func binaryPath(_ defaults: UserDefaults = .standard) -> String? {
        let isCodex = defaults.string(forKey: DefaultsKeys.localAgentTool) == LocalAgentTool.codex.rawValue
        let override = isCodex ? defaults.string(forKey: DefaultsKeys.localAgentBinaryPath) ?? "" : ""
        return LocalAgentClient.resolveBinaryPath(tool: .codex, override: override)
    }

    static func resolveBinaryPath(_ defaults: UserDefaults = .standard) async -> String? {
        let isCodex = defaults.string(forKey: DefaultsKeys.localAgentTool) == LocalAgentTool.codex.rawValue
        let override = isCodex ? defaults.string(forKey: DefaultsKeys.localAgentBinaryPath) ?? "" : ""
        let scan = await LocalAgentDiscovery.shared.scan()
        return scan.binary(for: .codex, override: override)
    }

    func verifySignIn() async throws {
        let directories = await LocalAgentDiscovery.shared.scan().directories
        let run = await LocalAgentClient.runAsync(binaryPath: binaryPath, args: Self.authOptions + ["login", "status"],
            stdinText: "", timeout: 10, currentDirectory: FileManager.default.temporaryDirectory,
            environment: Self.environment, searchDirectories: directories)
        if run.cancelled { throw CancellationError() }
        if run.spawnFailed { throw WindowTransportError.fatal(Self.binaryMissing) }
        if run.timedOut { throw WindowTransportError.fatal("Checking the Codex CLI sign-in timed out. Try again.") }
        let signedIn = (run.stdout + "\n" + run.stderr).split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("Logged in using ChatGPT")
        }
        guard run.exitCode == 0, signedIn else {
            throw WindowTransportError.fatal(Self.signInRequired)
        }
    }

    func send(_ request: WindowRequest) async throws -> String {
        try await verifySignIn()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("APCodexWindow-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        ProcessorScratch.excludeFromBackup(dir)
        defer { try? fm.removeItem(at: dir) }

        let answer = dir.appendingPathComponent("answer.txt")
        var args = ["-a", "never", "exec", "--skip-git-repo-check", "--sandbox", "read-only",
                    "--ephemeral", "--ignore-user-config", "--disable", "shell_tool", "--disable", "hooks",
                    "--disable", "plugins", "-c", #"web_search="disabled""#,
                    "--model", request.voter.modelID, "-c", #"model_provider="openai""#,
                    "--output-last-message", answer.path] + Self.authOptions
        if let effort = request.voter.thinkingLevel { args += ["-c", #"model_reasoning_effort="\#(effort)""#] }
        for (number, image) in zip(request.pageNumbers, request.images) {
            let file = dir.appendingPathComponent(WindowPromptRenderer.fileName(number))
            try image.write(to: file)
            args += ["--image", file.path]
        }
        args.append("-")

        StageMetrics.current?.call("codex")
        let directories = await LocalAgentDiscovery.shared.scan().directories
        let run = await LocalAgentClient.runAsync(binaryPath: binaryPath, args: args, stdinText: request.prompt,
                                                  timeout: timeout, currentDirectory: dir, environment: Self.environment,
                                                  searchDirectories: directories)
        if run.cancelled { throw CancellationError() }
        if run.spawnFailed { throw WindowTransportError.fatal(Self.binaryMissing) }
        if run.timedOut { throw WindowTransportError.failed("Codex CLI timed out.") }
        guard run.exitCode == 0 else { throw Self.failure(run) }
        guard let text = try? String(contentsOf: answer, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WindowTransportError.failed("Codex CLI returned no answer.")
        }
        return text
    }

    private static var environment: [String: String] {
        ProcessInfo.processInfo.environment.filter { key, _ in
            // Keep CODEX_HOME so the CLI can find its sign-in, as the bench does.
            (key == "CODEX_HOME" || !key.hasPrefix("CODEX_"))
                && !["OPENAI_API_KEY", "OPENAI_BASE_URL", "OPENAI_ACCESS_TOKEN"].contains(key)
        }
    }

    private static func failure(_ run: LocalAgentClient.CLIRun) -> WindowTransportError {
        // exec echoes the prompt in its console transcript. Classify diagnostics only, never display raw output.
        let diagnostics = run.stderr.split(whereSeparator: \.isNewline).filter {
            $0.hasPrefix("ERROR:") || $0.hasPrefix("Error:")
        }.joined(separator: "\n")
        let message = diagnostics.lowercased()
        if LocalAgentWindowTransport.isUsageLimit(message) || message.contains("out of credits") {
            return .usageLimit(reset: LocalAgentClient.parseUsageWindowReset(fromStderr: message, now: Date()),
                               message: ChatGPTPlanWindowTransport.usageLimitMessage)
        }
        if message.contains("401") || message.contains("not logged in") || message.contains("unauthenticated") {
            return .fatal(signInRequired)
        }
        if message.contains("403") || message.contains("not supported when using codex") {
            return .fatal("Your Codex account could not use the document-break model. Check your ChatGPT workspace access.")
        }
        return .failed("Codex CLI failed (exit \(run.exitCode)).")
    }
}
