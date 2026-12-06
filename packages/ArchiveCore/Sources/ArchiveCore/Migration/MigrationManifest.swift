import Foundation

public struct MigrationManifest: Codable, Sendable {
    public enum Decision: String, Codable, Sendable { case review, accept, skip }

    public enum Value: Codable, Sendable, Equatable {
        case text(String), list([String]), date(CatalogueRecord.DateValue), flag(Bool), rating(Int)

        public init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let value = try? box.decode(String.self) { self = .text(value) }
            else if let value = try? box.decode([String].self) { self = .list(value) }
            else if let value = try? box.decode(Bool.self) { self = .flag(value) }
            else if let value = try? box.decode(Int.self) { self = .rating(value) }
            else { self = .date(try box.decode(CatalogueRecord.DateValue.self)) }
        }

        public func encode(to encoder: Encoder) throws {
            var box = encoder.singleValueContainer()
            switch self {
            case .text(let value): try box.encode(value)
            case .list(let value): try box.encode(value)
            case .date(let value): try box.encode(value)
            case .flag(let value): try box.encode(value)
            case .rating(let value): try box.encode(value)
            }
        }

        public var display: String {
            switch self {
            case .text(let value): value
            case .list(let values): values.joined(separator: " · ")
            case .date(let value): value.date.wireValue + (value.uncertain ? " (uncertain)" : "")
            case .flag(let value): value ? "true" : "false"
            case .rating(let value): String(value)
            }
        }
    }

    public struct Observation: Codable, Sendable, Equatable, Hashable {
        public let source: String
        public let key: String
        public let raw: String
    }

    public struct Fact: Codable, Sendable {
        public let value: Value
        public let origin: String
        public let rule: String
        public let specSHA256: String
        public let evidence: [Observation]
    }

    public struct Issue: Codable, Sendable, Equatable {
        public let code: String
        public let detail: String
        public let blocking: Bool
    }

    public struct Entry: Codable, Sendable, Identifiable {
        public let id: String
        public let sourcePaths: [String]
        public let sourceKey: String
        public let mode: String
        public internal(set) var target: String?
        public internal(set) var documentFields: [String: Fact] = [:]
        public internal(set) var fileFields: [String: Fact] = [:]
        public internal(set) var containers: [String: Fact] = [:]
        public internal(set) var originals: [String] = []
        public internal(set) var originalTier: String?
        public internal(set) var issues: [Issue] = []
        public internal(set) var unmapped: [Observation] = []
        public internal(set) var decision: Decision = .review
        public internal(set) var note: String?

        public var canAccept: Bool { target != nil && !issues.contains(where: \.blocking) }

        mutating func warn(_ code: String, _ detail: String, blocking: Bool = false) {
            let issue = Issue(code: code, detail: detail, blocking: blocking)
            if !issues.contains(issue) { issues.append(issue) }
        }
    }

    public let schemaVersion: Int
    public let inventorySHA256: String
    public let specSHA256: String
    public internal(set) var entries: [Entry]
    public let inventoryIssues: [Issue]
    public let unusedColumns: [String: [String]]
    public let orphans: [Observation]
    public struct RuleSummary: Codable, Sendable {
        public let id: String
        public let instruction: String
        public let rationale: String?
        public let confidence: String?
        public let questions: [String]
    }

    public let rules: [RuleSummary]
}

enum MigrationDryRun {
    private struct Work {
        let key: String
        let files: [MigrationInventory.File]
        let mode: String
        var isMixed = false
        var hasUnresolvedPhotos = false
        var sourceFolder: String? = nil

        var paths: [String] { files.map(\.path) }
        var isPDF: Bool { mode == "pdf" }
        var folders: [String] {
            let directory = isPDF ? (key as NSString).deletingLastPathComponent : (sourceFolder ?? key)
            return directory.split(separator: "/").map(String.init)
        }

        var filename: String {
            key.isEmpty ? "Images" : (key as NSString).lastPathComponent
        }

        var stem: String { isPDF ? MigrationInventory.stem(key) : filename }
    }

    private struct Row {
        let table: String
        let number: Int
        let index: Int
        let cells: [String: String]

        func observation(_ column: String) -> MigrationManifest.Observation? {
            guard let raw = cells[column], !raw.isEmpty else { return nil }
            return .init(source: "\(table) (row \(number))", key: column, raw: raw)
        }
    }

    private struct JoinIndex {
        let rule: MigrationSpec.Pairing.Join
        let keys: [String?]
        let matches: [String: [Row]]
        let counts: [String: Int]
        let unavailable: Bool
    }

    static func run(_ inventory: MigrationInventory, spec: MigrationSpec, inventorySHA: String,
                    specSHA: String, progress: MigrationProgress.Handler? = nil) throws -> MigrationManifest {
        guard inventory.schemaVersion == 1 else { throw MigrationError.invalid("Unsupported inventory version.") }
        if spec.sourceProfile.roots.contains("originals"), inventory.originals == nil {
            throw MigrationError.invalid("This mapping requires an inventory with an originals directory.")
        }

        try MigrationProgress.report(progress, .planning)
        let primary = inventory.files.filter { $0.root == "primary" }
        let byPath = try index(primary, key: \.path)
        let tables = try index(inventory.tables, key: \.path)
        var work = primary.filter { $0.format == "pdf" && !$0.isDirectory &&
            !PreservationCopy.isPayloadPath($0.path) }.map { Work(key: $0.path, files: [$0], mode: "pdf") }
        let imageMode = spec.pairing?.imageGrouping?.importMode.rawValue ?? "image-only"
        let exported = inventory.exportedImageGroups ?? [:]
        let assigned = Set(exported.values.flatMap { $0 })
        let unresolvedPhotos = Set(inventory.unresolvedExportPhotos ?? [])
        func group(_ paths: [String], in folder: String?) throws -> [MigrationInventory.File] {
            guard !paths.isEmpty, Set(paths).count == paths.count else {
                throw MigrationError.invalid("Empty or repeated image group in inventory.")
            }
            return try paths.map { path in
                guard let file = byPath[path], MigrationInventory.images.contains(file.format), !file.isDirectory,
                      folder == nil || (path as NSString).deletingLastPathComponent == folder else {
                    throw MigrationError.invalid("Invalid image group in inventory.")
                }
                return file
            }
        }
        guard assigned.count == exported.values.reduce(0, { $0 + $1.count }) else {
            throw MigrationError.invalid("An exported photo is used in more than one image group.")
        }
        for (key, paths) in exported {
            let pages = try group(paths, in: nil)
            let folder = (pages[0].path as NSString).deletingLastPathComponent
            let mixed = pages.contains { inventory.mixedImageFolders[($0.path as NSString).deletingLastPathComponent] != nil }
            work.append(Work(key: key, files: pages, mode: imageMode, isMixed: mixed, sourceFolder: folder))
        }
        for (folders, mixed) in [(inventory.imageFolders, false), (inventory.mixedImageFolders, true)] {
            if mixed && inventory.preset == nil { continue }
            for folder in folders.keys.sorted() {
                let remaining = (folders[folder] ?? []).filter { !assigned.contains($0) }
                if remaining.isEmpty, !(folders[folder] ?? []).isEmpty { continue }
                work.append(Work(key: folder, files: try group(remaining, in: folder), mode: imageMode, isMixed: mixed,
                                 hasUnresolvedPhotos: remaining.contains(where: unresolvedPhotos.contains)))
            }
        }
        work.sort { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }

        let joins = try buildJoins(spec, work: work, tables: tables)
        let xmp = Dictionary(grouping: primary.filter { ["xmp", "xml"].contains($0.format) && !$0.isDirectory },
                             by: { ($0.path as NSString).deletingPathExtension })
        let originalFiles = inventory.files.filter { $0.root == "originals" && !$0.isDirectory &&
            MigrationInventory.images.contains($0.format) }
        let originalIndexes: [MigrationSpec.PairingTier: [String: [MigrationInventory.File]]] = [
            .mirrored: Dictionary(grouping: originalFiles, by: { originalKey($0.path, tier: .mirrored) }),
            .stem: Dictionary(grouping: originalFiles, by: { originalKey($0.path, tier: .stem) }),
        ]
        let unreadableSubtree: (MigrationInventory.File) -> Bool = { ($0.isDirectory && $0.issue != nil) || $0.issue == "source-stat-unavailable" }
        let incomplete = primary.contains(where: unreadableSubtree)
        let originalsIncomplete = inventory.files.contains { $0.root == "originals" && unreadableSubtree($0) }
        let folderPatterns = try spec.folderRules.map { try $0.regex.map(MigrationPattern.init) }
        let fieldPatterns = try spec.fieldRules.map { try $0.regex.map(MigrationPattern.init) }
        var entries: [MigrationManifest.Entry] = []
        var joinedRows: [String: Set<Int>] = [:]

        for (index, item) in work.enumerated() {
            try MigrationProgress.report(progress, .planning, index, work.count, path: item.key)
            let id = MigrationFiles.digest(Data((item.mode + "\u{0}" + item.key).utf8))
            var entry = MigrationManifest.Entry(id: id, sourcePaths: item.paths, sourceKey: item.key, mode: item.mode)
            if incomplete { entry.warn("inventory-incomplete", "Rescan after every source directory is readable.", blocking: true) }
            for file in item.files {
                if let issue = file.issue { entry.warn(issue, file.path, blocking: true) }
                else if file.sha256 == nil || file.pages == nil {
                    entry.warn("source-unreadable", file.path, blocking: true)
                }
                if let issue = file.metadataIssue { entry.warn(issue, file.path) }
                if file.format != "pdf", let pages = file.pages, pages != 1 {
                    entry.warn("image-multiple-frames", file.path, blocking: true)
                }
            }
            if item.mode == "image-only" {
                entry.warn("format-needs-pdf-wrap", "Choose either image-only route in the mapping.", blocking: true)
            }
            if item.isMixed {
                entry.warn("images-beside-pdfs", "These images share a folder with a PDF. Check whether they are separate material before accepting.")
            }
            if item.hasUnresolvedPhotos {
                entry.warn("tropy-photo-group-unresolved", "An export item contains missing or shared photos. Check this folder's page grouping before accepting.")
            }
            let rows = joined(joins, index: index, entry: &entry)
            for row in rows.values { joinedRows[row.table, default: []].insert(row.index) }
            let available = observations(item, rows: rows, xmp: xmp, entry: &entry)
            MigrationRules.apply(spec, fields: available, patterns: fieldPatterns, specSHA: specSHA, entry: &entry)
            MigrationRules.containers(spec, folderParts: item.folders, patterns: folderPatterns, specSHA: specSHA, entry: &entry)
            entry.target = try target(spec, item: item, preset: inventory.preset, entry: &entry)
            if item.isPDF, let tiers = spec.pairing?.originals, !tiers.isEmpty {
                pairOriginal(item, tiers: tiers, indexes: originalIndexes, incomplete: originalsIncomplete, entry: &entry)
            }
            entries.append(entry)
        }
        try MigrationProgress.report(progress, .planning, work.count, work.count)
        flagCollisions(&entries)
        flagSharedOriginals(&entries)
        for folder in (inventory.preset == nil ? inventory.mixedImageFolders.keys.sorted() : []) {
            let files = try (inventory.mixedImageFolders[folder] ?? []).map { path in
                guard let file = byPath[path], MigrationInventory.images.contains(file.format), !file.isDirectory,
                      (path as NSString).deletingLastPathComponent == folder else {
                    throw MigrationError.invalid("Invalid image group in inventory.")
                }
                return file
            }
            guard !files.isEmpty, Set(files.map(\.path)).count == files.count else {
                throw MigrationError.invalid("Empty or repeated image group in inventory.")
            }
            // Images beside a PDF may be its page scans or separate photographs. The kit cannot tell
            // which, so they are listed for review rather than grouped or dropped.
            let mode = spec.pairing?.imageGrouping?.importMode.rawValue ?? "image-only"
            var entry = MigrationManifest.Entry(id: MigrationFiles.digest(Data(("mixed\u{0}" + mode + "\u{0}" + folder).utf8)),
                                                sourcePaths: files.map(\.path), sourceKey: folder, mode: mode)
            if incomplete { entry.warn("inventory-incomplete", "Rescan after every source directory is readable.", blocking: true) }
            for file in files {
                if let issue = file.issue { entry.warn(issue, file.path, blocking: true) }
            }
            entry.warn("images-beside-pdfs", "\(files.count) images share \(folder.isEmpty ? "the source root" : folder) " +
                       "with a PDF. Move them to their own folder and run a fresh inventory, or skip them.", blocking: true)
            entries.append(entry)
        }
        entries.sort { $0.sourceKey.utf8.lexicographicallyPrecedes($1.sourceKey.utf8) }
        let usedColumns = Dictionary(grouping: spec.fieldRules.compactMap { MigrationSpec.sidecarSelector($0.from) }, by: { $0.0 })
        var unused: [String: [String]] = [:]
        for table in inventory.tables {
            let declaration = spec.sourceProfile.sidecars?.first { $0.path == table.path }
            let join = declaration.flatMap { id in spec.joins.first { $0.sidecar == id.id } }
            let consumed = declaration.flatMap { usedColumns[$0.id] }?.map(\.1) ?? []
            let columns = table.columns.filter { !consumed.contains($0) && $0 != join?.column }
            if !columns.isEmpty { unused[table.path] = columns }
        }
        let orphans = unmatchedRows(joins: joins, tables: tables, declarations: spec.sourceProfile.sidecars ?? [], consumed: joinedRows)
        let inventoryIssues = inventory.files.flatMap { file -> [MigrationManifest.Issue] in
            [file.issue, file.metadataIssue].compactMap { $0 }.map {
                .init(code: $0, detail: "\(file.root)/\(file.path)", blocking: false)
            }
        }
        let fieldRules = spec.fieldRules.map { rule in
            MigrationManifest.RuleSummary(id: rule.id, instruction: "\(rule.from) → \(rule.to) using \(rule.operation.rawValue)",
                rationale: rule.rationale, confidence: rule.confidence, questions: rule.questions ?? [])
        }
        let containerRules = spec.folderRules.map { rule in
            MigrationManifest.RuleSummary(id: rule.id, instruction: "Folder level \(rule.depth) → \(rule.field)",
                rationale: rule.rationale, confidence: rule.confidence, questions: rule.questions ?? [])
        }
        let policies: [MigrationManifest.RuleSummary] = spec.unmappedPolicy?.finderTags == "subjects"
            ? [.init(id: "policy-finder-subjects", instruction: "Remaining Finder tags → subjects", rationale: nil,
                     confidence: nil, questions: [])] : []
        return .init(schemaVersion: 1, inventorySHA256: inventorySHA, specSHA256: specSHA, entries: entries,
                     inventoryIssues: inventoryIssues, unusedColumns: unused, orphans: orphans,
                     rules: fieldRules + containerRules + policies)
    }

    private static func index<T>(_ values: [T], key: KeyPath<T, String>) throws -> [String: T] {
        var result: [String: T] = [:]
        for value in values {
            guard result.updateValue(value, forKey: value[keyPath: key]) == nil else {
                throw MigrationError.invalid("Inventory repeats a path: \(value[keyPath: key])")
            }
        }
        return result
    }

    private static func buildJoins(_ spec: MigrationSpec, work: [Work],
                                   tables: [String: MigrationInventory.Table]) throws -> [JoinIndex] {
        try spec.joins.map { join in
            let declaration = spec.sourceProfile.sidecars?.first { $0.id == join.sidecar }
            let table = declaration.flatMap { tables[$0.path] }
            if let table, !table.columns.contains(join.column) {
                throw MigrationError.invalid("Column \(join.column) is absent from \(table.path).")
            }
            if let table {
                for rule in spec.fieldRules {
                    guard let (id, column) = MigrationSpec.sidecarSelector(rule.from), id == join.sidecar else { continue }
                    guard table.columns.contains(column) else {
                        throw MigrationError.invalid("Rule \(rule.id) refers to an absent column in \(table.path).")
                    }
                }
            }
            let pattern = try join.sourceRegex.map(MigrationPattern.init)
            let keys = work.map { item -> String? in
                switch join.matchBy {
                case .path: item.key.isEmpty ? nil : item.key
                case .filename: item.filename
                case .stem: item.stem
                case .accession: pattern?.value(item.filename)
                }
            }
            var matches: [String: [Row]] = [:]
            if let table {
                for (index, row) in table.rows.enumerated() {
                    guard let raw = row[join.column], !raw.isEmpty else { continue }
                    let key = join.matchBy == .stem ? MigrationInventory.stem(raw) : raw
                    if !key.isEmpty {
                        matches[key, default: []].append(Row(table: table.path,
                            number: table.rowNumber(at: index), index: index,
                            cells: row))
                    }
                }
            }
            var counts: [String: Int] = [:]
            for key in keys.compactMap({ $0 }) { counts[key, default: 0] += 1 }
            return JoinIndex(rule: join, keys: keys, matches: matches, counts: counts, unavailable: table == nil)
        }
    }

    private static func joined(_ joins: [JoinIndex], index: Int,
                               entry: inout MigrationManifest.Entry) -> [String: Row] {
        var result: [String: Row] = [:]
        for join in joins {
            let label = join.rule.sidecar + "." + join.rule.column
            guard !join.unavailable else {
                entry.warn("join-missing", "\(label): the metadata export could not be read.")
                continue
            }
            guard let key = join.keys[index], let matches = join.matches[key], !matches.isEmpty else {
                entry.warn("join-missing", "\(label): no row for \(join.keys[index] ?? "this file").")
                continue
            }
            if matches.count != 1 || join.counts[key] != 1 {
                let locations = matches.map { "\($0.table) row \($0.number)" }.joined(separator: ", ")
                entry.warn("join-ambiguous", "\(label): \(key) has \(join.counts[key] ?? 0) source items and \(matches.count) rows (\(locations)).")
                continue
            }
            result[join.rule.sidecar] = matches[0]
        }
        return result
    }

    private static func unmatchedRows(joins: [JoinIndex], tables: [String: MigrationInventory.Table],
                                      declarations: [MigrationSpec.SourceProfile.Sidecar],
                                      consumed: [String: Set<Int>]) -> [MigrationManifest.Observation] {
        joins.flatMap { join -> [MigrationManifest.Observation] in
            guard let declaration = declarations.first(where: { $0.id == join.rule.sidecar }),
                  let table = tables[declaration.path] else { return [] }
            return table.rows.enumerated().compactMap { index, row -> MigrationManifest.Observation? in
                let rowNumber = table.rowNumber(at: index)
                guard consumed[table.path]?.contains(index) != true else { return nil }
                return .init(source: "\(table.path) (row \(rowNumber))", key: join.rule.column,
                             raw: row[join.rule.column] ?? "")
            }
        }
    }

    private static func observations(_ item: Work, rows: [String: Row], xmp: [String: [MigrationInventory.File]],
                                     entry: inout MigrationManifest.Entry) -> [String: [MigrationManifest.Observation]] {
        var result: [String: [MigrationManifest.Observation]] = [:]
        func add(_ selector: String, _ source: String, _ key: String, _ values: [String]) {
            result[selector, default: []].append(contentsOf: values.map { .init(source: source, key: key, raw: $0) })
        }
        for (key, value) in [("filename", item.filename), ("stem", item.stem), ("relative-path", item.key)] {
            if !value.isEmpty { add(key, item.key, key, [value]) }
        }
        for (index, part) in item.folders.enumerated() {
            add("folder:\(index + 1)", item.key, "folder \(index + 1)", [part])
        }
        for file in item.files {
            add("finder-tags", file.path, "Finder tag", file.finderTags)
            if let colour = file.finderColour { add("finder-colour", file.path, "Finder colour", [colour]) }
            for key in file.metadata.keys.sorted() { add("metadata:" + key, file.path, key, file.metadata[key] ?? []) }
            let sidecars = xmp[(file.path as NSString).deletingPathExtension] ?? []
            if sidecars.count > 1 {
                entry.warn("join-ambiguous", "Multiple XMP sidecars match \(file.path): " + sidecars.map(\.path).joined(separator: ", "))
                entry.unmapped.append(contentsOf: sidecars.flatMap { sidecar in
                    sidecar.metadata.keys.sorted().flatMap { key in
                        (sidecar.metadata[key] ?? []).map { .init(source: sidecar.path, key: key, raw: $0) }
                    }
                })
            } else if let sidecar = sidecars.first {
                if let issue = sidecar.issue ?? sidecar.metadataIssue { entry.warn(issue, sidecar.path) }
                for key in sidecar.metadata.keys.sorted() {
                    add("xmp-sidecar:" + key, sidecar.path, key, sidecar.metadata[key] ?? [])
                }
            }
        }
        for id in rows.keys.sorted() {
            guard let row = rows[id] else { continue }
            for key in row.cells.keys.sorted() {
                if let observation = row.observation(key) {
                    result["sidecar:\(id).\(key)", default: []].append(observation)
                }
            }
        }
        return result
    }

    private static func target(_ spec: MigrationSpec, item: Work, preset: MigrationSourcePreset?,
                               entry: inout MigrationManifest.Entry) throws -> String? {
        guard item.mode != "image-only" else { return nil }
        let stage = item.mode == MigrationSpec.ImageMode.stage.rawValue
        var path: String
        if let template = spec.folderLayout?.template {
            var components: [String] = []
            for part in template.components(separatedBy: "/") {
                let names = try MigrationSpec.templateComponent(part)
                var substitutions: [String: String] = ["name": item.filename, "stem": item.stem]
                for name in names where name.hasPrefix("container.") {
                    if let field = MigrationSpec.containerField(String(name.dropFirst(10))),
                       let value = entry.containers[field.rawValue]?.value.display {
                        substitutions[name] = value
                    }
                }
                var component = ""
                var remaining = part.startIndex
                // Substitute only placeholders found in the template, never braces inside a source value.
                for match in part.matches(of: /\{([^{}]+)\}/) {
                    guard let value = substitutions[String(match.1)], validComponent(value) else {
                        entry.warn("target-path-invalid", "Missing or unsafe template value for \(match.1).", blocking: true)
                        return nil
                    }
                    component += part[remaining..<match.range.lowerBound] + value
                    remaining = match.range.upperBound
                }
                component += part[remaining...]
                components.append(component)
            }
            path = components.joined(separator: "/")
        } else if stage && preset != nil {
            // Each intake directory is a terminal package. A separate leaf lets a folder's images,
            // its subfolders' images and explicit Tropy items all coexist under Processor intake.
            let leaf = "Images (" + entry.id.prefix(12) + ")"
            path = item.key.isEmpty ? leaf : item.key + "/" + leaf
        } else {
            path = item.key.isEmpty ? item.filename : item.key
        }
        if !stage && (path as NSString).pathExtension.lowercased() != "pdf" { path += ".pdf" }
        let companionName = CatalogueRecord.companionFilename(forPDFFilename: (path as NSString).lastPathComponent)
        guard MigrationFiles.relativePath(path), path.utf8.count <= 900,
              path.components(separatedBy: "/").allSatisfy(validComponent),
              stage || validComponent(companionName) else {
            entry.warn("target-path-invalid", "Unsafe output path: \(path)", blocking: true)
            return nil
        }
        return path
    }

    private static func validComponent(_ component: String) -> Bool {
        !component.isEmpty && component != "." && component != ".." && component.utf8.count <= 255 &&
            ![".archivesuite", "preservation", ".git"].contains(component.lowercased()) &&
            !component.lowercased().hasPrefix(MigrationIntake.pendingPrefix) &&
            !component.contains("/") && !component.contains("\\") &&
            !component.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func originalKey(_ path: String, tier: MigrationSpec.PairingTier) -> String {
        JPEGPartnerIndex.pairingKey(tier == .mirrored ? (path as NSString).deletingPathExtension : MigrationInventory.stem(path))
    }

    private static func pairOriginal(_ item: Work, tiers: [MigrationSpec.Pairing.Original],
                                     indexes: [MigrationSpec.PairingTier: [String: [MigrationInventory.File]]],
                                     incomplete: Bool, entry: inout MigrationManifest.Entry) {
        if incomplete {
            entry.warn("original-unknown", "The originals directory could not be read in full.")
            return
        }
        for rule in tiers {
            let candidates = indexes[rule.tier]?[originalKey(item.key, tier: rule.tier)] ?? []
            if candidates.isEmpty { continue }
            if candidates.count != 1 {
                entry.warn("original-ambiguous", candidates.map(\.path).joined(separator: ", "))
            } else if let candidate = candidates.first {
                if candidate.issue == "source-offline" { entry.warn("original-offline", candidate.path) }
                else if candidate.issue != nil || candidate.sha256 == nil { entry.warn("original-unknown", candidate.path) }
                else if item.files.first?.pages != 1 { entry.warn("original-multipage", candidate.path) }
                else {
                    entry.originals = [candidate.path]
                    entry.originalTier = rule.tier.rawValue
                }
            }
            return
        }
        entry.warn("original-missing", "No original matched the configured tiers.")
    }

    private static func flagSharedOriginals(_ entries: inout [MigrationManifest.Entry]) {
        let claims = Dictionary(grouping: entries.indices.filter { !entries[$0].originals.isEmpty },
                                by: { JPEGPartnerIndex.pairingKey(entries[$0].originals[0]) })
        for indexes in claims.values where indexes.count > 1 {
            for index in indexes {
                entries[index].warn("original-shared", entries[index].originals[0])
                entries[index].originals = []
                entries[index].originalTier = nil
            }
        }
    }

    static func destinationKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func flagCollisions(_ entries: inout [MigrationManifest.Entry]) {
        var paths: [String: [Int]] = [:]
        for index in entries.indices {
            guard let path = entries[index].target else { continue }
            let stage = entries[index].mode == MigrationSpec.ImageMode.stage.rawValue
            let key = (stage ? "staging/" : "archive/") + destinationKey(path)
            paths[key, default: []].append(index)
            if !stage {
                let name = CatalogueRecord.companionFilename(forPDFFilename: (path as NSString).lastPathComponent)
                let parent = (path as NSString).deletingLastPathComponent
                let companion = parent.isEmpty ? name : parent + "/" + name
                paths["archive/" + destinationKey(companion), default: []].append(index)
            }
        }
        var conflicts: Set<Int> = []
        // Parent folders that differ only by case or Unicode form are one folder on APFS. Filing would
        // stop partway through, so every entry under either spelling waits for review.
        // Spellings are compared as bytes: Swift string equality would treat NFC and NFD as one.
        var folders: [String: [Data: [Int]]] = [:]
        for index in entries.indices {
            guard let path = entries[index].target else { continue }
            let namespace = entries[index].mode == MigrationSpec.ImageMode.stage.rawValue ? "staging/" : "archive/"
            var components = path.components(separatedBy: "/")
            if namespace == "archive/" { components.removeLast() }
            for depth in components.indices {
                let folder = components[...depth].joined(separator: "/")
                folders[namespace + destinationKey(folder), default: [:]][Data(folder.utf8), default: []].append(index)
            }
        }
        for spellings in folders.values where spellings.count > 1 {
            for indexes in spellings.values { conflicts.formUnion(indexes) }
        }
        for (key, indexes) in paths {
            if indexes.count > 1 { conflicts.formUnion(indexes) }
            var parent = key
            while let slash = parent.lastIndex(of: "/") {
                parent = String(parent[..<slash])
                if let others = paths[parent] {
                    conflicts.formUnion(indexes)
                    conflicts.formUnion(others)
                }
            }
        }
        for index in conflicts {
            entries[index].warn("target-path-collision", entries[index].target ?? "", blocking: true)
        }
    }
}
