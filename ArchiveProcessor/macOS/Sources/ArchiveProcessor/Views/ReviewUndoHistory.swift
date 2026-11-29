import SwiftUI

/// Holds edits to the current review draft. The pipeline still applies the draft only on confirmation.
@MainActor
@Observable
final class ReviewUndoHistory {
    struct Draft {
        let id: UUID
        let prepareReplay: () -> Bool
    }

    private struct Edit {
        let labelRowID: UUID?
        let draftID: UUID?
        let undo: () -> Bool
        let redo: () -> Bool
    }

    private var past: [Edit] = []
    private var future: [Edit] = []
    @ObservationIgnored private var fieldEdit: (name: String, finish: () -> Void)?
    @ObservationIgnored private(set) var isReplaying = false

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var canUndoLabelEdit: Bool { past.last?.labelRowID != nil }
    var canRedoLabelEdit: Bool { future.last?.labelRowID != nil }

    func tracking<Value: Equatable>(_ draft: Binding<Value>, labelRowID: UUID? = nil,
                                    draftScope: Draft? = nil, onReplay: @escaping () -> Void = {}) -> Binding<Value> {
        Binding(
            get: { draft.wrappedValue },
            set: { [weak self] value in
                self?.finishFieldEdit()
                let previous = draft.wrappedValue
                guard previous != value else { return }
                draft.wrappedValue = value
                self?.record(draft, from: previous, to: value, labelRowID: labelRowID,
                             draftScope: draftScope, onReplay: onReplay)
            }
        )
    }

    /// Record a committed field edit. A text field applies its text as it is typed, then
    /// calls this once on Return or focus loss. Native text undo still works while it has focus.
    func record<Value: Equatable>(_ draft: Binding<Value>, from previous: Value, to value: Value,
                                  labelRowID: UUID? = nil, draftScope: Draft? = nil,
                                  onReplay: @escaping () -> Void = {}) {
        guard previous != value else { return }
        func apply(_ selection: Value) -> Bool {
            guard draftScope?.prepareReplay() != false else { return false }
            draft.wrappedValue = selection
            onReplay()
            return true
        }
        recordDecision(labelRowID: labelRowID, draftID: draftScope?.id,
                       undo: { apply(previous) }, redo: { apply(value) })
    }

    func record(labelRowID: UUID? = nil, undo: @escaping () -> Void, redo: @escaping () -> Void) {
        recordDecision(labelRowID: labelRowID, undo: {
            undo()
            return true
        }, redo: {
            redo()
            return true
        })
    }

    /// A cross-dialog edit can refuse a replay when its saved inputs or journal no longer match.
    func recordDecision(labelRowID: UUID? = nil, draftID: UUID? = nil,
                        undo: @escaping () -> Bool, redo: @escaping () -> Bool) {
        past.append(Edit(labelRowID: labelRowID, draftID: draftID, undo: undo, redo: redo))
        future.removeAll()
    }

    func beginFieldEdit<Value: Equatable>(_ name: String, _ draft: Binding<Value>,
                                          draftScope: Draft? = nil, onReplay: @escaping () -> Void) {
        guard fieldEdit?.name != name else { return }
        finishFieldEdit()
        let previous = draft.wrappedValue
        fieldEdit = (name, { [weak self] in
            self?.record(draft, from: previous, to: draft.wrappedValue, draftScope: draftScope, onReplay: onReplay)
        })
    }

    func finishFieldEdit(_ name: String? = nil) {
        guard let fieldEdit, name == nil || fieldEdit.name == name else { return }
        self.fieldEdit = nil
        fieldEdit.finish()
    }

    func discardDraftEdits(for id: UUID) {
        past.removeAll { $0.draftID == id }
        future.removeAll { $0.draftID == id }
    }

    func discardLabelEdits(for rowIDs: Set<UUID>) {
        func displaced(_ edit: Edit) -> Bool { edit.labelRowID.map { rowIDs.contains($0) } ?? false }
        past.removeAll(where: displaced)
        future.removeAll(where: displaced)
    }

    func undo() {
        finishFieldEdit()
        guard let edit = past.popLast() else { return }
        if replay(edit.undo) { future.append(edit) } else { past.append(edit) }
    }

    func redo() {
        finishFieldEdit()
        guard let edit = future.popLast() else { return }
        if replay(edit.redo) { past.append(edit) } else { future.append(edit) }
    }

    private func replay(_ action: () -> Bool) -> Bool {
        isReplaying = true
        defer { isReplaying = false }
        return action()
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
    var labelEditsOnly = false

    var body: some View {
        Button("Undo") { history.undo() }
            .keyboardShortcut(usesKeyboardShortcuts ? KeyboardShortcut("z", modifiers: .command) : nil)
            .disabled(labelEditsOnly ? !history.canUndoLabelEdit : !history.canUndo)
            .accessibilityIdentifier("ap.review.undo")
        Button("Redo") { history.redo() }
            .keyboardShortcut(usesKeyboardShortcuts ? KeyboardShortcut("z", modifiers: [.command, .shift]) : nil)
            .disabled(labelEditsOnly ? !history.canRedoLabelEdit : !history.canRedo)
            .accessibilityIdentifier("ap.review.redo")
    }
}
