import Foundation

extension CatalogueWriter {
    public struct ModelEdit: Sendable {
        public let field: CatalogueEdit.DocumentField
        public let value: CatalogueEdit.Value

        public init(_ field: CatalogueEdit.DocumentField, _ value: CatalogueEdit.Value) {
            self.field = field
            self.value = value
        }
    }

    public enum ProposalRefusal: Error, Equatable {
        case invalidEdits
        case changedBase
        case protectedField(CatalogueEdit.Target)
    }

    /// Checks all fields against the exact owner facts without writing a companion or artifact.
    public static func previewModelProposal(_ edits: [ModelEdit], documentID: UUID,
                                            basedOn base: ItemFacts.FileFacts) throws -> Bool {
        let patch = try modelPatch(edits, documentID: documentID)
        return try patch.applying(to: base.pair.record).revision != base.revision.facts
    }

    /// Models cannot rebase onto a newer companion, even when the intervening save changed other fields.
    /// The caller revalidates its grant and any separate document selection at the publication boundary.
    public func saveModelProposal(_ edits: [ModelEdit], documentID: UUID, basedOn base: ItemFacts.FileFacts,
                                  validate: () throws -> Void, validatePublished: () throws -> Void = {}) throws -> Receipt {
        let patch = try Self.modelPatch(edits, documentID: documentID)
        return try commit(targets: patch.edits.map(\.target), basedOn: base, validate: validate,
                          validatePublished: validatePublished) { live, _ in
            guard live.revision == base.revision, live.companionVersion == base.companionVersion else {
                throw ProposalRefusal.changedBase
            }
            return try patch.applying(to: live.pair.record)
        }
    }

    private static func modelPatch(_ edits: [ModelEdit], documentID: UUID) throws -> CatalogueEditPatch {
        guard (1...8).contains(edits.count), Set(edits.map(\.field)).count == edits.count else {
            throw ProposalRefusal.invalidEdits
        }
        for edit in edits {
            switch edit.value {
            case .text(let value):
                guard validProposalText(value) else { throw ProposalRefusal.invalidEdits }
            case .names(let values):
                guard !values.isEmpty, values.allSatisfy(validProposalText) else {
                    throw ProposalRefusal.invalidEdits
                }
            case .date:
                break
            default:
                throw ProposalRefusal.invalidEdits
            }
        }
        return CatalogueEditPatch(edits: edits.map { .init(.document(documentID, $0.field), .set($0.value)) },
                                  modelProposal: true)
    }

    private static func validProposalText(_ text: String) -> Bool {
        !text.contains("\0") && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
