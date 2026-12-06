#if DEBUG
import ArchiveCore
import Foundation
import ProcessorCore
import XCTest

final class StagedMigrationBatchTests: XCTestCase {
    func testApprovedOrderMetadataAndContainerFiling() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(try MigrationIntake.read(in: folder))
        let bytes = Data("scratch photo bytes".utf8)
        let digest = PreservationCopy.Fingerprint(bytes: bytes).sha256.map { String(format: "%02x", $0) }.joined()
        let files = ["000001.jpeg", "000002.png"].map { folder.appendingPathComponent($0) }
        for file in files { try bytes.write(to: file) }
        func fact(_ value: Any) -> [String: Any] {
            ["value": value, "origin": "imported", "rule": "register", "specSHA256": digest,
             "evidence": [["source": "register.csv", "key": "Title", "raw": "County minutes"]]]
        }
        let manifest: [String: Any] = [
            "schemaVersion": 1, "reviewSHA256": digest, "entryID": "record", "target": "Box 3/County",
            "pages": files.map { ["filename": $0.lastPathComponent, "sourcePath": $0.lastPathComponent,
                                  "byteCount": bytes.count, "sha256": digest] },
            "documentFields": ["title": fact("County minutes")],
            "fileFields": ["flagged": fact(true), "readState": fact("read")],
            "containers": ["container": fact("3")]
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent(MigrationIntake.sidecarName))
        let record = try XCTUnwrap(MigrationIntake.read(in: folder))
        let group = StagedMigrationBatch.Group(folder: folder, record: record)
        let batch = try XCTUnwrap(StagedMigrationBatch(selection: Array(files.reversed()), groups: [group]))
        XCTAssertEqual(batch.files, files)
        XCTAssertThrowsError(try StagedMigrationBatch(selection: [files[0]], groups: [group]))
        XCTAssertThrowsError(try StagedMigrationBatch(selection: files + [folder.appendingPathComponent("loose.png")], groups: [group]))

        let fileID = UUID().uuidString, documentID = UUID().uuidString
        let draft: [String: Any] = [
            "schema": CatalogueRecord.schema, "fileID": fileID, "contentRevision": UUID().uuidString,
            "revision": UUID().uuidString, "parents": [],
            "pages": [["id": UUID().uuidString, "physicalIndex": 0, "documentID": documentID,
                       "sourcePageID": UUID().uuidString, "role": "image"]],
            "documents": [["id": documentID, "ownerFileID": fileID, "fields": [
                "title": ["state": "value", "origin": "model", "fieldRevision": UUID().uuidString, "value": "Guess"]
            ]]],
            "fileFields": ["ocrFailed": ["state": "value", "origin": "model", "fieldRevision": UUID().uuidString, "value": true]]
        ]
        let result = try record.applying(to: CatalogueRecord(json: JSONSerialization.data(withJSONObject: draft)))
        let title = try XCTUnwrap(result.documents.first?.fields?.title)
        guard case .value(let value) = title.current else { return XCTFail("Missing approved title") }
        XCTAssertEqual(value, "County minutes")
        XCTAssertEqual(title.origin, "imported")
        XCTAssertEqual(title.evidence.first?.quote, "County minutes")
        XCTAssertEqual(result.fileFields.flagged?.origin, "imported")
        XCTAssertEqual(result.fileFields.readState?.origin, "imported")
        XCTAssertEqual(result.fileFields.ocrFailed?.origin, "model")
        let containers = try record.containerRecord(for: ["County.pdf"], otherPDFs: ["Next.pdf"])
        XCTAssertEqual(containers.runs.first?.fields[.container]?.value, "3")
        XCTAssertEqual(containers.runs.last?.start, "Next.pdf")
        XCTAssertTrue(try XCTUnwrap(containers.runs.last).fields.values.isEmpty)

        try Data("changed scratch photo".utf8).write(to: files[1])
        XCTAssertThrowsError(try MigrationIntake.read(in: folder))
    }
}
#endif
