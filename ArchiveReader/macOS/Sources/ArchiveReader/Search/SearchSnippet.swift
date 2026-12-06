import Foundation
import ArchiveCore

/// Keyword-in-context (KWIC) snippet support for full-text search results.
///
/// The content index asks FTS5's `snippet()` to wrap each matched term in sentinel marks; this type
/// owns those marks — so the SQL builder (`ContentIndex.searchRanked`) and the UI parser agree on a
/// single vocabulary — and the pure parser that turns a marked snippet back into highlight segments
/// the list cell renders.
///
/// The marks are the ASCII control characters STX (U+0002) / ETX (U+0003): they never occur in OCR
/// body text, need no escaping inside an FTS5 string literal, and are trivial to split on.
enum SearchSnippet {
    static let openMark = SearchExcerpt.openMark
    static let closeMark = SearchExcerpt.closeMark
    static let ellipsis = SearchExcerpt.ellipsis
    static let tokenCount = SearchExcerpt.tokenCount
    /// Wall-time cap on building the snippets for one search. Fragments are built best match first, and
    /// the rows left when it runs out show no preview, as rows past the snippet limit already do.
    static let timeBudget: TimeInterval = 0.25

    /// Query terms left out of the snippet expression (`ContentIndex.snippetMatchExpression`), never out
    /// of the MATCH that decides the hits. FTS5's `snippet()` scores every candidate fragment against every
    /// phrase instance in the document, so its cost grows with the square of the instance count, and
    /// `of`/`the` occur thousands of times in a long OCR body: `Bureau of the Budget` took about 200 ms a
    /// hit at corpus size (W40.fix-reader-fts-snippet-stall). Lower-case; compared with the token folded.
    static let stopWords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "for", "from", "has", "he", "in", "is", "it",
        "its", "of", "on", "or", "that", "the", "this", "to", "was", "were", "will", "with",
    ]

    typealias Segment = SearchExcerpt.Segment

    static func segments(from marked: String) -> [Segment] { SearchExcerpt.segments(from: marked) }
    static func hasMatch(_ segments: [Segment]) -> Bool { SearchExcerpt.hasMatch(segments) }

    /// A query term for `fragment(in:terms:)`: a folded word, matched whole or, for the query's last
    /// term as `ContentIndex.matchTerms` writes it, as a prefix.
    struct Term: Equatable, Sendable {
        let word: String
        let isPrefix: Bool
        var historical: String? = nil
    }

    /// The `snippet()`-shaped fragment around the first matching word of `body`, built by scanning the
    /// text rather than by FTS5 (W40.fix-reader-fts-snippets). It is for a query made only of `stopWords`,
    /// which the snippet expression then keeps: `snippet()` on `the` took 0.9 s for one long sample body,
    /// while this stops one window past the first match. It uses the same token boundaries and keys
    /// as the index. Returns `nil` when no word matches.
    static func fragment(in body: String, terms: [Term], tokenCount: Int = tokenCount) -> String? {
        guard !terms.isEmpty, tokenCount > 0 else { return nil }
        func matches(_ keys: ArchiveSearchTokenizer.WordKeys) -> Bool {
            terms.contains { term in
                if term.isPrefix ? keys.standard.hasPrefix(term.word) : keys.standard == term.word { return true }
                guard let source = keys.historical, let query = term.historical else { return false }
                return term.isPrefix ? source.hasPrefix(query) : source == query
            }
        }

        let lead = tokenCount / 3
        var before: [(Range<Int>, Bool)] = []
        var window: [(Range<Int>, Bool)] = []
        var droppedBefore = false
        var droppedAfter = false
        ArchiveSearchTokenizer.scan(body, historical: terms.contains { $0.historical != nil }) { keys, range in
            if !window.isEmpty, before.count + window.count >= tokenCount {
                droppedAfter = true
                return false
            }
            let match = matches(keys)
            if match || !window.isEmpty {
                window.append((range, match))
            } else {
                before.append((range, false))
                if before.count > lead {
                    before.removeFirst()
                    droppedBefore = true
                }
            }
            return true
        }
        guard !window.isEmpty, let first = (before + window).first else { return nil }

        let utf8 = body.utf8
        func original(_ range: Range<Int>) -> String {
            let lower = utf8.index(utf8.startIndex, offsetBy: range.lowerBound)
            let upper = utf8.index(lower, offsetBy: range.count)
            return String(decoding: utf8[lower..<upper], as: UTF8.self)
        }
        var out = droppedBefore ? ellipsis : ""
        var cursor = first.0.lowerBound
        for (range, match) in before + window {
            out += original(cursor..<range.lowerBound)
            let text = original(range)
            out += match ? openMark + text + closeMark : text
            cursor = range.upperBound
        }
        out += droppedAfter ? ellipsis : original(cursor..<utf8.count)
        return out
    }
}
