import Foundation

public struct MigrationSpec: Codable, Sendable {
    enum TableFormat: String, Codable, Sendable { case csv, tsv, json, jsonld, xlsx }
    public enum Match: String, Codable, Sendable { case path, filename, stem, accession }
    enum PairingTier: String, Codable, Sendable, Hashable { case mirrored, stem }
    public enum ImageMode: String, Codable, Sendable { case wrap = "wrap-image-pdf", stage = "stage-for-processor" }
    public enum Parser: String, Codable, Sendable {
        case literal, regex = "regex-named-groups", iso = "iso-or-decade", year = "year-only", month = "month-year"
        case split = "split-list", map = "value-map", tags = "document-tags-grammar"
        case colour = "finder-colour-map", xmp = "xmp-dc-field"
    }

    struct SourceProfile: Codable, Sendable {
        struct Sidecar: Codable, Sendable {
            let id: String
            let format: TableFormat
            let path: String
            let encoding: String?
        }
        let roots: [String]
        let sidecars: [Sidecar]?
    }

    struct Pairing: Codable, Sendable {
        struct Join: Codable, Sendable {
            let sidecar: String
            let column: String
            let matchBy: Match
            let onMultiple: String?
            let sourceRegex: String?
        }
        struct Original: Codable, Sendable {
            let tier: PairingTier
            let originalsRoot: String
        }
        struct ImageGrouping: Codable, Sendable {
            let mode: String
            let sortBy: String
            let importMode: ImageMode
        }
        let sidecarJoins: [Join]?
        let originals: [Original]?
        let imageGrouping: ImageGrouping?
    }

    struct Containers: Codable, Sendable {
        struct Rule: Codable, Sendable {
            let id: String
            let depth: Int
            let field: String
            let regex: String?
            let rationale: String?
            let confidence: String?
            let questions: [String]?
        }
        let folderRules: [Rule]
    }

    struct FieldRule: Codable, Sendable {
        let id: String
        let from: String
        let to: String
        let parser: Parser?
        let split: String?
        let exclude: [String]?
        let map: [String: String]?
        let regex: String?
        let rationale: String?
        let confidence: String?
        let questions: [String]?

        var operation: Parser { parser ?? (map != nil ? .map : (split != nil ? .split : .literal)) }
    }

    struct FolderLayout: Codable, Sendable {
        let mode: String
        let template: String?
    }

    struct UnmappedPolicy: Codable, Sendable {
        let sidecarColumns: String?
        let finderTags: String?
    }

    let schemaVersion: Int
    let sourceProfile: SourceProfile
    let pairing: Pairing?
    let containers: Containers?
    let fieldRules: [FieldRule]
    let folderLayout: FolderLayout?
    let unmappedPolicy: UnmappedPolicy?

    static let listFields: Set<String> = ["byline", "senders", "recipients", "sendingPlaces", "recipientPlaces", "subjects"]
    static let dateFields: Set<String> = ["documentDate", "publicationDate", "sentWith"]
    static let flagFields: Set<String> = ["flagged", "ocrPoor", "ocrFailed"]
    static let textFields: Set<String> = ["title", "publication", "documentKind", "itemType", "readState", "colour"]
    static let fileFields: Set<String> = flagFields.union(["readState", "colour", "quality"])

    public static func decode(_ data: Data) throws -> MigrationSpec {
        try CatalogueJSON.check(data, maximumBytes: 4 * 1024 * 1024)
        try validateKeys(JSONSerialization.jsonObject(with: data), shape: .spec, path: "mapping")
        let spec = try JSONDecoder().decode(Self.self, from: data)
        try spec.validate()
        return spec
    }

    private var sidecars: [SourceProfile.Sidecar] { sourceProfile.sidecars ?? [] }
    var joins: [Pairing.Join] { pairing?.sidecarJoins ?? [] }
    var folderRules: [Containers.Rule] { containers?.folderRules ?? [] }

    private func validate() throws {
        guard schemaVersion == 1, sourceProfile.roots == ["primary"] || sourceProfile.roots == ["primary", "originals"] else {
            throw MigrationError.invalid("Expected schemaVersion 1 and roots [primary] or [primary, originals].")
        }
        try Self.requireUnique(sidecars.map(\.id), label: "sidecar ID")
        try Self.requireUnique(sidecars.map(\.path), label: "sidecar path")
        try Self.requireUnique(joins.map(\.sidecar), label: "sidecar join")
        try Self.requireUnique(fieldRules.map(\.id) + folderRules.map(\.id), label: "rule ID")
        for sidecar in sidecars {
            guard Self.id(sidecar.id), MigrationFiles.relativePath(sidecar.path),
                  (sidecar.path as NSString).pathExtension.lowercased() == sidecar.format.rawValue,
                  sidecar.encoding == nil || sidecar.encoding == "utf-8" else {
                throw MigrationError.invalid("Invalid sidecar declaration: \(sidecar.id)")
            }
        }
        let sidecarIDs = Set(sidecars.map(\.id))
        for join in joins {
            guard sidecarIDs.contains(join.sidecar), !join.column.isEmpty,
                  join.onMultiple == nil || join.onMultiple == "review",
                  (join.sourceRegex != nil) == (join.matchBy == .accession) else {
                throw MigrationError.invalid("Invalid join for \(join.sidecar).")
            }
            if let regex = join.sourceRegex { _ = try MigrationPattern(regex) }
        }
        let originals = pairing?.originals ?? []
        guard Set(originals.map(\.tier)).count == originals.count,
              originals.allSatisfy({ $0.originalsRoot == "originals" && sourceProfile.roots.contains("originals") }) else {
            throw MigrationError.invalid("Original image rules require the declared originals root and unique matching tiers.")
        }
        if let grouping = pairing?.imageGrouping,
           grouping.mode != "folder-as-document" || grouping.sortBy != "natural-filename" {
            throw MigrationError.invalid("Use folder-as-document and natural-filename for image grouping.")
        }
        for rule in folderRules {
            guard Self.id(rule.id), (1...64).contains(rule.depth), Self.containerField(rule.field) != nil,
                  Self.confidence(rule.confidence) else { throw MigrationError.invalid("Invalid container rule: \(rule.id)") }
            if let regex = rule.regex { _ = try MigrationPattern(regex) }
        }
        for rule in fieldRules {
            let validSource = switch rule.from {
            case "finder-tags", "finder-colour", "filename", "stem", "relative-path": true
            default:
                Self.folderDepth(rule.from) != nil || Self.metadataSelector(rule.from) != nil ||
                    (Self.sidecarSelector(rule.from).map { selected in joins.contains { $0.sidecar == selected.0 } } ?? false)
            }
            let validDestination = Self.textFields.contains(rule.to) || Self.listFields.contains(rule.to) ||
                Self.dateFields.contains(rule.to) || Self.flagFields.contains(rule.to) || rule.to == "quality"
            guard Self.id(rule.id), validSource, validDestination, Self.confidence(rule.confidence),
                  (rule.regex != nil) == (rule.operation == .regex),
                  (rule.split?.isEmpty == false) == (rule.operation == .split),
                  rule.split?.isEmpty != true,
                  (rule.map?.isEmpty == false) == [.map, .colour].contains(rule.operation),
                  rule.map?.isEmpty != true else { throw MigrationError.invalid("Invalid field rule: \(rule.id)") }
            if let regex = rule.regex { _ = try MigrationPattern(regex) }
            let grammarFields = ["documentDate", "sentWith", "itemType", "quality", "readState", "subjects", "ocrPoor"]
            if rule.operation == .tags && (rule.from != "finder-tags" || !grammarFields.contains(rule.to)) ||
                rule.operation == .colour && rule.from != "finder-colour" ||
                rule.operation == .xmp && Self.metadataSelector(rule.from)?.1.hasPrefix("xmp.") != true {
                throw MigrationError.invalid("Parser and input do not match in rule \(rule.id).")
            }
            if [.iso, .year, .month].contains(rule.operation) && !Self.dateFields.contains(rule.to) {
                throw MigrationError.invalid("Date parser requires a catalogue date field in rule \(rule.id).")
            }
        }
        if let layout = folderLayout {
            switch (layout.mode, layout.template) {
            case ("preserve-relative-paths", nil): break
            case ("template", .some(let template)):
                guard MigrationFiles.relativePath(template), template.utf8.count <= 768 else {
                    throw MigrationError.invalid("Invalid target path template.")
                }
                for component in template.split(separator: "/") {
                    _ = try Self.templateComponent(String(component))
                }
            default: throw MigrationError.invalid("Expected preserve-relative-paths or a relative path template.")
            }
        }
        if let policy = unmappedPolicy,
           (policy.sidecarColumns != nil && policy.sidecarColumns != "report-and-skip") ||
            policy.finderTags.map({ !["report-and-skip", "subjects"].contains($0) }) == true {
            throw MigrationError.invalid("Invalid unmapped-data policy.")
        }
    }

    static func templateComponent(_ input: String) throws -> [String] {
        let regex = /\{([^{}]+)\}/
        let rest = input.replacingOccurrences(of: #"\{[^{}]+\}"#, with: "", options: .regularExpression)
        let names = input.matches(of: regex).map { String($0.1) }
        guard !rest.contains("{"), !rest.contains("}"), names.allSatisfy({
            ["name", "stem"].contains($0) || ($0.hasPrefix("container.") && containerField(String($0.dropFirst(10))) != nil)
        }) else { throw MigrationError.invalid("Unknown placeholder in path template: \(input)") }
        return names
    }

    static func containerField(_ field: String) -> ContainerField? {
        ContainerField(rawValue: field == "box" ? "container" : field)
    }

    static func sidecarSelector(_ from: String) -> (String, String)? {
        guard from.hasPrefix("sidecar:"),
              let separator = from.firstIndex(of: "."), separator > from.index(from.startIndex, offsetBy: 8),
              from.index(after: separator) < from.endIndex else { return nil }
        return (String(from[from.index(from.startIndex, offsetBy: 8)..<separator]), String(from[from.index(after: separator)...]))
    }

    static func metadataSelector(_ from: String) -> (String, String)? {
        guard let index = from.firstIndex(of: ":"), from.index(after: index) < from.endIndex else { return nil }
        let kind = String(from[..<index])
        guard kind == "metadata" || kind == "xmp-sidecar" else { return nil }
        return (kind, String(from[from.index(after: index)...]))
    }

    static func folderDepth(_ from: String) -> Int? {
        guard from.hasPrefix("folder:"), let depth = Int(from.dropFirst(7)), (1...64).contains(depth) else { return nil }
        return depth
    }

    private static func id(_ value: String) -> Bool {
        value.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,63}/) != nil && !value.hasPrefix("policy-")
    }

    private static func confidence(_ value: String?) -> Bool {
        value.map { ["high", "medium", "low"].contains($0) } ?? true
    }

    private static func requireUnique(_ values: [String], label: String) throws {
        guard Set(values).count == values.count else { throw MigrationError.invalid("Duplicate \(label).") }
    }

    private enum Shape {
        case spec, profile, sidecar, pairing, join, original, grouping, containers, folderRule, fieldRule, layout, policy

        var keys: Set<String> {
            switch self {
            case .spec: ["schemaVersion", "sourceProfile", "pairing", "containers", "fieldRules", "folderLayout", "unmappedPolicy"]
            case .profile: ["roots", "sidecars"]
            case .sidecar: ["id", "format", "path", "encoding"]
            case .pairing: ["sidecarJoins", "originals", "imageGrouping"]
            case .join: ["sidecar", "column", "matchBy", "onMultiple", "sourceRegex"]
            case .original: ["tier", "originalsRoot"]
            case .grouping: ["mode", "sortBy", "importMode"]
            case .containers: ["folderRules"]
            case .folderRule: ["id", "depth", "field", "regex", "rationale", "confidence", "questions"]
            case .fieldRule: ["id", "from", "to", "parser", "split", "exclude", "map", "regex", "rationale", "confidence", "questions"]
            case .layout: ["mode", "template"]
            case .policy: ["sidecarColumns", "finderTags"]
            }
        }
    }

    private static func validateKeys(_ value: Any, shape: Shape, path: String) throws {
        guard let object = value as? [String: Any], Set(object.keys).isSubset(of: shape.keys),
              !object.values.contains(where: { $0 is NSNull }) else {
            throw MigrationError.invalid("Unknown property or invalid object in \(path).")
        }
        for (key, child) in ["sourceProfile": Shape.profile, "pairing": .pairing, "containers": .containers,
                             "folderLayout": .layout, "unmappedPolicy": .policy, "imageGrouping": .grouping] {
            if let value = object[key] { try validateKeys(value, shape: child, path: path + "." + key) }
        }
        for (key, child) in ["sidecars": Shape.sidecar, "sidecarJoins": .join, "originals": .original,
                             "folderRules": .folderRule, "fieldRules": .fieldRule] {
            guard let values = object[key] as? [Any] else { continue }
            for (index, value) in values.enumerated() {
                try validateKeys(value, shape: child, path: "\(path).\(key)[\(index)]")
            }
        }
    }
}

/// One named capture in a bounded, anchored pattern. Grouping, alternation, lookarounds and backreferences
/// could turn a locally reviewed mapping into exponential work on a filename.
struct MigrationPattern {
    private let pattern: NSRegularExpression
    private let capture: String

    init(_ expression: String) throws {
        let marker = /\(\?<([A-Za-z][A-Za-z0-9_]*)>/
        let captures = expression.matches(of: marker)
        let error = MigrationError.invalid("Expected an anchored pattern with one named capture and at most two simple repetitions.")
        guard expression.utf8.count <= 160, expression.hasPrefix("^"), expression.hasSuffix("$"),
              captures.count == 1, let name = captures.first?.1 else { throw error }
        self.capture = String(name)
        let body = expression.replacingOccurrences(of: #"\(\?<([A-Za-z][A-Za-z0-9_]*)>"#, with: "", options: .regularExpression)
        var inClass = false
        var escaped = false
        var close = 0
        var repetitions = 0
        for character in body {
            if escaped {
                guard !"0123456789kKgGQEuUpPxX".contains(character) else { throw error }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "[" {
                guard !inClass else { throw error }
                inClass = true
            } else if character == "]" {
                inClass = false
            } else if !inClass {
                if character == ")" { close += 1 }
                else if "({}|".contains(character) { throw error }
                else if "*+?".contains(character) { repetitions += 1 }
            }
        }
        guard !inClass, !escaped, close == 1, repetitions <= 2,
              expression.wholeMatch(of: /.*\)[*+?].*/) == nil else { throw error }
        do { pattern = try NSRegularExpression(pattern: expression) }
        catch { throw MigrationError.invalid("Invalid named capture pattern: \(expression)") }
    }

    func value(_ input: String) -> String? {
        guard input.utf16.count <= 512 else { return nil }
        let full = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let match = pattern.firstMatch(in: input, range: full), match.range == full,
              let captureRange = Range(match.range(withName: capture), in: input) else { return nil }
        let value = String(input[captureRange])
        return value.isEmpty ? nil : value
    }
}
