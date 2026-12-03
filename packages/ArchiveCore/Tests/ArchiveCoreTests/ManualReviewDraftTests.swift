import Foundation
import Testing
@testable import ArchiveCore

struct ManualReviewDraftTests {
    @Test func draftRestartsWithPendingTextAndCommandHistory() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, _) = try fixture(in: root)
        let first = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [0])
        let second = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [1, 2])
        var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: [first, second])
        let store = ManualReviewStore(directory: root.appendingPathComponent("drafts"))
        try store.save(draft, replacing: nil)
        try draft.apply(.reorder(second.id, before: first.id))
        try draft.apply(.start(second.id))
        try draft.apply(.continueDocument(first.id))
        try draft.apply(.endDocument)
        draft.editCard {
            $0.dateText[.date] = "12 March 1958"
            $0.pendingSubject = "Housing"
        }
        try store.save(draft, replacing: 0)
        var resumed = try ManualReviewStore(directory: root.appendingPathComponent("drafts")).open(draft.id)
        #expect(resumed == draft)
        try resumed.apply(.saveCard)
        let document = try #require(resumed.state.orderedDocuments.first)
        #expect(document.fields.entries[.date]?.value == "1958-03-12")
        #expect(document.fields.addedSubjects == ["Housing"])
        #expect(resumed.state.pages(in: document.id).map(\.physicalIndices) == [[1, 2], [0]])
        try resumed.apply(.subjects([document.id], text: "Planning", add: true))
        try store.save(resumed, replacing: draft.revision)
        #expect(throws: ManualReviewError.staleDraft) { try store.save(draft, replacing: 0) }
        var restarted = try store.open(draft.id)
        restarted.undo()
        #expect(restarted.state.documents[document.id]?.fields.addedSubjects == ["Housing"])
        restarted.redo()
        #expect(restarted.state.documents[document.id]?.fields.addedSubjects == ["Housing", "Planning"])
    }

    @Test func markersSplitsAndJoinsKeepExplicitFieldChoices() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, _) = try fixture(in: root)
        let pages = (0..<6).map { ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [$0]) }
        var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: pages)
        try draft.apply(.marker(pages[0].id, isBox: true, name: "Box 7"))
        try draft.apply(.marker(pages[1].id, isBox: false, name: "Folder 3"))
        try draft.apply(.start(pages[2].id))
        try draft.apply(.continueDocument(pages[3].id))
        try draft.apply(.endDocument)
        draft.editCard { $0.dateText[.date] = "1958-02-31" }
        #expect(throws: ManualReviewError.self) { try draft.apply(.saveCard) }
        draft.editCard { $0.dateText[.date] = "1958" }
        try draft.apply(.saveCard)
        try draft.apply(.marker(pages[4].id, isBox: true, name: "Box 8"))
        #expect(draft.state.container(at: pages[3].id).folder == "Folder 3")
        #expect(draft.state.container(at: pages[5].id).folder == nil)
        #expect(draft.state.container(at: pages[5].id).box == "Box 8")
        try draft.apply(.split(pages[3].id, retainFieldsInNewDocument: true))
        let documents = draft.state.orderedDocuments
        #expect(documents.count == 2)
        #expect(documents[1].fields.entries[.date]?.evidencePage == nil)
        try draft.apply(.join(documents[0].id, documents[1].id, retainingFieldsFrom: nil))
        #expect(draft.state.orderedDocuments.first?.fields.entries[.date]?.value == "1958")
        draft.undo()
        #expect(draft.state.orderedDocuments == documents)
    }

    @Test func closingCardKeepsItsPageVisibleAndFilingIdentityIgnoresOtherDocuments() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, _) = try fixture(in: root)
        let pages = (0..<4).map { ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [$0]) }
        var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: pages)
        try draft.apply(.start(pages[0].id))
        try draft.apply(.skip(pages[1].id))
        try draft.apply(.continueDocument(pages[2].id))
        checkCursor(draft, is: pages[3].id)
        try draft.apply(.endDocument)
        checkCursor(draft, is: pages[0].id)
        draft.select(pages[3].id)
        checkCursor(draft, is: pages[0].id)
        draft.editCard { $0.fields.entries[.title] = .init(value: "Letter", evidencePage: pages[0].id) }
        try draft.apply(.saveCard)
        checkCursor(draft, is: pages[3].id)
        let letter = try #require(draft.state.orderedDocuments.first)
        let frozenKey = try draft.filingKey(for: letter.id)
        try draft.apply(.start(pages[3].id))
        try draft.apply(.endDocument)
        draft.editCard { $0.fields.entries[.title] = .init(value: "Map", evidencePage: pages[3].id) }
        try draft.apply(.saveCard)
        #expect(try draft.filingKey(for: letter.id) == frozenKey)
        let map = try #require(draft.state.orderedDocuments.last)
        #expect(throws: ManualReviewError.conflictingFields) {
            try draft.apply(.join(letter.id, map.id, retainingFieldsFrom: nil))
        }
        try draft.apply(.join(letter.id, map.id, retainingFieldsFrom: map.id))
        #expect(draft.state.documents[letter.id]?.fields.entries[.title]?.value == "Map")
        #expect(try draft.filingKey(for: letter.id) != frozenKey)
    }

    private func checkCursor(_ draft: ManualReviewDraft, is id: UUID) {
        #expect(draft.state.cursor == id)
    }

    @Test func sourceRejectsReplacementLinksAndChangedBytes() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, url) = try fixture(in: root)
        let original = Data("test".utf8)
        #expect(try source.bytes(in: root, limit: 4) == original)
        try Data("edit".utf8).write(to: url)
        #expect(throws: ManualReviewError.changedInput(source.relativePath)) { try source.verify(in: root) }
        try original.write(to: url, options: .atomic)
        #expect(throws: ManualReviewError.changedInput(source.relativePath)) { try source.verify(in: root) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: url)
        #expect(throws: ManualReviewError.unavailableInput("link")) {
            try ManualReviewSource(root: root, relativePath: "link")
        }
        #expect(throws: ManualReviewError.unavailableInput("../scan.pdf")) {
            try ManualReviewSource(root: root, relativePath: "../scan.pdf")
        }
    }

    @Test func damagedCheckpointIsRetained() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, _) = try fixture(in: root)
        let page = ManualReviewDraft.Page(sourceID: source.id, physicalIndices: [0])
        var draft = ManualReviewDraft(kind: .pdfs, root: root, sources: [source], pages: [page])
        let store = ManualReviewStore(directory: root)
        try store.save(draft, replacing: nil)
        let id = try #require(store.list().first)
        let url = root.appendingPathComponent(id.uuidString).appendingPathExtension("json")
        let damaged = Data("interrupted".utf8)
        try damaged.write(to: url)
        try draft.apply(.start(page.id))
        #expect(throws: ManualReviewError.damagedDraft) { try store.save(draft, replacing: 0) }
        #expect(try Data(contentsOf: url) == damaged)
    }

    @Test func filedFieldsSplitNamesAndTrimText() {
        var fields = ManualReviewDraft.Fields()
        fields.entries[.author] = .init(value: " Alice Smith; Bob Jones ;; ", evidencePage: nil)
        fields.entries[.recipient] = .init(value: "   ", evidencePage: nil)
        fields.entries[.title] = .init(value: "  Letter home \n", evidencePage: nil)
        fields.entries[.documentType] = .init(value: " \t", evidencePage: nil)
        #expect(fields.names(.author) == ["Alice Smith", "Bob Jones"])
        #expect(fields.names(.recipient) == [])
        #expect(fields.text(.title) == "Letter home")
        #expect(fields.text(.documentType) == "")
        #expect(fields.names(.notes) == nil)
        #expect(fields.text(.notes) == nil)
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func fixture(in root: URL) throws -> (ManualReviewSource, URL) {
        let url = root.appendingPathComponent("scan.pdf")
        try Data("test".utf8).write(to: url)
        return (try ManualReviewSource(root: root, relativePath: url.lastPathComponent), url)
    }
}
