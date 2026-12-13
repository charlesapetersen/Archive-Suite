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

    func testSourceFileIdentityDetectsReplacementAndInPlaceByteEdits() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("s275-id-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let target = root.appendingPathComponent("page.jpg")
        try Data("ARCHIVE_A_ORIGINAL_BYTES".utf8).write(to: target)

        let capturedA = try XCTUnwrap(SourceFileIdentity.captureMap(urls: [target]))
        XCTAssertEqual(capturedA.count, 1)
        XCTAssertTrue(capturedA["0"]?.isWellFormed == true)

        // Unchanged input control.
        XCTAssertNil(SourceFileIdentity.mismatch(recorded: capturedA, urls: [target]))

        // Changed bytes in place at the same path (preserving inode).
        let handle = try FileHandle(forWritingTo: target)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data("ARCHIVE_A_MODIFIED_BYTES".utf8))
        try handle.close()
        XCTAssertEqual(SourceFileIdentity.mismatch(recorded: capturedA, urls: [target]), target)

        // Re-capture after in-place edit, then replace with archive B (new inode + new bytes).
        let capturedEdited = try XCTUnwrap(SourceFileIdentity.captureMap(urls: [target]))
        XCTAssertNil(SourceFileIdentity.mismatch(recorded: capturedEdited, urls: [target]))
        let stagingB = root.appendingPathComponent("archiveB.jpg")
        try Data("ARCHIVE_B_REPLACEMENT_BYTES".utf8).write(to: stagingB)
        _ = try fm.replaceItemAt(target, withItemAt: stagingB)
        XCTAssertEqual(SourceFileIdentity.mismatch(recorded: capturedEdited, urls: [target]), target)

        // PendingRunIdentityV2 binds sourceIdentities into the fingerprint.
        let capturedB = try XCTUnwrap(SourceFileIdentity.captureMap(urls: [target]))
        func digest(with identities: [String: SourceFileIdentity]?) -> String? {
            PendingRunFingerprint.sha256Hex(PendingRunIdentityV2(
                provider: "Gemini",
                model: ["id": "gemini-3.7-flash"],
                thinkingLevel: nil,
                files: [target],
                outputDirectory: root,
                enableTagging: false,
                enableCollectionSegmentation: false,
                confirmCollectionIDs: false,
                reviewDocumentSegmentation: false,
                preOCRedInput: false,
                previousTextCharCount: 0,
                sendPreviousImage: false,
                customPrompt: nil,
                startedAt: Date(timeIntervalSinceReferenceDate: 1000),
                gatewayConfig: Optional<[String: String]>.none,
                localAgent: Optional<[String: String]>.none,
                legacyExportOriginals: nil,
                runtimeConfig: Snapshot(),
                completedResults: [String: [String: String]](),
                completedOutputPaths: nil,
                mixedPDFOutcomes: Optional<[[String: String]]>.none,
                visionPhotoRetryIndices: nil,
                sourceIdentities: identities
            ))
        }
        XCTAssertNotEqual(digest(with: capturedA), digest(with: capturedB))
        XCTAssertNotEqual(digest(with: capturedA), digest(with: nil))
    }
}
