import AppKit
import Testing
@testable import ArchiveNotes
import ArchiveNotesCore

@MainActor
@Suite("Zotero Scannable Cite")
struct ZoteroScannableCiteTests {
    @Test(arguments: [12345, 0, nil] as [Int?])
    func copiesPersonalCiteToPasteboard(userID: Int?) async throws {
        let ref = try #require(ZoteroSelectLink.parse("zotero://select/library/items/ITEM1234"))
        let stub = StubZoteroTransport()
        let library = userID.map { #""library": {"type":"user","id":\#($0)},"# } ?? ""
        await stub.enqueue(statusCode: 200, data: Data("""
            {"key":"ITEM1234", \(library)
             "meta":{"creatorSummary":"Lovelace","parsedDate":"1843-08-12"},
             "data":{"title":"Analytical Engine Notes","date":"August 12, 1843"}}
            """.utf8))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let oldType = NSPasteboard.PasteboardType("test.scannable-cite")
        try #require(board.setString("previous payload", forType: oldType))

        try await ZoteroScannableCite.copy(ref, using: ZoteroClient(transport: stub), to: board)

        #expect(board.string(forType: .string) == "{ | Lovelace, 1843 | | |zu:\(userID ?? 0):ITEM1234}")
        #expect(board.string(forType: oldType) == nil)
        let requests = await stub.invocations.map(\.request)
        #expect(requests.map { $0.url?.path } == ["/api/users/0/items/ITEM1234"])
        #expect(requests.map(\.httpMethod) == ["GET"])
    }

    @Test
    func copiesGroupAttachmentParentToPasteboard() async throws {
        let anchor = SourceAnchor(display: "Scan", page: 4,
                                  zoteroSelect: "zotero://select/groups/67890/items/FILE1234")
        let box = SourceAnchorBox(anchor: anchor, kind: .zoteroAttachment)
        let ref = try #require(box.zoteroCitationRef)
        let stub = StubZoteroTransport()
        await stub.enqueue(statusCode: 200, data: Data("""
            {"key":"FILE1234","library":{"type":"group","id":67890},
             "meta":{},"data":{"title":"Full text PDF","parentItem":"ITEM1234"}}
            """.utf8))
        await stub.enqueue(statusCode: 200, data: Data("""
            {"key":"ITEM1234","library":{"type":"group","id":67890},
             "meta":{"creatorSummary":"Müller and Ives","parsedDate":"1912"},
             "data":{"title":"Correspondence","date":"1912"}}
            """.utf8))
        let chip = BlockHeaderChipView(box: box, onReveal: nil)
        #expect(chip.menu?.items.map(\.title) == ["Open in Zotero", "Copy Scannable Cite"])
        #expect(chip.accessibilityCustomActions()?.map(\.name).contains("Copy Scannable Cite") == true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }

        try await ZoteroScannableCite.copy(ref, using: ZoteroClient(transport: stub), to: board)

        #expect(board.string(forType: .string) == "{ | Müller and Ives, 1912 | | |zg:67890:ITEM1234}")
        #expect(await stub.invocations.map { $0.request.url?.path } ==
                ["/api/groups/67890/items/FILE1234", "/api/groups/67890/items/ITEM1234"])
    }

    @Test
    func markerKeepsFiveFieldsAndHandlesMissingMetadata() {
        #expect(ZoteroScannableCite.marker(identifier: "zu:0:ITEM1234", creator: "  ",
                                         title: "Dispatch {A | B}\n[extract]", parsedDate: "0000-00-00", date: nil) ==
                "{ | Dispatch A B [extract], no date | | |zu:0:ITEM1234}")
        #expect(ZoteroScannableCite.marker(identifier: "zg:42:ITEM1234", creator: nil,
                                         title: nil, parsedDate: nil, date: "Spring 1904") ==
                "{ | Untitled, Spring 1904 | | |zg:42:ITEM1234}")
    }

    @Test(arguments: [403, 404, 200])
    func rejectedLookupKeepsPreviousClipboard(statusCode: Int) async throws {
        let ref = try #require(ZoteroSelectLink.parse("zotero://select/groups/42/items/ITEM1234"))
        let stub = StubZoteroTransport()
        // A successful HTTP response can still describe an item in the wrong group.
        await stub.enqueue(statusCode: statusCode, data: Data("""
            {"key":"ITEM1234","library":{"type":"group","id":43},"data":{"title":"Another library"}}
            """.utf8))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.setString("previous text", forType: .string))
        let expectedError: ZoteroClient.ClientError = switch statusCode {
        case 403: .localAPIOff
        case 404: .itemNotFound
        default: .unexpectedResponse
        }

        await #expect(throws: expectedError) {
            try await ZoteroScannableCite.copy(ref, using: ZoteroClient(transport: stub), to: board)
        }
        #expect(board.string(forType: .string) == "previous text")
    }

    @Test
    func copyKeepsTextCopiedDuringLookup() async throws {
        let ref = try #require(ZoteroSelectLink.parse("zotero://select/library/items/ITEM1234"))
        let stub = StubZoteroTransport()
        await stub.enqueue(statusCode: 200, data: Data("""
            {"key":"ITEM1234","library":{"type":"user","id":12345},"data":{"title":"Notebook"}}
            """.utf8))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let transport = ClipboardChangingTransport(stub: stub) {
            board.clearContents()
            _ = board.setString("newly copied text", forType: .string)
        }

        await #expect(throws: ZoteroScannableCite.ClipboardError.changed) {
            try await ZoteroScannableCite.copy(ref, using: ZoteroClient(transport: transport), to: board)
        }
        #expect(board.string(forType: .string) == "newly copied text")
    }

    private struct ClipboardChangingTransport: ZoteroTransport {
        let stub: StubZoteroTransport
        let changeClipboard: @MainActor @Sendable () -> Void

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            await changeClipboard()
            return try await stub.send(request)
        }
    }
}
