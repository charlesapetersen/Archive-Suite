import XCTest
@testable import ArchiveCore

final class InternationalContainerFixtureTests: XCTestCase {
    private struct Pack: Decodable {
        struct Tree: Decodable {
            struct File: Decodable {
                let path: String
                let expect: [String: String]
                let folios: [String]
            }

            let id: String
            let locale: String
            let levels: [ContainerLevelRole]
            let files: [File]
            let label: String
            let reference: String
        }

        struct HistoricalDate: Decodable {
            let text: String
            let locale: String
            let year: Int
            let month: Int?
            let day: Int?
        }

        let trees: [Tree]
        let dates: [HistoricalDate]
    }

    private func pack() throws -> Pack {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "international-containers", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Pack.self, from: Data(contentsOf: url))
    }

    func testFolderTreesAreMaterializableAndAnnotationsUseSharedFields() throws {
        let trees = try pack().trees
        XCTAssertEqual(Set(trees.map(\.locale)), ["en-GB", "fr-FR", "de-DE", "es-ES", "it-IT", "ru-RU"])
        XCTAssertEqual(Set(trees.map(\.id)).count, trees.count)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("InternationalFixtures-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        for tree in trees {
            _ = try XCTUnwrap(tree.id.wholeMatch(of: /[a-z0-9]+(?:-[a-z0-9]+)*/), tree.id)
            XCTAssertFalse(tree.files.isEmpty, tree.id)
            XCTAssertTrue(tree.label.contains(tree.reference), tree.id)
            XCTAssertFalse(tree.reference.isEmpty, tree.id)
            XCTAssertEqual(Set(tree.files.map(\.path)).count, tree.files.count, tree.id)
            let treeRoot = root.appendingPathComponent(tree.id, isDirectory: true)
            for file in tree.files {
                let components = try XCTUnwrap(CatalogueReader.pathComponents(file.path), file.path)
                XCTAssertEqual(components.count, tree.levels.count + 1, file.path)
                XCTAssertEqual((file.path as NSString).pathExtension, "pdf")
                let path = treeRoot.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try Data().write(to: path, options: .withoutOverwriting)
                let fields = try Dictionary(uniqueKeysWithValues: file.expect.map { name, value in
                    (try XCTUnwrap(ContainerField(rawValue: name), file.path), value)
                })
                XCTAssertFalse(fields.values.contains { $0.isEmpty }, file.path)
                XCTAssertTrue(tree.levels.allSatisfy { role in
                    switch role {
                    case .repository: fields[.repository] != nil
                    case .collection: fields[.collectionTitle] != nil || fields[.collectionNumber] != nil
                    case .accession: fields[.accession] != nil
                    case .series: fields[.series] != nil
                    case .box: fields[.container] != nil
                    case .folder: fields[.folder] != nil
                    case .ignore: true
                    }
                }, file.path)
                XCTAssertNil(fields[.date], file.path)
                XCTAssertEqual(Set(file.folios).count, file.folios.count, file.path)
                for folio in file.folios {
                    XCTAssertNotNil(folio.wholeMatch(of: /[1-9][0-9]*[rv]/), file.path)
                }
            }
            let inventory = try MigrationInventory.scan(source: treeRoot.path, originals: nil)
            XCTAssertEqual(Set(inventory.files.filter { !$0.isDirectory }.map(\.path)), Set(tree.files.map(\.path)))
        }
        let ukFolios = try XCTUnwrap(trees.first { $0.id == "uk-tna-fo" }).files
        XCTAssertEqual(ukFolios.flatMap(\.folios), ["12r", "12v"])
        XCTAssertEqual(ukFolios.first?.expect, ukFolios.last?.expect)
        let cyrillic = try XCTUnwrap(trees.first { $0.id == "russian-cyrillic" })
        let transliterated = try XCTUnwrap(trees.first { $0.id == "russian-transliterated" })
        XCTAssertEqual(cyrillic.files.first?.expect, transliterated.files.first?.expect)
    }

    func testHistoricalDateTruthRoundTripsAtItsStatedPrecision() throws {
        let examples = try pack().dates
        let expected = ["1742-03-12", "1789-02-26", "1752-04-03", "1742", "1715"]
        XCTAssertEqual(examples.count, expected.count)
        for (example, wireValue) in zip(examples, expected) {
            let date = try XCTUnwrap(ArchiveDate(year: example.year, month: example.month, day: example.day),
                                     example.text)
            XCTAssertLessThan(date.year, 1800)
            XCTAssertEqual(date.wireValue, wireValue, "\(example.locale) \(example.text)")
            XCTAssertEqual(ArchiveDate.parse(wireValue: wireValue), date)
        }
    }
}
