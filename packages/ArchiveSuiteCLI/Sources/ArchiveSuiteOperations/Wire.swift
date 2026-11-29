import CryptoKit
import Foundation

public enum ReadFailure: String, Error {
    case invalidRequest = "invalid_request"
    case notFound = "not_found"
    case readOnly = "read_only"
    case unavailable
    case staleCursor = "stale_cursor"
    case tooLarge = "too_large"
    case conflict
    case recoveryRequired = "recovery_required"

    public var message: String {
        switch self {
        case .invalidRequest: "Invalid command, option or input. See archivesuite --help."
        case .notFound: "The requested item was not found."
        case .readOnly: "This interface is read-only."
        case .unavailable: "The requested scope or data is unavailable."
        case .staleCursor: "The cursor is no longer valid. Restart the request without a cursor."
        case .tooLarge: "The request or result exceeds the size limit."
        case .conflict: "The selected occurrence, revision or field eligibility changed or prevents this edit."
        case .recoveryRequired: "The write needs recovery review. Check its outcome before retrying."
        }
    }
}

package struct WriteRecovery: Error {
    package let reference: String

    package init(reference: String) { self.reference = reference }
}

package enum Wire {
    package static let textLimit = 8 * 1024
    package static let requestLimit = 128 * 1024
    package static let imageWireLimit = 272 * 1024

    package static func fitsText(_ data: Data) -> Bool { data.count <= textLimit }

    package static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func json(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    static func sha(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).base64EncodedString()
    }

    static func query(_ value: String) throws -> String {
        guard value.utf8.count <= 1024 else { throw ReadFailure.tooLarge }
        guard !value.contains("\0") else { throw ReadFailure.invalidRequest }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    static func prefix(_ text: String, bytes limit: Int) -> String {
        let bytes = text.utf8
        var end = bytes.index(bytes.startIndex, offsetBy: limit, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end < bytes.endIndex && end > bytes.startIndex && bytes[end] & 0xC0 == 0x80 {
            bytes.formIndex(before: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    static func token(_ purpose: String, _ fields: [String], key: SymmetricKey) throws -> String {
        guard fields.allSatisfy({ !$0.contains("\0") }) else { throw ReadFailure.invalidRequest }
        let material = Data(([purpose] + fields).joined(separator: "\0").utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: material, using: key)
        return Data(mac).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
