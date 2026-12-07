import ProcessorCore
import XCTest

final class VocabularyImportTests: XCTestCase {
    func testQuotedCommasAndDoubledQuotesStayInTheirTerms() {
        let csv = #""Washington, DC",Labor,"She said ""Hello, world""""#

        XCTAssertEqual(VocabularyImport.tags(from: csv, isCSV: true),
                       ["Washington, DC", "Labor", #"She said "Hello, world""#])
    }

    func testCSVTrimsFieldsAndKeepsFirstSpellingAcrossCRLFRecords() {
        let csv = "  \" Labor \" \t, ,Trade\r\nLABOR,\"\", trade,Finance\r\n"

        XCTAssertEqual(VocabularyImport.tags(from: csv, isCSV: true), ["Labor", "Trade", "Finance"])
    }

    func testQuotedLineBreakStaysWithinOneTerm() {
        let csv = "\"Social\r\nHistory\",Labor\nTrade"

        XCTAssertEqual(VocabularyImport.tags(from: csv, isCSV: true), ["Social History", "Labor", "Trade"])
    }

    func testUnquotedCSVRetainsOrderAndDropsBlanksAndDuplicates() {
        let csv = " Trade, ,Finance\nlabor,TRADE\rEducation,"

        XCTAssertEqual(VocabularyImport.tags(from: csv, isCSV: true), ["Trade", "Finance", "labor", "Education"])
    }

    func testCSVDelimitersStaySeparateFromLeadingCombiningMarks() {
        let csv = "Labor,\u{0301}History,\"\u{0301}Letters\""

        XCTAssertEqual(VocabularyImport.tags(from: csv, isCSV: true), ["Labor", "\u{0301}History", "\u{0301}Letters"])
    }

    func testPlainTextKeepsLiteralQuotesAndExistingSeparators() {
        let text = "\"Local History\"\r\n  Labor\nLABOR\nTrade,Finance\n\n"

        XCTAssertEqual(VocabularyImport.tags(from: text, isCSV: false),
                       [#""Local History""#, "Labor", "Trade", "Finance"])
    }

    func testMalformedQuotedFieldDoesNotProduceAPartialVocabulary() {
        XCTAssertTrue(VocabularyImport.tags(from: #"Labor,"unfinished"#, isCSV: true).isEmpty)
        XCTAssertTrue(VocabularyImport.tags(from: #"Labor,"Trade" junk"#, isCSV: true).isEmpty)
    }
}
