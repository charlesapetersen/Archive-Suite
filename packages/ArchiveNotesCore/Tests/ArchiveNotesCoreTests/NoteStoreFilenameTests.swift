@testable import ArchiveNotesCore
import Darwin
import Foundation
import Testing

struct NoteStoreFilenameTests {
    @Test func generatedMultilingualTitlesFitAtWholeCharacterBoundaries() async throws {
        let count = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64
        let seed: UInt64 = 0x50C3_F11E
        var state = seed
        let characters = ["界", "ש", "e\u{0301}", "📚", "👩🏽‍💻", "A"]
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch)
        for index in 0..<count {
            let title = (0..<(20 + index % 101)).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1
                return characters[Int((state >> 32) % UInt64(characters.count))]
            }.joined()
            let candidate = NoteStore.sanitizedTitle(title)
            let context = "seed \(seed), case \(index), \(title.debugDescription)"
            #expect(!candidate.isEmpty && candidate.utf8.count <= 200, "\(context)")
            #expect(Array(title.prefix(candidate.count).utf8) == Array(candidate.utf8), "\(context)")
            if let next = title.dropFirst(candidate.count).first {
                #expect(candidate.utf8.count + String(next).utf8.count > 200, "\(context)")
            }

            // Exercise the real save on a few cases in each run without creating thousands of notes.
            if index.isMultiple(of: count / 8) {
                let item = makeNote(title: title)
                let ref = try await store.create(item)
                try await checkNote(item, at: ref.url, in: store)
                #expect(ref.url.lastPathComponent.utf8.count <= Int(NAME_MAX), "\(context)")
            }
        }
    }

    private static let titles = [
        String(repeating: "界", count: 85),
        String(repeating: "क", count: 86),
        String(repeating: "ش", count: 127),
        String(repeating: "א", count: 127),
        String(repeating: "ייִדיש", count: 26),
        String(repeating: "Ж", count: 130),
        String(repeating: "A", count: 199) + "e\u{301} at the boundary",
        "Before\0After",
        "Plain ASCII",
    ]

    @Test(arguments: titles)
    func createsNotesWithSafeFilenames(title: String) async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch)
        let item = makeNote(title: title)

        let ref = try await store.create(item)

        try await checkNote(item, at: ref.url, in: store)
    }

    @Test func createsReadableLongTitleInNestedLibrary() async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let folder = String(repeating: "a", count: 240)
        let root = scratch.appendingPathComponent(folder).appendingPathComponent(folder)
        let store = NoteStore(root: root)
        let item = makeNote(title: String(repeating: "界", count: 190))

        let ref = try await store.create(item)

        // Exercise the filesystem's full-path limit even when Foundation can create the file.
        var info = stat()
        if stat(ref.url.path, &info) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try await checkNote(item, at: ref.url, in: store)
    }

    @Test(arguments: titles)
    func guardedCreateUsesSafeFilenames(title: String) async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let lease = try OrganizationFile.Lease(root: scratch)
        let store = NoteStore(root: lease.root)
        let item = makeNote(title: title)

        _ = try await store.createGuarded(item, in: lease) {}
        let url = try await store.mdURL(for: item.id)

        try await checkNote(item, at: url, in: store)
    }

    @Test(arguments: titles)
    func savesRenamedNotesWithSafeFilenames(title: String) async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch)
        var item = makeNote(title: "Before rename")
        let original = try await store.create(item)
        item.title = title

        let ref = try await store.save(item)

        try await checkNote(item, at: ref.url, in: store)
        #expect(!FileManager.default.fileExists(atPath: original.url.path))
    }

    @Test(arguments: titles)
    func duplicatesNotesWithSafeFilenames(title: String) async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch)
        let item = try await seedLongTitle(title, in: store)

        let copy = try await store.duplicate(item.id)

        #expect(copy.item.id != item.id)
        #expect(copy.item.title == title + " copy")
        try await checkNote(copy.item, at: copy.ref.url, in: store, suffix: " copy")
        #expect(try await store.load(item.id).title == title)
    }

    @Test func recoversDraftWithSafeFilename() async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch)
        let item = try await seedLongTitle(String(repeating: "界", count: 85), in: store)

        let save = try await store.saveBody("My draft", basedOn: "Old body", for: item.id)
        let draft = try #require(save.recoveredDraft)

        #expect(save.body == "Current body")
        #expect(draft.item.title == item.title + " — Recovered draft")
        #expect(draft.item.trailingBodyRaw == "My draft")
        try await checkNote(draft.item, at: draft.ref.url, in: store, suffix: " — Recovered draft")
    }

    @Test func renamingToAnOccupiedFilenameLeavesRoomForTheNumber() async throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = NoteStore(root: scratch)
        var item = makeNote(title: "Before rename")
        let original = try await store.create(item)
        item.title = String(repeating: "界", count: 85)
        let stem = NoteStore.sanitizedTitle(item.title)
        let collision = original.url.deletingLastPathComponent().appendingPathComponent(stem + ".md")
        let existingContents = Data("Keep this file".utf8)
        try existingContents.write(to: collision)

        let ref = try await store.save(item)

        let filename = ref.url.lastPathComponent
        #expect(filename == stem + " (2).md")
        #expect(filename.utf8.count <= 255)
        #expect(try Data(contentsOf: collision) == existingContents)
        #expect(try await store.load(item.id).title == item.title)
    }

    private func checkNote(_ item: Item, at url: URL, in store: NoteStore, suffix: String = "") async throws {
        let filename = url.lastPathComponent
        let title = item.title.replacingOccurrences(of: "\0", with: "")
        let stem = url.deletingPathExtension().lastPathComponent
        #expect(url.pathExtension == "md")
        #expect(filename.utf8.count <= 255, "Filename uses \(filename.utf8.count) UTF-8 bytes")
        #expect(!filename.contains("\0"))
        #expect(stem.hasSuffix(suffix) || suffix.isEmpty)
        let prefix = stem.dropLast(suffix.count)
        #expect(!prefix.isEmpty && title.starts(with: prefix), "Filename must end at a whole character")
        if title.utf8.count < 200 {
            #expect(stem == title)
        }
        #expect(try await store.load(item.id).title == item.title)
    }

    private func makeScratchDirectory() throws -> URL {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteStoreFilename-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        return scratch
    }

    private func makeNote(title: String) -> Item {
        let time = Date()
        return Item(id: UUID(), kind: .note, title: title, dateUncertain: false, tags: [],
                    zotero: [], roundup: false, created: time, modified: time, schema: 1,
                    blocks: [], unknownFrontMatter: [], trailingBodyRaw: "Current body")
    }

    // A restored or externally edited note can have a long title under an existing short filename.
    private func seedLongTitle(_ title: String, in store: NoteStore) async throws -> Item {
        var item = makeNote(title: "Existing")
        let ref = try await store.create(item)
        item.title = title
        try Data(FrontMatterCodec.encode(item).utf8).write(to: ref.url)
        return item
    }
}
