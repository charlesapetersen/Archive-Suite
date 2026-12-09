import SwiftUI
import AppKit

/// Lets Escape close a popover opened from a borderless glyph button (S-234). Such a button takes no focus and a
/// popover without a field never becomes key, so Escape would reach the field or list that had focus (the search
/// field, which then moves focus to the list) and the popover would stay open. Making the popover key does not take
/// (Reader's S-219), so Escape is caught while the popover is shown, and the catcher is removed when it closes.
private struct EscapeClosesPopover: ViewModifier {
    @Binding var isPresented: Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, shown in
                if shown { install() } else { remove() }
            }
            .onDisappear { remove() }
    }

    private func install() {
        remove()
        let presented = $isPresented
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.function).isEmpty
            else { return event }
            let closed = MainActor.assumeIsolated {
                // A key sheet keeps its own Escape, and Escape during text composition cancels the composition.
                let key = NSApp.keyWindow
                if key?.isSheet == true { return false }
                if let text = key?.firstResponder as? NSTextView, text.hasMarkedText() { return false }
                guard presented.wrappedValue else { return false }
                presented.wrappedValue = false
                return true
            }
            return closed ? nil : event
        }
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension View {
    /// Escape closes the popover bound to `isPresented` even when the popover never becomes key (S-234).
    func escapeClosesPopover(_ isPresented: Binding<Bool>) -> some View {
        modifier(EscapeClosesPopover(isPresented: isPresented))
    }
}
