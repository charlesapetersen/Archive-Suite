import AppKit
import ArchiveNotesCore
import Testing
@testable import ArchiveNotes

@MainActor
struct NotesItemContextMenuTests {
    @Test("S-177: the row menu opens promptly and stages every selected note in list order",
          arguments: [3, 100_000])
    func bulkDeleteMenu(noteCount: Int) async throws {
        let nav = makeNavigation()
        nav.sort = [NoteSortDescriptor(field: .title, ascending: false)]
        let summaries = (0..<noteCount).map { number in
            summary(titled: String(format: "%06d", number))
        }
        nav.model.replaceItems(summaries)
        await nav.waitForPendingRecompute()

        let expectedIDs = summaries.reversed().map(\.id)
        try #require(nav.displayed.lazy.map(\.id).elementsEqual(expectedIDs))
        let selection = Set(expectedIDs)
        let registry = EditorFlushRegistry()

        let start = ContinuousClock.now
        let menu = NotesItemContextMenu.make(nav: nav, selection: selection, flushing: registry)
        let elapsed = start.duration(to: .now)
        print("S-177 menu construction (\(noteCount) notes): \(elapsed)")
        #expect(elapsed < .seconds(2), "The menu took \(elapsed) to build for \(noteCount) selected notes")

        try fireDelete(in: menu, for: noteCount)
        let pending = try #require(nav.pendingDeletion)
        #expect(pending.itemIds.elementsEqual(expectedIDs), "Delete should stage every selected note in list order")
    }

    @Test("Delete skips missing and unselected notes, including when the selected note is off-list",
          arguments: [false, true])
    func partialSelection(hideSelectedNote: Bool) throws {
        let nav = makeNavigation()
        let selected = summary(titled: "Selected")
        nav.model.replaceItems([selected, summary(titled: "Unselected")])
        if hideSelectedNote {
            nav.filter.kind = .extracts
        }
        try #require(nav.displayed.contains { $0.id == selected.id } != hideSelectedNote)

        let menu = NotesItemContextMenu.make(nav: nav, selection: [selected.id, UUID()],
                                             flushing: EditorFlushRegistry())
        try fireDelete(in: menu, for: 2)
        #expect(nav.pendingDeletion?.itemIds == [selected.id])
    }

    private func makeNavigation() -> NotesNavigationModel {
        let index = NotesIndex(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesItemContextMenuTests-\(UUID()).sqlite"))
        let model = NotesModel(organization: OrganizationStore(index: index),
                               notificationCenter: NotificationCenter())
        return NotesNavigationModel(model: model, defaultKind: .note)
    }

    private func summary(titled title: String) -> ItemSummary {
        let stamp = Date(timeIntervalSince1970: 0)
        let item = Item(id: UUID(), kind: .note, title: title, dateUncertain: false, tags: [], zotero: [],
                        roundup: false, created: stamp, modified: stamp, schema: 1, blocks: [],
                        unknownFrontMatter: [])
        return ItemSummary(item: item, mtime: 0)
    }

    private func fireDelete(in menu: NSMenu?, for noteCount: Int) throws {
        let delete = try #require(menu?.item(withTitle: "Delete \(noteCount) Notes…"))
        let action = try #require(delete.target as? NotesMenuAction)
        action.fire()
    }
}
