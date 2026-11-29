import Darwin
import Foundation

struct FileVersion: Equatable, Codable, Sendable {
    let device: Int32
    let inode: UInt64
    let bornSeconds: Int
    let bornNanos: Int
    let modifiedSeconds: Int
    let modifiedNanos: Int
    let changedSeconds: Int
    let changedNanos: Int
    let size: Int64

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        bornSeconds = info.st_birthtimespec.tv_sec
        bornNanos = info.st_birthtimespec.tv_nsec
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
        size = info.st_size
    }

    var identity: String { "\(device):\(inode):\(bornSeconds):\(bornNanos)" }

    var stamp: String {
        "\(identity):\(modifiedSeconds):\(modifiedNanos):\(changedSeconds):\(changedNanos):\(size)"
    }
}

enum LocalFiles {
    static func info(_ fd: Int32) throws -> stat {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw ReadFailure.unavailable }
        return info
    }

    static func path(_ fd: Int32) throws -> String {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &bytes) == 0, let end = bytes.firstIndex(of: 0),
              let value = String(bytes: bytes[..<end].map { UInt8(bitPattern: $0) }, encoding: .utf8) else {
            throw ReadFailure.unavailable
        }
        return value
    }

    static func components(_ relative: String) throws -> [String] {
        let parts = relative.components(separatedBy: "/")
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
            throw ReadFailure.invalidRequest
        }
        return parts
    }

    static func contains(_ parent: String, _ child: String) -> Bool {
        child.utf8.elementsEqual(parent.utf8) || child.utf8.starts(with: (parent + "/").utf8)
    }

    static func protected(_ path: String) -> Bool {
        let folded = path.folding(options: [.caseInsensitive], locale: nil)
        return ["/library/containers", "/library/group containers"].contains {
            folded.hasSuffix($0) || folded.contains($0 + "/")
        }
    }

    static func read(_ fd: Int32, limit: Int) throws -> Data {
        let before = FileVersion(try info(fd))
        guard before.size >= 0, before.size <= limit else { throw ReadFailure.tooLarge }
        var data = Data(count: Int(before.size))
        try data.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let length = pread(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, off_t(offset))
                if length < 0 && errno == EINTR { continue }
                guard length > 0 else { throw ReadFailure.unavailable }
                offset += length
            }
        }
        guard try FileVersion(info(fd)) == before else { throw ReadFailure.unavailable }
        return data
    }

    static func entries(_ fd: Int32) throws -> [String] {
        let handle = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard handle >= 0 else { throw ReadFailure.unavailable }
        guard let directory = fdopendir(handle) else {
            close(handle)
            throw ReadFailure.unavailable
        }
        defer { closedir(directory) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                guard errno == 0 else { throw ReadFailure.unavailable }
                return names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(validatingCString: $0)
                }
            }
            guard let name else { throw ReadFailure.unavailable }
            if name != "." && name != ".." { names.append(name) }
        }
    }
}

/// A read-only directory capability pinned to the owner's exact local occurrence.
struct LocalRoot: Sendable {
    let path: String
    let identity: String

    init(path: String) throws {
        guard path.hasPrefix("/"), path != "/", !path.contains("\0") else { throw ReadFailure.invalidRequest }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd) }
        let canonical = try LocalFiles.path(fd)
        guard !LocalFiles.protected(canonical) else { throw ReadFailure.unavailable }
        let info = try LocalFiles.info(fd)
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else { throw ReadFailure.unavailable }
        self.path = canonical
        identity = FileVersion(info).identity
    }

    func withRoot<T>(_ body: (Int32) throws -> T) throws -> T {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd) }
        guard try FileVersion(LocalFiles.info(fd)).identity == identity else { throw ReadFailure.unavailable }
        let result = try body(fd)
        guard try LocalFiles.path(fd).utf8.elementsEqual(path.utf8) else { throw ReadFailure.unavailable }
        return result
    }

    func withEntry<T>(_ relative: String, directory: Bool = false,
                      _ body: (Int32, stat) throws -> T) throws -> T {
        let parts = try LocalFiles.components(relative)
        return try withRoot { root in
            let device = try LocalFiles.info(root).st_dev
            var parent = root
            defer { if parent != root { close(parent) } }
            for (index, part) in parts.enumerated() {
                let isDirectory = directory || index < parts.count - 1
                let flags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | (isDirectory ? O_DIRECTORY : 0)
                var before = stat()
                if fstatat(parent, part, &before, AT_SYMLINK_NOFOLLOW) != 0 {
                    if errno == ENOENT || errno == ENOTDIR { throw ReadFailure.notFound }
                    throw ReadFailure.unavailable
                }
                let expected = isDirectory ? S_IFDIR : S_IFREG
                guard before.st_mode & S_IFMT == expected, before.st_dev == device,
                      before.st_flags & UInt32(SF_DATALESS) == 0, isDirectory || before.st_nlink == 1
                else { throw ReadFailure.notFound }
                let child = openat(parent, part, flags)
                guard child >= 0 else {
                    if errno == ENOENT || errno == ELOOP || errno == ENOTDIR { throw ReadFailure.notFound }
                    throw ReadFailure.unavailable
                }
                if parent != root { close(parent) }
                parent = child
                let entry = try LocalFiles.info(child)
                guard FileVersion(entry).identity == FileVersion(before).identity,
                      entry.st_dev == device, entry.st_flags & UInt32(SF_DATALESS) == 0,
                      entry.st_mode & S_IFMT == expected,
                      isDirectory || entry.st_nlink == 1 else { throw ReadFailure.notFound }
            }
            return try body(parent, LocalFiles.info(parent))
        }
    }

    func read(_ relative: String, limit: Int) throws -> Data {
        try withEntry(relative) { fd, _ in try LocalFiles.read(fd, limit: limit) }
    }
}
