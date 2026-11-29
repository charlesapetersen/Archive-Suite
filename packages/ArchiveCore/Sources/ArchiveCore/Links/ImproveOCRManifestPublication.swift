import Darwin
import Foundation

extension ImproveOCRManifest {
    public enum PublicationFailure: LocalizedError, Equatable {
        case unavailable
        case recoveryRequired(UUID)

        public var errorDescription: String? {
            switch self {
            case .unavailable: "The shared support folder or its Requests directory could not be verified."
            case .recoveryRequired(let id):
                "Request \(id.uuidString.lowercased()) may have been saved. Check the shared Requests folder before trying again."
            }
        }
    }

    // Relative syscalls keep the request in the opened support folder if path names race.
    func publish(_ data: Data, in support: URL, verify: (Int32) throws -> Void) throws {
        try ImproveOCRFlagStore(support: support).checkSuitable()
        guard let path = ImproveOCRFlagStore.resolved(support.path) else { throw PublicationFailure.unavailable }
        let root = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard root >= 0 else { throw PublicationFailure.unavailable }
        defer { close(root) }
        let rootInfo = try Self.info(root)
        var volume = statfs()
        guard fstatfs(root, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
              rootInfo.st_flags & UInt32(SF_DATALESS) == 0,
              CatalogueReadDirectory.hasPath(root, path) else { throw PublicationFailure.unavailable }
        try verify(root)
        guard CatalogueReadDirectory.hasPath(root, path) else { throw PublicationFailure.unavailable }

        if mkdirat(root, Self.folder, 0o700) != 0 && errno != EEXIST { throw PublicationFailure.unavailable }
        let requests = openat(root, Self.folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard requests >= 0 else { throw PublicationFailure.unavailable }
        defer { close(requests) }
        let directory = try Self.info(requests)
        guard directory.st_uid == geteuid(), directory.st_mode & 0o077 == 0,
              directory.st_dev == rootInfo.st_dev, directory.st_flags & UInt32(SF_DATALESS) == 0 else {
            throw PublicationFailure.unavailable
        }
        func checkDirectory() throws {
            try verify(root)
            guard CatalogueReadDirectory.hasPath(root, path),
                  CatalogueReadDirectory.hasPath(requests, path + "/" + Self.folder),
                  try Self.matches(directory, named: Self.folder, in: root) else {
                throw PublicationFailure.unavailable
            }
        }
        try checkDirectory()
        let name = requestID.uuidString.lowercased() + ".json"
        let temporary = ".tmp-" + UUID().uuidString
        let fd = openat(requests, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PublicationFailure.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var published = false
        defer { if !published { unlinkat(requests, temporary, 0) } }
        try handle.write(contentsOf: data)
        try Self.sync(fd)
        let staged = try Self.info(fd)

        try checkDirectory()
        guard try Self.matches(staged, named: temporary, in: requests) else {
            throw PublicationFailure.unavailable
        }
        guard renameatx_np(requests, temporary, requests, name, UInt32(RENAME_EXCL)) == 0 else {
            throw PublicationFailure.unavailable
        }
        published = true
        do {
            try Self.sync(requests)
            try Self.sync(root)
            try checkDirectory()
            guard try Self.matches(staged, named: name, in: requests) else {
                throw PublicationFailure.unavailable
            }
        } catch {
            throw PublicationFailure.recoveryRequired(requestID)
        }
    }

    private static func info(_ fd: Int32) throws -> stat {
        var value = stat()
        guard fstat(fd, &value) == 0 else { throw PublicationFailure.unavailable }
        return value
    }

    private static func matches(_ expected: stat, named name: String, in parent: Int32) throws -> Bool {
        var found = stat()
        guard fstatat(parent, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { throw PublicationFailure.unavailable }
        return expected.st_dev == found.st_dev && expected.st_ino == found.st_ino
            && expected.st_mode == found.st_mode && expected.st_uid == found.st_uid
            && (expected.st_mode & S_IFMT == S_IFDIR
                || (expected.st_size == found.st_size && found.st_nlink == 1
                    && expected.st_mtimespec.tv_sec == found.st_mtimespec.tv_sec
                    && expected.st_mtimespec.tv_nsec == found.st_mtimespec.tv_nsec))
    }

    private static func sync(_ fd: Int32) throws {
        if fcntl(fd, F_FULLFSYNC) == 0 { return }
        while fsync(fd) != 0 {
            guard errno == EINTR else { throw PublicationFailure.unavailable }
        }
    }
}
