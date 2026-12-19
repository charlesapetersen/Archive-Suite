import Foundation
import AppKit
import Combine
import ArchiveCore
import ProcessorCore

/// Owns a live-capture session: the incoming folder, the pairing token, the received photos
/// (grouped as the phone marked them), and the receiver server lifecycle. The `CaptureServer`
/// calls `ingest(...)` for each photo; the UI observes the published state and hands the
/// grouped result off to the OCR pipeline.
@MainActor
final class CaptureSession: ObservableObject {
    @Published private(set) var photos: [CapturedPhoto] = []      // ordered by seq
    @Published private(set) var serverRunning = false
    @Published private(set) var listenPort: UInt16 = 0
    /// The iPhone cable route (W40.i-usb-mac): what `USBMuxBridge` last reported, for the pane's cable line.
    @Published private(set) var androidCableStatus: AOABridge.Status?
    @Published private(set) var cableStatus: USBMuxBridge.Status = .noDevice
    /// The loopback-only port `CaptureServer` splices cable tunnels into (0 while it is not listening).
    @Published private(set) var cableListenPort: UInt16 = 0
    @Published private(set) var lastActivity: Date?
    @Published var statusMessage = "Idle"
    @Published private(set) var connectedDeviceName: String?
    /// Backup Folder sessions holding originals that their capture record cannot account for. Recovery cannot
    /// rebuild their documents without guessing, so it leaves the folder untouched and the pane keeps
    /// pointing at it (separate from the transient `statusMessage`) until the operator recovers it by hand.
    @Published private(set) var damagedManifestSessions: [URL] = []

    /// Headless test seam for manifest durability failures. Nil in production; the closure owns no files
    /// unless the test explicitly writes them.
    var manifestWriteOverride: ((Data, URL) -> Bool)?
    /// A deferred start must not replay the in-memory roster after an ingest manifest write failed.
    private(set) var photoRosterNeedsSave = false

    /// Headless test seam: fires at the exact point a resolved tag card is handed to live processing
    /// (`notifySegmentResolved`), so a test can prove that point is never reached before the decision is
    /// durable. Nil in production.
    var resolvedNotifyHookForTest: ((String) -> Void)?

    private struct PhoneReport: Codable, Equatable {
        let status: PhoneQueueStatus
        let relayPendingRevision: Int64
        let drainedRevision: Int64
        let receivedAt: Date
        var holdsRelayDrain: Bool { relayPendingRevision > drainedRevision }
    }

    @Published private var directPhonePendingCount = 0   // older direct clients lack sender and revision
    private var phonePendingAt: Date?
    @Published private var phoneReports: [UUID: PhoneReport] = [:]
    private var savedRelayReports: [UUID: PhoneReport] = [:]
    private var relayDrainURL: URL { incomingFolder.appendingPathComponent("relay-drain.json") }
    private var hasSeenRelayTraffic = false
    @Published private var aoaDrain = AOADrainLedger()
    private var savedAOADrain = AOADrainLedger()
    nonisolated private static let aoaDrainFile = "aoa-drain.json"
    private var aoaDrainURL: URL { incomingFolder.appendingPathComponent(Self.aoaDrainFile) }
    var aoaPhonePendingCount: Int { aoaDrain.pendingCount }

    private var directPhoneReports: [UUID: PhoneQueueStatus] = [:]
    private var relayWatcherUnavailable = false
    private var relayScanFailed = 0
    private var lastRelayPhotoScan = 0
    private var relayScanExpected = false
    private var firstScanAfterRelayRefresh = 0
    private(set) var relayScanStarted = 0
    private(set) var relayScanFinished = 0

    func relayScanWaitMessage(_ scan: Int) -> String? {
        let requiredScan = max(scan, lastRelayPhotoScan, firstScanAfterRelayRefresh)
        guard relayScanExpected, relayScanFinished < requiredScan else { return nil }
        let relayUnavailable = relayWatcherUnavailable
            || (relayScanFailed == relayScanStarted && relayScanFailed >= requiredScan)
        if !hasSeenRelayTraffic {
            guard !savedRelayReports.isEmpty else { return nil }
            // With only saved zeros, each phone in the relay history can account for its own queue directly.
            if relayUnavailable, savedRelayReports.allSatisfy({ sender, report in
                guard let direct = directPhoneReports[sender] else { return false }
                return direct.pending == 0 && direct.revision >= report.drainedRevision
            }) { return nil }
        }
        return relayUnavailable ? "Drive couldn’t check for more photos." : "Waiting for Drive to check for more photos."
    }

    var relayPhonePendingCount: Int {
        phoneReports.values.lazy.filter(\.holdsRelayDrain).map(\.status.pending).max() ?? 0
    }

    /// A direct heartbeat expires on disconnect. A relay hold needs an explicit newer count from
    /// the same phone, even if the phone changes transport before draining its queue.
    var phonePendingCount: Int {
        let now = Date()
        let legacy = phonePendingAt.map { now.timeIntervalSince($0) < 20 } == true
            ? directPhonePendingCount : 0
        let reported = phoneReports.values.lazy.filter {
            $0.holdsRelayDrain || now.timeIntervalSince($0.receivedAt) < 20
        }.map(\.status.pending).max() ?? 0
        return max(legacy, reported, aoaPhonePendingCount)
    }
    var phonePendingActive: Bool { phonePendingCount > 0 }

    /// What Finish says while a phone reports `pending` items still to hand off. The phones report at least 1
    /// while an End-segment signal awaits its ack (S-227), so 1 can mean no photo at all; above 1 every count is a photo.
    static func phoneSendWaitMessage(_ pending: Int) -> String {
        pending == 1 ? "Waiting for the phone to send its last photo or confirm an ended segment."
            : "Waiting for the phone to send \(pending) more photos."
    }

    @discardableResult
    func updatePhonePending(_ count: Int, status: PhoneQueueStatus? = nil, viaAOA: Bool = false) -> Bool {
        var durable = true
        if let status {
            durable = updateAOADrain(status, viaAOA: viaAOA)
            if status.revision > (directPhoneReports[status.sender]?.revision ?? 0) {
                directPhoneReports[status.sender] = status
            }
            recordPhoneStatus(status, viaRelay: false)
        } else {
            phonePendingAt = Date()
            directPhonePendingCount = count
        }
        // Headless E2E only (W40.i-sim-ui): the count as the Mac received it, for the harness's log.
        if headlessAutostart { FileHandle.standardError.write(Data("LIVECAPTURE_PHONE_PENDING \(count)\n".utf8)) }
        notePhoneContact()
        if processingMode == .live { liveProcessor.phoneStatusChanged() }
        return durable
    }

    private func updateAOADrain(_ status: PhoneQueueStatus, viaAOA: Bool) -> Bool {
        var next = aoaDrain
        next.report(sender: status.sender, revision: status.revision, pending: status.pending, viaAOA: viaAOA,
                    knownRevision: phoneReports[status.sender]?.status.revision ?? 0)
        guard next != savedAOADrain else { return true }
        do {
            try JSONEncoder().encode(next).write(to: aoaDrainURL, options: .atomic)
            aoaDrain = next
            savedAOADrain = next
            return true
        } catch {
            // Keep a positive hold in memory. A failed clearing write leaves the prior hold armed.
            if status.pending > 0 { aoaDrain = next }
            return false
        }
    }

    func beginRelayScan() -> Int {
        relayScanStarted += 1
        return relayScanStarted
    }

    func relayScanCouldNotListObjects(_ scan: Int, from receiver: FileRelayReceiver) {
        guard receiver !== retiringCloudRelay else { return }
        relayScanFailed = scan
        if processingMode == .live { liveProcessor.phoneStatusChanged() }
    }

    func relayPhotoArriving(in scan: Int) {
        hasSeenRelayTraffic = true
        lastRelayPhotoScan = scan
    }

    func endRelayScan(_ scan: Int, checkedPhoneStatus: Bool, from receiver: FileRelayReceiver? = nil) {
        // The old scan can finish writing its receipts, but cannot vouch for the replacement account's queue.
        guard checkedPhoneStatus else { return }
        if let receiver, receiver === retiringCloudRelay { return }
        relayScanFinished = scan
        if processingMode == .live, liveProcessor.pendingFinish { liveProcessor.phoneStatusChanged() }
    }

    func updateRelayPhonePending(_ status: PhoneQueueStatus) {
        let previous = relayPhonePendingCount
        _ = updateAOADrain(status, viaAOA: false)
        recordPhoneStatus(status, viaRelay: true)
        // A delayed positive superseded by a saved zero cannot bring historical activity back.
        if status.pending > 0, phoneReports[status.sender]?.holdsRelayDrain == true {
            hasSeenRelayTraffic = true
        }
        let current = relayPhonePendingCount
        if headlessAutostart, previous != current {
            FileHandle.standardError.write(Data("LIVECAPTURE_RELAY_PENDING \(current)\n".utf8))
        }
    }

    private func recordPhoneStatus(_ status: PhoneQueueStatus, viaRelay: Bool) {
        let previous = phoneReports[status.sender]
        let previousDrained = previous?.drainedRevision ?? 0
        let drained = status.pending == 0 ? max(previousDrained, status.revision) : previousDrained
        let previousRelayPending = previous?.relayPendingRevision ?? 0
        let relayPending = viaRelay && status.pending > 0
            ? max(previousRelayPending, status.revision) : previousRelayPending

        let latest = status.revision > (previous?.status.revision ?? 0)
        let report = PhoneReport(status: latest ? status : previous?.status ?? status,
                                 relayPendingRevision: relayPending, drainedRevision: drained,
                                 receivedAt: latest ? Date() : previous?.receivedAt ?? .distantPast)
        if report != previous { phoneReports[status.sender] = report }
        if relayPending > 0 { saveRelayDrain(report) }
    }

    /// Keep active relay holds and the zeros that superseded them across Mac restarts.
    private func saveRelayDrain(_ report: PhoneReport) {
        let sender = report.status.sender
        let saved: PhoneReport
        if report.holdsRelayDrain {
            saved = report
        } else {
            let zero = PhoneQueueStatus(sender: sender, revision: report.drainedRevision, pending: 0)
            saved = PhoneReport(status: zero, relayPendingRevision: report.relayPendingRevision,
                                drainedRevision: report.drainedRevision, receivedAt: .distantPast)
        }
        guard savedRelayReports[sender] != saved else { return }
        var next = savedRelayReports
        next[sender] = saved
        do {
            try JSONEncoder().encode(next).write(to: relayDrainURL, options: .atomic)
            savedRelayReports = next
        } catch {
            NSLog("Live Capture could not save relay drain state: %@", error.localizedDescription)
        }
    }

    // MARK: - Headless E2E autopilot (Tier-2 test seam; env-gated, PROD-UNCHANGED when unset)

    /// The headless phone↔Mac E2E needs the Mac to resolve tag cards + finalize with no GUI. These three
    /// hooks are ALL gated on the existing headless-launch flag `LIVECAPTURE_AUTOSTART=1` PLUS their own
    /// flag, so with the envs unset (production) they are `false` and nothing below ever runs — behavior is
    /// byte-identical. They reuse the proven `LiveCaptureTestDriver` polling patterns and do NOT alter the
    /// Recovery Core Directive: finalize still deletes a source only after its output is confirmed at the
    /// destination, via the Trash (the `finalize` path is unchanged; we only drive it).
    private var headlessAutostart: Bool { ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSTART"] == "1" }
    /// (a) Auto-resolve each completed document segment's tag card via the EXISTING `skipMacTags`.
    private var headlessAutoSkipTags: Bool {
        headlessAutostart && ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSKIPTAGS"] == "1"
    }
    /// (b) Auto-drive the EXISTING finish→finalize path when the phone signals session-complete.
    private var headlessAutoFinalize: Bool {
        headlessAutostart && ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOFINALIZE"] == "1"
    }
    private var headlessFinalizeStarted = false

    /// (a) Resolve every currently complete-but-unresolved document segment via the SAME `skipMacTags` the
    /// GUI tag card uses (no card, LLM-only tags). Armed by `LIVECAPTURE_AUTOSKIPTAGS`, and also implied by
    /// `LIVECAPTURE_AUTOFINALIZE` (finalize can't proceed while a card is pending, so it must resolve them
    /// the same way). `pendingTagGroup` returns the first unresolved group and `skipMacTags` adds it to
    /// `resolvedGroupIds`, so the loop terminates. No-op in production.
    private func headlessResolvePendingTags() {
        guard headlessAutoSkipTags || headlessAutoFinalize else { return }
        // W23.m7: a failed manifest write now ROLLS the resolve back, so the same card stays pending —
        // stop instead of spinning forever on a group that cannot be persisted. The caller re-enters this
        // (the finalize autopilot polls), so a transient failure is still retried, just not in a hot loop.
        while let g = pendingTagGroup, skipMacTags(groupId: g.id) {}
    }

    /// A relay marker can request the headless Finish button before it is safe to complete the groups.
    /// In production the marker only surfaces cards, once the relay has drained.
    func completeRelaySession() -> Bool {
        if phonePendingActive {
            startHeadlessFinalizeIfRequested()
            return false
        }
        return completeAllOpenDocGroups()
    }

    /// (b)+(c) Launch the headless finish→finalize autopilot once (guarded), when armed. Called from
    /// `completeAllOpenDocGroups`, i.e. when the phone's `POST /session/complete` arrives (LAN) or a cloud
    /// session-complete marker is drained. No-op / never scheduled in production.
    private func startHeadlessFinalizeIfRequested() {
        guard headlessAutoFinalize, !headlessFinalizeStarted else { return }
        // DATA SAFETY: refuse to auto-finalize unattended without an isolated output dir. When
        // LIVECAPTURE_TESTOUT is unset, `LiveCaptureProcessor.currentOutputDirectory` falls back to the
        // real Settings output dir, so an autopilot run would file test pages into the operator's real
        // corpus with no confirmation. Require TESTOUT (mirrors the LiveCaptureTestDriver guard; see the
        // "Archive test-run safety" invariant). No-op in production (never armed there).
        guard let out = ProcessInfo.processInfo.environment["LIVECAPTURE_TESTOUT"], !out.isEmpty else { return }
        headlessFinalizeStarted = true
        Task { @MainActor [weak self] in await self?.runHeadlessFinalize() }
    }

    /// Drive the EXISTING Finish path headlessly, honoring the drain gate. `requestFinish` holds until the
    /// phone has drained (`phonePendingActive`), no segment is still OCR'ing/tagging, and no tag card is
    /// pending — its watchdog + per-segment staging + heartbeats re-evaluate readiness, exactly like the GUI
    /// Finish button. When `beginFinalize` surfaces the collection drafts, auto-name any unnamed new
    /// collection and call the unmodified `finalize`, then (c) write the done-signal for the harness.
    private func runHeadlessFinalize() async {
        let lp = liveProcessor
        headlessResolvePendingTags()
        lp.requestFinish()
        // Wait (bounded ~300s) for finishSession → beginFinalize to populate drafts (the point the GUI would
        // show CollectionFinalizeSheet). Keep resolving any late-completing card while we wait.
        for _ in 0..<600 {
            headlessResolvePendingTags()
            // "Review rotation" is read LIVE in finishSession (not the locked config); when on, the finish
            // path parks on the rotation-review sheet instead of populating drafts. Drive it exactly as the
            // GUI "Continue" button would — apply the detected rotations, which always proceeds to
            // beginFinalize. No operator edits exist headlessly, so this is a faithful straight-through.
            if lp.showRotationReview { lp.applyRotationReviewAndFinalize() }
            if let summary = lp.finalizeSummary { writeHeadlessDone(summary: summary); return }
            if lp.showFinalizeSheet && !lp.drafts.isEmpty { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        // Auto-name any new collection whose candidate name came back empty; append-to-existing drafts and
        // pre-named ones are left as decided. Then run the EXISTING finalize (same move + data-safety gate).
        if lp.showFinalizeSheet {
            var drafts = lp.drafts
            for i in drafts.indices where drafts[i].chosenExisting == nil
                && drafts[i].finalName.trimmingCharacters(in: .whitespaces).isEmpty {
                drafts[i].finalName = drafts.count > 1 ? "Live Capture \(sessionId) \(i + 1)" : "Live Capture \(sessionId)"
            }
            lp.finalize(drafts)
        }
        // Wait (bounded ~120s) for the move to complete (finalizeSummary is set at the end of `finalize`).
        for _ in 0..<240 {
            if lp.finalizeSummary != nil { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        writeHeadlessDone(summary: lp.finalizeSummary ?? "NO SUMMARY (timeout)")
    }

    /// (c) Signal the harness that the headless run finished so it can stop polling: write `DONE.txt` (the
    /// finalize summary — collections + counts) into `LIVECAPTURE_TESTOUT` and append a `LIVECAPTURE_DONE …`
    /// line to `LIVECAPTURE_READYFILE`, mirroring the `LIVECAPTURE_READY` line the harness already parses.
    /// (Output already files into `LIVECAPTURE_TESTOUT` via `LiveCaptureProcessor.currentOutputDirectory`,
    /// so nothing lands in the real corpus.) Only ever reached from the env-gated autopilot above.
    private func writeHeadlessDone(summary: String) {
        let env = ProcessInfo.processInfo.environment
        if let out = env["LIVECAPTURE_TESTOUT"], !out.isEmpty {
            let donePath = (out as NSString).appendingPathComponent("DONE.txt")
            try? summary.write(toFile: donePath, atomically: true, encoding: .utf8)
        }
        let line = "LIVECAPTURE_DONE \(summary)\n"
        if let path = env["LIVECAPTURE_READYFILE"] {
            if let fh = FileHandle(forWritingAtPath: path) {
                fh.seekToEndOfFile(); fh.write(Data(line.utf8)); try? fh.close()
            } else {
                try? line.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        FileHandle.standardError.write(Data(line.utf8))
        NSLog("HEADLESS AUTOFINALIZE: \(summary)")
    }

    /// Mac operator's per-segment tags entered during capture (groupId → tags), plus the set of
    /// document groups already tagged or skipped on the Mac (drives the auto-advancing card).
    @Published private(set) var macTags: [String: MacSegmentTags] = [:]
    @Published private(set) var resolvedGroupIds: Set<String> = []
    /// W47.ct-processor-capture — each box or folder marker's container fields (groupId → fields): the label read's
    /// proposals (source `label`) until the operator confirms the marker card, then the card's values (source `user`).
    /// An entry, even an empty one, means the read is in, which is what lets the marker's card appear. Written into
    /// the marker's directory's `.archivesuite/containers.json` at finalize (`SPEC/containers.md`).
    @Published private(set) var containerFields: [String: ContainerFieldSet] = [:]
    /// Why the label card has parser suggestions only. This is independent of the filing decisions.
    @Published private(set) var containerFallbacks: [String: ContainerLabelCapture.Fallback] = [:]
    /// Document groups the phone has signalled complete (via `POST /segment/complete` at End segment).
    /// Photos now stream to the Mac page-by-page as they are shot, so a document group exists mid-segment;
    /// its tag card must appear only once the segment is complete — this gates `pendingTagGroup`.
    @Published private(set) var completedDocGroups: Set<String> = []

    // MARK: - Live processing mode (streaming vs. batch handoff)

    /// How this session's captures are processed. Resolved on first activity from the app-wide
    /// **Settings** choice (`liveProcessingMode`), then fixed for the session.
    enum LiveProcessingMode: String { case undecided, stageForLater, live }
    @Published private(set) var processingMode: LiveProcessingMode = .undecided
    /// The snapshotted processing settings for a `.live` session (nil until activated).
    @Published private(set) var config: SessionProcessingConfig?
    /// Set once the first segment begins processing (the config is already snapshotted).
    @Published private(set) var settingsLocked = false
    /// True once a phone has paired (pinged) or sent a photo — used to hide the QR. Sticky (it survives a
    /// quiet phone), so it drives QR *visibility*; live "is a phone actually there right now" is the
    /// separate `phoneConnected` below. Reset by a phone-side re-pair (`phoneDidDisconnect`).
    @Published private(set) var paired = false

    // MARK: - Phone-connection liveness (B4: "Connected" vs "Listening")

    /// When we last heard from a paired phone — a ping, a `/phone/status` heartbeat, or an ingested photo.
    /// Drives the honest "Connected" vs merely "Listening" status split so a stale green dot never reads as
    /// "still paired." Reset to nil on a phone-side re-pair (`POST /session/disconnect` → `phoneDidDisconnect`).
    @Published private(set) var lastPhoneContactAt: Date?
    /// Published mirror of "a phone is actively paired (seen within the freshness window)". Stored (not a
    /// pure computed) so it flips back to false on its own when heartbeats stop: a repeating timer (armed
    /// while the receiver is up) re-evaluates it, and an explicit re-pair resets it at once.
    @Published private(set) var phoneConnected = false
    /// A phone counts as connected only while its last contact is this recent. The companions heartbeat
    /// every ~8s (their auto-retry loop), so ~25s tolerates a couple of missed beats before going gray.
    private static let phoneContactWindow: TimeInterval = 25
    private var connectionTimer: Timer?

    /// Record any phone contact (ping / heartbeat / ingest): refresh the freshness clock, keep the QR hidden
    /// (`paired`), and mark the phone connected.
    private func notePhoneContact() {
        lastPhoneContactAt = Date()
        paired = true
        if !phoneConnected { phoneConnected = true }
    }

    /// Re-evaluate `phoneConnected` from the freshness window (driven by the connection timer) so the dot
    /// goes gray on its own if a phone leaves WITHOUT a clean re-pair.
    private func refreshPhoneConnected() {
        let fresh = lastPhoneContactAt.map { Date().timeIntervalSince($0) < Self.phoneContactWindow } ?? false
        if phoneConnected != fresh { phoneConnected = fresh }
    }

    private func startConnectionTimer() {
        guard connectionTimer == nil else { return }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPhoneConnected() }
        }
        RunLoop.main.add(t, forMode: .common)
        connectionTimer = t
    }
    private func stopConnectionTimer() { connectionTimer?.invalidate(); connectionTimer = nil }

    /// Streaming coordinator (created on first use). Processes each segment during a `.live` session.
    private(set) lazy var liveProcessor = LiveCaptureProcessor(session: self)

    /// The user's app-wide choice (Settings ⌘,): stream each segment live, or stage for a later batch run.
    private var liveModeEnabled: Bool { UserDefaults.standard.string(forKey: DefaultsKeys.liveProcessingMode) == LiveProcessingMode.live.rawValue }

    /// On first activity, fix the session's processing mode from Settings and — for live — snapshot
    /// the config so mid-session Settings changes don't affect the running session.
    func activateProcessingIfNeeded(allowCredentialInteraction: Bool = true) {
        guard processingMode == .undecided, clearPhase != "committed" else { return }
        if let dir = recoveryTestStagingDir, let cfg = recoveryTestSettings {
            if recoveryTestResumesStaging {   // test-armed relaunch only; see `_recoveryTestArmRelaunch`
                config = cfg
                processingMode = .live
                liveProcessor._recoveryTestResume(stagingDir: dir, config: cfg)
            } else {
                _recoveryTestBeginLive(config: cfg, stagingDir: dir)   // test-armed session only; see below
            }
            return
        }
        if liveModeEnabled {
            var cfg = SessionProcessingConfig.fromDefaults(
                allowCredentialInteraction: allowCredentialInteraction,
                languages: ReaderLanguageSettings.generalRunLanguages())
            cfg.keepPreservationCopies = SettingsLayerStore.shared.keepsPreservationCopies
            config = cfg
            processingMode = .live
            // W46.settings-layers: the processing settings as this session took them, for the record finalize writes
            // into each collection folder it files into.
            liveProcessor.sessionRunConfig = cfg.config
            liveProcessor.activate(config: cfg)
        } else {
            processingMode = .stageForLater
        }
    }

    /// W40.fix-processor-live-settings-per-run — the snapshot belongs to one session, not to the app run.
    /// Once Finish or Clear has emptied the session (no photo left, and for live nothing staged, in flight or
    /// blocked), drop it so the next capture's `activateProcessingIfNeeded` reads Settings again. Until this,
    /// `processingMode` was never reset in a run, so a route changed in Settings (direct Gemini → gateway)
    /// reached Live Capture only after a relaunch. A session that still holds anything keeps its snapshot:
    /// a retry or a second Finish must reuse the route its pages began on. Nor does a Clear whose last
    /// manifest write failed: its marker is still set, and a re-activation would read the committed Clear in
    /// `loadStagingManifest` and finish it again — Trashing the page that triggered it.
    func releaseSettingsSnapshotIfEmpty() {
        guard processingMode != .undecided, photos.isEmpty, clearPhase == nil, clearToken == nil else { return }
        if processingMode == .live, !liveProcessor.holdsNoSessionWork { return }
        processingMode = .undecided
        config = nil
        liveProcessor.releaseSettingsSnapshot()
        settingsLocked = false
        snapshotProvisional = false
    }

    /// W40.fix-processor-pending-invisible-after-relaunch — a session restored at launch still holds its
    /// photos, but nothing loaded its staging manifest until the phone sent something: `activate` ran only
    /// from the first ingest (or the pane's "Process N →"). So a document that had failed OCR had no row and
    /// no Retry after a relaunch and Start (owner session iphone-1). The Live Capture pane's appearance and
    /// Start now resume a Live session when doing so buys nothing: every restored page belongs to a staged or
    /// filed document, so the rows come back (a failed one as failed, with Retry) and no OCR starts. A page
    /// that was never staged would start a paid call on resume, so such a session stays undecided and
    /// "Process N →" remains the operator's explicit choice, as before. An unreadable staging record also
    /// resumes: the loader preserves it and shows its notice, and no OCR runs behind it. A fresh session has
    /// no photos and is left undecided, so its Settings snapshot is still taken at its first page; so is a
    /// Stage-for-later one. The snapshot a resume takes is provisional (`refreshProvisionalSnapshotIfUnused`).
    func resumeRecoveredSessionIfNeeded() {
        guard processingMode == .undecided, !photos.isEmpty,
              liveModeEnabled || recoveryTestStagingDir != nil else { return }
        if let staged = liveProcessor.recoveredStagedGroupIds(in: recoveryTestStagingDir) {
            guard !staged.isEmpty,
                  photos.allSatisfy({ staged.contains($0.groupId) || filedGroupIds.contains($0.groupId) })
            else { return }
        }
        activateProcessingIfNeeded(allowCredentialInteraction: false)
        snapshotProvisional = processingMode == .live
    }

    /// A resume above takes the Settings snapshot on the operator's behalf, when the pane opens rather than
    /// at their first action. Until this run uses it, it stays provisional: the first Retry or page re-reads
    /// Settings, so a route changed after the relaunch (the owner's 402 key, then the gateway) is the one
    /// that runs, as it was when the first ingest took the snapshot. Once an OCR has been bought on it the
    /// snapshot is the session's, like any other (W40.fix-processor-live-settings-per-run), so each caller
    /// consumes it: a refresh happens at most once per resume, and never after a call started on it.
    private var snapshotProvisional = false
    func refreshProvisionalSnapshotIfUnused() {
        guard snapshotProvisional else { return }
        snapshotProvisional = false
        guard processingMode == .live, config != nil else { return }
        _ = refreshLiveSettings()
    }

    /// Also used when the operator asks to read Settings again before approving the first external call.
    @discardableResult
    func refreshLiveSettings() -> SessionProcessingConfig {
        var cfg = recoveryTestSettings
            ?? SessionProcessingConfig.fromDefaults(languages: ReaderLanguageSettings.generalRunLanguages())
        if recoveryTestSettings == nil, let previous = config {
            cfg.keepPreservationCopies = previous.keepPreservationCopies
        }
        config = cfg
        liveProcessor.adoptSettingsSnapshot(cfg)
        if recoveryTestSettings == nil {
            liveProcessor.sessionRunConfig = cfg.config
        }
        return cfg
    }

    func markPaired() { notePhoneContact() }
    /// Re-show the pairing QR (e.g. to pair a different phone); doesn't disconnect the current one, so the
    /// live "connected" indicator is left alone (only the sticky QR-hide flag is cleared).
    func unpairDisplay() { paired = false }

    /// The phone re-paired (`POST /session/disconnect`). Reset the pairing + connection indicators and
    /// re-show the QR automatically, so the operator can immediately re-scan without hunting for "Show QR"
    /// (B4-i). Received photos + all session/processing state are UNTOUCHED — the phone retains its captures
    /// and re-uploads them to the new endpoint (idempotent `ingest`), so nothing is lost. Also nudges the
    /// USB bridge to re-assert `adb reverse` at once so a wired re-pair reconnects without waiting for the
    /// 5s heal tick (B4-iii). A direct-only report retains its 20s freshness window during a re-pair.
    /// A relay hold follows the same phone until its queue drains.
    func phoneDidDisconnect() {
        paired = false
        phoneConnected = false
        lastPhoneContactAt = nil
        connectedDeviceName = nil
        USBBridge.reassertNow()
    }

    /// Start a live session with an explicit config (used by the headless test driver).
    func beginLiveSession(config: SessionProcessingConfig) {
        self.config = config
        processingMode = .live
        liveProcessor.activate(config: config)
    }

    /// Test-only: force stage-for-later so `ingest` never triggers OCR (no API key, $0). Used by the
    /// FileRelay offline invariant driver.
    func beginStageSessionForTest() { if processingMode == .undecided { processingMode = .stageForLater } }
    func _recoveryTestForceStageForLater() { processingMode = .stageForLater }

    /// Test-only ($0, W3.cap-r2): put the session in `.live` and arm its OWN `liveProcessor` against a
    /// scratch staging dir, so a headless driver can drive the REAL `ingest` → `photoIngested` path.
    /// Deliberately NOT `beginLiveSession`: that calls `activate`, whose `pruneLegacyStaging` resolves
    /// orphans against `backupRoot` — which the test has redirected — and would therefore judge the
    /// operator's genuine legacy staging dirs orphaned and delete them. Recovery Core Directive: a test
    /// must not be able to remove real work, so it takes the arming path that touches nothing outside tmp.
    func _recoveryTestBeginLive(config: SessionProcessingConfig, stagingDir: URL) {
        recoveryTestStagingDir = stagingDir
        if recoveryTestSettings == nil { recoveryTestSettings = config }
        self.config = config
        processingMode = .live
        liveProcessor._recoveryTestArm(stagingDir: stagingDir, config: config, staged: [])
    }
    /// Test-only (W40.fix-processor-live-settings-per-run): a session armed by `_recoveryTestBeginLive`
    /// re-arms the same way once Finish or Clear releases its snapshot, with `recoveryTestSettings` standing
    /// in for Settings (a driver assigns it to model a Settings change). Never `activate` and never the real
    /// defaults, for the reason above. Both nil in production.
    private var recoveryTestStagingDir: URL?
    var recoveryTestSettings: SessionProcessingConfig?
    /// Test-only (W40.fix-processor-pending-invisible-after-relaunch): models a relaunch. The session is
    /// NOT activated here; its first activation resumes `stagingDir` through the real manifest loader and
    /// resume loop (`_recoveryTestResume`), still without `activate`'s legacy-root prune.
    private var recoveryTestResumesStaging = false
    func _recoveryTestArmRelaunch(config: SessionProcessingConfig, stagingDir: URL) {
        recoveryTestStagingDir = stagingDir
        recoveryTestSettings = config
        recoveryTestResumesStaging = true
    }

    /// Test-only: when set, the next `ingest` returns nil (simulating a durable-write failure) so the relay
    /// receiver's "no receipt / no delete / no processed-entry on a nil ingest" invariant can be exercised.
    var testForceIngestFailure = false
    /// Test-only: when set, the next `ingest` fails at publication, after its temporary JPEG is written (S-182).
    var testFailIngestPublication = false

    /// Called by the streaming coordinator when the first segment begins processing.
    func lockSettings() { if config != nil { settingsLocked = true } }

    /// Stable 6-char bearer for the **Drive (Cloud) relay only** — the value stamped as the shared
    /// folder's `appProperties.relayToken` and carried in the QR's optional `relay` key. Its byte format
    /// is pinned by `SPEC/relay-object-format.md` (committed golden fixtures + the shipped Android
    /// transport ride on it), so it stays a short, stable code. **Not** the LAN credential: the LAN/USB
    /// HTTP receiver authenticates `lanToken` instead. W16.lan2 split the two so LAN could go high-entropy
    /// without touching the relay wire contract. Persisted so a paired phone keeps its Cloud path.
    let token = CaptureSession.loadOrCreateToken()

    /// High-entropy bearer the phone presents to the **LAN/USB HTTP receiver** (`CaptureServer`), carried
    /// in the QR's `token` key. Unlike the relay code, this credential faces a reachability-only online
    /// guess — no sniffing needed — so it must be brute-force-infeasible: `lanTokenLength` chars over a
    /// 31-symbol alphabet (≈ 158 bits at 32), drawn from the cryptographically-secure system RNG, minted
    /// once per Mac and persisted. Rotating it costs only one QR re-scan per phone (companions treat the
    /// token as opaque). (W16.lan2 — replaces the old ~29.7-bit shared 6-char code on the LAN path.)
    let lanToken = CaptureSession.loadOrCreateLANToken()

    /// Unambiguous 31-symbol alphabet shared by both credentials (no 0/O/1/I/L).
    private static let tokenAlphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    /// Length of the high-entropy LAN token: 32 × log2(31) ≈ 158 bits.
    static let lanTokenLength = 32

    /// 6 chars from an unambiguous alphabet (no 0/O/1/I/L), persisted in UserDefaults. Drive-relay code.
    private static func loadOrCreateToken() -> String {
        let key = "LiveCaptureToken"
        if let existing = UserDefaults.standard.string(forKey: key), existing.count == 6 { return existing }
        let t = String((0..<6).map { _ in tokenAlphabet.randomElement()! })
        UserDefaults.standard.set(t, forKey: key)
        return t
    }

    /// Mint a fresh high-entropy LAN token (pure; no persistence). Each character is an independent draw
    /// from `SystemRandomNumberGenerator` (a CSPRNG on Apple platforms) via `randomElement()`.
    static func makeLANToken() -> String {
        String((0..<lanTokenLength).map { _ in tokenAlphabet.randomElement()! })
    }

    /// Persisted high-entropy LAN token. Re-mints when the stored value is missing or shorter than the
    /// current `lanTokenLength` (so a future length bump upgrades in place); an existing full-length token
    /// is kept stable across launches so a paired phone keeps working without re-scanning.
    private static func loadOrCreateLANToken() -> String {
        let key = "LiveCaptureLANToken"
        if let existing = UserDefaults.standard.string(forKey: key), existing.count >= lanTokenLength { return existing }
        let t = makeLANToken()
        UserDefaults.standard.set(t, forKey: key)
        return t
    }

    /// Session id + this session's incoming folder (a per-run subfolder of `backupRoot`). Every photo
    /// received from the phone is written here and kept until the run's output is fully finalized — a
    /// user-visible backup so the originals can be recovered even if the app fails catastrophically.
    let sessionId: String
    let incomingFolder: URL
    /// Groups whose outputs reached their destination during this capture session. Keep the IDs after their
    /// source pages leave the Captured pane so a late phone retry cannot silently open a second document.
    private(set) var filedGroupIds: Set<String> = []
    private(set) var clearPhase: String?
    private(set) var clearToken: String?
    /// The subset known to be on disk. An in-memory-only ID still refuses late pages, but source retirement
    /// must wait until a manifest write confirms that ID is durable.
    private(set) var durableFiledGroupIds: Set<String> = []
    /// Exact Stage-for-later originals that have a verified Process Files output. They stay in
    /// the Backup Folder, outside the active roster and its Clear/Remove actions.
    private var completedHandoffPhotos: [String: PreservationCopy.Fingerprint] = [:]
    private var handedOffFiles: Set<URL> = []

    /// Durable, user-VISIBLE parent for all Live Capture session folders: `~/Pictures/Archive Processor
    /// Live Capture/`. Kept in Pictures (not the hidden Application Support container) so the operator can
    /// find and copy the raw photos in Finder — including if the app won't launch. Falls back to
    /// Application Support only if the Pictures directory is somehow unavailable.
    static var backupRoot: URL {
        if let testRoot = ProcessInfo.processInfo.environment["ARCHIVEPROC_TEST_BACKUP_ROOT"] {
            return URL(fileURLWithPath: testRoot, isDirectory: true)
        }
#if DEBUG
        if let uiTestRoot = ProcessorUITestConfiguration.backupDirectory { return uiTestRoot }
#endif
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Archive Processor Live Capture", isDirectory: true)
    }

    /// Retire an item through macOS Trash (Finder → Put Back). A confirmed missing source is already
    /// retired. On refusal, leave the file in place and let the caller keep its recovery record.
    @discardableResult
    nonisolated static func trashOrRemove(_ url: URL, _ fm: FileManager = .default) -> Bool {
        CaptureTrash.move(url, using: fm)
    }

    /// Pre-visible-backup location (older builds stored sessions here). Any session left here is
    /// migrated into the visible backupRoot on launch (see migrateLegacySessions) so it's never orphaned
    /// and — critically — so its further photos also land in the Finder-discoverable folder.
    private static var legacyRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ArchiveProcessor/LiveCapture", isDirectory: true)
    }

    private lazy var server = CaptureServer(session: self)
    /// The file-relay receiver (offline stand-in for the Google Drive relay). Watches a shared directory
    /// instead of an HTTP port; funnels into the same `ingest`. `epoch = sessionId` so a fresh vs recovered
    /// launch is distinguishable (published in `_epoch.json`; the phone adopts it — see the spec's A2).
    private lazy var fileRelay = FileRelayReceiver(
        session: self, token: token, epoch: sessionId,
        store: LocalDirectoryStore(dir: Self.relayDir(token: token)),
        processedURL: incomingFolder.appendingPathComponent("relay-processed.json"))

    /// The requested watcher can wait for a retiring watcher to finish its last scan.
    private var cloudRelay: FileRelayReceiver?
    private var retiringCloudRelay: FileRelayReceiver?
    private var relayStatusMessage: String?
    @Published private(set) var cloudRelayStarted = false
    private var automaticReceiversRequested = false
    private var driveCredentialsObserver: AnyCancellable?

#if DEBUG
    var readCloudCredentialsForTest: (() -> DriveAuth.RelayCredentials?)?
    var cloudRelayHTTPForTest: HTTPExecuting?

    func startCloudRelayForCaptureChaos(http: HTTPExecuting) {
        readCloudCredentialsForTest = {
            DriveAuth.RelayCredentials(clientID: "scratch", clientSecret: "scratch", refreshToken: "scratch")
        }
        cloudRelayHTTPForTest = http
        startCloudRelay(clientID: "scratch", force: true)
    }
#endif

    private func startCloudRelay(clientID: String, force: Bool = false) {
        guard !cloudRelayStarted else { return }
        let credentials: DriveAuth.RelayCredentials?
        let http: HTTPExecuting
#if DEBUG
        if let readCloudCredentialsForTest {
            credentials = readCloudCredentialsForTest()
        } else {
            credentials = DriveAuth.RelayCredentials.read(clientID: clientID)
        }
        http = cloudRelayHTTPForTest ?? URLSessionHTTP()
#else
        credentials = DriveAuth.RelayCredentials.read(clientID: clientID)
        http = URLSessionHTTP()
#endif
        guard force || credentials != nil else {
            relayWatcherUnavailable = true
            relayScanExpected = hasRelayHistory || retiringCloudRelay != nil
            return
        }

        // Give each watcher its own auth and folder cache. A replacement must wait for the old watcher
        // to finish its scan before it loads (or writes) the same on-disk processed set.
        let auth = DriveAuth(clientId: credentials?.clientID ?? clientID,
                             clientSecret: credentials?.clientSecret ?? "",
                             refreshToken: credentials?.refreshToken, http: http)
        let client = DriveClient(http: http, token: { try auth.accessToken() })
        let receiver = FileRelayReceiver(session: self, token: token, epoch: sessionId,
                                         store: DriveObjectStore(client: client, token: token),
                                         processedURL: incomingFolder.appendingPathComponent("relay-processed-cloud.json"))
        cloudRelay = receiver
        relayScanExpected = true
        relayWatcherUnavailable = false
        cloudRelayStarted = true
        if retiringCloudRelay == nil { receiver.start() }
    }

    private var hasRelayHistory: Bool { hasSeenRelayTraffic || !savedRelayReports.isEmpty }

    private func stopCloudRelay() {
        if let cloudRelay, retiringCloudRelay == nil {
            retiringCloudRelay = cloudRelay
            firstScanAfterRelayRefresh = relayScanStarted + 1
            cloudRelay.stop(waitForScan: true)
        }
        cloudRelay = nil
        if cloudRelayStarted { relayRunning = false }
        cloudRelayStarted = false
        relayWatcherUnavailable = true
        relayScanExpected = hasRelayHistory || retiringCloudRelay != nil
        if statusMessage == relayStatusMessage {
            statusMessage = serverRunning ? lanListeningMessage : "Idle"
        }
        relayStatusMessage = nil
    }

    private func refreshCloudRelay() {
        stopCloudRelay()
        let clientID = UserDefaults.standard.string(forKey: DefaultsKeys.driveClientId) ?? ""
        startCloudRelay(clientID: clientID)
        if processingMode == .live { liveProcessor.phoneStatusChanged() }
    }

    /// CI/test-only transport override (`LIVECAPTURE_TRANSPORT`): forces exactly ONE offline receiver for
    /// the headless harness (`fileRelay`) or an isolated LAN/cloud run. **Not user-facing** — the Settings
    /// Transport picker was removed (A5). In production `start()` always runs the LAN `CaptureServer` and
    /// ADDITIONALLY runs the Drive relay watcher whenever the Mac is signed into Google Drive.
    private var forcedTestTransport: CaptureTransport? {
        ProcessInfo.processInfo.environment["LIVECAPTURE_TRANSPORT"].flatMap { CaptureTransport(rawValue: $0) }
    }

    /// The file-relay shared-directory root (`<root>/<token>/`), from Settings/env; defaults under the
    /// visible backup root. `LIVECAPTURE_RELAYDIR` overrides it for CI.
    static func relayDir(token: String) -> URL {
        let base = ProcessInfo.processInfo.environment["LIVECAPTURE_RELAYDIR"]
            ?? UserDefaults.standard.string(forKey: DefaultsKeys.liveRelayDir)
            ?? backupRoot.appendingPathComponent("_relay").path
        return URL(fileURLWithPath: base).appendingPathComponent(token, isDirectory: true)
    }

    private let trashFileManager: FileManager

    init(trashFileManager: FileManager = .default, backupRootOverride: URL? = nil) {
        self.trashFileManager = trashFileManager
        let root = backupRootOverride ?? Self.backupRoot
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Move any in-flight session left by an older build into the VISIBLE root, so its photos are
        // Finder-discoverable and every further ingest for it lands there too (not the hidden container).
        if backupRootOverride == nil, ProcessInfo.processInfo.environment["ARCHIVEPROC_TEST_BACKUP_ROOT"] == nil {
            Self.migrateLegacySessions(into: root)
        }
        // Drop leftover empty session folders (their photos were already cleared at a successful finalize)
        // so the visible backup root doesn't accumulate clutter that buries the run that still has photos.
        // Runs before recovery, so it can never touch the active session (which has photos, or is fresh).
        Self.pruneEmptySessions(under: root)
        // Detection only (W17.det1): the Backup Folder already holds the recovery material, but it did not
        // say that a prior session still had staged output. Count it here, before choosing a session to
        // restore, without moving, deleting, decoding into live state, or presenting a new recovery UI.
        let strandedSessionCount = Self.strandedLiveSessionCount(under: root)
        // Include missing records and unlisted originals even if restore selects another session.
        let damagedSessions = Self.damagedManifestSessions(under: root)

        // Crash recovery: reload the newest session that still has received-but-unprocessed photos (a
        // manifest + files on disk) so a Mac crash never orphans received data; else start fresh.
        if let restored = Self.latestUnprocessedSession(under: root) {
            sessionId = restored.folder.lastPathComponent
            incomingFolder = restored.folder
            photos = restored.photos
            filedGroupIds = restored.filed
            durableFiledGroupIds = restored.filed
            completedHandoffPhotos = restored.completedHandoff
            reclassifiedAway = restored.reclassifiedAway
            clearPhase = restored.clearPhase
            clearToken = restored.clearToken
            // Restore which document groups the phone had signalled complete (B5-ii). Without this a
            // mid-session Mac restart showed NO tag card until Finish — the phone won't re-send the
            // segment-complete signal for a group it already got acked. A legacy (pre-B5) manifest has no
            // persisted set, so this is empty and behaves exactly as before for those sessions.
            completedDocGroups = restored.completed
            resolvedGroupIds = restored.resolved     // B9: don't re-surface an already-resolved tag card
            macTags = restored.macTags               // B9: keep the Mac-entered tags across the restart
            containerFields = restored.containerFields
            containerFallbacks = restored.containerFallbacks
        } else {
            let folder = Self.createIncomingFolder(under: root)
            sessionId = folder.lastPathComponent
            incomingFolder = folder
        }
        if let data = try? Data(contentsOf: relayDrainURL),
           let reports = try? JSONDecoder().decode([UUID: PhoneReport].self, from: data) {
            savedRelayReports = reports
            phoneReports = reports
        }
        if let ledger = Self.loadAOADrain(incomingFolder) {
            aoaDrain = ledger
            savedAOADrain = ledger
        }
        // A ledger without saved queue reports gives us no confirmation that the relay drained.
        hasSeenRelayTraffic = savedRelayReports.values.contains(where: \.holdsRelayDrain)
            || (savedRelayReports.isEmpty && ["relay-processed.json", "relay-processed-cloud.json"]
                .contains { FileManager.default.fileExists(atPath: incomingFolder.appendingPathComponent($0).path) })
        if strandedSessionCount > 0 {
            let noun = strandedSessionCount == 1 ? "session has" : "sessions have"
            statusMessage = "Recovery: \(strandedSessionCount) prior \(noun) staged output in the Backup Folder."
            NSLog("Live Capture recovery: \(strandedSessionCount) prior \(noun) staged output in the Backup Folder.")
        }
        damagedManifestSessions = damagedSessions
        for folder in damagedSessions {
            NSLog("Live Capture recovery: photos missing from the capture record in Backup Folder session \(folder.lastPathComponent); photos kept untouched.")
            if headlessAutostart {
                FileHandle.standardError.write(Data("LIVECAPTURE_DAMAGED_SESSION \(folder.lastPathComponent)\n".utf8))
            }
        }
        // A committed Clear means staging is already durably empty. Finish moving its journaled source photos
        // to recoverable Trash on launch, including in Stage-for-later mode where no Live processor loads it.
        if clearPhase == "committed" { finishPreparedClear() }
        // The receiver outlives the Live Capture pane, including when the user changes tabs before signing in.
        driveCredentialsObserver = NotificationCenter.default.publisher(for: .driveCredentialsChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.automaticReceiversRequested else { return }
                    self.refreshCloudRelay()
                }
            }
    }

    // MARK: - Server lifecycle

    /// True once the file-relay receiver is watching its directory (the relay analogue of `serverRunning`;
    /// no port/USB tunnel, so it can't reuse `serverDidStart`).
    @Published private(set) var relayRunning = false
    /// Either receiver is up (transport-agnostic gate for the UI).
    var receiverActive: Bool { serverRunning || relayRunning }
    /// The "Watching Drive" half of the dual status: the Drive relay watcher is currently running.
    var driveWatching: Bool { relayRunning }
    /// Cloud can be advertised only after the current watcher has set up its Drive folder.
    var cloudPairingAvailable: Bool { cloudRelayStarted && relayRunning }

    /// Start receiving. In production this ALWAYS starts the LAN `CaptureServer`, and — when signed into
    /// Google Drive — ADDITIONALLY starts the Drive relay watcher, so one pairing QR serves a phone that
    /// chooses Wired, Wi-Fi, OR Cloud with no mode to misconfigure. Under `LIVECAPTURE_TRANSPORT` (CI) it
    /// starts exactly the one forced receiver instead.
    func start() {
        let clientID = UserDefaults.standard.string(forKey: DefaultsKeys.driveClientId) ?? ""
        resumeRecoveredSessionIfNeeded()            // a relaunched session's rows and Retry, before any ingest
        LocalModelSupervisor.shared.liveCaptureBegan(self)  // a loaded label reader stays between labels
        if let forced = forcedTestTransport {
            switch forced {
            case .lan: if !serverRunning { server.start() }
            case .fileRelay: relayScanExpected = true; fileRelay.start()
            case .cloud: startCloudRelay(clientID: clientID, force: true)
            }
            return
        }
        automaticReceiversRequested = true
        if !serverRunning { server.start() }        // LAN: BYTE-IDENTICAL to the prior default behavior
        startCloudRelay(clientID: clientID, force: ProcessInfo.processInfo.environment["LIVECAPTURE_DRIVE"] == "1")
        startConnectionTimer()                      // arm the "phone still here?" freshness re-eval (B4-ii)
    }

    func stop() {
        automaticReceiversRequested = false
        LocalModelSupervisor.shared.liveCaptureEnded(self)
        stopConnectionTimer()
        cableListenerDidStop()
        if processingMode == .live { liveProcessor.cancelPendingFinish() }
        phoneConnected = false
        server.stop()
        if forcedTestTransport == .fileRelay { fileRelay.stop() }
        stopCloudRelay()
    }

    /// Relay receiver readiness (portless; called on the main actor). Mirrors the AUTOSTART READY line so
    /// the headless harness can discover the shared dir, but with no port/USBBridge (a watcher has neither).
    func relayReceiverDidStart(relayDir: String, from receiver: FileRelayReceiver) {
        guard isCurrentRelay(receiver) else { return }
        relayWatcherUnavailable = false
        relayRunning = true
        statusMessage = "Live Capture relay watching \(relayDir) — photos arrive as the phone uploads."
        relayStatusMessage = statusMessage
        if ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSTART"] == "1" {
            let line = fileRelayReadyLine(relayDir: relayDir)
            if let path = ProcessInfo.processInfo.environment["LIVECAPTURE_READYFILE"] {
                try? line.write(toFile: path, atomically: true, encoding: .utf8)
            }
            FileHandle.standardError.write(Data(line.utf8))
        }
    }
#if DEBUG
    /// Model a bound LAN listener without opening a port or starting USB bridges in the offline driver.
    func modelListeningPortForTest(_ port: UInt16) {
        serverRunning = true
        listenPort = port
    }

    /// Show the wired listener and a pending Drive startup without starting either network receiver.
    func modelWiredReceiverWithDriveStartingForUITest() {
        serverRunning = true
        relayScanExpected = true
        cloudRelayStarted = true
    }
#endif

    private func isCurrentRelay(_ receiver: FileRelayReceiver) -> Bool {
        receiver === cloudRelay || (forcedTestTransport == .fileRelay && receiver === fileRelay)
    }

    func relayReceiverDidStop(from receiver: FileRelayReceiver) {
        if receiver === retiringCloudRelay {
            retiringCloudRelay = nil
            if let cloudRelay {
                cloudRelay.start()
            } else {
                relayScanExpected = hasRelayHistory
                if processingMode == .live { liveProcessor.phoneStatusChanged() }
            }
        } else if isCurrentRelay(receiver) {
            relayRunning = false
        }
    }

    func relayReceiverDidFail(_ message: String, from receiver: FileRelayReceiver? = nil) {
        if let receiver, !isCurrentRelay(receiver) { return }
        if receiver === cloudRelay {
            cloudRelay = nil
            cloudRelayStarted = false
        }
        relayRunning = false
        statusMessage = "Relay error: \(message)"
        relayStatusMessage = statusMessage
        relayWatcherUnavailable = true
        if processingMode == .live { liveProcessor.phoneStatusChanged() }
    }

    /// Called by the server (already hopped to the main actor) when it binds/unbinds.
    func serverDidStart(port: UInt16) {
        listenPort = port
        serverRunning = true
        statusMessage = lanListeningMessage
        if ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSTART"] == "1" {
            let line = lanReadyLine(port: port)
            if let path = ProcessInfo.processInfo.environment["LIVECAPTURE_READYFILE"] {
                try? line.write(toFile: path, atomically: true, encoding: .utf8)
            }
            FileHandle.standardError.write(Data(lanReadyLogLine(port: port).utf8))
        }
        // Keep the USB reverse tunnel asserted (re-asserted on a timer so a replug self-heals).
        USBBridge.startReverse(port: port)
    }

    private var lanListeningMessage: String {
        "Listening on port \(listenPort). Scan the QR on the phone to connect."
    }

    // These test-only helpers deliberately share the exact production formatters above. The headless E2E
    // consumes the LAN line, while the Drive-file-relay listener must keep its SPEC-pinned short token.
    private func fileRelayReadyLine(relayDir: String) -> String {
        "LIVECAPTURE_READY transport=fileRelay token=\(token) relayDir=\(relayDir) folder=\(incomingFolder.path)\n"
    }
    private func lanReadyLine(port: UInt16) -> String {
        "LIVECAPTURE_READY port=\(port) token=\(lanToken) folder=\(incomingFolder.path)\n"
    }
    private func lanReadyLogLine(port: UInt16) -> String {
        lanReadyLine(port: port).replacingOccurrences(of: "token=\(lanToken)", with: "token=[REDACTED]")
    }
    func _testFileRelayReadyLine(relayDir: String) -> String { fileRelayReadyLine(relayDir: relayDir) }
    func _testLANReadyLine(port: UInt16) -> String { lanReadyLine(port: port) }
    func _testLANReadyLogLine(port: UInt16) -> String { lanReadyLogLine(port: port) }

    func serverDidStop() {
        serverRunning = false
        statusMessage = "Stopped."
        USBBridge.stopReverse()
    }

    private var cableBridge: USBMuxBridge?
    private var androidCableBridge: AOABridge?
    private var cableSleepObservers: [NSObjectProtocol] = []
    private var androidTerminationObserver: NSObjectProtocol?
    /// DEBUG test seam: a test driver that runs its own bridge against a fake usbmuxd turns the session's
    /// off, so the two do not both answer the fake's devices.
    var cableBridgeEnabled = true

    /// `CaptureServer`'s cable listener is up: keep idle usbmux tunnels open into any USB-attached iPhone,
    /// spliced into that port. The iPhone's counterpart of `USBBridge.startReverse`.
    func cableListenerDidStart(port: UInt16) {
        cableListenerDidStop()
        cableListenPort = port
        guard cableBridgeEnabled else { return }
        let generation = UUID()
        cableBridgeGeneration = generation
        let bridge = USBMuxBridge(config: .production, targetPort: port, token: lanToken) { [weak self] status in
            Task { @MainActor in
                guard let self, self.cableBridgeGeneration == generation else { return }
                self.cableStatus = status
            }
        }
        cableBridge = bridge
        bridge.start()
        // Synthetic and emulator smoke runs must never select an attached physical phone.
        if !headlessAutostart {
            startAndroidBridge(port: port, generation: generation)
            androidTerminationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopAndroidBridge() }
            }
            let workspace = NSWorkspace.shared.notificationCenter
            cableSleepObservers = [
                workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.stopAndroidBridge() }
                },
                workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.cableBridgeGeneration == generation else { return }
                        self.startAndroidBridge(port: port, generation: generation)
                    }
                },
            ]
        }
    }

    private var androidBridgeGeneration: UUID?

    private func startAndroidBridge(port: UInt16, generation: UUID) {
        stopAndroidBridge()
        let attachment = UUID()
        androidBridgeGeneration = attachment
        let android = AOABridge(port: port, token: lanToken) { [weak self] status in
            Task { @MainActor in
                guard let self, self.cableBridgeGeneration == generation,
                      self.androidBridgeGeneration == attachment else { return }
                self.androidCableStatus = status
            }
        }
        androidCableBridge = android
        android.start()
    }

    private func stopAndroidBridge() {
        androidBridgeGeneration = nil
        androidCableBridge?.stop()
        androidCableBridge = nil
        androidCableStatus = nil
    }
    /// Ignores a status the previous bridge queued before it was stopped.
    private var cableBridgeGeneration: UUID?

    func cableListenerDidStop() {
        stopAndroidBridge()
        for observer in cableSleepObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        cableSleepObservers.removeAll()
        if let observer = androidTerminationObserver { NotificationCenter.default.removeObserver(observer) }
        androidTerminationObserver = nil
        cableBridge?.stop()
        cableBridge = nil
        cableBridgeGeneration = nil
        cableListenPort = 0
        cableStatus = .noDevice
    }

    func serverDidFail(_ message: String) {
        serverRunning = false
        statusMessage = "Server error: \(message)"
    }

    // MARK: - Ingestion

    /// Persist a received photo into the session folder and record it. Returns the saved URL,
    /// or nil if the write failed. Uses temp→rename so any folder watcher sees a complete file.
    @discardableResult
    func ingest(jpeg: Data, groupId: String, seq: Int, type: CaptureGroupType,
                quality: String?, year: Int?, month: Int?, deviceName: String?, replacing chain: [String] = []) -> URL? {
        if testForceIngestFailure { testForceIngestFailure = false; return nil }   // test-only injection
        if clearPhase != nil {
            // A prepared/committed Clear is a durable transaction journal. Live mode gets one chance to
            // reconcile it before accepting a new page; Stage-for-later has no staging loader, so it must
            // leave the session untouched and ask the operator to retry Clear or choose Live mode.
            activateProcessingIfNeeded()
            guard clearPhase == nil else {
                if clearPhase == "committed" {
                    statusMessage = "Clear is still pending. Check the Backup Folder and click Clear again before receiving more photos."
                } else {
                    statusMessage = "A previous Clear is still being recovered. Restart Archive Processor with Live processing enabled, or Clear this session again before receiving more photos."
                }
                return nil
            }
        }
        let number = CollectionNumbering.format(seq)
        let originalName = "\(number)-\(groupId).jpg"
        let fingerprint = PreservationCopy.Fingerprint(bytes: jpeg)
        let name: String
        if let receipt = completedHandoffPhotos[originalName], receipt != fingerprint {
            // Different bytes at a completed phone ID get their own stable backup path.
            // The dot in this name distinguishes it from every canonical phone filename.
            let key = PreservationCopy.Fingerprint(bytes: Data(originalName.utf8) + fingerprint.sha256)
            let hex = key.sha256.map { String(format: "%02x", $0) }.joined()
            name = "\(number).repeat-\(hex).jpg"
        } else {
            name = originalName
        }
        let finalURL = incomingFolder.appendingPathComponent(name)
        let tempURL = incomingFolder.appendingPathComponent(".\(UUID()).part")
        if completedHandoffPhotos[name] == fingerprint {
            // A replay may restore a missing backup, but must preserve any existing bytes.
            if FileManager.default.fileExists(atPath: finalURL.path) {
                guard (try? Data(contentsOf: finalURL, options: .mappedIfSafe)) == jpeg else {
                    statusMessage = "A completed photo’s backup has changed. The phone’s copy has been kept."
                    return nil
                }
            } else {
                do {
                    try jpeg.write(to: tempURL, options: .atomic)
                    try FileManager.default.moveItem(at: tempURL, to: finalURL)
                } catch {
                    try? FileManager.default.removeItem(at: tempURL)
                    return nil
                }
            }
            if !chain.isEmpty, !saveIngestManifest(replacing: chain, with: groupId, seq: seq) { return nil }
            notePhoneContact()
            return finalURL
        }
        let existingFile = FileManager.default.fileExists(atPath: finalURL.path)
        let awaitsManifest = !existingFile || Self.photoAwaitsManifest(finalURL)
        let existingPhoto = photos.firstIndex { $0.groupId == groupId && $0.seq == seq }
        // An unlisted original can be the only remaining copy, especially in a resumed Android hold.
        // Only the phone's matching bytes may restore that slot to the roster.
        if !awaitsManifest, existingPhoto.map({ photos[$0].url.lastPathComponent }) != name,
           (try? Data(contentsOf: finalURL, options: .mappedIfSafe)) != jpeg {
            statusMessage = "A photo with this number is kept in the Backup Folder for recovery. The phone’s copy has been kept."
            return nil
        }
        var wrotePendingMarker = false
        do {
            // S-182: rename(2) replaces an earlier acknowledged JPEG atomically, so a failure or crash
            // leaves the previous bytes and their roster entry in place until the new copy is published.
            try jpeg.write(to: tempURL, options: .atomic)
            if awaitsManifest {
                // A crash before the roster save leaves an identifiable copy the phone can still resend.
                // Preserve the unmarked state of any previous acknowledgment across a failed replay.
                if setxattr(tempURL.path, Self.awaitingManifestAttribute, nil, 0, 0, XATTR_NOFOLLOW) == 0 {
                    wrotePendingMarker = true
                } else if errno != ENOTSUP {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                // A volume without extended attributes falls back to conservative recovery reporting.
            }
            if testFailIngestPublication {   // makes the real publication step fail
                testFailIngestPublication = false
                try? FileManager.default.removeItem(at: tempURL)
            }
            guard Darwin.rename(tempURL.path, finalURL.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            return nil
        }
        let photo = CapturedPhoto(url: finalURL, groupId: groupId, seq: seq, type: type,
                                  quality: quality, year: year, month: month,
                                  preservationFingerprint: fingerprint)
        // Idempotent re-upload (phone resume after a crash): replace an existing same-group+seq
        // photo instead of duplicating it. Otherwise keep the list ordered by seq.
        if let existing = existingPhoto {
            photos[existing] = photo
        } else if let idx = photos.firstIndex(where: { $0.seq > seq }) {
            photos.insert(photo, at: idx)
        } else {
            photos.append(photo)
        }
        lastActivity = Date()
        connectedDeviceName = deviceName ?? connectedDeviceName
        statusMessage = "Received \(photos.count) photo\(photos.count == 1 ? "" : "s")" + (deviceName.map { " from \($0)" } ?? "")
        // New capture began — drop any prior "Finalized …" summary so the Captured pane shows photos.
        liveProcessor.clearFinalizeSummary()
        notePhoneContact()   // an ingested photo is fresh phone contact (drives "Connected" + hides the QR)
        // Durability contract: only acknowledge success (→ phone deletes its only copy of an
        // un-retakeable archival photo) once the grouping/tag metadata is durably persisted. If the
        // manifest write fails, return nil → server responds 500 → phone retries. The JPEG is already
        // on disk and idempotent replace makes the retry safe; live processing waits until durable.
        photoRosterNeedsSave = true
        guard saveIngestManifest(replacing: chain, with: groupId, seq: seq) else { return nil }
        guard Self.finishPhotoPublication(finalURL, clearingPendingMarker: wrotePendingMarker) else {
            statusMessage = "Could not finish saving the photo. The phone’s copy has been kept."
            return nil
        }
        refreshDamagedManifestStatusForIncomingFolder()
        activateProcessingIfNeeded()   // fix mode from Settings on first photo
        refreshProvisionalSnapshotIfUnused()   // a resumed session's first page still reads Settings now
        if rejectPageForFiledGroup(groupId) { return finalURL }
        if processingMode == .live { liveProcessor.photoIngested(photo) }   // start OCR on arrival
        return finalURL
    }

    /// Refuse a late page for a group whose output was filed earlier in this session. The page remains
    /// durably backed up, but it cannot start a second document in either Live or Stage-for-later mode.
    @discardableResult
    func rejectPageForFiledGroup(_ groupId: String) -> Bool {
        guard filedGroupIds.contains(groupId) else { return false }
        statusMessage = Self.filedGroupLatePageMessage
        return true
    }

    static let filedGroupLatePageMessage =
        "A late page arrived for an already-finished document — kept in the Backup Folder, not this collection. Tap Box or End segment to start a NEW segment."

    /// The operator deleted a page in the Captured pane.
    ///
    /// Resolved by `(groupId, seq)` — the page's durable identity, the same key `PageKey`, the manifest and
    /// `SPEC/relay-object-format.md` use — and deliberately NOT by `CapturedPhoto.id`, which is a fresh
    /// `UUID` minted per *value*. An idempotent re-upload (the phone resuming after a dropped ack) replaces
    /// the value in `photos` under the same key with a new `id`, so a SwiftUI row closure rendered before
    /// that replace hands us a photo whose `id` is no longer present. This used to remove by `id` while
    /// cancelling the OCR by key, and in that window the two disagreed: the cancel landed on the LIVE page
    /// and `removeAll` removed nothing, leaving a page in the session with no task and its source in the
    /// Trash — which finalize files as "OCR not started" over a placeholder image, i.e. a silently
    /// text-less archival document. One identity for both halves, so they cannot diverge; a key that isn't
    /// present is a no-op (nothing trashed either — that stale-value trash was the pre-existing half).
    func removePhoto(_ photo: CapturedPhoto) {
        guard let idx = photos.firstIndex(where: { $0.groupId == photo.groupId && $0.seq == photo.seq }) else { return }
        if processingMode == .live && liveProcessor.isFinalized(photo.groupId) {
            statusMessage = "This segment is already staged or being staged. Retry/re-stage it before removing a page."
            return
        }
        guard retirePhoto(at: idx) else { return }
        if writeManifest(), liveProcessor.trainingWarning != nil {
            releaseSettingsSnapshotIfEmpty()
        }
    }

    /// S-251: the `(group, seq)` copies a reclassification retired, each with the group that replaced it, over Wi-Fi
    /// or the relay. A late old-group upload (one the phone gave up on that reaches the Mac after the replacement)
    /// is refused rather than returning the page to its old group. A request whose own chain names the replacing
    /// group is a later move and is accepted. The LAN path saves this map with the new page's roster entry
    /// so a waiting relay object is still recognized as superseded after relaunch (S-257).
    private var reclassifiedAway: [String: String] = [:]

    func noteReclassified(from chain: [String], to groupId: String, seq: Int) {
        reclassifiedAway["\(groupId)\n\(seq)"] = nil
        for prior in chain where prior != groupId { reclassifiedAway["\(prior)\n\(seq)"] = groupId }
    }

    /// Publish the LAN move and its replacement together. On failure the phone keeps its copy, and
    /// the still-valid original can arrive through either transport until the move is retried.
    private func saveIngestManifest(replacing chain: [String], with groupId: String, seq: Int) -> Bool {
        guard !chain.isEmpty else { return writeManifest() }
        let previous = reclassifiedAway
        noteReclassified(from: chain, to: groupId, seq: seq)
        guard writeManifest() else {
            reclassifiedAway = previous
            return false
        }
        return true
    }

    func isStaleReclassifiedCopy(groupId: String, seq: Int, chain: [String]) -> Bool {
        supersedingGroup(for: groupId, seq: seq, chain: chain) != nil
    }

    func supersedingGroup(for groupId: String, seq: Int, chain: [String]) -> String? {
        guard let replacer = reclassifiedAway["\(groupId)\n\(seq)"], !chain.contains(replacer) else { return nil }
        return replacer
    }

    /// Remove a previously-received photo identified by (groupId, seq). Used when the phone reclassifies
    /// an already-uploaded photo into a new group (`X-Replaces`), so the old copy isn't orphaned on the
    /// Mac. Skipped in live mode once that group has been finalized/staged (removing a staged segment's
    /// source would corrupt staging); a no-op if not present.
    /// Returns whether the old copy is settled (S-183): retired with the roster saved, absent with nothing left
    /// to save, kept on purpose in a finalized live group, or kept after a refused Trash move (reported in the
    /// status line, as Remove Photo does). Only an unsaved roster returns false, since a relaunch would restore
    /// the old copy; the relay then holds its receipt and a retry saves the roster. A copy kept in a finalized
    /// group is reported in the status line too (S-255), as Remove Photo reports it.
    @discardableResult
    func removePhotoIfSafe(groupId: String, seq: Int) -> Bool {
        if processingMode == .live && liveProcessor.isFinalized(groupId) {
            if photos.contains(where: { $0.groupId == groupId && $0.seq == seq }) {
                statusMessage = "A page moved on the phone also stays in a segment that is already staged or being staged. If that segment failed, retry it, then remove the page there."
            }
            return true
        }
        guard let idx = photos.firstIndex(where: { $0.groupId == groupId && $0.seq == seq }) else {
            return !photoRosterNeedsSave || writeManifest()
        }
        guard retirePhoto(at: idx) else { return true }
        photoRosterNeedsSave = true
        return writeManifest()
    }

    private func retirePhoto(at index: Int) -> Bool {
        let photo = photos[index]
        guard Self.trashOrRemove(photo.url, trashFileManager) else {
            statusMessage = Self.trashRefusalMessage(count: 1)
            return false
        }
        // Cancel the page's OCR only after retirement succeeds. A refused move leaves its task usable.
        if processingMode == .live { liveProcessor.photoRemoved(photo) }
        photos.remove(at: index)
        return true
    }

    /// Keep both unselected photos and ones whose Trash move was refused, in capture order.
    private func retirePhotos(where shouldRetire: (CapturedPhoto) -> Bool) -> Int {
        var refused = 0
        photos = photos.filter { photo in
            guard shouldRetire(photo) else { return true }
            guard !Self.trashOrRemove(photo.url, trashFileManager) else { return false }
            refused += 1
            return true
        }
        return refused
    }

    private static func trashRefusalMessage(count: Int) -> String {
        if count == 1 { return "Could not move 1 photo to Trash. It remains in the Backup Folder." }
        return "Could not move \(count) photos to Trash. They remain in the Backup Folder."
    }

    /// Mark the beginning of a coordinated Clear without changing recoverable state. If staging invalidation
    /// fails or the app crashes before commit, recovery restores the original photos and staging as usual.
    @discardableResult
    func prepareClear(token: String) -> Bool {
        let didWrite = writeManifest(clearPhase: "prepared", clearToken: token)
        if didWrite { clearPhase = "prepared"; clearToken = token }
        return didWrite
    }

    /// Roll back the preparatory capture-manifest write if the coordinated staging-manifest write fails.
    @discardableResult
    func restoreManifestAfterClearFailure() -> Bool {
        let didWrite = writeManifest(preserveClearMarker: false)
        if didWrite { clearPhase = nil; clearToken = nil }
        return didWrite
    }

    /// Commit only after the live staging manifest is durably empty. Keep the source photo entries as a
    /// cleanup journal until they have been moved to Trash; a relaunch can then finish the requested Clear.
    /// Keep the filed-group ledger too, so a late phone retry remains rejected during cleanup.
    @discardableResult
    func commitPreparedClear(token: String) -> Bool {
        guard clearPhase == "prepared", clearToken == token else { return false }
        let didWrite = writeManifest(completed: [], resolved: [], macTags: [:], containerFields: [:], containerFallbacks: [:],
                                     clearPhase: "committed", clearToken: token)
        if didWrite { clearPhase = "committed" }
        return didWrite
    }

    /// Finish a Clear after the capture and staging recovery rosters were committed.
    func finishPreparedClear() {
        // The Clear journal is already committed. If the drain replacement fails, keep the hold
        // and its recovery marker so restart can retry; the source images are still recoverable.
        if aoaPhonePendingCount > 0 {
            let cleared = aoaDrain.clearingHolds()
            do {
                try JSONEncoder().encode(cleared).write(to: aoaDrainURL, options: .atomic)
                aoaDrain = cleared
                savedAOADrain = cleared
            } catch {
                statusMessage = "Could not save the cleared Android queue. Check the Backup Folder and try again."
                return
            }
        }
        let refused = retirePhotos { _ in true }
        handedOffFiles.removeAll()
        completedDocGroups.removeAll()
        resolvedGroupIds.removeAll(); macTags.removeAll(); containerFields.removeAll(); containerFallbacks.removeAll()   // B9: keep the persisted resolve state in sync
        let saved = writeManifest(preserveClearMarker: refused > 0)
        if refused > 0 {
            statusMessage = Self.trashRefusalMessage(count: refused) + " Click Clear to try again."
        } else if saved {
            clearPhase = nil; clearToken = nil
            statusMessage = serverRunning ? "Listening on port \(listenPort)." : "Idle"
        } else {
            statusMessage = "Could not save the cleared capture list. Check the Backup Folder and click Clear to try again."
        }
    }

    /// Stage-for-later and File Relay callers use the same crash-safe ordering even without a live staging
    /// manifest to coordinate.
    func clear() {
        if clearPhase != "committed" {
            let token = UUID().uuidString
            guard prepareClear(token: token), commitPreparedClear(token: token) else {
                statusMessage = "Could not save the cleared capture list, so nothing was cleared. Check the Backup Folder and try again."
                return
            }
        }
        finishPreparedClear()
        releaseSettingsSnapshotIfEmpty()
    }

    /// Finalize cleanup: delete ONLY the source photos that were actually filed into output (their URLs
    /// in `filed`). Any received-but-unfiled page — e.g. a page that streamed in and arrived after its
    /// segment had already been staged (a straggler) — is KEPT: deleting it would permanently lose an
    /// irreplaceable photo. Kept pages stay in the backup folder + the Captured pane so the operator can
    /// re-Process them. (Data-safety guard for per-capture streaming.)
    @discardableResult
    func recordFiledGroups(_ groupIds: Set<String>) -> Bool {
        guard !groupIds.isEmpty else { return true }
        filedGroupIds.formUnion(groupIds)
        guard !filedGroupIds.isSubset(of: durableFiledGroupIds) else { return true }
        // Keep the in-memory guard armed on failure, but do not retire source pages until this succeeds.
        guard writeManifest() else {
            statusMessage = "Filed output is safe, but its group IDs could not be saved. Originals remain in the Backup Folder; check disk space or permissions."
            return false
        }
        durableFiledGroupIds.formUnion(filedGroupIds)
        return true
    }

    @discardableResult
    func clearFiled(_ filed: Set<URL>, groupIds: Set<String> = []) -> Bool {
        let removed = photos.filter { filed.contains($0.url) }
        let idsToRecord = groupIds.union(removed.map(\.groupId))
        // The output's caller must save this ledger before reclaiming staging. Keep originals if its write
        // fails, including direct/test callers that have not recorded it yet.
        guard recordFiledGroups(idsToRecord) else { return false }
        let refused = retirePhotos { filed.contains($0.url) }
        if photos.isEmpty {
            completedDocGroups.removeAll(); resolvedGroupIds.removeAll(); macTags.removeAll(); containerFields.removeAll(); containerFallbacks.removeAll()
        }
        let refreshed = writeManifest()
        var warnings: [String] = []
        if refused > 0 { warnings.append(Self.trashRefusalMessage(count: refused)) }
        if !refreshed {
            warnings.append("The capture list could not be saved after cleanup. Check the Backup Folder before continuing.")
        }
        statusMessage = warnings.isEmpty
            ? (serverRunning ? "Listening on port \(listenPort)." : "Idle")
            : warnings.joined(separator: " ")
        return warnings.isEmpty
    }

    /// Reveal this session's backup folder in Finder. Every photo the phone sends is stored there until
    /// the run's output is fully written, so the operator can recover/copy the originals if anything
    /// fails. Selects the current session folder inside its (visible) parent; if it doesn't exist yet,
    /// opens the parent so the backup location is still discoverable.
    func revealBackupFolder() {
        if FileManager.default.fileExists(atPath: incomingFolder.path) {
            NSWorkspace.shared.activateFileViewerSelecting([incomingFolder])
        } else {
            let root = Self.backupRoot
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(root)
        }
    }

    // MARK: - Grouping / handoff

    private func backupFingerprint(at url: URL) -> PreservationCopy.Fingerprint? {
        (try? Data(contentsOf: url, options: .mappedIfSafe)).map(PreservationCopy.Fingerprint.init(bytes:))
    }

    func registerHandoff(_ files: [URL]) {
        handedOffFiles.formUnion(files)
    }

    func handoffPhotoSnapshot(for sources: [URL]) -> [URL: PreservationCopy.Fingerprint] {
        guard processingMode != .live, !handedOffFiles.isEmpty else { return [:] }
        let selected = handedOffFiles.intersection(sources)
        return Dictionary(uniqueKeysWithValues: photos.compactMap { photo in
            guard selected.contains(photo.url),
                  let fingerprint = photo.preservationFingerprint ?? backupFingerprint(at: photo.url) else { return nil }
            return (photo.url, fingerprint)
        })
    }

    func hasCompletedHandoff(in sources: [URL]) -> Bool {
        sources.contains {
            $0.deletingLastPathComponent().path == incomingFolder.path
                && completedHandoffPhotos[$0.lastPathComponent] != nil
        }
    }

    /// Update the receipt and active roster in one manifest write. If it fails, the caller
    /// keeps the filing journal so Resume can verify the same outputs and retry the write.
    func recordCompletedHandoff(_ verified: [URL: PreservationCopy.Fingerprint]) -> Bool {
        var receipts = completedHandoffPhotos
        let remaining = photos.filter { photo in
            guard let expected = verified[photo.url], backupFingerprint(at: photo.url) == expected else { return true }
            receipts[photo.url.lastPathComponent] = expected
            return false
        }
        guard remaining.count != photos.count else { return true }
        guard writeManifest(photos: remaining, completedHandoff: receipts) else { return false }
        do { try ProcessorCatalogueRun.flushFileAndParent(manifestURL) }
        catch { return false }
        completedHandoffPhotos = receipts
        photos = remaining
        handedOffFiles.formIntersection(remaining.map(\.url))
        releaseSettingsSnapshotIfEmpty()
        return true
    }

    /// Photos grouped as the phone marked them, in capture order. Groups whose smallest seq ties keep the order
    /// their first photo arrived in (W40.live-capture-queued-card-fix), not the Dictionary's per-launch order, so
    /// the tag cards always come up in the same order.
    var groups: [CaptureGroup] {
        var byId: [String: CaptureGroup] = [:]
        var arrival: [String: Int] = [:]
        for (i, p) in photos.enumerated() {
            if var g = byId[p.groupId] {
                g.photos.append(p)
                byId[p.groupId] = g
            } else {
                byId[p.groupId] = CaptureGroup(id: p.groupId, type: p.type, photos: [p])
                arrival[p.groupId] = i
            }
        }
        return byId.values
            .map { var g = $0; g.photos.sort { $0.seq < $1.seq }; return g }
            .sorted { ($0.order, arrival[$0.id] ?? .max) < ($1.order, arrival[$1.id] ?? .max) }
    }

    // MARK: - Mac-side tagging (auto-advancing card)

    /// The next document group ready for the Mac tag card: **complete** (the phone signalled End
    /// segment via `markSegmentComplete`) and not yet resolved. Pages stream in as shot, so a group
    /// exists mid-segment — gating on `completedDocGroups` keeps the card from popping before the
    /// segment is finished. A box or folder marker is finalized on arrival and gets its card once its label read is
    /// in (`containerFields`, W47.ct-processor-capture): the read's fields, for the operator to correct.
    var pendingTagGroup: CaptureGroup? {
        groups.first {
            ($0.type == .document ? completedDocGroups.contains($0.id) : containerFields[$0.id] != nil)
                && !resolvedGroupIds.contains($0.id) && !filedGroupIds.contains($0.id)
        }
    }

    /// The label read of a marker is in (W47.ct-processor-capture): its proposals replace earlier label values and keep
    /// every value the operator set. Persisted best-effort: a lost write costs only the proposals, which the next
    /// read gives again, and the card still appears from memory.
    func setContainerRead(groupId: String, read: ContainerFieldSet, fallback: ContainerLabelCapture.Fallback? = nil) {
        guard !filedGroupIds.contains(groupId), !resolvedGroupIds.contains(groupId) else { return }
        var merged = containerFields[groupId] ?? ContainerFieldSet()
        merged.values = merged.values.filter { $0.value.source == .user }
        for (field, value) in read.values where merged[field] == nil { merged[field] = value }
        containerFallbacks[groupId] = fallback
        containerFields[groupId] = merged
        _ = writeManifest()
        headlessResolvePendingTags()   // headless E2E only (env-gated): a marker's card resolves like a tag card
    }

    /// W49.proc-gemma-external-switch: merges a Finish-batched Gemma label read into a staged (possibly already
    /// card-resolved) marker. Preserves every `.user`-sourced value the operator entered during capture; if Gemma
    /// did not answer (`modelAnswered == false`), keeps the existing Vision + parser fallback proposals intact.
    func mergeDeferredLabelRead(groupId: String, read: ContainerFieldSet, modelAnswered: Bool,
                                fallback: ContainerLabelCapture.Fallback?) {
        guard !filedGroupIds.contains(groupId) else { return }
        guard modelAnswered else {
            if containerFallbacks[groupId] == nil, let fallback {
                containerFallbacks[groupId] = fallback
                _ = writeManifest()
            }
            return
        }
        var merged = containerFields[groupId] ?? ContainerFieldSet()
        merged.values = merged.values.filter { $0.value.source == .user }
        for (field, value) in read.values where merged[field] == nil { merged[field] = value }
        containerFallbacks[groupId] = fallback
        containerFields[groupId] = merged
        _ = writeManifest()
    }

    /// The marker card's Save: its values become the operator's (source `user`, keeping each proposal's reader where
    /// the value is unchanged). Same durability contract as `applyMacTags`.
    @discardableResult
    func applyContainerFields(groupId: String, fields: ContainerFieldSet) -> Bool {
        let previous = containerFields[groupId]
        containerFields[groupId] = fields
        let newlyResolved = resolvedGroupIds.insert(groupId).inserted
        guard writeManifest() else {
            containerFields[groupId] = previous
            if newlyResolved { resolvedGroupIds.remove(groupId) }
            statusMessage = Self.tagDecisionNotDurableMessage
            return false
        }
        notifySegmentResolved(groupId)
        return true
    }

    /// The phone ended a document segment (`POST /segment/complete`): attach the segment's tags to its
    /// already-streamed pages (so the tag card pre-fills), then mark it complete so the card appears.
    /// A per-page `Q3` already on a photo (streamed with it) is never downgraded. Idempotent: re-sending
    /// the same signal (retry) just re-applies the same tags + is a no-op on the completed set.
    @discardableResult
    func markSegmentComplete(groupId: String, quality: String?, year: Int?, month: Int?) -> Bool {
        // A delayed phone retry can arrive after this group was filed. Acknowledge it without reviving tag
        // state or creating a second document; `ingest` already surfaces the operator message.
        if filedGroupIds.contains(groupId) { return true }
        guard clearPhase != "committed" else { return false }
        let previousPhotos = photos.indices.filter { photos[$0].groupId == groupId }.map {
            (index: $0, quality: photos[$0].quality, year: photos[$0].year, month: photos[$0].month)
        }
        let wasCompleted = completedDocGroups.contains(groupId)
        var changed = false
        for i in photos.indices where photos[i].groupId == groupId {
            if year != nil { photos[i].year = year }
            if month != nil { photos[i].month = month }
            if photos[i].quality != "Q3", let quality, !quality.isEmpty { photos[i].quality = quality }
            changed = true
        }
        // completedDocGroups is now persisted in the manifest (B5-ii), so a newly-completed group is a
        // durable state change on its own — persist even when no photo field changed (e.g. re-tagging with
        // the same values), or a Mac restart right after would drop this segment's tag card until Finish.
        let newlyCompleted = completedDocGroups.insert(groupId).inserted
        if changed || newlyCompleted, !writeManifest() {
            // No ack without durable state. Restore memory too, so a retry is guaranteed to attempt the
            // manifest write again and the UI cannot surface a completion the phone still owns.
            for previous in previousPhotos {
                photos[previous.index].quality = previous.quality
                photos[previous.index].year = previous.year
                photos[previous.index].month = previous.month
            }
            if !wasCompleted { completedDocGroups.remove(groupId) }
            return false
        }
        headlessResolvePendingTags()   // headless E2E only (env-gated); no-op in production
        return true
    }

    /// Finish (`POST /session/complete`): surface the tag card for any document segment still open — e.g.
    /// the last segment if the operator finished without tapping End segment — so nothing is stranded.
    /// Refused while any transport still reports pages pending (`phonePendingActive`: Wi-Fi heartbeats, relay holds and
    /// the cable ledger), the rule Finish waits on, so the phone retries (W49.proc-s222-verify).
    @discardableResult
    func completeAllOpenDocGroups() -> Bool {
        guard clearPhase != "committed", !phonePendingActive else { return false }
        var newlyCompleted: [String] = []
        for g in groups where g.type == .document && !resolvedGroupIds.contains(g.id)
            && !filedGroupIds.contains(g.id) {
            if completedDocGroups.insert(g.id).inserted { newlyCompleted.append(g.id) }
        }
        if !newlyCompleted.isEmpty, !writeManifest() {
            // Session-complete is a sender-owned control just like segment-complete. Keep memory aligned
            // with disk so LAN/relay can refuse the ack and a retry will attempt persistence again.
            for groupId in newlyCompleted { completedDocGroups.remove(groupId) }
            return false
        }
        // Headless E2E only (env-gated): resolve the just-completed cards, then drive the finish→finalize
        // path (this is called on the phone's POST /session/complete). Both are no-ops in production.
        headlessResolvePendingTags()
        startHeadlessFinalizeIfRequested()
        return true
    }

    /// Operator-visible reason a tag card refused to resolve. One string so the status line and the card's
    /// own inline message can't drift apart.
    static let tagDecisionNotDurableMessage =
        "Could not save this segment's tag decision — check the backup folder and try Save/Skip again."

    /// The ONE point where a resolved tag card is handed to live processing, reached only once the
    /// decision is durably on disk (W23.m7). Ordering matters: `segmentResolved` bakes and stages output
    /// from `macTags`, so telling it first would let a failed manifest write leave produced output that
    /// no recovered state agrees with (relaunch would resurface the group as unresolved, or re-prompt).
    /// `resolvedNotifyHookForTest` observes this point in a headless test; nil in production.
    private func notifySegmentResolved(_ groupId: String) {
        if processingMode == .live { liveProcessor.segmentResolved(groupId: groupId) }
        resolvedNotifyHookForTest?(groupId)
    }

    /// Apply the Mac tag card's tags to a completed segment. **Durability contract (W23.m7):** the
    /// decision is persisted BEFORE anything acts on it, and a failed manifest write rolls memory back —
    /// so the card (derived from the in-memory resolved set) stays up with the operator's entries intact
    /// instead of vanishing into a decision the next launch will not remember. Returns whether the
    /// decision is durable, so the caller can surface the failure. Mirrors the roll-back pattern the
    /// sender-owned controls (`markSegmentComplete` / `completeAllOpenDocGroups`) already use.
    @discardableResult
    func applyMacTags(groupId: String, subjects: [String], quality: Int, year: Int?, month: Int?,
                      historicalDate: ArchiveDate? = nil) -> Bool {
        let previousTags = macTags[groupId]
        macTags[groupId] = MacSegmentTags(subjects: subjects, quality: (0...3).contains(quality) ? quality : 0,
                                          year: year, month: month, historicalDate: historicalDate)
        let newlyResolved = resolvedGroupIds.insert(groupId).inserted
        // B9: persist resolve state + Mac tags so a mid-session restart doesn't re-ask.
        guard writeManifest() else {
            macTags[groupId] = previousTags   // nil restores "never tagged" (removes the key)
            if newlyResolved { resolvedGroupIds.remove(groupId) }
            statusMessage = Self.tagDecisionNotDurableMessage
            return false
        }
        notifySegmentResolved(groupId)
        return true
    }

    /// Resolve a tag card without Mac tags. Same durability contract as `applyMacTags`: persist first,
    /// roll back and report failure rather than silently dropping the decision.
    @discardableResult
    func skipMacTags(groupId: String) -> Bool {
        let newlyResolved = resolvedGroupIds.insert(groupId).inserted
        guard writeManifest() else {   // B9: persist that this card was resolved (skipped)
            if newlyResolved { resolvedGroupIds.remove(groupId) }
            statusMessage = Self.tagDecisionNotDurableMessage
            return false
        }
        notifySegmentResolved(groupId)
        return true
    }

    /// Ordered file URLs + per-group boundary/type/tag info for the OCR pre-grouped handoff.
    func orderedFilesAndGroups() -> (files: [URL], boundaries: [Bool], types: [CaptureGroupType],
                                     qualities: [String?], years: [Int?], months: [Int?], subjects: [[String]],
                                     historicalDates: [ArchiveDate?]) {
        guard clearPhase != "committed" else {
            statusMessage = "Clear is still pending. Check the Backup Folder and click Clear again."
            return ([], [], [], [], [], [], [], [])
        }
        guard let recoveredStaged = liveProcessor.recoveredStagedGroupIds() else {
            statusMessage = "A saved processing record in the Backup Folder could not be verified. Files were not handed off; inspect that folder before retrying."
            return ([], [], [], [], [], [], [], [])
        }
        var files: [URL] = []
        var boundaries: [Bool] = []
        var types: [CaptureGroupType] = []
        var qualities: [String?] = []
        var years: [Int?] = []
        var months: [Int?] = []
        var subjects: [[String]] = []
        var historicalDates: [ArchiveDate?] = []
        for group in groups where !filedGroupIds.contains(group.id) && !recoveredStaged.contains(group.id) {
            let mac = macTags[group.id]
            for (i, photo) in group.photos.enumerated() {
                files.append(photo.url)
                boundaries.append(i == 0)          // first photo of a group starts a segment
                types.append(group.type)
                // A saved Mac card is an explicit rating decision, including 0/unrated. The clean Q
                // protocol represents zero by omitting a quality token. Without a Mac decision, preserve
                // the phone's quality input unchanged.
                if let mac {
                    qualities.append(DocumentTags.qualityTag(for: mac.quality))
                } else {
                    qualities.append(photo.quality)
                }
                years.append(mac?.year ?? group.year)     // Mac date override wins over the phone's
                months.append(mac?.month ?? group.month)
                subjects.append(mac?.subjects ?? [])       // Mac-entered subjects (empty if untagged)
                historicalDates.append(mac?.historicalDate)
            }
        }
        return (files, boundaries, types, qualities, years, months, subjects, historicalDates)
    }

    // MARK: - Durable manifest (crash recovery)

    struct ManifestEntry: Codable {
        let name: String
        let groupId: String
        let seq: Int
        let type: String
        let quality: String?
        let year: Int?
        let month: Int?
        var preservationFingerprint: PreservationCopy.Fingerprint? = nil
    }

    /// The on-disk manifest: the per-photo entries PLUS the set of document groups the phone signalled
    /// complete (B5-ii). Persisting `completedDocGroups` lets a mid-session Mac restart re-surface each
    /// completed segment's tag card. Older builds wrote a bare `[ManifestEntry]` array — `decodeManifest`
    /// still accepts that legacy shape (treating the completion set as empty), so recovery is unbroken.
    struct SessionManifest: Codable {
        let photos: [ManifestEntry]
        let completedDocGroups: [String]
        // B9: also persist which completed segments were RESOLVED (tagged/skipped) + the Mac-entered tags,
        // so a mid-session Mac restart doesn't re-surface an already-resolved card (and drop a re-tag on
        // already-staged output). Optional so pre-B9 manifests ({photos, completedDocGroups}) still decode.
        var resolvedGroupIds: [String]? = nil
        var macTags: [String: MacSegmentTags]? = nil
        /// W47.ct-processor-capture — the markers' container fields; optional so older manifests decode.
        var containerFields: [String: ContainerFieldSet]? = nil
        var containerFallbacks: [String: String]? = nil
        // W3.cap-r3-fu4: a filed group stays remembered after its source photos leave the Backup Folder.
        // Optional so pre-fu4 manifests continue to decode.
        var filedGroupIds: [String]? = nil
        var completedHandoffPhotos: [String: PreservationCopy.Fingerprint]? = nil
        var clearPhase: String? = nil
        var clearToken: String? = nil
        var reclassifiedAway: [String: String]? = nil
    }

    private var manifestURL: URL { incomingFolder.appendingPathComponent("manifest.json") }

    nonisolated private static let awaitingManifestAttribute = "org.archivesuite.capture.awaiting-manifest"

    nonisolated private static func photoAwaitsManifest(_ photo: URL) -> Bool {
        getxattr(photo.path, awaitingManifestAttribute, nil, 0, 0, XATTR_NOFOLLOW) == 0
    }

    /// Flush the published photo and its metadata before the phone retires its copy. A normal fsync
    /// still works on volumes that do not implement the stronger macOS full sync.
    private static func finishPhotoPublication(_ photo: URL, clearingPendingMarker: Bool) -> Bool {
        let fd = open(photo.path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if clearingPendingMarker, fremovexattr(fd, awaitingManifestAttribute, 0) != 0 { return false }
        return fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0
    }

    /// Persist per-photo metadata + the completed-group set so a Mac crash doesn't lose grouping/tags/
    /// completion (the JPEGs don't carry it). Returns whether the write succeeded, so `ingest` can withhold
    /// the success ack until the grouping metadata is durably on disk (the ingest durability contract).
    @discardableResult
    private func writeManifest(photos photoOverride: [CapturedPhoto]? = nil,
                               completed completedOverride: Set<String>? = nil,
                               resolved resolvedOverride: Set<String>? = nil,
                               macTags macTagsOverride: [String: MacSegmentTags]? = nil,
                               containerFields containerFieldsOverride: [String: ContainerFieldSet]? = nil,
                               containerFallbacks containerFallbacksOverride: [String: ContainerLabelCapture.Fallback]? = nil,
                               completedHandoff completedHandoffOverride: [String: PreservationCopy.Fingerprint]? = nil,
                               clearPhase: String? = nil,
                               clearToken: String? = nil,
                               preserveClearMarker: Bool = true) -> Bool {
        let entries = (photoOverride ?? photos).map {
            ManifestEntry(name: $0.url.lastPathComponent, groupId: $0.groupId, seq: $0.seq,
                          type: $0.type.rawValue, quality: $0.quality, year: $0.year, month: $0.month,
                          preservationFingerprint: $0.preservationFingerprint)
        }
        let markerPhase = preserveClearMarker ? (clearPhase ?? self.clearPhase) : clearPhase
        let markerToken = preserveClearMarker ? (clearToken ?? self.clearToken) : clearToken
        let manifest = SessionManifest(photos: entries, completedDocGroups: Array(completedOverride ?? completedDocGroups),
                                       resolvedGroupIds: Array(resolvedOverride ?? resolvedGroupIds),
                                       macTags: macTagsOverride ?? macTags,
                                       containerFields: containerFieldsOverride ?? containerFields,
                                       containerFallbacks: (containerFallbacksOverride ?? containerFallbacks).mapValues(\.rawValue),
                                       filedGroupIds: filedGroupIds.sorted(),
                                       completedHandoffPhotos: completedHandoffOverride ?? completedHandoffPhotos,
                                       clearPhase: markerPhase,
                                       clearToken: markerToken,
                                       reclassifiedAway: reclassifiedAway.isEmpty ? nil : reclassifiedAway)
        guard let data = try? JSONEncoder().encode(manifest) else { return false }
        if let manifestWriteOverride {
            guard manifestWriteOverride(data, manifestURL) else { return false }
        } else {
            do { try data.write(to: manifestURL, options: .atomic) }
            catch { return false }
        }
        if photoOverride == nil { photoRosterNeedsSave = false }
        return true
    }

    /// Decode a session manifest, accepting BOTH the current object form ({photos, completedDocGroups})
    /// and the legacy bare-array form (pre-B5 builds wrote just `[ManifestEntry]`). A legacy manifest has
    /// no persisted completion set → empty (its tag cards still surface at Finish, exactly as before).
    nonisolated static func decodeManifest(_ data: Data) -> (entries: [ManifestEntry], completed: Set<String>,
                                                             resolved: Set<String>, macTags: [String: MacSegmentTags],
                                                             filed: Set<String>, clearPhase: String?, clearToken: String?,
                                                             containerFields: [String: ContainerFieldSet], containerFallbacks: [String: ContainerLabelCapture.Fallback],
                                                             completedHandoff: [String: PreservationCopy.Fingerprint],
                                                             reclassifiedAway: [String: String])? {
        let d = JSONDecoder()
        if let m = try? d.decode(SessionManifest.self, from: data) {
            // A fallback label from a newer version must never block recovery of its photos and proposals.
            let fallbacks = m.containerFallbacks?.compactMapValues(ContainerLabelCapture.Fallback.init(rawValue:)) ?? [:]
            return (m.photos, Set(m.completedDocGroups), Set(m.resolvedGroupIds ?? []), m.macTags ?? [:],
                    Set(m.filedGroupIds ?? []), m.clearPhase, m.clearToken, m.containerFields ?? [:], fallbacks,
                    m.completedHandoffPhotos ?? [:], m.reclassifiedAway ?? [:])
        }
        if let legacy = try? d.decode([ManifestEntry].self, from: data) { return (legacy, [], [], [:], [], nil, nil, [:], [:], [:], [:]) }
        return nil
    }

    nonisolated private static func loadAOADrain(_ folder: URL) -> AOADrainLedger? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(aoaDrainFile)) else { return nil }
        return try? JSONDecoder().decode(AOADrainLedger.self, from: data)
    }

    /// Newest session folder that still has photos + a manifest (received but not yet cleared).
    static func latestUnprocessedSession(under root: URL) -> (folder: URL, photos: [CapturedPhoto], completed: Set<String>, resolved: Set<String>, macTags: [String: MacSegmentTags], filed: Set<String>, clearPhase: String?, clearToken: String?, containerFields: [String: ContainerFieldSet], containerFallbacks: [String: ContainerLabelCapture.Fallback], completedHandoff: [String: PreservationCopy.Fingerprint], reclassifiedAway: [String: String])? {
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        // ISO-8601 folder names sort lexically = chronologically; check newest first.
        for name in subdirs.map(\.lastPathComponent).sorted(by: >) {
            // Directory enumeration can resolve aliases such as /var to /private/var. Rebuild
            // from the configured root so restored photo URLs match the URLs created by ingest.
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let manifest = folder.appendingPathComponent("manifest.json")
            let waitingOnAndroid = isSessionIdName(name) && (loadAOADrain(folder)?.pendingCount ?? 0) > 0
            guard let data = try? Data(contentsOf: manifest),
                  let decoded = decodeManifest(data) else {
                if waitingOnAndroid {
                    // S-260/S-285: this folder becomes the active session, whose next save replaces the manifest.
                    // Keep the unreadable bytes beside its photos as recovery evidence (never overwritten).
                    // If the damaged manifest exists and cannot be preserved, refuse to reuse the folder so a
                    // later manifest write cannot overwrite the only copy of the damaged record.
                    let kept = folder.appendingPathComponent(damagedManifestFile)
                    let manifestExists = fm.fileExists(atPath: manifest.path)
                        || (try? fm.destinationOfSymbolicLink(atPath: manifest.path)) != nil
                    var keptIsDir: ObjCBool = false
                    let hasKeptFile = fm.fileExists(atPath: kept.path, isDirectory: &keptIsDir) && !keptIsDir.boolValue
                    if manifestExists && !hasKeptFile {
                        guard let damaged = try? Data(contentsOf: manifest) else {
                            NSLog("Live Capture recovery: could not read the unreadable manifest of \(name); refusing to reuse session")
                            continue
                        }
                        do { try damaged.write(to: kept, options: .withoutOverwriting) } catch {
                            // The folder is still reported for this launch (found before restore).
                            NSLog("Live Capture recovery: could not keep the unreadable manifest of \(name): \(error.localizedDescription)")
                            continue
                        }
                    }
                    return (folder, [], [], [], [:], [], nil, nil, [:], [:], [:], [:])
                }
                continue
            }
            var restored: [CapturedPhoto] = []
            for e in decoded.entries {
                // Defense-in-depth: never resolve a manifest name that could escape the folder
                // (a tampered/legacy manifest must not become a path-traversal on restore).
                guard !e.name.contains("/"), !e.name.contains("..") else { continue }
                let url = folder.appendingPathComponent(e.name)
                // A denied lookup must not erase the entry from a pending Clear or a filed group's recovery roster.
                guard fm.fileExists(atPath: url.path) || !CaptureTrash.isMissing(url, using: fm) else { continue }
                restored.append(CapturedPhoto(
                    url: url, groupId: e.groupId, seq: e.seq,
                    type: CaptureGroupType(rawValue: e.type) ?? .document,
                    quality: e.quality, year: e.year, month: e.month,
                    preservationFingerprint: e.preservationFingerprint))
            }
            // With no surviving sources, the durable ledger still marks this as the active session. Restore
            // its epoch so a late phone retry is checked against the same set after relaunch.
            if waitingOnAndroid || !restored.isEmpty || !decoded.filed.isEmpty || !decoded.completedHandoff.isEmpty
                || decoded.clearPhase == "prepared" || decoded.clearPhase == "committed" {
                restored.sort { $0.seq < $1.seq }
                return (folder, restored, decoded.completed, decoded.resolved, decoded.macTags,
                        decoded.filed, decoded.clearPhase, decoded.clearToken, decoded.containerFields,
                        decoded.containerFallbacks, decoded.completedHandoff, decoded.reclassifiedAway)
            }
        }
        return nil
    }

    /// Move any Live Capture session folders left in the legacy Application Support location into the
    /// visible backup root, so recovery and all further writes use the Finder-discoverable folder.
    /// Best-effort: a name collision (already migrated) is skipped, and any folder that can't be moved
    /// is simply left in place. Moving the whole folder keeps each photo with its manifest, and the
    /// manifest stores bare names, so reloading from the new location rebuilds correct URLs.
    private static func migrateLegacySessions(into root: URL) {
        let fm = FileManager.default
        guard root.standardizedFileURL != legacyRoot.standardizedFileURL,
              let subdirs = try? fm.contentsOfDirectory(at: legacyRoot, includingPropertiesForKeys: nil) else { return }
        for folder in subdirs {
            let dest = root.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            if !fm.fileExists(atPath: dest.path) { try? fm.moveItem(at: folder, to: dest) }
        }
    }

    /// Reclaim stale, spent session folders under the backup root — those whose sources were filed and whose
    /// processed outputs were moved into collections at a successful finalize, so the folder holds nothing
    /// worth recovering — WITHOUT ever destroying data that isn't demonstrably disposable. Runs at launch,
    /// before recovery, so it never touches the active session (which has photos, or is fresh).
    ///
    /// The bar is deliberately CONSERVATIVE (W23.h1): the old version treated *every* child directory of the
    /// visible root as a spent session and `removeItem`-hard-deleted any that lacked a top-level `.jpg` or a
    /// recognized `_processed` output — which recursively purged the `_relay` directory's pending relay
    /// objects on the next launch (the exact crash-recovery case the relay exists to survive), lost
    /// HEIC-/`.jpeg`-only sessions, and bypassed the Recovery Core Directive's Trash guarantee. So a folder is
    /// reclaimed ONLY when `isReclaimableEmptySession` positively identifies it as a spent Archive Processor
    /// session, and every reclaim goes through `trashOrRemove` (Finder → Put Back). Returns what it reclaimed.
    @discardableResult
    static func pruneEmptySessions(under root: URL) -> [URL] {
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        // Never a candidate: the relay object store (default `<root>/_relay`, or a Settings/CI override). It
        // holds pending phone uploads as nested `<token>/` dirs — no top-level image → it would read "empty".
        var relayBases: Set<String> = [root.appendingPathComponent("_relay", isDirectory: true).standardizedFileURL.path]
        if let env = ProcessInfo.processInfo.environment["LIVECAPTURE_RELAYDIR"] {
            relayBases.insert(URL(fileURLWithPath: env, isDirectory: true).standardizedFileURL.path)
        }
        if let configured = UserDefaults.standard.string(forKey: DefaultsKeys.liveRelayDir) {
            relayBases.insert(URL(fileURLWithPath: configured, isDirectory: true).standardizedFileURL.path)
        }
        var reclaimed: [URL] = []
        for folder in subdirs {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard isReclaimableEmptySession(folder, relayBases: relayBases, fm: fm) else { continue }
            // Recovery Core Directive: to the Trash (Put Back), NEVER a hard `removeItem`.
            if Self.trashOrRemove(folder) { reclaimed.append(folder) }
        }
        return reclaimed
    }

    /// Count recovery candidates without changing them. Only recognized session folders with the canonical
    /// Live Capture staging manifest qualify; an empty/malformed manifest, an arbitrary operator folder,
    /// and a quarantined manifest are intentionally not reinterpreted here. This is the pure-logic half of
    /// stranded-session discovery — Finder remains the recovery surface and there is no new alert/screen.
    static func strandedLiveSessionCount(under root: URL) -> Int {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return 0
        }
        return children.reduce(into: 0) { count, folder in
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  isSessionIdName(folder.lastPathComponent) else { return }
            let manifest = folder.appendingPathComponent("_processed/staging-manifest.json")
            guard let data = try? Data(contentsOf: manifest),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let staged = object["staged"] as? [Any], !staged.isEmpty else { return }
            count += 1
        }
    }

    /// Where an unreadable capture manifest's bytes are kept once its folder is reused as the active session.
    nonisolated static let damagedManifestFile = "manifest.damaged.json"

    /// Re-evaluate the active session folder after a durable ingest so a byte-matching resend that restores
    /// the last unlisted original clears its own recovery notice in the same live session, while leaving any
    /// other still-damaged session folders intact (S-284).
    private func refreshDamagedManifestStatusForIncomingFolder() {
        let currentPath = incomingFolder.standardizedFileURL.path
        guard damagedManifestSessions.contains(where: { $0.standardizedFileURL.path == currentPath }) else { return }
        if !Self.folderNeedsRecovery(incomingFolder) {
            damagedManifestSessions.removeAll { $0.standardizedFileURL.path == currentPath }
        }
    }

    /// Read-only recovery scan for a single session folder. A missing or undecodable manifest accounts for no
    /// originals. A valid one accounts for its roster and the originals deliberately retained after a completed
    /// handoff. Suppress only files explicitly marked pending by ingest. Older unmarked files still merit recovery.
    nonisolated static func folderNeedsRecovery(_ folder: URL, fm: FileManager = .default) -> Bool {
        let sourceImageExts: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif"]
        guard let entries = try? fm.contentsOfDirectory(atPath: folder.path) else { return false }
        let images = entries.filter { sourceImageExts.contains(($0 as NSString).pathExtension.lowercased()) }
        guard !images.isEmpty else { return false }
        let decoded = (try? Data(contentsOf: folder.appendingPathComponent("manifest.json"))).flatMap(decodeManifest)
        var listed = Set(decoded?.entries.map(\.name) ?? [])
        if let decoded { listed.formUnion(decoded.completedHandoff.keys) }
        return images.contains { image in
            !listed.contains(image) && !photoAwaitsManifest(folder.appendingPathComponent(image))
        }
    }

    /// Read-only recovery scan. A missing or undecodable manifest accounts for no originals. A valid one
    /// accounts for its roster and the originals deliberately retained after a completed handoff.
    /// Suppress only files explicitly marked pending by ingest. Older unmarked files still merit recovery.
    nonisolated static func damagedManifestSessions(under root: URL, fm: FileManager = .default) -> [URL] {
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.filter(isSessionIdName).sorted().compactMap { name in
            let folder = root.appendingPathComponent(name, isDirectory: true)
            return folderNeedsRecovery(folder, fm: fm) ? folder : nil
        }
    }

    /// A launch within the same second can skip a damaged session. Reserve a fresh folder without
    /// falling back to that old session's path, where a new upload could overwrite an original.
    private static func createIncomingFolder(under root: URL) -> URL {
        let formatter = ISO8601DateFormatter()
        var date = Date()
        while true {
            let name = formatter.string(from: date).replacingOccurrences(of: ":", with: "-")
            let folder = root.appendingPathComponent(name, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                return folder
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                date = date.addingTimeInterval(1)
            } catch {
                return folder
            }
        }
    }

    /// True iff `folder` is a spent Live Capture session safe to move to the Trash. CONSERVATIVE by
    /// construction — anything we cannot positively account for is KEPT, so this only ever deletes *less*
    /// than the naive "no recognized output" test, never more (W23.h1). All four guards must hold:
    ///   (a) POSITIVE session identification — the launch-created ISO-8601 session-id name shape only
    ///       (`isSessionIdName`); a relay/`_`/hidden/operator-named folder is never a candidate.
    ///   (b) NOT a relay object store (`relayBases`) — belt-and-suspenders over (a).
    ///   (c) NO recoverable capture data — no top-level source image (jpg/jpeg/png/tif/tiff/heic/heif — the
    ///       accepted archive-photo formats, so a HEIC-only or `.jpeg`-only session is kept) and no output
    ///       staged under `_processed/`.
    ///   (d) NO unrecognized content — every remaining entry is spent session metadata (`manifest.json`,
    ///       `_epoch.json`, the relay bookkeeping JSONs, an empty `_processed/`, `.DS_Store`, a `.*.part`
    ///       upload temp). Any other file (notes, an unknown journal, nested recovery material) → KEEP.
    nonisolated static func isReclaimableEmptySession(_ folder: URL, relayBases: Set<String>,
                                                      fm: FileManager = .default) -> Bool {
        let name = folder.lastPathComponent
        if name.hasPrefix("_") || name.hasPrefix(".") { return false }        // (a) reserved / hidden sibling
        if relayBases.contains(folder.standardizedFileURL.path) { return false } // (b)
        guard isSessionIdName(name) else { return false }                     // (a) positive identification

        // An empty Captured pane does not mean the session ended: keep its filed-ID ledger so a late retry
        // remains detectable after relaunch.
        if let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
           let manifest = decodeManifest(data),
           !manifest.filed.isEmpty || !manifest.completedHandoff.isEmpty { return false }

        let sourceImageExts: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif"]
        let knownMetadata: Set<String> = ["manifest.json", "_epoch.json",
                                          "relay-processed.json", "relay-processed-cloud.json"]
        let entries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for entry in entries {
            let entryName = entry.lastPathComponent
            if entryName == "_processed" {                                    // (c) any staged output → keep
                let hasOutput = ((try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? [])
                    .contains { !$0.lastPathComponent.hasPrefix(".") }
                if hasOutput { return false }
                continue                                                      // an empty _processed is spent
            }
            if sourceImageExts.contains(entry.pathExtension.lowercased()) { return false }  // (c) recoverable
            if entryName == aoaDrainFile, let ledger = loadAOADrain(folder), ledger.pendingCount == 0 { continue }
            if knownMetadata.contains(entryName) { continue }                 // (d) spent metadata → disposable
            if entryName == ".DS_Store" || (entryName.hasPrefix(".") && entryName.hasSuffix(".part")) { continue }
            return false                                                      // (d) UNKNOWN content → keep
        }
        return true
    }

    /// The launch-created Live Capture session-id name shape: an ISO-8601 timestamp with `:` → `-`
    /// (e.g. `2026-07-29T19-20-11Z`; see `init()`). Distinctive enough that the relay dir, per-token relay
    /// subfolders, and any operator-created folder never match — so prune only ever considers real sessions.
    nonisolated static func isSessionIdName(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}"#, options: .regularExpression) != nil
    }
}
