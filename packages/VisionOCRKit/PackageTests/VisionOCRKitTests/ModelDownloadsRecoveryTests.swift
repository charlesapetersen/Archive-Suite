import Foundation
import XCTest
@testable import VisionOCRKit

/// W49.proc-s280-verify (S-280): Processor's helper availability & download entry points
/// (`NewspaperLayout`, `ScanNewspaperLayout`, `HandPlacer`) must recover an interrupted
/// replacement from `.download-…/replaced-*` offline, preserve the working copy when a
/// restore move fails, and leave both a concurrent winner and an unrelated live download intact.
final class ModelDownloadsRecoveryTests: XCTestCase {
    private func makeScratchHome(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("s280-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// Creates a minimal runnable `bin/python3` script so `Runner.isRunnable` succeeds without Python.
    private func makeRunnablePython(in root: URL, marker: String) throws {
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let py = bin.appendingPathComponent("python3")
        try "#!/bin/sh\necho \(marker)\n".write(to: py, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: py.path)
        try marker.write(to: root.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
    }

    private func offlineEnv(home: URL) -> [String: String] {
        [
            "VISIONOCR_MODEL_HOME": home.path,
            "VISIONOCR_MODEL_SOURCE": home.appendingPathComponent("offline-missing-source").path,
        ]
    }

    func testProcessorHelpersRecoverInterruptedReplacementsOffline() async throws {
        let fm = FileManager.default
        let home = try makeScratchHome("offline-recover")
        let env = offlineEnv(home: home)

        // 1. Interrupted Runtime replacement sitting in `.download-quit/replaced-Runtime`.
        let replacedRuntime = home.appendingPathComponent(".download-quit/\(ModelDownloads.replacedPrefix)Runtime")
        try makeRunnablePython(in: replacedRuntime, marker: "working-runtime")

        // 2. NewspaperLayout snapshot already in place (or also interrupted).
        guard case .hub(_, let rev, _) = ModelDownloads.Item.newspaperLayout.plan else {
            return XCTFail("newspaperLayout must be a hub plan")
        }
        let nlDestName = URL(fileURLWithPath: ModelDownloads.Item.newspaperLayout.plan.destination).lastPathComponent
        let replacedNL = home.appendingPathComponent("Models/hub/.download-quit/\(ModelDownloads.replacedPrefix)\(nlDestName)/snapshots/\(rev)")
        try fm.createDirectory(at: replacedNL, withIntermediateDirectories: true)
        try "{}".write(to: replacedNL.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try "weights".write(to: replacedNL.appendingPathComponent("model.safetensors"), atomically: true, encoding: .utf8)

        // 3. ScanNewspaperLayout model in `.download-quit/replaced-doclayout-yolo.mlmodelc`.
        let scanDestName = URL(fileURLWithPath: ModelDownloads.Item.scanNewspaperLayout.plan.destination).lastPathComponent
        let replacedScan = home.appendingPathComponent("Models/.download-quit/\(ModelDownloads.replacedPrefix)\(scanDestName)")
        try fm.createDirectory(at: replacedScan, withIntermediateDirectories: true)
        try "scan-ok".write(to: replacedScan.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)

        // 4. HandPlacer (`Hands`) in `.download-quit/replaced-Hands`.
        let replacedHands = home.appendingPathComponent(".download-quit-hands/\(ModelDownloads.replacedPrefix)Hands")
        try makeRunnablePython(in: replacedHands, marker: "working-hands")
        let handsModel = replacedHands.appendingPathComponent("models/McCATMuS_nfd_nofix_V1.mlmodel")
        try fm.createDirectory(at: handsModel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "mlmodel".write(to: handsModel, atomically: true, encoding: .utf8)

        // Control: unrelated live download staging beside the interrupted replacement must survive!
        let unrelatedLive = home.appendingPathComponent(".download-live-other/unpacked/partial.txt")
        try fm.createDirectory(at: unrelatedLive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "live".write(to: unrelatedLive, atomically: true, encoding: .utf8)

        // Availability checks recover offline without touching the unrelated live download.
        XCTAssertTrue(NewspaperLayout.isInstalled(env), "NewspaperLayout.isInstalled should recover interrupted replacement offline")
        XCTAssertTrue(ScanNewspaperLayout.isInstalled(env), "ScanNewspaperLayout.isInstalled should recover interrupted replacement offline")
        XCTAssertTrue(HandPlacer.isInstalled(env), "HandPlacer.isInstalled should recover interrupted replacement offline")
        XCTAssertTrue(fm.fileExists(atPath: unrelatedLive.path), "Unrelated live download must remain untouched")

        // Also test the download entry points directly from the interrupted state offline.
        let dlHome = try makeScratchHome("offline-download")
        let dlEnv = offlineEnv(home: dlHome)
        try makeRunnablePython(in: dlHome.appendingPathComponent(".download-q1/\(ModelDownloads.replacedPrefix)Runtime"), marker: "rt")
        let dlReplacedNL = dlHome.appendingPathComponent("Models/hub/.download-q2/\(ModelDownloads.replacedPrefix)\(nlDestName)/snapshots/\(rev)")
        try fm.createDirectory(at: dlReplacedNL, withIntermediateDirectories: true)
        try "{}".write(to: dlReplacedNL.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try "w".write(to: dlReplacedNL.appendingPathComponent("model.safetensors"), atomically: true, encoding: .utf8)
        let dlReplacedScan = dlHome.appendingPathComponent("Models/.download-q3/\(ModelDownloads.replacedPrefix)\(scanDestName)")
        try fm.createDirectory(at: dlReplacedScan, withIntermediateDirectories: true)
        let dlReplacedHands = dlHome.appendingPathComponent(".download-q4/\(ModelDownloads.replacedPrefix)Hands")
        try makeRunnablePython(in: dlReplacedHands, marker: "hands")
        let dlHandsModel = dlReplacedHands.appendingPathComponent("models/McCATMuS_nfd_nofix_V1.mlmodel")
        try fm.createDirectory(at: dlHandsModel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "mlmodel".write(to: dlHandsModel, atomically: true, encoding: .utf8)

        try await NewspaperLayout.download(environment: dlEnv)
        try await ScanNewspaperLayout.download(environment: dlEnv)
        try await HandPlacer.download(environment: dlEnv)
        XCTAssertTrue(NewspaperLayout.isInstalled(dlEnv))
        XCTAssertTrue(ScanNewspaperLayout.isInstalled(dlEnv))
        XCTAssertTrue(HandPlacer.isInstalled(dlEnv))
    }

    func testNewspaperDetectorsUseSelectedWeightsAndInternalRuntimeOffline() async throws {
        let fm = FileManager.default
        let home = try makeScratchHome("internal")
        let drive = try makeScratchHome("model drive")
        let local = offlineEnv(home: home)
        var external = local
        external[NewspaperLayout.weightsHomeKey] = drive.path
        external["VISIONOCR_NEWSPAPER_SCRIPT"] = home.appendingPathComponent("Runtime/bin/python3").path // Never launched.

        func stageWeights(_ env: [String: String]) throws {
            let snapshot = NewspaperLayout.model(env)
            try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: snapshot.appendingPathComponent("config.json"))
            try Data("stub".utf8).write(to: snapshot.appendingPathComponent("model.safetensors"))
            try fm.createDirectory(at: ScanNewspaperLayout.modelURL(env), withIntermediateDirectories: true)
        }

        try makeRunnablePython(in: home.appendingPathComponent("Runtime"), marker: "internal")
        try stageWeights(local)
        XCTAssertTrue(NewspaperLayout.isInstalled(local))
        XCTAssertTrue(ScanNewspaperLayout.isInstalled(local))
        XCTAssertFalse(NewspaperLayout.isInstalled(external))
        XCTAssertFalse(ScanNewspaperLayout.isInstalled(external))
        XCTAssertEqual(NewspaperLayout.runtimeDownloadMB(environment: external), 0)
        XCTAssertEqual(NewspaperLayout.downloadMB(environment: external), NewspaperLayout.weightsMB)
        XCTAssertEqual(ScanNewspaperLayout.downloadMB(environment: external), ScanNewspaperLayout.weightsMB)

        // The offline source is absent. A failed attempt must stage on the selected volume.
        do {
            try await NewspaperLayout.download(environment: external)
            XCTFail("An internal snapshot must not satisfy an external download")
        } catch {
            XCTAssertTrue(fm.fileExists(atPath: drive.appendingPathComponent("Models/hub").path))
        }
        let models = drive.appendingPathComponent("Models")
        try fm.removeItem(at: models)
        try fm.createSymbolicLink(at: models, withDestinationURL: home.appendingPathComponent("Models"))
        XCTAssertFalse(NewspaperLayout.isInstalled(external))
        XCTAssertFalse(ScanNewspaperLayout.isInstalled(external))
        do {
            try await NewspaperLayout.download(environment: external)
            XCTFail("A redirected cache must not be used")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Reconnect"))
        }
        try fm.removeItem(at: models)
        try stageWeights(external)
        try await NewspaperLayout.download(environment: external)
        try await ScanNewspaperLayout.download(environment: external)
        let command = try NewspaperLayout.command(image: home, out: home, environment: external)
        XCTAssertEqual(command.executable.path, home.appendingPathComponent("Runtime/bin/python3").path)
        XCTAssertEqual(command.arguments.last, NewspaperLayout.model(external).path)
        XCTAssertTrue(NewspaperLayout.model(external).path.hasPrefix(drive.path + "/"))
        XCTAssertTrue(ScanNewspaperLayout.modelURL(external).path.hasPrefix(drive.path + "/"))
        XCTAssertFalse(fm.fileExists(atPath: drive.appendingPathComponent("Runtime").path))

        let offline = home.appendingPathComponent("unmounted")
        try fm.moveItem(at: drive, to: offline)
        XCTAssertFalse(NewspaperLayout.isInstalled(external))
        XCTAssertFalse(ScanNewspaperLayout.isInstalled(external))
        XCTAssertThrowsError(try NewspaperLayout.command(image: home, out: home, environment: external))
        do {
            try await ScanNewspaperLayout.download(environment: external)
            XCTFail("Missing drive must block installation")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Reconnect"))
        }
        XCTAssertFalse(fm.fileExists(atPath: drive.path))
        XCTAssertTrue(ScanNewspaperLayout.isInstalled(local))
        try fm.moveItem(at: offline, to: drive)
        XCTAssertTrue(NewspaperLayout.isInstalled(external))
        XCTAssertTrue(ScanNewspaperLayout.isInstalled(external))
    }

    func testRefusedRestorePreservesWorkingCopyForRetry() throws {
        let fm = FileManager.default
        let home = try makeScratchHome("refused-restore")
        let env = offlineEnv(home: home)
        let staging = home.appendingPathComponent(".download-quit", isDirectory: true)
        let replaced = staging.appendingPathComponent("\(ModelDownloads.replacedPrefix)Runtime", isDirectory: true)
        try makeRunnablePython(in: replaced, marker: "keep-me")

        // Make `home` read-only so moving `replaced-Runtime` back into `home/Runtime` fails with EACCES.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: home.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path) }

        ModelDownloads.sweep(home: home)

        // Restore permissions so we can inspect and retry.
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path)
        XCTAssertTrue(fm.fileExists(atPath: replaced.appendingPathComponent("marker.txt").path),
                      "Refused restore in sweep must preserve the replaced working copy for retry")

        // Retry now succeeds and restores the working copy.
        ModelDownloads.sweep(home: home)
        XCTAssertTrue(ModelDownloads.Item.runtime.installed(env), "Retry after transient restore failure must recover Runtime")
        XCTAssertEqual(try? String(contentsOf: home.appendingPathComponent("Runtime/marker.txt"), encoding: .utf8), "keep-me")
    }

    func testInstallRefusedRestorePreservesWorkingCopyForRetry() async throws {
        let fm = FileManager.default
        let home = try makeScratchHome("install-refused-restore")
        let env = offlineEnv(home: home)
        let sourceDir = try makeScratchHome("install-source")

        // Create a tiny valid hub fixture so `install` downloads offline and reaches `place`.
        let fileBytes = Data("new-weights".utf8)
        let repo = "test/repo"
        let rev = "rev1"
        let filePath = "weights.bin"
        let srcFile = sourceDir.appendingPathComponent("\(repo)/resolve/\(rev)/\(filePath)")
        try fm.createDirectory(at: srcFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileBytes.write(to: srcFile)
        let digest = try ModelDownloads.sha256(srcFile)
        let plan = ModelDownloads.Plan.hub(
            repo: repo, revision: rev,
            files: [.init(path: filePath, bytes: Int64(fileBytes.count), sha256: digest)])

        // Existing working copy at destination.
        let dest = home.appendingPathComponent(plan.destination)
        try fm.createDirectory(at: dest.appendingPathComponent("snapshots/\(rev)"), withIntermediateDirectories: true)
        try "working-original".write(to: dest.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)

        struct SimulatedIOError: Error {}
        do {
            try await ModelDownloads.install(
                plan, home: home, source: .init(release: sourceDir, hub: sourceDir),
                place: { _, _ in throw SimulatedIOError() },
                restore: { _, _ in throw SimulatedIOError() })
            XCTFail("Expected install to throw when place fails")
        } catch is SimulatedIOError {
            // Expected.
        }

        // Destination is absent because restore failed, but the working copy must survive in staging!
        XCTAssertFalse(fm.fileExists(atPath: dest.path))
        ModelDownloads.restoreReplaced(for: plan, home: home)
        XCTAssertEqual(try? String(contentsOf: dest.appendingPathComponent("marker.txt"), encoding: .utf8), "working-original")
        XCTAssertFalse(ModelDownloads.Item.runtime.installed(env))
    }

    func testConcurrentWinnerIsNotOverwritten() throws {
        let home = try makeScratchHome("concurrent-winner")
        let env = offlineEnv(home: home)

        // Concurrent winner already at final destination.
        let winner = home.appendingPathComponent("Runtime", isDirectory: true)
        try makeRunnablePython(in: winner, marker: "winner")

        // Loser left an older replaced-Runtime in staging.
        let loser = home.appendingPathComponent(".download-loser/\(ModelDownloads.replacedPrefix)Runtime", isDirectory: true)
        try makeRunnablePython(in: loser, marker: "loser")

        XCTAssertTrue(ModelDownloads.Item.runtime.installed(env))
        XCTAssertEqual(try? String(contentsOf: winner.appendingPathComponent("marker.txt"), encoding: .utf8), "winner")

        ModelDownloads.sweep(home: home)
        XCTAssertEqual(try? String(contentsOf: winner.appendingPathComponent("marker.txt"), encoding: .utf8), "winner")
    }
}
