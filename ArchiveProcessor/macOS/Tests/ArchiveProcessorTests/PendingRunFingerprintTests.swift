import Foundation
import ProcessorCore
import XCTest

final class PendingRunFingerprintTests: XCTestCase {
    private struct SampleIdentity: Encodable {
        let formatVersion = 2
        let provider: String
        let route: String
        let paths: [String]
        let extra: [String: String]
    }

    func testFingerprintIsDeterministicLowercaseHexAndKeyOrderIndependent() {
        let a = SampleIdentity(
            provider: "gemini", route: "codexCLI",
            paths: ["/tmp/box/a.jpg", "/tmp/box/b.jpg"],
            extra: ["b": "2", "a": "1"]
        )
        let b = SampleIdentity(
            provider: "gemini", route: "codexCLI",
            paths: ["/tmp/box/a.jpg", "/tmp/box/b.jpg"],
            extra: ["a": "1", "b": "2"]
        )
        let hashA = PendingRunFingerprint.sha256Hex(a)
        let hashB = PendingRunFingerprint.sha256Hex(b)
        XCTAssertNotNil(hashA)
        XCTAssertEqual(hashA, hashB)
        XCTAssertEqual(hashA?.count, 64)
        XCTAssertTrue(hashA?.allSatisfy { "0123456789abcdef".contains($0) } == true)
    }

    func testChangingAnyIdentityFieldChangesFingerprint() {
        let base = SampleIdentity(provider: "gemini", route: "codexCLI", paths: ["/a.jpg"], extra: [:])
        let changedRoute = SampleIdentity(provider: "gemini", route: "apiKey", paths: ["/a.jpg"], extra: [:])
        let changedPath = SampleIdentity(provider: "gemini", route: "codexCLI", paths: ["/b.jpg"], extra: [:])

        XCTAssertNotEqual(PendingRunFingerprint.sha256Hex(base), PendingRunFingerprint.sha256Hex(changedRoute))
        XCTAssertNotEqual(PendingRunFingerprint.sha256Hex(base), PendingRunFingerprint.sha256Hex(changedPath))
    }
}
