import CryptoKit
import Foundation

public enum ReadRequest: Sendable {
    case archiveSearch(scope: UUID, query: String, tag: String?, date: String?, container: String?, page: ListPage,
                       chronology: Chronology = .init(), kind: String? = nil)
    case archiveGet(scope: UUID, ref: String, pageIndex: Int?, cursor: String?)
    case archiveFindInDoc(scope: UUID, ref: String, query: String, page: ListPage)
    case renderPage(scope: UUID, ref: String, pageIndex: Int, maxPixels: Int)
    case archiveStats(scope: UUID, breakdown: Breakdown, page: ListPage)
    case notesSearch(scope: UUID, query: String, kind: NoteKind?, folder: String?, page: ListPage,
                     chronology: Chronology = .init(), tag: String? = nil)
    case notesGet(scope: UUID, ref: String, cursor: String?)
    case notesFolders(scope: UUID, page: ListPage)
    case notesStats(scope: UUID, breakdown: NotesBreakdown, page: ListPage)
    case resolveLink(scope: UUID, url: String)

    public struct ListPage: Sendable {
        public let limit: Int
        public let cursor: String?

        public init(limit: Int = 10, cursor: String? = nil) {
            self.limit = limit
            self.cursor = cursor
        }
    }

    public enum Breakdown: String, Sendable { case tags, dates, containers }
    public enum NotesBreakdown: String, Sendable { case tags, dates, kinds, folders }
    public enum NoteKind: String, Sendable { case note, extract }
    public enum Sort: String, Sendable { case relevance, dateAsc = "date_asc", dateDesc = "date_desc" }

    public struct Chronology: Sendable {
        let dateFrom: String?
        let dateTo: String?
        let person: String?
        let sort: Sort

        public init(dateFrom: String? = nil, dateTo: String? = nil, person: String? = nil,
                    sort: Sort = .relevance) {
            self.dateFrom = dateFrom
            self.dateTo = dateTo
            self.person = person
            self.sort = sort
        }
    }
}

public enum ReadFormat: String, Sendable { case json, text, png }

struct PageEncoder {
    let format: ReadFormat
    let key: SymmetricKey
    let binding: String
    let fits: @Sendable (Data) throws -> Bool

    init(format: ReadFormat, key: SymmetricKey, binding: String,
         fits: @escaping @Sendable (Data) throws -> Bool = Wire.fitsText) {
        self.format = format
        self.key = key
        self.binding = binding
        self.fits = fits
    }

    func list(_ rows: [[String: Any]], page: ReadRequest.ListPage, metadata: [String: Any] = [:]) throws -> Data {
        try list(rows, page: page, metadata: metadata) { $0 }
    }

    func list<Row>(_ rows: [Row], page: ReadRequest.ListPage, metadata: [String: Any] = [:],
                   project: (Row) throws -> [String: Any]) throws -> Data {
        guard (1...25).contains(page.limit) else { throw ReadFailure.invalidRequest }
        let start = try offset(page.cursor, maximum: rows.count)
        var end = min(rows.count, start + page.limit)
        var projected = try rows[start..<end].map(project)
        while end >= start {
            var envelope = metadata
            envelope["rows"] = projected
            if end < rows.count { envelope["nextCursor"] = try cursor(end) }
            let bytes = try encode(envelope)
            if try fits(bytes) && (end > start || start == rows.count) { return bytes }
            if end > start { projected.removeLast() }
            end -= 1
        }
        throw ReadFailure.tooLarge
    }

    func chunk(_ text: String, field: String, cursor incoming: String?,
               metadata: [String: Any]) throws -> Data {
        let bytes = text.utf8
        let start = try offset(incoming, maximum: bytes.count)
        let lower = bytes.index(bytes.startIndex, offsetBy: start)
        guard lower == bytes.endIndex || bytes[lower] & 0xC0 != 0x80 else { throw ReadFailure.staleCursor }
        var low = 0
        var high = min(Wire.textLimit, bytes.count - start)
        var best: (length: Int, result: Data)?
        while low <= high {
            let candidate = (low + high) / 2
            var upper = bytes.index(lower, offsetBy: candidate)
            while upper > lower && upper < bytes.endIndex && bytes[upper] & 0xC0 == 0x80 {
                bytes.formIndex(before: &upper)
            }
            let length = bytes.distance(from: lower, to: upper)
            var envelope = metadata
            envelope[field] = String(decoding: bytes[lower..<upper], as: UTF8.self)
            if upper < bytes.endIndex { envelope["nextCursor"] = try cursor(start + length) }
            let result = try encode(envelope)
            if try fits(result) {
                best = (length, result)
                low = candidate + 1
            } else {
                high = candidate - 1
            }
        }
        guard let best, best.length > 0 || start == bytes.count else { throw ReadFailure.tooLarge }
        return best.result
    }

    func single(_ fields: [String: Any]) throws -> Data {
        let data = try encode(fields)
        guard try fits(data) else { throw ReadFailure.tooLarge }
        return data
    }

    private func encode(_ envelope: [String: Any]) throws -> Data {
        switch format {
        case .json: return try Wire.json(envelope)
        case .png: throw ReadFailure.invalidRequest
        case .text:
            var metadata = envelope
            let rows = metadata.removeValue(forKey: "rows") as? [[String: Any]]
            var lines: [String] = []
            if !metadata.isEmpty {
                let data = try Wire.json(metadata)
                let fields = String(decoding: data, as: UTF8.self)
                lines.append(String(fields.dropFirst().dropLast()))
            }
            for row in rows ?? [] {
                let data = try Wire.json(row)
                let fields = String(decoding: data, as: UTF8.self)
                lines.append(String(fields.dropFirst().dropLast()))
            }
            return Data(lines.joined(separator: "\n").utf8)
        }
    }

    private func cursor(_ offset: Int) throws -> String {
        let expires = Int(Date().timeIntervalSince1970 / 3_600) + 2
        return try cursor(offset, expires: expires)
    }

    private func offset(_ incoming: String?, maximum: Int) throws -> Int {
        guard let incoming else { return 0 }
        let parts = incoming.split(separator: ".", omittingEmptySubsequences: false)
        let hour = Int(Date().timeIntervalSince1970 / 3_600)
        guard incoming.utf8.count <= 128, parts.count == 3,
              let start = Int(parts[0]), (0..<maximum).contains(start),
              let expires = Int(parts[1]), expires > hour, expires <= hour + 2,
              Self.matches(incoming, try cursor(start, expires: expires)) else {
            throw ReadFailure.staleCursor
        }
        return start
    }

    private func cursor(_ offset: Int, expires: Int) throws -> String {
        let payload = "\(offset).\(expires)"
        return "\(payload).\(try Wire.token("cursor", [binding, payload], key: key))"
    }

    private static func matches(_ left: String, _ right: String) -> Bool {
        guard left.utf8.count == right.utf8.count else { return false }
        return zip(left.utf8, right.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
