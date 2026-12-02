/// The saved document-break transport, and the route available with the current credentials.
public enum ChatGPTWindowRoute: String, CaseIterable, Codable, Sendable {
    case apiKey
    case plan
    case codexCLI

    public func resolve(hasAPIKey: Bool, hasAppSignIn: Bool, hasCodexCLI: Bool) -> Self? {
        switch self {
        case .codexCLI:
            return hasCodexCLI ? .codexCLI : nil
        case .plan:
            return hasAppSignIn ? .plan : nil
        case .apiKey:
            if hasAPIKey { return .apiKey }
            return hasAppSignIn ? .plan : nil
        }
    }
}
