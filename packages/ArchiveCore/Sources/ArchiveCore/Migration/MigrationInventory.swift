import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO

public struct MigrationInventory: Codable, Sendable {
    public struct File: Codable, Sendable, Equatable {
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
        public var previewPNG: Data? { thumbnail.flatMap { Data(base64Encoded: $0) } }
    }

    public struct Table: Codable, Sendable {
        public let path: String
        public let columns: [String]
        public let rows: [[String: String]]
        public let profiles: [String: Column]
        /// Original export row numbers, when one export row yields several records.
        public var sourceRows: [Int]? = nil

        func rowNumber(at index: Int) -> Int {
            if let sourceRows, sourceRows.indices.contains(index) { return sourceRows[index] }
            return index + (["csv", "tsv", "xlsx"].contains((path as NSString).pathExtension.lowercased()) ? 2 : 1)
        }
    }

    public struct Column: Codable, Sendable {
        public let filled: Int
        public let distinct: Int
        public let commonValues: [String: Int]
        public let candidateJoins: [String: Int]
    }

    public struct Format: Codable, Sendable {
        public var count = 0
        public var bytes: Int64 = 0
    }

    public let schemaVersion: Int
    public let primary: String
    public let originals: String?
    public let files: [File]
    public internal(set) var tables: [Table]
    public let formats: [String: Format]
    public let directoryDepths: [Int: Int]
    public let folderShapes: [String: Int]
    public let filenameTemplates: [String: Int]
    public let imageFolders: [String: [String]]
    /// Images in a folder that also holds a PDF. They are not grouped into a document, so the review
    /// lists each such folder as a blocking entry instead of dropping its images silently.
    public var mixedImageFolders: [String: [String]] = [:]

    public internal(set) var preset: MigrationSourcePreset? = nil
    var presetMetadata: MigrationPresetMetadata? = nil
    var presetJoinColumn: String? = nil
    var exportedImageGroups: [String: [String]]? = nil
    var unresolvedExportPhotos: [String]? = nil

    public var worksheetName: String? { presetMetadata?.worksheet }

    static let images: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif"]
    static let tableFormats: Set<String> = ["csv", "tsv", "json", "jsonld"]
    static let metadataFormats: Set<String> = ["pdf", "xmp", "xml"]
    static let censusFormats = images.union(tableFormats).union(metadataFormats).union(["md", "txt", "xlsx", "yaml", "yml", "bib"])
    static let metadataLimit = 128 * 1024 * 1024
    /// PDFs above `metadataLimit` are inspected through their descriptor rather than buffered. Import still
    /// prepares the reading PDF in memory and in the state directory, so this stays below the 512 MiB state file
    /// ceiling with room for the prepared copy's added page and identity.
    static let pdfLimit = 448 * 1024 * 1024

    public static func scan(source: String, originals: String? = nil,
                            selection: MigrationSourceSelection? = nil,
                            progress: MigrationProgress.Handler? = nil) throws -> MigrationInventory {
        try MigrationFiles.reader.withoutDownload {
            let primary = try MigrationFiles.canonicalDirectory(source)
            let originals = try originals.map(MigrationFiles.canonicalDirectory)
            try MigrationFiles.requireDisjoint([primary, originals].compactMap { $0 })
            if let selection { try selection.validate() }
            var scanner = Scanner(legacyTables: selection == nil, progress: progress)
            try MigrationProgress.report(progress, .inventory)
            try scanner.scanRoot(primary, alias: "primary")
            if let originals { try scanner.scanRoot(originals, alias: "originals") }
            var inventory = summarize(primary: primary, originals: originals, files: scanner.files, tables: scanner.tables)
            if let selection { try MigrationPresets.apply(selection, to: &inventory) }
            try MigrationProgress.report(progress, .inventory, scanner.visits)
            return inventory
        }
    }

    /// Recheck the complete census, including sidecars and files outside the approved selection.
    /// Preview thumbnails are a presentation detail and do not participate in source verification.
    func requireUnchangedSources(progress: MigrationProgress.Handler? = nil) throws {
        try MigrationFiles.reader.withoutDownload {
            // Unchanged bytes need no second parse: their recorded pages, metadata and tables are reused.
            try MigrationProgress.report(progress, .checkingSources)
            var scanner = Scanner(makeThumbnails: false, legacyTables: preset == nil,
                phase: .checkingSources, progress: progress, known: Dictionary(
                files.filter { $0.sha256 != nil }.map { ($0.root + "\u{0}" + $0.path, $0) }, uniquingKeysWith: { first, _ in first }),
                knownTables: Dictionary(tables.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }))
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
            var observed = Self.summarize(primary: primary, originals: originals, files: scanner.files, tables: scanner.tables)
            if let preset {
                try MigrationPresets.apply(.init(preset, metadata: presetMetadata.map { URL(fileURLWithPath: $0.path) },
                                                 worksheet: presetMetadata?.worksheet), to: &observed)
            }
            try MigrationProgress.report(progress, .checkingSources, scanner.visits)
            guard observed.files == expected, observed.imageFolders == imageFolders,
                  observed.mixedImageFolders == mixedImageFolders, observed.presetMetadata == presetMetadata,
                  observed.exportedImageGroups == exportedImageGroups, observed.presetJoinColumn == presetJoinColumn,
                  observed.unresolvedExportPhotos == unresolvedExportPhotos,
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
        let sorted = imagesByFolder.mapValues { $0.sorted { naturalLess($0, $1) } }
        return Self(schemaVersion: 1, primary: primary, originals: originals, files: files, tables: profiled,
                    formats: formats, directoryDepths: depths, folderShapes: folders, filenameTemplates: templates,
                    imageFolders: sorted.filter { !pdfFolders.contains($0.key) },
                    mixedImageFolders: sorted.filter { pdfFolders.contains($0.key) })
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
        var legacyTables = true
        var phase: MigrationProgress.Phase = .inventory
        var progress: MigrationProgress.Handler?
        var visits = 0
        var known: [String: File] = [:]
        var knownTables: [String: Table] = [:]

        mutating func scanRoot(_ path: String, alias: String) throws {
            try MigrationFiles.reader.withRoot(URL(fileURLWithPath: path, isDirectory: true)) { root in
                try scanDirectory(root, prefix: "", alias: alias)
            }
        }

        mutating func scanDirectory(_ directory: CatalogueReadDirectory.Entry, prefix: String, alias: String) throws {
            for name in try MigrationFiles.entries(in: directory.descriptor) {
                let path = prefix + name
                try MigrationProgress.report(progress, phase, visits, path: alias + "/" + path)
                visits += 1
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
                                try autoreleasepool { try inspect(child.descriptor, file: &file, before: child.info) }
                            }
                        }
                    } catch is CancellationError {
                        throw CancellationError()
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

        mutating func inspect(_ descriptor: Int32, file: inout File, before: stat) throws {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            let parse = file.root == "primary" && (metadataFormats.contains(file.format)
                || images.contains(file.format) || (legacyTables && tableFormats.contains(file.format)))
            var buffer = Data()
            var hasher = SHA256()
            var bytes: Int64 = 0
            var table: Table?
            do {
                let buffered = parse && file.bytes <= metadataLimit
                var reading = true
                while reading {
                    try Task.checkCancellation()
                    // Each chunk is released before the next, so a large census stays at one chunk of memory.
                    try autoreleasepool {
                        guard let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty else {
                            reading = false
                            return
                        }
                        bytes += Int64(chunk.count)
                        guard bytes <= file.bytes else { throw MigrationError.invalid("File grew during inventory.") }
                        hasher.update(data: chunk)
                        if buffered { buffer.append(chunk) }
                    }
                }
                guard bytes == file.bytes else { throw MigrationError.invalid("Incomplete file read.") }
                file.sha256 = MigrationFiles.hex(hasher.finalize())
                var attributesFailed = false
                do { try MigrationMetadata.attributes(descriptor, file: &file) }
                catch {
                    file.metadataIssue = "metadata-unreadable"
                    attributesFailed = true
                }
                if parse, let prior = known[file.root + "\u{0}" + file.path], reusable(prior, for: file) {
                    // Pages, metadata and tables are a pure function of the bytes just hashed.
                    file.issue = prior.issue
                    // A fresh attribute failure is kept: the recorded value cannot vouch for this read.
                    if !attributesFailed { file.metadataIssue = prior.metadataIssue }
                    file.metadata = prior.metadata
                    file.pages = prior.pages
                    if tableFormats.contains(file.format), let prior = knownTables[file.path] {
                        table = Table(path: prior.path, columns: prior.columns, rows: prior.rows, profiles: [:])
                    }
                } else if parse && file.format == "pdf" && file.bytes > metadataLimit && file.bytes <= pdfLimit {
                    try MigrationMetadata.pdf(descriptor: descriptor, size: file.bytes, file: &file)
                } else if parse && file.bytes > metadataLimit {
                    file.metadataIssue = "metadata-size-limit"
                    if file.format == "pdf" || images.contains(file.format) { file.issue = "source-inspection-limit" }
                } else if parse {
                    table = try MigrationMetadata.inspect(buffer, file: &file, thumbnail: makeThumbnails && thumbnails < 6)
                }
            } catch is CancellationError {
                throw CancellationError()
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

        /// A recorded file whose parse can stand for this one. A recorded `metadata-unreadable` may have
        /// come from the parse or from the attributes, so that file is parsed again.
        private func reusable(_ prior: File, for file: File) -> Bool {
            prior.sha256 == file.sha256 && prior.bytes == file.bytes && prior.format == file.format &&
                prior.metadataIssue != "metadata-unreadable" &&
                (!tableFormats.contains(file.format) || knownTables[file.path] != nil)
        }
    }
}
