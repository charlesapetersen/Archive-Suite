import Foundation
import ProcessorCore

/// Checks that the CLI can start and answer a tiny prompt through the same subprocess path as OCR.
enum LocalAgentValidator {
    typealias Status = LocalAgentVerification

    static func detectAndVerify(config: LocalAgentConfig, scan previousScan: LocalAgentDiscovery.Scan? = nil) async -> Status {
        let scan: LocalAgentDiscovery.Scan
        if let previousScan { scan = previousScan } else { scan = await LocalAgentDiscovery.shared.scan(refresh: true) }
        guard !Task.isCancelled else { return .cancelled }
        guard let binary = scan.binary(for: config.tool, override: config.binaryPath) else {
            return .cliNotFound
        }
        let version = await LocalAgentClient.runAsync(binaryPath: binary, args: ["--version"],
            stdinText: "", timeout: 20, currentDirectory: FileManager.default.temporaryDirectory,
            unsetEnvironment: config.tool.inheritedCredentialVariables, searchDirectories: scan.directories)
        if version.cancelled { return .cancelled }
        if version.spawnFailed { return .launchFailed }
        if version.timedOut { return .providerBusy }
        if version.exitCode != 0 {
            let code = LocalAgentVerification.errorCode(diagnostics: version.stderr + "\n" + version.stdout,
                                                       exitCode: version.exitCode)
            let status = Status(code: code)
            return status == .runtimeMissing ? status : .launchFailed
        }

        return await LocalAgentClient(config: config).probe(binary: binary, searchDirectories: scan.directories)
    }
}
