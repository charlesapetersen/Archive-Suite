import ArchiveCore
import CryptoKit
import Darwin
import Foundation

enum ProcessorManualReviewJournal {
    private struct Envelope: Codable {
        let content: Data
        let digest: Data
    }

    static func prepareWorkspace(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try checkWorkspace(directory)
    }

    static func checkWorkspace(_ directory: URL) throws {
        try ReviewDirectoryProof.withDirectory(directory) { fd, _ in
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
                throw ProcessorManualReviewFailure.missingPreview
            }
        }
    }

    static func save<T: Encodable>(_ value: T, to file: URL, new: Bool = false) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let content = try encoder.encode(value)
        let journal = try encoder.encode(Envelope(content: content, digest: Data(SHA256.hash(data: content))))
        let directory = file.deletingLastPathComponent()
        try ReviewDirectoryProof.withDirectory(directory) { descriptor, _ in
            let temporary = ".journal-" + UUID().uuidString
            let output = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard output >= 0 else { throw ReviewDirectoryProof.ioError() }
            var renamed = false
            defer {
                if !renamed { unlinkat(descriptor, temporary, 0) }
                close(output)
            }
            let handle = FileHandle(fileDescriptor: output, closeOnDealloc: false)
            try handle.write(contentsOf: journal)
            guard fcntl(output, F_FULLFSYNC) == 0 else { throw ReviewDirectoryProof.ioError() }
            let flags = new ? UInt32(RENAME_EXCL) : 0
            guard renameatx_np(descriptor, temporary, descriptor, file.lastPathComponent, flags) == 0 else {
                throw ReviewDirectoryProof.ioError()
            }
            renamed = true
            guard fsync(descriptor) == 0 else { throw ReviewDirectoryProof.ioError() }
        }
    }

    static func load<T: Decodable>(_ type: T.Type, from file: URL) throws -> T {
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw ProcessorManualReviewFailure.missingPreview }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= 256 * 1024 * 1024 else {
            throw ProcessorManualReviewFailure.missingPreview
        }
        let decoder = JSONDecoder()
        let bytes = try handle.readToEnd() ?? Data()
        let envelope = try decoder.decode(Envelope.self, from: bytes)
        guard Data(SHA256.hash(data: envelope.content)) == envelope.digest else {
            throw ProcessorManualReviewFailure.missingPreview
        }
        return try decoder.decode(type, from: envelope.content)
    }
}
