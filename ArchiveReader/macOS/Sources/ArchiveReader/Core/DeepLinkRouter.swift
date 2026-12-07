// DeepLinkRouter.swift — parse + dispatch archivereader:// URLs
// Part of Archive Reader (W4-S3).

import Foundation
import ArchiveCore

/// Parses incoming `archivereader://reveal` URLs and dispatches them to
/// `NavigationModel.revealAndSelect`.
@MainActor
final class DeepLinkRouter: ObservableObject {
    let documentWindows = DocumentWindowRegistry()

    private var retainedNavigation: NavigationModel?

    func navigationModel() -> NavigationModel {
        if let retainedNavigation { return retainedNavigation }
        let model = NavigationModel()
        retainedNavigation = model
        return model
    }

    weak var nav: NavigationModel? {
        didSet {
            nav?.documentWindows = documentWindows
            objectWillChange.send()   // Settings' Excluded folders reads the root through it (W49.reader-ux-gaps-small)
            if let nav, chooseRootPending { runPendingChooseRoot(on: nav) }
            if let nav, let action = pendingNavigationAction {
                pendingNavigationAction = nil
                DispatchQueue.main.async { action(nav) }
            }
            if let nav, let pendingLink {
                self.pendingLink = nil
                DispatchQueue.main.async { _ = self.dispatch(pendingLink, on: nav) }
            }
            if nav != nil {
                DispatchQueue.main.async { ReaderShortcutBridge.shared.flushIfReady() }
            }
        }
    }

    /// A menu command for the navigation window's model given with none attached (File ▸ Open Recent with only a
    /// document window open, W49.reader-ux-gaps-small): run once the window it opens has attached its model.
    private var pendingLink: DurableLink?
    private var pendingNavigationAction: ((NavigationModel) -> Void)?

    func requestOnNavigation(openNavigationWindow: () -> Void, _ action: @escaping (NavigationModel) -> Void) {
        openNavigationWindow()   // forward, so what the action says is seen
        if let nav { pendingNavigationAction = nil; action(nav); return }
        pendingNavigationAction = action   // the latest request only
    }

    /// W40.fix-reader-choose-folder-shortcut: File ▸ Choose Archive Folder… (⇧⌘O) works from any Reader
    /// window, not only the navigation window. The menu opens the navigation window first; the panel then
    /// runs on that window's model once it is attached, which is at once when the window was only behind
    /// another, and at its `onAppear` when it had been closed.
    private(set) var chooseRootPending = false
    /// What runs the panel; tests replace it, since `NSOpenPanel.runModal` cannot run in a unit-test host.
    var chooseRootAction: (NavigationModel) -> Void = { $0.chooseRoot() }

    func requestChooseRoot(openNavigationWindow: () -> Void) {
        chooseRootPending = true
        openNavigationWindow()
        // A turn of the run loop lets the window come forward before the modal panel starts; a model
        // that attaches in the meantime has already run it through `nav`'s `didSet`.
        DispatchQueue.main.async { [weak self] in
            guard let self, let nav = self.nav, self.chooseRootPending else { return }
            self.runPendingChooseRoot(on: nav)
        }
    }

    private func runPendingChooseRoot(on nav: NavigationModel) {
        chooseRootPending = false
        let action = chooseRootAction
        DispatchQueue.main.async { action(nav) }
    }

    func handle(_ url: URL) {
        guard let link = DurableLink(url: url) else { return }
        reveal(link)
    }

    /// Returns an immediate refusal when Reader cannot follow the link in its open archives.
    @discardableResult
    func reveal(_ link: DurableLink) -> String? {
        guard case .readerReveal = link else { return nil }
        if let nav { return dispatch(link, on: nav) }
        pendingLink = link
        return nil
    }

    private func dispatch(_ link: DurableLink, on nav: NavigationModel) -> String? {
        guard case .readerReveal(let guid, let rel, let page, let jpeg) = link else { return nil }
        return nav.revealAndSelect(rootGUID: guid, relativePath: rel, page: page, jpegRelativePath: jpeg)
    }
}
