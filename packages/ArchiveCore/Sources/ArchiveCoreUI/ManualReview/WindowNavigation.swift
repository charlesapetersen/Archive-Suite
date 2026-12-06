import AppKit
import ArchiveCore
import SwiftUI

/// Registers commands with the window that actually hosts a view, including standalone AppKit
/// review windows. The registration view has no focus or accessibility stop of its own.
@MainActor
public final class WindowNavigation: ObservableObject {
    public typealias Actions = [WindowNavigationAction: () -> Void]
    public static let shared = WindowNavigation()

    @Published public private(set) var available: Set<WindowNavigationAction> = []

    private let registrations = NSHashTable<Registration>.weakObjects()

    private init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didEndSheetNotification, NSWindow.willBeginSheetNotification,
                     NSText.didBeginEditingNotification, NSText.didEndEditingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: nil)
        }
    }

    @discardableResult
    public func perform(_ action: WindowNavigationAction, requiresContentFocus: Bool = false,
                        requiresFilterFocus: Bool = false) -> Bool {
        let candidates = active.filter {
            $0.actions[action] != nil && (!requiresContentFocus || $0.contentFocused)
                && (!requiresFilterFocus || $0.filterFocused)
        }
        let registration = candidates.first { $0.contentFocused || $0.filterFocused } ?? candidates.first
        guard let run = registration?.actions[action] else { return false }
        run()
        return true
    }

    public static var frontWindow: NSWindow? { NSApp?.keyWindow ?? NSApp?.mainWindow }

    private var active: [Registration] {
        guard NSApp?.modalWindow?.isVisible != true, let window = Self.frontWindow,
              window.attachedSheet?.isVisible != true else { return [] }
        return registrations.allObjects.filter { $0.window === window }
    }

    @objc private func windowChanged(_ notification: Notification) {
        refreshAvailability()
    }

    private func refreshAvailability() {
        // SwiftUI updates the registration during its own view pass. Publish after that pass.
        Task { @MainActor in
            var current = Set(active.flatMap { $0.actions.keys })
            if Self.isEditingText {
                current.subtract([.previousItem, .nextItem, .preview, .remove, .find])
            }
            if current != available { available = current }
        }
    }

    public static var isEditingText: Bool {
        let responder = frontWindow?.firstResponder
        if let textView = responder as? NSTextView { return textView.isFieldEditor || textView.isEditable }
        return (responder as? NSTextField)?.isEditable == true
    }

    fileprivate final class Registration: NSView {
        var actions: Actions = [:]
        var contentFocused = false
        var filterFocused = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            WindowNavigation.shared.registrations.add(self)
            WindowNavigation.shared.refreshAvailability()
        }
    }

    fileprivate struct Anchor: NSViewRepresentable {
        let actions: Actions
        let contentFocused: Bool
        let filterFocused: Bool

        func makeNSView(context: Context) -> Registration { Registration() }
        func updateNSView(_ view: Registration, context: Context) {
            let availabilityChanged = Set(view.actions.keys) != Set(actions.keys)
            view.actions = actions
            view.contentFocused = contentFocused
            view.filterFocused = filterFocused
            if availabilityChanged { WindowNavigation.shared.refreshAvailability() }
        }

        static func dismantleNSView(_ view: Registration, coordinator: Void) {
            WindowNavigation.shared.registrations.remove(view)
            WindowNavigation.shared.refreshAvailability()
        }
    }
}

public extension View {
    func windowNavigation(_ actions: WindowNavigation.Actions, contentFocused: Bool = false,
                          filterFocused: Bool = false) -> some View {
        background {
            if !actions.isEmpty {
                WindowNavigation.Anchor(actions: actions, contentFocused: contentFocused, filterFocused: filterFocused)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A transient search field driven by the owning surface's Find and Escape commands.
public struct NavigationFilter: View {
    let title: String
    @Binding var query: String
    @Binding var isFocused: Bool
    let resume: () -> Void
    let close: () -> Void

    public init(_ title: String, query: Binding<String>, focus: Binding<Bool>,
                resume: @escaping () -> Void, close: @escaping () -> Void) {
        self.title = title
        _query = query
        _isFocused = focus
        self.resume = resume
        self.close = close
    }

    public var body: some View {
        HStack {
            FilterField(filter: self)
                .frame(height: 24)
            Button("Close Search", systemImage: "xmark.circle.fill") { close() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
        }
    }

    // AppKit owns the field editor. Explicitly give it focus after the filter attaches, including
    // after a preview sheet has restored focus to the original list.
    private struct FilterField: NSViewRepresentable {
        let filter: NavigationFilter

        func makeCoordinator() -> Coordinator { Coordinator(filter: filter) }

        func makeNSView(context: Context) -> NSTextField {
            let field = NSTextField(string: filter.query)
            field.placeholderString = filter.title
            field.setAccessibilityLabel(filter.title)
            field.setAccessibilityIdentifier("navigation.filter")
            field.delegate = context.coordinator
            return field
        }

        func updateNSView(_ field: NSTextField, context: Context) {
            let coordinator = context.coordinator
            coordinator.filter = filter
            if field.stringValue != filter.query { field.stringValue = filter.query }
            if filter.isFocused, field.currentEditor() == nil {
                DispatchQueue.main.async { [weak field, weak coordinator] in
                    guard let field, coordinator?.filter.isFocused == true,
                          field.currentEditor() == nil else { return }
                    field.window?.makeFirstResponder(field)
                }
            }
        }

        final class Coordinator: NSObject, NSTextFieldDelegate {
            var filter: NavigationFilter

            init(filter: NavigationFilter) { self.filter = filter }

            func controlTextDidBeginEditing(_ notification: Notification) { filter.isFocused = true }

            func controlTextDidChange(_ notification: Notification) {
                if let field = notification.object as? NSTextField { filter.query = field.stringValue }
            }

            func controlTextDidEndEditing(_ notification: Notification) { filter.isFocused = false }

            func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
                guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
                filter.isFocused = false
                control.window?.makeFirstResponder(nil)
                filter.resume()
                return true
            }
        }
    }
}
