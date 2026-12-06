import Darwin
import Foundation

/// Owns the destination directory lock for a command. Every output directory is opened relative
/// to that root, with symlinks, mounted subtrees, placeholders and foreign write access refused.
final class MigrationDestination {
    let url: URL
    let identity: CatalogueReadDirectory.Identity
    private let descriptor: Int32
    private let lock: Int32
    private let lockPath: String

    init(_ argument: String, state: String, inventory: MigrationInventory, create: Bool) throws {
        let requested = URL(fileURLWithPath: argument).standardizedFileURL
        let parent = try MigrationFiles.canonicalDirectory(requested.deletingLastPathComponent().path)
        let name = requested.lastPathComponent
        guard MigrationFiles.relativePath(name), !name.contains("/") else {
            throw MigrationError.invalid("Choose a derived archive directory below an existing parent.")
        }
        let root = URL(fileURLWithPath: parent, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        let state = try MigrationFiles.canonicalDirectory(state)
        let inputs = [state, inventory.primary, inventory.originals].compactMap { $0 }
        if let metadata = inventory.presetMetadata {
            try MigrationFiles.requirePathDisjoint([root.path, metadata.path])
        }
        let protected = MigrationFiles.protectedArchivePaths
        let attached = protected.compactMap { try? MigrationFiles.canonicalDirectory($0) }
        try MigrationFiles.requirePathDisjoint([root.path] + inputs)
        for path in protected + attached { try MigrationFiles.requirePathDisjoint([root.path, path]) }
        let stateIdentity = try MigrationFiles.reader.withRoot(URL(fileURLWithPath: state, isDirectory: true)) {
            CatalogueReadDirectory.Identity($0.info)
        }
        let claim = ".archivesuite-migration-" + MigrationFiles.digest(try MigrationFiles.json(stateIdentity)) + ".lock"

        var opened: Int32 = -1
        var locked: Int32 = -1
        defer {
            if opened >= 0 { close(opened) }
            if locked >= 0 { close(locked) }
        }
        identity = try MigrationFiles.reader.withRoot(URL(fileURLWithPath: parent, isDirectory: true)) { parent in
            try MigrationFiles.requireOutside(parent.path, protected: inputs + attached)
            try Self.requireLocal(parent.descriptor)
            if create { try Self.makeDirectory(name, in: parent.descriptor) }
            opened = openat(parent.descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard opened >= 0 else { throw Self.io("open derived archive") }
            let info = try Self.checkedDirectory(opened, path: root.path)
            guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
                throw MigrationError.invalid("Another command holds the derived archive directory.")
            }
            try MigrationFiles.requireDisjoint([root.path] + inputs)
            for path in attached { try MigrationFiles.requireDisjoint([root.path, path]) }
            if create {
                let names = try MigrationFiles.entries(in: opened)
                guard names.isEmpty || names == [claim] else {
                    throw MigrationError.invalid("The derived archive must be new or empty before the first import.")
                }
                if names.isEmpty {
                    locked = openat(opened, claim, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
                    guard locked >= 0 else { throw Self.io("claim derived archive") }
                }
            }
            if locked < 0 {
                locked = openat(opened, claim, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            }
            var lockInfo = stat()
            guard locked >= 0, fstat(locked, &lockInfo) == 0, MigrationFiles.kind(lockInfo) == S_IFREG,
                  lockInfo.st_uid == geteuid(), lockInfo.st_nlink == 1, lockInfo.st_size == 0,
                  lockInfo.st_mode & 0o077 == 0, flock(locked, LOCK_EX | LOCK_NB) == 0 else {
                throw MigrationError.invalid("The derived archive belongs to another migration or is already locked.")
            }
            if create, fsync(opened) != 0 || fsync(parent.descriptor) != 0 {
                throw Self.io("flush derived archive claim")
            }
            // CataloguePairFiler may need to flock the archive root itself for a top-level PDF.
            guard flock(opened, LOCK_UN) == 0 else { throw Self.io("release derived archive directory lock") }
            return .init(info)
        }
        descriptor = opened
        opened = -1
        lock = locked
        locked = -1
        lockPath = root.path + "/" + claim
        url = root
    }

    deinit {
        close(lock)
        close(descriptor)
    }

    func withDirectory<T>(_ components: [String] = [], create: Bool = false,
                          _ body: (CatalogueReadDirectory.Entry) throws -> T) throws -> T {
        let info = try Self.checkedDirectory(descriptor, path: url.path)
        guard identity == .init(info), CatalogueReadDirectory.hasPath(lock, lockPath) else {
            throw MigrationError.invalid("The derived archive or its migration claim moved.")
        }
        let root = CatalogueReadDirectory.Entry(descriptor: descriptor, path: url.path, info: info)
        let value = try Self.withDirectory(components[...], in: root, create: create, body)
        guard identity == .init(try Self.checkedDirectory(descriptor, path: url.path)),
              CatalogueReadDirectory.hasPath(lock, lockPath) else {
            throw MigrationError.invalid("The derived archive or its migration claim moved.")
        }
        return value
    }

    private static func withDirectory<T>(_ components: ArraySlice<String>, in parent: CatalogueReadDirectory.Entry,
                                         create: Bool, _ body: (CatalogueReadDirectory.Entry) throws -> T) throws -> T {
        guard let name = components.first else { return try body(parent) }
        guard MigrationFiles.relativePath(name), !name.contains("/") else {
            throw MigrationError.invalid("An output path component is unsafe.")
        }
        _ = try checkedDirectory(parent.descriptor, path: parent.path)
        if create { try makeDirectory(name, in: parent.descriptor) }
        return try MigrationFiles.reader.withParent([name][...], in: parent) { child in
            _ = try checkedDirectory(child.descriptor, path: child.path)
            if create, fsync(parent.descriptor) != 0 { throw io("flush derived folder name") }
            return try withDirectory(components.dropFirst(), in: child, create: create, body)
        }
    }

    private static func checkedDirectory(_ fd: Int32, path: String) throws -> stat {
        try requireLocal(fd)
        var info = stat()
        guard fstat(fd, &info) == 0, MigrationFiles.kind(info) == S_IFDIR, info.st_uid == geteuid(),
              info.st_mode & 0o022 == 0, !MigrationFiles.isOffline(info),
              CatalogueReadDirectory.hasPath(fd, path) else {
            throw MigrationError.invalid("Choose a local directory you own without group or public write access: \(path)")
        }
        return info
    }

    private static func requireLocal(_ fd: Int32) throws {
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
            throw CatalogueWriter.Failure.unsupportedVolume
        }
    }

    private static func makeDirectory(_ name: String, in parent: Int32) throws {
        if mkdirat(parent, name, 0o700) != 0, errno != EEXIST { throw io("create derived folder") }
    }

    private static func io(_ operation: String) -> MigrationError {
        .invalid("Could not \(operation): \(String(cString: strerror(errno))).")
    }
}
