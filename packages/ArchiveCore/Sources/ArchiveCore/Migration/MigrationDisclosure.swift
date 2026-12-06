import Darwin
import Foundation

/// Creates a model-facing projection from an explicit allowlist and translates table aliases locally.
public enum MigrationDisclosure {
    public struct RowSelection: Hashable {
        public let table: String
        public let row: Int

        public init(table: String, row: Int) {
            self.table = table
            self.row = row
        }
    }

    public struct DataPreview {
        public let json: String
        public let redactions: Int
    }

    private struct TableAlias {
        let table: MigrationInventory.Table
        let id: String
        let path: String

        var headers: [String] { Array(table.columns.prefix(64)) }

        func column(_ index: Int) -> String { "column-\(index + 1)" }

        func originalColumn(_ alias: String) throws -> String {
            guard let index = headers.indices.first(where: { column($0) == alias }) else {
                throw MigrationError.invalid("The proposal used an undisclosed table column.")
            }
            return headers[index]
        }
    }

    private static func tables(_ inventory: MigrationInventory) -> [TableAlias] {
        inventory.tables.sorted { $0.path < $1.path }.prefix(16).enumerated().map { index, table in
            let id = "table-\(index + 1)"
            return TableAlias(table: table, id: id, path: id + "." + (table.path as NSString).pathExtension.lowercased())
        }
    }

    public static func prepare(_ inventory: MigrationInventory, tier: Int, paths: [String], rows: [RowSelection],
                               excerpts: [String], redactions: [String]) throws -> DataPreview {
        guard (0...2).contains(tier), (tier >= 1 || paths.isEmpty && rows.isEmpty),
              (tier == 2 || excerpts.isEmpty), paths.count + rows.count <= 20, excerpts.count <= 10,
              Set(paths).count == paths.count, Set(rows).count == rows.count, Set(excerpts).count == excerpts.count else {
            throw MigrationError.invalid("Choose Tier 1 or 2 for up to 20 distinct path and row samples, and Tier 2 for up to 10 distinct excerpts.")
        }
        guard redactions.count <= 20, redactions.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
            throw MigrationError.invalid("Use up to 20 nonempty redaction patterns of at most 256 bytes each.")
        }
        let expressions: [NSRegularExpression]
        do { expressions = try redactions.map { try NSRegularExpression(pattern: $0, options: [.caseInsensitive]) } }
        catch { throw MigrationError.invalid("A redaction pattern is invalid.") }

        var count = 0
        func redact(_ input: String) -> String {
            var value = input
            for expression in expressions {
                let range = NSRange(value.startIndex..<value.endIndex, in: value)
                let matches = expression.numberOfMatches(in: value, range: range)
                guard matches > 0 else { continue }
                count += matches
                value = expression.stringByReplacingMatches(in: value, range: range, withTemplate: "[REDACTED]")
            }
            return value
        }

        let tableAliases = tables(inventory)
        let tableProfiles: [[String: Any]] = tableAliases.map { alias in
            ["id": alias.id, "pathAlias": alias.path, "rowCount": alias.table.rows.count,
             "columns": alias.headers.enumerated().map { index, header -> [String: Any] in
                 // Omit path-like or otherwise unusual headings. The alias still works for the mapped column.
                 let safe = header.wholeMatch(of: /[A-Za-z][A-Za-z0-9_ -]{0,63}/) != nil
                 let name = safe ? redact(header) : "[header omitted]"
                 let profile = alias.table.profiles[header]
                 let joins = (profile?.candidateJoins ?? [:]).filter { ["filename", "path", "stem", "accession"].contains($0.key) }
                 return ["id": alias.column(index), "heading": name, "filled": profile?.filled ?? 0,
                         "distinct": profile?.distinct ?? 0, "candidateJoins": joins]
             }]
        }
        let formats = inventory.formats.filter { MigrationInventory.censusFormats.contains($0.key) ||
            $0.key == "other" || $0.key.isEmpty }.mapValues(\.count)
        let depths = Dictionary(uniqueKeysWithValues: inventory.directoryDepths.map { (String($0.key), $0.value) })
        var structure: [String: Any] = [
            "tier": tier, "roots": inventory.originals == nil ? ["primary"] : ["primary", "originals"],
            "formatCounts": formats, "directoryDepths": depths,
            "folderShapes": shapes(inventory.folderShapes, extensions: false),
            "filenameTemplates": shapes(inventory.filenameTemplates, extensions: true),
            "imageFolderCount": inventory.imageFolders.count,
            "sidecarTables": tableProfiles, "finderVocabulary": vocabulary(inventory),
        ]
        if tier >= 1 {
            structure["samplePaths"] = try paths.map { path -> String in
                _ = try sample(path, inventory: inventory)
                return redact(path)
            }
            structure["sampleRows"] = try rows.map { selection -> [String: Any] in
                guard let alias = tableAliases.first(where: { $0.table.path == selection.table }),
                      selection.row > 0, alias.table.rows.indices.contains(selection.row - 1) else {
                    throw MigrationError.invalid("A selected row is not in a disclosed export table.")
                }
                let row = alias.table.rows[selection.row - 1]
                let cells = alias.headers.enumerated().compactMap { index, header -> (String, String)? in
                    guard let cell = row[header] else { return nil }
                    return (alias.column(index), cell.utf8.count <= 4096 ? redact(cell) : "[oversized cell omitted]")
                }
                return ["table": alias.id, "row": selection.row, "cells": Dictionary(uniqueKeysWithValues: cells)]
            }
        }
        if tier == 2 {
            structure["textExcerpts"] = try excerpts.enumerated().map { index, path in
                let file = try sample(path, inventory: inventory)
                let text = try readExcerpt(file, inventory: inventory)
                return ["sample": "text-\(index + 1)", "excerpt": String(redact(text).prefix(500))]
            }
        }
        let json = try JSONSerialization.data(withJSONObject: structure, options: [.sortedKeys, .withoutEscapingSlashes])
        return DataPreview(json: String(decoding: json, as: UTF8.self), redactions: count)
    }

    private static func sample(_ path: String, inventory: MigrationInventory) throws -> MigrationInventory.File {
        guard MigrationFiles.relativePath(path), path.utf8.count <= 4096,
              let file = inventory.files.first(where: { $0.root == "primary" && $0.path == path }),
              !file.isDirectory, file.sha256 != nil else {
            throw MigrationError.invalid("A sample must be a locally inventoried file in the primary source.")
        }
        return file
    }

    private static func readExcerpt(_ file: MigrationInventory.File, inventory: MigrationInventory) throws -> String {
        guard ["txt", "md"].contains(file.format), file.issue == nil, (0...65536).contains(file.bytes) else {
            throw MigrationError.invalid("Excerpts require inventoried UTF-8 .txt or .md files up to 64 KiB.")
        }
        let components = file.path.split(separator: "/").map(String.init)
        guard let filename = components.last else {
            throw MigrationError.invalid("An excerpt requires a source filename.")
        }
        let reader = MigrationFiles.reader
        return try reader.withoutDownload {
            try reader.withRoot(URL(fileURLWithPath: inventory.primary, isDirectory: true)) { root in
                try reader.withParent(components.dropLast(), in: root) { parent in
                    try reader.withFile(filename, in: parent, artifact: .pdf) { entry in
                        guard entry.info.st_size == file.bytes else {
                            throw MigrationError.invalid("A selected excerpt changed after inventory.")
                        }
                        let handle = FileHandle(fileDescriptor: entry.descriptor, closeOnDealloc: false)
                        var bytes = Data()
                        while let chunk = try handle.read(upToCount: 65537 - bytes.count), !chunk.isEmpty {
                            bytes.append(chunk)
                            guard bytes.count <= file.bytes else {
                                throw MigrationError.invalid("A selected excerpt changed after inventory.")
                            }
                        }
                        guard MigrationFiles.digest(bytes) == file.sha256, let text = String(data: bytes, encoding: .utf8),
                              text.unicodeScalars.allSatisfy({
                                  !CharacterSet.controlCharacters.contains($0) || "\n\r\t".unicodeScalars.contains($0)
                              }) else {
                            throw MigrationError.invalid("A selected excerpt changed or is not plain UTF-8 text.")
                        }
                        return text
                    }
                }
            }
        }
    }

    private static func shapes(_ input: [String: Int], extensions: Bool) -> [String: Int] {
        let approved = input.filter { key, _ in
            guard key.utf8.count <= 160 else { return false }
            let suffix = (key as NSString).pathExtension
            let body = extensions && (MigrationInventory.censusFormats.contains(suffix) || suffix == "other")
                ? (key as NSString).deletingPathExtension : key
            let remainder = body.replacingOccurrences(of: "<TEXT>", with: "")
                .replacingOccurrences(of: "YYYY-MM-DD", with: "")
            return remainder.allSatisfy { "N _.,()[]-?".contains($0) }
        }
        let largest = approved.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(80)
        return Dictionary(uniqueKeysWithValues: largest.map { ($0.key, $0.value) })
    }

    private static func vocabulary(_ inventory: MigrationInventory) -> [String: Int] {
        let approved = Set(["Read", "Unread", "Box", "Folder", "Q1", "Q2", "Q3", "Date Uncertain", DocumentTags.poorOCRTag])
        var counts: [String: Int] = [:]
        for file in inventory.files where file.root == "primary" {
            for tag in Set(file.finderTags).intersection(approved) { counts[tag, default: 0] += 1 }
        }
        return counts.filter { $0.value >= 3 }
    }

    /// Bind proposal aliases back to the local inventory, then validate the resulting ordinary mapping.
    public static func bindProposal(_ data: Data, to inventory: MigrationInventory) throws -> Data {
        let spec = try MigrationSpec.decode(data)
        let aliases = tables(inventory)
        let roots = inventory.originals == nil ? ["primary"] : ["primary", "originals"]
        guard spec.sourceProfile.roots == roots,
              spec.fieldRules.allSatisfy({ explained($0.rationale, $0.confidence, $0.questions) }),
              spec.folderRules.allSatisfy({ explained($0.rationale, $0.confidence, $0.questions) }) else {
            throw MigrationError.invalid("The proposal must preserve the root aliases and explain each field and container rule.")
        }
        // W49.suite-audit-hygiene: enforce prompt-forbidden rule types in bindProposal.
        guard spec.pairing?.imageGrouping == nil else {
            throw MigrationError.invalid("The proposal must leave image grouping to the user.")
        }
        if let layout = spec.folderLayout, layout.mode != "preserve-relative-paths" || layout.template != nil {
            throw MigrationError.invalid("The proposal must preserve relative paths.")
        }
        guard spec.fieldRules.allSatisfy({ Self.isAllowedProposalSource($0.from) }) else {
            throw MigrationError.invalid("The proposal used a disallowed field rule source.")
        }

        func alias(_ id: String) throws -> TableAlias {
            guard let table = aliases.first(where: { $0.id == id }) else {
                throw MigrationError.invalid("The proposal used an undisclosed export table.")
            }
            return table
        }
        let sidecars = try spec.sourceProfile.sidecars?.map { item in
            let table = try alias(item.id)
            guard table.path == item.path else {
                throw MigrationError.invalid("The proposal must use the disclosed table path alias.")
            }
            return MigrationSpec.SourceProfile.Sidecar(id: item.id, format: item.format, path: table.table.path, encoding: item.encoding)
        }
        let joins = try spec.pairing?.sidecarJoins?.map { join in
            MigrationSpec.Pairing.Join(sidecar: join.sidecar, column: try alias(join.sidecar).originalColumn(join.column),
                                       matchBy: join.matchBy, onMultiple: join.onMultiple, sourceRegex: join.sourceRegex)
        }
        let rules = try spec.fieldRules.map { rule in
            guard let (id, column) = MigrationSpec.sidecarSelector(rule.from) else { return rule }
            let from = "sidecar:\(id).\(try alias(id).originalColumn(column))"
            return MigrationSpec.FieldRule(id: rule.id, from: from, to: rule.to, parser: rule.parser, split: rule.split,
                exclude: rule.exclude, map: rule.map, regex: rule.regex, rationale: rule.rationale,
                confidence: rule.confidence, questions: rule.questions)
        }
        let pairing = spec.pairing.map { MigrationSpec.Pairing(sidecarJoins: joins, originals: $0.originals, imageGrouping: $0.imageGrouping) }
        let bound = MigrationSpec(schemaVersion: spec.schemaVersion, sourceProfile: .init(roots: roots, sidecars: sidecars),
            pairing: pairing, containers: spec.containers, fieldRules: rules, folderLayout: spec.folderLayout,
            unmappedPolicy: spec.unmappedPolicy)
        let bytes = try MigrationFiles.json(bound)
        _ = try MigrationSpec.decode(bytes)
        return bytes
    }

    private static func isAllowedProposalSource(_ source: String) -> Bool {
        if ["finder-tags", "finder-colour", "filename", "stem", "relative-path"].contains(source) { return true }
        if source.wholeMatch(of: /folder:[1-9][0-9]*/) != nil { return true }
        return MigrationSpec.sidecarSelector(source) != nil
    }

    public static func rationale(_ mapping: Data) throws -> String {
        let spec = try MigrationSpec.decode(mapping)
        let fields = spec.fieldRules.map { ($0.id, $0.to, $0.rationale, $0.confidence, $0.questions) }
        let containers = spec.folderRules.map { ($0.id, $0.field, $0.rationale, $0.confidence, $0.questions) }
        guard !fields.isEmpty || !containers.isEmpty else { return "No field or container rules were proposed." }
        return (fields + containers).map { id, field, note, confidence, questions in
            let block = ["\(id) → \(field) (\(confidence ?? "unspecified"))", note ?? ""] +
                (questions ?? []).map { "Question: " + $0 }
            return block.joined(separator: "\n").components(separatedBy: .newlines).map { "    " + $0 }
                .joined(separator: "\n")
        }.joined(separator: "\n    \n")
    }

    private static func explained(_ rationale: String?, _ confidence: String?, _ questions: [String]?) -> Bool {
        func nonblank(_ value: String) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }
        return rationale.map(nonblank) == true && confidence != nil &&
            questions.map { !$0.isEmpty && $0.allSatisfy(nonblank) } == true
    }
}
