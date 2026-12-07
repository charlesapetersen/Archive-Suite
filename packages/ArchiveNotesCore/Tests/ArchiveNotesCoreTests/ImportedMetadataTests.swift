import ArchiveNotesCore
import Foundation
import Testing

struct ImportedMetadataTests {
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
