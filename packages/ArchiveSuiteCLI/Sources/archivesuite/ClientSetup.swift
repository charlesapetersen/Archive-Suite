import Foundation

enum ClientSetup {
    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private enum Client: String {
        case claudeCode = "claude-code"
        case codex, antigravity, cursor

        var executable: String? {
            switch self {
            case .claudeCode: "claude"
            case .codex: "codex"
            case .antigravity, .cursor: nil
            }
        }

        var settingsPath: String {
            self == .cursor ? ".cursor/mcp.json" : ".gemini/config/mcp_config.json"
        }
    }

    private static let serverName = "archivesuite"
    private static let serverArguments = ["mcp", "--read-only"]
    private static let usage = "Usage: archivesuite setup claude-code|codex|antigravity|cursor [--print]"

    static func run(_ arguments: [String]) throws {
        if arguments.isEmpty || arguments == ["--help"] {
            print(usage)
            return
        }
        guard let client = Client(rawValue: arguments[0]),
              arguments.count == 1 || arguments.dropFirst() == ["--print"] else { throw Failure(usage) }
        let preview = arguments.count == 2
        let path = try executablePath()
        if let executable = client.executable {
            let options = client == .claudeCode ? ["--transport", "stdio", "--scope", "user"] : []
            let command = ["mcp", "add"] + options + [serverName, "--", path] + serverArguments
            if preview {
                print(([executable] + command).map(shellQuote).joined(separator: " "))
            } else {
                let getOptions = client == .claudeCode ? [serverName] : [serverName, "--json"]
                let status = try invoke(executable, ["mcp", "get"] + getOptions, quiet: true)
                guard status == 1 else {
                    throw Failure(status == 0 ? "An archivesuite server already exists. Review it in the client settings."
                                  : "Could not check the existing client registration. Use --print for manual setup.")
                }
                guard try invoke(executable, command, quiet: false) == 0 else {
                    throw Failure("Client registration failed. Review the client output above.")
                }
            }
            return
        }
        let entry: [String: Any] = ["command": path, "args": serverArguments]
        if preview {
            let data = try encode(["mcpServers": [serverName: entry]])
            print(String(decoding: data, as: UTF8.self))
            return
        }
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(client.settingsPath)
        do {
            try merge(entry, into: file)
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure("Could not update ~/" + client.settingsPath + ". Use setup " + client.rawValue + " --print for manual setup.")
        }
        print("Read-only Archive Suite server configured in ~/" + client.settingsPath + ".")
    }

    private static func executablePath() throws -> String {
        guard let url = Bundle.main.executableURL else { throw Failure("Could not locate the Archive Suite executable.") }
        return url.resolvingSymlinksInPath().path
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func invoke(_ executable: String, _ arguments: [String], quiet: Bool) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [executable] + arguments
        if quiet {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        try process.run()
        process.waitUntilExit()
        return process.terminationReason == .exit ? process.terminationStatus : -1
    }

    private static func encode(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func merge(_ entry: [String: Any], into file: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        var outcome: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { target in
            outcome = Result {
                var config = [String: Any]()
                do {
                    let attributes = try manager.attributesOfItem(atPath: target.path)
                    guard attributes[.type] as? FileAttributeType == .typeRegular,
                          let data = try JSONSerialization.jsonObject(with: Data(contentsOf: target)) as? [String: Any]
                    else { throw Failure("The client config must be a regular JSON object. Use --print for manual setup.") }
                    config = data
                } catch let error as NSError where error.domain == NSCocoaErrorDomain
                    && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                    // There is no client config yet.
                }
                var servers = [String: Any]()
                if let value = config["mcpServers"] {
                    guard let map = value as? [String: Any] else { throw Failure("The client config has an invalid mcpServers map.") }
                    servers = map
                }
                if let existing = servers[serverName] {
                    guard let existing = existing as? NSDictionary, existing.isEqual(to: entry) else {
                        throw Failure("An archivesuite server already exists. Review it in the client settings.")
                    }
                    return
                }
                servers[serverName] = entry
                config["mcpServers"] = servers
                try (encode(config) + Data([10])).write(to: target, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw Failure("Could not coordinate the client config update.") }
        try outcome.get()
    }
}
