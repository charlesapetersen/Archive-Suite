import Foundation

public enum LocalAgentBinary {
    /// A nonempty override is authoritative. With no override, search fixed absolute paths in order.
    public static func resolve(name: String, override: String, home: String,
                               isExecutable: (String) -> Bool) -> String? {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard NSString(string: trimmed).isAbsolutePath else { return nil }
            return isExecutable(trimmed) ? trimmed : nil
        }

        var candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "\(home)/.npm-global/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        if name == "codex" {
            candidates.append("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        }
        return candidates.first(where: isExecutable)
    }
}
