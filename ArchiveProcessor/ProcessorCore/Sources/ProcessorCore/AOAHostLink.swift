import CryptoKit
import Foundation

/// One owner invokes these methods serially. The bulk adapter returns each complete transfer or
/// throws, and the socket adapter exposes nonblocking partial writes and half-closes.
public protocol AOABulkIO: AnyObject {
    func read() throws -> Data
    func write(_ record: Data) throws
}

public protocol AOALoopbackIO: AnyObject {
    func write(_ data: Data) throws -> Int
    func finishWriting()
    /// An empty chunk indicates EOF. Nil indicates that no data is currently available.
    func read() throws -> Data?
    func close()
}

public final class AOAHostLink {
    private final class Stream {
        let socket: AOALoopbackIO
        let opened = ContinuousClock.now
        var request: [Data] = []
        var requestCredits = AOAFrame.credits
        var responseCredits = AOAFrame.credits
        var phoneFinished = false
        var requestFinished = false
        var requestSinkClosed = false
        var responseFinished = false
        var response = ResponseBoundary()

        init(_ socket: AOALoopbackIO) { self.socket = socket }
        deinit { socket.close() }
    }

    private enum Handshake { case idle, proof(AOAKeys), ready(AOAKeys) }
    private var handshake = Handshake.idle
    private var handshakeSince: ContinuousClock.Instant?
    private var partialSince: ContinuousClock.Instant?
    private var decoder = AOAFrame.Decoder()
    private var streams: [UInt32: Stream] = [:]
    private var newestID: UInt32 = 0
    private let token: String
    private let challenge: () -> Data
    private let connect: () throws -> AOALoopbackIO
    public private(set) var authenticated = false

    public init(token: String, challenge: @escaping () -> Data = {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }, connect: @escaping () throws -> AOALoopbackIO) {
        self.token = token
        self.challenge = challenge
        self.connect = connect
    }

    public func step(_ io: AOABulkIO) throws {
        do {
            let bytes = try io.read()
            let now = ContinuousClock.now
            if [partialSince, handshakeSince].compactMap({ $0 }).contains(where: { $0.duration(to: now) >= .seconds(5) }) {
                throw AOAError.timeout
            }
            try decoder.append(bytes)
            var madeProgress = false
            while let frame = try decoder.next(cipher: receiveCipher) {
                madeProgress = true
                try receive(frame, io)
            }
            if !decoder.hasPartialRecord {
                partialSince = nil
            } else if partialSince == nil || madeProgress {
                partialSince = .now
            }
            // Service one reply chunk per stream per turn. The small control response can bypass
            // a photo whose socket or credits are stalled.
            for id in streams.keys.sorted(by: >) {
                guard let stream = streams[id], stream.opened.duration(to: now) < .seconds(30) else {
                    throw AOAError.timeout
                }
                try service(id, stream, io)
            }
        } catch {
            close()
            throw error
        }
    }

    public func close() {
        streams.removeAll()
        handshake = .idle
        handshakeSince = nil
        partialSince = nil
        newestID = 0
        decoder = .init()
        authenticated = false
    }

    private var receiveCipher: AOAFrame.Cipher? {
        if case let .ready(keys) = handshake { return keys.phoneToMac }
        return nil
    }

    private func send(_ frame: AOAFrame, _ io: AOABulkIO) throws {
        guard case let .ready(keys) = handshake else { throw AOAError.authentication }
        try io.write(frame.encode(cipher: keys.macToPhone))
    }

    private func receive(_ frame: AOAFrame, _ io: AOABulkIO) throws {
        switch handshake {
        case .idle:
            guard frame.kind == .clientHello else { throw AOAError.authentication }
            handshakeSince = .now
            let mac = challenge()
            let keys = AOAKeys(token: token, phone: frame.body, mac: mac)
            try io.write(AOAFrame(.serverHello, 0, mac + keys.proof(mac: true)).encode())
            handshake = .proof(keys)
        case let .proof(keys):
            guard frame.kind == .clientProof, keys.verify(frame.body, mac: false) else { throw AOAError.authentication }
            handshake = .ready(keys)
            try send(AOAFrame(.ready), io)
            handshakeSince = nil
            authenticated = true
        case .ready:
            try receiveStream(frame)
        }
    }

    private func receiveStream(_ frame: AOAFrame) throws {
        let id = frame.stream
        if frame.kind == .open {
            let expected = newestID == 0 ? 1 : UInt64(newestID) + 2
            guard UInt64(id) == expected, streams.count < 2 else { throw AOAError.stream }
            streams[id] = try Stream(connect())
            newestID = id
            return
        }
        guard let stream = streams[id] else {
            if frame.kind == .credit, id <= newestID { return }
            throw AOAError.stream
        }
        switch frame.kind {
        case .data:
            guard !stream.phoneFinished, stream.requestCredits > 0 else { throw AOAError.stream }
            stream.requestCredits -= 1
            stream.request.append(frame.body)
        case .fin:
            guard !stream.phoneFinished else { throw AOAError.stream }
            stream.phoneFinished = true
        case .credit:
            guard stream.responseCredits < AOAFrame.credits else { throw AOAError.stream }
            stream.responseCredits += 1
        default:
            throw AOAError.stream
        }
    }

    private func service(_ id: UInt32, _ stream: Stream, _ io: AOABulkIO) throws {
        if !stream.responseFinished, stream.responseCredits > 0, let reply = try stream.socket.read() {
            if reply.isEmpty {
                guard stream.response.complete else { throw AOAError.disconnected }
                try send(AOAFrame(.fin, id), io)
                stream.responseFinished = true
            } else {
                try stream.response.received(reply)
                try send(AOAFrame(.data, id, reply), io)
                stream.responseCredits -= 1
            }
        }
        if let next = stream.request.first {
            let written: Int
            if stream.responseFinished || stream.requestSinkClosed {
                written = next.count
            } else {
                do {
                    written = try stream.socket.write(next)
                } catch {
                    // Allow the reply direction to deliver an early complete HTTP error even
                    // when the receiver closed with unread request bytes. The phone verifies it.
                    stream.requestSinkClosed = true
                    written = next.count
                }
            }
            if written == next.count {
                stream.request.removeFirst()
                try send(AOAFrame(.credit, id, Data([1])), io)
                stream.requestCredits += 1
            } else if written > 0 {
                stream.request[0] = Data(next.dropFirst(written))
            }
        }
        if stream.phoneFinished, stream.request.isEmpty, !stream.requestFinished {
            stream.socket.finishWriting()
            stream.requestFinished = true
        }
        if stream.requestFinished, stream.responseFinished { streams[id] = nil }
    }
}


/// Verify the response boundary before a loopback EOF becomes a wire FIN. The phone independently
/// validates the status and complete response before it grants any receipt.
private struct ResponseBoundary {
    private var header = Data()
    private var remaining: Int?
    private static let separator = Data([13, 10, 13, 10])
    var complete: Bool { remaining == 0 }

    mutating func received(_ data: Data) throws {
        if let remaining {
            guard data.count <= remaining else { throw AOAError.framing }
            self.remaining = remaining - data.count
            return
        }
        header.append(data)
        guard let end = header.range(of: Self.separator) else {
            guard header.count <= 16_384 else { throw AOAError.framing }
            return
        }
        guard end.lowerBound <= 16_384,
              let text = String(data: header[..<end.lowerBound], encoding: .utf8)
        else { throw AOAError.framing }
        let lines = text.components(separatedBy: "\r\n")
        guard lines.first?.hasPrefix("HTTP/1.1 ") == true else { throw AOAError.framing }
        var length: Int?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw AOAError.framing }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0].lowercased() {
            case "content-length":
                guard length == nil, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let count = Int(value), count <= 65_536 else { throw AOAError.framing }
                length = count
            case "transfer-encoding":
                guard value.lowercased() == "identity" else { throw AOAError.framing }
            default: break
            }
        }
        let buffered = header.count - end.upperBound
        guard let length, buffered <= length else { throw AOAError.framing }
        remaining = length - buffered
        header = Data()
    }
}
