import Darwin
import Foundation

/// A locally available, regular file under a specific review grant. Opening by directory descriptor
/// rejects symlinks even if an intermediate folder was replaced after intake.
public struct ManualReviewSource: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let relativePath: String
    public let fingerprint: PreservationCopy.Fingerprint
    public let catalogue: CatalogueStamp?
    private let rootIdentity: CatalogueReadDirectory.Identity
    private let identity: CatalogueReadDirectory.Identity

    public struct CatalogueStamp: Codable, Equatable, Sendable {
        public let fileID: UUID
        public let contentRevision: UUID
        public let recordRevision: UUID?
        public init(fileID: UUID, contentRevision: UUID, recordRevision: UUID?) {
            self.fileID = fileID
            self.contentRevision = contentRevision
            self.recordRevision = recordRevision
        }
    }

    public init(root: URL, relativePath: String, catalogue: CatalogueStamp? = nil) throws {
        self = try Self.withFile(root: root, path: relativePath) { fd, info, grant in
            let fingerprint = try PreservationCopy.Fingerprint(reading: fd)
            try Self.checkStable(fd, info)
            return Self(id: UUID(), relativePath: relativePath, fingerprint: fingerprint,
                        catalogue: catalogue, rootIdentity: grant, identity: CatalogueReadDirectory.Identity(info))
        }
    }

    private init(id: UUID, relativePath: String, fingerprint: PreservationCopy.Fingerprint,
                 catalogue: CatalogueStamp?, rootIdentity: CatalogueReadDirectory.Identity,
                 identity: CatalogueReadDirectory.Identity) {
        self.id = id
        self.relativePath = relativePath
        self.fingerprint = fingerprint
        self.catalogue = catalogue
        self.rootIdentity = rootIdentity
        self.identity = identity
    }

    /// Add the catalogue stamp after explicit initialization, keeping the reviewed PDF's verified identity and bytes.
    public func withCatalogue(_ stamp: CatalogueStamp) -> Self {
        Self(id: id, relativePath: relativePath, fingerprint: fingerprint, catalogue: stamp,
             rootIdentity: rootIdentity, identity: identity)
    }

    public func verifyGrant(in root: URL) throws {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        do {
            try Self.directory.withoutDownload {
                try Self.directory.withRoot(root, expected: rootIdentity) { _ in }
            }
        } catch {
            throw ManualReviewError.unavailableInput(root.lastPathComponent)
        }
    }

    /// Use when the downstream writer performs its own secure open and conflict verification.
    public func verify(in root: URL) throws {
        try withVerifiedFile(in: root) { _, _ in }
    }

    /// Return the exact verified bytes for a read-only derivative or preview. The consumer's memory
    /// budget is checked before reading and the bytes are rehashed after reading.
    public func bytes(in root: URL, limit: Int64) throws -> Data {
        guard fingerprint.byteCount <= limit else { throw ManualReviewError.inputTooLarge(relativePath) }
        return try withVerifiedFile(in: root, rehash: false) { fd, info in
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            var data = Data()
            while data.count < info.st_size {
                try Task.checkCancellation()
                let amount = min(1024 * 1024, Int(info.st_size) - data.count)
                guard let chunk = try handle.read(upToCount: amount), !chunk.isEmpty else {
                    throw ManualReviewError.changedInput(relativePath)
                }
                data.append(chunk)
            }
            guard PreservationCopy.Fingerprint(bytes: data) == fingerprint else {
                throw ManualReviewError.changedInput(relativePath)
            }
            return data
        }
    }

    private func withVerifiedFile<T>(in root: URL, rehash: Bool = true,
                                     _ body: (Int32, stat) throws -> T) throws -> T {
        try Self.withFile(root: root, path: relativePath, expectedRoot: rootIdentity) { fd, info, _ in
            guard CatalogueReadDirectory.Identity(info) == identity,
                  info.st_size == fingerprint.byteCount else { throw ManualReviewError.changedInput(relativePath) }
            if rehash, try PreservationCopy.Fingerprint(reading: fd) != fingerprint {
                throw ManualReviewError.changedInput(relativePath)
            }
            let result = try body(fd, info)
            try Self.checkStable(fd, info)
            return result
        }
    }

    public static func relativePath(of url: URL, in root: URL) -> String? {
        let base = root.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        let path = url.standardizedFileURL.path
        guard path.utf8.starts(with: prefix.utf8), path.utf8.count > prefix.utf8.count else { return nil }
        return String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
    }

    private static func withFile<T>(root: URL, path: String, expectedRoot: CatalogueReadDirectory.Identity? = nil,
                                    _ body: (Int32, stat, CatalogueReadDirectory.Identity) throws -> T) throws -> T {
        let components = path.components(separatedBy: "/")
        guard let name = components.last, components.allSatisfy({
            !$0.isEmpty && $0 != "." && $0 != ".." && !$0.utf8.contains(0)
        }) else { throw ManualReviewError.unavailableInput(path) }
        let directory = Self.directory
        do {
            return try directory.withoutDownload {
                try directory.withRoot(root, expected: expectedRoot) { grant in
                    try directory.withParent(components.dropLast(), in: grant) { parent in
                        try directory.withFile(name, in: parent, artifact: .pdf) {
                            try body($0.descriptor, $0.info, CatalogueReadDirectory.Identity(grant.info))
                        }
                    }
                }
            }
        } catch is ItemFacts.Unavailable {
            throw ManualReviewError.unavailableInput(path)
        }
    }

    private static let directory = CatalogueReadDirectory(isDataless: { $0.st_flags & UInt32(SF_DATALESS) != 0 })

    private static func checkStable(_ fd: Int32, _ before: stat) throws {
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw ManualReviewError.inputChangedWhileReading
        }
    }
}
