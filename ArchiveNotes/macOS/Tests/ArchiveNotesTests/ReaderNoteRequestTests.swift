import AppKit
import ArchiveCore
import ArchiveNotesCore
import XCTest
@testable import ArchiveNotes

@MainActor
final class ReaderNoteRequestTests: XCTestCase {
    private let guid = UUID(uuidString: "950abad1-2dd6-458e-a8fd-001122334455")!

    private func source(_ path: String = "Box 7/Évrard & Wu.pdf", page: Int? = nil, jpeg: String? = nil) -> String {
        DurableLink.readerReveal(rootGUID: guid, relativePath: path, page: page, jpegRelativePath: jpeg).url.absoluteString
    }

    private func makeTicket(source: String?) -> (URL, NSPasteboard) {
        let token = UUID().uuidString.lowercased()
        let board = NSPasteboard(name: .init("com.archivesuite.new-note." + token))
        board.prepareForNewContents(with: .currentHostOnly)
        if let source { board.setString(source, forType: .string) }
        return (URL(string: "archivenotes://new-note?token=" + token)!, board)
    }

    func testValidSourcePreservesPageAndPartnerInSourceBlock() throws {
        let link = source(page: 3, jpeg: "JPEG/Évrard & Wu.jpg")
        let request = try XCTUnwrap(ReaderNoteRequest(source: link))
        XCTAssertEqual(request.anchor.link, link)
        XCTAssertEqual(request.anchor.page, 3)
        XCTAssertEqual(request.anchor.display, "Évrard & Wu — p. 3")
        let block = request.block
        XCTAssertEqual(block.kind, .readerPage)
        XCTAssertNotNil(block.blockId)
        XCTAssertEqual(block.source, request.anchor)
        XCTAssertTrue(block.markdown.isEmpty)
    }

    func testMalformedSourcesAreRejected() {
        for link in [source("/abs.pdf"), source("../escape.pdf"), source("Box//page.pdf"), source("Box/./page.pdf"),
                     source("Box/a\nb.pdf"), source(page: 0), source(page: -1), source(jpeg: "../image.jpg"),
                     "https://example.org", "archivereader://reveal?root=\(guid)&rel=page.pdf"] {
            XCTAssertNil(ReaderNoteRequest(source: link), link)
        }
    }

    func testBareURLDoesNotCreateAndTicketsAreConsumedOnceInArrivalOrder() async {
        let router = NotesDeepLinkRouter()
        let (bare, emptyBoard) = makeTicket(source: nil)
        let (first, firstBoard) = makeTicket(source: source("one.pdf"))
        let (second, secondBoard) = makeTicket(source: source("two.pdf"))
        defer { [emptyBoard, firstBoard, secondBoard].forEach { $0.releaseGlobally() } }
        router.handle(bare)
        XCTAssertTrue(router.pendingReaderNotes.isEmpty)
        router.handle(first)
        router.handle(first)
        router.handle(second)
        var forwarded: [String] = []
        await router.forwardReaderNotes(whenIndexReady: false) { _ in XCTFail("The library is still opening") }
        XCTAssertEqual(router.pendingReaderNotes.count, 2)
        await router.forwardReaderNotes(whenIndexReady: true) { request in
            forwarded.append(request.anchor.display ?? "")
        }
        XCTAssertEqual(forwarded, ["one", "two"])
        XCTAssertTrue(router.pendingReaderNotes.isEmpty)
        router.handle(DurableLink.notesOpen(id: guid, block: 2).url)
        XCTAssertEqual(router.pendingOpen?.id, guid)
        XCTAssertEqual(router.pendingOpen?.block, 2)
    }

    func testCreatesAndOpensNoteWithPersistentProvenanceInInbox() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let index = NotesIndex(url: scratch.appendingPathComponent("index.sqlite3"))
        try await index.open()
        let organization = OrganizationStore(index: index)
        try await organization.load(storeRoot: scratch)
        let store = NoteStore(root: scratch)
        let model = NotesModel(organization: organization, index: index, noteStore: store)
        let request = try XCTUnwrap(ReaderNoteRequest(source: source()))
        let createdID = await model.createNoteFromReader(request)
        let id = try XCTUnwrap(createdID)
        let note = try await store.load(id)
        XCTAssertEqual(note.title, "Évrard & Wu")
        XCTAssertEqual(note.kind, .note)
        XCTAssertEqual(note.blocks.count, 1)
        XCTAssertEqual(note.blocks.first?.kind, .readerDoc)
        XCTAssertEqual(note.blocks.first?.source, request.anchor)
        XCTAssertNotNil(note.blocks.first?.blockId)
        XCTAssertTrue(organization.memberships.contains { $0.itemId == id && $0.folderId == OrganizationStore.inboxFolderId })
        XCTAssertEqual(model.pendingOpen?.id, id)
        await index.close()
    }

    func testNoLibraryReportsHowToRetry() async throws {
        let index = NotesIndex(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let model = NotesModel(organization: OrganizationStore(index: index))
        let request = try XCTUnwrap(ReaderNoteRequest(source: source()))
        let id = await model.createNoteFromReader(request)
        XCTAssertNil(id)
        XCTAssertTrue(model.statusMessage?.contains("Open or create a library") == true)
    }
}
