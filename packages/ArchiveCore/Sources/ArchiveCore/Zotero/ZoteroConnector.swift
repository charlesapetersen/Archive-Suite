import Foundation

// MARK: - Add to Zotero (W47.ct-zotero-tags; `SPEC/containers.md` §Zotero "Add to Zotero")
//
// Zotero's CSL-JSON importer takes no tags, so the export file carries the subjects only as text. A running Zotero
// (7 or later) takes items over its connector endpoint on this Mac, `POST /connector/saveItems`, the one the browser
// connector saves through: no key, no setting to turn on, saved into the library or collection selected in Zotero.
// Those items are in the translator form `itemFromCSLJSON` makes from the CSL-JSON item, so `connectorItem` makes
// exactly what Zotero's own importer would make of `ZoteroExport.item` (checked against Zotero 10.0.9's importer,
// `Tools/zotero-import`), and adds the subjects as tags.

extension ZoteroExport {
    /// How a CSL type imports in Zotero 10: the Zotero type, and which of the type-dependent variables it keeps.
    struct ConnectorType {
        var itemType: String
        /// `genre` → the base field `type` (Letter Type, Report Type, Presentation Type).
        var genre = false
        /// `publisher-place` → `place`.
        var place = false
        /// `container-title` → `publicationTitle`.
        var publication = false
        /// `medium` (Artwork's Medium).
        var medium = false
        /// `archive`, `archive_location`, `call-number` (every type here but Presentation).
        var archive = true
        /// The creator type an author takes (Artwork's Artist, Presentation's Presenter).
        var authorType = "author"
        /// Letter has a recipient creator; elsewhere a recipient becomes the type's primary creator.
        var recipient = false
    }

    static func connectorType(csl: String) -> ConnectorType {
        switch csl {
        case "personal_communication": return ConnectorType(itemType: "letter", genre: true, recipient: true)
        case "report": return ConnectorType(itemType: "report", genre: true, place: true)
        case "speech": return ConnectorType(itemType: "presentation", genre: true, place: true, archive: false,
                                            authorType: "presenter")
        case "article-newspaper": return ConnectorType(itemType: "newspaperArticle", place: true, publication: true)
        case "article-magazine": return ConnectorType(itemType: "magazineArticle", publication: true)
        case "article-journal": return ConnectorType(itemType: "journalArticle", publication: true)
        case "graphic": return ConnectorType(itemType: "artwork", medium: true, authorType: "artist")
        default: return ConnectorType(itemType: "document")
        }
    }

    /// The Zotero item for a CSL-JSON item `item` made, as Zotero's importer makes it, with `subjects` as its tags.
    static func connectorItem(csl: [String: Any], subjects: [String]) -> [String: Any] {
        let type = connectorType(csl: csl["type"] as? String ?? "document")
        var out: [String: Any] = ["id": csl["id"] ?? "", "itemType": type.itemType]
        var fields: [(String, String)] = [("title", "title"), ("note", "extra"), ("URL", "url")]
        if type.archive {
            fields += [("archive", "archive"), ("archive_location", "archiveLocation"), ("call-number", "callNumber")]
        }
        if type.genre { fields.append(("genre", "type")) }
        if type.place { fields.append(("publisher-place", "place")) }
        if type.publication { fields.append(("container-title", "publicationTitle")) }
        if type.medium { fields.append(("medium", "medium")) }
        for (variable, field) in fields { if let v = csl[variable] as? String { out[field] = v } }

        var creators: [[String: Any]] = []
        for (variable, creatorType) in [("author", type.authorType),
                                        ("recipient", type.recipient ? "recipient" : type.authorType)] {
            for name in csl[variable] as? [[String: String]] ?? [] {
                guard let literal = name["literal"] else { continue }
                creators.append(["creatorType": creatorType, "lastName": literal, "fieldMode": 1])
            }
        }
        out["creators"] = creators
        if let issued = csl["issued"] as? [String: Any], let date = zoteroDate(issued) { out["date"] = date }
        out["tags"] = subjects.map { ["tag": $0] }
        return out
    }

    /// `issued` as Zotero writes it (`Zotero.Date.formatDate`, en-US): "1959", "March 1959", "March 12, 1959"; a
    /// literal as written.
    static func zoteroDate(_ issued: [String: Any]) -> String? {
        if let literal = issued["literal"] as? String { return literal }
        guard let parts = (issued["date-parts"] as? [[Int]])?.first, let year = parts.first else { return nil }
        guard parts.count > 1, (1...12).contains(parts[1]) else { return "\(year)" }
        let month = zoteroMonths[parts[1] - 1]
        return parts.count > 2 ? "\(month) \(parts[2]), \(year)" : "\(month) \(year)"
    }

    /// The Zotero items for `sources`, in order, ids as `export` numbers them.
    public static func connectorItems(_ sources: [ZoteroSource]) -> [[String: Any]] {
        var seen: [String: Int] = [:]
        return sources.map { source in
            let n = seen[source.fileName, default: 0] + 1
            seen[source.fileName] = n
            let csl = item(source, id: n == 1 ? source.fileName : "\(source.fileName) (\(n))")
            return connectorItem(csl: csl, subjects: source.tags.map(Self.subjects) ?? [])
        }
    }
}

private let zoteroMonths = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                             "October", "November", "December"]

/// Saves items into the Zotero running on this Mac. Only loopback is ever contacted.
public struct ZoteroConnector: Sendable {
    public enum Failure: Error, Equatable {
        /// Nothing answers on Zotero's port: Zotero is not open.
        case notRunning
        /// Zotero answered, but did not save (a read-only library is selected, say).
        case refused(status: Int)
        case cannotCheck(status: Int?)
        case invalidLibraryResponse
        case busy
    }

    /// Zotero's connector server (`extensions.zotero.httpServer.port`, 23119 by default).
    public static let defaultPort = 23119
    /// The most items one request carries.
    static let batchSize = 50

    let base: URL
    private let send: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    private static let gate = ZoteroExportGate()

    public init(port: Int = ZoteroConnector.defaultPort, session: URLSession = .shared) {
        self.init(port: port) { request in
            let (data, response) = try await session.data(for: request, delegate: ZoteroNoRedirect())
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
    }

    init(port: Int, send: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        base = URL(string: "http://127.0.0.1:\(port)")!
        self.send = send
    }

    /// Whether a Zotero answers on this Mac (`GET /connector/ping`).
    public func isRunning() async -> Bool {
        var request = URLRequest(url: base.appendingPathComponent("connector/ping"), timeoutInterval: 3)
        request.httpMethod = "GET"
        guard let (_, response) = try? await send(request) else { return false }
        return response.statusCode == 200
    }

    /// The request bodies for `items`, `batchSize` items each, one save session each.
    static func bodies(_ items: [[String: Any]]) throws -> [Data] {
        try stride(from: 0, to: items.count, by: batchSize).map { start in
            let batch = Array(items[start..<min(start + batchSize, items.count)])
            return try JSONSerialization.data(withJSONObject: ["sessionID": UUID().uuidString, "items": batch],
                                              options: [.sortedKeys, .withoutEscapingSlashes])
        }
    }

    /// Checks every accessible library before creating anything. A failed check never becomes an empty result.
    // A second command in the same app must wait for the first operation to finish before retrying.
    public func save(_ sources: [ZoteroSource]) async -> ZoteroAddResult {
        var result = ZoteroAddResult()
        let candidates = ZoteroExport.uniqueSources(sources).filter { source in
            guard source.exportIdentity != nil, source.catalogueUnavailable == nil else {
                result.unverified += 1
                return false
            }
            return true
        }
        guard !candidates.isEmpty else { return result }
        guard await Self.gate.begin(base) else {
            result.failure = .busy
            return result
        }
        do {
            try await checkAndSave(candidates, result: &result)
        } catch {
            result.failure = error as? Failure ?? .invalidLibraryResponse
        }
        await Self.gate.end(base)
        return result
    }

    private func checkAndSave(_ sources: [ZoteroSource], result: inout ZoteroAddResult) async throws {
        let ids = Set(sources.flatMap { [$0.exportIdentity, $0.legacyExportAlias].compactMap { $0 } })
        var existing: [ZoteroExportIdentity: [ZoteroLibraryMatch]] = [:]
        try await readItems(at: "/api/users/0/items", library: "library", matching: ids, into: &existing)
        // The Connector can save into a selected group. Look in those libraries too so a second export
        // finds the item wherever the first export placed it.
        let (groupsData, _) = try await read("/api/users/0/groups")
        guard let groups = try? JSONDecoder().decode([ZoteroGroup].self, from: groupsData),
              groups.allSatisfy({ $0.id > 0 }) else { throw Failure.invalidLibraryResponse }
        for id in Set(groups.map(\.id)).sorted() {
            try await readItems(at: "/api/groups/\(id)/items", library: "groups/\(id)", matching: ids, into: &existing)
        }

        var fresh: [ZoteroSource] = []
        for source in sources {
            guard let identity = source.exportIdentity else { continue }
            let matches = existing[identity] ?? source.legacyExportAlias.flatMap { existing[$0] } ?? []
            guard !matches.isEmpty else {
                fresh.append(source)
                continue
            }
            result.alreadyInZotero += 1
            let fields = ZoteroExportFields(ZoteroExport.connectorItems([source])[0])
            let drift = matches.compactMap { match -> ZoteroDrift? in
                guard match.revision != fields.revision else { return nil }
                let changes = fields.changes(from: ZoteroExportFields(match.item))
                return changes.isEmpty ? nil : ZoteroDrift(selectURL: match.selectURL, sourceName: source.fileName,
                                                            changes: changes)
            }
            if !drift.isEmpty {
                result.drifted += 1
                result.differences += drift
            }
        }

        let items = ZoteroExport.connectorItems(fresh)
        for (index, body) in try Self.bodies(items).enumerated() {
            var request = URLRequest(url: base.appendingPathComponent("connector/saveItems"), timeoutInterval: 60)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("3", forHTTPHeaderField: "X-Zotero-Connector-API-Version")
            request.httpBody = body
            let response: HTTPURLResponse
            do { (_, response) = try await send(request) } catch { throw Failure.notRunning }
            guard response.statusCode == 201 else { throw Failure.refused(status: response.statusCode) }
            result.added += min(Self.batchSize, items.count - index * Self.batchSize)
        }
    }

    private func readItems(at path: String, library: String, matching ids: Set<ZoteroExportIdentity>,
                           into existing: inout [ZoteroExportIdentity: [ZoteroLibraryMatch]]) async throws {
        let limit = 250
        var start = 0
        var total: Int?
        var version: String?
        var seenKeys: Set<String> = []
        while true {
            let (data, response) = try await read(path, query: [
                .init(name: "limit", value: String(limit)), .init(name: "start", value: String(start)),
                .init(name: "sort", value: "dateAdded"), .init(name: "direction", value: "asc"),
            ])
            guard let page = try? JSONDecoder().decode([ZoteroLibraryItem].self, from: data) else {
                throw Failure.invalidLibraryResponse
            }
            let pageVersion = response.value(forHTTPHeaderField: "Last-Modified-Version")
            let pageTotal = response.value(forHTTPHeaderField: "Total-Results").flatMap(Int.init)
            if start == 0 { version = pageVersion; total = pageTotal }
            guard version == pageVersion, total == pageTotal else { throw Failure.invalidLibraryResponse }
            for item in page {
                guard item.key.utf8.count == 8, item.key.utf8.allSatisfy({
                    (65...90).contains($0) || (48...57).contains($0)
                }), seenKeys.insert(item.key).inserted else { throw Failure.invalidLibraryResponse }
                guard let extra = item.data.extra, let identity = ZoteroExportIdentity(extra: extra) else { continue }
                let alias = ZoteroExportFields.line("ArchiveSuite-Path-ID", in: extra)
                    .map { ZoteroExportIdentity(file: $0, document: nil) }
                let link = URL(string: "zotero://select/\(library)/items/\(item.key)")!
                let match = ZoteroLibraryMatch(selectURL: link, item: item.data,
                                               revision: ZoteroExportFields.line("ArchiveSuite-Rev", in: extra))
                for key in [identity, alias].compactMap({ $0 }) where ids.contains(key) {
                    existing[key, default: []].append(match)
                }
            }
            start += page.count
            let hasNext = response.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true
            if let total {
                guard start <= total else { throw Failure.invalidLibraryResponse }
                if start == total, !hasNext { return }
            } else if !hasNext, page.count < limit {
                return
            }
            guard !page.isEmpty else { throw Failure.invalidLibraryResponse }
        }
    }

    private func read(_ path: String, query: [URLQueryItem] = []) async throws -> (Data, HTTPURLResponse) {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        let data: Data, response: HTTPURLResponse
        do { (data, response) = try await send(request) } catch { throw Failure.cannotCheck(status: nil) }
        guard response.statusCode == 200 else { throw Failure.cannotCheck(status: response.statusCode) }
        return (data, response)
    }
}

public struct ZoteroFieldChange: Equatable, Sendable {
    public let field: String
    public let inZotero: String
    public let inArchive: String
}

public struct ZoteroDrift: Equatable, Sendable {
    public let selectURL: URL
    public let sourceName: String
    public let changes: [ZoteroFieldChange]

    public var updatedFields: String {
        changes.map { "\($0.field): \($0.inArchive.isEmpty ? "(clear this field)" : $0.inArchive)" }
            .joined(separator: "\n")
    }
}

public struct ZoteroAddResult: Sendable {
    public fileprivate(set) var alreadyInZotero = 0
    public fileprivate(set) var added = 0
    public fileprivate(set) var drifted = 0
    public fileprivate(set) var unverified = 0
    public fileprivate(set) var differences: [ZoteroDrift] = []
    public fileprivate(set) var failure: ZoteroConnector.Failure?

    public var summary: String {
        var message: String
        switch failure {
        case .cannotCheck, .invalidLibraryResponse, .busy:
            message = "No items added."
        case .notRunning, .refused:
            message = "\(alreadyInZotero) already in Zotero, \(added) confirmed added."
        case nil:
            message = "\(alreadyInZotero) already in Zotero, \(added) added."
        }
        if drifted > 0 { message += " \(drifted) of the existing items \(drifted == 1 ? "has" : "have") changes to review." }
        if unverified > 0 { message += " \(unverified) skipped because the archive source could not be verified." }
        if let failure { message += " " + failure.message }
        return message
    }
}

extension ZoteroConnector.Failure {
    public var message: String {
        switch self {
        case .notRunning:
            "Zotero stopped answering while adding items. Check Zotero before trying again."
        case .refused(let status):
            "Zotero did not confirm the latest batch (HTTP \(status)). Check the selected Zotero library before trying again."
        case .cannotCheck(403):
            "To check for existing items, enable “Allow other applications on this computer to communicate with Zotero” in Zotero’s Advanced settings."
        case .cannotCheck(nil):
            "Could not check for existing items. Open Zotero and try again."
        case .cannotCheck(let status):
            "Could not check for existing items (HTTP \(status ?? 0)). Check Zotero’s Local API settings."
        case .invalidLibraryResponse:
            "Could not verify the Zotero library. It may have changed during the check. Try again."
        case .busy:
            "An export is already checking Zotero. Try again after it finishes."
        }
    }
}

private struct ZoteroLibraryItem: Decodable {
    let key: String
    let data: ZoteroExportFields.Item
}

private struct ZoteroLibraryMatch {
    let selectURL: URL
    let item: ZoteroExportFields.Item
    let revision: String?
}

private struct ZoteroGroup: Decodable { let id: Int }

private actor ZoteroExportGate {
    private var active: Set<URL> = []
    func begin(_ endpoint: URL) -> Bool { active.insert(endpoint).inserted }
    func end(_ endpoint: URL) { active.remove(endpoint) }
}

private final class ZoteroNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
