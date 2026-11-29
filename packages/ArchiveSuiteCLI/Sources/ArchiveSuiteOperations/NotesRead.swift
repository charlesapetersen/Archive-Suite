import ArchiveCore
import ArchiveNotesCore
import CryptoKit
import Darwin
import Foundation

struct NotesGraph {
    let folders: [VFolder]
    let placements: [UUID: Set<UUID>]
    let excludedItems: Set<UUID>
    let revision: String

    init(_ visibility: Visibility) throws {
        let exclusions = Set(visibility.grant.input.excludeFolders)
        if !exclusions.isEmpty {
            // The app marks its organization as pending before changing the SQLite graph.
            // An older mirror cannot prove that a note is still outside an excluded folder.
            try visibility.root.withRoot { root in
                var info = stat()
                if fstatat(root, OrganizationFile.appWriterStateName, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT { return }
                guard try visibility.root.read(OrganizationFile.appWriterStateName, limit: 1) == Data([0])
                else { throw ReadFailure.unavailable }
            }
        }
        guard let data = try visibility.optionalData("organization.json", limit: 64 * 1024 * 1024) else {
            guard exclusions.isEmpty else { throw ReadFailure.unavailable }
            folders = []
            placements = [:]
            excludedItems = []
            revision = "missing"
            return
        }
        guard let graph = try? OrganizationFile.graph(in: data) else { throw ReadFailure.unavailable }
        var nodes: [UUID: VFolder] = [:]
        var ids = Set<UUID>()
        for folder in graph.folders {
            guard ids.insert(folder.id).inserted else { throw ReadFailure.unavailable }
            if folder.kind == .normal { nodes[folder.id] = folder }
        }
        guard exclusions.isSubset(of: Set(nodes.keys)) else { throw ReadFailure.unavailable }
        var children: [UUID: [UUID]] = [:]
        var queue: [UUID] = []
        for node in nodes.values {
            if let parent = node.parentId {
                guard nodes[parent] != nil else { throw ReadFailure.unavailable }
                children[parent, default: []].append(node.id)
            } else {
                queue.append(node.id)
            }
        }
        var hidden = exclusions
        var visited = 0
        while let id = queue.popLast() {
            visited += 1
            for child in children[id] ?? [] {
                if hidden.contains(id) { hidden.insert(child) }
                queue.append(child)
            }
        }
        guard visited == nodes.count else { throw ReadFailure.unavailable }
        var placements: [UUID: Set<UUID>] = [:]
        var hiddenItems = Set<UUID>()
        for membership in graph.memberships {
            guard nodes[membership.folderId] != nil else { throw ReadFailure.unavailable }
            if hidden.contains(membership.folderId) { hiddenItems.insert(membership.itemId) }
            placements[membership.itemId, default: []].insert(membership.folderId)
        }
        self.placements = placements
        excludedItems = hiddenItems
        folders = nodes.values.filter { !hidden.contains($0.id) }.sorted {
            ($0.sortOrder, $0.name, $0.id.uuidString) < ($1.sortOrder, $1.name, $1.id.uuidString)
        }
        revision = Wire.sha(data)
    }
}

struct NoteOccurrence: Sendable {
    let id: UUID
    let ref: String
    let relative: String
    let version: FileVersion
    let directoryVersion: FileVersion

    var directoryIdentity: String { directoryVersion.identity }

    var filename: String { String(relative.split(separator: "/").last ?? "") }
}

struct NotesInventory {
    let visibility: Visibility
    let graph: NotesGraph
    let occurrences: [NoteOccurrence]
    let revision: String

    init(_ visibility: Visibility, configuration: Configuration) throws {
        self.visibility = visibility
        graph = try NotesGraph(visibility)
        var hash = SHA256()
        hash.update(data: Data(graph.revision.utf8))
        let entries: [String]
        do {
            entries = try visibility.withDirectory("items") { fd, _ in try LocalFiles.entries(fd) }
        } catch ReadFailure.notFound {
            entries = []
        }

        var occurrences: [NoteOccurrence] = []
        var seen = Set<UUID>()
        for name in entries {
            guard let id = UUID(uuidString: name), !graph.excludedItems.contains(id) else { continue }
            let rootURL = URL(fileURLWithPath: visibility.root.path)
            let canonical = NoteStore.itemDir(root: rootURL, id: id).lastPathComponent
            guard name == canonical, seen.insert(id).inserted else { continue }
            let itemDir = "items/" + name
            let files: [String]
            do {
                files = try visibility.withDirectory(itemDir) { fd, _ in try LocalFiles.entries(fd) }
            } catch ReadFailure.notFound {
                continue
            }
            let markdown = files.filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".md") }
            guard markdown.count == 1, let filename = markdown.first else { continue }
            let path = itemDir + "/" + filename
            do {
                let version = try visibility.withFile(path) { _, info in FileVersion(info) }
                // The Notes app atomically replaces Markdown when saving an item. Its UUID directory
                // pins the occurrence while the file version independently fences result cursors.
                let directory = try visibility.withDirectory(itemDir) { _, info in FileVersion(info) }
                let ref = try Wire.token("note", [visibility.grant.id.uuidString, name, directory.identity],
                                         key: configuration.key)
                let entry = NoteOccurrence(id: id, ref: ref, relative: path, version: version, directoryVersion: directory)
                occurrences.append(entry)
                hash.update(data: Data((ref + "\0" + path + "\0" + version.stamp + "\0" + directory.stamp + "\0").utf8))
            } catch ReadFailure.notFound {
                continue
            }
        }
        self.occurrences = occurrences
        revision = Data(hash.finalize()).base64EncodedString()
    }

    func read(_ occurrence: NoteOccurrence) throws -> Item {
        try read(occurrence) { item, _, _ in item }
    }

    func material(_ occurrence: NoteOccurrence) throws -> (Item, GuardedNoteRevision) {
        try read(occurrence) { item, info, data in
            let version = occurrence.directoryVersion
            let placement = "\(version.changedSeconds):\(version.changedNanos)"
            return (item, GuardedNoteRevision(info: info, data: data, placement: placement))
        }
    }

    private func read<T>(_ occurrence: NoteOccurrence, project: (Item, stat, Data) throws -> T) throws -> T {
        try CorpusWalker.withDatalessMaterializationDisabled {
            try visibility.withFile(occurrence.relative) { fd, info in
                guard FileVersion(info) == occurrence.version else { throw ReadFailure.unavailable }
                let data = try LocalFiles.read(fd, limit: 64 * 1024 * 1024)
                guard let text = String(data: data, encoding: .utf8),
                      let item = try? FrontMatterCodec.decode(text), item.id == occurrence.id else {
                    throw ReadFailure.unavailable
                }
                return try project(item, info, data)
            }
        }
    }
}

struct VisibleNote {
    let kind: Item.Kind
    let date: String?
    let quality: Int?
    let tags: [String]
    let title: String
    let body: String
    let provenance: [[String: String]]
}

final class NotesView {
    private let fits: @Sendable (Data) throws -> Bool
    let configuration: Configuration
    let inventory: NotesInventory
    private let readerLinks: ReaderLinks
    let byID: [UUID: NoteOccurrence]
    private var sourceStates: [String: SourceState] = [:]
    private var materials: [UUID: Item] = [:]
    private var sourcesUsed = Set<UUID>()

    private struct Dependencies: Codable {
        let archive: [String: String]
        let notes: [String: FileVersion]
    }

    struct SourceState: Equatable {
        let link: String?
        let stamp: String?
        let canonical: String?
    }

    init(_ visibility: Visibility, configuration: Configuration,
         fits: @escaping @Sendable (Data) throws -> Bool = Wire.fitsText) throws {
        self.configuration = configuration
        self.fits = fits
        inventory = try NotesInventory(visibility, configuration: configuration)
        readerLinks = ReaderLinks(configuration)
        byID = Dictionary(uniqueKeysWithValues: inventory.occurrences.map { ($0.id, $0) })
    }

    func get(ref: String, cursor: String?, format: ReadFormat, storage: Storage) throws -> Data {
        try fence(storage)
        guard let occurrence = inventory.occurrences.first(where: { $0.ref == ref }) else { throw ReadFailure.notFound }
        let note = try project(occurrence)
        var metadata: [String: Any] = ["ref": ref, "title": note.title, "kind": note.kind.rawValue,
                                       "tags": note.tags, "provenance": note.provenance]
        metadata["date"] = note.date
        metadata["quality"] = note.quality
        metadata["link"] = notesLink(occurrence.id, block: nil)?.absoluteString
        let actions = inventory.visibility.grant.input.writeActions ?? []
        let canChange = actions.contains(.notesAppend) || actions.contains(.notesTrash)
        let canDraft = actions.contains(.notesCreate) || actions.contains(.notesAppend)
        if canChange || canDraft {
            let (item, revision) = try inventory.material(occurrence)
            if canChange { metadata["notesBase"] = try baseToken(for: occurrence, revision: revision) }
            if canDraft, item.kind == .note, item.blocks.allSatisfy(isShareableSourceBlock) {
                metadata["passageCount"] = item.passageCount
            }
        }
        let encoder = try pageEncoder(format, "notes_get", [ref])
        let result = try encoder.chunk(note.body, field: "body", cursor: cursor, metadata: metadata)
        try revalidate()
        return result
    }

    func search(query: String, kind: ReadRequest.NoteKind?, folder: String?,
                page: ReadRequest.ListPage, format: ReadFormat, storage: Storage) throws -> Data {
        let query = try Wire.query(query)
        let folderID = try folder.map { ref -> UUID in
            for folder in inventory.graph.folders where try folderRef(folder.id) == ref { return folder.id }
            throw ReadFailure.notFound
        }
        try fence(storage)
        var rows: [String: [String: Any]] = [:]
        let signature = try indexSignature()
        let scope = inventory.visibility.grant.id
        func attempt() throws -> [SearchIndex.Hit] {
            let index = try storage.verifiedIndex(scope: scope, signature: signature,
                                                  visible: Set(inventory.occurrences.map(\.ref)))
            var verified = Set<String>()
            try index.transaction {
                for occurrence in inventory.occurrences {
                    let note: VisibleNote
                    do {
                        note = try project(occurrence)
                    } catch ReadFailure.tooLarge {
                        continue
                    } catch ReadFailure.unavailable {
                        // Malformed Notes are unavailable individually. Verify the inventory below.
                        continue
                    }
                    verified.insert(occurrence.ref)
                    let stamp = occurrence.version.stamp + ":" + Wire.sha(Data(note.body.utf8))
                    try index.store(ref: occurrence.ref, stamp: stamp, payload: Data([0]),
                                    lookup: ([note.title] + note.tags).joined(separator: "\n"), body: note.body)
                    if let kind, note.kind.rawValue != kind.rawValue { continue }
                    if let folderID, inventory.graph.placements[occurrence.id]?.contains(folderID) != true { continue }
                    rows[occurrence.ref] = ["ref": occurrence.ref, "title": note.title, "kind": note.kind.rawValue]
                }
                guard try index.refs().isSubset(of: verified) else { throw IndexFailure() }
                try index.setDependencies(Wire.encode(capturedDependencies()))
            }
            return try index.hits(query, allowed: Set(rows.keys))
        }
        let hits: [SearchIndex.Hit]
        do {
            hits = try attempt()
        } catch is IndexFailure {
            try storage.retire(scope: scope)
            rows.removeAll()
            hits = try attempt()
        }
        let ordered = hits.compactMap { hit -> [String: Any]? in
            guard var row = rows[hit.ref] else { return nil }
            row["snippet"] = hit.snippet
            return row
        }
        let result = try pageEncoder(format, "notes_search", [query, kind?.rawValue ?? "", folder ?? ""])
            .list(ordered, page: page)
        try revalidate()
        return result
    }

    func folders(page: ReadRequest.ListPage, format: ReadFormat, storage: Storage) throws -> Data {
        try fence(storage)
        let rows: [[String: Any]] = try inventory.graph.folders.map { folder in
            var row: [String: Any] = ["ref": try folderRef(folder.id), "label": folder.name]
            if let parent = folder.parentId { row["parentRef"] = try folderRef(parent) }
            return row
        }
        let result = try pageEncoder(format, "notes_folders", []).list(rows, page: page)
        try revalidate()
        return result
    }

    func notesLink(_ id: UUID, block: Int?) -> URL? {
        guard configuration.grants.filter({ $0.input.kind == .notes }).count == 1, byID[id] != nil
        else { return nil }
        return DurableLink.notesOpen(id: id, block: block).url
    }

    func openLink(_ ref: String, storage: Storage) throws -> URL {
        try fence(storage)
        guard let occurrence = inventory.occurrences.first(where: { $0.ref == ref }) else { throw ReadFailure.notFound }
        _ = try inventory.read(occurrence)
        guard let link = notesLink(occurrence.id, block: nil) else { throw ReadFailure.unavailable }
        try revalidate()
        return link
    }

    func folderRef(_ id: UUID) throws -> String {
        try Wire.token("folder", [inventory.visibility.grant.id.uuidString, id.uuidString], key: configuration.key)
    }

    private func item(_ occurrence: NoteOccurrence) throws -> Item {
        if let saved = materials[occurrence.id] { return saved }
        let item = try inventory.read(occurrence)
        materials[occurrence.id] = item
        return item
    }

    private func project(_ occurrence: NoteOccurrence) throws -> VisibleNote {
        let item = try materials[occurrence.id] ?? inventory.read(occurrence)
        var parts = [item.trailingBodyRaw].compactMap { $0 }
        var provenance: [[String: String]] = []
        var withheld = false
        for block in item.blocks {
            guard !block.headerless else {
                withheld = true
                continue
            }
            switch block.kind {
            case .freeform where block.source == nil:
                parts.append(block.markdown)
                continue
            case .readerDoc, .readerPage:
                if let raw = block.source?.link, let link = readerSource(raw).link {
                    parts.append(block.markdown)
                    provenance.append(["kind": block.kind.rawValue, "link": link])
                    continue
                }
            case .notePassage:
                if let target = block.source?.notePassageTarget, let source = byID[target.id],
                   let note = try? self.item(source), note.kind == .note, note.blocks.allSatisfy(isShareableSourceBlock) {
                    sourcesUsed.insert(source.id)
                    parts.append(block.markdown)
                    var sourceRecord = ["kind": block.kind.rawValue, "ref": source.ref]
                    sourceRecord["link"] = notesLink(target.id, block: target.block)?.absoluteString
                    provenance.append(sourceRecord)
                    continue
                }
            default:
                break
            }
            withheld = true
        }
        // Notes can seed an extract title from its first attached snapshot line.
        let title = item.kind == .extract && withheld ? "Extract" : item.title
        return VisibleNote(kind: item.kind, date: item.date, quality: item.quality, tags: item.tags,
                           title: title, body: parts.joined(separator: "\n"), provenance: provenance)
    }

    func isShareableSourceBlock(_ block: Block) -> Bool {
        guard !block.headerless else { return false }
        switch block.kind {
        case .freeform:
            return block.source == nil
        case .readerDoc, .readerPage:
            return block.source?.link.map { readerSource($0).link != nil } ?? false
        default:
            return false
        }
    }

    func readerSource(_ raw: String) -> SourceState {
        if let cached = sourceStates[raw] { return cached }
        let state = resolve(raw)
        sourceStates[raw] = state
        return state
    }

    private func resolve(_ raw: String, validatePage: Bool = true) -> SourceState {
        let hidden = SourceState(link: nil, stamp: nil, canonical: nil)
        guard let url = URL(string: raw),
              case let .readerReveal(guid, relative, page, jpeg)? = DurableLink(url: url),
              relative.lowercased().hasSuffix(".pdf"),
              let visibility = readerLinks.location(for: guid),
              let version = readerLinks.visiblePDF(relative, in: visibility, page: validatePage ? page : nil) else { return hidden }
        var stamps = [visibility.root.identity, relative]
        stamps.append(version.stamp)
        if let jpeg {
            guard ArchiveInventory.admitsParent(of: jpeg),
                  ["jpg", "jpeg"].contains(URL(fileURLWithPath: jpeg).pathExtension.lowercased()),
                  let jpegVersion = try? visibility.withFile(jpeg, { fd, info in
                      guard try LocalFiles.path(fd).utf8.elementsEqual((visibility.root.path + "/" + jpeg).utf8)
                      else { throw ReadFailure.notFound }
                      return FileVersion(info)
                  }) else { return hidden }
            stamps.append(jpegVersion.stamp)
        }
        let canonical = DurableLink.readerReveal(rootGUID: guid, relativePath: relative, page: page).url
        let dependency = DurableLink.readerReveal(rootGUID: guid, relativePath: relative, page: page,
                                                  jpegRelativePath: jpeg).url
        return SourceState(link: canonical.absoluteString, stamp: stamps.joined(separator: "\n"),
                           canonical: dependency.absoluteString)
    }

    private func sourceRevision() throws -> String {
        let stamps = sourceStates.sorted { $0.key < $1.key }.map { key, state in
            [Wire.sha(Data(key.utf8)), state.stamp ?? ""]
        }
        return Wire.sha(try Wire.encode([readerLinks.revision, Wire.sha(try Wire.encode(stamps))]))
    }

    private func indexSignature() throws -> String {
        Wire.sha(try Wire.encode([configuration.cacheSignature(inventory.visibility), inventory.graph.revision]))
    }

    private func capturedDependencies() -> Dependencies {
        let publicSources = sourceStates.values.compactMap { state -> (String, String)? in
            guard let canonical = state.canonical, let stamp = state.stamp else { return nil }
            return (canonical, stamp)
        }
        let notes = sourcesUsed.compactMap { id in byID[id].map { (id.uuidString, $0.version) } }
        return Dependencies(archive: Dictionary(publicSources, uniquingKeysWith: { first, _ in first }),
                            notes: Dictionary(uniqueKeysWithValues: notes))
    }

    func cacheIsCurrent(_ index: SearchIndex) throws -> Bool {
        let visible = Set(inventory.occurrences.map(\.ref))
        guard try index.signature() == indexSignature(), try index.refs().isSubset(of: visible),
              let data = try index.dependencies(),
              let previous = try? JSONDecoder().decode(Dependencies.self, from: data)
        else { return false }
        return previous.archive.allSatisfy { link, stamp in resolve(link, validatePage: false).stamp == stamp }
            && previous.notes.allSatisfy { id, version in UUID(uuidString: id).flatMap { byID[$0]?.version } == version }
    }

    private func fence(_ storage: Storage) throws {
        try storage.fence(scope: inventory.visibility.grant.id, when: cacheIsCurrent)
    }

    private func pageEncoder(_ format: ReadFormat, _ operation: String, _ fields: [String]) throws -> PageEncoder {
        let binding = Wire.sha(try Wire.encode([operation, indexSignature(), inventory.revision, sourceRevision()] + fields))
        return PageEncoder(format: format, key: configuration.key, binding: binding, fits: fits)
    }

    private func revalidate() throws {
        let visibility = try Visibility(inventory.visibility.grant, in: configuration)
        guard visibility.exclusions == inventory.visibility.exclusions,
              try NotesInventory(visibility, configuration: configuration).revision == inventory.revision,
              sourceStates.allSatisfy({ raw, state in
                  // A previously authorized page stays verified while its exact source version holds.
                  resolve(raw, validatePage: state.link == nil) == state
              })
        else { throw ReadFailure.unavailable }
        try readerLinks.revalidate()
    }
}
