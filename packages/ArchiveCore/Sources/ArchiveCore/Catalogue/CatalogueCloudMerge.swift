import CryptoKit
import Foundation

/// A conflict copy is evidence of another branch. A filename or revision UUID alone cannot establish ancestry.
public enum CatalogueCloudSync {
    public struct Copy: Hashable, Sendable {
        public let canonicalPath: String
        public let copyPath: String

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.canonicalPath.utf8.elementsEqual(rhs.canonicalPath.utf8)
                && lhs.copyPath.utf8.elementsEqual(rhs.copyPath.utf8)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(Data(canonicalPath.utf8))
            hasher.combine(Data(copyPath.utf8))
        }
    }

    public struct Scan: Sendable {
        public let copies: [Copy]
        public let skippedFolders: [String]
    }

    public enum Choice: String, CaseIterable, Sendable {
        case current, incoming
    }

    public struct FieldConflict: Identifiable, Sendable {
        public let id: [String]
        public let current: String
        public let incoming: String
        public let context: String?
    }

    public struct Review: Sendable {
        public let copy: Copy
        public let fields: [FieldConflict]
        let currentDigest: String
        let incomingDigest: String
        let baseDigest: String
        let scope: ReviewScope
    }

    struct ReviewScope: Equatable, Sendable {
        let root: CatalogueReadDirectory.Identity
        let parent: CatalogueReadDirectory.Identity
        let current: CatalogueReadDirectory.FileVersion
        let incoming: CatalogueReadDirectory.FileVersion
        let pdf: CatalogueReadDirectory.FileVersion?
    }

    public enum Outcome: Sendable {
        case alreadyIncluded
        case merged
        case needsChoices(Review)
    }

    public enum Refusal: LocalizedError {
        case unreadable
        case unrelated
        case changed
        case incompatible
        case unchosenFields

        public var errorDescription: String? {
            switch self {
            case .unreadable: "The catalogue file or its sync copy is missing, offline, or unreadable."
            case .unrelated: "The two copies have no verifiable shared history."
            case .changed: "A copy changed during review. Check the folder again."
            case .incompatible: "The copies differ in identity, PDF content, or catalogue structure."
            case .unchosenFields: "Choose a version for each field."
            }
        }
    }
}

/// The filename rules are deliberately independent of provider detection: a Syncthing folder can be anywhere,
/// and a folder can contain conflict copies left by a provider it no longer uses.
extension CatalogueCloudSync {
    static func canonicalName(for name: String, inSuiteFolder: Bool, siblings: Set<Data>) -> String? {
        func eligible(_ candidate: String) -> Bool {
            if inSuiteFolder { return candidate == ContainerFile.fileName }
            let suffix = CatalogueRecord.companionSuffix
            return candidate.hasSuffix(suffix) && candidate.dropLast(suffix.count).lowercased().hasSuffix(".pdf")
        }
        if !inSuiteFolder, eligible(name) {
            let companionPDF = name.dropLast(CatalogueRecord.companionSuffix.count)
            if siblings.contains(Data(companionPDF.utf8)) { return nil }
        }
        if let range = name.range(of: #"\s+\((?:[^)]*\bconflicted copy\b[^)]*|conflict(?:\s+\d+)?)\)"#,
                                  options: [.regularExpression, .caseInsensitive]) {
            let candidate = name.replacingCharacters(in: range, with: "")
            if eligible(candidate) { return candidate }
        }
        if let range = name.range(of: #"\.sync-conflict-[^.]+(?=\.|$)"#, options: [.regularExpression, .caseInsensitive]) {
            let candidate = name.replacingCharacters(in: range, with: "")
            if eligible(candidate) { return candidate }
        }
        for suffix in [CatalogueRecord.companionSuffix, ".json"] where name.hasSuffix(suffix) {
            let stem = String(name.dropLast(suffix.count))
            guard let range = stem.range(of: #"\s+(?:[2-9]|[1-9][0-9]|\([1-9][0-9]?\))$"#,
                                        options: .regularExpression) else { continue }
            let candidate = String(stem[..<range.lowerBound]) + suffix
            if eligible(candidate), inSuiteFolder || suffix == CatalogueRecord.companionSuffix
                || siblings.contains(Data(candidate.utf8)) { return candidate }
        }
        return nil
    }
}

struct CloudCatalogueRevision {
    let data: Data
    let id: UUID
    let parents: [UUID]
    let digest: String

    private struct Header: Decodable {
        let revision: UUID?
        let parents: [UUID]?
    }

    init(_ data: Data, container: Bool) throws {
        let header = try JSONDecoder().decode(Header.self, from: data)
        digest = Self.digest(data)
        if let revision = header.revision {
            id = revision
            guard let parentIDs = header.parents else { throw CatalogueCloudSync.Refusal.incompatible }
            parents = parentIDs
        } else {
            // A pre-versioned container can be the exact before-image on two devices. Bind its synthetic
            // revision to its bytes, and require the full digest in every ancestry edge as for other records.
            guard container, header.parents == nil else { throw CatalogueCloudSync.Refusal.incompatible }
            let hex = Array(digest.prefix(32))
            let uuid = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(hex[$0]) }.joined(separator: "-")
            guard let legacyID = UUID(uuidString: uuid) else { throw CatalogueCloudSync.Refusal.incompatible }
            id = legacyID
            parents = []
        }
        guard !parents.contains(id), Set(parents).count == parents.count else {
            throw CatalogueCloudSync.Refusal.incompatible
        }
        self.data = data
    }

    static func identified(_ data: Data, parents: [UUID], container: Bool = false) throws -> Data {
        var root = try CatalogueJSON.Object(data)
        root["revision"] = try JSONEncoder().encode(UUID())
        root["parents"] = try JSONEncoder().encode(parents)
        if container {
            root["schemaVersion"] = try JSONEncoder().encode(ContainerFile.schemaVersion)
            root["updatedAt"] = try ContainerFileStore.encoder.encode(Date())
        }
        return try root.encoded()
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct CloudCatalogueEdge {
    static let prefix = ".archivesuite-cloud-"
    let name: String
    let before: String
    let after: String

    init(before: CloudCatalogueRevision, after: CloudCatalogueRevision) {
        self.before = before.digest
        self.after = after.digest
        name = Self.prefix + self.before + "-" + self.after + ".json"
    }

    init?(name: String) {
        // Ordinary catalogue edits already retain an exact before-image under their occurrence-specific name.
        let prefix: String
        if name.hasPrefix(Self.prefix) {
            prefix = Self.prefix
        } else if name.hasPrefix(".archivesuite-edit-"), name.count > ".archivesuite-edit-".count + 65 {
            prefix = String(name.prefix(".archivesuite-edit-".count + 65))
        } else {
            return nil
        }
        guard let artifact = CatalogueEditArtifact(name: name, prefix: prefix) else { return nil }
        self.name = name
        before = artifact.before
        after = artifact.after
    }
}

struct CloudCatalogueHistory {
    private var parentCounts: [String: Int] = [:]
    private var beforeImages: [String: String] = [:]
    private var tips: [CloudCatalogueRevision]
    private var links: [String: Set<String>] = [:]

    init(tips: [CloudCatalogueRevision], edges: [CloudCatalogueEdge],
         read: (String) throws -> CloudCatalogueRevision) throws {
        self.tips = tips
        let byAfter = Dictionary(grouping: edges, by: \.after)
        var seen: [UUID: String] = [:]
        typealias Pending = (id: UUID, parents: [UUID], digest: String, source: String?)
        var pending: [Pending] = tips.map { ($0.id, $0.parents, $0.digest, nil) }
        while let head = pending.popLast() {
            guard parentCounts[head.digest] == nil else { continue }
            try Task.checkCancellation()
            guard parentCounts.count < 4_096, seen[head.id].map({ $0 == head.digest }) ?? true else {
                throw CatalogueCloudSync.Refusal.unrelated
            }
            seen[head.id] = head.digest
            parentCounts[head.digest] = head.parents.count
            beforeImages[head.digest] = head.source
            for edge in byAfter[head.digest, default: []] {
                guard let prior = try? autoreleasepool(invoking: { try read(edge.name) }),
                      prior.digest == edge.before, head.parents.contains(prior.id) else { continue }
                links[head.digest, default: []].insert(prior.digest)
                pending.append((prior.id, prior.parents, prior.digest, edge.name))
            }
        }
    }

    func ancestors(of tip: String) -> Set<String> {
        var seen: Set<String> = []
        var pending = [tip]
        while let digest = pending.popLast() {
            guard seen.insert(digest).inserted else { continue }
            pending.append(contentsOf: links[digest, default: []].subtracting(seen))
        }
        return seen
    }

    func commonAncestor(_ a: String, _ b: String, read: (String) throws -> CloudCatalogueRevision)
        throws -> CloudCatalogueRevision {
        let common = ancestors(of: a).intersection(ancestors(of: b))
        // A criss-cross merge can have multiple incomparable bases. Leave both copies for review.
        let older = Set(common.flatMap { links[$0, default: []] })
        let nearest = common.subtracting(older)
        guard nearest.count == 1, let digest = nearest.first else {
            throw CatalogueCloudSync.Refusal.unrelated
        }
        // A missing edge above the chosen base could hide a closer common ancestor.
        var checked: Set<String> = [digest]
        var pending = [a, b]
        while let head = pending.popLast() {
            guard checked.insert(head).inserted else { continue }
            let parents = links[head, default: []]
            guard parents.count == parentCounts[head] else {
                throw CatalogueCloudSync.Refusal.unrelated
            }
            pending.append(contentsOf: parents)
        }
        if let tip = tips.first(where: { $0.digest == digest }) { return tip }
        guard let name = beforeImages[digest] else { throw CatalogueCloudSync.Refusal.unrelated }
        let base = try read(name)
        guard base.digest == digest else { throw CatalogueCloudSync.Refusal.changed }
        return base
    }
}

struct CloudCatalogueFieldMerge {
    typealias FieldPath = [String]
    let choices: [FieldPath: CatalogueCloudSync.Choice]
    private(set) var conflicts: [CatalogueCloudSync.FieldConflict] = []
    private var context: String?

    init(choices: [FieldPath: CatalogueCloudSync.Choice]) { self.choices = choices }

    private enum Node {
        case companion, container, companionFields, containerFields, envelope
        case documents, document, pages, page
        case directory, runs, run, atom
    }

    mutating func merge(base: Data, current: Data, incoming: Data, container: Bool) throws -> Data {
        let b = try CatalogueJSON.Object(base), c = try CatalogueJSON.Object(current)
        let i = try CatalogueJSON.Object(incoming)
        let fixed = container ? [] :
            ["schema", "fileID", "contentRevision", "sourcePDFSHA256", "preservationManifestSHA256"]
        for key in fixed where !Self.same(b[key], c[key]) || !Self.same(b[key], i[key]) {
            throw CatalogueCloudSync.Refusal.incompatible
        }
        return try object(b, c, i, node: container ? .container : .companion, path: [])
    }

    private mutating func object(_ b: CatalogueJSON.Object, _ c: CatalogueJSON.Object,
                                 _ i: CatalogueJSON.Object, node: Node, path: FieldPath) throws -> Data {
        var result = c
        for key in Set(b.keys).union(c.keys).union(i.keys).sorted() {
            let child: Node
            switch (node, key) {
            case (.companion, "revision"), (.companion, "parents"),
                 (.container, "schemaVersion"), (.container, "revision"), (.container, "parents"),
                 (.container, "updatedAt"): continue
            case (.companion, "fileFields"), (.document, "fields"): child = .companionFields
            case (.companion, "pages"): child = .pages
            case (.companion, "documents"): child = .documents
            case (.container, "directory"): child = .directory
            case (.container, "runs"): child = .runs
            case (.directory, "fields"), (.run, "fields"): child = .containerFields
            case (.companionFields, _), (.containerFields, _): child = .envelope
            case (.page, "viewRotation"): child = .atom
            case (.page, _), (.document, _):
                guard Self.same(b[key], c[key]), Self.same(b[key], i[key]) else {
                    throw CatalogueCloudSync.Refusal.incompatible
                }
                continue
            default: child = .atom
            }
            result[key] = try value(b[key], c[key], i[key], node: child, path: path + [key])
        }
        return try result.encoded()
    }

    private mutating func value(_ b: Data?, _ c: Data?, _ i: Data?, node: Node, path: FieldPath) throws -> Data? {
        switch node {
        case .documents, .pages, .runs:
            return try array(b, c, i, node: node, path: path)
        case .companionFields, .containerFields, .directory, .run:
            let empty = Data("{}".utf8)
            let null = Data("null".utf8)
            if let c, let i, c != null, i != null {
                let prior = b.flatMap { $0 == null ? nil : $0 } ?? empty
                return try object(.init(prior), .init(c), .init(i), node: node, path: path)
            }
        default: break
        }
        if Self.same(c, i) || Self.same(i, b) { return c }
        if Self.same(c, b) { return i }
        if node == .envelope, let c, let i, Self.equivalentEnvelope(c, i) { return c }
        if let choice = choices[path] { return choice == .current ? c : i }
        let current = Self.summary(c), incoming = Self.summary(i)
        let sameSummary = current == incoming
        conflicts.append(.init(id: path, current: sameSummary ? Self.rawText(c) : current,
                               incoming: sameSummary ? Self.rawText(i) : incoming, context: context))
        return c
    }

    private mutating func array(_ b: Data?, _ c: Data?, _ i: Data?, node: Node, path: FieldPath) throws -> Data {
        let child: Node = node == .documents ? .document : node == .pages ? .page : .run
        let (base, baseOrder) = try Self.keyed(b, node: child)
        let (current, currentOrder) = try Self.keyed(c, node: child)
        let (incoming, incomingOrder) = try Self.keyed(i, node: child)
        if child != .run {
            guard baseOrder == currentOrder, baseOrder == incomingOrder else {
                throw CatalogueCloudSync.Refusal.incompatible
            }
        }
        let keys = currentOrder + incomingOrder.filter { current[$0] == nil }
            + baseOrder.filter { current[$0] == nil && incoming[$0] == nil }
        let entries = try keys.enumerated().compactMap { index, key -> Data? in
            defer { context = nil }
            if child == .run {
                context = key.split(separator: "\u{0}", maxSplits: 1).last.map(String.init)
                return try value(base[key], current[key], incoming[key], node: child, path: path + [key])
            }
            guard let prior = base[key], let live = current[key], let other = incoming[key] else {
                throw CatalogueCloudSync.Refusal.incompatible
            }
            let currentEntry = try CatalogueJSON.Object(live)
            if child == .page {
                let physical = currentEntry["physicalIndex"].flatMap { try? JSONDecoder().decode(Int.self, from: $0) }
                context = "Page \((physical ?? index) + 1)"
            } else {
                context = "Document \(index + 1)"
            }
            return try object(.init(prior), currentEntry, .init(other), node: child, path: path + [key])
        }
        return CatalogueJSON.array(entries)
    }

    private static func keyed(_ array: Data?, node: Node) throws -> ([String: Data], [String]) {
        var values: [String: Data] = [:]
        var order: [String] = []
        for entry in try array.map(CatalogueJSON.entries) ?? [] {
            let item = try CatalogueJSON.Object(entry)
            let decoder = JSONDecoder()
            let key: String
            if node == .run, let start = item["start"], let level = item["level"] {
                let name = try decoder.decode(String.self, from: start)
                let depth = try decoder.decode(String.self, from: level)
                key = depth + "\u{0}" + name
            } else if let id = item["id"] {
                key = try decoder.decode(UUID.self, from: id).uuidString
            } else {
                throw CatalogueCloudSync.Refusal.incompatible
            }
            guard values.updateValue(entry, forKey: key) == nil else { throw CatalogueCloudSync.Refusal.incompatible }
            order.append(key)
        }
        return (values, order)
    }

    /// Compare objects and arrays without normalizing numeric literals or changing unknown values.
    static func same(_ a: Data?, _ b: Data?) -> Bool {
        if a == b { return true }
        guard let a, let b, a.first == b.first else { return false }
        if a.first == 123, let left = try? CatalogueJSON.Object(a), let right = try? CatalogueJSON.Object(b) {
            return Set(left.keys) == Set(right.keys) && left.keys.allSatisfy { same(left[$0], right[$0]) }
        }
        if a.first == 91, let left = try? CatalogueJSON.entries(in: a), let right = try? CatalogueJSON.entries(in: b) {
            return left.count == right.count && zip(left, right).allSatisfy { same($0, $1) }
        }
        if a.first == 34 {
            let decoder = JSONDecoder()
            guard let value = try? decoder.decode(String.self, from: a),
                  let other = try? decoder.decode(String.self, from: b) else { return false }
            return value.utf8.elementsEqual(other.utf8)
        }
        return false
    }

    private static func equivalentEnvelope(_ a: Data, _ b: Data) -> Bool {
        guard var left = try? CatalogueJSON.Object(a), var right = try? CatalogueJSON.Object(b),
              let lr = left["fieldRevision"], let rr = right["fieldRevision"] else { return false }
        let decoder = JSONDecoder()
        guard let l = try? decoder.decode(UUID.self, from: lr),
              let r = try? decoder.decode(UUID.self, from: rr) else { return false }
        func checked(_ value: Data?, revision: UUID) -> Bool? {
            guard let value, value != Data("null".utf8) else { return false }
            return (try? decoder.decode(UUID.self, from: value)) == revision ? true : nil
        }
        guard let lc = checked(left["checkedRevision"], revision: l),
              let rc = checked(right["checkedRevision"], revision: r), lc == rc else { return false }
        for key in ["fieldRevision", "checkedRevision"] { left[key] = nil; right[key] = nil }
        return left.keys.allSatisfy { same(left[$0], right[$0]) } && Set(left.keys) == Set(right.keys)
    }

    private static func summary(_ data: Data?) -> String {
        guard let data else { return "No value" }
        if let object = try? CatalogueJSON.Object(data) {
            if object["state"] == Data(#""cleared""#.utf8) { return "Cleared" }
            if let value = object["value"] {
                var text = summary(value)
                if let revision = object["fieldRevision"], revision == object["checkedRevision"] { text += " · Checked" }
                if let origin = object["origin"] ?? object["source"] { text += " · " + summary(origin) }
                return text
            }
        }
        if let text = try? JSONDecoder().decode(String.self, from: data) { return text }
        if data == Data("null".utf8) { return "No value" }
        return rawText(data)
    }

    private static func rawText(_ data: Data?) -> String {
        data.map { String(decoding: $0, as: UTF8.self) } ?? "No value"
    }
}
