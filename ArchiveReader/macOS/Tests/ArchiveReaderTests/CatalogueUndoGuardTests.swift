import XCTest
import ArchiveCore
@testable import ArchiveReader

/// W49.reader-catalogue-undo-guard: in Catalogue Mode an adopted root's edits go to its companions, so the Finder-tag
/// ledger's Undo and Redo must not be offered or run there. Switching the mode on after a Finder-tag change left
/// that change's undo armed, and ⌘Z or the toolbar Undo wrote the inverse onto the PDF's Finder tags while the
/// catalogue list hid it. Scratch files only.
@MainActor
final class CatalogueUndoGuardTests: XCTestCase {
    private var root: URL!
    private var savedLedger: URL!
    private var ledger: AuditLedger { .shared }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogueUndo-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        savedLedger = ledger.fileURL
        ledger.fileURL = root.appendingPathComponent("history.jsonl")
    }

    override func tearDown() async throws {
        ledger.fileURL = savedLedger
        try? FileManager.default.removeItem(at: root)
    }

    private func tags(_ url: URL) throws -> [String] {
        try XCTUnwrap(TagReading.read(URL(fileURLWithPath: url.path)).tagNames).sorted()
    }

    func testCatalogueModeNeitherOffersNorRunsFinderTagUndoOrRedo() throws {
        let archive = root.appendingPathComponent("archive")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let pdf = archive.appendingPathComponent("Letter.pdf")
        try Data("scratch data".utf8).write(to: pdf)
        try (pdf as NSURL).setResourceValue(["Unread"], forKey: .tagNamesKey)
        _ = try TagWriter.apply(TagDelta(add: ["First"]), to: pdf)
        _ = try TagWriter.apply(TagDelta(add: ["Second"]), to: pdf)

        let defaults = fixtureDefaults()
        let indexer = ContentIndexer(url: root.appendingPathComponent("index.sqlite"))
        let navigation = NavigationModel(defaults: defaults, indexer: indexer)
        defer { navigation.library.start(scope: nil) }
        XCTAssertNil(navigation.rootStore.setRoot(archive))
        navigation.setCatalogueMode(false)
        navigation.undoLast()
        XCTAssertEqual(try tags(pdf), ["First", "Unread"], "the Finder-tag undo works outside Catalogue Mode")
        XCTAssertEqual(navigation.undoDepth, 1)
        XCTAssertEqual(navigation.redoDepth, 1)

        let staleUndo = try XCTUnwrap(navigation.undoGroups.last)
        navigation.setCatalogueMode(true)
        XCTAssertTrue(navigation.library.usesCatalogue)
        // A step read before the switch is refused by the reversal itself, not only by the empty history.
        navigation.reverse(staleUndo, redo: false, then: nil)
        XCTAssertEqual(try tags(pdf), ["First", "Unread"], "a stale undo step writes no Finder tag")
        XCTAssertEqual(navigation.undoDepth, 0, "switching to Catalogue Mode drops the Finder-tag undo at once")
        XCTAssertEqual(navigation.redoDepth, 0)
        let route = ReaderUndoRoute(nav: navigation, doc: nil, docTags: nil, windowUndo: nil)
        XCTAssertFalse(route.tagCanUndo)
        XCTAssertFalse(route.tagCanRedo)
        XCTAssertNotEqual(route.nextUndo(tag: navigation.knownUndoDate), .tag)
        XCTAssertNotEqual(route.nextRedo(tag: navigation.knownRedoDate), .tag)
        // Each step checked alone: an undo and a redo that both ran would cancel out.
        let steps: [(String, @MainActor () -> Void)] = [
            ("toolbar Undo", { route.undo() }), ("toolbar Redo", { route.redo() }),
            ("undoLast", { navigation.undoLast() }), ("redoLast", { navigation.redoLast() }),
        ]
        for (name, step) in steps {
            step()
            XCTAssertEqual(try tags(pdf), ["First", "Unread"], "\(name) writes no Finder tag in Catalogue Mode")
        }
        XCTAssertTrue(navigation.nextUndoFileNames().isEmpty)
        XCTAssertTrue(navigation.nextRedoFileNames().isEmpty)

        navigation.setCatalogueMode(false)
        XCTAssertEqual(navigation.undoDepth, 1, "the ledger history returns with Finder-tag mode")
        XCTAssertEqual(navigation.redoDepth, 1)
        navigation.redoLast()
        XCTAssertEqual(try tags(pdf), ["First", "Second", "Unread"])
    }
}
