import AppKit
import SwiftUI

/// Clamps a restored review-window frame so its titlebar and bottom action bar stay on screen
/// after a display change or partial off-screen save (S-328).
enum ReviewWindowFrameClamp {
    static func clamped(_ frame: CGRect, to visible: CGRect) -> CGRect {
        guard !visible.isEmpty, !visible.contains(frame) else { return frame }
        var out = frame
        out.size.width = min(out.width, visible.width)
        out.size.height = min(out.height, visible.height)
        out.origin.x = min(max(out.minX, visible.minX), visible.maxX - out.width)
        out.origin.y = min(max(out.minY, visible.minY), visible.maxY - out.height)
        return out
    }
}

/// Tracks open standalone review windows so the main window can bring a parked or minimized review forward (S-305).
@MainActor
final class ReviewWindowRegistry {
    static let shared = ReviewWindowRegistry()
    private var windows: [ObjectIdentifier: WeakWindow] = [:]

    private final class WeakWindow {
        weak var window: NSWindow?
        init(_ window: NSWindow) { self.window = window }
    }

    func register(_ window: NSWindow) {
        prune()
        windows[ObjectIdentifier(window)] = WeakWindow(window)
    }

    func unregister(_ window: NSWindow) {
        windows.removeValue(forKey: ObjectIdentifier(window))
        prune()
    }

    @discardableResult
    func bringToFront(matching title: String? = nil) -> Bool {
        prune()
        let live = windows.values.compactMap(\.window)
        let target = title.flatMap { wanted in live.first { $0.title == wanted } } ?? live.last
        guard let target else { return false }
        if target.isMiniaturized { target.deminiaturize(nil) }
        target.makeKeyAndOrderFront(nil)
        return true
    }

    private func prune() {
        windows = windows.filter { $0.value.window != nil }
    }
}

extension View {
    /// The review's Confirm and Stop actions own its continuation, so the native window has
    /// resize, minimize and full-screen controls while its close control stays disabled.
    func reviewWindow<C: View>(isPresented: Binding<Bool>, title: String,
                               autosaveKey: String? = nil,
                               initialSize: CGSize? = nil, @ViewBuilder content: @escaping () -> C) -> some View {
        background(ReviewWindowPresenter(isPresented: isPresented, title: title, autosaveKey: autosaveKey,
                                         initialSize: initialSize, content: content))
    }
}

struct ReviewWindowPresenter<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let title: String
    let autosaveKey: String?
    let initialSize: CGSize?
    @ViewBuilder var content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.sync(isPresented: isPresented, title: title, autosaveKey: autosaveKey,
                                 initialSize: initialSize, screen: nsView.window?.screen, content: content)
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        MainActor.assumeIsolated { coordinator.closeWindow() }   // teardown runs on the main thread
    }

    @MainActor
    final class Coordinator {
        private(set) var window: NSWindow?

        func sync(isPresented: Bool, title: String, autosaveKey: String? = nil,
                  initialSize: CGSize?, screen: NSScreen?, content: () -> Content) {
            guard isPresented else { closeWindow(); return }
            // Keep the existing window across in-place handoffs (e.g. Rotation -> Segmentation, S-307)
            // so the user's frame and view state survive while only the title updates.
            if let existing = window {
                if existing.title != title { existing.title = title }
                return
            }

            let hosting = NSHostingController(rootView: content())
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .miniaturizable, .resizable]
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.title = title
            window.isReleasedWhenClosed = false
            let frameName = "Processor Review " + (autosaveKey ?? title)
            if window.setFrameUsingName(frameName) {
                if let visible = (window.screen ?? screen ?? NSScreen.main)?.visibleFrame,
                   !window.styleMask.contains(.fullScreen),
                   !visible.contains(window.frame) {
                    window.setFrame(ReviewWindowFrameClamp.clamped(window.frame, to: visible), display: false)
                }
            } else if let visible = (screen ?? NSScreen.main)?.visibleFrame {
                let size = initialSize.map {
                    CGSize(width: min(visible.width, $0.width), height: min(visible.height, $0.height))
                } ?? visible.size
                let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                                   width: size.width, height: size.height)
                window.setFrame(frame, display: false)
            }
            _ = window.setFrameAutosaveName(frameName)
            self.window = window
            ReviewWindowRegistry.shared.register(window)
            window.makeKeyAndOrderFront(nil)
        }

        func closeWindow() {
            guard let window else { return }
            self.window = nil
            ReviewWindowRegistry.shared.unregister(window)
            window.orderOut(nil)
            window.close()
        }
    }
}
