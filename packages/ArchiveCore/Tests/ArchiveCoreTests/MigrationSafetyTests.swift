import Foundation
import XCTest
@testable import ArchiveCore

/// W49.migration-kit-safety-and-scale: mixed folders, folder spellings, large PDFs and source rechecks.
final class MigrationSafetyTests: XCTestCase {
    func testMappingCredentialIsRequestedOnlyAfterCostCheck() throws {
        let cloud = try MappingRoute("openai:gpt-6-luna")
        var lookups = 0
        func savedKey() -> String? {
            lookups += 1
            return "fixture-key"
        }
        XCTAssertThrowsError(try cloud.authorize(cap: "0.29", credential: savedKey))
        XCTAssertEqual(lookups, 0)
        XCTAssertEqual(try cloud.authorize(cap: "0.30", credential: savedKey), "fixture-key")
        XCTAssertEqual(lookups, 1)
        XCTAssertThrowsError(try cloud.authorize(cap: "0.30", credential: { "bad\nheader" }))
        let local = try MappingRoute("local:studio/model@11434")
        XCTAssertEqual(local.endpoint.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
        XCTAssertEqual(try local.authorize(cap: "0", credential: { nil }), "local")
        XCTAssertThrowsError(try MappingRoute("local:model@0"))
        XCTAssertThrowsError(try MappingRoute("local:model@1234/redirect"))
        XCTAssertEqual(try MappingRoute("local:model").endpoint.port, 1234)
    }

    private let spec = #"""
    {"schemaVersion":1,"sourceProfile":{"roots":["primary"]},
     "pairing":{"imageGrouping":{"mode":"folder-as-document","sortBy":"natural-filename","importMode":"wrap-image-pdf"}},
     "fieldRules":[]}
    """#

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("migration-safety-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A one-page PDF, optionally carrying an unreferenced stream of `padding` zero bytes.
    private func pdf(padding: Int = 0) -> Data {
        var body = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        func object(_ text: String, stream: Int = 0) {
            offsets.append(body.count)
            body.append(Data("\(offsets.count) 0 obj\n\(text)".utf8))
            if stream > 0 || text.contains("/Length") {
                body.append(Data("\nstream\n".utf8))
                body.append(Data(count: stream))
                body.append(Data("\nendstream".utf8))
            }
            body.append(Data("\nendobj\n".utf8))
        }
        object("<< /Type /Catalog /Pages 2 0 R >>")
        object("<< /Type /Pages /Kids [3 0 R] /Count 1 >>")
        object("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 72 72] >>")
        object("<< /Length \(padding) >>", stream: padding)
        let xref = body.count
        var table = "xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { table += String(format: "%010d 00000 n \n", offset) }
        table += "trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        body.append(Data(table.utf8))
        return body
    }

    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==")!

    func testImagesBesidePDFsAreListedForReviewAndCountedInTheReceipt() throws {
        let source = try scratch().appendingPathComponent("source")
        let box = source.appendingPathComponent("Box 1")
        let album = source.appendingPathComponent("Album")
        for folder in [box, album] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try pdf().write(to: box.appendingPathComponent("Memo.pdf"))
        for name in ["scan-10.png", "scan-2.png"] { try png.write(to: box.appendingPathComponent(name)) }
        try png.write(to: album.appendingPathComponent("page1.png"))

        let inventory = try MigrationInventory.scan(source: source.path)
        XCTAssertEqual(inventory.mixedImageFolders["Box 1"], ["Box 1/scan-2.png", "Box 1/scan-10.png"])
        XCTAssertNil(inventory.imageFolders["Box 1"])
        XCTAssertEqual(inventory.imageFolders["Album"], ["Album/page1.png"])
        XCTAssertTrue(MigrationReports.inventory(inventory).contains("## Images beside PDFs"))
        XCTAssertNoThrow(try inventory.requireUnchangedSources())

        let manifest = try MigrationDryRun.run(inventory, spec: MigrationSpec.decode(Data(spec.utf8)),
                                               inventorySHA: "inventory", specSHA: "mapping")
        XCTAssertEqual(Set(manifest.entries.flatMap(\.sourcePaths)),
                       ["Box 1/Memo.pdf", "Box 1/scan-2.png", "Box 1/scan-10.png", "Album/page1.png"])
        let mixed = try XCTUnwrap(manifest.entries.first { $0.sourceKey == "Box 1" })
        XCTAssertFalse(mixed.canAccept)
        XCTAssertNil(mixed.target)
        XCTAssertTrue(mixed.issues.contains { $0.code == "images-beside-pdfs" && $0.blocking })
        XCTAssertTrue(try XCTUnwrap(manifest.entries.first { $0.sourceKey == "Box 1/Memo.pdf" }).canAccept)
        let receipt = MigrationReports.receipt(manifest, reviewSHA256: "review", disclosureSHA256: nil,
                                               pdfs: 1, intake: 0, containers: 0)
        XCTAssertTrue(receipt.contains("1 image folders beside PDFs not imported (2 images)"))

        // A new image beside the PDF changes the census, so the review must be redone.
        try png.write(to: box.appendingPathComponent("scan-3.png"))
        XCTAssertThrowsError(try inventory.requireUnchangedSources())
    }

    func testParentFoldersThatDifferOnlyByCaseOrUnicodeFormCollide() throws {
        let decoded = try MigrationSpec.decode(Data(spec.utf8))
        for (left, right) in [("Box1/a.pdf", "box1/b.pdf"), ("Caf\u{E9}/a.pdf", "Cafe\u{301}/b.pdf"),
                              ("Series/Box1/a.pdf", "Series/BOX1/Folder/b.pdf")] {
            let files = [left, right].map {
                MigrationInventory.File(root: "primary", path: $0, format: "pdf", bytes: 5, isDirectory: false,
                                        sha256: "fixture", pages: 1)
            }
            let inventory = MigrationInventory(schemaVersion: 1, primary: "/primary", originals: nil, files: files,
                tables: [], formats: [:], directoryDepths: [:], folderShapes: [:], filenameTemplates: [:], imageFolders: [:])
            let manifest = try MigrationDryRun.run(inventory, spec: decoded, inventorySHA: "inventory", specSHA: "mapping")
            XCTAssertEqual(manifest.entries.count, 2)
            XCTAssertTrue(manifest.entries.allSatisfy {
                !$0.canAccept && $0.issues.contains { $0.code == "target-path-collision" }
            }, "\(left) / \(right)")
        }
        let distinct = ["Box1/a.pdf", "Box1/b.pdf", "Box2/a.pdf"].map {
            MigrationInventory.File(root: "primary", path: $0, format: "pdf", bytes: 5, isDirectory: false,
                                    sha256: "fixture", pages: 1)
        }
        let inventory = MigrationInventory(schemaVersion: 1, primary: "/primary", originals: nil, files: distinct,
            tables: [], formats: [:], directoryDepths: [:], folderShapes: [:], filenameTemplates: [:], imageFolders: [:])
        let manifest = try MigrationDryRun.run(inventory, spec: decoded, inventorySHA: "inventory", specSHA: "mapping")
        XCTAssertTrue(manifest.entries.allSatisfy(\.canAccept))
    }

    func testPDFsAboveTheMetadataBufferAreInspectedAndReadable() throws {
        let source = try scratch().appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let large = pdf(padding: MigrationInventory.metadataLimit + 1024)
        XCTAssertNotNil(CGPDFDocument(CGDataProvider(data: large as CFData)!), "fixture must be a valid PDF")
        try large.write(to: source.appendingPathComponent("Large.pdf"))

        let inventory = try MigrationInventory.scan(source: source.path)
        let file = try XCTUnwrap(inventory.files.first { $0.path == "Large.pdf" })
        XCTAssertNil(file.issue)
        XCTAssertEqual(file.pages, 1)
        XCTAssertEqual(file.sha256, MigrationFiles.digest(large))
        XCTAssertNoThrow(try inventory.requireUnchangedSources())
        let bytes = try MigrationImport.Input(root: source.path, file: file).bytes()
        XCTAssertEqual(bytes.count, large.count)

        let manifest = try MigrationDryRun.run(inventory, spec: MigrationSpec.decode(Data(spec.utf8)),
                                               inventorySHA: "inventory", specSHA: "mapping")
        XCTAssertTrue(try XCTUnwrap(manifest.entries.first).canAccept)
    }

    func testSourceRecheckStillCatchesChangedBytesWithoutReparsing() throws {
        let source = try scratch().appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let memo = source.appendingPathComponent("Memo.pdf")
        try pdf().write(to: memo)
        let csv = source.appendingPathComponent("records.csv")
        try Data("filename,title\nMemo.pdf,First\n".utf8).write(to: csv)
        let inventory = try MigrationInventory.scan(source: source.path)
        XCTAssertNoThrow(try inventory.requireUnchangedSources())

        // Same size, different bytes: the digest catches it even though nothing is parsed again.
        try Data("filename,title\nMemo.pdf,Other\n".utf8).write(to: csv)
        XCTAssertThrowsError(try inventory.requireUnchangedSources())
        try Data("filename,title\nMemo.pdf,First\n".utf8).write(to: csv)
        XCTAssertNoThrow(try inventory.requireUnchangedSources())
        var changed = pdf()
        changed[changed.count - 4] = UInt8(ascii: "X")  // "%%EOF" becomes "%%XOF"
        try changed.write(to: memo)
        XCTAssertThrowsError(try inventory.requireUnchangedSources())
    }
}
