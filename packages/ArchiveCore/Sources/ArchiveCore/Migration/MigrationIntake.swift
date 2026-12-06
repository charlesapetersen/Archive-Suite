import Darwin
import Foundation

/// A staged group is visible only after all its source bytes and metadata have been verified.
public enum MigrationIntake {
    static let directory = [".archivesuite", "processor-intake"]
    static let pendingPrefix = ".migration-intake-"
    public static let sidecarName = "migration-intake.json"

    public struct Page: Codable, Sendable {
        public let filename: String
        let sourcePath: String
        let byteCount: Int64
        let sha256: String
    }

    public struct Sidecar: Codable, Sendable {
        let schemaVersion: Int
        let reviewSHA256: String
        let entryID: String
        public let target: String
        public let pages: [Page]
        public let documentFields: [String: MigrationManifest.Fact]
        public let fileFields: [String: MigrationManifest.Fact]
        public let containers: [String: MigrationManifest.Fact]

        public func imageURLs(in folder: URL) -> [URL] {
            pages.map { folder.appendingPathComponent($0.filename, isDirectory: false) }
        }

        public func verifyImages(in folder: URL) throws {
            try validate()
            try MigrationFiles.reader.withoutDownload {
                try MigrationFiles.reader.withRoot(folder) { try MigrationIntake.verifyPagesIn($0, pages: pages) }
            }
        }

        fileprivate func validate() throws {
            guard schemaVersion == 1, target.utf8.count <= 900, MigrationFiles.relativePath(target),
                  target.components(separatedBy: "/").allSatisfy(MigrationDryRun.validComponent),
                  !pages.isEmpty,
                  pages.enumerated().allSatisfy({ index, page in
                      let ext = (page.filename as NSString).pathExtension
                      return page.filename == String(format: "%06d", index + 1) + "." + ext &&
                          PreservationCopy.Format(extension: ext).map { $0 != .pdf && $0.rawValue == ext } == true
                  }) else {
                throw MigrationError.invalid("The Processor intake record has an unsupported version, path, or page order.")
            }
            _ = try MigrationContainers.levels(containers)
        }

        /// Overlay reviewed facts using exactly the same field encoding as a directly imported PDF.
        public func applying(to record: CatalogueRecord) throws -> CatalogueRecord {
            func object(_ data: Data) throws -> [String: Any] {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw MigrationError.invalid("The Processor intake needs a catalogue record.")
                }
                return json
            }
            var json = try object(record.originalJSON)
            guard var documents = json["documents"] as? [[String: Any]], documents.count == 1 else {
                throw MigrationError.invalid("The Processor intake needs one catalogue document.")
            }
            if !documentFields.isEmpty {
                guard let fields = documents[0]["fields"] as? [String: Any] else {
                    throw MigrationError.invalid("The filed PDF must own the approved document fields.")
                }
                let approved = try object(MigrationFiles.json(documentFields.mapValues(MigrationPair.Field.init)))
                documents[0]["fields"] = fields.merging(approved) { _, imported in imported }
            }
            json["documents"] = documents
            let file = json["fileFields"] as? [String: Any] ?? [:]
            let approved = try object(MigrationFiles.json(fileFields.mapValues(MigrationPair.Field.init)))
            json["fileFields"] = file.merging(approved) { _, imported in imported }
            return try CatalogueRecord(json: JSONSerialization.data(withJSONObject: json, options: .sortedKeys))
        }

        public func containerRecord(for pdfNames: [String], otherPDFs: [String] = []) throws -> ContainerFile {
            let levels = try MigrationContainers.levels(containers)
            return MigrationContainers.makeFile(pdfNames.map { ($0, levels) } + otherPDFs.map { ($0, [:]) })
        }
    }

    /// Read a selected staging folder. Only absence means ordinary intake. A present but invalid
    /// sidecar must never silently discard reviewed metadata.
    public static func read(in folder: URL, verifyPages: Bool = true) throws -> Sidecar? {
        try MigrationFiles.reader.withoutDownload {
            try MigrationFiles.reader.withRoot(folder) { directory in
                if try !exists(sidecarName, in: directory.descriptor) { return nil }
                let sidecar = try MigrationFiles.reader.withFile(sidecarName, in: directory, artifact: .companion) {
                    let file = FileHandle(fileDescriptor: $0.descriptor, closeOnDealloc: false)
                    let limit = ContainerFile.maxFileBytes
                    guard $0.info.st_size <= limit, let bytes = try file.read(upToCount: limit + 1),
                          bytes.count == $0.info.st_size else {
                        throw MigrationError.invalid("The Processor intake record is too large.")
                    }
                    return try JSONDecoder().decode(Sidecar.self, from: bytes)
                }
                try sidecar.validate()
                if verifyPages {
                    try verifyPagesIn(directory, pages: sidecar.pages)
                }
                return sidecar
            }
        }
    }

    static func run(_ entry: MigrationManifest.Entry, inputs: [MigrationImport.Input], output: MigrationDestination,
                    reviewSHA256: String, apply: Bool) throws {
        guard let target = entry.target, MigrationFiles.relativePath(target), !inputs.isEmpty else {
            throw MigrationError.invalid("The reviewed intake has no safe path or images.")
        }
        let path = directory + target.components(separatedBy: "/")
        let parent = Array(path.dropLast())
        let name = path[path.count - 1]
        let pages = try inputs.enumerated().map { index, input in
            guard input.file.pages == 1, let sha256 = input.file.sha256,
                  let format = PreservationCopy.Format(extension: input.file.format), format != .pdf else {
                throw MigrationError.invalid("The intake image is not verified: \(input.file.path)")
            }
            return Page(filename: String(format: "%06d", index + 1) + "." + format.rawValue,
                        sourcePath: input.file.path, byteCount: input.file.bytes, sha256: sha256)
        }
        let sidecar = try MigrationFiles.json(Sidecar(schemaVersion: 1, reviewSHA256: reviewSHA256, entryID: entry.id, target: target,
                                                     pages: pages, documentFields: entry.documentFields,
                                                     fileFields: entry.fileFields, containers: entry.containers))
        let pending = pendingPrefix + entry.id
        try output.withDirectory(parent, create: apply) { folder in
            if apply, try !exists(name, in: folder.descriptor) {
                let identity = try output.withDirectory(parent + [pending], create: true) { partial in
                    for (input, page) in zip(inputs, pages) {
                        try Task.checkCancellation()
                        try publish(page.filename, in: partial, stagingIn: folder,
                                    write: { try input.copy(to: $0) },
                                    check: { try checkPage(page, reading: $0) })
                    }
                    try publish(sidecarName, in: partial, stagingIn: folder,
                                write: {
                                    try FileHandle(fileDescriptor: $0, closeOnDealloc: false).write(contentsOf: sidecar)
                                }, check: { try checkSidecar(sidecar, reading: $0) })
                    try verify(partial, pages: pages, sidecar: sidecar)
                    return CatalogueReadDirectory.Identity(partial.info)
                }
                guard CatalogueReadDirectory.hasPath(folder.descriptor, folder.path),
                      let current = MigrationFiles.statAt(folder.descriptor, pending),
                      CatalogueReadDirectory.Identity(current) == identity,
                      renameatx_np(folder.descriptor, pending, folder.descriptor, name, UInt32(RENAME_EXCL)) == 0,
                      fsync(folder.descriptor) == 0 else { throw io() }
            }
            try output.withDirectory(path) { try verify($0, pages: pages, sidecar: sidecar) }
        }
    }

    private static func verify(_ folder: CatalogueReadDirectory.Entry, pages: [Page], sidecar: Data) throws {
        try verifyPagesIn(folder, pages: pages, exact: true)
        try MigrationFiles.reader.withFile(sidecarName, in: folder, artifact: .companion) {
            try checkSidecar(sidecar, reading: $0.descriptor)
        }
    }

    private static func verifyPagesIn(_ folder: CatalogueReadDirectory.Entry, pages: [Page], exact: Bool = false) throws {
        if exact, Set(try MigrationFiles.entries(in: folder.descriptor)) != Set(pages.map(\.filename) + [sidecarName]) {
            throw MigrationError.invalid("The Processor intake contains unexpected or missing files.")
        }
        for page in pages {
            try Task.checkCancellation()
            try MigrationFiles.reader.withFile(page.filename, in: folder, artifact: .pdf) { try checkPage(page, reading: $0.descriptor) }
        }
    }

    private static func checkPage(_ page: Page, reading descriptor: Int32) throws {
        let fingerprint = try PreservationCopy.Fingerprint(reading: descriptor)
        guard fingerprint.byteCount == page.byteCount, MigrationFiles.hex(fingerprint.sha256) == page.sha256 else {
            throw MigrationError.invalid("The Processor intake image differs from the source: \(page.sourcePath)")
        }
    }

    private static func checkSidecar(_ expected: Data, reading descriptor: Int32) throws {
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        try file.seek(toOffset: 0)
        guard try file.read(upToCount: expected.count + 1) == expected else {
            throw MigrationError.invalid("The Processor intake metadata differs from the approved review.")
        }
    }

    private static func publish(_ name: String, in folder: CatalogueReadDirectory.Entry,
                                stagingIn parent: CatalogueReadDirectory.Entry, write: (Int32) throws -> Void,
                                check: (Int32) throws -> Void) throws {
        if try exists(name, in: folder.descriptor) {
            try MigrationFiles.reader.withFile(name, in: folder, artifact: .companion) { try check($0.descriptor) }
            return
        }
        let temporary = ".migration-image-" + UUID().uuidString
        let descriptor = openat(parent.descriptor, temporary, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw io() }
        let temporaryPath = parent.path + "/" + temporary
        defer {
            if CatalogueReadDirectory.hasPath(descriptor, temporaryPath) { _ = unlinkat(parent.descriptor, temporary, 0) }
            close(descriptor)
        }
        try write(descriptor)
        try check(descriptor)
        guard fcntl(descriptor, F_FULLFSYNC) == 0, CatalogueReadDirectory.hasPath(descriptor, temporaryPath),
              CatalogueReadDirectory.hasPath(folder.descriptor, folder.path),
              renameatx_np(parent.descriptor, temporary, folder.descriptor, name, UInt32(RENAME_EXCL)) == 0,
              fsync(folder.descriptor) == 0, fsync(parent.descriptor) == 0 else { throw io() }
    }

    private static func exists(_ name: String, in descriptor: Int32) throws -> Bool {
        if MigrationFiles.statAt(descriptor, name) != nil { return true }
        guard errno == ENOENT else { throw io() }
        return false
    }

    private static func io() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
