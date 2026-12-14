import SwiftUI
import ArchiveNotesCore

/// Formatting toolbar shown above the editor, reflecting and driving the current formatting state.
struct FormattingToolbar: View {
    struct ToggleButtonSpec: Equatable {
        let identifier: String
        let systemImage: String
        let accessibilityLabel: String
        let help: String
    }

    static let boldSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.bold", systemImage: "bold", accessibilityLabel: "Bold", help: "Bold (⌘B)")
    static let italicSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.italic", systemImage: "italic", accessibilityLabel: "Italic", help: "Italic (⌘I)")
    static let underlineSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.underline", systemImage: "underline", accessibilityLabel: "Underline", help: "Underline (⌘U)")
    static let highlightSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.highlight", systemImage: "highlighter", accessibilityLabel: "Highlight", help: "Highlight (⇧⌘H)")
    static let linkSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.link", systemImage: "link", accessibilityLabel: "Link", help: "Link (⌘K)")
    static let bulletSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.bullet", systemImage: "list.bullet", accessibilityLabel: "Bulleted List", help: "Bulleted List (⌥⌘U)")
    static let numberedSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.numbered", systemImage: "list.number", accessibilityLabel: "Numbered List", help: "Numbered List (⌥⌘O)")
    static let blockquoteSpec = ToggleButtonSpec(identifier: "an.editor.toolbar.quote", systemImage: "text.quote", accessibilityLabel: "Blockquote", help: "Blockquote (⌥⌘Q)")

    static let allToggleButtonSpecs: [ToggleButtonSpec] = [
        boldSpec, italicSpec, underlineSpec, highlightSpec, linkSpec,
        bulletSpec, numberedSpec, blockquoteSpec
    ]

    @ObservedObject var context: FormattingContext

    var body: some View {
        HStack(spacing: 2) {
            inlineGroup
            Divider().frame(height: 16)
            headingMenu
            Divider().frame(height: 16)
            blockGroup
            Divider().frame(height: 16)
            moreMenu
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(.bar)
    }

    // MARK: - Inline buttons

    private var inlineGroup: some View {
        Group {
            toggleButton(Self.boldSpec, active: context.state.isBold) { context.toggleBold() }
            toggleButton(Self.italicSpec, active: context.state.isItalic) { context.toggleItalic() }
            toggleButton(Self.underlineSpec, active: context.state.isUnderline) { context.toggleUnderline() }
            toggleButton(Self.highlightSpec, active: context.state.isHighlight) { context.toggleHighlight() }
            toggleButton(Self.linkSpec, active: context.state.hasLink) { context.insertLink() }
        }
    }

    // MARK: - Heading picker

    private var headingMenu: some View {
        Menu {
            Button("Body") { context.setPlain() }
            Divider()
            ForEach(1...6, id: \.self) { level in
                Button("Heading \(level)") { context.setHeading(level) }
            }
        } label: {
            Text(headingLabel)
                .font(.system(size: 11))
                .frame(minWidth: 36)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Paragraph style: Body (⌥⌘0) or Heading 1–6 (⌥⌘1–⌥⌘6)")
        .accessibilityIdentifier("an.editor.toolbar.heading")
    }

    private var headingLabel: String {
        if let level = context.state.headingLevel {
            return "H\(level)"
        }
        return "¶"
    }

    // MARK: - Block buttons

    private var blockGroup: some View {
        Group {
            toggleButton(Self.bulletSpec, active: context.state.isUnorderedList) { context.toggleUnorderedList() }
            toggleButton(Self.numberedSpec, active: context.state.isOrderedList) { context.toggleOrderedList() }
            toggleButton(Self.blockquoteSpec, active: context.state.isBlockquote) { context.toggleBlockquote() }
        }
    }

    // MARK: - More formatting (folded programmer styles, W52.ux-notes-calm)

    private var hasMoreActive: Bool {
        context.state.isStrikethrough || context.state.isCode || context.state.isCodeBlock
    }

    private var moreMenu: some View {
        Menu {
            Button { context.toggleStrikethrough() } label: {
                if context.state.isStrikethrough {
                    Label("Strikethrough", systemImage: "checkmark")
                } else {
                    Text("Strikethrough")
                }
            }
            .accessibilityIdentifier("an.editor.toolbar.strikethrough")
            Button { context.toggleInlineCode() } label: {
                if context.state.isCode {
                    Label("Inline Code (⌥⌘C)", systemImage: "checkmark")
                } else {
                    Text("Inline Code (⌥⌘C)")
                }
            }
            .accessibilityIdentifier("an.editor.toolbar.code")
            Button { context.toggleCodeBlock() } label: {
                if context.state.isCodeBlock {
                    Label("Code Block (⌥⌘K)", systemImage: "checkmark")
                } else {
                    Text("Code Block (⌥⌘K)")
                }
            }
            .accessibilityIdentifier("an.editor.toolbar.codeblock")
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .background(hasMoreActive ? Color.accentColor.opacity(0.15) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .help("More formatting: Strikethrough, Inline Code (⌥⌘C), Code Block (⌥⌘K)")
        .accessibilityLabel("More formatting")
        .accessibilityIdentifier("an.editor.toolbar.more")
    }

    // MARK: - Helpers

    private func toggleButton(_ spec: ToggleButtonSpec,
                               active: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: spec.systemImage)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .background(active ? Color.accentColor.opacity(0.15) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        // The owner's notes-2 session (row 5): the icons had no names. The shortcut is the Format menu's.
        // S-293: explicit accessibilityLabel overrides SF Symbol defaults (e.g. text.quote -> "Lyrics").
        .help(spec.help)
        .accessibilityLabel(spec.accessibilityLabel)
        .accessibilityIdentifier(spec.identifier)
    }
}
