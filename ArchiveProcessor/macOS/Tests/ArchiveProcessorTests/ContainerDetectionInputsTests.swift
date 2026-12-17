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

    /// W49.proc-s302-verify (S-303): a failed stage or unavailable reader must not persist empty readings.
    func testStageOutcomeRefusesPersistAndWarnsWhenStageThrowsOrReaderUnavailableOrFails() {
        let threw = ContainerDetectionInputs.StageOutcome.evaluate(
            candidateCount: 2, stageThrew: true, readerUnavailableCount: 0, failedReadCount: 0)
        XCTAssertFalse(threw.shouldPersistReadings)
        XCTAssertNotNil(threw.warningMessage)

        let unavailable = ContainerDetectionInputs.StageOutcome.evaluate(
            candidateCount: 2, stageThrew: false, readerUnavailableCount: 2, failedReadCount: 0)
        XCTAssertFalse(unavailable.shouldPersistReadings)
        XCTAssertNotNil(unavailable.warningMessage)

        let failed = ContainerDetectionInputs.StageOutcome.evaluate(
            candidateCount: 2, stageThrew: false, readerUnavailableCount: 0, failedReadCount: 1)
        XCTAssertFalse(failed.shouldPersistReadings)
        XCTAssertNotNil(failed.warningMessage)

        let cleanZero = ContainerDetectionInputs.StageOutcome.evaluate(
            candidateCount: 0, stageThrew: false, readerUnavailableCount: 0, failedReadCount: 0)
        XCTAssertTrue(cleanZero.shouldPersistReadings)
        XCTAssertNil(cleanZero.warningMessage)

        let cleanRead = ContainerDetectionInputs.StageOutcome.evaluate(
            candidateCount: 2, stageThrew: false, readerUnavailableCount: 0, failedReadCount: 0)
        XCTAssertTrue(cleanRead.shouldPersistReadings)
        XCTAssertNil(cleanRead.warningMessage)
    }
}
