import ArchiveCore
import Darwin
import Foundation

/// The file a Zotero export is saved in (S-146). The save panel grants only that file, not its folder, so the file
/// itself is opened before the records are gathered, through its folder's real path with no link allowed on the way,
/// and the destination check is made again on where the open file really is. The export is then written through
/// that descriptor: a folder renamed, replaced or linked into the archive meanwhile cannot redirect the write, and
/// one that has moved is refused before anything is written. The bytes are replaced in place, because the sandbox
/// grants no sibling file to rename over it; a write that fails partway (a full disk) can leave an earlier export at
/// this name damaged (KNOWN_ISSUES). A destination with a second name (a hard link) or that is a link is refused.
final class ZoteroExportFile: @unchecked Sendable { // One task writes it; the descriptor is closed on release.
    enum Failure: LocalizedError, Equatable {
        case insideArchive, changed, link, unavailable

        var errorDescription: String? {
            switch self {
            case .insideArchive: "Save the Zotero export outside the archive folder."
            case .changed: "The folder changed while the export was being made. Choose the destination again."
            case .link: "The file chosen is a link to another file. Choose a new file name."
            case .unavailable: "The file could not be opened for writing."
            }
        }
    }

    let url: URL
    private let descriptor: Int32
    private let created: Bool
    private let protecting: [URL]
    private let identity: FileID
    private var published = false

    private struct FileID: Equatable {
        let device: dev_t, inode: ino_t
        init(_ info: stat) { device = info.st_dev; inode = info.st_ino }
    }

    init(_ destination: URL, protecting: [URL]) throws {
        guard destination.isFileURL, !destination.lastPathComponent.isEmpty,
              let folder = realpath(destination.deletingLastPathComponent().path, nil) else { throw Failure.unavailable }
        let path = String(cString: folder) + "/" + destination.lastPathComponent
        free(folder)
        // Refused before anything is created, so a link into the archive never leaves even an empty file there.
        guard !Self.refused(path, protecting: protecting) else { throw Failure.insideArchive }
        let flags = O_WRONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC
        var created = true
        var fd = open(path, flags | O_CREAT | O_EXCL, 0o644)
        if fd < 0, errno == EEXIST {
            created = false
            fd = open(path, flags)
        }
        guard fd >= 0 else { throw errno == ELOOP ? Failure.link : Failure.unavailable }
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            close(fd)
            throw Failure.unavailable
        }
        url = destination
        descriptor = fd
        self.created = created
        self.protecting = protecting
        identity = FileID(info)
        do {
            try check()
        } catch {
            discard()
            throw error
        }
    }

    deinit { close(descriptor) }

    /// Writes `data` as the whole file, after checking again that the open file is still the one at `url` and lies
    /// outside every protected folder. `beforeWrite` runs between that check and the write (tests).
    func publish(_ data: Data, beforeWrite: () -> Void = {}) throws {
        try check()
        beforeWrite()
        let written = data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let step = pwrite(descriptor, raw.baseAddress! + offset, raw.count - offset, off_t(offset))
                if step < 0, errno == EINTR { continue }
                guard step > 0 else { return false }
                offset += step
            }
            return true
        }
        guard written, ftruncate(descriptor, off_t(data.count)) == 0, fsync(descriptor) == 0 else {
            throw Failure.unavailable
        }
        published = true
    }

    /// Removes the file this export created, when nothing was published into it. Only that file is removed: it is
    /// found where it really is, matched by identity, and unlinked through a path that may hold no link, so a
    /// folder swapped for a link meanwhile is refused rather than followed.
    func discard() {
        guard created, !published, let path = currentPath() else { return }
        var info = stat()
        if fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, FileID(info) == identity {
            unlinkat(AT_FDCWD, path, AT_SYMLINK_NOFOLLOW_ANY)
        }
    }

    private func check() throws {
        var held = stat()
        guard fstat(descriptor, &held) == 0, FileID(held) == identity, held.st_mode & S_IFMT == S_IFREG,
              let path = currentPath() else { throw Failure.unavailable }
        guard held.st_nlink == 1 else { throw Failure.link }
        guard !Self.refused(path, protecting: protecting) else { throw Failure.insideArchive }
        var named = stat()
        guard lstat(url.path, &named) == 0, FileID(named) == identity else { throw Failure.changed }
    }

    private func currentPath() -> String? {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &bytes) == 0 else { return nil }
        return bytes.withUnsafeBufferPointer { $0.baseAddress.flatMap(String.init(validatingCString:)) }
    }

    private static func refused(_ path: String, protecting: [URL]) -> Bool {
        NavigationModel.zoteroDestinationRefusal(URL(fileURLWithPath: path), protecting: protecting) != nil
            || insideProtected(folderOf: path, protecting: protecting)
    }

    /// Compares the file's folder and each folder above it with the protected folders by device and inode, so no
    /// spelling of a path can hide them. Folders are only stat'ed: the sandbox grants the file, not its folders.
    private static func insideProtected(folderOf path: String, protecting: [URL]) -> Bool {
        let protected = protecting.compactMap { folder -> FileID? in
            var info = stat()
            return stat(folder.path, &info) == 0 ? FileID(info) : nil
        }
        var folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        while true {
            var info = stat()
            if stat(folder.path, &info) == 0, protected.contains(FileID(info)) { return true }
            if folder.path == "/" { return false }
            folder.deleteLastPathComponent()
        }
    }
}
