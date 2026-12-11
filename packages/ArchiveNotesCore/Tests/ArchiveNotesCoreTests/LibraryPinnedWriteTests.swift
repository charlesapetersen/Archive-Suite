import ArchiveNotesCore
import Foundation
import Testing

/// S-142: ordinary saves and asset writes refuse a directory that is not the library's own. A symbolic
/// link standing in for `items/`, a note's folder or its `assets/` points the write at a directory outside
/// the library; the store must refuse before it changes anything there.
struct LibraryPinnedWriteTests {
    private struct Fixture {
        let base: URL
        let root: URL
        let outside: URL
        let store: NoteStore

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("LibraryPinned-\(UUID())", isDirectory: true)
            root = base.appendingPathComponent("Library", isDirectory: true)
            outside = base.appendingPathComponent("Outside", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            store = NoteStore(root: root)
        }

        func remove() { try? FileManager.default.removeItem(at: base) }

        /// Move `path` out of the library and leave a symbolic link to it in its place.
        func standIn(_ path: URL, as name: String) throws -> URL {
            let moved = outside.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.moveItem(at: path, to: moved)
            try FileManager.default.createSymbolicLink(at: path, withDestinationURL: moved)
            return moved
        }

        func snapshot(_ dir: URL) throws -> [String: Data] {
            var result: [String: Data] = [:]
            let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                let relative = String(url.path.dropFirst(dir.path.count))
                result[relative] = FileManager.default.contents(atPath: url.path) ?? Data()
            }
            return result
        }
    }

    private func item(_ id: UUID = UUID(), title: String = "Interview") -> Item {
        Item(id: id, kind: .note, title: title, dateUncertain: false, tags: [], zotero: [], roundup: false,
             created: Date(), modified: Date(), schema: 1, blocks: [], unknownFrontMatter: [],
             trailingBodyRaw: "Original text.")
    }

    @Test func inLibrarySaveAndAssetWriteStillSucceed() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var note = item()
        _ = try await fixture.store.create(note)
        note.title = "Interview renamed"
        let ref = try await fixture.store.save(note)
        #expect(ref.url.lastPathComponent == "Interview renamed.md")
        _ = try await fixture.store.withItem(note.id) { $0.tags = ["Edited"] }
        try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        let imported = try await fixture.store.importAsset(Data("jpg".utf8), preferredName: "b.jpg", into: note.id)
        #expect(imported == "assets/b.jpg")
        let saved = try await fixture.store.load(note.id)
        #expect(saved.tags == ["Edited"])
        let assets = await fixture.store.assetsDir(note.id)
        #expect(FileManager.default.fileExists(atPath: assets.appendingPathComponent("a.png").path))
        _ = try await fixture.store.duplicate(note.id)
        let template = item(title: "Form")
        _ = try await fixture.store.createTemplate(template)
        _ = try await fixture.store.withTemplate(template.id) { $0.tags = ["T"] }
    }

    @Test func saveRefusesAStandInNoteFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var note = item()
        _ = try await fixture.store.create(note)
        let moved = try fixture.standIn(await fixture.store.itemDir(note.id), as: "note")
        let before = try fixture.snapshot(moved)
        note.title = "Renamed outside"
        await #expect(throws: (any Error).self) { _ = try await fixture.store.save(note) }
        await #expect(throws: (any Error).self) {
            _ = try await fixture.store.withItem(note.id) { $0.tags = ["Outside"] }
        }
        await #expect(throws: (any Error).self) {
            _ = try await fixture.store.saveBody("Changed", basedOn: "Original text.", for: note.id)
        }
        await #expect(throws: (any Error).self) {
            try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        }
        await #expect(throws: (any Error).self) {
            _ = try await fixture.store.importAsset(Data("png".utf8), preferredName: "b.png", into: note.id)
        }
        #expect(try fixture.snapshot(moved) == before)
    }

    @Test func assetWritesRefuseAStandInAssetsFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        let moved = try fixture.standIn(await fixture.store.assetsDir(note.id), as: "assets")
        await #expect(throws: (any Error).self) {
            try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        }
        await #expect(throws: (any Error).self) {
            _ = try await fixture.store.importAsset(Data("png".utf8), preferredName: "b.png", into: note.id)
        }
        #expect(try fixture.snapshot(moved).isEmpty)
    }

    @Test func createRefusesAStandInItemsFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try await fixture.store.create(item())
        let moved = try fixture.standIn(fixture.root.appendingPathComponent("items"), as: "items")
        let before = try fixture.snapshot(moved)
        await #expect(throws: (any Error).self) { _ = try await fixture.store.create(self.item()) }
        #expect(try fixture.snapshot(moved) == before)
    }

    @Test func deleteRefusesAStandInTrashFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = item(), second = item()
        _ = try await fixture.store.create(first)
        _ = try await fixture.store.create(second)
        try await fixture.store.delete(first.id)
        let moved = try fixture.standIn(await fixture.store.trashDir(), as: "Trash")
        let before = try fixture.snapshot(moved)
        await #expect(throws: (any Error).self) { try await fixture.store.delete(second.id) }
        #expect(await fixture.store.itemExists(second.id))
        #expect(try fixture.snapshot(moved) == before)
    }

    @Test func deleteAndPutBackRefuseAStandInNoteFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let live = item(), trashed = item()
        _ = try await fixture.store.create(live)
        _ = try await fixture.store.create(trashed)
        try await fixture.store.delete(trashed.id)
        let movedLive = try fixture.standIn(await fixture.store.itemDir(live.id), as: "live")
        let movedTrashed = try fixture.standIn(await fixture.store.trashedItemDir(trashed.id), as: "trashed")
        let liveBefore = try fixture.snapshot(movedLive), trashedBefore = try fixture.snapshot(movedTrashed)
        await #expect(throws: (any Error).self) { try await fixture.store.delete(live.id) }
        await #expect(throws: (any Error).self) { _ = try await fixture.store.putBack(trashed.id) }
        #expect(try fixture.snapshot(movedLive) == liveBefore)
        #expect(try fixture.snapshot(movedTrashed) == trashedBefore)
    }

    @Test func templateWritesRefuseAStandInTemplatesFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var template = item(title: "Form")
        _ = try await fixture.store.createTemplate(template)
        let moved = try fixture.standIn(await fixture.store.templatesDir(), as: "Templates")
        let before = try fixture.snapshot(moved)
        template.title = "Form renamed"
        await #expect(throws: (any Error).self) { _ = try await fixture.store.saveTemplate(template) }
        await #expect(throws: (any Error).self) {
            _ = try await fixture.store.createTemplate(self.item(title: "Another"))
        }
        #expect(try fixture.snapshot(moved) == before)
    }
}
