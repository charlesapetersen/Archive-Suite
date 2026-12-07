import ArchiveNotesCore
import Foundation
import Testing

struct NoteStoreFrontMatterTests {
    @Test func zoteroMetadataSurvivesSavingAndReopening() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteStoreZotero-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteStore(root: root)
        let id = UUID()
        let body = "Existing Markdown body.\n"
        let initial = Item(id: id, kind: .note, title: "Untitled", dateUncertain: false,
                           tags: [], zotero: [], roundup: false, created: Date(), modified: Date(),
                           schema: 1, blocks: [], unknownFrontMatter: [], trailingBodyRaw: body)
        _ = try await store.create(initial)

        let values = [
            ("Single-line title", "Single-line citation"),
            (#"Title: literal \n and \r"#, #"Citation: "quoted" and C:\notes\references"#),
            ("Zotero title\nSecond title line\r\nThird title line\rLast title line",
             "Zotero citation\n  Archive: box 3\r\n\r" + #"Literal \n and \r, "quoted""# + "\n"),
        ]
        for (title, citation) in values {
            let ref = ZoteroRef(selectLink: "zotero://select/library/items/TEST1234",
                                itemKey: "TEST1234", library: .user, citation: citation)
            _ = try await store.withItem(id) { item in
                item.title = title
                item.zotero = [ref]
            }

            let reopened = try await NoteStore(root: root).load(id)
            #expect(reopened.title == title)
            #expect(reopened.zotero == [ref])
            #expect(reopened.trailingBodyRaw == body)
        }
    }

    @Test func metadataSavesPreserveUnknownMultilineYAMLAndBody() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteStoreFrontMatter-\(UUID())", isDirectory: true)
        let id = UUID()
        let directory = NoteStore.itemDir(root: root, id: id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = directory.appendingPathComponent("Imported note.md")
        let literal = """
            future_description: |+

              First paragraph.

              Second paragraph with a colon: keep this.
            """ + "\n\n\n"
        let nested = """
            future_details:
              first: value

              summary: >-
                First paragraph.
            \u{20}\u{20}
                Second paragraph.
              last: value
            """ + "\n"
        let body = "\r\n# Heading\r\n\r\nFirst paragraph.\r\n---\nLast paragraph.  "
        let header = """
            ---
            id: \(id.uuidString)
            title: Imported note
            """ + "\n"
        try Data((header + literal + "quality: 2\n" + nested + "---\n" + body).utf8).write(to: url)

        let store = NoteStore(root: root)
        for roundup in [true, false] {
            let saved = try await store.withItem(id) { $0.roundup = roundup }
            let contents = try Data(contentsOf: saved.ref.url)
            #expect(contents.range(of: Data(literal.utf8)) != nil, "Keep the complete literal, including trailing blank lines")
            #expect(contents.range(of: Data(nested.utf8)) != nil, "Keep the complete nested mapping and folded value")
            #expect(contents.suffix(body.utf8.count) == Data(body.utf8), "Keep the Markdown body byte for byte")
            let reopened = try await store.load(id)
            #expect(reopened.roundup == roundup)
            #expect(reopened.quality == 2)
        }
    }
}
