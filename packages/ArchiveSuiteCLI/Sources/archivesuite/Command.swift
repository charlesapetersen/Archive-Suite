import ArchiveSuiteOperations
import Foundation

struct Command {
    private var options: [String: String]

    init(_ arguments: ArraySlice<String>) throws {
        guard arguments.count.isMultiple(of: 2) else { throw ReadFailure.invalidRequest }
        var options: [String: String] = [:]
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let flag = arguments[index]
            guard flag.hasPrefix("--"), options[flag] == nil else { throw ReadFailure.invalidRequest }
            options[flag] = arguments[index + 1]
            index += 2
        }
        self.options = options
    }

    mutating func take(_ key: String) -> String? { options.removeValue(forKey: "--" + key) }

    mutating func need(_ key: String) throws -> String {
        guard let value = take(key), !value.isEmpty else { throw ReadFailure.invalidRequest }
        return value
    }

    mutating func optionalInt(_ key: String) throws -> Int? {
        guard let value = take(key) else { return nil }
        guard let number = Int(value), number >= 0 else { throw ReadFailure.invalidRequest }
        return number
    }

    mutating func enumValue<T: RawRepresentable>(_ key: String, as _: T.Type) throws -> T? where T.RawValue == String {
        guard let value = take(key) else { return nil }
        guard let parsed = T(rawValue: value) else { throw ReadFailure.invalidRequest }
        return parsed
    }

    mutating func scope() throws -> UUID {
        guard let id = UUID(uuidString: try need("scope")) else { throw ReadFailure.invalidRequest }
        return id
    }

    mutating func page() throws -> ReadRequest.ListPage {
        ReadRequest.ListPage(limit: try optionalInt("limit") ?? 10, cursor: take("cursor"))
    }

    mutating func chronology() throws -> ReadRequest.Chronology {
        try .init(dateFrom: take("date-from"), dateTo: take("date-to"), person: take("person"),
                  sort: enumValue("sort", as: ReadRequest.Sort.self) ?? .relevance)
    }

    func finish() throws {
        guard options.isEmpty else { throw ReadFailure.invalidRequest }
    }

    static func write(_ arguments: [String], action: String) throws -> (ArchiveWriteRequest, ReadFormat) {
        var command = try Command(arguments.dropFirst(2))
        let format = try command.enumValue("format", as: ReadFormat.self) ?? .json
        guard format != .png else { throw ReadFailure.invalidRequest }
        var fields: [String: Any] = ["scope": try command.scope().uuidString]
        switch action {
        case "catalogue_propose":
            fields["ref"] = try command.need("ref")
            fields["base"] = try command.need("base")
            fields["pageIndex"] = try command.optionalInt("page")
            fields["previewToken"] = command.take("preview-token")
            fields["edits"] = try array(command.need("edits"))
        case "stage_improve_ocr":
            fields["entries"] = try array(command.need("entries"))
        case "notes_create":
            fields["kind"] = try command.need("kind")
            fields["folder"] = try command.need("folder")
            fields["title"] = try command.need("title")
            fields["date"] = command.take("date")
            fields["datePrecision"] = command.take("date-precision")
            fields["blocks"] = try command.take("blocks").map(array)
            fields["tags"] = try command.take("tags").map(array)
        case "notes_append", "notes_trash":
            fields["ref"] = try command.need("ref")
            fields["base"] = try command.need("base")
            if action == "notes_append" { fields["blocks"] = try array(command.need("blocks")) }
        default:
            throw ReadFailure.invalidRequest
        }
        try command.finish()
        let data = try JSONSerialization.data(withJSONObject: fields)
        return (try ArchiveWriteRequest.decode(action, from: data), format)
    }

    private static func array(_ text: String) throws -> [Any] {
        guard let array = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any] else {
            throw ReadFailure.invalidRequest
        }
        return array
    }

    static func read(_ arguments: [String]) throws -> (ReadRequest, ReadFormat) {
        guard arguments.count >= 2 else { throw ReadFailure.invalidRequest }
        var command = try Command(arguments.dropFirst(2))
        let scope = try command.scope()
        let format = try command.enumValue("format", as: ReadFormat.self) ?? .json
        let request: ReadRequest
        switch (arguments[0], arguments[1]) {
        case ("archive", "search"):
            request = try .archiveSearch(scope: scope, query: command.take("query") ?? "",
                                         tag: command.take("tag"), date: command.take("date"),
                                         container: command.take("container"), page: command.page(),
                                         chronology: command.chronology(), kind: command.take("kind"))
        case ("archive", "get"):
            request = try .archiveGet(scope: scope, ref: command.need("ref"),
                                      pageIndex: command.optionalInt("page"), cursor: command.take("cursor"))
        case ("archive", "find-in-doc"):
            request = try .archiveFindInDoc(scope: scope, ref: command.need("ref"), query: command.need("query"),
                                            page: command.page())
        case ("archive", "render-page"):
            guard let page = try command.optionalInt("page") else { throw ReadFailure.invalidRequest }
            request = try .renderPage(scope: scope, ref: command.need("ref"), pageIndex: page,
                                       maxPixels: command.optionalInt("max-pixels") ?? 1024)
        case ("archive", "stats"):
            request = try .archiveStats(scope: scope, breakdown: command.enumValue("by", as: ReadRequest.Breakdown.self) ?? .tags,
                                         page: command.page())
        case ("notes", "search"):
            request = try .notesSearch(scope: scope, query: command.take("query") ?? "",
                                       kind: command.enumValue("kind", as: ReadRequest.NoteKind.self),
                                       folder: command.take("folder"), page: command.page(),
                                       chronology: command.chronology(), tag: command.take("tag"))
        case ("notes", "get"):
            request = try .notesGet(scope: scope, ref: command.need("ref"), cursor: command.take("cursor"))
        case ("notes", "folders"):
            request = try .notesFolders(scope: scope, page: command.page())
        case ("notes", "stats"):
            request = try .notesStats(scope: scope,
                                      breakdown: command.enumValue("by", as: ReadRequest.NotesBreakdown.self) ?? .kinds,
                                      page: command.page())
        case ("link", "resolve"):
            request = try .resolveLink(scope: scope, url: command.need("url"))
        default:
            throw ReadFailure.invalidRequest
        }
        try command.finish()
        if format == .png, case .renderPage = request { return (request, format) }
        guard format != .png else { throw ReadFailure.invalidRequest }
        return (request, format)
    }
}
