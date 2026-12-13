import XCTest
import ArchiveCore
@testable import ArchiveReader

/// Mark Read and Unread work anywhere below the granted root, including original images; undo follows
/// a file within that root, and the status line says why a file was not changed.
/// Scratch files only.
@MainActor
final class ReadStateJPEGTreeTests: XCTestCase {

    private var savedLedgerURL: URL!
    private var ledgerRoot: URL!

    override func setUp() async throws {
        savedLedgerURL = AuditLedger.shared.fileURL
        ledgerRoot = FileManager.default.temporaryDirectory.appendingPathComponent("JPEGReadLedger-\(UUID())")
        AuditLedger.shared.fileURL = ledgerRoot.appendingPathComponent("audit-ledger.jsonl")
    }

    override func tearDown() async throws {
        AuditLedger.shared.fileURL = savedLedgerURL
        try? FileManager.default.removeItem(at: ledgerRoot)
    }

    private struct Fixture { let parent, pdf, jpeg, outside: URL }

    /// The granted root, with document, original and third-party folders below it.
    private func makeParent() throws -> Fixture {
        let parent = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ReadStateJPEGTreeTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }
        func file(_ folder: String, _ name: String) throws -> URL {
            let box = parent.appendingPathComponent(folder, isDirectory: true).appendingPathComponent("Box 1")
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            let url = box.appendingPathComponent(name)
            try Data("scratch \(name)".utf8).write(to: url)
            try setTags(["Unread", "Subject/Letters"], on: url)
            return url
        }
        return Fixture(parent: parent,
                       pdf: try file("Documents", "letter.pdf"),
                       jpeg: try file("Originals", "letter.jpg"),
                       outside: try file("Other", "stray.pdf"))
    }

    private func setTags(_ tags: [String], on url: URL) throws {
        try (URL(fileURLWithPath: url.path) as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    /// A fresh URL each time: a reused `URL` caches its resource values and would never see the write.
    private func tags(_ url: URL) throws -> [String] {
        try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
    }

    private func row(_ url: URL, in model: NavigationModel) throws -> ArchiveFile {
        try XCTUnwrap(model.library.files.first { $0.url.path == url.path }, "discovery lists \(url.lastPathComponent)")
    }

    private func select(_ urls: [URL], in model: NavigationModel) throws {
        model.recompute()
        let ids = Set(try urls.map { try row($0, in: model).id })
        model.selection = ids
        XCTAssertEqual(model.selectedFiles.count, urls.count, "precondition: the selection resolves")
    }

    func testMarkReadWritesAJPEGAndUndoReversesIt() throws {
        let fixture = try makeParent()
        let model = fixtureNavigationModel(pinnedTo: fixture.parent)
        try select([fixture.jpeg], in: model)

        model.mark(.read)

        XCTAssertEqual(Set(try tags(fixture.jpeg)), ["Read", "Subject/Letters"], "the JPEG's read state changed")
        XCTAssertEqual(model.statusMessage, "Marked 1 Read.")
        XCTAssertEqual(try row(fixture.jpeg, in: model).readState, .read, "the row shows the verified write")
        XCTAssertEqual(model.undoDepth, 1, "a JPEG mark is undoable like a PDF one")

        model.undoLast()
        XCTAssertEqual(Set(try tags(fixture.jpeg)), ["Unread", "Subject/Letters"])
        XCTAssertEqual(model.undoDepth, 0)
        XCTAssertEqual(model.redoDepth, 1, "and redoable")
        model.redoLast()
        XCTAssertEqual(Set(try tags(fixture.jpeg)), ["Read", "Subject/Letters"])
    }

    func testTheReadCellTogglesAJPEG() throws {
        let fixture = try makeParent()
        let model = fixtureNavigationModel(pinnedTo: fixture.parent)
        model.toggleReadState(for: try row(fixture.jpeg, in: model))
        XCTAssertEqual(Set(try tags(fixture.jpeg)), ["Read", "Subject/Letters"])
    }

    func testClearReadStateWorksOnAJPEG() throws {
        let fixture = try makeParent()
        let model = fixtureNavigationModel(pinnedTo: fixture.parent)
        model.clearReadState(for: try row(fixture.jpeg, in: model))
        XCTAssertEqual(try tags(fixture.jpeg), ["Subject/Letters"])
        model.undoLast()
        XCTAssertEqual(Set(try tags(fixture.jpeg)), ["Unread", "Subject/Letters"], "and its undo is allowed there")
    }

    /// Undo follows a moved file by bookmark while it stays below the granted root.
    func testASubjectUndoFollowsAFileWithinTheGrantedRoot() throws {
        let fixture = try makeParent()
        let model = fixtureNavigationModel(pinnedTo: fixture.parent)
        XCTAssertTrue(model.commitSubjectEdit(from: [], to: ["Moved"],
                                              for: try row(fixture.pdf, in: model)))
        XCTAssertTrue(try tags(fixture.pdf).contains("Moved"), "precondition: the subject was written")
        XCTAssertEqual(model.undoDepth, 1)

        let moved = fixture.jpeg.deletingLastPathComponent().appendingPathComponent("moved.pdf")
        try FileManager.default.moveItem(at: fixture.pdf, to: moved)
        model.undoLast()

        XCTAssertFalse(try tags(moved).contains("Moved"), "the moved file remains inside the granted root")
        XCTAssertEqual(model.statusMessage, "Undid 1 change in moved.pdf: Subjects: removed “Moved”.")
    }

    func testOtherTagChangesStayInsideTheGrantedRoot() throws {
        let fixture = try makeParent()
        let model = fixtureNavigationModel(pinnedTo: fixture.parent)
        let jpegRow = try row(fixture.jpeg, in: model)
        XCTAssertEqual(model.reverifyCacheRows([jpegRow]).outside, 0, "the original is inside the granted root")
        XCTAssertEqual(model.reverifyCacheRows([jpegRow], readState: true).files.count, 1)
        XCTAssertTrue(model.isInsideReadStateTree(fixture.outside))
        XCTAssertEqual(model.readStateRoots().count, 1, "the granted root is the only read-state boundary")
    }

    func testAMixedMarkSaysWhatHappenedToEachFile() throws {
        let fixture = try makeParent()
        let already = fixture.pdf.deletingLastPathComponent().appendingPathComponent("done.pdf")
        try Data("scratch done".utf8).write(to: already)
        try setTags(["Read"], on: already)
        let model = fixtureNavigationModel(pinnedTo: fixture.parent)
        try select([fixture.pdf, fixture.jpeg, fixture.outside, already], in: model)
        // A marker file: its read-state tag went away on disk after discovery. Mark Read never adds one
        // (Safety §10), so it is left alone and the status line says so.
        try setTags(["Subject/Letters"], on: fixture.pdf)

        model.mark(.read)

        XCTAssertEqual(try tags(fixture.pdf), ["Subject/Letters"], "no read-state tag was added")
        XCTAssertEqual(Set(try tags(fixture.jpeg)), ["Read", "Subject/Letters"])
        XCTAssertEqual(Set(try tags(fixture.outside)), ["Read", "Subject/Letters"], "all files below the granted root are writable")
        XCTAssertEqual(model.statusMessage,
                       "Marked 2 Read. 1 was already Read. 1 has no Read or Unread tag, so it was left alone.")
    }

    func testTheStatusLineWording() {
        typealias C = NavigationModel.MarkCounts
        XCTAssertEqual(NavigationModel.markStatus(.read, C(changed: 2)), "Marked 2 Read.")
        XCTAssertEqual(NavigationModel.markStatus(.read, C()), "Marked 0 Read.")
        XCTAssertEqual(NavigationModel.markStatus(.unread, C(noReadState: 3)),
                       "3 have no Read or Unread tag, so they were left alone.")
        XCTAssertEqual(NavigationModel.markStatus(.read, C(changed: 1, failed: 1)), "Marked 1; 1 could not update.")
        XCTAssertEqual(NavigationModel.markStatus(.unread, C(already: 2, outside: 2)),
                       "2 were already Unread. 2 are outside the folders whose tags Reader changes, "
                       + "so they were not changed.")
    }
}
