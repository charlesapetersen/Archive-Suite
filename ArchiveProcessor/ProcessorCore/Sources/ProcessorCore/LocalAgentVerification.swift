import Foundation

/// Maps subprocess diagnostics to fixed user-facing copy. CLI output can contain private paths or credentials.
public enum LocalAgentVerification: Equatable, Sendable {
    case works
    case cliNotFound
    case launchFailed
    case runtimeMissing
    case cliNotLoggedIn
    case cliEntitlementMissing
    case rateLimited
    case offline
    case providerBusy
    case modelUnavailable
    case unsupportedArguments
    case readOnlyNotEnforced
    case badResponse
    case cancelled
    case failed

    public var isUsable: Bool { self == .works || self == .rateLimited }

    public init(code: String?) {
        switch code {
        case "cli_not_found": self = .cliNotFound
        case "cli_spawn_failed": self = .launchFailed
        case "cli_runtime_missing": self = .runtimeMissing
        case "cli_not_logged_in": self = .cliNotLoggedIn
        case "cli_entitlement_missing": self = .cliEntitlementMissing
        case "cli_rate_limited": self = .rateLimited
        case "cli_offline": self = .offline
        case "cli_timeout": self = .providerBusy
        case "cli_model_unavailable": self = .modelUnavailable
        case "cli_unsupported_arguments": self = .unsupportedArguments
        case "cli_read_only_not_enforced": self = .readOnlyNotEnforced
        case "cli_bad_response": self = .badResponse
        case "cli_cancelled": self = .cancelled
        default: self = .failed
        }
    }

    public func message(tool: LocalAgentTool) -> String {
        let name = tool.displayName
        let command = tool.binaryName
        switch self {
        case .works:
            return "\(name) is installed and signed in."
        case .cliNotFound:
            return "\(name) wasn’t found. Install it or run command -v \(command) in Terminal and enter the path in the CLI path field."
        case .launchFailed:
            return "Couldn’t start \(name). Try \(command) --version in Terminal. If it works, check the CLI path."
        case .runtimeMissing:
            return "\(name) is missing a required runtime or helper. Run \(command) --version in Terminal and install the dependency it reports. If it only works in Terminal, set the CLI path to an installation with its runtime available."
        case .cliNotLoggedIn:
            return "\(name) needs you to sign in. \(tool.loginInstruction) Then verify again."
        case .cliEntitlementMissing:
            return "This account lacks access to \(name). Check the account’s CLI entitlement or ask your workspace admin, then verify again."
        case .rateLimited:
            return "\(name) is signed in and has reached its usage limit. Try again after your plan’s usage window resets."
        case .offline:
            return "\(name) couldn’t reach its service. Check your connection and the provider’s status, then verify again."
        case .providerBusy:
            return "\(name) didn’t respond in time. Run \(command) in Terminal to check for a setup or sign-in prompt, then verify again."
        case .modelUnavailable:
            return "\(name) couldn’t use the selected model. Check its name in the CLI model field or clear the field to use the default."
        case .unsupportedArguments:
            return "\(name) rejected the verification command. Update it to the latest version, then verify again."
        case .readOnlyNotEnforced:
            return "\(name) did not honour read-only permissions during verification. Update it before using it with Archive Processor."
        case .badResponse:
            return "\(name) returned no usable answer. Update it and check that it can answer a prompt in Terminal."
        case .cancelled:
            return "Verification was cancelled. Select Detect & Verify to run the check again."
        case .failed:
            return "\(name) couldn’t complete the check. Run \(command) in Terminal and send a short prompt to see what needs attention."
        }
    }

    public static func errorCode(diagnostics: String, exitCode: Int32) -> String {
        let s = diagnostics.lowercased()
        if s.contains("env: node:") || s.contains("env: uv:") || s.contains("node: command not found")
            || s.contains("cannot find module") || s.contains("requires node.js") || s.contains("bad cpu type") {
            return "cli_runtime_missing"
        }
        if s.contains("not logged in") || s.contains("not signed in") || s.contains("please log in") || s.contains("unauthenticated")
            || s.contains("authenticate") || s.contains("sign in") || s.contains("set an auth method")
            || s.contains("invalid_grant") {
            return "cli_not_logged_in"
        }
        if s.contains("not entitled") || s.contains("no access to") || s.contains("does not have access")
            || s.contains("not authorized to use") || s.contains("code assist")
            || s.contains("subscription required") || s.contains("not enabled for")
            || s.contains("isn't enabled") || s.contains("workspace admin") || s.contains("enterprise admin")
            || s.contains("upgrade your plan") || s.contains("requires a paid plan") {
            return "cli_entitlement_missing"
        }
        if s.contains("selected model") || s.contains("model not found") || s.contains("model_not_found")
            || s.contains("unsupported model") || s.contains("model is not supported") {
            return "cli_model_unavailable"
        }
        if s.contains("unknown option") || s.contains("unknown argument") || s.contains("unexpected argument")
            || s.contains("unrecognized option") {
            return "cli_unsupported_arguments"
        }
        if s.contains("usage limit") || s.contains("rate limit") || s.contains("rate_limit")
            || s.contains("rate-limit") || s.contains("weekly limit") || s.contains("quota exceeded")
            || s.contains("resource_exhausted") || s.contains("out of credits") || s.contains("too many requests") {
            return "cli_rate_limited"
        }
        if s.contains("enotfound") || s.contains("econnrefused") || s.contains("econnreset")
            || s.contains("unable to connect") || s.contains("failed to connect")
            || s.contains("network is unreachable") || s.contains("network error") {
            return "cli_offline"
        }
        return "cli_exit_\(exitCode)"
    }

    /// W52.proc-agy-refusal-fallback: Gemini behind `agy` stopped on reprinted text (its API's `RECITATION` finish, or
    /// a copyright block). A second reader can read such a page; retrying the same CLI cannot. Only `agy` gets this
    /// code, and only from its result event's `error` (`LocalAgentTool.resultErrors`), never from stderr or a prompt
    /// echo, and only when `errorCode` found no sign-in, limit, network or setup cause first.
    public static let recitationCode = "cli_recitation"

    public static func isAgyRecitation(resultError: String) -> Bool {
        let s = resultError.lowercased()
        return s.contains("recitation") || s.contains("copyrighted") || s.contains("copyright block")
            || s.contains("copyright infringement") || s.contains("due to copyright")
    }

    /// A short answer with no transcription header in which the model declines, in the first person, to transcribe or
    /// reproduce the page on copyright grounds — `agy` can report Gemini's refusal as a SUCCESS whose response is the
    /// apology. A page's own text (a copyright verso, a letter that "cannot attend the recitation") lacks one of the
    /// three parts, and a transcribed page carries the OCR header.
    public static func isRecitationRefusal(answer: String, hasTranscriptionHeader: Bool) -> Bool {
        guard !hasTranscriptionHeader else { return false }
        let s = answer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "’", with: "'")
        guard !s.isEmpty, s.count <= 600, s.contains("copyright") || s.contains("recitation") else { return false }
        let declines = ["i can't", "i cannot", "i am unable", "i'm unable", "i won't", "i am not able", "i'm not able"]
        let intents = ["transcribe", "reproduce", "provide the text", "provide a transcription", "copy the text"]
        let declined = declines.contains { s.hasPrefix($0) || s.contains(" " + $0) || s.contains("\n" + $0) }
        return declined && intents.contains { s.contains($0) }
    }
}
