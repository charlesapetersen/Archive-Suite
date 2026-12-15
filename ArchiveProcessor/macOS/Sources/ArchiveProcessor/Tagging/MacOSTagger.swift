import Foundation
import AppKit
import ArchiveCore

/// Processor's FRESH-WRITE ADAPTER over `ArchiveCore.CoordinatedTagWriter`.
/// Tag names, including the item type, are independent of Finder labels. Keep the label read
/// under coordination. ArchiveCore verifies the names and restores any label drift from macOS.
struct MacOSTagger {

    /// What a tag array says about the one Quality facet. `clear` is distinct from `unspecified`:
    /// the internal-only `Q0` marker is the former, while ordinary generated tags
    /// are the latter and must not erase a rating the user already set on the output.
    private enum RatingIntent {
        case unspecified
        case clear
        case set(String)
    }

    /// Read macOS Finder tags from a file. Throws on read failure so callers in the
    /// read-append-rewrite pattern bail instead of silently wiping existing tags with [].
    static func readTags(from url: URL) throws -> [String] {
        let result = TagReading.read(url)
        switch result {
        case .success(let tagNames, _):
            return tagNames
        case .failure(let message):
            throw TagWriteError.unreadable(message)
        }
    }

    /// Return a canonical `Q1`…`Q3` for the last rating token in `tags`, or nil for both an
    /// unspecified rating and the internal explicit-unrated `Q0`. Callers that need to distinguish those two
    /// use `ratingIntent(in:)` inside this adapter.
    static func canonicalQualityToken(in tags: [String]) -> String? {
        guard case let .set(token) = ratingIntent(in: tags) else { return nil }
        return token
    }

    private static func ratingIntent(in tags: [String]) -> RatingIntent {
        for token in tags.reversed() {
            if token == "Q0" { return .clear }
            guard DocumentTags.isRatingToken(token) else { continue }
            if let canonical = DocumentTags.qualityTag(for: DocumentTags.parseQuality(token)) {
                return .set(canonical)
            }
            return .clear
        }
        return .unspecified
    }

    /// Apply macOS Finder tags to a file via the shared audited primitive.
    /// - Parameter stampUnread: real tagging canonicalizes Quality and appends Unread.
    ///   Copy-source and no-tagging writes pass through names verbatim.
    /// - Parameter preservingCopiedTags: for a verbatim collection-label write, add missing label tags
    ///   to the names read under coordination. Keep existing occurrences and their colours.
    @discardableResult
    static func applyTags(
        _ tags: [String],
        to url: URL,
        stampUnread isStamping: Bool,
        preservingCopiedTags: Bool = false,
        addingDateSuggestion: Bool = false
    ) throws -> TagWriteResult {

        let result = try CoordinatedTagWriter.write(url) { current, label in
            if addingDateSuggestion {
                let existing = DocumentTags.parse(raw: current, labelNumber: nil)
                guard existing.ownDate == nil else { return nil }
                let additions = tags.filter { !current.contains($0) }
                guard !additions.isEmpty else { return nil }
                return (current + additions, label)
            }
            // Copy-source mode (stampUnread == false): pass the source tag names through verbatim.
            if !isStamping {
                let verbatim = tags.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                guard !verbatim.isEmpty else { return nil }
                if preservingCopiedTags {
                    var updated = current + verbatim.filter { !current.contains($0) }
                    // The Reader uses the last type token. If the copied tags already include the
                    // intended marker before a conflicting token, move one occurrence to the end.
                    if let marker = verbatim.first(where: { ItemType(token: $0) != nil }),
                       updated.last(where: { ItemType(token: $0) != nil }) != marker,
                       let index = updated.lastIndex(of: marker) {
                        updated.remove(at: index)
                        updated.append(marker)
                    }
                    guard updated != current else { return nil }
                    return (updated, label)
                }
                return (verbatim, label)  // preserve existing label untouched
            }

            // Drop any incoming "Unread" so we can re-add it exactly once, last.
            var incoming = tags
            incoming.removeAll { $0.caseInsensitiveCompare("Unread") == .orderedSame }
            let incomingRating = ratingIntent(in: incoming)
            // Every real-tagging write produces at most one canonical Quality token. A rating carried
            // by this operation wins; otherwise retain the verified current rating so a re-tag, merge,
            // or image mirror cannot silently treat it as an unknown subject and drop it. `Q0` is an
            // internal explicit clear, not an absence of intent; it is consumed and never written.
            let qualityToken: String?
            switch incomingRating {
            case .set(let token): qualityToken = token
            case .clear: qualityToken = nil
            case .unspecified: qualityToken = canonicalQualityToken(in: current)
            }
            incoming.removeAll { DocumentTags.isRatingToken($0) || $0 == "Q0" }
            var allTagNames = incoming.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if let quality = qualityToken { allTagNames.append(quality) }
            allTagNames.append("Unread")   // always the final tag on every real-tagging output
            return (allTagNames, label)
        }

        // Feed the subject-autocomplete vocabulary from what VERIFIED on disk, not from what we intended
        // (W26.vocab). One of three ingest paths that replaced the Spotlight query; `TagVocabulary` keeps
        // only the subject facet, so the trailing "Unread" and the date/quality tokens this write
        // just stamped cannot become suggestions. Read-only with respect to the file — a suggestion list is
        // never a write authority — and after the `try`, so a refused write contributes nothing.
        ProcessorTagVocabulary.recordWrittenTags(result.after, labelNumber: result.afterLabel)
        return result
    }
}
