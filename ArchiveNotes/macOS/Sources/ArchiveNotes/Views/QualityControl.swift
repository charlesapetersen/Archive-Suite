import SwiftUI

/// Quality rating control (W19.q4 — front-matter `quality` 0...3, 3 = highest). Purely
/// presentational: it renders the current rating and calls `onSet`, so the metadata inspector owns
/// the write (→ `NotesNavigationModel.setQuality` → `NotesModel`, which mirrors valid Q1...Q3 only
/// onto this note's own `.md`). Modeled on Reader's `TagEditorView.prioritySection` facet row.
///
/// A facet-button row **None · 1 · 2 · 3** with the current value highlighted — the explicit
/// "group / inspector" control from 06-viewers §8.
struct QualityFacetRow: View {
    let quality: Int?
    /// Several notes with different ratings (W49.notes-multiselect-actions): no button is highlighted.
    var isMixed = false
    var identifier = "an.detail.quality"
    let onSet: (Int?) -> Void

    var body: some View {
        HStack(spacing: 6) {
            facetButton("None", current: !isMixed && quality == nil) { onSet(nil) }
            ForEach(1...3, id: \.self) { q in
                facetButton("\(q)", current: !isMixed && quality == q) { onSet(q) }
            }
        }
        // A container, so the buttons keep their own labels under the row's identifier.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func facetButton(_ label: String, current: Bool, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.bordered)
            .tint(current ? .accentColor : nil)
    }
}

/// Compact quality editor for a virtualized table row. The parent supplies the item's current
/// value every time the row is reused; selection alone never writes front matter.
struct QualityInlineMenu: View {
    let itemID: UUID
    let quality: Int?
    let onSet: (Int?) -> Void

    var ratingDisplay: (label: String, accessibilityValue: String, isRated: Bool) {
        guard let q = quality, (1...3).contains(q) else { return ("—", "None", false) }
        return (String(repeating: "★", count: q), "Quality \(q)", true)
    }

    var body: some View {
        let display = ratingDisplay
        Menu {
            Button("None") { onSet(nil) }
            ForEach(1...3, id: \.self) { value in
                Button("Quality \(value)") { onSet(value) }
            }
        } label: {
            HStack(spacing: 3) {
                Text(display.label)
                    .foregroundStyle(display.isRated ? Color.yellow : Color.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // One element for the menu: under the plain style each child became a menu button of its own.
            .accessibilityElement(children: .combine)
        }
        // A plain button draws the label as written. The borderless menu style split it into its own image and
        // title, drawing "⌄ ★★★" centred in the cell, and ignored the label's frame (S-230).
        .menuStyle(.button)
        .buttonStyle(.plain)
        // The label already draws its own small chevron; the menu's indicator made it "⌄ ★★★ ⌄".
        .menuIndicator(.hidden)
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Quality")
        .accessibilityValue(display.accessibilityValue)
        .accessibilityIdentifier("an.cell.quality.\(itemID.uuidString)")
    }
}
