import Foundation
import ArchiveCore

/// The shared parser supplies separate body and processing-header text for the Reader's index.
enum PDFTextExtractor {
    static func extract(_ url: URL) -> ExtractedContent? {
        PDFHeaderParser.extract(url)
    }
}
