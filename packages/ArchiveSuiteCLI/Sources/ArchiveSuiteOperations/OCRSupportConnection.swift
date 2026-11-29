import ArchiveCore
import Darwin
import Foundation

struct OCRSupportConnection: Codable, Sendable {
    let path: String
    let rootIdentity: String
    let storeID: UUID

    init(path: String, storage: Storage) throws {
        let root = try LocalRoot(path: path)
        let folded = Self.fold(root.path)
        guard !storage.conflicts(with: root.path), !folded.contains("/library/cloudstorage/"),
              !folded.hasSuffix("/library/cloudstorage"),
              !folded.split(separator: "/").contains(where: { $0.hasSuffix(".archivenotes") }) else {
            throw ReadFailure.invalidRequest
        }
        try ImproveOCRFlagStore(support: URL(fileURLWithPath: root.path)).checkSuitable()
        self.path = root.path
        rootIdentity = root.identity
        storeID = try root.withRoot(Self.identity)
    }

    func requireOutside(_ grants: [Grant]) throws {
        guard !grants.contains(where: { Visibility.overlap(Self.fold(path), Self.fold($0.input.path)) }) else {
            throw ReadFailure.invalidRequest
        }
    }

    func verify(_ fd: Int32) throws {
        guard try LocalFiles.path(fd).utf8.elementsEqual(path.utf8),
              try FileVersion(LocalFiles.info(fd)).identity == rootIdentity,
              try Self.identity(fd) == storeID else { throw ReadFailure.unavailable }
    }

    private static func identity(_ root: Int32) throws -> UUID {
        let marker = openat(root, ImproveOCRSupportIdentity.file, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard marker >= 0 else { throw ReadFailure.unavailable }
        defer { close(marker) }
        try Storage.checkPrivate(marker, type: S_IFREG)
        let info = try LocalFiles.info(marker)
        guard info.st_flags & UInt32(SF_DATALESS) == 0, info.st_dev == (try LocalFiles.info(root)).st_dev else {
            throw ReadFailure.unavailable
        }
        let id = try ImproveOCRSupportIdentity.decodeIdentity(LocalFiles.read(marker, limit: 4096))
        var latest = stat()
        guard fstatat(root, ImproveOCRSupportIdentity.file, &latest, AT_SYMLINK_NOFOLLOW) == 0,
              FileVersion(latest) == FileVersion(info) else { throw ReadFailure.unavailable }
        return id
    }

    private static func fold(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
    }
}
