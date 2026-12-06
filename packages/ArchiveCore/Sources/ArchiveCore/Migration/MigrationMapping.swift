import Foundation

extension MigrationSpec {
    public struct RegisterJoin: Sendable {
        public let column: String
        public let matchBy: Match
        public let sourceRegex: String?

        public init(column: String, matchBy: Match, sourceRegex: String? = nil) {
            self.column = column
            self.matchBy = matchBy
            self.sourceRegex = sourceRegex
        }
    }

    public struct ColumnMapping: Sendable {
        public let column: String
        public let field: String
        public let parser: Parser
        public let separator: String?

        public init(column: String, field: String, parser: Parser = .literal, separator: String? = nil) {
            self.column = column
            self.field = field
            self.parser = parser
            self.separator = separator
        }
    }

    /// A nil join or columns value uses the preset's suggestions. An empty column list maps no columns.
    /// Pass useRegister: false to review and file without applying export metadata.
    public static func proposal(for inventory: MigrationInventory, imageMode: ImageMode? = .stage,
                                useRegister: Bool = true, join: RegisterJoin? = nil,
                                columns: [ColumnMapping]? = nil,
                                progress: MigrationProgress.Handler? = nil) throws -> MigrationSpec {
        try MigrationProgress.report(progress, .mapping, 0, 1)
        guard let preset = inventory.preset else {
            throw MigrationError.invalid("Select an archive source preset before proposing a mapping.")
        }
        var rules: [FieldRule] = []
        var sidecars: [SourceProfile.Sidecar] = []
        var joins: [Pairing.Join] = []
        if useRegister, let table = inventory.tables.first {
            let selectedJoin = join ?? suggestedJoin(inventory, table: table)
            if let selectedJoin {
                guard table.columns.contains(selectedJoin.column),
                      let format = TableFormat(rawValue: (table.path as NSString).pathExtension.lowercased()) else {
                    throw MigrationError.invalid("Choose a join column in the selected register.")
                }
                let id = "selected-register"
                sidecars = [.init(id: id, format: format, path: table.path, encoding: nil)]
                joins = [.init(sidecar: id, column: selectedJoin.column, matchBy: selectedJoin.matchBy,
                               onMultiple: "review", sourceRegex: selectedJoin.sourceRegex)]
                let selectedColumns = columns ?? suggestedColumns(preset, table: table)
                for (index, mapping) in selectedColumns.enumerated() {
                    guard table.columns.contains(mapping.column) else {
                        throw MigrationError.invalid("Column \(mapping.column) is absent from the selected register.")
                    }
                    rules.append(.init(id: "register-\(index + 1)", from: "sidecar:\(id).\(mapping.column)",
                                       to: mapping.field, parser: mapping.parser, split: mapping.separator, exclude: nil,
                                       map: nil, regex: nil, rationale: "Read the selected register column.",
                                       confidence: "medium", questions: nil))
                }
            } else if columns?.isEmpty == false {
                throw MigrationError.invalid("Choose a join column before mapping register fields.")
            }
        }
        let originals = inventory.originals == nil ? nil : [PairingTier.mirrored, .stem].map {
            Pairing.Original(tier: $0, originalsRoot: "originals")
        }
        let spec = Self(schemaVersion: 1,
            sourceProfile: .init(roots: originals == nil ? ["primary"] : ["primary", "originals"], sidecars: sidecars),
            pairing: .init(sidecarJoins: joins, originals: originals,
                           imageGrouping: imageMode.map { .init(mode: "folder-as-document", sortBy: "natural-filename", importMode: $0) }),
            containers: nil, fieldRules: rules, folderLayout: .init(mode: "preserve-relative-paths", template: nil),
            unmappedPolicy: .init(sidecarColumns: "report-and-skip", finderTags: preset == .devonthink ? "subjects" : "report-and-skip"))
        let validated = try decode(MigrationFiles.json(spec))
        try MigrationProgress.report(progress, .mapping, 1, 1)
        return validated
    }

    /// Values shown in the wizard before users choose a field or join column.
    public var registerJoin: RegisterJoin? {
        joins.first.map { .init(column: $0.column, matchBy: $0.matchBy, sourceRegex: $0.sourceRegex) }
    }

    public var columnMappings: [ColumnMapping] {
        fieldRules.compactMap { rule in
            guard let (_, column) = Self.sidecarSelector(rule.from) else { return nil }
            return .init(column: column, field: rule.to, parser: rule.operation, separator: rule.split)
        }
    }

    public static var destinationFields: [String] {
        textFields.union(listFields).union(dateFields).union(fileFields).sorted()
    }

    private static func suggestedJoin(_ inventory: MigrationInventory, table: MigrationInventory.Table) -> RegisterJoin? {
        if let column = inventory.presetJoinColumn { return .init(column: column, matchBy: .path) }
        let known: [(Match, Set<String>)] = [
            (.path, ["path", "pdfpath", "filepath", "relativepath", "folderpath", "location"]),
            (.filename, ["filename", "name", "documentname", "pdfname"]),
            (.stem, ["stem"])
        ]
        for (method, names) in known {
            let candidates = table.columns.filter { names.contains(header($0)) }
            let scores = candidates.map { ($0, table.profiles[$0]?.candidateJoins[method.rawValue] ?? 0) }
            guard let best = scores.map(\.1).max(), best > 0 else { continue }
            let matches = scores.filter { $0.1 == best }
            if matches.count == 1 { return .init(column: matches[0].0, matchBy: method) }
        }
        return nil
    }

    private static func suggestedColumns(_ preset: MigrationSourcePreset, table: MigrationInventory.Table) -> [ColumnMapping] {
        var fields: [(String, [String], Parser, String?)] = [
            ("title", ["title", "dctitle"], .literal, nil),
            ("documentDate", ["date", "documentdate", "dateaswritten", "dcdate"], .iso, nil),
            ("publication", ["publicationtitle", "publication"], .literal, nil),
            ("senders", ["sender"], .literal, nil),
            ("recipients", ["recipient"], .literal, nil)
        ]
        switch preset {
        case .zotero:
            fields.append(("byline", ["author"], .split, "; "))
            fields.append(("subjects", ["manualtags"], .split, "; "))
        case .tropy:
            fields.append(("byline", ["creator", "dccreator"], .literal, nil))
        case .devonthink:
            fields.append(("byline", ["author", "creator"], .literal, nil))
            fields.append(("title", ["name"], .literal, nil))
        case .folder, .spreadsheet: break
        }
        var used: Set<String> = []
        return fields.compactMap { field, aliases, parser, separator in
            guard !used.contains(field), let column = aliases.lazy.compactMap({ alias in
                table.columns.first { header($0) == alias && (table.profiles[$0]?.filled ?? 0) > 0 }
            }).first else { return nil }
            used.insert(field)
            return .init(column: column, field: field, parser: parser, separator: separator)
        }
    }

    private static func header(_ name: String) -> String {
        let leaf = name.split(whereSeparator: { "/#".contains($0) }).last.map(String.init) ?? name
        return leaf.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
