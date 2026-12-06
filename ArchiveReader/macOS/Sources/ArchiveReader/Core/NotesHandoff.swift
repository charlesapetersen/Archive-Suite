import ArchiveCore
import Foundation

enum NotesHandoff {
    static func pasteboardName(token: UUID) -> String {
        "com.archivesuite.new-note." + token.uuidString.lowercased()
    }

    /// See SPEC/research-exports.md. The URL carries only the private pasteboard's token.
    static func newNoteURL(token: UUID) -> URL {
        var components = URLComponents()
        components.scheme = DurableLink.notesScheme
        components.host = "new-note"
        components.queryItems = [URLQueryItem(name: "token", value: token.uuidString.lowercased())]
        return components.url!
    }
}
