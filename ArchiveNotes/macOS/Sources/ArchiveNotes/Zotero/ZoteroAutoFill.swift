import Foundation
import ArchiveCore
import ArchiveNotesCore

// MARK: - CSL → front-matter mapping (00-overview §D.4)

extension ZoteroCSLItem {

    /// Title mapped to the front-matter `title` (trimmed); nil when absent/empty.
    var mappedTitle: String? {
        guard let t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return t
    }

    /// CSL date-parts may have a second endpoint. CSL's negative years count BCE directly
    /// (-1 is 1 BCE); convert them to ArchiveDate's astronomical numbering (0 is 1 BCE).
    func mappedDate() -> (date: String?, precision: Item.DatePrecision?) {
        if let rows = issued?.dateParts, let first = rows.first, let year = Self.astronomicalYear(first) {
            if rows.count == 2, let start = Self.endpoint(first), let end = Self.endpoint(rows[1]),
               let range = ArchiveDate(start: start, end: end) {
                return Item.frontMatterDate(range)
            }
            // For a single date keep the available precision, dropping an impossible day or month.
            let parts = [year] + first.dropFirst().prefix(2)
            let precision: Item.DatePrecision = parts.count == 3 ? .day : parts.count == 2 ? .month : .year
            return Item.normalizedDate(parts.map(String.init).joined(separator: "-"), precision: precision)
        }
        if let raw = issued?.raw {
            if case .historical(let date) = DateFieldEntry.parse(raw) {
                return Item.frontMatterDate(date)
            }
            // Keep the existing first-year fallback for free-form CSL text.
            guard let match = raw.range(of: "\\d{4}", options: .regularExpression) else { return (nil, nil) }
            return (String(raw[match]), .year)
        }
        return (nil, nil)
    }

    private static func astronomicalYear(_ parts: [Int]) -> Int? {
        guard let year = parts.first, year != 0 else { return nil }
        return year < 0 ? year + 1 : year
    }

    private static func endpoint(_ parts: [Int]) -> ArchiveDate? {
        guard (1...3).contains(parts.count), let year = astronomicalYear(parts) else { return nil }
        return ArchiveDate(year: year, month: parts.count >= 2 ? parts[1] : nil,
                           day: parts.count == 3 ? parts[2] : nil)
    }
}

// MARK: - Auto-fill plan

/// A front-matter field the auto-fill action can populate from Zotero.
enum AutoFillField: String, CaseIterable, Sendable, Hashable {
    case title, date
}

/// The set of proposed front-matter changes from a fetched Zotero CSL item,
/// diffed against the note's current values (00-overview §D.5).
///
/// Only fields whose proposed value is non-empty **and** differs from the note's
/// current value appear in `changes`. The default selection policy is
/// **fill-empty**: empty fields are pre-selected; replacements of a non-empty
/// value are left for the user to confirm.
struct AutoFillPlan: Equatable, Sendable {

    /// One diffed field: what to show in the confirmation sheet + default state.
    struct FieldChange: Equatable, Sendable {
        let field: AutoFillField
        let currentDisplay: String
        let proposedDisplay: String
        /// True when the note already has a non-empty value for this field.
        let isReplacement: Bool
        /// Fill empty fields by default; ask before replacing a non-empty value.
        var defaultSelected: Bool { !isReplacement }
    }

    var proposedTitle: String?
    var proposedDate: String?
    var proposedDatePrecision: Item.DatePrecision?
    var changes: [FieldChange]

    var isEmpty: Bool { changes.isEmpty }

    /// The fields pre-selected under the fill-empty default policy.
    var defaultSelection: Set<AutoFillField> {
        Set(changes.filter(\.defaultSelected).map(\.field))
    }

    /// Build a plan by diffing a fetched CSL item against the note's current values.
    static func make(from csl: ZoteroCSLItem, item: Item) -> AutoFillPlan {
        var changes: [FieldChange] = []

        let title = csl.mappedTitle
        if let title, title != item.title {
            changes.append(FieldChange(
                field: .title,
                currentDisplay: item.title,
                proposedDisplay: title,
                isReplacement: !item.title.isEmpty))
        }

        let (date, precision) = csl.mappedDate()
        if let date, date != item.date {
            changes.append(FieldChange(
                field: .date,
                currentDisplay: Item.archiveDate(item.date, precision: item.datePrecision)?.display ?? item.date ?? "",
                proposedDisplay: Item.archiveDate(date, precision: precision)?.display ?? date,
                isReplacement: item.date != nil))
        }

        return AutoFillPlan(
            proposedTitle: title,
            proposedDate: date,
            proposedDatePrecision: precision,
            changes: changes)
    }

    /// Apply the selected fields to a copy of `item`. Unselected fields are
    /// untouched; `date` carries its precision. Fields absent from `changes`
    /// can never be selected, so this only ever writes genuine changes.
    func apply(selected: Set<AutoFillField>, to item: Item) -> Item {
        var out = item
        if selected.contains(.title), let title = proposedTitle {
            out.title = title
        }
        if selected.contains(.date), let date = proposedDate {
            out.date = date
            out.datePrecision = proposedDatePrecision
        }
        return out
    }
}
