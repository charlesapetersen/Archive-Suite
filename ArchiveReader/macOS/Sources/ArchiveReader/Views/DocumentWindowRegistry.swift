import AppKit

/// Routes page citations to live document windows. A new citation window uses the ordinary
/// single-file scene value, so even links received before it mounts request the same window.
@MainActor
final class DocumentWindowRegistry {
    private struct Entry {
        weak var window: NSWindow?
        weak var viewer: DocumentViewerModel?
    }

    private var entries: [Entry] = []
    private var pending: [String: DocumentSelection] = [:]

    func register(_ window: NSWindow, viewer: DocumentViewerModel, selection: DocumentSelection?) {
        unregister(window)
        entries.append(Entry(window: window, viewer: viewer))
        // The window can attach a run-loop turn after the viewer loads. Handle any link that
        // arrived in that gap, as well as those picked up before the initial load.
        if let request = takePendingReveal(for: selection) {
            show(request, in: window, viewer: viewer)
        }
    }

    func unregister(_ window: NSWindow) {
        entries.removeAll { $0.window == nil || $0.window === window || $0.viewer == nil }
    }

    func closeDocuments(in rootPath: String) {
        func contained(_ path: String) -> Bool { ReaderArchiveLayout.isContained(path: path, underRootPath: rootPath) }
        pending = pending.filter { !contained($0.key) }
        let windows = entries.compactMap { entry in
            entry.viewer?.urls.contains(where: { contained(LibraryIndexPath($0).value) }) == true ? entry.window : nil
        }
        windows.forEach { $0.close() }
    }

    func takePendingReveal(for selection: DocumentSelection?) -> DocumentSelection? {
        guard let selection, let path = selection.filePaths.first,
              selection == DocumentSelection(filePaths: [path]) else { return nil }
        return pending.removeValue(forKey: path)
    }

    func open(_ selection: DocumentSelection, newWindow: (DocumentSelection) -> Void) {
        guard let path = selection.filePaths.first, selection.filePaths.count == 1,
              selection.initialPage != nil, selection.comparisonID == nil else {
            newWindow(selection)
            return
        }

        let candidates = entries.reversed().compactMap { entry -> (NSWindow, DocumentViewerModel)? in
            guard let window = entry.window, let viewer = entry.viewer,
                  viewer.urls.contains(where: { $0.path == path }) else { return nil }
            return (window, viewer)
        }
        // Prefer a window already showing the PDF, then the frontmost matching window. A
        // minimized window can still be used when no matching window is on screen.
        let showing = candidates.filter { $0.1.currentFilePath == path }
        let matches = showing.isEmpty ? candidates : showing
        let frontmost = NSApp.orderedWindows.lazy.compactMap { ordered in
            matches.first { $0.0 === ordered }
        }.first
        if let (window, viewer) = frontmost ?? matches.first {
            pending.removeValue(forKey: path)
            show(selection, in: window, viewer: viewer)
        } else {
            pending[path] = selection
            newWindow(DocumentSelection(filePaths: [path]))
        }
    }

    private func show(_ selection: DocumentSelection, in window: NSWindow, viewer: DocumentViewerModel) {
        viewer.revealPage(selection)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }
}
