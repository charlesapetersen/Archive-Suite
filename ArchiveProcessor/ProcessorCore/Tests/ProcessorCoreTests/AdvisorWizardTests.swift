import Foundation
import ProcessorCore
import XCTest

final class AdvisorWizardTests: XCTestCase {
    func testStandaloneAndSetupUseTheSameOrderedQuestions() {
        XCTAssertEqual(AdvisorWizard.Step.allCases, [.writing, .material, .limits, .review, .connection, .features])
        XCTAssertEqual(AdvisorWizard.Step.allCases.map(\.number), [1, 1, 2, 3, 4, 5])
        var flow = AdvisorWizard()
        flow.back()
        for step in AdvisorWizard.Step.allCases {
            XCTAssertEqual(flow.step, step)
            XCTAssertNil(flow.advancedTab)
            XCTAssertEqual(flow.canFinish, step == .features)
            XCTAssertEqual(flow.canGoBack, step != .writing)
            flow.next()
        }
        XCTAssertEqual(flow.step, .features)
        for step in AdvisorWizard.Step.allCases.reversed() {
            XCTAssertEqual(flow.step, step)
            flow.back()
        }
        XCTAssertEqual(flow, AdvisorWizard())
    }

    func testAdvancedCanFinishAndRangeCannotLeakIntoTheInterview() {
        var flow = AdvisorWizard()
        for step in AdvisorWizard.Step.allCases {
            for tab in AdvisorWizard.AdvancedTab.allCases {
                flow.advancedTab = tab
                XCTAssertTrue(flow.canFinish)
                XCTAssertFalse(flow.canGoBack)
                flow.next()
                flow.back()
                flow.advancedTab = nil
                XCTAssertEqual(flow.step, step)
                XCTAssertEqual(flow.canFinish, step == .features)
            }
            flow.next()
        }
    }

    func testClosingAfterASaveNeverReportsAFalseCancellation() {
        XCTAssertEqual(AdvisorWizard.dismissal(launch: .standalone, alreadySaved: false), .cancelled)
        XCTAssertEqual(AdvisorWizard.dismissal(launch: .firstLaunch, alreadySaved: false), .skipped)
        for launch in [AdvisorWizard.Launch.standalone, .firstLaunch] {
            XCTAssertEqual(AdvisorWizard.dismissal(launch: launch, alreadySaved: true), .savedWithoutReader)
        }
    }

    func testPageEstimateRejectsInvalidOrOverflowingCounts() {
        for value in ["", "0", "-1", "1.5", "12 pages", String(Int.max)] {
            XCTAssertNil(AdvisorWizard.pages(value))
        }
        XCTAssertEqual(AdvisorWizard.pages(" 1 "), 1)
        XCTAssertEqual(AdvisorWizard.pages("102000"), 102000)
    }

    func testSampleSizeUsesAnIntegerCountOrPercentageOfTheWholeSelection() {
        XCTAssertEqual(AdvisorWizard.SampleSize.pages(2).count(in: 51), 2)
        XCTAssertEqual(AdvisorWizard.SampleSize.pages(80).count(in: 51), 51)
        XCTAssertEqual(AdvisorWizard.SampleSize.percent(10).count(in: 51), 6)
        XCTAssertEqual(AdvisorWizard.SampleSize.percent(0.1).count(in: 51), 1)
        XCTAssertEqual(AdvisorWizard.SampleSize.percent(100).count(in: 51), 51)
        XCTAssertEqual(AdvisorWizard.SampleSize.percent(10).count(in: 0), 0)
    }

    func testFractionalTimeAndPresets() {
        XCTAssertEqual(AdvisorWizard.hours("0,5", locale: Locale(identifier: "fr_FR")), 0.5)
        XCTAssertEqual(AdvisorWizard.hours("24"), 24)
        for invalid in ["0", "-1", "1e6", "", "3 hours", "nan"] {
            XCTAssertNil(AdvisorWizard.hours(invalid))
        }
    }

    func testSubscriptionBudgetAcceptsOnlyPercentagesFromZeroThroughOneHundred() {
        XCTAssertEqual(AdvisorWizard.subscriptionPercent("0"), 0)
        XCTAssertEqual(AdvisorWizard.subscriptionPercent("12,5", locale: Locale(identifier: "fr_FR")), 12.5)
        XCTAssertEqual(AdvisorWizard.subscriptionPercent("100"), 100)
        for input in ["", "-1", "100.01", "NaN", "20%"] {
            XCTAssertNil(AdvisorWizard.subscriptionPercent(input, locale: Locale(identifier: "en_US")))
        }
    }

    func testBudgetHonorsDecimalSeparatorAndRejectsAmbiguousAmounts() {
        let us = Locale(identifier: "en_US")
        let fr = Locale(identifier: "fr_FR")
        XCTAssertEqual(AdvisorWizard.dollars("0", locale: us), 0)
        XCTAssertEqual(AdvisorWizard.dollars(" 4.50 ", locale: us), 4.5)
        XCTAssertEqual(AdvisorWizard.dollars("4,50", locale: fr), 4.5)
        for value in ["", "-1", "4,50", "1,000", "1.000", "nan", "inf", "1e3", "1.2.3", "5."] {
            XCTAssertNil(AdvisorWizard.dollars(value, locale: us))
        }
    }
}
