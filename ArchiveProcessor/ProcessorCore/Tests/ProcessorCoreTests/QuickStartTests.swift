import ProcessorCore
import XCTest

final class QuickStartTests: XCTestCase {
    private func writing(_ languages: [String] = [], year: Double? = nil, kurrent: Bool = false,
                         fraktur: Bool = false, vertical: Bool = false, nonLatin: Bool = false,
                         scripts: Set<String> = []) -> WritingProfile {
        WritingProfile(languages: languages, midpoint: year, kurrent: kurrent, fraktur: fraktur,
                       vertical: vertical, nonLatin: nonLatin, scripts: scripts)
    }

    func testGeminiSubscriptionLanguageAndScriptRouting() {
        // Default / modern Latin / East-SE Asian / well-resourced print -> Helium Low
        XCTAssertEqual(writing().geminiSubscriptionRoute(), .helium)
        XCTAssertEqual(writing(["en"]).geminiSubscriptionRoute(mix: ["handwritten": 16, "printed": 28, "typewritten": 50]), .helium)
        XCTAssertEqual(writing(["ja"], vertical: true, nonLatin: true, scripts: ["japanese"]).geminiSubscriptionRoute(), .helium)
        XCTAssertEqual(writing(["zh"], nonLatin: true, scripts: ["chinese"]).geminiSubscriptionRoute(), .helium)
        XCTAssertEqual(writing(["my"], nonLatin: true, scripts: ["Mymr"]).geminiSubscriptionRoute(), .helium)
        XCTAssertEqual(writing(["ru"], nonLatin: true, scripts: ["cyrillic"]).geminiSubscriptionRoute(), .helium)
        XCTAssertEqual(writing(["en"]).geminiSubscriptionRoute(mix: ["forms": 100]), .helium)

        // Hebrew (by language, script, or stratum) -> Hydrogen Low
        XCTAssertEqual(writing(["he"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(["yi"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(nonLatin: true, scripts: ["hebrew"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing().geminiSubscriptionRoute(strata: ["N4": 50]), .hydrogen)

        // Multi-column tabular handwriting -> Hydrogen Low
        XCTAssertEqual(writing(["en"]).geminiSubscriptionRoute(mix: ["registers": 50, "printed": 50]), .hydrogen)
        XCTAssertEqual(writing(["en"]).geminiSubscriptionRoute(mix: ["forms": 50, "handwritten": 50]), .hydrogen)
        XCTAssertEqual(writing(["en"]).geminiSubscriptionRoute(mix: ["forms": 40, "mixed": 60]), .hydrogen)

        // Hard low-resource non-Latin scripts -> Hydrogen Low
        XCTAssertEqual(writing(["am"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(["chr"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(["hy"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(nonLatin: true, scripts: ["Ethi"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(nonLatin: true, scripts: ["Cher"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(nonLatin: true, scripts: ["Tibt"]).geminiSubscriptionRoute(), .hydrogen)
        XCTAssertEqual(writing(nonLatin: true, scripts: ["otherHistorical"]).geminiSubscriptionRoute(), .hydrogen)

        XCTAssertEqual(WritingProfile.GeminiSubscriptionRoute.paidAPIDefaultModelID, "gemini-4-hydrogen")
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
