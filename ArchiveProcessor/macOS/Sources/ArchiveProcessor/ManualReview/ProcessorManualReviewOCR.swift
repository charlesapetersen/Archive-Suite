import ArchiveCore
import CryptoKit
import Foundation
import VisionOCRKit

enum ProcessorManualReviewOCR {
    struct Reading: Codable, Sendable {
        enum Status: String, Codable, Sendable {
            case notRequested, read, empty, failed

            var textPageNotice: String? {
                switch self {
                case .notRequested: return "OCR not requested."
                case .read: return nil
                case .empty: return "Apple Vision OCR returned no text."
                case .failed: return "Apple Vision OCR could not read this photo."
                }
            }
        }

        let status: Status
        let text: String?
        let message: String?
        var reused = false
    }

    static func preview(draft: ManualReviewDraft, page: ManualReviewDraft.Page, workspace: URL) async throws -> Reading {
        guard draft.kind == .photos, let source = draft.sources.first(where: { $0.id == page.sourceID }) else {
            throw ManualReviewError.invalidCommand
        }
        let input = URL(fileURLWithPath: draft.rootPath, isDirectory: true)
        try ProcessorManualReviewJournal.prepareWorkspace(workspace)
        try ReviewDirectoryProof.requireDisjoint(input, workspace)
        let cache = workspace.appendingPathComponent(draft.id.uuidString, isDirectory: true)
        try ProcessorManualReviewJournal.prepareWorkspace(cache)
        let working = cache.appendingPathComponent("vision-" + UUID().uuidString, isDirectory: true)
        try ProcessorManualReviewJournal.prepareWorkspace(working)
        let proof = try ReviewDirectoryProof.capture(working)
        defer {
            if (try? ReviewDirectoryProof.capture(working)) == proof {
                try? FileManager.default.removeItem(at: working)
            }
        }
        let copy = working.appendingPathComponent((source.relativePath as NSString).lastPathComponent)
        try source.bytes(in: input, limit: ProcessorManualReviewIntake.maximumPhotoBytes)
            .write(to: copy, options: .withoutOverwriting)
        return try await recordedReading(copy, source: source, settings: try ProcessorManualReviewPolicy.frozen(in: draft).vision,
                                         rotation: page.rotation, workspace: cache)
    }

    static func recordedReading(_ photo: URL, source: ManualReviewSource, settings: VisionOCRSettings?,
                                rotation: Int, workspace: URL, allowRead: Bool = true) async throws -> Reading {
        guard let settings else { return Reading(status: .notRequested, text: nil, message: nil) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let profile = SHA256.hash(data: try encoder.encode(settings)).map { String(format: "%02x", $0) }.joined()
        let file = workspace.appendingPathComponent("vision-\(source.id.uuidString)-\(rotation)-\(profile).json")
        if var cached = try? ProcessorManualReviewJournal.load(Reading.self, from: file),
           cached.status == .read || cached.status == .empty {
            cached.reused = true
            return cached
        }

        guard allowRead else { return Reading(status: .notRequested, text: nil, message: nil) }
        let reading = try await readPhoto(photo, settings: settings, rotation: rotation)
        if reading.status == .read || reading.status == .empty {
            try ProcessorManualReviewJournal.save(reading, to: file)
        }
        return reading
    }

    /// The manual review route accepts only a frozen local Vision profile. It has no provider
    /// selection, remote credentials, fallback, collection inference or automatic field decisions.
    static func readPhoto(_ verifiedCopy: URL, settings: VisionOCRSettings?, rotation: Int) async throws -> Reading {
        guard let settings else { return Reading(status: .notRequested, text: nil, message: nil) }
        try Task.checkCancellation()
        do {
            let read = try await PageReaders.visionReader(settings: settings, rotationDegrees: rotation)
                .read(PageReaderInput(imageURL: verifiedCopy))
            try Task.checkCancellation()
            if let text = read.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Reading(status: .read, text: text, message: nil)
            }
            let status: Reading.Status = read.detail.errorMessage == nil ? .empty : .failed
            return Reading(status: status, text: nil, message: read.detail.errorMessage)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return Reading(status: .failed, text: nil, message: error.localizedDescription)
        }
    }
}
