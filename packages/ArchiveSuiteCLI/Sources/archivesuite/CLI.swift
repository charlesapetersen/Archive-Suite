import AppKit
import ArchiveSuiteOperations
import Darwin
import Foundation
import os

@main
struct CLI {
    @MainActor
    static func main() async {
        _ = umask(0o077)
        do {
            var arguments = Array(CommandLine.arguments.dropFirst())
            if arguments.first == "--read-only" {
                arguments.removeFirst()
                guard arguments.first != "--allow-writes" else { throw ReadFailure.invalidRequest }
            }
            if arguments.first == "--allow-writes" {
                guard arguments.dropFirst().first != "--read-only" else { throw ReadFailure.invalidRequest }
                throw ReadFailure.readOnly
            }
            guard arguments.reduce(0, { $0 + $1.utf8.count + 1 }) <= 128 * 1024 else {
                throw ReadFailure.tooLarge
            }
            let service = ReadService()
            switch arguments {
            case [], ["--help"]:
                print("""
                    Usage: archivesuite [--read-only] <command>
                      mcp
                      config [show|replace]
                      archive search --scope ID [--query TEXT] [--tag TAG] [--date DATE] [--container TEXT]
                      archive get --scope ID --ref REF [--page INDEX] [--cursor CURSOR]
                      archive render-page --scope ID --ref REF --page INDEX [--max-pixels N] [--format json|png]
                      archive stats --scope ID [--by tags|dates|containers]
                      notes search --scope ID [--query TEXT] [--kind note|extract] [--folder REF]
                      notes get --scope ID --ref REF [--cursor CURSOR]
                      notes folders --scope ID
                      open archive|notes --scope ID --ref REF [--page INDEX]

                    Lists accept --limit 1…25 and --cursor CURSOR. Text results accept --format json|text.
                    Page indices start at zero. Config replace reads the complete grant list from standard input.
                    """)
            case ["mcp"], ["mcp", "--read-only"]:
                try await ArchiveMCP.run(service: service)
            case ["mcp", "--allow-writes"]:
                throw ReadFailure.readOnly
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
                switch Array(arguments.prefix(2)) {
                case ["archive", "propose"], ["archive", "stage-improve-ocr"],
                     ["notes", "create"], ["notes", "append"], ["notes", "trash"]:
                    throw ReadFailure.readOnly
                default: break
                }
                if arguments.first == "open" {
                    try open(arguments, service: service)
                    return
                }
                let (request, format) = try Command.read(arguments)
                try service.publish(request, format: format) { bytes in
                    try FileHandle.standardOutput.write(contentsOf: bytes)
                    if format != .png && bytes.count < 8192 {
                        try FileHandle.standardOutput.write(contentsOf: Data([10]))
                    }
                }
            }
        } catch {
            let failure = error as? ReadFailure ?? .unavailable
            let errorData = try? JSONSerialization.data(withJSONObject: ["code": failure.rawValue, "message": failure.message],
                                                        options: [.sortedKeys])
            if let errorData { try? FileHandle.standardError.write(contentsOf: errorData + Data([10])) }
            exit(1)
        }
    }
    @MainActor
    private static func open(_ arguments: [String], service: ReadService) throws {
        guard arguments.count >= 2, let target = HandoffTarget(rawValue: arguments[1]),
              ProcessInfo.processInfo.environment["ARCHIVE_UNATTENDED"] != "1"
        else { throw ReadFailure.unavailable }
        var command = try Command(arguments.dropFirst(2))
        let scope = try command.scope()
        let ref = try command.need("ref")
        let page = try command.optionalInt("page")
        try command.finish()
        try service.handoff(target, scope: scope, ref: ref, pageIndex: page) { url in
            let workspace = NSWorkspace.shared
            guard let app = workspace.urlForApplication(withBundleIdentifier: target.applicationBundleID)
            else { throw ReadFailure.unavailable }
            let launched = DispatchSemaphore(value: 0)
            let outcome = LaunchOutcome()
            workspace.open([url], withApplicationAt: app, configuration: .init()) { application, error in
                outcome.record(application != nil && error == nil)
                launched.signal()
            }
            // Launch Services can deliver completion while the owner's run loop is running.
            let deadline = Date().addingTimeInterval(5)
            while launched.wait(timeout: .now()) == .timedOut {
                guard Date() < deadline else { throw ReadFailure.unavailable }
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            guard outcome.succeeded else { throw ReadFailure.unavailable }
        }
    }

    private final class LaunchOutcome: Sendable {
        private let value = OSAllocatedUnfairLock(initialState: false)
        var succeeded: Bool { value.withLock { $0 } }
        func record(_ success: Bool) { value.withLock { $0 = success } }
    }

}
