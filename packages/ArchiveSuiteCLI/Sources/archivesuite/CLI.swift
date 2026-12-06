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
            let accessFlags = ["--read-only", "--allow-writes"]
            let mode: String?
            if let first = arguments.first, accessFlags.contains(first) {
                mode = arguments.removeFirst()
                guard arguments.first.map(accessFlags.contains) != true,
                      !(arguments.first == "mcp" && arguments.dropFirst().first.map(accessFlags.contains) == true) else {
                    throw ReadFailure.invalidRequest
                }
            } else if arguments.count == 2, arguments.first == "mcp",
                      let flag = arguments.last, accessFlags.contains(flag) {
                mode = arguments.removeLast()
            } else {
                mode = nil
            }
            let allowWrites = mode == "--allow-writes"
            guard arguments.reduce(0, { $0 + $1.utf8.count + 1 }) <= 128 * 1024 else {
                throw ReadFailure.tooLarge
            }
            let service = ReadService()
            switch arguments {
            case [], ["--help"]:
                print("""
                    Usage: archivesuite [--read-only|--allow-writes] <command>
                      mcp
                      config [show|replace]
                      setup claude-code|codex|antigravity|cursor [--print]
                      archive search --scope ID [--query TEXT] [--tag TAG] [--date DATE] [--container TEXT]
                                     [--kind KIND] [--person NAME] [--date-from DATE] [--date-to DATE] [--sort ORDER]
                      archive get --scope ID --ref REF [--page INDEX] [--cursor CURSOR]
                      archive find-in-doc --scope ID --ref REF --query TEXT
                      archive render-page --scope ID --ref REF --page INDEX [--max-pixels N] [--format json|png]
                      archive stats --scope ID [--by tags|dates|containers]
                      archive propose --scope ID --ref REF --base BASE --edits JSON [--page INDEX] [--preview-token TOKEN]
                      archive stage-improve-ocr --scope ID --entries JSON
                      notes search --scope ID [--query TEXT] [--kind note|extract] [--folder REF]
                                   [--tag TAG] [--person NAME] [--date-from DATE] [--date-to DATE] [--sort ORDER]
                      notes get --scope ID --ref REF [--cursor CURSOR]
                      notes folders --scope ID
                      notes stats --scope ID [--by kinds|tags|dates|folders]
                      link resolve --scope ID --url URL
                      notes create --scope ID --kind note|extract --folder REF --title TITLE [--blocks JSON]
                                   [--date DATE --date-precision PRECISION] [--tags JSON]
                      notes append --scope ID --ref REF --base BASE --blocks JSON
                      notes trash --scope ID --ref REF --base BASE
                      open archive|notes --scope ID --ref REF [--page INDEX]

                    Lists accept --limit 1…25 and --cursor CURSOR. Text results accept --format json|text.
                    Sort orders are relevance, date_asc and date_desc.
                    Page indices start at zero. Config replace reads the complete grant list from standard input.
                    """)
            case ["mcp"]:
                try await ArchiveMCP.run(service: service, allowWrites: allowWrites)
            case let args where args.prefix(2) == ["mcp", "--desktop-bundle"]:
                guard !allowWrites else { throw ReadFailure.readOnly }
                guard args.count >= 5 else { throw ReadFailure.invalidRequest }
                // MCPB leaves the exact placeholder in args for a blank optional directory.
                let notes = args[4] == "${user_config.notes_library}" ? "" : args[4]
                let selection = try DesktopSelection(
                    archives: Array(args.dropFirst(5)), notes: notes, exclusions: args[3], readOnly: args[2]
                )
                try await ArchiveMCP.run(service: ReadService(desktop: selection), allowWrites: false)
            case let args where args.first == "setup":
                guard !allowWrites else { throw ReadFailure.invalidRequest }
                try ClientSetup.run(Array(args.dropFirst()))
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
                let command = Array(arguments.prefix(2))
                if command.count == 2, let action = Self.writeCommands[command.joined(separator: " ")] {
                    guard allowWrites else { throw ReadFailure.readOnly }
                    let (request, format) = try Command.write(arguments, action: action)
                    signal(SIGPIPE, SIG_IGN)
                    let response = try await service.prepareWrite(request, allowWrites: allowWrites, format: format)
                    do {
                        try withExtendedLifetime(response) { try output(response.bytes, format: format) }
                    } catch {
                        if let reference = response.recoveryReference { throw WriteRecovery(reference: reference) }
                        throw error
                    }
                    return
                }
                if arguments.first == "open" {
                    try open(arguments, service: service)
                    return
                }
                let (request, format) = try Command.read(arguments)
                try service.publish(request, format: format) { bytes in
                    try output(bytes, format: format)
                }
            }
        } catch let error as ClientSetup.Failure {
            try? FileHandle.standardError.write(contentsOf: Data((error.message + "\n").utf8))
            exit(1)
        } catch {
            let recovery = error as? WriteRecovery
            let failure = recovery == nil ? (error as? ReadFailure ?? .unavailable) : .recoveryRequired
            var fields = ["code": failure.rawValue, "message": failure.message]
            fields["recoveryRef"] = recovery?.reference
            let errorData = try? Wire.encode(fields)
            if let errorData { try? FileHandle.standardError.write(contentsOf: errorData + Data([10])) }
            exit(1)
        }
    }

    private static let writeCommands = [
        "archive propose": "catalogue_propose",
        "archive stage-improve-ocr": "stage_improve_ocr",
        "notes create": "notes_create",
        "notes append": "notes_append",
        "notes trash": "notes_trash",
    ]

    private static func output(_ bytes: Data, format: ReadFormat) throws {
        try FileHandle.standardOutput.write(contentsOf: bytes)
        if format != .png && bytes.count < Wire.textLimit {
            try FileHandle.standardOutput.write(contentsOf: Data([10]))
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
