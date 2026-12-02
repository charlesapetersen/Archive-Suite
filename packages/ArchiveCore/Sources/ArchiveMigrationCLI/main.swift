import ArchiveCore
import Darwin
import Foundation

let usage = """
Usage
  migrate-archive.sh build
  migrate-archive.sh inventory STATE SOURCE [ORIGINALS]
  migrate-archive.sh propose-mapping STATE --offline-template [--image-mode wrap-image-pdf|stage-for-processor]
  migrate-archive.sh dry-run STATE MAPPING.json
  migrate-archive.sh review STATE
  migrate-archive.sh decide STATE --reason CODE[,CODE...] --action accept|skip|review
  migrate-archive.sh decide STATE --answers migration-decisions.json

STATE is an existing private directory outside the source and originals directories.
"""

func run(_ args: [String]) throws {
    if args == ["--help"] || args == ["-h"] { print(usage); return }
    guard args.count >= 2 else { throw MigrationCLIError(usage) }
    let kind = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
    let scope = IOPOL_SCOPE_THREAD
    let prior = getiopolicy_np(kind, scope)
    guard prior >= 0, setiopolicy_np(kind, scope, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
        throw MigrationCLIError("Cannot disable cloud-file downloads.")
    }
    defer { _ = setiopolicy_np(kind, scope, prior) }
    let state = try MigrationSession(args[1])
    switch (args[0], args.count) {
    case ("inventory", 3), ("inventory", 4):
        try state.scan(source: args[2], originals: args.count == 4 ? args[3] : nil)
        print("Inventory saved. Read inventory-report.md in the state directory.")
    case ("propose-mapping", 3), ("propose-mapping", 5):
        guard args[2] == "--offline-template", args.count == 3 || args[3] == "--image-mode" else {
            throw MigrationCLIError(usage)
        }
        try state.offlineStarter(imageMode: args.count == 5 ? args[4] : nil)
        print("Starter saved as migration-starter.json. Inspect it, then use it with dry-run.")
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
    default:
        throw MigrationCLIError(usage)
    }
}

do {
    try run(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data(("Migration: " + error.localizedDescription + "\n").utf8))
    exit(1)
}
