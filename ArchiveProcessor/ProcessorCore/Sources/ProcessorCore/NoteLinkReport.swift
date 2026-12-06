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

        fileprivate var navigationMessage: String {
            switch self {
            case .unreadablePDF: return "the PDF could not be opened to add links"
            case .scanTimedOut: return "the scan for printed links ran out of time"
            case .mergeUnavailable: return "the pages could not be assembled to add links"
            default: return message
            }
        }
    }

    /// One-based PDF page numbers. Text-only pages are excluded.
    public var unreadPages: [Int]
    public var failure: Failure?

    public var includesNavigation: Bool

    public init(unreadPages: [Int] = [], failure: Failure? = nil, includesNavigation: Bool = false) {
        self.unreadPages = unreadPages
        self.failure = failure
        self.includesNavigation = includesNavigation
    }

    public var hasWarning: Bool { failure != nil || !unreadPages.isEmpty }

    public func details(pageLimit: Int = .max) -> String? {
        let reason = failure.map { includesNavigation ? $0.navigationMessage : $0.message }
        guard !unreadPages.isEmpty else { return reason }
        let pages = unreadPages.prefix(pageLimit).map(String.init).joined(separator: ", ")
        let more = unreadPages.count > pageLimit ? " +\(unreadPages.count - pageLimit) more" : ""
        let unread = "PDF page\(unreadPages.count == 1 ? "" : "s") \(pages)\(more) could not be read"
        return reason.map { "\(unread) and \($0)" } ?? unread
    }

    public var filingNotice: String? {
        details().map { details in
            includesNavigation ? "Printed links or bookmarks may be incomplete or point to the wrong place (\(details))."
                : "Note links may be incomplete or go to the wrong note: \(details)"
        }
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
        let includesNavigation = outputs.contains { $0.report.hasWarning && $0.report.includesNavigation }
        let notice = includesNavigation ? "Printed links or bookmarks may be incomplete or point to the wrong place" : "Printed note links may be incomplete or go to the wrong note"
        return " ⚠️ \(notice) in \(count) output PDF\(count == 1 ? "" : "s")"
            + " (\(named)). Re-run \(count == 1 ? "it" : "them") to try again."
    }
}
