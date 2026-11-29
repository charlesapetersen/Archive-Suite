import CryptoKit
import Darwin
import Foundation

/// Local identity and exact bytes of a single-linked Markdown occurrence.
public struct GuardedNoteRevision: Sendable, Equatable {
    public let value: String

    public init(info: stat, data: Data, placement: String) {
        value = NotesDiskIdentity(info).value + ":" +
            Data(SHA256.hash(data: data)).base64EncodedString() + ":" +
            NotesDiskIdentity.placement(info) + ":" + placement
    }
}

struct NotesDiskIdentity: Equatable {
    let value: String

    static func placement(_ info: stat) -> String {
        "\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
    }

    init(_ info: stat) {
        value = "\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
    }
}

/// Descriptor-relative writes keep a link exchanged into a pathname from redirecting a mutation.
final class GuardedNotesDirectory: @unchecked Sendable {
    let fd: Int32
    let info: stat

    convenience init(root: URL, expectedIdentity: String?) throws {
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        try self.init(fd: fd, device: nil, identity: expectedIdentity)
    }

    private init(fd: Int32, device: dev_t?, identity: String?) throws {
        guard fd >= 0 else { throw NoteStore.GuardedError.unsafe }
        var info = stat()
        guard fstat(fd, &info) == 0, device == nil || info.st_dev == device,
              identity == nil || NotesDiskIdentity(info).value == identity,
              info.st_flags & UInt32(SF_DATALESS) == 0 else {
            close(fd)
            throw NoteStore.GuardedError.unsafe
        }
        self.fd = fd
        self.info = info
    }

    deinit { close(fd) }

    func entry(_ name: String) throws -> stat? {
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
        if errno == ENOENT { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    func directory(_ name: String, create: Bool = false, identity: String? = nil) throws -> GuardedNotesDirectory {
        if create, mkdirat(fd, name, 0o700) != 0, errno != EEXIST { throw ioError() }
        guard let entry = try entry(name), entry.st_mode & S_IFMT == S_IFDIR,
              entry.st_dev == info.st_dev, entry.st_flags & UInt32(SF_DATALESS) == 0 else {
            throw NoteStore.GuardedError.unsafe
        }
        let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return try .init(fd: child, device: info.st_dev, identity: identity)
    }

    func check(_ child: GuardedNotesDirectory, at name: String) throws {
        guard let before = try entry(name), NotesDiskIdentity(before) == NotesDiskIdentity(child.info) else {
            throw NoteStore.GuardedError.unsafe
        }
    }

    func file<T>(_ name: String, _ body: (Int32, stat) throws -> T) throws -> T {
        guard let entry = try entry(name), entry.st_mode & S_IFMT == S_IFREG, entry.st_nlink == 1,
              entry.st_dev == info.st_dev, entry.st_flags & UInt32(SF_DATALESS) == 0 else {
            throw NoteStore.GuardedError.unsafe
        }
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw NoteStore.GuardedError.unsafe }
        defer { close(file) }
        let info = try checkedFile(file)
        guard NotesDiskIdentity(entry) == NotesDiskIdentity(info) else { throw NoteStore.GuardedError.conflict }
        return try body(file, info)
    }

    func checkedFile(_ file: Int32) throws -> stat {
        var entry = stat()
        guard fstat(file, &entry) == 0, entry.st_dev == info.st_dev, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_flags & UInt32(SF_DATALESS) == 0, entry.st_nlink == 1 else {
            throw NoteStore.GuardedError.unsafe
        }
        return entry
    }

    func read(_ file: Int32, info: stat, limit: Int) throws -> Data {
        guard info.st_size >= 0, info.st_size <= limit else { throw NoteStore.GuardedError.tooLarge }
        let data = try FileHandle(fileDescriptor: file, closeOnDealloc: false).read(upToCount: Int(info.st_size))
            ?? Data()
        let current = try checkedFile(file)
        guard data.count == info.st_size, current.st_size == info.st_size,
              current.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              current.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec else { throw NoteStore.GuardedError.conflict }
        return data
    }

    func writeNew(_ name: String, data: Data, metadataFrom source: Int32? = nil) throws {
        let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw ioError() }
        defer { close(file) }
        do {
            try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)
            if let source, fcopyfile(source, file, nil, copyfile_flags_t(COPYFILE_METADATA)) != 0 {
                throw ioError()
            }
            // COPYFILE_METADATA includes timestamps. Give the Notes index a new modification time.
            if let source {
                var old = try checkedFile(source).st_mtimespec
                var now = timespec()
                guard clock_gettime(CLOCK_REALTIME, &now) == 0 else { throw ioError() }
                if (now.tv_sec, now.tv_nsec) <= (old.tv_sec, old.tv_nsec) {
                    old.tv_sec += 1
                    now = old
                }
                guard futimens(file, [now, now]) == 0 else { throw ioError() }
            }
            guard fsync(file) == 0 else { throw ioError() }
        } catch {
            unlinkat(fd, name, 0)
            throw error
        }
    }

    func moveExclusive(_ name: String, into target: GuardedNotesDirectory, as destination: String) throws {
        guard renameatx_np(fd, name, target.fd, destination, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw NoteStore.GuardedError.conflict }
            throw ioError()
        }
    }

    /// Exchange retains the live file even if a non-cooperating replacement lands after the
    /// final comparison. Leave both versions for recovery when restoring would overwrite a
    /// subsequent change.
    func replace(_ staged: String, destination: String, original: stat, bytes: Data, limit: Int) throws {
        guard let stagedInfo = try entry(staged) else { throw NoteStore.GuardedError.conflict }
        func exchange() throws {
            guard renameatx_np(fd, staged, fd, destination, UInt32(RENAME_SWAP)) == 0 else { throw ioError() }
        }
        try exchange()
        do {
            guard let published = try entry(destination),
                  NotesDiskIdentity(published) == NotesDiskIdentity(stagedInfo),
                  let displaced = try entry(staged) else { throw NoteStore.GuardedError.uncertain }
            let matches = (try? file(staged) { fd, current in
                guard NotesDiskIdentity(current) == NotesDiskIdentity(original) else { return false }
                return try read(fd, info: current, limit: limit) == bytes
            }) == true
            if matches { return }
            guard let live = try entry(destination), let saved = try entry(staged),
                  NotesDiskIdentity(live) == NotesDiskIdentity(published),
                  NotesDiskIdentity.placement(live) == NotesDiskIdentity.placement(published),
                  NotesDiskIdentity(saved) == NotesDiskIdentity(displaced),
                  NotesDiskIdentity.placement(saved) == NotesDiskIdentity.placement(displaced)
            else { throw NoteStore.GuardedError.uncertain }
            try exchange()
        } catch {
            throw NoteStore.GuardedError.uncertain
        }
        throw NoteStore.GuardedError.conflict
    }

    func ioError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
