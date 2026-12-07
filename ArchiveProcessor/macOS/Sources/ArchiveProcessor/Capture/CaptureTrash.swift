import Foundation

enum CaptureTrash {
    /// A capture is retired only after a Trash move or when the source is already gone.
    nonisolated static func move(_ url: URL, using fm: FileManager) -> Bool {
        do {
            try fm.trashItem(at: url, resultingItemURL: nil)
            return true
        } catch {
            // Confirm absence at the source. The Trash error can describe its destination, and
            // fileExists would also say false for a source the app lacks permission to inspect.
            return isMissing(url, using: fm)
        }
    }

    nonisolated static func isMissing(_ url: URL, using fm: FileManager) -> Bool {
        do {
            _ = try fm.attributesOfItem(atPath: url.path)
            return false
        } catch let error as CocoaError {
            return error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
        } catch {
            return false
        }
    }
}
