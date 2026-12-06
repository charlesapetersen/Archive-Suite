import Foundation

/// The optional printed-note pass can leave a usable PDF even when it could not finish.
public struct NoteLinkReport: Equatable, Sendable {
    public enum Failure: String, Codable, Sendable {
        case missingQPDF, unreadablePDF, scanTimedOut, patchFailed, mergeUnavailable

        public var message: String {
            switch self {
            case .missingQPDF: return "qpdf, the tool needed to add links, was unavailable"
            case .unreadablePDF: return "the PDF could not be opened for note linking"
            case .scanTimedOut: return "the scan for printed notes ran out of time"
            case .patchFailed: return "the new links could not be saved and verified"
            case .mergeUnavailable: return "the pages could not be assembled for note linking"
            }
        }
    }

    /// One-based PDF page numbers. Text-only pages are excluded.
    public var unreadPages: [Int]
    public var failure: Failure?

    public init(unreadPages: [Int] = [], failure: Failure? = nil) {
        self.unreadPages = unreadPages
        self.failure = failure
    }

    public var hasWarning: Bool { failure != nil || !unreadPages.isEmpty }

    public func details(pageLimit: Int = .max) -> String? {
        guard !unreadPages.isEmpty else { return failure?.message }
        let pages = unreadPages.prefix(pageLimit).map(String.init).joined(separator: ", ")
        let more = unreadPages.count > pageLimit ? " +\(unreadPages.count - pageLimit) more" : ""
        let unread = "PDF page\(unreadPages.count == 1 ? "" : "s") \(pages)\(more) could not be read"
        return failure.map { "\(unread) and \($0.message)" } ?? unread
    }

    public var filingNotice: String? {
        details().map { "Note links may be incomplete or go to the wrong note: \($0)" }
    }

    public static func filingWarning(_ outputs: [(name: String, report: NoteLinkReport)]) -> String? {
        let warning = warningSuffix(outputs)
        return warning.isEmpty ? nil : warning.trimmingCharacters(in: .whitespaces)
    }

    public static func warningSuffix(_ outputs: [(name: String, report: NoteLinkReport)]) -> String {
        let warnings = outputs.compactMap { output in
            output.report.details(pageLimit: 5).map { "\(output.name): \($0)" }
        }
        let count = warnings.count
        guard count > 0 else { return "" }
        let named = warnings.prefix(3).joined(separator: "; ") + (count > 3 ? "; +\(count - 3) more" : "")
        return " ⚠️ Printed note links may be incomplete or go to the wrong note in \(count) output PDF\(count == 1 ? "" : "s")"
            + " (\(named)). Re-run \(count == 1 ? "it" : "them") to try again."
    }
}
