import Foundation

/// cmark returns only the footnote definitions it sees referenced, and merges duplicate labels.
/// For source discovery, give each candidate definition its own temporary label and reference.
/// Temporary definitions also let cmark report dangling references, while it still decides
/// which occurrences are really Markdown and which are inside code, links, or HTML.
enum MarkdownFootnoteSyntax {
    static let markerPattern = try! NSRegularExpression(pattern: #"\[\^([^\[\]\s]+)\]"#)
    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:(?:>[ \t]*)|(?:(?:[-+*]|[0-9]{1,9}[.)])[ \t]+))*(\[\^[^\[\]\s]+\]):"#
    )

    struct Probe {
        let input: String
        let addedLines: Int
        let definitions: [Int: String]
    }

    static func probe(_ source: String, lines: [NSRange], tokenPrefix: String) -> Probe {
        let text = source as NSString
        let all = NSRange(location: 0, length: text.length)
        let markers = markerPattern.matches(in: source, range: all)
        guard !markers.isEmpty else { return Probe(input: source, addedLines: 0, definitions: [:]) }

        var prelude = Set(markers.map { "[^\(text.substring(with: $0.range(at: 1)))]: footnote" }).sorted()
        var definitionReferences: [String] = []
        var definitions: [Int: String] = [:]
        var body = ""
        var cursor = 0
        for (index, range) in lines.enumerated() {
            let line = text.substring(with: range)
            guard line.contains("[^"), let match = definitionPattern.firstMatch(
                in: line, range: NSRange(location: 0, length: range.length)
            ) else { continue }
            let markerRange = match.range(at: 1)
            let marker = (line as NSString).substring(with: markerRange)
            definitions[index + 1] = marker
            let token = "[^\(tokenPrefix)\(index)]"
            definitionReferences.append(token)
            let start = range.location + markerRange.location
            body += text.substring(with: NSRange(location: cursor, length: start - cursor)) + token
            cursor = start + markerRange.length
        }
        body += text.substring(from: cursor)
        prelude.append("")
        if !definitionReferences.isEmpty {
            prelude.append(definitionReferences.joined(separator: " "))
            prelude.append("")
        }
        return Probe(input: prelude.joined(separator: "\n") + "\n" + body,
                     addedLines: prelude.count, definitions: definitions)
    }

    static func identifier(_ marker: String) -> String {
        marker.dropFirst(2).dropLast().folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Edited labels and adjacent references can share a run. Preserve the current markup if
    /// every part of the run is still a complete marker.
    static func containsOnlyMarkers(_ text: String) -> Bool {
        let length = text.utf16.count
        guard length > 0 else { return false }
        var end = 0
        for match in markerPattern.matches(in: text, range: NSRange(location: 0, length: length)) {
            guard match.range.location == end else { return false }
            end = NSMaxRange(match.range)
        }
        return end == length
    }
}
