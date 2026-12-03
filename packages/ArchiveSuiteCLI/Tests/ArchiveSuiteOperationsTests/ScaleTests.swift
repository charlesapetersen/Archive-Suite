import ArchiveCore
import Darwin
import Foundation
import Testing
@testable import ArchiveSuiteOperations

struct ScaleTests {
    @Test func coldWarmAndIncrementalScratchIndex() throws {
        guard let raw = ProcessInfo.processInfo.environment["ARCHIVE_CLI_SCALE_FIXTURE_COUNT"] else { return }
        let count = try #require(Int(raw))
        try #require((1...102_000).contains(count))
        let fixture = try Fixture()
        let sample = try fixture.writePDF("Sample.pdf", text: "scale common text")
        try fixture.makeDirectory(fixture.archive.appendingPathComponent("Private"))
        _ = try fixture.writePDF("Private/Excluded.pdf", text: "excludedscaletoken")
        for number in 1..<count {
            let directory = fixture.archive.appendingPathComponent("Batch-\(number / 1000)")
            if number == 1 || number.isMultiple(of: 1000) { try fixture.makeDirectory(directory) }
            let target = directory.appendingPathComponent("Document-\(number).pdf")
            try FileManager.default.copyItem(at: sample, to: target)
        }
        let scope = try #require(fixture.configure([fixture.archiveGrant(excluded: ["Private"])]).first)
        let sourceBefore = try sourceState(fixture.archive)
        let database = fixture.cache.appendingPathComponent(scope.uuidString + ".sqlite3")
        let request: ReadRequest = .archiveSearch(scope: scope, query: "scale", tag: nil,
                                                 date: nil, container: nil, page: .init())
        let clock = ContinuousClock()
        let coldStart = clock.now
        let cold = try fixture.result(request)
        let coldTime = coldStart.duration(to: clock.now)
        let indexBefore = try Data(contentsOf: database)
        var coldInfo = stat()
        try #require(lstat(database.path, &coldInfo) == 0)
        let warmStart = clock.now
        let warm = try fixture.result(request)
        let warmTime = warmStart.duration(to: clock.now)
        #expect(try Data(contentsOf: database) == indexBefore)
        #expect(try sourceState(fixture.archive) == sourceBefore)
        let summary = try fixture.json(.archiveStats(scope: scope, breakdown: .dates, page: .init()))
        #expect(summary["total"] as? Int == count)
        let coldRows = try #require(try JSONSerialization.jsonObject(with: cold) as? [String: Any])
        let warmRows = try #require(try JSONSerialization.jsonObject(with: warm) as? [String: Any])
        #expect(coldRows["nextCursor"] as? String != nil || count <= 10)
        #expect((coldRows["rows"] as? NSArray)?.isEqual(warmRows["rows"]) == true)

        _ = try fixture.writePDF("Added.pdf", text: "scale addedscaletoken")
        let deltaStart = clock.now
        let added = try fixture.rows(.archiveSearch(scope: scope, query: "addedscaletoken", tag: nil,
                                                    date: nil, container: nil, page: .init()))
        let deltaTime = deltaStart.duration(to: clock.now)
        #expect(added.count == 1)
        var deltaInfo = stat()
        try #require(lstat(database.path, &deltaInfo) == 0)
        #expect(FileVersion(coldInfo).identity == FileVersion(deltaInfo).identity)

        // Time the production FTS lookup by itself after the end-to-end measurements.
        // In ordinary use this connection is opened only under the CLI's process lock.
        let storage = fixture.service.storage
        try storage.withLock {
            let index = try SearchIndex(database)
            let refs = try index.refs()
            #expect(refs.count == count + 1)
            for (term, expected) in [("addedscaletoken", 1), ("scale", count + 1), ("excludedscaletoken", 0)] {
                let start = clock.now
                let hits = try index.hits(term, allowed: refs)
                let elapsed = start.duration(to: clock.now)
                #expect(hits.count == expected)
                print("CLI scale FTS: \(hits.count) hits for \(term), \(elapsed)")
            }
        }
        #expect(try !fixture.cacheContains("excludedscaletoken"))
        print("CLI scale: \(count) scratch PDFs, cold \(coldTime), warm \(warmTime), one added PDF \(deltaTime), cold index \(indexBefore.count) bytes")
    }

    @Test func coldWarmAndIncrementalAdoptedScratchIndex() throws {
        guard let raw = ProcessInfo.processInfo.environment["ARCHIVE_CLI_SCALE_FIXTURE_COUNT"] else { return }
        let count = try #require(Int(raw))
        try #require((1...102_000).contains(count))
        let fixture = try Fixture()
        _ = try fixture.marker(fixture.archive)
        let identity = CataloguePDFIdentity(fileID: UUID(), contentRevision: UUID())
        let sample = try fixture.writePDF("Sample.pdf", text: "adopted scale common text", identity: identity)
        try fixture.writeCompanion(for: sample, identity: identity, title: "Adopted Scale Sample")
        for number in 1..<count {
            let directory = fixture.archive.appendingPathComponent("Batch-\(number / 1000)")
            if number == 1 || number.isMultiple(of: 1000) { try fixture.makeDirectory(directory) }
            let target = directory.appendingPathComponent("Document-\(number).pdf")
            try FileManager.default.copyItem(at: sample, to: target)
        }
        let scope = try #require(fixture.configure([fixture.archiveGrant(mode: "adopted")]).first)
        let memoryURL = fixture.service.storage.catalogueMemoryURL(scope)
        let request: ReadRequest = .archiveSearch(scope: scope, query: "adopted", tag: nil,
                                                 date: nil, container: nil, page: .init())
        let clock = ContinuousClock()
        let coldStart = clock.now
        _ = try fixture.result(request)
        let coldTime = coldStart.duration(to: clock.now)
        let memoryBefore = try Data(contentsOf: memoryURL)
        let warmStart = clock.now
        _ = try fixture.result(request)
        let warmTime = warmStart.duration(to: clock.now)
        let memoryAfter = try Data(contentsOf: memoryURL)
        #expect(memoryAfter.count == memoryBefore.count)
        #expect(warmTime < coldTime)
        print("CLI adopted scale: \(count) scratch PDFs, cold \(coldTime), warm \(warmTime), memory \(memoryBefore.count) bytes")
    }
}
