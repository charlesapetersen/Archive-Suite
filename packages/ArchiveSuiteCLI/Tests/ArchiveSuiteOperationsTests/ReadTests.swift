import ArchiveCore
import ArchiveNotesCore
import CryptoKit
import Darwin
import Foundation
import ImageIO
import Testing
@testable import ArchiveSuiteOperations

struct ReadTests {
    @Test func archiveReadsIndexAndRetireHiddenResults() throws {
        let fixture = try Fixture()
        let hidden = fixture.archive.appendingPathComponent("Private")
        try fixture.makeDirectory(hidden)
        let guid = try fixture.marker(fixture.archive)
        let first = try fixture.writePDF("A.pdf", text: "parliament publicneedle")
        _ = try fixture.writePDF("B.pdf", text: "parliament otherneedle")
        _ = try fixture.writePDF("C.pdf", text: nil)
        _ = try fixture.writePDF("Private/private.pdf", text: "secretredflag")
        try FileManager.default.createSymbolicLink(at: fixture.archive.appendingPathComponent("alias.pdf"),
                                                   withDestinationURL: hidden.appendingPathComponent("private.pdf"))
        let linkedPDF = try fixture.writePDF("hardlink-source.pdf", text: "secretredflag")
        #expect(Darwin.link(linkedPDF.path, fixture.archive.appendingPathComponent("duplicate.pdf").path) == 0)
        let scope = try #require(fixture.configure([fixture.archiveGrant(excluded: ["private"])]).first)
        let before = try sourceState(fixture.archive)
        let firstResult = try fixture.json(.archiveSearch(scope: scope, query: "parliament", tag: nil,
                                                         date: nil, container: nil, page: .init(limit: 1)))
        let rows = try #require(firstResult["rows"] as? [[String: Any]])
        let cursor = try #require(firstResult["nextCursor"] as? String)
        let ref = try #require(rows.first?["ref"] as? String)
        let second = try fixture.rows(.archiveSearch(scope: scope, query: "parliament", tag: nil,
                                                    date: nil, container: nil, page: .init(limit: 1, cursor: cursor)))
        #expect(second.count == 1)
        #expect(second.first?["ref"] as? String != ref)
        let info = try fixture.json(.archiveGet(scope: scope, ref: ref, pageIndex: 0, cursor: nil))
        #expect(info["ocrText"] as? String != "")
        #expect(info["pageNumber"] as? Int == 1)
        let linkString = try #require(info["link"] as? String)
        let link = try #require(URL(string: linkString))
        if case let .readerReveal(rootGUID, _, page, _) = DurableLink(url: link) {
            #expect(rootGUID == guid)
            #expect(page == 1)
        } else { Issue.record("Expected a typed Reader link") }
        #expect(throws: ReadFailure.notFound) {
            try fixture.result(.archiveGet(scope: scope, ref: ref, pageIndex: Int.max, cursor: nil))
        }
        var opened: URL?
        try fixture.service.handoff(.archive, scope: scope, ref: ref, pageIndex: 0) { opened = $0 }
        #expect(opened == link)
        let png = try fixture.result(.renderPage(scope: scope, ref: ref, pageIndex: 0, maxPixels: 128), format: .png)
        #expect(png.count <= 192 * 1024)
        let image = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let pixels = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(max(pixels.width, pixels.height) == 128)
        #expect(pixels.width < pixels.height)
        let stats = try fixture.json(.archiveStats(scope: scope, breakdown: .tags, page: .init()))
        #expect(stats["total"] as? Int == 3)
        #expect((stats["ocrHealth"] as? [String: Int])?["missing_ocr"] == 1)
        #expect(try !fixture.cacheContains("secretredflag"))
        #expect(try fixture.cacheContains("publicneedle"))
        #expect(try sourceState(fixture.archive) == before)
        let database = fixture.cache.appendingPathComponent(scope.uuidString + ".sqlite3")
        let warm = try Data(contentsOf: database)
        _ = try fixture.rows(.archiveSearch(scope: scope, query: "parliament", tag: nil,
                                            date: nil, container: nil, page: .init()))
        #expect(try Data(contentsOf: database) == warm)
        try Data("not SQLite".utf8).write(to: database)
        #expect(try fixture.rows(.archiveSearch(scope: scope, query: "parliament", tag: nil,
                                               date: nil, container: nil, page: .init())).count == 2)
        try FileManager.default.moveItem(at: first, to: hidden.appendingPathComponent("A.pdf"))
        #expect(throws: ReadFailure.staleCursor) {
            try fixture.result(.archiveSearch(scope: scope, query: "parliament", tag: nil, date: nil,
                                              container: nil, page: .init(limit: 1, cursor: cursor)))
        }
        #expect(try !fixture.cacheContains("publicneedle"))
        #expect(throws: ReadFailure.notFound) {
            try fixture.result(.archiveGet(scope: scope, ref: "invented-reference", pageIndex: nil, cursor: nil))
        }
    }

    @Test func adoptedFactsChangeAndHiddenOwnerStaysUnavailable() throws {
        let fixture = try Fixture()
        let hidden = fixture.archive.appendingPathComponent("Private")
        try fixture.makeDirectory(hidden)
        let owner = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let member = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let document = UUID()
        let first = try fixture.writePDF("Private/owner.pdf", text: nil, identity: owner)
        let second = try fixture.writePDF("member.pdf", text: "memberbody", identity: member)
        try fixture.writeCompanion(for: first, identity: owner, title: "privatesplitfact", document: document)
        try fixture.writeCompanion(for: second, identity: member, title: "", owner: owner.fileID, document: document)
        let scope = try #require(fixture.configure([fixture.archiveGrant(mode: "adopted")]).first)
        let request: ReadRequest = .archiveSearch(scope: scope, query: "privatesplitfact", tag: "Letters",
                                                  date: nil, container: nil, page: .init())
        #expect(try fixture.rows(request).count == 2)
        try fixture.writeCompanion(for: first, identity: owner, title: "updatedcataloguefact", document: document)
        #expect(try fixture.rows(request).isEmpty)
        let updated: ReadRequest = .archiveSearch(scope: scope, query: "updatedcataloguefact", tag: nil,
                                                  date: nil, container: nil, page: .init())
        #expect(try fixture.rows(updated).count == 2)
        _ = try fixture.configure([fixture.archiveGrant(mode: "adopted", excluded: ["Private"])])
        #expect(try fixture.rows(updated).isEmpty)
        let memberQuery: ReadRequest = .archiveSearch(scope: scope, query: "memberbody", tag: nil,
                                                      date: nil, container: nil, page: .init())
        let ref = try #require(try fixture.rows(memberQuery).first?["ref"] as? String)
        let entry = try fixture.json(.archiveGet(scope: scope, ref: ref, pageIndex: nil, cursor: nil))
        let facts = try #require(entry["facts"] as? [String: Any])
        #expect(facts["documentStatus"] as? String == "incomplete_inventory")
        #expect(try !fixture.cacheContains("updatedcataloguefact"))
    }

    @Test func notesExcludeDescendantsAndPrivatePassagesFromSearchAndCache() throws {
        let fixture = try Fixture()
        let shared = UUID()
        let hidden = UUID()
        let child = UUID()
        let folders = [
            VFolder(id: shared, name: "Public Notes", sortOrder: 0, kind: .normal),
            VFolder(id: hidden, name: "Hidden Folder", sortOrder: 1, kind: .normal),
            VFolder(id: child, name: "Hidden Child", parentId: hidden, sortOrder: 0, kind: .normal),
            VFolder(id: UUID(), name: "Saved search", sortOrder: 0, kind: .smart),
        ]
        let note = try fixture.writeNote("A source note", body: "uniquenotephrase")
        let anchor = SourceAnchor.notePassage(sourceNoteId: note, sourceBlockIndex: 0,
                                              sourceTitle: "A source note", sourceDateDisplay: "")
        let body = BlockParser.serialize(leadingText: "Public introduction", blocks: [
            Block(kind: .notePassage, source: anchor, markdown: "uniquenotephrase", unknownHeaderFields: []),
        ])
        _ = try fixture.writeNote("uniquenotephrase", body: body, kind: "extract")
        try fixture.graph(folders: folders, membership: [(note, shared)])
        let scope = try #require(fixture.configure([fixture.notesGrant(excluded: [hidden])]).first)
        let query: ReadRequest = .notesSearch(scope: scope, query: "uniquenotephrase", kind: nil,
                                             folder: nil, page: .init(limit: 1))
        let original = try fixture.json(query)
        let cursor = try #require(original["nextCursor"] as? String)
        #expect(try fixture.cacheContains("uniquenotephrase"))
        let before = try sourceState(fixture.notes)
        let foldersResult = try fixture.rows(.notesFolders(scope: scope, page: .init()))
        #expect(foldersResult.compactMap { $0["label"] as? String } == ["Public Notes"])
        #expect(try sourceState(fixture.notes) == before)
        try fixture.graph(folders: folders, membership: [(note, shared), (note, child)])
        _ = try fixture.rows(.notesFolders(scope: scope, page: .init()))
        #expect(try !fixture.cacheContains("uniquenotephrase"))
        #expect(try fixture.rows(query).isEmpty)
        #expect(throws: ReadFailure.staleCursor) {
            try fixture.result(.notesSearch(scope: scope, query: "uniquenotephrase", kind: nil,
                                            folder: nil, page: .init(limit: 1, cursor: cursor)))
        }
        let extracts = try fixture.rows(.notesSearch(scope: scope, query: "intro*", kind: .extract,
                                                      folder: nil, page: .init()))
        let ref = try #require(extracts.first?["ref"] as? String)
        let result = try fixture.json(.notesGet(scope: scope, ref: ref, cursor: nil))
        #expect(result["title"] as? String == "Extract")
        #expect((result["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "Public introduction")
        #expect((result["provenance"] as? [[String: String]])?.isEmpty == true)
        var handoff: URL?
        try fixture.service.handoff(.notes, scope: scope, ref: ref) { handoff = $0 }
        #expect(handoff?.scheme == DurableLink.notesScheme)
    }

    @Test func archivePrivacyChangeFencesNotesExcerptsAcrossScopes() throws {
        let fixture = try Fixture()
        let hidden = fixture.archive.appendingPathComponent("Private")
        try fixture.makeDirectory(hidden)
        let guid = try fixture.marker(fixture.archive)
        let pdf = try fixture.writePDF("Source.pdf", text: "publicpdf")
        let link = DurableLink.readerReveal(rootGUID: guid, relativePath: "Source.pdf", page: 1).url
        let body = BlockParser.serialize(leadingText: nil, blocks: [
            Block(kind: .readerPage, source: SourceAnchor(link: link.absoluteString, page: 1),
                  markdown: "dependentexcerpt", unknownHeaderFields: []),
        ])
        _ = try fixture.writeNote("Source annotation", body: body)
        let grants = try fixture.configure([fixture.archiveGrant(excluded: ["Private"]), fixture.notesGrant()])
        let archive = grants[0]
        let notes = grants[1]
        let request: ReadRequest = .notesSearch(scope: notes, query: "dependentexcerpt", kind: nil,
                                               folder: nil, page: .init())
        #expect(try fixture.rows(request).count == 1)
        #expect(try fixture.cacheContains("dependentexcerpt"))
        try FileManager.default.moveItem(at: pdf, to: hidden.appendingPathComponent("Source.pdf"))
        _ = try fixture.rows(.archiveSearch(scope: archive, query: "", tag: nil,
                                            date: nil, container: nil, page: .init()))
        #expect(try !fixture.cacheContains("dependentexcerpt"))
        #expect(try fixture.rows(request).isEmpty)
    }

    @Test func exclusionsOverrideOverlappingGrantsAndRejectNestedNotesGrants() throws {
        let fixture = try Fixture()
        let excluded = fixture.archive.appendingPathComponent("Hidden")
        try fixture.makeDirectory(excluded)
        let nested = fixture.notes.appendingPathComponent("items").appendingPathComponent("Nested.archivenotes")
        try fixture.makeDirectory(nested)
        let archive = fixture.archiveGrant(excluded: ["Hidden"])
        let child: [String: Any] = ["kind": "archive", "mode": "legacy", "path": excluded.path]
        let grants = try fixture.configure([archive, child])
        #expect(throws: ReadFailure.notFound) {
            try fixture.result(.archiveSearch(scope: grants[1], query: "", tag: nil,
                                              date: nil, container: nil, page: .init()))
        }
        let nestedGrant: [String: Any] = ["kind": "notes", "path": nested.path]
        #expect(throws: ReadFailure.invalidRequest) {
            try fixture.configure([fixture.notesGrant(), nestedGrant])
        }
    }

    @Test func archiveReadsInheritedContainerAndLegacyDate() throws {
        let fixture = try Fixture()
        let box = fixture.archive.appendingPathComponent("Box 12")
        try fixture.makeDirectory(box)
        _ = try fixture.writePDF("Box 12/Letters.pdf", text: "committee")
        let map = ContainerLevelMap(levels: [.box])
        let dir = fixture.archive.appendingPathComponent(ContainerFile.folderName)
        try fixture.makeDirectory(dir)
        try Wire.encode(map).write(to: dir.appendingPathComponent(ContainerLevelMap.fileName))
        let scope = try #require(fixture.configure([fixture.archiveGrant()]).first)
        let matches = try fixture.rows(.archiveSearch(scope: scope, query: "committee", tag: "unread",
                                                       date: "1914", container: "Box 12", page: .init()))
        #expect(matches.count == 1)
        let container = try fixture.json(.archiveStats(scope: scope, breakdown: .containers, page: .init()))
        #expect(container["withContainers"] as? Int == 1)
    }

    @Test func aRevocationWaitsForAnInFlightResultAndFencesItsCache() async throws {
        let fixture = try Fixture()
        _ = try fixture.writePDF("A.pdf", text: "visibleuntilrevoked")
        let scope = try #require(fixture.configure([fixture.archiveGrant()]).first)
        let service = fixture.service
        let delivering = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let writerStarted = DispatchSemaphore(value: 0)
        let writerFinished = DispatchSemaphore(value: 0)
        let request: ReadRequest = .archiveSearch(scope: scope, query: "visibleuntilrevoked", tag: nil,
                                                  date: nil, container: nil, page: .init())
        let reader = Task.detached {
            try service.publish(request) { _ in
                delivering.signal()
                guard release.wait(timeout: .now() + 4) == .success else { throw ReadFailure.unavailable }
            }
        }
        let deliveryStarted = await waitForSignal(delivering, seconds: 2)
        #expect(deliveryStarted)
        let writer = Task.detached {
            writerStarted.signal()
            defer { writerFinished.signal() }
            try service.replaceConfiguration(Data("[]".utf8))
        }
        let replacementStarted = await waitForSignal(writerStarted, seconds: 2)
        let replacedTooEarly = await waitForSignal(writerFinished, seconds: 0.05)
        #expect(replacementStarted)
        #expect(!replacedTooEarly)
        release.signal()
        try await reader.value
        try await writer.value
        #expect(try !fixture.cacheContains("visibleuntilrevoked"))
        #expect(throws: ReadFailure.notFound) { try fixture.result(request) }
    }

    /// S-143: a grant added after a replacement snapshots its scopes still belongs to the predecessor policy,
    /// so the replacement must wait for that scope's in-flight result before revoking it.
    @Test func aReplacementFencesAScopeAddedAfterItsSnapshot() async throws {
        let fixture = try Fixture()
        _ = try fixture.writePDF("A.pdf", text: "firstscopeonly")
        let second = fixture.dir.appendingPathComponent("SecondArchive")
        try fixture.makeDirectory(second)
        try FileManager.default.moveItem(at: try fixture.writePDF("B.pdf", text: "addedafterthesnapshot"),
                                         to: second.appendingPathComponent("B.pdf"))
        let secondGrant: [String: Any] = ["kind": "archive", "mode": "legacy", "path": second.path]
        _ = try fixture.configure([fixture.archiveGrant()])
        let service = fixture.service
        let replacement = try JSONSerialization.data(withJSONObject: [fixture.archiveGrant()])
        let snapshotted = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let writerFinished = DispatchSemaphore(value: 0)
        let writer = Task.detached {
            defer { writerFinished.signal() }
            try ReadService.$afterScopeSnapshot.withValue({
                snapshotted.signal()
                _ = resume.wait(timeout: .now() + 4)
            }) {
                try service.replaceConfiguration(replacement)
            }
        }
        let paused = await waitForSignal(snapshotted, seconds: 2)
        try #require(paused)
        let scopeB = try #require(fixture.configure([fixture.archiveGrant(), secondGrant]).last)
        let request: ReadRequest = .archiveSearch(scope: scopeB, query: "addedafterthesnapshot", tag: nil,
                                                  date: nil, container: nil, page: .init())
        let delivering = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let reader = Task.detached {
            try service.publish(request) { _ in
                delivering.signal()
                guard release.wait(timeout: .now() + 4) == .success else { throw ReadFailure.unavailable }
            }
        }
        let deliveryStarted = await waitForSignal(delivering, seconds: 2)
        #expect(deliveryStarted)
        resume.signal()
        let replacedTooEarly = await waitForSignal(writerFinished, seconds: 0.3)
        #expect(!replacedTooEarly)
        release.signal()
        try await reader.value
        try await writer.value
        #expect(try !fixture.cacheContains("addedafterthesnapshot"))
        #expect(throws: ReadFailure.notFound) { try fixture.result(request) }
    }

    @Test func utf8AndSerializedBudgetResumeExactly() throws {
        let key = SymmetricKey(size: .bits256)
        let encoder = PageEncoder(format: .json, key: key, binding: "original-request")
        let body = String(repeating: "é🙂\n\\\"", count: 3_000)
        var cursor: String?
        var received = ""
        repeat {
            let data = try encoder.chunk(body, field: "body", cursor: cursor, metadata: ["title": "Note"])
            #expect(data.count <= 8192)
            let row = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            received += try #require(row["body"] as? String)
            cursor = row["nextCursor"] as? String
            if let cursor {
                let wrongEncoder = PageEncoder(format: .json, key: key, binding: "different-request")
                #expect(throws: ReadFailure.staleCursor) {
                    try wrongEncoder.chunk(body, field: "body", cursor: cursor, metadata: [:])
                }
            }
        } while cursor != nil
        #expect(received == body)
        #expect(throws: ReadFailure.tooLarge) {
            try encoder.list([["title": body]], page: .init())
        }
    }

    private func waitForSignal(_ semaphore: DispatchSemaphore, seconds: Double) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: semaphore.wait(timeout: .now() + seconds) == .success)
            }
        }
    }
}
