import Testing
import Foundation
@testable import ArchiveNotes
@testable import ArchiveNotesCore

/// S-296 (`W50.rc3-fresh-s296-verify`): launching against a fresh (empty) index when
/// `organization.json` is present on disk but undecodable (corrupt JSON, unsupported schema
/// version, truncated file) must never overwrite `organization.json` with an empty three-folder
/// graph. `load` must throw and fall back to read-only mode without writing to disk or SQLite.
///
/// Controls: a valid file adopts into a fresh index; a populated-index reload keeps its graph
/// and leaves an unreadable file alone; a missing file still seeds the system folders and writes.
@Suite("Unreadable organization.json preserved on fresh index launch (S-296)")
@MainActor
struct OrganizationUnreadableMirrorLaunchTests {

    private struct SeededStore {
        let dir: URL
        let root: URL
        let mirrorURL: URL
        let indexAURL: URL
        let budgetID: UUID
        let noteID: UUID
        let validBytes: Data
    }

    /// Populates a scratch library under index A with a `Budget` folder and one placement,
    /// flushes `organization.json`, and closes index A.
    private func makeSeededStore() async throws -> SeededStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrgUnreadableLaunch-\(UUID().uuidString)", isDirectory: true)
        let root = dir.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let indexAURL = dir.appendingPathComponent("indexA.sqlite3")
        let indexA = NotesIndex(url: indexAURL)
        try await indexA.open()
        let orgA = OrganizationStore(index: indexA, mirrorDebounce: .milliseconds(1))
        try await orgA.load(storeRoot: root)
        let budget = try await orgA.createFolder(name: "Budget")
        let noteID = UUID()
        try await orgA.addMembership(item: noteID, folder: budget.id)
        await orgA.flushPendingMirror()
        await indexA.close()

        let mirrorURL = root.appendingPathComponent("organization.json")
        let validBytes = try Data(contentsOf: mirrorURL)
        try #require(OrganizationFile.load(from: root)?.folders.contains { $0.id == budget.id } == true)
        return SeededStore(dir: dir, root: root, mirrorURL: mirrorURL, indexAURL: indexAURL,
                           budgetID: budget.id, noteID: noteID, validBytes: validBytes)
    }

    @Test("corrupt JSON in organization.json is never replaced by an empty graph on fresh-index launch")
    func corruptJSONSurvivesFreshIndexLaunch() async throws {
        let seeded = try await makeSeededStore()
        defer { try? FileManager.default.removeItem(at: seeded.dir) }

        let corruptBytes = Data("{ not json".utf8)
        try corruptBytes.write(to: seeded.mirrorURL, options: .atomic)

        let indexB = NotesIndex(url: seeded.dir.appendingPathComponent("indexB.sqlite3"))
        try await indexB.open()
        defer { Task { await indexB.close() } }
        let orgB = OrganizationStore(index: indexB, mirrorDebounce: .milliseconds(1))

        await #expect(throws: OrganizationError.unreadableMirror) {
            try await orgB.load(storeRoot: seeded.root)
        }
        await orgB.flushPendingMirror()

        #expect(orgB.isReadOnlyMirror, "load must fall back to read-only mirror mode")
        #expect(try await indexB.allFolders().isEmpty, "fresh index must not be seeded with an empty graph")
        #expect(try Data(contentsOf: seeded.mirrorURL) == corruptBytes,
                "original unreadable organization.json bytes must survive byte-for-byte")
    }

    @Test("unsupported schema version in organization.json is never replaced on fresh-index launch")
    func unsupportedSchemaSurvivesFreshIndexLaunch() async throws {
        let seeded = try await makeSeededStore()
        defer { try? FileManager.default.removeItem(at: seeded.dir) }

        let originalJSON = try #require(String(data: seeded.validBytes, encoding: .utf8))
        let futureJSON = originalJSON.replacingOccurrences(of: "\"schema\" : 1", with: "\"schema\" : 2")
            .replacingOccurrences(of: "\"schema\":1", with: "\"schema\":2")
        try #require(futureJSON != originalJSON, "precondition: bumped schema version to 2")
        let futureBytes = Data(futureJSON.utf8)
        try futureBytes.write(to: seeded.mirrorURL, options: .atomic)
        try #require(OrganizationFile.load(from: seeded.root) == nil, "precondition: schema 2 is undecodable")

        let indexB = NotesIndex(url: seeded.dir.appendingPathComponent("indexB.sqlite3"))
        try await indexB.open()
        defer { Task { await indexB.close() } }
        let orgB = OrganizationStore(index: indexB, mirrorDebounce: .milliseconds(1))

        await #expect(throws: OrganizationError.unreadableMirror) {
            try await orgB.load(storeRoot: seeded.root)
        }
        await orgB.flushPendingMirror()

        #expect(orgB.isReadOnlyMirror, "load must fall back to read-only mirror mode")
        #expect(try await indexB.allFolders().isEmpty, "fresh index must not be seeded with an empty graph")
        #expect(try Data(contentsOf: seeded.mirrorURL) == futureBytes,
                "schema-2 organization.json bytes must survive byte-for-byte")
    }

    // MARK: - Controls

    @Test("control: a valid organization.json adopts normally into a fresh index")
    func validMirrorAdoptsIntoFreshIndex() async throws {
        let seeded = try await makeSeededStore()
        defer { try? FileManager.default.removeItem(at: seeded.dir) }

        let indexB = NotesIndex(url: seeded.dir.appendingPathComponent("indexB.sqlite3"))
        try await indexB.open()
        defer { Task { await indexB.close() } }
        let orgB = OrganizationStore(index: indexB, mirrorDebounce: .milliseconds(1))

        try await orgB.load(storeRoot: seeded.root)
        await orgB.flushPendingMirror()

        #expect(!orgB.isReadOnlyMirror)
        #expect(orgB.folders.contains { $0.id == seeded.budgetID })
        #expect(orgB.foldersContaining(item: seeded.noteID) == [seeded.budgetID])
        #expect(try Data(contentsOf: seeded.mirrorURL) == seeded.validBytes)
    }

    @Test("control: a missing organization.json seeds the system folders and writes the mirror")
    func missingMirrorSeedsSystemFolders() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrgMissingSeed-\(UUID().uuidString)", isDirectory: true)
        let root = dir.appendingPathComponent("Library.archivenotes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let index = NotesIndex(url: dir.appendingPathComponent("index.sqlite3"))
        try await index.open()
        defer { Task { await index.close() } }
        let org = OrganizationStore(index: index, mirrorDebounce: .milliseconds(1))

        try await org.load(storeRoot: root)
        await org.flushPendingMirror()

        #expect(!org.isReadOnlyMirror)
        let mirrorURL = root.appendingPathComponent("organization.json")
        #expect(FileManager.default.fileExists(atPath: mirrorURL.path))
        let loaded = try #require(OrganizationFile.load(from: root))
        #expect(loaded.folders.count == 3)
    }

    @Test("control: a populated index reload leaves an unreadable organization.json alone and keeps its graph")
    func populatedIndexReloadKeepsGraphWhenMirrorUnreadable() async throws {
        let seeded = try await makeSeededStore()
        defer { try? FileManager.default.removeItem(at: seeded.dir) }

        let indexA = NotesIndex(url: seeded.indexAURL)
        try await indexA.open()
        defer { Task { await indexA.close() } }
        let orgA = OrganizationStore(index: indexA, mirrorDebounce: .milliseconds(1))
        try await orgA.load(storeRoot: seeded.root)
        await orgA.flushPendingMirror()

        let corruptBytes = Data("{ not json".utf8)
        try corruptBytes.write(to: seeded.mirrorURL, options: .atomic)

        #expect(try await orgA.reloadFromMirrorIfChanged() == .unchanged)
        #expect(orgA.folders.contains { $0.id == seeded.budgetID })
        #expect(orgA.foldersContaining(item: seeded.noteID) == [seeded.budgetID])
        #expect(try Data(contentsOf: seeded.mirrorURL) == corruptBytes)
    }
}
