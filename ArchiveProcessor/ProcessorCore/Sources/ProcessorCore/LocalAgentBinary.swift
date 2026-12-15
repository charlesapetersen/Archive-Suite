import Foundation

public enum LocalAgentBinary {
    private static func installDirectories(home: String) -> [String] {
        ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin"]
    }

    /// A nonempty override is authoritative. With no override, search fixed absolute paths in order.
    public static func resolve(name: String, override: String, home: String,
                               isExecutable: (String) -> Bool) -> String? {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard NSString(string: trimmed).isAbsolutePath else { return nil }
            return isExecutable(trimmed) ? trimmed : nil
        }

        var candidates = (installDirectories(home: home) + ["/usr/bin"]).map { "\($0)/\(name)" }
        if name == "codex" {
            candidates.append("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        }
        return candidates.first(where: isExecutable)
    }

    /// Finder supplies a minimal PATH. Restore common runtime locations for `/usr/bin/env node`
    /// and helpers such as uv, while still invoking the selected CLI by absolute path.
    public static func environment(_ inherited: [String: String], binary: String, home: String,
                                   removing: [String]) -> [String: String] {
        var environment = inherited
        let inheritedPath = (environment["PATH"] ?? "").components(separatedBy: ":")
        let binaryDirectory = URL(fileURLWithPath: binary).deletingLastPathComponent().path
        let directories = [binaryDirectory] + inheritedPath + installDirectories(home: home)
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        environment["PATH"] = directories.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
            .joined(separator: ":")
        if environment["HOME"]?.isEmpty != false { environment["HOME"] = home }
        for key in removing + ["CLAUDECODE"] { environment.removeValue(forKey: key) }
        return environment
    }
}
