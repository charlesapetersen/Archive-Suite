import ArchiveSuiteOperations
import Darwin
import Foundation

@main
struct CLI {
    static func main() {
        _ = umask(0o077)
        do {
            var arguments = Array(CommandLine.arguments.dropFirst())
            if arguments.first == "--read-only" { arguments.removeFirst() }
            let service = ReadService()
            switch arguments {
            case [], ["--help"]:
                print("Usage: archivesuite [--read-only] config [show|replace]\n"
                      + "config replace reads the complete grant list as JSON from standard input.")
            case ["config"], ["config", "show"]:
                try FileHandle.standardOutput.write(contentsOf: service.showConfiguration() + Data([10]))
            case ["config", "replace"]:
                let limit = 128 * 1024
                var data = Data()
                while data.count <= limit, let chunk = try FileHandle.standardInput.read(upToCount: 8192),
                      !chunk.isEmpty {
                    data.append(chunk)
                }
                try service.replaceConfiguration(data)
            default:
                throw ReadFailure.invalidRequest
            }
        } catch {
            let failure = error as? ReadFailure ?? .unavailable
            let errorData = try? JSONSerialization.data(withJSONObject: ["code": failure.rawValue, "message": failure.message],
                                                        options: [.sortedKeys])
            if let errorData { try? FileHandle.standardError.write(contentsOf: errorData + Data([10])) }
            exit(1)
        }
    }
}
