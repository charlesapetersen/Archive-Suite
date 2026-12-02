import CryptoKit
import Darwin
import Foundation

enum MigrationError: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self { case .invalid(let message): message }
    }
}

enum MigrationFiles {
    static var protectedArchivePaths: [String] {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/Google Drive", isDirectory: true)
        return ["Archival Photos", "Archival Photos JPEGS"].map { drive.appendingPathComponent($0).path }
    }

    static func canonicalDirectory(_ path: String) throws -> String {
        guard let resolved = realpath(path, nil) else { throw MigrationError.invalid("Cannot resolve directory: \(path)") }
        defer { free(resolved) }
        let canonical = String(cString: resolved)
        var info = stat()
        guard lstat(canonical, &info) == 0, kind(info) == S_IFDIR else {
            throw MigrationError.invalid("Expected a directory: \(path)")
        }
        return canonical
    }

    static func requirePathDisjoint(_ paths: [String]) throws {
        for index in paths.indices {
            let path = paths[index].lowercased()
            let prefix = path == "/" ? path : path + "/"
            for other in paths.indices where other != index {
                let candidate = paths[other].lowercased()
                guard candidate != path, !candidate.hasPrefix(prefix) else {
                    throw MigrationError.invalid("Source, originals, state and destination must be separate directory trees.")
                }
            }
        }
    }

    private static func ancestorIdentities(_ path: String) throws -> [String] {
        var result: [String] = []
        var current = path
        while true {
            var info = stat()
            guard stat(current, &info) == 0 else { throw MigrationError.invalid("Cannot inspect \(current)") }
            result.append("\(info.st_dev):\(info.st_ino)")
            if current == "/" { return result }
            current = (current as NSString).deletingLastPathComponent
        }
    }

    static func requireOutside(_ parent: String, protected roots: [String]) throws {
        let ancestors = Set(try ancestorIdentities(parent))
        for root in roots where try ancestors.contains(ancestorIdentities(root)[0]) {
            throw MigrationError.invalid("The output parent is inside a source, state, or protected directory.")
        }
    }

    static func requireDisjoint(_ paths: [String]) throws {
        try requirePathDisjoint(paths)
        let identities = try paths.map(ancestorIdentities)
        for index in paths.indices {
            for other in paths.indices where other != index {
                if identities[other].contains(identities[index][0]) {
                    throw MigrationError.invalid("Source, originals, state and destination must be separate directory trees.")
                }
            }
        }
    }

    static func kind(_ info: stat) -> mode_t { info.st_mode & S_IFMT }

    static func isOffline(_ info: stat) -> Bool { info.st_flags & UInt32(SF_DATALESS) != 0 }

    static func sameFile(_ first: stat, _ second: stat) -> Bool {
        first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    static func unchanged(_ first: stat, _ second: stat) -> Bool {
        sameFile(first, second) && first.st_size == second.st_size
            && first.st_mtimespec.tv_sec == second.st_mtimespec.tv_sec
            && first.st_mtimespec.tv_nsec == second.st_mtimespec.tv_nsec
            && first.st_ctimespec.tv_sec == second.st_ctimespec.tv_sec
            && first.st_ctimespec.tv_nsec == second.st_ctimespec.tv_nsec
            && first.st_nlink == second.st_nlink && !isOffline(second)
    }

    static func digest(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func relativePath(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\\") && !path.utf8.contains(0) &&
        path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func statAt(_ descriptor: Int32, _ name: String) -> stat? {
        var info = stat()
        return fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? info : nil
    }

    static func entries(in descriptor: Int32) throws -> [String] {
        let copy = openat(descriptor, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard copy >= 0 else { throw MigrationError.invalid("Cannot read directory.") }
        guard let directory = fdopendir(copy) else {
            close(copy)
            throw MigrationError.invalid("Cannot read directory.")
        }
        defer { closedir(directory) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { throw MigrationError.invalid("Directory listing is incomplete.") }
                return names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }
            guard let name else { throw MigrationError.invalid("Directory contains a filename that is not UTF-8.") }
            if name != "." && name != ".." { names.append(name) }
        }
    }

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static let reader = CatalogueReadDirectory(isDataless: isOffline, staysOnRootVolume: true)
}
