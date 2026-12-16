import Foundation

/// W50.beta2-proc-r5-gaps-before-r6: which photos a local run offers to `BoxFolderDetector` and Gemma. A sparse
/// box or folder label photo often has too little text for page OCR to read, so a failed page must still be offered.
/// Pure, so the unit bundle (which does not compile `OCRJob`) can test it.
enum ContainerDetectionInputs {
    static func isOffered(ocrSucceededWithResult: Bool, ocrFailed: Bool) -> Bool {
        ocrSucceededWithResult || ocrFailed
    }
}
