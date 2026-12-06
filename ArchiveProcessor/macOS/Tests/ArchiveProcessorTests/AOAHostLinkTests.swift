#if DEBUG
import Foundation
import ProcessorCore
import XCTest

final class AOAHostLinkTests: XCTestCase {
    private let token = (0..<32).map { String($0, radix: 36) }.joined()
    private let phone = Data((0..<32).map(UInt8.init))
    private let mac = Data((32..<64).map(UInt8.init))

    func testBothAccessoryVersionsUseExactControlSetupAndIdentity() throws {
        for version in [UInt8(1), 2] {
            var setup: [[UInt16]] = []
            var data: [[UInt8]] = []
            try AOANegotiation.switchMode { type, request, index, bytes in
                setup.append([UInt16(type), UInt16(request), index])
                data.append(bytes)
                if request == 51 { bytes = [version, 0] }
                return bytes.count
            }
            XCTAssertEqual(setup, [
                [0xc0, 51, 0], [0x40, 52, 0], [0x40, 52, 1], [0x40, 52, 2],
                [0x40, 52, 3], [0x40, 52, 5], [0x40, 53, 0]
            ])
            XCTAssertEqual(data, [[0, 0]] + [
                "Archive Suite", "Archive Capture", "Archive Processor Live Capture", "1", "archive-capture"
            ].map { Array($0.utf8) + [0] } + [[]])
        }
    }

    func testNegotiationStopsAtStallShortTransferAndUnknownVersion() {
        for (version, shortRequest) in [(0, 0), (2, 51), (2, 52), (2, 53)] {
            var requests: [UInt8] = []
            XCTAssertThrowsError(try AOANegotiation.switchMode { _, request, _, bytes in
                requests.append(request)
                if request == 51 { bytes = [UInt8(version), 0] }
                guard request != UInt8(shortRequest) else { return request == 53 ? 1 : bytes.count - 1 }
                return bytes.count
            })
            XCTAssertEqual(requests.last, shortRequest == 0 ? 51 : UInt8(shortRequest))
            XCTAssertEqual(requests.count, shortRequest == 52 ? 2 : shortRequest == 53 ? 7 : 1)
        }
        var requests: [UInt8] = []
        XCTAssertThrowsError(try AOANegotiation.switchMode { _, request, _, _ in
            requests.append(request)
            throw AOAError.disconnected
        })
        XCTAssertEqual(requests, [51])
    }

    func testSharedProofsAndSealedRecords() throws {
        let host = AOAKeys(token: token, phone: phone, mac: mac)
        let client = AOAKeys(token: token, phone: phone, mac: mac)
        XCTAssertEqual(host.proof(mac: true), hex("1b1c2cbbe12be4e22fddd71ef53d65b6d0f245567cbedcaf2189e3038b3494e8"))
        XCTAssertEqual(client.proof(mac: false), hex("60db1ff5ba87266541b4ceae46998d8a2d354d4caeb838de02b22c1750c54cfd"))
        XCTAssertTrue(client.verify(host.proof(mac: true), mac: true))
        XCTAssertFalse(client.verify(host.proof(mac: true), mac: false))

        let ready = try AOAFrame(.ready).encode(cipher: host.macToPhone)
        XCTAssertEqual(ready, hex("4143414f01040000000000000000001009fb60538c30cbfec7d5ef3c46fcdb6d00"))
        let open = try AOAFrame(.open, 1).encode(cipher: client.phoneToMac)
        XCTAssertEqual(open, hex("4143414f011000000000000100000010959b675c98867c424ff702b15ed73f1a00"))

        let decoder = AOAFrame.Decoder()
        let readSplit = 13
        try decoder.append(Data(open.prefix(readSplit)))
        XCTAssertNil(try decoder.next(cipher: host.phoneToMac))
        XCTAssertTrue(decoder.hasPartialRecord)
        let payload = Data(repeating: 0x8d, count: AOAFrame.chunkSize)
        let dataFrame = AOAFrame(.data, 1, payload)
        let dataWire = try dataFrame.encode(cipher: client.phoneToMac)
        XCTAssertEqual(dataWire.count, 16 + AOAFrame.chunkSize + 16 + 1)
        try decoder.append(Data(open.dropFirst(readSplit)) + dataWire)
        XCTAssertEqual(try decoder.next(cipher: host.phoneToMac), AOAFrame(.open, 1))
        XCTAssertEqual(try decoder.next(cipher: host.phoneToMac), dataFrame)
        XCTAssertFalse(decoder.hasPartialRecord)
    }

    func testRejectMalformedHeadersAndPaddingAndNeverResynchronize() throws {
        let wire = try AOAFrame(.clientHello, 0, phone).encode()
        let mutations: [(Int, UInt8)] = [
            (0, 0), (4, 2), (5, 0xff), (6, 1), (11, 1), (12, 1), (15, 31), (wire.count - 1, 1)
        ]
        for (index, replacement) in mutations {
            var invalid = wire
            invalid[index] = replacement
            let decoder = AOAFrame.Decoder()
            try decoder.append(invalid + wire)
            XCTAssertThrowsError(try decoder.next(), "accepted changed byte at offset \(index)")
            XCTAssertThrowsError(try decoder.next(), "resynchronized after malformed header")
        }
        XCTAssertThrowsError(try AOAFrame(.open, 2).encode(cipher: keys().phoneToMac))
        XCTAssertThrowsError(try AOAFrame(.data, 1, Data()).encode(cipher: keys().phoneToMac))
        XCTAssertThrowsError(try AOAFrame(.credit, 1, Data([2])).encode(cipher: keys().phoneToMac))
        XCTAssertThrowsError(try AOAFrame(.data, 1, Data(repeating: 0, count: AOAFrame.chunkSize + 1))
            .encode(cipher: keys().phoneToMac))
    }

    func testRejectReplayTamperedHTTPAndForgedSuccess() throws {
        let client = keys()
        let host = keys()
        let decoder = AOAFrame.Decoder()
        let frame = try AOAFrame(.data, 1, Data("synthetic request".utf8)).encode(cipher: client.phoneToMac)
        try decoder.append(frame)
        XCTAssertNotNil(try decoder.next(cipher: host.phoneToMac))
        try decoder.append(frame)
        XCTAssertThrowsError(try decoder.next(cipher: host.phoneToMac))

        let response = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}".utf8)
        let responseWire = try AOAFrame(.data, 1, response).encode(cipher: host.macToPhone)
        for index in [5, 11, 16, 16 + response.count] {
            var tampered = responseWire
            tampered[index] ^= 0x02
            let receiver = AOAFrame.Decoder()
            try receiver.append(tampered)
            XCTAssertThrowsError(try receiver.next(cipher: keys().macToPhone))
        }
        let wrongQR = AOAFrame.Decoder()
        try wrongQR.append(responseWire)
        XCTAssertThrowsError(try wrongQR.next(cipher: keys(token: "wrong QR").macToPhone))
    }

    func testNeverDialBeforeMatchingProofAndRejectProofFromPreviousAttachment() throws {
        let bulk = Bulk()
        var dials = 0
        var challenge = mac
        let link = AOAHostLink(token: token, challenge: { challenge }) {
            dials += 1
            return Socket()
        }
        let oldProof = keys().proof(mac: false)
        try bulk.feed(AOAFrame(.clientHello, 0, phone))
        try link.step(bulk)
        XCTAssertFalse(link.authenticated)
        XCTAssertEqual(dials, 0)
        try bulk.feed(AOAFrame(.clientProof, 0, keys(token: "wrong QR").proof(mac: false)))
        XCTAssertThrowsError(try link.step(bulk))
        XCTAssertEqual(dials, 0)

        challenge = Data(repeating: 0xaf, count: 32)
        try bulk.feed(AOAFrame(.clientHello, 0, phone))
        try link.step(bulk)
        try bulk.feed(AOAFrame(.clientProof, 0, oldProof))
        XCTAssertThrowsError(try link.step(bulk))
        XCTAssertFalse(link.authenticated)
        XCTAssertEqual(dials, 0)
    }

    func testBackpressuredPhotoCannotBlockControlAndHalfClosesAfterWritingBody() throws {
        let photo = Socket()
        photo.writeLimit = 0
        let control = Socket()
        let ok = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}".utf8)
        control.replyOnFinish = ok
        let link = HostFixture(token: token, phone: phone, mac: mac, sockets: [photo, control])
        try link.pair()

        let request = Data("POST /photo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4\r\n\r\n".utf8)
        let chunks = [request, Data([0xff, 0xd8]), Data([0xff]), Data([0xd9])]
        try link.send([AOAFrame(.open, 1)] + chunks.map { AOAFrame(.data, 1, $0) } + [AOAFrame(.fin, 1)])
        XCTAssertTrue(try link.received().isEmpty, "no credits while a sink is stalled")
        XCTAssertEqual(photo.requests, Data())
        XCTAssertEqual(photo.finishedCount, 0)

        let ping = Data("GET /ping HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8)
        try link.send([AOAFrame(.open, 3), AOAFrame(.data, 3, ping), AOAFrame(.fin, 3)])
        XCTAssertEqual(control.requests, ping)
        XCTAssertEqual(control.finishedCount, 1)
        XCTAssertEqual(try link.received(), [credit(3)])
        try link.send([])
        try link.send([])
        XCTAssertEqual(try link.received(), [AOAFrame(.data, 3, ok), AOAFrame(.fin, 3)])
        XCTAssertEqual(control.closeCount, 1)
        try link.send([credit(3)])
        XCTAssertTrue(link.host.authenticated, "accept a credit returned after the stream retires")

        photo.writeLimit = 5
        for _ in 0..<(request.count / 5 + 6) { try link.send([]) }
        XCTAssertEqual(photo.requests, chunks.reduce(Data(), +))
        XCTAssertEqual(photo.finishedCount, 1)
        XCTAssertEqual(try link.received(), Array(repeating: credit(1), count: 4))
        XCTAssertEqual(photo.closeCount, 0)
        link.host.close()
        XCTAssertEqual(photo.closeCount, 1)
    }

    func testEarlyRejectionRetiresBothDirectionsAndDrainsResidualBody() throws {
        for status in ["401 Unauthorized", "413 Payload Too Large"] {
            let socket = Socket()
            let link = HostFixture(token: token, phone: phone, mac: mac, sockets: [socket])
            try link.pair()
            let head = Data("POST /photo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 8000\r\n\r\n".utf8)
            try link.send([AOAFrame(.open, 1), AOAFrame(.data, 1, head)])
            XCTAssertEqual(try link.received(), [credit(1)])
            let reply = Data("HTTP/1.1 \(status)\r\nContent-Length: 2\r\n\r\n{}".utf8)
            socket.reads = [reply, Data()]
            socket.writeError = true

            let residual = AOAFrame(.data, 1, Data(repeating: 0xa3, count: 4096))
            try link.send([residual])
            XCTAssertEqual(try link.received(), [AOAFrame(.data, 1, reply), credit(1)])
            try link.send([AOAFrame(.fin, 1)])
            XCTAssertEqual(try link.received(), [AOAFrame(.fin, 1)])
            XCTAssertEqual(socket.requests, head)
            XCTAssertEqual(socket.finishedCount, 1)
            XCTAssertEqual(socket.closeCount, 1)
        }
    }

    func testFirstStreamCannotSkipOpeningID() throws {
        let socket = Socket()
        let link = HostFixture(token: token, phone: phone, mac: mac, sockets: [socket])
        try link.pair()
        XCTAssertThrowsError(try link.send([AOAFrame(.open, 3)]))
        XCTAssertFalse(link.host.authenticated)
        XCTAssertEqual(socket.closeCount, 0, "reject the invalid stream ID before dialing")
    }

    func testInboundCreditAndConcurrentStreamLimitsCloseTheAttachment() throws {
        let data = AOAFrame(.data, 1, Data([1]))
        for frames in [
            [AOAFrame(.open, 1)] + Array(repeating: data, count: AOAFrame.credits + 1),
            [AOAFrame(.open, 1), credit(1)],
            [AOAFrame(.open, 1), AOAFrame(.fin, 1), AOAFrame(.fin, 1)],
            [AOAFrame(.open, 1), AOAFrame(.fin, 1), data],
            [AOAFrame(.open, 1), AOAFrame(.open, 3), AOAFrame(.open, 5)]
        ] {
            let first = Socket()
            first.writeLimit = 0
            let second = Socket()
            let link = HostFixture(token: token, phone: phone, mac: mac, sockets: [first, second])
            try link.pair()
            XCTAssertThrowsError(try link.send(frames), "accepted \(frames.map(\.kind))")
            XCTAssertFalse(link.host.authenticated)
            XCTAssertEqual(first.closeCount, 1)
            XCTAssertTrue(try link.received().isEmpty)
        }
    }

    func testResponseCreditBoundsAndFailedBulkWriteClosesBothSockets() throws {
        let photo = Socket()
        let control = Socket()
        let chunk = Data([0xca])
        photo.reads = Array(repeating: chunk, count: AOAFrame.credits + 1)
        let link = HostFixture(token: token, phone: phone, mac: mac, sockets: [photo, control])
        try link.pair()
        try link.send([AOAFrame(.open, 1), AOAFrame(.open, 3)])
        for _ in 0..<AOAFrame.credits { try link.send([]) }
        XCTAssertEqual(try link.received(), Array(repeating: AOAFrame(.data, 1, chunk), count: AOAFrame.credits))
        XCTAssertEqual(photo.reads, [chunk], "do not read past response credits")
        link.bulk.failWrite = true
        XCTAssertThrowsError(try link.send([credit(1)]))
        XCTAssertFalse(link.host.authenticated)
        XCTAssertEqual(photo.closeCount, 1)
        XCTAssertEqual(control.closeCount, 1)
    }

    func testLoopbackEOFRequiresCompleteHTTPAndClosesConcurrentStreams() throws {
        let malformed = [
            "HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\n{}",
            "HTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\n{}",
            "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\n{}",
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 2\r\n\r\n{}",
        ]
        for reply in malformed {
            let photo = Socket()
            let control = Socket()
            let link = HostFixture(token: token, phone: phone, mac: mac, sockets: [photo, control])
            try link.pair()
            try link.send([AOAFrame(.open, 1), AOAFrame(.open, 3)])
            photo.reads = [Data(reply.utf8), Data()]
            XCTAssertThrowsError(try { try link.send([]); try link.send([]) }())
            XCTAssertFalse(link.host.authenticated)
            XCTAssertEqual(photo.closeCount, 1)
            XCTAssertEqual(control.closeCount, 1)
        }
    }

    func testDrainLedgerPersistsSenderHoldsAndRejectsStaleZeros() throws {
        let sender = UUID()
        let other = UUID()
        var ledger = AOADrainLedger()
        ledger.report(sender: sender, revision: 10, pending: 2, viaAOA: false, knownRevision: 0)
        XCTAssertEqual(ledger.pendingCount, 0, "direct traffic alone does not create a durable AOA hold")
        ledger.report(sender: sender, revision: 11, pending: 3, viaAOA: true, knownRevision: 10)
        let stored = try JSONEncoder().encode(ledger)
        ledger = try JSONDecoder().decode(AOADrainLedger.self, from: stored)
        ledger.report(sender: other, revision: 99, pending: 0, viaAOA: false, knownRevision: 0)
        ledger.report(sender: sender, revision: 10, pending: 0, viaAOA: false, knownRevision: 11)
        ledger.report(sender: sender, revision: 11, pending: 0, viaAOA: true, knownRevision: 11)
        XCTAssertEqual(ledger.pendingCount, 3)
        ledger.report(sender: sender, revision: 12, pending: 0, viaAOA: false, knownRevision: 11)
        ledger.report(sender: sender, revision: 11, pending: 3, viaAOA: true, knownRevision: 11)
        XCTAssertEqual(ledger.pendingCount, 0, "late cable traffic cannot re-arm a cleared hold")
        ledger.report(sender: sender, revision: 13, pending: 1, viaAOA: true, knownRevision: 12)
        XCTAssertEqual(ledger.pendingCount, 1)
        XCTAssertEqual(ledger.clearingHolds().pendingCount, 0)
    }

    private func keys(token: String? = nil) -> AOAKeys { .init(token: token ?? self.token, phone: phone, mac: mac) }
    private func credit(_ stream: UInt32) -> AOAFrame { AOAFrame(.credit, stream, Data([1])) }

    private func hex(_ text: String) -> Data {
        let characters = Array(text)
        return Data(stride(from: 0, to: characters.count, by: 2).map {
            UInt8(String(characters[$0...$0 + 1]), radix: 16)!
        })
    }
}

private final class Bulk: AOABulkIO {
    var incoming = Data()
    var outgoing: [Data] = []
    var failWrite = false

    func read() throws -> Data {
        defer { incoming.removeAll() }
        return incoming
    }

    func write(_ record: Data) throws {
        guard !failWrite else { throw AOAError.disconnected }
        outgoing.append(record)
    }

    func feed(_ frame: AOAFrame, cipher: AOAFrame.Cipher? = nil) throws {
        incoming.append(try frame.encode(cipher: cipher))
    }
}

private final class Socket: AOALoopbackIO {
    var requests = Data()
    var reads: [Data] = []
    var replyOnFinish: Data?
    var finishedCount = 0
    var closeCount = 0
    var writeLimit = Int.max
    var writeError = false

    func write(_ data: Data) throws -> Int {
        if writeError { throw AOAError.disconnected }
        let length = min(writeLimit, data.count)
        requests.append(data.prefix(length))
        return length
    }

    func finishWriting() {
        finishedCount += 1
        if let replyOnFinish { reads = [replyOnFinish, Data()] }
    }

    func read() throws -> Data? { reads.isEmpty ? nil : reads.removeFirst() }
    func close() { closeCount += 1 }
}

private final class HostFixture {
    let bulk = Bulk()
    let host: AOAHostLink
    private let challenge: Data
    private let keys: AOAKeys

    init(token: String, phone: Data, mac: Data, sockets: [Socket]) {
        challenge = phone
        keys = AOAKeys(token: token, phone: phone, mac: mac)
        var sockets = sockets
        host = AOAHostLink(token: token, challenge: { mac }) {
            guard !sockets.isEmpty else { throw AOAError.disconnected }
            return sockets.removeFirst()
        }
    }

    func pair() throws {
        try bulk.feed(AOAFrame(.clientHello, 0, challenge))
        try host.step(bulk)
        let hello = AOAFrame.Decoder()
        for record in bulk.outgoing { try hello.append(record) }
        let reply = try XCTUnwrap(hello.next())
        XCTAssertEqual(reply.kind, .serverHello)
        XCTAssertTrue(keys.verify(Data(reply.body.suffix(32)), mac: true))
        bulk.outgoing.removeAll()
        try bulk.feed(AOAFrame(.clientProof, 0, keys.proof(mac: false)))
        try host.step(bulk)
        XCTAssertEqual(try received(), [AOAFrame(.ready)])
        XCTAssertTrue(host.authenticated)
    }

    func send(_ frames: [AOAFrame]) throws {
        for frame in frames { try bulk.feed(frame, cipher: keys.phoneToMac) }
        try host.step(bulk)
    }

    func received() throws -> [AOAFrame] {
        defer { bulk.outgoing.removeAll() }
        let decoder = AOAFrame.Decoder()
        var frames: [AOAFrame] = []
        for record in bulk.outgoing {
            XCTAssertEqual(record.count % 2, 1)
            try decoder.append(record)
            frames.append(try XCTUnwrap(decoder.next(cipher: keys.macToPhone)))
            XCTAssertFalse(decoder.hasPartialRecord)
        }
        return frames
    }
}
#endif
