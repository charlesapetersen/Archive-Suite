import Foundation

// MARK: - Value types (Sendable, Codable — cross-actor payloads per §16.9)

/// A virtual folder in the organizational graph (§3, §4).
public struct VFolder: Sendable, Equatable, Identifiable, Codable {
    public var id: UUID
    public var name: String
    public var parentId: UUID?
    public var sortOrder: Int
    public enum Kind: String, Sendable, Codable { case normal, smart }
    public var kind: Kind
    /// Encoded `NotesAdvancedSearch` rules for smart folders (§16.3); nil for normal folders.
    public var queryJSON: String?

    public init(id: UUID, name: String, parentId: UUID? = nil, sortOrder: Int, kind: Kind,
                queryJSON: String? = nil) {
        self.id = id
        self.name = name
        self.parentId = parentId
        self.sortOrder = sortOrder
        self.kind = kind
        self.queryJSON = queryJSON
    }

    /// At the largest stored order, share that order and let the folder list break the tie by name.
    public static func nextSortOrder(after highest: Int?) -> Int {
        min(highest ?? -1, Int.max - 1) + 1
    }
}

/// A membership binding an item to a folder (many-to-many replication).
public struct Membership: Sendable, Equatable, Codable {
    public var itemId: UUID
    public var folderId: UUID
    public var addedAt: Date

    public init(itemId: UUID, folderId: UUID, addedAt: Date) {
        self.itemId = itemId
        self.folderId = folderId
        self.addedAt = addedAt
    }
}

/// A template assigned to a folder; W6 resolves via ancestor walk (§16.4).
public struct TemplateAssignment: Sendable, Equatable, Codable {
    public var folderId: UUID
    public var templateId: UUID

    public init(folderId: UUID, templateId: UUID) {
        self.folderId = folderId
        self.templateId = templateId
    }
}
