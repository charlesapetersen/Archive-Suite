import Darwin
import Foundation

/// Best-effort USB bridge: keeps `adb reverse tcp:<port> tcp:<port>` asserted so a USB-tethered
/// phone can reach the Live Capture server at 127.0.0.1:<port>. It re-asserts on a short timer so
/// an unplug/replug (which drops the mapping) self-heals within a few seconds. No-op if adb or a
/// device isn't present. All adb work runs off the main thread.
enum USBBridge {
    private static let mappingLock = NSLock()
    nonisolated(unsafe) private static var mappedPhysicalPhone = false
    nonisolated(unsafe) private static var debugInterface = false
    nonisolated(unsafe) private static var debugProbeComplete = false
    nonisolated(unsafe) private static var reverseTarget: (adb: String, port: UInt16)?
    static var hasMappedPhysicalPhone: Bool { mappingLock.withLock { mappedPhysicalPhone } }
    static var physicalCheckComplete: Bool { mappingLock.withLock { debugProbeComplete || reverseTarget == nil } }

    static func observeUSBDevices(hasDebugInterface: Bool) {
        let target = mappingLock.withLock {
            let arrived = hasDebugInterface && !debugInterface
            debugInterface = hasDebugInterface
            if !hasDebugInterface {
                mappedPhysicalPhone = false
                debugProbeComplete = false
            }
            return arrived ? reverseTarget : nil
        }
        if let target { q.async { assertReverse(target.adb, port: target.port) } }
    }

    private static let q = DispatchQueue(label: "usb.reverse", qos: .utility)
    // Only mutated from startReverse/stopReverse, which are called on the main actor.
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?
    // The port the bridge is currently asserting, so `reassertNow()` (called on a re-pair) knows the target
    // without the caller passing it. Only mutated from start/stopReverse (main actor).
    nonisolated(unsafe) private static var currentPort: UInt16?

    /// Assert the reverse tunnel now, then re-assert every 5s (heals a replug). Replaces any
    /// existing timer, so it's safe to call on each server start.
    static func startReverse(port: UInt16) {
        stopReverse()
        currentPort = port
        guard let adb = findADB() else { return }
        mappingLock.withLock { reverseTarget = (adb, port) }
        q.async { assertReverse(adb, port: port) }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 5, repeating: 5.0)
        t.setEventHandler { assertReverse(adb, port: port) }
        t.resume()
        timer = t
    }

    /// Re-assert the reverse tunnel immediately — used on a phone-side re-pair (B4-iii), which can tear the
    /// mapping down, so a subsequent WIRED re-pair reconnects at once instead of waiting up to 5s for the
    /// next heal tick. No-op if the bridge isn't running (no adb/device, or no port asserted yet); the 5s
    /// heal timer remains the steady-state backstop.
    static func reassertNow() {
        guard let adb = findADB(), let port = currentPort else { return }
        q.async { assertReverse(adb, port: port) }
    }

    static func stopReverse() {
        timer?.cancel()
        timer = nil
        currentPort = nil
        mappingLock.withLock {
            reverseTarget = nil
            mappedPhysicalPhone = false
            debugProbeComplete = false
        }
    }

    private static func assertReverse(_ adb: String, port: UInt16) {
        // AOA on a debugging-disabled phone never starts adb. Existing adb sessions
        // (including emulator smoke) continue to receive the legacy mapping.
        let state = mappingLock.withLock { (reverseTarget?.port == port, debugInterface) }
        guard state.0, state.1 || existingADBServer() else { return }
        let args = ["reverse", "tcp:\(port)", "tcp:\(port)"]
        // -d succeeds only with one authorized physical device. Keep the legacy default
        // command for single emulator installations and existing release harnesses.
        let physical = state.1 && ProcessInfo.processInfo.environment["ANDROID_SERIAL"] == nil
            && run(adb, ["-d"] + args) == 0
        if !physical { _ = run(adb, args) }
        mappingLock.withLock {
            if reverseTarget?.port == port, debugInterface {
                mappedPhysicalPhone = physical
                if state.1 { debugProbeComplete = true }
            }
        }
    }

    private static func existingADBServer() -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { _ = Darwin.close(fd) }
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        var addr = sockaddr_in(sin_len: UInt8(size), sin_family: sa_family_t(AF_INET),
                               sin_port: UInt16(5037).bigEndian,
                               sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")),
                               sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, size) == 0 }
        }
    }

    private static func findADB() -> String? {
        let home = NSHomeDirectory()
        let candidates = [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/share/android-commandlinetools/platform-tools/adb",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    private static func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = nil
        p.standardError = nil
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }
}
