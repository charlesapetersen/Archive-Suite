import Darwin
import Foundation

/// W49.reader-cloud-drives: cloud-drive provider detection, Finder-tag round-trip policy,
/// placeholder status/download policy, and conflict-copy detection shared across Archive Suite.
public enum CloudDrivePolicy {
    public enum CloudProvider: String, Equatable, Sendable, CaseIterable {
        case iCloudDrive = "iCloud Drive"
        case googleDrive = "Google Drive"
        case oneDrive = "OneDrive"
        case dropbox = "Dropbox"

        /// Whether macOS Finder tags (`com.apple.metadata:_kMDItemUserTags`) reliably survive
        /// a sync round-trip through this provider's macOS File Provider.
        public var finderTagsSurviveRoundTrip: Bool {
            switch self {
            case .iCloudDrive: return true
            case .googleDrive, .oneDrive, .dropbox: return false
            }
        }
    }

    public enum PlaceholderState: Equatable, Sendable {
        case local
        case placeholder
        case downloading
    }

    public struct ConflictCopy: Equatable, Sendable {
        public let url: URL
        public let baseFileName: String
        public let reason: String

        public init(url: URL, baseFileName: String, reason: String) {
            self.url = url
            self.baseFileName = baseFileName
            self.reason = reason
        }
    }

    /// Identifies the cloud-drive provider for a path by inspecting standard macOS mount roots.
    public static func provider(for url: URL) -> CloudProvider? {
        let path = url.standardizedFileURL.path
        if path.contains("/Library/Mobile Documents/com~apple~CloudDocs") ||
            path.contains("/Library/Mobile Documents/") {
            return .iCloudDrive
        }
        if path.contains("/Library/CloudStorage/GoogleDrive-") || path.contains("/Google Drive/") {
            return .googleDrive
        }
        if path.contains("/Library/CloudStorage/OneDrive-") || path.contains("/OneDrive") {
            return .oneDrive
        }
        if path.contains("/Library/CloudStorage/Dropbox") || path.contains("/Dropbox/") {
            return .dropbox
        }
        return nil
    }

    public static func isDataless(_ url: URL) -> Bool {
        CorpusWalker.withDatalessMaterializationDisabled {
            if isPlaceholderName(url) { return true }
            var info = stat()
            return stat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
        }
    }

    /// Keep PDFKit and ImageIO's lazy reads inside the same synchronous no-download scope.
    public static func withLocalFile<T>(_ url: URL, _ read: () throws -> T?) rethrows -> T? {
        try withLocalFile(url, inspect: {
            var info = stat()
            return stat(url.path, &info) == 0 ? info : nil
        }, read)
    }

    static func withLocalFile<T>(_ url: URL, inspect: () -> stat?, _ read: () throws -> T?) rethrows -> T? {
        try CorpusWalker.withDatalessMaterializationDisabled {
            guard !isPlaceholderName(url), let info = inspect(), info.st_mode & S_IFMT == S_IFREG,
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
            return try read()
        }
    }

    private static func isPlaceholderName(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix(".") && url.pathExtension.lowercased() == "icloud"
    }

    /// Pure filename-and-resource placeholder check that never triggers materialization.
    public static func placeholderState(for url: URL) -> PlaceholderState {
        if isPlaceholderName(url) { return .placeholder }
        return CorpusWalker.withDatalessMaterializationDisabled {
            let dataless = isDataless(url)
            guard let vals = try? url.resourceValues(forKeys: [
                .isUbiquitousItemKey,
                .ubiquitousItemDownloadingStatusKey,
                .ubiquitousItemIsDownloadingKey,
            ]) else { return dataless ? .placeholder : .local }
            if vals.isUbiquitousItem == true, vals.ubiquitousItemIsDownloading == true { return .downloading }
            if dataless || (vals.isUbiquitousItem == true && vals.ubiquitousItemDownloadingStatus == .notDownloaded) {
                return .placeholder
            }
            return .local
        }
    }

    /// Explicitly requests download of a single cloud placeholder when the user chooses to open it.
    /// Never call during background scans or indexing. Returns `true` if a download was requested.
    @discardableResult
    public static func requestDownloadIfPlaceholder(at url: URL) -> Bool {
        guard placeholderState(for: url) == .placeholder else { return false }
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            return true
        } catch {
            return false
        }
    }

    /// Detects cloud-drive conflict copies across Dropbox, OneDrive, Google Drive, and iCloud Drive.
    ///
    /// Explicit conflict markers (`conflicted copy`, `(Conflict)`) match unconditionally.
    /// Ambiguous numeric suffixes (`Name (1).pdf`, `Name 2.pdf`) only match when `siblingNames`
    /// confirms the unsuffixed base file (`Name.pdf`) exists in the same directory, avoiding
    /// false positives on legitimately numbered archival files like `Box 2.pdf`.
    public static func conflictCopy(
        for url: URL,
        siblingNames: Set<String>? = nil
    ) -> ConflictCopy? {
        let fileName = url.lastPathComponent
        let ext = url.pathExtension
        let stem = ext.isEmpty ? fileName : String(fileName.dropLast(ext.count + 1))
        let suffix = ext.isEmpty ? "" : ".\(ext)"

        // 1. Explicit Dropbox / OneDrive / Google Drive conflict markers
        if let m = stem.wholeMatch(of: #/(.+?)\s+\((?:[^)]*conflicted copy[^)]*|Conflict(?:\s+\d+)?)\)/#.ignoresCase()) {
            let base = String(m.1).trimmingCharacters(in: .whitespaces) + suffix
            return ConflictCopy(url: url, baseFileName: base, reason: "Explicit cloud conflict copy")
        }

        // 2. Sibling-verified duplicate suffixes: "Name (1).pdf" or "Name 2.pdf"
        guard let siblings = siblingNames else { return nil }
        if let m = stem.wholeMatch(of: #/(.+?)\s+\(([1-9][0-9]?)\)/#) {
            let base = String(m.1).trimmingCharacters(in: .whitespaces) + suffix
            if siblings.contains(base) {
                return ConflictCopy(url: url, baseFileName: base, reason: "Numbered cloud duplicate of \(base)")
            }
        }
        if let m = stem.wholeMatch(of: #/(.+?)\s+([2-9]|[1-9][0-9])/#) {
            let base = String(m.1).trimmingCharacters(in: .whitespaces) + suffix
            if siblings.contains(base) {
                return ConflictCopy(url: url, baseFileName: base, reason: "iCloud duplicate of \(base)")
            }
        }
        return nil
    }
}
