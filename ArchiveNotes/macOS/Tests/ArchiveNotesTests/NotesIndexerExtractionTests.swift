import Foundation
import Testing
@testable import ArchiveNotes
import ArchiveNotesCore

@MainActor
struct NotesIndexerExtractionTests {
    @Test func reloadReportsSkippedNotesAndIndexesTheirCurrentTextAfterRepair() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesIndexerExtraction-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = NoteStore(root: directory)
        let index = NotesIndex(url: directory.appendingPathComponent("index.sqlite3"))
        let indexer = NotesIndexer(index: index)
        let good = try await store.create(note("Good", body: "controlword"))
        var cached = note("Cached", body: "oldword")
        let cachedRef = try await store.create(cached)
        indexer.startIndexing(await store.allItemRefs())
        await indexer.awaitSettled()
        try #require(await indexer.search("oldword") == [cached.id])

        let incoming = note("Incoming", body: "incomingword")
        let incomingRef = try await store.create(incoming)
        try Data([0xFF, 0xFE, 0xFF]).write(to: incomingRef.url, options: .atomic)
        let fm = FileManager.default
        let damagedDate = Date(timeIntervalSinceReferenceDate: cachedRef.mtime + 60)
        try fm.setAttributes([.modificationDate: damagedDate, .posixPermissions: 0],
                             ofItemAtPath: cachedRef.url.path)
        let damagedRefs = await store.allItemRefs()
        try #require(Set(damagedRefs.map(\.id)) == [good.id, cached.id, incoming.id])
        try #require(damagedRefs.first { $0.id == cached.id }?.mtime != cachedRef.mtime)
        try #require(NoteIndexRow(reading: cachedRef.url) == nil)
        try #require(NoteIndexRow(reading: incomingRef.url) == nil)

        indexer.startIndexing(damagedRefs)
        await indexer.awaitSettled()

        #expect(indexer.isIndexReady)
        #expect(indexer.failure == .incomplete(rows: 2))
        #expect(await indexer.search("controlword") == [good.id])
        #expect(await indexer.search("incomingword").isEmpty)
        #expect(await indexer.search("oldword") == [cached.id])
        #expect(indexer.failure == .incomplete(rows: 2), "Queries must keep reporting incomplete results")

        cached.trailingBodyRaw = "currentword"
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cachedRef.url.path)
        for (item, ref) in [(cached, cachedRef), (incoming, incomingRef)] {
            try Data(FrontMatterCodec.encode(item).utf8).write(to: ref.url, options: .atomic)
            try fm.setAttributes([.modificationDate: damagedDate.addingTimeInterval(60)],
                                 ofItemAtPath: ref.url.path)
        }
        indexer.startIndexing(await store.allItemRefs())
        await indexer.awaitSettled()

        #expect(indexer.failure == nil)
        #expect(await indexer.search("oldword").isEmpty)
        #expect(await indexer.search("currentword") == [cached.id])
        #expect(await indexer.search("incomingword") == [incoming.id])
        #expect(await indexer.search("controlword") == [good.id])
        await index.close()
    }

    private func note(_ title: String, body: String) -> Item {
        Item(id: UUID(), kind: .note, title: title, date: nil, datePrecision: nil,
             dateUncertain: false, quality: nil, tags: [], zotero: [], roundup: false,
             created: Date(), modified: Date(), schema: 1, blocks: [],
             unknownFrontMatter: [], trailingBodyRaw: body)
    }
}
