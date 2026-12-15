import ProcessorCore
import XCTest

final class LocalAIPlanTests: XCTestCase {
    typealias Model = LocalAIPlan.Model
    typealias Feature = LocalAIPlan.Capability
    private let sizes: [Model: Int] = [.qwen9: 6000, .qwenVL: 5800, .lightOn: 5200, .ovis: 1700,
                                       .layout: 134, .segmenter: 2700, .publication: 3100, .gemma: 8000]

    private func plan(_ mb: Int, _ features: Set<Feature> = Set(Feature.allCases),
                      installed: Set<Model> = []) -> LocalAIPlan {
        LocalAIPlan(budgetMB: mb, enabled: features, sizes: sizes, installed: installed)
    }

    func testFinishReservesActiveDownloadsWithoutCountingThemAsInstalled() {
        let plan = LocalAIPlan(budgetMB: 10000, enabled: [.reading, .dates, .breaks],
                               sizes: sizes, installed: [.layout], downloading: [.qwenVL])
        XCTAssertEqual(plan.installedMB, 134)
        XCTAssertEqual(plan.selected, [.layout, .qwenVL, .segmenter])
        XCTAssertEqual(plan.downloads, [.segmenter])
        XCTAssertEqual(plan.downloadMB, 2700)
        let full = LocalAIPlan(budgetMB: 32000, enabled: [.reading, .dates],
                               sizes: sizes, installed: [], downloading: [.qwenVL, .publication])
        XCTAssertTrue(full.downloads.isEmpty)
    }

    func testProgressFromPreparationThroughLastMegabytes() {
        let preparing = LocalModelProgress(totalMB: 5800, fraction: nil)
        XCTAssertNil(preparing.fraction)
        XCTAssertEqual(preparing.remainingMB, 5800)
        XCTAssertEqual(LocalModelProgress(totalMB: 5800, fraction: 0.5).remainingMB, 2900)
        XCTAssertEqual(LocalModelProgress(totalMB: 5800, fraction: 0.99).remainingMB, 58)
        XCTAssertEqual(LocalModelProgress(totalMB: 134, fraction: 1.1).remainingMB, 0)
        XCTAssertEqual(LocalModelProgress(totalMB: 134, fraction: -1).remainingMB, 134)
    }

    func testCoverageBeforeOverlap() {
        XCTAssertEqual(plan(6000).downloads, [.layout, .qwenVL])
        XCTAssertEqual(plan(11734).downloads, [.layout, .qwenVL, .segmenter, .publication])
        XCTAssertEqual(plan(19734).downloads, [.layout, .qwenVL, .segmenter, .publication, .gemma])
        XCTAssertEqual(plan(32000).downloads, [.layout, .qwenVL, .segmenter, .publication, .gemma, .ovis, .lightOn])
        XCTAssertEqual(plan(32000, [.reading, .dates]).downloads, [.qwenVL, .publication])
        XCTAssertEqual(plan(32000, [.dates]).downloads, [.qwenVL, .publication])
        XCTAssertEqual(plan(32000, [.labels]).downloads, [.gemma])
        XCTAssertEqual(plan(32000, []).downloads, [])
        XCTAssertEqual(plan(32000, [.alternatives]).downloads, [])
    }

    func testReadingEdgesAndReuse() {
        XCTAssertEqual(plan(6000, [.reading]).downloads, [.qwen9])
        XCTAssertEqual(plan(5999, [.reading]).downloads, [.qwenVL])
        XCTAssertEqual(plan(5799, [.reading]).downloads, [.lightOn])
        XCTAssertEqual(plan(5199, [.reading]).downloads, [.ovis])
        XCTAssertTrue(plan(1699, [.reading]).downloads.isEmpty)
        XCTAssertEqual(plan(8900, [.reading, .dates], installed: [.qwenVL]).downloads, [.publication])
        XCTAssertEqual(plan(8900, [.reading, .dates], installed: [.qwenVL]).installedMB, 5800)
        XCTAssertEqual(plan(8900, [.reading, .dates], installed: [.qwenVL]).downloadMB, 3100)
        XCTAssertTrue(plan(8000, [.labels], installed: [.ovis]).downloads.isEmpty)
        XCTAssertEqual(plan(0, installed: [.gemma]).selected, [.gemma])
        XCTAssertTrue(plan(-1).downloads.isEmpty)
    }

    func testConditionalOffersAndIndependentTextPass() {
        XCTAssertTrue(plan(2699, [.breaks]).downloads.isEmpty)
        XCTAssertEqual(plan(2700, [.breaks]).downloads, [.segmenter])
        XCTAssertEqual(plan(10000).downloads, [.layout, .qwenVL, .segmenter])
        let reuse = plan(5800, [.breaks, .dates], installed: [.segmenter])
        XCTAssertEqual(reuse.installedMB, 2700)
        XCTAssertEqual(reuse.downloads, [.publication])
        XCTAssertEqual(reuse.downloadMB, 3100)
        XCTAssertTrue(LocalAIPlan(budgetMB: 32000, enabled: [.breaks], sizes: [:], installed: []).downloads.isEmpty)
        XCTAssertEqual(LocalAIPlan(budgetMB: 32000, enabled: Set(Feature.allCases),
                                   sizes: [.publication: 3100, .layout: 134], installed: []).downloads, [.layout, .publication])
        XCTAssertEqual(plan(3100, [.dates]).downloads, [.publication])
    }

    func testEveryPreferenceCombinationStaysInBudget() {
        for mask in 0..<(1 << Feature.allCases.count) {
            let enabled = Set(Feature.allCases.enumerated().compactMap { mask & (1 << $0.offset) == 0 ? nil : $0.element })
            for existing: Set<Model> in [[], [.segmenter], [.qwen9], [.ovis, .qwenVL, .layout]] {
                for budget in stride(from: 0, through: 32000, by: 500) {
                    let p = plan(budget, enabled, installed: existing)
                    XCTAssertLessThanOrEqual(p.downloadMB, max(0, budget - p.installedMB))
                    XCTAssertEqual(p.downloadMB, p.downloads.reduce(0) { $0 + sizes[$1]! })
                    XCTAssertEqual(p.selected.count, existing.count + p.downloads.count)
                    XCTAssertTrue(existing.isSubset(of: p.selected))
                    if !enabled.contains(.breaks) { XCTAssertFalse(p.downloads.contains(.segmenter)) }
                    if !enabled.contains(.labels) { XCTAssertFalse(p.downloads.contains(.gemma)) }
                    if !enabled.contains(.newspapers) { XCTAssertFalse(p.downloads.contains(.layout)) }
                    if !enabled.contains(.dates) { XCTAssertFalse(p.downloads.contains(.publication)) }
                }
            }
        }
    }
}
