import SwiftUI
import AppKit

/// Full-image viewer: the entire (correctly-oriented) image fits the window at zoom 1 — never
/// zoomed-in on first view. `+`/`−`/`0` (via the `zoom` binding) and pinch zoom in; drag,
/// scroll-wheel, or trackpad then pan the zoomed image in every direction (clamped to its edges).
/// Rotation is baked into the bitmap so the fit is always correct even for 90°/270° corrections.
struct ZoomableImageView: View {
    let url: URL
    var rotationDegrees: Int = 0
    @Binding var zoom: CGFloat
    /// When true, a newly-loaded image anchors to its top; when false, the current scroll offset is
    /// preserved (re-clamped to the new image) so the user's scrolled/zoomed state carries across photos.
    var anchorTopOnLoad: Bool = true
    /// Bumping this value forces a re-anchor to the top (used by a "reset to default" key).
    var resetToken: Int = 0
    var anchorTopOnZoom = true
    var commandScrollZoom = false
    var panWithScrollWheel = true
    var maximumImageSize = 3000
    var framesImage = false
    /// Called when the user manually zooms/pans/scrolls, so the caller can mark the view "customized".
    var onUserAdjust: (() -> Void)? = nil

    /// Pan lives in a reference type so the scroll-wheel monitor (an escaping closure) reads and
    /// writes the live offset/bounds rather than a stale @State snapshot.
    @StateObject private var pan = PanState()
    @State private var image: NSImage?
    @State private var loadedScan: ScanSource?
    @State private var scrollMonitor: Any?
    @GestureState private var pinch: CGFloat = 1.0

    private struct ScanSource: Equatable {
        let url: URL
        let rotationDegrees: Int
    }

    private var source: ScanSource { ScanSource(url: url, rotationDegrees: rotationDegrees) }

    var body: some View {
        let source = source
        GeometryReader { geo in
            let fit = Self.fitSize(image?.size ?? geo.size, in: geo.size)
            let z = Self.clampZoom(zoom * pinch)
            ZStack {
                Color(nsColor: .textBackgroundColor).opacity(0.4)
                if loadedScan != source {
                    ProgressView()
                } else if let image {
                    ScanPreviewImage(image: image, fit: fit, zoom: z, offset: pan.offset, framed: framesImage)
                        .gesture(
                            DragGesture()
                                .onChanged { v in
                                    onUserAdjust?()
                                    pan.setOffset(width: pan.last.width + v.translation.width,
                                                  height: pan.last.height + v.translation.height)
                                }
                                .onEnded { _ in pan.commit() }
                        )
                        .gesture(
                            MagnificationGesture()
                                .updating($pinch) { value, state, _ in state = value }
                                .onEnded { value in zoom = Self.clampZoom(zoom * value); onUserAdjust?() }
                        )
                } else {
                    Label("Scan unavailable", systemImage: "photo")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // Hit-test-transparent AppKit probe: supplies this canvas's backing NSView so the
            // scroll monitor can confine pan-scroll to THIS view's frame (see startMonitor).
            .background(ViewProbe(pan: pan))
            .clipped()
            .contentShape(Rectangle())
            .onAppear { pan.update(zoom: z, fit: fit, viewport: geo.size, anchorTop: anchorTopOnLoad) }
            .onChange(of: z) { _, nz in pan.update(zoom: nz, fit: fit, viewport: geo.size, anchorTop: anchorTopOnZoom) }
            .onChange(of: geo.size) { _, v in pan.update(zoom: z, fit: fit, viewport: v, anchorTop: anchorTopOnZoom) }
            // New image (e.g. navigating photos): anchor to the top by default, or PRESERVE the user's
            // scroll (re-clamped to the new image) if they've adjusted the view.
            .onChange(of: loadedScan) { _, _ in
                pan.update(zoom: z, fit: fit, viewport: geo.size, anchorTop: anchorTopOnLoad)
            }
            // "0"/reset bumps resetToken to force a top re-anchor even when the zoom is unchanged.
            .onChange(of: resetToken) { _, _ in pan.update(zoom: z, fit: fit, viewport: geo.size, anchorTop: anchorTopOnZoom) }
        }
        .task(id: source) { await load(source) }
        .onAppear { startMonitor() }
        .onDisappear { stopMonitor() }
    }

    // MARK: Scroll-wheel / trackpad pan (only when zoomed in, and only over this view)

    private func startMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            // The probe scopes scroll handling to the scan so the filmstrip and editor keep their own scrolling.
            guard let host = pan.hostView, event.window === host.window,
                  host.bounds.contains(host.convert(event.locationInWindow, from: nil))
            else { return event }
            if commandScrollZoom, event.modifierFlags.contains(.command) {
                let sensitivity = event.hasPreciseScrollingDeltas ? 0.012 : 0.09
                zoom = Self.clampZoom(zoom * exp(event.scrollingDeltaY * sensitivity))
                onUserAdjust?()
                return nil
            }
            guard panWithScrollWheel, pan.zoom > 1 else { return event }
            onUserAdjust?()
            pan.setOffset(width: pan.offset.width + event.scrollingDeltaX,
                          height: pan.offset.height + event.scrollingDeltaY)
            pan.commit()
            return nil   // consume only while panning the zoomed image the pointer is over
        }
    }
    private func stopMonitor() { if let m = scrollMonitor { NSEvent.removeMonitor(m); scrollMonitor = nil } }

    // MARK: Loading (bakes the rotation correction into the bitmap)

    private func load(_ source: ScanSource) async {
        let loaded = await ArchiveThumbnail.loadAsync(url: source.url, maxSize: maximumImageSize)
        guard !Task.isCancelled else { return }
        loadedScan = source
        guard let base = loaded else { image = nil; return }
        if source.rotationDegrees % 360 != 0,
           let cg = base.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let rotated = ImageEncoding.rotate(cg, byDegreesClockwise: source.rotationDegrees) {
            image = NSImage(cgImage: rotated, size: NSSize(width: rotated.width, height: rotated.height))
        } else {
            image = base
        }
    }

    static func clampZoom(_ z: CGFloat) -> CGFloat { min(8, max(1, z)) }

    /// The size that fits `s` entirely within `v` (aspect-preserving, never cropping).
    static func fitSize(_ s: CGSize, in v: CGSize) -> CGSize {
        guard s.width > 0, s.height > 0, v.width > 0, v.height > 0 else { return v }
        let scale = min(v.width / s.width, v.height / s.height)
        return CGSize(width: s.width * scale, height: s.height * scale)
    }
}

struct ScanPreviewImage: View {
    let image: NSImage
    let fit: CGSize
    let zoom: CGFloat
    let offset: CGSize
    var framed = false

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .frame(width: max(1, fit.width * zoom), height: max(1, fit.height * zoom))
            .overlay {
                if framed { Rectangle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1) }
            }
            .offset(offset)
    }
}

/// Pan offset + the bounds needed to clamp it, held by reference so the scroll monitor stays live.
final class PanState: ObservableObject {
    @Published private(set) var offset: CGSize = .zero
    private(set) var last: CGSize = .zero
    private(set) var zoom: CGFloat = 1
    private var maxOffset: CGSize = .zero
    /// Backing NSView of the image canvas (from `ViewProbe`), used by the scroll monitor to confine
    /// pan-scroll to this view's frame. Weak: owned by SwiftUI, may outlive/predecease this state.
    weak var hostView: NSView?

    /// Clamp pan to the new bounds after fitting or zooming. The segmenting viewer
    /// can keep the first line at the top. Manual review zooms around the current view.
    func update(zoom: CGFloat, fit: CGSize, viewport: CGSize, anchorTop: Bool) {
        self.zoom = zoom
        maxOffset = CGSize(width: max(0, (fit.width * zoom - viewport.width) / 2),
                           height: max(0, (fit.height * zoom - viewport.height) / 2))
        offset = clamp(CGSize(width: offset.width, height: anchorTop ? maxOffset.height : offset.height))
        last = offset
    }

    func setOffset(width: CGFloat, height: CGFloat) { offset = clamp(CGSize(width: width, height: height)) }
    func commit() { last = offset }

    private func clamp(_ o: CGSize) -> CGSize {
        CGSize(width: min(maxOffset.width, max(-maxOffset.width, o.width)),
               height: min(maxOffset.height, max(-maxOffset.height, o.height)))
    }
}

/// Hands its backing NSView to `PanState` so the scroll monitor can hit-test the pointer against the
/// image canvas's frame — scoping pan-scroll to this view instead of swallowing scroll app-wide.
/// `hitTest` returns nil so the probe is invisible to mouse events, leaving the SwiftUI drag / pinch /
/// tap gestures on the image completely intact.
private struct ViewProbe: NSViewRepresentable {
    let pan: PanState
    func makeNSView(context: Context) -> HitTransparentView {
        let v = HitTransparentView()
        pan.hostView = v
        return v
    }
    func updateNSView(_ nsView: HitTransparentView, context: Context) { pan.hostView = nsView }
}

/// A layout-only NSView that never intercepts events (so it can't disturb SwiftUI gesture handling);
/// it exists purely to expose a backing view's `window`/`bounds` for the scroll hit-test.
private final class HitTransparentView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The same zoom steps and Fit control for the manual scan pane and the review photos.
struct ScanZoomControls: View {
    @Binding var zoom: CGFloat
    let idPrefix: String
    var target = "photo"
    var usesKeyboardShortcuts = false
    var onFit: () -> Void = {}

    private var percentage: String { Double(zoom).formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        HStack(spacing: 4) {
            Button("Zoom out", systemImage: "minus.magnifyingglass") { step(by: 1 / 1.3) }
                .labelStyle(.iconOnly)
                .keyboardShortcut(shortcut("-"))
                .help(usesKeyboardShortcuts ? "Zoom out (⌘−)" : "Zoom out")
                .accessibilityIdentifier(idPrefix + ".out")
            Button {
                zoom = 1
                onFit()
            } label: {
                Text(percentage).monospacedDigit()
            }
            .keyboardShortcut(shortcut("0"))
            .help("Fit \(target)" + (usesKeyboardShortcuts ? " (⌘0)" : ""))
            .accessibilityLabel("Fit \(target), \(percentage)")
            .accessibilityIdentifier(idPrefix + ".fit")
            Button("Zoom in", systemImage: "plus.magnifyingglass") { step(by: 1.3) }
                .labelStyle(.iconOnly)
                .keyboardShortcut(shortcut("+"))
                .help(usesKeyboardShortcuts ? "Zoom in (⌘+)" : "Zoom in")
                .background {
                    if usesKeyboardShortcuts {
                        Button("") { step(by: 1.3) }
                            .keyboardShortcut("=", modifiers: .command)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier(idPrefix + ".in")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }

    private func shortcut(_ key: KeyEquivalent) -> KeyboardShortcut? {
        usesKeyboardShortcuts ? KeyboardShortcut(key, modifiers: .command) : nil
    }

    private func step(by factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.15)) {
            zoom = ZoomableImageView.clampZoom(zoom * factor)
        }
    }
}

struct ReviewLabelPhoto: View {
    let url: URL
    let rotationDegrees: Int
    @State private var zoom: CGFloat = 1

    var body: some View {
        VStack(spacing: 4) {
            ZoomableImageView(url: url, rotationDegrees: rotationDegrees, zoom: $zoom,
                              anchorTopOnLoad: false, anchorTopOnZoom: false, commandScrollZoom: true,
                              panWithScrollWheel: false, maximumImageSize: 2200, framesImage: true)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            ScanZoomControls(zoom: $zoom, idPrefix: "reviewLabel.zoom")
        }
    }
}
