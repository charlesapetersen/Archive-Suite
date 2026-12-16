import XCTest

final class ContainerDetectionInputsTests: XCTestCase {
    /// W50.beta2-proc-r5-gaps-before-r6: an OCR-failed sparse label photo still reaches container detection.
    func testOCRFailedPhotoStillReachesContainerDetection() {
        XCTAssertTrue(ContainerDetectionInputs.isOffered(ocrSucceededWithResult: false, ocrFailed: true))
        XCTAssertTrue(ContainerDetectionInputs.isOffered(ocrSucceededWithResult: true, ocrFailed: false))
    }

    func testPendingOrRemovedOrResultlessPhotosAreNotOffered() {
        XCTAssertFalse(ContainerDetectionInputs.isOffered(ocrSucceededWithResult: false, ocrFailed: false))
    }
}
