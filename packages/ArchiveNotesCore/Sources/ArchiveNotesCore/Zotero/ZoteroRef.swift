import Foundation

/// Which Zotero library a reference belongs to (00-overview §D.1).
/// Front-matter: `.user` → `"library"`, `.group(n)` → `"\(n)"`.
public enum ZoteroLibrary: Sendable, Equatable, Hashable {
    case user
    case group(Int)

    public var frontMatterValue: String {
        switch self {
        case .user: return "library"
        case .group(let gid): return String(gid)
        }
    }

    /// Parse from the front-matter string. Accepts `"library"` (case-insensitive) or an integer.
    /// Unrecognized values default to `.user`.
    public static func from(frontMatter value: String) -> ZoteroLibrary {
        if value.caseInsensitiveCompare("library") == .orderedSame { return .user }
        if let gid = Int(value) { return .group(gid) }
        return .user
    }
}

extension ZoteroLibrary: Codable {
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        self = .from(frontMatter: s)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(frontMatterValue)
    }
}

/// Whether a Zotero reference points to an item or an attachment.
public enum ZoteroRefKind: String, Sendable, Codable { case item, attachment }

/// A reference to a Zotero library item or attachment (00-overview §3.4, §D.1).
public struct ZoteroRef: Sendable, Equatable, Identifiable {
    public var selectLink: String
    public var itemKey: String
    public var library: ZoteroLibrary
    public var kind: ZoteroRefKind
    public var parentKey: String?
    public var citation: String?
    public var fetchedAt: Date?
    /// The page a pasted `zotero://open-pdf/…?page=N` link named (W49.notes-zotero-page-links). It goes into
    /// the source block's `page:` field; the front matter does not keep it.
    public var page: Int?

    /// Unknown front-matter keys preserved for round-trip fidelity (§6).
    public var unknown: [UnknownKey]

    public var id: String { selectLink }

    public init(selectLink: String, itemKey: String, library: ZoteroLibrary,
         kind: ZoteroRefKind = .item, parentKey: String? = nil,
         citation: String? = nil, fetchedAt: Date? = nil, page: Int? = nil,
         unknown: [UnknownKey] = []) {
        self.selectLink = selectLink
        self.itemKey = itemKey
        self.library = library
        self.kind = kind
        self.parentKey = parentKey
        self.citation = citation
        self.fetchedAt = fetchedAt
        self.page = page
        self.unknown = unknown
    }
}
