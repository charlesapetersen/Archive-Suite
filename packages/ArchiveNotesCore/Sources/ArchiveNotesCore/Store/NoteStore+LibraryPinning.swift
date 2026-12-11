import Darwin
import Foundation

extension NoteStore {
    /// S-142: before an ordinary save, asset write or move, establish that `dir` is the library's own folder.
    /// Each component below the root is walked by descriptor as a real directory on the library's volume,
    /// never through a symbolic link, so a stand-in that points outside the library is refused before
    /// anything is written. `create` makes missing components, as `createDirectory` with intermediate
    /// directories did. The guarded external writes (`NoteStore+GuardedWrites`) also hold the descriptors
    /// through the write; this check is for the app's own saves.
    func pinToLibrary(_ dir: URL, create: Bool = false) throws {
        let rootComponents = rootURL.pathComponents
        let components = dir.pathComponents
        guard components.starts(with: rootComponents) else { throw Self.outsideLibrary(dir) }
        let names = components.dropFirst(rootComponents.count)
        guard !names.contains(where: { $0 == "." || $0 == ".." || $0 == "/" }) else {
            throw Self.outsideLibrary(dir)
        }
        if create { try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true) }
        guard let path = realpath(rootURL.path, nil) else { throw Self.pinError(dir) }
        var fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        let openError = errno
        free(path)
        guard fd >= 0 else { throw Self.pinError(dir, code: openError) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Self.pinError(dir) }
        let device = info.st_dev
        for name in names {
            if create, mkdirat(fd, name, 0o777) != 0, errno != EEXIST { throw Self.pinError(dir) }
            var entry = stat()
            guard fstatat(fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.pinError(dir) }
            guard entry.st_mode & S_IFMT == S_IFDIR, entry.st_dev == device else { throw Self.outsideLibrary(dir) }
            let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0 else { throw Self.outsideLibrary(dir) }
            close(fd)
            fd = child
        }
    }

    private static func outsideLibrary(_ dir: URL) -> StoreError {
        .writeFailed("“\(dir.lastPathComponent)” is not a folder inside this library, so Notes did not write there.")
    }

    private static func pinError(_ dir: URL, code: Int32 = errno) -> StoreError {
        .writeFailed("Cannot open “\(dir.lastPathComponent)” in the library: " + String(cString: strerror(code)))
    }
}
