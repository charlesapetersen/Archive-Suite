import ProcessorCore
import XCTest

final class QuickStartTests: XCTestCase {
    private func writing(_ languages: [String] = [], year: Double? = nil, kurrent: Bool = false,
                         fraktur: Bool = false, vertical: Bool = false, nonLatin: Bool = false) -> WritingProfile {
        WritingProfile(languages: languages, midpoint: year, kurrent: kurrent, fraktur: fraktur,
                       vertical: vertical, nonLatin: nonLatin)
    }

    func testHistoricalSamplesAndReaderPriority() {
        XCTAssertEqual(writing(["de"], year: 1550).handSamples, ["L7", "L6"])
        XCTAssertEqual(writing(["nl", "es"], year: 1850).handSamples, ["L5"])
        XCTAssertEqual(writing(["de"], year: 1901).handSamples, [])
        XCTAssertTrue(writing(year: 1699).earlyPrint)
        XCTAssertFalse(writing(year: 1700).earlyPrint)
        let all = LocalAIPlan(budgetMB: 24000, enabled: [.reading, .alternatives],
                              sizes: [.qwen9: 6000, .qwenVL: 5800, .lightOn: 5200], installed: [])
        for profile in [writing(kurrent: true), writing(["de"], year: 1890)] {
            XCTAssertEqual(profile.batchReader(in: all, installed: [], handwritten: false), .lightOn)
        }
        for profile in [writing(vertical: true), writing(nonLatin: true)] {
            XCTAssertEqual(profile.batchReader(in: all, installed: [], handwritten: false), .qwenVL)
        }
        XCTAssertEqual(writing().batchReader(in: all, installed: [], handwritten: false), .qwen9)
        XCTAssertEqual(writing().batchReader(in: all, installed: [], handwritten: true), .lightOn)
    }

    func testReaderUsesTheDisplayedBudgetAndReusesInstalledModels() {
        for gb in 0...25 {
            let plan = LocalAIPlan(budgetMB: gb * 1000, enabled: [.reading, .alternatives, .breaks],
                                   sizes: [.qwen9: 6000, .qwenVL: 5800, .ovis: 1700, .segmenter: 2700], installed: [])
            XCTAssertLessThanOrEqual(plan.downloadMB, gb * 1000)
            let reader = writing().batchReader(in: plan, installed: [], handwritten: true)
            XCTAssertEqual(reader != nil, plan.selected.contains(where: \.batchReader))
            if let reader { XCTAssertTrue(plan.selected.contains(reader) && reader.batchReader) }
        }
        let installed = LocalAIPlan(budgetMB: 0, enabled: [], sizes: [:], installed: [.qwenVL])
        XCTAssertEqual(writing().batchReader(in: installed, installed: [.qwenVL], handwritten: false), .qwenVL)
    }

    func testWizardOfferedOnceAcrossWindows() {
        var host = FirstLaunchOnboarding()
        XCTAssertEqual(host.takeNextSheet(needsGeneralInterview: true, needsKeyWizard: true), .generalInterview)
        XCTAssertNil(host.takeNextSheet(needsGeneralInterview: true, needsKeyWizard: true))
        host.sheetDidDismiss()
        XCTAssertNil(host.takeNextSheet(needsGeneralInterview: false, needsKeyWizard: true))
    }
}
