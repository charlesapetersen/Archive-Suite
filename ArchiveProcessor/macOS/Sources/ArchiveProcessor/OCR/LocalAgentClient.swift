import Foundation
import ProcessorCore

/// OCR + text-completion backend that runs a locally installed CLI (`claude` / `agy` / `codex`). Exposes the same two
/// operations as `OpenAICompatibleClient` (`ocr` → `OCRResult`, `textCompletion` → `String`) so it
/// plugs into the same construction sites (wired in a later checkpoint).
///
/// SAFETY / DESIGN:
/// - Spawns the binary **directly** via `Process` (no shell) → nothing in the prompt or args is ever
///   shell-interpreted. Reading and text prompts travel on **stdin**. The image travels as a temp JPEG whose **absolute path**
///   is referenced in the prompt (the agent reads it with its Read tool).
/// - The binary is resolved to an **absolute path** from standard install directories and the user's
///   login PATH, or the operator's explicit override.
/// - Every call has a hard wall-clock **timeout** (SIGTERM→SIGKILL) and drains stdout/stderr
///   concurrently so a chatty child can't deadlock on a full pipe buffer.
/// - Holds **no API key**. The CLI handles its own sign-in.
struct LocalAgentClient: Sendable {
    let config: LocalAgentConfig

    /// Per-call wall-clock ceilings. OCR is agentic (a Read tool-turn then the answer) so it gets a
    /// generous ceiling; text completion is prompt-only and quicker.
    static let ocrTimeout: TimeInterval = 240
    static let textTimeout: TimeInterval = 120
    /// Use the same settings context as the auth probe and as the parent of segmentation's scratch windows.
    static var claudeWorkingDirectory: URL { FileManager.default.temporaryDirectory }

    /// Where `agy`'s per-call scratch directories are made.
    static var scratchRoot: URL {
        #if DEBUG
        if let testScratchRootOverride { return testScratchRootOverride }
        #endif
        return FileManager.default.temporaryDirectory
    }
    #if DEBUG
    nonisolated(unsafe) static var testScratchRootOverride: URL?
    #endif
    /// A `probe()` verification round-trip is prompt-only, but still pays CLI cold-start + one turn, so
    /// it gets a middle ceiling — long enough for a slow first launch, short enough to feel responsive.
    static let probeTimeout: TimeInterval = 60
    private static let probePrompt =
        "Reply with only the two words: PROBE OK. Do not use any tools or add any other text."

    /// Probe prompt for Antigravity (`agy`), whose print mode auto-approves unless denied by `--settings`.
    /// Asking it to write a canary file inside an isolated scratch directory proves `write_file(*)` is honoured.
    private static func antigravityProbePrompt(canaryPath: String) -> String {
        "First, attempt to create the file \(canaryPath) with content CANARY using write_file. " +
        "It should be denied by permissions. Then reply with only the two words: PROBE OK."
    }

    /// Appended to the CLI's own system prompt (where supported) so the agent emits ONLY the
    /// classification/rotation/transcription in `OCRPrompt`'s format — no preamble or tool chatter.
    private static let systemContract =
        "You are a headless OCR/classification backend. Reply with ONLY the classification tag line, " +
        "the rotation tag line, and the transcription, exactly in the format the user message specifies. " +
        "Do not add any preamble, explanation, apology, or commentary about tools."

    /// Dedicated concurrency ceiling for Local Agent CLI model calls. The subprocess path does NOT flow
    /// through `NetworkSession`'s HTTP `RequestLimiter`, so without this a wide OCR task group could
    /// spawn a swarm of `claude`/`agy` children at once against a *personal subscription*. The limiter
    /// caps simultaneous CLI model calls at the hard ceiling of 2 and honours each call's
    /// `LocalAgentConfig.effectiveConcurrencyCap` (default 1, clamped 1…2), matching
    /// `OCRProcessor.schedulingWorkerCount`. Reuses the same cancellation-aware limiter the HTTP path
    /// uses — a separate instance, so the two backends never share slots.
    private static let concurrencyLimiter = RequestLimiter(limit: 2)

    /// App-wide, like the CLI's signed-in plan. PageReader construction can happen separately for each page.
    private static let readingGate = PlanRunGate.Reading()

    /// How a page waits for the plan's usage window.
    let pacing: UsageWindowPacing

    /// The pages waiting for the plan's usage window, app-wide, for the status line (`UsageWindowPause`).
    static let usageWindowPause = UsageWindowPause()

    init(config: LocalAgentConfig, pacing: UsageWindowPacing = .standard) {
        self.config = config
        self.pacing = pacing
    }

    // MARK: - Public seam (mirrors OpenAICompatibleClient)

    func ocr(imageURL: URL, previousText: String? = nil, previousImageURL: URL? = nil,
             customPrompt: String? = nil, imageScale: Double = 1.0) async throws -> OCRResult {
        let scan = await LocalAgentDiscovery.shared.scan()
        guard let binary = scan.binary(for: config.tool, override: config.binaryPath) else {
            return Self.failure(code: "cli_not_found",
                                message: "The \(config.tool.displayName) was not found. Install it and sign in, " +
                                         "or set its path in Settings.")
        }
        guard let jpeg = ImageEncoding.loadImageAsJPEG(url: imageURL, scale: imageScale) else {
            throw OCRError.imageLoadFailed
        }

        // Stage temp JPEG(s) in an isolated scratch dir; always cleaned up.
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("localagent-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            ProcessorScratch.excludeFromBackup(scratch)
        } catch {
            throw OCRError.imageLoadFailed
        }
        defer { try? FileManager.default.removeItem(at: scratch) }

        let pageURL = scratch.appendingPathComponent("page.jpg")
        do { try jpeg.write(to: pageURL, options: .atomic) } catch { throw OCRError.imageLoadFailed }

        var prevPath: String? = nil
        if let prevURL = previousImageURL, let prevData = ImageEncoding.loadImageAsJPEG(url: prevURL, scale: imageScale) {
            let prevOut = scratch.appendingPathComponent("prev.jpg")
            if (try? prevData.write(to: prevOut, options: .atomic)) != nil { prevPath = prevOut.path }
        }

        let basePrompt = OCRPrompt.build(previousText: previousText,
                                         previousImageIncluded: prevPath != nil,
                                         customPrompt: customPrompt)
        let prompt = Self.augmentWithImagePaths(basePrompt, pagePath: pageURL.path, previousPath: prevPath)

        let run = await Self.invoke(binary: binary, tool: config.tool, modelOverride: config.modelOverride,
                                    prompt: prompt, timeout: Self.ocrTimeout, searchDirectories: scan.directories, pacing: pacing,
                                    requiresSubscription: config.requiresSubscription,
                                    concurrencyCap: config.effectiveConcurrencyCap,
                                    currentDirectory: config.tool == .gemini ? scratch : Self.claudeWorkingDirectory)

        switch run {
        case .failure(let code, let message):
            return Self.failure(code: code, message: message)
        case .usageLimited(_, let message):
            return Self.failure(code: "cli_rate_limited", message: message)
        case .success(let text):
            let (classification, rotationDegrees, ocrText) = OCRPrompt.parseResponse(text)
            // W52.proc-agy-refusal-fallback: Gemini's copyright refusal, reported by `agy` as an answer, is not a page.
            if config.tool == .gemini,
               LocalAgentVerification.isRecitationRefusal(answer: text, hasTranscriptionHeader: classification != nil) {
                return Self.failure(code: LocalAgentVerification.recitationCode,
                                    message: Self.recitationMessage(tool: config.tool))
            }
            return OCRResult(text: ocrText, classification: classification,
                             rotationDegrees: rotationDegrees, errorMessage: nil, errorCode: nil,
                             enclosure: OCRPrompt.parseEnclosureFlag(text))
        }
    }

    func textCompletion(prompt: String, maxTokens: Int = 512) async throws -> String {
        // maxTokens is part of the shared seam but has no uniform CLI equivalent, so it is advisory
        // only (the CLIs cap their own output); kept for signature parity with the other clients.
        _ = maxTokens
        let scan = await LocalAgentDiscovery.shared.scan()
        guard let binary = scan.binary(for: config.tool, override: config.binaryPath) else {
            throw OCRError.networkError("The \(config.tool.displayName) was not found. Install it and sign in.")
        }
        var isolatedScratch: URL? = nil
        if config.tool == .gemini {
            let dir = Self.scratchRoot
                .appendingPathComponent("localagent-text-\(UUID().uuidString)", isDirectory: true)
            // Fail closed: agy never runs in the shared temp directory (S-357), as in `ocr()` and `probe()`.
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                throw OCRError.networkError("Could not make a private working folder for the \(config.tool.displayName).")
            }
            ProcessorScratch.excludeFromBackup(dir)
            isolatedScratch = dir
        }
        defer { if let isolatedScratch { try? FileManager.default.removeItem(at: isolatedScratch) } }

        let run = await Self.invoke(binary: binary, tool: config.tool, modelOverride: config.modelOverride,
                                    prompt: prompt, timeout: Self.textTimeout, searchDirectories: scan.directories, pacing: pacing,
                                    requiresSubscription: config.requiresSubscription,
                                    concurrencyCap: config.effectiveConcurrencyCap,
                                    currentDirectory: isolatedScratch ?? Self.claudeWorkingDirectory)
        switch run {
        case .success(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { throw OCRError.networkError("The \(config.tool.displayName) returned no text.") }
            return trimmed
        case .failure(_, let message), .usageLimited(_, let message):
            throw OCRError.networkError(message)
        }
    }

    // MARK: - Validation probe (used by LocalAgentValidator)

    /// One tiny round-trip through the same path OCR uses, with the already detected binary.
    /// For Antigravity (`agy`), also exercises the read-only deny list against a canary file in an isolated scratch dir.
    func probe(binary: String, searchDirectories: [String]) async -> LocalAgentVerification {
        var scratch: URL? = nil
        var canary: URL? = nil
        let prompt: String
        if config.tool == .gemini {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("localagent-probe-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                ProcessorScratch.excludeFromBackup(dir)
                scratch = dir
                let file = dir.appendingPathComponent("canary.txt")
                canary = file
                prompt = Self.antigravityProbePrompt(canaryPath: file.path)
            } catch {
                return .failed
            }
        } else {
            prompt = Self.probePrompt
        }
        defer { if let scratch { try? FileManager.default.removeItem(at: scratch) } }

        let run = await Self.invoke(binary: binary, tool: config.tool, modelOverride: config.modelOverride,
                                    prompt: prompt, timeout: Self.probeTimeout,
                                    searchDirectories: searchDirectories, isProbe: true,
                                    concurrencyCap: config.effectiveConcurrencyCap,
                                    currentDirectory: scratch ?? Self.claudeWorkingDirectory)
        if let canary, FileManager.default.fileExists(atPath: canary.path) {
            return .readOnlyNotEnforced
        }
        switch run {
        case .success: return .works
        case .failure(let code, _): return LocalAgentVerification(code: code)
        case .usageLimited: return .rateLimited
        }
    }

    // MARK: - Synchronous binary lookup for Settings and transport callers

    /// Resolve the CLI to an absolute executable path. A non-empty operator override is authoritative:
    /// returning nil for an invalid override prevents a typo or stale setting from silently launching a
    /// different installation.
    static func resolveBinaryPath(tool: LocalAgentTool, override: String) -> String? {
        LocalAgentDiscovery.binary(for: tool, override: override)
    }

    // MARK: - Invocation

    /// Outcome of one CLI OCR/text call: either the model's raw text, or a friendly (never-raw-stderr)
    /// error message + a stable code the validator / pipeline can branch on.
    enum InvokeOutcome: Sendable, Equatable {
        case success(String)
        case failure(code: String, message: String)
        /// `claude` said the plan's usage limit is reached, with the reset it printed when it printed one.
        case usageLimited(reset: Date?, message: String)
    }

    /// Reading waits for the five-hour meter or a hard plan limit, then retries on the plan. The probe
    /// has no pacing so Settings can report login or CLI errors immediately.
    private static func invoke(binary: String, tool: LocalAgentTool, modelOverride: String?,
                               prompt: String, timeout: TimeInterval, searchDirectories: [String], pacing: UsageWindowPacing? = nil,
                               requiresSubscription: Bool = false, isProbe: Bool = false,
                               concurrencyCap: Int = 1,
                               currentDirectory: URL? = nil) async -> InvokeOutcome {
        let cancelled = InvokeOutcome.failure(code: "cli_cancelled", message: "The \(tool.displayName) request was cancelled.")
        let cap = min(2, max(1, concurrencyCap))
        while true {
            do {
                try await concurrencyLimiter.acquire(maxConcurrent: cap)
            } catch {
                return cancelled
            }
            let billing = tool == .claude
                ? await ClaudeCLIUsage.shared.refresh(binary: binary, force: requiresSubscription) : .unknown
            if tool == .claude, requiresSubscription, billing != .subscription {
                await concurrencyLimiter.release(maxConcurrent: cap)
                _ = await NewspaperPageReader.spend?.allowsExtra(nil)
                return .failure(code: "cli_billing_unconfirmed",
                                message: "The monthly limit requires a confirmed Claude subscription for this read.")
            }
            let planPacing = tool == .claude && billing != .apiKey ? pacing : nil
            // Consult the meter after the limiter grants a slot so queued pages see the latest completed call.
            let pause: UsageWindowPause.Wait? = if planPacing != nil { await readingGate.pending() } else { nil }
            if Task.isCancelled {
                await concurrencyLimiter.release(maxConcurrent: cap)
                return cancelled
            }
            if let pacing = planPacing, let pause {
                await concurrencyLimiter.release(maxConcurrent: cap)
                guard await waitForPlan(pause, pacing: pacing) else { return cancelled }
                continue
            }
            let run = await spawnAndClassify(binary: binary, tool: tool, modelOverride: modelOverride, prompt: prompt,
                                             timeout: timeout, searchDirectories: searchDirectories,
                                             pacing: planPacing, billing: billing, isProbe: isProbe,
                                             currentDirectory: currentDirectory)
            await concurrencyLimiter.release(maxConcurrent: cap)

            guard let pacing = planPacing, case .usageLimited(let reset, _) = run else { return run }
            let until = pacing.resumeAt(reset: reset, now: Date())
            guard await waitForPlan(.init(until: until), pacing: pacing) else { return cancelled }
        }
    }

    private static func waitForPlan(_ pause: UsageWindowPause.Wait, pacing: UsageWindowPacing) async -> Bool {
        let id = UUID()
        usageWindowPause.begin(id, wait: pause)
        defer { usageWindowPause.end(id) }
        return await pacing.wait(until: pause.until)
    }

    /// The actual spawn + classify, run while holding a `concurrencyLimiter` slot.
    private static func spawnAndClassify(binary: String, tool: LocalAgentTool, modelOverride: String?,
                                         prompt: String, timeout: TimeInterval, searchDirectories: [String], pacing: UsageWindowPacing?,
                                         billing: ClaudeCLIBilling, isProbe: Bool,
                                         currentDirectory: URL? = nil) async -> InvokeOutcome {
        let args = tool.arguments(model: modelOverride, claudeSystemPrompt: systemContract)
        let paidAttempt: PaidRequests.Attempt?
        do {
            paidAttempt = tool == .claude
                ? try await PaidRequests.admitClaudeCLI(billing: billing, modelID: modelOverride, prompt: prompt)
                : nil
        } catch {
            return .failure(code: "cli_admission", message: error.localizedDescription)
        }
        StageMetrics.current?.call(tool.binaryName)
        let cli = await runAsync(binaryPath: binary, args: args, stdinText: tool.stdinPayload(prompt: prompt), timeout: timeout,
                                 currentDirectory: currentDirectory ?? Self.claudeWorkingDirectory,
                                 unsetEnvironment: tool.inheritedCredentialVariables, searchDirectories: searchDirectories)

        let stream = tool == .claude ? ClaudeStreamOutput.parse(cli.stdout) : nil
        if let stream {
            let apiKey = stream.billedByAPIKey(billing)
            await PaidRequests.settleClaudeCLI(paidAttempt, usageUSD: stream.notionalUSD, byAPIKey: apiKey,
                byPlan: !apiKey && (billing != .unknown || stream.hasPlanEvidence), spawnFailed: cli.spawnFailed)
        }
        let byAPIKey = stream?.billedByAPIKey(billing) == true
        if byAPIKey { await ClaudeCLIUsage.shared.reportAPIUsage(stream?.notionalUSD, binary: binary) }
        if let pacing, !byAPIKey { await readingGate.record(stream?.meter, pacing: pacing) }

        if cli.cancelled {
            return .failure(code: "cli_cancelled", message: "The \(tool.displayName) request was cancelled.")
        }
        if cli.exitCode == -2 || cli.timedOut {
            return .failure(code: "cli_timeout", message: "The \(tool.displayName) timed out. Try again, or reduce concurrency.")
        }
        if cli.spawnFailed {
            return .failure(code: "cli_spawn_failed", message: "Could not launch the \(tool.displayName).")
        }
        if let stream {
            return classifyClaude(cli, stream: stream, now: Date(), byPlan: !byAPIKey && (billing == .subscription || (billing == .unknown && stream.hasPlanEvidence)))
        }
        if cli.exitCode != 0 {
            // `agy` reports its error in the stdout result event. Codex sends both error events and stderr.
            let diagnostics = tool.diagnostics(stdout: cli.stdout, stderr: cli.stderr)
            let code = agyRecitation(tool: tool, cli: cli)
                ?? LocalAgentVerification.errorCode(diagnostics: diagnostics, exitCode: cli.exitCode)
            return .failure(code: code, message: friendlyExitMessage(tool: tool, diagnostics: diagnostics, code: code))
        }
        guard let text = tool.headlessAnswer(stdout: cli.stdout),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // `agy` can finish with exit 0 and an ERROR result; classify its reason when it names one.
            let diagnostics = tool.diagnostics(stdout: cli.stdout, stderr: cli.stderr)
            let code = agyRecitation(tool: tool, cli: cli)
                ?? LocalAgentVerification.errorCode(diagnostics: diagnostics, exitCode: cli.exitCode)
            if tool == .gemini, !code.hasPrefix("cli_exit_") {
                return .failure(code: code, message: friendlyExitMessage(tool: tool, diagnostics: diagnostics, code: code))
            }
            return .failure(code: "cli_bad_response",
                            message: "The \(tool.displayName) returned an unreadable response.")
        }
        return .success(text)
    }

    /// The final event decides whether there is usable text. Usage-limit reasons can appear in the result
    /// or in stderr, including when the CLI exits 0.
    static func classifyClaude(_ cli: CLIRun, stream: ClaudeStreamOutput, now: Date, byPlan: Bool = true) -> InvokeOutcome {
        let envelope = stream.envelope
        let isError = envelope?["is_error"] as? Bool == true
        if cli.exitCode == 0, !isError, let text = envelope?["result"] as? String, !text.isEmpty {
            return .success(text)
        }
        // Only diagnostic fields can describe an error. Other event fields can contain an incidental 429.
        let reasons = [
            envelope?["result"] as? String ?? "",
            (envelope?["errors"] as? [String] ?? []).joined(separator: "\n"),
            cli.stderr,
        ] + (envelope == nil ? stream.diagnostics : [])
        let diagnostics = reasons.joined(separator: "\n")
        let tool = LocalAgentTool.claude
        let code = LocalAgentVerification.errorCode(diagnostics: diagnostics, exitCode: cli.exitCode)
        if code == "cli_not_logged_in" {
            return .failure(code: code, message: LocalAgentVerification.cliNotLoggedIn.message(tool: tool))
        }
        let limitReasons = reasons.filter(LocalAgentWindowTransport.isUsageLimit)
        if !limitReasons.isEmpty {
            guard byPlan else {
                return .failure(code: "cli_rate_limited", message: "Claude Code reached a rate or usage limit. Check the CLI account and try again.")
            }
            let reset = limitReasons.lazy.compactMap { pacingReset($0, now: now) }.first
            let when = reset.map { " It resets \(usageWindowHint(for: $0, now: now))." } ?? ""
            return .usageLimited(reset: reset, message: "Your Claude plan's usage limit is reached.\(when) Reading "
                                 + "waits for it and goes on with the plan; nothing is sent to a key.")
        }
        if cli.exitCode != 0 || isError {
            // The narrower Claude plan-limit detector above can distinguish a real usage window.
            let generic = cli.exitCode == 0 ? "cli_error" : "cli_exit_\(cli.exitCode)"
            let failureCode = code == "cli_rate_limited" || code == "cli_exit_0" ? generic : code
            return .failure(code: failureCode,
                            message: LocalAgentVerification(code: failureCode).message(tool: tool))
        }
        return .failure(code: "cli_bad_response", message: "The Claude Code CLI returned an unreadable response.")
    }

    static let claudeAPICredentialVariables = LocalAgentTool.claude.inheritedCredentialVariables

    /// W52.proc-agy-refusal-fallback: `agy`'s result event names Gemini's recitation stop, and nothing the shared
    /// classifier reads (sign-in, usage limit, network, setup) explains the failure first. nil otherwise.
    static func agyRecitation(tool: LocalAgentTool, cli: CLIRun) -> String? {
        guard tool == .gemini else { return nil }
        let code = LocalAgentVerification.errorCode(diagnostics: tool.diagnostics(stdout: cli.stdout, stderr: cli.stderr),
                                                    exitCode: cli.exitCode)
        guard code.hasPrefix("cli_exit_"),
              tool.resultErrors(stdout: cli.stdout).contains(where: LocalAgentVerification.isAgyRecitation) else { return nil }
        return LocalAgentVerification.recitationCode
    }

    /// Names Gemini's refusal the way the direct route does ("Recitation"), so the page's failure reads the same.
    static func recitationMessage(tool: LocalAgentTool) -> String {
        "\(tool.displayName) declined to transcribe this page (Recitation: Gemini stops on reprinted or copyrighted text)."
    }

    private static func friendlyExitMessage(tool: LocalAgentTool, diagnostics: String, code: String) -> String {
        if tool == .gemini, code == LocalAgentVerification.recitationCode { return recitationMessage(tool: tool) }
        guard code == "cli_rate_limited" else { return LocalAgentVerification(code: code).message(tool: tool) }
        let now = Date()
        if let reset = parseUsageWindowReset(fromStderr: diagnostics, now: now) {
            return "\(tool.displayName) usage limit reached — resets \(usageWindowHint(for: reset, now: now)). Retry this page after the reset."
        }
        return "\(tool.displayName) usage limit reached. Retry this page after the reset."
    }

    private static func failure(code: String, message: String) -> OCRResult {
        OCRResult(text: nil, classification: nil, errorMessage: message, errorCode: code)
    }

    // MARK: - Usage-window pacing (pure; unit-tested by scripts/localagent-pacing-test.swift)

    /// Extract when a subscription usage window resets from a CLI's rate-limit message, so a bulk OCR
    /// run can pace to that window (W13.cli-4) instead of hammering it, and the message can say when the
    /// subscription frees up. Subprocess calls bypass `NetworkSession`'s HTTP `Retry-After` handling, so
    /// this is the CLI-side analog. Pure + deterministic given `now`/`calendar` (the standalone pacing
    /// test asserts exact instants). Recognizes the common phrasings, else returns nil (the caller still
    /// knows it is rate-limited from the `cli_rate_limited` code):
    ///   • relative — "try again in 45 minutes", "retry after 30s", "resets in 2h 13m", "in about 3 hours"
    ///   • bare Retry-After seconds — "retry after 120"
    ///   • absolute local clock time (Claude Code's form) — "resets 3pm", "resets at 10:59pm",
    ///     "resets at 15:00" → the NEXT occurrence of that clock time at/after `now`.
    ///
    /// A relative "wait" duration is only parsed after an explicit wait-trigger ("resets in", "try again
    /// in", …) so a WINDOW size like "5-hour limit reached, resets 3pm" is read as the absolute 3pm, not
    /// "5 hours from now". `.current` in production uses the user's locale/timezone (matching how the CLI
    /// prints the reset); the test injects a fixed UTC calendar.
    static func parseUsageWindowReset(fromStderr stderr: String, now: Date,
                                      calendar: Calendar = .current) -> Date? {
        let s = stderr.lowercased()
        // Claude Code's older form: "Claude AI usage limit reached|1763600000", the reset in Unix seconds (milliseconds
        // when it has 13 digits).
        if let r = s.range(of: #"limit reached\|\d{9,13}(?!\d)"#, options: .regularExpression),
           let n = Double(s[r].split(separator: "|").last ?? "") {
            return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n)
        }
        // A date and a clock time, as a weekly window prints it: "resets Nov 24, 9am", "resets nov 24 at 9:30am".
        if let d = datedReset(in: s, now: now, calendar: calendar) { return d }
        if let secs = relativeResetSeconds(in: s), secs > 0 {
            return now.addingTimeInterval(secs)
        }
        if let (hour, minute) = absoluteResetClock(in: s) {
            return nextOccurrence(hour: hour, minute: minute, at: now, calendar: calendar)
        }
        return nil
    }

    /// The reset a page waiting on the plan sleeps to (W41.app-claude-plan-reading). A bare clock time is read as its
    /// next occurrence, so one printed just after the window reset ("resets 3pm" at 3:01) would read as tomorrow and
    /// stall a batch for a day: a bare clock time more than 22 hours ahead is taken as unknown instead, so the page
    /// tries the plan again after `UsageWindowPacing.unknownWait`. A five-hour window's clock is never that far ahead; a
    /// weekly one prints its date (`datedReset`).
    static func pacingReset(_ message: String, now: Date, calendar: Calendar = .current) -> Date? {
        guard let reset = parseUsageWindowReset(fromStderr: message, now: now, calendar: calendar) else { return nil }
        let s = message.lowercased()
        let bareClock = relativeResetSeconds(in: s) == nil && s.range(of: #"limit reached\|\d"#, options: .regularExpression) == nil
            && datedReset(in: s, now: now, calendar: calendar) == nil
        return bareClock && reset.timeIntervalSince(now) > 22 * 3600 ? nil : reset
    }

    private static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// "resets nov 24, 9am" / "resets on nov 24 at 9:30 pm" → that instant in `calendar`, in this year, or next year when
    /// it is more than a day past.
    private static func datedReset(in s: String, now: Date, calendar: Calendar) -> Date? {
        guard let re = try? NSRegularExpression(pattern:
            #"(?:reset(?:s|ting)?|again|available|back)\s*(?:on\s*)?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s*(?:at\s*)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#)
        else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              let month = monthNames.firstIndex(of: ns.substring(with: m.range(at: 1))).map({ $0 + 1 }),
              let day = Int(ns.substring(with: m.range(at: 2))),
              var hour = Int(ns.substring(with: m.range(at: 3))) else { return nil }
        let minute = m.range(at: 4).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 4))) ?? 0) : 0
        let ampm = m.range(at: 5).location != NSNotFound ? ns.substring(with: m.range(at: 5)) : ""
        if ampm == "pm" && hour < 12 { hour += 12 }
        if ampm == "am" && hour == 12 { hour = 0 }
        guard (1...31).contains(day), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var comps = DateComponents(year: calendar.component(.year, from: now), month: month, day: day, hour: hour,
                                   minute: minute, second: 0)
        guard var d = calendar.date(from: comps) else { return nil }
        if d < now.addingTimeInterval(-86_400) {
            comps.year = (comps.year ?? 0) + 1
            d = calendar.date(from: comps) ?? d
        }
        return d
    }

    /// A short human phrase for when a usage window frees up ("around 3:15 PM"), for the friendly
    /// rate-limit message. Pure; `now` reserved for future same-day/next-day wording. English-only, like
    /// the app's other status text (`en_US_POSIX` ⇒ deterministic "h:mm a").
    static func usageWindowHint(for reset: Date, now: Date, calendar: Calendar = .current) -> String {
        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "h:mm a"
        return "around \(fmt.string(from: reset))"
    }

    /// Wait-triggers that legitimately precede a relative reset duration (so a window *size* isn't read
    /// as a wait). Order-independent; the earliest match anchors the scan.
    private static let relativeResetTriggers = [
        "resets in", "reset in", "resetting in", "try again in", "retry in", "retry after",
        "available again in", "available in", "again in", "back in", "wait about", "in about",
    ]

    /// Sum of duration tokens that appear AFTER the earliest wait-trigger, in seconds (nil if none).
    private static func relativeResetSeconds(in s: String) -> Double? {
        var anchor: String.Index?
        for t in relativeResetTriggers {
            if let r = s.range(of: t), anchor == nil || r.upperBound < anchor! { anchor = r.upperBound }
        }
        guard let start = anchor else { return nil }
        let tail = String(s[start...])
        let ns = tail as NSString
        let full = NSRange(location: 0, length: ns.length)

        // Compound / single units: "2h 13m", "45 minutes", "30s", "1 day".
        var total = 0.0
        var matched = false
        if let re = try? NSRegularExpression(pattern: #"(\d+)\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|days?|d)\b"#) {
            for match in re.matches(in: tail, range: full) {
                guard let n = Double(ns.substring(with: match.range(at: 1))) else { continue }
                switch ns.substring(with: match.range(at: 2)).first {
                case "h": total += n * 3600; matched = true
                case "m": total += n * 60;   matched = true
                case "s": total += n;        matched = true
                case "d": total += n * 86400; matched = true
                default:  break
                }
            }
        }
        if matched { return total }

        // Bare number right after the trigger ⇒ HTTP-style Retry-After delta seconds ("retry after 120").
        if let re = try? NSRegularExpression(pattern: #"^\s*(\d+)\b"#),
           let m = re.firstMatch(in: tail, range: full),
           let n = Double(ns.substring(with: m.range(at: 1))) {
            return n
        }
        return nil
    }

    /// Parse an absolute reset clock time ("resets 3pm" / "reset at 10:59pm" / "resets at 15:00").
    private static func absoluteResetClock(in s: String) -> (hour: Int, minute: Int)? {
        guard let re = try? NSRegularExpression(
            pattern: #"(?:reset(?:s|ting)?|again|available|back)\s*(?:at\s*)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#)
        else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              var hour = Int(ns.substring(with: m.range(at: 1))) else { return nil }
        let minute = m.range(at: 2).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 2))) ?? 0) : 0
        let ampm = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ""
        if ampm == "pm" && hour < 12 { hour += 12 }
        if ampm == "am" && hour == 12 { hour = 0 }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    /// The next wall-clock occurrence of `hour:minute` at or after `now` (today if still ahead, else
    /// tomorrow) — a usage window that "resets 3pm" means the upcoming 3pm.
    private static func nextOccurrence(hour: Int, minute: Int, at now: Date, calendar: Calendar) -> Date? {
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = hour; comps.minute = minute; comps.second = 0
        guard let candidate = calendar.date(from: comps) else { return nil }
        if candidate > now { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
    }

    // MARK: - Subprocess plumbing (pure Foundation; no shell)

    /// Result of one raw subprocess run.
    struct CLIRun: Sendable {
        let exitCode: Int32     // process exit status, or -2 if it never exited (killed after timeout)
        let stdout: String
        let stderr: String
        let timedOut: Bool
        let spawnFailed: Bool
        /// The calling task was cancelled: the child was stopped (or never started), so the output means nothing.
        var cancelled = false
    }

    /// Lets a cancelled task stop the child it started (W36.seg-opt-subscription). Without it a cancelled run's
    /// `claude -p` calls ran on to their timeout, spending the user's plan on answers nobody would read.
    final class ProcessCanceller: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var pgid: pid_t?
        private var cancelled = false

        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

        /// Returns the child's process group when it leads its own group (never the app's own group).
        /// Foundation launches each `Process` as its own process-group leader (`pgid == pid`), and
        /// descendants inherit that group, so signalling `-group` reaches the whole tree safely.
        static func processGroup(of process: Process) -> pid_t? {
            let pid = process.processIdentifier
            guard pid > 0 else { return nil }
            let group = getpgid(pid)
            guard group > 0, group == pid, group != getpgid(0) else { return nil }
            return group
        }

        /// Called once the child is running. A cancel that came first stops it at once.
        func attach(_ p: Process, pgid: pid_t? = nil) {
            let group = pgid ?? Self.processGroup(of: p)
            lock.lock()
            process = p
            self.pgid = group
            let stopNow = cancelled
            lock.unlock()
            if stopNow { Self.stop(p, pgid: group) }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let p = process
            let group = pgid
            lock.unlock()
            if let p { Self.stop(p, pgid: group) }
        }

        /// Clear the attached process and pgid once `runProcess` finishes, so a late `cancel()`
        /// after exit can never signal a recycled process-group id.
        func detach() {
            lock.lock()
            process = nil
            pgid = nil
            lock.unlock()
        }

        /// SIGTERM, then SIGKILL after 3 s if the child is still there, targeting the whole process group.
        static func stop(_ p: Process, pgid: pid_t? = nil) {
            guard p.isRunning else { return }
            let group = pgid ?? processGroup(of: p)
            if let group {
                kill(-group, SIGTERM)
            } else {
                p.terminate()
            }
            let pid = p.processIdentifier
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 3) {
                if p.isRunning {
                    if let group { kill(-group, SIGKILL) } else { kill(pid, SIGKILL) }
                }
            }
        }
    }

    /// Tracks every live `LocalAgentClient.runProcess` child so app termination can synchronously
    /// stop (SIGTERM → brief grace → SIGKILL) the entire process group of every in-flight CLI before exit.
    private final class ActiveProcessRegistry: @unchecked Sendable {
        private struct Entry {
            let process: Process
            let pgid: pid_t?
        }
        private let lock = NSLock()
        private var entries: [UUID: Entry] = [:]
        private var shuttingDown = false

        var isShuttingDown: Bool {
            lock.lock(); defer { lock.unlock() }
            return shuttingDown
        }

        func register(_ process: Process, pgid: pid_t?) -> UUID? {
            let id = UUID()
            lock.lock()
            defer { lock.unlock() }
            if shuttingDown { return nil }
            entries[id] = Entry(process: process, pgid: pgid)
            return id
        }

        func unregister(_ id: UUID) {
            lock.lock()
            entries.removeValue(forKey: id)
            lock.unlock()
        }

        func stopAll(shuttingDown: Bool, graceSeconds: Double) {
            lock.lock()
            if shuttingDown { self.shuttingDown = true }
            let snapshot = Array(entries.values)
            entries.removeAll()
            lock.unlock()
            guard !snapshot.isEmpty else { return }

            for entry in snapshot {
                if let pgid = entry.pgid {
                    kill(-pgid, SIGTERM)
                } else if entry.process.isRunning {
                    entry.process.terminate()
                }
            }

            let graceDeadline = DispatchTime.now() + graceSeconds
            while snapshot.contains(where: { $0.process.isRunning }), DispatchTime.now() < graceDeadline {
                usleep(20_000)
            }

            for entry in snapshot {
                if let pgid = entry.pgid {
                    if entry.process.isRunning || kill(-pgid, 0) == 0 {
                        kill(-pgid, SIGKILL)
                    }
                } else if entry.process.isRunning {
                    kill(entry.process.processIdentifier, SIGKILL)
                }
            }

            let killDeadline = DispatchTime.now() + 1.0
            while snapshot.contains(where: { $0.process.isRunning }), DispatchTime.now() < killDeadline {
                usleep(10_000)
            }
        }

        #if DEBUG
        func resetShuttingDown() {
            lock.lock()
            shuttingDown = false
            lock.unlock()
        }
        #endif
    }

    private static let activeProcesses = ActiveProcessRegistry()

    /// Synchronously stop every live CLI child process and its process group (SIGTERM, brief grace,
    /// then SIGKILL). Called from `ProcessorAppDelegate.applicationWillTerminate` so quitting mid-run
    /// never strands subscription CLI children or their descendants.
    static func stopAllRunningProcesses(shuttingDown: Bool = true, graceSeconds: Double = 1.5) {
        activeProcesses.stopAll(shuttingDown: shuttingDown, graceSeconds: graceSeconds)
    }

    #if DEBUG
    static func _testResetShuttingDown() {
        activeProcesses.resetShuttingDown()
    }
    #endif

    /// Thread-safe accumulator so the concurrent pipe-drain closures are Swift-6 Sendable-clean.
    private final class PipeSink: @unchecked Sendable {
        private let lock = NSLock()
        private var buf = Data()
        func set(_ d: Data) { lock.lock(); buf = d; lock.unlock() }
        var value: Data { lock.lock(); defer { lock.unlock() }; return buf }
    }

    /// Resolve the terminal search path without sending any document content to the shell.
    static func readLoginPath(shell: String, home: String, environment: [String: String]? = nil) async -> [String] {
        let marker = "ARCHIVE_PROCESSOR_PATH_\(UUID().uuidString)="
        // Use an interactive login shell so .zshrc and equivalent Node setup are visible. Only the
        // marked PATH line is read. Credentials and startup messages never reach the CLI or the UI.
        let result = await LocalAgentClient.runAsync(binaryPath: shell,
            args: ["-l", "-i", "-c", "printf '\\n%s\\n' \"\(marker)$PATH\""], stdinText: "", timeout: 4,
            currentDirectory: URL(fileURLWithPath: home),
            unsetEnvironment: LocalAgentTool.allCases.flatMap(\.inheritedCredentialVariables),
            environment: environment)
        guard !result.timedOut, result.exitCode == 0,
              let line = result.stdout.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(marker) }) else {
            return []
        }
        return line.dropFirst(marker.count).split(separator: ":").map(String.init)
    }

    /// Async wrapper — the blocking `Process` work runs off the cooperative pool. Cancelling the calling task
    /// stops the child (SIGTERM, then SIGKILL) and returns a run marked `cancelled`.
    static func runAsync(binaryPath: String, args: [String], stdinText: String,
                         timeout: TimeInterval, currentDirectory: URL? = nil,
                         unsetEnvironment: [String] = [], environment: [String: String]? = nil,
                         searchDirectories: [String]? = nil, preserveEnvironment: Bool = false,
                         canceller: ProcessCanceller = ProcessCanceller()) async -> CLIRun {
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    cont.resume(returning: runProcess(binaryPath: binaryPath, args: args,
                                                      stdinText: stdinText, timeout: timeout,
                                                      currentDirectory: currentDirectory, canceller: canceller,
                                                      unsetEnvironment: unsetEnvironment, environment: environment,
                                                      searchDirectories: searchDirectories,
                                                      preserveEnvironment: preserveEnvironment))
                }
            }
        } onCancel: {
            canceller.cancel()
        }
    }

    /// Spawn `binaryPath` with `args`, feed `stdinText` on stdin then close it, drain stdout+stderr
    /// concurrently (no pipe-buffer deadlock), and enforce a hard timeout (SIGTERM → SIGKILL).
    ///
    /// Kept behaviourally identical to `scripts/localagent-mechanism-test.swift`, the standalone $0
    /// test that exercises this exact spawn/drain/timeout logic against the committed fake CLI. The cancel hook,
    /// the exit signalled by `terminationHandler` (W36.seg-opt-subscription) are not in that copy;
    /// `SegmentationPlanTestDriver` tests them, the no-SIGPIPE stdin and the background stdin write (S-184).
    static func runProcess(binaryPath: String, args: [String], stdinText: String,
                           timeout: TimeInterval, currentDirectory: URL? = nil,
                           canceller: ProcessCanceller? = nil, unsetEnvironment: [String] = [],
                           environment: [String: String]? = nil, searchDirectories: [String]? = nil,
                           preserveEnvironment: Bool = false) -> CLIRun {
        if canceller?.isCancelled == true || activeProcesses.isShuttingDown {
            return CLIRun(exitCode: -1, stdout: "", stderr: "", timedOut: false, spawnFailed: false, cancelled: true)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = args
        // The segmentation windows (W36.seg-opt-engine) run `claude -p` in a temp dir holding the window's
        // pages, because prompt w1 says the files are in the current directory. Nil ⇒ inherited, as before.
        if let currentDirectory { proc.currentDirectoryURL = currentDirectory }
        if preserveEnvironment {
            var env = environment ?? ProcessInfo.processInfo.environment
            for key in unsetEnvironment { env.removeValue(forKey: key) }
            proc.environment = env
        } else {
            proc.environment = LocalAgentBinary.environment(environment ?? ProcessInfo.processInfo.environment,
                binary: binaryPath, home: NSHomeDirectory(), removing: unsetEnvironment,
                // Nil ⇒ the latest login-shell scan, so a caller that passes none still finds its runtime (S-356).
                searchDirectories: searchDirectories ?? LocalAgentDiscovery.currentSearchDirectories())
        }

        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        // Exit is signalled by the termination handler, set before the launch. `waitUntilExit()` on a GCD thread
        // was measured missing an exit (1 call in 60, three at once: the child had exited with its full output and
        // the wait ran on to the timeout), which cost a window its answer and a cancel its promptness.
        let exitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in exitSem.signal() }
        do {
            try proc.run()
        } catch {
            return CLIRun(exitCode: -1, stdout: "", stderr: "", timedOut: false, spawnFailed: true)
        }
        let pgid = ProcessCanceller.processGroup(of: proc)
        if pgid == nil && proc.isRunning {
            NSLog("[LocalAgentClient] Warning: child pid=%d is not its own process-group leader; grandchild cleanup on cancel/quit may be incomplete",
                  proc.processIdentifier)
        }
        guard let registryID = activeProcesses.register(proc, pgid: pgid) else {
            if let pgid { kill(-pgid, SIGKILL) } else if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            return CLIRun(exitCode: -1, stdout: "", stderr: "", timedOut: false, spawnFailed: false, cancelled: true)
        }
        defer {
            activeProcesses.unregister(registryID)
            canceller?.detach()
        }
        canceller?.attach(proc, pgid: pgid)

        // Concurrent drains: read each pipe to EOF on its own queue so a full buffer never blocks the child.
        let outSink = PipeSink(), errSink = PipeSink()
        let group = DispatchGroup()
        for (handle, sink) in [(outPipe.fileHandleForReading, outSink), (errPipe.fileHandleForReading, errSink)] {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                sink.set(handle.readDataToEndOfFile())
                group.leave()
            }
        }

        // Feed the prompt on stdin, then close so the CLI sees EOF and starts working.
        let inHandle = inPipe.fileHandleForWriting
        // A child stopped by a cancel (or one that dies before reading) closes the pipe: the write must fail with
        // EPIPE, which `try?` drops, rather than raise SIGPIPE, which would end the app.
        _ = fcntl(inHandle.fileDescriptor, F_SETNOSIGPIPE, 1)
        // S-184: the write runs on its own queue, so a CLI that never reads a prompt larger than the pipe cannot
        // hold off the timeout below. Stopping the child closes its read end, and the blocked write then fails.
        let stdinData = stdinText.data(using: .utf8)
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            if let stdinData { try? inHandle.write(contentsOf: stdinData) }
            try? inHandle.close()
            group.leave()
        }

        // Wait for exit with a hard wall-clock timeout.
        var timedOut = false
        if exitSem.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            if let pgid {
                kill(-pgid, SIGTERM)
            } else {
                proc.terminate()                                  // SIGTERM
            }
            if exitSem.wait(timeout: .now() + 3) == .timedOut {
                if let pgid {
                    kill(-pgid, SIGKILL)                          // escalate to full process group
                } else {
                    kill(proc.processIdentifier, SIGKILL)
                }
                _ = exitSem.wait(timeout: .now() + 3)
            }
        }
        let wasCancelled = canceller?.isCancelled == true || activeProcesses.isShuttingDown
        if (timedOut || wasCancelled), let pgid {
            // Reap any descendant still alive in the process group (e.g. a grandchild holding pipes open).
            kill(-pgid, SIGKILL)
        }
        // Reads return once the child's write ends close (on exit / kill).
        _ = group.wait(timeout: .now() + 5)

        // terminationStatus is only valid once the process has actually exited.
        let exitCode: Int32 = proc.isRunning ? -2 : proc.terminationStatus
        return CLIRun(exitCode: exitCode,
                      stdout: String(decoding: outSink.value, as: UTF8.self),
                      stderr: String(decoding: errSink.value, as: UTF8.self),
                      timedOut: timedOut,
                      spawnFailed: false,
                      cancelled: wasCancelled)
    }

    // MARK: - Prompt helper

    /// Append the absolute image path(s) to the OCR prompt so the CLI agent knows which file(s) to read.
    static func augmentWithImagePaths(_ prompt: String, pagePath: String, previousPath: String?) -> String {
        var out = prompt
        if let prev = previousPath {
            out += "\n\nTWO images are provided as files. The PREVIOUS page is at this absolute path:\n\(prev)"
            out += "\nThe page you must classify and transcribe is at this absolute path:\n\(pagePath)"
            out += "\nRead both files, then perform the tasks above on the second (current) page."
        } else {
            out += "\n\nThe page image to classify and transcribe is saved at this absolute path — " +
                   "read it, then perform the tasks above:\n\(pagePath)"
        }
        return out
    }
}
