import ArchiveCore
import ArchiveNotesCore
import Foundation
import Testing
@testable import ArchiveSuiteOperations

struct CitationAuditTests {
    @Test func pdfFindAndResolveUsePhysicalPagesAndScope() throws {
        let fixture = try Fixture()
        let other = try Fixture()
        let guid = try fixture.marker(fixture.archive)
        _ = try fixture.marker(other.archive)
        let folder = fixture.archive.appendingPathComponent("Box 12")
        try fixture.makeDirectory(folder)
        let relative = "Box 12/Letters & accounts.pdf"
        let pdf = try fixture.writePDF(relative, text: nil,
                                       pages: ["budget meeting", nil, "Meeting minutes and budget", "budget alone"])
        let hiddenFolder = fixture.archive.appendingPathComponent("Private")
        try fixture.makeDirectory(hiddenFolder)
        _ = try fixture.writePDF("Private/hidden.pdf", text: "secret")
        try FileManager.default.createSymbolicLink(at: fixture.archive.appendingPathComponent("alias.pdf"),
                                                   withDestinationURL: pdf)
        let metadata = fixture.archive.appendingPathComponent(ContainerFile.folderName)
        try fixture.makeDirectory(metadata)
        try Wire.encode(ContainerLevelMap(levels: [.box])).write(to: metadata.appendingPathComponent(ContainerLevelMap.fileName))
        let scopes = try fixture.configure([fixture.archiveGrant(excluded: ["Private"]),
                                            other.archiveGrant(), fixture.notesGrant()])
        let before = try sourceState(fixture.archive)
        func link(_ path: String, _ page: Int?) -> String {
            DurableLink.readerReveal(rootGUID: guid, relativePath: path, page: page).url.absoluteString
        }
        let target = try fixture.json(.resolveLink(scope: scopes[0], url: link(relative, 3)))
        let ref = try #require(target["ref"] as? String)
        #expect(target["status"] as? String == "resolved")
        #expect(target["pageIndex"] as? Int == 2)
        #expect(target["pageNumber"] as? Int == 3)
        #expect((target["container"] as? [String: String])?.values.contains("Box 12") == true)
        let whole = try fixture.json(.resolveLink(scope: scopes[0], url: link(relative, nil)))
        #expect(whole["ref"] as? String == ref)
        #expect(whole["pageIndex"] == nil)
        for missing in [link(relative, 5), link("Private/hidden.pdf", 1), link("alias.pdf", 1),
                        link("../Letters.pdf", nil), link("absent.pdf", nil)] {
            #expect(try fixture.json(.resolveLink(scope: scopes[0], url: missing))["status"] as? String == "missing")
        }
        for wrong in [scopes[1], scopes[2]] {
            let result = try fixture.json(.resolveLink(scope: wrong, url: link(relative, 3)))
            #expect(result as? [String: String] == ["status": "wrong_scope"])
        }
        #expect(throws: ReadFailure.invalidRequest) {
            try fixture.result(.resolveLink(scope: scopes[0], url: "https://example.invalid"))
        }
        #expect(throws: ReadFailure.invalidRequest) {
            try fixture.result(.resolveLink(scope: scopes[0], url: link(relative, 1) + "&page=3"))
        }
        // Durable links carry 1-based pages, so a nonpositive page is a malformed link (S-203), not a missing page.
        for page in ["0", "-1", "-9223372036854775808"] {
            #expect(throws: ReadFailure.invalidRequest) {
                try fixture.result(.resolveLink(scope: scopes[0], url: link(relative, nil) + "&page=" + page))
            }
        }
        let first = try fixture.json(.archiveFindInDoc(scope: scopes[0], ref: ref, query: "meeting budget", page: .init(limit: 1)))
        let firstHit = try #require((first["rows"] as? [[String: Any]])?.first)
        #expect(first["pageCount"] as? Int == 4)
        #expect(first["total"] as? Int == 2)
        #expect(firstHit["pageIndex"] as? Int == 0)
        #expect((firstHit["snippet"] as? String)?.contains("budget meeting") == true)
        let cursor = try #require(first["nextCursor"] as? String)
        let next = try fixture.rows(.archiveFindInDoc(scope: scopes[0], ref: ref, query: "meeting budget", page: .init(cursor: cursor)))
        #expect(next.compactMap { $0["pageIndex"] as? Int } == [2])
        #expect(try fixture.rows(.archiveFindInDoc(scope: scopes[0], ref: ref, query: "missing term", page: .init())).isEmpty)
        #expect(try fixture.rows(.archiveFindInDoc(scope: scopes[0], ref: ref, query: "meeting alone", page: .init())).isEmpty)
        #expect(throws: ReadFailure.staleCursor) {
            try fixture.result(.archiveFindInDoc(scope: scopes[0], ref: ref, query: "meeting", page: .init(cursor: cursor)))
        }
        #expect(throws: ReadFailure.notFound) {
            try fixture.result(.archiveFindInDoc(scope: scopes[1], ref: ref, query: "budget", page: .init()))
        }
        #expect(try sourceState(fixture.archive) == before)
        try FileManager.default.moveItem(at: pdf, to: hiddenFolder.appendingPathComponent(pdf.lastPathComponent))
        #expect(try fixture.json(.resolveLink(scope: scopes[0], url: link(relative, 3)))["status"] as? String == "missing")
        #expect(throws: ReadFailure.notFound) {
            try fixture.result(.archiveFindInDoc(scope: scopes[0], ref: ref, query: "meeting budget", page: .init(cursor: cursor)))
        }
    }

    @Test func archiveChronologyUsesCatalogueAndLegacyDates() throws {
        let fixture = try Fixture()
        let legacy = try Fixture()
        for (title, date) in [("Early", "1910s"), ("Later", "1919-11-09"), ("Undated", "")] {
            let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
            let pdf = try fixture.writePDF(title + ".pdf", text: "supply committee", identity: identity)
            func field(_ value: Any) -> [String: Any] {
                ["state": "value", "value": value, "fieldRevision": UUID().uuidString, "origin": "user"]
            }
            var fields = [
                "documentKind": field("Letter"), "senders": field(["Élodie Dupont"]),
                "recipients": field(["Ada Smith"]), "byline": field(["R. Jones"]),
            ]
            if !date.isEmpty { fields["documentDate"] = field(["date": date, "uncertain": true]) }
            try fixture.writeCompanion(for: pdf, identity: identity, title: title, fields: fields)
        }
        _ = try legacy.writePDF("Legacy.pdf", text: "supply committee", finderTags: ["Unread", "1914", "Métaux"])
        let scopes = try fixture.configure([fixture.archiveGrant(mode: "adopted"), legacy.archiveGrant()])
        func search(_ options: ReadRequest.Chronology, kind: String? = "letter", tag: String? = "letters",
                    page: ReadRequest.ListPage = .init()) -> ReadRequest {
            .archiveSearch(scope: scopes[0], query: "committee", tag: tag, date: nil, container: nil,
                           page: page, chronology: options, kind: kind)
        }
        #expect(try fixture.rows(search(.init(person: "elodie", sort: .dateAsc))).compactMap { $0["title"] as? String }
                == ["Early", "Later", "Undated"])
        #expect(try fixture.rows(search(.init(dateFrom: "1919-11-09", dateTo: "1919-11", person: "smith", sort: .dateDesc)))
            .compactMap { $0["title"] as? String } == ["Later", "Early"])
        #expect(try fixture.rows(search(.init(person: "jones"))).count == 3)
        #expect(try fixture.rows(search(.init(person: "committee"))).isEmpty)
        #expect(try fixture.rows(search(.init(), kind: "invoice")).isEmpty)
        #expect(try fixture.rows(search(.init(), tag: "invoice")).isEmpty)
        for invalid in [ReadRequest.Chronology(dateFrom: "December"), .init(dateFrom: "1920", dateTo: "1919")] {
            #expect(throws: ReadFailure.invalidRequest) { try fixture.result(search(invalid)) }
        }
        let page = try fixture.json(search(.init(sort: .dateDesc), page: .init(limit: 1)))
        let cursor = try #require(page["nextCursor"] as? String)
        #expect(throws: ReadFailure.staleCursor) {
            try fixture.result(search(.init(sort: .dateAsc), page: .init(cursor: cursor)))
        }
        #expect(try fixture.rows(.archiveSearch(scope: scopes[1], query: "committee", tag: "metaux", date: "1914",
                                                container: nil, page: .init(), chronology: .init(dateTo: "1914-01"))).count == 1)
    }

    @Test func zoteroNotesKeepVisiblePassagesAndBackReferences() throws {
        let fixture = try Fixture()
        let note = UUID()
        let publicFolder = UUID()
        let privateFolder = UUID()
        let zoteroID = UUID()
        let attachmentID = UUID()
        let select = "zotero://select/library/items/ABCDEFGH"
        let citation = "Élodie Dupont, Port Ledgers (1910)"
        let noteBody = BlockParser.serialize(leadingText: "Opening remarks", blocks: [
            .init(kind: .zoteroItem, blockId: zoteroID, source: .init(display: citation, zoteroSelect: select),
                  markdown: "portledger passage", unknownHeaderFields: []),
            .init(kind: .zoteroAttachment, blockId: attachmentID, source: .init(page: 7, zoteroSelect: select),
                  markdown: "attachment note", unknownHeaderFields: []),
        ])
        _ = try fixture.writeNote("Ledger notes", body: noteBody, id: note, metadata: """
            date: "1910"
            date_precision: decade
            date_uncertain: true
            quality: 2
            tags: ["Métaux"]
            zotero:
              - selectLink: "\(select)"
                itemKey: ABCDEFGH
                library: library
                citation: "\(citation)"
              - selectLink: "zotero://select/library/items/IJKLMNOP"
                itemKey: IJKLMNOP
                library: library
            """)
        let target = SourceAnchor.notePassage(sourceNoteId: note, sourceBlockIndex: 2, sourceTitle: "Ledger notes",
                                              sourceDateDisplay: "", sourceBlockId: zoteroID)
        let snapshot = BlockParser.serialize(leadingText: nil, blocks: [
            .init(kind: .notePassage, source: target, markdown: "derivedsnapshot", unknownHeaderFields: []),
        ])
        let visible = try fixture.writeNote("Ledger extract", body: snapshot, kind: "extract", metadata: """
            date: "1917-04"
            date_precision: month
            """)
        let hidden = try fixture.writeNote("Private extract", body: snapshot, kind: "extract")
        _ = try fixture.writeNote("Undated", body: "")
        let folders: [VFolder] = [
            .init(id: publicFolder, name: "Research", sortOrder: 0, kind: .normal),
            .init(id: privateFolder, name: "Private", sortOrder: 1, kind: .normal),
        ]
        try fixture.graph(folders: folders, membership: [(note, publicFolder), (visible, publicFolder), (hidden, privateFolder)])
        let scope = try #require(fixture.configure([fixture.notesGrant(excluded: [privateFolder])]).first)
        func search(_ text: String = "", kind: ReadRequest.NoteKind? = nil, folder: String? = nil, tag: String? = nil,
                    options: ReadRequest.Chronology = .init(), page: ReadRequest.ListPage = .init()) -> ReadRequest {
            .notesSearch(scope: scope, query: text, kind: kind, folder: folder, page: page, chronology: options, tag: tag)
        }
        func resolve(_ id: UUID, _ block: Int?) throws -> [String: Any] {
            try fixture.json(.resolveLink(scope: scope, url: DurableLink.notesOpen(id: id, block: block).url.absoluteString))
        }
        let before = try sourceState(fixture.notes)
        let foldersResult = try fixture.rows(.notesFolders(scope: scope, page: .init()))
        let folderRef = try #require(foldersResult.first?["ref"] as? String)
        let hits = try fixture.rows(search("portledger", kind: .note, folder: folderRef, tag: "metaux",
                                           options: .init(dateFrom: "1918-06-30", dateTo: "1919", person: "elodie")))
        let hit = try #require(hits.first)
        let ref = try #require(hit["ref"] as? String)
        #expect(hit["blockId"] as? String == zoteroID.uuidString.lowercased())
        #expect(hit["blockIndex"] as? Int == 1)
        #expect(hit["date"] as? String == "1910")
        #expect(hit["datePrecision"] as? String == "decade")
        #expect(hit["dateUncertain"] as? Bool == true)
        #expect(hit["quality"] as? Int == 2)
        #expect(hit["tags"] as? [String] == ["Métaux"])
        #expect((hit["folders"] as? [[String: String]])?.first?["ref"] == folderRef)
        let get = try fixture.json(.notesGet(scope: scope, ref: ref, cursor: nil))
        let zotero = try #require(get["zotero"] as? [[String: String]])
        #expect(zotero == [["selectLink": select, "itemKey": "ABCDEFGH", "citation": citation],
                           ["selectLink": "zotero://select/library/items/IJKLMNOP", "itemKey": "IJKLMNOP"]])
        #expect((get["blocks"] as? [[String: Any]])?.compactMap { $0["blockIndex"] as? Int } == [1, 2])
        #expect((get["body"] as? String)?.contains("attachment note") == true)
        let provenance = try #require(get["provenance"] as? [[String: String]])
        #expect(provenance.map { $0["kind"] } == ["zotero-item", "zotero-attachment"])
        #expect(provenance.last?["page"] == "7")
        let extracts = try #require(hit["derivedExtracts"] as? [[String: Any]])
        #expect(extracts.compactMap { $0["title"] as? String } == ["Ledger extract"])
        #expect((get["derivedExtracts"] as? [[String: Any]])?.first?["passageCount"] as? Int == 1)
        let extractHit = try #require(try fixture.rows(search("derivedsnapshot", kind: .extract)).first)
        let extractRef = try #require(extractHit["ref"] as? String)
        let extract = try fixture.json(.notesGet(scope: scope, ref: extractRef, cursor: nil))
        let extractProvenance = try #require((extract["provenance"] as? [[String: String]])?.first)
        #expect(extractProvenance["ref"] == ref)
        #expect(extractProvenance["link"] == DurableLink.notesOpen(id: note, block: 1).url.absoluteString)
        #expect(try resolve(note, 1)["ref"] as? String == ref)
        #expect(try resolve(note, 0)["blockIndex"] as? Int == 0)
        #expect(try resolve(note, 3)["status"] as? String == "missing")
        #expect(try resolve(hidden, 0) as? [String: String] == ["status": "missing"])
        #expect(try fixture.rows(search(options: .init(sort: .dateDesc))).compactMap { $0["title"] as? String }
                == ["Ledger extract", "Ledger notes", "Undated"])
        let stats = try fixture.json(.notesStats(scope: scope, breakdown: .folders, page: .init()))
        #expect(stats["total"] as? Int == 3)
        #expect(stats["byKind"] as? [String: Int] == ["note": 2, "extract": 1])
        #expect(stats["withZotero"] as? Int == 1)
        #expect((stats["rows"] as? [[String: Any]])?.first?["count"] as? Int == 2)
        #expect(try sourceState(fixture.notes) == before)
        let first = try fixture.json(search(options: .init(sort: .dateAsc), page: .init(limit: 1)))
        let cursor = try #require(first["nextCursor"] as? String)
        try fixture.graph(folders: folders, membership: [(note, privateFolder), (visible, publicFolder), (hidden, privateFolder)])
        #expect(try resolve(note, 1)["status"] as? String == "missing")
        #expect(try fixture.rows(search("derivedsnapshot")).isEmpty)
        #expect(throws: ReadFailure.staleCursor) {
            try fixture.result(search(options: .init(sort: .dateAsc), page: .init(cursor: cursor)))
        }
    }

    @Test func zoteroDoesNotMakeOtherRestrictedProvenanceShareable() throws {
        let fixture = try Fixture()
        let root = try fixture.marker(fixture.archive)
        let privateFolder = fixture.archive.appendingPathComponent("Private")
        try fixture.makeDirectory(privateFolder)
        _ = try fixture.writePDF("Private/Source.pdf", text: "original")
        let archiveURL = DurableLink.readerReveal(rootGUID: root, relativePath: "Private/Source.pdf", page: 1).url
        let sourceID = UUID()
        let restrictedID = UUID()
        let source = BlockParser.serialize(leadingText: nil, blocks: [
            .init(kind: .zoteroItem, source: .init(zoteroSelect: "zotero://select/library/items/ABCDEFGH"),
                  markdown: "publiczotero", unknownHeaderFields: []),
            .init(kind: .readerPage, blockId: restrictedID, source: .init(link: archiveURL.absoluteString),
                  markdown: "privatearchiveprose", unknownHeaderFields: []),
        ])
        _ = try fixture.writeNote("Mixed sources", body: source, id: sourceID)
        let extract = BlockParser.serialize(leadingText: nil, blocks: [
            .init(kind: .notePassage,
                  source: .notePassage(sourceNoteId: sourceID, sourceBlockIndex: 1, sourceTitle: "Mixed sources",
                                       sourceDateDisplay: "", sourceBlockId: restrictedID),
                  markdown: "privateextractprose", unknownHeaderFields: []),
        ])
        _ = try fixture.writeNote("privateextracttitle", body: extract, kind: "extract")
        let scopes = try fixture.configure([fixture.archiveGrant(excluded: ["Private"]), fixture.notesGrant()])
        let scope = scopes[1]
        let rows = try fixture.rows(.notesSearch(scope: scope, query: "publiczotero", kind: nil, folder: nil, page: .init()))
        let ref = try #require(rows.first?["ref"] as? String)
        let result = try fixture.json(.notesGet(scope: scope, ref: ref, cursor: nil))
        #expect((result["derivedExtracts"] as? [[String: Any]])?.isEmpty == true)
        #expect(try fixture.rows(.notesSearch(scope: scope, query: "privateextractprose", kind: nil,
                                              folder: nil, page: .init())).isEmpty)
        let link = DurableLink.notesOpen(id: sourceID, block: 1).url.absoluteString
        #expect(try fixture.json(.resolveLink(scope: scope, url: link)) as? [String: String] == ["status": "missing"])
        #expect(try !fixture.cacheContains("privatearchiveprose"))
        #expect(try !fixture.cacheContains("privateextractprose"))
    }
}
