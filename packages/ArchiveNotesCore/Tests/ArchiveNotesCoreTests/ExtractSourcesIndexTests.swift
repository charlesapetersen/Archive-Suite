import Foundation
import SQLite3
import Testing
@testable import ArchiveNotesCore

@Suite("SQLite extract provenance")
struct ExtractSourcesIndexTests {
    private func makeExtract(title: String, blocks: [Block], id: UUID = UUID()) -> Item {
        Item(id: id, kind: .extract, title: title, dateUncertain: false, tags: [], zotero: [],
             roundup: false, created: Date(), modified: Date(), schema: 1, blocks: blocks,
             unknownFrontMatter: [])
    }

    private func passage(_ noteID: UUID, index: Int, blockID: UUID? = nil) -> Block {
        Block(kind: .notePassage,
              source: .notePassage(sourceNoteId: noteID, sourceBlockIndex: index,
                                   sourceTitle: "Source", sourceDateDisplay: "", sourceBlockId: blockID),
              markdown: "Snapshot", unknownHeaderFields: [])
    }

    private func withIndex(_ test: (NotesIndex, URL) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("extract-index-\(UUID())")
        let url = dir.appendingPathComponent("index.sqlite")
        let index = NotesIndex(url: url)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await index.open()
        do {
            try await test(index, url)
        } catch {
            await index.close()
            throw error
        }
        await index.close()
    }

    @Test func projectsRepeatedPassagesAndPreservesSnapshotProvenance() async throws {
        try await withIndex { index, _ in
            let sourceID = UUID()
            let otherID = UUID()
            let blockA = UUID()
            let blockB = UUID()
            let malformed = Block(kind: .notePassage, source: SourceAnchor(noteRef: "invalid"),
                                  markdown: "Invalid", unknownHeaderFields: [])
            let noBlock = Block(kind: .notePassage,
                                source: SourceAnchor(noteRef: "archivenotes://note/\(sourceID)"),
                                markdown: "Whole note", unknownHeaderFields: [])
            let extract = makeExtract(title: "Zebra", blocks: [
                passage(sourceID, index: 7, blockID: blockB),
                passage(otherID, index: 1),
                passage(sourceID, index: 2, blockID: blockA),
                passage(sourceID, index: 7, blockID: blockB),
                passage(sourceID, index: 0), // Older passage without a durable block ID.
                noBlock, malformed,
            ])
            let earlier = makeExtract(title: "apple", blocks: [passage(sourceID, index: 3)])
            var source = makeExtract(title: "Source", blocks: [], id: sourceID)
            source.kind = .note
            let items = [source, extract, earlier]
            try await index.upsertBatch(items.map { NoteIndexRow(item: $0, mtime: 10) })

            let matching = await index.extractsDerived(from: sourceID)
            #expect(matching == ExtractBackIndex(items: items).extractsDerived(from: sourceID))
            #expect(matching.map(\.id) == [earlier.id, extract.id])
            #expect(matching.last?.passageCount == 5)
            #expect(matching.last?.referencedBlockIds == [blockB, blockA])
            #expect(matching.last?.referencedBlockIndices == [0, 2, 7])
            #expect(await index.extractsDerived(from: otherID).map(\.id) == [extract.id])

            try await index.deleteItems([sourceID])
            #expect(await index.extractsDerived(from: sourceID) == matching)
            try await index.deleteItems([earlier.id, extract.id])
            #expect(await index.extractsDerived(from: sourceID).isEmpty)
            #expect(await index.extractsDerived(from: otherID).isEmpty)

            // Restoring the same UUID must be able to insert fresh passage rows.
            let restored = makeExtract(title: "Restored", blocks: [passage(otherID, index: 4)], id: extract.id)
            try await index.upsertBatch([NoteIndexRow(item: restored, mtime: 20)])
            #expect(await index.extractsDerived(from: otherID).first?.referencedBlockIndices == [4])
            #expect(await index.extractsDerived(from: sourceID).isEmpty)
        }
    }

    @Test func reloadIndexesAnOlderDiskReplacement() async throws {
        try await withIndex { index, indexURL in
            let store = NoteStore(root: indexURL.deletingLastPathComponent())
            let originalSource = UUID()
            let restoredSource = UUID()
            var original = makeExtract(title: "Original extract", blocks: [passage(originalSource, index: 1)])
            original.trailingBodyRaw = "originalsearchword\n"
            var restored = makeExtract(title: "Restored extract", blocks: [passage(restoredSource, index: 2)],
                                       id: original.id)
            restored.trailingBodyRaw = "restoredsearchword\n"

            func reloadFromDisk() async throws -> Int {
                let existing = await index.existingMTimes()
                let changed = await store.allItemRefs().filter { existing[$0.id.uuidString] != $0.mtime }
                let rows = try changed.map { ref in
                    try #require(NoteIndexRow(reading: ref.url))
                }
                try await index.upsertBatch(rows)
                return rows.count
            }

            let originalRef = try await store.create(original)
            try #require(try await reloadFromDisk() == 1)
            try #require(await index.search("originalsearchword") == [original.id])
            try #require(await index.extractsDerived(from: originalSource).map(\.id) == [original.id])
            let delayedSave = NoteIndexRow(item: original, ref: originalRef)
            let delayedScan = try #require(NoteIndexRow(reading: originalRef.url))

            // Simulate an outside restore at the same note path with an ordinary, older file mtime.
            try FrontMatterCodec.encode(restored).write(to: originalRef.url, atomically: true, encoding: .utf8)
            let olderDate = Date(timeIntervalSinceReferenceDate: (originalRef.mtime - 86_400).rounded(.down))
            try FileManager.default.setAttributes([.modificationDate: olderDate], ofItemAtPath: originalRef.url.path)
            let restoredRef = try #require(await store.allItemRefs().first)
            try #require(restoredRef.mtime < originalRef.mtime)

            for expectedWork in [1, 0] {
                #expect(try await reloadFromDisk() == expectedWork)
                // Queued before the restore, delivered after it. The now-stale rows have higher mtimes.
                try await index.upsertBatch([delayedSave, delayedScan])
                #expect(await index.summary(for: original.id)?.title == restored.title)
                #expect(await index.summary(for: original.id)?.mtime == restoredRef.mtime)
                #expect(await index.search("restoredsearchword") == [original.id])
                #expect(await index.search("originalsearchword").isEmpty)
                #expect(await index.extractsDerived(from: originalSource).isEmpty)
                #expect(await index.extractsDerived(from: restoredSource).map(\.id) == [original.id])
            }

            let queuedRestore = try #require(NoteIndexRow(reading: restoredRef.url))
            let saved = try await store.withItem(original.id) { $0.trailingBodyRaw = "newsearchword\n" }
            try await index.upsertBatch([NoteIndexRow(item: saved.item, ref: saved.ref), queuedRestore])
            #expect(await index.search("newsearchword") == [original.id])
            #expect(await index.search("restoredsearchword").isEmpty)
        }
    }

    @Test func mismatchedRestoredCopyCannotShadowGenuineNote() async throws {
        try await withIndex { index, indexURL in
            let root = indexURL.deletingLastPathComponent()
            let store = NoteStore(root: root)
            var original = makeExtract(title: "Genuine", blocks: [])
            original.kind = .note
            original.trailingBodyRaw = "originalsearchword\n"
            let originalRef = try await store.create(original)
            try await index.upsertBatch([try #require(NoteIndexRow(reading: originalRef.url))])
            try #require(await index.search("originalsearchword") == [original.id])

            let restoredID = UUID()
            let restoredDir = await store.itemDir(restoredID)
            try FileManager.default.createDirectory(at: restoredDir, withIntermediateDirectories: true)
            let restoredURL = restoredDir.appendingPathComponent("Restored.md")
            var restored = original
            restored.title = "Restored"
            restored.trailingBodyRaw = "restoredsearchword\n"
            let restoredBytes = Data(FrontMatterCodec.encode(restored).utf8)
            try restoredBytes.write(to: restoredURL)
            let later = Date(timeIntervalSinceReferenceDate: originalRef.mtime + 60)
            try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: restoredURL.path)

            // Reopen against the scratch library and update the index as a disk reload does.
            let reopened = NoteStore(root: root)
            func reloadAndCheckSearch() async throws {
                let existing = await index.existingMTimes()
                let refs = await reopened.allItemRefs()
                #expect(Set(refs.map(\.id)) == [original.id, restoredID])
                let changed = refs.filter { existing[$0.id.uuidString] != $0.mtime }
                try await index.upsertBatch(changed.compactMap { NoteIndexRow(reading: $0.url) })
                #expect(await index.search("originalsearchword") == [original.id])
                #expect(await index.search("restoredsearchword").isEmpty)
                #expect(await index.summary(for: original.id)?.title == original.title)
            }

            try await reloadAndCheckSearch()
            // A cache already shadowed by the copy's newer projection is also repaired on reload.
            try await index.upsertBatch([NoteIndexRow(item: restored, mtime: later.timeIntervalSinceReferenceDate)])
            try #require(await index.search("restoredsearchword") == [original.id])
            try await reloadAndCheckSearch()

            #expect(await reopened.allItemSummaries().map(\.id) == [original.id])
            #expect(NoteIndexRow(reading: restoredURL) == nil)
            #expect(try await reopened.load(original.id).title == original.title)
            let mismatch = NoteStore.StoreError.identityMismatch(container: restoredID, markdown: original.id)
            await #expect(throws: mismatch) { try await reopened.load(restoredID) }
            await #expect(throws: mismatch) { try await reopened.mdURL(for: restoredID) }
            await #expect(throws: mismatch) {
                try await reopened.saveBody("Edited body", basedOn: "restoredsearchword\n", for: restoredID)
            }
            await #expect(throws: mismatch) {
                try await reopened.withItem(restoredID) { $0.tags = ["Edited"] }
            }
            var replacement = restored
            replacement.id = restoredID
            replacement.trailingBodyRaw = "Replacement body"
            await #expect(throws: mismatch) { try await reopened.save(replacement) }
            #expect(try Data(contentsOf: restoredURL) == restoredBytes)
            #expect(try await reopened.load(original.id).trailingBodyRaw == "originalsearchword\n")
        }
    }

    @Test func replacesPassagesAtomicallyAndRejectsOlderProjections() async throws {
        try await withIndex { index, _ in
            let sourceID = UUID()
            let otherID = UUID()
            let original = makeExtract(title: "Original", blocks: [passage(sourceID, index: 1)])
            let changed = makeExtract(title: "Changed", blocks: [passage(otherID, index: 2)], id: original.id)
            let oldRow = NoteIndexRow(item: original, mtime: 10)
            let newRow = NoteIndexRow(item: changed, mtime: 20)
            try await index.upsertBatch([oldRow])

            #if DEBUG
            try await index.executeForTesting("""
                CREATE TRIGGER reject_passage BEFORE INSERT ON extract_sources
                BEGIN SELECT RAISE(ABORT, 'test passage failure'); END;
                """)
            await #expect(throws: NotesIndex.IndexError.self) {
                try await index.upsertBatch([newRow])
            }
            #expect(await index.extractsDerived(from: sourceID).map(\.title) == ["Original"])
            #expect(await index.extractsDerived(from: otherID).isEmpty)
            #expect(await index.search("Original") == [original.id])
            #expect(await index.search("Changed").isEmpty)
            try await index.executeForTesting("DROP TRIGGER reject_passage;")
            #endif

            try await index.upsertBatch([newRow, oldRow])
            #expect(await index.extractsDerived(from: sourceID).isEmpty)
            #expect(await index.extractsDerived(from: otherID).map(\.title) == ["Changed"])

            var converted = changed
            converted.kind = .note
            try await index.upsertBatch([NoteIndexRow(item: converted, mtime: 30)])
            #expect(await index.extractsDerived(from: otherID).isEmpty)
        }
    }

    @Test func lookupWorkStaysFlatAcrossFiveThousandUnrelatedExtracts() async throws {
        try await withIndex { index, url in
            let sourceID = UUID()
            let unrelatedID = UUID()
            let target = makeExtract(title: "Target", blocks: [passage(sourceID, index: 1)])
            let unrelatedBlock = passage(unrelatedID, index: 1)
            let unrelated = makeExtract(title: "Unrelated", blocks: [unrelatedBlock])
            // Keep the neighboring source key present in both runs: hitting the end of the index
            // can skip an instruction that would check the next key against the query bounds.
            try await index.upsertBatch([target, unrelated].map { NoteIndexRow(item: $0, mtime: 10) })
            let small = try lookupSteps(dbURL: url, noteID: sourceID)

            for _ in 0..<10 {
                let rows = (0..<500).map { _ in
                    NoteIndexRow(item: makeExtract(title: "Unrelated", blocks: [unrelatedBlock]),
                                 mtime: 10)
                }
                try await index.upsertBatch(rows)
            }
            #expect(await index.indexedCount() == 5_002)
            let large = try lookupSteps(dbURL: url, noteID: sourceID)
            #expect(large == small, "The production query must do the same work for the same matches.")

            // VM steps above catch a scan even if a machine is too fast for timing to catch it.
            // Median per-call latency also checks the interactive target without relying on one sample.
            let clock = ContinuousClock()
            var samples: [Duration] = []
            for _ in 0..<101 {
                let start = clock.now
                let matches = await index.extractsDerived(from: sourceID)
                samples.append(start.duration(to: clock.now))
                try #require(matches.map(\.id) == [target.id])
            }
            let median = samples.sorted()[50]
            print("Extract provenance lookup: \(small) VM steps at 2 extracts, \(large) at 5,002. Median \(median).")
            #expect(median < .milliseconds(1))
        }
    }

    private func lookupSteps(dbURL: URL, noteID: UUID) throws -> Int32 {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try #require(sqlite3_prepare_v2(handle, NotesIndex.extractsDerivedSQL, -1, &statement, nil) == SQLITE_OK)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        try #require(sqlite3_bind_text(statement, 1, noteID.uuidString, -1, transient) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        try #require(sqlite3_step(statement) == SQLITE_DONE)
        #expect(sqlite3_stmt_status(statement, SQLITE_STMTSTATUS_FULLSCAN_STEP, 0) == 0)
        return sqlite3_stmt_status(statement, SQLITE_STMTSTATUS_VM_STEP, 0)
    }
}
