import Foundation
import ProcessorCore

/// Finder's environment can omit the paths set up by a terminal or Node version manager.
/// Read the login shell's PATH once per scan and reuse it when launching the CLI's runtime.
actor LocalAgentDiscovery {
    static let shared = LocalAgentDiscovery()
    private var loginPath: Task<[String], Never>?

    struct Scan: Sendable {
        let directories: [String]

        var installed: Set<LocalAgentTool> {
            Set(LocalAgentTool.allCases.filter { binary(for: $0) != nil })
        }

        func binary(for tool: LocalAgentTool, override: String = "") -> String? {
            LocalAgentDiscovery.binary(for: tool, override: override, directories: directories)
        }
    }

    func scan(refresh: Bool = false) async -> Scan {
        if refresh || loginPath == nil {
            loginPath = Task { await Self.readLoginPath() + Self.defaultSearchDirectories() }
        }
        let directories = await loginPath?.value ?? []
        return Scan(directories: directories)
    }

    nonisolated static func binary(for tool: LocalAgentTool, override: String,
                                   directories: [String]? = nil) -> String? {
        let override = override.trimmingCharacters(in: .whitespacesAndNewlines)
        let search = override.isEmpty ? (directories ?? defaultSearchDirectories()) : []
        return LocalAgentBinary.resolve(name: tool.binaryName, override: override, home: NSHomeDirectory(),
                                        searchDirectories: search) { path in
            #if DEBUG
            if override.isEmpty, let fixture = fixtureDirectory, !path.hasPrefix(fixture + "/") { return false }
            #endif
            var isDirectory: ObjCBool = false
            let files = FileManager.default
            return files.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
                && files.isExecutableFile(atPath: path)
        }
    }

    nonisolated private static func defaultSearchDirectories() -> [String] {
        #if DEBUG
        if let fixture = fixtureDirectory { return [fixture] }
        #endif
        let env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let nvm = URL(fileURLWithPath: env["NVM_DIR"] ?? "\(home)/.nvm")
            .appendingPathComponent("versions/node", isDirectory: true)
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        let nvmBins = versions.filter { $0.hasPrefix("v") }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { nvm.appendingPathComponent($0).appendingPathComponent("bin").path }
        return (env["PATH"] ?? "").components(separatedBy: ":") + ["\(home)/.volta/bin"] + nvmBins
    }

    private static func readLoginPath() async -> [String] {
        #if DEBUG
        if fixtureDirectory != nil { return [] }
        #endif
        guard let shell = loginShell(), shell.hasPrefix("/"),
              FileManager.default.isExecutableFile(atPath: shell) else { return [] }
        return await readLoginPath(shell: shell, home: NSHomeDirectory())
    }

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

    private static func loginShell() -> String? {
        var user = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return buffer.withUnsafeMutableBufferPointer { bytes in
            guard getpwuid_r(getuid(), &user, bytes.baseAddress, bytes.count, &result) == 0,
                  result != nil, let shell = user.pw_shell else { return nil }
            return String(cString: shell)
        }
    }

    #if DEBUG
    nonisolated private static var fixtureDirectory: String? {
        ProcessorUITestConfiguration.subscriptionCLIFixtures
    }
    #endif
}
