import Foundation

// These iOS services are outside this host test. The actual ViewModel, disk queue, and retry
// loop run here against a local SegmentTransport that holds acknowledgements.
struct UIDevice {
    static let current = Self()
    let name = "Scratch iPhone"
}
struct UIApplication {
    enum TaskID { case invalid }
    static let shared = Self()
    func beginBackgroundTask(withName: String) -> TaskID { .invalid }
    func endBackgroundTask(_ task: TaskID) {}
}
struct DriveAuth {
    static let isConfigured = false
    let isSignedIn = false
    func signIn(loginHint: String?) async -> (success: Bool, error: String?) { fatalError("Unexpected Drive sign-in") }
    func accessTokenBlocking() throws -> String { fatalError("Unexpected Drive access") }
}
struct USBRelay {
    struct Status {
        let rejectedAnswers = 0
        let tunnelListening = false
    }
    let relayPort: UInt16? = nil
    static let shared = Self()
    let status = Status()
    func onStatus(_ handler: @escaping (Status) -> Void) {}
    func setToken(_ token: String?) {}
    func start() {}
    func restart() {}
}

@MainActor
private final class StalledReceiver: SegmentTransport {
    let expectedJPEG: Data
    var retained: [Int: (Data, CheckedContinuation<Void, Never>)] = [:]
    var stalled = true
    var attempts: [Int: Int] = [:]
    var acknowledged = Set<Int>()
    var heartbeats: [Int] = []

    init(expectedJPEG: Data) { self.expectedJPEG = expectedJPEG }

    func postPhoto(jpeg: Data, group: String, seq: Int, type: String, quality: String?,
                   year: Int?, month: Int?, device: String, replaces: String?) async -> Bool {
        precondition(jpeg == expectedJPEG)
        attempts[seq, default: 0] += 1
        if stalled {
            await withCheckedContinuation { continuation in
                precondition(retained[seq] == nil, "Two sends of the same page")
                retained[seq] = (jpeg, continuation)
            }
        }
        if seq == 1, attempts[seq, default: 0] <= 3 { return false }
        acknowledged.insert(seq)
        return true
    }

    func resume() {
        stalled = false
        for (_, continuation) in retained.values { continuation.resume() }
        retained.removeAll()
    }

    func reportStatus(_ status: PhoneQueueStatus) async -> Bool { heartbeats.append(status.pending); return true }
    func segmentComplete(group: String, quality: String?, year: Int?, month: Int?, seqs: String?) async -> Bool { true }
    func sessionComplete() async -> Bool { true }
    func sessionDisconnect() async -> Bool { true }
}

@main @MainActor
private struct CaptureReconnectDrainTests {
    static func main() async {
        do {
            try await verifyDrain()
            try await verifyClearSurvivingJpeg()
            try await verifyCleanClear()
            try await verifyFailedManifestRemoval()
            try await verifyS286RestoreMissingNotice()
        }
        catch {
            print("  [FAIL] \(error)")
            exit(1)
        }
    }

    private static func verifyDrain() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("s196-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SessionStore(url: dir.appendingPathComponent("session.json"), photoDirectory: dir)
        let suite = ThrowawayDefaults.name("capture-\(UUID())")
        let defaults = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }
        let jpeg = Data(base64Encoded:
            "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwg" +
            "JC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAA" +
            "AAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z")!
        var queue = CaptureQueue()
        let count = 48
        for seq in 1...count {
            let file = dir.appendingPathComponent("img_\(seq).jpg")
            try jpeg.write(to: file)
            _ = queue.addDocument(fileURL: file)
        }
        precondition(queue.beginEndSegment())
        precondition(queue.endSegment(quality: nil, year: nil, month: nil) != nil)
        precondition(store.save(queue.snapshot()))

        let receiver = StalledReceiver(expectedJPEG: jpeg)
        let model = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
        let admitted = model.items.filter { $0.state == .uploading }.count
        try await waitFor("all admitted reads and the first heartbeat") {
            receiver.retained.count == admitted && receiver.heartbeats.contains(count)
        }
        let beforeAck = receiver.retained.count
        print("S-196 iOS before acknowledgement: \(beforeAck)/\(count) JPEGs loaded")
        guard beforeAck == 2 else {
            receiver.resume()
            throw CheckFailed("Expected 2 retained JPEGs, got \(beforeAck)")
        }
        precondition(receiver.acknowledged.isEmpty && store.load()?.items.count == count)
        precondition(queue.items.allSatisfy { FileManager.default.fileExists(atPath: $0.fileURL.path) })
        // Startup offers coalesce before the main-actor mailbox first runs.
        precondition(receiver.heartbeats == [count])
        try await waitFor("periodic heartbeat with both photo slots occupied") { receiver.heartbeats.count > 1 }
        precondition(receiver.heartbeats.last == count && receiver.retained.count == beforeAck)
        precondition(receiver.acknowledged.isEmpty)

        receiver.resume()
        try await waitFor("other photos to drain while one awaits retry") {
            model.sentCount == count - 1 && model.items.contains { $0.seq == 1 && $0.state == .failed }
        }
        precondition(receiver.attempts[1] == 3)
        try await waitFor("automatic retry and drained heartbeat") {
            model.sentCount == count && receiver.heartbeats.last == 0
        }
        try await waitFor("confirmed files to leave the queue") {
            model.items.isEmpty && store.load()?.items.isEmpty == true
        }
        precondition(receiver.acknowledged == Set(1...count))
        print("S-196 iOS drained all \(count) JPEGs, retried the failed page, and reported zero pending")
    }

    @MainActor
    private final class RecordingReceiver: SegmentTransport {
        var acceptUploads = false
        var uploadedSeqs: [Int] = []
        var heartbeats: [Int] = []

        func postPhoto(jpeg: Data, group: String, seq: Int, type: String, quality: String?,
                       year: Int?, month: Int?, device: String, replaces: String?) async -> Bool {
            guard acceptUploads else { return false }
            uploadedSeqs.append(seq)
            return true
        }
        func reportStatus(_ status: PhoneQueueStatus) async -> Bool { heartbeats.append(status.pending); return true }
        func segmentComplete(group: String, quality: String?, year: Int?, month: Int?, seqs: String?) async -> Bool { true }
        func sessionComplete() async -> Bool { true }
        func sessionDisconnect() async -> Bool { true }
    }

    private static let minimalJPEG = Data(base64Encoded:
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwg" +
        "JC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAA" +
        "AAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z")!

    /// S-266: refuse JPEG removal in the photo subdirectory while allowing manifest removal in its parent.
    /// After restoring access without touching the JPEG and restarting, the cleared page must NOT be sent automatically.
    private static func verifyClearSurvivingJpeg() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("s266-surviving-\(UUID())")
        let photoDir = dir.appendingPathComponent("capture", isDirectory: true)
        try FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: photoDir.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let manifestURL = dir.appendingPathComponent("capture-session.json")
        let store = SessionStore(url: manifestURL, photoDirectory: photoDir)
        let suite = ThrowawayDefaults.name("s266-surviving-\(UUID())")
        let defaults = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }

        let jpegURL = photoDir.appendingPathComponent("img_cleared.jpg")
        try minimalJPEG.write(to: jpegURL)
        var initialQueue = CaptureQueue()
        _ = initialQueue.addDocument(fileURL: jpegURL)
        precondition(store.save(initialQueue.snapshot()))

        let receiver = RecordingReceiver()
        let model = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
        try await waitFor("initial failed upload and heartbeat") {
            model.items.count == 1 && model.items[0].state == .failed && receiver.heartbeats.contains(1)
        }
        guard receiver.uploadedSeqs.isEmpty else { throw CheckFailed("Expected no uploads before Clear") }

        // Refuse JPEG removal while keeping the parent manifest directory writable.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: photoDir.path)
        model.clearSession()
        try await waitFor("Clear to report zero pending") {
            model.items.isEmpty && receiver.heartbeats.last == 0
        }
        // Let the detached session writer finish its clear operation.
        try await Task.sleep(for: .milliseconds(200))
        guard FileManager.default.fileExists(atPath: jpegURL.path) else {
            throw CheckFailed("Expected JPEG to survive read-only photo directory")
        }
        guard model.sessionNotSaved else {
            throw CheckFailed("S-266: Clear must keep sessionNotSaved true while a cleared JPEG survives on disk")
        }

        // Restore normal access without touching the JPEG, allow uploads, and restart.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: photoDir.path)
        receiver.acceptUploads = true
        let restarted = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
        try await Task.sleep(for: .milliseconds(400))

        guard receiver.uploadedSeqs.isEmpty else {
            throw CheckFailed("S-266: cleared photo was resent automatically after restart (seqs=\(receiver.uploadedSeqs))")
        }
        guard restarted.items.isEmpty else {
            throw CheckFailed("S-266: cleared photo reappeared in queue after restart")
        }
        guard !FileManager.default.fileExists(atPath: jpegURL.path) else {
            throw CheckFailed("S-266: expected restart to finish removing cleared JPEG once writable")
        }
        print("S-266 iOS surviving-JPEG Clear prevented automatic resend on restart")
    }

    /// S-266 control: clean Clear removes JPEG and manifest, leaves sessionNotSaved false, and restart is empty.
    private static func verifyCleanClear() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("s266-clean-\(UUID())")
        let photoDir = dir.appendingPathComponent("capture", isDirectory: true)
        try FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manifestURL = dir.appendingPathComponent("capture-session.json")
        let store = SessionStore(url: manifestURL, photoDirectory: photoDir)
        let suite = ThrowawayDefaults.name("s266-clean-\(UUID())")
        let defaults = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }

        let jpegURL = photoDir.appendingPathComponent("img_clean.jpg")
        try minimalJPEG.write(to: jpegURL)
        var initialQueue = CaptureQueue()
        _ = initialQueue.addDocument(fileURL: jpegURL)
        precondition(store.save(initialQueue.snapshot()))

        let receiver = RecordingReceiver()
        let model = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
        try await waitFor("initial failed upload") { model.items.first?.state == .failed }

        model.clearSession()
        try await waitFor("clean Clear to remove manifest and report zero") {
            model.items.isEmpty && receiver.heartbeats.last == 0 && !FileManager.default.fileExists(atPath: manifestURL.path)
        }
        guard !FileManager.default.fileExists(atPath: jpegURL.path) else {
            throw CheckFailed("Clean Clear left JPEG on disk")
        }
        guard !model.sessionNotSaved else {
            throw CheckFailed("Clean Clear left sessionNotSaved true")
        }

        receiver.acceptUploads = true
        let restarted = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
        try await Task.sleep(for: .milliseconds(300))
        guard restarted.items.isEmpty && receiver.uploadedSeqs.isEmpty else {
            throw CheckFailed("Clean Clear restart unexpectedly restored or sent items")
        }
        print("S-266 iOS clean Clear control passed")
    }

    /// S-224 control: manifest directory refuses removal while photo directory is writable.
    private static func verifyFailedManifestRemoval() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("s266-s224-\(UUID())")
        let photoDir = dir.appendingPathComponent("capture", isDirectory: true)
        try FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let manifestURL = dir.appendingPathComponent("capture-session.json")
        let store = SessionStore(url: manifestURL, photoDirectory: photoDir)
        let suite = ThrowawayDefaults.name("s266-s224-\(UUID())")
        let defaults = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }

        let jpegURL = photoDir.appendingPathComponent("img_s224.jpg")
        try minimalJPEG.write(to: jpegURL)
        var initialQueue = CaptureQueue()
        _ = initialQueue.addDocument(fileURL: jpegURL)
        precondition(store.save(initialQueue.snapshot()))

        let receiver = RecordingReceiver()
        let model = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
        try await waitFor("initial failed upload") { model.items.first?.state == .failed }

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        model.clearSession()
        try await waitFor("failed manifest Clear to set sessionNotSaved") {
            model.items.isEmpty && receiver.heartbeats.last == 0 && model.sessionNotSaved
        }
        guard !FileManager.default.fileExists(atPath: jpegURL.path) else {
            throw CheckFailed("S-224 control expected JPEG to be removed")
        }
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw CheckFailed("S-224 control expected manifest to stay on read-only parent")
        }
        print("S-266 iOS S-224 failed manifest removal control passed")
    }

    private static func verifyS286RestoreMissingNotice() async throws {
        func restoreWarning(for missingItems: [CapturedItem]) throws -> String? {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("s286-\(UUID())")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = SessionStore(url: dir.appendingPathComponent("session.json"), photoDirectory: dir)
            let suite = ThrowawayDefaults.name("s286-\(UUID())")
            let defaults = UserDefaults(suiteName: suite)!
            defer { ThrowawayDefaults.discard(suite) }

            let heldURL = dir.appendingPathComponent("img_held.jpg")
            try minimalJPEG.write(to: heldURL)
            let held = CapturedItem(id: 99, fileURL: heldURL, groupId: "gheld", seq: 99, type: .document, state: .pending)
            let snap = SessionStore.Snapshot(
                items: missingItems + [held],
                seq: 99,
                nextId: 100,
                groupId: "gnext",
                pendingTagGroupId: nil,
                endedSegments: [SessionStore.EndedSeg(group: "gdoc", quality: "Q2", year: 1968, month: 3, seqs: "1,2,3")]
            )
            precondition(store.save(snap))
            let receiver = RecordingReceiver()
            let model = CaptureViewModel(store: store, defaults: defaults, transport: receiver)
            return model.restoreWarning
        }

        let dummyDir = URL(fileURLWithPath: "/tmp/s286-missing")
        func missingPage(id: Int64, seq: Int, state: UploadState, needsResend: Bool? = nil, quality: String? = nil) -> CapturedItem {
            CapturedItem(id: id, fileURL: dummyDir.appendingPathComponent("img_\(id).jpg"),
                         groupId: "gdoc", seq: seq, type: .document, quality: quality,
                         state: state, needsResend: needsResend)
        }

        // 1. Uploaded page with updated tags awaiting resend (confirmed Mac copy, missing local metadata update)
        let metadataWarning = try restoreWarning(for: [
            missingPage(id: 1, seq: 1, state: .uploaded, needsResend: true, quality: "Q3")
        ])
        let expectedMetadata = "1 photo from the last session already reached the Mac, but its local file is gone so its updated metadata could not be resent. Review its tags on the Mac; no retake is needed."
        guard metadataWarning == expectedMetadata else {
            throw CheckFailed("S-286 uploaded+needsResend mismatch:\n  got:      \(String(describing: metadataWarning))\n  expected: \(expectedMetadata)")
        }

        // 2. Never-sent page
        let neverSentWarning = try restoreWarning(for: [
            missingPage(id: 2, seq: 2, state: .pending)
        ])
        let expectedNeverSent = "1 photo from the last session is no longer on this phone and never reached the Mac. Retake it if the document is still at hand."
        guard neverSentWarning == expectedNeverSent else {
            throw CheckFailed("S-286 pending mismatch:\n  got:      \(String(describing: neverSentWarning))\n  expected: \(expectedNeverSent)")
        }

        // 3. Lost acknowledgment (failed / uploading)
        let unconfirmedWarning = try restoreWarning(for: [
            missingPage(id: 3, seq: 3, state: .failed),
            missingPage(id: 4, seq: 4, state: .uploading)
        ])
        let expectedUnconfirmed = "2 photos from the last session are no longer on this phone, and receipt on the Mac could not be confirmed. Check the Mac before retaking them."
        guard unconfirmedWarning == expectedUnconfirmed else {
            throw CheckFailed("S-286 unconfirmed mismatch:\n  got:      \(String(describing: unconfirmedWarning))\n  expected: \(expectedUnconfirmed)")
        }

        // 4. Mixed + already-confirmed control
        let mixedWarning = try restoreWarning(for: [
            missingPage(id: 1, seq: 1, state: .pending),
            missingPage(id: 2, seq: 2, state: .failed),
            missingPage(id: 3, seq: 3, state: .uploaded, needsResend: true, quality: "Q3"),
            missingPage(id: 4, seq: 4, state: .uploaded, needsResend: nil)
        ])
        let expectedMixed = [
            expectedNeverSent,
            "1 photo from the last session is no longer on this phone, and receipt on the Mac could not be confirmed. Check the Mac before retaking it.",
            expectedMetadata
        ].joined(separator: "\n\n")
        guard mixedWarning == expectedMixed else {
            throw CheckFailed("S-286 mixed mismatch:\n  got:      \(String(describing: mixedWarning))\n  expected: \(expectedMixed)")
        }

        print("S-286 iOS restore missing-photo notice passed")
    }

    private struct CheckFailed: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static func waitFor(_ operation: String, until: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while !until() {
            guard ContinuousClock.now < deadline else { throw CheckFailed("Timed out waiting for \(operation)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
