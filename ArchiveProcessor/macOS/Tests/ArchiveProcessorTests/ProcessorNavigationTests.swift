import XCTest
import ProcessorCore

final class ProcessorNavigationTests: XCTestCase {
    typealias Shortcut = ProcessorNavigationShortcut

    func testKeyEquivalentsAreUniqueAndLeaveExistingCommandsAlone() {
        for shortcut in Shortcut.allCases {
            XCTAssertEqual(Shortcut.match(key: shortcut.key, modifiers: shortcut.modifiers, editingText: false),
                           shortcut)
        }
        let reserved: [(Character, Shortcut.Modifiers)] = [
            ("r", .command), (".", .command), ("p", [.option, .command]), ("o", .command),
            ("o", [.shift, .command]), ("i", [.shift, .command]), (",", .command),
            ("[", []), ("]", []), ("1", []), ("2", []), ("\t", []), ("\t", .shift),
            (" ", [.control, .option]), ("f", [.command, .control]),
        ]
        for (key, modifiers) in reserved {
            XCTAssertNil(Shortcut.match(key: key, modifiers: modifiers, editingText: false))
        }
    }

    func testNavigationDoesNotConsumeTextEditingOrRepeatedRemoval() {
        for shortcut in [Shortcut.remove, .preview, .find, .nextItem, .previousItem, .nextControlTab, .extendNextItem] {
            XCTAssertNil(Shortcut.match(key: shortcut.key, modifiers: shortcut.modifiers, editingText: true))
        }
        XCTAssertEqual(Shortcut.match(key: "\u{1b}", modifiers: [], editingText: true), .escape)
        XCTAssertNil(Shortcut.match(key: "\u{7f}", modifiers: .command, editingText: false, isRepeat: true))
        XCTAssertEqual(Shortcut.match(key: "]", modifiers: .command, editingText: false, isRepeat: true), .nextItem)
    }

    func testModifiedBracketsAndControlTabRouteToSectionCommands() {
        XCTAssertEqual(Shortcut.match(key: "}", modifiers: [.command, .shift], editingText: false), .nextSection)
        XCTAssertEqual(Shortcut.match(key: "{", modifiers: [.command, .shift], editingText: false), .previousSection)
        XCTAssertEqual(Shortcut.match(key: "\t", modifiers: .control, editingText: false)?.action, .nextSection)
        XCTAssertEqual(Shortcut.match(key: "\t", modifiers: [.control, .shift], editingText: false)?.action, .previousSection)
        XCTAssertEqual(Shortcut.match(key: "\u{8}", modifiers: .command, editingText: false)?.action, .remove)
        XCTAssertEqual(Shortcut.match(key: "\u{f701}", modifiers: .shift, editingText: false)?.action, .extendNextItem)
        XCTAssertTrue(Shortcut.extendNextItem.requiresContentFocus)
    }

    func testTraversalFollowsVisibleOrderAndWrapsOnlyForSections() {
        let files = ["first", "third", "fourth"]
        XCTAssertEqual(ProcessorNavigation.neighbor(in: files, from: nil, by: 1), "first")
        XCTAssertEqual(ProcessorNavigation.neighbor(in: files, from: nil, by: -1), "fourth")
        XCTAssertEqual(ProcessorNavigation.neighbor(in: files, from: "first", by: 1), "third")
        XCTAssertEqual(ProcessorNavigation.neighbor(in: files, from: "filtered", by: 1), "first")
        XCTAssertNil(ProcessorNavigation.neighbor(in: files, from: "first", by: -1))
        XCTAssertNil(ProcessorNavigation.neighbor(in: files, from: "fourth", by: 1))
        XCTAssertNil(ProcessorNavigation.neighbor(in: [String](), from: nil, by: 1, wrapping: true))
        XCTAssertEqual(ProcessorNavigation.neighbor(in: files, from: "first", by: -1, wrapping: true), "fourth")
        XCTAssertEqual(ProcessorNavigation.neighbor(in: files, from: "fourth", by: 1, wrapping: true), "first")
    }

    func testQueuedPhotoRemovalKeepsGroupBoundaries() {
        let starts = [true, false, false, true, true, false, false]
        XCTAssertEqual(ProcessorNavigation.retainedBoundaries(starts, keeping: [1, 2, 5, 6]), [true, false, true, false])
        XCTAssertEqual(ProcessorNavigation.retainedBoundaries(starts, keeping: [0, 3, 4]), [true, true, true])
        XCTAssertEqual(ProcessorNavigation.retainedBoundaries(starts, keeping: []), [])
    }
}
