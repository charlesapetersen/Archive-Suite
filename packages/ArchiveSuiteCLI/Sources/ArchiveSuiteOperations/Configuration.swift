import CryptoKit
import Darwin
import Foundation

struct GrantInput: Codable, Sendable {
    let kind: Kind
    let path: String
    let mode: ArchiveMode?
    let excluded: Bool
    let excludePaths: [String]
    let excludeFolders: [UUID]
    let writeActions: [ArchiveWriteAction]?
    let improveOCRSupport: String?

    enum Kind: String, Codable, Sendable { case archive, notes }
    enum ArchiveMode: String, Codable, Sendable { case adopted, legacy }

    static func decode(_ data: Data) throws -> [Self] {
        guard let objects = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              objects.count <= 64 else { throw ReadFailure.invalidRequest }
        return try objects.map { object in
            guard Set(object.keys).isSubset(of: ["kind", "path", "mode", "excluded", "excludePaths", "excludeFolders",
                                                 "writeActions", "improveOCRSupport"]),
                  let rawKind = object["kind"] as? String, let kind = Kind(rawValue: rawKind),
                  let path = object["path"] as? String else { throw ReadFailure.invalidRequest }
            var fields = object
            fields["excluded"] = fields["excluded"] ?? false
            fields["excludePaths"] = fields["excludePaths"] ?? [String]()
            fields["excludeFolders"] = fields["excludeFolders"] ?? [String]()
            let input = try JSONDecoder().decode(Self.self, from: Wire.json(fields))
            let actions = input.writeActions ?? []
            guard input.excludePaths.count <= 256, input.excludeFolders.count <= 256,
                  Set(actions).count == actions.count, actions.allSatisfy({ $0.kind == kind }),
                  !actions.contains(.cataloguePropose) || input.mode == .adopted,
                  actions.contains(.stageImproveOCR) == (input.improveOCRSupport != nil),
                  kind == .notes || input.excludeFolders.isEmpty,
                  (kind == .archive && input.mode != nil)
                    || (kind == .notes && input.mode == nil && URL(fileURLWithPath: path).pathExtension == "archivenotes") else {
                throw ReadFailure.invalidRequest
            }
            return input
        }
    }
}

struct Grant: Codable, Sendable {
    let id: UUID
    let input: GrantInput
    let rootIdentity: String
    let ocrSupport: OCRSupportConnection?

    func root() throws -> LocalRoot {
        let root = try LocalRoot(path: input.path)
        guard root.identity == rootIdentity, root.path.utf8.elementsEqual(input.path.utf8) else {
            throw ReadFailure.unavailable
        }
        return root
    }
}

struct Configuration: Codable, Sendable {
    let secret: Data
    let generation: UUID
    let grants: [Grant]
    var desktop: DesktopSelection? = nil

    private enum CodingKeys: CodingKey { case secret, generation, grants }

    func selects(_ grant: Grant) -> Bool { desktop?.includes(grant) ?? true }

    var key: SymmetricKey { SymmetricKey(data: secret) }

    static var empty: Self {
        let key = SymmetricKey(size: .bits256)
        return Self(secret: key.withUnsafeBytes { Data($0) }, generation: UUID(), grants: [])
    }

    func replacing(with inputs: [GrantInput], storage: Storage) throws -> Self {
        var grants: [Grant] = []
        var identities = Set<String>()
        for input in inputs {
            let root = try LocalRoot(path: input.path)
            let parts = root.path.components(separatedBy: "/")
            let enclosing = input.kind == .notes ? parts.dropLast() : parts[...]
            guard !storage.conflicts(with: root.path), identities.insert(root.identity).inserted,
                  !enclosing.contains(where: { $0.lowercased().hasSuffix(".archivenotes") }) else {
                throw ReadFailure.invalidRequest
            }
            for relative in input.excludePaths {
                _ = try root.withEntry(relative, directory: true) { fd, _ in try LocalFiles.path(fd) }
            }
            let support = try input.improveOCRSupport.map { try OCRSupportConnection(path: $0, storage: storage) }
            let normalized = GrantInput(kind: input.kind, path: root.path, mode: input.mode, excluded: input.excluded,
                                        excludePaths: input.excludePaths, excludeFolders: input.excludeFolders,
                                        writeActions: input.writeActions, improveOCRSupport: support?.path)
            let id = self.grants.first {
                $0.rootIdentity == root.identity && $0.input.kind == input.kind
                    && $0.input.path.utf8.elementsEqual(root.path.utf8)
            }?.id ?? UUID()
            grants.append(Grant(id: id, input: normalized, rootIdentity: root.identity, ocrSupport: support))
        }
        for support in grants.compactMap(\.ocrSupport) {
            try support.requireOutside(grants)
        }
        for library in grants where library.input.kind == .notes {
            guard !grants.contains(where: {
                $0.id != library.id && LocalFiles.contains(library.input.path, $0.input.path)
            }) else { throw ReadFailure.invalidRequest }
        }
        return Self(secret: secret, generation: UUID(), grants: grants)
    }

    func cacheSignature(_ visibility: Visibility) throws -> String {
        var fields = ["fts5-v1", generation.uuidString, visibility.grant.id.uuidString, visibility.root.identity,
                      Wire.sha(try Wire.encode(visibility.exclusions))]
        if let desktop { fields.append(try desktop.cachePolicy(for: grants)) }
        return Wire.sha(try Wire.encode(fields))
    }

    func grant(_ id: UUID, kind: GrantInput.Kind) throws -> Grant {
        guard let grant = grants.first(where: {
            $0.id == id && $0.input.kind == kind && !$0.input.excluded && selects($0)
        }) else {
            throw ReadFailure.notFound
        }
        return grant
    }
}

enum ArchiveWriteAction: String, Codable, Sendable {
    case cataloguePropose = "catalogue_propose"
    case stageImproveOCR = "stage_improve_ocr"
    case notesCreate = "notes_create"
    case notesAppend = "notes_append"
    case notesTrash = "notes_trash"

    var kind: GrantInput.Kind {
        switch self {
        case .cataloguePropose, .stageImproveOCR: .archive
        case .notesCreate, .notesAppend, .notesTrash: .notes
        }
    }
}

struct Storage: Sendable {
    let config: URL
    let cache: URL

    static var standard: Self {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Self(config: home.appendingPathComponent("Library/Application Support/ArchiveSuiteCLI"),
                    cache: home.appendingPathComponent("Library/Caches/ArchiveSuiteCLI"))
    }

    func conflicts(with path: String) -> Bool {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let blocked = [config.path, cache.path, library.appendingPathComponent("Containers").path,
                       library.appendingPathComponent("Group Containers").path]
        return blocked.contains {
            let lhs = path.folding(options: [.caseInsensitive], locale: nil)
            let rhs = $0.folding(options: [.caseInsensitive], locale: nil)
            return LocalFiles.contains(lhs, rhs) || LocalFiles.contains(rhs, lhs)
        }
    }

    func withLock<T>(_ body: () throws -> T) throws -> T {
        let lock = try acquireLock()
        return try withExtendedLifetime(lock, body)
    }

    func acquireLock() throws -> FileHandle {
        try acquireNamedLock("lock")
    }

    func acquireScopeLock(_ scope: UUID) throws -> FileHandle {
        try acquireNamedLock("lock-\(scope.uuidString)")
    }

    func acquireAllLocks(scopes: [UUID]) throws -> [FileHandle] {
        var handles: [FileHandle] = [try acquireLock()]
        for scope in Set(scopes).sorted(by: { $0.uuidString < $1.uuidString }) {
            handles.append(try acquireScopeLock(scope))
        }
        return handles
    }

    private func acquireNamedLock(_ name: String) throws -> FileHandle {
        try prepare(config)
        try prepare(cache)
        let path = config.appendingPathComponent(name).path
        let fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        let lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try Self.checkPrivate(fd, type: S_IFREG)
        let start = ContinuousClock.now
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard (errno == EWOULDBLOCK || errno == EINTR), start.duration(to: .now) < .seconds(5) else {
                throw ReadFailure.unavailable
            }
            usleep(50_000)
        }
        return lock
    }

    func load() throws -> Configuration? {
        let fd = open(config.appendingPathComponent("config.json").path,
                      O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd) }
        try Self.checkPrivate(fd, type: S_IFREG)
        let configuration = try JSONDecoder().decode(Configuration.self, from: LocalFiles.read(fd, limit: Wire.requestLimit))
        guard configuration.secret.count == 32 else { throw ReadFailure.unavailable }
        return configuration
    }

    func save(_ configuration: Configuration) throws {
        let data = try Wire.encode(configuration)
        guard data.count <= Wire.requestLimit else { throw ReadFailure.tooLarge }
        let temporary = config.appendingPathComponent(UUID().uuidString).path
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd); unlink(temporary) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try handle.write(contentsOf: data)
        guard fsync(fd) == 0, rename(temporary, config.appendingPathComponent("config.json").path) == 0 else {
            throw ReadFailure.unavailable
        }
    }

    private func prepare(_ url: URL) throws {
        let parent = url.deletingLastPathComponent()
        let parentFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parentFD >= 0 else { throw ReadFailure.unavailable }
        defer { close(parentFD) }
        let name = url.lastPathComponent
        if mkdirat(parentFD, name, 0o700) != 0 && errno != EEXIST { throw ReadFailure.unavailable }
        let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd) }
        try Self.checkPrivate(fd, type: S_IFDIR)
    }

    static func checkPrivate(_ fd: Int32, type: mode_t) throws {
        let info = try LocalFiles.info(fd)
        guard info.st_mode & S_IFMT == type, info.st_mode & 0o077 == 0, info.st_uid == geteuid(),
              type == S_IFDIR || info.st_nlink == 1 else { throw ReadFailure.unavailable }
    }
}
