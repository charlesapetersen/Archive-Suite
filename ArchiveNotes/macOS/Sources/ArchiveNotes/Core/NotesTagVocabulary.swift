import Foundation
import ArchiveCore
import ArchiveNotesCore

/// The Finder-tag vocabulary that `NotesTagProjector` manages on each note's `.md` file.
///
/// Managed tokens = title-cased user subjects plus the canonical Quality and date facets.
/// Everything else on the file (tags added by the user in Finder, Spotlight, etc.) is
/// untouched — the projector only ever adds/removes tokens in this set.
enum NotesTagVocabulary {
    /// Canonical user subjects: trim, title-case with the existing suite rule, and deduplicate stably.
    static func normalizedSubjects(_ subjects: [String]) -> [String] {
        var seen = Set<String>()
        return subjects.compactMap {
            let value = titleCased($0.trimmingCharacters(in: .whitespacesAndNewlines))
            return !value.isEmpty && seen.insert(value).inserted ? value : nil
        }
    }

    /// Keep usage-ranked entries ahead of unused suggestions and preserve stored spellings.
    static func addingSeed(_ seed: [String], to used: [String], excluding: Set<String> = []) -> [String] {
        guard !seed.isEmpty else { return used }
        var seen = Set(used.map { titleCased($0).lowercased() })
        seen.formUnion(excluding.map { titleCased($0).lowercased() })
        return used + seed.sorted().filter { seen.insert(titleCased($0).lowercased()).inserted }
    }

    /// The only quality spellings this app writes. `Q0` means unrated and is represented by the
    /// absence of a quality token, never by a `Q0` Finder tag.
    static let qualityTokens: Set<String> = ["Q1", "Q2", "Q3"]

    /// The set of tokens this projector manages for a given item: title-cased subjects plus its
    /// canonical Quality and date tokens.
    static func managedTokens(for item: Item) -> Set<String> {
        var tokens = Set(item.tags.map { titleCased($0) })
        if let quality = qualityToken(for: item.quality) {
            tokens.insert(quality)
        }
        tokens.formUnion(dateFacetTokens(for: item))
        return tokens
    }

    /// Existing ArchiveCore date facets for the item's exact, normalized front-matter date, followed by
    /// its sent-with tokens (W37.dual-date). The array order is deliberate: the projector appends these
    /// after user subjects, so a subject such as `1984` (or `Sent With 1960`) cannot become the parsed
    /// date when the authoritative value differs. Every token here is `DocumentTags.isDateFacetLike`,
    /// so the sent-with tokens share the own date's exact-ownership ledger (`NoteStore`) unchanged.
    static func dateFacetTokens(for item: Item) -> [String] {
        ownDateFacetTokens(for: item) + sentWithFacetTokens(for: item)
    }

    /// The sent-with date as Core's single whole-value token, plus `Sent With Date Uncertain` when the
    /// value is speculative. Nothing without a sent-with date (the flag never stands alone).
    static func sentWithFacetTokens(for item: Item) -> [String] {
        guard let sent = item.sentWith else { return [] }
        var tokens = [SentWithTag.token(for: sent)]
        if item.sentWithUncertain { tokens.append(SentWithTag.uncertainToken) }
        return tokens
    }

    private static func ownDateFacetTokens(for item: Item) -> [String] {
        guard let date = item.date, let precision = item.datePrecision,
              Item.normalizedDate(date, precision: precision) == (date, precision) else { return [] }

        switch precision {
        case .decade:
            guard let decade = DocumentTags.parseDecade("\(date)s"),
                  DocumentTags.sortDateKey(year: nil, month: nil, day: nil, decade: decade) != nil else { return [] }
            return ["\(decade)s"]
        case .year:
            guard let year = DocumentTags.parseYear(date),
                  DocumentTags.sortDateKey(year: year, month: nil, day: nil, decade: nil) != nil else { return [] }
            return ["\(year)"]
        case .month:
            let parts = date.split(separator: "-")
            guard parts.count == 2, let year = DocumentTags.parseYear(String(parts[0])), let month = Int(parts[1]),
                  (1...12).contains(month),
                  DocumentTags.sortDateKey(year: year, month: month, day: nil, decade: nil) != nil else { return [] }
            return ["\(year)", TagEditing.monthToken(month)]
        case .day:
            let parts = date.split(separator: "-")
            guard parts.count == 3, let year = DocumentTags.parseYear(String(parts[0])), let month = Int(parts[1]), let day = Int(parts[2]),
                  (1...12).contains(month), GregorianDay.isValidDay(year: year, month: month, day: day),
                  DocumentTags.sortDateKey(year: year, month: month, day: day, decade: nil) != nil else { return [] }
            return ["\(year)", TagEditing.monthToken(month), "Day \(day)"]
        }
    }

    /// The intentionally narrow projection used by the date/Quality metadata path. Keep a current
    /// subject that looks like a date or Q token in `desired`, so a date change cannot remove it; the
    /// explicit facet tokens are ordered separately by `NotesTagProjector` and therefore still win
    /// ArchiveCore's last-token-wins parsing. A current subject spelled like a retired token
    /// (`ArchiveSuite`) is kept here too, or the projector's one-way legacy cleanup would strip it on
    /// every save (S-006); it is a subject, so the caller never adopts it into the date-facet ledger.
    static func facetProjectionTokens(for item: Item) -> Set<String> {
        var tokens = Set(item.tags.map { titleCased($0) }.filter {
            qualityTokens.contains($0) || DocumentTags.isDateFacetLike($0)
        })
        tokens.formUnion(dateFacetTokens(for: item))
        if let quality = qualityToken(for: item.quality) {
            tokens.insert(quality)
        }
        return tokens
    }

    /// Maps the human 0...3 quality scale to its on-disk Finder representation. Invalid values
    /// deliberately project nothing rather than inventing a non-contract token.
    static func qualityToken(for quality: Int?) -> String? {
        guard let quality, (1...3).contains(quality) else { return nil }
        return "Q\(quality)"
    }

    /// Canonical Finder-subject spelling: trim surrounding whitespace, then use the shared title-case
    /// convention (GeneratedTags.capitalizeFirstLetters). Notes is unshipped, so raw legacy spellings
    /// are deliberately normalized rather than preserved as a compatibility format.
    static func titleCased(_ subject: String) -> String {
        GeneratedTags.capitalizeFirstLetters(subject.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
