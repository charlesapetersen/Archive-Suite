import ArchiveCore
import Darwin
import Foundation
import Security

struct MigrationCommandError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

let usage = """
Usage
  migrate-archive.sh build
  migrate-archive.sh inventory STATE SOURCE [ORIGINALS]
  migrate-archive.sh propose-mapping STATE --offline-template [--image-mode wrap-image-pdf|stage-for-processor]
  migrate-archive.sh prepare-disclosure STATE --route ROUTE [--tier 0|1|2]
      [--sample-path PATH] [--sample-row TABLE_PATH ROW] [--excerpt PATH] [--redact REGEX]
  migrate-archive.sh propose-mapping STATE --route ROUTE --confirm-disclosure SHA256 --max-usd DOLLARS
  migrate-archive.sh dry-run STATE MAPPING.json
  migrate-archive.sh review STATE
  migrate-archive.sh decide STATE --reason CODE[,CODE...] --action accept|skip|review
  migrate-archive.sh decide STATE --answers migration-decisions.json
  migrate-archive.sh import STATE DESTINATION
  migrate-archive.sh verify STATE DESTINATION
  migrate-archive.sh containers STATE DESTINATION

STATE is an existing private directory outside the source and originals directories.
ROUTE is local:MODEL[@PORT] (a server on this Mac, port 1234 by default) or openai:gpt-6-luna.
"""

/// The OpenAI account saved by Processor. Keychain may ask for permission on the
/// first confirmed request from this executable.
func processorOpenAIKey() -> String? {
    if let override = ProcessInfo.processInfo.environment["ARCHIVE_MIGRATION_OPENAI_KEY"] {
        return override
    }
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.archiveprocessor.app",
        kSecAttrAccount as String: "OpenAI",
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
        return nil
    }
    return String(data: data, encoding: .utf8)
}

func withoutDownloads<T>(_ body: () throws -> T) throws -> T {
    let kind = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
    let scope = IOPOL_SCOPE_THREAD
    let prior = getiopolicy_np(kind, scope)
    guard prior >= 0, setiopolicy_np(kind, scope, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
        throw MigrationCommandError("Cannot disable cloud-file downloads.")
    }
    defer { _ = setiopolicy_np(kind, scope, prior) }
    return try body()
}

func disclosureOptions(_ args: ArraySlice<String>) throws -> [String: [[String]]] {
    var result: [String: [[String]]] = [:]
    var rest = args
    let repeatable = ["--sample-path", "--sample-row", "--excerpt", "--redact"]
    while let flag = rest.popFirst() {
        let count = flag == "--sample-row" ? 2 : 1
        guard rest.count >= count, repeatable.contains(flag) ||
                (["--tier", "--route", "--confirm-disclosure", "--max-usd"].contains(flag) && result[flag] == nil) else {
            throw MigrationCommandError(usage)
        }
        result[flag, default: []].append(Array(rest.prefix(count)))
        rest = rest.dropFirst(count)
    }
    return result
}

func run(_ args: [String]) async throws {
    if args == ["--help"] || args == ["-h"] { print(usage); return }
    guard args.count >= 2 else { throw MigrationCommandError(usage) }
    let state = try withoutDownloads { try MigrationSession(args[1]) }
    if args[0] == "propose-mapping", args.dropFirst(2).first != "--offline-template" {
        let options = try disclosureOptions(args.dropFirst(2))
        guard Set(options.keys) == ["--route", "--confirm-disclosure", "--max-usd"],
              let route = options["--route"]?.first?.first,
              let confirmed = options["--confirm-disclosure"]?.first?.first,
              let cap = options["--max-usd"]?.first?.first else { throw MigrationCommandError(usage) }
        let mappingRoute = try MappingRoute(route)
        try await state.propose(route: mappingRoute, confirmation: confirmed, cap: cap,
                                credential: { mappingRoute.cloud ? processorOpenAIKey() : nil })
        print("Mapping proposal saved as migration-proposal.json. Read mapping-rationale.md before running dry-run.")
        return
    }

    try withoutDownloads {
        switch (args[0], args.count) {
        case ("inventory", 3), ("inventory", 4):
            try state.scan(source: args[2], originals: args.count == 4 ? args[3] : nil)
            print("Inventory saved. Read inventory-report.md in the state directory.")
        case ("propose-mapping", 3), ("propose-mapping", 5):
            guard args[2] == "--offline-template", args.count == 3 || args[3] == "--image-mode" else {
                throw MigrationCommandError(usage)
            }
            try state.offlineStarter(imageMode: args.count == 5 ? args[4] : nil)
            print("Starter saved as migration-starter.json. Inspect it, then use it with dry-run.")
        case ("prepare-disclosure", _):
            let options = try disclosureOptions(args.dropFirst(2))
            guard options["--confirm-disclosure"] == nil, options["--max-usd"] == nil,
                  let route = options["--route"]?.first?.first,
                  let tier = Int(options["--tier"]?.first?.first ?? "0") else { throw MigrationCommandError(usage) }
            let rows = try (options["--sample-row"] ?? []).map { selection -> MigrationDisclosure.RowSelection in
                guard let row = Int(selection[1]), row > 0 else { throw MigrationCommandError("Use a one-based export row number.") }
                return .init(table: selection[0], row: row)
            }
            try state.prepareDisclosure(route: MappingRoute(route), tier: tier,
                paths: (options["--sample-path"] ?? []).compactMap(\.first), rows: rows,
                excerpts: (options["--excerpt"] ?? []).compactMap(\.first),
                redactions: (options["--redact"] ?? []).compactMap(\.first))
            print("Read llm-disclosure-preview.md and llm-payload.json before confirming the request.")
        case ("dry-run", 3):
            try state.dryRun(args[2])
            print("Dry run saved. Open review-sheet.html in a browser.")
        case ("review", 2):
            try state.review()
            print("Review sheet saved. Open review-sheet.html in a browser.")
        case ("decide", 4) where args[2] == "--answers":
            try state.apply(args[3])
            print("Decisions applied. Open the refreshed review-sheet.html for further edits.")
        case ("decide", 6) where Set([args[2], args[4]]) == ["--action", "--reason"]:
            let action = args[2] == "--action" ? args[3] : args[5]
            let reason = args[2] == "--reason" ? args[3] : args[5]
            try state.decide(action: action, reasons: reason.components(separatedBy: ","))
            print("Decisions applied. Open the refreshed review-sheet.html for further edits.")
        case ("import", 3):
            let result = try state.runImport(.apply, destination: args[2], preparePDF: prepareReadingPDF)
            print("Verified the derived archive. Read verify-report.md in the state directory.")
            if !result.processorIntakeFolders.isEmpty {
                print("To reveal a staged folder in Finder, run its command, then drag the folder into Processor’s Process Files window:")
                for folder in result.processorIntakeFolders {
                    let quotedPath = "'" + folder.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                    print("  open -R \(quotedPath)")
                }
            }
        case ("verify", 3):
            try state.runImport(.verify, destination: args[2], preparePDF: prepareReadingPDF)
            print("Verified the derived archive. Read verify-report.md in the state directory.")
        case ("containers", 3):
            try state.runImport(.containers, destination: args[2], preparePDF: prepareReadingPDF)
            print("Verified the container records. Read migration-receipt.md in the state directory.")
        default:
            throw MigrationCommandError(usage)
        }
    }
}

do {
    try await run(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data(("Migration: " + error.localizedDescription + "\n").utf8))
    exit(1)
}
