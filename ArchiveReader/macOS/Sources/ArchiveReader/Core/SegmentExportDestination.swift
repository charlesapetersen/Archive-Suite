import ArchiveCore
import Darwin
import Foundation

/// Publish the PDF and companion as a single new directory entry. Every staging mutation is
/// relative to an open destination/staging descriptor; neither a source file nor an existing
/// destination is ever opened for writing.
enum SegmentExportDestination {
    private typealias Failure = SegmentPDFExport.Failure

    fileprivate struct DirectoryID: Codable, Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
        }
    }

    /// Persist beside the app-local review before publication. After restart, matching both
    /// fingerprints at this exact destination is sufficient to recover a successful filing.
    struct PublicationProof: Codable, Equatable, Sendable {
        let id: UUID
        let parentPath: String
        let name: String
        fileprivate let parentID: DirectoryID
        fileprivate let pdf: PreservationCopy.Fingerprint
        fileprivate let companion: PreservationCopy.Fingerprint
    }

    struct Protection: Sendable {
        fileprivate let folders: Set<String>
        fileprivate let identities: Set<DirectoryID>

        init(folders: [URL]) {
            self.folders = Set(folders.map { $0.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() })
            identities = Set(folders.compactMap { folder in
                var info = stat()
                return stat(folder.path, &info) == 0 ? DirectoryID(info) : nil
            })
        }
    }

    static func validName(_ name: String) -> Bool {
        let longestSuffix = ".pdf.archivesuite.json"
        return !name.isEmpty && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !name.hasPrefix(".") && name.utf8.count <= Int(NAME_MAX) - longestSuffix.utf8.count
            && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\0").union(.controlCharacters)) == nil
    }

    static func freeze(_ draft: SegmentPDFExport.Draft, parent: URL, name: String,
                       operationID: UUID = UUID()) throws -> PublicationProof {
        guard validName(name) else { throw Failure.invalidName }
        return try withVerifiedParent(parent) { directory, identity in
            try checkAncestors(directory, protection: draft.protection)
            return PublicationProof(id: operationID, parentPath: parent.path, name: name, parentID: identity,
                                    pdf: PreservationCopy.Fingerprint(bytes: draft.pdf),
                                    companion: PreservationCopy.Fingerprint(bytes: draft.companion))
        }
    }

    static func reconcile(_ proof: PublicationProof, parent: URL) throws -> URL? {
        guard validName(proof.name) else { throw Failure.invalidName }
        return try withVerifiedParent(parent) { directory, identity in
            guard identity == proof.parentID else { throw Failure.destinationChanged }
            var info = stat()
            if fstatat(directory, proof.name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Failure.destinationUnavailable }
                return nil
            }
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                throw Failure.destinationExists
            }
            let exported = openat(directory, proof.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard exported >= 0 else { throw Failure.destinationExists }
            defer { close(exported) }
            var held = stat()
            guard fstat(exported, &held) == 0, DirectoryID(info) == DirectoryID(held) else {
                throw Failure.destinationChanged
            }
            let pdfName = proof.name + ".pdf"
            let catalogueName = CatalogueRecord.companionFilename(forPDFFilename: pdfName)
            let pdf = try verify(pdfName, in: exported, expecting: proof.pdf)
            let companion = try verify(catalogueName, in: exported, expecting: proof.companion)
            guard entryMatches(pdfName, in: exported, expected: pdf),
                  entryMatches(catalogueName, in: exported, expected: companion),
                  stagingMatches(exported, named: proof.name, in: directory) else { throw Failure.destinationChanged }
            return parent.appendingPathComponent(proof.name, isDirectory: true).appendingPathComponent(pdfName)
        }
    }

    static func publishReviewed(_ draft: SegmentPDFExport.Draft, proof: PublicationProof, parent: URL) throws -> URL {
        guard PreservationCopy.Fingerprint(bytes: draft.pdf) == proof.pdf,
              PreservationCopy.Fingerprint(bytes: draft.companion) == proof.companion else { throw Failure.invalidOutput }
        if let recovered = try reconcile(proof, parent: parent) { return recovered }
        try draft.verifySources()
        _ = try CorpusWalker.withDatalessMaterializationDisabled {
            try publish(draft, parent: parent, name: proof.name, expectedParent: proof.parentID) {
                try draft.verifySources()
            }
        }
        guard let verified = try reconcile(proof, parent: parent) else { throw Failure.invalidOutput }
        return verified
    }

    /// The list export's route. Its sources are checked again before anything is written and just before
    /// the pair is published (S-238), so a change made while the sheet was open is refused.
    @discardableResult
    static func publish(_ draft: SegmentPDFExport.Draft, parent: URL, name: String,
                        beforePublish: () throws -> Void = {}) throws -> URL {
        try draft.verifySources()
        return try publish(draft, parent: parent, name: name, expectedParent: nil) {
            try beforePublish()
            try draft.verifySources()
        }
    }

    private static func publish(_ draft: SegmentPDFExport.Draft, parent: URL, name: String,
                                expectedParent: DirectoryID?, beforePublish: () throws -> Void) throws -> URL {
        try Task.checkCancellation()
        guard validName(name) else { throw Failure.invalidName }
        guard parent.isFileURL else { throw Failure.destinationUnavailable }
        let scoped = parent.startAccessingSecurityScopedResource()
        defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
        let parentPath = parent.resolvingSymlinksInPath().standardizedFileURL.path
        guard !draft.protection.folders.contains(where: { path in
            parentPath.lowercased() == path || ReaderArchiveLayout.isContained(path: parentPath.lowercased(), underRootPath: path)
        }) else { throw Failure.insideArchive }
        let directoryFlags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
        let directory = open(parent.path, expectedParent == nil ? directoryFlags : directoryFlags | O_NOFOLLOW)
        guard directory >= 0 else { throw Failure.destinationUnavailable }
        defer { close(directory) }
        // The ordinary route pins the folder it opened, so a chosen folder moved or replaced
        // before publication is refused rather than reported at its old path (S-157). Its path
        // may be a link to the folder, as the open followed it.
        var opened = stat()
        guard fstat(directory, &opened) == 0 else { throw Failure.destinationUnavailable }
        let identity = expectedParent ?? DirectoryID(opened)
        let followsLink = expectedParent == nil
        try checkParent(parent, openDirectory: directory, expected: identity, followingLink: followsLink)
        try checkAncestors(directory, protection: draft.protection)
        var existing = stat()
        guard fstatat(directory, name, &existing, AT_SYMLINK_NOFOLLOW) != 0 else { throw Failure.destinationExists }
        guard errno == ENOENT else { throw Failure.destinationUnavailable }

        let staging = ".archivesuite-segment-export-" + UUID().uuidString
        let pdfName = name + ".pdf"
        let companionName = CatalogueRecord.companionFilename(forPDFFilename: pdfName)
        guard mkdirat(directory, staging, 0o700) == 0 else { throw Failure.destinationUnavailable }
        let stage = openat(directory, staging, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stage >= 0 else { throw Failure.destinationUnavailable }
        defer { close(stage) }
        var published = false
        var stagedPDF = false
        var stagedCompanion = false
        defer {
            if !published, stagingMatches(stage, named: staging, in: directory) {
                if stagedPDF { unlinkat(stage, pdfName, 0) }
                if stagedCompanion { unlinkat(stage, companionName, 0) }
                unlinkat(directory, staging, AT_REMOVEDIR)
            }
        }
        try write(draft.pdf, as: pdfName, in: stage, created: &stagedPDF)
        try write(draft.companion, as: companionName, in: stage, created: &stagedCompanion)
        guard fsync(stage) == 0 || errno == EINVAL else { throw Failure.destinationUnavailable }
        try beforePublish()
        try checkParent(parent, openDirectory: directory, expected: identity, followingLink: followsLink)
        try checkAncestors(directory, protection: draft.protection)
        guard stagingMatches(stage, named: staging, in: directory) else { throw Failure.destinationUnavailable }
        try Task.checkCancellation()
        guard renameatx_np(directory, staging, directory, name, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? Failure.destinationExists : Failure.destinationUnavailable
        }
        published = true
        if expectedParent != nil, fsync(directory) != 0, errno != EINVAL { throw Failure.destinationUnavailable }
        var publishedParent = parent
        do {
            try checkParent(parent, openDirectory: directory, expected: identity, followingLink: followsLink)
        } catch {
            // Moved after the rename: the pair is complete, so name where it now is.
            guard let moved = currentPath(of: directory) else { throw error }
            publishedParent = moved
        }
        return publishedParent.appendingPathComponent(name, isDirectory: true).appendingPathComponent(pdfName)
    }

    private static func currentPath(of directory: Int32) -> URL? {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(directory, F_GETPATH, &bytes) == 0,
              let path = bytes.withUnsafeBufferPointer({ $0.baseAddress.flatMap(String.init(validatingCString:)) })
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Publish a single metadata export under a new name in a user-granted directory.
    static func publishMetadata(_ data: Data, parent: URL, baseName: String, extension suffix: String,
                                protection: Protection, beforePublish: () throws -> Void = {}) throws -> URL {
        let name = baseName + "." + suffix
        guard validName(name) else { throw Failure.invalidName }
        return try withVerifiedParent(parent) { directory, identity in
            try checkAncestors(directory, protection: protection)
            let staging = ".archivesuite-metadata-export-" + UUID().uuidString
            guard mkdirat(directory, staging, 0o700) == 0 else { throw Failure.destinationUnavailable }
            let stage = openat(directory, staging, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard stage >= 0 else { throw Failure.destinationUnavailable }
            defer { close(stage) }
            var staged = false
            defer {
                if stagingMatches(stage, named: staging, in: directory) {
                    if staged { unlinkat(stage, name, 0) }
                    unlinkat(directory, staging, AT_REMOVEDIR)
                }
            }
            try write(data, as: name, in: stage, created: &staged)
            try beforePublish()
            // A repeated export gets a new name, even when a concurrent process creates it first.
            for number in 1...9999 {
                try Task.checkCancellation()
                try checkParent(parent, openDirectory: directory, expected: identity)
                try checkAncestors(directory, protection: protection)
                guard stagingMatches(stage, named: staging, in: directory) else { throw Failure.destinationChanged }
                let output = number == 1 ? name : "\(baseName) \(number).\(suffix)"
                if renameatx_np(stage, name, directory, output, UInt32(RENAME_EXCL)) == 0 {
                    staged = false
                    return parent.appendingPathComponent(output)
                }
                guard errno == EEXIST else { throw Failure.destinationUnavailable }
            }
            throw Failure.destinationExists
        }
    }

    private static func withVerifiedParent<T>(_ parent: URL, _ body: (Int32, DirectoryID) throws -> T) throws -> T {
        guard parent.isFileURL else { throw Failure.destinationUnavailable }
        let scoped = parent.startAccessingSecurityScopedResource()
        defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
        return try CorpusWalker.withDatalessMaterializationDisabled {
            let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directory >= 0 else { throw Failure.destinationUnavailable }
            defer { close(directory) }
            var info = stat()
            guard fstat(directory, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                throw Failure.destinationUnavailable
            }
            let identity = DirectoryID(info)
            let result = try body(directory, identity)
            guard lstat(parent.path, &info) == 0, DirectoryID(info) == identity else { throw Failure.destinationChanged }
            return result
        }
    }

    private static func checkParent(_ parent: URL, openDirectory: Int32, expected: DirectoryID,
                                    followingLink: Bool = false) throws {
        var info = stat()
        guard fstat(openDirectory, &info) == 0, DirectoryID(info) == expected,
              (followingLink ? stat(parent.path, &info) : lstat(parent.path, &info)) == 0,
              DirectoryID(info) == expected else { throw Failure.destinationChanged }
    }

    private static func verify(_ name: String, in directory: Int32, expecting fingerprint: PreservationCopy.Fingerprint) throws -> stat {
        let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw Failure.destinationExists }
        defer { close(descriptor) }
        var before = stat()
        guard fstat(descriptor, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1,
              before.st_size == fingerprint.byteCount, before.st_flags & UInt32(SF_DATALESS) == 0,
              try PreservationCopy.Fingerprint(reading: descriptor) == fingerprint else { throw Failure.destinationExists }
        guard entryMatches(name, in: directory, expected: before) else { throw Failure.destinationChanged }
        return before
    }

    private static func entryMatches(_ name: String, in directory: Int32, expected: stat) -> Bool {
        var current = stat()
        return fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0
            && DirectoryID(expected) == DirectoryID(current) && expected.st_size == current.st_size
            && expected.st_mtimespec.tv_sec == current.st_mtimespec.tv_sec
            && expected.st_mtimespec.tv_nsec == current.st_mtimespec.tv_nsec
            && expected.st_ctimespec.tv_sec == current.st_ctimespec.tv_sec
            && expected.st_ctimespec.tv_nsec == current.st_ctimespec.tv_nsec
    }

    private static func stagingMatches(_ stage: Int32, named name: String, in directory: Int32) -> Bool {
        var held = stat()
        var entry = stat()
        return fstat(stage, &held) == 0 && fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0
            && DirectoryID(held) == DirectoryID(entry)
    }

    private static func checkAncestors(_ directory: Int32, protection: Protection) throws {
        // An open-panel grant allows operations in the chosen directory. Inspect its ancestors
        // with stat rather than asking the sandbox for permission to open each ancestor.
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var opened = stat()
        guard fcntl(directory, F_GETPATH, &bytes) == 0, fstat(directory, &opened) == 0,
              let path = bytes.withUnsafeBufferPointer({ $0.baseAddress.flatMap(String.init(validatingCString:)) })
        else { throw Failure.destinationUnavailable }
        var folder = URL(fileURLWithPath: path, isDirectory: true)
        var first = true
        while true {
            var info = stat()
            guard stat(folder.path, &info) == 0, !first || DirectoryID(info) == DirectoryID(opened) else {
                throw Failure.destinationUnavailable
            }
            guard !protection.identities.contains(DirectoryID(info)),
                  !protection.folders.contains(folder.path.lowercased()) else { throw Failure.insideArchive }
            if folder.path == "/" { return }
            folder.deleteLastPathComponent()
            first = false
        }
    }

    private static func write(_ data: Data, as filename: String, in stage: Int32, created: inout Bool) throws {
        try Task.checkCancellation()
        let fd = openat(stage, filename, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.destinationUnavailable }
        created = true
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let chunkSize = 1 << 20
        for offset in stride(from: 0, to: data.count, by: chunkSize) {
            try Task.checkCancellation()
            try handle.write(contentsOf: data[offset..<min(offset + chunkSize, data.count)])
        }
        try handle.synchronize()
        try handle.seek(toOffset: 0)
        for offset in stride(from: 0, to: data.count, by: chunkSize) {
            try Task.checkCancellation()
            let expected = data[offset..<min(offset + chunkSize, data.count)]
            guard let chunk = try handle.read(upToCount: expected.count), chunk == expected else { throw Failure.invalidOutput }
        }
        guard try handle.read(upToCount: 1)?.isEmpty ?? true else { throw Failure.invalidOutput }
    }
}
