import Foundation
import XCTest
@testable import ArchiveCore

final class MigrationDestinationTests: XCTestCase {
    func testOutputLockAndDescriptorTraversalRefuseAliasesAndSourceNesting() throws {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent("Source")
        let originals = scratch.appendingPathComponent("Originals")
        let state = scratch.appendingPathComponent("State")
        for directory in [source, originals, state] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let inventory = try MigrationInventory.scan(source: source.path, originals: originals.path)
        let open: (URL) throws -> MigrationDestination = { path in
            try MigrationDestination(path.path, state: state.path, inventory: inventory, create: true)
        }

        for directory in [source, originals, state] {
            let nested = directory.appendingPathComponent("Derived")
            XCTAssertThrowsError(try open(nested))
            XCTAssertFalse(fm.fileExists(atPath: nested.path))
        }
        let link = scratch.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try open(link))
        XCTAssertThrowsError(try open(link.appendingPathComponent("Derived")))

        let root = scratch.appendingPathComponent("Derived")
        let output = try open(root)
        XCTAssertThrowsError(try open(root))
        try output.withDirectory(["Box 12"], create: true) { folder in
            XCTAssertEqual(try MigrationFiles.entries(in: folder.descriptor), [])
        }
        try output.withDirectory { folder in
            let names = try MigrationFiles.entries(in: folder.descriptor)
            XCTAssertEqual(names.count, 2)
            XCTAssertTrue(names.contains("Box 12"))
            XCTAssertEqual(try MigrationFiles.entries(in: folder.descriptor), names)
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("Trap"), withDestinationURL: source)
        XCTAssertThrowsError(try output.withDirectory(["Trap", "Derived"], create: true) { _ in })
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: source.path), [])
    }
}
