import ArchiveNotesCore
import Foundation
import Testing

struct TemplateBodySaveTests {
    @Test(arguments: [true, false])
    func templateSavePreservesOutsideEdits(outsideBodyChanged: Bool) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TemplateBodySave-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = NoteStore(root: root)
        let outside = NoteStore(root: root)
        let id = UUID()
        let original = "Original text."
        let draft = "Draft typed in Notes."
        let item = Item(id: id, kind: .note, title: "Interview", dateUncertain: false,
                        tags: [], zotero: [], roundup: false, created: Date(), modified: Date(),
                        schema: 1, blocks: [], unknownFrontMatter: [], trailingBodyRaw: original)
        let ref = try await editor.createTemplate(item)
        let loaded = try await editor.loadTemplate(id)
        let baseline = BlockParser.serialize(leadingText: loaded.trailingBodyRaw, blocks: loaded.blocks)
        let outsideBody = outsideBodyChanged ? "Text from another editor." : original
        _ = try await outside.withTemplate(id) { item in
            item.trailingBodyRaw = outsideBody
            item.tags = ["Outside metadata"]
        }
        let bytesBeforeSave = try Data(contentsOf: ref.url)
        let outsideSaved = try await outside.loadTemplate(id)
        try #require(outsideSaved.trailingBodyRaw == outsideBody)

        let result = try await editor.saveTemplateBody(draft, basedOn: baseline, for: id)

        let reopened = NoteStore(root: root)
        let saved = try await reopened.loadTemplate(id)
        let recoveries = await reopened.allTemplates().filter { $0.id != id }
        #expect(saved.tags == ["Outside metadata"])
        if outsideBodyChanged {
            #expect(result.body == outsideBody)
            #expect(saved.trailingBodyRaw == outsideBody)
            #expect(try Data(contentsOf: ref.url) == bytesBeforeSave)
            let recovery = try #require(recoveries.first)
            #expect(recoveries.count == 1)
            #expect(result.recoveredDraft?.item.id == recovery.id)
            #expect(try await reopened.loadTemplate(recovery.id).trailingBodyRaw == draft)
        } else {
            #expect(result.body == draft)
            #expect(saved.trailingBodyRaw == draft)
            #expect(result.recoveredDraft == nil)
            #expect(recoveries.isEmpty)
        }
    }
}
