import Darwin
import Foundation

/// A folder the user approved (a save or open panel's choice, a library or archive root), held open from the moment
/// it is checked to the last write into it (W50.rc3-bound-write). Every write is made relative to the held
/// descriptor, one plain name at a time, never following a link and never replacing an existing entry, so a path
/// that is renamed, replaced or linked elsewhere after the check cannot send a write to another folder. Before each
/// mutation the folder is checked again: the held descriptor is still the same folder (device, inode and birth time),
/// the path the user chose still names it, every folder this one was opened through still passes the same check, and
/// the folder's real location still passes the caller's `location` rule (outside the archive, outside the library…).
/// A folder that has changed gets nothing more; an entry made in the instant the folder moved is removed again.
///
/// This is the one primitive for writes to user-approved or archive-contained destinations in ArchiveCore, the
/// Reader and Notes. A new path-based write there fails `ArchiveReader/scripts/lint-write-surface.sh` unless it is
/// allowed with its reason.
public final class ApprovedDirectory: @unchecked Sendable { // The descriptor is immutable; it is closed on release.
    /// A directory's identity. The birth time keeps a reused inode from passing for the folder that was checked.
    public struct Identity: Codable, Hashable, Sendable {
        public let device: dev_t
        public let inode: ino_t
        public let birthSeconds: Int
        public let birthNanoseconds: Int

        public init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
        }
    }

    public enum Failure: Error, Equatable {
        /// The folder moved, was replaced, or its path names something else now.
        case changed
        /// A name that is empty, `.`, `..` or contains `/` or NUL.
        case invalidName
        /// The folder, or an entry in it, is a cloud placeholder that is not on this Mac.
        case dataless
        /// A system call failed; the value is its `errno`.
        case system(Int32)
    }

    /// How the chosen path's last component is treated. A panel's choice may be a link to a folder (`follow`); a
    /// folder recorded earlier and checked again by identity is not (`refuse`).
    public enum FinalLink: Sendable { case follow, refuse }

    /// The path the folder was chosen at (or, for a folder made or opened inside one, that folder's path plus the
    /// name). Used to name what is written, never to write.
    public let url: URL
    public let identity: Identity
    /// The held descriptor, for reads relative to the folder (`fstatat`, `openat` with `O_RDONLY`). Writes go
    /// through the methods below.
    public let descriptor: Int32
    private let parent: ApprovedDirectory?
    private let name: String?
    private let finalLink: FinalLink
    private let location: (@Sendable (URL) throws -> Void)?
    private let beforeMutation: (@Sendable (String) -> Void)?

    /// Opens and checks `url`. `expected` refuses a folder whose identity is not the one recorded earlier.
    /// `location` is given the folder's real path before each mutation and throws to refuse it; it runs once here.
    /// `beforeMutation` runs with each name just before it is made, after the recheck (tests swap the folder there).
    public init(_ url: URL, finalLink: FinalLink = .follow, expected: Identity? = nil,
                location: (@Sendable (URL) throws -> Void)? = nil,
                beforeMutation: (@Sendable (String) -> Void)? = nil) throws {
        guard url.isFileURL else { throw Failure.system(EINVAL) }
        var flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
        if finalLink == .refuse { flags |= O_NOFOLLOW }
        let fd = Darwin.open(url.path, flags)
        guard fd >= 0 else { throw Failure.system(errno) }
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            let code = errno
            close(fd)
            throw Failure.system(code)
        }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else {
            close(fd)
            throw Failure.dataless
        }
        guard expected == nil || Identity(info) == expected else {
            close(fd)
            throw Failure.changed
        }
        self.url = url
        identity = Identity(info)
        descriptor = fd
        parent = nil
        name = nil
        self.finalLink = finalLink
        self.location = location
        self.beforeMutation = beforeMutation
        try verify()
    }

    /// Creates and holds a new user-approved folder at `url` without opening its parent. This is the save-panel
    /// case where the extension covers the new chosen folder but not its sibling or parent (W50.rc3-reader-s262).
    /// The folder is created exclusively and is removed again if its initial identity or location check fails.
    public static func makeDirectory(at url: URL, mode: mode_t = 0o755,
                                     location: (@Sendable (URL) throws -> Void)? = nil) throws -> ApprovedDirectory? {
        guard url.isFileURL else { throw Failure.system(EINVAL) }
#if DEBUG
        ParentSwap.fire(at: url)
#endif
        guard mkdir(url.path, mode) == 0 else {
            if errno == EEXIST { return nil }
            throw Failure.system(errno)
        }
        var created = stat()
        guard stat(url.path, &created) == 0 else {
            removeCreatedDirectory(at: url, expected: nil)
            throw Failure.system(errno)
        }
        let identity = Identity(created)
        do {
            return try ApprovedDirectory(url, finalLink: .refuse, expected: identity, location: location)
        } catch {
            removeCreatedDirectory(at: url, expected: identity)
            throw error
        }
    }

    private init(child fd: Int32, named name: String, in parent: ApprovedDirectory) throws {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            let code = errno
            close(fd)
            throw Failure.system(code == 0 ? ENOTDIR : code)
        }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else {
            close(fd)
            throw Failure.dataless
        }
        url = parent.url.appendingPathComponent(name, isDirectory: true)
        identity = Identity(info)
        descriptor = fd
        self.parent = parent
        self.name = name
        finalLink = .refuse
        location = parent.location
        beforeMutation = parent.beforeMutation
        try verify()
    }

    deinit { close(descriptor) }

    // MARK: - Checks

    /// The held folder is still the one checked, it is still at the chosen path (or, inside another, still that
    /// folder's entry by this name), and its real location still passes the `location` rule.
    public func verify() throws { try verify(location: true) }

    /// The location rule runs once, for the folder about to be written: its real path lies under every folder above
    /// it, so walking it covers them, and a rule that looks for markers (Notes) also sees a folder put inside.
    private func verify(location runLocation: Bool) throws {
        try parent?.verify(location: false)
        var held = stat()
        guard fstat(descriptor, &held) == 0, Identity(held) == identity else { throw Failure.changed }
        // The location rule first: where the folder really is gives the more specific refusal.
        if runLocation, let location {
            var there = stat()
            guard let current = currentPath(), stat(current.path, &there) == 0, Identity(there) == identity else {
                throw Failure.changed
            }
            try location(current)
        }
        var named = stat()
        if let parent, let name {
            guard fstatat(parent.descriptor, name, &named, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.changed }
        } else {
            let found = finalLink == .follow ? stat(url.path, &named) : lstat(url.path, &named)
            guard found == 0 else { throw Failure.changed }
        }
        guard Identity(named) == identity else { throw Failure.changed }
    }

    /// Where the held folder really is now.
    public func currentPath() -> URL? {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &bytes) == 0,
              let path = bytes.withUnsafeBufferPointer({ $0.baseAddress.flatMap(String.init(validatingCString:)) })
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Removes this newly-created root, only while the chosen path still names its held folder. The path is used only
    /// for the final `rmdir`: all contents are removed through the held descriptor, and a changed/replaced path is
    /// left alone.
    public func removeSelf() {
        var named = stat()
        guard lstat(url.path, &named) == 0, Identity(named) == identity else { return }
        let copy = dup(descriptor)
        guard copy >= 0 else { return }
        Self.removeContents(of: copy)
        var stillNamed = stat()
        guard lstat(url.path, &stillNamed) == 0, Identity(stillNamed) == identity else { return }
        _ = rmdir(url.path)
    }

    /// The entry `name` here, not following a link; nil when there is none.
    public func entry(_ name: String) throws -> stat? {
        try Self.check(name)
        var info = stat()
        if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
        if errno == ENOENT { return nil }
        throw Failure.system(errno)
    }

    /// `name` here is the directory `child` holds, not a link or another item put in its place.
    public func holds(_ child: ApprovedDirectory, at name: String) -> Bool {
        guard let info = try? entry(name) else { return false }
        return Identity(info) == child.identity
    }

    /// One plain name, never a path or a step up.
    public static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private static func check(_ name: String) throws {
        guard validName(name) else { throw Failure.invalidName }
    }

    private func aboutToMake(_ name: String) throws {
        try Self.check(name)
        try verify()
        beforeMutation?(name)
#if DEBUG
        ParentSwap.fire(at: url)
#endif
    }

#if DEBUG
    /// The shared swap regression (W50.rc3-bound-write). During `body`, the first time any `ApprovedDirectory` is about
    /// to make an entry in `chosen` or a folder inside it, `swap` runs once: the test renames the chosen folder away and
    /// puts another folder, or a link into a protected one, at its path. That is the window each S-142…S-201 fix closed:
    /// the check has passed and the write is next. Every site moved onto the primitive is tested through this one seam,
    /// and nothing may land in the replacement or the folder moved aside. Returns whether the swap ran. Concurrent tests
    /// do not interfere, as each swap matches only its own `chosen` path.
    @discardableResult
    public static func withParentSwapForTesting(chosen: URL, swap: @escaping @Sendable () -> Void,
                                                _ body: () throws -> Void) rethrows -> Bool {
        let pending = ParentSwap(chosen: chosen, swap: swap)
        ParentSwap.register(pending)
        defer { ParentSwap.unregister(pending) }
        try body()
        return pending.didFire
    }

    private final class ParentSwap: @unchecked Sendable { // `fired` and `active` are guarded by `lock`.
        private static let lock = NSLock()
        nonisolated(unsafe) private static var active: [ObjectIdentifier: ParentSwap] = [:]
        let chosen: String
        let swap: @Sendable () -> Void
        var fired = false
        var didFire: Bool { Self.lock.withLock { fired } }

        init(chosen: URL, swap: @escaping @Sendable () -> Void) {
            self.chosen = chosen.standardizedFileURL.path
            self.swap = swap
        }

        static func register(_ pending: ParentSwap) { lock.withLock { active[ObjectIdentifier(pending)] = pending } }
        static func unregister(_ pending: ParentSwap) { lock.withLock { active[ObjectIdentifier(pending)] = nil } }

        static func fire(at folder: URL) {
            let path = folder.standardizedFileURL.path
            let due: [ParentSwap] = lock.withLock {
                let matching = active.values.filter { !$0.fired && (path == $0.chosen || path.hasPrefix($0.chosen + "/")) }
                matching.forEach { $0.fired = true }
                return matching
            }
            due.forEach { $0.swap() }
        }
    }
#endif

    /// The folder moved in the moment `name` was made: remove what was just made, only while it is still that entry.
    private func confirmMade(_ name: String, made: stat, directory: Bool) throws {
        do {
            try verify()
        } catch {
            removeEntry(name, expected: Identity(made), directory: directory)
            throw error
        }
    }

    // MARK: - Writes

    /// Creates the new file `name` here and returns it open for writing; the caller writes, `fsync`s and closes it.
    /// Nil when the name is taken. Nothing is ever replaced.
    public func openNewFile(named name: String, mode: mode_t = 0o644) throws -> Int32? {
        try aboutToMake(name)
        let file = openat(descriptor, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        if file < 0 {
            if errno == EEXIST { return nil }
            throw Failure.system(errno)
        }
        var made = stat()
        guard fstat(file, &made) == 0 else {
            // Not reachable for a descriptor just opened; without its identity nothing can be removed safely.
            let code = errno
            close(file)
            throw Failure.system(code)
        }
        do {
            try confirmMade(name, made: made, directory: false)
        } catch {
            close(file)
            throw error
        }
        return file
    }

    /// Writes `data` to the new file `name` here and syncs it. False when the name is taken; nothing is ever
    /// replaced. A write that fails partway removes the partial file.
    @discardableResult
    public func createFile(named name: String, data: Data, mode: mode_t = 0o644) throws -> Bool {
        guard let file = try openNewFile(named: name, mode: mode) else { return false }
        defer { close(file) }
        do {
            try Self.writeAll(data, to: file)
            guard fsync(file) == 0 else { throw Failure.system(errno) }
            // The folder moved while the bytes were written: remove the file rather than report it at a stale path.
            var made = stat()
            guard fstat(file, &made) == 0 else { throw Failure.system(errno) }
            try confirmMade(name, made: made, directory: false)
        } catch {
            removeEntry(name, matching: file)
            throw error
        }
        return true
    }

    /// Makes the new, empty folder `name` here and holds it. Nil when the name is taken.
    public func makeDirectory(named name: String, mode: mode_t = 0o755) throws -> ApprovedDirectory? {
        try aboutToMake(name)
        guard mkdirat(descriptor, name, mode) == 0 else {
            if errno == EEXIST { return nil }
            throw Failure.system(errno)
        }
        guard let made = try entry(name) else { throw Failure.changed }
        try confirmMade(name, made: made, directory: true)
        do {
            let held = try child(named: name)
            guard held.identity == Identity(made) else { throw Failure.changed }
            return held
        } catch {
            // Moved (or replaced) between the check above and holding it: remove the folder just made, if it is still
            // the one made and still empty.
            removeEntry(name, expected: Identity(made), directory: true)
            throw error
        }
    }

    /// The folder `name` here, made if missing. An existing entry must be a real folder, never a link.
    public func subdirectory(named name: String, mode: mode_t = 0o755) throws -> ApprovedDirectory {
        if let made = try makeDirectory(named: name, mode: mode) { return made }
        return try child(named: name)
    }

    /// Holds the existing folder `name` here, not following a link.
    public func child(named name: String) throws -> ApprovedDirectory {
        try Self.check(name)
        let fd = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.system(errno) }
        return try ApprovedDirectory(child: fd, named: name, in: self)
    }

    /// Gives the entry `name` here the name `destination` in `target`, without replacing anything. Both folders are
    /// checked first, and the entry must still be `expected` when given. False when `destination` is taken.
    public func moveExclusive(_ name: String, expected: Identity? = nil, to target: ApprovedDirectory,
                              as destination: String) throws -> Bool {
        try Self.check(name)
        try verify()
        if target !== self { try target.verify() }
        try target.aboutToMake(destination)
        if let expected {
            guard let current = try entry(name), Identity(current) == expected else { throw Failure.changed }
        }
        guard renameatx_np(descriptor, name, target.descriptor, destination, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { return false }
            throw Failure.system(errno)
        }
        return true
    }

    /// Removes the file `name` here, only while it is still the file `descriptor` holds open.
    public func removeEntry(_ name: String, matching file: Int32) {
        var held = stat()
        guard fstat(file, &held) == 0 else { return }
        removeEntry(name, expected: Identity(held))
    }

    /// Removes the entry `name` here (an empty folder when `directory`), only while it is still `expected`.
    public func removeEntry(_ name: String, expected: Identity, directory: Bool = false) {
        var now = stat()
        guard Self.validName(name), fstatat(descriptor, name, &now, AT_SYMLINK_NOFOLLOW) == 0,
              Identity(now) == expected else { return }
        unlinkat(descriptor, name, directory ? AT_REMOVEDIR : 0)
    }

    /// Removes `name` here and everything under it, through descriptors only: a link inside is removed, never
    /// followed. Nothing is removed unless `name` opens as the folder `expected`.
    public func removeTree(_ name: String, expected: Identity) {
        guard Self.validName(name) else { return }
        let fd = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        var info = stat()
        guard fstat(fd, &info) == 0, Identity(info) == expected else {
            close(fd)
            return
        }
        Self.removeContents(of: fd)
        unlinkat(descriptor, name, AT_REMOVEDIR)
    }

    /// Takes ownership of `fd` and closes it.
    private static func removeContents(of fd: Int32) {
        guard let directory = fdopendir(fd) else {
            close(fd)
            return
        }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let child = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if child != ".", child != ".." { names.append(child) }
        }
        let parent = dirfd(directory)
        for child in names {
            let sub = openat(parent, child, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if sub >= 0 {
                removeContents(of: sub)
                unlinkat(parent, child, AT_REMOVEDIR)
            } else {
                unlinkat(parent, child, 0)
            }
        }
    }

    private static func removeCreatedDirectory(at url: URL, expected: Identity?) {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        var info = stat()
        guard fstat(fd, &info) == 0, expected == nil || Identity(info) == expected else {
            close(fd)
            return
        }
        removeContents(of: fd)
        var stillThere = stat()
        guard lstat(url.path, &stillThere) == 0, Identity(stillThere) == Identity(info) else { return }
        _ = rmdir(url.path)
    }

    /// Writes every byte of `data` to `file` at its current offset.
    public static func writeAll(_ data: Data, to file: Int32) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let step = Darwin.write(file, raw.baseAddress! + offset, raw.count - offset)
                if step < 0, errno == EINTR { continue }
                guard step > 0 else { throw Failure.system(step < 0 ? errno : EIO) }
                offset += step
            }
        }
    }
}
