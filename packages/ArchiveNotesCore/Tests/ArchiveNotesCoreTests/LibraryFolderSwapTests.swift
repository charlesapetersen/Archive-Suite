@testable import ArchiveNotesCore
import Foundation
import Testing

/// W50.rc3-bound-write-notestore: the shared parent-swap regression for the Notes library's own saves. Each
/// write `NoteStore` makes after `pinToLibrary` goes through the held folder, and the library's swap seam
/// runs at that write, once its folders were rechecked: the test moves the folder aside and links its path
/// to an archive folder. Nothing may land in the archive, and the folder moved aside must hold what it held.
struct LibraryFolderSwapTests {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [String: Data]?
        func set(_ snapshot: [String: Data]) { lock.withLock { value = snapshot } }
        func get() -> [String: Data]? { lock.withLock { value } }
    }

    private struct Fixture {
        let base: URL
        let root: URL
        let archive: URL
        let aside: URL
        let store: NoteStore

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("LibrarySwap-\(UUID())", isDirectory: true)
            root = base.appendingPathComponent("Library", isDirectory: true)
            archive = base.appendingPathComponent("Archive", isDirectory: true)
            aside = base.appendingPathComponent("Aside", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            try Data("archival scan".utf8).write(to: archive.appendingPathComponent("scan.pdf"))
            store = NoteStore(root: root)
        }

        func remove() { try? FileManager.default.removeItem(at: base) }

        /// Arm the seam for `chosen`: when it fires, record what the folder holds, move it aside and link
        /// its path to the archive. Returns the box holding the recorded contents.
        func armSwap(_ chosen: URL, filesOnly: Bool = false) async -> Box {
            let box = Box()
            let aside = aside, archive = archive
            await store.setLibrarySwapHookForTesting(chosen: chosen) {
                box.set(Self.snapshot(chosen, filesOnly: filesOnly))
                try! FileManager.default.moveItem(at: chosen, to: aside)
                try! FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: archive)
            }
            return box
        }

        /// Run `body`, which must be refused, then check that the swap ran, the archive is untouched and the
        /// folder moved aside holds what it held when the swap ran.
        func expectRefusedAndUntouched(_ box: Box, filesOnly: Bool = false,
                                       _ body: @escaping () async throws -> Void) async throws {
            let archiveBefore = Self.snapshot(archive, filesOnly: false)
            await #expect(throws: (any Error).self) { try await body() }
            #expect(await store.librarySwapFiredForTesting, "the swap never ran")
            #expect(Self.snapshot(archive, filesOnly: false) == archiveBefore, "a write landed in the archive")
            let held = try #require(box.get())
            #expect(Self.snapshot(aside, filesOnly: filesOnly) == held, "a write landed in the folder moved aside")
        }

        /// Every entry below `dir` with its bytes; `filesOnly` leaves out folders (an empty folder the pin
        /// made before the write is not a write's landing).
        static func snapshot(_ dir: URL, filesOnly: Bool) -> [String: Data] {
            var result: [String: Data] = [:]
            let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey])
            while let url = walker?.nextObject() as? URL {
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if filesOnly && isDirectory { continue }
                let relative = String(url.standardizedFileURL.path.dropFirst(dir.standardizedFileURL.path.count))
                result[relative] = FileManager.default.contents(atPath: url.path) ?? Data()
            }
            return result
        }
    }

    private func item(_ id: UUID = UUID(), title: String = "Interview", body: String = "Original text.") -> Item {
        Item(id: id, kind: .note, title: title, dateUncertain: false, tags: [], zotero: [], roundup: false,
             created: Date(), modified: Date(), schema: 1, blocks: [], unknownFrontMatter: [],
             trailingBodyRaw: body)
    }

    private func items(_ fixture: Fixture) -> URL { fixture.root.appendingPathComponent("items", isDirectory: true) }

    @Test func newNoteMarkdown() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try await fixture.store.create(item())
        let box = await fixture.armSwap(items(fixture), filesOnly: true)
        try await fixture.expectRefusedAndUntouched(box, filesOnly: true) {
            _ = try await fixture.store.create(self.item())
        }
    }

    @Test func wholeNoteSaveKeepsTheOldFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var note = item()
        _ = try await fixture.store.create(note)
        let box = await fixture.armSwap(await fixture.store.itemDir(note.id))
        note.trailingBodyRaw = "Changed."
        try await fixture.expectRefusedAndUntouched(box) { _ = try await fixture.store.save(note) }
    }

    @Test func renameToTitleIsPutBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var note = item()
        _ = try await fixture.store.create(note)
        let box = await fixture.armSwap(await fixture.store.itemDir(note.id))
        note.title = "Renamed"
        try await fixture.expectRefusedAndUntouched(box) { _ = try await fixture.store.save(note) }
    }

    @Test func templateTransactionSave() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let template = item(title: "Form")
        _ = try await fixture.store.createTemplate(template)
        let box = await fixture.armSwap(await fixture.store.templateDir(template.id))
        try await fixture.expectRefusedAndUntouched(box) {
            _ = try await fixture.store.withTemplate(template.id) { $0.tags = ["T"] }
        }
    }

    @Test func checkedBodySave() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        let box = await fixture.armSwap(await fixture.store.itemDir(note.id))
        try await fixture.expectRefusedAndUntouched(box) {
            _ = try await fixture.store.saveBody("Changed.", basedOn: "Original text.", for: note.id)
        }
    }

    @Test func recoveredDraftWithAssets() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        let box = await fixture.armSwap(items(fixture))
        // The editor's baseline no longer matches, so the save writes a recovered draft beside the note.
        try await fixture.expectRefusedAndUntouched(box) {
            _ = try await fixture.store.saveBody("Mine.", basedOn: "Something else.", for: note.id)
        }
    }

    @Test func duplicateCopiesAssetsThroughTheHeldFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        let box = await fixture.armSwap(items(fixture), filesOnly: true)
        try await fixture.expectRefusedAndUntouched(box, filesOnly: true) {
            _ = try await fixture.store.duplicate(note.id)
        }
    }

    @Test func deleteMovesNothingIntoTheLibraryTrash() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        let trash = await fixture.store.trashDir()
        let box = await fixture.armSwap(items(fixture))
        try await fixture.expectRefusedAndUntouched(box) { try await fixture.store.delete(note.id) }
        #expect(Fixture.snapshot(trash, filesOnly: false).isEmpty, "the note was left in the library Trash")
    }

    @Test func deleteRefusesASwappedTrash() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = item(), second = item()
        _ = try await fixture.store.create(first)
        _ = try await fixture.store.create(second)
        try await fixture.store.delete(first.id)
        let box = await fixture.armSwap(await fixture.store.trashDir())
        try await fixture.expectRefusedAndUntouched(box) { try await fixture.store.delete(second.id) }
        #expect(await fixture.store.itemExists(second.id))
        let receipt = await fixture.store.itemDir(second.id).appendingPathComponent(NoteStore.trashRecordName)
        #expect(!FileManager.default.fileExists(atPath: receipt.path), "the receipt was left behind")
    }

    @Test func putBackMovesNothingHome() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        try await fixture.store.delete(note.id)
        let box = await fixture.armSwap(await fixture.store.trashDir())
        try await fixture.expectRefusedAndUntouched(box) { _ = try await fixture.store.putBack(note.id) }
        #expect(!(await fixture.store.itemExists(note.id)))
    }

    @Test func importedAsset() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        try await fixture.store.writeReservedAsset(Data("png".utf8), name: "b.jpg", into: note.id)
        let box = await fixture.armSwap(await fixture.store.assetsDir(note.id))
        try await fixture.expectRefusedAndUntouched(box) {
            _ = try await fixture.store.importAsset(Data("jpg".utf8), preferredName: "b.jpg", into: note.id)
        }
    }

    @Test func reservedAsset() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let note = item()
        _ = try await fixture.store.create(note)
        let box = await fixture.armSwap(await fixture.store.assetsDir(note.id))
        try await fixture.expectRefusedAndUntouched(box) {
            try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        }
    }

    /// Ordinary saves through the held folders: what each writes, and the file metadata a save keeps.
    @Test func undisturbedWritesStillLand() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var note = item()
        _ = try await fixture.store.create(note)
        let url = try await fixture.store.mdURL(for: note.id)
        let set = url.withUnsafeFileSystemRepresentation { setxattr($0, "com.example.tag", "v", 1, 0, 0) }
        try #require(set == 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        note.title = "Renamed"
        note.trailingBodyRaw = "Saved."
        let ref = try await fixture.store.save(note)
        #expect(ref.url.lastPathComponent == "Renamed.md")
        let size = ref.url.withUnsafeFileSystemRepresentation { getxattr($0, "com.example.tag", nil, 0, 0, 0) }
        #expect(size == 1, "the save dropped the file's extended attributes")
        let mode = try FileManager.default.attributesOfItem(atPath: ref.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o640)
        #expect(try await fixture.store.load(note.id).trailingBodyRaw == "Saved.")
        try await fixture.store.writeReservedAsset(Data("png".utf8), name: "a.png", into: note.id)
        #expect(try await fixture.store.importAsset(Data("x".utf8), preferredName: "a.png", into: note.id) == "assets/a-1.png")
        let copy = try await fixture.store.duplicate(note.id)
        let copied = await fixture.store.assetsDir(copy.item.id).appendingPathComponent("a.png")
        #expect(FileManager.default.contents(atPath: copied.path) == Data("png".utf8))
        let drafted = try await fixture.store.saveBody("Mine.", basedOn: "Other.", for: note.id)
        let draftAsset = await fixture.store.assetsDir(try #require(drafted.recoveredDraft).item.id)
        #expect(FileManager.default.fileExists(atPath: draftAsset.appendingPathComponent("a-1.png").path))
        try await fixture.store.delete(note.id)
        #expect(await fixture.store.trashedNotes().map(\.id) == [note.id])
        #expect(try await fixture.store.putBack(note.id) == [])
        let receipt = await fixture.store.itemDir(note.id).appendingPathComponent(NoteStore.trashRecordName)
        #expect(!FileManager.default.fileExists(atPath: receipt.path))
    }
}
