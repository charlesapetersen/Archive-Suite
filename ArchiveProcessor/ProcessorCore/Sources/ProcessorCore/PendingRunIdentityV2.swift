import CryptoKit
import Foundation

/// S-275: filesystem identity and byte digest of a source input file recorded when a recovery journal is
/// created, so Resume refuses a replacement archive or in-place modified file at the same path.
public struct SourceFileIdentity: Codable, Equatable, Sendable {
    public let fileIdentity: String
    public let sha256: String

    public init(fileIdentity: String, sha256: String) {
        self.fileIdentity = fileIdentity
        self.sha256 = sha256
    }

    public var isWellFormed: Bool {
        !fileIdentity.isEmpty && sha256.count == 64 && sha256.allSatisfy(\.isHexDigit)
    }

    /// Streams the file into SHA-256 alongside its volume/device/inode identity. Returns nil if unreadable.
    public static func capture(url: URL) -> SourceFileIdentity? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch { return nil }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let fileID = ProcessingRunQueue.fileIdentity(url)
        guard !fileID.isEmpty else { return nil }
        return SourceFileIdentity(fileIdentity: fileID, sha256: hex)
    }

    /// Captures identities keyed by stringified index for every non-skipped URL. Returns nil if any fails.
    public static func captureMap(urls: [URL], skipping: Set<URL> = []) -> [String: SourceFileIdentity]? {
        var result: [String: SourceFileIdentity] = [:]
        result.reserveCapacity(urls.count)
        for (index, url) in urls.enumerated() where !skipping.contains(url) {
            guard let captured = capture(url: url) else { return nil }
            result[String(index)] = captured
        }
        return result
    }

    /// Returns the first existing URL whose current filesystem identity or bytes differ from its recorded identity.
    public static func mismatch(
        recorded: [String: SourceFileIdentity],
        urls: [URL],
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        capture: (URL) -> SourceFileIdentity? = SourceFileIdentity.capture
    ) -> URL? {
        for (key, expected) in recorded.sorted(by: { $0.key < $1.key }) {
            guard let index = Int(key), index >= 0, index < urls.count else { continue }
            let url = urls[index]
            guard fileExists(url) else { continue }
            guard capture(url) == expected else { return url }
        }
        return nil
    }
}

/// Canonical v2 identity for a standard Process Files run. Unlike the legacy fingerprint above,
/// input order is significant because `completedResults` and `completedOutputPaths` are keyed by
/// file index. It also covers every persisted run argument/backend and the complete runtime snapshot,
/// so a valid-JSON manifest with any identity field changed fails closed instead of combining cached
/// results with different settings.
public struct PendingRunIdentityV2<Model: Encodable, Gateway: Encodable, LocalAgent: Encodable,
                                   Snapshot: Encodable, Result: Encodable, MixedPDF: Encodable>: Encodable {
    private let formatVersion = 2
    private let provider: String
    private let model: Model
    private let thinkingLevel: String?
    private let orderedFilePaths: [String]
    private let outputDirectoryPath: String
    private let enableTagging: Bool
    private let enableCollectionSegmentation: Bool
    private let confirmCollectionIDs: Bool
    private let reviewDocumentSegmentation: Bool
    private let preOCRedInput: Bool
    private let previousTextCharCount: Int
    private let sendPreviousImage: Bool
    private let customPrompt: String?
    private let startedAt: Date
    private let gatewayConfig: Gateway?
    private let localAgent: LocalAgent?
    private let legacyExportOriginals: Bool?
    private let runtimeConfig: Snapshot
    private let completedResults: [String: Result]
    private let completedOutputPaths: [String: String]?
    private let mixedPDFOutcomes: [MixedPDF]?
    private let visionPhotoRetryIndices: [Int]?
    private let facingSpreadDigest: String?
    private let sourceIdentities: [String: SourceFileIdentity]?

    public init(
        provider: String,
        model: Model,
        thinkingLevel: String?,
        files: [URL],
        outputDirectory: URL,
        enableTagging: Bool,
        enableCollectionSegmentation: Bool,
        confirmCollectionIDs: Bool,
        reviewDocumentSegmentation: Bool,
        preOCRedInput: Bool,
        previousTextCharCount: Int,
        sendPreviousImage: Bool,
        customPrompt: String?,
        startedAt: Date,
        gatewayConfig: Gateway?,
        localAgent: LocalAgent?,
        legacyExportOriginals: Bool?,
        runtimeConfig: Snapshot,
        completedResults: [String: Result],
        completedOutputPaths: [String: String]?,
        mixedPDFOutcomes: [MixedPDF]?,
        visionPhotoRetryIndices: [Int]?,
        facingSpreadDigest: String? = nil,
        sourceIdentities: [String: SourceFileIdentity]? = nil
    ) {
        self.provider = provider
        self.model = model
        self.thinkingLevel = thinkingLevel
        self.orderedFilePaths = files.map { $0.standardizedFileURL.path }
        self.outputDirectoryPath = outputDirectory.standardizedFileURL.path
        self.enableTagging = enableTagging
        self.enableCollectionSegmentation = enableCollectionSegmentation
        self.confirmCollectionIDs = confirmCollectionIDs
        self.reviewDocumentSegmentation = reviewDocumentSegmentation
        self.preOCRedInput = preOCRedInput
        self.previousTextCharCount = previousTextCharCount
        self.sendPreviousImage = sendPreviousImage
        self.customPrompt = customPrompt
        self.startedAt = startedAt
        self.gatewayConfig = gatewayConfig
        self.localAgent = localAgent
        self.legacyExportOriginals = legacyExportOriginals
        self.runtimeConfig = runtimeConfig
        self.completedResults = completedResults
        self.completedOutputPaths = completedOutputPaths
        self.mixedPDFOutcomes = mixedPDFOutcomes
        self.visionPhotoRetryIndices = visionPhotoRetryIndices
        self.facingSpreadDigest = facingSpreadDigest
        self.sourceIdentities = sourceIdentities
    }
}
