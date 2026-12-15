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

    func testFailedFileGuidanceFollowsWhenRetryIsAvailable() {
        let running = OCRFailurePresentation.retryHint(whileProcessing: true, canRetryFile: true)
        XCTAssertEqual(running, "Review failed files in OCR Failures after the reading pass.")
        XCTAssertEqual(running, OCRFailurePresentation.retryHint(whileProcessing: true, canRetryFile: false))
        XCTAssertEqual(OCRFailurePresentation.retryHint(whileProcessing: false, canRetryFile: true),
                       "Open this row to retry the file or adjust its rotation.")
        XCTAssertNil(OCRFailurePresentation.retryHint(whileProcessing: false, canRetryFile: false))
    }

    func testSingularAndPluralCopyForRetrySheetAndStatus() {
        XCTAssertEqual(
            OCRFailurePresentation.retrySummary(failedCount: 1),
            "1 file failed to produce OCR text. Choose a reader for the retry, or continue without retrying."
        )
        XCTAssertEqual(
            OCRFailurePresentation.retrySummary(failedCount: 3),
            "3 files failed to produce OCR text. Choose a reader for the retry, or continue without retrying."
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
