import CryptoKit
import Foundation

/// Canonical JSON + SHA-256 identity digest for resumable Process Files runs (W49.proc-value-rules-unit).
public enum PendingRunFingerprint {
    public static func sha256Hex<Payload: Encodable>(_ payload: Payload) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(payload) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
