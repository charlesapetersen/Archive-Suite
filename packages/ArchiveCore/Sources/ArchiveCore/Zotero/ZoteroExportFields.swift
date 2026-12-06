import CryptoKit
import Foundation

struct ZoteroExportIdentity: Hashable {
    let file: String
    let document: String?

    var markerLines: [String] {
        ["ArchiveSuite-ID: \(file)"] + (document.map { ["ArchiveSuite-Document: \($0)"] } ?? [])
    }

    init(file: String, document: String?) {
        self.file = file
        self.document = document
    }

    init?(extra: String) {
        guard let file = ZoteroExportFields.line("ArchiveSuite-ID", in: extra) else { return nil }
        self.init(file: file.lowercased(),
                  document: ZoteroExportFields.line("ArchiveSuite-Document", in: extra)?.lowercased())
    }
}

extension ZoteroSource {
    var exportIdentity: ZoteroExportIdentity? {
        if let catalogueFileID {
            return ZoteroExportIdentity(file: catalogueFileID.uuidString.lowercased(),
                                       document: catalogueDocumentID?.uuidString.lowercased())
        }
        return pathExportIdentity
    }

    var legacyExportAlias: ZoteroExportIdentity? { keepsLegacyExportAddress ? pathExportIdentity : nil }

    private var pathExportIdentity: ZoteroExportIdentity? {
        guard let link, let url = URL(string: link),
              case .readerReveal(let root, let path, _, _) = DurableLink(url: url), !path.isEmpty else { return nil }
        // Unadopted files have no embedded ID. The root UUID and relative path survive moving the archive
        // as a whole. Page and JPEG hints describe how to open the same PDF and are excluded.
        let address = DurableLink.readerReveal(rootGUID: root, relativePath: path, page: nil).url.absoluteString
        return ZoteroExportIdentity(file: "path-" + ZoteroExportFields.digest(Data(address.utf8)), document: nil)
    }
}

/// The fields checked for drift. Use the same field names in both the Connector payload and the Local API response.
/// Zotero calls the combined Box/Folder value Archive Location; Presentation stores it in Extra.
struct ZoteroExportFields {
    struct Creator: Decodable {
        let creatorType: String
        let name: String?
        let firstName: String?
        let lastName: String?

        var display: String { name ?? [firstName, lastName].compactMap { $0 }.joined(separator: " ") }
    }

    struct Item: Decodable {
        let title: String?
        let date: String?
        let archiveLocation: String?
        let extra: String?
        let creators: [Creator]?
    }

    private let values: [(field: String, value: String)]

    init(_ item: Item) {
        let extra = item.extra ?? ""
        var dateNotes = ["Month", "Day"].compactMap { label in Self.line(label, in: extra).map { "\(label): \($0)" } }
        if extra.split(whereSeparator: \.isNewline).contains("Date uncertain") { dateNotes.append("Date uncertain") }
        let authors = (item.creators ?? []).filter { ["author", "artist", "presenter"].contains($0.creatorType) }
            .map(\.display).joined(separator: "; ")
        values = [
            ("Title", item.title ?? ""),
            ("Date", item.date ?? ""),
            ("Archive Location (Box / Folder)", item.archiveLocation ?? Self.line("archive_location", in: extra) ?? ""),
            ("Author / Creator", authors),
            ("Sender (Extra)", Self.line("Sender", in: extra) ?? ""),
            ("Date details (Extra)", dateNotes.joined(separator: "\n")),
        ].map { ($0.0, $0.1.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping) }
    }

    init(_ payload: [String: Any]) {
        let creators = (payload["creators"] as? [[String: Any]] ?? []).map {
            Creator(creatorType: $0["creatorType"] as? String ?? "", name: $0["name"] as? String,
                    firstName: $0["firstName"] as? String, lastName: $0["lastName"] as? String)
        }
        self.init(Item(title: payload["title"] as? String, date: payload["date"] as? String,
                       archiveLocation: payload["archiveLocation"] as? String, extra: payload["extra"] as? String,
                       creators: creators))
    }

    var revision: String {
        // Length prefixes avoid ambiguity when a field contains a newline or separator.
        Self.digest(Data(values.map { "\($0.value.utf8.count):\($0.value)" }.joined().utf8))
    }

    func changes(from saved: Self) -> [ZoteroFieldChange] {
        zip(values, saved.values).compactMap { current, old in
            guard current.value != old.value else { return nil }
            return ZoteroFieldChange(field: current.field, inZotero: old.value, inArchive: current.value)
        }
    }

    static func line(_ label: String, in extra: String) -> String? {
        let prefix = label.lowercased() + ":"
        return extra.split(whereSeparator: \.isNewline).lazy.compactMap { line -> String? in
            guard line.lowercased().hasPrefix(prefix) else { return nil }
            let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }.first
    }

    static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
