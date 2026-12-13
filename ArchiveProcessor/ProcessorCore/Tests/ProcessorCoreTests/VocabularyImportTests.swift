import ProcessorCore
import XCTest

final class VocabularyImportTests: XCTestCase {
    func testGeneratedVocabularyKeepsWholeTermsOrRefusesTheFile() {
        let count = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64
        let seed: UInt64 = 0x50C3_C501
        var state = seed
        let terms = ["Café", "Cafe\u{0301}", "同盟", "\u{0301}History", "a,b", #"he said "yes""#, "أرشيف"]
        let separators = ["\r\n", "\r", "\n"]
        for index in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let term = terms[Int((state >> 32) % UInt64(terms.count))]
            let separator = separators[Int((state >> 48) % UInt64(separators.count))]
            let escaped = term.replacingOccurrences(of: "\"", with: "\"\"")
            let csv = "\"\(escaped)\",,Labor\(separator)LABOR,\"Part\(separator)\(index)\""
            let result = VocabularyImport.importing(Data(csv.utf8), isCSV: true)
            let context = "seed \(seed), case \(index), \(csv.debugDescription)"
            guard case .tags(let tags) = result else {
                XCTFail("Well-formed vocabulary refused: \(context)")
                continue
            }
            XCTAssertEqual(tags.map { Array($0.utf8) },
                           [term, "Labor", "Part \(index)"].map { Array($0.utf8) }, context)

            for damaged in [Data(csv.dropLast().utf8), Data((csv + " x").utf8), Data(csv.utf8) + Data([0xFF])] {
                guard case .refused = VocabularyImport.importing(damaged, isCSV: true) else {
                    XCTFail("Damaged vocabulary imported: \(context), \(Array(damaged))")
                    continue
                }
            }
        }
    }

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

    // W49.proc-s223-verify: a file that gives no tags says why, and where, instead of leaving the sheet silent.
    func testRefusedImportSaysWhyAndWhere() {
        guard case .refused(let open) = VocabularyImport.importing(Data(#"Labor,"unfinished"#.utf8), isCSV: true) else {
            return XCTFail("an unclosed quote must be reported")
        }
        XCTAssertTrue(open.contains("line 1") && open.contains("never closed"), open)
        guard case .refused(let after) = VocabularyImport.importing(Data("Trade\nLabor,\"Trade\" junk".utf8), isCSV: true) else {
            return XCTFail("text after a closing quote must be reported")
        }
        XCTAssertTrue(after.contains("line 2") && after.contains("after a closing"), after)
        let quotedBreak = Data("\"Social\nHistory\",Labor\n\"open".utf8)
        guard case .refused(let later) = VocabularyImport.importing(quotedBreak, isCSV: true) else {
            return XCTFail("an unclosed quote after a quoted line break must be reported")
        }
        XCTAssertTrue(later.contains("line 3"), later)
        guard case .refused(let latin1) = VocabularyImport.importing(Data([0x43, 0x61, 0x66, 0xE9]), isCSV: true) else {
            return XCTFail("a file that is not UTF-8 must be reported")
        }
        XCTAssertTrue(latin1.contains("UTF-8"), latin1)
        guard case .refused(let empty) = VocabularyImport.importing(Data(" ,\n".utf8), isCSV: false) else {
            return XCTFail("a file with no tags must be reported")
        }
        XCTAssertTrue(empty.contains("no tags"), empty)
    }

    func testWellFormedImportGivesTheSameTagsAsBefore() {
        let csv = #""Washington, DC",Labor"#
        XCTAssertEqual(VocabularyImport.importing(Data(csv.utf8), isCSV: true), .tags(["Washington, DC", "Labor"]))
        XCTAssertEqual(VocabularyImport.importing(Data("Labor\nTrade".utf8), isCSV: false), .tags(["Labor", "Trade"]))
    }
}
