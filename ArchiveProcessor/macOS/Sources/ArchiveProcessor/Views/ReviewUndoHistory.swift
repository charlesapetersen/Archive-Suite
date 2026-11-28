import SwiftUI

/// Holds edits to the current review draft. The pipeline still applies the draft only on confirmation.
@MainActor
@Observable
final class ReviewUndoHistory {
    private struct Edit {
        let undo: () -> Void
        let redo: () -> Void
    }

    private var past: [Edit] = []
    private var future: [Edit] = []

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    func tracking<Value: Equatable>(_ draft: Binding<Value>) -> Binding<Value> {
        Binding(
            get: { draft.wrappedValue },
            set: { [weak self] value in
                let previous = draft.wrappedValue
                guard previous != value else { return }
                draft.wrappedValue = value
                self?.past.append(Edit(
                    undo: { draft.wrappedValue = previous },
                    redo: { draft.wrappedValue = value }
                ))
                self?.future.removeAll()
            }
        )
    }

    func undo() {
        guard let edit = past.popLast() else { return }
        edit.undo()
        future.append(edit)
    }

    func redo() {
        guard let edit = future.popLast() else { return }
        edit.redo()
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

    var body: some View {
        Button("Undo") { history.undo() }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!history.canUndo)
            .accessibilityIdentifier("ap.review.undo")
        Button("Redo") { history.redo() }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!history.canRedo)
            .accessibilityIdentifier("ap.review.redo")
    }
}
