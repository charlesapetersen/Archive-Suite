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

    private struct Snapshot: Encodable {
        let schemaVersion = 2
        let config = ["outputImageFile": false]
    }

    private func pendingIdentity(
        paths: [String] = ["/archive/box/../b.jpg", "/archive/a.jpg"],
        includesOptionals: Bool = true
    ) -> PendingRunIdentityV2<[String: String], [String: String], [String: String], Snapshot,
                              [String: String], [String: String]> {
        PendingRunIdentityV2(
            provider: "Gemini",
            model: ["id": "gemini-3.7-flash", "displayName": "Flash"],
            thinkingLevel: includesOptionals ? "Low" : nil,
            files: paths.map { URL(fileURLWithPath: $0, isDirectory: false) },
            outputDirectory: URL(fileURLWithPath: "/exports/./", isDirectory: true),
            enableTagging: true,
            enableCollectionSegmentation: true,
            confirmCollectionIDs: false,
            reviewDocumentSegmentation: true,
            preOCRedInput: false,
            previousTextCharCount: 300,
            sendPreviousImage: false,
            customPrompt: includesOptionals ? "Transcribe this." : nil,
            startedAt: Date(timeIntervalSinceReferenceDate: 1234.5),
            gatewayConfig: includesOptionals ? ["baseURL": "https://example.invalid/v1"] : nil,
            localAgent: includesOptionals ? ["route": "codexCLI"] : nil,
            legacyExportOriginals: includesOptionals ? false : nil,
            runtimeConfig: Snapshot(),
            completedResults: ["1": ["text": "memo"], "0": ["text": "letter"]],
            completedOutputPaths: includesOptionals ? ["1": "/exports/b.pdf", "0": "/exports/a.pdf"] : nil,
            mixedPDFOutcomes: includesOptionals ? [["source": "/archive/cover.pdf"]] : nil,
            visionPhotoRetryIndices: includesOptionals ? [1] : nil
        )
    }

    func testPendingRunIdentityV2PreservesCanonicalDigestsAndOptionalOmission() {
        // SHA-256 of the previous v2 JSON shape, with sorted keys and literal slashes.
        XCTAssertEqual(PendingRunFingerprint.sha256Hex(pendingIdentity()),
                       "7cfedcc8b67742c62ff90d1fa4e1ee2bcc9299e7da67a210a35db53382584878")
        XCTAssertEqual(PendingRunFingerprint.sha256Hex(pendingIdentity(includesOptionals: false)),
                       "e0114fe17870f0ec69f3648ea6132b200777a00d8c9f41182194615f41c717f6")
    }

    func testPendingRunIdentityV2PreservesNormalizedPathOrder() {
        let pinned = PendingRunFingerprint.sha256Hex(pendingIdentity())
        XCTAssertEqual(pinned, PendingRunFingerprint.sha256Hex(pendingIdentity(paths: ["/archive/b.jpg", "/archive/a.jpg"])))
        XCTAssertNotEqual(pinned, PendingRunFingerprint.sha256Hex(pendingIdentity(paths: ["/archive/a.jpg", "/archive/b.jpg"])))
    }
}
