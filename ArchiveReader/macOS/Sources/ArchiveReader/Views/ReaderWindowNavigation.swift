import AppKit
import SwiftUI

enum LibraryFocusPane {
    case sidebar, list, search, inspector

    func available(sidebar: Bool, inspector: Bool) -> Self {
        switch self {
        case .sidebar where !sidebar, .inspector where !inspector: return .list
        default: return self
        }
    }
}

/// Route AppKit's discrete swipe-between-pages gesture in the window that owns the history.
/// Two-finger scrolling still belongs to the view under the pointer.
struct ReaderWindowNavigation: NSViewRepresentable {
    var escapeSearch: ((Bool) -> Bool)?
    let move: (Bool) -> Void

    func makeNSView(context: Context) -> EventView { EventView() }

    func updateNSView(_ view: EventView, context: Context) { view.navigation = self }

    final class EventView: NSView {
        var navigation: ReaderWindowNavigation?
        private nonisolated(unsafe) var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .swipe]) { [weak self] event in
                nonisolated(unsafe) let event = event
                return MainActor.assumeIsolated { self?.consumes(event) ?? false } ? nil : event
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        private func consumes(_ event: NSEvent) -> Bool {
            guard let window, window.isKeyWindow, event.window === window, window.attachedSheet == nil,
                  let navigation else { return false }
            if let forward = event.horizontalHistorySwipe {
                navigation.move(forward)
                return true
            }
            guard let key = CommandKey(event: event) else { return false }
            let text = window.firstResponder as? NSTextView
            let editingText = text?.isEditable == true
            if Self.belongsToTextEditor(key), let text, editingText {
                // Menu key equivalents precede the field editor. Let AppKit move the caret.
                text.keyDown(with: event)
                return true
            }
            if (key == CommandKey(.escape, []) || key == CommandKey(".")), text?.hasMarkedText() != true {
                return navigation.escapeSearch?(editingText) ?? false
            }
            return false
        }

        static func belongsToTextEditor(_ key: CommandKey) -> Bool {
            key == ReaderCommand.enclosingFolder.key || key == ReaderCommand.openSelectedDocument.key
                || key == ReaderCommand.previousPage.key || key == ReaderCommand.nextPage.key
        }
    }
}
