import ProcessorCore
import XCTest

final class WritingCatalogTests: XCTestCase {
    func testScriptSuggestionsNeverRestrictSearch() {
        XCTAssertEqual(WritingCatalog.typicalScripts(for: ["de", "ja"]), ["latin", "fraktur", "kurrent", "japanese"])
        XCTAssertTrue(WritingCatalog.typicalScripts(for: ["ota"]).contains("persianOttomanUrdu"))
        XCTAssertTrue(WritingCatalog.typicalScripts(for: ["custom-Local hand"]).isEmpty)
        XCTAssertTrue(WritingCatalog.script.results(for: "Tibetan").contains { $0.id == "Tibt" })
        XCTAssertTrue(WritingCatalog.language.measured.contains("ja"))
        XCTAssertFalse(WritingCatalog.language.measured.contains("custom-Japanese"))
    }

    func testWorldAndHistoricalNamesCodesAndAliases() {
        for catalog in [WritingCatalog.language, .script] {
            XCTAssertEqual(Set(catalog.entries.map(\.id)).count, catalog.entries.count)
            XCTAssertEqual(Set(catalog.entries.map(\.name)).count, catalog.entries.count)
            XCTAssertGreaterThan(catalog.entries.count, 100)
        }
        for (query, id) in [(" فارسی ", "fa"), ("GERMAN", "de"), ("中文", "zh"), ("Ancient Greek", "grc"),
                            ("Classical Chinese", "lzh"), ("Ottoman Turkish", "ota"), ("Swahili", "sw"),
                            ("Quechua", "qu"), ("Sanskrit", "sa"), ("Tamil", "ta")] {
            XCTAssertTrue(WritingCatalog.language.results(for: query).contains { $0.id == id }, query)
        }
        for (query, id) in [("fraktur", "fraktur"), ("Kuzushiji", "japanese"), ("Hanja", "korean"),
                            ("Otto", "persianOttomanUrdu"), ("ethiopic", "Ethi"), ("Tibetan", "Tibt"),
                            ("Brahmi", "Brah"), ("Cree", "Cans"), ("Cuneiform", "Xsux"),
                            ("Other historical script", "otherHistorical")] {
            XCTAssertTrue(WritingCatalog.script.results(for: query).contains { $0.id == id }, query)
        }
    }

    func testSelectionsRemainVisibleAndCustomNamesRoundTrip() throws {
        for catalog in [WritingCatalog.language, .script] {
            XCTAssertNil(catalog.choice(for: "  "))
            XCTAssertNil(catalog.choice(for: "one\ntwo"))
            let custom = try XCTUnwrap(catalog.choice(for: "  My archive: 甲  "))
            let selected = [custom.id, catalog.entries.last!.id]
            XCTAssertEqual(catalog.entry(custom.id)?.name, "My archive: 甲")
            XCTAssertEqual(catalog.results(for: "", selected: selected).prefix(2).map(\.id), selected)
            XCTAssertEqual(catalog.results(for: "甲", selected: selected), [custom])
            XCTAssertEqual(catalog.choice(for: "my archive: 甲", selected: selected), custom)
        }
        XCTAssertEqual(WritingCatalog.language.choice(for: " German ")?.id, "de")
        XCTAssertEqual(WritingCatalog.script.choice(for: "greek")?.id, "greek")
        XCTAssertEqual(WritingCatalog.script.choice(for: "Kuzushiji")?.id, "japanese")
        XCTAssertEqual(WritingCatalog.language.choice(for: "فارسی")?.id, "fa")
    }
}
