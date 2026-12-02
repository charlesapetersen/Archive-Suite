import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO

public struct MigrationInventory: Codable {
    public struct File: Codable, Equatable {
        public let root: String
        public let path: String
        public let format: String
        public let bytes: Int64
        public let isDirectory: Bool
        public var issue: String?
        public var metadataIssue: String?
        public var sha256: String?
        public var xattrs: [String: String] = [:]
        public var finderTags: [String] = []
        public var finderColour: String?
        public var metadata: [String: [String]] = [:]
        public var pages: Int?
        var thumbnail: String?
    }

    public struct Table: Codable {
        public let path: String
        public let columns: [String]
        public let rows: [[String: String]]
        public let profiles: [String: Column]
    }

    public struct Column: Codable {
        public let filled: Int
        public let distinct: Int
        public let commonValues: [String: Int]
        public let candidateJoins: [String: Int]
    }

    public struct Format: Codable {
        public var count = 0
        public var bytes: Int64 = 0
    }

    public let schemaVersion: Int
    public let primary: String
    public let originals: String?
    public let files: [File]
    public let tables: [Table]
    public let formats: [String: Format]
    public let directoryDepths: [Int: Int]
    public let folderShapes: [String: Int]
    public let filenameTemplates: [String: Int]
    public let imageFolders: [String: [String]]

    static let images: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif"]
    static let tableFormats: Set<String> = ["csv", "tsv", "json", "jsonld"]
    static let metadataFormats: Set<String> = ["pdf", "xmp", "xml"]
    static let censusFormats = images.union(tableFormats).union(metadataFormats).union(["md", "txt", "xlsx", "yaml", "yml", "bib"])
    static let metadataLimit = 128 * 1024 * 1024

    public static func scan(source: String, originals: String? = nil) throws -> MigrationInventory {
        try MigrationFiles.reader.withoutDownload {
            let primary = try MigrationFiles.canonicalDirectory(source)
            let originals = try originals.map(MigrationFiles.canonicalDirectory)
            try MigrationFiles.requireDisjoint([primary, originals].compactMap { $0 })
            var scanner = Scanner()
            try scanner.scanRoot(primary, alias: "primary")
            if let originals { try scanner.scanRoot(originals, alias: "originals") }
            return summarize(primary: primary, originals: originals, files: scanner.files, tables: scanner.tables)
        }
    }

    /// Recheck the complete census, including sidecars and files outside the approved selection.
    /// Preview thumbnails are a presentation detail and do not participate in source verification.
    func requireUnchangedSources() throws {
        try MigrationFiles.reader.withoutDownload {
            var scanner = Scanner(makeThumbnails: false)
            for (alias, path) in [("primary", Optional(primary)), ("originals", originals)] {
                guard let path else { continue }
                guard try MigrationFiles.canonicalDirectory(path) == path else {
                    throw MigrationError.invalid("The \(alias) source directory moved. Run a fresh inventory.")
                }
                try scanner.scanRoot(path, alias: alias)
            }
            let expected = files.map { file in
                var copy = file
                copy.thumbnail = nil
                return copy
            }
            let observed = Self.summarize(primary: primary, originals: originals, files: scanner.files, tables: scanner.tables)
            guard observed.files == expected, observed.imageFolders == imageFolders,
                  try MigrationFiles.json(observed.tables) == MigrationFiles.json(tables) else {
                throw MigrationError.invalid("The source census, bytes, or metadata changed. Run a fresh inventory and review.")
            }
        }
    }

    private static func summarize(primary: String, originals: String?, files: [File], tables: [Table]) -> Self {
        var formats: [String: Format] = [:]
        var depths: [Int: Int] = [:]
        var folders: [String: Int] = [:]
        var templates: [String: Int] = [:]
        var imagesByFolder: [String: [String]] = [:]
        var pdfFolders: Set<String> = []
        let documents = files.filter { $0.root == "primary" && !$0.isDirectory && ($0.format == "pdf" || images.contains($0.format)) }
        let joins: [String: Set<String>] = [
            "path": Set(documents.map(\.path)),
            "filename": Set(documents.map { ($0.path as NSString).lastPathComponent }),
            "stem": Set(documents.map { stem($0.path) }),
            "accession": Set(documents.flatMap { file in
                stem(file.path).split { !$0.isLetter && !$0.isNumber }
                    .filter { $0.contains(where: \.isNumber) }.map(String.init)
            }),
        ]
        let profiled = tables.map { MigrationMetadata.profile($0, joins: joins) }
        for file in files {
            if file.isDirectory {
                depths[file.path.split(separator: "/").count, default: 0] += 1
                folders[shape((file.path as NSString).lastPathComponent), default: 0] += 1
                continue
            }
            let category = file.format.isEmpty || censusFormats.contains(file.format) ? file.format : "other"
            formats[category, default: Format()].count += 1
            formats[category, default: Format()].bytes += file.bytes
            templates[shape((file.path as NSString).deletingPathExtension.components(separatedBy: "/").last ?? file.path)
                      + (category.isEmpty ? "" : "." + category), default: 0] += 1
            guard file.root == "primary" else { continue }
            let folder = (file.path as NSString).deletingLastPathComponent
            if file.format == "pdf" { pdfFolders.insert(folder) }
            if images.contains(file.format) { imagesByFolder[folder, default: []].append(file.path) }
        }
        return Self(schemaVersion: 1, primary: primary, originals: originals, files: files, tables: profiled,
                    formats: formats, directoryDepths: depths, folderShapes: folders, filenameTemplates: templates,
                    imageFolders: imagesByFolder.filter { !pdfFolders.contains($0.key) }.mapValues {
                        $0.sorted { naturalLess($0, $1) }
                    })
    }

    static func stem(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    static func naturalLess(_ left: String, _ right: String) -> Bool {
        let order = left.compare(right, options: .numeric, locale: Locale(identifier: "en_US_POSIX"))
        return order == .orderedSame ? left.utf8.lexicographicallyPrecedes(right.utf8) : order == .orderedAscending
    }

    private static func shape(_ input: String) -> String {
        let regex = /[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]+|\p{L}[\p{L}\p{M}]*|[ _.,()\[\]-]|./
        return input.matches(of: regex).map { match in
            let token = match.output
            if token.first?.isASCII == true && token.first?.isNumber == true {
                return token.count == 10 && token.contains("-") ? "YYYY-MM-DD" : String(repeating: "N", count: token.count)
            }
            if token.first?.isLetter == true { return "<TEXT>" }
            return token.count == 1 && " _.,()[]-".contains(token) ? String(token) : "?"
        }.joined()
    }

    private struct Scanner {
        var files: [File] = []
        var tables: [Table] = []
        var thumbnails = 0
        var makeThumbnails = true

        mutating func scanRoot(_ path: String, alias: String) throws {
            try MigrationFiles.reader.withRoot(URL(fileURLWithPath: path, isDirectory: true)) { root in
                try scanDirectory(root, prefix: "", alias: alias)
            }
        }

        mutating func scanDirectory(_ directory: CatalogueReadDirectory.Entry, prefix: String, alias: String) throws {
            for name in try MigrationFiles.entries(in: directory.descriptor) {
                let path = prefix + name
                let format = (name as NSString).pathExtension.lowercased()
                guard let info = MigrationFiles.statAt(directory.descriptor, name) else {
                    files.append(File(root: alias, path: path, format: format, bytes: 0,
                                      isDirectory: false, issue: "source-stat-unavailable"))
                    continue
                }
                let kind = MigrationFiles.kind(info)
                var file = File(root: alias, path: path, format: format, bytes: Int64(info.st_size),
                                isDirectory: kind == S_IFDIR)
                if !MigrationFiles.relativePath(path) { file.issue = "source-path-unsupported" }
                else if kind == S_IFLNK { file.issue = "source-symlink" }
                else if MigrationFiles.isOffline(info) { file.issue = "source-offline" }
                else if kind == S_IFREG && info.st_nlink != 1 { file.issue = "source-hardlink" }
                else if kind != S_IFDIR && kind != S_IFREG { file.issue = "source-special-file" }
                else {
                    let fileCount = files.count
                    let tableCount = tables.count
                    let thumbnailCount = thumbnails
                    do {
                        if kind == S_IFDIR {
                            try MigrationFiles.reader.withParent([name][...], in: directory) { child in
                                try scanDirectory(child, prefix: path + "/", alias: alias)
                            }
                        } else {
                            try MigrationFiles.reader.withFile(name, in: directory, artifact: .pdf) { child in
                                guard MigrationFiles.unchanged(info, child.info) else {
                                    throw MigrationError.invalid("Source changed during inventory.")
                                }
                                autoreleasepool { inspect(child.descriptor, file: &file, before: child.info) }
                            }
                        }
                    } catch {
                        files.removeSubrange(fileCount...)
                        tables.removeSubrange(tableCount...)
                        thumbnails = thumbnailCount
                        file = File(root: alias, path: path, format: format, bytes: Int64(info.st_size),
                                    isDirectory: kind == S_IFDIR,
                                    issue: kind == S_IFDIR ? "source-directory-incomplete" : "source-unreadable")
                    }
                }
                files.append(file)
            }
        }

        mutating func inspect(_ descriptor: Int32, file: inout File, before: stat) {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            let parse = file.root == "primary" && (metadataFormats.contains(file.format)
                || images.contains(file.format) || tableFormats.contains(file.format))
            var buffer = Data()
            var hasher = SHA256()
            var bytes: Int64 = 0
            var table: Table?
            do {
                while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                    bytes += Int64(chunk.count)
                    guard bytes <= file.bytes else { throw MigrationError.invalid("File grew during inventory.") }
                    hasher.update(data: chunk)
                    if parse && file.bytes <= metadataLimit { buffer.append(chunk) }
                }
                guard bytes == file.bytes else { throw MigrationError.invalid("Incomplete file read.") }
                file.sha256 = MigrationFiles.hex(hasher.finalize())
                do { try MigrationMetadata.attributes(descriptor, file: &file) }
                catch { file.metadataIssue = "metadata-unreadable" }
                if parse && file.bytes > metadataLimit {
                    file.metadataIssue = "metadata-size-limit"
                    if file.format == "pdf" || images.contains(file.format) { file.issue = "source-inspection-limit" }
                } else if parse {
                    table = try MigrationMetadata.inspect(buffer, file: &file, thumbnail: makeThumbnails && thumbnails < 6)
                }
            } catch {
                if file.sha256 == nil { file.issue = "source-unreadable" }
                else { file.metadataIssue = "metadata-unreadable" }
            }
            var after = stat()
            if fstat(descriptor, &after) != 0 || !MigrationFiles.unchanged(before, after) {
                file = File(root: file.root, path: file.path, format: file.format, bytes: file.bytes,
                            isDirectory: false, issue: "source-changed")
                return
            }
            if let table { tables.append(table) }
            if file.thumbnail != nil { thumbnails += 1 }
        }
    }
}
