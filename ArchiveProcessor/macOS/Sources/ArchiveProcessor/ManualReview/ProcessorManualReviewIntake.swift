import ArchiveCore
import Darwin
import Foundation

struct ProcessorManualReviewPolicy: Codable, Sendable {
    let readDuringExport: Bool
    let vision: VisionOCRSettings

    static func frozen(in draft: ManualReviewDraft) throws -> Self {
        guard let settings = draft.settings else { throw ManualReviewError.damagedDraft }
        return try JSONDecoder().decode(Self.self, from: settings)
    }
}

enum ProcessorManualReviewIntake {
    static let maximumPhotoBytes: Int64 = 128 * 1024 * 1024

    static func make(root: URL, includeSubfolders: Bool, readDuringExport: Bool = false,
                     defaults: UserDefaults = .standard) throws -> ManualReviewDraft {
        let root = root.standardizedFileURL
        try ReviewDirectoryProof.checkLocal(root)
        let intake = CorpusWalker.withDatalessMaterializationDisabled {
            ProcessFilesTree.collect([root], accept: {
                !$0.lastPathComponent.hasPrefix(".")
                    && ImageEncoding.acceptedImageExtensions.contains($0.pathExtension.lowercased())
            }, sortAll: false, readSubfolders: includeSubfolders)
        }
        guard intake.files.count <= 1500 else { throw ManualReviewError.inputTooLarge("Review selection (1,500-photo limit)") }
        let policy = ProcessorManualReviewPolicy(readDuringExport: readDuringExport, vision: .fromDefaults(defaults))
        var sources: [ManualReviewSource] = []
        var pages: [ManualReviewDraft.Page] = []
        var unavailable = intake.foldersBeyondDepth.map {
            "\(ManualReviewSource.relativePath(of: $0, in: root) ?? $0.lastPathComponent) (folder is too deep)"
        }
        for url in intake.files {
            try Task.checkCancellation()
            guard let path = ManualReviewSource.relativePath(of: url, in: root), !PreservationCopy.isPayloadPath(path)
            else { continue }
            do {
                // Check a local source before opening it for decompression or preview.
                let source = try ManualReviewSource(root: root, relativePath: path)
                guard source.fingerprint.byteCount > 0, source.fingerprint.byteCount <= maximumPhotoBytes else {
                    throw ManualReviewError.inputTooLarge(path)
                }
                sources.append(source)
                pages.append(.init(sourceID: source.id, physicalIndices: [0]))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                unavailable.append(error.localizedDescription)
            }
        }
        guard !sources.isEmpty else { throw ProcessorManualReviewFailure.noPhotos(unavailable) }
        return ManualReviewDraft(kind: .photos, root: root, sources: sources, pages: pages,
                                 skippedInputs: unavailable, settings: try JSONEncoder().encode(policy))
    }


}

enum ProcessorManualReviewFailure: LocalizedError {
    case noPhotos([String]), destinationOverlapsInput, destinationChanged, destinationOccupied(String)
    case invalidPhoto(String), invalidPreparedPDF(String), missingPreview, exportTooLarge, noFinishedGroups, cannotSaveMarkers

    var errorDescription: String? {
        switch self {
        case .noPhotos(let unavailable):
            if let first = unavailable.first {
                return "No saved photos could be opened. \(first)"
            }
            return "This folder has no supported saved photos."
        case .destinationOverlapsInput: return "Choose a local output folder separate from the photo folder."
        case .destinationChanged: return "The output folder changed after preview. Choose it again."
        case .destinationOccupied(let name): return "“\(name)” already exists at the output location."
        case .invalidPhoto(let name): return "“\(name)” could not be embedded as a photo. Its original is still available."
        case .invalidPreparedPDF(let name): return "The prepared PDF for “\(name)” could not be verified."
        case .missingPreview: return "The saved export preview could not be verified."
        case .exportTooLarge: return "Export fewer documents at a time. The selected photos exceed the export limit."
        case .noFinishedGroups: return "Finish and select at least one document to export."
        case .cannotSaveMarkers: return "The box and folder labels could not be verified. The filed PDFs are still available."
        }
    }
}
