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
        XCTAssertNil(OCRFailurePresentation.retryHint(whileProcessing: true, canRetryFile: true))
        XCTAssertNil(OCRFailurePresentation.retryHint(whileProcessing: true, canRetryFile: false))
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

    func testPlainReasonsHideTokenCapsAndParserJargon() {
        let capped = OCRFailurePresentation.plainReason(
            errorCode: "length",
            errorMessage: "The reply was cut off at the token limit (read twice: the first reply reached the 4096-token cap; the second, with a repetition penalty, failed too)")
        XCTAssertFalse(capped.contains("4096"))
        XCTAssertFalse(capped.contains("token"))
        XCTAssertFalse(capped.contains("(length)"))
        let empty = OCRFailurePresentation.plainReason(errorCode: "unparsable", errorMessage: "anything")
        XCTAssertTrue(empty.contains("no text"))
        XCTAssertFalse(empty.contains("unparsable"))
        XCTAssertEqual(OCRFailurePresentation.plainReason(errorCode: "401", errorMessage: "The key was refused."),
                       "The key was refused.")
        XCTAssertTrue(OCRFailurePresentation.hasTechnicalDetails(errorCode: "length", errorMessage: "cut off at the token limit"))
        XCTAssertFalse(OCRFailurePresentation.hasTechnicalDetails(errorCode: "401", errorMessage: "The key was refused."))
    }
}
