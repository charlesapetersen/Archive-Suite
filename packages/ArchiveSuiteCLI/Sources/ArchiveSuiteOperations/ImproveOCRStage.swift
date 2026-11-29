import ArchiveCore
import CryptoKit
import Darwin
import Foundation
import PDFKit

extension ArchiveView {
    func stageImproveOCR(_ request: ArchiveWriteRequest.Stage, support: OCRSupportConnection,
                         encoder: PageEncoder) throws -> WriteOutcome {
        try support.requireOutside(configuration.grants)
        let selected = try request.entries.map { (try record($0.ref), $0.pairIndices) }
        let roots = try selected.map { try MarkedArchive.nearest(to: $0.0, in: visibility) }
        guard let root = roots.first, roots.allSatisfy({ $0 == root }) else { throw ReadFailure.conflict }
        let entries = try selected.map { occurrence, pairs in
            try visibility.withFile(occurrence.pdf.relative) { fd, info in
                let version = FileVersion(info)
                guard version == occurrence.pdf.version, version.size > 0 else { throw ReadFailure.conflict }
                let hash: SHA256.Digest
                if let pairs {
                    let bytes = try LocalFiles.read(fd, limit: Self.pdfByteLimit)
                    guard let pdf = PDFDocument(data: bytes), let targets = ImproveOCRPageLayout.targets(in: pdf) else {
                        throw ReadFailure.unavailable
                    }
                    let numbered = ImproveOCRPageLayout.numbered(targets)
                    guard pairs.allSatisfy(numbered.indices.contains) else { throw ReadFailure.invalidRequest }
                    hash = SHA256.hash(data: bytes)
                } else {
                    hash = try Self.ocrFingerprint(fd, version: version)
                }
                let relative = try LocalFiles.components(occurrence.pdf.relative)
                    .dropFirst(root.depth).joined(separator: "/")
                return ImproveOCRManifest.Entry(relativePath: relative, pairIndices: pairs,
                                                fileNumber: version.inode, byteCount: version.size,
                                                sha256: hash.map { String(format: "%02x", $0) }.joined())
            }
        }
        let id = UUID()
        let manifest = ImproveOCRManifest(requestID: id, createdAt: Date(), rootGUID: root.guid,
                                          rootPathHint: root.path, entries: entries)
        let link = try ImproveOCRRequest.manifest(requestID: id).url()
        let response = try encoder.single(["status": "staged", "link": link.absoluteString])
        do {
            try manifest.stage(in: URL(fileURLWithPath: support.path)) { fd in
                let current = try Visibility(visibility.grant, in: configuration)
                guard current.exclusions == visibility.exclusions else { throw ReadFailure.conflict }
                for (occurrence, _) in selected {
                    guard try MarkedArchive.nearest(to: occurrence, in: current) == root else {
                        throw ReadFailure.conflict
                    }
                    try current.withFile(occurrence.pdf.relative) { _, info in
                        guard FileVersion(info) == occurrence.pdf.version else { throw ReadFailure.conflict }
                    }
                }
                try support.verify(fd)
            }
        } catch ImproveOCRManifest.PublicationFailure.recoveryRequired {
            throw WriteRecovery(reference: id.uuidString.lowercased())
        } catch is ImproveOCRManifest.ValidationError {
            throw ReadFailure.invalidRequest
        }
        return WriteOutcome(bytes: response, recoveryReference: id.uuidString.lowercased())
    }

    private static func ocrFingerprint(_ fd: Int32, version: FileVersion) throws -> SHA256.Digest {
        var hash = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1024 * 1024)
        var offset: Int64 = 0
        while offset < version.size {
            let count = min(buffer.count, Int(version.size - offset))
            let read = pread(fd, &buffer, count, off_t(offset))
            if read < 0 && errno == EINTR { continue }
            guard read > 0 else { throw ReadFailure.unavailable }
            hash.update(data: buffer[..<read])
            offset += Int64(read)
        }
        guard try FileVersion(LocalFiles.info(fd)) == version else { throw ReadFailure.conflict }
        return hash.finalize()
    }
}

private struct MarkedArchive: Equatable {
    let depth: Int
    let path: String
    let guid: UUID
    let directoryIdentity: String
    let markerStamp: String

    static func nearest(to occurrence: ArchiveOccurrence, in visibility: Visibility) throws -> Self {
        var components = Array(try LocalFiles.components(occurrence.pdf.relative).dropLast())
        while !components.isEmpty {
            let directory = components.joined(separator: "/")
            if let match = try visibility.withDirectory(directory, { fd, _ in try read(fd, depth: components.count) }) {
                return match
            }
            components.removeLast()
        }
        guard let root = try visibility.root.withRoot({ try read($0, depth: 0) }) else {
            throw ReadFailure.unavailable
        }
        return root
    }

    private static func read(_ fd: Int32, depth: Int) throws -> Self? {
        let markerFD = openat(fd, RootMarker.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if markerFD < 0 && errno == ENOENT { return nil }
        guard markerFD >= 0 else { throw ReadFailure.unavailable }
        defer { close(markerFD) }
        let info = try LocalFiles.info(markerFD)
        let parent = try LocalFiles.info(fd)
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_dev == parent.st_dev,
              info.st_flags & UInt32(SF_DATALESS) == 0 else { throw ReadFailure.unavailable }
        let data = try LocalFiles.read(markerFD, limit: 4096)
        let marker = try JSONDecoder().decode(RootMarker.self, from: data)
        var latest = stat()
        guard marker.kind == .reader, fstatat(fd, RootMarker.filename, &latest, AT_SYMLINK_NOFOLLOW) == 0,
              FileVersion(latest) == FileVersion(info) else { throw ReadFailure.unavailable }
        return Self(depth: depth, path: try LocalFiles.path(fd), guid: marker.guid,
                    directoryIdentity: FileVersion(parent).identity, markerStamp: FileVersion(info).stamp + Wire.sha(data))
    }
}
