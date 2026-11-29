import ArchiveCore
import Darwin
import Foundation

struct Visibility: Sendable {
    struct Exclusion: Equatable, Codable, Sendable {
        let path: String
        let identity: String
    }

    let grant: Grant
    let root: LocalRoot
    let exclusions: [Exclusion]

    init(_ grant: Grant, in configuration: Configuration) throws {
        self.grant = grant
        let root = try grant.root()
        self.root = root
        let rootPath = root.path
        var exclusions: [Exclusion] = []
        for other in configuration.grants where Self.overlap(rootPath, other.input.path) {
            let otherRoot = try other.root()
            if other.input.excluded {
                exclusions.append(Exclusion(path: otherRoot.path, identity: otherRoot.identity))
                continue
            }
            let extra = configuration.selects(other) ? configuration.desktop?.excludePaths ?? [] : []
            for path in other.input.excludePaths + extra {
                let exclusion = try otherRoot.withEntry(path, directory: true) { fd, info in
                    Exclusion(path: try LocalFiles.path(fd), identity: FileVersion(info).identity)
                }
                if Self.overlap(rootPath, exclusion.path) { exclusions.append(exclusion) }
            }
        }
        guard !exclusions.contains(where: { LocalFiles.contains($0.path, rootPath) || $0.identity == root.identity })
        else { throw ReadFailure.notFound }
        self.exclusions = exclusions
    }

    static func overlap(_ a: String, _ b: String) -> Bool {
        LocalFiles.contains(a, b) || LocalFiles.contains(b, a)
    }

    func allows(_ relative: String) -> Bool {
        (try? LocalFiles.components(relative)) != nil
            && !LocalFiles.protected(root.path + "/" + relative)
            && !exclusions.contains { LocalFiles.contains($0.path, root.path + "/" + relative) }
    }

    func allowsTree(_ relative: String) throws -> Bool {
        guard allows(relative) else { return false }
        let parts = try LocalFiles.components(relative)
        // An existing ancestor supplies the filesystem's spelling (e.g. Trash versus trash).
        for depth in stride(from: parts.count, through: 1, by: -1) {
            let prefix = parts.prefix(depth).joined(separator: "/")
            if let actual = try? root.withEntry(prefix, directory: true, { fd, _ in try LocalFiles.path(fd) }) {
                let path = ([actual] + parts.dropFirst(depth)).joined(separator: "/")
                return !exclusions.contains { Self.overlap(path, $0.path) }
            }
        }
        return !exclusions.contains { Self.overlap(root.path + "/" + relative, $0.path) }
    }

    func withFile<T>(_ relative: String, _ body: (Int32, stat) throws -> T) throws -> T {
        guard allows(relative) else { throw ReadFailure.notFound }
        return try checked(relative, directory: false, body)
    }

    func withDirectory<T>(_ relative: String, _ body: (Int32, stat) throws -> T) throws -> T {
        guard allows(relative) else { throw ReadFailure.notFound }
        return try checked(relative, directory: true, body)
    }

    private func checked<T>(_ relative: String, directory: Bool,
                            _ body: (Int32, stat) throws -> T) throws -> T {
        try root.withEntry(relative, directory: directory) { fd, info in
            let path = try LocalFiles.path(fd)
            guard LocalFiles.contains(root.path, path), !LocalFiles.protected(path),
                  !exclusions.contains(where: { LocalFiles.contains($0.path, path)
                      || $0.identity == FileVersion(info).identity }) else { throw ReadFailure.notFound }
            return try body(fd, info)
        }
    }

    func optionalData(_ relative: String, limit: Int) throws -> Data? {
        do {
            return try withFile(relative) { fd, _ in try LocalFiles.read(fd, limit: limit) }
        } catch ReadFailure.notFound {
            return nil
        }
    }
}

struct PDFOccurrence {
    let relative: String
    let version: FileVersion
}

struct ArchiveInventory {
    let visibility: Visibility
    var pdfs: [PDFOccurrence] = []
    var complete = true

    init(_ visibility: Visibility) throws {
        self.visibility = visibility
        try CorpusWalker.withDatalessMaterializationDisabled {
            try visibility.root.withRoot { fd in
                try walk(fd, prefix: "", device: LocalFiles.info(fd).st_dev)
            }
        }
    }

    static func admits(_ relative: String) -> Bool {
        relative.lowercased().hasSuffix(".pdf") && admitsParent(of: relative)
    }

    static func admitsParent(of relative: String) -> Bool {
        guard let parts = try? LocalFiles.components(relative) else { return false }
        var parent = URL(fileURLWithPath: "/", isDirectory: true)
        for component in parts.dropLast() {
            parent.appendPathComponent(component, isDirectory: true)
            if stopsAtDirectory(parent) { return false }
        }
        return true
    }

    private static func stopsAtDirectory(_ directory: URL) -> Bool {
        let name = directory.lastPathComponent.lowercased()
        return name == ".archivesuite" || name.hasSuffix(".archivenotes") || PreservationCopy.isDocumentFolder(directory)
    }

    private mutating func walk(_ fd: Int32, prefix: String, device: Int32) throws {
        let names = try LocalFiles.entries(fd)
        for name in names {
            let relative = prefix + name
            guard visibility.allows(relative) else {
                complete = false
                continue
            }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw ReadFailure.unavailable }
            let type = info.st_mode & S_IFMT
            if type == S_IFDIR {
                if Self.stopsAtDirectory(URL(fileURLWithPath: visibility.root.path + "/" + relative)) { continue }
                guard info.st_dev == device, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                    complete = false
                    continue
                }
                let sub = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard sub >= 0 else { throw ReadFailure.unavailable }
                defer { close(sub) }
                guard try FileVersion(LocalFiles.info(sub)).identity == FileVersion(info).identity,
                      try LocalFiles.path(sub).utf8.elementsEqual((visibility.root.path + "/" + relative).utf8) else {
                    throw ReadFailure.unavailable
                }
                if visibility.exclusions.contains(where: { $0.identity == FileVersion(info).identity }) {
                    complete = false
                    continue
                }
                try walk(sub, prefix: relative + "/", device: device)
            } else if name.lowercased().hasSuffix(".pdf") {
                guard type == S_IFREG, info.st_dev == device, info.st_nlink == 1 else {
                    complete = false
                    continue
                }
                pdfs.append(PDFOccurrence(relative: relative, version: FileVersion(info)))
            } else if type == S_IFLNK {
                complete = false
            }
        }
    }
}
