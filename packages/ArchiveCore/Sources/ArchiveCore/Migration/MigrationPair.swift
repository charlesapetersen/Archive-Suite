import Darwin
import Foundation

/// The bytes and local filing proof frozen before publishing an accepted PDF pair.
struct MigrationPair: Codable {
    let operationID: UUID
    let destination: CataloguePairFiler.Destination
    let companion: Data
    let pdfSHA256: Data
    let preservation: PreservationCopy.Manifest?

    struct Evidence: Encodable {
        let source: String
        let sourceKey: String
        let quote: String
        let ruleID: String
        let specSHA256: String
    }

    struct Field: Encodable {
        let state = "value"
        let origin = "imported"
        let fieldRevision = UUID()
        let value: MigrationManifest.Value
        let evidence: [Evidence]

        init(_ fact: MigrationManifest.Fact) {
            value = fact.value
            evidence = fact.evidence.map {
                Evidence(source: $0.source, sourceKey: $0.key, quote: $0.raw, ruleID: fact.rule,
                         specSHA256: fact.specSHA256)
            }
        }
    }

    private struct Document: Encodable {
        let id: UUID
        let ownerFileID: UUID
        let fields: [String: Field]
    }

    private struct Page: Encodable {
        let id = UUID()
        let physicalIndex: Int
        let documentID: UUID
        let sourcePageID: UUID
        let role: String
    }

    private struct Companion: Encodable {
        let schema = CatalogueRecord.schema
        let revision = UUID()
        let parents: [UUID] = []
        let fileID: UUID
        let contentRevision: UUID
        let pages: [Page]
        let documents: [Document]
        let fileFields: [String: Field]
        let preservationManifestSHA256: Data?
        let ocrPending: Bool?
    }

    static func makeRecord(for entry: MigrationManifest.Entry, identity: CataloguePDFIdentity, pageCount: Int,
                           kept: [MigrationImport.Input]) throws -> (CatalogueRecord, PreservationCopy.Manifest?) {
        let document = Document(id: UUID(), ownerFileID: identity.fileID, fields: entry.documentFields.mapValues(Field.init))
        let imageOnly = entry.mode == "wrap-image-pdf"
        let pages = (0..<pageCount).map { index in
            Page(physicalIndex: index, documentID: document.id, sourcePageID: UUID(), role: imageOnly ? "image" : "page")
        }
        guard kept.isEmpty || kept.count == pages.count else { throw PreservationCopy.Failure.unverified }
        let preservation = kept.isEmpty ? nil : PreservationCopy.Manifest(
            fileID: identity.fileID, sources: try kept.map { try $0.preservationSource() },
            pages: pages.enumerated().map { .init(id: $0.element.sourcePageID, sourceIndex: $0.offset, originalPageIndex: 0) })
        let wire = Companion(fileID: identity.fileID, contentRevision: identity.contentRevision, pages: pages,
                             documents: [document], fileFields: entry.fileFields.mapValues(Field.init),
                             preservationManifestSHA256: try preservation?.digest(), ocrPending: imageOnly ? true : nil)
        let record = try CatalogueRecord(json: MigrationFiles.json(wire))
        try preservation?.validate(against: record)
        return (record, preservation)
    }

    func record(for entry: MigrationManifest.Entry, pageCount: Int) throws -> CatalogueRecord {
        let record = try CatalogueRecord(json: companion)
        let imageOnly = entry.mode == MigrationSpec.ImageMode.wrap.rawValue
        guard record.pages.count == pageCount,
              record.pages.allSatisfy({ $0.role == (imageOnly ? "image" : "page") }),
              let raw = try JSONSerialization.jsonObject(with: companion) as? [String: Any],
              (raw["ocrPending"] as? Bool) == (imageOnly ? true : nil),
              let documents = raw["documents"] as? [[String: Any]], documents.count == 1,
              try Self.agrees(documents[0]["fields"], with: entry.documentFields),
              try Self.agrees(raw["fileFields"], with: entry.fileFields) else {
            throw MigrationError.invalid("The frozen companion disagrees with the review.")
        }
        return record
    }

    private static func agrees(_ object: Any?, with facts: [String: MigrationManifest.Fact]) throws -> Bool {
        guard let fields = object as? [String: [String: Any]], Set(fields.keys) == Set(facts.keys) else { return false }
        for (name, fact) in facts {
            let expected = Field(fact)
            guard let field = fields[name], field["origin"] as? String == expected.origin,
                  field["state"] as? String == expected.state,
                  let value = field["value"], let evidence = field["evidence"],
                  try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
                    == Self.compact(expected.value),
                  try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys, .withoutEscapingSlashes])
                    == Self.compact(expected.evidence) else { return false }
        }
        return true
    }

    private static func compact(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    func checkPreservation(_ kept: [MigrationImport.Input], against record: CatalogueRecord) throws {
        guard let preservation else {
            guard kept.isEmpty, record.preservationManifestSHA256 == nil else { throw PreservationCopy.Failure.unverified }
            return
        }
        try preservation.validate(against: record)
        guard try preservation.digest() == record.preservationManifestSHA256,
              preservation.sources.count == kept.count, preservation.pages.count == kept.count else {
            throw PreservationCopy.Failure.unverified
        }
        for (index, input) in kept.enumerated() {
            let source = preservation.sources[index]
            guard source.fingerprint.byteCount == input.file.bytes,
                  MigrationFiles.hex(source.fingerprint.sha256) == input.file.sha256,
                  preservation.pages[index].sourceIndex == index, preservation.pages[index].originalPageIndex == 0,
                  preservation.pages[index].id == record.pages[index].sourcePageID else {
                throw PreservationCopy.Failure.unverified
            }
        }
    }

    static func verify(_ record: CatalogueRecord, pdfSHA256: Data, preservation: PreservationCopy.Manifest?,
                       reader: CatalogueReader, occurrence: CatalogueAssociation.Occurrence,
                       snapshot: CatalogueReader.Snapshot) throws {
        let verified = try snapshot.facts(at: occurrence.relativePath).file.get().pair.record
        guard verified.originalJSON == record.originalJSON else {
            throw MigrationError.invalid("The filed catalogue companion differs from the approved companion.")
        }
        try reader.withOccurrence(occurrence) { _, parent, name in
            try reader.withProvenPDF(name, in: parent, at: occurrence) { open, proof in
                let fingerprint = try PreservationCopy.Fingerprint(reading: open.descriptor)
                guard proof.fileID == record.fileID, proof.contentRevision == record.contentRevision,
                      proof.pageCount == record.pages.count, fingerprint.sha256 == pdfSHA256 else {
                    throw MigrationError.invalid("The filed PDF differs from the prepared PDF.")
                }
            }
        }
        if let preservation {
            let identity = CataloguePDFIdentity(fileID: record.fileID, contentRevision: record.contentRevision)
            for (index, page) in preservation.pages.enumerated() {
                let original = try PreservationCopy.open(in: reader, at: occurrence, physicalPageIndex: index, expected: identity)
                guard original.selection.source == preservation.sources[page.sourceIndex],
                      original.selection.originalPageIndex == page.originalPageIndex else {
                    throw PreservationCopy.Failure.unverified
                }
            }
        }
    }
}
