import ArchiveCore
import Darwin
import Foundation
import Testing
@testable import ArchiveSuiteOperations

struct W51ScaleAndCancelTests {
    @Test func desktopSelectionCanonicalizesTrailingSlashNFDAndCase() throws {
        let fixture = try Fixture()
        let archiveDir = fixture.archive.appendingPathComponent("Caf\u{00E9} Archive")
        try fixture.makeDirectory(archiveDir)
        let notesDir = fixture.dir.appendingPathComponent("Caf\u{00E9} Notes.archivenotes")
        try fixture.makeDirectory(notesDir)

        _ = try fixture.configure([
            ["kind": "archive", "path": archiveDir.path.precomposedStringWithCanonicalMapping,
             "mode": "legacy", "excluded": false, "excludePaths": []],
            ["kind": "notes", "path": notesDir.path.precomposedStringWithCanonicalMapping,
             "excluded": false, "excludePaths": []],
        ])
        let grants = try #require(try fixture.service.storage.withLock { try fixture.service.storage.load()?.grants })
        try #require(grants.count == 2)

        // Pass NFD + trailing slash + altered case into DesktopSelection.
        let nfdArchive = archiveDir.path.decomposedStringWithCanonicalMapping.uppercased() + "/"
        let nfdNotes = notesDir.path.decomposedStringWithCanonicalMapping.uppercased() + "/"
        let selection = try DesktopSelection(
            archives: [nfdArchive],
            notes: nfdNotes,
            exclusions: "[]",
            readOnly: "true"
        )
        #expect(selection.includes(grants[0]))
        #expect(selection.includes(grants[1]))
    }

    @Test func perScopeLockAllowsConcurrentReadsOnIndependentScopes() throws {
        let fixture = try Fixture()
        let secondArchive = fixture.dir.appendingPathComponent("SecondArchive")
        try fixture.makeDirectory(secondArchive)
        _ = try fixture.writePDF("First.pdf", text: "first scope document")
        let secondPDF = secondArchive.appendingPathComponent("Second.pdf")
        try FileManager.default.copyItem(at: fixture.archive.appendingPathComponent("First.pdf"), to: secondPDF)

        let scopes = try fixture.configure([
            fixture.archiveGrant(),
            ["kind": "archive", "path": secondArchive.path, "mode": "legacy", "excluded": false, "excludePaths": []],
        ])
        try #require(scopes.count == 2)
        let scopeA = scopes[0]
        let scopeB = scopes[1]

        // Hold scopeA's lock exclusively; scopeB must still succeed immediately without waiting 5s.
        let lockA = try fixture.service.storage.acquireScopeLock(scopeA)
        try withExtendedLifetime(lockA) {
            let start = ContinuousClock.now
            let rows = try fixture.rows(.archiveSearch(scope: scopeB, query: "first", tag: nil,
                                                       date: nil, container: nil, page: .init()))
            let elapsed = start.duration(to: .now)
            #expect(rows.count == 1)
            #expect(elapsed < .seconds(3))
        }
    }

    @Test func adoptedArchivePersistsCatalogueReadMemoryAcrossReads() throws {
        let fixture = try Fixture()
        _ = try fixture.marker(fixture.archive)
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let pdf = try fixture.writePDF("Adopted.pdf", text: "adopted corpus memory test", identity: identity)
        try fixture.writeCompanion(for: pdf, identity: identity, title: "Adopted Memory Title")
        let scope = try #require(fixture.configure([fixture.archiveGrant(mode: "adopted")]).first)
        let memoryURL = fixture.service.storage.catalogueMemoryURL(scope)
        #expect(!FileManager.default.fileExists(atPath: memoryURL.path))

        let first = try fixture.rows(.archiveSearch(scope: scope, query: "Adopted", tag: nil,
                                                    date: nil, container: nil, page: .init()))
        #expect(first.count == 1)
        #expect(FileManager.default.fileExists(atPath: memoryURL.path))
        let coldBytes = try Data(contentsOf: memoryURL)
        #expect(!coldBytes.isEmpty)

        let second = try fixture.rows(.archiveSearch(scope: scope, query: "Adopted", tag: nil,
                                                     date: nil, container: nil, page: .init()))
        #expect(second.count == 1)
        #expect(try Data(contentsOf: memoryURL) == coldBytes)
    }
}
