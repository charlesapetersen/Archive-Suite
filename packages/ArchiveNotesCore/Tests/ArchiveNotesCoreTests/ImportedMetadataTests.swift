import ArchiveNotesCore
import Foundation
import Testing

struct ImportedMetadataTests {
    @Test func generatedFrontMatterPreservesRepresentableFieldsAndBoundsTheIndex() throws {
        let count = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64
        let seed: UInt64 = 0x50C3_DA7E
        var state = seed
        let quality: [(String, Int?)] = [
            ("1", 1), ("2", 2), ("3", 3), ("0", 0), ("4", 4),
            (String(Int.min), Int.min), (String(Int.max), Int.max), ("\(Int.max)0", nil), ("[1, 2]", nil),
        ]
        for index in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let (value, expected) = quality[Int((state >> 32) % UInt64(quality.count))]
            let day = index % 28 + 1
            let date = index.isMultiple(of: 2) ? "2024-10-\(day)" : "2024-10-\(Int.max)\(day)"
            let metadata = """
                ---
                id: 7f3a9c21-4b5e-4a8c-9d3f-1e2a6b7c8d9e
                title: "Note \(index): שלום #1"
                date: \(date)
                date_precision: day
                display_calendar: hebrew
                quality: \(value)
                future_description: |-
                  Multilingual: 日本語
                ---
                Scratch correspondence.
                """
            let note = try FrontMatterCodec.decode(metadata)
            let context = "seed \(seed), case \(index), \(value.debugDescription), \(date)"
            #expect(note.title == "Note \(index): שלום #1", "\(context)")
            #expect(note.quality == expected && note.date == date, "\(context)")
            #expect(note.displayCalendar?.rawValue == "hebrew", "\(context)")
            let summary = ItemSummary(item: note, mtime: 1)
            #expect(summary.quality == expected.flatMap { (1...3).contains($0) ? $0 : nil }, "\(context)")
            #expect(summary.sortDate == (index.isMultiple(of: 2) ? 20_241_000 + day : nil), "\(context)")
            let saved = FrontMatterCodec.encode(note)
            #expect(saved.contains("future_description: |-\n  Multilingual: 日本語"), "\(context)")
            #expect(FrontMatterCodec.encode(try FrontMatterCodec.decode(saved)) == saved, "\(context)")
        }
    }

    struct OversizedDate: Sendable {
        let value: String
        let precision: String
    }

    @Test(arguments: [
        OversizedDate(value: String(Int.max), precision: "year"),
        OversizedDate(value: String(Int.max), precision: "decade"),
        OversizedDate(value: "1901-\(Int.max)", precision: "month"),
        OversizedDate(value: "1901-01-\(Int.max)", precision: "day"),
        OversizedDate(value: "99999", precision: "year"),
    ])
    func oversizedDateLeavesNotesSearchable(_ date: OversizedDate) async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let ordinary = try await loadNote(in: scratch, title: "Ordinary", metadata: """
            date: 1500-02-29
            date_precision: day
            """)
        let imported = try await loadNote(in: scratch, title: "Imported", metadata: """
            date: \(date.value)
            date_precision: \(date.precision)
            """)
        let index = NotesIndex(url: scratch.appendingPathComponent("search.sqlite"))
        try await index.open()
        try await index.upsertBatch([NoteIndexRow(item: ordinary, mtime: 1),
                                     NoteIndexRow(item: imported, mtime: 1)])

        let summary = try #require(await index.summary(for: imported.id))
        #expect(summary.date == date.value)
        #expect(summary.sortDate == nil)
        #expect(await index.summary(for: ordinary.id)?.sortDate == 15_000_229)
        #expect(Set(await index.search("correspondence")) == [ordinary.id, imported.id])
        await index.close()
    }

    @Test func supportedDateBoundariesStillSort() {
        #expect(Item.sortKey(date: "9999-12-31", precision: .day) == 99_991_231)
        #expect(Item.sortKey(date: "-9999-01-01", precision: .day) == -99_989_899)
        #expect(Item.sortKey(date: "9990", precision: .decade) == 99_900_000)
    }

    @Test func oversizedQualityLeavesNotesSearchable() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let ordinary = try await loadNote(in: scratch, title: "Rated", metadata: "quality: 3")
        let high = try await loadNote(in: scratch, title: "High", metadata: "quality: \(Int.max)")
        let low = try await loadNote(in: scratch, title: "Low", metadata: "quality: \(Int.min)")
        #expect(high.quality == Int.max)
        #expect(low.quality == Int.min)
        let index = NotesIndex(url: scratch.appendingPathComponent("search.sqlite"))
        try await index.open()
        try await index.upsertBatch([ordinary, high, low].map { NoteIndexRow(item: $0, mtime: 1) })

        #expect(await index.summary(for: ordinary.id)?.quality == 3)
        for item in [high, low] {
            let summary = try #require(await index.summary(for: item.id))
            #expect(summary.quality == nil)
            #expect(ItemSummary(item: item, mtime: 1).quality == nil)
        }
        #expect(Set(await index.search("correspondence")) == [ordinary.id, high.id, low.id])
        await index.close()
    }

    @Test func restorePreservesWideFolderSortOrders() async throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let ordinary = VFolder(id: UUID(), name: "Ordinary", sortOrder: 2, kind: .normal)
        let last = VFolder(id: UUID(), name: "Last", sortOrder: Int.max, kind: .normal)
        var first = VFolder(id: UUID(), name: "First", sortOrder: Int.min, kind: .normal)
        let membership = Membership(itemId: UUID(), folderId: last.id, addedAt: .distantPast)
        let assignment = TemplateAssignment(folderId: first.id, templateId: UUID())
        try OrganizationFile.export(folders: [ordinary, last, first], memberships: [membership],
                                    assignments: [assignment], to: scratch)
        let graph = try #require(OrganizationFile.load(from: scratch))
        #expect(graph.folders == [ordinary, last, first])
        let index = NotesIndex(url: scratch.appendingPathComponent("search.sqlite"))
        try await index.open()
        try await index.replaceOrganization(folders: graph.folders, memberships: graph.memberships,
                                            assignments: graph.assignments)
        let folders = try await index.allFolders()
        #expect(folders.sorted { $0.sortOrder < $1.sortOrder } == [first, ordinary, last])
        #expect(VFolder.nextSortOrder(after: folders.map(\.sortOrder).max()) == Int.max)
        #expect(VFolder.nextSortOrder(after: ordinary.sortOrder) == 3)
        #expect(VFolder.nextSortOrder(after: nil) == 0)
        first.sortOrder = Int(Int32.max) + 1
        try await index.updateFolder(first)
        await index.close()
        try await index.open()
        let reopened = try await index.allFolders()
        #expect(reopened.sorted { $0.sortOrder < $1.sortOrder } == [ordinary, first, last])
        #expect(try await index.allMemberships() == [membership])
        #expect(try await index.allTemplateAssignments() == [assignment])
        await index.close()
    }

    private func makeScratch() throws -> URL {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ImportedNotes-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        return scratch
    }

    private func loadNote(in scratch: URL, title: String, metadata: String) async throws -> Item {
        let id = UUID()
        let directory = NoteStore.itemDir(root: scratch, id: id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let markdown = """
            ---
            id: \(id.uuidString.lowercased())
            title: \(title)
            \(metadata)
            ---
            <!-- block:freeform -->
            Correspondence.
            """
        try markdown.write(to: directory.appendingPathComponent("\(title).md"), atomically: true, encoding: .utf8)
        return try await NoteStore(root: scratch).load(id)
    }
}
