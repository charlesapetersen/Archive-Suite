import Foundation

/// Human-readable formatting and remediation copy for OCR failure states (S-292).
public enum OCRFailurePresentation {
    /// Formats an Apple Vision recognition error without exposing raw Objective-C/Foundation error codes
    /// such as `(Foundation._GenericObjCError error 0.)`.
    public static func visionRequestErrorMessage(for rawDescription: String, usesFastRecognition: Bool) -> String {
        let trimmed = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOpaqueSystemError = trimmed.isEmpty
            || trimmed.contains("_GenericObjCError")
            || trimmed.contains("VNErrorDomain")
            || trimmed.contains("Espresso")
            || trimmed.contains("e5rt")
        if isOpaqueSystemError {
            if usesFastRecognition {
                return "Apple Vision could not read this image on this Mac. Try retrying, checking the image in Preview, or choosing another reader in Settings › Processing."
            }
            return "Apple Vision could not read this image on this Mac. Try switching to Fast recognition in Settings › Advanced, or choose another reader in Settings › Processing."
        }
        return "Apple Vision could not read this image: \(trimmed)"
    }

    /// Singular/plural subtitle for the OCR Failures sheet.
    public static func retrySummary(failedCount: Int) -> String {
        let count = max(0, failedCount)
        let noun = count == 1 ? "file" : "files"
        return "\(count) \(noun) failed to produce OCR text. Choose a reader for the retry, or continue without retrying."
    }

    /// Singular/plural primary action button title for the OCR Failures sheet.
    public static func retryButtonTitle(failedCount: Int) -> String {
        let count = max(0, failedCount)
        let noun = count == 1 ? "File" : "Files"
        return "Retry \(count) \(noun)"
    }

    /// Singular/plural status bar summary when OCR failures require review.
    public static func statusFailedSummary(failedCount: Int) -> String {
        let count = max(0, failedCount)
        let noun = count == 1 ? "file" : "files"
        return "\(count) \(noun) failed OCR. Review and retry or continue."
    }

    /// The Files pane already displays the reader's actual error on the line above this hint.
    public static func retryHint(whileProcessing: Bool, canRetryFile: Bool) -> String? {
        if whileProcessing { return "Review failed files in OCR Failures after the reading pass." }
        if canRetryFile { return "Open this row to retry the file or adjust its rotation." }
        return nil
    }
}
