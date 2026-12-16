import Foundation

/// Only for newly created, private, regenerable directories. Exclude the folder
/// itself, never its parent or individual files that may become verified output.
enum ProcessorScratch {
    static func excludeFromBackup(_ directory: URL) {
        guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else { return }
        var url = directory
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        // Unsupported file systems must still be usable for staging.
        try? url.setResourceValues(attributes)
    }
}
