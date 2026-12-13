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
    struct Passage {
        let index: Int
        let id: UUID?
        let markdown: String
    }

    let kind: Item.Kind
    let date: String?
    let datePrecision: Item.DatePrecision?
    let dateUncertain: Bool
    let quality: Int?
    let tags: [String]
    let title: String
    let body: String
    let provenance: [[String: String]]
    let zotero: [ZoteroRef]
    let passages: [Passage]
    let sourceCounts: [UUID: Int]

    var chronologyDate: String? { Item.archiveDate(date, precision: datePrecision)?.wireValue ?? date }
    var people: [String] { zotero.compactMap(\.citation) + provenance.compactMap { $0["display"] } }
    var lookup: String { ([title] + tags + zotero.map(\.itemKey) + people).joined(separator: "\n") }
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
        var derived: [[String: Any]] = []
        if note.kind == .note {
            for candidate in inventory.occurrences where candidate.id != occurrence.id {
                try Task.checkCancellation()
                guard let item = try readableItem(candidate), item.kind == .extract else { continue }
                let extract = project(item)
                if let count = extract.sourceCounts[occurrence.id] {
                    derived.append(derivedExtract(candidate, note: extract, count: count))
                }
            }
        }
        var metadata = try self.metadata(occurrence, note: note, derived: derived)
        metadata["provenance"] = note.provenance
        metadata["zotero"] = note.zotero.map { ref in
            var fields = ["selectLink": ref.selectLink, "itemKey": ref.itemKey]
            fields["citation"] = ref.citation
            return fields
        }
        metadata["blocks"] = note.passages.compactMap { passage -> [String: Any]? in
            guard let id = passage.id else { return nil }
            return ["blockId": id.uuidString.lowercased(), "blockIndex": passage.index]
        }
        if note.passages.count == 1 { metadata["blockId"] = note.passages.first?.id?.uuidString.lowercased() }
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

    func search(query: String, kind: ReadRequest.NoteKind?, folder: String?, chronology options: ReadRequest.Chronology,
                tag: String?,
                page: ReadRequest.ListPage, format: ReadFormat, storage: Storage) throws -> Data {
        let query = try Wire.query(query)
        let tag = try tag.map(ChronologyFilter.filterText)
        let chronology = try ChronologyFilter(options)
        let folderID = try folder.map { ref -> UUID in
            for folder in inventory.graph.folders where try folderRef(folder.id) == ref { return folder.id }
            throw ReadFailure.notFound
        }
        try fence(storage)
        var matches: [String: (occurrence: NoteOccurrence, date: Int?)] = [:]
        var derived: [UUID: [[String: Any]]] = [:]
        var unreadableCount = 0
        let signature = try indexSignature()
        let scope = inventory.visibility.grant.id
        func attempt() throws -> [SearchIndex.Hit] {
            let index = try storage.verifiedIndex(scope: scope, signature: signature,
                                                  visible: Set(inventory.occurrences.map(\.ref)))
            var verified = Set<String>()
            try index.transaction {
                for occurrence in inventory.occurrences {
                    try Task.checkCancellation()
                    guard let item = try readableItem(occurrence) else {
                        unreadableCount += 1
                        continue
                    }
                    let note = project(item)
                    if note.kind == .extract {
                        for (sourceID, count) in note.sourceCounts {
                            derived[sourceID, default: []].append(derivedExtract(occurrence, note: note, count: count))
                        }
                    }
                    verified.insert(occurrence.ref)
                    let stamp = occurrence.version.stamp + ":" + Wire.sha(Data(note.body.utf8))
                    try index.store(ref: occurrence.ref, stamp: stamp, payload: Data([0]),
                                    lookup: note.lookup, body: note.body)
                    if let kind, note.kind.rawValue != kind.rawValue { continue }
                    if let folderID, inventory.graph.placements[occurrence.id]?.contains(folderID) != true { continue }
                    guard ChronologyFilter.matchesTag(tag, in: note.tags),
                          chronology.matches(date: note.chronologyDate, people: note.people) else { continue }
                    matches[occurrence.ref] = (occurrence, note.chronologyDate.flatMap(AdvancedSearchText.dateKeys)?.lower)
                }
                guard try index.refs().isSubset(of: verified) else { throw IndexFailure() }
                try index.setDependencies(Wire.encode(capturedDependencies()))
            }
            return try index.hits(query, allowed: Set(matches.keys))
        }
        let hits: [SearchIndex.Hit]
        do {
            hits = try attempt()
        } catch is IndexFailure {
            try storage.retire(scope: scope)
            matches.removeAll()
            derived.removeAll()
            unreadableCount = 0
            hits = try attempt()
        }
        let ordered = chronology.ordered(hits) { matches[$0]?.date }
        let encoder = try pageEncoder(format, "notes_search", [query, kind?.rawValue ?? "", folder ?? "", tag ?? ""]
                                      + chronology.binding)
        var envelopeMetadata: [String: Any] = ["complete": unreadableCount == 0]
        if unreadableCount > 0 { envelopeMetadata["unreadableCount"] = unreadableCount }
        let result = try encoder.list(ordered, page: page, metadata: envelopeMetadata) { hit in
            guard let occurrence = matches[hit.ref]?.occurrence else { throw ReadFailure.unavailable }
            let note = try project(occurrence)
            var row = try metadata(occurrence, note: note, derived: derived[occurrence.id] ?? [])
            row["snippet"] = hit.snippet
            if let (passage, snippet) = try matchingPassage(in: note, query: query) {
                row["blockIndex"] = passage.index
                row["blockId"] = passage.id?.uuidString.lowercased()
                row["snippet"] = snippet
            }
            return row
        }
        try revalidate()
        return result
    }

    private func metadata(_ occurrence: NoteOccurrence, note: VisibleNote, derived: [[String: Any]]) throws -> [String: Any] {
        var result: [String: Any] = ["ref": occurrence.ref, "title": note.title, "kind": note.kind.rawValue,
                                     "dateUncertain": note.dateUncertain, "tags": note.tags,
                                     "folders": try placements(of: occurrence.id)]
        result["date"] = note.date
        result["datePrecision"] = note.datePrecision?.rawValue
        result["quality"] = note.quality
        result["derivedExtracts"] = derived.sorted {
            // Built by derivedExtract(), with a stable scoped ref to break title ties.
            (($0["title"] as? String ?? ""), ($0["ref"] as? String ?? ""))
                < (($1["title"] as? String ?? ""), ($1["ref"] as? String ?? ""))
        }
        return result
    }

    private func derivedExtract(_ occurrence: NoteOccurrence, note: VisibleNote, count: Int) -> [String: Any] {
        ["ref": occurrence.ref, "title": note.title, "passageCount": count]
    }

    private func placements(of id: UUID) throws -> [[String: String]] {
        let placed = inventory.graph.placements[id] ?? []
        return try inventory.graph.folders.filter { placed.contains($0.id) }.map {
            ["ref": try folderRef($0.id), "label": $0.name]
        }
    }

    private func matchingPassage(in note: VisibleNote, query: String) throws -> (VisibleNote.Passage, String)? {
        guard !query.isEmpty, !note.passages.isEmpty else { return nil }
        let index = try SearchIndex()
        try index.transaction {
            for (offset, passage) in note.passages.enumerated() {
                try index.indexText(passage.markdown, at: offset)
            }
        }
        guard let hit = try index.hits(query).first, let offset = Int(hit.ref) else { return nil }
        return (note.passages[offset], hit.snippet)
    }

    func stats(breakdown: ReadRequest.NotesBreakdown, page: ReadRequest.ListPage, format: ReadFormat,
               storage: Storage) throws -> Data {
        try fence(storage)
        var values: [String: Int] = [:]
        var counts: [String: Int] = [:]
        var withDates = 0
        var withTags = 0
        var withZotero = 0
        for occurrence in inventory.occurrences {
            try Task.checkCancellation()
            guard let item = try readableItem(occurrence) else { continue }
            let date = Item.archiveDate(item.date, precision: item.datePrecision)?.wireValue ?? item.date
            counts[item.kind.rawValue, default: 0] += 1
            if date != nil { withDates += 1 }
            if !item.tags.isEmpty { withTags += 1 }
            if !item.zotero.isEmpty || item.blocks.contains(where: isShareableZoteroBlock) { withZotero += 1 }
            let groups: [String]
            switch breakdown {
            case .tags: groups = item.tags
            case .dates: groups = [date].compactMap { $0 }
            case .kinds: groups = [item.kind.rawValue]
            case .folders: groups = try (inventory.graph.placements[item.id] ?? []).map(folderRef)
            }
            for value in Set(groups) { values[value, default: 0] += 1 }
        }
        let labels = breakdown == .folders ? try Dictionary(uniqueKeysWithValues: inventory.graph.folders.map {
            (try folderRef($0.id), $0.name)
        }) : [:]
        let rows = values.sorted { $0.key < $1.key }.map { value, count -> [String: Any] in
            var row: [String: Any] = ["value": value, "count": count]
            row["label"] = labels[value]
            return row
        }
        let metadata: [String: Any] = ["total": counts.values.reduce(0, +), "byKind": counts, "withDates": withDates,
                                       "withTags": withTags, "withZotero": withZotero]
        let result = try pageEncoder(format, "notes_stats", [breakdown.rawValue])
            .list(rows, page: page, metadata: metadata)
        try revalidate()
        return result
    }

    func resolve(id: UUID, block: Int?, storage: Storage) throws -> LinkResolution {
        try fence(storage)
        guard let occurrence = byID[id], let item = try readableItem(occurrence) else {
            try revalidate()
            return .missing
        }
        let note = project(item)
        var fields: [String: Any] = ["ref": occurrence.ref, "kind": note.kind.rawValue, "title": note.title,
                                     "container": ["folders": try placements(of: id)]]
        if let block {
            guard let passage = note.passages.first(where: { $0.index == block }) else {
                try revalidate()
                return .missing
            }
            fields["blockIndex"] = block
            fields["blockId"] = passage.id?.uuidString.lowercased()
        }
        try revalidate()
        return .resolved(fields)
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
        project(try materials[occurrence.id] ?? inventory.read(occurrence))
    }

    private func readableItem(_ occurrence: NoteOccurrence) throws -> Item? {
        do {
            return try materials[occurrence.id] ?? inventory.read(occurrence)
        } catch ReadFailure.tooLarge {
            return nil
        } catch ReadFailure.unavailable {
            // Verify the inventory again before publishing any result.
            return nil
        }
    }

    private func project(_ item: Item) -> VisibleNote {
        var parts = [item.trailingBodyRaw].compactMap { $0 }
        var passages: [VisibleNote.Passage] = []
        let leadingCount = item.passageCount - item.blocks.count
        if leadingCount > 0, let leading = item.trailingBodyRaw {
            passages.append(.init(index: 0, id: nil, markdown: leading))
        }
        var provenance: [[String: String]] = []
        var sourceCounts: [UUID: Int] = [:]
        var withheld = false
        for (index, block) in item.blocks.enumerated() {
            func include(_ source: [String: String]? = nil) {
                parts.append(block.markdown)
                passages.append(.init(index: index + leadingCount, id: block.blockId, markdown: block.markdown))
                if let source { provenance.append(source) }
            }
            guard !block.headerless else {
                withheld = true
                continue
            }
            switch block.kind {
            case .freeform where block.source == nil:
                include()
                continue
            case .readerDoc, .readerPage:
                if let raw = block.source?.link, let link = readerSource(raw).link {
                    include(["kind": block.kind.rawValue, "link": link])
                    continue
                }
            case .zoteroItem, .zoteroAttachment:
                if isShareableZoteroBlock(block) {
                    var record = ["kind": block.kind.rawValue]
                    record["selectLink"] = block.source?.zoteroSelect
                    record["display"] = block.source?.display
                    record["page"] = block.source?.page.map(String.init)
                    include(record)
                    continue
                }
            case .notePassage:
                if let target = block.source?.notePassageTarget, let source = byID[target.id],
                   let note = try? self.item(source), note.kind == .note, note.blocks.allSatisfy(isShareableSourceBlock) {
                    sourcesUsed.insert(source.id)
                    sourceCounts[source.id, default: 0] += 1
                    var sourceRecord = ["kind": block.kind.rawValue, "ref": source.ref]
                    let stableIndex = block.source?.sourceBlockId.flatMap { id in
                        note.blocks.firstIndex { $0.blockId == id }.map { $0 + note.passageCount - note.blocks.count }
                    }
                    sourceRecord["link"] = notesLink(target.id, block: stableIndex ?? target.block)?.absoluteString
                    include(sourceRecord)
                    continue
                }
            default:
                break
            }
            withheld = true
        }
        // Notes can seed an extract title from its first attached snapshot line.
        let title = item.kind == .extract && withheld ? "Extract" : item.title
        return VisibleNote(kind: item.kind, date: item.date, datePrecision: item.datePrecision, dateUncertain: item.dateUncertain,
                           quality: item.quality, tags: item.tags, title: title, body: parts.joined(separator: "\n"),
                           provenance: provenance, zotero: item.zotero, passages: passages, sourceCounts: sourceCounts)
    }

    func isShareableSourceBlock(_ block: Block) -> Bool {
        guard !block.headerless else { return false }
        switch block.kind {
        case .freeform:
            return block.source == nil
        case .readerDoc, .readerPage:
            return block.source?.link.map { readerSource($0).link != nil } ?? false
        case .zoteroItem, .zoteroAttachment:
            return isShareableZoteroBlock(block)
        default:
            return false
        }
    }

    private func isShareableZoteroBlock(_ block: Block) -> Bool {
        (block.kind == .zoteroItem || block.kind == .zoteroAttachment) && !block.headerless
            && block.source?.link == nil && block.source?.noteRef == nil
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
