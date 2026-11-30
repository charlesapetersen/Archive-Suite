import ArchiveCore
import Darwin
import Foundation

/// Publish the PDF and companion as a single new directory entry. Every staging mutation is
/// relative to an open destination/staging descriptor; neither a source file nor an existing
/// destination is ever opened for writing.
enum SegmentExportDestination {
    private typealias Failure = SegmentPDFExport.Failure

    fileprivate struct DirectoryID: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }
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

    @discardableResult
    static func publish(_ draft: SegmentPDFExport.Draft, parent: URL, name: String,
                        beforePublish: () throws -> Void = {}) throws -> URL {
        try Task.checkCancellation()
        guard validName(name) else { throw Failure.invalidName }
        guard parent.isFileURL else { throw Failure.destinationUnavailable }
        let scoped = parent.startAccessingSecurityScopedResource()
        defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
        let parentPath = parent.resolvingSymlinksInPath().standardizedFileURL.path
        guard !draft.protection.folders.contains(where: { path in
            parentPath.lowercased() == path || ReaderArchiveLayout.isContained(path: parentPath.lowercased(), underRootPath: path)
        }) else { throw Failure.insideArchive }
        let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw Failure.destinationUnavailable }
        defer { close(directory) }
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
        try checkAncestors(directory, protection: draft.protection)
        guard stagingMatches(stage, named: staging, in: directory) else { throw Failure.destinationUnavailable }
        try Task.checkCancellation()
        guard renameatx_np(directory, staging, directory, name, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? Failure.destinationExists : Failure.destinationUnavailable
        }
        published = true
        return parent.appendingPathComponent(name, isDirectory: true).appendingPathComponent(pdfName)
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
