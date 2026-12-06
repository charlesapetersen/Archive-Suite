import Darwin
import Foundation

/// A staged group is visible only after all its source bytes and metadata have been verified.
enum MigrationIntake {
    static let directory = [".archivesuite", "processor-intake"]
    static let pendingPrefix = ".migration-intake-"
    private static let sidecarName = "migration-intake.json"

    private struct Page: Encodable {
        let filename: String
        let sourcePath: String
        let byteCount: Int64
        let sha256: String
    }

    private struct Sidecar: Encodable {
        let schemaVersion = 1
        let reviewSHA256: String
        let entryID: String
        let target: String
        let pages: [Page]
        let documentFields: [String: MigrationManifest.Fact]
        let fileFields: [String: MigrationManifest.Fact]
        let containers: [String: MigrationManifest.Fact]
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
        let sidecar = try MigrationFiles.json(Sidecar(reviewSHA256: reviewSHA256, entryID: entry.id, target: target,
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
        guard Set(try MigrationFiles.entries(in: folder.descriptor)) == Set(pages.map(\.filename) + [sidecarName]) else {
            throw MigrationError.invalid("The Processor intake contains unexpected or missing files.")
        }
        for page in pages {
            try MigrationFiles.reader.withFile(page.filename, in: folder, artifact: .pdf) { try checkPage(page, reading: $0.descriptor) }
        }
        try MigrationFiles.reader.withFile(sidecarName, in: folder, artifact: .companion) {
            try checkSidecar(sidecar, reading: $0.descriptor)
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
