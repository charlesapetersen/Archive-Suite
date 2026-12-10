import XCTest
import ArchiveCore
@testable import ArchiveReader

/// W47.ct-zotero: Selection ▸ Export to Zotero… sends the container as the Container column shows it, and is never
/// saved inside the archive folder. Every tree is a scratch directory.
@MainActor
final class ZoteroExportReaderTests: XCTestCase {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ZoteroExportReader-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testTheExportCarriesTheContainerColumnsValues() throws {
        let box = root.appendingPathComponent("Hoover Institution Archives").appendingPathComponent("Box 17")
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        try ContainerFileStore.writeLevelMap(ContainerLevelMap(levels: [.repository, .box]), root: root, expecting: nil)
        let pdf = box.appendingPathComponent("0003.pdf")
        try Data("scratch fixture".utf8).write(to: pdf)
        try Data(#"{"author_name": "A. Writer", "recipient_name": "B. Reader"}"#.utf8)
            .write(to: box.appendingPathComponent("0003.json"))

        let catalog = ContainerCatalog.build(treeRoot: root, rootPath: root.path, filePaths: [pdf.path])
        let container = NavigationModel.zoteroContainer(catalog.rows[UTF8Key(pdf.path)])
        XCTAssertEqual(container[.repository], "Hoover Institution Archives")
        XCTAssertEqual(container[.container], "Box 17")
        XCTAssertEqual(NavigationModel.zoteroContainer(nil), [:])

        let source = ZoteroSource(fileName: pdf.lastPathComponent,
                                  tags: DocumentTags.parse(raw: ["1959"], labelNumber: nil), container: container)
        let gathered = try XCTUnwrap(NavigationModel.gatherZotero([source], urls: [pdf], tree: nil).first)
        let item = ZoteroExport.item(gathered)
        XCTAssertEqual(item["archive"] as? String, "Hoover Institution Archives")
        XCTAssertEqual(item["archive_location"] as? String, "Box 17")
        XCTAssertNil(item["author"])
        XCTAssertEqual(item["note"] as? String, "File: 0003.pdf")
    }

    /// W40.reader-item-field-edit: the user's corrected title and "none" byline reach the export.
    func testTheExportCarriesTheUsersItemFieldValues() throws {
        let box = root.appendingPathComponent("Box 17", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let pdfs = ["0001.pdf", "0002.pdf"].map { box.appendingPathComponent($0) }
        for pdf in pdfs { try Data("scratch fixture".utf8).write(to: pdf) }
        var fields = UserItemFields()
        fields.set(.title, to: "The Right Title", for: "0001.pdf")
        fields.set(.documentKind, to: "report", for: "0001.pdf")
        fields.set(.sender, to: "User Author", for: "0001.pdf")
        try ContainerFileStore.writeItemFields(fields, directory: box.resolvingSymlinksInPath(), expecting: nil)
        let sources = NavigationModel.gatherZotero(pdfs.map { ZoteroSource(fileName: $0.lastPathComponent) },
                                                   urls: pdfs, tree: nil)
        XCTAssertEqual(sources[0].userItemFields, [.title: "The Right Title", .documentKind: "report", .sender: "User Author"])
        XCTAssertEqual(sources[1].userItemFields, [:])
        let item = ZoteroExport.item(sources[0])
        XCTAssertEqual(item["title"] as? String, "The Right Title")
        XCTAssertEqual((item["author"] as? [[String: String]])?.first?["literal"], "User Author")
    }

    /// W49.storage-notes-zotero: a folder in catalogue mode exports each PDF's record, as Notes reads a source link;
    /// the sidecar and the folder's corrections beside it are not read, and a file outside the root keeps its place.
    func testCatalogueModeExportsTheRecordAloneInFileOrder() throws {
        let box = root.appendingPathComponent("Box 17", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let fileID = UUID(), content = UUID(), document = UUID()
        let pdf = box.appendingPathComponent("0001.pdf")
        try Data("scratch fixture".utf8).write(to: pdf)
        func field(_ value: String) -> String {
            #"{"state":"value","value":\#(value),"fieldRevision":"\#(UUID())","origin":"user"}"#
        }
        try Data("""
        {"schema":1,"fileID":"\(fileID)","contentRevision":"\(content)","revision":"\(UUID())","parents":[],
         "pages":[{"id":"\(UUID())","physicalIndex":0,"documentID":"\(document)","role":"searchable"}],
         "documents":[{"id":"\(document)","ownerFileID":"\(fileID)","fields":{"title":\(field(#""From the record""#)),
           "senders":\(field(#"["Record Sender"]"#))}}],"fileFields":{}}
        """.utf8).write(to: box.appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: "0001.pdf")))
        try Data(#"{"author_name": "Stale Sender"}"#.utf8).write(to: box.appendingPathComponent("0001.json"))
        var fields = UserItemFields()
        fields.set(.title, to: "An Earlier Correction", for: "0001.pdf")
        try ContainerFileStore.writeItemFields(fields, directory: box.resolvingSymlinksInPath(), expecting: nil)
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("zotero-elsewhere-\(UUID()).pdf")
        try Data("scratch fixture".utf8).write(to: elsewhere)
        defer { try? FileManager.default.removeItem(at: elsewhere) }

        let identify: CatalogueReader.IdentifyPDF = { _, _ in .init(fileID: fileID, contentRevision: content, pageCount: 1) }
        let rootPath = CorpusWalker.discoveredPathPrefix(for: root) ?? root.path
        let inRoot = URL(fileURLWithPath: rootPath).appendingPathComponent("Box 17/0001.pdf")
        let sources = NavigationModel.gatherCatalogueZotero(
            [elsewhere, inRoot].map { ZoteroSource(fileName: $0.lastPathComponent) }, urls: [elsewhere, inRoot],
            tree: nil, root: root, identifyPDF: identify)
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(sources[0].fileName, elsewhere.lastPathComponent)
        XCTAssertNotNil(sources[0].catalogueUnavailable, "a file outside the granted root has no record here")
        let item = ZoteroExport.item(sources[1])
        XCTAssertNil(sources[1].catalogueUnavailable)
        XCTAssertEqual(item["title"] as? String, "From the record")
        XCTAssertEqual((item["author"] as? [[String: String]])?.map { $0["literal"] }, ["Record Sender"])
        XCTAssertFalse((item["note"] as? String ?? "").contains("Stale"))
    }

    func testTheExportIsNeverSavedInsideTheArchive() throws {
        let inner = root.appendingPathComponent("Box 17", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("zotero-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        let link = outside.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inner)

        let refuse = "Save the Zotero export outside the archive folder."
        XCTAssertEqual(NavigationModel.zoteroDestinationRefusal(root.appendingPathComponent("x.json"), protecting: [root]), refuse)
        XCTAssertEqual(NavigationModel.zoteroDestinationRefusal(inner.appendingPathComponent("0003.json"), protecting: [root]),
                       refuse)
        XCTAssertEqual(NavigationModel.zoteroDestinationRefusal(link.appendingPathComponent("x.json"), protecting: [root]),
                       refuse, "a link into the archive is the archive")
        XCTAssertEqual(NavigationModel.zoteroDestinationRefusal(
            URL(fileURLWithPath: root.path.uppercased()).appendingPathComponent("x.json"), protecting: [root]), refuse)
        XCTAssertNil(NavigationModel.zoteroDestinationRefusal(outside.appendingPathComponent("x.json"), protecting: [root]))
        XCTAssertEqual(NavigationModel.zoteroDestinationRefusal(outside.appendingPathComponent("x.json"),
                                                                protecting: [root, outside]), refuse,
                       "a selected file's own folder is protected too")
        XCTAssertNil(NavigationModel.zoteroDestinationRefusal(outside.appendingPathComponent("x.json"), protecting: []))
    }

    /// S-146: the destination's folder is swapped for a link into the archive after the save panel's check, while the
    /// export is gathered. The write must not follow it, and the archive's own file must stay as it was.
    func testAnExportRefusesAFolderSwappedForTheArchiveAfterTheCheck() throws {
        let fm = FileManager.default
        let (archive, kept, outside, chosen) = try exportScratch()
        defer { try? fm.removeItem(at: outside) }
        let destination = chosen.appendingPathComponent("export.json")
        let moved = outside.appendingPathComponent("Moved", isDirectory: true)

        XCTAssertThrowsError(try NavigationModel.writeZoteroExport({
            XCTAssertEqual(rename(chosen.path, moved.path), 0)
            XCTAssertEqual(symlink(archive.path, chosen.path), 0)
            return [ZoteroSource(fileName: "0003.pdf")]
        }, to: destination, protecting: [root])) { XCTAssertEqual($0 as? ZoteroExportFile.Failure, .changed) }
        XCTAssertEqual(try Data(contentsOf: kept), Data("archive file".utf8), "the archive file is untouched")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: archive.path), ["export.json"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: moved.path), [], "the export's own new file is removed")
    }

    /// S-146: the chosen folder itself is moved into the archive while the export is gathered.
    func testAnExportRefusesItsFolderMovedIntoTheArchive() throws {
        let fm = FileManager.default
        let (archive, kept, outside, chosen) = try exportScratch()
        defer { try? fm.removeItem(at: outside) }
        let destination = chosen.appendingPathComponent("export.json")
        try Data("earlier export".utf8).write(to: destination)
        let inside = archive.appendingPathComponent("Exports", isDirectory: true)

        XCTAssertThrowsError(try NavigationModel.writeZoteroExport({
            XCTAssertEqual(rename(chosen.path, inside.path), 0)
            return [ZoteroSource(fileName: "0003.pdf")]
        }, to: destination, protecting: [root])) { XCTAssertEqual($0 as? ZoteroExportFile.Failure, .insideArchive) }
        XCTAssertEqual(try Data(contentsOf: kept), Data("archive file".utf8))
        XCTAssertEqual(try Data(contentsOf: inside.appendingPathComponent("export.json")), Data("earlier export".utf8),
                       "a file that was there keeps its contents")
    }

    /// S-146 controls: an unchanged outside destination is written, replacing an earlier export; one inside the archive
    /// (by a link) or a file with a second name inside it is refused when it is opened.
    func testAnUnchangedOutsideDestinationIsWrittenAndTheArchiveRefusedAtOpen() throws {
        let fm = FileManager.default
        let (archive, kept, outside, chosen) = try exportScratch()
        defer { try? fm.removeItem(at: outside) }
        let destination = chosen.appendingPathComponent("export.json")
        try Data("earlier export, longer than the new one will be ".utf8 + Data(count: 4096)).write(to: destination)
        XCTAssertEqual(try NavigationModel.writeZoteroExport({ [ZoteroSource(fileName: "0003.pdf")] },
                                                             to: destination, protecting: [root]), 1)
        let expected = ZoteroExport.export([ZoteroSource(fileName: "0003.pdf")])
        XCTAssertEqual(try Data(contentsOf: destination), expected)

        let fresh = chosen.appendingPathComponent("new.json")
        XCTAssertEqual(try NavigationModel.writeZoteroExport({ [ZoteroSource(fileName: "0003.pdf")] },
                                                             to: fresh, protecting: [root]), 1)
        XCTAssertEqual(try Data(contentsOf: fresh), expected)

        let link = outside.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: archive)
        XCTAssertThrowsError(try ZoteroExportFile(link.appendingPathComponent("export.json"), protecting: [root])) {
            XCTAssertEqual($0 as? ZoteroExportFile.Failure, .insideArchive)
        }
        XCTAssertThrowsError(try ZoteroExportFile(link.appendingPathComponent("other.json"), protecting: [root])) {
            XCTAssertEqual($0 as? ZoteroExportFile.Failure, .insideArchive)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: archive.path), ["export.json"], "nothing is left in the archive")
        let second = chosen.appendingPathComponent("second.json")
        try fm.linkItem(at: kept, to: second)
        XCTAssertThrowsError(try ZoteroExportFile(second, protecting: [root])) {
            XCTAssertEqual($0 as? ZoteroExportFile.Failure, .link)
        }
        let symbolic = chosen.appendingPathComponent("symbolic.json")
        try fm.createSymbolicLink(at: symbolic, withDestinationURL: kept)
        XCTAssertThrowsError(try ZoteroExportFile(symbolic, protecting: [root])) {
            XCTAssertEqual($0 as? ZoteroExportFile.Failure, .link)
        }
        XCTAssertEqual(try Data(contentsOf: kept), Data("archive file".utf8))
    }

    /// S-146: the write goes through the file opened at the check. A folder swapped for a link into the archive
    /// after the last check, just before the bytes are written, still cannot redirect them.
    func testTheWriteGoesToTheFileCheckedEvenWhenTheFolderIsSwappedJustBefore() throws {
        let fm = FileManager.default
        let (archive, kept, outside, chosen) = try exportScratch()
        defer { try? fm.removeItem(at: outside) }
        let moved = outside.appendingPathComponent("Moved", isDirectory: true)
        let file = try ZoteroExportFile(chosen.appendingPathComponent("export.json"), protecting: [root])
        try file.publish(Data("the export".utf8)) {
            XCTAssertEqual(rename(chosen.path, moved.path), 0)
            XCTAssertEqual(symlink(archive.path, chosen.path), 0)
        }
        XCTAssertEqual(try Data(contentsOf: kept), Data("archive file".utf8), "the archive file is untouched")
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("export.json")), Data("the export".utf8))
    }

    private func exportScratch() throws -> (archive: URL, kept: URL, outside: URL, chosen: URL) {
        let fm = FileManager.default
        let archive = root.appendingPathComponent("Box 17", isDirectory: true)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let kept = archive.appendingPathComponent("export.json")
        try Data("archive file".utf8).write(to: kept)
        let outside = fm.temporaryDirectory.appendingPathComponent("zotero-out-\(UUID().uuidString)", isDirectory: true)
        let chosen = outside.appendingPathComponent("Exports", isDirectory: true)
        try fm.createDirectory(at: chosen, withIntermediateDirectories: true)
        return (archive, kept, outside, chosen)
    }

    func testFileName() {
        XCTAssertEqual(NavigationModel.zoteroExportName([URL(fileURLWithPath: "/a/0003 Letter.pdf")]),
                       "0003 Letter (Zotero).json")
        XCTAssertEqual(NavigationModel.zoteroExportName([URL(fileURLWithPath: "/a/1.pdf"), URL(fileURLWithPath: "/a/2.pdf")]),
                       "Zotero export.json")
    }

    func testReaderLinksAndMarkersReachLocalAPICheckBeforeAnyCreate() async throws {
        let marker = try RootMarker.ensure(at: root, kind: .reader, name: "Scratch")
        let folder = root.appendingPathComponent("Box #1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pdf = folder.appendingPathComponent("Letter & Notes.pdf")
        try Data("scratch fixture".utf8).write(to: pdf)
        try (pdf as NSURL).setResourceValue(["1959", "Unread"], forKey: .tagNamesKey)
        let nav = fixtureNavigationModel(pinnedTo: root)
        let canonical = URL(fileURLWithPath: try XCTUnwrap(nav.rootStore.discoveredPathPrefix))
            .appendingPathComponent("Box #1/Letter & Notes.pdf")
        let file = ArchiveFile(url: canonical, name: pdf.lastPathComponent, fileType: "pdf",
                               tags: DocumentTags.parse(raw: ["1968", "Unread"], labelNumber: nil), contentModified: nil)
        let gather = try XCTUnwrap(nav.zoteroGathererWithLinks([file]))
        let sources = gather()
        let actual = try XCTUnwrap(sources.first?.link.flatMap(URL.init(string:)).flatMap(DurableLink.init(url:)))
        XCTAssertEqual(actual, .readerReveal(rootGUID: marker.guid, relativePath: "Box #1/Letter & Notes.pdf", page: nil))
        let note = try XCTUnwrap(ZoteroExport.item(sources[0])["note"] as? String)
        XCTAssertTrue(note.hasPrefix("ArchiveSuite-ID: path-"))
        XCTAssertTrue(note.contains("ArchiveSuite-Rev: "))
        XCTAssertEqual(ZoteroExport.connectorItems(sources)[0]["date"] as? String, "1959",
                       "The export reads Finder again even if the row shows 1968")

        let existing = try JSONSerialization.data(withJSONObject: [
            ["key": "READER01", "data": ZoteroExport.connectorItems(sources)[0]],
        ])
        ReaderZoteroProtocol.setExisting(existing)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReaderZoteroProtocol.self]
        let connector = ZoteroConnector(port: 23120, session: URLSession(configuration: configuration))
        let result = await connector.save(sources)
        XCTAssertEqual(result.summary, "1 already in Zotero, 0 added.")
    }
}

private final class ReaderZoteroProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var existing = Data()

    static func setExisting(_ data: Data) { lock.withLock { existing = data } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let data: Data
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/users/0/items"): data = Self.lock.withLock { Self.existing }
        case ("GET", "/api/users/0/groups"): data = Data("[]".utf8)
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
