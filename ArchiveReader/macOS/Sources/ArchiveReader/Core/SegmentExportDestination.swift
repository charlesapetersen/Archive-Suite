import ArchiveCore
import Darwin
import Foundation

/// Publish the PDF and companion as a single new directory entry. The chosen folder is held through ArchiveCore's
/// `ApprovedDirectory` (W50.rc3-bound-write): every staging mutation is relative to it or to the staging folder made
/// in it, and neither a source file nor an existing destination is ever opened for writing.
enum SegmentExportDestination {
    private typealias Failure = SegmentPDFExport.Failure
    fileprivate typealias DirectoryID = ApprovedDirectory.Identity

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
        return try withVerifiedParent(parent, protection: draft.protection) { directory in
            PublicationProof(id: operationID, parentPath: parent.path, name: name, parentID: directory.identity,
                                    pdf: PreservationCopy.Fingerprint(bytes: draft.pdf),
                                    companion: PreservationCopy.Fingerprint(bytes: draft.companion))
        }
    }

    static func reconcile(_ proof: PublicationProof, parent: URL) throws -> URL? {
        guard validName(proof.name) else { throw Failure.invalidName }
        return try withVerifiedParent(parent, protection: nil) { pinned in
            guard pinned.identity == proof.parentID else { throw Failure.destinationChanged }
            let directory = pinned.descriptor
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
        // The ordinary route pins the folder it opened, so a chosen folder moved or replaced before publication is
        // refused rather than reported at its old path (S-157). Its path may be a link to the folder, as the open
        // followed it. Every mutation below rechecks the folder and its ancestors first.
        let protection = draft.protection
        let directory = try mapped {
            try ApprovedDirectory(parent, finalLink: expectedParent == nil ? .follow : .refuse, expected: expectedParent,
                                  location: { try checkAncestors($0, protection: protection) })
        }
        guard try mapped({ try directory.entry(name) }) == nil else { throw Failure.destinationExists }

        let staging = ".archivesuite-segment-export-" + UUID().uuidString
        let pdfName = name + ".pdf"
        let companionName = CatalogueRecord.companionFilename(forPDFFilename: pdfName)
        guard let stage = try mapped({ try directory.makeDirectory(named: staging, mode: 0o700) }) else {
            throw Failure.destinationUnavailable
        }
        var published = false
        var staged: [(name: String, id: DirectoryID)] = []
        defer { if !published { discard(stage, named: staging, in: directory, files: staged) } }
        try write(draft.pdf, as: pdfName, in: stage, staged: &staged)
        try write(draft.companion, as: companionName, in: stage, staged: &staged)
        guard fsync(stage.descriptor) == 0 || errno == EINVAL else { throw Failure.destinationUnavailable }
        try beforePublish()
        try Task.checkCancellation()
        guard try mapped({ try directory.moveExclusive(staging, expected: stage.identity, to: directory, as: name) })
        else { throw Failure.destinationExists }
        published = true
        if expectedParent != nil, fsync(directory.descriptor) != 0, errno != EINVAL { throw Failure.destinationUnavailable }
        var publishedParent = parent
        do {
            try directory.verify()
        } catch {
            // Moved after the rename: the pair is complete, so name where it now is.
            guard let moved = directory.currentPath() else { throw Failure.destinationChanged }
            publishedParent = moved
        }
        return publishedParent.appendingPathComponent(name, isDirectory: true).appendingPathComponent(pdfName)
    }

    /// Publish a single metadata export under a new name in a user-granted directory.
    static func publishMetadata(_ data: Data, parent: URL, baseName: String, extension suffix: String,
                                protection: Protection, beforePublish: () throws -> Void = {}) throws -> URL {
        let name = baseName + "." + suffix
        guard validName(name) else { throw Failure.invalidName }
        return try withVerifiedParent(parent, protection: protection) { directory in
            let staging = ".archivesuite-metadata-export-" + UUID().uuidString
            guard let stage = try mapped({ try directory.makeDirectory(named: staging, mode: 0o700) }) else {
                throw Failure.destinationUnavailable
            }
            var staged: [(name: String, id: DirectoryID)] = []
            defer { discard(stage, named: staging, in: directory, files: staged) }
            try write(data, as: name, in: stage, staged: &staged)
            try beforePublish()
            // A repeated export gets a new name, even when a concurrent process creates it first. Each attempt
            // rechecks the staging folder, the chosen folder and its ancestors.
            for number in 1...9999 {
                try Task.checkCancellation()
                let output = number == 1 ? name : "\(baseName) \(number).\(suffix)"
                if try mapped({ try stage.moveExclusive(name, to: directory, as: output) }) {
                    staged.removeAll()
                    return parent.appendingPathComponent(output)
                }
            }
            throw Failure.destinationExists
        }
    }

    private static func withVerifiedParent<T>(_ parent: URL, protection: Protection?,
                                              _ body: (ApprovedDirectory) throws -> T) throws -> T {
        guard parent.isFileURL else { throw Failure.destinationUnavailable }
        let scoped = parent.startAccessingSecurityScopedResource()
        defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
        return try CorpusWalker.withDatalessMaterializationDisabled {
            var location: (@Sendable (URL) throws -> Void)?
            if let protection { location = { try checkAncestors($0, protection: protection) } }
            let directory = try mapped { try ApprovedDirectory(parent, finalLink: .refuse, location: location) }
            let result = try body(directory)
            try mapped { try directory.verify() }
            return result
        }
    }

    /// The primitive's refusals in this export's words. A location refusal is already a `Failure` and passes through.
    private static func mapped<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let failure as ApprovedDirectory.Failure {
            throw failure == .changed ? Failure.destinationChanged : Failure.destinationUnavailable
        }
    }

    /// Removes an unpublished staging folder and the files staged in it, only while each is still what was made.
    private static func discard(_ stage: ApprovedDirectory, named staging: String, in directory: ApprovedDirectory,
                                files: [(name: String, id: DirectoryID)]) {
        guard directory.holds(stage, at: staging) else { return }
        for file in files { stage.removeEntry(file.name, expected: file.id) }
        directory.removeEntry(staging, expected: stage.identity, directory: true)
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

    /// The folder's real location and every folder above it are outside the protected folders. An open-panel grant
    /// allows operations in the chosen directory; its ancestors are inspected with stat rather than asking the sandbox
    /// for permission to enter each one. `ApprovedDirectory` has already matched `path` to the held folder.
    private static func checkAncestors(_ path: URL, protection: Protection) throws {
        var folder = URL(fileURLWithPath: path.path, isDirectory: true)
        while true {
            var info = stat()
            guard stat(folder.path, &info) == 0 else { throw Failure.destinationUnavailable }
            guard !protection.identities.contains(DirectoryID(info)),
                  !protection.folders.contains(folder.path.lowercased()) else { throw Failure.insideArchive }
            if folder.path == "/" { return }
            folder.deleteLastPathComponent()
        }
    }

    private static func write(_ data: Data, as filename: String, in stage: ApprovedDirectory,
                              staged: inout [(name: String, id: DirectoryID)]) throws {
        try Task.checkCancellation()
        guard let fd = try mapped({ try stage.openNewFile(named: filename, mode: 0o600) }) else {
            throw Failure.destinationUnavailable
        }
        var made = stat()
        if fstat(fd, &made) == 0 { staged.append((filename, DirectoryID(made))) }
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
