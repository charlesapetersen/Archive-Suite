import Foundation

/// Value-only collection folder matching for Live Capture Finish (W49.proc-value-rules-unit).
public enum CollectionFolderMatcher {
    /// The existing collection folder a typed name refers to: an exact match first, else, on a case-insensitive volume
    /// (where it is the same folder on disk), one differing only in case. Nil for an empty name or a new collection.
    public static func existingCollection(named name: String, in folders: [URL], ignoringCase: Bool) -> URL? {
        guard !name.isEmpty else { return nil }
        return folders.first { $0.lastPathComponent == name }
            ?? (ignoringCase ? folders.first { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame } : nil)
    }
}
