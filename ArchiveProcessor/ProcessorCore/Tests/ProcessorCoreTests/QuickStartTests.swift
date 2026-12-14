import ProcessorCore
import XCTest

final class QuickStartTests: XCTestCase {
    typealias Model = QuickStartDownloads.Model
    private let sizes: [Model: Double] = [.qwen9: 6, .qwenVL: 5.8, .lightOn: 5.2, .ovis: 1.7, .itemFields: 3.1]

    private func writing(_ languages: [String] = [], year: Double? = nil, kurrent: Bool = false,
                         fraktur: Bool = false, vertical: Bool = false, nonLatin: Bool = false) -> WritingProfile {
        WritingProfile(languages: languages, midpoint: year, kurrent: kurrent, fraktur: fraktur,
                       vertical: vertical, nonLatin: nonLatin)
    }

    private func plan(_ budget: Double, free: Double = 100, profile: WritingProfile? = nil,
                      installed: Set<Model> = [], offered: [Model: Double]? = nil) -> QuickStartDownloads {
        QuickStartDownloads(profile: profile ?? writing(), budgetGB: budget, availableGB: free,
                            softwareGB: installed.isEmpty ? 1.3 : 0, sizes: offered ?? sizes, installed: installed)
    }

    func testGeneralReaderAndBudgetEdges() {
        XCTAssertEqual(plan(8).downloads, [.qwen9])
        XCTAssertEqual(plan(8).requiredGB, 7.3)
        XCTAssertEqual(plan(7.3).reader, .qwen9)
        XCTAssertEqual(plan(7.1).reader, .qwenVL)
        XCTAssertEqual(plan(7).reader, .lightOn)
        XCTAssertEqual(plan(30, free: 6.5).reader, .lightOn)
        XCTAssertNil(plan(30, free: 6.49).reader)
        XCTAssertTrue(plan(5).downloads.isEmpty)
        XCTAssertTrue(plan(0).downloads.isEmpty)
    }

    func testMaximumIncludesBothAssistantsAndChargesRuntimeOnce() {
        let all = plan(24)
        XCTAssertEqual(all.downloads, [.qwen9, .qwenVL, .lightOn, .itemFields, .ovis])
        XCTAssertEqual(all.requiredGB, 23.1, accuracy: 0.0001)
    }

    func testHistoricalSamplesAndReaderPriority() {
        XCTAssertNil(writing(["en"], year: 1950).warning(for: .fastFree))
        XCTAssertEqual(writing(["de"], year: 1550).handSamples, ["L7", "L6"])
        XCTAssertEqual(writing(["nl", "es"], year: 1850).handSamples, ["L5"])
        XCTAssertEqual(writing(["de"], year: 1901).handSamples, [])
        XCTAssertEqual(plan(8, profile: writing(["de"], year: 1890)).reader, .lightOn)
        XCTAssertEqual(plan(8, profile: writing(["en"], year: 1890)).reader, .qwen9)
        XCTAssertEqual(plan(8, profile: writing(kurrent: true)).reader, .lightOn)
        XCTAssertEqual(plan(13, profile: writing(fraktur: true)).downloads, [.qwen9, .lightOn])
        XCTAssertTrue(writing(year: 1699).earlyPrint)
        XCTAssertFalse(writing(year: 1700).earlyPrint)
        XCTAssertNotNil(writing(fraktur: true).warning(for: .fastFree))
        XCTAssertNotNil(writing(["pt"], year: 1650).warning(for: .fastFree))
        XCTAssertNotNil(writing(vertical: true).warning(for: .fastFree))
        XCTAssertNotNil(writing(nonLatin: true).warning(for: .fastFree))
        XCTAssertEqual(plan(8, profile: writing(vertical: true)).reader, .qwenVL)
        XCTAssertEqual(plan(8, profile: writing(nonLatin: true)).reader, .qwenVL)
    }

    func testWarningsFollowTheUnsavedReaderChoice() throws {
        let profile = writing(vertical: true, nonLatin: true)
        let warning = try XCTUnwrap(profile.warning(for: .fastFree))
        XCTAssertTrue(warning.contains("Higher Accuracy on this Mac"))
        XCTAssertTrue(warning.contains("Cloud Reader"))
        XCTAssertFalse(warning.contains("Try a different reader"))
        XCTAssertFalse(try XCTUnwrap(profile.warning(for: .fastFree, offersLocalModels: false)).contains("Higher Accuracy"))
        for choice in [QuickStartChoice.higherAccuracyMac, .subscription, .cloudAPI] {
            for pages in [profile, writing(nonLatin: true), writing(fraktur: true)] {
                XCTAssertNil(pages.warning(for: choice))
            }
            XCTAssertEqual(profile.warning(for: .fastFree), warning)
        }
        XCTAssertNil(profile.warning(for: nil))
        XCTAssertNotNil(AdvisorWizard.verticalWarning(verticalText: true, usingBuiltInReader: true))
        XCTAssertNil(AdvisorWizard.verticalWarning(verticalText: true, usingBuiltInReader: false))
        XCTAssertNil(AdvisorWizard.verticalWarning(verticalText: false, usingBuiltInReader: true))
    }

    func testDownloadCopyFollowsThePlanWithoutNamingAModel() {
        for choice in [plan(8), plan(8, profile: writing(vertical: true)), plan(24), plan(7)] {
            XCTAssertTrue(choice.subtitle.contains("Downloads local models"))
            XCTAssertFalse(choice.subtitle.localizedCaseInsensitiveContains("Qwen"))
        }
        XCTAssertTrue(plan(0, installed: [.qwenVL]).subtitle.contains("already on this Mac"))
        XCTAssertTrue(plan(0).subtitle.contains("more disk space"))
    }

    func testReuseAndEligibility() {
        let reused = plan(0, free: 0, installed: [.qwenVL])
        XCTAssertEqual(reused.reader, .qwenVL)
        XCTAssertEqual(reused.requiredGB, 0)
        XCTAssertTrue(reused.downloads.isEmpty)
        XCTAssertEqual(plan(6, installed: [.qwenVL]).downloads, [.qwen9])
        XCTAssertTrue(plan(25, installed: Set(Model.allCases)).downloads.isEmpty)
        XCTAssertNil(plan(25, offered: [:]).reader)
        XCTAssertTrue(plan(25, offered: [.ovis: 1.7, .itemFields: 3.1]).downloads.isEmpty)
        XCTAssertEqual(plan(25, offered: [.qwen9: 6, .itemFields: 3.1]).downloads, [.qwen9])
    }

    func testEveryAllocationFitsBothLimitsAndStartsWithABatchReader() {
        for budget in 0...25 {
            for free in 0...25 {
                let selection = plan(Double(budget), free: Double(free))
                XCTAssertLessThanOrEqual(selection.requiredGB, Double(min(free, budget)))
                XCTAssertEqual(selection.reader, selection.downloads.first)
                XCTAssertEqual(Set(selection.downloads).count, selection.downloads.count)
                XCTAssertTrue(selection.reader?.canReadBatch ?? selection.downloads.isEmpty)
            }
        }
    }

    func testSequenceWaitsForEachDismissalAndDoesNotOfferKeysAgain() {
        var host = FirstLaunchOnboarding()
        var pending: FirstLaunchOnboarding.Sheet?
        for expected in [FirstLaunchOnboarding.Sheet.generalInterview, .advisor, .features] {
            let sheet = host.takeNextSheet(needsGeneralInterview: pending == nil, pending: pending, needsKeyWizard: true)
            XCTAssertEqual(sheet, expected)
            pending = sheet?.next
            XCTAssertNil(host.takeNextSheet(needsGeneralInterview: false, pending: pending, needsKeyWizard: true))
            host.sheetDidDismiss()
        }
        XCTAssertNil(pending)
        XCTAssertNil(host.takeNextSheet(needsGeneralInterview: false, needsKeyWizard: true))
        XCTAssertNil(host.takeNextSheet(needsGeneralInterview: true, needsKeyWizard: true))
    }

    func testResumeSkipsCompletedPartsAndDoesNotPromptExistingUsers() {
        for pending in [FirstLaunchOnboarding.Sheet.advisor, .features] {
            var host = FirstLaunchOnboarding()
            XCTAssertEqual(host.takeNextSheet(needsGeneralInterview: false, pending: pending, needsKeyWizard: false), pending)
            host.sheetDidDismiss()
            XCTAssertNil(host.takeNextSheet(needsGeneralInterview: false, pending: pending, needsKeyWizard: false))
        }
        var host = FirstLaunchOnboarding()
        XCTAssertNil(host.takeNextSheet(needsGeneralInterview: false, needsKeyWizard: false))
    }
}
