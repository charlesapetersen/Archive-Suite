import Foundation

/// W49.proc-s304-verify (S-304) — shared local-fallback decision and runner for Process Files
/// (`OCRProcessor.fallbackUnreadPagesOnThisMac`) and Live Capture (`LiveCaptureProcessor.ocrTask`).
/// Keeps every fallback attempt on this Mac ($0, no cloud/subscription escalation).
enum OCRLocalFallback {
    /// Whether a failed OCR result from a managed local reader is eligible for local fallback readers.
    /// Non-reader errors (missing source file, unreadable PDF) are never retried.
    static func shouldRetry(errorCode: String?, hasText: Bool) -> Bool {
        guard !hasText else { return false }
        let code = errorCode ?? ""
        return !(code == "source_missing" || code.hasPrefix("pdf_") || code.hasPrefix("not_a_pdf"))
    }

    /// Try each local fallback backend in rank order until one yields text or the task is cancelled.
    /// Returns the first succeeding result, or `primary` if every fallback fails or is skipped.
    static func run<Backend: Sendable, Result: Sendable>(
        primary: Result,
        hasText: (Result) -> Bool,
        errorCode: (Result) -> String?,
        fallbacks: [Backend],
        attempt: (Backend) async -> Result
    ) async -> Result {
        guard shouldRetry(errorCode: errorCode(primary), hasText: hasText(primary)) else { return primary }
        for backend in fallbacks {
            guard !Task.isCancelled else { return primary }
            let candidate = await attempt(backend)
            if hasText(candidate) { return candidate }
        }
        return primary
    }
}
