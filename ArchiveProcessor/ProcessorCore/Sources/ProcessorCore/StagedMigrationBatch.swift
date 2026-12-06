import ArchiveCore
import Foundation

/// Files selected for OCR, in the page and document order approved in Migration Kit.
public struct StagedMigrationBatch: Codable, Sendable {
    public struct Group: Codable, Sendable {
        public let folder: URL
        public let record: MigrationIntake.Sidecar

        public init(folder: URL, record: MigrationIntake.Sidecar) {
            self.folder = folder
            self.record = record
        }

        public var files: [URL] { record.imageURLs(in: folder) }

        public func destination(in output: URL) -> URL {
            output.appendingPathComponent(record.target, isDirectory: true)
        }
    }

    public let groups: [Group]
    public var files: [URL] { groups.flatMap(\.files) }

    public init?(selection: [URL], groups: [Group]) throws {
        guard !groups.isEmpty else { return nil }
        let selected = Set(selection.map { $0.standardizedFileURL.path })
        let approved = groups.flatMap(\.files).map { $0.standardizedFileURL.path }
        let destinations = groups.map { $0.record.target.precomposedStringWithCanonicalMapping.lowercased() }
        guard selected == Set(approved), selection.count == approved.count else {
            throw Failure.incompleteSelection
        }
        guard Set(destinations).count == groups.count else { throw Failure.duplicateDestination }
        self.groups = groups
    }

    public enum Failure: LocalizedError {
        case incompleteSelection, duplicateDestination, outputOverlapsIntake, incompleteOutput, containerConflict(String)

        public var errorDescription: String? {
            switch self {
            case .incompleteSelection: "Start with complete staged Migration Kit folders in a batch of their own."
            case .duplicateDestination: "Two staged folders have the same reviewed destination. Process them separately."
            case .outputOverlapsIntake: "Choose an output folder that keeps the new PDFs outside the staged images."
            case .incompleteOutput: "An approved document could not be assembled from all of its pages."
            case .containerConflict(let name): "The container record in “\(name)” differs from the approved migration."
            }
        }
    }
}
