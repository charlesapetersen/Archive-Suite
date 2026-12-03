import ArchiveCore
import ArchiveNotesCore
import Foundation

struct WriteOutcome {
    let bytes: Data
    let recoveryReference: String?
}

extension ReadService {
    package func prepareWrite(_ request: ArchiveWriteRequest, allowWrites: Bool, format: ReadFormat = .json,
                              fits: @escaping @Sendable (Data) throws -> Bool = Wire.fitsText) async throws -> PreparedRead {
        guard allowWrites, desktop == nil else { throw ReadFailure.readOnly }
        let (scope, action) = request.target
        let lock = try storage.acquireScopeLock(scope)
        guard let configuration = try storage.withLock({ try storage.load() }) else { throw ReadFailure.notFound }
        let grant = try configuration.grant(scope, kind: action.kind)
        guard grant.input.writeActions?.contains(action) == true else { throw ReadFailure.readOnly }
        let encoder = PageEncoder(format: format, key: configuration.key, binding: "", fits: fits)
        if case .notes(let notes) = request {
            let result: WriteOutcome
            let lease: OrganizationFile.Lease
            do {
                (result, lease) = try await NotesView.write(notes, grant: grant, configuration: configuration,
                                                   storage: storage, encoder: encoder)
            } catch NoteStore.GuardedError.conflict {
                throw ReadFailure.conflict
            } catch NoteStore.GuardedError.tooLarge {
                throw ReadFailure.tooLarge
            }
            return PreparedRead(bytes: result.bytes, lock: lock, recoveryReference: result.recoveryReference,
                                notesLease: lease)
        }
        let result = try CorpusWalker.withDatalessMaterializationDisabled {
            let visibility = try Visibility(grant, in: configuration)
            switch request {
            case .cataloguePropose(let proposal):
                guard grant.input.mode == .adopted else { throw ReadFailure.readOnly }
                return try ArchiveView(visibility, configuration: configuration).propose(proposal, encoder: encoder)
            case .stageImproveOCR(let stage):
                guard let support = grant.ocrSupport else { throw ReadFailure.unavailable }
                return try ArchiveView(visibility, configuration: configuration, metadata: false)
                    .stageImproveOCR(stage, support: support, encoder: encoder)
            case .notes:
                throw ReadFailure.invalidRequest
            }
        }
        return PreparedRead(bytes: result.bytes, lock: lock, recoveryReference: result.recoveryReference)
    }
}
