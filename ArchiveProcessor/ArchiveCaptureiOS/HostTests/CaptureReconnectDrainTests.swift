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
        do { try await verifyDrain() }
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
        let suite = "capture-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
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
