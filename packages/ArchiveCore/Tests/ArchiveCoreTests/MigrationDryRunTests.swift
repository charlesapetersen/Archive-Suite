import Foundation
import XCTest
@testable import ArchiveCore

final class MigrationDryRunTests: XCTestCase {
    private let spec = #"""
    {
      "schemaVersion": 1,
      "sourceProfile": {
        "roots": ["primary", "originals"],
        "sidecars": [{"id": "meta", "format": "csv", "path": "metadata.csv", "encoding": "utf-8"}]
      },
      "pairing": {
        "sidecarJoins": [{"sidecar": "meta", "column": "file", "matchBy": "stem", "onMultiple": "review"}],
        "originals": [{"tier": "mirrored", "originalsRoot": "originals"}, {"tier": "stem", "originalsRoot": "originals"}],
        "imageGrouping": {"mode": "folder-as-document", "sortBy": "natural-filename", "importMode": "wrap-image-pdf"}
      },
      "containers": {"folderRules": [{"id": "box", "depth": 1, "regex": "^Box (?<box>.+)$", "field": "box"}]},
      "fieldRules": [
        {"id": "title", "from": "sidecar:meta.title", "to": "title"},
        {"id": "date", "from": "sidecar:meta.date", "parser": "iso-or-decade", "to": "documentDate"},
        {"id": "people", "from": "sidecar:meta.people", "split": ";", "to": "senders"},
        {"id": "creator", "from": "xmp-sidecar:xmp.dc:creator[0]", "parser": "xmp-dc-field", "to": "byline"},
        {"id": "subject", "from": "finder-tags", "exclude": ["Read"], "to": "subjects"},
        {"id": "read", "from": "finder-tags", "map": {"Read": "read"}, "to": "readState"}
      ]
    }
    """#

    func testDryRunNeverGuessesAmbiguousJoinsAndKeepsTypedEvidence() throws {
        let inventory = fixture()
        let specBytes = Data(spec.utf8)
        let manifest = try MigrationDryRun.run(inventory, spec: MigrationSpec.decode(specBytes),
                                               inventorySHA: "inventory", specSHA: MigrationFiles.digest(specBytes))
        let single = try XCTUnwrap(manifest.entries.first { $0.sourceKey == "Box 3/Memo.pdf" })
        XCTAssertEqual(single.target, "Box 3/Memo.pdf")
        XCTAssertEqual(single.decision, .review)
        XCTAssertEqual(single.documentFields["title"]?.value, .text("Memo title"))
        XCTAssertEqual(single.documentFields["title"]?.evidence.first?.source, "metadata.csv (row 2)")
        XCTAssertEqual(single.documentFields["documentDate"]?.value.display, "1964-02-29")
        XCTAssertEqual(single.documentFields["documentDate"]?.origin, "imported")
        XCTAssertEqual(single.documentFields["documentDate"]?.specSHA256, MigrationFiles.digest(specBytes))
        XCTAssertEqual(single.documentFields["byline"]?.value, .list(["From XMP"]))
        XCTAssertEqual(single.documentFields["senders"]?.value, .list(["Sender A", "Sender B"]))
        XCTAssertEqual(single.documentFields["subjects"]?.value, .list(["Maps"]))
        XCTAssertEqual(single.fileFields["readState"]?.value, .text("read"))
        XCTAssertEqual(single.containers["container"]?.value, .text("3"))
        XCTAssertEqual(single.originals, ["Box 3/Memo.jpg"])
        XCTAssertEqual(single.originalTier, "mirrored")
        XCTAssertEqual(manifest.unusedColumns["metadata.csv"], ["extra"])
        XCTAssertTrue(single.unmapped.contains { $0.key == "extra" && $0.raw == "Retain for review" })

        let ambiguous = manifest.entries.filter { $0.sourceKey.hasSuffix("/Duplicate.pdf") || $0.sourceKey == "TwoRows.pdf" }
        XCTAssertEqual(ambiguous.count, 3)
        XCTAssertTrue(ambiguous.allSatisfy { $0.issues.contains { $0.code == "join-ambiguous" } })
        XCTAssertTrue(ambiguous.allSatisfy { $0.documentFields["title"] == nil })
        XCTAssertEqual(manifest.orphans.map(\.raw), ["Duplicate.pdf", "TwoRows.pdf", "TwoRows.pdf", "Orphan.pdf"])

        let image = try XCTUnwrap(manifest.entries.first { $0.sourceKey == "Album" })
        XCTAssertEqual(image.mode, "wrap-image-pdf")
        XCTAssertEqual(image.target, "Album.pdf")
        XCTAssertEqual(image.sourcePaths, ["Album/page2.jpg", "Album/page10.jpg"])
        let staged = try MigrationDryRun.run(inventory,
            spec: MigrationSpec.decode(Data(spec.replacingOccurrences(of: "wrap-image-pdf", with: "stage-for-processor").utf8)),
            inventorySHA: "inventory", specSHA: "staged")
        XCTAssertEqual(staged.entries.first { $0.sourceKey == "Album" }?.target, "Album")
        XCTAssertEqual(staged.entries.first { $0.sourceKey == "Album" }?.mode, "stage-for-processor")
    }

    func testInvalidOptionsPathsAndCollisionsFailClosed() throws {
        for bad in [
            spec.replacingOccurrences(of: "metadata.csv", with: "../metadata.csv"),
            spec.replacingOccurrences(of: "onMultiple", with: "script"),
            spec.replacingOccurrences(of: "\"schemaVersion\": 1,", with: "\"schemaVersion\": 2, \"schemaVersion\": 1,"),
            spec.replacingOccurrences(of: "\"review\"", with: "\"first\""),
            spec.replacingOccurrences(of: "(?<box>.+)", with: "(?<box>(.+)+)"),
        ] {
            XCTAssertThrowsError(try MigrationSpec.decode(Data(bad.utf8)))
        }
        let colliding = spec.replacingOccurrences(of: "\"fieldRules\":", with: """
        "folderLayout": {"mode": "template", "template": "shared"},
        "fieldRules":
        """)
        let manifest = try MigrationDryRun.run(fixture(), spec: MigrationSpec.decode(Data(colliding.utf8)),
                                               inventorySHA: "inventory", specSHA: "collision")
        XCTAssertTrue(manifest.entries.allSatisfy { !$0.canAccept && $0.issues.contains { $0.code == "target-path-collision" } })
    }

    func testCaseOnlyOutputPathsCollide() throws {
        let spec = try MigrationSpec.decode(Data(#"""
        {"schemaVersion":1,"sourceProfile":{"roots":["primary"]},"fieldRules":[]}
        """#.utf8))
        let entries = ["Box/A.pdf", "box/a.PDF"].map { path in
            MigrationInventory.File(root: "primary", path: path, format: "pdf", bytes: 5,
                isDirectory: false, sha256: "fixture", pages: 1)
        }
        let inventory = MigrationInventory(schemaVersion: 1, primary: "/primary", originals: nil, files: entries,
            tables: [], formats: [:], directoryDepths: [:], folderShapes: [:], filenameTemplates: [:], imageFolders: [:])
        let result = try MigrationDryRun.run(inventory, spec: spec, inventorySHA: "inventory", specSHA: "mapping")
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertTrue(result.entries.allSatisfy { !$0.canAccept && $0.issues.contains { $0.code == "target-path-collision" } })
    }

    func testPDFNameMustLeaveSpaceForItsCompanionSuffix() throws {
        let spec = try MigrationSpec.decode(Data(#"""
        {"schemaVersion":1,"sourceProfile":{"roots":["primary"]},"fieldRules":[]}
        """#.utf8))
        let path = String(repeating: "a", count: 250) + ".pdf"
        let file = MigrationInventory.File(root: "primary", path: path, format: "pdf", bytes: 5,
            isDirectory: false, sha256: "fixture", pages: 1)
        let inventory = MigrationInventory(schemaVersion: 1, primary: "/primary", originals: nil, files: [file],
            tables: [], formats: [:], directoryDepths: [:], folderShapes: [:], filenameTemplates: [:], imageFolders: [:])
        let result = try MigrationDryRun.run(inventory, spec: spec, inventorySHA: "inventory", specSHA: "mapping")
        let entry = try XCTUnwrap(result.entries.first)
        XCTAssertFalse(entry.canAccept)
        XCTAssertEqual(entry.issues.first?.code, "target-path-invalid")
    }

    func testReviewEscapesSourceTextAndBindsDecisionsToTheCurrentManifest() throws {
        let inventory = try MigrationFiles.json(fixture())
        let mapping = Data(spec.utf8)
        let review = try MigrationArtifacts.dryRun(inventory: inventory, mapping: mapping)
        let manifest = try JSONDecoder().decode(MigrationManifest.self, from: review.manifest)
        let entry = try XCTUnwrap(manifest.entries.first { $0.sourceKey == "Box 3/Memo.pdf" })
        let note = "</textarea><script>alert(1)</script>"
        let answers = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "manifestSHA256": MigrationFiles.digest(review.manifest),
            "decisions": [entry.id: "accept"], "_notes": [entry.id: note],
        ])
        let applied = try MigrationArtifacts.apply(inventory: inventory, mapping: mapping, manifest: review.manifest,
                                                   decisions: answers)
        let edited = try JSONDecoder().decode(MigrationManifest.self, from: applied.manifest)
        XCTAssertEqual(edited.entries.first { $0.id == entry.id }?.decision, .accept)
        XCTAssertEqual(edited.entries.first { $0.id == entry.id }?.note, note)
        let html = String(decoding: applied.sheet, as: UTF8.self)
        XCTAssertTrue(html.contains("&lt;/textarea&gt;&lt;script&gt;"))
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("connect-src") || html.contains("default-src 'none'"))
        XCTAssertThrowsError(try MigrationArtifacts.apply(inventory: inventory, mapping: mapping,
            manifest: applied.manifest, decisions: answers))
        XCTAssertThrowsError(try MigrationArtifacts.review(inventory: inventory, mapping: mapping + Data([10]),
            manifest: applied.manifest))
        var tampered = edited
        tampered.entries[0].target = "tampered.pdf"
        XCTAssertThrowsError(try MigrationArtifacts.review(inventory: inventory, mapping: mapping,
            manifest: MigrationFiles.json(tampered)))
        let bulk = try MigrationArtifacts.decide(inventory: inventory, mapping: mapping, manifest: applied.manifest,
                                                action: "skip", reasons: ["join-ambiguous"])
        let bulkManifest = try JSONDecoder().decode(MigrationManifest.self, from: bulk.manifest)
        XCTAssertEqual(bulkManifest.entries.filter { $0.decision == .skip }.count, 3)
        XCTAssertEqual(bulkManifest.entries.first { $0.id == entry.id }?.decision, .accept)
    }

    private func fixture() -> MigrationInventory {
        func file(_ path: String, _ format: String = "pdf", root: String = "primary") -> MigrationInventory.File {
            .init(root: root, path: path, format: format, bytes: 5, isDirectory: false, sha256: "fixture", pages: 1)
        }
        var memo = file("Box 3/Memo.pdf")
        memo.finderTags = ["Maps", "Read"]
        var xmp = file("Box 3/Memo.xmp", "xmp")
        xmp.metadata = ["xmp.dc:creator[0]": ["From XMP"]]
        return .init(schemaVersion: 1, primary: "/primary", originals: "/originals",
            files: [memo, xmp, file("Box 3/Duplicate.pdf"), file("Box 4/Duplicate.pdf"), file("TwoRows.pdf"),
                    file("Album/page10.jpg", "jpg"), file("Album/page2.jpg", "jpg"),
                    file("Box 3/Memo.jpg", "jpg", root: "originals")],
            tables: [.init(path: "metadata.csv", columns: ["file", "title", "date", "people", "extra"], rows: [
                ["file": "Memo.pdf", "title": "Memo title", "date": "1964-02-29", "people": "Sender A; Sender B",
                 "extra": "Retain for review"],
                ["file": "Duplicate.pdf", "title": "Do not assign"],
                ["file": "TwoRows.pdf", "title": "One"],
                ["file": "TwoRows.pdf", "title": "Two"],
                ["file": "Orphan.pdf", "title": "Unpaired"],
            ], profiles: [:])],
            formats: [:], directoryDepths: [:], folderShapes: [:], filenameTemplates: [:],
            imageFolders: ["Album": ["Album/page2.jpg", "Album/page10.jpg"]])
    }
}
