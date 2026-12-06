import ArchiveCore
import Darwin
import Foundation
import SQLite3

struct IndexFailure: Error {}

/// One file per configured scope, opened under the process lock. A transient index stays in memory.
final class SearchIndex {
    struct Hit {
        let ref: String
        let snippet: String
    }

    private let connection: OpaquePointer

    convenience init(_ url: URL) throws {
        let fd = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd) }
        try Storage.checkPrivate(fd, type: S_IFREG)
        for suffix in ["-journal", "-wal", "-shm"] {
            let name = url.path + suffix
            let sidecar = open(name, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            if sidecar < 0 && errno == ENOENT { continue }
            guard sidecar >= 0 else { throw IndexFailure() }
            defer { close(sidecar) }
            do { try Storage.checkPrivate(sidecar, type: S_IFREG) } catch { throw IndexFailure() }
        }
        try self.init(path: url.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW)
    }

    convenience init() throws {
        try self.init(path: ":memory:", flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
    }

    private init(path: String, flags: Int32) throws {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(path, &connection, flags, nil)
        guard status == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw IndexFailure()
        }
        self.connection = connection
        sqlite3_busy_timeout(connection, 1_000)
        try execute("PRAGMA journal_mode=DELETE")
        try execute("PRAGMA temp_store=MEMORY")
        try execute("PRAGMA secure_delete=ON")
        try execute("PRAGMA trusted_schema=OFF")
        try execute("CREATE TABLE IF NOT EXISTS state (signature TEXT PRIMARY KEY, dependencies BLOB)")
        try execute("CREATE TABLE IF NOT EXISTS records (ref TEXT PRIMARY KEY, stamp TEXT NOT NULL, payload BLOB NOT NULL, lookup TEXT NOT NULL)")
        try execute("""
            CREATE VIRTUAL TABLE IF NOT EXISTS fulltext USING fts5(
                ref UNINDEXED, lookup, body, tokenize='unicode61 remove_diacritics 2'
            )
            """)
    }

    deinit { sqlite3_close(connection) }

    func signature() throws -> String? {
        try use("SELECT signature FROM state LIMIT 1") { statement in
            try Self.row(statement) ? Self.text(statement, 0) : nil
        }
    }

    func setSignature(_ value: String) throws {
        try execute("DELETE FROM state")
        try use("INSERT INTO state(signature) VALUES (?)") { statement in
            try Self.bind(value, 1, statement)
            try Self.done(statement)
        }
    }

    func dependencies() throws -> Data? {
        try use("SELECT dependencies FROM state LIMIT 1") { statement in
            guard try Self.row(statement), let bytes = sqlite3_column_blob(statement, 0) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        }
    }

    func setDependencies(_ value: Data) throws {
        if try dependencies() == value { return }
        try use("UPDATE state SET dependencies = ?") { statement in
            let result = value.withUnsafeBytes {
                sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32($0.count), Self.transient)
            }
            guard result == SQLITE_OK else { throw IndexFailure() }
            try Self.done(statement)
        }
    }

    func refs() throws -> Set<String> {
        try use("SELECT ref FROM records") { statement in
            var result = Set<String>()
            while try Self.row(statement) { result.insert(Self.text(statement, 0)) }
            return result
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func payload(ref: String, stamp: String) throws -> Data? {
        try use("SELECT payload FROM records WHERE ref = ? AND stamp = ?") { statement in
            try Self.bind(ref, 1, statement)
            try Self.bind(stamp, 2, statement)
            guard try Self.row(statement) else { return nil }
            let size = Int(sqlite3_column_bytes(statement, 0))
            guard size > 0 else { return Data() }
            guard let bytes = sqlite3_column_blob(statement, 0) else { throw IndexFailure() }
            return Data(bytes: bytes, count: size)
        }
    }

    func store(ref: String, stamp: String, payload: @autoclosure () throws -> Data, lookup: String, body: String) throws {
        let same = try use("SELECT 1 FROM records WHERE ref = ? AND stamp = ? AND lookup = ?") { statement in
            try Self.bind(ref, 1, statement)
            try Self.bind(stamp, 2, statement)
            try Self.bind(lookup, 3, statement)
            return try Self.row(statement)
        }
        if same { return }
        let payloadData = try payload()
        let rowID = try use("""
            INSERT INTO records VALUES (?, ?, ?, ?)
            ON CONFLICT(ref) DO UPDATE SET stamp = excluded.stamp, payload = excluded.payload, lookup = excluded.lookup
            RETURNING rowid
            """) { statement in
            try Self.bind(ref, 1, statement)
            try Self.bind(stamp, 2, statement)
            let result = payloadData.withUnsafeBytes {
                sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), Self.transient)
            }
            try Self.bind(lookup, 4, statement)
            guard result == SQLITE_OK, try Self.row(statement) else { throw IndexFailure() }
            let rowID = sqlite3_column_int64(statement, 0)
            try Self.done(statement)
            return rowID
        }
        try use("DELETE FROM fulltext WHERE rowid = ?") { statement in
            guard sqlite3_bind_int64(statement, 1, rowID) == SQLITE_OK else { throw IndexFailure() }
            try Self.done(statement)
        }
        try use("INSERT INTO fulltext(rowid, ref, lookup, body) VALUES (?, ?, ?, ?)") { statement in
            guard sqlite3_bind_int64(statement, 1, rowID) == SQLITE_OK else { throw IndexFailure() }
            try Self.bind(ref, 2, statement)
            try Self.bind(lookup, 3, statement)
            try Self.bind(body, 4, statement)
            try Self.done(statement)
        }
    }

    func indexText(_ body: String, at index: Int) throws {
        try use("INSERT INTO fulltext(rowid, ref, body) VALUES (?, ?, ?)") { statement in
            guard sqlite3_bind_int64(statement, 1, Int64(index) + 1) == SQLITE_OK else { throw IndexFailure() }
            try Self.bind(String(index), 2, statement)
            try Self.bind(body, 3, statement)
            try Self.done(statement)
        }
    }

    func hits(_ query: String, allowed: Set<String>? = nil) throws -> [Hit] {
        if query.isEmpty { return (allowed ?? []).sorted().map { Hit(ref: $0, snippet: "") } }
        guard let expression = AdvancedSearchText.ftsExpression(op: .allWords, text: query, column: nil)
        else { return [] }
        // Language, quote and punctuation handling belong to the shared literal FTS expression.
        return try use("""
            SELECT ref, snippet(fulltext, 2, '', '', ' … ', 24)
            FROM fulltext WHERE fulltext MATCH ? ORDER BY bm25(fulltext, 0.0, 2.0, 1.0), ref
            """) { statement in
            try Self.bind(expression, 1, statement)
            var hits: [Hit] = []
            while try Self.row(statement) {
                let ref = Self.text(statement, 0)
                if allowed?.contains(ref) != false {
                    hits.append(Hit(ref: ref, snippet: Wire.prefix(Self.text(statement, 1), bytes: 512)))
                }
            }
            return hits
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw IndexFailure() }
    }

    private func use<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement
        else { throw IndexFailure() }
        defer { sqlite3_finalize(statement) }
        return try body(statement)
    }

    private static func row(_ statement: OpaquePointer) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw IndexFailure()
        }
    }

    private static func done(_ statement: OpaquePointer) throws {
        guard try !row(statement) else { throw IndexFailure() }
    }

    private static func text(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let bytes = sqlite3_column_text(statement, index) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, index))),
                      as: UTF8.self)
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func bind(_ value: String, _ index: Int32, _ statement: OpaquePointer) throws {
        guard value.utf8.count <= Int32.max,
              sqlite3_bind_text(statement, index, value, Int32(value.utf8.count), transient) == SQLITE_OK
        else { throw IndexFailure() }
    }
}

extension Storage {
    private func indexURL(_ scope: UUID) -> URL {
        cache.appendingPathComponent(scope.uuidString + ".sqlite3")
    }

    func catalogueMemoryURL(_ scope: UUID) -> URL {
        cache.appendingPathComponent(scope.uuidString + ".catalogue-memory.json")
    }

    func catalogueMemory(scope: UUID) -> CatalogueReader.ReadMemory? {
        let url = catalogueMemoryURL(scope)
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard (try? Self.checkPrivate(fd, type: S_IFREG)) != nil,
              let data = try? LocalFiles.read(fd, limit: 64 * 1024 * 1024) else { return nil }
        return try? JSONDecoder().decode(CatalogueReader.ReadMemory.self, from: data)
    }

    func saveCatalogueMemory(_ memory: CatalogueReader.ReadMemory, scope: UUID) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(memory) else { return }
        let url = catalogueMemoryURL(scope)
        if let existing = try? Data(contentsOf: url), existing == data { return }
        let temp = cache.appendingPathComponent(UUID().uuidString + ".tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd); unlink(temp.path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard (try? handle.write(contentsOf: data)) != nil else { return }
        _ = rename(temp.path, url.path)
    }

    func verifiedIndex(scope: UUID, signature: String, visible: Set<String>) throws -> SearchIndex {
        func existing() throws -> SearchIndex? {
            let index = try SearchIndex(indexURL(scope))
            guard try index.signature() == signature, try index.refs().isSubset(of: visible) else { return nil }
            return index
        }
        do {
            if let index = try existing() { return index }
        } catch is IndexFailure {
            // The next open starts from the currently visible inventory.
        }
        try retireIndex(scope: scope)
        let index = try SearchIndex(indexURL(scope))
        try index.setSignature(signature)
        return index
    }

    func fence(scope: UUID, when verify: (SearchIndex) throws -> Bool) throws {
        func isValid() throws -> Bool {
            let path = indexURL(scope)
            var info = stat()
            if lstat(path.path, &info) != 0 {
                if errno == ENOENT { return false }
                throw ReadFailure.unavailable
            }
            return try verify(SearchIndex(path))
        }
        do {
            if try isValid() { return }
        } catch is IndexFailure {
            // Discard unreadable or obsolete disposable indexes.
        }
        try retire(scope: scope)
    }

    private func retireIndex(scope: UUID) throws {
        let prefix = scope.uuidString + ".sqlite3"
        try withCacheDirectory { fd in
            for suffix in ["", "-journal", "-wal", "-shm"] { try removeCacheFile(prefix + suffix, in: fd) }
        }
    }

    func retire(scope: UUID) throws {
        try retireIndex(scope: scope)
        try withCacheDirectory { fd in
            try removeCacheFile(scope.uuidString + ".catalogue-memory.json", in: fd)
        }
    }

    func retireAll() throws {
        try withCacheDirectory { fd in
            for name in try LocalFiles.entries(fd) {
                if name.hasSuffix(".catalogue-memory.json") {
                    let stem = String(name.dropLast(".catalogue-memory.json".count))
                    if UUID(uuidString: stem) != nil { try removeCacheFile(name, in: fd) }
                    continue
                }
                let parts = name.components(separatedBy: ".sqlite3")
                guard parts.count == 2, ["", "-journal", "-wal", "-shm"].contains(parts[1]),
                      UUID(uuidString: parts[0]) != nil else { continue }
                try removeCacheFile(name, in: fd)
            }
        }
    }

    private func withCacheDirectory<T>(_ body: (Int32) throws -> T) throws -> T {
        let fd = open(cache.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ReadFailure.unavailable }
        defer { close(fd) }
        try Self.checkPrivate(fd, type: S_IFDIR)
        return try body(fd)
    }

    private func removeCacheFile(_ name: String, in fd: Int32) throws {
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return }
            throw ReadFailure.unavailable
        }
        let type = info.st_mode & S_IFMT
        // Removing an unexpected hard link would change the linked file's inode outside the cache.
        guard info.st_uid == geteuid(), type == S_IFLNK || (type == S_IFREG && info.st_nlink == 1)
        else { throw ReadFailure.unavailable }
        if unlinkat(fd, name, 0) != 0 && errno != ENOENT { throw ReadFailure.unavailable }
    }
}
