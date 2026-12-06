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

    func testRouteBResolvesFixtureTreesAndFolios() throws {
        for tree in try pack().trees {
            let directories = tree.files.map { Array($0.path.components(separatedBy: "/").dropLast()) }
            let map = ContainerLevelMap.prefilled(directories: directories)
            XCTAssertEqual(map.levels, tree.levels, tree.id)
            for (file, directory) in zip(tree.files, directories) {
                let name = (file.path as NSString).lastPathComponent
                let stem = (name as NSString).deletingPathExtension
                XCTAssertEqual(ContainerPatterns.folios(in: stem), file.folios, file.path)
                let resolved = ContainerResolver.resolve(fileName: name, scopes: map.scopes(for: directory),
                                                         fileFields: ContainerPatterns.fields(ofFileName: name))
                var expected = file.expect
                if !file.folios.isEmpty { expected["other"] = file.folios.joined(separator: ", ") }
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: resolved.values.compactMap { field, value in
                    value.shown.map { (field.rawValue, $0) }
                }), expected, file.path)
                XCTAssertTrue(resolved.values.values.allSatisfy { $0.source == .path }, file.path)
            }
        }
    }

    func testPresetRoundTripAndConservativeRoleAndFolioMatching() throws {
        let folders = [["Bestand Bergamt", "Band 2", "Signatur BA 2-17 — Rechnungen"]]
        let map = ContainerLevelMap.prefilled(directories: folders, convention: .german)
        XCTAssertEqual(map.levels, [.collection, .box, .folder])
        XCTAssertEqual(map.pathFields(for: folders[0]).last?[.folder]?.shown, "BA 2-17")
        XCTAssertEqual(map.pathFields(for: folders[0]).last?[.folderTitle]?.shown, "Rechnungen")
        let reloaded = try JSONDecoder().decode(ContainerLevelMap.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(reloaded, map)
        let original = try JSONDecoder().decode(ContainerLevelMap.self,
                                               from: Data(#"{"schemaVersion":1,"levels":["collection","box"]}"#.utf8))
        XCTAssertEqual(original.convention, .automatic)
        XCTAssertNil(ContainerPatterns.role(ofName: "Band 2", convention: .french))
        XCTAssertNil(ContainerPatterns.role(ofName: "The Band 2"))
        XCTAssertNil(ContainerPatterns.role(ofName: "FO report"))
        XCTAssertEqual(ContainerPatterns.role(ofName: "Folder 03 - see folio 12r"), .folder)
        XCTAssertEqual(ContainerPatterns.fields(ofName: "Carton 009", role: .box)[.container]?.shown, "Carton 9")
        XCTAssertEqual(ContainerPatterns.role(ofName: "Box 3", convention: .french), .box)
        for text in ["scan 12r", "Box 12v", "folio 12", "folio 12r–13", "0v", "Scaff. 12r"] {
            XCTAssertTrue(ContainerPatterns.folios(in: text).isEmpty, text)
        }
        XCTAssertEqual(ContainerPatterns.folios(in: "12R, 013v"), ["12r", "13v"])

        let root = URL(fileURLWithPath: "/tmp/international-levels")
        var draft = ContainerLevelsDraft.make(directories: folders, tree: root, treePath: root.path)
        draft.setRole(.ignore, at: 2)
        draft.useConvention(.unitedStates)
        XCTAssertEqual(draft.map.levels, [.collection, .ignore, .ignore])
        draft.useConvention(.german)
        XCTAssertEqual(draft.map.levels, [.collection, .box, .ignore])
    }

    func testHistoricalFolderDatesWithCollectionPolicy() throws {
        for example in try pack().dates {
            XCTAssertNil(ContainerFolderDate.parse(example.text), example.text)
            let policy = ArchiveDatePolicy(yearRange: 1400...2030, oldStyleDualYears: true,
                                           dayFirst: example.locale == "en-GB")
            let date = try XCTUnwrap(ContainerFolderDate.parse(example.text, policy: policy), example.text)
            XCTAssertEqual(date.inherited, .year(example.year, month: example.month, uncertain: false), example.text)
        }
        let policy = ArchiveDatePolicy(yearRange: 100...1752, oldStyleDualYears: true)
        XCTAssertEqual(ContainerFolderDate.parse("986–989", policy: policy)?.inherited,
                       .year(987, month: nil, uncertain: true))
        XCTAssertEqual(ContainerFolderDate.parse("1699/00", policy: policy)?.lo, 1700)
        XCTAssertEqual(ContainerFolderDate.parse("11 February 1751/2", policy: policy)?.inherited,
                       .year(1752, month: 2, uncertain: false))
        for invalid in ["99", "0174", "1753", "1741/3", "1741/02", "1752/3", "1690–1753"] {
            XCTAssertNil(ContainerFolderDate.parse(invalid, policy: policy), invalid)
        }
        XCTAssertNil(ContainerFolderDate.parse("1741/2", policy: ArchiveDatePolicy(yearRange: 1400...2030)))
        XCTAssertNil(ContainerFolderDate.parse("1741/2", policy: ArchiveDatePolicy(yearRange: 1742...2030,
                                                                                oldStyleDualYears: true)))
        for invalid in ["099...2030", "10001 BCE...2000", " 1800...1700", "1800...10000", "1800-2030", ""] {
            XCTAssertNil(ArchiveDatePolicy.parseYearRange(invalid), invalid)
        }
        XCTAssertEqual(ArchiveDatePolicy.parseYearRange(" 1400 ... 2030 "), 1400...2030)
        let ancient = ArchiveDatePolicy(yearRange: -99...99)
        XCTAssertEqual(ContainerFolderDate.parse("March 44 BC", policy: ancient)?.inheritedDate?.date.wireValue, "-43-03")
        XCTAssertEqual(ContainerFolderDate.parse("68", policy: ancient)?.inheritedDate?.date.display, "68 CE")
        XCTAssertNil(ContainerFolderDate.parse("44 BC"))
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
