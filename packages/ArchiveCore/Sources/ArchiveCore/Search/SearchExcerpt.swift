/// The verbatim runs in an FTS5 keyword-in-context snippet. The marks are STX and ETX,
/// control characters reserved for opening and closing highlights in the preview.
public enum SearchExcerpt {
    /// Wraps the start of a matched term in a `snippet()` result.
    public static let openMark = "\u{2}"     // STX
    /// Wraps the end of a matched term.
    public static let closeMark = "\u{3}"    // ETX
    /// Rendered by `snippet()` where it elides text around the extracted fragment.
    public static let ellipsis = "…"
    /// Fragment width (tokens) requested from `snippet()` — a compact KWIC window. FTS5 clamps to 1…64.
    public static let tokenCount = 12

    /// SQLite's snippet window can cut through a contiguous CJK phrase because each
    /// grapheme occupies its own token. Use highlight() for longer runs and trim its context.
    public static func needsFullHighlight(for expression: String) -> Bool {
        var run = 0
        for character in expression {
            if let scalar = character.unicodeScalars.first, SearchOrthography.isCJK(scalar) {
                run += 1
                if run > tokenCount / 2 { return true }
            } else {
                run = 0
            }
        }
        return false
    }

    public static func excerpt(fromFullHighlight text: String) -> String {
        let open = Character(openMark)
        let close = Character(closeMark)
        guard let start = text.firstIndex(of: open),
              let end = text[start...].firstIndex(of: close) else { return "" }
        let before = text[..<start]
        let after = text[text.index(after: end)...]
        let lead = before.suffix(16)
        let tail = after.prefix(16).prefix { $0 != open }
        var excerpt = lead.startIndex == before.startIndex ? "" : ellipsis
        excerpt += lead
        excerpt += text[start...end]
        excerpt += tail
        if tail.endIndex != after.endIndex { excerpt += ellipsis }
        return excerpt
    }

    /// One run of a snippet. `isMatch` runs are the query terms FTS5 marked, to be emphasised.
    public struct Segment: Equatable, Sendable {
        public let text: String
        public let isMatch: Bool

        public init(text: String, isMatch: Bool) {
            self.text = text
            self.isMatch = isMatch
        }
    }

    /// Split a `snippet()` result (matches wrapped in `openMark`/`closeMark`) into ordered runs.
    /// Robust to malformed input: a stray `closeMark` outside a match is dropped, a nested/duplicate
    /// `openMark` is ignored, and an unterminated match runs to the end. Never throws — the worst case
    /// degrades to a single plain-text run.
    public static func segments(from marked: String) -> [Segment] {
        guard !marked.isEmpty else { return [] }
        let open = Character(openMark)
        let close = Character(closeMark)
        var segments: [Segment] = []
        var buffer = ""
        var inMatch = false
        func flush() {
            if !buffer.isEmpty { segments.append(Segment(text: buffer, isMatch: inMatch)) }
            buffer = ""
        }
        for ch in marked {
            if ch == open {
                if !inMatch { flush(); inMatch = true }   // ignore a duplicate/nested open
            } else if ch == close {
                if inMatch { flush(); inMatch = false }    // ignore a stray close
            } else {
                buffer.append(ch)
            }
        }
        flush()
        return segments
    }

    /// True if any run is a highlighted match — lets a caller skip rendering a match-free preview.
    public static func hasMatch(_ segments: [Segment]) -> Bool { segments.contains { $0.isMatch } }

}
