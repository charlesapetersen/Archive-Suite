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

    /// Lift one folder from each parent cycle to the root. Choose by ID so the same graph is
    /// recovered the same way from JSON or SQLite regardless of row order.
    public static func breakingParentCycles(in folders: [VFolder]) -> [VFolder] {
        let parents = Dictionary(folders.map { ($0.id, $0.parentId) }, uniquingKeysWith: { _, last in last })
        var finished = Set<UUID>()
        var recoveredRoots = Set<UUID>()
        for folder in folders where !finished.contains(folder.id) {
            var path: [UUID] = []
            var offsets: [UUID: Int] = [:]
            var next: UUID? = folder.id
            while let id = next, !finished.contains(id) {
                if let first = offsets[id] {
                    if let root = path[first...].min(by: { $0.uuidString < $1.uuidString }) {
                        recoveredRoots.insert(root)
                    }
                    break
                }
                offsets[id] = path.count
                path.append(id)
                next = parents[id] ?? nil
            }
            finished.formUnion(path)
        }
        guard !recoveredRoots.isEmpty else { return folders }
        return folders.map { folder in
            guard recoveredRoots.contains(folder.id) else { return folder }
            var root = folder
            root.parentId = nil
            return root
        }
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
