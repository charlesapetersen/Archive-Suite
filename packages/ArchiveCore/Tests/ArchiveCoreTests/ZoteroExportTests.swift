import XCTest
@testable import ArchiveCore

/// The export to Zotero (W47.ct-zotero; `SPEC/containers.md` §Zotero): every gathered field reaches the CSL-JSON
/// item, in a variable the Zotero type keeps or in `note` (Extra), nothing is invented, and Zotero's own importer
/// reads the fields back (`Tools/zotero-import`, run where Zotero 10 and node are installed).
final class ZoteroExportTests: XCTestCase {
    private func tags(_ raw: [String]) -> DocumentTags { DocumentTags.parse(raw: raw, labelNumber: nil) }

    private func note(_ item: [String: Any]) -> [String] {
        (item["note"] as? String ?? "").components(separatedBy: "\n")
    }

    private let glotzer: [ContainerField: String] = [
        .repository: "Hoover Institution Archives", .place: "Stanford, CA", .collectionTitle: "Albert Glotzer Papers",
        .collectionNumber: "Mss 1036", .accession: "91006", .container: "Box 17", .folder: "8",
        .folderTitle: "Reports 1959-1960",
    ]

    // MARK: The item

    func testLetterCarriesContainerPeopleDateAndExtra() {
        var side = ZoteroPeople()
        side.authors = ["Max Shachtman"]
        side.recipients = ["Albert Glotzer"]
        side.authorPlaces = ["New York"]
        let item = ZoteroExport.item(ZoteroSource(
            fileName: "0004.pdf", tags: tags(["1959", "3 March", "Day 12", "Date Uncertain", "Trotskyism", "OCR Poor",
                                              "Unread", "Q2"]),
            itemFields: PDFItemFields(documentKind: "letter", recipientPlace: "Chicago"),
            people: side, container: glotzer))
        XCTAssertEqual(item["type"] as? String, "personal_communication")
        XCTAssertEqual(item["archive"] as? String, "Hoover Institution Archives")
        XCTAssertEqual(item["call-number"] as? String, "Mss 1036")
        XCTAssertEqual(item["archive_location"] as? String, "Box 17, Folder 8, Reports 1959-1960")
        XCTAssertEqual((item["author"] as? [[String: String]])?.first?["literal"], "Max Shachtman")
        XCTAssertEqual((item["recipient"] as? [[String: String]])?.first?["literal"], "Albert Glotzer")
        let issued = item["issued"] as? [String: Any]
        XCTAssertEqual(issued?["date-parts"] as? [[Int]], [[1959, 3, 12]])
        XCTAssertEqual(issued?["circa"] as? Bool, true)
        XCTAssertNil(item["title"], "no title is invented")
        XCTAssertNil(item["publisher-place"], "a Letter has no Place")
        XCTAssertEqual(item["keyword"] as? String, "Trotskyism")
        XCTAssertEqual(note(item), [
            "archive_collection: Albert Glotzer Papers", "archive-place: Stanford, CA", "accession: 91006",
            "Author place: New York", "Recipient place: Chicago", "Date uncertain", "Subjects: Trotskyism",
            "File: 0004.pdf",
        ])
    }

    func testMemoIsALetterWithItsRecipient() {
        var side = ZoteroPeople()
        side.authors = ["J. Cannon"]
        side.recipients = ["Political Committee"]
        side.authorPlaces = ["New York"]
        let item = ZoteroExport.item(ZoteroSource(fileName: "m.pdf",
                                                  itemFields: PDFItemFields(documentKind: "memo"), people: side))
        XCTAssertEqual(item["type"] as? String, "personal_communication")
        XCTAssertEqual(item["genre"] as? String, "Memo")
        XCTAssertEqual((item["recipient"] as? [[String: String]])?.compactMap { $0["literal"] }, ["Political Committee"])
        XCTAssertNil(item["publisher-place"], "Letter has no Place")
        XCTAssertEqual(note(item), ["Author place: New York", "File: m.pdf"])
    }

    func testReportAndSpeechTakeTheirOwnTypesAndPlaces() {
        var side = ZoteroPeople()
        side.authors = ["J. Hansen"]
        side.recipients = ["Convention"]
        side.authorPlaces = ["Detroit"]
        let report = ZoteroExport.item(ZoteroSource(fileName: "r.pdf", itemFields: PDFItemFields(documentKind: "report"),
                                                    people: side, container: glotzer))
        XCTAssertEqual(report["type"] as? String, "report")
        XCTAssertNil(report["genre"], "the type says Report")
        XCTAssertEqual(report["publisher-place"] as? String, "Detroit")
        XCTAssertEqual(report["archive"] as? String, "Hoover Institution Archives")
        XCTAssertEqual(note(report), ["archive_collection: Albert Glotzer Papers", "archive-place: Stanford, CA",
                                      "accession: 91006", "Recipient: Convention", "File: r.pdf"])

        let speech = ZoteroExport.item(ZoteroSource(fileName: "s.pdf", itemFields: PDFItemFields(documentKind: "speech"),
                                                    people: side, container: glotzer))
        XCTAssertEqual(speech["type"] as? String, "speech")
        XCTAssertEqual(speech["genre"] as? String, "Speech")
        XCTAssertEqual(speech["publisher-place"] as? String, "Detroit")
        XCTAssertEqual(speech["archive"] as? String, "Hoover Institution Archives", "kept for other CSL tools")
        XCTAssertEqual(note(speech), ["archive: Hoover Institution Archives",
                                      "archive_location: Box 17, Folder 8, Reports 1959-1960", "call-number: Mss 1036",
                                      "archive_collection: Albert Glotzer Papers", "archive-place: Stanford, CA",
                                      "accession: 91006", "Recipient: Convention", "File: s.pdf"],
                       "Presentation has no archive fields")
    }

    func testClippingTakesByLinePublicationAndKeepsThePrintedDateApart() {
        var side = ZoteroPeople()
        side.authors = ["Someone Else"]
        let header = PDFItemFields(documentKind: "clipping", title: "Strike Spreads", byline: "A. Reporter; B. Writer",
                                   publication: "The Militant", publicationDate: "June 3, 1946")
        let item = ZoteroExport.item(ZoteroSource(fileName: "c.pdf", tags: tags(["1946"]), itemFields: header,
                                                  people: side))
        XCTAssertEqual(item["type"] as? String, "article-newspaper")
        XCTAssertEqual(item["title"] as? String, "Strike Spreads")
        XCTAssertEqual(item["container-title"] as? String, "The Militant")
        XCTAssertEqual((item["author"] as? [[String: String]])?.compactMap { $0["literal"] }, ["A. Reporter", "B. Writer"])
        XCTAssertEqual((item["issued"] as? [String: Any])?["date-parts"] as? [[Int]], [[1946]],
                       "issued is the tags' date, never the printed issue date (FLD-6)")
        XCTAssertEqual(note(item), ["Document kind: clipping", "Sender: Someone Else", "Publication date: June 3, 1946",
                                    "File: c.pdf"], "a sender the byline does not name is kept")
    }

    func testUnclassifiedMaterialCarriesOnlyWhatItsTagsAndFoldersGive() {
        let item = ZoteroExport.item(ZoteroSource(fileName: "Fromm, Box 2, Folder 4 - 0004.pdf",
                                                  tags: tags(["1970s", "Read"]),
                                                  container: [.container: "Box 2", .folder: "4"]))
        XCTAssertEqual(item["type"] as? String, "document")
        XCTAssertNil(item["genre"])
        XCTAssertEqual(item["archive_location"] as? String, "Box 2, Folder 4")
        let issued = item["issued"] as? [String: Any]
        XCTAssertEqual(issued?["literal"] as? String, "1970s")
        XCTAssertEqual(issued?["circa"] as? Bool, true, "a decade alone is an approximate date")
        for key in ["author", "recipient", "title", "archive", "call-number", "keyword", "container-title", "URL"] {
            XCTAssertNil(item[key], key)
        }
        XCTAssertEqual(note(item), ["File: Fromm, Box 2, Folder 4 - 0004.pdf"])
    }

    func testDatePartsIssuedCannotCarryAreKept() {
        XCTAssertEqual(note(ZoteroExport.item(ZoteroSource(fileName: "a", tags: tags(["3 March", "Day 12"])))),
                       ["Month: March", "Day: 12", "File: a"])
        let decade = ZoteroExport.item(ZoteroSource(fileName: "b", tags: tags(["1970s", "3 March"])))
        XCTAssertEqual((decade["issued"] as? [String: Any])?["literal"] as? String, "1970s")
        XCTAssertEqual(note(decade), ["Month: March", "File: b"])
        let noMonth = ZoteroExport.item(ZoteroSource(fileName: "c", tags: tags(["1959", "Day 12"])))
        XCTAssertEqual((noMonth["issued"] as? [String: Any])?["date-parts"] as? [[Int]], [[1959]])
        XCTAssertEqual(note(noMonth), ["Day: 12", "File: c"])
    }

    func testSendersAreKeptWhenTheItemHasAByline() {
        var letter = ZoteroPeople()
        letter.authors = ["A. Reader", "J. Smith"]
        let item = ZoteroExport.item(ZoteroSource(fileName: "d", itemFields: PDFItemFields(
            documentKind: "newspaper article", byline: "J. Smith"), people: letter))
        XCTAssertEqual((item["author"] as? [[String: String]])?.compactMap { $0["literal"] }, ["J. Smith"])
        XCTAssertEqual(note(item), ["Sender: A. Reader", "File: d"])
    }

    func testSentWithAndUndatedFiles() {
        let item = ZoteroExport.item(ZoteroSource(fileName: "e.pdf",
                                                  tags: tags(["Sent With 1958-03-12", "Sent With Date Uncertain"])))
        XCTAssertNil(item["issued"])
        XCTAssertEqual(note(item), ["Sent with: 1958-03-12 (uncertain)", "File: e.pdf"])
    }

    func testExportNumbersRepeatedNames() throws {
        let data = ZoteroExport.export([ZoteroSource(fileName: "a.pdf"), ZoteroSource(fileName: "a.pdf")])
        let items = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(items.compactMap { $0["id"] as? String }, ["a.pdf", "a.pdf (2)"])
    }

    // MARK: International migration fixture pack (W52.intl-note-migration-fixtures)

    private func cslFixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "zotero-csl-\(name)", withExtension: "json",
                                               subdirectory: "Fixtures/migration"))
        return try Data(contentsOf: url)
    }

    private func exportMigrationFixture() throws -> Data {
        struct Source: Decodable {
            let fileName: String
            let title: String
            let kind: String
            let tags: [String]
            let authors: [String]
            let recipients: [String]
            let container: [String: String]
            let link: String
        }
        let records = try JSONDecoder().decode([Source].self, from: cslFixture("source"))
        let sources = try records.map { record in
            let url = try XCTUnwrap(URL(string: record.link))
            let link = try XCTUnwrap(DurableLink(url: url), record.link)
            XCTAssertEqual(link.url.absoluteString, record.link)
            var people = ZoteroPeople()
            people.authors = record.authors
            people.recipients = record.recipients
            let fields = try Dictionary(uniqueKeysWithValues: record.container.map { name, value in
                (try XCTUnwrap(ContainerField(rawValue: name), name), value)
            })
            return ZoteroSource(fileName: record.fileName, tags: tags(record.tags),
                itemFields: PDFItemFields(documentKind: record.kind, title: record.title),
                people: people, container: fields, link: record.link)
        }
        return ZoteroExport.export(sources)
    }

    func testInternationalCSLExportMatchesFixture() throws {
        let actual = try XCTUnwrap(JSONSerialization.jsonObject(with: exportMigrationFixture()) as? NSArray)
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: cslFixture("expected")) as? NSArray)
        XCTAssertEqual(actual, expected)
    }

    func testInternationalCSLFixtureRoundTripsThroughZotero() throws {
        let items = try zoteroImport(exportMigrationFixture())
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: cslFixture("imported")) as? [[String: Any]])
        XCTAssertEqual(items.count, expected.count)
        for (item, record) in zip(items, expected) {
            let actual = item.filter { record.keys.contains($0.key) } as NSDictionary
            XCTAssertEqual(actual, record as NSDictionary, record["title"] as? String ?? "")
        }
    }

    // MARK: Reading from disk

    func testGatherReadsTheContainerThroughTheLevelMap() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ZoteroGather-\(UUID().uuidString)")
        let main = root.appendingPathComponent(ContainerLookup.mainDirectoryName)
        let folder = main.appendingPathComponent("Hoover").appendingPathComponent("Box 17")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try ContainerFileStore.writeLevelMap(ContainerLevelMap(levels: [.repository, .box]), root: main, expecting: nil)
        let file = ContainerFile(runs: [ContainerRun(start: "0002.pdf", level: .folder, fields: ContainerFieldSet(
            [.folder: ContainerValue("Folder 8", source: .user)]))])
        try ContainerFileStore.write(file, directory: folder, expecting: nil)
        let pdf = folder.appendingPathComponent("0003.pdf")
        try Data(#"{"author_name": "A. Writer"}"#.utf8).write(to: folder.appendingPathComponent("0003.json"))

        XCTAssertEqual(ContainerLookup.treeRoot(forGrantedRoot: root).lastPathComponent, ContainerLookup.mainDirectoryName)
        let source = ZoteroSource.gather(pdf: pdf, lookup: ContainerLookup(treeRoot: main))
        XCTAssertEqual(source.container[.repository], "Hoover")
        XCTAssertEqual(source.container[.container], "Box 17")
        XCTAssertEqual(source.container[.folder], "Folder 8")
        XCTAssertTrue(source.people.authors.isEmpty, "the retired segment export supplies no facts")
        XCTAssertNil(source.tags, "no file, no tags")
        XCTAssertEqual(ZoteroExport.item(source)["archive_location"] as? String, "Box 17, Folder 8")
        XCTAssertEqual(ContainerLookup(treeRoot: main).shown(for: root.appendingPathComponent("x.pdf")), [:])
    }

    // MARK: Zotero's own importer

    /// The Zotero items the installed Zotero's importer makes of the CSL-JSON `export`. Skips where Zotero 10 or node
    /// is not installed.
    private func zoteroImport(_ export: Data) throws -> [[String: Any]] {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/zotero-import/zotero-import.sh")
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("zotero-\(UUID().uuidString).json")
        try export.write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/bash")
        run.arguments = [script.path, input.path]
        let out = Pipe()
        run.standardOutput = out
        run.standardError = Pipe()
        try run.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        run.waitUntilExit()
        if run.terminationStatus == 3 { throw XCTSkip("Zotero 10 or node is not installed") }
        XCTAssertEqual(run.terminationStatus, 0)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    /// Imports an export with the installed Zotero's importer and reads each field back from the Zotero item. Skips
    /// where Zotero 10 or node is not installed.
    func testZoteroImportsEveryGatheredField() throws {
        var letter = ZoteroPeople()
        letter.authors = ["Max Shachtman"]
        letter.recipients = ["Albert Glotzer"]
        letter.authorPlaces = ["New York"]
        var memo = ZoteroPeople()
        memo.recipients = ["Political Committee"]
        memo.authorPlaces = ["New York"]
        var speech = ZoteroPeople()
        speech.authors = ["J. Hansen"]
        speech.authorPlaces = ["Detroit"]
        let sources = [
            ZoteroSource(fileName: "0004.pdf", tags: tags(["1959", "3 March", "Day 12", "Trotskyism"]),
                         itemFields: PDFItemFields(documentKind: "letter", recipientPlace: "Chicago"),
                         people: letter, container: glotzer, link: "archivereader://reveal?x=1"),
            ZoteroSource(fileName: "m.pdf", tags: tags(["1960s"]), itemFields: PDFItemFields(documentKind: "memo"),
                         people: memo),
            ZoteroSource(fileName: "c.pdf", tags: tags(["1946"]), itemFields: PDFItemFields(
                documentKind: "newspaper article", title: "Strike Spreads", byline: "A. Reporter",
                publication: "The Militant", publicationDate: "June 3, 1946"), container: glotzer),
            ZoteroSource(fileName: "p.pdf", itemFields: PDFItemFields(documentKind: "photograph"), container: glotzer),
            ZoteroSource(fileName: "r.pdf", tags: tags(["1959"]), itemFields: PDFItemFields(documentKind: "report"),
                         people: speech, container: glotzer),
            ZoteroSource(fileName: "s.pdf", tags: tags(["1959"]), itemFields: PDFItemFields(documentKind: "speech"),
                         people: speech, container: glotzer),
        ]
        let items = try zoteroImport(ZoteroExport.export(sources))
        XCTAssertEqual(items.count, 6)
        func creators(_ i: [String: Any]) -> [String] {
            (i["creators"] as? [[String: Any]] ?? []).map { "\($0["creatorType"] ?? ""): \($0["lastName"] ?? "")" }
        }
        func extra(_ i: [String: Any]) -> [String] { (i["extra"] as? String ?? "").components(separatedBy: "\n") }

        let l = items[0]
        XCTAssertEqual(l["itemType"] as? String, "letter")
        XCTAssertEqual(creators(l), ["author: Max Shachtman", "recipient: Albert Glotzer"])
        XCTAssertEqual(l["archive"] as? String, "Hoover Institution Archives")
        XCTAssertEqual(l["archiveLocation"] as? String, "Box 17, Folder 8, Reports 1959-1960")
        XCTAssertEqual(l["callNumber"] as? String, "Mss 1036")
        XCTAssertEqual(l["date"] as? String, "March 12, 1959")
        XCTAssertEqual(l["url"] as? String, "archivereader://reveal?x=1")
        XCTAssertEqual(extra(l), ["archive_collection: Albert Glotzer Papers", "archive-place: Stanford, CA",
                                  "accession: 91006", "Author place: New York", "Recipient place: Chicago",
                                  "Subjects: Trotskyism", "File: 0004.pdf"])

        let m = items[1]
        XCTAssertEqual(m["itemType"] as? String, "letter")
        // A translator's item holds a base field by its base name; saving it fills the type's own field (Letter
        // Type, Medium).
        XCTAssertEqual(m["type"] as? String, "Memo")
        XCTAssertNil(m["place"])
        XCTAssertEqual(m["date"] as? String, "1960s")
        XCTAssertEqual(creators(m), ["recipient: Political Committee"])
        XCTAssertEqual(extra(m), ["Author place: New York", "File: m.pdf"])

        let c = items[2]
        XCTAssertEqual(c["itemType"] as? String, "newspaperArticle")
        XCTAssertEqual(c["title"] as? String, "Strike Spreads")
        XCTAssertEqual(c["publicationTitle"] as? String, "The Militant")
        XCTAssertEqual(creators(c), ["author: A. Reporter"])
        XCTAssertEqual(c["date"] as? String, "1946")
        XCTAssertEqual(c["archiveLocation"] as? String, "Box 17, Folder 8, Reports 1959-1960")
        XCTAssertTrue(extra(c).contains("Publication date: June 3, 1946"))

        let p = items[3]
        XCTAssertEqual(p["itemType"] as? String, "artwork")
        XCTAssertEqual(p["medium"] as? String, "Photograph")
        XCTAssertEqual(p["archive"] as? String, "Hoover Institution Archives")

        let r = items[4]
        XCTAssertEqual(r["itemType"] as? String, "report")
        XCTAssertNil(r["type"])
        XCTAssertEqual(r["place"] as? String, "Detroit")
        XCTAssertEqual(creators(r), ["author: J. Hansen"])
        XCTAssertEqual(r["archiveLocation"] as? String, "Box 17, Folder 8, Reports 1959-1960")
        XCTAssertEqual(r["callNumber"] as? String, "Mss 1036")

        let s = items[5]
        XCTAssertEqual(s["itemType"] as? String, "presentation")
        XCTAssertEqual(s["type"] as? String, "Speech")
        XCTAssertEqual(s["place"] as? String, "Detroit")
        XCTAssertEqual(creators(s), ["presenter: J. Hansen"])
        for key in ["archive", "archiveLocation", "callNumber"] { XCTAssertNil(s[key], key) }
        XCTAssertEqual(Array(extra(s).prefix(3)), ["archive: Hoover Institution Archives",
                                                   "archive_location: Box 17, Folder 8, Reports 1959-1960",
                                                   "call-number: Mss 1036"])
    }

    // MARK: Add to Zotero (W47.ct-zotero-tags)

    /// One document of every kind, with every variable the export writes.
    private func everyKind(subjects: [String] = ["Trotskyism", "Labor"]) -> [ZoteroSource] {
        var side = ZoteroPeople()
        side.authors = ["Max Shachtman"]
        side.recipients = ["Albert Glotzer"]
        side.authorPlaces = ["New York"]
        let kinds = ["letter", "telegram", "memo", "report", "speech", "press release", "newspaper article", "clipping",
                     "magazine article", "newsletter", "journal article", "photograph", "other", nil]
        let dates = [["1959", "3 March", "Day 12"], ["1959", "3 March"], ["1959"], ["1970s"], ["1959", "Date Uncertain"]]
        return kinds.enumerated().map { n, kind in
            let fields = PDFItemFields(documentKind: kind, title: "Title \(n)", byline: n % 2 == 0 ? nil : "A. Reporter",
                                       publication: "The Militant", publicationDate: "June 3, 1946",
                                       recipientPlace: "Chicago")
            return ZoteroSource(fileName: "\(n).pdf", tags: tags(dates[n % dates.count] + subjects + ["OCR Poor"]),
                                itemFields: fields, people: side, container: glotzer,
                                link: "archivereader://reveal?n=\(n)")
        }
    }

    /// The connector item is what Zotero's own importer makes of the CSL-JSON item, field for field, plus the tags.
    func testConnectorItemsAreWhatZoteroImportsPlusTags() throws {
        let sources = everyKind()
        let imported = try zoteroImport(ZoteroExport.export(sources))
        let sent = ZoteroExport.connectorItems(sources)
        XCTAssertEqual(imported.count, sent.count)
        func normal(_ item: [String: Any]) -> NSDictionary {
            var item = item
            for key in ["id", "itemID", "tags", "attachments", "seeAlso"] { item[key] = nil }
            item["creators"] = (item["creators"] as? [[String: Any]] ?? []).map { c -> [String: Any] in
                var c = c
                c["creatorTypeID"] = nil
                return c
            }
            return item as NSDictionary
        }
        for (z, s) in zip(imported, sent) {
            XCTAssertEqual(normal(s), normal(z), "\(s["id"] ?? "")")
            XCTAssertEqual(s["id"] as? String, z["itemID"] as? String)
            XCTAssertEqual((s["tags"] as? [[String: String]])?.compactMap { $0["tag"] }, ["Trotskyism", "Labor"])
        }
    }

    func testConnectorItemTagsDatesAndRepeatedNames() {
        let items = ZoteroExport.connectorItems([
            ZoteroSource(fileName: "a.pdf", tags: tags(["1959", "3 March", "OCR Failed", "Unread"])),
            ZoteroSource(fileName: "a.pdf"),
        ])
        XCTAssertEqual(items.compactMap { $0["id"] as? String }, ["a.pdf", "a.pdf (2)"])
        XCTAssertEqual(items[0]["date"] as? String, "March 1959")
        XCTAssertEqual((items[0]["tags"] as? [[String: String]])?.count, 0, "workflow tags are not subjects")
        XCTAssertNil(items[1]["date"])
        XCTAssertEqual(items[1]["itemType"] as? String, "document")
        XCTAssertEqual(ZoteroExport.zoteroDate(["date-parts": [[1946, 6, 3]], "circa": true]), "June 3, 1946")
    }

    private func linkedSource(_ name: String, root: UUID, title: String = "Current title") -> ZoteroSource {
        let link = DurableLink.readerReveal(rootGUID: root, relativePath: "Box 1/" + name, page: nil)
        return ZoteroSource(fileName: name, tags: tags(["Labor"]), itemFields: .init(title: title),
                            container: [.container: "Box 1", .folder: "2"], link: link.url.absoluteString)
    }

    func testConnectorPostsBatchesToSaveItemsOnLoopback() async throws {
        let session = ZoteroStub.session()
        ZoteroStub.reset(postStatuses: [201, 500])
        let root = UUID()
        let sources = (0..<52).map { linkedSource("\($0).pdf", root: root) }
        let result = await ZoteroConnector(port: 23999, session: session).save(sources)
        XCTAssertEqual(result.added, 50)
        XCTAssertEqual(result.failure, .refused(status: 500))
        let requests = ZoteroStub.requests
        XCTAssertEqual(requests.map { $0.url?.path }, ["/api/users/0/items", "/api/users/0/groups",
                                                       "/connector/saveItems", "/connector/saveItems"])
        for r in requests.suffix(2) {
            XCTAssertEqual(r.url?.absoluteString, "http://127.0.0.1:23999/connector/saveItems")
            XCTAssertEqual(r.httpMethod, "POST")
            XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(r.value(forHTTPHeaderField: "X-Zotero-Connector-API-Version"), "3")
        }
        let bodies = try requests.suffix(2).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: ZoteroStub.body($0)) as? [String: Any])
        }
        XCTAssertEqual(bodies.map { ($0["items"] as? [Any])?.count }, [50, 2])
        XCTAssertNotEqual(bodies[0]["sessionID"] as? String, bodies[1]["sessionID"] as? String)
        let first = try XCTUnwrap((bodies[0]["items"] as? [[String: Any]])?.first)
        XCTAssertEqual((first["tags"] as? [[String: String]])?.first?["tag"], "Labor")
    }

    func testConnectorFindsPagedAndGroupMatchesAndOnlyCreatesTheNewSource() async throws {
        let root = UUID()
        let unchanged = linkedSource("unchanged.pdf", root: root)
        var drifted = linkedSource("drifted.pdf", root: root, title: "Previous title")
        let fresh = linkedSource("new.pdf", root: root)
        let old = ZoteroExport.connectorItems([unchanged, drifted])
        var zoteroEdited = old[0]
        zoteroEdited["title"] = "A title edited in Zotero"
        drifted.itemFields.title = "Revised title"
        drifted.tags = tags(["1959"])
        drifted.container = [.container: "Box 8", .folder: "5"]
        drifted.people.authors = ["New Sender"]
        var duplicatePage = unchanged
        duplicatePage.link = DurableLink.readerReveal(rootGUID: root, relativePath: "Box 1/unchanged.pdf",
                                                       page: 3, jpegRelativePath: "photo.jpg").url.absoluteString
        ZoteroStub.reset(responses: [
            "/api/users/0/items:0": try ZoteroStub.json([["key": "UNTAGGED", "data": ["extra": "Unrelated"]]],
                                                            headers: ["Total-Results": "2"]),
            "/api/users/0/items:1": try ZoteroStub.json([["key": "SAME1234", "data": zoteroEdited]],
                                                            headers: ["Total-Results": "2"]),
            "/api/users/0/groups:": try ZoteroStub.json([["id": 123]]),
            "/api/groups/123/items:0": try ZoteroStub.json([["key": "DIFF1234", "data": old[1]]]),
        ])
        let result = await ZoteroConnector(port: 23999, session: ZoteroStub.session())
            .save([unchanged, duplicatePage, drifted, fresh])
        XCTAssertEqual(result.summary, "2 already in Zotero, 1 added. 1 of the existing items has changes to review.")
        let difference = try XCTUnwrap(result.differences.first)
        XCTAssertEqual(difference.selectURL.absoluteString, "zotero://select/groups/123/items/DIFF1234")
        XCTAssertEqual(difference.changes.map(\.inZotero), ["Previous title", "", "Box 1, Folder 2", ""])
        XCTAssertEqual(difference.changes.map(\.inArchive), ["Revised title", "1959", "Box 8, Folder 5", "New Sender"])
        XCTAssertTrue(difference.updatedFields.contains("Title: Revised title"))
        let posts = ZoteroStub.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.count, 1)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: ZoteroStub.body(try XCTUnwrap(posts.first)))
                                    as? [String: Any])
        let items = try XCTUnwrap(body["items"] as? [[String: Any]])
        XCTAssertEqual(items.compactMap { $0["id"] as? String }, ["new.pdf"])
        let csl = ZoteroExport.item(fresh)
        XCTAssertEqual(items[0]["extra"] as? String, csl["note"] as? String)
        XCTAssertEqual(items[0]["url"] as? String, fresh.link)
    }

    func testFailedOrIncompletePreflightNeverCreatesItems() async throws {
        let source = linkedSource("a.pdf", root: UUID())
        let connector = ZoteroConnector(port: 23999, session: ZoteroStub.session())
        for (response, failure): (ZoteroStub.Response, ZoteroConnector.Failure) in [
            (.init(status: 403, data: Data(), headers: [:]), .cannotCheck(status: 403)),
            (try ZoteroStub.json(["invalid": true]), .invalidLibraryResponse),
            (try ZoteroStub.json([] as [String], headers: ["Total-Results": "1"]), .invalidLibraryResponse),
        ] {
            ZoteroStub.reset(responses: ["/api/users/0/items:0": response])
            let result = await connector.save([source])
            XCTAssertEqual(result.failure, failure)
            XCTAssertEqual(result.added, 0)
            XCTAssertEqual(ZoteroStub.requests.map(\.httpMethod), ["GET"])
        }
    }

    func testAdoptingASingleDocumentKeepsItsExistingZoteroMatch() async throws {
        let legacy = linkedSource("adopted.pdf", root: UUID())
        var adopted = legacy
        adopted.catalogueFileID = UUID()
        adopted.catalogueDocumentID = UUID()
        adopted.keepsLegacyExportAddress = true
        let connector = ZoteroConnector(port: 23999, session: ZoteroStub.session())
        for (exported, selected) in [(legacy, adopted), (adopted, legacy)] {
            let item = ZoteroExport.connectorItems([exported])[0]
            ZoteroStub.reset(responses: ["/api/users/0/items:0": try ZoteroStub.json([["key": "SAME1234", "data": item]])])
            let result = await connector.save([selected])
            XCTAssertEqual(result.summary, "1 already in Zotero, 0 added.")
            XCTAssertTrue(ZoteroStub.requests.allSatisfy { $0.httpMethod == "GET" })
        }
    }

    func testAuthorAndSenderChangesHaveDistinctFieldsAndRevisions() async throws {
        var published = linkedSource("letter.pdf", root: UUID())
        published.itemFields.byline = "First Author"
        published.people.authors = ["Second Author"]
        let old = ZoteroExport.connectorItems([published])[0]
        published.itemFields.byline = "First Author; Second Author"
        ZoteroStub.reset(responses: ["/api/users/0/items:0": try ZoteroStub.json([["key": "DIFF1234", "data": old]])])
        let result = await ZoteroConnector(port: 23999, session: ZoteroStub.session()).save([published])
        let changes = try XCTUnwrap(result.differences.first?.changes)
        XCTAssertEqual(changes.map(\.field), ["Author / Creator", "Sender (Extra)"])
        XCTAssertEqual(changes.map(\.inArchive), ["First Author; Second Author", ""])
        XCTAssertEqual(result.added, 0)
    }

    func testConnectorWithNothingListeningFailsPreflight() async {
        let connector = ZoteroConnector(port: 9)
        let running = await connector.isRunning()
        XCTAssertFalse(running)
        let result = await connector.save([linkedSource("a.pdf", root: UUID())])
        XCTAssertEqual(result.failure, .cannotCheck(status: nil))
    }

    /// Add to Zotero into a real Zotero: every kind is saved, and read back through Zotero's local API with its
    /// fields and its subjects as tags. Runs only where `ARCHIVE_ZOTERO_LIVE=1`: the VM's scratch Zotero
    /// (`Tools/zotero-import/vm-zotero-live.sh`), never a library anyone keeps.
    func testLiveZoteroKeepsFieldsAndTags() async throws {
        guard ProcessInfo.processInfo.environment["ARCHIVE_ZOTERO_LIVE"] == "1" else {
            throw XCTSkip("needs the VM's scratch Zotero (ARCHIVE_ZOTERO_LIVE=1)")
        }
        let marker = "W47 Live \(UUID().uuidString.prefix(8))"
        let root = UUID()
        let sources = everyKind(subjects: ["Trotskyism", "Labor", marker]).map { original in
            var source = original
            source.link = DurableLink.readerReveal(rootGUID: root, relativePath: source.fileName, page: nil).url.absoluteString
            return source
        }
        let connector = ZoteroConnector()
        let running = await connector.isRunning()
        XCTAssertTrue(running)
        let result = await connector.save(sources)
        XCTAssertEqual(result.added, sources.count, result.summary)

        var query = URLComponents(string: "http://127.0.0.1:\(ZoteroConnector.defaultPort)/api/users/0/items")!
        query.queryItems = [URLQueryItem(name: "tag", value: marker), URLQueryItem(name: "format", value: "json"),
                            URLQueryItem(name: "limit", value: "100")]
        var saved: [[String: Any]] = []
        for _ in 0..<30 {
            let (data, _) = try await URLSession.shared.data(from: query.url!)
            saved = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []).compactMap {
                $0["data"] as? [String: Any]
            }
            if saved.count >= sources.count { break }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        XCTAssertEqual(saved.count, sources.count)
        // The API names a base field by the type's own name (Letter, Report and Presentation Type, Artwork's Medium).
        let ownNames = ["type": ["letterType", "reportType", "presentationType"], "medium": ["artworkMedium"]]
        for sent in ZoteroExport.connectorItems(sources) {
            let title = sent["title"] as? String
            guard let got = saved.first(where: { $0["title"] as? String == title }) else {
                XCTFail("\(title ?? "?") was not saved")
                continue
            }
            XCTAssertEqual(got["itemType"] as? String, sent["itemType"] as? String, title ?? "")
            for (field, value) in sent {
                guard let value = value as? String, !["id", "itemType"].contains(field) else { continue }
                let stored = (ownNames[field] ?? [field]).lazy.compactMap { got[$0] as? String }.first { !$0.isEmpty }
                XCTAssertEqual(stored, value, "\(title ?? ""): \(field)")
            }
            let names = (got["creators"] as? [[String: Any]] ?? []).map { "\($0["creatorType"] ?? ""): \($0["name"] ?? "")" }
            let sentNames = (sent["creators"] as? [[String: Any]] ?? []).map {
                "\($0["creatorType"] ?? ""): \($0["lastName"] ?? "")"
            }
            XCTAssertEqual(names, sentNames, title ?? "")
            let tags = Set((got["tags"] as? [[String: Any]] ?? []).compactMap { $0["tag"] as? String })
            XCTAssertEqual(tags, ["Trotskyism", "Labor", marker], title ?? "")
        }
    }
}

/// Fake Zotero HTTP responses, keyed by API path and page offset.
final class ZoteroStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    struct Response: Sendable {
        let status: Int
        let data: Data
        let headers: [String: String]
    }

    nonisolated(unsafe) private static var responses: [String: Response] = [:]
    nonisolated(unsafe) private static var postStatuses: [Int] = []
    nonisolated(unsafe) private static var recorded: [URLRequest] = []

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ZoteroStub.self]
        return URLSession(configuration: config)
    }
    static func reset(responses: [String: Response] = [:], postStatuses: [Int] = []) {
        lock.withLock {
            self.responses = responses
            self.postStatuses = postStatuses
            recorded = []
        }
    }
    static func json(_ object: Any, headers: [String: String] = [:]) throws -> Response {
        .init(status: 200, data: try JSONSerialization.data(withJSONObject: object), headers: headers)
    }
    static var requests: [URLRequest] { lock.withLock { recorded } }
    static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let result: Response = Self.lock.withLock {
            Self.recorded.append(request)
            if request.httpMethod == "POST" {
                return .init(status: Self.postStatuses.isEmpty ? 201 : Self.postStatuses.removeFirst(),
                             data: Data(), headers: [:])
            }
            let url = request.url!
            let start = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "start" })?.value ?? ""
            return Self.responses[url.path + ":" + start] ?? .init(status: 200, data: Data("[]".utf8), headers: [:])
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: result.status, httpVersion: "HTTP/1.1",
                                       headerFields: result.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
