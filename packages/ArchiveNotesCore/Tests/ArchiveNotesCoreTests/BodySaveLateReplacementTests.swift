@testable import ArchiveNotesCore
import Foundation
import Testing

/// S-168: an outside editor that replaces the Markdown without file coordination, after the save's
/// baseline check, must not be erased by the save.
struct BodySaveLateReplacementTests {
    private static let original = "Original text."
    private static let draft = "Draft typed in Notes."
    private static let outsideBody = "Text from another editor."

    private static func makeStore() async throws -> (NoteStore, URL, Item) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BodySaveLate-\(UUID())", isDirectory: true)
        let store = NoteStore(root: root)
        let item = Item(id: UUID(), kind: .note, title: "Letter", dateUncertain: false, tags: [], zotero: [],
                        roundup: false, created: Date(), modified: Date(), schema: 1, blocks: [],
                        unknownFrontMatter: [], trailingBodyRaw: original)
        _ = try await store.create(item)
        return (store, root, item)
    }

    /// Replace the file the way a plain text editor does: write a sibling and rename it over.
    private static func uncoordinatedReplace(_ url: URL, editing: (inout Item) -> Void) {
        var item = try! FrontMatterCodec.decode(String(contentsOf: url, encoding: .utf8))
        editing(&item)
        try! Data(FrontMatterCodec.encode(item).utf8).write(to: url, options: [.atomic])
    }

    /// Every note body in the store, and no leftover hidden save files in the note's folder.
    private static func bodies(_ root: URL, _ id: UUID) async throws -> [String] {
        let store = NoteStore(root: root)
        var result: [String] = []
        for other in await store.allItemIDs() { result.append(try await store.load(other).trailingBodyRaw ?? "") }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: NoteStore.itemDir(root: root, id: id).path)
            .filter { $0.hasPrefix(".notes-") }
        #expect(leftovers.isEmpty, "save left \(leftovers)")
        return result
    }

    @Test(arguments: [NoteStore.BodySaveTestStage.checked, .publishing, .swapping])
    func lateOutsideBodyReplacementSurvivesCheckedSave(stage: NoteStore.BodySaveTestStage) async throws {
        let (store, root, item) = try await Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        await store.setBodySaveHookForTesting(at: stage) { url in
            Self.uncoordinatedReplace(url) { $0.trailingBodyRaw = Self.outsideBody }
        }

        let result = try await store.saveBody(Self.draft, basedOn: Self.original, for: item.id)

        let saved = try await NoteStore(root: root).load(item.id)
        let bodies = try await Self.bodies(root, item.id)
        #expect(saved.trailingBodyRaw == Self.outsideBody, "the outside edit was erased: \(bodies)")
        #expect(bodies.sorted() == [Self.draft, Self.outsideBody].sorted())
        #expect(result.body == Self.outsideBody)
        #expect(result.recoveredDraft?.item.trailingBodyRaw == Self.draft)
    }

    @Test(arguments: [NoteStore.BodySaveTestStage.checked, .publishing, .swapping])
    func lateOutsideMetadataEditKeepsBothChanges(stage: NoteStore.BodySaveTestStage) async throws {
        let (store, root, item) = try await Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        await store.setBodySaveHookForTesting(at: stage) { url in
            Self.uncoordinatedReplace(url) { $0.tags = ["Outside metadata"] }
        }

        let result = try await store.saveBody(Self.draft, basedOn: Self.original, for: item.id)

        let saved = try await NoteStore(root: root).load(item.id)
        #expect(saved.trailingBodyRaw == Self.draft)
        #expect(saved.tags == ["Outside metadata"], "the outside metadata edit was erased")
        #expect(result.recoveredDraft == nil)
        #expect(try await Self.bodies(root, item.id) == [Self.draft])
    }

    /// The outside file was renamed to a title it does not match: the save renames it back, and a
    /// late change after that rename is checked again at the new name.
    @Test func lateReplacementAfterTheSavesRenameIsCheckedAtTheNewName() async throws {
        let (store, root, item) = try await Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try await store.mdURL(for: item.id)
        let moved = url.deletingLastPathComponent().appendingPathComponent("Renamed outside.md")
        try FileManager.default.moveItem(at: url, to: moved)
        await store.setBodySaveHookForTesting(at: .swapping) { target in
            Self.uncoordinatedReplace(target) { $0.trailingBodyRaw = Self.outsideBody }
        }

        let result = try await store.saveBody(Self.draft, basedOn: Self.original, for: item.id)

        #expect(result.recoveredDraft?.item.trailingBodyRaw == Self.draft)
        #expect(try await NoteStore(root: root).load(item.id).trailingBodyRaw == Self.outsideBody)
        #expect(try await Self.bodies(root, item.id).sorted() == [Self.draft, Self.outsideBody].sorted())
    }

    @Test(arguments: [NoteStore.BodySaveTestStage.publishing, .swapping])
    func outsideWriterThatKeepsReplacingGetsARefusalAndKeepsItsText(stage: NoteStore.BodySaveTestStage) async throws {
        let (store, root, item) = try await Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        await store.setBodySaveHookForTesting(at: stage, repeating: true) { url in
            Self.uncoordinatedReplace(url) { $0.tags.append("Outside") }
        }

        await #expect(throws: NoteStore.StoreError.self) {
            _ = try await store.saveBody(Self.draft, basedOn: Self.original, for: item.id)
        }
        let saved = try await NoteStore(root: root).load(item.id)
        #expect(saved.trailingBodyRaw == Self.original)
        #expect(saved.tags.count == 3)
        #expect(try await Self.bodies(root, item.id) == [Self.original])
    }

    @Test func undisturbedSaveKeepsTheFilesFinderMetadata() async throws {
        let (store, root, item) = try await Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try await store.mdURL(for: item.id)
        let set = url.withUnsafeFileSystemRepresentation { setxattr($0, "com.example.s168", "v", 1, 0, 0) }
        try #require(set == 0)

        let result = try await store.saveBody(Self.draft, basedOn: Self.original, for: item.id)

        #expect(result.recoveredDraft == nil)
        #expect(try await NoteStore(root: root).load(item.id).trailingBodyRaw == Self.draft)
        let size = url.withUnsafeFileSystemRepresentation { getxattr($0, "com.example.s168", nil, 0, 0, 0) }
        #expect(size == 1)
        #expect(try await Self.bodies(root, item.id) == [Self.draft])
    }
}
