#if DEBUG
import ProcessorCore
import XCTest

final class FirstLaunchOnboardingTests: XCTestCase {
    func testKeychainExplanationWaitsForLocalStorageAlertToDismiss() {
        var onboarding = FirstLaunchOnboarding()
        var beforeNotice = onboarding
        XCTAssertNil(beforeNotice.takeNextSheet(
            needsKeychainExplanation: true, needsGeneralInterview: true, needsKeyWizard: false))
        XCTAssertTrue(onboarding.beginLocalStorageNotice())
        XCTAssertFalse(onboarding.beginLocalStorageNotice())
        XCTAssertNil(onboarding.takeNextSheet(
            needsKeychainExplanation: true, needsGeneralInterview: true, needsKeyWizard: false))

        onboarding.localStorageNoticeDidFinish()
        XCTAssertEqual(onboarding.takeNextSheet(
            needsKeychainExplanation: true, needsGeneralInterview: true, needsKeyWizard: false), .keychainExplanation)
        // “Got It” can update the preference before SwiftUI finishes dismissing the sheet.
        XCTAssertNil(onboarding.takeNextSheet(
            needsKeychainExplanation: false, needsGeneralInterview: true, needsKeyWizard: false))
        onboarding.sheetDidDismiss()
        XCTAssertEqual(onboarding.takeNextSheet(
            needsKeychainExplanation: false, needsGeneralInterview: true, needsKeyWizard: false), .generalInterview)
    }

    func testSkippedNoticeReleasesTheWizardAndLaterFilesEntryCanOfferTheExplanation() {
        var onboarding = FirstLaunchOnboarding()
        XCTAssertTrue(onboarding.beginLocalStorageNotice())
        // A previously acknowledged local-storage notice returns immediately.
        onboarding.localStorageNoticeDidFinish()
        XCTAssertEqual(onboarding.takeNextSheet(
            needsKeychainExplanation: false, needsGeneralInterview: false, needsKeyWizard: true), .keyWizard)
        XCTAssertNil(onboarding.takeNextSheet(
            needsKeychainExplanation: true, needsGeneralInterview: false, needsKeyWizard: true))

        onboarding.sheetDidDismiss()
        XCTAssertEqual(onboarding.takeNextSheet(
            needsKeychainExplanation: true, needsGeneralInterview: false, needsKeyWizard: true), .keychainExplanation)
        onboarding.sheetDidDismiss()
        // An interaction that dismisses a sheet without acknowledging it cannot immediately reopen it.
        XCTAssertNil(onboarding.takeNextSheet(
            needsKeychainExplanation: true, needsGeneralInterview: false, needsKeyWizard: true))
    }
}
#endif
