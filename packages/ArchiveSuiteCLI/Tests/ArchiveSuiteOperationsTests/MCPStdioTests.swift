import ArchiveCore
import ArchiveNotesCore
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import Testing
@testable import ArchiveSuiteOperations

struct MCPStdioTests {
    @Test func desktopSelectionNarrowsLiveGrantsAndWarmCache() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let extra = fixture.dir.appendingPathComponent("Extra Archive")
        let ungranted = fixture.dir.appendingPathComponent("Unshared Archive")
        for path in [extra, ungranted, fixture.archive.appendingPathComponent("Private"),
                     fixture.archive.appendingPathComponent("Host only")] {
            try fixture.makeDirectory(path)
        }
        let root = try fixture.marker(fixture.archive)
        _ = try fixture.writePDF("Public.pdf", text: "desktop public")
        _ = try fixture.writePDF("Private/Private.pdf", text: "secret permanent")
        _ = try fixture.writePDF("Host only/Other.pdf", text: "secret desktop excluded")
        let grant = fixture.archiveGrant(excluded: ["Private"])
        let ids = try home.configure([grant, ["kind": "archive", "mode": "legacy", "path": extra.path],
                                      fixture.notesGrant()])
        let archive = ids[0], other = ids[1], notes = ids[2]
        let originalState = try sourceState(fixture.archive)
        let standard = try MCPClient.connect(home)
        let warm = try standard.call("archive_search", ["scope": archive, "query": "desktop excluded"]).toolJSON()
        #expect((warm["rows"] as? [[String: Any]])?.count == 1)
        try standard.finish()

        let arguments = ["mcp", "--desktop-bundle", "true", "[\"Host only\"]",
                         "${user_config.notes_library}", fixture.archive.path, ungranted.path]
        let desktop = try MCPClient.connect(home, arguments: arguments)
        let scopes = try desktop.request("resources/read", ["uri": "archivelab://scopes"]).result()
        let contents = try #require(scopes["contents"] as? [[String: Any]])
        let payload = try #require(contents.only?["text"] as? String)
        let selected = try #require(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [[String: String]])
        #expect(selected.only?["scope"] == archive)
        #expect(selected.only?["kind"] == "archive")
        let visible = try desktop.call("archive_search", ["scope": archive]).toolJSON()
        let rows = try #require(visible["rows"] as? [[String: Any]])
        #expect(rows.count == 1)
        #expect(!String(decoding: try Wire.json(visible), as: UTF8.self).contains("secret"))
        let publicLink = DurableLink.readerReveal(rootGUID: root, relativePath: "Public.pdf", page: 1).url.absoluteString
        let hiddenLink = DurableLink.readerReveal(rootGUID: root, relativePath: "Host only/Other.pdf", page: 1).url.absoluteString
        let publicTarget = try desktop.call("resolve_link", ["scope": archive, "url": publicLink]).toolJSON()
        #expect(publicTarget["ref"] as? String == rows.only?["ref"] as? String)
        #expect(try desktop.call("resolve_link", ["scope": archive, "url": hiddenLink]).toolJSON()["status"] as? String == "missing")
        #expect(try desktop.call("resolve_link", ["scope": other, "url": publicLink]).toolError() == "not_found")
        #expect(try desktop.call("archive_search", ["scope": other]).toolError() == "not_found")
        #expect(try desktop.call("notes_search", ["scope": notes]).toolError() == "not_found")
        #expect(try desktop.call("notes_create", [:]).toolError() == "read_only")
        #expect(try sourceState(fixture.archive) == originalState)

        _ = try home.configure([fixture.notesGrant()])
        #expect(try desktop.call("archive_search", ["scope": archive]).toolError() == "not_found")
        try desktop.finish()
        let desktopNotes = try MCPClient.connect(home, arguments: [
            "mcp", "--desktop-bundle", "true", "[]", fixture.notes.path,
        ])
        let noteScopes = try desktopNotes.request("resources/read", ["uri": "archivelab://scopes"]).result()
        let noteContents = try #require(noteScopes["contents"] as? [[String: Any]])
        let notePayload = try #require(noteContents.only?["text"] as? String)
        let selectedNotes = try #require(JSONSerialization.jsonObject(with: Data(notePayload.utf8)) as? [[String: String]])
        #expect(selectedNotes.only?["scope"] == notes)
        #expect(selectedNotes.only?["kind"] == "notes")
        try desktopNotes.finish()

        var badArguments = arguments
        badArguments[2] = "false"
        let readWrite = try MCPClient(home: home, arguments: badArguments)
        try readWrite.finish(code: 1, diagnostic: true)
        badArguments[2] = "true"
        badArguments[3] = "[\"../outside\"]"
        let invalidExclude = try MCPClient(home: home, arguments: badArguments)
        try invalidExclude.finish(code: 1, diagnostic: true)
        badArguments.remove(at: 3)
        let missingExclude = try MCPClient(home: home, arguments: badArguments)
        try missingExclude.finish(code: 1, diagnostic: true)
    }

    @Test func discoveryAndInvalidRequests() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let client = try MCPClient.connect(home)
        let annotations = [
            "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false,
        ]
        var names: [String] = []
        var options: [String: Any] = [:]
        var discoveryCursors = Set<String>()
        repeat {
            let result = try client.request("tools/list", options).result()
            let tools = try #require(result["tools"] as? [[String: Any]])
            #expect((1...4).contains(tools.count))
            for tool in tools {
                names.append(try #require(tool["name"] as? String))
                #expect(tool["annotations"] as? [String: Bool] == annotations)
                let schema = try #require(tool["inputSchema"] as? [String: Any])
                #expect((schema["required"] as? [String])?.contains("scope") == true)
                #expect(schema["additionalProperties"] as? Bool == false)
            }
            if let next = result["nextCursor"] as? String {
                try #require(discoveryCursors.insert(next).inserted)
                options = ["cursor": next]
            } else {
                options = [:]
            }
        } while !options.isEmpty
        #expect(names == ["archive_search", "archive_get", "archive_find_in_doc", "render_page", "archive_stats",
                          "notes_search", "notes_get", "notes_folders", "notes_stats", "resolve_link"])
        let stale = try client.request("tools/list", ["cursor": "bad"]).errorMessage()
        #expect(stale.contains("stale_cursor"))

        for tool in ["catalogue_propose", "stage_improve_ocr", "notes_create", "notes_append", "notes_trash"] {
            #expect(try client.call(tool, [:]).toolError() == "read_only")
        }
        #expect(try client.call("config", [:]).toolError() == "not_found")
        #expect(try client.call("archive_search", [:]).toolError() == "invalid_request")
        let scope = UUID().uuidString
        let bogus = ["scope": scope, "root": "/tmp"]
        #expect(try client.call("archive_search", bogus).toolError() == "invalid_request")
        #expect(try client.call("archive_search", ["scope": scope, "limit": "1"]).toolError() == "invalid_request")
        let oversized = Data(repeating: 32, count: Wire.requestLimit + 1) + Data([10])
        try client.send(oversized)
        let rejection = try client.receive()
        #expect(rejection.object["id"] is NSNull)
        #expect((rejection.object["error"] as? [String: Any])?["data"] as? String == "too_large")
        _ = try client.request("ping", [:]).result()

        let promptList = try client.request("prompts/list", [:]).result()
        let prompt = try #require((promptList["prompts"] as? [[String: Any]])?.first?["name"] as? String)
        let promptResult = try client.request("prompts/get", ["name": prompt]).result()
        let messages = try #require(promptResult["messages"] as? [[String: Any]])
        let content = try #require(messages.first?["content"] as? [String: String])
        #expect(content["text"]?.contains("nextCursor") == true)
        let resources = try client.request("resources/list", [:]).result()
        let guide = try #require((resources["resources"] as? [[String: Any]])?.first?["uri"] as? String)
        let guideResult = try client.request("resources/read", ["uri": guide]).result()
        let guideContent = try #require((guideResult["contents"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(guideContent == content["text"])
        let templates = try client.request("resources/templates/list", [:]).result()
        #expect((templates["resourceTemplates"] as? [[String: Any]])?.count == 2)
        let error = try client.request("resources/read", ["uri": "file:///scratch/private-seed"]).errorMessage()
        #expect(error.contains("not_found"))
        #expect(!error.contains("private-seed"))
        try client.finish()

        for arguments in [["--allow-writes", "mcp", "--read-only"], ["--read-only", "--allow-writes", "mcp"],
                          ["mcp", "--read-only", "--allow-writes"]] {
            let refused = try MCPClient(home: home, arguments: arguments)
            try refused.finish(code: 1, diagnostic: true)
        }
        let explicit = try MCPClient.connect(home, explicitReadOnly: true)
        try explicit.finish()
    }

    @Test func citationAuditToolsUseTheSameScopeAndSyntaxAcrossTransports() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let guid = try fixture.marker(fixture.archive)
        _ = try fixture.writePDF("Minutes.pdf", text: nil, pages: ["budget", "minutes budget"])
        let note = try fixture.writeNote("Minutes", body: "notes about budget", metadata: """
            date: "1914-08"
            date_precision: month
            tags: ["Budget"]
            """)
        let scopes = try home.configure([fixture.archiveGrant(), fixture.notesGrant()])
        let client = try MCPClient.connect(home)
        let readerURL = DurableLink.readerReveal(rootGUID: guid, relativePath: "Minutes.pdf", page: 2).url.absoluteString
        let notesURL = DurableLink.notesOpen(id: note, block: 0).url.absoluteString

        func check(_ tool: String, _ command: [String], _ arguments: [String: Any]) throws -> [String: Any] {
            let mcp = try client.call(tool, arguments).toolJSON()
            let cli = try MCPClient(home: home, arguments: command)
            let bytes = try cli.readLine(allowEOF: true)
            try cli.finish()
            #expect(try JSONSerialization.jsonObject(with: bytes) as? NSDictionary == NSDictionary(dictionary: mcp))
            return mcp
        }

        let resolved = try check("resolve_link", ["link", "resolve", "--scope", scopes[0], "--url", readerURL],
                                 ["scope": scopes[0], "url": readerURL])
        let ref = try #require(resolved["ref"] as? String)
        #expect(resolved["status"] as? String == "resolved")
        #expect(resolved["pageIndex"] as? Int == 1)
        let matches = try check("archive_find_in_doc",
                                ["archive", "find-in-doc", "--scope", scopes[0], "--ref", ref, "--query", "budget"],
                                ["scope": scopes[0], "ref": ref, "query": "budget"])
        #expect(matches["total"] as? Int == 2)
        let stats = try check("notes_stats", ["notes", "stats", "--scope", scopes[1], "--by", "dates"],
                              ["scope": scopes[1], "by": "dates"])
        #expect(stats["withDates"] as? Int == 1)
        let noteLink = try client.call("resolve_link", ["scope": scopes[1], "url": notesURL]).toolJSON()
        #expect(noteLink["blockIndex"] as? Int == 0)
        let notes = try check("notes_search", ["notes", "search", "--scope", scopes[1], "--tag", "Budget",
                                              "--date-from", "1914-08-15", "--sort", "date_desc"],
                              ["scope": scopes[1], "tag": "Budget", "dateFrom": "1914-08-15", "sort": "date_desc"])
        #expect(try firstRef(notes) == noteLink["ref"] as? String)
        #expect(try client.call("archive_find_in_doc", ["scope": scopes[0], "ref": ref]).toolError() == "invalid_request")
        #expect(try client.call("archive_search", ["scope": scopes[0], "sort": "random"]).toolError() == "invalid_request")
        try client.finish()
    }

    @Test func guardedArchiveWritesWorkAcrossCLIAndMCP() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let support = fixture.dir.appendingPathComponent("ImproveOCR")
        try fixture.makeDirectory(support)
        _ = try #require(try ImproveOCRSupportIdentity.identity(of: support, create: true))
        let archiveID = try fixture.marker(fixture.archive)
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let pdf = try fixture.writePDF("Letter.pdf", text: "proposal scratch", identity: identity,
                                      searchableHeader: "Extracted text.\nletter.jpg\nApple Vision · Apple Vision · 13 November 2026")
        try fixture.writeCompanion(for: pdf, identity: identity, title: "Owner title")
        let companion = URL(fileURLWithPath: pdf.path + CatalogueRecord.companionSuffix)
        var grant = fixture.archiveGrant(mode: "adopted")
        grant["writeActions"] = ["catalogue_propose", "stage_improve_ocr"]
        grant["improveOCRSupport"] = support.path
        let scope = try #require(try home.configure([grant]).first)
        let original = try sourceState(fixture.archive)
        let client = try MCPClient.connect(home, allowWrites: true)

        var tools: [String: [String: Bool]] = [:]
        var cursor: String?
        repeat {
            let page = try client.request("tools/list", cursor.map { ["cursor": $0] } ?? [:]).result()
            for definition in try #require(page["tools"] as? [[String: Any]]) {
                let name = try #require(definition["name"] as? String)
                tools[name] = try #require(definition["annotations"] as? [String: Bool])
            }
            cursor = page["nextCursor"] as? String
        } while cursor != nil
        #expect(tools.count == 15)
        #expect(tools["catalogue_propose"] == [
            "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false,
        ])
        #expect(tools["stage_improve_ocr"] == [
            "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false,
        ])
        #expect(tools["notes_create"] == [
            "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false,
        ])
        #expect(tools["notes_append"] == [
            "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false,
        ])
        #expect(tools["notes_trash"] == [
            "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false,
        ])

        let rows = try #require(try client.call("archive_search", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])
        let ref = try #require(rows.only?["ref"] as? String)
        let selection = ["scope": scope, "ref": ref]
        let base = try #require(try client.call("archive_get", selection).toolJSON()["catalogueBase"] as? String)
        let edits = [["field": "publication", "value": "Boston Gazette"]]
        let proposal: [String: Any] = ["scope": scope, "ref": ref, "base": base, "edits": edits]
        let preview = try client.call("catalogue_propose", proposal).toolJSON()
        let token = try #require(preview["previewToken"] as? String)
        #expect(preview["status"] as? String == "preview")
        #expect(preview["willChange"] as? Bool == true)
        #expect(try sourceState(fixture.archive) == original)
        var changed = proposal
        changed["previewToken"] = token
        changed["edits"] = [["field": "publication", "value": "Other value"]]
        #expect(try client.call("catalogue_propose", changed).toolError() == "conflict")
        changed = proposal
        changed["edits"] = [["field": "title", "value": "Override owner"]]
        #expect(try client.call("catalogue_propose", changed).toolError() == "conflict")
        #expect(try sourceState(fixture.archive) == original)

        let editsJSON = String(decoding: try Wire.encode(edits), as: UTF8.self)
        let arguments = ["archive", "propose", "--scope", scope, "--ref", ref, "--base", base,
                         "--edits", editsJSON, "--preview-token", token]
        let denied = try MCPClient(home: home, arguments: arguments).commandOutput(code: 1)
        #expect(denied["code"] as? String == "read_only")
        let readOnly = try MCPClient.connect(home)
        var apply = proposal
        apply["previewToken"] = token
        #expect(try readOnly.call("catalogue_propose", apply).toolError() == "read_only")
        #expect(try readOnly.call("stage_improve_ocr", [
            "scope": scope, "entries": [["ref": ref, "pairIndices": [0]]],
        ]).toolError() == "read_only")
        try readOnly.finish()
        #expect(try sourceState(fixture.archive) == original)
        let before = try Data(contentsOf: companion)
        let saved = try MCPClient(home: home, arguments: ["--allow-writes"] + arguments).commandOutput()
        let artifact = try #require(saved["recoveryRef"] as? String)
        #expect(saved["status"] as? String == "saved")
        #expect(try Data(contentsOf: fixture.archive.appendingPathComponent(artifact)) == before)
        let catalogue = try CatalogueRecord(json: Data(contentsOf: companion))
        #expect(catalogue.documents.first?.fields?.publication?.origin == "model")
        #expect(try client.call("catalogue_propose", apply).toolError() == "conflict")

        let afterCatalogue = try sourceState(fixture.archive)
        #expect(afterCatalogue["Letter.pdf"] == original["Letter.pdf"])
        let freshReadOnly = try MCPClient.connect(home)
        #expect(try firstRef(freshReadOnly.call("archive_search", ["scope": scope]).toolJSON()) == ref)
        _ = try freshReadOnly.call("archive_get", selection).toolJSON()
        try freshReadOnly.finish()
        #expect(try sourceState(fixture.archive) == afterCatalogue)
        let rootInstance = try #require(UUID(uuidString: scope))
        let reader = try CatalogueReader(grantedRoot: fixture.archive, rootInstanceID: rootInstance, mode: .adopted,
                                         staysOnRootVolume: true, identifyPDF: CataloguePDFIdentity.identify)
        let recovery = CatalogueWriter(reader: reader)
        let occurrence = CatalogueAssociation.Occurrence(rootInstanceID: rootInstance, relativePath: pdf.lastPathComponent)
        let record = try recovery.retainedRecord(named: artifact, at: occurrence)
        #expect(record.originalJSON == before)
        let report = try recovery.recoveries(at: occurrence)
        #expect(report.artifacts.first { $0.artifact == artifact }?.state == .published)
        let impossiblePair: [String: Any] = ["scope": scope, "entries": [["ref": ref, "pairIndices": [999]]]]
        #expect(try client.call("stage_improve_ocr", impossiblePair).toolError() == "invalid_request")
        let stage: [String: Any] = ["scope": scope, "entries": [["ref": ref, "pairIndices": [0]]]]
        let staged = try client.call("stage_improve_ocr", stage).toolJSON()
        let link = try #require((staged["link"] as? String).flatMap(URL.init(string:)))
        let request = try ImproveOCRRequest(url: link)
        #expect(request == .manifest(requestID: request.requestID))
        let requestURL = ImproveOCRManifest.url(for: request.requestID, in: support)
        let manifest = try ImproveOCRManifest.decode(Data(contentsOf: requestURL), expecting: request.requestID, now: Date())
        #expect(manifest.rootGUID == archiveID)
        let entry = try #require(manifest.entries.only)
        let attrs = try FileManager.default.attributesOfItem(atPath: pdf.path)
        #expect(entry.relativePath == "Letter.pdf" && entry.pairIndices == [0])
        #expect(entry.byteCount == (attrs[.size] as? NSNumber)?.int64Value)
        #expect(entry.fileNumber == (attrs[.systemFileNumber] as? NSNumber)?.uint64Value)
        #expect(try entry.sha256 == SHA256.hash(data: Data(contentsOf: pdf)).map { String(format: "%02x", $0) }.joined())
        #expect(try sourceState(fixture.archive) == afterCatalogue)

        let entriesJSON = String(decoding: try Wire.encode([["ref": ref]]), as: UTF8.self)
        let cliStage = try MCPClient(home: home, arguments: ["--allow-writes", "archive", "stage-improve-ocr",
                                                            "--scope", scope, "--entries", entriesJSON]).commandOutput()
        let cliLink = try #require((cliStage["link"] as? String).flatMap(URL.init(string:)))
        let cliRequest = try ImproveOCRRequest(url: cliLink)
        #expect(cliRequest.requestID != request.requestID)
        let cliURL = ImproveOCRManifest.url(for: cliRequest.requestID, in: support)
        let cliManifest = try ImproveOCRManifest.decode(Data(contentsOf: cliURL), expecting: cliRequest.requestID, now: Date())
        #expect(cliManifest.entries.only?.pairIndices == nil)
        #expect(try sourceState(fixture.archive) == afterCatalogue)

        let requests = support.appendingPathComponent(ImproveOCRManifest.folder)
        let untouched = Set(try FileManager.default.contentsOfDirectory(atPath: requests.path))
        #expect(untouched == [requestURL.lastPathComponent, cliURL.lastPathComponent])
        _ = try home.configure([fixture.archiveGrant(mode: "adopted")])
        #expect(try client.call("stage_improve_ocr", stage).toolError() == "read_only")
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: requests.path)) == untouched)
        try client.finish()
    }

    @Test func notesDraftAppendAndRecoverableTrashAcrossCLIAndMCP() async throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let folder = VFolder(id: UUID(), name: "Research", sortOrder: 0, kind: .normal)
        let id = try fixture.writeNote("Original", body: "Opening prose\n<!-- block:freeform -->\nPrimary sources")
        let noteDir = NoteStore.itemDir(root: fixture.notes, id: id)
        let markdown = noteDir.appendingPathComponent("Note.md")
        let initial = try String(contentsOf: markdown, encoding: .utf8)
            .replacingOccurrences(of: "kind: note", with: "kind: note\nfuture_key: |\n  preserved YAML")
            .replacingOccurrences(of: "\n", with: "\r\n")
        try Data(initial.utf8).write(to: markdown)
        try fixture.graph(folders: [folder], membership: [(id, folder.id)])
        let guid = try fixture.marker(fixture.archive)
        _ = try fixture.writePDF("Source.pdf", text: "Source")
        let originalArchive = try sourceState(fixture.archive)
        var notes = fixture.notesGrant()
        notes["writeActions"] = ["notes_create", "notes_append", "notes_trash"]
        let grants = try home.configure([notes, fixture.archiveGrant()])
        let scope = grants[0]
        let archiveScope = grants[1]

        let readOnly = try MCPClient.connect(home)
        let originalState = try sourceState(fixture.notes)
        let client = try MCPClient.connect(home, allowWrites: true)
        let folderRef = try firstRef(client.call("notes_folders", ["scope": scope]).toolJSON())
        let ref = try firstRef(client.call("notes_search", ["scope": scope]).toolJSON())
        let archiveRef = try firstRef(client.call("archive_search", ["scope": archiveScope]).toolJSON())
        let get = ["scope": scope, "ref": ref]
        let initialGet = try client.call("notes_get", get).toolJSON()
        #expect(initialGet["passageCount"] as? Int == 2)
        let base = try #require(initialGet["notesBase"] as? String)
        let appendedBlock: [String: Any] = ["markdown": "PDF passage", "source": [
            "scope": archiveScope, "ref": archiveRef, "pageIndex": 0,
        ]]
        let append: [String: Any] = ["scope": scope, "ref": ref, "base": base, "blocks": [appendedBlock]]
        #expect(try readOnly.call("notes_append", append).toolError() == "read_only")
        #expect(try readOnly.call("notes_trash", [
            "scope": scope, "ref": ref, "base": base,
        ]).toolError() == "read_only")
        #expect(try readOnly.call("notes_create", [
            "scope": scope, "kind": "note", "title": "Denied draft", "folder": folderRef, "blocks": [appendedBlock],
        ]).toolError() == "read_only")
        let deniedTrash = try MCPClient(home: home, arguments: [
            "notes", "trash", "--scope", scope, "--ref", ref, "--base", base,
        ]).commandOutput(code: 1)
        #expect(deniedTrash["code"] as? String == "read_only")
        try readOnly.finish()
        #expect(try sourceState(fixture.notes) == originalState)
        #expect(try client.call("notes_append", append).toolJSON()["status"] as? String == "appended")
        let updated = try Data(contentsOf: markdown)
        #expect(updated.starts(with: Data(initial.utf8)))
        let note = try FrontMatterCodec.decode(String(decoding: updated, as: UTF8.self))
        #expect(note.blocks.count == 2)
        #expect(note.blocks.last?.source?.link == DurableLink.readerReveal(
            rootGUID: guid, relativePath: "Source.pdf", page: 1).url.absoluteString)
        #expect(try client.call("notes_append", append).toolError() == "conflict")
        #expect(try Data(contentsOf: markdown) == updated)

        let blockJSON = String(decoding: try JSONSerialization.data(withJSONObject: [
            ["source": ["scope": scope, "ref": ref, "blockIndex": 1]],
            ["source": ["scope": scope, "ref": ref, "blockIndex": 0]],
        ]), as: UTF8.self)
        let cli = try MCPClient(home: home, arguments: ["--allow-writes", "notes", "create", "--scope", scope,
                                                        "--kind", "extract", "--title", "Draft", "--folder", folderRef,
                                                        "--date", "1901", "--date-precision", "year", "--blocks", blockJSON])
        let draft = try cli.commandOutput()
        let draftRef = try #require(draft["ref"] as? String)
        let draftGet = ["scope": scope, "ref": draftRef]
        let result = try client.call("notes_get", draftGet).toolJSON()
        #expect(result["kind"] as? String == "extract")
        #expect(result["date"] as? String == "1901")
        let body = try #require(result["body"] as? String)
        #expect(body.hasPrefix("Primary sources") && body.contains("Opening prose"))
        let provenance = try #require(result["provenance"] as? [[String: String]])
        #expect(provenance.compactMap { $0["link"] } == [1, 0].map {
            DurableLink.notesOpen(id: id, block: $0).url.absoluteString
        })
        let graph = try #require(OrganizationFile.load(from: fixture.notes))
        let draftID = try #require(graph.memberships.first { $0.itemId != id }?.itemId)
        #expect(graph.memberships.first { $0.itemId == draftID }?.folderId == folder.id)

        let app = NoteStore(root: fixture.notes)
        let stale = try #require(result["notesBase"] as? String)
        _ = try await app.withItem(draftID) { $0.tags = ["App edit"] }
        let trash = ["scope": scope, "ref": draftRef, "base": stale]
        #expect(try client.call("notes_trash", trash).toolError() == "conflict")
        var currentTrash = trash
        currentTrash["base"] = try #require(try client.call("notes_get", draftGet).toolJSON()["notesBase"] as? String)
        #expect(try client.call("notes_trash", currentTrash).toolJSON()["status"] as? String == "trashed")
        #expect(try client.call("notes_trash", currentTrash).toolError() == "not_found")
        #expect(await app.trashedNotes().first?.formerFolderIds == [folder.id])
        #expect(try await app.putBack(draftID) == [folder.id])
        #expect(try client.call("notes_trash", currentTrash).toolError() == "conflict")
        #expect(try await app.load(draftID).tags == ["App edit"])
        #expect(OrganizationFile.load(from: fixture.notes)?.memberships.map(\.itemId) == [id])
        #expect(try sourceState(fixture.archive) == originalArchive)
        try client.finish()
    }

    @Test func notesWritesRefuseHiddenFoldersTrashCollisionsAndSymlinks() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let publicFolder = VFolder(id: UUID(), name: "Public", sortOrder: 0, kind: .normal)
        let hidden = VFolder(id: UUID(), name: "Private", sortOrder: 1, kind: .normal)
        let id = try fixture.writeNote("Visible", body: "Original")
        _ = try fixture.writeNote("Hidden", body: "Private")
        try fixture.graph(folders: [publicFolder, hidden], membership: [(id, publicFolder.id)])
        var grant = fixture.notesGrant()
        grant["writeActions"] = ["notes_create", "notes_append", "notes_trash"]
        let scope = try #require(home.configure([grant]).only)
        let client = try MCPClient.connect(home, allowWrites: true)
        let folders = try #require(try client.call("notes_folders", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])
        let hiddenRef = try #require(folders.first { $0["label"] as? String == "Private" }?["ref"] as? String)
        let ref = try #require((try client.call("notes_search", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])?
            .first { $0["title"] as? String == "Visible" }?["ref"] as? String)
        grant["excludeFolders"] = [hidden.id.uuidString]
        _ = try home.configure([grant])
        let get = ["scope": scope, "ref": ref]
        let protectedAssets = "items/" + id.uuidString.lowercased() + "/assets"
        try fixture.makeDirectory(fixture.notes.appendingPathComponent(protectedAssets, isDirectory: true))
        grant["excludePaths"] = [protectedAssets]
        _ = try home.configure([grant])
        let protectedBase = try #require(try client.call("notes_get", get).toolJSON()["notesBase"] as? String)
        #expect(try client.call("notes_trash", ["scope": scope, "ref": ref, "base": protectedBase])
            .toolError() == "not_found")
        grant.removeValue(forKey: "excludePaths")
        _ = try home.configure([grant])

        let base = try #require(try client.call("notes_get", get).toolJSON()["notesBase"] as? String)
        let trash = ["scope": scope, "ref": ref, "base": base]
        do {
            let lease = try OrganizationFile.Lease(root: fixture.notes)
            try lease.markPendingAppChanges()
        }
        #expect(try client.call("notes_get", get).toolError() == "unavailable")
        #expect(try client.call("notes_trash", trash).toolError() == "conflict")
        do {
            let lease = try OrganizationFile.Lease(root: fixture.notes)
            try lease.clearPendingAppChanges()
        }
        let fm = FileManager.default
        let trashRoot = fixture.notes.appendingPathComponent("Trash", isDirectory: true)
        let collision = trashRoot.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        try fixture.makeDirectory(collision)
        let saved = collision.appendingPathComponent("Existing.md")
        try Data("Existing".utf8).write(to: saved)
        let before = try sourceState(fixture.notes)
        #expect(try client.call("notes_create", ["scope": scope, "kind": "note",
                                               "folder": hiddenRef, "title": "Refuse"]).toolError() == "not_found")
        #expect(try client.call("notes_trash", trash).toolError() == "conflict")
        #expect(try sourceState(fixture.notes) == before)

        let away = fixture.dir.appendingPathComponent("Outside", isDirectory: true)
        try fm.moveItem(at: trashRoot, to: away)
        try fm.createSymbolicLink(at: trashRoot, withDestinationURL: away)
        #expect(try client.call("notes_trash", trash).toolError() == "unavailable")
        #expect(try Data(contentsOf: away.appendingPathComponent(id.uuidString.lowercased() + "/Existing.md"))
            == Data("Existing".utf8))
        let path = NoteStore.itemDir(root: fixture.notes, id: id).appendingPathComponent("Note.md")
        let parked = fixture.dir.appendingPathComponent("Outside.md")
        let original = try Data(contentsOf: path)
        try fm.moveItem(at: path, to: parked)
        try fm.createSymbolicLink(at: path, withDestinationURL: parked)
        #expect(try client.call("notes_append", [
            "scope": scope, "ref": ref, "base": base, "blocks": [["markdown": "Refuse"]],
        ]).toolError() == "not_found")
        #expect(try Data(contentsOf: parked) == original)
        try client.finish()
    }

    @Test func oldPreviewCannotFollowACopiedOccurrenceOrSymlink() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let pdf = try fixture.writePDF("Letter.pdf", text: "scratch letter", identity: identity)
        try fixture.writeCompanion(for: pdf, identity: identity, title: "Owner title")
        let companion = URL(fileURLWithPath: pdf.path + CatalogueRecord.companionSuffix)
        var grant = fixture.archiveGrant(mode: "adopted")
        grant["writeActions"] = ["catalogue_propose"]
        let scope = try #require(try home.configure([grant]).first)
        let client = try MCPClient.connect(home, allowWrites: true)
        let rows = try #require(try client.call("archive_search", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])
        let ref = try #require(rows.only?["ref"] as? String)
        let base = try #require(try client.call("archive_get", ["scope": scope, "ref": ref])
            .toolJSON()["catalogueBase"] as? String)
        var apply: [String: Any] = ["scope": scope, "ref": ref, "base": base,
                                    "edits": [["field": "publication", "value": "Gazette"]]]
        let previewToken = try #require(try client.call("catalogue_propose", apply).toolJSON()["previewToken"] as? String)
        apply["previewToken"] = previewToken

        let fm = FileManager.default
        let copy = fixture.archive.appendingPathComponent("Copy.pdf")
        let copyCompanion = URL(fileURLWithPath: copy.path + CatalogueRecord.companionSuffix)
        try fm.copyItem(at: pdf, to: copy)
        try fm.copyItem(at: companion, to: copyCompanion)
        let both = try #require(try client.call("archive_search", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])
        let copyRef = try #require(both.compactMap { $0["ref"] as? String }.filter { $0 != ref }.only)
        apply["ref"] = copyRef
        #expect(try client.call("catalogue_propose", apply).toolError() == "conflict")
        #expect(try Data(contentsOf: copyCompanion) == Data(contentsOf: companion))

        let outside = fixture.dir.appendingPathComponent("Outside.pdf")
        let outsideCompanion = URL(fileURLWithPath: outside.path + CatalogueRecord.companionSuffix)
        try fm.moveItem(at: pdf, to: outside)
        try fm.moveItem(at: companion, to: outsideCompanion)
        let outsideBytes = try Data(contentsOf: outsideCompanion)
        try fm.createSymbolicLink(at: pdf, withDestinationURL: outside)
        try fm.createSymbolicLink(at: companion, withDestinationURL: outsideCompanion)
        apply["ref"] = ref
        #expect(try client.call("catalogue_propose", apply).toolError() == "not_found")
        #expect(try Data(contentsOf: outsideCompanion) == outsideBytes)
        #expect(try Data(contentsOf: copyCompanion) == outsideBytes)
        #expect(try fm.contentsOfDirectory(atPath: fixture.archive.path).count == 4)
        try client.finish()
    }

    @Test func selectedSplitDocumentWritesOnlyItsVerifiedOwner() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let ownerID = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let memberID = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let doc = UUID()
        let owner = try fixture.writePDF("Owner.pdf", text: "owner", identity: ownerID)
        let member = try fixture.writePDF("Member.pdf", text: "member", identity: memberID)
        try fixture.writeCompanion(for: owner, identity: ownerID, title: "Title", document: doc)
        try fixture.writeCompanion(for: member, identity: memberID, title: "", owner: ownerID.fileID, document: doc)
        var grant = fixture.archiveGrant(mode: "adopted")
        grant["writeActions"] = ["catalogue_propose"]
        let scope = try #require(try home.configure([grant]).first)
        let client = try MCPClient.connect(home, allowWrites: true)
        let rows = try #require(try client.call("archive_search", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])
        let records = try rows.compactMap { row -> [String: Any]? in
            guard let ref = row["ref"] as? String else { return nil }
            return try client.call("archive_get", ["scope": scope, "ref": ref, "pageIndex": 0]).toolJSON()
        }
        let ref = try #require(records.first { $0["name"] as? String == "Member.pdf" }?["ref"] as? String)
        var request: [String: Any] = ["scope": scope, "ref": ref, "pageIndex": 0]
        request["base"] = try #require(try client.call("archive_get", request).toolJSON()["catalogueBase"] as? String)
        request["edits"] = [["field": "publication", "value": "Owner’s Gazette"]]
        request["previewToken"] = try #require(try client.call("catalogue_propose", request).toolJSON()["previewToken"] as? String)
        let before = try sourceState(fixture.archive)

        let ownerCompanion = URL(fileURLWithPath: owner.path + CatalogueRecord.companionSuffix)
        let copy = fixture.archive.appendingPathComponent("Copied owner.pdf")
        let copyCompanion = URL(fileURLWithPath: copy.path + CatalogueRecord.companionSuffix)
        try FileManager.default.copyItem(at: owner, to: copy)
        try FileManager.default.copyItem(at: ownerCompanion, to: copyCompanion)
        let withDuplicate = try sourceState(fixture.archive)
        #expect(try client.call("catalogue_propose", request).toolError() == "conflict")
        #expect(try sourceState(fixture.archive) == withDuplicate)
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.removeItem(at: copyCompanion)
        // The test's own creation and cleanup changed the root directory's timestamps.
        #expect(try sourceState(fixture.archive).filter { $0.key != "." } == before.filter { $0.key != "." })

        let saved = try client.call("catalogue_propose", request).toolJSON()
        #expect(saved["status"] as? String == "saved")
        let record = try CatalogueRecord(json: Data(contentsOf: ownerCompanion))
        #expect(record.documents.first?.fields?.publication?.origin == "model")
        let after = try sourceState(fixture.archive)
        for path in ["Owner.pdf", "Member.pdf", "Member.pdf" + CatalogueRecord.companionSuffix] {
            #expect(after[path] == before[path])
        }
        try client.finish()
    }

    @Test func improveOCRRefusesCopiedSupportAndARequestsSymlink() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let support = fixture.dir.appendingPathComponent("ImproveOCR")
        try fixture.makeDirectory(support)
        _ = try #require(try ImproveOCRSupportIdentity.identity(of: support, create: true))
        _ = try fixture.marker(fixture.archive)
        _ = try fixture.writePDF("Letter.pdf", text: "OCR scratch")
        var grant = fixture.archiveGrant()
        grant["writeActions"] = ["stage_improve_ocr"]
        grant["improveOCRSupport"] = support.path
        let scope = try #require(try home.configure([grant]).first)
        let client = try MCPClient.connect(home, allowWrites: true)
        let rows = try #require(try client.call("archive_search", ["scope": scope]).toolJSON()["rows"] as? [[String: Any]])
        let ref = try #require(rows.only?["ref"] as? String)
        let arguments: [String: Any] = ["scope": scope, "entries": [["ref": ref]]]

        let fm = FileManager.default
        let parked = fixture.dir.appendingPathComponent("OriginalSupport")
        try fm.moveItem(at: support, to: parked)
        try fm.copyItem(at: parked, to: support)
        #expect(try client.call("stage_improve_ocr", arguments).toolError() == "unavailable")
        let requests = support.appendingPathComponent(ImproveOCRManifest.folder)
        #expect(!fm.fileExists(atPath: requests.path))
        _ = try home.configure([grant])
        let outside = fixture.dir.appendingPathComponent("Outside")
        try fixture.makeDirectory(outside)
        try fm.createSymbolicLink(at: requests, withDestinationURL: outside)
        #expect(try client.call("stage_improve_ocr", arguments).toolError() == "unavailable")
        #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
        try client.finish()
    }

    @Test func archiveAndNotesReadsKeepPolicyAndWireBudgets() throws {
        let fixture = try Fixture()
        let adopted = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let hidden = fixture.archive.appendingPathComponent("Private")
        try fixture.makeDirectory(hidden)
        _ = try fixture.marker(fixture.archive)
        _ = try fixture.marker(adopted.archive)
        let first = try fixture.writePDF("A.pdf", text: "minutes publicneedle")
        let second = try fixture.writePDF("B.pdf", text: "minutes secondneedle")
        _ = try fixture.writePDF("C.pdf", text: nil)
        _ = try fixture.writePDF("Private/hidden.pdf", text: "privatestdioarchive")
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let adoptedPDF = try adopted.writePDF("Adopted.pdf", text: "catalogue stored text", identity: identity)
        try adopted.writeCompanion(for: adoptedPDF, identity: identity, title: "Catalogued title")
        let body = String(repeating: "é🙂\n\\\"\n", count: 4_000)
        let folder = UUID()
        let privateFolder = UUID()
        let note = try fixture.writeNote("Minutes note", body: body)
        let secretNote = try fixture.writeNote("Private note", body: "privatestdionotes")
        try fixture.graph(folders: [
            .init(id: folder, name: "Public", sortOrder: 0, kind: .normal),
            .init(id: privateFolder, name: "Private", sortOrder: 1, kind: .normal),
        ], membership: [(note, folder), (secretNote, folder), (secretNote, privateFolder)])
        let grants = [
            fixture.archiveGrant(excluded: ["Private"]), adopted.archiveGrant(mode: "adopted"),
            fixture.notesGrant(excluded: [privateFolder]),
        ]
        let scopes = try home.configure(grants)
        let archive = scopes[0]
        let catalogue = scopes[1]
        let notes = scopes[2]
        let client = try MCPClient.connect(home)
        let archiveBefore = try sourceState(fixture.archive)
        let adoptedBefore = try sourceState(adopted.archive)
        let notesBefore = try sourceState(fixture.notes)
        let query: [String: Any] = ["scope": archive, "query": "minutes", "limit": 1]
        #expect(try client.call("archive_search", ["scope": archive, "query": String(repeating: "é", count: 513)])
            .toolError() == "too_large")
        let page = try client.call("archive_search", query).toolJSON()
        let ref = try firstRef(page)
        let cursor = try #require(page["nextCursor"] as? String)
        let nextQuery = query.merging(["cursor": cursor]) { _, new in new }
        #expect(try firstRef(client.call("archive_search", nextQuery).toolJSON()) != ref)
        let found = try client.call("archive_get", ["scope": archive, "ref": ref, "pageIndex": 0]).toolJSON()
        #expect(found["pageNumber"] as? Int == 1)
        #expect((found["ocrText"] as? String)?.contains("minutes") == true)
        #expect((found["link"] as? String)?.hasPrefix("archivereader://") == true)

        let uri = "archivelab://archive/\(archive)/\(ref)?pageIndex=0"
        let fromResource = try client.request("resources/read", ["uri": uri]).resourceJSON()
        #expect(fromResource["ocrText"] as? String == found["ocrText"] as? String)
        let legacyURI = "archivesuite://archive/\(archive)/\(ref)?pageIndex=0"
        let fromLegacyResource = try client.request("resources/read", ["uri": legacyURI]).resourceJSON()
        #expect(fromLegacyResource["ocrText"] as? String == found["ocrText"] as? String)
        #expect(try client.request("resources/read", ["uri": uri + "&pageIndex=0"])
            .errorMessage().contains("invalid_request"))
        let stats = try client.call("archive_stats", ["scope": archive]).toolJSON()
        #expect(stats["total"] as? Int == 3)
        #expect((stats["ocrHealth"] as? [String: Int])?["missing_ocr"] == 1)
        let visible = try client.call("archive_search", ["scope": archive]).toolJSON()
        let rows = try #require(visible["rows"] as? [[String: Any]])
        let rowRefs = rows.compactMap { $0["ref"] as? String }
        #expect(rowRefs.count == 3)
        let entries = try rowRefs.map { candidate in
            try client.call("archive_get", ["scope": archive, "ref": candidate, "pageIndex": 0]).toolJSON()
        }
        #expect(entries.filter { $0["ocrStatus"] as? String == "missing" }.count == 1)

        let png = try client.call("render_page", ["scope": archive, "ref": ref, "pageIndex": 0, "maxPixels": 256])
        let image = try #require(try png.blocks().only)
        #expect(image["type"] as? String == "image")
        #expect(image["mimeType"] as? String == "image/png")
        let encoded = try #require(image["data"] as? String)
        let data = try #require(Data(base64Encoded: encoded))
        #expect(data.count <= 192 * 1024)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let pixels = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(pixels.width, pixels.height) == 256)

        let adoptedSearch = try client.call("archive_search", ["scope": catalogue, "query": "Catalogued"]).toolJSON()
        let adoptedRef = try firstRef(adoptedSearch)
        let adoptedItem = try client.request("resources/read",
                                             ["uri": "archivelab://archive/\(catalogue)/\(adoptedRef)"]).resourceJSON()
        let facts = try #require(adoptedItem["facts"] as? [String: Any])
        #expect(String(decoding: try JSONSerialization.data(withJSONObject: facts), as: UTF8.self)
            .contains("Catalogued title"))
        let noteFolder = try client.call("notes_folders", ["scope": notes]).toolJSON()
        let folderRows = try #require(noteFolder["rows"] as? [[String: Any]])
        #expect(folderRows.compactMap { $0["label"] as? String } == ["Public"])
        let folderRef = try #require(folderRows.first?["ref"] as? String)
        let noteSearch = try client.call("notes_search", ["scope": notes, "folder": folderRef]).toolJSON()
        let noteRef = try firstRef(noteSearch)
        #expect((noteSearch["rows"] as? [[String: Any]])?.count == 1)
        let noteURI = "archivelab://notes/\(notes)/\(noteRef)"
        var chunks = ""
        var next: String?
        var noteCursors = Set<String>()
        repeat {
            let uri = noteURI + (next.map { "?cursor=" + $0 } ?? "")
            let result = try client.request("resources/read", ["uri": uri]).resourceJSON()
            chunks += try #require(result["body"] as? String)
            next = result["nextCursor"] as? String
            if let next { try #require(noteCursors.insert(next).inserted) }
        } while next != nil
        #expect(chunks.trimmingCharacters(in: .newlines) == body.trimmingCharacters(in: .newlines))
        let noteTool = try client.call("notes_get", ["scope": notes, "ref": noteRef]).toolJSON()
        #expect(noteTool["nextCursor"] != nil)
        #expect(chunks.hasPrefix(try #require(noteTool["body"] as? String)))
        #expect(try sourceState(fixture.archive) == archiveBefore)
        #expect(try sourceState(adopted.archive) == adoptedBefore)
        #expect(try sourceState(fixture.notes) == notesBefore)

        let database = home.cache.appendingPathComponent(archive + ".sqlite3")
        let warm = try Data(contentsOf: database)
        _ = try client.call("archive_search", query).toolJSON()
        #expect(try Data(contentsOf: database) == warm)
        try Data("damaged".utf8).write(to: database)
        _ = try client.call("archive_search", query).toolJSON()
        for pdf in [first, second] {
            try FileManager.default.moveItem(at: pdf, to: hidden.appendingPathComponent(pdf.lastPathComponent))
        }
        #expect(try client.call("archive_search", nextQuery).toolError() == "stale_cursor")
        #expect(try client.request("resources/read", ["uri": uri]).errorMessage().contains("not_found"))
        #expect(try client.call("render_page", ["scope": archive, "ref": ref, "pageIndex": 0]).toolError() == "not_found")

        let cli = try MCPClient(home: home, arguments: ["notes", "get", "--scope", notes, "--ref", noteRef])
        let other = try client.call("notes_get", ["scope": notes, "ref": noteRef]).toolJSON()
        #expect(other["ref"] as? String == noteRef)
        let cliBytes = try cli.readLine(allowEOF: true)
        let cliNote = try #require(JSONSerialization.jsonObject(with: cliBytes) as? [String: Any])
        #expect(cliNote["ref"] as? String == noteRef)
        try cli.finish()
        _ = try home.configure(Array(grants.prefix(2)))
        #expect(try client.request("resources/read", ["uri": noteURI]).errorMessage().contains("not_found"))
        for file in try FileManager.default.contentsOfDirectory(at: home.cache, includingPropertiesForKeys: nil) {
            let bytes = try Data(contentsOf: file)
            for hidden in ["privatestdioarchive", "privatestdionotes", "publicneedle", "secondneedle", "Minutes note"] {
                #expect(bytes.range(of: Data(hidden.utf8)) == nil)
            }
        }
        try client.finish()
    }

    @Test func blockedImageDeliveryHoldsTheGrantLockUntilTheReplyIsSent() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let size = 256
        var seed: UInt32 = 12345
        let pixels = Data((0..<(size * size * 4)).map { _ in
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: seed >> 24)
        })
        let provider = try #require(CGDataProvider(data: pixels as CFData))
        let noise = try #require(CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32,
                                         bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: .init(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        _ = try fixture.writePDF("Noise.pdf", text: nil, size: .init(width: size, height: size), image: noise)
        let scope = try #require(try home.configure([fixture.archiveGrant()]).first)
        let client = try MCPClient.connect(home)
        let ref = try firstRef(client.call("archive_search", ["scope": scope]).toolJSON())
        let render: [String: Any] = ["scope": scope, "ref": ref, "pageIndex": 0, "maxPixels": size]

        let id = try client.beginRequest("tools/call", ["name": "render_page", "arguments": render])
        try client.waitForOutput()
        // The image exceeds the unread pipe's capacity. Its publication is still in progress.
        try home.expectGrantLocked(scope: scope)
        let revoke = try MCPClient(home: home, arguments: ["config", "replace"])
        try revoke.send(Data("[]".utf8))
        try revoke.closeInput()
        let reply = try client.receive()
        #expect(reply.object["id"] as? String == id)
        let image = try #require(try reply.blocks().only)
        let bytes = try #require(image["data"] as? String)
        #expect(bytes.utf8.count > 128 * 1024)
        try revoke.finish()
        #expect(try client.call("render_page", render).toolError() == "not_found")
        try client.finish()
    }

    @Test func textBudgetAccountsForEscapingAndRejectsAnIndivisibleRow() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let label = String(repeating: "\\\"", count: 1_400)
        try fixture.graph(folders: [
            .init(id: UUID(), name: "First folder", sortOrder: 0, kind: .normal),
            .init(id: UUID(), name: label, sortOrder: 1, kind: .normal),
        ], membership: [])
        let scope = try #require(try home.configure([fixture.notesGrant()]).first)
        let client = try MCPClient.connect(home)
        let page = try client.call("notes_folders", ["scope": scope]).toolJSON()
        let rows = try #require(page["rows"] as? [[String: Any]])
        #expect(rows.only?["label"] as? String == "First folder")
        let cursor = try #require(page["nextCursor"] as? String)
        #expect(try client.call("notes_folders", ["scope": scope, "cursor": cursor]).toolError() == "too_large")
        try client.finish()
    }

    @Test func notificationsCancelledAcceptsCancellationAndServesSubsequentRequests() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        _ = try fixture.writePDF("Cancel.pdf", text: "cancellation smoke text")
        let scope = try #require(try home.configure([fixture.archiveGrant()]).first)
        let client = try MCPClient.connect(home)
        // Send a notifications/cancelled frame (for an unknown or in-flight request) and verify the server
        // handles it cleanly and continues serving subsequent requests.
        let cancelFrame = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": ["requestId": "req-cancel-test", "reason": "client cancelled"],
        ]) + Data([10])
        try client.send(cancelFrame)
        let reply = try client.call("archive_search", ["scope": scope, "query": "cancellation"]).toolJSON()
        let rows = try #require(reply["rows"] as? [[String: Any]])
        #expect(rows.count == 1)
        try client.finish()
    }

    // S-144: a cancelled request still owns the reply slot and its lease until its own handler replies.
    @Test func cancelledInFlightRequestCannotTakeTheNextRequestsReply() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let second = fixture.dir.appendingPathComponent("Second Archive")
        try fixture.makeDirectory(second)
        _ = try fixture.writePDF("Cancel.pdf", text: "cancelled flight text")
        let ids = try home.configure([fixture.archiveGrant(), ["kind": "archive", "mode": "legacy", "path": second.path]])
        let first = ids[0], other = ids[1]
        let client = try MCPClient.connect(home)
        var firstLock: FileHandle? = try home.holdScopeLock(first)
        var otherLock: FileHandle? = try home.holdScopeLock(other)
        let cancelled = try client.beginRequest("tools/call", ["name": "archive_search",
                                                               "arguments": ["scope": first, "query": "cancelled"]])
        Thread.sleep(forTimeInterval: 0.3)
        try client.cancel(cancelled)
        let next = try client.beginRequest("tools/call", ["name": "archive_search", "arguments": ["scope": other]])
        Thread.sleep(forTimeInterval: 0.3)
        firstLock = nil
        Thread.sleep(forTimeInterval: 0.3)
        otherLock = nil
        _ = (firstLock, otherLock)
        let reply = try client.receive(skipping: cancelled)
        #expect(reply.object["id"] as? String == next)
        #expect((try reply.toolJSON()["rows"] as? [[String: Any]])?.isEmpty == true)
        #expect(try !home.isScopeLocked(first) && !home.isScopeLocked(other))
        _ = try client.request("ping", [:]).result()
        try client.finish()
    }

    @Test func cancellationAfterAnInFlightPrepareStillReleasesItsLease() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        _ = try fixture.writePDF("Cancel.pdf", text: "cancelled lease text")
        let scope = try #require(try home.configure([fixture.archiveGrant()]).first)
        let client = try MCPClient.connect(home)
        var lock: FileHandle? = try home.holdScopeLock(scope)
        let cancelled = try client.beginRequest("tools/call", ["name": "archive_search",
                                                               "arguments": ["scope": scope, "query": "lease"]])
        Thread.sleep(forTimeInterval: 0.3)
        try client.cancel(cancelled)
        Thread.sleep(forTimeInterval: 0.2)
        lock = nil
        _ = lock
        // Let the server's lock poll win before probing, then give its reply time to publish.
        Thread.sleep(forTimeInterval: 0.5)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while try home.isScopeLocked(scope), ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0.05) }
        #expect(try !home.isScopeLocked(scope))
        let reply = try client.receive(skipping: cancelled, request: client.beginRequest("ping", [:]))
        _ = try reply.result()
        try client.finish()
    }

    @Test func cancellationDuringPublicationKeepsTheLeaseAndTheSlot() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        _ = try fixture.writePDF("Noise.pdf", text: "publication noise", size: .init(width: 600, height: 600),
                                 image: noiseImage(edge: 768))
        let scope = try #require(try home.configure([fixture.archiveGrant()]).first)
        let client = try MCPClient.connect(home)
        let ref = try firstRef(client.call("archive_search", ["scope": scope, "query": "noise"]).toolJSON())
        // The image reply exceeds the pipe buffer, so publication stalls until the client reads.
        let render = try client.beginRequest("tools/call", ["name": "render_page", "arguments": [
            "scope": scope, "ref": ref, "pageIndex": 0, "maxPixels": 1024,
        ]])
        try client.waitForOutput()
        try client.cancel(render)
        let ping = try client.beginRequest("ping", [:])
        Thread.sleep(forTimeInterval: 0.5)
        #expect(try home.isScopeLocked(scope), "Cancellation released the lease of a reply still being written.")
        let image = try client.receive()
        #expect(image.object["id"] as? String == render)
        #expect(try image.blocks().only?["type"] as? String == "image")
        let pong = try client.receive()
        #expect(pong.object["id"] as? String == ping)
        _ = try pong.result()
        #expect(try !home.isScopeLocked(scope))
        try client.finish()
    }

    // S-259: a rejection waits for a stalled reply instead of being written into the middle of it.
    @Test func rejectionDuringPublicationWaitsForTheStalledReply() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        _ = try fixture.writePDF("Noise.pdf", text: "publication noise", size: .init(width: 600, height: 600),
                                 image: noiseImage(edge: 768))
        let scope = try #require(try home.configure([fixture.archiveGrant()]).first)
        let client = try MCPClient.connect(home)
        let ref = try firstRef(client.call("archive_search", ["scope": scope, "query": "noise"]).toolJSON())
        let render = try client.beginRequest("tools/call", ["name": "render_page", "arguments": [
            "scope": scope, "ref": ref, "pageIndex": 0, "maxPixels": 1024,
        ]])
        try client.waitForOutput()
        // A malformed and an unknown-method frame each draw a rejection while the image is stalled.
        try client.send(Data("not json\n".utf8))
        try client.send(Data(#"{"jsonrpc":"2.0","id":"unknown","method":"no/such"}"#.utf8) + Data([10]))
        Thread.sleep(forTimeInterval: 0.5)
        let image = try client.receive()
        #expect(image.object["id"] as? String == render)
        #expect(try image.blocks().only?["type"] as? String == "image")
        let malformed = try client.receive()
        #expect(malformed.object["id"] is NSNull)
        #expect((malformed.object["error"] as? [String: Any])?["code"] as? Int == -32600)
        let unknown = try client.receive()
        #expect(unknown.object["id"] as? String == "unknown")
        #expect((unknown.object["error"] as? [String: Any])?["code"] as? Int == -32601)
        _ = try client.request("ping", [:]).result()
        try client.finish()
    }

    // S-271: CLI and MCP searches distinguish conclusive results from incomplete reads while preserving exclusions.
    @Test func searchDistinguishesCompleteResultsFromUnreadableFilesAcrossCLIAndMCP() throws {
        let fixture = try Fixture()
        let home = try ScratchMCPHome(fixture)
        let excludedArchiveDir = fixture.archive.appendingPathComponent("Excluded")
        try fixture.makeDirectory(excludedArchiveDir)

        let uniqueTerm = "s271uniquecontractterm"
        let absentTerm = "s271absentcontrolterm"

        // Archive controls: healthy hit, PDF with genuinely no OCR, and excluded password-locked PDF.
        _ = try fixture.writePDF("Healthy.pdf", text: "archive \(uniqueTerm)")
        _ = try fixture.writePDF("NoOCR.pdf", text: nil)
        _ = try fixture.writePDF("Excluded/LockedExcluded.pdf", text: uniqueTerm, userPassword: "secret")

        // Notes controls: healthy note and excluded invalid UTF-8 note in canonical item folder.
        let excludedFolder = VFolder(id: UUID(), name: "PrivateFolder", parentId: nil, sortOrder: 0, kind: .normal)
        _ = try fixture.writeNote("ValidNote", body: "notes \(uniqueTerm)")
        let excludedBadNoteID = UUID()
        let excludedBadDir = NoteStore.itemDir(root: fixture.notes, id: excludedBadNoteID)
        try fixture.makeDirectory(excludedBadDir)
        try (Data([0xFF, 0xFE, 0x80]) + Data(uniqueTerm.utf8)).write(to: excludedBadDir.appendingPathComponent("Note.md"))
        try fixture.graph(folders: [excludedFolder], membership: [(excludedBadNoteID, excludedFolder.id)])

        let scopes = try home.configure([
            fixture.archiveGrant(excluded: ["Excluded"]),
            fixture.notesGrant(excluded: [excludedFolder.id]),
        ])
        let archiveScope = scopes[0]
        let notesScope = scopes[1]

        let client = try MCPClient.connect(home)

        func runBoth(_ tool: String, _ command: [String], _ arguments: [String: Any]) throws -> [String: Any] {
            let mcp = try client.call(tool, arguments).toolJSON()
            let cli = try MCPClient(home: home, arguments: command)
            let bytes = try cli.readLine(allowEOF: true)
            try cli.finish()
            let cliJSON = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            #expect(NSDictionary(dictionary: cliJSON) == NSDictionary(dictionary: mcp))
            return mcp
        }

        // 1. Archive controls (healthy hit, real zero hits, genuinely no OCR, excluded locked PDF): all conclusive.
        let archiveHit = try runBoth(
            "archive_search",
            ["archive", "search", "--scope", archiveScope, "--query", uniqueTerm],
            ["scope": archiveScope, "query": uniqueTerm]
        )
        #expect((archiveHit["rows"] as? [[String: Any]])?.count == 1)
        #expect(archiveHit["complete"] as? Bool == true)
        #expect(archiveHit["unreadableCount"] == nil)

        let archiveZero = try runBoth(
            "archive_search",
            ["archive", "search", "--scope", archiveScope, "--query", absentTerm],
            ["scope": archiveScope, "query": absentTerm]
        )
        #expect((archiveZero["rows"] as? [[String: Any]])?.isEmpty == true)
        #expect(archiveZero["complete"] as? Bool == true)
        #expect(archiveZero["unreadableCount"] == nil)

        // 2. Notes controls (healthy hit, real zero hits, excluded invalid UTF-8 note): all conclusive.
        let notesHit = try runBoth(
            "notes_search",
            ["notes", "search", "--scope", notesScope, "--query", uniqueTerm],
            ["scope": notesScope, "query": uniqueTerm]
        )
        #expect((notesHit["rows"] as? [[String: Any]])?.count == 1)
        #expect(notesHit["complete"] as? Bool == true)
        #expect(notesHit["unreadableCount"] == nil)

        let notesZero = try runBoth(
            "notes_search",
            ["notes", "search", "--scope", notesScope, "--query", absentTerm],
            ["scope": notesScope, "query": absentTerm]
        )
        #expect((notesZero["rows"] as? [[String: Any]])?.isEmpty == true)
        #expect(notesZero["complete"] as? Bool == true)
        #expect(notesZero["unreadableCount"] == nil)

        // 3. Add a visible inventoried password-locked PDF to Archive.
        _ = try fixture.writePDF("LockedVisible.pdf", text: uniqueTerm, userPassword: "secret")

        let archiveIncompleteZero = try runBoth(
            "archive_search",
            ["archive", "search", "--scope", archiveScope, "--query", absentTerm],
            ["scope": archiveScope, "query": absentTerm]
        )
        #expect((archiveIncompleteZero["rows"] as? [[String: Any]])?.isEmpty == true)
        #expect(archiveIncompleteZero["complete"] as? Bool == false)
        #expect(archiveIncompleteZero["unreadableCount"] as? Int == 1)

        // Warm-cache query with healthy hit still reports incomplete due to the locked PDF.
        let archiveIncompleteHit = try runBoth(
            "archive_search",
            ["archive", "search", "--scope", archiveScope, "--query", uniqueTerm],
            ["scope": archiveScope, "query": uniqueTerm]
        )
        #expect((archiveIncompleteHit["rows"] as? [[String: Any]])?.count == 1)
        #expect(archiveIncompleteHit["complete"] as? Bool == false)
        #expect(archiveIncompleteHit["unreadableCount"] as? Int == 1)

        // 4. Add a visible filesystem-readable Markdown file with invalid UTF-8 inside a canonical item folder.
        let visibleBadNoteID = UUID()
        let visibleBadDir = NoteStore.itemDir(root: fixture.notes, id: visibleBadNoteID)
        try fixture.makeDirectory(visibleBadDir)
        try (Data([0xFF, 0xFE, 0x80]) + Data(uniqueTerm.utf8)).write(to: visibleBadDir.appendingPathComponent("Note.md"))

        let notesIncompleteZero = try runBoth(
            "notes_search",
            ["notes", "search", "--scope", notesScope, "--query", absentTerm],
            ["scope": notesScope, "query": absentTerm]
        )
        #expect((notesIncompleteZero["rows"] as? [[String: Any]])?.isEmpty == true)
        #expect(notesIncompleteZero["complete"] as? Bool == false)
        #expect(notesIncompleteZero["unreadableCount"] as? Int == 1)

        let notesIncompleteHit = try runBoth(
            "notes_search",
            ["notes", "search", "--scope", notesScope, "--query", uniqueTerm],
            ["scope": notesScope, "query": uniqueTerm]
        )
        #expect((notesIncompleteHit["rows"] as? [[String: Any]])?.count == 1)
        #expect(notesIncompleteHit["complete"] as? Bool == false)
        #expect(notesIncompleteHit["unreadableCount"] as? Int == 1)

        try client.finish()
    }

    private func noiseImage(edge: Int) throws -> CGImage {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<(edge * edge * 4)).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(width: edge, height: edge, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: edge * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func firstRef(_ result: [String: Any]) throws -> String {
        try #require((result["rows"] as? [[String: Any]])?.first?["ref"] as? String,
                     "Expected a search match in \(result)")
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

private struct ScratchMCPHome {
    let url: URL
    let cache: URL
    let service: ReadService

    init(_ fixture: Fixture) throws {
        url = fixture.dir.appendingPathComponent("MCPHome")
        let applicationSupport = url.appendingPathComponent("Library/Application Support")
        let caches = url.appendingPathComponent("Library/Caches")
        try fixture.makeDirectory(applicationSupport)
        try fixture.makeDirectory(caches)
        cache = caches.appendingPathComponent("ArchiveSuiteCLI")
        service = ReadService(storage: .init(config: applicationSupport.appendingPathComponent("ArchiveSuiteCLI"),
                                            cache: cache))
    }

    func configure(_ data: [[String: Any]]) throws -> [String] {
        try service.replaceConfiguration(JSONSerialization.data(withJSONObject: data))
        let config = try #require(JSONSerialization.jsonObject(with: service.showConfiguration()) as? [[String: Any]])
        return config.compactMap { $0["id"] as? String }
    }

    func expectGrantLocked(scope: String? = nil) throws {
        let name = scope.map { "lock-\($0)" } ?? "lock"
        let path = url.appendingPathComponent("Library/Application Support/ArchiveSuiteCLI/\(name)").path
        let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK)
    }

    func holdScopeLock(_ scope: String) throws -> FileHandle {
        try service.storage.acquireScopeLock(try #require(UUID(uuidString: scope)))
    }

    func isScopeLocked(_ scope: String) throws -> Bool {
        let path = url.appendingPathComponent("Library/Application Support/ArchiveSuiteCLI/lock-\(scope)").path
        let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
        try #require(fd >= 0)
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return false }
        try #require(errno == EWOULDBLOCK)
        return true
    }
}

private final class MCPClient {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var buffered = Data()
    private var sequence = 0
    private var inputClosed = false

    init(home: ScratchMCPHome, arguments: [String]) throws {
        let testLocation = Bundle(for: TestBundleAnchor.self).bundleURL
        let testRun = URL(fileURLWithPath: CommandLine.arguments[0])
        let candidates = [testLocation.deletingLastPathComponent(),
                          testRun.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                            .deletingLastPathComponent()]
        let executable = candidates.map { $0.appendingPathComponent("archivelab") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        guard let executable else {
            Issue.record("Could not find the archivelab executable beside the package test products.")
            throw ReadFailure.unavailable
        }
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        // Foundation rewrites /private/tmp to the /tmp symlink. Use the physical Data volume
        // spelling so the child's ordinary no-symlink storage checks accept this scratch home.
        environment["CFFIXED_USER_HOME"] = "/System/Volumes/Data" + home.url.path
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
    }

    deinit { if process.isRunning { process.terminate() } }

    static func connect(_ home: ScratchMCPHome, explicitReadOnly: Bool = false, allowWrites: Bool = false) throws -> MCPClient {
        let flags = explicitReadOnly ? ["--read-only"] : allowWrites ? ["--allow-writes"] : []
        return try connect(home, arguments: ["mcp"] + flags)
    }

    static func connect(_ home: ScratchMCPHome, arguments: [String]) throws -> MCPClient {
        let client = try MCPClient(home: home, arguments: arguments)
        let reply = try client.request("initialize", [
            "protocolVersion": "2025-11-25", "clientInfo": ["name": "stdio-fixture", "version": "1"], "capabilities": [:],
        ]).result()
        #expect(reply["protocolVersion"] as? String == "2025-11-25")
        let capabilities = try #require(reply["capabilities"] as? [String: Any])
        #expect(Set(capabilities.keys) == ["tools", "resources", "prompts"])
        try client.send(Data("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n".utf8))
        return client
    }

    func request(_ method: String, _ params: [String: Any]) throws -> Reply {
        let id = try beginRequest(method, params)
        let reply = try receive()
        #expect(reply.object["id"] as? String == id)
        return reply
    }

    func beginRequest(_ method: String, _ params: [String: Any]) throws -> String {
        sequence += 1
        let id = "request-\(sequence)"
        try send(JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": id, "method": method, "params": params,
        ]) + Data([10]))
        return id
    }

    func call(_ name: String, _ arguments: [String: Any]) throws -> Reply {
        try request("tools/call", ["name": name, "arguments": arguments])
    }

    func send(_ bytes: Data) throws {
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    func cancel(_ id: String) throws {
        try send(JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": id, "reason": "fixture"],
        ]) + Data([10]))
    }

    /// The server may still answer a cancelled request whose reply was already under way. Nothing else may come first.
    func receive(skipping cancelled: String, request: String? = nil) throws -> Reply {
        var reply = try receive()
        if reply.object["id"] as? String == cancelled { reply = try receive() }
        if let request { #expect(reply.object["id"] as? String == request) }
        return reply
    }

    func waitForOutput() throws {
        var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, 5_000)
        try #require(ready == 1 && (descriptor.revents & Int16(POLLIN)) != 0)
    }

    func receive() throws -> Reply {
        let bytes = try readLine()
        let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(object["jsonrpc"] as? String == "2.0")
        let result = object["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        let image = content?.first?["type"] as? String == "image"
        #expect(bytes.count + 1 <= (image ? Wire.imageWireLimit : Wire.textLimit))
        return Reply(object: object)
    }

    func readLine(allowEOF: Bool = false) throws -> Data {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            if let end = buffered.firstIndex(of: 10) {
                let line = Data(buffered[..<end])
                buffered = Data(buffered[(end + 1)...])
                return line
            }
            guard ContinuousClock.now < deadline, buffered.count < Wire.imageWireLimit else {
                throw ReadFailure.unavailable
            }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 100)
            if ready < 0 && errno != EINTR { throw ReadFailure.unavailable }
            guard ready > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: 8192)
            let read = Darwin.read(fd, &bytes, bytes.count)
            if read <= 0 {
                if read == 0 && allowEOF {
                    defer { buffered.removeAll() }
                    return buffered
                }
                throw ReadFailure.unavailable
            }
            buffered.append(contentsOf: bytes.prefix(read))
        }
    }

    func closeInput() throws {
        guard !inputClosed else { return }
        try input.fileHandleForWriting.close()
        inputClosed = true
    }

    private func waitToExit(code: Int32) throws {
        try closeInput()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while process.isRunning && ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0.01) }
        try #require(!process.isRunning)
        #expect(process.terminationStatus == code)
    }

    func commandOutput(code: Int32 = 0) throws -> [String: Any] {
        try waitToExit(code: code)
        let data = try code == 0 ? readLine() : (errors.fileHandleForReading.readToEnd() ?? Data())
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func finish(code: Int32 = 0, diagnostic: Bool = false) throws {
        try waitToExit(code: code)
        #expect(try readLine(allowEOF: true).isEmpty)
        let logs = try errors.fileHandleForReading.readToEnd() ?? Data()
        if diagnostic {
            let message = try #require(JSONSerialization.jsonObject(with: logs) as? [String: String])
            #expect(["read_only", "invalid_request"].contains(message["code"] ?? ""))
        } else {
            #expect(logs.isEmpty)
        }
    }

    private final class TestBundleAnchor: NSObject {}
}

private struct Reply {
    let object: [String: Any]

    func result() throws -> [String: Any] {
        try #require(object["result"] as? [String: Any], "\(String(describing: object["error"]))")
    }

    func errorMessage() throws -> String {
        try #require((object["error"] as? [String: Any])?["message"] as? String)
    }

    func blocks() throws -> [[String: Any]] {
        try #require(try result()["content"] as? [[String: Any]])
    }

    func toolJSON() throws -> [String: Any] {
        let text = try #require(try blocks().only?["text"] as? String)
        return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func toolError() throws -> String {
        #expect(try result()["isError"] as? Bool == true)
        return try #require(try toolJSON()["code"] as? String)
    }

    func resourceJSON() throws -> [String: Any] {
        let contents = try #require(try result()["contents"] as? [[String: Any]])
        let text = try #require(contents.only?["text"] as? String)
        return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }
}
