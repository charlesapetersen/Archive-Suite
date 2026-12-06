@testable import ArchiveNotesCore
import Foundation
import Testing

struct NotesLibraryTests {
    @Test func tagSeedIsOptionalAndReadableWithoutOpeningNotes() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryTagSeed-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let file = scratch.appendingPathComponent(LibraryTagSeed.filename)
        #expect(try LibraryTagSeed.read(in: scratch) == [])
        let tags = ["20 Draft Letters", "A, B", "Écriture"]
        try JSONEncoder().encode(tags).write(to: file)
        #expect(try LibraryTagSeed.read(in: scratch) == tags)
        try Data(#"["valid", 42]"#.utf8).write(to: file)
        #expect(throws: DecodingError.self) { try LibraryTagSeed.read(in: scratch) }
    }

    @Test func opensEditsAndSearchesAnExistingLibrary() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveNotesCoreTests-\(UUID())", isDirectory: true)
        let library = scratch.appendingPathComponent("Fixture.archivenotes", isDirectory: true)
        let id = UUID()
        let itemDir = NoteStore.itemDir(root: library, id: id)
        try FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let original = """
        ---
        id: \(id.uuidString.lowercased())
        kind: note
        title: Correspondence
        created: 2026-11-27T00:00:00Z
        modified: 2026-11-27T00:00:00Z
        schema: 1
        original_key: "keep this value"
        ---
        <!-- block:freeform -->
        The al<mark>pha</mark> passage.
        """
        let mdURL = itemDir.appendingPathComponent("Correspondence.md")
        try original.write(to: mdURL, atomically: true, encoding: .utf8)

        let store = NoteStore(root: library)
        let loaded = try await store.load(id)
        #expect(loaded.blocks.first?.markdown.contains("al<mark>pha</mark>") == true)
        let mutation = try await store.withItem(id) { $0.tags = ["Letters"] }
        let saved = try String(contentsOf: mutation.ref.url, encoding: .utf8)
        #expect(saved.contains("original_key: \"keep this value\""))
        #expect(saved.contains("The al<mark>pha</mark> passage."))
        #expect(try await store.load(id).tags == ["Letters"])

        let folder = VFolder(id: UUID(), name: "Letters", sortOrder: 0, kind: .normal)
        let membership = Membership(itemId: id, folderId: folder.id, addedAt: loaded.created)
        try OrganizationFile.export(folders: [folder], memberships: [membership], assignments: [], to: library)
        let graph = try #require(OrganizationFile.load(from: library))
        #expect(graph.folders == [folder])
        #expect(graph.memberships == [membership])

        let index = NotesIndex(url: scratch.appendingPathComponent("search.sqlite"))
        try await index.open()
        try await index.upsertBatch([NoteIndexRow(item: mutation.item, mtime: mutation.ref.mtime)])
        var textRule = NotesSearchRule(field: .text, op: .contains)
        textRule.text = "alpha"
        let expression = try #require(textRule.ftsExpression)
        let hits = await index.search(expression: expression)
        #expect(hits == [id])
        #expect(await index.search("mark").isEmpty)
        let summary = try #require(await index.summary(for: id))
        let search = NotesAdvancedSearch(rules: [textRule, .folder(folder.id)])
        let context = NotesRuleContext(textHits: [textRule.id: Set(hits)], folderItems: [folder.id: [id]])
        #expect(search.matches(summary, context))
        #expect(!search.matches(summary, NotesRuleContext(textHits: context.textHits)))
        await index.close()
    }

    @Test func guardedAppendRefusesAChangeInsideTheWriteBoundary() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("GuardedNotes-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let lease = try OrganizationFile.Lease(root: scratch)
        let store = NoteStore(root: lease.root)
        let id = UUID()
        let time = Date()
        let item = Item(id: id, kind: .note, title: "Scratch", dateUncertain: false, tags: [],
                        zotero: [], roundup: false, created: time, modified: time, schema: 1,
                        blocks: [Block(kind: .freeform, markdown: "Original", unknownHeaderFields: [])],
                        unknownFrontMatter: [])
        let identity = try await store.createGuarded(item, in: lease) {}
        let file = try await store.mdURL(for: id)
        let directory = try lease.directory.directory("items").directory(id.uuidString.lowercased())
        let revision = try directory.file("Scratch.md") { fd, info in
            let data = try directory.read(fd, info: info, limit: 64 * 1024)
            return GuardedNoteRevision(info: info, data: data, placement: NotesDiskIdentity.placement(directory.info))
        }
        // A noncooperating process can still publish an edit while the app/CLI coordination is held.
        let changed = Data((FrontMatterCodec.encode(item) + " written by another process").utf8)
        await #expect(throws: NoteStore.GuardedError.conflict) {
            try await store.appendGuarded(id, filename: "Scratch.md", directoryIdentity: identity,
                                          revision: revision,
                                          blocks: [Block(kind: .freeform, markdown: "Discard this", unknownHeaderFields: [])],
                                          in: lease) {
                try changed.write(to: file, options: .atomic)
            }
        }
        #expect(try Data(contentsOf: file) == changed)
        #expect(await store.allItemIDs() == [id])
    }

    @Test func findsFormattingTagsAtValidOffsets() {
        let chars = Array("a<MARK>b")
        #expect(MarkdownSearchText.tagLength(in: chars, at: 1) == 6)
        #expect(MarkdownSearchText.tagLength(in: chars, at: -1) == nil)
        #expect(MarkdownSearchText.tagLength(in: chars, at: chars.count) == nil)
    }

    @Test func roundTripsExtractProvenanceThroughTheBlockCodec() throws {
        let sourceID = UUID()
        let anchor = SourceAnchor.notePassage(
            sourceNoteId: sourceID, sourceBlockIndex: 2, sourceTitle: "Original", sourceDateDisplay: "1901"
        )
        let block = Block(kind: .notePassage, source: anchor, markdown: "A quoted passage.", unknownHeaderFields: [])
        let parsed = BlockParser.parse(BlockParser.serialize(leadingText: nil, blocks: [block]))
        let target = try #require(parsed.blocks.first?.source?.notePassageTarget)
        #expect(target.id == sourceID)
        #expect(target.block == 2)
        #expect(parsed.blocks.distinctSourceNoteCount == 1)
    }
}
