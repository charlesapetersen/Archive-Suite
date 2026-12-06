import SwiftUI
import ArchiveCore
import ArchiveCoreUI
import AppKit

/// The tag-**filter** field: the selected subject filters ARE the tokens, shown *inside* the field
/// (owner design, 2026-07-16). Type to autocomplete from the corpus's existing subjects; Return/comma
/// adds a filter; selecting a token + ⌫ removes it. Read-only over the corpus — it only feeds the
/// in-memory `LibraryFilter` and never touches `TagWriter`.
///
/// **Why a token field (the BUG-3 fix).** The selected filters used to render as separate chip buttons
/// *beside* an "Add tag filter…" combo box, inside a single-row filter bar that already sits near the
/// window width. Each added chip widened the bar's hard-minimum width, which tipped the whole content
/// column past the window, so the root `HStack` re-centered and visibly shifted the file table left.
/// Tokens live INSIDE this bounded, single-line, horizontally-scrolling field, which also has LOW
/// horizontal compression resistance — so it yields width rather than forcing its parent wider, and
/// adding filters adds **zero** width to the bar. The shift is fixed by construction instead of by
/// tuning a container's width (two container attempts — a capped `ScrollView` and a wrapping
/// `FlowLayout` — each traded one glitch for another; see ArchiveReader/KNOWN_ISSUES_HISTORY.md).
struct SubjectFilterTokenField: NSViewRepresentable {
    @Binding var subjects: Set<String>
    var suggestions: [String]
    var placeholder: String
    var focusToken: Int = 0        // bump to request keyboard focus (⌘L)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FilterTokenField {
        let tf = FilterTokenField()
        tf.delegate = context.coordinator
        tf.tokenStyle = .rounded
        tf.bezelStyle = .roundedBezel
        tf.isBordered = true
        tf.drawsBackground = true
        tf.placeholderString = placeholder
        tf.tokenizingCharacterSet = CharacterSet(charactersIn: ",")   // comma tokenizes; Return commits
        tf.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        tf.lineBreakMode = .byTruncatingTail
        tf.usesSingleLineMode = true
        if let cell = tf.cell as? NSTokenFieldCell { cell.wraps = false; cell.isScrollable = true }
        // Compressible + non-greedy: the field yields horizontal space instead of forcing the filter bar
        // (and thus the content column) wider. This is what keeps the file table from shifting.
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.setAccessibilityLabel("Filter by tags")
        tf.setAccessibilityIdentifier("ar.filter.tagField")
        tf.objectValue = subjects.sorted()
        return tf
    }

    func updateNSView(_ tf: FilterTokenField, context: Context) {
        context.coordinator.parent = self
        tf.placeholderString = placeholder
        // Freeze while the user is editing (as the list's tag cell does): a re-render must not clobber an
        // in-progress edit. When idle, re-sync from the model so an external change — a tag-cloud click,
        // "Clear", or a smart-folder scope — shows up as tokens here.
        if tf.currentEditor() == nil {
            let want = subjects.sorted()
            if ((tf.objectValue as? [String]) ?? []) != want { tf.objectValue = want }
        }
        if focusToken != context.coordinator.lastFocusToken {          // ⌘L requested focus
            context.coordinator.lastFocusToken = focusToken
            if focusToken != 0 { tf.requestKeyboardFocus() }
        }
    }

    final class FilterTokenField: NSTokenField {
        private var focusPending = false

        func requestKeyboardFocus() {
            focusPending = true
            focusWhenAttached()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusWhenAttached()
        }

        // The filter popover can create the field before attaching its window.
        private func focusWhenAttached() {
            guard focusPending, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.focusPending, let window = self.window else { return }
                window.makeKey()
                let focused = window.makeFirstResponder(self)
                if focused { self.selectText(nil) }
                self.focusPending = !focused
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTokenFieldDelegate {
        var parent: SubjectFilterTokenField
        var lastFocusToken = 0

        init(_ parent: SubjectFilterTokenField) { self.parent = parent }

        /// Autocomplete the token being typed from the corpus's existing subjects (case-insensitive
        /// prefix match; drops an already-complete match), so filters stay in the real vocabulary. A space keeps
        /// what was typed, as in the other tag fields (`TagEntry`).
        func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String,
                        indexOfToken tokenIndex: Int,
                        indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
            // The first one is filled in whatever its case: a filter is meant to name a real subject.
            TagEntry.completions(for: substring, in: parent.suggestions)
        }

        /// ADDs come through here (Return, comma, a completion pick, or blur auto-tokenizing typed text).
        /// Additions are taken ONLY from this callback — never from `controlTextDidChange` — because a
        /// half-typed substring can appear in `objectValue` before it is tokenized, and pushing that would
        /// filter on a partial word with every keystroke. Deferred to the next runloop turn so the model
        /// isn't mutated inside the delegate call.
        func tokenField(_ tokenField: NSTokenField, shouldAdd tokens: [Any], at index: Int) -> [Any] {
            let added = tokens.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }
                              .filter { !$0.isEmpty }
            if !added.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.parent.subjects = Self.union(self.parent.subjects, added)
                }
            }
            return tokens
        }

        /// REMOVALs (select a token + ⌫) have no dedicated delegate callback, so detect them here — but
        /// only ever *subtract*, so a partially-typed substring can never add a filter (see `shouldAdd`).
        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTokenField else { return }
            let tokens = Set(((tf.objectValue as? [String]) ?? [])
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty })
            let removed = parent.subjects.subtracting(tokens)
            if !removed.isEmpty { parent.subjects.subtract(removed) }
        }

        /// On blur, reconcile in both directions — this is where text typed but never Return'd gets
        /// auto-tokenized by `NSTokenField` and becomes a filter (WYSIWYG, matching the inline tag
        /// editor's owner-chosen behaviour: typed text sticks; a wrong filter is removable with ⌫).
        func controlTextDidEndEditing(_ obj: Notification) {
            guard let tf = obj.object as? NSTokenField else { return }
            let tokens = Set(((tf.objectValue as? [String]) ?? [])
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty })
            let kept = parent.subjects.intersection(tokens)
            let merged = Self.union(kept, tokens.subtracting(kept))
            if merged != parent.subjects { parent.subjects = merged }
        }

        /// `subjects` plus each of `added` that is not already there in some case: tags that differ only in
        /// case are one tag (W40.fix-tags-case-insensitive), so typing "lincoln" beside "Lincoln" adds nothing.
        static func union(_ subjects: Set<String>, _ added: some Sequence<String>) -> Set<String> {
            var out = subjects
            var keys = Set(subjects.map(tagKey))
            for t in added where keys.insert(tagKey(t)).inserted { out.insert(t) }
            return out
        }
    }
}
