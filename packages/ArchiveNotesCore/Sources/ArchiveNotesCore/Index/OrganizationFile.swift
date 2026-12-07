import CryptoKit
import Darwin
import Foundation

/// The graph `OrganizationFile.load` reads.
public typealias OrganizationFileGraph = (folders: [VFolder], memberships: [Membership], assignments: [TemplateAssignment])

/// Atomic export/import of the organizational graph to `organization.json` (§4).
/// The JSON file is the durable mirror: it survives DB wipes and computer moves.
public enum OrganizationFile {
    public static let appWriterStateName = ".organization-writer"

    private struct Payload: Codable {
        var schema: Int = 1
        var folders: [VFolder]
        var memberships: [Membership]
        var assignments: [TemplateAssignment]
        var agentGeneration: UUID?
    }

    public struct AgentVersion: Sendable, Equatable {
        public let generation: UUID
        public let modified: Date

        public init(generation: UUID, modified: Date) {
            self.generation = generation
            self.modified = modified
        }

        public func isNewer(than prior: Self?) -> Bool {
            guard let prior else { return true }
            return generation != prior.generation && modified > prior.modified
        }
    }

    public struct Snapshot: Sendable {
        public let graph: OrganizationFileGraph
        public let modified: Date
        public let agentGeneration: UUID?
        public let bytes: Data

        public var agentVersion: AgentVersion? {
            agentGeneration.map { AgentVersion(generation: $0, modified: modified) }
        }
    }

    /// Shared by app organization writes and guarded external writes. The app keeps a lease
    /// through its debounced mirror flush; a durable pending marker also fences crash recovery.
    public final class Lease: Sendable {
        let root: URL
        let directory: GuardedNotesDirectory
        private static let mirror = "organization.json"

        public init(root: URL, identity: String? = nil) throws {
            let canonical: URL
            if identity == nil {
                guard let path = realpath(root.path, nil) else { throw NoteStore.GuardedError.unsafe }
                defer { free(path) }
                canonical = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            } else {
                canonical = root
            }
            let directory = try GuardedNotesDirectory(root: canonical, expectedIdentity: identity)
            guard flock(directory.fd, LOCK_EX | LOCK_NB) == 0 else {
                throw NoteStore.GuardedError.conflict
            }
            self.root = canonical
            self.directory = directory
        }

        func revalidate() throws {
            _ = try GuardedNotesDirectory(root: root, expectedIdentity: NotesDiskIdentity(directory.info).value)
        }

        private func readMirror() throws -> (bytes: Data, modified: Date, info: stat)? {
            try revalidate()
            guard try directory.entry(Self.mirror) != nil else { return nil }
            return try directory.file(Self.mirror) { fd, info in
                let data = try directory.read(fd, info: info, limit: 64 * 1024 * 1024)
                let date = Date(timeIntervalSince1970:
                    Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
                return (data, date, info)
            }
        }

        public func snapshot() throws -> Snapshot? {
            guard let mirror = try readMirror() else { return nil }
            return try OrganizationFile.decode(mirror.bytes, modified: mirror.modified)
        }

        /// Read the graph for Notes, making cyclic folders reachable. The snapshot's bytes and
        /// revision still describe the original file, including when the graph cannot be decoded,
        /// so an eventual save cannot replace bytes that arrived after this read.
        public func appState() throws -> (snapshot: Snapshot?, revision: Data) {
            guard let mirror = try readMirror() else { return (nil, Data()) }
            return (try? OrganizationFile.decode(mirror.bytes, modified: mirror.modified, recoverParentCycles: true),
                    Self.revision(of: mirror.bytes))
        }

        public func requireAppRevision(_ revision: Data) throws {
            guard try Self.revision(of: readMirror()?.bytes) == revision else {
                throw NoteStore.GuardedError.conflict
            }
        }

        private static func revision(of bytes: Data?) -> Data {
            bytes.map { Data(SHA256.hash(data: $0)) } ?? Data()
        }

        public func hasPendingAppChanges() throws -> Bool {
            try revalidate()
            guard try directory.entry(OrganizationFile.appWriterStateName) != nil else { return false }
            let state = try directory.file(OrganizationFile.appWriterStateName) { fd, info in
                try directory.read(fd, info: info, limit: 1)
            }
            return state != Data([0])
        }

        public func requireNoPendingAppChanges() throws {
            if try hasPendingAppChanges() { throw NoteStore.GuardedError.conflict }
        }

        public func markPendingAppChanges() throws { try updateAppChanges(pending: true) }

        public func clearPendingAppChanges() throws { try updateAppChanges(pending: false) }

        // Reuse one allocated byte, so a folder can still commit to SQLite when the root's
        // directory is temporarily read-only and a mirror replacement cannot yet land.
        private func updateAppChanges(pending: Bool) throws {
            try revalidate()
            var flag: UInt8 = pending ? 1 : 0
            if try directory.entry(OrganizationFile.appWriterStateName) == nil {
                try directory.writeNew(OrganizationFile.appWriterStateName, data: Data([flag]))
                return
            }
            let fd = openat(directory.fd, OrganizationFile.appWriterStateName, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw directory.ioError() }
            defer { close(fd) }
            guard try directory.checkedFile(fd).st_size <= 1 else { throw NoteStore.GuardedError.unsafe }
            var previous: UInt8 = 0xff
            if pread(fd, &previous, 1, 0) == 1, previous == flag { return }
            guard pwrite(fd, &flag, 1, 0) == 1, fsync(fd) == 0 else { throw directory.ioError() }
        }

        public func publish(_ graph: OrganizationFileGraph, generation: UUID, replacing base: Snapshot?) throws {
            _ = try write(graph, generation: generation, replacing: base?.bytes)
        }

        /// Replace only the revision the app used as the base for this graph. Return the revision
        /// actually published, so queued writes can advance the same base without rereading it.
        public func publishApp(_ graph: OrganizationFileGraph, generation: UUID?,
                               replacing revision: Data) throws -> Data {
            let current = try readMirror()
            guard Self.revision(of: current?.bytes) == revision else {
                throw NoteStore.GuardedError.conflict
            }
            let written = try write(graph, generation: generation, replacing: current?.bytes)
            return Self.revision(of: written)
        }

        private func write(_ graph: OrganizationFileGraph, generation: UUID?,
                           replacing bytesBefore: Data?) throws -> Data {
            let bytes = try OrganizationFile.encode(graph, generation: generation)
            guard bytes.count <= 64 * 1024 * 1024 else { throw NoteStore.GuardedError.tooLarge }
            let base = try readMirror()
            guard base?.bytes == bytesBefore else { throw NoteStore.GuardedError.conflict }
            let name = ".organization-" + UUID().uuidString
            try directory.writeNew(name, data: bytes)
            var preserveTemporary = false
            defer { if !preserveTemporary { unlinkat(directory.fd, name, 0) } }
            // The running app compares mirror modification times when it reloads.
            if let base {
                let now = Date().timeIntervalSince1970
                let next = max(now, base.modified.timeIntervalSince1970 + 0.001)
                let seconds = Int(next.rounded(.down))
                let date = timespec(tv_sec: seconds, tv_nsec: Int((next - Double(seconds)) * 1e9))
                try directory.file(name) { fd, _ in
                    guard futimens(fd, [date, date]) == 0, fsync(fd) == 0 else { throw directory.ioError() }
                }
            }
            guard try readMirror()?.bytes == base?.bytes else { throw NoteStore.GuardedError.conflict }
            if let base {
                do {
                    try directory.replace(name, destination: Self.mirror, original: base.info,
                                          bytes: base.bytes, limit: 64 * 1024 * 1024)
                } catch NoteStore.GuardedError.uncertain {
                    preserveTemporary = true
                    throw NoteStore.GuardedError.uncertain
                }
            } else {
                try directory.moveExclusive(name, into: directory, as: Self.mirror)
            }
            return bytes
        }
    }

    public static func export(folders: [VFolder], memberships: [Membership],
                              assignments: [TemplateAssignment], to storeRoot: URL) throws {
        let lease = try Lease(root: storeRoot.resolvingSymlinksInPath())
        let current = try lease.appState()
        _ = try lease.publishApp((folders, memberships, assignments), generation: current.snapshot?.agentGeneration,
                                 replacing: current.revision)
    }

    public static func load(from storeRoot: URL) -> OrganizationFileGraph? {
        let url = storeRoot.appendingPathComponent("organization.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data, modified: .distantPast).graph
    }

    public static func graph(in bytes: Data) throws -> OrganizationFileGraph {
        try decode(bytes, modified: .distantPast).graph
    }

    private static func encode(_ graph: OrganizationFileGraph, generation: UUID?) throws -> Data {
        let payload = Payload(folders: graph.folders, memberships: graph.memberships,
                              assignments: graph.assignments, agentGeneration: generation)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(payload)
    }

    private static func decode(_ data: Data, modified: Date, recoverParentCycles: Bool = false) throws -> Snapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let payload = try decoder.decode(Payload.self, from: data)
        guard payload.schema == 1 else { throw NoteStore.GuardedError.unsafe }
        let folders = recoverParentCycles ? VFolder.breakingParentCycles(in: payload.folders) : payload.folders
        return Snapshot(graph: (folders, payload.memberships, payload.assignments), modified: modified,
                        agentGeneration: payload.agentGeneration, bytes: data)
    }
}
