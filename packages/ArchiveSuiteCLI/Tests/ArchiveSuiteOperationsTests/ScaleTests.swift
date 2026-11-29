import ArchiveCore
import Foundation
import Testing
@testable import ArchiveSuiteOperations

struct ScaleTests {
    @Test func coldAndWarmScratchIndex() throws {
        guard let raw = ProcessInfo.processInfo.environment["ARCHIVE_CLI_SCALE_FIXTURE_COUNT"],
              let count = Int(raw), (1...102_000).contains(count) else { return }
        let fixture = try Fixture()
        let sample = try fixture.writePDF("Sample.pdf", text: "scale common text")
        for number in 1..<count {
            let directory = fixture.archive.appendingPathComponent("Batch-\(number / 1000)")
            if number == 1 || number.isMultiple(of: 1000) { try fixture.makeDirectory(directory) }
            let target = directory.appendingPathComponent("Document-\(number).pdf")
            try FileManager.default.copyItem(at: sample, to: target)
        }
        let scope = try #require(fixture.configure([fixture.archiveGrant()]).first)
        let request: ReadRequest = .archiveSearch(scope: scope, query: "scale", tag: nil,
                                                 date: nil, container: nil, page: .init())
        let clock = ContinuousClock()
        let coldStart = clock.now
        let cold = try fixture.result(request)
        let coldTime = coldStart.duration(to: clock.now)
        let warmStart = clock.now
        let warm = try fixture.result(request)
        let warmTime = warmStart.duration(to: clock.now)
        let summary = try fixture.json(.archiveStats(scope: scope, breakdown: .dates, page: .init()))
        #expect(summary["total"] as? Int == count)
        let coldRows = try #require(try JSONSerialization.jsonObject(with: cold) as? [String: Any])
        let warmRows = try #require(try JSONSerialization.jsonObject(with: warm) as? [String: Any])
        #expect(coldRows["nextCursor"] as? String != nil || count <= 10)
        #expect((coldRows["rows"] as? NSArray)?.isEqual(warmRows["rows"]) == true)
        print("CLI scale: \(count) scratch PDFs, cold \(coldTime), warm \(warmTime)")
    }
}
