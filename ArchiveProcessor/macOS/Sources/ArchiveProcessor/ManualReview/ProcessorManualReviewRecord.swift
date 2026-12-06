import ArchiveCore
import Foundation

enum ProcessorManualReviewRecord {
    private struct ReviewProvenance: Encodable {
        let groupID: UUID
        let box: String?
        let folder: String?
        let marker: ProcessorManualReviewFiling.Marker?
        let sourcePages: [ProcessorManualReviewFiling.PageOrigin]
        let notes: ManualReviewDraft.Fields.Entry?
        /// True when any page was filed without OCR, so the file can be found for a later read.
        let ocrPending: Bool?
    }

    static func make(groupID: UUID, fields: ManualReviewDraft.Fields, marker: ProcessorManualReviewFiling.Marker?,
                     pages: [ManualReviewDraft.Page], box: String?, folder: String?,
                     sourcePages: [ProcessorCatalogueRecord.SourcePage],
                     provenance: [ProcessorManualReviewFiling.PageOrigin], identity: CataloguePDFIdentity,
                     preservation: ProcessorPreservationFiling) throws -> Data {
        let type = marker?.itemType
        let tags = type.map(TagGenerator.markerTags(for:)) ?? GeneratedTags()
        var documentFields = ProcessorCatalogueRecord.documentFields(
            tags: tags, type: type, dateIsUserSet: false, subjectsAreUserSet: false,
            dating: nil, itemFields: nil, entities: nil
        )
        documentFields.title = string(.title, in: fields)
        documentFields.documentKind = string(.documentType, in: fields)
        documentFields.byline = list(.author, in: fields)
        documentFields.recipients = list(.recipient, in: fields)
        documentFields.documentDate = try date(.date, in: fields, uncertain: fields.uncertain ?? false)
        documentFields.sentWith = try date(.sentWith, in: fields, uncertain: false)
        documentFields.publicationDate = try date(.publicationDate, in: fields, uncertain: false)
        if !fields.addedSubjects.isEmpty || !fields.removedSubjects.isEmpty {
            let subjects = fields.applyingSubjects(to: tags.subjectTags)
            documentFields.subjects = .init(subjects.isEmpty ? nil : subjects, origin: "user")
        }

        let document = ProcessorCatalogueRecord.Document(id: UUID(), ownerFileID: identity.fileID,
                                                         fields: documentFields, enclosedWith: nil)
        // A newly filed copy starts unread, as ordinary Processor filing marks it.
        let fileFields = ProcessorCatalogueRecord.fileFields(
            tags: tags, quality: nil, unread: true, failed: provenance.contains { $0.ocr == .failed }
        )
        let candidate = try ProcessorCatalogueRecord(identity: identity, sourcePages: sourcePages, document: document,
                                                     fileFields: fileFields,
                                                     preservationManifestSHA256: preservation.manifest.digest()).encoded()
        let record = try CatalogueRecord(json: candidate)
        let extensionData = try JSONEncoder().encode(ReviewProvenance(
            groupID: groupID, box: box, folder: folder, marker: marker, sourcePages: provenance,
            notes: fields.entries[.notes],
            ocrPending: provenance.contains(where: { $0.ocr == .notRequested }) ? true : nil
        ))
        guard var json = try JSONSerialization.jsonObject(with: candidate) as? [String: Any],
              var documents = json["documents"] as? [[String: Any]], documents.count == 1,
              var encodedFields = documents[0]["fields"] as? [String: Any] else {
            throw CatalogueRecord.Invalid.inconsistentRecord
        }
        json["manualReview"] = try JSONSerialization.jsonObject(with: extensionData)

        let fieldKeys: [ManualReviewDraft.Field: String] = [
            .title: "title", .documentType: "documentKind", .author: "byline", .recipient: "recipients",
            .date: "documentDate", .sentWith: "sentWith", .publicationDate: "publicationDate"
        ]
        let physical = Dictionary(record.pages.filter { $0.role == "image" }.compactMap { page in
            page.sourcePageID.map { ($0, page.id) }
        }, uniquingKeysWith: { first, _ in first })
        for (field, key) in fieldKeys {
            guard let evidence = fields.entries[field]?.evidencePage,
                  let sourceIndex = pages.firstIndex(where: { $0.id == evidence }),
                  let pageID = physical[sourcePages[sourceIndex].id],
                  var envelope = encodedFields[key] as? [String: Any] else { continue }
            envelope["evidence"] = [["source": "user", "pageID": pageID.uuidString]]
            encodedFields[key] = envelope
        }
        documents[0]["fields"] = encodedFields
        json["documents"] = documents
        return try CatalogueRecord(json: JSONSerialization.data(withJSONObject: json, options: .sortedKeys)).originalJSON
    }

    private static func string(_ field: ManualReviewDraft.Field, in fields: ManualReviewDraft.Fields)
        -> ProcessorCatalogueRecord.Field<String>? {
        fields.text(field).map { .init($0.isEmpty ? nil : $0, origin: "user") }
    }

    private static func list(_ field: ManualReviewDraft.Field, in fields: ManualReviewDraft.Fields)
        -> ProcessorCatalogueRecord.Field<[String]>? {
        fields.names(field).map { .init($0.isEmpty ? nil : $0, origin: "user") }
    }

    private static func date(_ field: ManualReviewDraft.Field, in fields: ManualReviewDraft.Fields, uncertain: Bool)
        throws -> ProcessorCatalogueRecord.Field<CatalogueRecord.DateValue>? {
        guard let entry = fields.entries[field] else { return nil }
        guard !entry.value.isEmpty else { return .init(nil, origin: "user") }
        guard let date = ArchiveDate.parse(wireValue: entry.value) else {
            throw ManualReviewError.invalidDate("The saved date could not be read.")
        }
        return .init(.init(date: date, uncertain: uncertain), origin: "user")
    }
}
