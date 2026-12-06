import Darwin
import Foundation
import XCTest
import ArchiveCore

final class MigrationPresetTests: XCTestCase {
    private func fixture() throws -> URL {
        try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/migration/source")
    }

    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("migration-preset-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func state(in root: URL) throws -> URL {
        let state = root.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return state
    }

    private func project(_ inventory: MigrationInventory, mapping: MigrationSpec) throws -> MigrationManifest {
        let data = try MigrationArtifacts.inventory(inventory).json
        return try MigrationArtifacts.dryRun(inventory: data, mapping: JSONEncoder().encode(mapping)).plan
    }

    func testZoteroSplitsPDFsAndRetainsExportRowNumbers() throws {
        let source = try fixture()
        let inventory = try MigrationInventory.scan(source: source.path,
            selection: .init(.zotero, metadata: source.appendingPathComponent("zotero.csv")))
        let table = try XCTUnwrap(inventory.tables.first)
        XCTAssertEqual(table.sourceRows, [2, 2, 3, 4])
        let mapping = try MigrationSpec.proposal(for: inventory)
        XCTAssertEqual(mapping.registerJoin?.column, "Attachment path")
        let plan = try project(inventory, mapping: mapping)
        let pdfs = plan.entries.filter { $0.mode == "pdf" }
        XCTAssertEqual(pdfs.map(\.sourceKey), ["storage/AAAABBBB/Lettre, 01.pdf", "storage/CCCCDDDD/Lettre, 01.pdf"])
        for item in pdfs {
            XCTAssertEqual(item.documentFields["title"]?.value.display, "Lettre à Łódź, « brouillon »")
            XCTAssertEqual(item.documentFields["documentDate"]?.value.display, "1789-02")
            XCTAssertEqual(item.documentFields["byline"]?.value.display, "Dvořák, Hana · Łęcka, Iga")
            XCTAssertEqual(item.documentFields["title"]?.evidence.first?.source, "zotero.csv (row 2)")
        }
        XCTAssertEqual(plan.orphans.map(\.raw), ["storage/EEEEFFFF/Список.pdf", ""])
        let mixed = try XCTUnwrap(plan.entries.first { $0.sourceKey == "storage/AAAABBBB" })
        XCTAssertTrue(mixed.canAccept)
        XCTAssertEqual(mixed.issues.first { $0.code == "images-beside-pdfs" }?.blocking, false)
    }

    func testZoteroRelocatedAbsolutePDFsSplitWithoutTreatingTheLastPathAsTheWholeCell() throws {
        let source = try fixture()
        let root = try scratch()
        let export = root.appendingPathComponent("zotero.csv")
        let csv = "Title,File Attachments\nLetter,\"/former/archive/storage/AAAABBBB/Lettre, 01.pdf; /former/archive/storage/CCCCDDDD/Lettre, 01.pdf\"\n"
        try Data(csv.utf8).write(to: export)
        let inventory = try MigrationInventory.scan(source: source.path, selection: .init(.zotero, metadata: export))
        let plan = try project(inventory, mapping: MigrationSpec.proposal(for: inventory))
        XCTAssertEqual(plan.entries.filter { $0.documentFields["title"]?.value.display == "Letter" }.count, 2)
        XCTAssertTrue(plan.orphans.isEmpty)
    }

    func testTropyUsesNativePhotoOrderAndSurfacesAmbiguity() throws {
        let source = try fixture()
        let root = try scratch()
        let export = root.appendingPathComponent("selected.jsonld")
        let graph = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:
            source.appendingPathComponent("tropy.jsonld"))) as? [String: Any])
        let items = try XCTUnwrap(graph["@graph"] as? [[String: Any]])
        var first = items[0]
        var photos = try XCTUnwrap(first["photo"] as? [[String: Any]])
        photos[0]["path"] = "file:///old%20library/photos/Carnet/scan10.png"
        first["photo"] = photos
        try JSONSerialization.data(withJSONObject: ["@graph": [first]]).write(to: export)
        let inventory = try MigrationInventory.scan(source: source.path, selection: .init(.tropy, metadata: export))
        let plan = try project(inventory, mapping: MigrationSpec.proposal(for: inventory))
        let group = try XCTUnwrap(plan.entries.first { $0.documentFields["title"] != nil })
        XCTAssertEqual(group.sourcePaths, ["photos/Carnet/scan10.png", "photos/Carnet/scan2.png"])
        XCTAssertEqual(group.documentFields["title"]?.value.display, "Carnet des salines")
        XCTAssertEqual(group.documentFields["byline"]?.value.display, "Dvořák, Hana")
        XCTAssertTrue(group.canAccept)
        XCTAssertTrue(plan.orphans.isEmpty)

        let ambiguous = try MigrationInventory.scan(source: source.path,
            selection: .init(.tropy, metadata: source.appendingPathComponent("tropy.jsonld")))
        let unresolved = try project(ambiguous, mapping: MigrationSpec.proposal(for: ambiguous))
        XCTAssertTrue(unresolved.entries.allSatisfy { $0.documentFields["title"] == nil })
        XCTAssertEqual(unresolved.orphans.count, 2)
        XCTAssertEqual(unresolved.entries.flatMap(\.sourcePaths).filter { $0.hasSuffix("Carnet/scan2.png") }.count, 1)
    }

    func testTropyGroupAndUnlistedImagesInTheSameFolderCanBothStage() throws {
        let root = try scratch()
        let source = root.appendingPathComponent("source")
        try FileManager.default.copyItem(at: fixture(), to: source)
        let leftover = "photos/Carnet/unlisted.png"
        try FileManager.default.copyItem(at: source.appendingPathComponent("photos/Carnet/scan2.png"),
                                         to: source.appendingPathComponent(leftover))
        let export = root.appendingPathComponent("tropy.jsonld")
        let json = """
            {"@graph":[{"title":"Selected item","photo":[{"path":"photos/Carnet/scan2.png"},
                                                         {"path":"photos/Carnet/scan10.png"}]}]}
            """
        try Data(json.utf8).write(to: export)
        let inventory = try MigrationInventory.scan(source: source.path, selection: .init(.tropy, metadata: export))
        let plan = try project(inventory, mapping: MigrationSpec.proposal(for: inventory))
        let explicit = try XCTUnwrap(plan.entries.first { $0.documentFields["title"]?.value.display == "Selected item" })
        let unlisted = try XCTUnwrap(plan.entries.first { $0.sourcePaths == [leftover] })
        XCTAssertTrue(explicit.canAccept)
        XCTAssertTrue(unlisted.canAccept)
    }

    func testDEVONthinkMetadataOverviewAndFolderMode() throws {
        let root = try scratch()
        let source = root.appendingPathComponent("export")
        try FileManager.default.copyItem(at: fixture(), to: source)
        let first = "storage/AAAABBBB/Lettre, 01.pdf"
        let metadata = root.appendingPathComponent("overview.tsv")
        let tsv = "Name\tPath\tAuthor\tDate\nLetter from Lyon\t\(first)\tAnne Martin\t1894-05\nUnmatched\tmissing.pdf\t\t\n"
        try Data(tsv.utf8).write(to: metadata)
        try Data("DEVONthink reimport metadata".utf8).write(to: source.appendingPathComponent(".DEVONtech_storage"))
        try (["salt trade", "Lyon"] as NSArray).write(
            to: root.appendingPathComponent("finder-tags.plist"))
        let tags = try Data(contentsOf: root.appendingPathComponent("finder-tags.plist"))
        let file = source.appendingPathComponent(first)
        let status = tags.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:_kMDItemUserTags",
                                                    $0.baseAddress, $0.count, 0, 0) }
        XCTAssertEqual(status, 0)
        let inventory = try MigrationInventory.scan(source: source.path, selection: .init(.devonthink, metadata: metadata))
        let plan = try project(inventory, mapping: MigrationSpec.proposal(for: inventory))
        let entry = try XCTUnwrap(plan.entries.first { $0.sourceKey == first })
        XCTAssertEqual(entry.documentFields["title"]?.value.display, "Letter from Lyon")
        XCTAssertEqual(entry.documentFields["subjects"]?.value.display, "salt trade · Lyon")
        XCTAssertEqual(entry.documentFields["byline"]?.value.display, "Anne Martin")
        XCTAssertEqual(entry.documentFields["documentDate"]?.value.display, "1894-05")
        XCTAssertEqual(plan.orphans.map(\.raw), ["missing.pdf"])
        XCTAssertFalse(plan.entries.flatMap(\.sourcePaths).contains(".DEVONtech_storage"))

        let folders = try MigrationInventory.scan(source: source.path, selection: .init(.devonthink))
        let folder = try project(folders, mapping: MigrationSpec.proposal(for: folders))
        XCTAssertEqual(folder.entries.first { $0.sourceKey == first }?.documentFields["subjects"]?.value.display, "salt trade · Lyon")
    }

    func testWorkbookMatchesCSVAndAllowsColumnEdits() throws {
        let source = try fixture()
        let csv = try MigrationInventory.scan(source: source.path,
            selection: .init(.spreadsheet, metadata: source.appendingPathComponent("register.csv")))
        let xlsx = try MigrationInventory.scan(source: source.path,
            selection: .init(.spreadsheet, metadata: source.appendingPathComponent("register.xlsx"), worksheet: "Register"))
        let expected = try XCTUnwrap(csv.tables.first)
        let table = try XCTUnwrap(xlsx.tables.first)
        XCTAssertEqual(table.columns, expected.columns)
        XCTAssertEqual(table.rows.map { row in table.columns.map { row[$0, default: ""] } },
                       expected.rows.map { row in expected.columns.map { row[$0, default: ""] } })
        XCTAssertEqual(table.rows.first?["Register ID"], "0007")
        let suggested = try MigrationSpec.proposal(for: xlsx)
        XCTAssertEqual(suggested.registerJoin?.column, "PDF path")
        let mapping = try MigrationSpec.proposal(for: xlsx, join: .init(column: "File name", matchBy: .filename),
                                                 columns: [.init(column: "Register ID", field: "title")])
        let plan = try project(xlsx, mapping: mapping)
        let ambiguous = plan.entries.filter { $0.issues.contains { $0.code == "join-ambiguous" } }
        XCTAssertEqual(ambiguous.count, 2)
        XCTAssertTrue(ambiguous.allSatisfy { $0.documentFields["title"] == nil })
        XCTAssertThrowsError(try MigrationInventory.scan(source: source.path,
            selection: .init(.spreadsheet, metadata: source.appendingPathComponent("register.xlsx"), worksheet: "Missing")))
    }

    func testWorkbookSerialDatesKeepTheirDisplayedPrecisionAndIdentifiersKeepZeros() throws {
        let source = try fixture()
        let workbook = source.deletingLastPathComponent().appendingPathComponent("workbook-formats.xlsx")
        let inventory = try MigrationInventory.scan(source: source.path, selection: .init(.spreadsheet, metadata: workbook))
        let table = try XCTUnwrap(inventory.tables.first)
        XCTAssertEqual(inventory.worksheetName, "Serials")
        XCTAssertEqual(table.sourceRows, [4])
        XCTAssertEqual(table.rows, [["Month": "1910-01", "Year": "1910", "Register ID": "0007"]])
    }

    func testMixedFolderCanStageAndResumeAfterCancellation() async throws {
        let root = try scratch()
        let source = try fixture()
        let state = try state(in: root)
        let destination = root.appendingPathComponent("derived")
        let approved = try await Task.detached {
            let session = try MigrationSession(stateDirectory: state)
            let inventory = try session.scan(source: source, selection: .init(.folder))
            let mapping = try MigrationSpec.proposal(for: inventory)
            let review = try session.preview(mapping: mapping)
            let staged = review.plan.entries.filter { $0.mode == "stage-for-processor" }
            XCTAssertEqual(staged.map(\.sourceKey), ["photos/Carnet", "storage/AAAABBBB"])
            XCTAssertTrue(staged.allSatisfy(\.canAccept))
            let approved = try session.apply(decisions: Dictionary(uniqueKeysWithValues: staged.map { ($0.id, .accept) }),
                                             notes: [staged[1].id: "Separate from the PDF"], to: review)
            XCTAssertThrowsError(try session.apply(decisions: [:], to: review))
            XCTAssertThrowsError(try session.fileApproved(review, to: destination, preparePDF: { _, _ in throw UnexpectedPDF() }))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertThrowsError(try session.fileApproved(approved, to: destination, progress: { event in
                if event.phase == .staging && event.completed == 1 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }, preparePDF: { _, _ in throw UnexpectedPDF() })) { XCTAssertTrue($0 is CancellationError) }
            return approved
        }.value

        let session = try MigrationSession(stateDirectory: state)
        let result = try session.fileApproved(approved, to: destination, preparePDF: { _, _ in throw UnexpectedPDF() })
        XCTAssertEqual(result.processorIntakeFolders.count, 2)
        XCTAssertTrue(result.filedPDFs.isEmpty)
        XCTAssertNotNil(result.receipt)
        for (folder, paths) in zip(result.processorIntakeFolders, approved.plan.entries.filter { $0.decision == .accept }.map(\.sourcePaths)) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("migration-intake.json").path))
            for (index, path) in paths.enumerated() {
                let staged = folder.appendingPathComponent(String(format: "%06d.png", index + 1))
                XCTAssertEqual(try Data(contentsOf: staged), try Data(contentsOf: source.appendingPathComponent(path)))
            }
        }
    }

    func testChangedExternalRegisterRefusesFilingBeforeDestinationCreation() throws {
        let root = try scratch()
        let source = try fixture()
        let metadata = root.appendingPathComponent("register.csv")
        try FileManager.default.copyItem(at: source.appendingPathComponent("register.csv"), to: metadata)
        let session = try MigrationSession(stateDirectory: state(in: root))
        let inventory = try session.scan(source: source, selection: .init(.spreadsheet, metadata: metadata))
        let review = try session.preview(mapping: MigrationSpec.proposal(for: inventory))
        let entry = try XCTUnwrap(review.plan.entries.first { $0.mode == "stage-for-processor" && $0.canAccept })
        let approved = try session.apply(decisions: [entry.id: .accept], to: review)
        let bytes = try Data(contentsOf: metadata)
        try (bytes + Data("\n".utf8)).write(to: metadata)
        let destination = root.appendingPathComponent("derived")
        XCTAssertThrowsError(try session.fileApproved(approved, to: destination, preparePDF: { _, _ in throw UnexpectedPDF() }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    private struct UnexpectedPDF: Error {}
}
