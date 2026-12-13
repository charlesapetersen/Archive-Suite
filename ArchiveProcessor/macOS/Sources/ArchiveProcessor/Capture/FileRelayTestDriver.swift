#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import Foundation
import AppKit
import Vision

/// Headless, key-free, $0 invariant test for the FileRelay receiver, gated by `FILERELAY_TESTMODE=1`
/// (does nothing in normal use). Runs Drive credential transitions with fake HTTP, then drives
/// `FileRelayReceiver.scanOnce()` directly against a temp relay in stage-for-later mode, asserting the
/// never-lose-a-photo contract and the v2 amendments (SPEC/relay-object-format.md). Writes results.json
/// + DONE.txt for the Tier-2 harness. Test-only scaffolding.
@MainActor
enum FileRelayTestDriver {
    private static var didRun = false
    nonisolated static var isWindowlessLaunch: Bool {
        ProcessInfo.processInfo.environment["FILERELAY_TESTMODE"] == "1"
    }

    static func runIfRequested(session: CaptureSession) {
        guard !didRun else { return }
        // Golden generator: emit the canonical byte fixtures the iOS + Android writers must match, then stop.
        if let goldenDir = ProcessInfo.processInfo.environment["FILERELAY_EMIT_GOLDEN"] {
            didRun = true; emitGolden(to: goldenDir); return
        }
        guard isWindowlessLaunch else { return }
        didRun = true
        Task { await run(session: session) }
    }

    /// Write the committed golden byte fixtures (SPEC/relay-golden/) for the FIXED inputs + a nasty-unicode
    /// device fixture (U+2019 + astral emoji + a C0 control) so the golden byte-check (A7/A8) catches any
    /// Swift↔Kotlin escaping/ordering divergence. The JSON is the fragile cross-platform surface.
    private static func emitGolden(to dirPath: String) {
        let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func w(_ name: String, _ data: Data) { try? data.write(to: dir.appendingPathComponent(name), options: .atomic) }
        let tok = "TESTTK", ep = "EP1"
        // Fixed fixture: g1/7, document, Q1, 1968-03, device X.
        w("g1__7.json", RelayObjectFormat.encodeSidecar(token: tok, epoch: ep, group: "g1", seq: 7, type: "document",
            quality: "Q1", year: "1968", month: "3", replaces: nil, device: "X"))
        let fp = RelayObjectFormat.fingerprint(type: "document", quality: "Q1", year: "1968", month: "3", replaces: nil)
        w("g1__7.receipt.json", RelayObjectFormat.encodeReceipt(token: tok, epoch: ep, group: "g1", seq: 7, fp: fp))
        w("g1.segment.json", RelayObjectFormat.encodeSegment(token: tok, epoch: ep, group: "g1",
            quality: "Q1", year: "1968", month: "3", seqs: "6,7"))
        let sender = UUID(uuidString: "01234567-89ab-cdef-0123-456789abcdef")!
        let status = PhoneQueueStatus(sender: sender, revision: 7, pending: 2)
        w(RelayObjectFormat.phoneStatusName(sender: sender), RelayObjectFormat.encodePhoneStatus(token: tok, epoch: ep, status: status))
        w("_session.complete.json", RelayObjectFormat.encodeSessionComplete(token: tok, epoch: ep))
        w("_epoch.json", RelayObjectFormat.encodeEpochMarker(token: tok, epoch: ep))
        // Nasty-unicode device fixture (escape check): right-single-quote + grinning-face emoji + C0 SOH.
        w("nasty__0.json", RelayObjectFormat.encodeSidecar(token: tok, epoch: ep, group: "nasty", seq: 0, type: "document",
            quality: nil, year: nil, month: nil, replaces: nil, device: "X\u{2019}\u{1F600}\u{01}"))
        w("input.jpg", Data("jpeg-golden-bytes".utf8))   // trivial passthrough reference
        NSLog("FILERELAY: emitted golden fixtures to \(dir.path)")
    }

    private struct CaseResult: Codable { let name: String; let pass: Bool; let detail: String }
    private struct Results: Codable { let allPass: Bool; let cases: [CaseResult] }

    private final class ScratchDrive: HTTPExecuting, @unchecked Sendable {
        private let lock = NSLock()
        private var recordedPolls: [String] = []
        private var recordedSetups: [String] = []
        private var epochUploads: [String: Data] = [:]
        private var nextPollGate: DispatchSemaphore?
        var polls: [String] { lock.withLock { recordedPolls } }
        var setups: [String] { lock.withLock { recordedSetups } }

        func publishedEpoch(_ epoch: Data, for account: String) -> Bool {
            lock.withLock { epochUploads[account]?.range(of: epoch) != nil }
        }

        func pauseNextPoll() -> DispatchSemaphore {
            let gate = DispatchSemaphore(value: 0)
            lock.withLock { nextPollGate = gate }
            return gate
        }

        func execute(method: String, url: String, headers: [String: String], body: Data?) throws
            -> (status: Int, data: Data, headers: [String: String]) {
            let request = URLComponents(string: url)
            let reply: (Int, String)
            if request?.host == "oauth2.googleapis.com",
               let form = body.flatMap({ String(data: $0, encoding: .utf8) }),
               let refresh = URLComponents(string: "?" + form)?.queryItems?.first(where: { $0.name == "refresh_token" })?.value {
                let lifetime = refresh == "dana" ? 1 : 3600
                reply = (200, #"{"access_token":"\#(refresh)","expires_in":\#(lifetime)}"#)
            } else if let authorization = headers["Authorization"], authorization.hasPrefix("Bearer ") {
                let account = String(authorization.dropFirst("Bearer ".count))
                let query = request?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
                if account == "unavailable" {
                    reply = (403, "{}")
                } else if method == "GET", query.hasPrefix("mimeType") {
                    lock.withLock { recordedSetups.append(account) }
                    reply = (200, #"{"files":[{"id":"folder-\#(account)"}]}"#)
                } else if method == "GET", let folder = query.split(separator: "'").first {
                    let gate: DispatchSemaphore? = lock.withLock {
                        // The epoch upload itself lists the folder before the watcher timer starts.
                        guard epochUploads[account] != nil else { return nil }
                        recordedPolls.append("\(account):\(folder)")
                        defer { nextPollGate = nil }
                        return nextPollGate
                    }
                    if let gate { _ = gate.wait(timeout: .now() + 8) }
                    reply = (200, #"{"files":[]}"#)
                } else if method == "POST", let body {
                    lock.withLock { epochUploads[account] = body }
                    reply = (200, #"{"id":"scratch-epoch"}"#)
                } else {
                    reply = (400, "{}")
                }
            } else {
                reply = (401, "{}")
            }
            return (reply.0, Data(reply.1.utf8), [:])
        }
    }

    static func run(session: CaptureSession) async {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: env["FILERELAY_RELAYROOT"]
                       ?? (NSTemporaryDirectory() + "filerelay-test-\(UUID().uuidString)"), isDirectory: true)
        let outDir = URL(fileURLWithPath: env["FILERELAY_TESTOUT"] ?? root.appendingPathComponent("out").path, isDirectory: true)
        let donePath = env["FILERELAY_TESTDONE"] ?? outDir.appendingPathComponent("DONE.txt").path
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        session.beginStageSessionForTest()
        let token = session.token
        let epoch = "EP1"
        let fm = FileManager.default
        var results: [CaseResult] = []
        func rec(_ name: String, _ pass: Bool, _ detail: String = "") {
            results.append(CaseResult(name: name, pass: pass, detail: detail))
            NSLog("FILERELAY[\(pass ? "PASS" : "FAIL")] \(name) — \(detail)")
        }

        // Helpers
        func caseDir(_ n: String) -> URL {
            let d = root.appendingPathComponent(n, isDirectory: true)
            try? fm.createDirectory(at: d, withIntermediateDirectories: true); return d
        }
        func makeRcv(_ dir: URL) -> FileRelayReceiver {
            let r = FileRelayReceiver(session: session, token: token, epoch: epoch,
                                      store: LocalDirectoryStore(dir: dir),
                                      processedURL: dir.appendingPathComponent("processed.json"), pollInterval: 999)
            r.prepareForTest(); return r
        }
        func writePhoto(_ dir: URL, _ g: String, _ s: Int, _ type: String, quality: String? = nil,
                        year: String? = nil, month: String? = nil, replaces: String? = nil, ep: String? = nil,
                        device: String? = nil, fixtureToken: String? = nil, jpeg: Data? = nil) {
            // jpeg first, sidecar last (commit-marker order)
            try? (jpeg ?? Data("jpeg-\(g)-\(s)".utf8)).write(to: dir.appendingPathComponent(RelayObjectFormat.jpegName(group: g, seq: s)))
            let side = RelayObjectFormat.encodeSidecar(token: fixtureToken ?? token, epoch: ep ?? epoch, group: g, seq: s, type: type,
                                                       quality: quality, year: year, month: month, replaces: replaces,
                                                       device: device)
            try? side.write(to: dir.appendingPathComponent(RelayObjectFormat.sidecarName(group: g, seq: s)))
        }
        func has(_ dir: URL, _ name: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(name).path) }
        func photoCount(_ g: String) -> Int { session.photos.filter { $0.groupId == g }.count }
        func qualityOf(_ g: String, _ s: Int) -> String? { session.photos.first { $0.groupId == g && $0.seq == s }?.quality }

        // Settings posts this notification after saving or removing its refresh token. Let the real
        // receiver, Drive store and auth code run, but serve the token exchanges and folders offline.
        do {
            let http = ScratchDrive()
            var credentials: DriveAuth.RelayCredentials?
            func scratchCredentials(_ account: String) -> DriveAuth.RelayCredentials {
                .init(clientID: "scratch-client", clientSecret: "scratch-secret", refreshToken: account)
            }
            func changeAccount(_ account: String?) {
                credentials = account.map(scratchCredentials)
                NotificationCenter.default.post(name: .driveCredentialsChanged, object: nil)
            }
            func waitFor(_ condition: () -> Bool) async -> Bool {
                for _ in 0..<150 {
                    if condition() { return true }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                return condition()
            }
            session.readCloudCredentialsForTest = { credentials }
            session.cloudRelayHTTPForTest = http
            session.modelListeningPortForTest(48627)
            session.start()
            let view = LiveCaptureView(session: session, processor: OCRProcessor(),
                                       liveProc: session.liveProcessor, onProcess: {})
            func decodePairingQR(_ pairingView: LiveCaptureView) -> [String: Any]? {
                guard let payload = pairingView.pairingPayload,
                      let image = LiveCaptureView.qrImage(from: payload)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { return nil }
                let request = VNDetectBarcodesRequest()
                request.symbologies = [.qr]
                try? VNImageRequestHandler(cgImage: image).perform([request])
                guard let decoded = request.results?.first?.payloadStringValue else { return nil }
                return (try? JSONSerialization.jsonObject(with: Data(decoded.utf8))) as? [String: Any]
            }
            let before = decodePairingQR(view)
            func preservesLAN(_ qr: [String: Any]?) -> Bool {
                qr?["port"] as? Int == 48627 && ["host", "port", "token", "name"].allSatisfy {
                    before?[$0] as? AnyHashable == qr?[$0] as? AnyHashable
                }
            }

            changeAccount("alice")
            let signedIn = await waitFor { session.driveWatching && http.polls.contains("alice:folder-alice") }
            let signedInQR = decodePairingQR(view)
            let expectedEpoch = RelayObjectFormat.encodeEpochMarker(token: session.token, epoch: session.sessionId)
            rec("Drive first sign-in starts a watcher and adds Cloud to the existing QR",
                signedIn && before?["relay"] == nil
                && signedInQR?["relay"] as? String == session.token && preservesLAN(signedInQR)
                && http.publishedEpoch(expectedEpoch, for: "alice"))

            let pollCount = http.polls.count
            let gate = http.pauseNextPoll()
            let inFlight = await waitFor { http.polls.count > pollCount }
            let lastCompletedScan = session.relayScanFinished
            changeAccount("bob")
            let hiddenDuringSwitch = await waitFor { !session.driveWatching }
            let switchingQR = decodePairingQR(view)
            try? await Task.sleep(for: .milliseconds(150))
            let waitsForOldScan = http.setups == ["alice"] && http.polls.count == pollCount + 1
            gate.signal()
            let replacementReady = await waitFor { session.driveWatching }
            let withheldOldScan = session.relayScanFinished == lastCompletedScan
            let switched = await waitFor { session.driveWatching && http.polls.contains("bob:folder-bob") }
            let bobQR = decodePairingQR(view)
            rec("Drive account change polls the new account and preserves LAN pairing",
                switched && bobQR?["relay"] as? String == session.token && preservesLAN(bobQR),
                "polls=\(http.polls)")
            rec("Drive account change hides Cloud and waits for the in-flight scan",
                inFlight && hiddenDuringSwitch && switchingQR?["relay"] == nil
                && preservesLAN(switchingQR) && waitsForOldScan && replacementReady && withheldOldScan && switched
                && http.polls.dropFirst(pollCount + 1).allSatisfy { $0 == "bob:folder-bob" })

            changeAccount(nil)
            let signedOut = await waitFor { !session.driveWatching }
            let signedOutQR = decodePairingQR(view)
            let pollsAtSignOut = http.polls
            try? await Task.sleep(for: .milliseconds(1100))
            rec("Drive sign-out removes Cloud from the QR and ends polling",
                signedOut && signedOutQR?["relay"] == nil && preservesLAN(signedOutQR)
                && !session.statusMessage.hasPrefix("Live Capture relay watching ")
                && http.polls == pollsAtSignOut,
                "polls before/after waiting: \(pollsAtSignOut) / \(http.polls)")

            session.stop()
            session.serverDidStop()
            changeAccount("carol")
            let inactive = await waitFor { !session.driveWatching }
            try? await Task.sleep(for: .milliseconds(100))
            rec("Drive sign-in leaves a stopped session stopped",
                inactive && !session.cloudRelayStarted && !session.serverRunning
                && view.pairingPayload == nil && !http.setups.contains("carol"))
            session.readCloudCredentialsForTest = nil
            session.cloudRelayHTTPForTest = nil

            let retrySession = CaptureSession()
            retrySession.readCloudCredentialsForTest = { credentials }
            retrySession.cloudRelayHTTPForTest = http
            retrySession.modelListeningPortForTest(48627)
            credentials = scratchCredentials("unavailable")
            retrySession.start()
            let retryView = LiveCaptureView(session: retrySession, processor: OCRProcessor(),
                                            liveProc: retrySession.liveProcessor, onProcess: {})
            let failed = await waitFor { retrySession.statusMessage.hasPrefix("Relay error:") }
            let failedQR = decodePairingQR(retryView)
            rec("Drive startup failure removes Cloud from the pairing QR",
                failed && !retrySession.cloudRelayStarted && !retrySession.driveWatching
                && failedQR?["port"] as? Int == 48627 && failedQR?["relay"] == nil)

            changeAccount("dana")
            let retried = await waitFor { retrySession.driveWatching && http.polls.contains("dana:folder-dana") }
            rec("Drive sign-in retries failed folder setup", retried
                && decodePairingQR(retryView)?["relay"] as? String == retrySession.token,
                "polls=\(http.polls)")
            retrySession.stop()
            // Opening the retry session can prune the first session's still-empty scratch folder.
            try? fm.createDirectory(at: session.incomingFolder, withIntermediateDirectories: true)
        }

        // ── Case 1: happy path + (group,seq) idempotency ──
        do {
            let d = caseDir("c1"); let r = makeRcv(d)
            writePhoto(d, "c1g0", 0, "document"); writePhoto(d, "c1g0", 1, "document")
            let a = await r.scanOnce()
            var pass = a.ingested.count == 2 && photoCount("c1g0") == 2
                && has(d, RelayObjectFormat.receiptName(group: "c1g0", seq: 0))
                && !has(d, RelayObjectFormat.jpegName(group: "c1g0", seq: 0))   // source deleted
            writePhoto(d, "c1g0", 0, "document")                                // identical re-send
            let b = await r.scanOnce()
            pass = pass && b.skippedUnchanged.contains("c1g0\u{1}0") && b.ingested.isEmpty && photoCount("c1g0") == 2
            rec("happy+idempotency", pass, "ingested=\(a.ingested.count) reSkip=\(b.skippedUnchanged) photos=\(photoCount("c1g0"))")
        }

        // ── Case 2: metadata fingerprint (A1) — a Q3 change re-ingests; identical does not ──
        do {
            let d = caseDir("c2"); let r = makeRcv(d)
            writePhoto(d, "c2g0", 0, "document"); _ = await r.scanOnce()
            writePhoto(d, "c2g0", 0, "document", quality: "Q3")                // fp differs
            let b = await r.scanOnce()
            let pass = b.ingested.contains("c2g0\u{1}0") && qualityOf("c2g0", 0) == "Q3"
            rec("fingerprint-metadata-change(A1)", pass, "reIngested=\(b.ingested) quality=\(qualityOf("c2g0",0) ?? "nil")")
        }

        // ── Case 3: nil ingest → NO receipt, source NOT deleted (never-lose hinge) ──
        do {
            let d = caseDir("c3"); let r = makeRcv(d)
            writePhoto(d, "c3g0", 0, "document")
            session.testForceIngestFailure = true
            let a = await r.scanOnce()
            let leftAfterFail = a.ingestFailedLeftForRetry.contains("c3g0\u{1}0")
                && !has(d, RelayObjectFormat.receiptName(group: "c3g0", seq: 0))
                && has(d, RelayObjectFormat.jpegName(group: "c3g0", seq: 0))
            let b = await r.scanOnce()                                          // now succeeds
            let recovered = b.ingested.contains("c3g0\u{1}0")
                && has(d, RelayObjectFormat.receiptName(group: "c3g0", seq: 0))
                && !has(d, RelayObjectFormat.jpegName(group: "c3g0", seq: 0))
            rec("nil-ingest-receipt-before-delete", leftAfterFail && recovered, "leftAfterFail=\(leftAfterFail) recovered=\(recovered)")
        }

        // ── Case 4: no double-ingest across a Mac restart (ingest-before-delete) ──
        do {
            let d = caseDir("c4")
            let r1 = makeRcv(d); r1.deleteSourceAfterReceipt = false
            writePhoto(d, "c4g0", 0, "document")
            let a = await r1.scanOnce()                                         // ingests, persists, receipt, leaves source
            let r2 = makeRcv(d)                                                 // "restart" — reloads processed.json
            let b = await r2.scanOnce()
            let pass = a.ingested.contains("c4g0\u{1}0") && b.ingested.isEmpty
                && b.skippedUnchanged.contains("c4g0\u{1}0") && !has(d, RelayObjectFormat.jpegName(group: "c4g0", seq: 0))
            rec("no-double-ingest-across-restart", pass, "pass1=\(a.ingested) pass2ingested=\(b.ingested) pass2skip=\(b.skippedUnchanged)")
        }

        // ── Case 5: backstop when processed-set is lost → re-ingest, still exactly one photo ──
        do {
            let d = caseDir("c5")
            let r1 = makeRcv(d); r1.deleteSourceAfterReceipt = false; r1.persistProcessedSet = false
            writePhoto(d, "c5g0", 0, "document"); _ = await r1.scanOnce()       // ingests, does NOT persist set, leaves source
            let r2 = makeRcv(d)                                                 // reload → empty set
            let b = await r2.scanOnce()
            let pass = b.ingested.contains("c5g0\u{1}0") && photoCount("c5g0") == 1   // idempotent (group,seq) replace
            rec("processed-set-lost-backstop", pass, "reIngested=\(b.ingested) photos=\(photoCount("c5g0"))")
        }

        // ── Case 6: reclassify replaces-chain (A3) — no resurrection, full chain tombstoned ──
        do {
            let d = caseDir("c6"); let r = makeRcv(d)
            writePhoto(d, "c6g0", 5, "document"); _ = await r.scanOnce()
            writePhoto(d, "c6g1", 5, "box", replaces: "c6g0"); _ = await r.scanOnce()
            let afterReclass = photoCount("c6g1") == 1 && photoCount("c6g0") == 0
            writePhoto(d, "c6g0", 5, "document")                               // lingering old object re-appears
            _ = await r.scanOnce()                                             // must be dropped (tombstoned), not resurrected
            let noResurrect = photoCount("c6g0") == 0 && photoCount("c6g1") == 1
            writePhoto(d, "c6g2", 5, "folder", replaces: "c6g0,c6g1"); _ = await r.scanOnce()   // full chain
            let seq5Groups = Set(session.photos.filter { $0.seq == 5 }.map { $0.groupId })
            let chainOK = seq5Groups == ["c6g2"]
            rec("reclassify-chain(A3)", afterReclass && noResurrect && chainOK, "afterReclass=\(afterReclass) noResurrect=\(noResurrect) seq5=\(seq5Groups)")
        }

        // ── Case 6e (S-251): a reclassification over one transport retires the old copy on the other ──
        do {
            let d = caseDir("c6e"); let r = makeRcv(d)
            // Replaced over Wi-Fi (the LAN handler's calls), then the old object reaches the relay late.
            let jpeg = Data("jpeg-c6eg1-11".utf8)
            let wifiURL = session.ingest(jpeg: jpeg, groupId: "c6eg1", seq: 11, type: .box,
                                         quality: nil, year: nil, month: nil, deviceName: "X")
            session.noteReclassified(from: ["c6eg0"], to: "c6eg1", seq: 11)
            writePhoto(d, "c6eg0", 11, "document", jpeg: jpeg); let late = await r.scanOnce()
            let dropped = wifiURL != nil && photoCount("c6eg0") == 0 && late.sourcesDeleted == ["c6eg0\u{1}11"]
                && !has(d, RelayObjectFormat.sidecarName(group: "c6eg0", seq: 11))
            // Replaced over the relay: a late Wi-Fi upload of the old copy is stale, a later move is not.
            writePhoto(d, "c6eh0", 12, "document"); _ = await r.scanOnce()
            writePhoto(d, "c6eh1", 12, "box", replaces: "c6eh0"); _ = await r.scanOnce()
            let staleOverWiFi = session.isStaleReclassifiedCopy(groupId: "c6eh0", seq: 12, chain: [])
            let laterMove = session.isStaleReclassifiedCopy(groupId: "c6eh0", seq: 12, chain: ["c6eh1"])
            rec("reclassify-across-transports(S-251)", dropped && staleOverWiFi && !laterMove,
                "dropped=\(dropped) late=\(late.sourcesDeleted) staleOverWiFi=\(staleOverWiFi) laterMove=\(laterMove)")
        }

        // ── S-257: a Wi-Fi move is acknowledged while the old relay object is still waiting to be scanned.
        do {
            let d = caseDir("s257")
            let backup = d.appendingPathComponent("backup", isDirectory: true)
            let before = CaptureSession(backupRootOverride: backup)
            before.beginStageSessionForTest()
            before.cableBridgeEnabled = false
            let server = CaptureServer(session: before)
            server.start()
            defer { server.stop() }
            for _ in 0..<200 {
                if before.listenPort != 0 { break }
                try? await Task.sleep(for: .milliseconds(20))
            }

            let old = "s257-old", new = "s257-new", seq = 257
            writePhoto(d, old, seq, "document", ep: before.sessionId, fixtureToken: before.token)
            let oldJPEG = RelayObjectFormat.jpegName(group: old, seq: seq)
            let jpeg = try Data(contentsOf: d.appendingPathComponent(oldJPEG))
            let url = URL(string: "http://127.0.0.1:\(before.listenPort)/photo")!
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = "POST"
            request.httpBody = jpeg
            request.setValue("Bearer \(before.lanToken)", forHTTPHeaderField: "Authorization")
            request.setValue(new, forHTTPHeaderField: "X-Group")
            request.setValue(String(seq), forHTTPHeaderField: "X-Seq")
            request.setValue("box", forHTTPHeaderField: "X-Type")
            request.setValue(old, forHTTPHeaderField: "X-Replaces")
            before.manifestWriteOverride = { _, _ in false }
            let (_, failedResponse) = try await URLSession.shared.data(for: request)
            before.manifestWriteOverride = nil
            let refused = (failedResponse as? HTTPURLResponse)?.statusCode == 500
            let stillEligible = !before.isStaleReclassifiedCopy(groupId: old, seq: seq, chain: [])
            rec("unsaved-wifi-move-keeps-relay-original-eligible(S-257)", refused && stillEligible,
                "refused=\(refused) stillEligible=\(stillEligible)")

            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            server.stop()

            let after = CaptureSession(backupRootOverride: backup)
            after.beginStageSessionForTest()
            let restored = after.sessionId == before.sessionId && after.photos.map(\.groupId) == [new]
            let receiver = FileRelayReceiver(session: after, token: after.token, epoch: after.sessionId,
                                             store: LocalDirectoryStore(dir: d),
                                             processedURL: after.incomingFolder.appendingPathComponent("relay-processed-cloud.json"),
                                             pollInterval: 999)
            receiver.prepareForTest()
            let late = await receiver.scanOnce()
            let groups = after.photos.map(\.groupId).sorted()
            rec("wifi-reclassification-survives-relaunch(S-257)",
                status == 200 && restored && groups == [new] && late.ingested.isEmpty
                    && late.receiptsWritten.isEmpty && late.sourcesDeleted == ["\(old)\u{1}\(seq)"] && !has(d, oldJPEG),
                "status=\(status ?? 0) restored=\(restored) groups=\(groups) ingested=\(late.ingested)")

            // Leave a second page in the session so it still restores with the replacement unavailable.
            _ = after.ingest(jpeg: jpeg, groupId: "s257-other", seq: seq + 1, type: .document,
                             quality: nil, year: nil, month: nil, deviceName: nil)
            if let replacement = after.photos.first(where: { $0.groupId == new })?.url {
                let movedAside = d.appendingPathComponent("replacement-aside.jpg")
                try fm.moveItem(at: replacement, to: movedAside)
                defer { try? fm.moveItem(at: movedAside, to: replacement) }
                let missing = CaptureSession(backupRootOverride: backup)
                missing.beginStageSessionForTest()
                writePhoto(d, old, seq, "document", ep: missing.sessionId, fixtureToken: missing.token, jpeg: jpeg)
                let missingReceiver = FileRelayReceiver(session: missing, token: missing.token, epoch: missing.sessionId,
                                                        store: LocalDirectoryStore(dir: d),
                                                        processedURL: missing.incomingFolder.appendingPathComponent("relay-processed-cloud.json"),
                                                        pollInterval: 999)
                missingReceiver.prepareForTest()
                let held = await missingReceiver.scanOnce()
                let quarantined = d.appendingPathComponent(".rejected").appendingPathComponent(oldJPEG)
                rec("wifi-move-keeps-relay-bytes-if-replacement-is-missing(S-257)",
                    missing.sessionId == before.sessionId && missing.photos.map(\.groupId) == ["s257-other"]
                        && held.ingested.isEmpty && held.sourcesDeleted.isEmpty
                        && (try? Data(contentsOf: quarantined)) == jpeg && !has(d, oldJPEG),
                    "groups=\(missing.photos.map(\.groupId)) ingested=\(held.ingested) deleted=\(held.sourcesDeleted)")
            } else {
                rec("wifi-move-keeps-relay-bytes-if-replacement-is-missing(S-257)", false, "could not remove the replacement fixture")
            }

            writePhoto(d, new, seq, "box", quality: "Q3", replaces: old,
                       ep: after.sessionId, fixtureToken: after.token, jpeg: jpeg)
            let current = await receiver.scanOnce()
            rec("wifi-move-allows-new-group-relay-retry(S-257)",
                current.receiptsWritten == ["\(new)\u{1}\(seq)"] && after.photos.filter { $0.seq == seq }.map(\.groupId) == [new]
                    && after.photos.first(where: { $0.groupId == new })?.quality == "Q3",
                "receipts=\(current.receiptsWritten) quality=\(after.photos.first?.quality ?? "nil")")
        } catch {
            rec("wifi-reclassification-survives-relaunch(S-257)", false, error.localizedDescription)
        }

        // ── S-276: old group already accepted by relay, then moved over Wi-Fi; replay after relaunch
        //    must still consult supersedingGroup before renewing receipts or deleting the replayed JPEG.
        do {
            let d = caseDir("s276")
            let backup = d.appendingPathComponent("backup", isDirectory: true)
            let before = CaptureSession(backupRootOverride: backup)
            before.beginStageSessionForTest()
            before.cableBridgeEnabled = false
            let beforeReceiver = FileRelayReceiver(session: before, token: before.token, epoch: before.sessionId,
                                                   store: LocalDirectoryStore(dir: d),
                                                   processedURL: before.incomingFolder.appendingPathComponent("relay-processed-cloud.json"),
                                                   pollInterval: 999)
            beforeReceiver.prepareForTest()

            let old = "s276-old", new = "s276-new", seq = 276
            let oldJPEG = RelayObjectFormat.jpegName(group: old, seq: seq)
            let oldReceipt = RelayObjectFormat.receiptName(group: old, seq: seq)
            writePhoto(d, old, seq, "document", ep: before.sessionId, fixtureToken: before.token)
            let jpeg = try Data(contentsOf: d.appendingPathComponent(oldJPEG))
            let accepted = await beforeReceiver.scanOnce()
            try? fm.removeItem(at: d.appendingPathComponent(oldReceipt))

            let server = CaptureServer(session: before)
            server.start()
            defer { server.stop() }
            for _ in 0..<200 {
                if before.listenPort != 0 { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            let url = URL(string: "http://127.0.0.1:\(before.listenPort)/photo")!
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = "POST"
            request.httpBody = jpeg
            request.setValue("Bearer \(before.lanToken)", forHTTPHeaderField: "Authorization")
            request.setValue(new, forHTTPHeaderField: "X-Group")
            request.setValue(String(seq), forHTTPHeaderField: "X-Seq")
            request.setValue("box", forHTTPHeaderField: "X-Type")
            request.setValue(old, forHTTPHeaderField: "X-Replaces")
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            server.stop()

            // Keep the session resumable with another page.
            _ = before.ingest(jpeg: jpeg, groupId: "s276-other", seq: seq + 1, type: .document,
                              quality: nil, year: nil, month: nil, deviceName: nil)

            // 1. Replacement present after relaunch: replaying the already-processed old object drops it without a fresh receipt.
            let after = CaptureSession(backupRootOverride: backup)
            after.beginStageSessionForTest()
            let afterReceiver = FileRelayReceiver(session: after, token: after.token, epoch: after.sessionId,
                                                  store: LocalDirectoryStore(dir: d),
                                                  processedURL: after.incomingFolder.appendingPathComponent("relay-processed-cloud.json"),
                                                  pollInterval: 999)
            afterReceiver.prepareForTest()
            writePhoto(d, old, seq, "document", ep: after.sessionId, fixtureToken: after.token, jpeg: jpeg)
            let present = await afterReceiver.scanOnce()
            rec("processed-old-group-superseded-by-wifi-drops-without-receipt-when-present(S-276)",
                accepted.ingested == ["\(old)\u{1}\(seq)"] && status == 200
                    && after.sessionId == before.sessionId
                    && present.ingested.isEmpty && present.receiptsWritten.isEmpty && !has(d, oldReceipt)
                    && present.sourcesDeleted == ["\(old)\u{1}\(seq)"] && !has(d, oldJPEG),
                "status=\(status ?? 0) receipts=\(present.receiptsWritten) deleted=\(present.sourcesDeleted) hasReceipt=\(has(d, oldReceipt))")

            // 2. Replacement missing after relaunch: must keep recoverable original bytes and write no fresh receipt.
            if let replacement = after.photos.first(where: { $0.groupId == new })?.url {
                let movedAside = d.appendingPathComponent("replacement-aside.jpg")
                try fm.moveItem(at: replacement, to: movedAside)
                defer { try? fm.moveItem(at: movedAside, to: replacement) }
                let missing = CaptureSession(backupRootOverride: backup)
                missing.beginStageSessionForTest()
                let missingReceiver = FileRelayReceiver(session: missing, token: missing.token, epoch: missing.sessionId,
                                                        store: LocalDirectoryStore(dir: d),
                                                        processedURL: missing.incomingFolder.appendingPathComponent("relay-processed-cloud.json"),
                                                        pollInterval: 999)
                missingReceiver.prepareForTest()
                writePhoto(d, old, seq, "document", ep: missing.sessionId, fixtureToken: missing.token, jpeg: jpeg)
                let held = await missingReceiver.scanOnce()
                let quarantined = d.appendingPathComponent(".rejected").appendingPathComponent(oldJPEG)
                rec("processed-old-group-superseded-by-wifi-keeps-bytes-and-no-receipt-when-missing(S-276)",
                    missing.sessionId == before.sessionId && missing.photos.map(\.groupId) == ["s276-other"]
                        && held.ingested.isEmpty && held.receiptsWritten.isEmpty && !has(d, oldReceipt)
                        && held.sourcesDeleted.isEmpty && (try? Data(contentsOf: quarantined)) == jpeg && !has(d, oldJPEG),
                    "receipts=\(held.receiptsWritten) hasReceipt=\(has(d, oldReceipt)) deleted=\(held.sourcesDeleted) quarantined=\(fm.fileExists(atPath: quarantined.path))")
            } else {
                rec("processed-old-group-superseded-by-wifi-keeps-bytes-and-no-receipt-when-missing(S-276)", false, "could not locate replacement fixture")
            }
        } catch {
            rec("processed-old-group-superseded-by-wifi-keeps-bytes-and-no-receipt-when-missing(S-276)", false, error.localizedDescription)
        }

        // ── Case 6b (S-183): a failed tombstone save must not let a retry acknowledge the reclassification ──
        do {
            let d = caseDir("c6b"); let r = makeRcv(d)
            writePhoto(d, "c6bg0", 7, "document"); _ = await r.scanOnce()        // the old identity, already processed
            let old = "c6bg0\u{1}7", delayed = "c6bgx\u{1}7"
            r.testFailPersist = { $0[old]?.tombstoned == true || $0[delayed]?.tombstoned == true }
            writePhoto(d, "c6bg1", 7, "box", replaces: "c6bgx,c6bg0")
            let failed = await r.scanOnce()
            let unacknowledged = failed.receiptsWritten.isEmpty && has(d, RelayObjectFormat.sidecarName(group: "c6bg1", seq: 7))
            r.testFailPersist = nil
            let retry = await makeRcv(d).scanOnce()                          // relaunch, then the phone's retry
            let rcv = makeRcv(d)
            writePhoto(d, "c6bgx", 7, "document"); writePhoto(d, "c6bg0", 7, "document", quality: "Q2")
            _ = await rcv.scanOnce()                                         // delayed and changed old-group objects
            let seq7 = session.photos.filter { $0.seq == 7 }.map(\.groupId).sorted()
            rec("reclassify-tombstone-save-failure(S-183)",
                unacknowledged && retry.receiptsWritten == ["c6bg1\u{1}7"] && seq7 == ["c6bg1"],
                "unacked=\(unacknowledged) retryReceipts=\(retry.receiptsWritten) seq7=\(seq7)")
        }

        // ── Case 6c (S-183): a stop after the save is finished by the retry before it acknowledges ──
        do {
            let d = caseDir("c6c"); let r = makeRcv(d)
            writePhoto(d, "c6cg0", 8, "document"); _ = await r.scanOnce()
            r.testStopAfterProcessedSave = true
            writePhoto(d, "c6cg1", 8, "box", replaces: "c6cg0")
            let stopped = await r.scanOnce()
            let heldBack = stopped.receiptsWritten.isEmpty && photoCount("c6cg0") == 1
            let retry = await makeRcv(d).scanOnce()                          // relaunch, then the phone's retry
            let seq8 = session.photos.filter { $0.seq == 8 }.map(\.groupId)
            rec("reclassify-resumes-retirement-after-stop(S-183)",
                heldBack && retry.receiptsWritten == ["c6cg1\u{1}8"] && seq8 == ["c6cg1"],
                "heldBack=\(heldBack) retryReceipts=\(retry.receiptsWritten) seq8=\(seq8)")
        }

        // ── Case 6d (S-183): an unsaved retirement holds the receipt until the roster is saved ──
        do {
            let d = caseDir("c6d"); let r = makeRcv(d)
            writePhoto(d, "c6dg0", 9, "document"); _ = await r.scanOnce()
            let oldName = session.photos.first { $0.groupId == "c6dg0" }?.url.lastPathComponent ?? "?"
            session.manifestWriteOverride = { data, _ in String(decoding: data, as: UTF8.self).contains(oldName) }
            writePhoto(d, "c6dg1", 9, "box", replaces: "c6dg0")
            let failed = await r.scanOnce()
            session.manifestWriteOverride = nil
            let held = failed.receiptsWritten.isEmpty && session.photoRosterNeedsSave
            let retry = await r.scanOnce()
            rec("reclassify-holds-receipt-until-roster-saved(S-183)",
                held && retry.receiptsWritten == ["c6dg1\u{1}9"] && !session.photoRosterNeedsSave
                    && session.photos.filter { $0.seq == 9 }.map(\.groupId) == ["c6dg1"],
                "held=\(held) retryReceipts=\(retry.receiptsWritten)")
        }

        // ── Case 7: segment-complete deferral until all seqs processed (A5/D6) ──
        do {
            let d = caseDir("c7"); let r = makeRcv(d)
            writePhoto(d, "c7g2", 0, "document")
            try? RelayObjectFormat.encodeSegment(token: token, epoch: epoch, group: "c7g2", quality: nil,
                                                 year: "1968", month: "3", seqs: "0,1")
                .write(to: d.appendingPathComponent(RelayObjectFormat.segmentName(group: "c7g2")))
            let a = await r.scanOnce()                                          // seq 1 missing → defer
            let deferred = a.segmentsDeferred.contains("c7g2") && !session.completedDocGroups.contains("c7g2")
            writePhoto(d, "c7g2", 1, "document")
            let b = await r.scanOnce()                                          // now complete → apply
            let applied = b.segmentsApplied.contains("c7g2") && session.completedDocGroups.contains("c7g2")
                && !has(d, RelayObjectFormat.segmentName(group: "c7g2"))
            rec("segment-deferral(A5/D6)", deferred && applied, "deferred=\(deferred) applied=\(applied)")
        }

        // The marker comes from the iOS queue after the operator deletes an undelivered page.
        if let path = env["FILERELAY_S190_FIXTURES"] {
            let group = "g1"
            let dir = caseDir("s190-delete")
            let scratch = CaptureSession(backupRootOverride: dir.appendingPathComponent("backup"))
            scratch.beginStageSessionForTest()
            let store = LocalDirectoryStore(dir: dir)
            let marker = RelayObjectFormat.segmentName(group: group)
            let receiver = FileRelayReceiver(
                session: scratch, token: "S190", epoch: epoch, store: store,
                processedURL: dir.appendingPathComponent("processed.json")
            )
            receiver.prepareForTest()
            let sender = UUID()
            let statusName = RelayObjectFormat.phoneStatusName(sender: sender)
            store.writeAtomic(statusName, RelayObjectFormat.encodePhoneStatus(
                token: "S190", epoch: epoch, status: .init(sender: sender, revision: 1, pending: 1)
            ))
            writePhoto(dir, group, 1, "document", fixtureToken: "S190")
            _ = await receiver.scanOnce()   // first page arrives without tags before End segment
            let held = scratch.relayPhonePendingCount == 1 && scratch.pendingTagGroup == nil
            let fixture = URL(fileURLWithPath: path).appendingPathComponent("delete").appendingPathComponent(marker)
            try? fm.copyItem(at: fixture, to: dir.appendingPathComponent(marker))
            store.writeAtomic(statusName, RelayObjectFormat.encodePhoneStatus(
                token: "S190", epoch: epoch, status: .init(sender: sender, revision: 2, pending: 0)
            ))
            let first = await receiver.scanOnce()
            let retry = await receiver.scanOnce()
            let page = scratch.photos.first
            let applied = first.segmentsApplied == [group] && scratch.pendingTagGroup?.id == group
                && scratch.photos.count == 1 && page?.quality == "Q2" && page?.year == 1968 && page?.month == 3
                && !has(dir, marker)
            let drained = scratch.relayPhonePendingCount == 0
            rec("S-190 delete: retained page gets its segment tags", held && drained && applied,
                "held=\(held) drained=\(drained), deferred: \(first.segmentsDeferred), retry: \(retry.segmentsDeferred)")
        }

        // S-226: the marker comes from the iOS queue restored after an unconfirmed page's photo went missing.
        if let path = env["FILERELAY_S190_FIXTURES"] {
            let group = "g1"
            let dir = caseDir("s226-missing")
            let scratch = CaptureSession(backupRootOverride: dir.appendingPathComponent("backup"))
            scratch.beginStageSessionForTest()
            let store = LocalDirectoryStore(dir: dir)
            let marker = RelayObjectFormat.segmentName(group: group)
            let receiver = FileRelayReceiver(
                session: scratch, token: "S190", epoch: epoch, store: store,
                processedURL: dir.appendingPathComponent("processed.json")
            )
            receiver.prepareForTest()
            writePhoto(dir, group, 1, "document", fixtureToken: "S190")
            _ = await receiver.scanOnce()   // the surviving page arrives before End segment
            let fixture = URL(fileURLWithPath: path).appendingPathComponent("s226-missing").appendingPathComponent(marker)
            let copied = (try? fm.copyItem(at: fixture, to: dir.appendingPathComponent(marker))) != nil
            let first = await receiver.scanOnce()
            let retry = await receiver.scanOnce()
            let page = scratch.photos.first
            let applied = first.segmentsApplied == [group] && scratch.pendingTagGroup?.id == group
                && scratch.photos.count == 1 && page?.quality == "Q2" && page?.year == 1968 && page?.month == 3
                && !has(dir, marker)
            rec("S-226 missing at relaunch: surviving page gets its segment tags", copied && applied,
                "copied=\(copied), deferred: \(first.segmentsDeferred), retry: \(retry.segmentsDeferred)")
        }

        // S-227: a phone with no photos left reports 1 while it retries an End-segment signal.
        do {
            let scratch = CaptureSession(backupRootOverride: caseDir("s227-wait").appendingPathComponent("backup"))
            scratch.updatePhonePending(1)
            let one = CaptureSession.phoneSendWaitMessage(scratch.phonePendingCount)
            scratch.updatePhonePending(3)
            let three = CaptureSession.phoneSendWaitMessage(scratch.phonePendingCount)
            let segmentNamed = one.contains("segment") && !one.contains("1 more photo")
            rec("S-227 wait text names a pending segment signal", segmentNamed && three.contains("3 more photos"),
                "one=\(one) three=\(three)")
        }

        // ── Case 8: traversal + epoch guards (A2 publish, A10 filename==body, wrong-epoch ignored) ──
        do {
            let d = caseDir("c8"); let r = makeRcv(d)
            let epochPublished = has(d, RelayObjectFormat.epochMarkerName)      // A2
            // A10: filename c8ok__0 but body group c8bad (paired jpg matches the BODY group so it's "ready")
            try? Data("j".utf8).write(to: d.appendingPathComponent("c8bad__0.jpg"))
            try? RelayObjectFormat.encodeSidecar(token: token, epoch: epoch, group: "c8bad", seq: 0, type: "document",
                                                 quality: nil, year: nil, month: nil, replaces: nil)
                .write(to: d.appendingPathComponent("c8ok__0.json"))
            // A10: a non-canonical seq in the name (`c8z__007`, body seq 7) is not the body's name either
            try? Data("j".utf8).write(to: d.appendingPathComponent("c8z__7.jpg"))
            try? RelayObjectFormat.encodeSidecar(token: token, epoch: epoch, group: "c8z", seq: 7, type: "document",
                                                 quality: nil, year: nil, month: nil, replaces: nil)
                .write(to: d.appendingPathComponent("c8z__007.json"))
            // A10: a stray copy beside the real sidecar is quarantined alone (or left, once the real one drained)
            writePhoto(d, "c8y", 3, "document")
            try? Data(contentsOf: d.appendingPathComponent("c8y__3.json")).write(to: d.appendingPathComponent("c8y__3 copy.json"))
            // wrong-epoch object → ignored (never ingested, never destroyed)
            writePhoto(d, "c8ep", 0, "document", ep: "OLD-EPOCH")
            let a = await r.scanOnce()
            let a10 = a.rejectedUnsafe.contains("c8ok__0.json") && photoCount("c8bad") == 0
                && a.rejectedUnsafe.contains("c8z__007.json") && photoCount("c8z") == 0
                && photoCount("c8y") == 1   // whichever is listed first, the copy never takes the jpeg with it
                && !FileManager.default.fileExists(atPath: d.appendingPathComponent(".rejected/c8y__3.jpg").path)
            let wrongEpochIgnored = !a.ingested.contains("c8ep\u{1}0") && photoCount("c8ep") == 0
                && has(d, RelayObjectFormat.jpegName(group: "c8ep", seq: 0))   // left in place
            rec("traversal+epoch-guards(A2/A10)", epochPublished && a10 && wrongEpochIgnored,
                "epochPublished=\(epochPublished) a10rejected=\(a10) wrongEpochIgnored=\(wrongEpochIgnored)")
        }

        // ── Case 9: segment control remains sender-owned until the manifest commit succeeds ──
        do {
            let d = caseDir("c9"); let r = makeRcv(d)
            writePhoto(d, "c9g0", 0, "document"); _ = await r.scanOnce()
            let marker = RelayObjectFormat.segmentName(group: "c9g0")
            try? RelayObjectFormat.encodeSegment(token: token, epoch: epoch, group: "c9g0", quality: "Q1",
                                                 year: "1972", month: "6", seqs: "0")
                .write(to: d.appendingPathComponent(marker))
            session.manifestWriteOverride = { _, _ in false }
            let a = await r.scanOnce()
            let retained = a.segmentsDeferred.contains("c9g0") && has(d, marker)
                && !session.completedDocGroups.contains("c9g0")
            session.manifestWriteOverride = nil
            let b = await r.scanOnce()
            let recovered = b.segmentsApplied.contains("c9g0") && !has(d, marker)
                && session.completedDocGroups.contains("c9g0")
            rec("segment-control-retained-until-manifest-durable(B10)", retained && recovered,
                "retained=\(retained) recovered=\(recovered)")
        }

        // ── Case 10: session control has the same no-ack-before-durable contract ──
        do {
            let d = caseDir("c10"); let r = makeRcv(d)
            writePhoto(d, "c10g0", 0, "document"); _ = await r.scanOnce()
            let marker = RelayObjectFormat.sessionCompleteName
            try? RelayObjectFormat.encodeSessionComplete(token: token, epoch: epoch)
                .write(to: d.appendingPathComponent(marker))
            session.manifestWriteOverride = { _, _ in false }
            let a = await r.scanOnce()
            let retained = !a.sessionCompleted && has(d, marker)
                && !session.completedDocGroups.contains("c10g0")
            session.manifestWriteOverride = nil
            let b = await r.scanOnce()
            let recovered = b.sessionCompleted && !has(d, marker)
                && session.completedDocGroups.contains("c10g0")
            rec("session-control-retained-until-manifest-durable(B10)", retained && recovered,
                "retained=\(retained) recovered=\(recovered)")
        }

        do {
            let d = caseDir("phone-status"); let r = makeRcv(d)
            let firstPhone = UUID(), secondPhone = UUID()
            let cloud = PhoneQueueStatus(sender: firstPhone, revision: 2, pending: 1)
            let path = d.appendingPathComponent(RelayObjectFormat.phoneStatusName(sender: firstPhone))
            try? RelayObjectFormat.encodePhoneStatus(token: token, epoch: epoch, status: cloud).write(to: path)
            _ = await r.scanOnce()
            let cloudHeld = session.relayPhonePendingCount == 1
            let otherPhone = PhoneQueueStatus(sender: secondPhone, revision: 10, pending: 0)
            session.updatePhonePending(0, status: otherPhone)
            let older = PhoneQueueStatus(sender: firstPhone, revision: 1, pending: 0)
            session.updatePhonePending(0, status: older)
            let staleKeptHold = session.relayPhonePendingCount == 1
            let directPending = PhoneQueueStatus(sender: firstPhone, revision: 3, pending: 1)
            session.updatePhonePending(1, status: directPending)
            let switchKeptHold = session.relayPhonePendingCount == 1
            let directDrained = PhoneQueueStatus(sender: firstPhone, revision: 4, pending: 0)
            session.updatePhonePending(0, status: directDrained)
            _ = await r.scanOnce()
            let drained = !session.phonePendingActive
            let newDirectPending = PhoneQueueStatus(sender: firstPhone, revision: 5, pending: 1)
            session.updatePhonePending(1, status: newDirectPending)
            _ = await r.scanOnce()
            let noRelatch = session.phonePendingActive && session.relayPhonePendingCount == 0
            let reopened = CaptureSession()
            let loadedRelayState = reopened.sessionId == session.sessionId
                && !reopened.photos.isEmpty
            let reopenedRelay = FileRelayReceiver(session: reopened, token: token, epoch: epoch,
                                                   store: LocalDirectoryStore(dir: d),
                                                   processedURL: d.appendingPathComponent("processed.json"))
            _ = await reopenedRelay.scanOnce()
            let stayDrained = loadedRelayState && !reopened.phonePendingActive
            let priorScan = reopened.relayScanFinished
            let unavailable = LocalDirectoryStore(dir: d.appendingPathComponent("missing", isDirectory: true))
            let unavailableRelay = FileRelayReceiver(session: reopened, token: token, epoch: epoch,
                                                       store: unavailable, processedURL: d.appendingPathComponent("other.json"))
            let provider = LLMProvider.appleVision
            let config = SessionProcessingConfig(
                provider: provider, model: provider.models[0], thinkingLevel: .low, apiKey: "",
                taggingMode: .automatic, rotationMode: .off, mergeDocuments: false,
                outputDirectory: outDir, customOCRPrompt: "", imageScale: 1, tagVocabulary: [],
                gateway: nil, outputImageFile: false, pdfImageMB: 2, exportedImageMB: 3, textColumns: 1)
            reopened._recoveryTestBeginLive(config: config, stagingDir: caseDir("finish-drained"))
            reopened.modelWiredReceiverWithDriveStartingForUITest()
            let directGroup = "finish-direct"
            let directPhoto = reopened.ingest(jpeg: Data("direct photo".utf8), groupId: directGroup,
                                              seq: 0, type: .document, quality: nil, year: nil, month: nil,
                                              deviceName: "Direct phone")
            reopened.updatePhonePending(0, status: PhoneQueueStatus(sender: firstPhone, revision: 6, pending: 0))
            let processor = reopened.liveProcessor
            processor.requestFinish()
            let heldBeforeResult = processor.finishWaitingForRelayScan
                && !reopened.completedDocGroups.contains(directGroup)
            _ = await unavailableRelay.scanOnce()
            let failedScanSkipped = reopened.relayScanStarted > priorScan && reopened.relayScanFinished == priorScan
            rec("finish-restored-drained-when-drive-is-unavailable",
                directPhoto != nil && stayDrained && heldBeforeResult && failedScanSkipped
                    && !processor.finishWaitingForRelayScan && reopened.completedDocGroups.contains(directGroup),
                "restored=\(stayDrained) waitingBeforeFailure=\(heldBeforeResult) waitingAfterFailure=\(processor.finishWaitingForRelayScan) groupCompleted=\(reopened.completedDocGroups.contains(directGroup))")
            processor.cancelPendingFinish()
            rec("relay-status-holds-across-transport-switch(S-038)",
                cloudHeld && staleKeptHold && switchKeptHold && drained && noRelatch && stayDrained && failedScanSkipped,
                "cloudHeld=\(cloudHeld) staleIgnored=\(staleKeptHold) switchHeld=\(switchKeptHold) drained=\(drained) noRelatch=\(noRelatch) loadedRelayState=\(loadedRelayState) stayDrained=\(stayDrained) failedScanSkipped=\(failedScanSkipped)")

            // The previous failed scan cannot stand in for the new check. The relay may have recovered
            // and already have a late page available at the next tap, even before a new status arrives.
            let resumedGroup = "finish-relay-recovered"
            let earlierPage = reopened.ingest(jpeg: Data("first page".utf8), groupId: resumedGroup,
                                              seq: 0, type: .document, quality: nil, year: nil, month: nil,
                                              deviceName: "Direct phone")
            writePhoto(d, resumedGroup, 1, "document")
            processor.requestFinish()
            let waitedForNewScan = processor.finishWaitingForRelayScan
                && !reopened.completedDocGroups.contains(resumedGroup)
            let resumedScan = await reopenedRelay.scanOnce()
            let completedAfterArrival = resumedScan.ingested.count == 1
                && reopened.photos.filter { $0.groupId == resumedGroup }.count == 2
                && reopened.completedDocGroups.contains(resumedGroup) && !processor.finishWaitingForRelayScan
            rec("finish-scans-for-new-relay-photos-after-a-previous-outage",
                earlierPage != nil && waitedForNewScan && completedAfterArrival,
                "waitedForNewScan=\(waitedForNewScan) completedAfterArrival=\(completedAfterArrival)")
            processor.cancelPendingFinish()

            // A second phone's outstanding relay upload survives the same restart and failed scan.
            // The still-open document must include its arriving second page when Finish completes it.
            let relayGroup = "finish-relay"
            let firstPage = reopened.ingest(jpeg: Data("first page".utf8), groupId: relayGroup,
                                            seq: 0, type: .document, quality: nil, year: nil, month: nil,
                                            deviceName: "Relay phone")
            let pending = PhoneQueueStatus(sender: secondPhone, revision: 11, pending: 1)
            reopened.updateRelayPhonePending(pending)
            let pendingSession = CaptureSession()
            pendingSession._recoveryTestBeginLive(config: config, stagingDir: caseDir("finish-pending"))
            pendingSession.modelWiredReceiverWithDriveStartingForUITest()
            pendingSession.updatePhonePending(0, status: PhoneQueueStatus(sender: firstPhone, revision: 7, pending: 0))
            let pendingProcessor = pendingSession.liveProcessor
            pendingProcessor.requestFinish()
            let failedReceiver = FileRelayReceiver(session: pendingSession, token: token, epoch: epoch,
                                                   store: unavailable, processedURL: d.appendingPathComponent("missing.json"))
            _ = await failedReceiver.scanOnce()
            let heldWithPending = pendingSession.relayPhonePendingCount == 1
                && pendingProcessor.finishWaitingForRelayScan && !pendingSession.completedDocGroups.contains(relayGroup)

            let arriving = caseDir("finish-arriving")
            let receiver = FileRelayReceiver(session: pendingSession, token: token, epoch: epoch,
                                             store: LocalDirectoryStore(dir: arriving),
                                             processedURL: arriving.appendingPathComponent("processed.json"))
            writePhoto(arriving, relayGroup, 1, "document")
            let arrived = await receiver.scanOnce()
            let heldAfterPhoto = arrived.ingested.count == 1
                && pendingSession.photos.filter { $0.groupId == relayGroup }.count == 2
                && !pendingSession.completedDocGroups.contains(relayGroup)
            let zero = PhoneQueueStatus(sender: secondPhone, revision: 12, pending: 0)
            try? RelayObjectFormat.encodePhoneStatus(token: token, epoch: epoch, status: zero)
                .write(to: arriving.appendingPathComponent(RelayObjectFormat.phoneStatusName(sender: secondPhone)))
            _ = await receiver.scanOnce()
            let released = pendingSession.relayPhonePendingCount == 0 && !pendingProcessor.finishWaitingForRelayScan
                && pendingSession.completedDocGroups.contains(relayGroup)
            rec("finish-restored-pending-holds-until-new-relay-page-and-zero",
                firstPage != nil && heldWithPending && heldAfterPhoto && released,
                "heldAfterFailure=\(heldWithPending) heldAfterPhoto=\(heldAfterPhoto) releasedAfterZero=\(released)")
            pendingProcessor.cancelPendingFinish()

            // S-113: phone B's saved zero predates a new upload. Only phone A returns on a direct connection.
            let s113Group = "finish-other-phone"
            pendingSession._recoveryTestForceStageForLater()
            let savedPage = pendingSession.ingest(jpeg: Data("phone B first page".utf8), groupId: s113Group,
                                                 seq: 0, type: .document, quality: nil, year: nil, month: nil,
                                                 deviceName: "Phone B")
            let restored = CaptureSession()
            let restoredDrained = restored.sessionId == pendingSession.sessionId
                && restored.photos.contains { $0.groupId == s113Group && $0.seq == 0 }
                && !restored.phonePendingActive
            restored._recoveryTestBeginLive(config: config, stagingDir: caseDir("finish-s113-staging"))
            restored.modelWiredReceiverWithDriveStartingForUITest()
            restored.updatePhonePending(0, status: PhoneQueueStatus(sender: firstPhone, revision: 8, pending: 0))

            let hidden = caseDir("finish-s113-objects")
            writePhoto(hidden, s113Group, 1, "document", device: "Phone B")
            let sidecar = RelayObjectFormat.sidecarName(group: s113Group, seq: 1)
            let drive = root.appendingPathComponent("finish-s113-drive", isDirectory: true)
            let driveReceiver = FileRelayReceiver(session: restored, token: token, epoch: epoch,
                                                  store: LocalDirectoryStore(dir: drive),
                                                  processedURL: drive.appendingPathComponent("processed.json"))
            let finish = restored.liveProcessor
            finish.requestFinish()
            let heldBeforeListing = finish.pendingFinish && finish.finishWaitingForRelayScan
                && finish.finishRelayScanMessage == "Waiting for Drive to check for more photos."
            let failedScan = await driveReceiver.scanOnce()  // the inaccessible directory throws on listing
            let sidecarWaiting = has(hidden, sidecar) && failedScan.ingested.isEmpty
                && restored.relayScanStarted > restored.relayScanFinished
            let heldAfterFailure = finish.pendingFinish && finish.finishWaitingForRelayScan
            let failedMessage = finish.finishRelayScanMessage
            let prematurelyCompleted = restored.completedDocGroups.contains(s113Group)
            rec("finish-restored-drained-other-phone-waits-after-drive-failure(S-113)",
                savedPage != nil && restoredDrained && heldBeforeListing && sidecarWaiting
                    && heldAfterFailure && failedMessage == "Drive couldn’t check for more photos."
                    && !prematurelyCompleted,
                "restoredDrained=\(restoredDrained) heldBeforeListing=\(heldBeforeListing) sidecarWaiting=\(sidecarWaiting) "
                    + "heldAfterFailure=\(heldAfterFailure) groupCompleted=\(prematurelyCompleted) "
                    + "message=\(failedMessage ?? "(none)")")

            restored.updatePhonePending(0)
            let heldAfterAnonymousReport = finish.pendingFinish && finish.finishWaitingForRelayScan
            restored.updatePhonePending(0, status: PhoneQueueStatus(sender: secondPhone, revision: 11, pending: 0))
            let heldAfterStaleReport = finish.pendingFinish && finish.finishWaitingForRelayScan
            rec("finish-stays-held-after-anonymous-and-stale-direct-reports(S-113)",
                heldAfterAnonymousReport && heldAfterStaleReport && !restored.completedDocGroups.contains(s113Group),
                "heldAfterAnonymousReport=\(heldAfterAnonymousReport) heldAfterStaleReport=\(heldAfterStaleReport)")

            restored.updatePhonePending(1, status: PhoneQueueStatus(sender: secondPhone, revision: 13, pending: 1))
            let heldAfterPositive = finish.pendingFinish && finish.finishWaitingForRelayScan
            restored.updatePhonePending(0, status: zero)  // out-of-order direct zero at B’s saved revision
            let heldAfterOlderZero = finish.pendingFinish && finish.finishWaitingForRelayScan
            rec("finish-stays-held-while-returning-phone-still-has-pages(S-113)",
                heldAfterPositive && heldAfterOlderZero && !restored.completedDocGroups.contains(s113Group),
                "heldAfterPositive=\(heldAfterPositive) heldAfterOlderZero=\(heldAfterOlderZero)")

            // Make the same store listable and let the already-armed Finish handle the late page.
            let recoveredZero = PhoneQueueStatus(sender: secondPhone, revision: 14, pending: 0)
            try? RelayObjectFormat.encodePhoneStatus(token: token, epoch: epoch, status: recoveredZero)
                .write(to: hidden.appendingPathComponent(RelayObjectFormat.phoneStatusName(sender: secondPhone)))
            try? fm.moveItem(at: hidden, to: drive)
            let recovered = await driveReceiver.scanOnce()
            let completedWithBothPages = recovered.ingested.count == 1
                && restored.photos.filter { $0.groupId == s113Group }.map(\.seq) == [0, 1]
                && restored.completedDocGroups.contains(s113Group) && !finish.finishWaitingForRelayScan
            rec("finish-includes-other-phone-page-after-drive-recovers(S-113)", completedWithBothPages,
                "completedWithBothPages=\(completedWithBothPages)")
            finish.cancelPendingFinish()
        }

        // ── Case 11: the relay boundary admits only Q1...Q3; Q0 is Mac-internal and P is not an alias. ──
        do {
            let d = caseDir("c11"); let r = makeRcv(d)
            writePhoto(d, "c11q0", 0, "document", quality: "Q0")
            writePhoto(d, "c11p", 0, "document", quality: "P10")
            let badQ0 = RelayObjectFormat.sidecarName(group: "c11q0", seq: 0)
            let badP = RelayObjectFormat.sidecarName(group: "c11p", seq: 0)
            let photos = await r.scanOnce()
            let photosRejected = Set(photos.rejectedUnsafe).isSuperset(of: [badQ0, badP])
                && !has(d, badQ0) && !has(d, badP)

            writePhoto(d, "c11seg", 0, "document", quality: "Q1")
            _ = await r.scanOnce()
            let q0Segment = RelayObjectFormat.segmentName(group: "c11seg")
            try? RelayObjectFormat.encodeSegment(token: token, epoch: epoch, group: "c11seg", quality: "Q0",
                                                  year: nil, month: nil, seqs: "0")
                .write(to: d.appendingPathComponent(q0Segment))
            let q0 = await r.scanOnce()

            let pSegment = RelayObjectFormat.segmentName(group: "c11pseg")
            try? RelayObjectFormat.encodeSegment(token: token, epoch: epoch, group: "c11pseg", quality: "P10",
                                                  year: nil, month: nil, seqs: nil)
                .write(to: d.appendingPathComponent(pSegment))
            let p = await r.scanOnce()
            let controlsRejected = Set(q0.rejectedUnsafe + p.rejectedUnsafe).isSuperset(of: [q0Segment, pSegment])
                && !has(d, q0Segment) && !has(d, pSegment)
                && !session.completedDocGroups.contains("c11seg")
            rec("quality-ingress-rejects-Q0-and-P-aliases(W19.q7)", photosRejected && controlsRejected,
                "photos=\(photos.rejectedUnsafe) controls=\(q0.rejectedUnsafe + p.rejectedUnsafe)")
        }

        // ── Case 12 (W3.net-r1): the shared group predicate rejects the empty ID at the relay boundary. ──
        do {
            let d = caseDir("c12"); let r = makeRcv(d)
            writePhoto(d, "", 0, "document")
            let sidecar = RelayObjectFormat.sidecarName(group: "", seq: 0)
            let jpeg = RelayObjectFormat.jpegName(group: "", seq: 0)
            let report = await r.scanOnce()
            let rejectedDir = d.appendingPathComponent(".rejected", isDirectory: true)
            let rejected = ((try? fm.contentsOfDirectory(atPath: rejectedDir.path)) ?? [])
            let pass = !CaptureValidation.isSafeGroupId("")
                && report.rejectedUnsafe.contains(sidecar) && report.ingested.isEmpty && photoCount("") == 0
                && !has(d, sidecar) && !has(d, jpeg)
                && rejected.contains(sidecar) && rejected.contains(jpeg)
            rec("empty-group-rejected-and-quarantined(W3.net-r1)", pass,
                "rejected=\(report.rejectedUnsafe) emptyGroupPhotos=\(photoCount(""))")
        }

        session.clear()   // tidy the test session folder

        let allPass = results.allSatisfy { $0.pass }
        if let data = try? JSONEncoder().encode(Results(allPass: allPass, cases: results)) {
            try? data.write(to: outDir.appendingPathComponent("results.json"), options: .atomic)
        }
        try? "\(allPass ? "PASS" : "FAIL") \(results.filter { $0.pass }.count)/\(results.count)\n"
            .write(toFile: donePath, atomically: true, encoding: .utf8)
        NSLog("FILERELAY: DONE allPass=\(allPass) \(results.filter { $0.pass }.count)/\(results.count)")
    }
}


extension FileRelayTestDriver {
    /// The capture fault harness uses the real receiver with an isolated backup tree and no SwiftUI or OCR.
    @MainActor
    enum CaptureChaosRelay {
        private struct ScratchDriveHTTP: HTTPExecuting {
            let port: UInt16

            func execute(method: String, url: String, headers: [String: String], body: Data?) throws
                -> (status: Int, data: Data, headers: [String: String]) {
                guard let original = URLComponents(string: url) else { throw URLError(.badURL) }
                if original.host == "oauth2.googleapis.com" {
                    return (200, Data(#"{"access_token":"scratch-drive","expires_in":3600}"#.utf8), [:])
                }
                guard original.host == "www.googleapis.com" else { throw URLError(.badURL) }
                var scratch = original
                scratch.scheme = "http"
                scratch.host = "127.0.0.1"
                scratch.port = Int(port)
                return try URLSessionHTTP().execute(method: method, url: scratch.string ?? "",
                                                   headers: headers, body: body)
            }
        }

        static func run(in path: String) async {
            let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            let temp = URL(fileURLWithPath: "/tmp", isDirectory: true).resolvingSymlinksInPath()
            let backup = root.appendingPathComponent("backup", isDirectory: true)
            let env = ProcessInfo.processInfo.environment
            let ready = URL(fileURLWithPath: env["LIVECAPTURE_READYFILE"] ?? "/invalid")
            guard root.deletingLastPathComponent().path == temp.path,
                  root.lastPathComponent.hasPrefix("ap-capture-chaos-"),
                  backup.resolvingSymlinksInPath().path == backup.path,
                  env["LIVECAPTURE_AUTOSTART"] == "1",
                  env["LIVECAPTURE_AUTOFINALIZE"] == nil,
                  env["LIVECAPTURE_AUTOSKIPTAGS"] == nil,
                  env["LIVECAPTURE_TRANSPORT"] == "lan",
                  ready.lastPathComponent == "ready.txt",
                  ready.deletingLastPathComponent().resolvingSymlinksInPath().path == root.path,
                  env["ANDROID_SERIAL"] == "capture-chaos-no-device",
                  let token = env["CAPTURE_CHAOS_TOKEN"], token.count == CaptureSession.lanTokenLength else {
                FileHandle.standardError.write(Data("capture chaos relay requires a dedicated scratch run\n".utf8))
                exit(2)
            }

            let defaults = UserDefaults.standard
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain([
                "LiveCaptureToken": "CHA234",
                "LiveCaptureLANToken": token,
                DefaultsKeys.liveProcessingMode: CaptureSession.LiveProcessingMode.stageForLater.rawValue
            ], forName: UserDefaults.argumentDomain)

            let trash = RecoveryTestFileManager(fakeTrash: root.appendingPathComponent("trash"))
            trash.failTrash = true
            let session = CaptureSession(trashFileManager: trash, backupRootOverride: backup)
            session.cableBridgeEnabled = env["ARCHIVE_USBMUX_SOCKET"].map {
                URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == root.appendingPathComponent("usbmuxd").path
            } ?? false
            session.manifestWriteOverride = { bytes, destination in
                guard !FileManager.default.fileExists(atPath: root.appendingPathComponent("deny-manifest").path) else {
                    return false
                }
                do {
                    try bytes.write(to: destination, options: .atomic)
                    return true
                } catch {
                    return false
                }
            }
            session.start()
            let refuseTrash = root.appendingPathComponent("refuse-trash")
            let trashReport = root.appendingPathComponent("trash-report")
            let cloudStart = root.appendingPathComponent("start-cloud")
            while !Task.isCancelled {
                if FileManager.default.fileExists(atPath: refuseTrash.path), let photo = session.photos.first {
                    let before = trash.trashed.count
                    session.removePhoto(photo)
                    let attempted = trash.trashed.count == before + 1
                    let kept = session.photos.contains(where: { $0.groupId == photo.groupId && $0.seq == photo.seq })
                    let result = "\(attempted && kept ? "kept" : "unexpected"): \(session.statusMessage)"
                    try? FileManager.default.removeItem(at: refuseTrash)
                    try? Data(result.utf8).write(to: trashReport, options: .atomic)
                }
                if let contents = try? String(contentsOf: cloudStart, encoding: .utf8),
                   let port = UInt16(contents), port > 1024 {
                    try? FileManager.default.removeItem(at: cloudStart)
                    session.startCloudRelayForCaptureChaos(http: ScratchDriveHTTP(port: port))
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            session.stop()
        }
    }
}
#endif
