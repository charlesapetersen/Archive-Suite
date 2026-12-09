import CoreGraphics

/// Fits the note list's shown columns to the width the list has (S-221, `W50.rc2-notes-s221-verify`). AppKit's
/// column autoresizing only spreads a *change* in the table's width, so columns that start wider than the list stay
/// wider, behind a horizontal scroll: the defaults came to 878 pt against a 523 pt list at the window's opening size.
/// The surface budget allows no horizontal scroll for the default columns on a 13–14" laptop (root CLAUDE.md,
/// "Progressive disclosure", rule 5).
enum NotesColumnFit {
    struct Column: Equatable {
        var preferred: CGFloat
        var min: CGFloat
        var max: CGFloat
    }

    /// Whole-point widths for `columns`, in order, that add up to no more than `available` (the list's clip less the
    /// cell spacing) whenever their minimums allow. Too wide: each column gives up width in proportion to how far it
    /// is above its minimum, so the title and the tags give most and the narrow icon column next to none. Narrower
    /// than the list: the preferred widths, and the last column takes the rest up to its maximum, as AppKit's
    /// last-column autoresizing would. Minimums that cannot fit are kept; nothing goes below its minimum.
    static func widths(_ columns: [Column], available: CGFloat) -> [CGFloat] {
        guard !columns.isEmpty else { return [] }
        let preferred = columns.map { Swift.max($0.min, Swift.min($0.max, $0.preferred)) }
        let total = preferred.reduce(0, +)
        if total <= available {
            var out = preferred.map { $0.rounded(.down) }
            let last = out.count - 1
            out[last] = Swift.min(columns[last].max, out[last] + (available - out.reduce(0, +)).rounded(.down))
            return out
        }
        let slack = zip(preferred, columns).map { $0 - $1.min }
        let totalSlack = slack.reduce(0, +)
        let excess = total - available
        guard totalSlack > excess else { return columns.map { $0.min.rounded(.up) } }
        let share = excess / totalSlack
        var out = zip(preferred, slack).map { ($0 - $1 * share).rounded(.down) }
        // Rounding down only ever frees width; give a whole point back to the last column if one is spare.
        let last = out.count - 1
        out[last] = Swift.min(columns[last].max, out[last] + (available - out.reduce(0, +)).rounded(.down))
        return zip(out, columns).map { Swift.max($0, $1.min.rounded(.up)) }
    }
}
