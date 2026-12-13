import ArchiveCore
import Darwin
import Foundation
import XCTest

/// W50.rc3-bound-write: the shared approved-destination writer. The swap tests replace the chosen folder (or a folder
/// made inside it) in the instant before a write, which is the check-then-write class S-142…S-201 kept reopening.
final class ApprovedDirectoryTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApprovedDirectoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        // F_GETPATH reports `/private/var/…`; resolvingSymlinksInPath would strip `/private`.
        let real = try XCTUnwrap(realpath(scratch.path, nil))
        scratch = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        free(real)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func folder(_ name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func contents(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    func testOrdinaryWritesCreateNewEntriesAndNeverReplace() throws {
        let chosen = try folder("Chosen")
        let directory = try ApprovedDirectory(chosen)
        XCTAssertTrue(try directory.createFile(named: "a.txt", data: Data("one".utf8)))
        XCTAssertFalse(try directory.createFile(named: "a.txt", data: Data("two".utf8)))
        XCTAssertEqual(try String(contentsOf: chosen.appendingPathComponent("a.txt"), encoding: .utf8), "one")
        let made = try XCTUnwrap(try directory.makeDirectory(named: "Sub"))
        XCTAssertNil(try directory.makeDirectory(named: "Sub"))
        XCTAssertTrue(try made.createFile(named: "b.txt", data: Data("b".utf8)))
        let reused = try directory.subdirectory(named: "Sub")
        XCTAssertEqual(reused.identity, made.identity)
        XCTAssertEqual(made.url.path, chosen.appendingPathComponent("Sub").path)
        XCTAssertEqual(contents(chosen.appendingPathComponent("Sub")), ["b.txt"])
    }

    func testNamesThatAreNotOnePlainComponentAreRefused() throws {
        let directory = try ApprovedDirectory(try folder("Chosen"))
        for name in ["", ".", "..", "a/b", "../escape", "nul\0"] {
            XCTAssertThrowsError(try directory.createFile(named: name, data: Data())) {
                XCTAssertEqual($0 as? ApprovedDirectory.Failure, .invalidName, name)
            }
        }
    }

    func testFinalLinkFollowAndRefuse() throws {
        let real = try folder("Real")
        let link = scratch.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertEqual(try ApprovedDirectory(link, finalLink: .follow).currentPath()?.lastPathComponent, "Real")
        XCTAssertThrowsError(try ApprovedDirectory(link, finalLink: .refuse))
    }

    func testRecordedIdentityMustMatch() throws {
        let chosen = try folder("Chosen")
        let identity = try ApprovedDirectory(chosen).identity
        try FileManager.default.removeItem(at: chosen)
        _ = try folder("Chosen")
        XCTAssertThrowsError(try ApprovedDirectory(chosen, expected: identity)) {
            XCTAssertEqual($0 as? ApprovedDirectory.Failure, .changed)
        }
    }

    func testMakeDirectoryCreatesAndRemoveSelfRemovesOnlyItsHeldRoot() throws {
        let chosen = scratch.appendingPathComponent("Created", isDirectory: true)
        let directory = try XCTUnwrap(try ApprovedDirectory.makeDirectory(at: chosen))
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.path))
        XCTAssertTrue(try directory.createFile(named: "inside.txt", data: Data("keep".utf8)))

        directory.removeSelf()

        XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.path))
    }

    func testMakeDirectoryCleanupLeavesAReplacementAtTheChosenPath() throws {
        let chosen = scratch.appendingPathComponent("Created", isDirectory: true)
        let moved = scratch.appendingPathComponent("Moved", isDirectory: true)
        let replacement = Data("replacement".utf8)
        XCTAssertThrowsError(try ApprovedDirectory.makeDirectory(at: chosen, location: { _ in
            try? FileManager.default.moveItem(at: chosen, to: moved)
            try? FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
            try replacement.write(to: chosen.appendingPathComponent("keep.txt"))
            throw CocoaError(.fileWriteNoPermission)
        }))
        XCTAssertEqual(try Data(contentsOf: chosen.appendingPathComponent("keep.txt")), replacement)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    /// The chosen folder is renamed and another folder put at its path just before the write: nothing is written into
    /// either folder.
    func testChosenFolderSwappedBeforeWriteWritesNothing() throws {
        let chosen = try folder("Chosen")
        let moved = scratch.appendingPathComponent("Moved")
        let swap = SwapOnce {
            try? FileManager.default.moveItem(at: chosen, to: moved)
            try? FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)
        }
        let directory = try ApprovedDirectory(chosen, beforeMutation: { _ in swap.fire() })
        XCTAssertThrowsError(try directory.createFile(named: "a.txt", data: Data("x".utf8))) {
            XCTAssertEqual($0 as? ApprovedDirectory.Failure, .changed)
        }
        XCTAssertEqual(contents(chosen), [])
        XCTAssertEqual(contents(moved), [])
    }

    /// The same, with the chosen path replaced by a link into a protected folder: the location rule refuses it and
    /// nothing reaches the protected folder.
    func testChosenFolderLinkedIntoProtectedFolderWritesNothing() throws {
        let protected = try folder("Archive")
        let chosen = try folder("Chosen")
        let moved = scratch.appendingPathComponent("Moved")
        let protectedPath = protected.path
        let swap = SwapOnce {
            try? FileManager.default.moveItem(at: chosen, to: moved)
            try? FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: protected)
        }
        let directory = try ApprovedDirectory(chosen, location: { current in
            if current.path == protectedPath || current.path.hasPrefix(protectedPath + "/") {
                throw CocoaError(.fileWriteNoPermission)
            }
        }, beforeMutation: { _ in swap.fire() })
        XCTAssertThrowsError(try directory.makeDirectory(named: "Export"))
        XCTAssertEqual(contents(protected), [])
        XCTAssertEqual(contents(moved), [])
    }

    /// A folder moved into the protected folder (the held descriptor follows it) is refused by the location rule even
    /// when the chosen path is put back as a link to it.
    func testFolderMovedIntoProtectedFolderIsRefusedByLocation() throws {
        let protected = try folder("Archive")
        let chosen = try folder("Chosen")
        let protectedPath = protected.path
        let directory = try ApprovedDirectory(chosen, location: { current in
            if current.path.hasPrefix(protectedPath + "/") { throw CocoaError(.fileWriteNoPermission) }
        })
        let inside = protected.appendingPathComponent("Chosen")
        try FileManager.default.moveItem(at: chosen, to: inside)
        try FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: inside)
        XCTAssertThrowsError(try directory.createFile(named: "a.txt", data: Data()))
        XCTAssertEqual(contents(inside), [])
    }

    /// A folder made inside the chosen one is swapped before a nested write: refused, nothing written.
    func testNestedFolderSwappedBeforeWriteWritesNothing() throws {
        let chosen = try folder("Chosen")
        let directory = try ApprovedDirectory(chosen)
        let nested = try XCTUnwrap(try directory.makeDirectory(named: "Notes"))
        try FileManager.default.moveItem(at: chosen.appendingPathComponent("Notes"),
                                         to: chosen.appendingPathComponent("Old"))
        try FileManager.default.createDirectory(at: chosen.appendingPathComponent("Notes"),
                                                withIntermediateDirectories: false)
        XCTAssertThrowsError(try nested.createFile(named: "a.txt", data: Data())) {
            XCTAssertEqual($0 as? ApprovedDirectory.Failure, .changed)
        }
        XCTAssertEqual(contents(chosen.appendingPathComponent("Notes")), [])
        XCTAssertEqual(contents(chosen.appendingPathComponent("Old")), [])
    }

    func testHeldChildRefusesWhenItsParentPathIsReplaced() throws {
        let chosen = try folder("Chosen")
        let moved = scratch.appendingPathComponent("Moved")
        let directory = try ApprovedDirectory(chosen)
        let nested = try XCTUnwrap(try directory.makeDirectory(named: "Notes"))
        try FileManager.default.moveItem(at: chosen, to: moved)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: false)

        XCTAssertThrowsError(try nested.createFile(named: "a.txt", data: Data())) {
            XCTAssertEqual($0 as? ApprovedDirectory.Failure, .changed)
        }
        XCTAssertEqual(contents(moved.appendingPathComponent("Notes")), [])
        XCTAssertEqual(contents(chosen), [])
    }

    func testHeldChildRefusesWhenItsPathBecomesALink() throws {
        let chosen = try folder("Chosen")
        let directory = try ApprovedDirectory(chosen)
        let nested = try XCTUnwrap(try directory.makeDirectory(named: "Notes"))
        let moved = scratch.appendingPathComponent("Moved", isDirectory: true)
        try FileManager.default.moveItem(at: chosen.appendingPathComponent("Notes"), to: moved)
        try FileManager.default.createSymbolicLink(at: chosen.appendingPathComponent("Notes"),
                                                   withDestinationURL: moved)

        XCTAssertThrowsError(try nested.createFile(named: "a.txt", data: Data())) {
            XCTAssertEqual($0 as? ApprovedDirectory.Failure, .changed)
        }
        XCTAssertEqual(contents(moved), [])
    }

    func testChildRejectsASymbolicLink() throws {
        let chosen = try folder("Chosen")
        let target = try folder("Target")
        try FileManager.default.createSymbolicLink(at: chosen.appendingPathComponent("Link"),
                                                   withDestinationURL: target)
        let directory = try ApprovedDirectory(chosen)

        XCTAssertThrowsError(try directory.child(named: "Link"))
        XCTAssertEqual(contents(target), [])
    }

    func testRemoveSelfDoesNotFollowAReplacementLink() throws {
        let chosen = try folder("Chosen")
        let moved = scratch.appendingPathComponent("Moved", isDirectory: true)
        let directory = try ApprovedDirectory(chosen)
        XCTAssertTrue(try directory.createFile(named: "keep.txt", data: Data("keep".utf8)))
        try FileManager.default.moveItem(at: chosen, to: moved)
        try FileManager.default.createSymbolicLink(at: chosen, withDestinationURL: moved)

        directory.removeSelf()

        XCTAssertEqual(contents(moved), ["keep.txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.path))
    }

    func testOpenNewFileStreamsAndMoveExclusiveNeverReplaces() throws {
        let chosen = try folder("Chosen")
        let directory = try ApprovedDirectory(chosen)
        let stage = try XCTUnwrap(try directory.makeDirectory(named: ".stage", mode: 0o700))
        let file = try XCTUnwrap(try stage.openNewFile(named: "out.txt"))
        try ApprovedDirectory.writeAll(Data("streamed".utf8), to: file)
        close(file)
        XCTAssertNil(try stage.openNewFile(named: "out.txt"))
        XCTAssertTrue(try directory.createFile(named: "Taken", data: Data()))
        XCTAssertFalse(try directory.moveExclusive(".stage", expected: stage.identity, to: directory, as: "Taken"))
        XCTAssertTrue(try directory.moveExclusive(".stage", expected: stage.identity, to: directory, as: "Published"))
        XCTAssertEqual(try String(contentsOf: chosen.appendingPathComponent("Published/out.txt"), encoding: .utf8),
                       "streamed")
    }

    func testMoveExclusiveRefusesAnEntryThatIsNoLongerTheExpectedOne() throws {
        let chosen = try folder("Chosen")
        let directory = try ApprovedDirectory(chosen)
        let stage = try XCTUnwrap(try directory.makeDirectory(named: ".stage"))
        try FileManager.default.removeItem(at: chosen.appendingPathComponent(".stage"))
        try FileManager.default.createDirectory(at: chosen.appendingPathComponent(".stage"),
                                                withIntermediateDirectories: false)
        XCTAssertThrowsError(try directory.moveExclusive(".stage", expected: stage.identity, to: directory,
                                                         as: "Published"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.appendingPathComponent("Published").path))
    }

    func testRemoveTreeRemovesOnlyTheExpectedFolderAndNeverFollowsALink() throws {
        let chosen = try folder("Chosen")
        let outside = try folder("Outside")
        try Data("keep".utf8).write(to: outside.appendingPathComponent("keep.txt"))
        let directory = try ApprovedDirectory(chosen)
        let stage = try XCTUnwrap(try directory.makeDirectory(named: ".stage"))
        _ = try stage.createFile(named: "a", data: Data())
        try FileManager.default.createSymbolicLink(at: chosen.appendingPathComponent(".stage/link"),
                                                   withDestinationURL: outside)
        let other = try XCTUnwrap(try directory.makeDirectory(named: "Other"))
        directory.removeTree(".stage", expected: other.identity)
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.appendingPathComponent(".stage").path))
        directory.removeTree(".stage", expected: stage.identity)
        XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.appendingPathComponent(".stage").path))
        XCTAssertEqual(contents(outside), ["keep.txt"])
    }

    func testRemoveTreeDoesNotFollowALinkAtTheTreeEntry() throws {
        let chosen = try folder("Chosen")
        let target = try folder("Target")
        try Data("keep".utf8).write(to: target.appendingPathComponent("keep.txt"))
        let directory = try ApprovedDirectory(chosen)
        let targetIdentity = try ApprovedDirectory(target).identity
        try FileManager.default.createSymbolicLink(at: chosen.appendingPathComponent("Stage"),
                                                   withDestinationURL: target)

        directory.removeTree("Stage", expected: targetIdentity)

        XCTAssertEqual(contents(target), ["keep.txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.appendingPathComponent("Stage").path))
    }
}

/// Runs its action the first time only.
private final class SwapOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?

    init(_ action: @escaping () -> Void) { self.action = action }

    func fire() {
        lock.lock()
        let run = action
        action = nil
        lock.unlock()
        run?()
    }
}
