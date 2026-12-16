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

    /// What a reader's failure means for someone who has never seen a model (W50.beta2-proc-r5-local-pipeline-parity):
    /// one short plain sentence. The reader's own wording (token caps, `unparsable`, retry counts) stays available as
    /// the details line, never the headline. A reason with no plain form is returned as the reader wrote it.
    public static func plainReason(errorCode: String?, errorMessage: String?) -> String {
        let message = (errorMessage ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = message.lowercased()
        if errorCode == "length" || lower.contains("token limit") || lower.contains("token cap") {
            return "The reader got stuck on this page and could not finish it. A different reader may manage it."
        }
        if errorCode == "unparsable" || lower.contains("without returning any text") {
            return "The reader found no text on this page. It may be mostly blank, or turned the wrong way."
        }
        if lower.contains("reasoning without a transcription") {
            return "The reader did not give a transcription for this page. A different reader may manage it."
        }
        return message
    }

    /// True when `plainReason` shortened the reader's wording, so a details line is worth offering.
    public static func hasTechnicalDetails(errorCode: String?, errorMessage: String?) -> Bool {
        let message = (errorMessage ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !message.isEmpty && plainReason(errorCode: errorCode, errorMessage: message) != message
    }

    /// The quiet note on a file the reader could not read while the pass is still running; the failure itself is not
    /// shown until every planned fallback reader has had the page.
    public static let setAsideNote = "Set aside. It will be tried with another reader when this pass finishes."

    /// The Files pane shows nothing about a failure while the reading pass runs (see `setAsideNote`).
    public static func retryHint(whileProcessing: Bool, canRetryFile: Bool) -> String? {
        if whileProcessing { return nil }
        if canRetryFile { return "Open this row to retry the file or adjust its rotation." }
        return nil
    }
}
