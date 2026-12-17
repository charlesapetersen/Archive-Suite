import Foundation

/// Which job states can take an early box or folder classification after page OCR completes.
/// A sparse marker can retain its classification even if its page transcription failed.
enum ContainerDetectionInputs {
    static func isOffered(ocrSucceededWithResult: Bool, ocrFailed: Bool) -> Bool {
        ocrSucceededWithResult || ocrFailed
    }

    /// Decision record for `OCRProcessor.prepareLocalContainerLabels` (W49.proc-s302-verify / S-303).
    /// When the Gemma stage throws, has no available reader, or fails to read any uncached candidate,
    /// `shouldPersistReadings` is false so `savedPostOCRProgress.detectedContainerLabels` stays `nil`
    /// (allowing resume to retry and filing to use its normal label-read fallback) and `warningMessage`
    /// explains why labels were not pre-read.
    struct StageOutcome: Equatable, Sendable {
        let shouldPersistReadings: Bool
        let warningMessage: String?

        static func evaluate(
            candidateCount: Int,
            stageThrew: Bool,
            readerUnavailableCount: Int,
            failedReadCount: Int
        ) -> StageOutcome {
            if stageThrew {
                return StageOutcome(
                    shouldPersistReadings: false,
                    warningMessage: "The box and folder label reader could not start; labels were not pre-read."
                )
            }
            if candidateCount == 0 {
                return StageOutcome(shouldPersistReadings: true, warningMessage: nil)
            }
            if readerUnavailableCount > 0 {
                return StageOutcome(
                    shouldPersistReadings: false,
                    warningMessage: "The local box and folder label reader is not available; labels were not pre-read."
                )
            }
            if failedReadCount > 0 {
                return StageOutcome(
                    shouldPersistReadings: false,
                    warningMessage: "The box and folder label reader could not read \(failedReadCount) photo\(failedReadCount == 1 ? "" : "s"); labels were not finalized."
                )
            }
            return StageOutcome(shouldPersistReadings: true, warningMessage: nil)
        }
    }
}
