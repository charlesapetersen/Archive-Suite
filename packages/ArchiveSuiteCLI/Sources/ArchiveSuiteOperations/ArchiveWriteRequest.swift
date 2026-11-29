import ArchiveCore
import Foundation

package enum ArchiveWriteRequest: Sendable {
    case cataloguePropose(Proposal)
    case stageImproveOCR(Stage)
    case notes(NotesWriteRequest)

    package struct Proposal: Sendable {
        let scope: UUID
        let ref: String
        let pageIndex: Int?
        let base: String
        let edits: [ProposalEdit]
        let previewToken: String?
    }

    struct ProposalEdit: Sendable {
        let edit: CatalogueWriter.ModelEdit
        let wire: Data
    }

    package struct Stage: Sendable {
        let scope: UUID
        let entries: [Selection]
    }

    struct Selection: Sendable {
        let ref: String
        let pairIndices: [Int]?
    }

    var target: (UUID, ArchiveWriteAction) {
        switch self {
        case .cataloguePropose(let proposal): (proposal.scope, .cataloguePropose)
        case .stageImproveOCR(let stage): (stage.scope, .stageImproveOCR)
        case .notes(let request): (request.scope, request.action)
        }
    }

    package static func decode(_ action: String, from data: Data) throws -> Self {
        guard data.count <= Wire.requestLimit else { throw ReadFailure.tooLarge }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scope = (object["scope"] as? String).flatMap(UUID.init(uuidString:)) else {
            throw ReadFailure.invalidRequest
        }
        switch ArchiveWriteAction(rawValue: action) {
        case .cataloguePropose:
            guard Set(object.keys).isSubset(of: ["scope", "ref", "pageIndex", "base", "edits", "previewToken"]),
                  let ref = token(object["ref"]), let base = token(object["base"]),
                  let edits = object["edits"] as? [[String: Any]], (1...8).contains(edits.count),
                  object["previewToken"] == nil || token(object["previewToken"]) != nil else {
                throw ReadFailure.invalidRequest
            }
            let page = try object["pageIndex"].map(integer)
            let parsed = try edits.map(proposalEdit)
            guard Set(parsed.map(\.edit.field)).count == parsed.count else { throw ReadFailure.invalidRequest }
            return .cataloguePropose(.init(scope: scope, ref: ref, pageIndex: page, base: base, edits: parsed,
                                          previewToken: token(object["previewToken"])))
        case .stageImproveOCR:
            guard Set(object.keys) == ["scope", "entries"],
                  let entries = object["entries"] as? [[String: Any]], (1...8).contains(entries.count) else {
                throw ReadFailure.invalidRequest
            }
            let selections = try entries.map { entry in
                guard Set(entry.keys).isSubset(of: ["ref", "pairIndices"]), let ref = token(entry["ref"]) else {
                    throw ReadFailure.invalidRequest
                }
                let pairs = try entry["pairIndices"].map { value in
                    guard let values = value as? [Any], !values.isEmpty else { throw ReadFailure.invalidRequest }
                    let indices = try values.map(integer)
                    guard Set(indices).count == indices.count else { throw ReadFailure.invalidRequest }
                    return indices
                }
                return Selection(ref: ref, pairIndices: pairs)
            }
            guard Set(selections.map(\.ref)).count == selections.count else { throw ReadFailure.invalidRequest }
            return .stageImproveOCR(.init(scope: scope, entries: selections))
        case let action? where action.kind == .notes:
            return try .notes(.init(scope: scope, action: action, object: object))
        default:
            throw ReadFailure.invalidRequest
        }
    }

    static func token(_ value: Any?) -> String? {
        guard let text = value as? String, text.utf8.count == 43, text.utf8.allSatisfy({
            switch $0 {
            case 45, 48...57, 65...90, 95, 97...122: true
            default: false
            }
        }) else { return nil }
        return text
    }

    static func integer(_ raw: Any) throws -> Int {
        guard let data = try? JSONSerialization.data(withJSONObject: raw, options: .fragmentsAllowed),
              let value = try? JSONDecoder().decode(Int.self, from: data), value >= 0 else {
            throw ReadFailure.invalidRequest
        }
        return value
    }

    private static func proposalEdit(_ object: [String: Any]) throws -> ProposalEdit {
        guard Set(object.keys) == ["field", "value"], let key = object["field"] as? String,
              let field = CatalogueEdit.DocumentField(rawValue: key), let raw = object["value"] else {
            throw ReadFailure.invalidRequest
        }
        let value: CatalogueEdit.Value
        switch field {
        case .documentDate, .sentWith, .publicationDate:
            guard let dateObject = raw as? [String: Any], Set(dateObject.keys) == ["date", "uncertain"],
                  let date = try? JSONDecoder().decode(CatalogueRecord.DateValue.self, from: Wire.json(dateObject))
            else { throw ReadFailure.invalidRequest }
            value = .date(date)
        case .byline, .senders, .recipients, .sendingPlaces, .recipientPlaces, .subjects:
            guard let names = raw as? [String] else { throw ReadFailure.invalidRequest }
            value = .names(names)
        case .title, .documentKind, .itemType, .publication:
            guard let text = raw as? String else { throw ReadFailure.invalidRequest }
            value = .text(text)
        }
        return ProposalEdit(edit: .init(field, value), wire: try Wire.json(object))
    }
}
