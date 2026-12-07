import ArchiveCore
import CoreGraphics
import XCTest
@testable import ArchiveReader

final class ResearchExportTests: XCTestCase {
    private let guid = UUID(uuidString: "950abad1-2dd6-458e-a8fd-001122334455")!
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    private func text(_ format: ResearchExportFormat, _ rows: [ResearchExportRow]) -> String {
        String(decoding: ResearchExport.render(rows, as: format), as: UTF8.self)
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testFindingAidGoldens() {
        let header = "Date,Sent With,Repository,Collection,Box,Folder,Title,Sender,Recipient,Subjects,Page Count,Read State,Quality,Filename,Archive Link"
        var source = ZoteroSource(fileName: "0001.pdf",
                                  tags: .parse(raw: ["1958", "03 March", "Day 12", "Date Uncertain", "Sent With 1958-04",
                                                     "Labour", "OCR Failed"], labelNumber: nil),
                                  container: [.repository: "Archives, Paris", .collectionTitle: "Papiers Évrard",
                                              .container: "Box 3", .folder: "7"],
                                  link: "archivereader://reveal?root=950abad1-2dd6-458e-a8fd-001122334455&rel=0001.pdf&jpeg=")
        source.itemFields.title = "Budget | \"révisé\""
        source.people.authors = ["A. Évrard", "B. Smith"]
        source.people.recipients = ["M. Li"]
        let row = ResearchExportRow(source: source, pageCount: 2, readState: .unread, quality: 1)
        let link = source.link!
        XCTAssertEqual(text(.csv, [row]), header + "\r\n"
            + "1958-03-12 (uncertain),1958-04,\"Archives, Paris\",Papiers Évrard,Box 3,7,\"Budget | \"\"révisé\"\"\",A. Évrard; B. Smith,M. Li,Labour; OCR Failed,2,Unread,Q1,0001.pdf,\(link)\r\n")
        XCTAssertEqual(text(.tsv, [row]), header.replacingOccurrences(of: ",", with: "\t") + "\r\n"
            + "1958-03-12 (uncertain)\t1958-04\tArchives, Paris\tPapiers Évrard\tBox 3\t7\t\"Budget | \"\"révisé\"\"\"\tA. Évrard; B. Smith\tM. Li\tLabour; OCR Failed\t2\tUnread\tQ1\t0001.pdf\t\(link)\r\n")
        XCTAssertEqual(text(.markdown, [row]), """
        | Date | Sent With | Repository | Collection | Box | Folder | Title | Sender | Recipient | Subjects | Page Count | Read State | Quality | Filename | Archive Link |
        | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
        | 1958-03-12 (uncertain) | 1958-04 | Archives, Paris | Papiers Évrard | Box 3 | 7 | Budget &#124; "révisé" | A. Évrard; B. Smith | M. Li | Labour; OCR Failed | 2 | Unread | Q1 | 0001.pdf | <\(link)> |

        """)
        XCTAssertEqual(ResearchExport.archivalLocation(source.container), "Archives, Paris / Papiers Évrard / Box 3 / Folder 7")
        XCTAssertEqual(ResearchExport.archivalLocation([.collectionNumber: "COL 12", .folderTitle: "Papers"]),
                       "COL 12 / Papers")
        XCTAssertEqual(ResearchExport.archivalLocation([:]), "")
    }

    func testMetadataCannotSplitRecordsOrTurnIntoSpreadsheetFormulas() {
        var source = ZoteroSource(fileName: "odd.pdf")
        source.itemFields.title = "  =1+1\r\nTY  - GEN\t|<b>_hi_</b>"
        let row = ResearchExportRow(source: source)
        XCTAssertTrue(text(.csv, [row]).contains("\"'  =1+1\r\nTY  - GEN\t|<b>_hi_</b>\""))
        XCTAssertTrue(text(.tsv, [row]).contains("\"'  =1+1\r\nTY  - GEN\t|<b>_hi_</b>\""))
        XCTAssertTrue(text(.markdown, [row]).contains("  =1+1<br>TY  - GEN&#9;&#124;&#60;b&#62;&#95;hi&#95;&#60;/b&#62;"))
        XCTAssertEqual(text(.ris, [row]).components(separatedBy: "\r\nTY  - ").count, 1)
    }

    func testReferenceGoldens() {
        var source = ZoteroSource(fileName: "memo.pdf", tags: .parse(raw: ["1958", "03 March", "Budget"], labelNumber: nil),
                                  itemFields: .init(documentKind: "memo", title: "Prior title"),
                                  container: [.repository: "Hoover", .collectionTitle: "Collection", .container: "17"])
        source.userItemFields = [.title: "Résumé {A&B}", .sender: "É. Roy", .recipient: "A. Wu"]
        let row = ResearchExportRow(source: source)
        let ris = """
        TY  - PCOMM
        TI  - Résumé {A&B}
        AU  - É. Roy
        PY  - 1958
        DA  - 1958/03
        CN  - Hoover / Collection / Box 17
        KW  - Budget
        N1  - Document kind: memo
        N1  - Repository: Hoover
        N1  - Collection: Collection
        N1  - Box: 17
        N1  - Recipient: A. Wu
        N1  - Document date: 1958-03
        N1  - Filename: memo.pdf
        ER  -\u{20}

        """
        XCTAssertEqual(text(.ris, [row]), ris.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(text(.bibTeX, [row]), #"""
        @unpublished{archive-6286c390487bae940738,
          title = {Résumé \{A\&B\}},
          author = {{É. Roy}},
          year = {1958},
          date = {1958-03},
          organization = {Hoover},
          keywords = {Budget},
          note = {Document kind: memo; Repository: Hoover; Collection: Collection; Box: 17; Recipient: A. Wu; Document date: 1958-03; Filename: memo.pdf}
        }

        """#)
        let sparse = ResearchExportRow(source: ZoteroSource(fileName: "memo.pdf", tags: .parse(raw: ["1950s"], labelNumber: nil)),
                                       occurrencePath: "/other/memo.pdf")
        let both = text(.bibTeX, [row, sparse, sparse])
        XCTAssertTrue(both.contains("Document date: 1950s"))
        XCTAssertEqual(both.components(separatedBy: "year =").count, 2)
        XCTAssertEqual(Set(both.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("@") }).count, 3)
    }

    func testPartialDatesRemainDistinctFromSentWithDates() {
        let source = ZoteroSource(fileName: "undated.pdf",
                                  tags: .parse(raw: ["1958", "Day 3", "Sent With 1960", "Sent With Date Uncertain"],
                                               labelNumber: nil))
        let row = ResearchExportRow(source: source)
        XCTAssertEqual(row.date, "1958")
        XCTAssertEqual(row.findingAidDate, "1958 (day 3, month unknown)")
        XCTAssertEqual(row.sentWith, "1960 (uncertain)")
    }

    func testHistoricalRangesRemainIntactInTheFindingAidAndReferenceNotes() {
        let source = ZoteroSource(fileName: "period.pdf",
                                  tags: .parse(raw: ["Date -43..14", "Sent With 15"], labelNumber: nil))
        let row = ResearchExportRow(source: source)
        XCTAssertTrue(text(.csv, [row]).contains("44 BCE – 14 CE,15 CE,"))
        let ris = text(.ris, [row])
        XCTAssertTrue(ris.contains("Document date: 44 BCE – 14 CE"))
        XCTAssertFalse(ris.contains("PY  - "), "a range should not invent a bibliographic year")
    }

    func testScratchFolderExportNeverOverwritesAndRechecksMovedDestination() throws {
        let archive = root.appendingPathComponent("archive", isDirectory: true)
        let outside = root.appendingPathComponent("out", isDirectory: true)
        let moved = archive.appendingPathComponent("moved", isDirectory: true)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        for folder in [archive, outside] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: archive)
        let protected = SegmentExportDestination.Protection(folders: [archive])
        let data = Data("A finding aid".utf8)
        func publish(to folder: URL, before: () throws -> Void = {}) throws -> URL {
            try SegmentExportDestination.publishMetadata(data, parent: folder, baseName: "Finding Aid",
                                                         extension: "csv", protection: protected, beforePublish: before)
        }
        XCTAssertThrowsError(try publish(to: archive))
        XCTAssertThrowsError(try publish(to: alias))
        let first = try publish(to: outside)
        XCTAssertEqual(first.lastPathComponent, "Finding Aid.csv")
        XCTAssertEqual(try publish(to: outside).lastPathComponent, "Finding Aid 2.csv")
        XCTAssertEqual(try Data(contentsOf: first), data)
        XCTAssertThrowsError(try publish(to: outside) {
            try FileManager.default.moveItem(at: outside, to: moved)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        })
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: moved.path)),
                       ["Finding Aid.csv", "Finding Aid 2.csv"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    func testGatherReadsCorrectionsPageCountAndDurableLinksFromScratch() throws {
        let directory = root.resolvingSymlinksInPath()
        let pdf = directory.appendingPathComponent("Décision & pièces.pdf")
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let writer = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            writer.beginPDFPage(nil)
            writer.endPDFPage()
        }
        writer.closePDF()
        let original = try Data(contentsOf: pdf)
        var corrections = UserItemFields()
        corrections.set(.title, to: "Corrected", for: pdf.lastPathComponent)
        corrections.set(.sender, to: "Sender", for: pdf.lastPathComponent)
        try ContainerFileStore.writeItemFields(corrections, directory: directory, expecting: nil)

        let jpg = directory.appendingPathComponent("Archival Photos JPEGS", isDirectory: true)
        let index = JPEGPartnerIndex(jpegRootPath: jpg.path, candidates: [], isClean: true, filesSeen: 0)
        let target = ArchiveLinkTarget(rootPath: directory.path, marker: .init(guid: guid, name: "Scratch",
                                                                              kind: .reader, createdAt: Date()),
                                       mainRootPath: directory.path)
        let image = directory.appendingPathComponent("photo.jpg")
        let tags = DocumentTags.parse(raw: ["Read", "Q2", "Subject"], labelNumber: nil)
        let files = [pdf, image].map {
            ArchiveFile(url: $0, name: $0.lastPathComponent, fileType: $0.pathExtension.uppercased(),
                        tags: tags, contentModified: nil)
        }
        let rows = try NavigationModel.gatherResearchRowsByFile(
            files, sources: files.map { ZoteroSource(fileName: $0.name, tags: $0.tags) },
            root: directory, tree: nil, catalogue: false, target: target, index: index, format: .csv
        ).flatMap { $0 }
        XCTAssertEqual(rows.map(\.pageCount), [3, nil])
        XCTAssertEqual(rows.first?.fields.title, "Corrected")
        XCTAssertEqual(rows.first?.people.authors, ["Sender"])
        XCTAssertEqual(rows.first?.quality, 2)
        XCTAssertEqual(rows.first?.readState, .read)
        let link = try XCTUnwrap(rows.first?.source.link.flatMap(URL.init(string:)))
        XCTAssertEqual(DurableLink(url: link), .readerReveal(rootGUID: guid, relativePath: pdf.lastPathComponent, page: nil))
        XCTAssertEqual(try Data(contentsOf: pdf), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(".archive-suite-root.json").path))
        XCTAssertNil(ArchiveLinkWriter.durableLink(for: root.deletingLastPathComponent().appendingPathComponent("outside.pdf"),
                                                   target: target, jpegPartnerIndex: index))
    }

    func testCatalogueExportUsesVerifiedLogicalDocumentsAndPageLinks() throws {
        let directory = root.resolvingSymlinksInPath()
        let pdf = directory.appendingPathComponent("combined.pdf")
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let packet = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        </rdf:RDF></x:xmpmeta>
        """.utf8)
        let bytes = NSMutableData()
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: bytes)), mediaBox: nil, nil))
        context.addDocumentMetadata(try XCTUnwrap(identity.adding(to: packet)) as CFData)
        for _ in 0..<3 {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 4, y: 5, width: 40, height: 50))
            context.endPDFPage()
        }
        context.closePDF()
        try (bytes as Data).write(to: pdf)
        let docIDs = [UUID(), UUID()]
        let documents = zip(docIDs, ["First", "Second"]).map { id, title -> [String: Any] in
            ["id": id.uuidString, "ownerFileID": identity.fileID.uuidString,
             "fields": ["title": ["state": "value", "origin": "user", "value": title, "fieldRevision": UUID().uuidString]]]
        }
        let pages = [0, 0, 1].enumerated().map { offset, document -> [String: Any] in
            ["id": UUID().uuidString, "physicalIndex": offset, "documentID": docIDs[document].uuidString,
             "role": "searchable", "viewRotation": 0]
        }
        try JSONSerialization.data(withJSONObject: [
            "schema": 1, "fileID": identity.fileID.uuidString, "contentRevision": identity.contentRevision.uuidString,
            "revision": UUID().uuidString, "parents": [], "fileFields": [:], "documents": documents, "pages": pages,
        ]).write(to: pdf.appendingPathExtension("archivesuite.json"))
        var earlier = ZoteroSource(fileName: pdf.lastPathComponent, tags: .parse(raw: ["1901"], labelNumber: nil))
        earlier.itemFields.title = "Stale"
        let file = ArchiveFile(url: pdf, name: pdf.lastPathComponent, fileType: "PDF",
                               tags: .parse(raw: ["Q3", "Unread"], labelNumber: nil), contentModified: nil, isCatalogue: true)
        let target = ArchiveLinkTarget(rootPath: directory.path, marker: .init(guid: guid, name: "Scratch",
                                                                              kind: .reader, createdAt: Date()),
                                       mainRootPath: directory.path)
        let index = JPEGPartnerIndex(jpegRootPath: directory.appendingPathComponent("no-jpgs").path,
                                     candidates: [], isClean: true, filesSeen: 0)
        let rowsByFile = try NavigationModel.gatherResearchRowsByFile(
            [file], sources: [earlier], root: directory, tree: nil, catalogue: true, target: target, index: index, format: .csv
        )
        let rows = try XCTUnwrap(rowsByFile.first)
        XCTAssertEqual(rows.map { $0.fields.title }, ["First", "Second"])
        XCTAssertEqual(rows.map(\.pageCount), [2, 1])
        XCTAssertEqual(rows.map(\.readState), [.unread, .unread])
        XCTAssertEqual(rows.map(\.quality), [3, 3])
        XCTAssertEqual(rows.map(\.date), [nil, nil])
        XCTAssertEqual(rows.compactMap(\.source.link).compactMap(URL.init(string:)).compactMap(DurableLink.init(url:)),
                       [1, 3].map { .readerReveal(rootGUID: guid, relativePath: file.name, page: $0) })
    }

    func testHandoffURLUsesOnlyAnOpaqueTicket() throws {
        let url = NotesHandoff.newNoteURL(token: guid)
        let id = guid.uuidString.lowercased()
        XCTAssertEqual(url.absoluteString, "archivenotes://new-note?token=" + id)
        XCTAssertEqual(NotesHandoff.pasteboardName(token: guid), "com.archivesuite.new-note." + id)
    }
}
