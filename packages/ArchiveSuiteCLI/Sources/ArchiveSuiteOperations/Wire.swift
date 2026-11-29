import CryptoKit
import Foundation

public enum ReadFailure: String, Error {
    case invalidRequest = "invalid_request"
    case notFound = "not_found"
    case readOnly = "read_only"
    case unavailable
    case staleCursor = "stale_cursor"
    case tooLarge = "too_large"

    public var message: String {
        switch self {
        case .invalidRequest: "Invalid command, option or input. See archivesuite --help."
        case .notFound: "The requested item was not found."
        case .readOnly: "This interface is read-only."
        case .unavailable: "The requested scope or data is unavailable."
        case .staleCursor: "The cursor is no longer valid. Restart the request without a cursor."
        case .tooLarge: "The request or result exceeds the size limit."
        }
    }
}

enum Wire {
    static let textLimit = 8 * 1024
    static let requestLimit = 128 * 1024

    static func encode(_ value: some Encodable) throws -> Data {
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

    static func token(_ purpose: String, _ fields: [String], key: SymmetricKey) throws -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: try encode([purpose] + fields), using: key)
        return Data(mac).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
