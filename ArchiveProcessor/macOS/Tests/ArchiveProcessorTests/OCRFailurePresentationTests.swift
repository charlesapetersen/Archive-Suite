import ProcessorCore
import XCTest

final class OCRFailurePresentationTests: XCTestCase {
    func testVisionGenericObjCErrorProducesHumanReadableMessage() {
        let raw = "The operation couldn’t be completed. (Foundation._GenericObjCError error 0.)"

        let accurate = OCRFailurePresentation.visionRequestErrorMessage(for: raw, usesFastRecognition: false)
        XCTAssertFalse(accurate.contains("_GenericObjCError"))
        XCTAssertFalse(accurate.contains("Foundation."))
        XCTAssertTrue(accurate.contains("Apple Vision"))
        XCTAssertTrue(accurate.contains("Fast recognition"))
        XCTAssertFalse(accurate.contains("Settings › Accounts"))

        let fast = OCRFailurePresentation.visionRequestErrorMessage(for: raw, usesFastRecognition: true)
        XCTAssertFalse(fast.contains("_GenericObjCError"))
        XCTAssertFalse(fast.contains("Fast recognition"))
        XCTAssertTrue(fast.contains("Settings › Processing"))
        XCTAssertFalse(fast.contains("Settings › Accounts"))
    }

    func testVisionSpecificMessageIsPreserved() {
        let message = OCRFailurePresentation.visionRequestErrorMessage(
            for: "The image dimensions are unsupported.",
            usesFastRecognition: false
        )
        XCTAssertEqual(message, "Apple Vision could not read this image: The image dimensions are unsupported.")
    }

    func testAppleVisionRemediationHintOmitsAccountsAndKeySuggestion() {
        let byCode = OCRFailurePresentation.providerRemediationHint(
            errorCode: "vision_request_failed",
            errorMessage: "Something failed"
        )
        XCTAssertFalse(byCode.contains("Settings › Accounts"))
        XCTAssertFalse(byCode.contains("key"))
        XCTAssertTrue(byCode.contains("Apple Vision"))

        let byMessage = OCRFailurePresentation.providerRemediationHint(
            errorCode: nil,
            errorMessage: "Apple Vision could not read this image on this Mac."
        )
        XCTAssertFalse(byMessage.contains("Settings › Accounts"))
        XCTAssertFalse(byMessage.contains("key"))

        let cloud = OCRFailurePresentation.providerRemediationHint(
            errorCode: "http_401",
            errorMessage: "Unauthorized"
        )
        XCTAssertTrue(cloud.contains("Settings › Accounts"))
        XCTAssertTrue(cloud.contains("key"))
    }

    func testSingularAndPluralCopyForRetrySheetAndStatus() {
        XCTAssertEqual(
            OCRFailurePresentation.retrySummary(failedCount: 1),
            "1 file failed to produce OCR text. Retry reuses the run's original backend, or continue without it."
        )
        XCTAssertEqual(
            OCRFailurePresentation.retrySummary(failedCount: 3),
            "3 files failed to produce OCR text. Retry reuses the run's original backend, or continue without them."
        )
        XCTAssertEqual(OCRFailurePresentation.retryButtonTitle(failedCount: 1), "Retry 1 File")
        XCTAssertEqual(OCRFailurePresentation.retryButtonTitle(failedCount: 2), "Retry 2 Files")
        XCTAssertEqual(
            OCRFailurePresentation.statusFailedSummary(failedCount: 1),
            "1 file failed OCR. Review and retry or continue."
        )
        XCTAssertEqual(
            OCRFailurePresentation.statusFailedSummary(failedCount: 4),
            "4 files failed OCR. Review and retry or continue."
        )
    }
}
