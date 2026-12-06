import ArchiveCore
import Foundation

// MARK: - Improve OCR: finding the files someone flagged (W44.reocr-processor)

/// The PDFs under a folder that carry the `OCR Poor` flag in any spelling, for the dialog's "flagged files" entry point.
/// A PDF with a catalogue companion beside it is flagged by its record's OCR Poor field, not its Finder tags: filed
/// output carries no Finder tags unless the archive mirrors them (W49.storage-finder), and an old tag on such a PDF
/// is not a second answer. Unreadable records and folders are counted. The read-only walk stops on
/// cancellation or when one more flagged PDF establishes that the list was truncated.
public enum ReOCRFlaggedFinder {
    public struct Found: Equatable, Sendable {
        public let files: [URL]
        public let scanned: Int
        public let unreadableFolders: Int
        public let unreadableRecords: Int
        public let truncated: Bool
    }

    private enum FlagState {
        case flagged
        case unflagged
        case unreadableRecord
    }

    public static func find(in folder: URL, limit: Int = 500) -> Found {
        final class Errors: @unchecked Sendable { var count = 0 }
        let errors = Errors()
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                         errorHandler: { _, _ in
            errors.count += 1
            return !Task.isCancelled
        }) else {
            return Found(files: [], scanned: 0, unreadableFolders: 1, unreadableRecords: 0, truncated: false)
        }
        var files: [URL] = [], scanned = 0, unreadableRecords = 0, truncated = false
        scan: for case let url as URL in walker {
            guard !Task.isCancelled else { break }
            guard url.pathExtension.lowercased() == "pdf",
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            scanned += 1
            switch flagState(url) {
            case .unflagged: continue
            case .unreadableRecord:
                unreadableRecords += 1
                continue
            case .flagged:
                if files.count >= limit {
                    truncated = true
                    break scan
                }
                files.append(url)
            }
        }
        return Found(files: files.sorted { $0.path < $1.path }, scanned: scanned,
                     unreadableFolders: errors.count, unreadableRecords: unreadableRecords, truncated: truncated)
    }

    private static let largestCompanion = 16 << 20

    private static func flagState(_ pdf: URL) -> FlagState {
        let companion = pdf.deletingLastPathComponent()
            .appendingPathComponent(CatalogueRecord.companionFilename(forPDFFilename: pdf.lastPathComponent))
        var info = stat()
        guard lstat(companion.path, &info) == 0 else {
            guard errno == ENOENT, let tags = TagReading.read(pdf).tagNames else { return .unreadableRecord }
            return tags.contains { isSameTag($0, DocumentTags.poorOCRTag) } ? .flagged : .unflagged
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= largestCompanion,
              let data = try? Data(contentsOf: companion), let record = try? CatalogueRecord(json: data)
        else { return .unreadableRecord }
        if case .value(true)? = record.fileFields.ocrPoor?.current { return .flagged }
        return .unflagged
    }
}
