import AppKit
import ArchiveCore
import SwiftUI

/// Shared presentation for the two user-initiated Zotero export flows.
@MainActor
public enum ZoteroExportPresentation {
    public static func show(_ result: ZoteroAddResult, in window: NSWindow?, showSummary: Bool,
                            additionalSummary: String = "",
                            open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        guard !result.differences.isEmpty else {
            if showSummary { showMessage("Add to Zotero", result.summary + additionalSummary, in: window) }
            return
        }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 450),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentViewController = NSHostingController(rootView: ZoteroDriftView(
            result: result, summary: result.summary + additionalSummary, open: open) {
            [weak sheet] in
            guard let sheet else { return }
            if let parent = sheet.sheetParent { parent.endSheet(sheet) } else { NSApp.stopModal() }
        })
        if let window {
            window.beginSheet(sheet)
        } else {
            sheet.center()
            NSApp.runModal(for: sheet)
            sheet.orderOut(nil)
        }
    }

    public static func showMessage(_ title: String, _ message: String, in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}

private struct ZoteroDriftView: View {
    let result: ZoteroAddResult
    let summary: String
    let open: (URL) -> Void
    let close: () -> Void
    @State private var copiedURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review Zotero Changes").font(.headline)
                .accessibilityIdentifier("zotero.drift.heading")
            Text(summary)
            Text("Review the differences, then edit the existing item in Zotero if you want to apply them.")
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(result.differences, id: \.selectURL) { difference in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(difference.sourceName).font(.headline)
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                                GridRow {
                                    Text("Field")
                                    Text("In Zotero")
                                    Text("In Archive Suite")
                                }
                                .font(.subheadline.bold())
                                ForEach(difference.changes, id: \.field) { change in
                                    GridRow(alignment: .top) {
                                        Text(change.field)
                                        value(change.inZotero)
                                        value(change.inArchive)
                                    }
                                }
                            }
                            HStack {
                                Button("Open in Zotero") { open(difference.selectURL) }
                                Button("Copy Updated Fields") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(difference.updatedFields, forType: .string)
                                    copiedURL = difference.selectURL
                                }
                                if copiedURL == difference.selectURL { Text("Copied").foregroundStyle(.secondary) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }
                .padding(.trailing, 10)
            }
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 450)
    }

    private func value(_ text: String) -> some View {
        Text(text.isEmpty ? "Empty" : text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
