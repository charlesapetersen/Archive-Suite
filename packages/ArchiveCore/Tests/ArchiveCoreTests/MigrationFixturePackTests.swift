import Foundation
import XCTest
@testable import ArchiveCore

final class MigrationFixturePackTests: XCTestCase {
    private struct Expected: Decodable {
        struct Zotero: Decodable {
            struct Attachment: Decodable {
                enum Outcome: String, Decodable { case pdf, nonPDF = "non-pdf", missing }

                let exportedPath: String
                let sourcePath: String?
                let outcome: Outcome
            }

            let key: String
            let title: String
            let date: String
            let attachments: [Attachment]
        }

        struct Tropy: Decodable {
            struct Photo: Decodable {
                let path: String
                let exists: Bool
            }

            let id: String
            let title: String
            let date: String?
            let photos: [Photo]
        }

        struct Register: Decodable {
            let id: String
            let date: String
            let candidates: [String]
        }

        let zotero: [Zotero]
        let tropy: [Tropy]
        let register: [Register]
    }

    private func fixtureRoot() throws -> URL {
        try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/migration")
    }

    private func load() throws -> (MigrationInventory, Expected) {
        let root = try fixtureRoot()
        let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let inventory = try MigrationInventory.scan(source: root.appendingPathComponent("source").path, originals: nil)
        return (inventory, expected)
    }

    func testZoteroCSVRetainsUnicodePartialDatesAndAttachmentLists() throws {
        let (inventory, expected) = try load()
        let table = try XCTUnwrap(inventory.tables.first { $0.path == "zotero.csv" })
        XCTAssertEqual(table.rows.count, expected.zotero.count)
        XCTAssertEqual(table.rows.first?["Author"], "Dvořák, Hana; Łęcka, Iga")
        XCTAssertEqual(table.rows.first?["Extra"], "Recopie du \"brouillon\"")
        XCTAssertEqual(table.rows.last?["Link Attachments"], "https://example.invalid/catalogue/7")
        let files = inventory.files.filter { !$0.isDirectory }

        for (row, want) in zip(table.rows, expected.zotero) {
            XCTAssertEqual(row["Key"], want.key)
            XCTAssertEqual(row["Title"], want.title)
            XCTAssertEqual(row["Date"], want.date)
            let cell = try XCTUnwrap(row["File Attachments"])
            XCTAssertEqual(cell, want.attachments.map(\.exportedPath).joined(separator: "; "), want.key)
            for attachment in want.attachments {
                switch attachment.outcome {
                case .missing:
                    XCTAssertNil(attachment.sourcePath)
                    XCTAssertFalse(files.contains { $0.path == attachment.exportedPath })
                case .pdf, .nonPDF:
                    XCTAssertEqual(attachment.sourcePath, attachment.exportedPath)
                    let file = try XCTUnwrap(files.first { $0.path == attachment.sourcePath })
                    XCTAssertEqual(file.format, attachment.outcome == .pdf ? "pdf" : "png")
                    XCTAssertEqual(file.pages, 1, file.path)
                    XCTAssertNil(file.issue, file.path)
                    XCTAssertNotNil(file.sha256, file.path)
                }
            }
        }
        let pdfs = files.filter { $0.format == "pdf" }
        XCTAssertEqual(pdfs.count, 2)
        XCTAssertEqual(Set(pdfs.compactMap(\.sha256)).count, 2)
        XCTAssertEqual(Set(pdfs.map { ($0.path as NSString).lastPathComponent }), ["Lettre, 01.pdf"])
        XCTAssertNoThrow(try inventory.requireUnchangedSources())
    }

    func testTropyGraphKeepsOrderedPhotosMultilingualValuesAndNestedNotes() throws {
        struct LanguageValue: Decodable {
            let value: String
            let language: String
            enum CodingKeys: String, CodingKey { case value = "@value", language = "@language" }
        }

        struct Photo: Decodable {
            struct Note: Decodable { let text: LanguageValue }
            struct Selection: Decodable { let title: String }
            let path: String
            let note: [Note]?
            let selection: [Selection]?
        }

        let (inventory, expected) = try load()
        let table = try XCTUnwrap(inventory.tables.first { $0.path == "tropy.jsonld" })
        XCTAssertEqual(table.rows.count, expected.tropy.count)
        for (row, want) in zip(table.rows, expected.tropy) {
            XCTAssertEqual(row["@id"], want.id)
            XCTAssertEqual(row["@type"], "Item")
            XCTAssertEqual(row["date"], want.date)
            let title = try XCTUnwrap(row["title"])
            if title.hasPrefix("{") {
                let localized = try JSONDecoder().decode(LanguageValue.self, from: Data(title.utf8))
                XCTAssertEqual(localized.value, want.title)
                XCTAssertEqual(localized.language, "fr")
            } else {
                XCTAssertEqual(title, want.title)
            }
            let rawPhotos = try XCTUnwrap(row["photo"])
            let photos = try JSONDecoder().decode([Photo].self, from: Data(rawPhotos.utf8))
            XCTAssertEqual(photos.map(\.path), want.photos.map(\.path))
            for photo in want.photos {
                let file = inventory.files.first { $0.path == photo.path }
                if photo.exists {
                    XCTAssertEqual(file?.format, "png", photo.path)
                    XCTAssertNil(file?.issue, photo.path)
                    XCTAssertEqual(file?.pages, 1, photo.path)
                } else {
                    XCTAssertNil(file, photo.path)
                }
            }
            if want.id == "urn:fixture:tropy:1" {
                XCTAssertEqual(photos.first?.note?.first?.text.value, "Verso — à vérifier")
                XCTAssertEqual(photos.last?.selection?.first?.title, "Cachet")
            }
        }
        XCTAssertEqual(inventory.imageFolders, ["photos/Carnet": ["photos/Carnet/scan2.png", "photos/Carnet/scan10.png"]])
        XCTAssertEqual(inventory.mixedImageFolders, ["storage/AAAABBBB": ["storage/AAAABBBB/scan2.png"]])
    }

    func testRegisterCSVShowsExactMatchAmbiguousBasenameAndMissingScan() throws {
        let (inventory, expected) = try load()
        let register = try XCTUnwrap(inventory.tables.first { $0.path == "register.csv" })
        XCTAssertEqual(register.rows.count, expected.register.count)
        XCTAssertEqual(register.rows.first?["Notes"], "Recheck \"verso\"\nSee carnet, folio 8v")
        XCTAssertEqual(register.rows.first?["Title"], "Lettre à Łódź, brouillon")
        XCTAssertEqual(register.rows.first { $0["Register ID"] == "0009" }?["Reference"], "Ф. 16, оп. 2, д. 7")
        XCTAssertEqual(register.profiles["PDF path"]?.candidateJoins["path"], 2)
        let pdfPaths = inventory.files.filter { $0.format == "pdf" }.map(\.path)
        for (row, want) in zip(register.rows, expected.register) {
            XCTAssertEqual(row["Register ID"], want.id)
            XCTAssertEqual(row["Date as written"], want.date)
            let path = try XCTUnwrap(row["PDF path"])
            let name = try XCTUnwrap(row["File name"])
            let candidates = pdfPaths.filter { path.isEmpty ? ($0 as NSString).lastPathComponent == name : $0 == path }
            XCTAssertEqual(candidates.sorted(), want.candidates, want.id)
        }
        XCTAssertEqual(inventory.formats["xlsx"]?.count, 1)
    }

    func testExcelWorkbookRetainsRegisterValuesAndNativeDate() throws {
        let (inventory, _) = try load()
        let register = try XCTUnwrap(inventory.tables.first { $0.path == "register.csv" })
        let workbook = try fixtureRoot().appendingPathComponent("source/register.xlsx")
        let sheet = try workbookXML("xl/worksheets/sheet1.xml", in: workbook)
        let cells = try sheet.nodes(forXPath: "//*[local-name()='c']").compactMap { $0 as? XMLElement }
        let usesSharedStrings = cells.contains { $0.attribute(forName: "t")?.stringValue == "s" }
        let strings = usesSharedStrings
            ? try workbookXML("xl/sharedStrings.xml", in: workbook).nodes(forXPath: "//*[local-name()='si']")
            : []
        var values: [String: String] = [:]
        for cell in cells {
            let address = try XCTUnwrap(cell.attribute(forName: "r")?.stringValue)
            let value = try cell.nodes(forXPath: "./*[local-name()='v']").first?.stringValue
            let type = cell.attribute(forName: "t")?.stringValue
            switch type {
            case "s":
                let index = try XCTUnwrap(value.flatMap(Int.init), address)
                values[address] = try XCTUnwrap(strings.indices.contains(index) ? strings[index].stringValue : nil, address)
            case "inlineStr":
                values[address] = try cell.nodes(forXPath: "./*[local-name()='is']").first?.stringValue
            default:
                values[address] = value
            }
            if address == "C5" {
                XCTAssertEqual(type, "d")
                XCTAssertEqual(value, "1952-11-06T00:00:00.000Z")
                XCTAssertNotNil(cell.attribute(forName: "s"), "The native date has a date display format")
                values[address] = "1952-11-06"
            }
        }
        let csvRows = [register.columns] + register.rows.map { row in register.columns.map { row[$0] ?? "" } }
        XCTAssertEqual(csvRows.map(\.count), [7, 7, 7, 7, 7])
        for (row, fields) in csvRows.enumerated() {
            for (column, value) in zip("ABCDEFG", fields) {
                let address = "\(column)\(row + 1)"
                XCTAssertEqual(values[address] ?? "", value, address)
            }
        }
    }

    private func workbookXML(_ member: String, in workbook: URL) throws -> XMLDocument {
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", workbook.path, member]
        let pipe = Pipe()
        unzip.standardOutput = pipe
        try unzip.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0, member)
        return try XMLDocument(data: bytes, options: [])
    }
}
