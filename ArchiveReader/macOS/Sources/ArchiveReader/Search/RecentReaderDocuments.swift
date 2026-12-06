import Foundation

enum RecentReaderDocuments {
    static func isInArchive(_ path: String, root: URL) -> Bool {
        ReaderArchiveLayout.isContained(LibraryIndexPath(path).fileURL, inRootPath: root.path)
    }

    static func canOpen(_ path: String, root: URL) -> Bool {
        guard isInArchive(path, root: root) else { return false }
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && !directory.boolValue
    }
}
