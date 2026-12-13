import Darwin
import XCTest
@testable import ArchiveReader

final class OutsideInputFilenameTests: XCTestCase {
    func testGeneratedNamesPreserveByteIdentityAndRespectExportLimit() throws {
        let count = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64
        let seed: UInt64 = 0x50C3_0152
        var state = seed
        print("Reader outside-input iterations: \(count)")
        let budget = Int(NAME_MAX) - ".pdf.archivesuite.json".utf8.count
        let tokens = ["史料", "ש", "ملف", "📚", "A"]
        for index in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let token = tokens[Int((state >> 32) % UInt64(tokens.count))]
            let prefix = "Box \(index) " + String(repeating: token, count: 1 + index % 15)
            let composed = prefix + "Café"
            let decomposed = prefix + "Cafe\u{0301}"
            let context = "seed \(seed), case \(index), \(composed.debugDescription)"
            XCTAssertEqual(composed, decomposed, context)
            XCTAssertNotEqual(UTF8Key(composed), UTF8Key(decomposed), context)
            let cache = CollationRanks()
            let ranks = try XCTUnwrap(cache.ranks(for: [[composed, decomposed]]).first, context)
            XCTAssertEqual(cache.count, 2, context)
            XCTAssertEqual(ranks.count, 2, context)
            let first = try XCTUnwrap(ranks.first, context)
            let second = try XCTUnwrap(ranks.last, context)
            // Finder-style collation can order two byte spellings even when Swift String compares them equal.
            let ordering: ComparisonResult = first == second ? .orderedSame
                : (first < second ? .orderedAscending : .orderedDescending)
            XCTAssertEqual(ordering, composed.localizedStandardCompare(decomposed), context)

            let name = decomposed + String(repeating: "a", count: budget - decomposed.utf8.count)
            XCTAssertTrue(SegmentExportDestination.validName(name), context)
            XCTAssertFalse(SegmentExportDestination.validName(name + "b"), context)
        }
    }
}
