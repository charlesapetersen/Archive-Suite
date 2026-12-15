import AppKit
import ArchiveCore
import ArchiveCoreUI
import SwiftUI

/// The same native token editor as Reader's inline tags. AppKit owns the caret, selection,
/// completion list and Left/Right/Delete behavior while the card owns the committed tags.
struct ManualSubjectField: NSViewRepresentable {
    @Binding var tags: [String]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTokenField {
        let field = NSTokenField()
        field.delegate = context.coordinator
        field.tokenStyle = .rounded
        field.bezelStyle = .roundedBezel
        field.isBordered = true
        field.drawsBackground = true
        field.placeholderString = "Add tags…"
        field.tokenizingCharacterSet = CharacterSet(charactersIn: ",")
        field.usesSingleLineMode = true
        if let cell = field.cell as? NSTokenFieldCell {
            cell.wraps = false
            cell.isScrollable = true
        }
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Subject tags")
        field.setAccessibilityIdentifier("ap.manual.subjects")
        field.objectValue = tags
        return field
    }

    func updateNSView(_ field: NSTokenField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // A SwiftUI redraw during an edit must keep the inline suggestion and token selection.
        // A revision from Review Undo/Redo must replace the field contents.
        if coordinator.committed != tags {
            coordinator.committed = tags
            field.objectValue = tags
        }
    }

    @MainActor final class Coordinator: NSObject, NSTokenFieldDelegate {
        var parent: ManualSubjectField
        var committed: [String]

        init(_ parent: ManualSubjectField) {
            self.parent = parent
            committed = parent.tags
        }

        func tokenField(_ field: NSTokenField, completionsForSubstring substring: String,
                        indexOfToken tokenIndex: Int, indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
            let existing = Set(committed.map(tagKey))
            let subjects = SystemTagsProvider.shared.tags.filter { !existing.contains(tagKey($0)) }
            let matches = TagEntry.completions(for: substring, in: subjects)
            selectedIndex?.pointee = TagEntry.filledInIndex(for: substring, in: matches, among: subjects, anyCase: false)
            return matches
        }

        func tokenField(_ field: NSTokenField, shouldAdd tokens: [Any], at index: Int) -> [Any] {
            var keys = Set(committed.map(tagKey))
            let provider = SystemTagsProvider.shared
            let canonical = tokens.compactMap { $0 as? String }.map {
                provider.spelling(of: $0.trimmingCharacters(in: .whitespacesAndNewlines))
            }.filter { !$0.isEmpty && keys.insert(tagKey($0)).inserted }
            // Let AppKit install the token before reading objectValue. Return keeps focus and
            // Tab moves on, where didEndEditing also catches a newly typed tag or completion.
            DispatchQueue.main.async { [weak self, weak field] in
                if let field { self?.syncIfTokenized(field) }
            }
            return canonical
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTokenField else { return }
            syncIfTokenized(field)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTokenField else { return }
            sync(field)
        }

        private func syncIfTokenized(_ field: NSTokenField) {
            if let editor = field.currentEditor() as? NSTextView, !TagEntry.pendingText(in: editor).isEmpty { return }
            sync(field)
        }

        private func sync(_ field: NSTokenField) {
            let provider = SystemTagsProvider.shared
            var keys = Set<String>()
            let tags = ((field.objectValue as? [String]) ?? []).map {
                provider.spelling(of: $0.trimmingCharacters(in: .whitespacesAndNewlines))
            }.filter { !$0.isEmpty && keys.insert(tagKey($0)).inserted }
            guard tags != committed else { return }
            let added = tags.filter { !committed.contains($0) }
            committed = tags
            parent.tags = tags
            if !added.isEmpty { provider.register(added) }
        }
    }
}
