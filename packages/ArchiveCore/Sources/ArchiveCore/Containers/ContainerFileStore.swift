import Foundation
import Darwin
import CryptoKit

// MARK: - Reading and writing the container file and the level map (W47.ct-spec, Tier-2)
//
// A new write class in the corpus (`SPEC/containers.md` §File safety): only `<directory>/.archivesuite/containers.json`
// and `item-fields.json` (the user's item-field values, `UserItemFields`) and `<root>/.archivesuite/container-levels.json`
// and `container-names.json` are ever written, through a temporary file in `.archivesuite`
// renamed over the old one. Every step after opening `.archivesuite` goes through its file descriptor (`openat`,
// `renameatx_np`, `unlinkat`), so a link swapped in for it or for the document cannot send a write elsewhere. Writers
// hold `flock` on that descriptor from the check to the rename, so two apps never overwrite each other unnoticed.
// Nothing outside `.archivesuite` is touched, and nothing is deleted but the writer's own temporary file. Links, files
// of the wrong kind, documents without a readable `schemaVersion` or of a newer one, documents holding values this
// build does not read, and documents changed since the writer read them are refused, never overwritten.

/// What a file was when it was read: a writer passes it back so a change in between is caught.
public struct ContainerFileStamp: Equatable, Sendable {
    public let inode: UInt64
    public let size: Int64
    public let modifiedSeconds: Int
    public let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
    /// The document held something this build drops on reading (a field, source or level it does not know). Such a
    /// document is shown but never overwritten, so a newer build's values are not erased.
    public let droppedOnReading: Bool
}

public enum ContainerLoad<Document: Equatable & Sendable>: Equatable, Sendable {
    /// No document yet; a writer passes `expecting: nil`.
    case missing
    case loaded(Document, ContainerFileStamp)
    /// Of a newer `schemaVersion`: not interpreted, never overwritten.
    case newer
    /// A link, not a regular file, over the size cap, or not JSON this build reads. Left alone.
    case unreadable(String)

    public var document: Document? {
        if case .loaded(let d, _) = self { return d }
        return nil
    }

    public var stamp: ContainerFileStamp? {
        if case .loaded(_, let s) = self { return s }
        return nil
    }
}

public enum ContainerWriteError: Error, Equatable {
    /// The directory, `.archivesuite` or the document is a link or not of the expected kind.
    case notOrdinary(String)
    /// The document on disk is newer, unreadable, too big or holds values this build drops; it is left as it is.
    case refusedExisting(String)
    /// The document changed (or appeared) since the writer read it.
    case changedSinceRead
    /// Another writer held the lock for longer than `lockWait`.
    case busy
    case tooBig
    case io(String, Int32)
}

/// A write made on the user's say-so to set aside the document on disk (`writeSettingAside`).
public struct ContainerSetAsideWrite: Equatable, Sendable {
    /// The document as written, as `write` returns it.
    public let stamp: ContainerFileStamp
    /// The name the old document now has in `.archivesuite`; nil when there was none to set aside.
    public let setAsideName: String?
}

public enum ContainerFileStore {
    /// How long a writer waits for another's lock before giving up with `.busy`.
    public static let lockWait: TimeInterval = 5

    public static func containerFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(ContainerFile.folderName, isDirectory: true)
            .appendingPathComponent(ContainerFile.fileName)
    }

    public static func levelMapURL(in root: URL) -> URL {
        root.appendingPathComponent(ContainerFile.folderName, isDirectory: true)
            .appendingPathComponent(ContainerLevelMap.fileName)
    }

    public static func load(directory: URL) -> ContainerLoad<ContainerFile> {
        load(directory, ContainerFile.fileName, version: ContainerFile.schemaVersion)
    }

    public static func loadLevelMap(root: URL) -> ContainerLoad<ContainerLevelMap> {
        load(root, ContainerLevelMap.fileName, version: ContainerLevelMap.schemaVersion)
    }

    /// Writes `file` as `directory`'s container file. `expecting` is the stamp of the load it was edited from, or
    /// nil when that load found none. Pass resolved URLs (`resolvingSymlinksInPath`): a directory that is itself a
    /// link is refused. Call it off the main thread; it may wait up to `lockWait` for another writer.
    ///
    /// `settingAside`: only on the user's explicit say-so, when the document on disk is unreadable or holds values
    /// this build drops. That document is renamed, not deleted, to `<name>.set-aside-<UTC stamp>-<id>` in
    /// `.archivesuite`, and the new one written in its place. A newer document is never set aside.
    ///
    /// Returns the stamp of the document as written, taken under the lock, so a later writer (an undo) can tell
    /// whether anyone has changed it since.
    @discardableResult
    public static func write(_ file: ContainerFile, directory: URL, expecting: ContainerFileStamp?,
                             settingAside: Bool = false, holdingDirectory: Int32? = nil) throws -> ContainerFileStamp {
        try write(file, in: directory, name: ContainerFile.fileName, version: ContainerFile.schemaVersion,
                  expecting: expecting, settingAside: settingAside, holdingDirectory: holdingDirectory).stamp
    }

    /// `write(…, settingAside: true)`, saying what the set-aside document is now called, so an undo can put it back
    /// (`putBackSetAside`). Only on the user's explicit say-so.
    public static func writeSettingAside(_ file: ContainerFile, directory: URL, expecting: ContainerFileStamp?) throws
        -> ContainerSetAsideWrite {
        let (stamp, aside) = try write(file, in: directory, name: ContainerFile.fileName,
                                       version: ContainerFile.schemaVersion, expecting: expecting, settingAside: true)
        return ContainerSetAsideWrite(stamp: stamp, setAsideName: aside)
    }

    @discardableResult
    public static func writeLevelMap(_ map: ContainerLevelMap, root: URL, expecting: ContainerFileStamp?) throws
        -> ContainerFileStamp {
        try write(map, in: root, name: ContainerLevelMap.fileName, version: ContainerLevelMap.schemaVersion,
                  expecting: expecting).stamp
    }

    public static func namesURL(in root: URL) -> URL {
        root.appendingPathComponent(ContainerFile.folderName, isDirectory: true)
            .appendingPathComponent(ContainerNames.fileName)
    }

    public static func loadNames(root: URL) -> ContainerLoad<ContainerNames> {
        load(root, ContainerNames.fileName, version: ContainerNames.schemaVersion)
    }

    @discardableResult
    public static func writeNames(_ names: ContainerNames, root: URL, expecting: ContainerFileStamp?) throws
        -> ContainerFileStamp {
        try write(names, in: root, name: ContainerNames.fileName, version: ContainerNames.schemaVersion,
                  expecting: expecting).stamp
    }

    /// `writeSettingAside` for the standard names: an unreadable `container-names.json` is set aside, never deleted.
    public static func writeNamesSettingAside(_ names: ContainerNames, root: URL, expecting: ContainerFileStamp?)
        throws -> ContainerSetAsideWrite {
        let (stamp, aside) = try write(names, in: root, name: ContainerNames.fileName,
                                       version: ContainerNames.schemaVersion, expecting: expecting, settingAside: true)
        return ContainerSetAsideWrite(stamp: stamp, setAsideName: aside)
    }

    /// Undoes a set-aside: swaps `aside` (a `<name>.set-aside-…` file in `directory`'s `.archivesuite`) with `name`,
    /// so the set-aside document is `name` again and the one written over it takes the set-aside name. Nothing is
    /// deleted, and a second call swaps them back (Redo). Refused unless `name` is still the file `expecting`
    /// describes (inode, size and modification time) and both are ordinary files. Returns the stamp of the file now
    /// at `name`, which a later call passes back.
    @discardableResult
    public static func putBackSetAside(_ aside: String, as name: String, in directory: URL,
                                       expecting: ContainerFileStamp) throws -> ContainerFileStamp {
        try CatalogueReadDirectory.withoutDownload {
            try putBackSetAside(aside, as: name, in: directory, expecting: expecting) { fd, from, to, flags in
                renameatx_np(fd, from, fd, to, flags)
            }
        }
    }

    static func putBackSetAside(_ aside: String, as name: String, in directory: URL, expecting: ContainerFileStamp,
                                rename: (Int32, String, String, UInt32) throws -> Int32) throws -> ContainerFileStamp {
        guard [ContainerFile.fileName, ContainerNames.fileName].contains(name), aside.hasPrefix("\(name).set-aside-"),
              !aside.contains("/"), !aside.utf8.contains(0) else { throw ContainerWriteError.notOrdinary(aside) }
        let sfd: Int32
        switch openSuiteFolder(directory, create: false) {
        case .success(let fd): sfd = fd
        case .failure(.missing), .failure(.changed): throw ContainerWriteError.changedSinceRead
        case .failure(.notOrdinary(let what)): throw ContainerWriteError.notOrdinary(what)
        case .failure(.io(let what, let e)): throw ContainerWriteError.io(what, e)
        }
        defer { close(sfd) }
        try lock(sfd)
        defer { flock(sfd, LOCK_UN) }

        guard let current = try swapEntry(sfd, name) else { throw ContainerWriteError.changedSinceRead }
        let now = makeStamp(current, dropped: false)
        guard now.inode == expecting.inode, now.size == expecting.size,
              now.modifiedSeconds == expecting.modifiedSeconds,
              now.modifiedNanoseconds == expecting.modifiedNanoseconds,
              now.changedSeconds == expecting.changedSeconds, now.changedNanoseconds == expecting.changedNanoseconds else {
            throw ContainerWriteError.changedSinceRead
        }
        let asideKey = SHA256.hash(data: Data(aside.utf8)).map { String(format: "%02x", $0) }.joined()
        let parked = ".\(name).\(asideKey).undo-swap"
        let original: stat
        if let interrupted = try swapEntry(sfd, parked) {
            original = interrupted
        } else {
            guard let old = try swapEntry(sfd, aside) else { throw ContainerWriteError.changedSinceRead }
            if try rename(sfd, aside, name, UInt32(RENAME_SWAP)) == 0 {
                return try swapStamp(sfd, name, matching: old)
            }
            let e = errno
            guard e == ENOTSUP || e == EOPNOTSUPP || e == EINVAL else { throw ContainerWriteError.io("swap", e) }
            // Park the inactive version first. The active name stays in place until the last atomic rename.
            guard try rename(sfd, aside, parked, UInt32(RENAME_EXCL)) == 0 else {
                throw ContainerWriteError.io("park set-aside", errno)
            }
            guard let saved = try swapEntry(sfd, parked),
                  CatalogueReadDirectory.FileVersion(saved).matchesAcrossRename(.init(old)) else {
                throw ContainerWriteError.changedSinceRead
            }
            original = saved
        }
        let active = try openSwapEntry(sfd, name, matching: current)
        defer { close(active) }
        let backup: stat
        if let saved = try swapEntry(sfd, aside) {
            // A retry after publishing the backup can finish only if it still holds the active bytes.
            guard saved.st_size == current.st_size else { throw ContainerWriteError.changedSinceRead }
            let copy = try openSwapEntry(sfd, aside, matching: saved)
            defer { close(copy) }
            guard try sameSwapBytes(active, copy) else { throw ContainerWriteError.changedSinceRead }
            backup = saved
        } else {
            backup = try copySwapBackup(active, in: sfd, as: aside, rename: rename)
        }
        for (entry, expected) in [(name, current), (parked, original), (aside, backup)] {
            guard let live = try swapEntry(sfd, entry),
                  CatalogueReadDirectory.FileVersion(live) == .init(expected) else {
                throw ContainerWriteError.changedSinceRead
            }
        }
        guard try rename(sfd, parked, name, 0) == 0 else {
            throw ContainerWriteError.io("restore set-aside", errno)
        }
        return try swapStamp(sfd, name, matching: original)
    }

    private static func swapEntry(_ sfd: Int32, _ name: String) throws -> stat? {
        var info = stat()
        guard fstatat(sfd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            let e = errno
            if e == ENOENT { return nil }
            throw ContainerWriteError.io("stat", e)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw ContainerWriteError.notOrdinary(name) }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else { throw ContainerWriteError.refusedExisting("offline") }
        return info
    }

    private static func swapStamp(_ sfd: Int32, _ name: String, matching expected: stat) throws -> ContainerFileStamp {
        guard let back = try swapEntry(sfd, name),
              CatalogueReadDirectory.FileVersion(back).matchesAcrossRename(.init(expected)) else {
            throw ContainerWriteError.changedSinceRead
        }
        return makeStamp(back, dropped: false)
    }

    private static func openSwapEntry(_ sfd: Int32, _ name: String, matching expected: stat) throws -> Int32 {
        let fd = openat(sfd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ContainerWriteError.io("open swap document", errno) }
        var live = stat()
        guard fstat(fd, &live) == 0, CatalogueReadDirectory.FileVersion(live) == .init(expected) else {
            close(fd)
            throw ContainerWriteError.changedSinceRead
        }
        return fd
    }

    private static func copySwapBackup(_ source: Int32, in sfd: Int32, as aside: String,
                                       rename: (Int32, String, String, UInt32) throws -> Int32) throws -> stat {
        let stage = ".\(UUID().uuidString).undo-tmp"
        let fd = openat(sfd, stage, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ContainerWriteError.io("create swap backup", errno) }
        defer { close(fd) }
        defer {
            var held = stat(), live = stat()
            if fstat(fd, &held) == 0, fstatat(sfd, stage, &live, AT_SYMLINK_NOFOLLOW) == 0,
               CatalogueReadDirectory.Identity(held) == .init(live) {
                unlinkat(sfd, stage, 0)
            }
        }
        guard fcopyfile(source, fd, nil, copyfile_flags_t(COPYFILE_ALL)) == 0, fsync(fd) == 0 else {
            throw ContainerWriteError.io("save swap backup", errno)
        }
        var copied = stat()
        guard fstat(fd, &copied) == 0 else { throw ContainerWriteError.io("stat swap backup", errno) }
        guard try rename(sfd, stage, aside, UInt32(RENAME_EXCL)) == 0 else {
            throw ContainerWriteError.io("publish swap backup", errno)
        }
        guard let backup = try swapEntry(sfd, aside),
              CatalogueReadDirectory.FileVersion(backup).matchesAcrossRename(.init(copied)) else {
            throw ContainerWriteError.changedSinceRead
        }
        return backup
    }

    private static func sameSwapBytes(_ left: Int32, _ right: Int32) throws -> Bool {
        let first = FileHandle(fileDescriptor: left, closeOnDealloc: false)
        let second = FileHandle(fileDescriptor: right, closeOnDealloc: false)
        while let data = try first.read(upToCount: 64 * 1024), !data.isEmpty {
            guard try second.read(upToCount: data.count) == data else { return false }
        }
        return try second.read(upToCount: 1)?.isEmpty ?? true
    }

    /// The nearest folder at or above `directory` holding a level map, stopping at `root` (inclusive); nil outside it.
    public static func locateLevelMap(from directory: URL, within root: URL) -> URL? {
        locate(ContainerLevelMap.fileName, from: directory, within: root)
    }

    /// The nearest folder at or above `directory` holding the user's standard names, as `locateLevelMap`.
    public static func locateNames(from directory: URL, within root: URL) -> URL? {
        locate(ContainerNames.fileName, from: directory, within: root)
    }

    private static func locate(_ name: String, from directory: URL, within root: URL) -> URL? {
        var folder = directory.resolvingSymlinksInPath().standardizedFileURL
        let rootParts = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        for _ in 0..<64 {
            let parts = folder.pathComponents
            guard parts.count >= rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
            let suite = folder.appendingPathComponent(ContainerFile.folderName, isDirectory: true)
            if fileType(suite) == S_IFDIR, fileType(suite.appendingPathComponent(name)) == S_IFREG { return folder }
            if parts.count == rootParts.count { return nil }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }

    // MARK: The `.archivesuite` descriptor

    private enum SuiteFolderError: Error { case missing, changed, notOrdinary(String), io(String, Int32) }

    /// Reads one document. A linked or misshapen directory or `.archivesuite` reads as unreadable, not as missing.
    static func load<D: Codable & Equatable & Sendable>(_ directory: URL, _ name: String,
                                                               version: Int) -> ContainerLoad<D> {
        do {
            return try CatalogueReadDirectory.withoutDownload { loadLocal(directory, name, version: version) }
        } catch {
            return .unreadable("offline")
        }
    }

    private static func loadLocal<D: Codable & Equatable & Sendable>(_ directory: URL, _ name: String,
                                                               version: Int) -> ContainerLoad<D> {
        switch openSuiteFolder(directory, create: false) {
        case .success(let sfd):
            defer { close(sfd) }
            return read(sfd, name, version: version)
        case .failure(.missing): return .missing
        case .failure(.changed): return .unreadable("folder changed")
        case .failure(.notOrdinary(let what)): return .unreadable("\(what) is a link or not a folder")
        case .failure(.io(let what, let e)): return .unreadable("\(what) failed (errno \(e))")
        }
    }

    /// Opens `directory` and its `.archivesuite` without following a link at either. With `create`, makes
    /// `.archivesuite` (and only it) when it is missing.
    private static func openSuiteFolder(_ directory: URL, create: Bool,
                                        holdingDirectory: Int32? = nil) -> Result<Int32, SuiteFolderError> {
        var info = stat()
        if lstat(directory.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) != 0 {
            return .failure(.io("directory is offline", EAGAIN))
        }
        let dfd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dfd >= 0 else {
            let e = errno
            return .failure(e == ENOENT ? .missing : e == ELOOP || e == ENOTDIR ? .notOrdinary("the directory")
                                                                                  : .io("open directory", e))
        }
        defer { close(dfd) }
        if let holdingDirectory {
            var expected = stat(), live = stat()
            guard fstat(holdingDirectory, &expected) == 0, fstat(dfd, &live) == 0,
                  CatalogueReadDirectory.Identity(expected) == CatalogueReadDirectory.Identity(live)
            else { return .failure(.changed) }
        }
        if create, mkdirat(dfd, ContainerFile.folderName, 0o755) != 0 {
            let e = errno
            if e != EEXIST { return .failure(.io("mkdir", e)) }
        }
        if fstatat(dfd, ContainerFile.folderName, &info, AT_SYMLINK_NOFOLLOW) == 0,
           info.st_flags & UInt32(SF_DATALESS) != 0 {
            return .failure(.io(".archivesuite is offline", EAGAIN))
        }
        let sfd = openat(dfd, ContainerFile.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard sfd >= 0 else {
            let e = errno
            return .failure(e == ENOENT ? .missing : e == ELOOP || e == ENOTDIR
                            ? .notOrdinary(ContainerFile.folderName) : .io("open", e))
        }
        return .success(sfd)
    }

    // MARK: Reading

    private struct VersionDTO: Decodable { let schemaVersion: Int }

    static func read<D: Codable & Equatable & Sendable>(_ sfd: Int32, _ name: String, version: Int) -> ContainerLoad<D> {
        var st = stat()
        if fstatat(sfd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_flags & UInt32(SF_DATALESS) != 0 {
            return .unreadable("offline")
        }
        let fd = openat(sfd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            let e = errno
            return e == ENOENT ? .missing : .unreadable(e == ELOOP ? "a link" : "cannot open (errno \(e))")
        }
        defer { close(fd) }
        guard fstat(fd, &st) == 0 else { return .unreadable("cannot look at it") }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return .unreadable("not an ordinary file") }
        guard st.st_flags & UInt32(SF_DATALESS) == 0 else { return .unreadable("offline") }
        guard st.st_size <= Int64(ContainerFile.maxFileBytes) else { return .unreadable("over \(ContainerFile.maxFileBytes >> 20) MB") }
        guard let data = readAll(fd) else { return .unreadable("cannot read") }
        guard let v = try? decoder.decode(VersionDTO.self, from: data) else { return .unreadable("no schemaVersion") }
        if v.schemaVersion > version { return .newer }
        let log = ContainerDropLog()
        let d = decoder
        d.userInfo[ContainerDropLog.key] = log
        guard v.schemaVersion >= 1, let doc = try? d.decode(D.self, from: data) else {
            return .unreadable("not a document this build reads")
        }
        return .loaded(doc, makeStamp(st, dropped: log.dropped))
    }

    private static func readAll(_ fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { return data }
            data.append(buffer, count: n)
            if data.count > ContainerFile.maxFileBytes { return nil }
        }
    }

    static func cloudDocument(from fd: Int32, stat info: stat) throws -> Data {
        guard info.st_flags & UInt32(SF_DATALESS) == 0,
              info.st_size > 0, info.st_size <= ContainerFile.maxFileBytes, let data = readAll(fd) else {
            throw CatalogueCloudSync.Refusal.unreadable
        }
        try verifyCloudDocument(data)
        return data
    }

    static func verifyCloudDocument(_ data: Data) throws {
        try CatalogueJSON.check(data, maximumBytes: ContainerFile.maxFileBytes, maximumValues: 5_000_000)
        let log = ContainerDropLog()
        let d = decoder
        d.userInfo[ContainerDropLog.key] = log
        let version = try containerVersion(data)
        guard (1...ContainerFile.schemaVersion).contains(version) else { throw CatalogueCloudSync.Refusal.incompatible }
        _ = try d.decode(ContainerFile.self, from: data)
        guard !log.dropped else { throw CatalogueCloudSync.Refusal.incompatible }
    }

    private static func containerVersion(_ data: Data) throws -> Int {
        try decoder.decode(VersionDTO.self, from: data).schemaVersion
    }

    // MARK: Writing

    /// Writes `document`; returns its stamp and, where the old one was set aside, the name it now has.
    @discardableResult
    static func write<D: Codable & Equatable & Sendable>(
        _ document: D, in directory: URL, name: String, version: Int, expecting: ContainerFileStamp?,
        settingAside: Bool = false, holdingDirectory: Int32? = nil
    ) throws -> (stamp: ContainerFileStamp, setAside: String?) {
        try CatalogueReadDirectory.withoutDownload {
            try writeLocal(document, in: directory, name: name, version: version, expecting: expecting,
                           settingAside: settingAside, holdingDirectory: holdingDirectory)
        }
    }

    private static func writeLocal<D: Codable & Equatable & Sendable>(
        _ document: D, in directory: URL, name: String, version: Int, expecting: ContainerFileStamp?,
        settingAside: Bool, holdingDirectory: Int32?
    ) throws -> (stamp: ContainerFileStamp, setAside: String?) {
        var data = try encoder.encode(document)
        guard data.count <= ContainerFile.maxFileBytes else { throw ContainerWriteError.tooBig }

        let grantedDirectory = ordinaryDirectoryIdentity(directory.path)
        let sfd: Int32
        switch openSuiteFolder(directory, create: true, holdingDirectory: holdingDirectory) {
        case .success(let fd): sfd = fd
        case .failure(.changed): throw ContainerWriteError.changedSinceRead
        case .failure(.missing): throw ContainerWriteError.io("open directory", ENOENT)
        case .failure(.notOrdinary(let what)): throw ContainerWriteError.notOrdinary(what)
        case .failure(.io(let what, let e)): throw ContainerWriteError.io(what, e)
        }
        defer { close(sfd) }

        // Held from the check to the rename; advisory, and every writer goes through here.
        try lock(sfd)
        defer { flock(sfd, LOCK_UN) }

        var exists = true
        // A set-aside happens only once the new document is written and synced, so a failed write leaves the old
        // one where it was.
        var settingAsideNow = false
        let current: ContainerLoad<D> = read(sfd, name, version: version)
        switch current {
        case .missing:
            if expecting != nil { throw ContainerWriteError.changedSinceRead }
            exists = false
        case .loaded(_, let stamp):
            guard let expecting, stamp == expecting else { throw ContainerWriteError.changedSinceRead }
            if stamp.droppedOnReading {
                guard settingAside else {
                    throw ContainerWriteError.refusedExisting("holds values this build does not read")
                }
                settingAsideNow = true
            }
        case .newer:
            throw ContainerWriteError.refusedExisting("of a newer schemaVersion")
        case .unreadable(let why):
            var st = stat()
            if fstatat(sfd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
                guard st.st_mode & S_IFMT == S_IFREG else { throw ContainerWriteError.notOrdinary(name) }
                guard st.st_flags & UInt32(SF_DATALESS) == 0 else { throw ContainerWriteError.refusedExisting("offline") }
            }
            guard settingAside else { throw ContainerWriteError.refusedExisting(why) }
            settingAsideNow = true
        }

        if name == ContainerFile.fileName {
            let canExchange = CatalogueWriter.supportsContainerExchange(on: sfd)
            let versioned = encoder
            if exists, !settingAsideNow, let expecting {
                let source = try CatalogueWriter.readCloudContainer(name, descriptor: sfd)
                var current = stat()
                guard fstatat(sfd, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
                      CatalogueReadDirectory.FileVersion(current) == source.1,
                      makeStamp(current, dropped: false) == expecting else { throw ContainerWriteError.changedSinceRead }
                if canExchange {
                    let previous = try CloudCatalogueRevision(source.0, container: true)
                    versioned.userInfo[ContainerFile.cloudParentsKey] = [previous.id]
                    data = try versioned.encode(document)
                    guard data.count <= ContainerFile.maxFileBytes else { throw ContainerWriteError.tooBig }
                    let suitePath = directory.appendingPathComponent(ContainerFile.folderName, isDirectory: true).path
                    var openedSuite = stat()
                    guard let grantedDirectory, fstat(sfd, &openedSuite) == 0 else { throw ContainerWriteError.changedSinceRead }
                    let grantedSuite = CatalogueReadDirectory.Identity(openedSuite)
                    let written = try CatalogueWriter.publishCloudContainer(data, replacing: source, descriptor: sfd) {
                        // APFS can spell an ancestor alias differently in F_GETPATH. Recheck both live
                        // directory identities and refuse a replacement or symlink at either final name.
                        guard ordinaryDirectoryIdentity(directory.path) == grantedDirectory,
                              ordinaryDirectoryIdentity(suitePath) == grantedSuite else {
                            throw ContainerWriteError.changedSinceRead
                        }
                    }
                    return (makeStamp(written, dropped: false), nil)
                }
                guard try containerVersion(source.0) == 1 else { throw CatalogueWriter.Failure.unsupportedVolume }
            } else if canExchange {
                versioned.userInfo[ContainerFile.cloudParentsKey] = [UUID]()
                data = try versioned.encode(document)
                guard data.count <= ContainerFile.maxFileBytes else { throw ContainerWriteError.tooBig }
            }
        }

        let temp = ".\(name).\(UUID().uuidString).tmp"
        let fd = openat(sfd, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw ContainerWriteError.io("create", errno) }
        var renamed = false
        var written = stat()
        defer { if !renamed { unlinkat(sfd, temp, 0) } }
        do {
            defer { close(fd) }
            try data.withUnsafeBytes { raw in
                var off = 0
                while off < raw.count {
                    let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
                    if n < 0 { if errno == EINTR { continue }; throw ContainerWriteError.io("write", errno) }
                    off += n
                }
            }
            guard fsync(fd) == 0 else { throw ContainerWriteError.io("fsync", errno) }
            // The written file's stamp, taken now so nothing can fail once it is in place: a rename keeps the
            // inode, size and modification time.
            guard fstat(fd, &written) == 0 else { throw ContainerWriteError.io("stat", errno) }
        }
        var asideName: String?
        if settingAsideNow {
            asideName = try setAside(sfd, name)
            exists = false
        }
        // A first document is put in place only if none appeared meanwhile, even from a writer that skips the lock.
        var flags: UInt32 = exists ? 0 : UInt32(RENAME_EXCL)
        while renameatx_np(sfd, temp, sfd, name, flags) != 0 {
            let e = errno
            if let asideName {
                // The set-aside document goes back if the new one could not take its place; no retry without the
                // exclusive flag (`setAside` needed it, so the volume has it).
                renameatx_np(sfd, asideName, sfd, name, UInt32(RENAME_EXCL))
                throw e == EEXIST ? ContainerWriteError.changedSinceRead : ContainerWriteError.io("rename", e)
            }
            if e == EEXIST { throw ContainerWriteError.changedSinceRead }
            // A volume without exclusive rename: the check above, under the lock where there is one, stands in.
            guard flags != 0, e == ENOTSUP || e == EOPNOTSUPP || e == EINVAL else {
                throw ContainerWriteError.io("rename", e)
            }
            var st = stat()
            if fstatat(sfd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 { throw ContainerWriteError.changedSinceRead }
            flags = 0
        }
        renamed = true
        var published = stat()
        guard fstatat(sfd, name, &published, AT_SYMLINK_NOFOLLOW) == 0,
              CatalogueReadDirectory.FileVersion(published).matchesAcrossRename(.init(written)) else {
            throw ContainerWriteError.changedSinceRead
        }
        return (makeStamp(published, dropped: false), asideName)
    }

    /// Takes the exclusive `flock` on `.archivesuite`, waiting up to `lockWait`; a volume without locks goes ahead.
    private static func lock(_ sfd: Int32) throws {
        let deadline = Date().addingTimeInterval(lockWait)
        while flock(sfd, LOCK_EX | LOCK_NB) != 0 {
            let e = errno
            if e == ENOTSUP || e == EOPNOTSUPP { return }   // a volume without locks: the checks still hold
            guard e == EWOULDBLOCK || e == EINTR else { throw ContainerWriteError.io("flock", e) }
            guard Date() < deadline else { throw ContainerWriteError.busy }
            usleep(20_000)
        }
    }

    /// Renames the document in place to `<name>.set-aside-<UTC stamp>-<id>`, never over another file; returns that name.
    private static func setAside(_ sfd: Int32, _ name: String) throws -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let aside = "\(name).set-aside-\(f.string(from: Date()))-\(UUID().uuidString.prefix(8))"
        guard renameatx_np(sfd, name, sfd, aside, UInt32(RENAME_EXCL)) == 0 else {
            throw ContainerWriteError.io("set aside", errno)
        }
        return aside
    }

    // MARK: Helpers

    /// Throws `.tooBig` when `document` would be written past `limit`, as `write` would: a caller that writes several
    /// folders all or nothing checks each when it prepares it, before any is written (W49.ct-file-size-cap).
    public static func checkSize<D: Encodable>(_ document: D, limit: Int = ContainerFile.maxFileBytes) throws {
        let sizingEncoder = encoder
        if document is ContainerFile {
            // A normal update carries one UUID parent. Reserve that overhead when a caller preflights a group.
            sizingEncoder.userInfo[ContainerFile.cloudParentsKey] = [UUID()]
        }
        guard try sizingEncoder.encode(document).count <= limit else { throw ContainerWriteError.tooBig }
    }

    /// `document` as it reads back once written: dates in whole seconds, as the file stores them. nil if it does not
    /// encode. Lets a writer compare what it wrote with what a later read finds.
    public static func asStored<D: Codable>(_ document: D) -> D? {
        guard let data = try? encoder.encode(document) else { return nil }
        return try? decoder.decode(D.self, from: data)
    }

    private static func ordinaryDirectoryIdentity(_ path: String) -> CatalogueReadDirectory.Identity? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        return .init(info)
    }

    static func fileType(_ url: URL) -> mode_t? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return st.st_mode & S_IFMT
    }

    private static func makeStamp(_ st: stat, dropped: Bool) -> ContainerFileStamp {
        ContainerFileStamp(inode: UInt64(st.st_ino), size: Int64(st.st_size),
                           modifiedSeconds: Int(st.st_mtimespec.tv_sec),
                           modifiedNanoseconds: Int(st.st_mtimespec.tv_nsec), changedSeconds: st.st_ctimespec.tv_sec,
                           changedNanoseconds: st.st_ctimespec.tv_nsec, droppedOnReading: dropped)
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = (try? isoWhole.parse(s)) ?? (try? isoFractional.parse(s)) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not ISO 8601"))
        }
        return d
    }
    // Value-type Sendable format styles: safe for concurrent reads without locking (W49.core-iso8601-sendable).
    private static let isoWhole = Date.ISO8601FormatStyle()
    private static let isoFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
