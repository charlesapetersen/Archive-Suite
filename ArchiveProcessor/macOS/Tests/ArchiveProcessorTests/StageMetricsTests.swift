#if DEBUG
import Foundation
import XCTest

final class StageMetricsTests: XCTestCase {
    func testStageChangesKeepCountsSeparateAndDoNotSplitProgressUpdates() throws {
        let metrics = StageMetrics(inputs: 2)
        metrics.transition(to: "reading")
        metrics.call("reader")
        metrics.transition(to: "reading")
        metrics.call("reader")
        metrics.transition(to: "tagging")
        metrics.call("image")
        metrics.call("text")
        metrics.transition(to: "reading")
        metrics.call("reader")
        metrics.transition(to: nil)
        metrics.transition(to: nil)
        let rows = metrics.lines.map { $0.components(separatedBy: " | ") }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.prefix(3), ["reading", "reader×3", "3"])
        XCTAssertEqual(rows.last?.prefix(3), ["tagging", "image×1, text×1", "2"])
        for row in rows {
            XCTAssertEqual(row.count, 8)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(Double(row[3])), 0)
            XCTAssertGreaterThan(try XCTUnwrap(Int(row[4])), 0)
            XCTAssertEqual(row[5], "0")
            XCTAssertEqual(try XCTUnwrap(Double(row[6])), try XCTUnwrap(Double(row[3])) / 2, accuracy: 0.004)
            XCTAssertEqual(row[7], "0")
        }
    }

    @MainActor func testConcurrentChildrenRecordOnlyTheirOwnRun() async {
        let run = StageMetrics()
        let other = StageMetrics()
        run.transition(to: "tagging")
        other.transition(to: "reading")
        await StageMetrics.$current.withValue(run) {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<50 { group.addTask { StageMetrics.current?.call("reader") } }
            }
        }
        run.transition(to: nil)
        other.transition(to: nil)
        XCTAssertTrue(run.lines.first?.contains("reader×50 | 50") == true)
        XCTAssertTrue(other.lines.first?.contains(" | - | 0 | ") == true)
        XCTAssertNil(StageMetrics.current)
    }

    func testScratchExclusionDoesNotFollowLinkOrMoveWithVerifiedOutput() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let scratch = root.appendingPathComponent("scratch")
        let output = root.appendingPathComponent("output")
        let link = root.appendingPathComponent("link")
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: output, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: link, withDestinationURL: output)
        func excluded(_ url: URL) throws -> Bool {
            try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        }
        let original = try excluded(output)
        ProcessorScratch.excludeFromBackup(link)
        ProcessorScratch.excludeFromBackup(scratch)
        XCTAssertTrue(try excluded(scratch))
        XCTAssertEqual(try excluded(output), original)
        let staged = scratch.appendingPathComponent("result")
        let final = output.appendingPathComponent("result")
        try Data([1]).write(to: staged)
        try manager.moveItem(at: staged, to: final)
        XCTAssertFalse(try excluded(final))
    }
}
#endif
