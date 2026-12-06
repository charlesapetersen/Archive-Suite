import AppKit
import ArchiveCore
import ArchiveNotesCore
import Foundation

/// A source-only request to create a note in the open library. See SPEC/research-exports.md.
struct ReaderNoteRequest: Sendable, Equatable {
    let anchor: SourceAnchor

    init?(source: String) {
        guard let url = URL(string: source), let link = DurableLink(url: url),
              case .readerReveal(_, let path, let page, let jpeg) = link,
              Self.isRelativePath(path), jpeg.map(Self.isRelativePath) ?? true, page.map({ $0 > 0 }) ?? true,
              let entry = SourceBlockPaster.scanURLs(in: link.url.absoluteString).first
        else { return nil }
        anchor = entry.anchor
    }

    /// A bare URL may originate in a browser or document. Only a local sender with the matching
    /// private pasteboard can authorize the write, and the ticket is consumed before queueing it.
    @MainActor
    static func consumeTicket(from url: URL) -> ReaderNoteRequest? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == DurableLink.notesScheme, parts.host?.lowercased() == "new-note",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.path.isEmpty, parts.fragment == nil,
              let items = parts.queryItems, items.count == 1, items[0].name == "token",
              let token = items[0].value.flatMap(UUID.init(uuidString:))
        else { return nil }
        let name = "com.archivesuite.new-note." + token.uuidString.lowercased()
        let ticket = NSPasteboard(name: .init(name))
        let source = ticket.string(forType: .string)
        ticket.clearContents()
        ticket.releaseGlobally()
        return source.flatMap(ReaderNoteRequest.init(source:))
    }

    var block: Block {
        Block(kind: anchor.page == nil ? .readerDoc : .readerPage, blockId: UUID(), source: anchor,
              markdown: "", unknownHeaderFields: [])
    }

    private static func isRelativePath(_ path: String) -> Bool {
        !path.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && !BlockParser.containsLineTerminator(path)
            && path.components(separatedBy: "/").allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}
