import Foundation

/// The folder check that Process Files uses to decide whether a selection can start.
public struct ProcessFilesMigrationPreview {
    public struct Request: Equatable, Sendable {
        public let files: [URL]
        fileprivate let revision: Int
    }

    public private(set) var groups: [StagedMigrationBatch.Group] = []
    public private(set) var error: String?
    private var checkedFiles: [URL] = []
    private var revision = 0

    public init() {}

    public func request(for files: [URL]) -> Request {
        Request(files: files, revision: revision)
    }

    public func isChecking(_ files: [URL]) -> Bool {
        checkedFiles != files
    }

    public mutating func reset() {
        // Resume can replace a selection with the same URLs. Restart its check and reject older results.
        revision += 1
        groups = []
        error = nil
        checkedFiles = []
    }

    public mutating func apply(_ preview: Result<StagedMigrationBatch?, Error>,
                               for request: Request, selection: [URL]) -> Bool {
        guard request == self.request(for: selection) else { return false }
        switch preview {
        case .success(let batch):
            groups = batch?.groups ?? []
            error = nil
        case .failure(let failure):
            groups = []
            error = "Check the staged Migration Kit files. \(failure.localizedDescription)"
        }
        checkedFiles = request.files
        return true
    }
}
