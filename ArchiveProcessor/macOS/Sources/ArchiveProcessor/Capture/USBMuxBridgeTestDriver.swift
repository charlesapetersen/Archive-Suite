#if DEBUG // a test driver, compiled out of Release
import AppKit
import Foundation
import PDFKit
import ProcessorCore
import Network

/// Headless, $0 test of the iPhone cable route's Mac end (W40.i-usb-mac; REFERENCE.md §Live Capture, USB local relay
/// §5). Gated by `USBMUX_TEST=1`; `scripts/test-usbmux-bridge.sh` starts `scripts/fake-usbmuxd.py`, points
/// `ARCHIVE_USBMUX_SOCKET` at it and reads the plain-text report from `USBMUX_TEST_OUT`.
///
/// The driver plays the phone: a listener on 127.0.0.1 that the fake usbmuxd connects each `Connect` into
/// (on the port it decodes WITH the byte swap), speaking the `AC1` handshake. Behind the bridge stands
/// either a stand-in server that writes a large reply and closes at once, or a real `CaptureServer`
/// (for the separate throttle key). Nothing leaves loopback; nothing touches a corpus.
@MainActor
enum USBMuxBridgeTestDriver {
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["USBMUX_TEST"] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    // MARK: - Helpers

    /// Resumes a continuation exactly once, whichever callback or timeout gets there first.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<T, Never>?
        init(_ cont: CheckedContinuation<T, Never>) { self.cont = cont }
        func resume(_ value: T) {
            let c: CheckedContinuation<T, Never>? = lock.withLock { defer { cont = nil }; return cont }
            c?.resume(returning: value)
        }
    }

    private final class StatusLog: @unchecked Sendable {
        private let lock = NSLock()
        private var value: USBMuxBridge.Status?
        private var seen: [USBMuxBridge.Status] = []
        func set(_ s: USBMuxBridge.Status) { lock.withLock { value = s; seen.append(s) } }
        var current: USBMuxBridge.Status? { lock.withLock { value } }
        func everSince(_ mark: Int, _ s: USBMuxBridge.Status) -> Bool { lock.withLock { seen.dropFirst(mark).contains(s) } }
        var mark: Int { lock.withLock { seen.count } }
    }

    private static func waitUntil(_ seconds: Double, _ cond: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return cond()
    }

    private static func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// One request/reply to the (fake) usbmuxd on a fresh socket.
    private static func mux(_ path: String, _ msg: [String: Any]) async -> [String: Any]? {
        guard let frame = USBMuxCodec.encode(msg, tag: 99), let reply = await muxFrame(path, frame),
              case let .message(m, _, _) = USBMuxCodec.decode(reply) else { return nil }
        return m
    }

    /// The raw reply frame (Data is Sendable; the decoded plist is not).
    nonisolated private static func muxFrame(_ path: String, _ frame: Data) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let once = Once(cont)
            let conn = NWConnection(to: .unix(path: path), using: .tcp)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: frame, completion: .contentProcessed { _ in })
                    conn.receive(minimumIncompleteLength: 16, maximumLength: 16) { head, _, _, _ in
                        guard let head, let length = USBMuxCodec.declaredLength(head) else {
                            once.resume(nil); conn.cancel(); return
                        }
                        conn.receive(minimumIncompleteLength: length - 16, maximumLength: length - 16) { body, _, _, _ in
                            once.resume(body.map { head + $0 })
                            conn.cancel()
                        }
                    }
                case .waiting, .failed:
                    once.resume(nil); conn.cancel()
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.resume(nil); conn.cancel() }
        }
    }

    /// Send `request` over a fresh TCP connection to 127.0.0.1:`port` and read until end of stream.
    nonisolated private static func httpExchange(host: NWEndpoint.Host = .ipv4(.loopback), port: UInt16,
                                                 _ request: Data, timeout: Double = 5) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let once = Once(cont)
            let conn = NWConnection(host: host, port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let inbox = Inbox()
            @Sendable func read() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, complete, error in
                    if let data { inbox.append(data) }
                    if complete { once.resume(inbox.data); conn.cancel() }
                    else if error != nil { once.resume(nil); conn.cancel() }
                    else { read() }
                }
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: request, completion: .contentProcessed { _ in })
                    read()
                case .waiting, .failed:
                    once.resume(nil); conn.cancel()
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(nil); conn.cancel() }
        }
    }

    private final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var buf = Data()
        func append(_ d: Data) { lock.withLock { buf.append(d) } }
        var data: Data { lock.withLock { buf } }
    }

    nonisolated private static func statusCode(_ reply: Data?) -> Int? {
        guard let reply, let line = String(decoding: reply.prefix(64), as: UTF8.self).split(separator: "\r\n").first
        else { return nil }
        let parts = line.split(separator: " ")
        return parts.count >= 2 ? Int(parts[1]) : nil
    }

    nonisolated private static func request(_ path: String, token: String) -> Data {
        Data("GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(token)\r\nConnection: close\r\n\r\n".utf8)
    }

    // MARK: - The stand-in phone

    /// The phone app's tunnel listener on 127.0.0.1, with the phone's half of the handshake.
    private final class FakePhone: @unchecked Sendable {
        enum Mode { case honest, silent, badMagic }
        final class Tunnel: @unchecked Sendable {
            let conn: NWConnection
            let acceptedAt = Date()
            var verified = false
            var closed = false
            var taken = false
            var inbox = Data()
            init(_ conn: NWConnection) { self.conn = conn }
        }
        let q = DispatchQueue(label: "usbmux.test.phone")
        private var listener: NWListener?
        private var tunnels: [Tunnel] = []
        private var _mode = Mode.honest
        private var _port: UInt16 = 0
        private var _token: String
        init(token: String) { _token = token }
        /// The key the phone checks the Mac's answer against (the pairing it holds).
        var token: String { get { q.sync { _token } } set { q.sync { _token = newValue } } }

        var port: UInt16 { q.sync { _port } }
        var mode: Mode { get { q.sync { _mode } } set { q.sync { _mode = newValue } } }
        func snapshot() -> [Tunnel] { q.sync { tunnels } }
        func openVerifiedIdle() -> Int { q.sync { tunnels.filter { $0.verified && !$0.closed && !$0.taken }.count } }
        func openCount() -> Int { q.sync { tunnels.filter { !$0.closed && !$0.taken }.count } }
        func take() -> Tunnel? {
            q.sync {
                // The youngest: the one furthest from the Mac's idle expiry.
                guard let t = tunnels.filter({ $0.verified && !$0.closed && !$0.taken })
                    .max(by: { $0.acceptedAt < $1.acceptedAt }) else { return nil }
                t.taken = true
                return t
            }
        }
        func isClosed(_ t: Tunnel) -> Bool { q.sync { t.closed } }
        func inbox(_ t: Tunnel) -> Data { q.sync { t.inbox } }

        func start(port: UInt16) {
            q.sync {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
                guard let l = try? NWListener(using: params) else { return }
                l.stateUpdateHandler = { [weak self, weak l] state in
                    if case .ready = state, let self, let l { self._port = l.port?.rawValue ?? 0 }
                }
                l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
                l.start(queue: q)
                listener = l
            }
        }

        /// Close the listener and every tunnel: the app quit.
        func stop() {
            q.sync {
                listener?.cancel(); listener = nil
                for t in tunnels where !t.closed { t.closed = true; t.conn.cancel() }
            }
        }

        private func accept(_ conn: NWConnection) {
            let t = Tunnel(conn)
            tunnels.append(t)
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .cancelled: self?.q.async { t.closed = true }
                default: break
                }
            }
            conn.start(queue: q)
            var nonce = Data(count: CableHandshake.nonceLength)
            for i in 0..<nonce.count { nonce[i] = UInt8.random(in: 0...255) }
            switch _mode {
            case .honest:
                conn.send(content: CableHandshake.magic + nonce, completion: .contentProcessed { _ in })
                let expected = CableHandshake.answer(nonce: nonce, token: _token)
                conn.receive(minimumIncompleteLength: 32, maximumLength: 32) { [weak self] data, _, complete, _ in
                    guard let self else { return }
                    if let data, data == expected {
                        t.verified = true
                        if complete { t.closed = true } else { self.readLoop(t) }
                    } else {
                        t.inbox.append(data ?? Data())
                        t.closed = true
                        conn.cancel()
                    }
                }
            case .silent:
                readLoop(t)
            case .badMagic:
                conn.send(content: Data("XX1".utf8) + nonce, completion: .contentProcessed { _ in })
                readLoop(t)
            }
        }

        private func readLoop(_ t: Tunnel) {
            t.conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
                if let data { t.inbox.append(data) }
                if complete || error != nil { t.closed = true } else { self?.readLoop(t) }
            }
        }

        func send(_ t: Tunnel, _ data: Data) { t.conn.send(content: data, completion: .contentProcessed { _ in }) }
        func cancel(_ t: Tunnel) { q.sync { t.closed = true; t.conn.cancel() } }
    }

    /// Send a request down one verified tunnel and read the reply until the Mac's end of stream, then
    /// close the phone's side (which the bridge forwards to the server). A request that races the Mac's
    /// idle expiry fails; like the phone's own retry, it is sent once more on a fresh tunnel.
    private static func throughCable(_ phone: FakePhone, _ request: Data) async -> Data? {
        if let reply = await throughCableOnce(phone, request), !reply.isEmpty { return reply }
        return await throughCableOnce(phone, request)
    }

    private static func throughCableOnce(_ phone: FakePhone, _ request: Data) async -> Data? {
        guard await waitUntil(3, { phone.openVerifiedIdle() > 0 }), let t = phone.take() else { return nil }
        phone.send(t, request)
        let done = await waitUntil(8) { phone.isClosed(t) }
        let reply = phone.inbox(t)
        phone.cancel(t)
        return done ? reply : nil
    }

    // MARK: - The stand-in server

    /// Reads one request head, writes a large reply, and closes AT ONCE, as `CaptureServer` does: the
    /// bridge must forward the end of stream without cutting the reply off.
    private final class StandInServer: @unchecked Sendable {
        let q = DispatchQueue(label: "usbmux.test.server")
        private var listener: NWListener?
        private var _port: UInt16 = 0
        var port: UInt16 { q.sync { _port } }
        let body: Data
        init(bodyBytes: Int) {
            var b = Data(count: bodyBytes)
            for i in 0..<bodyBytes { b[i] = UInt8(truncatingIfNeeded: i &* 31 &+ 7) }
            body = b
        }
        var reply: Data {
            Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
        }
        func start() {
            q.sync {
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
                guard let l = try? NWListener(using: params) else { return }
                l.stateUpdateHandler = { [weak self, weak l] state in
                    if case .ready = state, let self, let l { self._port = l.port?.rawValue ?? 0 }
                }
                l.newConnectionHandler = { [weak self] conn in self?.serve(conn) }
                l.start(queue: q)
                listener = l
            }
        }
        func stop() { q.sync { listener?.cancel(); listener = nil } }
        private func serve(_ conn: NWConnection, buffer: Data = Data()) {
            if buffer.isEmpty { conn.start(queue: q) }
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, _ in
                guard let self else { return }
                let buf = buffer + (data ?? Data())
                if buf.range(of: Data("\r\n\r\n".utf8)) != nil {
                    conn.send(content: self.reply, completion: .contentProcessed { _ in conn.cancel() })
                } else if complete {
                    conn.cancel()
                } else {
                    self.serve(conn, buffer: buf)
                }
            }
        }
    }

    // MARK: - The run

    private static func run() async {
        var results: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            results.append("\(ok ? "PASS" : "FAIL"): \(name)\(detail.isEmpty ? "" : " — \(detail)")")
            NSLog("USBMUX \(ok ? "PASS" : "FAIL"): \(name) \(detail)")
        }
        let env = ProcessInfo.processInfo.environment
        let socketPath = env["ARCHIVE_USBMUX_SOCKET"] ?? ""

        // 1. The codec. 48628 goes out as 0xF4BD; read without the swap that would be port 62653.
        check("codec: 48628 is sent as 0xF4BD (network byte order)",
              USBMuxCodec.wirePort(48628) == 0xF4BD && USBMuxCodec.wirePort(48628) == 62653)
        check("codec: 0xF4BD decodes back to 48628", USBMuxCodec.port(fromWire: 0xF4BD) == 48628)
        if let frame = USBMuxCodec.connect(deviceID: 7, port: 48628, tag: 5),
           case let .message(m, tag, consumed) = USBMuxCodec.decode(frame) {
            let head = [UInt8](frame.prefix(16))
            check("codec: Connect carries DeviceID and the swapped PortNumber",
                  m["MessageType"] as? String == "Connect" && m["DeviceID"] as? Int == 7
                    && m["PortNumber"] as? Int == 0xF4BD && tag == 5 && consumed == frame.count)
            check("codec: header is length, version 1, type 8, tag (little-endian)",
                  Int(head[0]) | Int(head[1]) << 8 | Int(head[2]) << 16 == frame.count && head[3] == 0
                    && head[4] == 1 && head[8] == 8 && head[12] == 5)
            if case .need = USBMuxCodec.decode(frame.prefix(10)) { check("codec: a short header waits for more", true) }
            else { check("codec: a short header waits for more", false) }
            if case .need = USBMuxCodec.decode(frame.prefix(frame.count - 1)) { check("codec: a short body waits for more", true) }
            else { check("codec: a short body waits for more", false) }
            var bad = frame; bad[4] = 2
            if case .bad = USBMuxCodec.decode(bad) { check("codec: a wrong version is refused", true) }
            else { check("codec: a wrong version is refused", false) }
        } else {
            check("codec: Connect round-trips", false)
        }

        // 2. The handshake: HMAC-SHA256 against the published test vector.
        let vector = CableHandshake.answer(nonce: Data("The quick brown fox jumps over the lazy dog".utf8), token: "key")
        check("handshake: HMAC-SHA256 matches the RFC test vector",
              vector.map { String(format: "%02x", $0) }.joined()
                == "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8")
        let nonce = Data(repeating: 0xAB, count: 16)
        check("handshake: AC1 + 16 bytes is a hello; anything else is not",
              CableHandshake.nonce(fromHello: CableHandshake.magic + nonce) == nonce
                && CableHandshake.nonce(fromHello: Data("XX1".utf8) + nonce) == nil
                && CableHandshake.nonce(fromHello: CableHandshake.magic + nonce.prefix(15)) == nil)

        // 3. S-037 and the pane line (pure).
        check("S-037: the QR host is en0/en1 first, then any other address, then empty",
              LiveCaptureView.pairingHost(primary: "192.168.1.5", candidates: ["10.0.0.1"]) == "192.168.1.5"
                && LiveCaptureView.pairingHost(primary: nil, candidates: ["172.20.10.2"]) == "172.20.10.2"
                && LiveCaptureView.pairingHost(primary: nil, candidates: []) == "")
        check("S-037: a VPN, AirDrop or self-assigned address never stands in for Wi-Fi",
              LiveCaptureView.isPairableFallback(interface: "bridge100", ip: "172.20.10.2")
                && LiveCaptureView.isPairableFallback(interface: "en5", ip: "169.254.12.1") == false
                && LiveCaptureView.isPairableFallback(interface: "utun3", ip: "10.8.0.2") == false
                && LiveCaptureView.isPairableFallback(interface: "awdl0", ip: "10.0.0.9") == false)
        check("pane: a cable line for each state but no device",
              LiveCaptureView.cableLine(.noDevice) == nil && LiveCaptureView.cableLine(.connected) != nil
                && LiveCaptureView.cableLine(.appNotOpen) != nil && LiveCaptureView.cableLine(.unavailable) != nil
                && LiveCaptureView.cableLine(.awaitingPairing) != nil)

        // 4. No usbmuxd at all says so.
        let deadLog = StatusLog()
        let dead = USBMuxBridge(config: USBMuxBridge.Config(socketPath: "/tmp/no-usbmuxd-\(UUID().uuidString)"),
                                targetPort: 1, token: "t") { deadLog.set($0) }
        dead.start()
        check("no usbmuxd: status is unavailable", await waitUntil(3) { deadLog.current == .unavailable })
        dead.stop()

        guard !socketPath.isEmpty, await mux(socketPath, ["MessageType": "FakeStats"]) != nil else {
            check("the fake usbmuxd is reachable at ARCHIVE_USBMUX_SOCKET", false, socketPath)
            return finish(results)
        }

        // 5. Live, against the fake.
        let token = "TEST-LAN-TOKEN-0123456789abcdefXYZ"
        let phone = FakePhone(token: token)
        phone.start(port: 0)
        let server = StandInServer(bodyBytes: 512 * 1024)
        server.start()
        guard await waitUntil(3, { phone.port != 0 && server.port != 0 }) else {
            check("stand-ins listen", false); return finish(results)
        }
        let phonePort = phone.port
        var cfg = USBMuxBridge.Config(socketPath: socketPath)
        cfg.devicePort = phonePort
        cfg.topUpInterval = 0.25
        cfg.idleExpiry = 2
        cfg.reconnectInterval = 0.5
        cfg.lingerAfterReply = 2
        let log = StatusLog()
        let bridge = USBMuxBridge(config: cfg, targetPort: server.port, token: token) { log.set($0) }
        bridge.start()
        check("listen: no device attached reads noDevice", await waitUntil(3) { log.current == .noDevice })

        _ = await mux(socketPath, ["MessageType": "FakeAttach", "DeviceID": 9, "ConnectionType": "Network"])
        _ = await mux(socketPath, ["MessageType": "FakeAttach", "DeviceID": 7, "ConnectionType": "USB"])
        check("attach: the pool fills to four verified tunnels",
              await waitUntil(3) { phone.openVerifiedIdle() >= 4 }, "verified=\(phone.openVerifiedIdle())")
        check("attach: status is connected", await waitUntil(2) { log.current == .connected })
        await sleep(1)
        check("pool: never more than four idle tunnels", phone.openCount() == 4, "open=\(phone.openCount())")
        let stats1 = await mux(socketPath, ["MessageType": "FakeStats"])
        let byDevice1 = stats1?["ConnectsByDevice"] as? [String: Int] ?? [:]
        check("attach: a Wi-Fi-synced device is ignored", byDevice1["9"] == nil, "\(byDevice1)")

        // The splice: a reply written and closed at once arrives whole.
        let reply = await throughCable(phone, request("/x", token: token))
        check("splice: a reply the server closes at once arrives whole",
              reply == server.reply, "got \(reply?.count ?? -1) of \(server.reply.count) bytes")
        check("splice: the taken tunnel is replaced", await waitUntil(2) { phone.openVerifiedIdle() >= 4 })

        let replies = await withTaskGroup(of: Data?.self) { group -> [Data?] in
            for i in 0..<4 { group.addTask { await throughCable(phone, request("/c\(i)", token: token)) } }
            var out: [Data?] = []
            for await r in group { out.append(r) }
            return out
        }
        check("splice: four concurrent requests each arrive whole",
              replies.count == 4 && replies.allSatisfy { $0 == server.reply },
              replies.map { "\($0?.count ?? -1)" }.joined(separator: ","))

        // Idle expiry with no end of stream: the phone never closes; the Mac must.
        if let idle = phone.snapshot().first(where: { $0.verified && !$0.closed && !$0.taken }) {
            let closed = await waitUntil(cfg.idleExpiry + 2) { phone.isClosed(idle) }
            let age = Date().timeIntervalSince(idle.acceptedAt)
            check("expiry: an idle tunnel with no EOF is closed by the Mac", closed && age <= cfg.idleExpiry + 2,
                  String(format: "after %.1fs", age))
        } else {
            check("expiry: an idle tunnel with no EOF is closed by the Mac", false, "no idle tunnel")
        }

        // A silent tunnel is never answered and is expired; with only silent ones, the pane asks for pairing.
        phone.mode = .silent
        let silentSince = Date()
        if await waitUntil(cfg.idleExpiry + 2, { phone.snapshot().contains { $0.acceptedAt > silentSince } }),
           let first = phone.snapshot().first(where: { $0.acceptedAt > silentSince }) {
            let closed = await waitUntil(cfg.idleExpiry + 2) { phone.isClosed(first) }
            check("handshake: a silent tunnel gets no answer and is closed by the expiry",
                  closed && phone.inbox(first).isEmpty, "inbox \(phone.inbox(first).count)")
        } else {
            check("handshake: a silent tunnel gets no answer and is closed by the expiry", false, "none accepted")
        }
        check("handshake: with only silent tunnels the status reads awaitingPairing",
              await waitUntil(cfg.idleExpiry * 2 + 3) {
                  log.current == .awaitingPairing && phone.openVerifiedIdle() == 0
              })

        phone.mode = .badMagic
        let badSince = Date()
        if await waitUntil(cfg.idleExpiry + 2, { phone.snapshot().contains { $0.acceptedAt > badSince } }),
           let bad = phone.snapshot().first(where: { $0.acceptedAt > badSince }) {
            let closed = await waitUntil(1) { phone.isClosed(bad) }
            check("handshake: a wrong hello is closed at once, unanswered",
                  closed && phone.inbox(bad).isEmpty && Date().timeIntervalSince(bad.acceptedAt) < 1.5,
                  String(format: "closed=%@ after %.2fs, inbox %d", closed ? "yes" : "no",
                         Date().timeIntervalSince(bad.acceptedAt), phone.inbox(bad).count))
        } else {
            check("handshake: a wrong hello is closed at once, unanswered", false, "none accepted")
        }

        phone.mode = .honest
        check("handshake: honest tunnels bring the status back to connected",
              await waitUntil(cfg.idleExpiry + 3) { log.current == .connected })

        // Refused Connect: the app is closed. Top-up keeps trying, whatever Connect returned.
        phone.stop()
        check("refused: an attached phone whose app is closed reads appNotOpen",
              await waitUntil(cfg.idleExpiry + 3) { log.current == .appNotOpen })
        let refused1 = (await mux(socketPath, ["MessageType": "FakeStats"]))?["Refused"] as? Int ?? 0
        await sleep(1)
        let refused2 = (await mux(socketPath, ["MessageType": "FakeStats"]))?["Refused"] as? Int ?? 0
        check("refused: the pool keeps retrying", refused2 > refused1, "\(refused1) → \(refused2)")
        phone.start(port: phonePort)
        check("refused: the app back on its port is connected again",
              await waitUntil(4) { log.current == .connected && phone.openVerifiedIdle() >= 1 })

        // Detach closes the device's tunnels and stops connecting.
        _ = await mux(socketPath, ["MessageType": "FakeDetach", "DeviceID": 7])
        check("detach: every tunnel closes", await waitUntil(2) { phone.openCount() == 0 })
        check("detach: status is noDevice", await waitUntil(2) { log.current == .noDevice })
        let c1 = ((await mux(socketPath, ["MessageType": "FakeStats"]))?["ConnectsByDevice"] as? [String: Int])?["7"] ?? 0
        await sleep(1)
        let c2 = ((await mux(socketPath, ["MessageType": "FakeStats"]))?["ConnectsByDevice"] as? [String: Int])?["7"] ?? 0
        check("detach: no Connect after the device left", c1 == c2, "\(c1) → \(c2)")
        bridge.stop()
        server.stop()

        // 6. Into a real CaptureServer: the cable has its own failed-auth throttle key.
        CablePeers.register(localPort: 5555, deviceID: 7)
        check("throttle: a registered cable peer is keyed by its device",
              CaptureServer.cableSourceKey(remotePort: 5555) == "cable:7"
                && CaptureServer.cableSourceKey(remotePort: 5556) == "cable:unregistered")
        CablePeers.unregister(localPort: 5555)

        let session = CaptureSession()
        session.cableBridgeEnabled = false
        let capture = CaptureServer(session: session)
        capture.start()
        guard await waitUntil(5, { session.listenPort != 0 && session.cableListenPort != 0 }) else {
            check("CaptureServer listens on both ports", false); phone.stop(); return finish(results)
        }
        let lanPort = session.listenPort, cablePort = session.cableListenPort
        let realLog = StatusLog()
        let realBridge = USBMuxBridge(config: cfg, targetPort: cablePort, token: session.lanToken) { realLog.set($0) }
        realBridge.start()
        // A phone holding a different pairing refuses every tunnel: the HMAC does not match its key.
        let otherMacMark = realLog.mark
        _ = await mux(socketPath, ["MessageType": "FakeAttach", "DeviceID": 7, "ConnectionType": "USB"])
        await sleep(2)
        check("handshake: a phone paired to another Mac verifies no tunnel and never reads connected",
              phone.openVerifiedIdle() == 0 && (realLog.current == .awaitingPairing || realLog.current == .appNotOpen)
                && !realLog.everSince(otherMacMark, .connected),
              "verified=\(phone.openVerifiedIdle()) status=\(String(describing: realLog.current))")
        _ = await mux(socketPath, ["MessageType": "FakeDetach", "DeviceID": 7])
        phone.token = session.lanToken
        _ = await mux(socketPath, ["MessageType": "FakeAttach", "DeviceID": 7, "ConnectionType": "USB"])
        check("real server: the cable connects", await waitUntil(4) { realLog.current == .connected })
        let good = session.lanToken

        // A refusal sent before the body is read (CaptureServer then closes with it unread, a reset on the
        // loopback leg) must still reach the phone as a 401, not as a dropped connection.
        let bigBody = Data(repeating: 0x5A, count: 2 * 1024 * 1024)
        let bigPost = Data(("POST /photo HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer wrong\r\n"
            + "X-Group: g1\r\nX-Seq: 0\r\nContent-Length: \(bigBody.count)\r\nConnection: close\r\n\r\n").utf8) + bigBody
        let early = statusCode(await throughCable(phone, bigPost))
        check("splice: a 401 sent before the body is read reaches the phone", early == 401, "got \(early ?? -1)")

        // (A) Bad tokens from loopback do not back off the cable.
        var last: Int?
        for _ in 0..<7 { last = statusCode(await httpExchange(port: lanPort, request("/ping", token: "wrong"))) }
        check("throttle: seven bad tokens from loopback are throttled", last == 429, "last \(last ?? -1)")
        CablePeers.lastResolvedKey = nil
        let viaCable = await throughCable(phone, request("/ping", token: good))
        check("throttle: the real splice is keyed by its device, as the bridge registered it",
              CablePeers.lastResolvedKey == "cable:7", CablePeers.lastResolvedKey ?? "nil")
        check("throttle: the cable is not backed off by loopback's failures",
              statusCode(viaCable) == 200, "got \(statusCode(viaCable) ?? -1)")
        check("real server: the cable's /ping reply arrives whole",
              viaCable.map { String(decoding: $0, as: UTF8.self).contains("\"ok\":true") } == true)
        await sleep(Double(CaptureServer.AuthThrottle.baseBackoff) + 0.3)

        // (B) Bad tokens through the cable do not back off loopback.
        last = nil
        for _ in 0..<7 { last = statusCode(await throughCable(phone, request("/ping", token: "wrong"))) }
        check("throttle: seven bad tokens through the cable are throttled", last == 429, "last \(last ?? -1)")
        let viaLoopback = statusCode(await httpExchange(port: lanPort, request("/ping", token: good)))
        check("throttle: loopback is not backed off by the cable's failures", viaLoopback == 200,
              "got \(viaLoopback ?? -1)")

        // (C) The cable listener is loopback only.
        if let ip = LiveCaptureView.primaryIPv4() ?? LiveCaptureView.allIPv4Candidates().first,
           let v4 = IPv4Address(ip) {
            let lan = await httpExchange(host: .ipv4(v4), port: cablePort, request("/ping", token: good), timeout: 3)
            check("cable listener: unreachable on the LAN address", lan == nil || lan?.isEmpty == true, ip)
        } else {
            check("cable listener: unreachable on the LAN address (no LAN address here, not tested)", true)
        }

        realBridge.stop()
        capture.stop()
        phone.stop()
        finish(results)
    }

    private static func finish(_ results: [String]) {
        let passed = !results.isEmpty && results.allSatisfy { $0.hasPrefix("PASS") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let outPath = ProcessInfo.processInfo.environment["USBMUX_TEST_OUT"]
            ?? NSTemporaryDirectory() + "usbmux-test.txt"
        try? report.write(toFile: outPath, atomically: true, encoding: .utf8)
        NSLog("USBMUX DONE: \(passed ? "ALL PASS" : "SOME FAILED") → \(outPath)")
    }
}

@MainActor
extension USBMuxBridgeTestDriver {
    /// Windowless scratch run of the production framed host, loopback socket and CaptureServer.
    @MainActor
    enum AOA {
        nonisolated static var requested: Bool {
            ProcessInfo.processInfo.environment["AOA_TEST_ROOT"] != nil
        }

        static func runIfRequested() {
            let env = ProcessInfo.processInfo.environment
            guard let path = env["AOA_TEST_ROOT"], let backupPath = env["ARCHIVEPROC_TEST_BACKUP_ROOT"] else { return }
            let temp = URL(fileURLWithPath: "/private/tmp", isDirectory: true).resolvingSymlinksInPath()
            let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            let backup = root.appendingPathComponent("backup", isDirectory: true)
            let actualBackup = URL(fileURLWithPath: backupPath, isDirectory: true).resolvingSymlinksInPath()
            guard root.lastPathComponent.hasPrefix("aoa-test."), root.deletingLastPathComponent().path == temp.path,
                  actualBackup.path == backup.path else {
                NSLog("AOA test requires a dedicated scratch backup root")
                return
            }
            Task {
                let report: String
                do {
                    try await exercise()
                    try await exerciseWiFiFinish(root: root)
                    try await exercisePhoneSessionComplete()
                    try await exerciseLANReclassify()
                    try await exerciseLANReclassifyStaged()
                    try await exerciseLANStaleUpload()
                    report = "ALL PASS\nAOA proof, cable receiver, restart hold, interrupted JPEG, manifest refusal, lost receipt and replay, segment marker, fallback zero and Finish gate.\nWi-Fi Finish waits for the last page and files both pages after the phone drains (S-123). An already-drained phone gets the tag card immediately.\nA phone's session-complete, over Wi-Fi or the relay marker, waits for a Wi-Fi heartbeat's pending page (S-222).\nA Wi-Fi reclassification is acknowledged only once the old copy's removal is saved (S-250).\nA page moved off an already-staged segment keeps its staged copy and the status line says so (S-255).\nA late old-group upload cannot return a reclassified page to its old group (S-251).\n"
                } catch {
                    report = "FAILED: \(error)\n"
                }
                try? report.write(to: root.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            }
        }

        private static func exercise() async throws {
            let sender = UUID()
            let session = CaptureSession()
            let token = session.lanToken
            let first = try await listen(session)
            defer { first.stop() }
            let initial = try Phone(port: session.cableListenPort, token: token)
            let ledger = session.incomingFolder.appendingPathComponent("aoa-drain.json")
            let positive = request("POST", "/phone/status", token: token, headers: status(sender, revision: 10, pending: 1))
            // A directory at the scratch ledger path causes the atomic replacement to fail.
            try FileManager.default.createDirectory(at: ledger, withIntermediateDirectories: false)
            try check(try await initial.exchange(positive) == 500 && session.aoaPhonePendingCount == 1,
                      "a failed heartbeat write is refused and holds Finish in memory")
            try FileManager.default.removeItem(at: ledger)
            try check(try await initial.exchange(positive) == 200, "same positive heartbeat durably retried")
            try check(CablePeers.lastResolvedKey?.hasPrefix("aoa:") == true, "AOA receiver peer namespace")
            try check(FileManager.default.fileExists(atPath: ledger.path), "positive heartbeat ack followed durable write")
            initial.host.close()
            first.stop()
            try await wait { session.cableListenPort == 0 }

            let reopened = CaptureSession()
            try check(reopened.incomingFolder == session.incomingFolder && reopened.aoaPhonePendingCount == 1,
                      "restored a hold before the first JPEG")
            try check(reopened.relayPhonePendingCount == 0, "AOA held independently from Drive")
            let server = try await listen(reopened)
            defer { server.stop() }
            let jpeg = try makeJPEG()
            let headers = ["X-Group": "aoa-scratch", "X-Seq": "1", "X-Type": "document", "X-Quality": "Q2",
                           "X-Year": "1968", "X-Month": "7", "X-Device": "Synthetic phone"]
            let photo = request("POST", "/photo", token: token, headers: headers, body: jpeg)
            let interrupted = try Phone(port: reopened.cableListenPort, token: token)
            try interrupted.begin(Data(photo.dropLast(jpeg.count / 2)), finish: false)
            interrupted.host.close()
            try await Task.sleep(for: .milliseconds(25))
            try check(reopened.photos.isEmpty && reopened.aoaPhonePendingCount == 1, "interrupted JPEG never admitted")

            let retry = try Phone(port: reopened.cableListenPort, token: token)
            try check(try await retry.exchange(request("GET", "/ping", token: token)) == 200, "authenticated ping")
            reopened.manifestWriteOverride = { _, _ in false }
            try check(try await retry.exchange(photo) == 500 && reopened.photoRosterNeedsSave, "manifest failure refuses receipt")
            reopened.manifestWriteOverride = nil
            try retry.begin(photo)
            try await wait { !reopened.photoRosterNeedsSave && reopened.photos.count == 1 }
            retry.host.close()   // No subsequent host step delivered the durable receipt to this phone.

            let restarted = try Phone(port: reopened.cableListenPort, token: token)
            try check(try await restarted.exchange(photo) == 200 && reopened.photos.count == 1, "lost receipt replays once")
            guard let received = reopened.photos.first else { throw Failure.check("missing staged JPEG") }
            try check(received.groupId == "aoa-scratch" && received.seq == 1 && received.quality == "Q2"
                        && received.year == 1968 && received.month == 7 && (try Data(contentsOf: received.url)) == jpeg,
                      "staged JPEG and metadata match wire bytes")
            let complete = request("POST", "/segment/complete", token: token, headers: headers)
            reopened.manifestWriteOverride = { _, _ in false }
            try check(try await restarted.exchange(complete) == 500 && reopened.pendingTagGroup == nil,
                      "segment marker refused without manifest")
            reopened.manifestWriteOverride = nil
            try check(try await restarted.exchange(complete) == 200 && reopened.pendingTagGroup?.id == "aoa-scratch",
                      "segment marker retries and exposes one tag card")
            let finish = request("POST", "/session/complete", token: token)
            try check(try await restarted.exchange(finish) == 500, "Finish waits on durable cable hold")
            let legacy = request("POST", "/phone/status", token: token, headers: ["X-Pending": "0"])
            try check(try await restarted.exchange(legacy) == 400 && reopened.aoaPhonePendingCount == 1,
                      "AOA rejects unstructured heartbeat")
            let stale = request("POST", "/phone/status", token: token, headers: status(sender, revision: 9, pending: 0))
            try check(try await direct(port: reopened.listenPort, request: stale) == 200 && reopened.aoaPhonePendingCount == 1,
                      "fallback stale zero preserves hold")
            let zero = request("POST", "/phone/status", token: token, headers: status(sender, revision: 11, pending: 0))
            try check(try await direct(port: reopened.listenPort, request: zero) == 200 && reopened.aoaPhonePendingCount == 0,
                      "same sender's newer fallback zero releases hold")
            try check(try await restarted.exchange(finish) == 200, "Finish accepts drained queue")
            restarted.host.close()
        }

        private static func exerciseWiFiFinish(root: URL) async throws {
            let backup = root.appendingPathComponent("wifi-backup", isDirectory: true)
            let output = root.appendingPathComponent("wifi-output", isDirectory: true)
            let collection = output.appendingPathComponent("Wi-Fi Finish", isDirectory: true)
            try FileManager.default.createDirectory(at: collection, withIntermediateDirectories: true)
            let previousReview = UserDefaults.standard.object(forKey: DefaultsKeys.reviewRotation)
            let previousStub = LiveCaptureProcessor._recoveryTestOCRStub
            setenv("ARCHIVEPROC_TEST_BACKUP_ROOT", backup.path, 1)
            setenv("LIVECAPTURE_TESTOUT", output.path, 1)
            UserDefaults.standard.set(false, forKey: DefaultsKeys.reviewRotation)
            defer {
                setenv("ARCHIVEPROC_TEST_BACKUP_ROOT", root.appendingPathComponent("backup").path, 1)
                unsetenv("LIVECAPTURE_TESTOUT")
                UserDefaults.standard.set(previousReview, forKey: DefaultsKeys.reviewRotation)
                LiveCaptureProcessor._recoveryTestOCRStub = previousStub
            }

            let session = CaptureSession()
            let server = try await listen(session)
            defer { server.stop() }
            let model = LLMModel(id: "test-model", displayName: "Test Model", provider: .gemini,
                                 supportsThinking: false, returnsMd: false,
                                 inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 0)
            let config = SessionProcessingConfig(
                provider: .gemini, model: model, thinkingLevel: .low, apiKey: "",
                taggingMode: .none, rotationMode: .off, mergeDocuments: true, outputDirectory: output,
                customOCRPrompt: "", imageScale: 1, tagVocabulary: [], gateway: nil, outputImageFile: false,
                pdfImageMB: 2, exportedImageMB: 3, textColumns: 1)
            let staging = LiveCaptureProcessor.stagingDir(for: session)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            session._recoveryTestBeginLive(config: config, stagingDir: staging)
            let processor = session.liveProcessor
            defer { processor.cancelPendingFinish() }
            let sender = UUID()
            let group = "wifi-finish"
            let jpeg = try makeJPEG()
            let firstText = "First captured passage."
            let secondText = "Second captured passage."
            func sendPage(_ seq: Int, _ text: String, group: String) async throws {
                LiveCaptureProcessor._recoveryTestOCRStub =
                    OCRResult(text: text, classification: nil, errorMessage: nil, errorCode: nil)
                let photo = request("POST", "/photo", token: session.lanToken,
                                    headers: ["X-Group": group, "X-Seq": String(seq)], body: jpeg)
                try check(try await direct(port: session.listenPort, request: photo) == 200, "Wi-Fi page \(seq) acknowledged")
            }
            func reportPending(_ pending: Int, revision: Int) async throws {
                let heartbeat = request("POST", "/phone/status", token: session.lanToken,
                                        headers: status(sender, revision: revision, pending: pending))
                try check(try await direct(port: session.listenPort, request: heartbeat) == 200,
                          "Wi-Fi heartbeat acknowledged")
            }

            try await sendPage(1, firstText, group: group)
            try await reportPending(1, revision: 1)
            try check(session.phonePendingCount == 1 && session.relayPhonePendingCount == 0
                        && session.aoaPhonePendingCount == 0 && session.pendingTagGroup == nil,
                      "only Wi-Fi has a page pending and the group is open")
            processor.requestFinish()
            let heldBeforePage = processor.pendingFinish && session.pendingTagGroup == nil
                && !session.completedDocGroups.contains(group) && processor.staged.isEmpty
            // Follow the original operator path if Finish offers the card while the second page is still held.
            if session.pendingTagGroup?.id == group {
                try check(session.skipMacTags(groupId: group), "resolve the early tag card")
                try await wait { processor.staged.contains { $0.groupId == group } }
            }

            try await sendPage(2, secondText, group: group)
            let keptOpenUntilZero = processor.pendingFinish && session.phonePendingCount == 1
                && !session.completedDocGroups.contains(group) && session.pendingTagGroup == nil
            let lateNotice = session.statusMessage.contains("late page arrived")
            let secondSource = session.photos.first { $0.groupId == group && $0.seq == 2 }?.url
            let backedUp = secondSource.flatMap { try? Data(contentsOf: $0) } == jpeg
            try await reportPending(0, revision: 2)
            let cardAfterZero = session.pendingTagGroup?.id == group
            if cardAfterZero {
                try check(session.skipMacTags(groupId: group), "resolve the drained group's tag card")
            }
            try await wait { processor.showFinalizeSheet }
            let staged = processor.staged.first { $0.groupId == group }
            let stagedText = staged?.pdfURLs.first.flatMap { PDFDocument(url: $0)?.string } ?? ""
            var drafts = processor.drafts
            try check(drafts.count == 1, "one collection offered at Finish")
            drafts[0].finalName = collection.lastPathComponent
            drafts[0].chosenExisting = collection
            processor.finalize(drafts)
            try await wait { !processor.isFinalizing && processor.finalizeSummary != nil }
            let pdfs = try FileManager.default.contentsOfDirectory(at: collection, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "pdf" }
            let filedText = pdfs.first.flatMap { PDFDocument(url: $0)?.string } ?? ""
            let stagedBoth = staged?.pdfURLs.count == 1 && stagedText.contains(firstText) && stagedText.contains(secondText)
            let filedBoth = pdfs.count == 1 && filedText.contains(firstText) && filedText.contains(secondText)

            // A fresh group with a current zero should surface its card on the Finish tap.
            let drainedGroup = "wifi-already-drained"
            try await sendPage(3, firstText, group: drainedGroup)
            try await reportPending(0, revision: 3)
            processor.requestFinish()
            try check(session.pendingTagGroup?.id == drainedGroup, "already-drained Wi-Fi offers the card immediately")
            try check(heldBeforePage && keptOpenUntilZero && cardAfterZero && !lateNotice && backedUp && stagedBoth && filedBoth,
                      "S-123 Wi-Fi Finish: held=\(heldBeforePage), open until zero=\(keptOpenUntilZero), "
                      + "card after zero=\(cardAfterZero), late page warning=\(lateNotice), backup matches=\(backedUp), "
                      + "staged both=\(stagedBoth), filed both=\(filedBoth), filed first=\(filedText.contains(firstText))")
        }

        /// S-222: `POST /session/complete` and the relay's session-complete marker (`completeRelaySession`) hold an open
        /// group while a direct Wi-Fi heartbeat still reports a page pending, as Finish does, and the phone retries.
        private static func exercisePhoneSessionComplete() async throws {
            let session = CaptureSession()
            let server = try await listen(session)
            defer { server.stop() }
            let sender = UUID()
            let group = "wifi-session-complete"
            let photo = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": group, "X-Seq": "1", "X-Type": "document"], body: try makeJPEG())
            try check(try await direct(port: session.listenPort, request: photo) == 200, "S-222 page 1 acknowledged")
            let pending = request("POST", "/phone/status", token: session.lanToken, headers: status(sender, revision: 1, pending: 1))
            try check(try await direct(port: session.listenPort, request: pending) == 200
                        && session.phonePendingActive && session.relayPhonePendingCount == 0 && session.aoaPhonePendingCount == 0,
                      "S-222 only a Wi-Fi heartbeat holds a page")
            let complete = request("POST", "/session/complete", token: session.lanToken)
            // The scratch backup restores the earlier cable test's open card, so only this group's card is asked about.
            let lanStatus = try await direct(port: session.listenPort, request: complete)
            let lanHeld = lanStatus == 500 && !session.completedDocGroups.contains(group) && session.pendingTagGroup?.id != group
            let relayHeld = !session.completeRelaySession() && !session.completedDocGroups.contains(group)
            try check(lanHeld && relayHeld,
                      "S-222 a phone's session-complete waits for Wi-Fi's pending page: LAN held=\(lanHeld) (\(lanStatus)), relay held=\(relayHeld)")
            let zero = request("POST", "/phone/status", token: session.lanToken, headers: status(sender, revision: 2, pending: 0))
            try check(try await direct(port: session.listenPort, request: zero) == 200 && !session.phonePendingActive,
                      "S-222 the phone drains")
            try check(try await direct(port: session.listenPort, request: complete) == 200
                        && session.completedDocGroups.contains(group),
                      "S-222 the retried session-complete closes the drained group")
        }

        /// S-250: `POST /photo` with `X-Replaces` answers 200 only once the old copy's removal is saved. A failed
        /// roster save answers 500, and the phone's retry of the same request saves the roster.
        private static func exerciseLANReclassify() async throws {
            let session = CaptureSession()
            let server = try await listen(session)
            defer { server.stop() }
            let jpeg = try makeJPEG()
            let old = "lan-reclassify-old", new = "lan-reclassify-new"
            let first = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": old, "X-Seq": "250", "X-Type": "document"], body: jpeg)
            try check(try await direct(port: session.listenPort, request: first) == 200, "S-250 the old group's page is acknowledged")
            guard let oldName = session.photos.first(where: { $0.groupId == old && $0.seq == 250 })?.url.lastPathComponent else {
                throw Failure.check("S-250 the old group's page is in the roster")
            }
            let manifest = session.incomingFolder.appendingPathComponent("manifest.json")
            func savedListsOld() -> Bool {
                (try? Data(contentsOf: manifest)).map { String(decoding: $0, as: UTF8.self).contains(oldName) } ?? false
            }
            let moved = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": new, "X-Seq": "250", "X-Type": "box", "X-Replaces": old], body: jpeg)
            // The new page's save keeps the old name and succeeds; the removal's save drops it and fails.
            session.manifestWriteOverride = { data, _ in String(decoding: data, as: UTF8.self).contains(oldName) }
            let refused = try await direct(port: session.listenPort, request: moved)
            session.manifestWriteOverride = nil
            try check(refused == 500 && session.photoRosterNeedsSave && savedListsOld(),
                      "S-250 an unsaved retirement is not acknowledged: status=\(refused), saved roster lists old=\(savedListsOld())")
            try check(try await direct(port: session.listenPort, request: moved) == 200 && !session.photoRosterNeedsSave
                        && !savedListsOld()
                        && session.photos.filter { $0.seq == 250 }.map(\.groupId) == [new],
                      "S-250 the phone's retry saves the retirement and is acknowledged")
        }

        /// S-255: a page moved off a Live segment that is already staged keeps its old copy there (removing a staged
        /// segment's source would corrupt staging). The reply stays 200, and the status line says so, as Remove Photo does.
        private static func exerciseLANReclassifyStaged() async throws {
            let session = CaptureSession()
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("APStaging-s255-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            LiveCaptureProcessor._recoveryTestOCRStub =
                OCRResult(text: "stub page text", classification: nil, errorMessage: nil, errorCode: nil)
            defer { LiveCaptureProcessor._recoveryTestOCRStub = nil; LiveCaptureProcessor._recoveryTestOCRStarts = [] }
            let model = LLMModel(id: "test-model", displayName: "Test Model", provider: .gemini, supportsThinking: false,
                                 returnsMd: false, inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 0)
            session._recoveryTestBeginLive(
                config: SessionProcessingConfig(
                    provider: .gemini, model: model, thinkingLevel: .low, apiKey: "", taggingMode: .human,
                    rotationMode: .off, mergeDocuments: false, outputDirectory: staging.appendingPathComponent("out"),
                    customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [], gateway: nil, outputImageFile: false,
                    pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1),
                stagingDir: staging)
            let server = try await listen(session)
            defer { server.stop() }
            let jpeg = try makeJPEG()
            let old = "lan-staged-old", new = "lan-staged-new"
            let first = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": old, "X-Seq": "255", "X-Type": "document"], body: jpeg)
            try check(try await direct(port: session.listenPort, request: first) == 200, "S-255 the old group's page is acknowledged")
            session.liveProcessor._testMarkFinalized(old)
            session.statusMessage = "Idle"
            let moved = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": new, "X-Seq": "255", "X-Type": "document", "X-Replaces": old], body: jpeg)
            let status = try await direct(port: session.listenPort, request: moved)
            let groups = session.photos.filter { $0.seq == 255 }.map(\.groupId).sorted()
            try check(status == 200 && groups == [new, old] && session.statusMessage.contains("already staged"),
                      "S-255 a kept staged copy is reported: status=\(status), groups=\(groups), message=\(session.statusMessage)")
        }

        /// S-251: an old-group upload the phone gave up on can finish after the replacing `X-Replaces` request. The late
        /// copy is refused, so the page stays only in its new group.
        private static func exerciseLANStaleUpload() async throws {
            let session = CaptureSession()
            let server = try await listen(session)
            defer { server.stop() }
            let jpeg = try makeJPEG()
            let old = "lan-stale-old", new = "lan-stale-new"
            let stale = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": old, "X-Seq": "251", "X-Type": "document"], body: jpeg)
            let split = stale.count - jpeg.count / 2
            let late = try AOASocket(port: session.listenPort, peer: UUID().uuidString)
            defer { late.close() }
            guard try late.write(stale.subdata(in: 0..<split)) == split else { throw Failure.check("short stale write") }
            // The phone times out, the operator reclassifies, and the replacement reaches the Mac first.
            let moved = request("POST", "/photo", token: session.lanToken,
                                headers: ["X-Group": new, "X-Seq": "251", "X-Type": "box", "X-Replaces": old], body: jpeg)
            try check(try await direct(port: session.listenPort, request: moved) == 200, "S-251 the replacement is acknowledged")
            let rest = stale.subdata(in: split..<stale.count)
            guard try late.write(rest) == rest.count else { throw Failure.check("short stale write") }
            late.finishWriting()
            let status = try await replyStatus(late)
            let groups = session.photos.filter { $0.seq == 251 }.map(\.groupId)
            try check(status == 409 && groups == [new],
                      "S-251 the late old-group copy is refused: status=\(status), groups=\(groups)")
        }

        private static func listen(_ session: CaptureSession) async throws -> CaptureServer {
            session.cableBridgeEnabled = false
            session.beginStageSessionForTest()
            let server = CaptureServer(session: session)
            server.start()
            do { try await wait { session.listenPort != 0 && session.cableListenPort != 0 } }
            catch { server.stop(); throw error }
            return server
        }

        private static func status(_ sender: UUID, revision: Int, pending: Int) -> [String: String] {
            ["X-Phone-Sender": sender.uuidString, "X-Phone-Status-Revision": "\(revision)", "X-Pending": "\(pending)"]
        }

        private static func request(_ method: String, _ route: String, token: String,
                                    headers: [String: String] = [:], body: Data = Data()) -> Data {
            var head = "\(method) \(route) HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer \(token)\r\n"
            for (name, value) in headers { head += "\(name): \(value)\r\n" }
            head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            return Data(head.utf8) + body
        }

        private static func makeJPEG() throws -> Data {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8,
                samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let bytes = bitmap.bitmapData else { throw Failure.check("prepare JPEG fixture") }
            bytes.update(repeating: 0x8b, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            guard let jpeg = bitmap.representation(using: .jpeg, properties: [:]) else { throw Failure.check("encode JPEG fixture") }
            return jpeg
        }

        private static func direct(port: UInt16, request: Data) async throws -> Int {
            let socket = try AOASocket(port: port, peer: UUID().uuidString)
            defer { socket.close() }
            guard try socket.write(request) == request.count else { throw Failure.check("short local fallback write") }
            socket.finishWriting()
            return try await replyStatus(socket)
        }

        private static func replyStatus(_ socket: AOASocket) async throws -> Int {
            var response = Data()
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while ContinuousClock.now < deadline {
                if let next = try socket.read() {
                    if next.isEmpty { return try responseStatus(response) }
                    response.append(next)
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            throw Failure.check("fallback response timed out")
        }

        private static func responseStatus(_ bytes: Data) throws -> Int {
            guard let separator = bytes.range(of: Data("\r\n\r\n".utf8)),
                  let head = String(data: bytes[..<separator.lowerBound], encoding: .utf8),
                  let first = head.components(separatedBy: "\r\n").first,
                  let code = first.split(separator: " ").dropFirst().first.flatMap({ Int($0) }),
                  let length = head.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length: ") }),
                  Int(length.dropFirst("content-length: ".count)) == bytes.count - separator.upperBound else {
                throw Failure.check("incomplete receiver reply")
            }
            return code
        }

        private static func wait(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            try check(condition(), "receiver did not reach expected state")
        }

        private static func check(_ condition: Bool, _ message: String) throws {
            if !condition { throw Failure.check(message) }
        }

        private enum Failure: Error { case check(String) }

        private final class MockBulk: AOABulkIO {
            var toHost = Data()
            var toPhone = Data()
            func read() throws -> Data { defer { toHost.removeAll() }; return toHost }
            func write(_ record: Data) throws { toPhone.append(record) }
        }

        @MainActor
        private final class Phone {
            let host: AOAHostLink
            private let bulk = MockBulk()
            private let decoder = AOAFrame.Decoder()
            private let keys: AOAKeys
            private var id: UInt32 = 0

            init(port: UInt16, token: String) throws {
                let phone = Data(UUID().uuidString.utf8.prefix(32))
                let mac = Data(UUID().uuidString.utf8.prefix(32))
                let peer = UUID().uuidString
                keys = AOAKeys(token: token, phone: phone, mac: mac)
                host = AOAHostLink(token: token, challenge: { mac }) { try AOASocket(port: port, peer: peer) }
                bulk.toHost = try AOAFrame(.clientHello, 0, phone).encode()
                try host.step(bulk)
                try decode()
                guard let hello = try decoder.next(), hello.kind == .serverHello,
                      keys.verify(Data(hello.body.suffix(32)), mac: true) else { throw Failure.check("Mac proof") }
                bulk.toHost = try AOAFrame(.clientProof, 0, keys.proof(mac: false)).encode()
                try host.step(bulk)
                try decode()
                guard try decoder.next(cipher: keys.macToPhone) == AOAFrame(.ready) else { throw Failure.check("READY") }
            }

            func begin(_ bytes: Data, finish: Bool = true) throws {
                try check(bytes.count < AOAFrame.chunkSize, "fixture fits a single USB record")
                id = id == 0 ? 1 : id + 2
                try send(AOAFrame(.open, id))
                try send(AOAFrame(.data, id, bytes))
                if finish { try send(AOAFrame(.fin, id)) }
                try host.step(bulk)
            }

            func exchange(_ request: Data) async throws -> Int {
                try begin(request)
                var response = Data()
                let deadline = ContinuousClock.now.advanced(by: .seconds(4))
                while ContinuousClock.now < deadline {
                    try host.step(bulk)
                    try decode()
                    while let frame = try decoder.next(cipher: keys.macToPhone) {
                        try check(frame.stream == id, "reply matches request stream")
                        switch frame.kind {
                        case .data:
                            response.append(frame.body)
                            try send(AOAFrame(.credit, id, Data([1])))
                        case .fin:
                            return try responseStatus(response)
                        case .credit: break
                        default: throw Failure.check("unexpected receiver frame")
                        }
                    }
                    try await Task.sleep(for: .milliseconds(5))
                }
                throw Failure.check("cable response timed out")
            }

            private func decode() throws {
                defer { bulk.toPhone.removeAll() }
                try decoder.append(bulk.toPhone)
            }

            private func send(_ frame: AOAFrame) throws { bulk.toHost.append(try frame.encode(cipher: keys.phoneToMac)) }
        }
    }
}
#endif
