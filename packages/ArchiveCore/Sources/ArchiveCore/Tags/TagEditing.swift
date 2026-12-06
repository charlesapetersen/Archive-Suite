import Foundation

/// A single user-intended tag edit. `TagEditing.delta(for:given:)` turns it into a per-file
/// `TagDelta` that the coordinated writer applies safely. Facet-replacing ops (year/month/day/quality)
/// remove ONLY the one raw token that file actually consumed for the facet (`DocumentTags.yearToken`
/// etc.), so a heterogeneous group is handled per file and a subject that merely parses as that facet
/// (e.g. a subject literally "1984" or "Q2") is never destroyed. Classification never drives a write.
public enum TagEditOp: Sendable, Equatable {
    case addSubject(String)
    case removeSubject(String)
    case setYear(Int?)          // nil clears the year
    case setMonth(Int?)         // 1...12, or nil to clear
    case setDay(Int?)           // 1...31, or nil to clear
    /// The item's own date as one typed value (W40.fix-reader-date-fields): replaces the Year, Month, Day and Decade
    /// tokens together, so one entry is one write and one undo step; nil clears all four. The tokens are the ones
    /// `setYear`/`setMonth`/`setDay` write (`1958`, `3 March`, `Day 12`) and a decade's `1950s`.
    case setDate(ArchiveDate?)
    case setDateUncertain(Bool)
    case setQuality(Int?)       // 1...3, or nil to clear (unrated writes NO token — never `Q0`)
    /// W40.suite-item-types: box / folder, or nil to clear. Writes the `Box`/`Folder` token; a Finder label
    /// that still reads as another type through the root's colours is cleared, so the file reads as asked.
    case setItemType(ItemType?)
    /// W37: the covering letter's date, one whole `Sent With …` token; nil clears it. Clearing it also
    /// clears its uncertain flag, which means nothing on its own.
    case setSentWith(ArchiveDate?)
    case setSentWithUncertain(Bool)
    /// W40.reader-field-status: mark a field checked (its `Checked <Field>` tag) or not, without changing its value.
    case setChecked(CheckableField, Bool)
}

public enum TagEditing {
    /// The delta for a user's own edit in an editor (the Reader's Inspector): `delta(for:given:)`, plus the check a
    /// change to a date is (SPEC §"Field checks"). A change that leaves a date adds its `Checked …` tag; one that
    /// clears it, or marks it uncertain, removes it; an op that writes nothing checks nothing. One delta, so one
    /// write and one undo.
    public static func userDelta(for op: TagEditOp, given tags: DocumentTags) -> TagDelta {
        let delta = delta(for: op, given: tags)
        guard !delta.isEmpty, let (field, leavesValue) = checkEffect(of: op, given: tags) else { return delta }
        return leavesValue ? adding(check: field, to: delta, given: tags) : removing(check: field, from: delta, given: tags)
    }

    /// Which date an op changes, and whether that date still has a value after it.
    private static func checkEffect(of op: TagEditOp, given tags: DocumentTags) -> (CheckableField, Bool)? {
        switch op {
        case .setDate(let d): return (.date, d != nil)
        case .setYear(let y): return (.date, y != nil)
        case .setMonth, .setDay: return (.date, tags.ownSortDate != nil)
        // Saying a date is uncertain takes back its check; saying it is certain checks it.
        case .setDateUncertain(let on): return (.date, !on && (tags.ownSortDate != nil))
        case .setSentWith(let d): return (.sentWith, d != nil)
        case .setSentWithUncertain(let on): return (.sentWith, !on && tags.sentWith != nil)
        default: return nil
        }
    }

    private static func adding(check field: CheckableField, to delta: TagDelta, given tags: DocumentTags) -> TagDelta {
        guard !tags.checkedFields.contains(field) else { return delta }
        var d = delta
        d.add.append(field.token)
        return d
    }

    private static func removing(check field: CheckableField, from delta: TagDelta, given tags: DocumentTags) -> TagDelta {
        var d = delta
        d.remove += tokens(in: tags) { CheckableField(token: $0) == field }
        return d
    }

    /// The delta for one op: the value change alone, with no check added or removed (`setChecked` aside).
    public static func delta(for op: TagEditOp, given tags: DocumentTags) -> TagDelta {
        switch op {
        case .setChecked(let field, let on):
            if on {
                // A date is checked only where there is one, so a group's "check all" skips the undated files.
                // Item fields are on page 2, which tags cannot see: the caller checks only a value it shows.
                let hasNoValue = (field == .date && tags.ownSortDate == nil)
                    || (field == .sentWith && tags.sentWith == nil)
                return tags.checkedFields.contains(field) || hasNoValue ? TagDelta() : TagDelta(add: [field.token])
            }
            return TagDelta(remove: tokens(in: tags) { CheckableField(token: $0) == field })
        case .addSubject(let s):
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? TagDelta() : TagDelta(add: [t])
        case .removeSubject(let s):
            return TagDelta(remove: [s])
        case .setYear(let y):
            if let y, !ArchiveDate.supportedYears.contains(y) { return TagDelta() }
            if tags.historicalDate != nil || y.map({ $0 < 100 }) == true {
                return delta(for: .setDate(y.flatMap { ArchiveDate(year: $0) }), given: tags)
            }
            let remove = [tags.yearToken, tags.decadeToken].compactMap { $0 }
            return TagDelta(add: y.map { [String($0)] } ?? [], remove: remove)
        case .setMonth(let m):
            return TagDelta(add: m.map { [monthToken($0)] } ?? [], remove: tags.monthToken.map { [$0] } ?? [])
        case .setDay(let d):
            return TagDelta(add: d.map { ["Day \($0)"] } ?? [], remove: tags.dayToken.map { [$0] } ?? [])
        case .setDate(let d):
            // Names ONLY the tokens this file consumed for the four facets, as `setYear` does. The same tokens
            // already there (in any order), or the same date in an older spelling (`03 March`): no write, so an
            // unchanged field never rewrites a file's Month tag to drop its zero.
            let remove = [tags.yearToken, tags.monthToken, tags.dayToken, tags.decadeToken, tags.historicalDateToken].compactMap { $0 }
            let add = d.map(dateTokens(for:)) ?? []
            let present = remove.map { token -> String in
                let t = token.trimmingCharacters(in: .whitespaces)
                return DocumentTags.parseMonth(t).map { monthToken($0.number) } ?? t
            }
            if Set(present) == Set(add) { return TagDelta() }
            return TagDelta(add: add, remove: remove)
        case .setDateUncertain(let on):
            if on {
                return tags.dateUncertain ? TagDelta() : TagDelta(add: ["Date Uncertain"])
            } else {
                return tags.dateUncertain ? TagDelta(remove: tokens(in: tags) { $0.caseInsensitiveCompare("Date Uncertain") == .orderedSame }) : TagDelta()
            }
        case .setQuality(let q):
            // Unrated is the ABSENCE of a token, so a clear (and any off-scale value) adds nothing —
            // `Q0` is never written. The removal NAMES the one token this file consumed for the facet
            // — though note the writer matches by VALUE, so a duplicate copy of that same token which
            // `parse` had demoted to `.subjects` goes with it (Reader `TagWriter.apply`). The end state is
            // the intended one (one rating, no orphan), but it is not literally "one token removed".
            // The removal is the token this file consumed for the facet,
            // whichever spelling it used, so setting or clearing a rating on a legacy `P8`-`P10` file
            // retires that token instead of leaving two ratings on the same file.
            return TagDelta(add: DocumentTags.qualityTag(for: q).map { [$0] } ?? [],
                            remove: tags.qualityToken.map { [$0] } ?? [])
        case .setItemType(let t):
            let remove = ItemType.allCases.filter { $0 != t }.map(\.tokenName)
            let staleColour = tags.itemTypeFromColour.map { $0 != t } ?? false
            return TagDelta(add: t.map { [$0.tokenName] } ?? [], remove: remove,
                            color: staleColour ? .clear : nil)
        case .setSentWith(let d):
            // Names ONLY the one token this file consumed for the facet, so a malformed lookalike or a
            // different demoted date is untouched. The writer matches by VALUE, so an identical demoted
            // copy goes with it (as for `setQuality`) — the intended end state. Same value: no write.
            let new = d.map(SentWithTag.token(for:))
            if let new, new == tags.sentWithToken { return TagDelta() }
            var remove = tags.sentWithToken.map { [$0] } ?? []
            if d == nil, tags.sentWithUncertain { remove += tokens(in: tags) { $0 == SentWithTag.uncertainToken } }
            return TagDelta(add: new.map { [$0] } ?? [], remove: remove)
        case .setSentWithUncertain(let on):
            if on {
                return tags.sentWithUncertain || tags.sentWith == nil
                    ? TagDelta() : TagDelta(add: [SentWithTag.uncertainToken])
            }
            return tags.sentWithUncertain
                ? TagDelta(remove: tokens(in: tags) { $0 == SentWithTag.uncertainToken }) : TagDelta()
        }
    }

    /// The delta that turns a file's current subject tokens (`old` = `file.subjects`) into the edited
    /// set (`new`) produced by the inline token editor — a single `TagDelta` so one editing session is
    /// one write + one undo step. SUBJECTS ONLY: date/quality/read/color facets are edited by their own
    /// cells and never appear in `new`, so they are neither added nor removed here. Pure/testable.
    /// Tags that differ only in case are one tag (`tagKey`), so re-typing one in another case changes nothing.
    public static func subjectDelta(from old: [String], to new: [String]) -> TagDelta {
        func key(_ s: String) -> String { tagKey(s.trimmingCharacters(in: .whitespaces)) }
        let newKeys = Set(new.map(key))
        var seen = Set(old.map(key))
        var added: [String] = []
        for t in new {
            let k = key(t)
            guard !k.isEmpty, !seen.contains(k) else { continue }
            seen.insert(k)
            added.append(t.trimmingCharacters(in: .whitespaces))
        }
        let removed = old.filter { !newKeys.contains(key($0)) }
        return TagDelta(add: added, remove: removed)
    }

    /// Raw tokens (verbatim) of `tags` matching a predicate on the trimmed token.
    private static func tokens(in tags: DocumentTags, where predicate: (String) -> Bool) -> [String] {
        tags.raw.filter { predicate($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// The facet tokens an own date is written as: `1950s`; `1958`; `1958`, `3 March`; `1958`, `3 March`, `Day 12`.
    public static func dateTokens(for d: ArchiveDate) -> [String] {
        if d.requiresWholeDateTag { return [DocumentTags.historicalDatePrefix + d.wireValue] }
        if d.precision == .decade { return ["\(d.year)s"] }
        return [String(d.year)] + (d.month.map { [monthToken($0)] } ?? []) + (d.day.map { ["Day \($0)"] } ?? [])
    }

    /// The Month tag for a 1...12 month, written with no leading zero (`3 March`; owner, 2026-11-13). Readers
    /// accept `03 March` as well (`SPEC/tag-format.md`); sort a Month by its number, never by this text.
    public static func monthToken(_ m: Int) -> String {
        "\(m) " + DocumentTags.monthNames[m - 1]
    }
}

/// Summary of a facet across a selection, for the group tag editor (Finder-style tri-state).
public struct GroupTagSummary: Sendable, Equatable {
    public var count: Int
    public var subjectsOnAll: [String]
    public var subjectsOnSome: [String]
    public var commonYear: Int??
    public var commonQuality: Int??
    public var commonReadState: ReadState??
    public var commonItemType: ItemType??

    public init(_ files: [DocumentTags]) {
        count = files.count
        guard let first = files.first else {
            subjectsOnAll = []; subjectsOnSome = []
            commonYear = nil; commonQuality = nil
            commonReadState = nil; commonItemType = nil
            return
        }
        // By tag identity (`tagKey`): "Lincoln" on one file and "lincoln" on another are on both, shown
        // in the first spelling met.
        var spelling: [String: String] = [:]
        for f in files { for s in f.subjects where spelling[tagKey(s)] == nil { spelling[tagKey(s)] = s } }
        let subjectSets = files.map { Set($0.subjects.map(tagKey)) }
        let all = subjectSets.dropFirst().reduce(subjectSets[0]) { $0.intersection($1) }
        let union = subjectSets.reduce(into: Set<String>()) { $0.formUnion($1) }
        func shown(_ keys: Set<String>) -> [String] {
            keys.compactMap { spelling[$0] }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        subjectsOnAll = shown(all)
        subjectsOnSome = shown(union.subtracting(all))

        commonYear = Self.common(files.map(\.year))
        commonQuality = Self.common(files.map(\.quality))
        commonReadState = Self.common(files.map(\.readState))
        commonItemType = Self.common(files.map(\.itemType))
        _ = first
    }

    private static func common<T: Equatable>(_ values: [T]) -> T? {
        guard let f = values.first else { return nil }
        return values.allSatisfy { $0 == f } ? .some(f) : nil
    }
}
