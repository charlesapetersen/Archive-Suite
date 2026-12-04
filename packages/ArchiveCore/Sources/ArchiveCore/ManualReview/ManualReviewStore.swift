import Darwin
import Foundation

/// App-local storage, independently namespaced from every selected input and export destination.
public struct ManualReviewStore: Sendable {
    private let directory: URL
    private static let maximumBytes = 32 * 1024 * 1024

    public init(kind: ManualReviewDraft.Kind) throws {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        let app = Bundle.main.bundleIdentifier ?? "ArchiveSuite"
        directory = support.appendingPathComponent(app, isDirectory: true)
            .appendingPathComponent("ManualReview-\(kind.rawValue)", isDirectory: true)
    }

    init(directory: URL) {
        self.directory = directory
    }

    public func list() throws -> [UUID] {
        try lock { descriptor in
            let copy = dup(descriptor)
            guard copy >= 0 else { throw Self.ioError() }
            guard let stream = fdopendir(copy) else {
                close(copy)
                throw Self.ioError()
            }
            defer { closedir(stream) }
            var ids: [UUID] = []
            while true {
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { throw Self.ioError() }
                    break
                }
                let file = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                    String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
                }
                if file.hasSuffix(".json"), let id = UUID(uuidString: String(file.dropLast(5))) { ids.append(id) }
            }
            return ids.sorted { $0.uuidString < $1.uuidString }
        }
    }

    public func open(_ id: UUID) throws -> ManualReviewDraft {
        try lock { try decode(id, in: $0, checkHistory: true).draft }
    }

    /// Save only over the revision the caller last saw. The editor shows an edit before its debounced save lands
    /// (`ManualReviewSaveCoordinator`), so it keeps a failed save's error on screen until dismissed and reloads the
    /// saved draft after a stale-draft error (S-094).
    public func save(_ draft: ManualReviewDraft, replacing expected: UInt64?) throws {
        try lock { descriptor in
            let target = name(draft.id)
            let previous: CatalogueReadDirectory.FileVersion?
            if let expected {
                let record = try decode(draft.id, in: descriptor, checkHistory: false)
                guard record.draft.revision == expected, draft.revision > expected else {
                    throw ManualReviewError.staleDraft
                }
                previous = record.version
            } else {
                guard draft.revision == 0, draft.isValid(checkHistory: false) else { throw ManualReviewError.damagedDraft }
                previous = nil
            }
            let bytes = try JSONEncoder().encode(draft)
            try publish(bytes, as: target, in: descriptor, replacing: previous)
        }
    }

    /// One durable export receipt per draft. Compare the entire previous receipt so another
    /// window cannot replace an unresolved operation or publish using a superseded proof.
    public func exportReceipt(for id: UUID) throws -> Data? {
        try lock { try read(name: receiptName(id), in: $0)?.bytes }
    }

    public func publishExport<T>(_ bytes: Data, for id: UUID, revision: UInt64, replacing expected: Data?,
                                 _ operation: () throws -> T) throws -> T {
        try lock { descriptor in
            guard try decode(id, in: descriptor, checkHistory: false).draft.revision == revision else {
                throw ManualReviewError.staleDraft
            }
            let target = receiptName(id)
            let prior = try read(name: target, in: descriptor)
            guard prior?.bytes == expected else { throw ManualReviewError.staleDraft }
            try publish(bytes, as: target, in: descriptor, replacing: prior?.version)
            return try operation()
        }
    }

    private func publish(_ bytes: Data, as target: String, in descriptor: Int32,
                         replacing previous: CatalogueReadDirectory.FileVersion?) throws {
        guard !bytes.isEmpty, bytes.count <= Self.maximumBytes else {
            throw ManualReviewError.inputTooLarge("Review checkpoint")
        }
        let pending = ".draft-\(UUID().uuidString)"
        let output = openat(descriptor, pending, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw Self.ioError() }
        var published = false
        defer {
            if !published { unlinkat(descriptor, pending, 0) }
            close(output)
        }
        let handle = FileHandle(fileDescriptor: output, closeOnDealloc: false)
        try handle.write(contentsOf: bytes)
        try handle.synchronize()

        if let previous {
            var live = stat()
            guard fstatat(descriptor, target, &live, AT_SYMLINK_NOFOLLOW) == 0,
                  CatalogueReadDirectory.FileVersion(live) == previous else { throw ManualReviewError.staleDraft }
        }
        let flags = previous == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(descriptor, pending, descriptor, target, flags) == 0 else {
            if errno == EEXIST { throw ManualReviewError.staleDraft }
            throw Self.ioError()
        }
        published = true
        guard fsync(descriptor) == 0 else { throw Self.ioError() }
    }

    private func name(_ id: UUID) -> String { id.uuidString + ".json" }

    private func receiptName(_ id: UUID) -> String { id.uuidString + ".export" }

    private func decode(_ id: UUID, in directory: Int32, checkHistory: Bool) throws
        -> (draft: ManualReviewDraft, version: CatalogueReadDirectory.FileVersion) {
        guard let record = try read(name: name(id), in: directory),
              let draft = try? JSONDecoder().decode(ManualReviewDraft.self, from: record.bytes),
              draft.id == id, draft.isValid(checkHistory: checkHistory) else { throw ManualReviewError.damagedDraft }
        return (draft, record.version)
    }

    private func read(name: String, in directory: Int32) throws
        -> (bytes: Data, version: CatalogueReadDirectory.FileVersion)? {
        let descriptor = openat(directory, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw ManualReviewError.damagedDraft
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= Self.maximumBytes else { throw ManualReviewError.damagedDraft }
        let version = CatalogueReadDirectory.FileVersion(info)
        guard let bytes = try handle.read(upToCount: Int(info.st_size)), bytes.count == info.st_size,
              fstat(descriptor, &info) == 0, CatalogueReadDirectory.FileVersion(info) == version else {
            throw ManualReviewError.damagedDraft
        }
        return (bytes, version)
    }

    private func lock<T>(_ body: (Int32) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw Self.ioError() }
        defer { close(descriptor) }
        // The directory inode stays the same while atomic saves replace a draft file.
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw Self.ioError() }
        }
        return try body(descriptor)
    }

    private static func ioError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
