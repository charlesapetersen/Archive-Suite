import Darwin
import Foundation

struct ReviewDirectoryProof: Codable, Equatable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    private let birthSeconds: Int
    private let birthNanoseconds: Int

    private init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanoseconds = info.st_birthtimespec.tv_nsec
    }

    static func checkLocal(_ url: URL) throws {
        _ = try withDirectory(url) { _, proof in proof }
    }

    static func capture(_ url: URL) throws -> Self {
        try withDirectory(url) { _, proof in proof }
    }

    /// Check actual directory identities along both paths, including case aliases on case-insensitive volumes.
    static func requireDisjoint(_ input: URL, _ output: URL) throws {
        let inputProof = try capture(input)
        let outputProof = try capture(output)
        guard try !isAncestor(inputProof, of: output), try !isAncestor(outputProof, of: input) else {
            throw ProcessorManualReviewFailure.destinationOverlapsInput
        }
    }

    private static func isAncestor(_ ancestor: Self, of child: URL) throws -> Bool {
        try withDirectory(child) { fd, proof in
            var current = dup(fd)
            guard current >= 0 else { throw ioError() }
            defer { close(current) }
            var held = proof
            while true {
                if held == ancestor { return true }
                let parent = openat(current, "..", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard parent >= 0 else { throw ioError() }
                var info = stat()
                guard fstat(parent, &info) == 0 else {
                    close(parent)
                    throw ioError()
                }
                let next = Self(info)
                close(current)
                current = parent
                if held == next { return false }
                held = next
            }
        }
    }

    static func withDirectory<T>(_ directory: URL, expected: Self? = nil,
                                 _ operation: (Int32, Self) throws -> T) throws -> T {
        guard directory.isFileURL else { throw ProcessorManualReviewFailure.destinationChanged }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var before = stat(), held = stat(), volume = statfs()
        guard lstat(directory.path, &before) == 0, before.st_mode & S_IFMT == S_IFDIR,
              before.st_flags & UInt32(SF_DATALESS) == 0 else {
            throw ProcessorManualReviewFailure.destinationChanged
        }
        let fd = open(directory.path, flags)
        guard fd >= 0 else { throw ioError() }
        defer { close(fd) }
        let observed = Self(before)
        guard fstat(fd, &held) == 0, observed == Self(held),
              expected.map({ $0 == observed }) ?? true, fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
            throw ProcessorManualReviewFailure.destinationChanged
        }
        let result = try operation(fd, observed)
        guard lstat(directory.path, &before) == 0, Self(before) == observed else {
            throw ProcessorManualReviewFailure.destinationChanged
        }
        return result
    }

    static func at(_ name: String, in folder: Int32) throws -> Self? {
        var info = stat()
        if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw ioError()
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0 else {
            throw ProcessorManualReviewFailure.destinationOccupied(name)
        }
        return Self(info)
    }

    static func ioError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// The reviewed batch owns a new folder. A private claim records its inode before the
/// exclusive rename, so interrupting the rename can never authorize an unrelated folder.
struct ProcessorManualReviewDestination: Codable, Sendable {
    let parent: URL
    let directoryName: String
    let parentProof: ReviewDirectoryProof

    var url: URL { parent.appendingPathComponent(directoryName, isDirectory: true) }

    static func directoryName(for batchID: UUID) -> String {
        "Reviewed documents " + batchID.uuidString.prefix(12)
    }

    init(parent: URL, batchID: UUID) throws {
        self.parent = parent.standardizedFileURL
        directoryName = Self.directoryName(for: batchID)
        parentProof = try ReviewDirectoryProof.capture(parent)
        try ReviewDirectoryProof.withDirectory(parent, expected: parentProof) { fd, _ in
            guard try ReviewDirectoryProof.at(directoryName, in: fd) == nil else {
                throw ProcessorManualReviewFailure.destinationOccupied(directoryName)
            }
        }
    }

    struct Claim: Codable, Sendable {
        let pendingName: String
        let proof: ReviewDirectoryProof
    }

    func claim(in workspace: URL) throws -> ReviewDirectoryProof {
        let journal = workspace.appendingPathComponent("folder.json")
        return try ReviewDirectoryProof.withDirectory(parent, expected: parentProof) { fd, _ in
            let claim: Claim
            if FileManager.default.fileExists(atPath: journal.path) {
                claim = try ProcessorManualReviewJournal.load(Claim.self, from: journal)
                guard claim.pendingName.hasPrefix(".review-"),
                      UUID(uuidString: String(claim.pendingName.dropFirst(".review-".count))) != nil else {
                    throw ProcessorManualReviewFailure.missingPreview
                }
            } else {
                guard try ReviewDirectoryProof.at(directoryName, in: fd) == nil else {
                    throw ProcessorManualReviewFailure.destinationOccupied(directoryName)
                }
                let pending = ".review-" + UUID().uuidString
                guard mkdirat(fd, pending, 0o755) == 0 else { throw ReviewDirectoryProof.ioError() }
                guard let proof = try ReviewDirectoryProof.at(pending, in: fd) else {
                    throw ProcessorManualReviewFailure.destinationChanged
                }
                // Flush both the empty directory name and the private proof before naming it for the user.
                guard fsync(fd) == 0 else { throw ReviewDirectoryProof.ioError() }
                claim = Claim(pendingName: pending, proof: proof)
                try ProcessorManualReviewJournal.save(claim, to: journal, new: true)
            }
            if let live = try ReviewDirectoryProof.at(directoryName, in: fd) {
                guard live == claim.proof else {
                    throw ProcessorManualReviewFailure.destinationOccupied(directoryName)
                }
            } else {
                guard try ReviewDirectoryProof.at(claim.pendingName, in: fd) == claim.proof else {
                    throw ProcessorManualReviewFailure.destinationChanged
                }
                guard renameatx_np(fd, claim.pendingName, fd, directoryName, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST { throw ProcessorManualReviewFailure.destinationOccupied(directoryName) }
                    throw ReviewDirectoryProof.ioError()
                }
            }
            guard fsync(fd) == 0, try ReviewDirectoryProof.at(directoryName, in: fd) == claim.proof else {
                throw ProcessorManualReviewFailure.destinationChanged
            }
            return claim.proof
        }
    }
}
