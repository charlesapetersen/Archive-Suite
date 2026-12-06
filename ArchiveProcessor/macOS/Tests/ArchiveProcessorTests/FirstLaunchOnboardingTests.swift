#if DEBUG
import ProcessorCore
import XCTest

final class FirstLaunchOnboardingTests: XCTestCase {
    func testQuickStartOpensDirectlyWithoutStackedModals() {
        var onboarding = FirstLaunchOnboarding()
        XCTAssertEqual(onboarding.takeNextSheet(
            needsGeneralInterview: true, needsKeyWizard: true), .generalInterview)
        // While Quick Start is in flight, no second sheet can stack on top of it.
        XCTAssertNil(onboarding.takeNextSheet(
            needsGeneralInterview: false, needsKeyWizard: true))

        onboarding.sheetDidDismiss()
        // Quick Start already offered key setup, so dismissing it when hasSeenKeyOnboarding is true yields nil.
        XCTAssertNil(onboarding.takeNextSheet(
            needsGeneralInterview: false, needsKeyWizard: false))
    }

    func testKeyWizardShowsOnlyWhenQuickStartAlreadySeenAndNoKeyExists() {
        var onboarding = FirstLaunchOnboarding()
        XCTAssertEqual(onboarding.takeNextSheet(
            needsGeneralInterview: false, needsKeyWizard: true), .keyWizard)
        XCTAssertNil(onboarding.takeNextSheet(
            needsGeneralInterview: false, needsKeyWizard: true))

        onboarding.sheetDidDismiss()
        // Dismissing a sheet without completing it cannot immediately reopen it in the same session.
        XCTAssertNil(onboarding.takeNextSheet(
            needsGeneralInterview: false, needsKeyWizard: true))
    }
}
#endif
