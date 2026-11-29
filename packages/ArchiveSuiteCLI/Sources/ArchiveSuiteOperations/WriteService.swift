import ArchiveCore
import Foundation

struct WriteOutcome {
    let bytes: Data
    let recoveryReference: String?
}

extension ReadService {
    package func prepareWrite(_ request: ArchiveWriteRequest, allowWrites: Bool, format: ReadFormat = .json,
                              fits: @escaping @Sendable (Data) throws -> Bool = Wire.fitsText) throws -> PreparedRead {
        guard allowWrites else { throw ReadFailure.readOnly }
        let lock = try storage.acquireLock()
        guard let configuration = try storage.load() else { throw ReadFailure.notFound }
        let (scope, action) = request.target
        let grant = try configuration.grant(scope, kind: .archive)
        guard grant.input.writeActions?.contains(action) == true else { throw ReadFailure.readOnly }
        let result = try CorpusWalker.withDatalessMaterializationDisabled {
            let visibility = try Visibility(grant, in: configuration)
            let encoder = PageEncoder(format: format, key: configuration.key, binding: "", fits: fits)
            switch request {
            case .cataloguePropose(let proposal):
                guard grant.input.mode == .adopted else { throw ReadFailure.readOnly }
                return try ArchiveView(visibility, configuration: configuration).propose(proposal, encoder: encoder)
            case .stageImproveOCR(let stage):
                guard let support = grant.ocrSupport else { throw ReadFailure.unavailable }
                return try ArchiveView(visibility, configuration: configuration, metadata: false)
                    .stageImproveOCR(stage, support: support, encoder: encoder)
            }
        }
        return PreparedRead(bytes: result.bytes, lock: lock, recoveryReference: result.recoveryReference)
    }
}
