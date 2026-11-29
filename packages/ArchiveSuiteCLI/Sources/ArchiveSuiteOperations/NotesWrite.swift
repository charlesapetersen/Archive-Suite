import ArchiveCore
import ArchiveNotesCore
import Foundation

extension NotesView {
    static func write(_ request: NotesWriteRequest, grant: Grant, configuration: Configuration,
                      storage: Storage, encoder: PageEncoder) async throws -> (WriteOutcome, OrganizationFile.Lease) {
        let (visibility, lease, snapshot, view) = try CorpusWalker.withDatalessMaterializationDisabled {
            let visibility = try Visibility(grant, in: configuration)
            guard visibility.allows("organization.json"), visibility.allows("items") else {
                throw ReadFailure.notFound
            }
            let root = URL(fileURLWithPath: visibility.root.path, isDirectory: true)
            let lease = try OrganizationFile.Lease(root: root, identity: visibility.root.identity)
            try lease.requireNoPendingAppChanges()
            let snapshot = try lease.snapshot()
            let view = try NotesView(visibility, configuration: configuration)
            guard view.inventory.graph.revision == snapshot.map({ Wire.sha($0.bytes) }) ?? "missing" else {
                throw ReadFailure.conflict
            }
            return (visibility, lease, snapshot, view)
        }
        let store = NoteStore(root: URL(fileURLWithPath: visibility.root.path))
        let authorize: @Sendable () throws -> Void = {
            try CorpusWalker.withDatalessMaterializationDisabled {
                let current = try Visibility(grant, in: configuration)
                guard current.exclusions == visibility.exclusions,
                      try lease.snapshot()?.bytes == snapshot?.bytes else { throw ReadFailure.conflict }
            }
        }
        switch request.change {
        case .create(let fields):
            guard let folder = try view.inventory.graph.folders.first(where: { try view.folderRef($0.id) == fields.folder }),
                  let snapshot else { throw ReadFailure.notFound }
            let now = Date()
            let id = UUID()
            let (blocks, recheck) = try view.writeBlocks(fields.blocks, kind: fields.kind)
            let item = Item(id: id, kind: fields.kind, title: fields.title, date: fields.date,
                            datePrecision: fields.precision, dateUncertain: false, tags: fields.tags,
                            zotero: [], roundup: false, created: now, modified: now, schema: 1,
                            blocks: blocks, unknownFrontMatter: [])
            let relative = "items/" + id.uuidString.lowercased()
            guard visibility.allows(relative), visibility.allows(relative + "/" + NoteStore.sanitizedTitle(item.title) + ".md")
            else { throw ReadFailure.notFound }
            _ = try encoder.single(["ref": String(repeating: "A", count: 43), "status": "created"])
            try storage.retire(scope: request.scope)
            let identity = try await store.createGuarded(item, in: lease) {
                try authorize()
                try recheck()
            }
            let ref = try view.noteReference(id, directoryIdentity: identity)
            var graph = snapshot.graph
            graph.memberships.append(.init(itemId: id, folderId: folder.id, addedAt: now))
            do {
                try lease.publish(graph, generation: UUID(), replacing: snapshot)
                return (WriteOutcome(bytes: try encoder.single(["ref": ref, "status": "created"]), recoveryReference: ref), lease)
            } catch { throw WriteRecovery(reference: ref) }
        case .append(let existing, let content):
            let (occurrence, item, revision) = try view.writeBase(existing)
            let (blocks, recheck) = try view.writeBlocks(content, kind: item.kind)
            let bytes = try encoder.single(["ref": existing.ref, "status": "appended"])
            try storage.retire(scope: request.scope)
            do {
                try await store.appendGuarded(occurrence.id, filename: occurrence.filename,
                                              directoryIdentity: occurrence.directoryIdentity,
                                              revision: revision, blocks: blocks, in: lease) {
                    try authorize()
                    try recheck()
                }
            } catch NoteStore.GuardedError.uncertain {
                throw WriteRecovery(reference: existing.ref)
            }
            return (WriteOutcome(bytes: bytes, recoveryReference: existing.ref), lease)
        case .trash(let existing):
            let (occurrence, _, revision) = try view.writeBase(existing)
            let name = occurrence.id.uuidString.lowercased()
            guard try visibility.allowsTree("items/" + name), try visibility.allowsTree("Trash/" + name)
            else { throw ReadFailure.notFound }
            let folders = snapshot?.graph.memberships.filter { $0.itemId == occurrence.id }.map(\.folderId) ?? []
            let bytes = try encoder.single(["ref": existing.ref, "status": "trashed"])
            try storage.retire(scope: request.scope)
            do {
                try await store.trashGuarded(occurrence.id, filename: occurrence.filename,
                                             directoryIdentity: occurrence.directoryIdentity, revision: revision,
                                             formerFolders: folders, in: lease) {
                    try authorize()
                    let current = try Visibility(grant, in: configuration)
                    guard try current.allowsTree("items/" + name), try current.allowsTree("Trash/" + name)
                    else { throw ReadFailure.notFound }
                }
            } catch NoteStore.GuardedError.interruptedTrash {
                throw WriteRecovery(reference: existing.ref)
            }
            if let snapshot, !folders.isEmpty {
                var graph = snapshot.graph
                graph.memberships.removeAll { $0.itemId == occurrence.id }
                do {
                    try lease.publish(graph, generation: UUID(), replacing: snapshot)
                } catch { throw WriteRecovery(reference: existing.ref) }
            }
            return (WriteOutcome(bytes: bytes, recoveryReference: existing.ref), lease)
        }
    }

    private func writeBase(_ input: NotesWriteRequest.Existing)
        throws -> (NoteOccurrence, Item, GuardedNoteRevision) {
        guard let occurrence = byID.values.first(where: { $0.ref == input.ref }) else { throw ReadFailure.notFound }
        let (item, revision) = try inventory.material(occurrence)
        guard try baseToken(for: occurrence, revision: revision) == input.base else { throw ReadFailure.conflict }
        return (occurrence, item, revision)
    }

    func baseToken(for occurrence: NoteOccurrence, revision: GuardedNoteRevision) throws -> String {
        try Wire.token("note-base", [configuration.generation.uuidString, occurrence.ref,
                                     occurrence.relative, revision.value], key: configuration.key)
    }

    private func noteReference(_ id: UUID, directoryIdentity: String) throws -> String {
        try Wire.token("note", [inventory.visibility.grant.id.uuidString, id.uuidString.lowercased(),
                                directoryIdentity], key: configuration.key)
    }

    private func writeBlocks(_ content: [NotesWriteRequest.Content], kind: Item.Kind)
        throws -> ([Block], @Sendable () throws -> Void) {
        let initial = try CorpusWalker.withDatalessMaterializationDisabled { try resolveBlocks(content, kind: kind) }
        let configuration = configuration
        let grant = inventory.visibility.grant
        return (initial.blocks, {
            try CorpusWalker.withDatalessMaterializationDisabled {
                guard !content.allSatisfy({ $0.source == nil }) else { return }
                let current = try NotesView(Visibility(grant, in: configuration), configuration: configuration)
                    .resolveBlocks(content, kind: kind)
                guard initial.blocks == current.blocks, initial.versions == current.versions else {
                    throw ReadFailure.conflict
                }
            }
        })
    }

    private func resolveBlocks(_ content: [NotesWriteRequest.Content], kind: Item.Kind)
        throws -> (blocks: [Block], versions: [String]) {
        var versions: [String] = []
        var archiveScopes: [UUID: ArchiveView] = [:]
        let links = ReaderLinks(configuration)
        let blocks = try content.map { input -> Block in
            guard let source = input.source else {
                return Block(kind: .freeform, markdown: input.markdown ?? "", unknownHeaderFields: [])
            }
            switch kind {
            case .note:
                guard source.blockIndex == nil else { throw ReadFailure.invalidRequest }
                let archive: ArchiveView
                if let cached = archiveScopes[source.scope] {
                    archive = cached
                } else {
                    let grant = try configuration.grant(source.scope, kind: .archive)
                    archive = try ArchiveView(Visibility(grant, in: configuration),
                                              configuration: configuration, metadata: false)
                    archiveScopes[source.scope] = archive
                }
                let pdf = try archive.record(source.ref).pdf
                guard let link = links.link(archive.visibility, relative: pdf.relative, pageIndex: source.pageIndex),
                      let stamp = links.visiblePDF(pdf.relative, in: archive.visibility, page: source.pageIndex.map { $0 + 1 }),
                      stamp == pdf.version else { throw ReadFailure.notFound }
                versions.append(stamp.stamp)
                return Block(kind: source.pageIndex == nil ? .readerDoc : .readerPage,
                             source: SourceAnchor(link: link.absoluteString, page: source.pageIndex.map { $0 + 1 }),
                             markdown: input.markdown ?? "", unknownHeaderFields: [])
            case .extract:
                guard source.scope == inventory.visibility.grant.id, input.markdown == nil,
                      source.pageIndex == nil, let index = source.blockIndex else { throw ReadFailure.invalidRequest }
                guard let occurrence = byID.values.first(where: { $0.ref == source.ref }) else {
                    throw ReadFailure.notFound
                }
                let (item, revision) = try inventory.material(occurrence)
                guard item.kind == .note, item.blocks.allSatisfy(isShareableSourceBlock),
                      let passage = item.passage(at: index), !passage.markdown.isEmpty else {
                    throw ReadFailure.notFound
                }
                // The agent surface drafts text. The app's editor can copy assets when needed.
                guard !passage.markdown.contains("assets/") else { throw ReadFailure.invalidRequest }
                if let link = passage.source?.link {
                    guard let stamp = readerSource(link).stamp else { throw ReadFailure.notFound }
                    versions.append(stamp)
                }
                versions.append(revision.value)
                return Block(kind: .notePassage,
                             source: .notePassage(sourceNoteId: item.id, sourceBlockIndex: index,
                                                  sourceTitle: item.title, sourceDateDisplay: ""),
                             markdown: passage.markdown, unknownHeaderFields: [])
            }
        }
        guard blocks.reduce(0, { $0 + $1.markdown.utf8.count }) <= NotesWriteRequest.Content.byteLimit else {
            throw ReadFailure.tooLarge
        }
        return (blocks, versions)
    }
}


extension Item {
    /// Notes' jump target counts leading prose as the first segment, followed by block chips.
    private var leadingPassage: String? {
        trailingBodyRaw.flatMap { $0.isEmpty ? nil : $0 }
    }

    var passageCount: Int { blocks.count + (leadingPassage == nil ? 0 : 1) }

    func passage(at ordinal: Int) -> (markdown: String, source: SourceAnchor?)? {
        if ordinal == 0, let leadingPassage { return (leadingPassage, nil) }
        let index = ordinal - (leadingPassage == nil ? 0 : 1)
        guard blocks.indices.contains(index) else { return nil }
        return (blocks[index].markdown, blocks[index].source)
    }
}
