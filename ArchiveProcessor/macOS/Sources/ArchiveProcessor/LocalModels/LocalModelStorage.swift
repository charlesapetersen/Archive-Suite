import Foundation

/// One choice for the whole app, including the background code that builds a run's settings.
/// The bookmark is the authority. The display path is never used to open or recreate a missing
/// folder. A store ID also protects against another drive appearing at the same mount point.
final class LocalModelStorage: @unchecked Sendable {
    static let shared = LocalModelStorage(defaults: .standard, runtime: LocalModelSupervisor.defaultRoot)

    enum Failure: LocalizedError {
        case unavailable, occupied, busy
        var errorDescription: String? {
            switch self {
            case .unavailable:
                "The local AI folder is unavailable. Reconnect the drive or choose a writable folder in Settings › Models. Downloads won’t switch to this Mac automatically."
            case .occupied:
                "Choose another folder. This one already contains an unrecognized “Archive Processor Models” folder."
            case .busy:
                "Wait for local AI to finish reading, downloading or removing models before changing folders."
            }
        }
    }

    private struct Selection: Codable, Sendable {
        let path: String
        let bookmark: Data
        let id: UUID
        let bookmarkIsStore: Bool?

        func root(in folder: URL) -> URL {
            bookmarkIsStore == true ? folder : folder.appending(path: LocalModelStorage.storeName, directoryHint: .isDirectory)
        }
    }

    private final class Scope {
        let folder: URL
        let needsRenewal: Bool
        private let started: Bool

        init(_ bookmark: Data) throws {
            var stale = false
            folder = try URL(resolvingBookmarkData: bookmark,
                             options: [.withSecurityScope, .withoutUI, .withoutMounting],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
            needsRenewal = stale
            started = folder.startAccessingSecurityScopedResource()
            // Processor is unsandboxed. A folder already accessible to this process may
            // need no additional grant. Either way we verify the private store on every use.
            guard started || FileManager.default.isWritableFile(atPath: folder.path) else {
                throw Failure.unavailable
            }
        }

        deinit {
            if started { folder.stopAccessingSecurityScopedResource() }
        }
    }

    private static let key = "localModelWeightsFolder"
    private static let keepRuntimeKey = "localModelWeightsUseSharedRuntime"
    private static let storeName = "Archive Processor Models"
    private static let idFile = ".archive-processor-store"
    private let defaults: UserDefaults?
    private let runtime: URL
    // The lock serializes bookmark resolution and replacement. Only the supervisor changes the
    // selection, after draining workers. The scope stays alive between operations and across awaits.
    private let lock = NSLock()
    private var saved: Data?
    private var scope: Scope?

    init(defaults: UserDefaults?, runtime: URL) {
        self.defaults = defaults
        self.runtime = runtime
        if let value = defaults?.object(forKey: Self.key) {
            saved = value as? Data ?? Data() // malformed preference is not a request to use internal storage
        }
    }

    private var selection: Selection? {
        saved.flatMap { try? JSONDecoder().decode(Selection.self, from: $0) }
    }

    var externalPath: String? {
        lock.withLock { saved == nil ? nil : scope?.folder.path ?? selection?.path ?? "Saved model folder" }
    }

    var issue: String? {
        do { _ = try externalRoot(); return nil } catch { return error.localizedDescription }
    }

    /// After a switch, weights in another folder may still need the shared software.
    var keepRuntime: Bool { defaults?.bool(forKey: Self.keepRuntimeKey) == true || externalPath != nil }

    func weightsRoot() throws -> URL { try externalRoot() ?? runtime }

    /// A custom folder can be on the startup volume. Count software and weights
    /// together unless we can establish that the volumes are different.
    static func sharesRuntimeVolume(_ folder: URL) -> Bool {
        let fm = FileManager.default
        guard let target = try? fm.attributesOfFileSystem(forPath: folder.path)[.systemNumber] as? NSNumber,
              let local = try? fm.attributesOfFileSystem(forPath: URL.applicationSupportDirectory.path)[.systemNumber] as? NSNumber
        else { return true }
        return target == local
    }

    func externalRoot() throws -> URL? {
        try lock.withLock {
            guard saved != nil else { return nil }
            guard let selection else { throw Failure.unavailable }
            do {
                let reopening = scope == nil
                if reopening { scope = try Scope(selection.bookmark) }
                guard let scope else { throw Failure.unavailable }
                let root = selection.root(in: scope.folder)
                guard Self.storeID(root) == selection.id, FileManager.default.isWritableFile(atPath: root.path) else {
                    throw Failure.unavailable
                }
                if reopening, scope.needsRenewal {
                    Task { @MainActor [weak self] in self?.renew(selection) }
                }
                return root
            } catch {
                scope = nil // retry bookmark resolution on reconnect
                throw Failure.unavailable
            }
        }
    }

    /// macOS can still resolve a stale bookmark after a rename. Refresh only the same
    /// selection, after its store ID has matched. An explicit folder change always wins.
    @MainActor
    private func renew(_ original: Selection) {
        let updated: Data? = lock.withLock {
            guard selection?.bookmark == original.bookmark, let scope,
                  let bookmark = try? scope.folder.bookmarkData(options: .withSecurityScope,
                                                                includingResourceValuesForKeys: nil, relativeTo: nil),
                  let data = try? JSONEncoder().encode(Selection(path: scope.folder.path, bookmark: bookmark,
                                                                 id: original.id, bookmarkIsStore: original.bookmarkIsStore))
            else { return nil }
            saved = data
            return data
        }
        if let updated { defaults?.set(updated, forKey: Self.key) }
    }

    private static func storeID(_ root: URL) -> UUID? {
        let id = root.appending(path: idFile)
        guard !isLink(root), !isLink(id),
              let info = try? id.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, info.fileSize == 36,
              let data = try? Data(contentsOf: id), data.count == 36 else { return nil }
        return UUID(uuidString: String(decoding: data, as: UTF8.self))
    }

    static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// Called only by the supervisor. Never adopt a pre-existing directory with unknown contents,
    /// move old weights, or create a missing parent (which might be an unplugged drive).
    @MainActor
    func select(_ folder: URL?) throws {
        let path = folder?.resolvingSymlinksInPath().path
        let internalPath = runtime.resolvingSymlinksInPath().path
        guard let folder, path != internalPath else {
            lock.withLock { saved = nil; scope = nil }
            defaults?.removeObject(forKey: Self.key)
            return
        }
        guard let path, folder.isFileURL, !path.hasPrefix(internalPath + "/"),
              let bookmark = try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                      relativeTo: nil),
              let access = try? Scope(bookmark), access.folder.resolvingSymlinksInPath().path == path else {
            throw Failure.unavailable
        }
        let directID = Self.storeID(access.folder)
        // A user may choose the recognized store itself or its parent.
        let root = directID == nil
            ? access.folder.appending(path: Self.storeName, directoryHint: .isDirectory)
            : access.folder
        let fm = FileManager.default
        let id: UUID
        if let directID {
            id = directID
        } else if fm.fileExists(atPath: root.path) || Self.isLink(root) {
            guard let existing = Self.storeID(root) else { throw Failure.occupied }
            id = existing
        } else {
            id = UUID()
            try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try Data(id.uuidString.utf8).write(to: root.appending(path: Self.idFile), options: .withoutOverwriting)
        }
        guard fm.isWritableFile(atPath: root.path) else { throw Failure.unavailable }
        let record = try JSONEncoder().encode(Selection(path: path, bookmark: bookmark, id: id,
                                                         bookmarkIsStore: directID == nil ? nil : true))
        lock.withLock { saved = record; scope = access }
        defaults?.set(true, forKey: Self.keepRuntimeKey)
        defaults?.set(record, forKey: Self.key)
    }
}
