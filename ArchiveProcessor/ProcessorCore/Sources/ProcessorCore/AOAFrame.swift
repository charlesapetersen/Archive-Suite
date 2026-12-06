import CryptoKit
import Foundation

public enum AOAError: Error {
    case framing, authentication, stream, timeout, disconnected
}

public struct AOAFrame: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        case clientHello = 1, serverHello, clientProof, ready
        case open = 16, data, fin, credit
    }
    public let kind: Kind
    public let stream: UInt32
    public let body: Data

    public init(_ kind: Kind, _ stream: UInt32 = 0, _ body: Data = Data()) {
        self.kind = kind
        self.stream = stream
        self.body = body
    }

    public static let chunkSize = 4096
    public static let transferSize = 16384
    public static let credits = 4
    private static let prefix: [UInt8] = [65, 67, 65, 79, 1]

    private static func valid(_ kind: Kind, _ stream: UInt32, _ count: Int) -> Bool {
        switch kind {
        case .clientHello, .clientProof: stream == 0 && count == 32
        case .serverHello: stream == 0 && count == 64
        case .ready: stream == 0 && count == 0
        case .open, .fin: stream & 1 == 1 && count == 0
        case .data: stream & 1 == 1 && (1...chunkSize).contains(count)
        case .credit: stream & 1 == 1 && count == 1
        }
    }

    public func encode(cipher: Cipher? = nil) throws -> Data {
        let sealed = kind.rawValue >= Kind.ready.rawValue
        guard sealed == (cipher != nil), Self.valid(kind, stream, body.count),
              kind != .credit || body == Data([1]) else { throw AOAError.framing }
        var header = Data(Self.prefix + [kind.rawValue, 0, 0])
        header.append(Self.bigEndian(stream))
        header.append(Self.bigEndian(UInt32(body.count + (sealed ? 16 : 0))))
        var encoded = header
        encoded.append(try cipher?.seal(body, header: header) ?? body)
        if encoded.count.isMultiple(of: 2) { encoded.append(0) }
        return encoded
    }

    fileprivate static func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    public final class Decoder {
        private var bytes = Data()
        public init() {}
        public var hasPartialRecord: Bool { !bytes.isEmpty }

        public func append(_ data: Data) throws {
            guard data.count <= transferSize, bytes.count + data.count <= transferSize + chunkSize + 32
            else { throw AOAError.framing }
            bytes.append(data)
        }

        public func next(cipher: Cipher? = nil) throws -> AOAFrame? {
            guard bytes.count >= 16 else { return nil }
            let header = Data(bytes.prefix(16))
            guard header.prefix(5).elementsEqual(prefix), let kind = Kind(rawValue: header[5]),
                  header[6] == 0, header[7] == 0 else { throw AOAError.framing }
            let stream = header[8..<12].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let length = Int(header[12..<16].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
            let sealed = kind.rawValue >= Kind.ready.rawValue
            guard sealed == (cipher != nil), valid(kind, stream, length - (sealed ? 16 : 0))
            else { throw AOAError.framing }
            let end = 16 + length
            let padded = end + (end.isMultiple(of: 2) ? 1 : 0)
            guard bytes.count >= padded else { return nil }
            let encoded = bytes.dropFirst(16).prefix(length)
            if padded != end, bytes[bytes.startIndex + end] != 0 { throw AOAError.framing }
            let body = try cipher?.open(Data(encoded), header: header) ?? Data(encoded)
            if kind == .credit, body != Data([1]) { throw AOAError.stream }
            bytes.removeFirst(padded)
            return AOAFrame(kind, stream, body)
        }
    }

    public final class Cipher {
        private let key: SymmetricKey
        private var counter: UInt64 = 0
        fileprivate init(_ key: SymmetricKey) { self.key = key }

        private func nonce() throws -> AES.GCM.Nonce {
            guard counter < UInt64.max else { throw AOAError.authentication }
            return try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + bigEndian(counter))
        }

        fileprivate func seal(_ body: Data, header: Data) throws -> Data {
            let sealed = try AES.GCM.seal(body, using: key, nonce: nonce(), authenticating: header)
            counter += 1
            return sealed.ciphertext + sealed.tag
        }

        fileprivate func open(_ body: Data, header: Data) throws -> Data {
            let sealed = try AES.GCM.SealedBox(nonce: nonce(), ciphertext: body.dropLast(16), tag: body.suffix(16))
            let clear = try AES.GCM.open(sealed, using: key, authenticating: header)
            counter += 1
            return clear
        }
    }
}

/// Ephemeral key material for one attachment. The QR secret never travels outside sealed HTTP.
public struct AOAKeys {
    private let proofKey: SymmetricKey
    private let challenges: Data
    public let phoneToMac: AOAFrame.Cipher
    public let macToPhone: AOAFrame.Cipher

    public init(token: String, phone: Data, mac: Data) {
        let salt = phone + mac
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(token.utf8)), salt: salt,
                                   info: Data("ArchiveCapture/AOA/v1/\(label)".utf8), outputByteCount: 32)
        }
        challenges = salt
        proofKey = derive("proof")
        phoneToMac = .init(derive("phone-to-mac"))
        macToPhone = .init(derive("mac-to-phone"))
    }

    public func proof(mac: Bool) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: proofMessage(mac: mac), using: proofKey))
    }

    public func verify(_ proof: Data, mac: Bool) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: proofMessage(mac: mac), using: proofKey)
    }

    private func proofMessage(mac: Bool) -> Data {
        Data([mac ? 0x4d : 0x50]) + challenges
    }
}
