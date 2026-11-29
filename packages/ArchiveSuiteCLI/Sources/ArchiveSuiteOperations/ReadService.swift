import Foundation

/// The local CLI entry point. Model callers use the scoped operation layer, separate from owner configuration.
public struct ReadService {
    let storage: Storage

    public init() { storage = .standard }

    init(storage: Storage) { self.storage = storage }

    public func showConfiguration() throws -> Data {
        try storage.withLock {
            let grants = try storage.load()?.grants ?? []
            return try Wire.encode(grants)
        }
    }

    public func replaceConfiguration(_ data: Data) throws {
        guard data.count <= Wire.requestLimit else { throw ReadFailure.tooLarge }
        guard let inputs = try? GrantInput.decode(data) else { throw ReadFailure.invalidRequest }
        try storage.withLock {
            let current = try storage.load() ?? .empty
            let replacement = try current.replacing(with: inputs, storage: storage)
            try storage.save(replacement)
        }
    }
}
