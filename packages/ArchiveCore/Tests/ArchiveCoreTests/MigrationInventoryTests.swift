import CoreGraphics
import Darwin
import Foundation
import XCTest
@testable import ArchiveCore

final class MigrationInventoryTests: XCTestCase {
    func testInventoryReadsNestedPDFsTablesImageFoldersAndMetadataWithoutSourceWrites() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent("source")
        let box = source.appendingPathComponent("Archive/Box 12")
        let photos = source.appendingPathComponent("Photographs/Album")
        let originals = scratch.appendingPathComponent("originals")
        for directory in [box, photos, originals] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let pdf = box.appendingPathComponent("1964-03-01_Memo.pdf")
        let bytes = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: bytes))
        var size = CGRect(x: 0, y: 0, width: 36, height: 72)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &size, [
            kCGPDFContextTitle: "Synthetic memo",
        ] as CFDictionary))
        context.beginPDFPage(nil)
        context.fill(size)
        context.endPDFPage()
        context.closePDF()
        try (bytes as Data).write(to: pdf)
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Topics\n6", "1964"], format: .binary, options: 0)
        let writeTag = tags.withUnsafeBytes {
            setxattr(pdf.path, finderTagsXattrName, $0.baseAddress, $0.count, 0, 0)
        }
        XCTAssertEqual(writeTag, 0)
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:creator><rdf:Seq><rdf:li>Synthetic author</rdf:li></rdf:Seq></dc:creator>
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        try Data(xmp.utf8).write(to: box.appendingPathComponent("1964-03-01_Memo.xmp"))
        let csv = "filename,title\r\n1964-03-01_Memo.pdf,\"Memo, first draft\r\nline 2\"\r\n"
        try Data(csv.utf8).write(to: source.appendingPathComponent("records.csv"))
        try Data("id\tsubject\n5\tMaps\n".utf8).write(to: source.appendingPathComponent("records.tsv"))
        try Data(#"{"@graph":[{"id":"5","title":"Map"}]}"#.utf8).write(to: source.appendingPathComponent("records.json"))
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg=="))
        for page in ["page10.png", "page2.png"] { try png.write(to: photos.appendingPathComponent(page)) }
        try png.write(to: originals.appendingPathComponent("1964-03-01_Memo.png"))
        let outside = scratch.appendingPathComponent("outside.csv")
        try Data("key\nprivate\n".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("linked.csv"), withDestinationURL: outside)
        try FileManager.default.linkItem(at: outside, to: source.appendingPathComponent("hard.csv"))

        let inventory = try MigrationInventory.scan(source: source.path, originals: originals.path)
        let document = try XCTUnwrap(inventory.files.first { $0.format == "pdf" })
        XCTAssertEqual(document.finderTags, ["Topics", "1964"])
        XCTAssertEqual(document.xattrs[finderTagsXattrName], MigrationFiles.digest(tags))
        XCTAssertEqual(document.metadata["pdf-info.Title"], ["Synthetic memo"])
        XCTAssertEqual(document.pages, 1)
        XCTAssertNotNil(document.thumbnail)
        XCTAssertTrue(inventory.files.first { $0.format == "xmp" }?.metadata.values.flatMap { $0 }
            .contains("Synthetic author") == true)
        XCTAssertEqual(inventory.tables.first { $0.path == "records.csv" }?.rows.first?["title"], "Memo, first draft\r\nline 2")
        XCTAssertEqual(inventory.tables.first { $0.path == "records.csv" }?.profiles["filename"]?.candidateJoins["filename"], 1)
        XCTAssertEqual(inventory.tables.first { $0.path == "records.tsv" }?.rows.first?["subject"], "Maps")
        XCTAssertEqual(inventory.tables.first { $0.path == "records.json" }?.rows.first?["id"], "5")
        XCTAssertEqual(inventory.imageFolders["Photographs/Album"], ["Photographs/Album/page2.png", "Photographs/Album/page10.png"])
        XCTAssertTrue(inventory.filenameTemplates.keys.contains("YYYY-MM-DD_<TEXT>.pdf"))
        XCTAssertEqual(inventory.files.first { $0.path == "linked.csv" }?.issue, "source-symlink")
        XCTAssertEqual(inventory.files.first { $0.path == "hard.csv" }?.issue, "source-hardlink")
        XCTAssertEqual(try Data(contentsOf: pdf), bytes as Data)
        XCTAssertEqual(try Data(contentsOf: outside), Data("key\nprivate\n".utf8))
        XCTAssertEqual(try MigrationFiles.json(inventory), try MigrationFiles.json(
            MigrationInventory.scan(source: source.path, originals: originals.path)))
        XCTAssertNoThrow(try inventory.requireUnchangedSources())
        XCTAssertEqual(removexattr(pdf.path, finderTagsXattrName, 0), 0)
        XCTAssertThrowsError(try inventory.requireUnchangedSources())
        XCTAssertEqual(tags.withUnsafeBytes {
            setxattr(pdf.path, finderTagsXattrName, $0.baseAddress, $0.count, 0, 0)
        }, 0)
        XCTAssertNoThrow(try inventory.requireUnchangedSources())
        try Data(csv.replacingOccurrences(of: "draft", with: "proof").utf8)
            .write(to: source.appendingPathComponent("records.csv"))
        XCTAssertThrowsError(try inventory.requireUnchangedSources())
        XCTAssertThrowsError(try MigrationInventory.scan(source: source.path, originals: box.path))

        let malformed = Data("invalid Finder metadata".utf8)
        XCTAssertEqual(malformed.withUnsafeBytes {
            setxattr(pdf.path, finderTagsXattrName, $0.baseAddress, $0.count, 0, 0)
        }, 0)
        let unrelated = "com.example.fixture"
        XCTAssertEqual(Data("x".utf8).withUnsafeBytes {
            setxattr(pdf.path, unrelated, $0.baseAddress, $0.count, 0, 0)
        }, 0)
        let partial = try MigrationInventory.scan(source: source.path, originals: originals.path)
        XCTAssertNoThrow(try partial.requireUnchangedSources())
        XCTAssertEqual(Data("y".utf8).withUnsafeBytes {
            setxattr(pdf.path, unrelated, $0.baseAddress, $0.count, 0, 0)
        }, 0)
        XCTAssertThrowsError(try partial.requireUnchangedSources())
    }
}
