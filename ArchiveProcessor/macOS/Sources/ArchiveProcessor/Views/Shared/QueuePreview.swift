import QuickLookUI
import SwiftUI

extension View {
    /// Keep Quick Look in the presenting window's sheet so dismissal returns to its keyboard context.
    func filePreviewSheet(_ url: Binding<URL?>, onDismiss: @escaping () -> Void) -> some View {
        sheet(isPresented: Binding(
            get: { url.wrappedValue != nil },
            set: { if !$0 { url.wrappedValue = nil } }
        ), onDismiss: onDismiss) {
            if let file = url.wrappedValue {
                VStack {
                    Text(file.lastPathComponent).font(.headline)
                    QuickLookContent(url: file)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Button("Done") { url.wrappedValue = nil }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("navigation.preview.done")
                }
                .padding()
                .frame(minWidth: 640, minHeight: 540)
            }
        }
    }
}

private struct QuickLookContent: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let preview = QLPreviewView(frame: .zero) else {
            return NSTextField(labelWithString: "Preview unavailable")
        }
        preview.autostarts = true
        preview.previewItem = url as NSURL
        return preview
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let preview = view as? QLPreviewView, preview.previewItem?.previewItemURL != url else { return }
        preview.previewItem = url as NSURL
    }
}
