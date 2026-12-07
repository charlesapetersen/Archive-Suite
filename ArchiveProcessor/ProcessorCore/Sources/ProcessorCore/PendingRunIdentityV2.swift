import Foundation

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
        facingSpreadDigest: String? = nil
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
    }
}
