import SQLite3
import XCTest
@testable import ArchiveCore

final class ArchiveSearchTokenizerTests: XCTestCase {
    func testOriginalByteRangesAndHistoricalPhraseAlternatives() throws {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &connection), SQLITE_OK)
        let db = try XCTUnwrap(connection)
        defer { sqlite3_close(db) }
        let tokenizer = ArchiveSearchTokenizer()
        XCTAssertEqual(tokenizer.register(on: db), SQLITE_OK, String(cString: sqlite3_errmsg(db)))

        let original = "記録京都 𠮷野。北 京 東。京｜半角ｶﾞｸ 한글｜الْقَاهِرَةُ סֵפֶר Ἀθῆναι И\u{306}ошкар Mu\u{308}ller ſchrieb ivstice Æon"
        let sql = """
            CREATE VIRTUAL TABLE docs USING fts5(body, tokenize='\(ArchiveSearchTokenizer.name)');
            INSERT INTO docs VALUES ('\(original)');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        func snippet(_ expression: String, historical: Bool = false) throws -> String? {
            var stmt: OpaquePointer?
            let sql = "SELECT highlight(docs, 0, '[', ']') FROM docs WHERE docs MATCH ?;"
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            XCTAssertEqual(sqlite3_bind_text(stmt, 1, expression, -1, transient), SQLITE_OK)
            let rc = tokenizer.withHistoricalSpelling(historical) { sqlite3_step(stmt) }
            guard rc != SQLITE_DONE else { return nil }
            XCTAssertEqual(rc, SQLITE_ROW)
            return try XCTUnwrap(sqlite3_column_text(stmt, 0)).withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }

        let literals = [
            ("京都", "京都"), ("都", "都"), ("𠮷", "𠮷"), ("ガク", "ｶﾞｸ"), ("한글", "한글"),
            ("الْقَاهِرَةُ", "الْقَاهِرَةُ"),
            ("סֵפֶר", "סֵפֶר"), ("Ἀθῆναι", "Ἀθῆναι"), ("Йошкар", "И\u{306}ошкар"),
        ]
        for (query, source) in literals {
            guard let marked = try snippet("\"\(query)\"") else {
                func keys(_ text: String) -> [String] {
                    var result: [String] = []
                    ArchiveSearchTokenizer.scan(text, historical: false) { keys, _ in
                        result.append(keys.standard)
                        return true
                    }
                    return result
                }
                XCTFail("No match for \(query). Query keys \(keys(query)), source keys \(keys(source)).")
                continue
            }
            let expected = original.replacingOccurrences(of: source, with: "[\(source)]")
            XCTAssertEqual(Array(marked.utf8), Array(expected.utf8), query)
        }
        for (query, source) in [("القاهرة", "الْقَاهِرَةُ"), ("ספר", "סֵפֶר"), ("αθηναι", "Ἀθῆναι"),
                                ("Mueller schrieb justice", "Mu\u{308}ller ſchrieb ivstice")] {
            XCTAssertNil(try snippet("\"\(query)\""), query)
            let marked = try XCTUnwrap(snippet("\"\(query)\"", historical: true), query)
            XCTAssertEqual(Array(marked.utf8),
                           Array(original.replacingOccurrences(of: source, with: "[\(source)]").utf8), query)
        }
        XCTAssertTrue(try XCTUnwrap(snippet("\"Muell\"*", historical: true)).contains("[Mu\u{308}ller]"))
        XCTAssertNotNil(try snippet("\"Muller\"", historical: true), "The opt-in adds matches to standard search.")
        XCTAssertNil(try snippet("\"justice\""), "Folding mode is scoped to one query.")
        XCTAssertNil(try snippet("\"都記\""), "CJK phrase order still matters.")
        XCTAssertNil(try snippet("\"東京\""), "CJK phrases cannot bridge punctuation.")
        XCTAssertNil(try snippet("\"北京\""), "CJK phrases cannot bridge spaces.")
    }

    func testHistoricalEquivalencesInBothDirections() throws {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &connection), SQLITE_OK)
        let db = try XCTUnwrap(connection)
        defer { sqlite3_close(db) }
        let tokenizer = ArchiveSearchTokenizer()
        XCTAssertEqual(tokenizer.register(on: db), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        let pairs = [
            ("ſchrift", "schrift"), ("Häuser", "Haeuser"), ("Goethe", "Göthe"),
            ("Müller", "Mueller"), ("Straße", "Strasse"), ("vnto", "unto"), ("justice", "iustice"),
        ]
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE VIRTUAL TABLE docs USING fts5(body, tokenize='\(ArchiveSearchTokenizer.name)');
            """, nil, nil, nil), SQLITE_OK)

        for (first, second) in pairs {
            for (source, query) in [(first, second), (second, first)] {
                XCTAssertEqual(sqlite3_exec(db, "DELETE FROM docs; INSERT INTO docs VALUES ('\(source)');",
                                            nil, nil, nil), SQLITE_OK)
                var stmt: OpaquePointer?
                XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT body FROM docs WHERE docs MATCH '\"\(query)\"';",
                                               -1, &stmt, nil), SQLITE_OK)
                defer { sqlite3_finalize(stmt) }
                XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE, "\(source) / \(query)")
                sqlite3_reset(stmt)
                XCTAssertEqual(tokenizer.withHistoricalSpelling(true) { sqlite3_step(stmt) },
                               SQLITE_ROW, "\(source) / \(query)")
            }
        }
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO docs(docs) VALUES ('integrity-check');", nil, nil, nil), SQLITE_OK)
    }
}
