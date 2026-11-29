import ArchiveNotesCore
import Foundation

package struct NotesWriteRequest: Sendable {
    struct Create: Sendable {
        let kind: Item.Kind
        let folder: String
        let title: String
        let date: String?
        let precision: Item.DatePrecision?
        let tags: [String]
        let blocks: [Content]
    }

    struct Existing: Sendable {
        let ref: String
        let base: String
    }

    struct Content: Decodable, Sendable {
        let markdown: String?
        let source: Source?

        struct Source: Decodable, Sendable {
            let scope: UUID
            let ref: String
            let pageIndex: Int?
            let blockIndex: Int?
        }

        static func parse(_ objects: Any?) throws -> [Self] {
            guard let rows = objects as? [[String: Any]], (1...8).contains(rows.count) else {
                throw ReadFailure.invalidRequest
            }
            var size = 0
            return try rows.map { row in
                guard !row.isEmpty, Set(row.keys).isSubset(of: ["markdown", "source"]),
                      row["markdown"] == nil || row["markdown"] is String else { throw ReadFailure.invalidRequest }
                if let source = row["source"] {
                    guard let source = source as? [String: Any],
                          Set(source.keys).isSubset(of: ["scope", "ref", "pageIndex", "blockIndex"]),
                          ArchiveWriteRequest.token(source["ref"]) != nil,
                          source["pageIndex"] == nil || source["blockIndex"] == nil else {
                        throw ReadFailure.invalidRequest
                    }
                    for key in ["pageIndex", "blockIndex"] {
                        if let value = source[key] { _ = try ArchiveWriteRequest.integer(value) }
                    }
                }
                guard let content = try? JSONDecoder().decode(Self.self, from: Wire.json(row)),
                      content.source != nil || !(content.markdown ?? "").isEmpty,
                      content.markdown?.contains("\0") != true else { throw ReadFailure.invalidRequest }
                size += content.markdown?.utf8.count ?? 0
                guard size <= Self.byteLimit else { throw ReadFailure.tooLarge }
                return content
            }
        }

        static let byteLimit = 64 * 1024
    }

    enum Change: Sendable {
        case create(Create)
        case append(Existing, [Content])
        case trash(Existing)
    }

    let scope: UUID
    let change: Change

    var action: ArchiveWriteAction {
        switch change {
        case .create: .notesCreate
        case .append: .notesAppend
        case .trash: .notesTrash
        }
    }

    init(scope: UUID, action: ArchiveWriteAction, object: [String: Any]) throws {
        self.scope = scope
        switch action {
        case .notesCreate:
            guard Set(object.keys).isSubset(of: ["scope", "kind", "folder", "title", "date", "datePrecision",
                                                 "tags", "blocks"]),
                  let kind = (object["kind"] as? String).flatMap(Item.Kind.init(rawValue:)),
                  let folder = ArchiveWriteRequest.token(object["folder"]),
                  let title = object["title"] as? String, Self.scalar(title, maxBytes: 240),
                  NoteStore.sanitizedTitle(title).utf8.count <= 251,
                  object["tags"] == nil || object["tags"] is [String] else { throw ReadFailure.invalidRequest }
            let tags = object["tags"] as? [String] ?? []
            guard tags.count <= 25, tags.allSatisfy({ Self.scalar($0, maxBytes: 128) }) else {
                throw ReadFailure.invalidRequest
            }
            let date = object["date"] as? String
            let precision = (object["datePrecision"] as? String).flatMap(Item.DatePrecision.init(rawValue:))
            guard (object["date"] == nil && object["datePrecision"] == nil)
                || (date?.utf8.count ?? 0 <= 10 && Item.archiveDate(date, precision: precision) != nil) else {
                throw ReadFailure.invalidRequest
            }
            let blocks = try object["blocks"].map(Content.parse) ?? []
            change = .create(.init(kind: kind, folder: folder, title: title, date: date, precision: precision,
                                   tags: tags, blocks: blocks))
        case .notesAppend, .notesTrash:
            let append = action == .notesAppend
            let fields: Set<String> = append ? ["scope", "ref", "base", "blocks"] : ["scope", "ref", "base"]
            guard Set(object.keys) == fields, let ref = ArchiveWriteRequest.token(object["ref"]),
                  let base = ArchiveWriteRequest.token(object["base"]) else { throw ReadFailure.invalidRequest }
            let existing = Existing(ref: ref, base: base)
            change = append ? try .append(existing, Content.parse(object["blocks"])) : .trash(existing)
        default:
            throw ReadFailure.invalidRequest
        }
    }

    private static func scalar(_ value: String, maxBytes: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespaces).isEmpty && value.utf8.count <= maxBytes
            && value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0)
                && !CharacterSet.newlines.contains($0) }
    }
}
