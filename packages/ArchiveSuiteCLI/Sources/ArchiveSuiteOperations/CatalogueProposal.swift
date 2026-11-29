import ArchiveCore
import Foundation

extension ArchiveView {
    func proposalSelection(_ occurrence: ArchiveOccurrence, page: Int?) throws -> CatalogueProposalSelection {
        guard let snapshot else { throw ReadFailure.unavailable }
        let facts = snapshot.facts(at: occurrence.pdf.relative, physicalPageIndex: page)
        guard let selected = try? facts.file.get(), let document = try? facts.document.get(),
              let owner = occurrences.first(where: {
                  $0.pdf.relative.utf8.elementsEqual(document.owner.pair.occurrence.relativePath.utf8)
              }) else { throw ReadFailure.conflict }
        return try CatalogueProposalSelection(archive: self, selected: occurrence, selectedFacts: selected,
                                               owner: owner, document: document, page: page)
    }
}

struct CatalogueProposalSelection {
    let base: String
    let document: ItemFacts.DocumentFacts
    private let selected: ArchiveOccurrence
    private let owner: ArchiveOccurrence

    init(archive: ArchiveView, selected: ArchiveOccurrence, selectedFacts: ItemFacts.FileFacts,
         owner: ArchiveOccurrence, document: ItemFacts.DocumentFacts, page: Int?) throws {
        self.selected = selected
        self.owner = owner
        self.document = document
        let state = try [(selected, selectedFacts), (owner, document.owner)].flatMap { occurrence, facts in
            let companion = try archive.visibility.withFile(occurrence.pdf.relative + CatalogueRecord.companionSuffix) {
                fd, info in
                let bytes = try LocalFiles.read(fd, limit: CatalogueRecord.maximumBytes)
                guard try FileVersion(LocalFiles.info(fd)) == FileVersion(info),
                      Wire.sha(bytes) == facts.revision.companionSHA256.base64EncodedString() else {
                    throw ReadFailure.conflict
                }
                return FileVersion(info).stamp
            }
            return [occurrence.ref, occurrence.pdf.version.stamp, companion,
                    facts.revision.facts.uuidString, facts.revision.companionSHA256.base64EncodedString()]
        }
        let configuration = archive.configuration
        base = try Wire.token("catalogue-base-v1", [
            configuration.generation.uuidString, archive.visibility.grant.id.uuidString,
            page.map(String.init) ?? "", document.document.id.uuidString,
        ] + state, key: configuration.key)
    }

    func validatePublished(in archive: ArchiveView) throws {
        let visibility = try Visibility(archive.visibility.grant, in: archive.configuration)
        guard visibility.exclusions == archive.visibility.exclusions else { throw ReadFailure.conflict }
        for occurrence in [selected, owner] {
            try visibility.withFile(occurrence.pdf.relative) { _, info in
                guard FileVersion(info) == occurrence.pdf.version else { throw ReadFailure.conflict }
            }
        }
        if selected.ref != owner.ref {
            guard try archive.liveRevision(checkCompanions: false) == archive.capturedRevision(checkCompanions: false)
            else { throw ReadFailure.conflict }
            let name = selected.pdf.relative + CatalogueRecord.companionSuffix
            let bytes = try visibility.withFile(name) { fd, _ in
                try LocalFiles.read(fd, limit: CatalogueRecord.maximumBytes)
            }
            guard Wire.sha(bytes) == selected.companion else { throw ReadFailure.conflict }
        }
    }
}

extension ArchiveView {
    func propose(_ request: ArchiveWriteRequest.Proposal, encoder: PageEncoder) throws -> WriteOutcome {
        let selected = try record(request.ref)
        let selection = try proposalSelection(selected, page: request.pageIndex)
        guard selection.base == request.base else { throw ReadFailure.conflict }
        let token = try Wire.token("catalogue-preview-v1", [selection.base] + request.edits.map {
            Wire.sha($0.wire)
        }, key: configuration.key)
        if let previewToken = request.previewToken, previewToken != token { throw ReadFailure.conflict }
        let edits = request.edits.map(\.edit)
        let base = selection.document.owner
        let id = selection.document.document.id
        do {
            let change = try CatalogueWriter.previewModelProposal(edits, documentID: id, basedOn: base)
            if request.previewToken == nil {
                let result = try encoder.single([
                    "status": "preview", "previewToken": token, "willChange": change,
                    "edits": try request.edits.map { try JSONSerialization.jsonObject(with: $0.wire) },
                ])
                try verify(nil)
                return WriteOutcome(bytes: result, recoveryReference: nil)
            }
            // Reserve space for the writer's fixed-format hashed recovery filename.
            _ = try encoder.single(["status": "saved", "recoveryRef": String(repeating: "a", count: 256)])
            let unchanged = try encoder.single(["status": "unchanged"])
            let reader = try Self.catalogueReader(visibility)
            let receipt = try CatalogueWriter(reader: reader).saveModelProposal(
                edits, documentID: id, basedOn: base, validate: {
                    try verify(nil)
                    let latest = try proposalSelection(selected, page: request.pageIndex)
                    guard latest.base == selection.base else { throw ReadFailure.conflict }
                }, validatePublished: {
                    try selection.validatePublished(in: self)
                })
            guard let artifact = receipt.recoveryArtifact else {
                return WriteOutcome(bytes: unchanged, recoveryReference: nil)
            }
            return WriteOutcome(bytes: try encoder.single(["status": "saved", "recoveryRef": artifact]),
                                recoveryReference: artifact)
        } catch CatalogueWriter.Failure.recoveryRequired(let artifact, _) {
            throw WriteRecovery(reference: artifact)
        } catch CatalogueWriter.ProposalRefusal.invalidEdits, CatalogueEdit.Invalid.incompatibleValue {
            throw ReadFailure.invalidRequest
        } catch is CatalogueWriter.ProposalRefusal, is CatalogueEdit.Invalid, is ItemFacts.Unavailable,
                CatalogueWriter.Failure.changedDuringSave {
            throw ReadFailure.conflict
        }
    }
}
