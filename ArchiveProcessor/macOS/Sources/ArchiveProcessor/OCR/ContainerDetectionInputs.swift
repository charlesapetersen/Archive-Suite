import Foundation

/// Which job states can take an early box or folder classification after page OCR completes.
/// A sparse marker can retain its classification even if its page transcription failed.
enum ContainerDetectionInputs {
    static func isOffered(ocrSucceededWithResult: Bool, ocrFailed: Bool) -> Bool {
        ocrSucceededWithResult || ocrFailed
    }
}
