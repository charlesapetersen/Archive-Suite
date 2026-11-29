import Darwin
import Foundation

extension NoteStore {
    public enum GuardedError: Error, Sendable {
        case unsafe, conflict, tooLarge, uncertain, interruptedTrash
    }

    /// Coordinate with app presenters and other NoteStore mutations. A moved presenter URL is a
    /// conflict for guarded writes, which are tied to the originally authorized occurrence.
    func coordinate<T>(_ url: URL, options: NSFileCoordinator.WritingOptions,
                       _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options,
                                                        error: &coordinationError) { coordinated in
            result = Result { try body(coordinated) }
        }
        if let result { return try result.get() }
        if let coordinationError { throw coordinationError }
        throw StoreError.writeFailed("Note write was not coordinated")
    }

    public func createGuarded(_ item: Item, in lease: OrganizationFile.Lease,
                              authorize: @Sendable () throws -> Void) throws -> String {
        let filename = Self.sanitizedTitle(item.title) + ".md"
        try requireMarkdownFilename(filename)
        try authorize()
        let root = try guardedRoot(lease)
        let items = try root.directory("items", create: true)
        let draftName = ".draft-" + UUID().uuidString
        guard mkdirat(items.fd, draftName, 0o700) == 0 else { throw items.ioError() }
        var published = false
        defer {
            if !published, let draft = try? items.directory(draftName) {
                unlinkat(draft.fd, filename, 0)
                unlinkat(draft.fd, "assets", AT_REMOVEDIR)
                unlinkat(items.fd, draftName, AT_REMOVEDIR)
            }
        }
        let draft = try items.directory(draftName)
        _ = try draft.directory("assets", create: true)
        try draft.writeNew(filename, data: Data(FrontMatterCodec.encode(item).utf8))
        let identity = NotesDiskIdentity(draft.info).value
        try authorize()
        _ = try guardedRoot(lease)
        try root.check(items, at: "items")
        try items.check(draft, at: draftName)
        try items.moveExclusive(draftName, into: items, as: itemDir(item.id).lastPathComponent)
        published = true
        return identity
    }

    public func appendGuarded(_ id: UUID, filename: String, directoryIdentity: String,
                              revision: GuardedNoteRevision, blocks: [Block], in lease: OrganizationFile.Lease,
                              authorize: @Sendable () throws -> Void) throws {
        try requireMarkdownFilename(filename)
        let url = itemDir(id).appendingPathComponent(filename)
        try coordinate(url, options: .forReplacing) { coordinated in
            guard coordinated.path == url.path else { throw GuardedError.conflict }
            let (root, items, directory) = try guardedItem(id, identity: directoryIdentity, in: lease)
            try directory.file(filename) { file, info in
                let original = try checkedOriginal(id, directory: directory, file: file, info: info, expected: revision)
                let content = try FrontMatterCodec.appending(blocks, to: original)
                let temporary = ".append-" + UUID().uuidString
                try directory.writeNew(temporary, data: Data(content.utf8), metadataFrom: file)
                var preserveTemporary = false
                defer { if !preserveTemporary { unlinkat(directory.fd, temporary, 0) } }
                try authorize()
                try checkItem(root: root, items: items, directory: directory, id: id, in: lease)
                try verifyCurrent(filename, directory: directory, file: file, info: info)
                do {
                    try directory.replace(temporary, destination: filename, original: info,
                                          bytes: Data(original.utf8), limit: 64 * 1024 * 1024)
                } catch NoteStore.GuardedError.uncertain {
                    preserveTemporary = true
                    throw GuardedError.uncertain
                }
            }
        }
    }

    public func trashGuarded(_ id: UUID, filename: String, directoryIdentity: String,
                             revision: GuardedNoteRevision, formerFolders: [UUID],
                             in lease: OrganizationFile.Lease, authorize: @Sendable () throws -> Void) throws {
        try requireMarkdownFilename(filename)
        let url = itemDir(id)
        let destination = trashedItemDir(id)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: url, options: .forDeleting,
                               writingItemAt: destination, options: .forReplacing, error: &error) { from, to in
            result = Result {
                guard from.path == url.path, to.path == destination.path else { throw GuardedError.conflict }
                let (root, items, directory) = try guardedItem(id, identity: directoryIdentity, in: lease)
                let name = url.lastPathComponent
                try directory.file(filename) { file, info in
                    _ = try checkedOriginal(id, directory: directory, file: file, info: info, expected: revision)
                    try authorize()
                    guard try directory.entry(Self.trashRecordName) == nil else { throw GuardedError.interruptedTrash }
                    let hasTrash = try root.entry("Trash") != nil
                    let trash = try root.directory("Trash", create: true)
                    var moved = false
                    defer { if !moved, !hasTrash { unlinkat(root.fd, "Trash", AT_REMOVEDIR) } }
                    guard try trash.entry(name) == nil else { throw GuardedError.conflict }
                    let record = TrashRecord(deletedAt: Date(), folderIds: formerFolders)
                    try directory.writeNew(Self.trashRecordName, data: JSONEncoder().encode(record))
                    defer { if !moved { unlinkat(directory.fd, Self.trashRecordName, 0) } }
                    try authorize()
                    try checkItem(root: root, items: items, directory: directory, id: id, in: lease)
                    try root.check(trash, at: "Trash")
                    try verifyCurrent(filename, directory: directory, file: file, info: info)
                    try items.moveExclusive(name, into: trash, as: name)
                    moved = true
                }
            }
        }
        if let result { return try result.get() }
        if let error { throw error }
        throw StoreError.writeFailed("Note trash was not coordinated")
    }

    private func requireMarkdownFilename(_ name: String) throws {
        guard !name.hasPrefix("."), name.hasSuffix(".md"), !name.contains("/"), !name.contains("\0") else {
            throw GuardedError.unsafe
        }
    }

    private func guardedRoot(_ lease: OrganizationFile.Lease) throws -> GuardedNotesDirectory {
        guard lease.root.path == rootURL.path else { throw GuardedError.unsafe }
        try lease.revalidate()
        return lease.directory
    }

    private func guardedItem(_ id: UUID, identity: String, in lease: OrganizationFile.Lease)
        throws -> (GuardedNotesDirectory, GuardedNotesDirectory, GuardedNotesDirectory) {
        let root = try guardedRoot(lease)
        let items = try root.directory("items")
        return (root, items, try items.directory(itemDir(id).lastPathComponent, identity: identity))
    }

    private func checkItem(root: GuardedNotesDirectory, items: GuardedNotesDirectory,
                           directory: GuardedNotesDirectory, id: UUID, in lease: OrganizationFile.Lease) throws {
        _ = try guardedRoot(lease)
        try root.check(items, at: "items")
        try items.check(directory, at: itemDir(id).lastPathComponent)
    }

    private func checkedOriginal(_ id: UUID, directory: GuardedNotesDirectory, file: Int32, info: stat,
                                 expected: GuardedNoteRevision) throws -> String {
        let data = try directory.read(file, info: info, limit: 64 * 1024 * 1024)
        guard GuardedNoteRevision(info: info, data: data, placement: NotesDiskIdentity.placement(directory.info)) == expected else { throw GuardedError.conflict }
        guard let text = String(data: data, encoding: .utf8), try FrontMatterCodec.decode(text).id == id else {
            throw GuardedError.unsafe
        }
        return text
    }

    private func verifyCurrent(_ filename: String, directory: GuardedNotesDirectory, file: Int32, info: stat) throws {
        guard let entry = try directory.entry(filename), NotesDiskIdentity(entry) == NotesDiskIdentity(info),
              let current = try? directory.checkedFile(file),
              NotesDiskIdentity.placement(current) == NotesDiskIdentity.placement(info) else {
            throw GuardedError.conflict
        }
    }
}
