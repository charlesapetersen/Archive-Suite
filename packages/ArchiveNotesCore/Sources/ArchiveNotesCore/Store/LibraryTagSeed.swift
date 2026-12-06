import Foundation

/// An optional vocabulary shipped with an individual library. Only choosing a suggestion
/// attaches a tag to a note.
public enum LibraryTagSeed {
    public static let filename = "tag-seed.json"

    public static func read(in library: URL) throws -> [String] {
        let url = library.appendingPathComponent(filename)
        do {
            return try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }
}
