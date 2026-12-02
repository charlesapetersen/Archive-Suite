import Foundation

extension MigrationSpec {
    /// Suggest only conventions the snapshot contains. The dry run still audits every join and parsed value.
    public static func starter(_ inventory: MigrationInventory, imageMode: String? = nil) throws -> Data {
        let imageGrouping: Pairing.ImageGrouping?
        if let imageMode {
            guard let mode = ImageMode(rawValue: imageMode) else {
                throw MigrationError.invalid("Choose wrap-image-pdf or stage-for-processor for image folders.")
            }
            imageGrouping = .init(mode: "folder-as-document", sortBy: "natural-filename", importMode: mode)
        } else {
            imageGrouping = nil
        }

        let documents = inventory.files.filter {
            $0.root == "primary" && $0.issue == nil && !$0.isDirectory &&
                ($0.format == "pdf" || MigrationInventory.images.contains($0.format))
        }
        var sidecars: [SourceProfile.Sidecar] = []
        var joins: [Pairing.Join] = []
        var rules: [FieldRule] = []
        func add(_ field: String, from: String, parser: Parser, rationale: String, regex: String? = nil) {
            rules.append(.init(id: "starter-\(rules.count + 1)", from: from, to: field, parser: parser, split: nil,
                               exclude: nil, map: nil, regex: regex, rationale: rationale, confidence: "medium",
                               questions: ["Does this convention apply to the matching items in the dry run?"]))
        }
        if documents.contains(where: { !$0.finderTags.isEmpty }) {
            for field in ["documentDate", "sentWith", "itemType", "quality", "readState", "subjects", "ocrPoor"] {
                add(field, from: "finder-tags", parser: .tags, rationale: "Read Finder tags using the Archive Suite vocabulary.")
            }
        }

        let month = "[0-9][0-9][0-9][0-9]-[0-9][0-9]"
        let day = month + "-[0-9][0-9]"
        for (date, suffix) in [(day, ""), (day, "[_ -].+"), (month, ""), (month, "[_ ].+")] {
            let regex = "^(?<date>" + date + ")" + suffix + "$"
            let pattern = try MigrationPattern(regex)
            if documents.contains(where: {
                pattern.value(MigrationInventory.stem($0.path)).flatMap(ArchiveDate.parse(wireValue:)) != nil
            }) {
                add("documentDate", from: "stem", parser: .regex,
                    rationale: "Extract a leading ISO calendar date from the filename.", regex: regex)
            }
        }

        let directColumns: [(String, String, Parser)] = [
            ("title", "title", .literal), ("date", "documentDate", .iso), ("sender", "senders", .literal),
            ("recipient", "recipients", .literal), ("publication", "publication", .literal)
        ]
        for table in inventory.tables.sorted(by: { $0.path < $1.path }) {
            guard let format = TableFormat(rawValue: (table.path as NSString).pathExtension.lowercased()),
                  MigrationFiles.relativePath(table.path), !table.rows.isEmpty else { continue }
            let joinKinds: [(String, Match)] = [("path", .path), ("filename", .filename), ("stem", .stem)]
            guard let join = joinKinds.first(where: { header, kind in
                guard let profile = table.profiles[header] else { return false }
                return profile.distinct == table.rows.count && profile.candidateJoins[kind.rawValue] == table.rows.count
            }) else { continue }
            let columns = directColumns.filter { header, _, _ in
                (table.profiles[header]?.filled ?? 0) > 0
            }
            guard !columns.isEmpty else { continue }
            let id = "table-\(sidecars.count + 1)"
            sidecars.append(.init(id: id, format: format, path: table.path, encoding: "utf-8"))
            joins.append(.init(sidecar: id, column: join.0, matchBy: join.1, onMultiple: "review", sourceRegex: nil))
            for (header, field, parser) in columns {
                add(field, from: "sidecar:\(id).\(header)", parser: parser, rationale: "Use the explicitly named export column.")
            }
        }
        let originals = inventory.originals == nil ? nil : [PairingTier.mirrored, .stem].map {
            Pairing.Original(tier: $0, originalsRoot: "originals")
        }
        let spec = Self(schemaVersion: 1,
            sourceProfile: .init(roots: originals == nil ? ["primary"] : ["primary", "originals"], sidecars: sidecars),
            pairing: .init(sidecarJoins: joins, originals: originals, imageGrouping: imageGrouping),
            containers: nil, fieldRules: rules, folderLayout: .init(mode: "preserve-relative-paths", template: nil),
            unmappedPolicy: .init(sidecarColumns: "report-and-skip", finderTags: "report-and-skip"))
        let data = try MigrationFiles.json(spec)
        _ = try decode(data)
        return data
    }
}
