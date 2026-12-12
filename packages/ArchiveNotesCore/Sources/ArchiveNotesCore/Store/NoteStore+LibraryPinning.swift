import Darwin
import Foundation

/// A folder inside the library, held open from the root down (W50.rc3-bound-write-notestore). Every
/// write the app's own saves make goes through `directory`'s descriptor, so a link swapped into one of
/// the folder's path components never redirects it; `NoteStore.write(in:)` rechecks the chain around it.
struct LibraryFolder: @unchecked Sendable {
    let url: URL
    /// The root first and the folder last; `names[i]` names `chain[i + 1]` inside `chain[i]`.
    fileprivate let chain: [GuardedNotesDirectory]
    fileprivate let names: [String]

    var directory: GuardedNotesDirectory { chain[chain.count - 1] }
    var name: String { url.lastPathComponent }

    /// The folder that holds this one, which must itself be below the root.
    var parent: LibraryFolder {
        precondition(chain.count > 1, "LibraryFolder: the root has no parent in the library")
        return LibraryFolder(url: url.deletingLastPathComponent(), chain: Array(chain.dropLast()),
                             names: Array(names.dropLast()))
    }
}

extension NoteStore {
    /// S-142: before an ordinary save, asset write or move, establish that `dir` is the library's own folder.
    /// Each component below the root is walked by descriptor as a real directory on the library's volume,
    /// never through a symbolic link, so a stand-in that points outside the library is refused before
    /// anything is written. `create` makes missing components, as `createDirectory` with intermediate
    /// directories did. The walk is kept open and returned, so the write that follows is made through it
    /// (W50.rc3-bound-write-notestore) rather than by path.
    @discardableResult
    func pinToLibrary(_ dir: URL, create: Bool = false) throws -> LibraryFolder {
        let rootComponents = rootURL.pathComponents
        let components = dir.pathComponents
        guard components.starts(with: rootComponents) else { throw Self.outsideLibrary(dir) }
        let names = Array(components.dropFirst(rootComponents.count))
        guard !names.contains(where: { $0 == "." || $0 == ".." || $0 == "/" }) else {
            throw Self.outsideLibrary(dir)
        }
        if create { try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true) }
        guard let path = realpath(rootURL.path, nil) else { throw Self.pinError(dir) }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        let openError = errno
        free(path)
        guard fd >= 0 else { throw Self.pinError(dir, code: openError) }
        guard let root = try? GuardedNotesDirectory(pinned: fd, device: nil) else { throw Self.pinError(dir) }
        var chain = [root]
        for name in names {
            let parent = chain[chain.count - 1]
            if create, mkdirat(parent.fd, name, 0o777) != 0, errno != EEXIST { throw Self.pinError(dir) }
            var entry = stat()
            guard fstatat(parent.fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.pinError(dir) }
            guard entry.st_mode & S_IFMT == S_IFDIR, entry.st_dev == root.info.st_dev else {
                throw Self.outsideLibrary(dir)
            }
            let child = openat(parent.fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard let held = try? GuardedNotesDirectory(pinned: child, device: root.info.st_dev),
                  NotesDiskIdentity(held.info) == NotesDiskIdentity(entry) else { throw Self.outsideLibrary(dir) }
            chain.append(held)
        }
        return LibraryFolder(url: dir, chain: chain, names: names)
    }

    /// Does the library's path still lead, component by component, to the folders `folder` holds? The
    /// root path must still resolve to the root it opened, and each folder must still be the entry of
    /// that name in its parent.
    func recheck(_ folder: LibraryFolder) throws {
        guard let path = realpath(rootURL.path, nil) else { throw Self.folderMoved(folder.url) }
        var info = stat()
        let found = lstat(path, &info) == 0
        free(path)
        guard found, NotesDiskIdentity(info) == NotesDiskIdentity(folder.chain[0].info) else {
            throw Self.folderMoved(folder.url)
        }
        for (index, name) in folder.names.enumerated() {
            do { try folder.chain[index].check(folder.chain[index + 1], at: name) }
            catch { throw Self.folderMoved(folder.url) }
        }
    }

    /// Make one change through held folders: recheck them, `mutate` by descriptor, recheck again. If a
    /// folder moved while the change was made, `undo` takes it back out of the moved folder before the
    /// refusal, so nothing lands in the folder moved aside or in whatever took its path.
    @discardableResult
    func write<T>(in folders: LibraryFolder..., do mutate: () throws -> T, undo: (T) -> Void = { _ in }) throws -> T {
        for folder in folders { try recheck(folder) }
        #if DEBUG
        for folder in folders { runLibrarySwapHook(folder.url) }
        #endif
        let result: T
        do {
            result = try mutate()
        } catch let error as GuardedError {
            throw Self.describe(error, in: folders.last?.url)
        }
        do {
            for folder in folders { try recheck(folder) }
        } catch {
            undo(result)
            throw error
        }
        return result
    }

    private static func outsideLibrary(_ dir: URL) -> StoreError {
        .writeFailed("“\(dir.lastPathComponent)” is not a folder inside this library, so Notes did not write there.")
    }

    /// The descriptor writer's refusals, in words for the app's own saves.
    private static func describe(_ error: GuardedError, in dir: URL?) -> StoreError {
        let place = dir.map { "“\($0.lastPathComponent)”" } ?? "the library"
        switch error {
        case .conflict: return .writeFailed("Something with that name is already in \(place), so Notes did not write there.")
        default: return .writeFailed("An item in \(place) is not an ordinary file, so Notes did not write there.")
        }
    }

    static func folderMoved(_ dir: URL) -> StoreError {
        .writeFailed("“\(dir.lastPathComponent)” moved or changed while Notes was writing, so Notes did not write there.")
    }

    private static func pinError(_ dir: URL, code: Int32 = errno) -> StoreError {
        .writeFailed("Cannot open “\(dir.lastPathComponent)” in the library: " + String(cString: strerror(code)))
    }
}
