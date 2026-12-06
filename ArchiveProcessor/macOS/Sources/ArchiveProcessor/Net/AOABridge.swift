import Darwin
import Foundation
import ProcessorCore

/// Owns one physical USB port and one authenticated link at a time. All native handles and
/// loopback sockets belong to the worker. Stop only sets a flag and never races handle cleanup.
final class AOABridge: @unchecked Sendable {
    enum Status: String {
        case waiting = "Android cable · Waiting for a supported phone and data cable"
        case awaitingPhone = "Android cable · Allow USB access on the phone and scan the QR"
        case connected = "Android cable · Connected"
        case permission = "Android cable · Allow the USB connection on the Mac"
        case busy = "Android cable · USB interface busy. Replug or use another connection."
        case unsupported = "Android cable · Accessory mode unavailable. Try Wi-Fi or USB debugging."
        case interrupted = "Android cable · Link interrupted. Replug if it does not reconnect."
    }

    private struct USBFailure: Error { let code: Int32 }
    private struct Candidate {
        let index: Int32
        let path: [UInt8]
        let address: UInt8
        var attachment: [UInt8] { path + [address] }
        let accessory: Bool
        let adb: Bool
    }

    private let port: UInt16
    private let token: String
    private let status: @Sendable (Status) -> Void
    private let lock = NSLock()
    private var stopped = false
    private let queue = DispatchQueue(label: "capture.aoa", qos: .utility)

    init(port: UInt16, token: String, status: @escaping @Sendable (Status) -> Void) {
        self.port = port
        self.token = token
        self.status = status
    }

    func start() { queue.async { self.run() } }
    func stop() { lock.withLock { stopped = true } }
    private var active: Bool { lock.withLock { !stopped } }

    private func enumerate(_ usb: OpaquePointer) -> [Candidate] {
        let count = aoa_usb_scan(usb)
        guard count > 0 else { return [] }
        return (0..<count).compactMap { index in
            var device = aoa_device()
            guard aoa_usb_device(usb, index, &device) else { return nil }
            let accessory = device.vendor == 0x18d1 && [0x2d00, 0x2d01].contains(device.product)
            // Provisionally supported normal mode: Google Pixel USB gadget in charging/Android
            // modes. Other Android gadgets qualify only by the standard ADB interface signature.
            let pixel = device.vendor == 0x18d1 && [0x4ee1, 0x4ee2, 0x4ee7, 0x4ee8].contains(device.product)
            let otherAccessory = device.vendor == 0x18d1 && (0x2d02...0x2d05).contains(device.product)
            guard !otherAccessory, accessory || pixel || device.adb else { return nil }
            let ports = withUnsafeBytes(of: &device.ports) { Array($0.prefix(Int(device.count))) }
            return Candidate(index: index, path: [device.bus] + ports, address: device.address, accessory: accessory, adb: device.adb)
        }
    }

    private func run() {
        guard let usb = aoa_usb_create() else { status(.unsupported); return }
        defer { aoa_usb_destroy(usb) }
        var due = ContinuousClock.now
        var switchPending: (path: [UInt8], attachment: [UInt8], deadline: ContinuousClock.Instant)?
        var retry: [[UInt8]: (deadline: ContinuousClock.Instant, attempts: Int)] = [:]
        var handshakeRetry = ContinuousClock.now
        var adbCandidates: [[UInt8]: ContinuousClock.Instant] = [:]
        var lastStatus: Status?
        func report(_ next: Status) {
            if lastStatus != next { lastStatus = next; status(next) }
        }

        report(.waiting)
        while active {
            let now = ContinuousClock.now
            let changed = aoa_usb_changed(usb)
            guard now >= handshakeRetry, now >= due || changed else {
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            due = now.advanced(by: switchPending == nil ? .seconds(2) : .milliseconds(200))
            let candidates = enumerate(usb)
            let attached = Set(candidates.map(\.attachment))
            retry = retry.filter { attached.contains($0.key) }
            let debugging = Set(candidates.filter { $0.adb && !$0.accessory }.map(\.attachment))
            USBBridge.observeUSBDevices(hasDebugInterface: !debugging.isEmpty)
            adbCandidates = adbCandidates.filter { debugging.contains($0.key) }
            for attachment in debugging where adbCandidates[attachment] == nil {
                adbCandidates[attachment] = now.advanced(by: .seconds(6))
            }
            if let pending = switchPending, now >= pending.deadline {
                retry[pending.attachment] = (now.advanced(by: .seconds(86_400)), 4)
                switchPending = nil
                report(.unsupported)
            }
            guard let device = candidates.first(where: { candidate in
                if let pending = switchPending {
                    return candidate.path == pending.path && candidate.accessory
                }
                return (retry[candidate.attachment]?.deadline ?? now) <= now
                    && (candidate.accessory || !candidate.adb
                        || (!USBBridge.hasMappedPhysicalPhone &&
                            (USBBridge.physicalCheckComplete || (adbCandidates[candidate.attachment] ?? now) <= now)))
            }) else { continue }

            do {
                if device.accessory {
                    switchPending = nil
                    try withHandle(usb, device) { handle in
                        let result = aoa_usb_claim(handle)
                        guard result == 0 else { throw USBFailure(code: result) }
                        report(.awaitingPhone)
                        let peer = UUID().uuidString
                        let link = AOAHostLink(token: token) { try AOASocket(port: self.port, peer: peer) }
                        let bulk = Bulk(handle)
                        defer { link.close() }
                        while active {
                            try link.step(bulk)
                            if link.authenticated {
                                retry[device.attachment] = nil
                                report(.connected)
                            }
                        }
                    }
                } else {
                    try withHandle(usb, device) { handle in
                        try AOANegotiation.switchMode { type, request, index, bytes in
                            guard self.active else { throw AOAError.disconnected }
                            let count = UInt16(bytes.count)
                            let result = bytes.withUnsafeMutableBufferPointer {
                                aoa_usb_control(handle, type, request, index, $0.baseAddress, count)
                            }
                            guard result >= 0 else { throw USBFailure(code: result) }
                            return Int(result)
                        }
                    }
                    switchPending = (device.path, device.attachment, .now.advanced(by: .seconds(8)))
                    due = .now
                }
            } catch {
                let code = (error as? USBFailure)?.code
                let attempts = min(4, (retry[device.attachment]?.attempts ?? 0) + 1)
                // One fresh-enumeration retry for a timed-out switch. A stall or a short
                // identity transfer leaves this attachment alone until unplugged.
                let delay = device.accessory ? 1 << (attempts - 1) : (code == -7 && attempts == 1 ? 1 : 86_400)
                retry[device.attachment] = (.now.advanced(by: .seconds(delay)), attempts)
                if device.accessory { handshakeRetry = .now.advanced(by: .seconds(1)) }
                if code == -3 { report(.permission) }
                else if code == -6 { report(.busy) }
                else if device.accessory { report(.interrupted) }
                else { report(.unsupported) }
            }
        }
    }

    private func withHandle(_ usb: OpaquePointer, _ device: Candidate,
                            _ operation: (OpaquePointer) throws -> Void) throws {
        var handle: OpaquePointer?
        let result = aoa_usb_open(usb, device.index, &handle)
        guard result == 0, let handle else { throw USBFailure(code: result) }
        defer { aoa_usb_close(handle) }
        try operation(handle)
    }

    private final class Bulk: AOABulkIO {
        private let handle: OpaquePointer
        private var buffer = [UInt8](repeating: 0, count: AOAFrame.transferSize)
        init(_ handle: OpaquePointer) { self.handle = handle }

        func read() throws -> Data {
            var count: Int32 = 0
            let result = aoa_usb_bulk(handle, true, &buffer, Int32(AOAFrame.transferSize), &count)
            guard result == 0 else { throw USBFailure(code: result) }
            return Data(buffer.prefix(Int(count)))
        }

        func write(_ record: Data) throws {
            var bytes = Array(record)
            var count: Int32 = 0
            let result = aoa_usb_bulk(handle, false, &bytes, Int32(record.count), &count)
            guard result == 0, count == record.count else { throw USBFailure(code: result) }
        }
    }
}

/// Non-blocking socket, fixed loopback destination, registered before any HTTP byte is sent.
final class AOASocket: AOALoopbackIO {
    private var fd: Int32 = -1
    private var localPort: UInt16 = 0

    init(port: UInt16, peer: String) throws {
        fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AOAError.disconnected }
        do {
            var noSignal: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw AOAError.disconnected }
            var addr = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET),
                                   sin_port: port.bigEndian, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")),
                                   sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let connected = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, len) }
            }
            guard connected == 0 || errno == EINPROGRESS else { throw AOAError.disconnected }
            if connected != 0 {
                var pollFD = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                var error: Int32 = 0
                var errorLen = socklen_t(MemoryLayout<Int32>.size)
                guard poll(&pollFD, 1, 250) == 1,
                      getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &errorLen) == 0, error == 0 else {
                    throw AOAError.disconnected
                }
            }
            let result = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
            }
            guard result == 0 else { throw AOAError.disconnected }
            localPort = UInt16(bigEndian: addr.sin_port)
            CablePeers.registerAOA(localPort: localPort, peer: peer)
        } catch {
            close()
            throw error
        }
    }

    func write(_ data: Data) throws -> Int {
        let count = data.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        if count >= 0 { return count }
        if errno == EAGAIN || errno == EINTR { return 0 }
        throw AOAError.disconnected
    }

    func finishWriting() { _ = Darwin.shutdown(fd, SHUT_WR) }

    func read() throws -> Data? {
        var bytes = [UInt8](repeating: 0, count: AOAFrame.chunkSize)
        let count = Darwin.recv(fd, &bytes, bytes.count, 0)
        if count >= 0 { return Data(bytes.prefix(count)) }
        if errno == EAGAIN || errno == EINTR { return nil }
        // The HTTP consumer verifies the complete Content-Length before accepting the response.
        if errno == ECONNRESET { return Data() }
        throw AOAError.disconnected
    }

    func close() {
        guard fd >= 0 else { return }
        if localPort != 0 { CablePeers.unregisterAOA(localPort: localPort) }
        _ = Darwin.close(fd)
        fd = -1
    }

    deinit { close() }
}
