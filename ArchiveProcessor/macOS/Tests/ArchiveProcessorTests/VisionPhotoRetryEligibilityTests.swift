import ProcessorCore
import XCTest

final class VisionPhotoRetryEligibilityTests: XCTestCase {
    private func needsRereading(confidence: Double? = 0.99, text: String? = "Vision text",
                                errorMessage: String? = nil, errorCode: String? = nil,
                                hasSecondReader: Bool = false, isImported: Bool = false,
                                hasNewspaperLayout: Bool = false) -> Bool {
        VisionPhotoRetryEligibility.needsRereading(
            confidence: confidence, text: text, errorMessage: errorMessage, errorCode: errorCode,
            hasSecondReader: hasSecondReader, isImported: isImported, hasNewspaperLayout: hasNewspaperLayout)
    }

    func testVisionConfidenceIncludesBothEndsOfTheRetryRange() {
        let cutoff = 0.995
        XCTAssertTrue(needsRereading(confidence: 0))
        XCTAssertTrue(needsRereading(confidence: cutoff.nextDown))
        XCTAssertTrue(needsRereading(confidence: cutoff))
        XCTAssertFalse(needsRereading(confidence: cutoff.nextUp))
        XCTAssertFalse(needsRereading(confidence: -0.01))
        XCTAssertFalse(needsRereading(confidence: nil))
        XCTAssertFalse(needsRereading(confidence: .nan))
    }

    func testOnlyUsableOriginalReadingsQualify() {
        XCTAssertTrue(needsRereading(text: " \n Vision text \t"))
        XCTAssertFalse(needsRereading(text: nil))
        XCTAssertFalse(needsRereading(text: " \n\t"))
        XCTAssertFalse(needsRereading(errorMessage: "Read failed"))
        XCTAssertFalse(needsRereading(errorCode: "503"))
        XCTAssertFalse(needsRereading(hasSecondReader: true))
        XCTAssertFalse(needsRereading(isImported: true))
        XCTAssertFalse(needsRereading(hasNewspaperLayout: true))
    }

    func testOnlyPrintedAndTypewrittenPhotographsQualify() {
        for kind in PageKindName.allCases {
            let expected = kind == .printed || kind == .typewritten
            XCTAssertEqual(VisionPhotoRetryEligibility.eligible(kind: kind, photographed: true,
                                                                 confidence: 0.95, minimumConfidence: 0.8),
                           expected, "Photographed \(kind)")
            XCTAssertFalse(VisionPhotoRetryEligibility.eligible(kind: kind, photographed: false,
                                                                 confidence: 0.95, minimumConfidence: 0.8),
                           "Scanned \(kind)")
        }
    }

    func testPageKindConfidenceMustMeetTheRoutingFloor() {
        let floor = 0.8
        XCTAssertTrue(VisionPhotoRetryEligibility.eligible(kind: .printed, photographed: true,
                                                            confidence: floor, minimumConfidence: floor))
        XCTAssertFalse(VisionPhotoRetryEligibility.eligible(kind: .printed, photographed: true,
                                                             confidence: floor.nextDown, minimumConfidence: floor))
    }

    func testRunSummaryOnlyReportsFailedRereadsAndUsesThePageCount() {
        XCTAssertEqual(VisionPhotoRetryNotice.runSummarySuffix(failedPages: 0), "")
        XCTAssertEqual(VisionPhotoRetryNotice.runSummarySuffix(failedPages: 1),
                       " Optional Ovis photo reread failed on 1 page; kept Apple Vision text.")
        XCTAssertEqual(VisionPhotoRetryNotice.runSummarySuffix(failedPages: 2),
                       " Optional Ovis photo reread failed on 2 pages; kept Apple Vision text.")
    }
}
