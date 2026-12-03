import Foundation
import ProcessorCore
import XCTest

final class CollectionFolderMatcherTests: XCTestCase {
    func testExactAndCaseInsensitiveMatching() {
        let root = URL(fileURLWithPath: "/tmp/archive-test-root", isDirectory: true)
        let british = root.appendingPathComponent("British Files", isDirectory: true)
        let other = root.appendingPathComponent("Other", isDirectory: true)
        let folders = [british, other]

        XCTAssertEqual(CollectionFolderMatcher.existingCollection(named: "British Files", in: folders, ignoringCase: true), british)
        XCTAssertEqual(CollectionFolderMatcher.existingCollection(named: "British Files", in: folders, ignoringCase: false), british)
        XCTAssertEqual(CollectionFolderMatcher.existingCollection(named: "british files", in: folders, ignoringCase: true), british)
        XCTAssertNil(CollectionFolderMatcher.existingCollection(named: "british files", in: folders, ignoringCase: false))
        XCTAssertNil(CollectionFolderMatcher.existingCollection(named: "British", in: folders, ignoringCase: true))
        XCTAssertNil(CollectionFolderMatcher.existingCollection(named: "", in: folders, ignoringCase: true))
    }

    func testExactMatchWinsOverEarlierCaseInsensitiveMatch() {
        let root = URL(fileURLWithPath: "/tmp/archive-test-root", isDirectory: true)
        let lower = root.appendingPathComponent("notes", isDirectory: true)
        let title = root.appendingPathComponent("Notes", isDirectory: true)
        XCTAssertEqual(
            CollectionFolderMatcher.existingCollection(named: "Notes", in: [lower, title], ignoringCase: true),
            title
        )
    }
}
