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
        let pronoun = count == 1 ? "it" : "them"
        return "\(count) \(noun) failed to produce OCR text. Retry reuses the run's original backend, or continue without \(pronoun)."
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

    /// Plain-English remediation note for provider/reader errors.
    /// On-device Apple Vision failures never mention API keys or `Settings › Accounts`.
    public static func providerRemediationHint(errorCode: String?, errorMessage: String?) -> String {
        let isAppleVision = (errorCode?.hasPrefix("vision_") == true)
            || (errorMessage?.hasPrefix("Apple Vision") == true)
        if isAppleVision {
            return "Why failed: Apple Vision returned an error. Click this row to retry, adjust rotation, or switch to Fast recognition in Settings › Advanced."
        }
        return "Why failed: the reader returned an error. Click this row to retry, adjust rotation, or check your key in Settings › Accounts."
    }
}
