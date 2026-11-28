import SwiftUI

/// Holds edits to the current review draft. The pipeline still applies the draft only on confirmation.
@MainActor
@Observable
final class ReviewUndoHistory {
    private struct Edit {
        let labelRowID: UUID?
        let undo: () -> Void
        let redo: () -> Void
    }

    private var past: [Edit] = []
    private var future: [Edit] = []
    @ObservationIgnored private(set) var isReplaying = false

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    func tracking<Value: Equatable>(_ draft: Binding<Value>, labelRowID: UUID? = nil) -> Binding<Value> {
        Binding(
            get: { draft.wrappedValue },
            set: { [weak self] value in
                let previous = draft.wrappedValue
                guard previous != value else { return }
                draft.wrappedValue = value
                self?.record(draft, from: previous, to: value, labelRowID: labelRowID)
            }
        )
    }

    /// Record a committed field edit. A text field applies its text as it is typed, then
    /// calls this once on Return or focus loss. Native text undo still works while it has focus.
    func record<Value: Equatable>(_ draft: Binding<Value>, from previous: Value, to value: Value,
                                  labelRowID: UUID? = nil) {
        guard previous != value else { return }
        past.append(Edit(labelRowID: labelRowID, undo: { draft.wrappedValue = previous },
                         redo: { draft.wrappedValue = value }))
        future.removeAll()
    }

    func discardLabelEdits(for rowIDs: Set<UUID>) {
        func displaced(_ edit: Edit) -> Bool { edit.labelRowID.map { rowIDs.contains($0) } ?? false }
        past.removeAll(where: displaced)
        future.removeAll(where: displaced)
    }

    func undo() {
        guard let edit = past.popLast() else { return }
        isReplaying = true
        edit.undo()
        isReplaying = false
        future.append(edit)
    }

    func redo() {
        guard let edit = future.popLast() else { return }
        isReplaying = true
        edit.redo()
        isReplaying = false
        past.append(edit)
    }

    func handleKey(_ press: KeyPress) -> KeyPress.Result {
        switch press.modifiers {
        case .command:
            undo()
        case [.command, .shift]:
            redo()
        default:
            return .ignored
        }
        return .handled
    }
}

struct ReviewUndoButtons: View {
    let history: ReviewUndoHistory
    var usesKeyboardShortcuts = true

    var body: some View {
        Button("Undo") { history.undo() }
            .keyboardShortcut(usesKeyboardShortcuts ? KeyboardShortcut("z", modifiers: .command) : nil)
            .disabled(!history.canUndo)
            .accessibilityIdentifier("ap.review.undo")
        Button("Redo") { history.redo() }
            .keyboardShortcut(usesKeyboardShortcuts ? KeyboardShortcut("z", modifiers: [.command, .shift]) : nil)
            .disabled(!history.canRedo)
            .accessibilityIdentifier("ap.review.redo")
    }
}
