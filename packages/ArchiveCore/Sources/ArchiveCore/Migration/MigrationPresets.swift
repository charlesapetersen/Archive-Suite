import Darwin
import Foundation

public enum MigrationSourcePreset: String, Codable, Sendable, CaseIterable {
    case folder, zotero, tropy, devonthink, spreadsheet
}

public struct MigrationSourceSelection: Sendable {
    public let preset: MigrationSourcePreset
    public let metadata: URL?
    public let worksheet: String?

    /// The optional register can live alongside the scans or in a separate local directory.
    /// A workbook uses its first worksheet unless a name is supplied.
    public init(_ preset: MigrationSourcePreset, metadata: URL? = nil, worksheet: String? = nil) {
        self.preset = preset
        self.metadata = metadata
        self.worksheet = worksheet
    }

    func validate() throws {
        let format = metadata?.pathExtension.lowercased()
        let allowed: Bool
        switch preset {
        case .folder: allowed = metadata == nil
        case .zotero: allowed = format == "csv"
        case .tropy: allowed = format == "json" || format == "jsonld"
        case .devonthink: allowed = metadata == nil || ["tsv", "csv", "xlsx"].contains(format ?? "")
        case .spreadsheet: allowed = ["tsv", "csv", "xlsx"].contains(format ?? "")
        }
        guard allowed, metadata?.isFileURL != false, worksheet == nil || format == "xlsx" else {
            throw MigrationError.invalid("Choose a local metadata export that matches the selected preset.")
        }
    }
}

struct MigrationPresetMetadata: Codable, Equatable, Sendable {
    let path: String
    let sha256: String
    let worksheet: String?
}

enum MigrationPresets {
    static func apply(_ selection: MigrationSourceSelection, to inventory: inout MigrationInventory) throws {
        try selection.validate()
        inventory.preset = selection.preset
        guard let url = selection.metadata else { return }
        let parent = try MigrationFiles.canonicalDirectory(url.deletingLastPathComponent().path)
        let name = url.lastPathComponent
        guard MigrationFiles.relativePath(name), !name.contains("/") else {
            throw MigrationError.invalid("Choose a regular local metadata export.")
        }
        let path = (parent as NSString).appendingPathComponent(name)
        let bytes = try MigrationFiles.reader.withRoot(URL(fileURLWithPath: parent, isDirectory: true)) { directory in
            try MigrationFiles.reader.withFile(name, in: directory, artifact: .pdf) { file in
                guard file.info.st_size <= MigrationInventory.metadataLimit else {
                    throw MigrationError.invalid("The selected metadata export exceeds 128 MiB.")
                }
                let handle = FileHandle(fileDescriptor: file.descriptor, closeOnDealloc: false)
                var data = Data()
                while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                    try Task.checkCancellation()
                    guard chunk.count <= MigrationInventory.metadataLimit - data.count else {
                        throw MigrationError.invalid("The selected metadata export exceeds 128 MiB.")
                    }
                    data.append(chunk)
                }
                guard let after = MigrationFiles.statAt(directory.descriptor, name),
                      MigrationFiles.unchanged(file.info, after), data.count == after.st_size else {
                    throw MigrationError.invalid("The selected metadata export changed during inventory.")
                }
                return data
            }
        }
        let digest = MigrationFiles.digest(bytes)
        let prefix = inventory.primary + "/"
        let label = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : name
        if path.hasPrefix(prefix),
           !inventory.files.contains(where: { $0.root == "primary" && $0.path == label && $0.sha256 == digest }) {
            throw MigrationError.invalid("The selected metadata export changed during inventory.")
        }
        let ext = url.pathExtension.lowercased()
        var table: MigrationInventory.Table
        var worksheet: String?
        if ext == "xlsx" {
            let workbook = try MigrationWorkbook.read(bytes, name: selection.worksheet, path: label)
            table = workbook.table
            worksheet = workbook.sheet
        } else {
            table = try MigrationMetadata.table(bytes, format: ext, path: label, allowSingleObject: selection.preset == .tropy)
        }
        inventory.presetMetadata = .init(path: path, sha256: digest, worksheet: worksheet)
        let source = inventory.files.filter { $0.root == "primary" && !$0.isDirectory }
        switch selection.preset {
        case .zotero:
            let pdfs = source.filter { $0.format == "pdf" && !PreservationCopy.isPayloadPath($0.path) }
            table = try zotero(table, resolver: PathIndex(paths: pdfs.map(\.path), root: inventory.primary),
                               join: &inventory.presetJoinColumn)
        case .tropy:
            let photos = source.filter { MigrationInventory.images.contains($0.format) }
            let adapted = try tropy(table, resolver: PathIndex(paths: photos.map(\.path), root: inventory.primary),
                                    occupied: Set(inventory.files.filter { $0.root == "primary" }.map(\.path)))
            inventory.presetJoinColumn = adapted.join
            inventory.exportedImageGroups = adapted.groups
            inventory.unresolvedExportPhotos = adapted.unresolved
            table = adapted.table
        case .folder, .devonthink, .spreadsheet: break
        }
        let paths = source.filter { $0.format == "pdf" && !PreservationCopy.isPayloadPath($0.path) }.map(\.path)
            + Array(inventory.imageFolders.keys) + Array(inventory.mixedImageFolders.keys)
            + Array((inventory.exportedImageGroups ?? [:]).keys)
        inventory.tables = [MigrationMetadata.profile(table, joins: [
            "path": Set(paths), "filename": Set(paths.map { ($0 as NSString).lastPathComponent }),
            "stem": Set(paths.map(MigrationInventory.stem))
        ])]
    }

    private static func addedColumn(_ suggested: String, to table: MigrationInventory.Table) -> String {
        var column = suggested
        while table.columns.contains(column) { column += " (resolved)" }
        return column
    }

    private static func zotero(_ table: MigrationInventory.Table, resolver: PathIndex,
                               join: inout String?) throws -> MigrationInventory.Table {
        guard let attachment = table.columns.first(where: { $0.caseInsensitiveCompare("File Attachments") == .orderedSame }) else {
            throw MigrationError.invalid("The Zotero CSV needs its File Attachments column.")
        }
        let column = addedColumn("Attachment path", to: table)
        join = column
        var rows: [[String: String]] = []
        var numbers: [Int] = []
        for (index, row) in table.rows.enumerated() {
            try Task.checkCancellation()
            let value = row[attachment] ?? ""
            // An exact path can itself contain a semicolon. Otherwise use Zotero's list separator.
            let paths = resolver.resolve(value, exactOnly: true) != nil ? [value] : value.components(separatedBy: "; ")
            let pdfs = paths.filter { ($0.trimmingCharacters(in: .whitespaces) as NSString).pathExtension.lowercased() == "pdf" }
            var seen: Set<String> = []
            for path in pdfs.isEmpty ? [value] : pdfs {
                let resolved = resolver.resolve(path) ?? path
                guard seen.insert(resolved).inserted else { continue }
                var copy = row
                copy[column] = resolved
                rows.append(copy)
                numbers.append(table.rowNumber(at: index))
            }
        }
        return .init(path: table.path, columns: table.columns + [column], rows: rows, profiles: [:], sourceRows: numbers)
    }

    private static func tropy(_ table: MigrationInventory.Table, resolver: PathIndex, occupied: Set<String>) throws
        -> (table: MigrationInventory.Table, join: String?, groups: [String: [String]], unresolved: [String]) {
        let photoKeys = ["photo", "photos", "https://tropy.org/v1/tropy#photo"]
        guard let photo = photoKeys.first(where: table.columns.contains) else { return (table, nil, [:], []) }
        let column = addedColumn("Photo group path", to: table)
        var rows = table.rows
        var candidates: [[String]?] = []
        var counts: [String: Int] = [:]
        for index in rows.indices {
            try Task.checkCancellation()
            for key in rows[index].keys where !photoKeys.contains(key) {
                if let data = rows[index][key]?.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let value = object["@value"] as? String { rows[index][key] = value }
            }
            let raw = rows[index][photo] ?? ""
            let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8))
            let objects = value as? [[String: Any]]
                ?? (value as? [String: Any]).map { $0["@list"] as? [[String: Any]] ?? [$0] } ?? []
            let listed = objects.map { object -> String? in
                guard object["protocol"] == nil || object["protocol"] as? String == "file" else { return nil }
                return (object["path"] ?? object["https://tropy.org/v1/tropy#path"]) as? String
            }
            let resolved = listed.compactMap { $0.flatMap(resolver.resolve) }
            for path in Set(resolved) { counts[path, default: 0] += 1 }
            rows[index][column] = "Unresolved photos: " + listed.compactMap { $0 }.joined(separator: " · ")
            candidates.append(!resolved.isEmpty && resolved.count == listed.count &&
                              Set(resolved).count == resolved.count ? resolved : nil)
        }
        var groups: [String: [String]] = [:]
        for (index, validated) in candidates.enumerated() {
            guard let paths = validated, let first = paths.first,
                  paths.allSatisfy({ counts[$0] == 1 }) else { continue }
            // Use the first exported page's full path plus a suffix, so groups sharing a folder stay distinct.
            var key = first + ".tropy-item"
            while occupied.contains(key) || groups[key] != nil { key += "-" }
            rows[index][column] = key
            groups[key] = paths
        }
        let assigned = Set(groups.values.flatMap { $0 })
        let unresolved = Set(counts.keys).subtracting(assigned).sorted()
        return (.init(path: table.path, columns: table.columns + [column], rows: rows, profiles: [:]),
                column, groups, unresolved)
    }

    /// Matches strings only against the census. Export paths never select files to open.
    private struct PathIndex {
        let paths: Set<String>
        let byName: [String: [String]]
        let root: String

        init(paths: [String], root: String) {
            self.paths = Set(paths)
            self.byName = Dictionary(grouping: paths) { ($0 as NSString).lastPathComponent }
            self.root = root
        }

        func resolve(_ raw: String) -> String? { resolve(raw, exactOnly: false) }

        func resolve(_ raw: String, exactOnly: Bool) -> String? {
            if paths.contains(raw) { return raw }
            var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.firstMatch(of: /^[A-Za-z]:\\/) != nil {
                path = "/" + String(path.dropFirst(3)).replacingOccurrences(of: "\\", with: "/")
            }
            if path.lowercased().hasPrefix("file:") {
                guard let url = URL(string: path), url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
                    return nil
                }
                path = url.path
            }
            while path.hasPrefix("./") { path.removeFirst(2) }
            let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
            guard MigrationFiles.relativePath(relative) else { return nil }
            if path.hasPrefix(root + "/") {
                let key = String(path.dropFirst(root.count + 1))
                return paths.contains(key) ? key : nil
            }
            if paths.contains(path) { return path }
            if exactOnly { return nil }
            let candidates = byName[(path as NSString).lastPathComponent] ?? []
            if !path.contains("/") { return candidates.count == 1 ? candidates.first : nil }
            guard path.hasPrefix("/") else { return nil }
            let matches = candidates.filter { $0.contains("/") && path.hasSuffix("/" + $0) }
            let longest = matches.map(\.count).max()
            let best = matches.filter { $0.count == longest }
            return best.count == 1 ? best.first : nil
        }
    }
}
