import AppKit
import SwiftUI

private struct ResetDocumentZoomKey: FocusedValueKey { typealias Value = () -> Void }
private struct LibraryPaneFocusKey: FocusedValueKey { typealias Value = (LibraryFocusPane) -> Void }
private struct DocumentInspectorFocusKey: FocusedValueKey { typealias Value = () -> Void }

extension FocusedValues {
    var resetDocumentZoom: (() -> Void)? {
        get { self[ResetDocumentZoomKey.self] }
        set { self[ResetDocumentZoomKey.self] = newValue }
    }

    var focusNavigationPane: ((LibraryFocusPane) -> Void)? {
        get { self[LibraryPaneFocusKey.self] }
        set { self[LibraryPaneFocusKey.self] = newValue }
    }

    var focusDocumentInspector: (() -> Void)? {
        get { self[DocumentInspectorFocusKey.self] }
        set { self[DocumentInspectorFocusKey.self] = newValue }
    }
}

// The navigation window publishes its Open action so the command can use its openWindow environment value.
struct OpenSelectionKey: FocusedValueKey { typealias Value = () -> Void }
extension FocusedValues {
    var openSelection: (() -> Void)? {
        get { self[OpenSelectionKey.self] }
        set { self[OpenSelectionKey.self] = newValue }
    }
}

// The navigation model the Tags window shows (W40.tag-window-reader): with it in front, Edit ▸ Undo and Redo and the
// Tags menu's corpus-wide commands act on that library, as from the navigation window.
struct TagsWindowNavigationKey: FocusedValueKey { typealias Value = NavigationModel }
extension FocusedValues {
    var tagsWindowNavigation: NavigationModel? {
        get { self[TagsWindowNavigationKey.self] }
        set { self[TagsWindowNavigationKey.self] = newValue }
    }
}

// The undo manager of the window in front, which container edits are registered on (W49.reader-undo-menu-names).
struct WindowUndoManagerKey: FocusedValueKey { typealias Value = UndoManager }
extension FocusedValues {
    var windowUndoManager: UndoManager? {
        get { self[WindowUndoManagerKey.self] }
        set { self[WindowUndoManagerKey.self] = newValue }
    }
}

/// The app's menu bar. Commands act on whichever window is frontmost via `@FocusedObject`
/// (nav vs. document), and are where the keyboard shortcuts are bound (the toolbars are clickable but
/// declare no shortcuts, so nothing double-registers). Names and keys come from `ReaderCommand`.
struct ArchiveReaderCommands: Commands {
    @FocusedObject private var nav: NavigationModel?
    @FocusedObject private var doc: DocumentViewerModel?
    @FocusedValue(\.resetDocumentZoom) private var resetDocumentZoom: (() -> Void)?
    @FocusedValue(\.openSelection) private var openSelection: (() -> Void)?
    @FocusedValue(\.focusNavigationPane) private var focusNavigationPane: ((LibraryFocusPane) -> Void)?
    @FocusedValue(\.focusDocumentInspector) private var focusDocumentInspector: (() -> Void)?
    // W23.m4: the root + marker a page link needs, published by EVERY window that shows a document.
    // Reading it as a focused value (instead of reaching through `nav`) is what makes
    // "Copy Archive Link to This Page" work in the document window, where there is no NavigationModel.
    @FocusedValue(\.archiveLinkContext) private var linkContext: ArchiveLinkContext?
    @FocusedValue(\.documentTagActions) private var documentTags: DocumentTagActions?
    @FocusedValue(\.windowUndoManager) private var windowUndo: UndoManager?
    @FocusedValue(\.tagsWindowNavigation) private var tagsWindowNav: NavigationModel?
    @Environment(\.openWindow) private var openWindow
    /// Holds the navigation window's model whichever window is in front, so File ▸ Choose Archive Folder…
    /// can reach it from a document window or with no window open (W40.fix-reader-choose-folder-shortcut).
    let router: DeepLinkRouter
    @AppStorage("ar.showSidebar") private var showingSidebar = true
    @AppStorage("ar.showTagCloud") private var showingTagCloud = false
    @AppStorage(SettingsKey.copyCleanedOnCommandC) private var copyCleanedOnCommandC = false
    /// File ▸ Open Recent's folders (W49.reader-ux-gaps-small), watched so the menu follows each folder opened.
    @AppStorage(RecentArchiveFolders.key) private var recentFoldersData: Data?
    @ObservedObject private var readingHistory = PageTurnStore.shared

    private var noReadingPane: Bool { doc == nil || doc?.showingAllPages == true }
    private var hasDocumentTabs: Bool { (NSApp.keyWindow?.tabbedWindows?.count ?? 0) > 1 }

    private var noSelection: Bool { nav?.selectedFiles.isEmpty ?? true }
    /// W40.fix-reader-menus-follow-window: the Tags menu follows the window in front. With the navigation
    /// window in front (its preview sheet included) it acts on the list's selection; with a document window
    /// in front, which publishes no `NavigationModel`, on the file that window shows.
    private var docTags: DocumentTagActions? { nav == nil ? documentTags : nil }
    private var noTagTarget: Bool { nav != nil ? noSelection : !(docTags?.canTag ?? false) }
    /// Reveal in Finder and Copy Link(s) need only a file, so a document window offers them without the library.
    private var noFileTarget: Bool { nav != nil ? noSelection : !(docTags?.canActOnFile ?? false) }
    /// The model whose library the Tags window and the Tag Changes sheet show, whichever window is in front.
    private var tagSheetNav: NavigationModel? { nav ?? docTags?.navigation ?? tagsWindowNav }
    /// The Inspector in the window in front is open; it names the View menu's Show/Hide Inspector.
    private var inspectorShown: Bool { nav?.showingEditor ?? docTags?.viewer.showingTagEditor ?? false }
    /// No viewer, or a viewer with no find bar (the preview sheet) — see the Find items below.
    private var noFind: Bool { !(doc?.supportsFind ?? false) }
    /// The navigation window is in front with nothing over it, so Find… searches the library.
    private var findSearchesLibrary: Bool { nav.map { !$0.showingPreview } ?? false }

    /// W49.reader-undo-menu-names: Edit ▸ Undo and Redo take the newest change of the tag ledger, the viewer's turns,
    /// the window's container edits and the catalogue's saves, and are named for it. The toolbar Undo uses the same
    /// route (W49.reader-toolbar-undo).
    private var undoRoute: ReaderUndoRoute {
        ReaderUndoRoute(nav: nav ?? tagsWindowNav, doc: doc, docTags: docTags, windowUndo: windowUndo)
    }

    var body: some Commands {
        // View — panel toggles (placed in the system View menu)
        CommandGroup(before: .sidebar) {
            // Both panels belong to the navigation window, so they are listed only while it is in front
            // (W40.fix-reader-menus-follow-window; owner session reader-1, row 14).
            // ⌃⌘S is the Mac's Show/Hide Sidebar, and the tag cloud takes the T beside it. They were ⌥⌘S and ⌥⌘T
            // until W40.fix-suite-shortcuts; ⌥⌘T is the Mac's Show/Hide Toolbar.
            if let nav {
                ColumnsMenu(nav: nav)
                Button(ReaderCommand.showSidebar.title(showing: showingSidebar)) {
                    showingSidebar.toggle()
                }
                .keyboardShortcut(.showSidebar)
                Button(ReaderCommand.showTagCloud.title(showing: showingTagCloud)) {
                    showingTagCloud.toggle()
                }
                .keyboardShortcut(.showTagCloud)
            }
            // The Inspector (Edit Info until W40.reader-commands-table) beside the list, or beside a document
            // window's file. Named and keyed as Archive Notes' panel is: View ▸ Show/Hide Inspector, ⌥⌘I.
            Button(ReaderCommand.showInspector.title(showing: inspectorShown)) {
                if let nav { nav.showingEditor.toggle() } else { docTags?.editTags() }
            }
            .keyboardShortcut(.showInspector)
            .disabled(nav == nil && !(docTags?.canTag ?? false))
            if findSearchesLibrary {
                Button(ReaderCommand.focusSidebar.title) { focusNavigationPane?(.sidebar) }
                    .keyboardShortcut(.focusSidebar).disabled(!showingSidebar)
                Button(ReaderCommand.focusDocumentList.title) { focusNavigationPane?(.list) }
                    .keyboardShortcut(.focusDocumentList)
                Button(ReaderCommand.focusLibrarySearch.title) { focusNavigationPane?(.search) }
                    .keyboardShortcut(.focusLibrarySearch)
                Button(ReaderCommand.focusTagFilter.title) { nav?.requestFocusTagFilter() }
                    .keyboardShortcut(.focusTagFilter)
                Button(ReaderCommand.searchOCRText.title) { nav?.requestFocusSearch() }
                    .keyboardShortcut(.searchOCRText)
            }
            if findSearchesLibrary || documentTags != nil {
                Button(ReaderCommand.focusInspector.title) {
                    if nav != nil { focusNavigationPane?(.inspector) } else { focusDocumentInspector?() }
                }
                .keyboardShortcut(.focusInspector).disabled(!inspectorShown)
            }
            if doc != nil {
                Button(ReaderCommand.focusImagePane.title) { doc?.focusPane(.left) }
                    .keyboardShortcut(.focusImagePane).disabled(noReadingPane)
                Button(ReaderCommand.focusTextPane.title) { doc?.focusPane(.right) }
                    .keyboardShortcut(.focusTextPane).disabled(noReadingPane)
            }
            // Preview's page views, on its keys (W40.reader-page-views), in the document window and the preview
            // sheet alike. Show/Hide Thumbnails is one item named by its state (W40.reader-thumbnails-toggle);
            // the contact sheet keeps its checked item, and choosing it again returns to the page it was opened
            // from.
            if let doc, doc.supportsPageOverview {
                Divider()
                Button(ReaderCommand.showThumbnails.title(showing: doc.pageView == .thumbnails)) {
                    doc.toggleThumbnails()
                }
                .keyboardShortcut(.showThumbnails)
                .disabled(!doc.canShowThumbnails)
                Toggle(ReaderCommand.contactSheet.title, isOn: Binding(
                    get: { doc.showingAllPages }, set: { doc.setShowingAllPages($0) }
                ))
                .keyboardShortcut(.contactSheet)
                .disabled(!doc.canShowAllPages)
                Divider()
            }
            // The source switch applies to the reading panes; tiles always depict PDF pages.
            if let doc {
                Button(ReaderCommand.showJPEG.title(showing: doc.isShowingJPEG)) {
                    doc.toggleImageSource()
                }
                .keyboardShortcut(.showJPEG)
                .disabled(!doc.hasJPEGPartner || doc.showingAllPages)
                // W40.reader-image-invert: a dark view of the image page and the page tiles, the window's own
                // setting, in the contact sheet too.
                Toggle(ReaderCommand.invertImages.title, isOn: Binding(
                    get: { doc.invertingImages }, set: { doc.invertingImages = $0 }
                ))
                .keyboardShortcut(.invertImages)
            }
        }

        // Edit — the two copies of what is on screen sit beside the standard Copy, where a reader looks for
        // them (owner session reader-1, row 15; they were under Document until W40.fix-reader-edit-menu-copy).
        // No "Copy" here: ⌘C is the standard Edit ▸ Copy, which reaches the viewer through the responder
        // chain (`ReaderPDFView.copy(_:)`). A second ⌘C matched first and copied the PDF selection with the
        // caret in the find field (W48.reader-copy-shortcut).
        // Edit ▸ Undo and Redo, named for what they take back: tag changes (on the shared ledger), the viewer's turns
        // (W40.reader-rotate-undo) and the window's container edits, newest first (W49.reader-undo-menu-names). They
        // were Tags ▸ Undo/Redo Tag Change beside the system's unnamed Edit ▸ Undo, which alone reached container
        // edits. With the caret in a text field, ⌘Z and ⇧⌘Z undo the typing instead (`TextUndoGuard`).
        CommandGroup(replacing: .undoRedo) {
            let route = undoRoute
            Button(route.undoTitle) { undoRoute.undo() }
                .keyboardShortcut(.undoTagChange)
                .disabled(!route.canUndo)
            Button(route.redoTitle) { undoRoute.redo() }
                .keyboardShortcut(.redoTagChange)
                .disabled(!route.canRedo)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            // Owner, 2026-11-08: ⇧⌘C cleans prose; Selection ▸ Copy Link(s) takes ⌥⌘C so
            // both commands keep distinct shortcuts while the preview sheet is open. With Settings' swap on,
            // ⌘C (Edit ▸ Copy, through the panes) cleans and this ⇧⌘C item is the exact copy
            // (W40.reader-copy-shortcut-swap).
            let shifted: ReaderCommand = copyCleanedOnCommandC ? .copyExact : .copyCleaned
            Button(shifted.title) {
                if copyCleanedOnCommandC { doc?.copyPlainSelection() } else { doc?.copySelection() }
            }
            .keyboardShortcut(shifted).disabled(noReadingPane)
            // ⌥⌘L: ⌘L is Focus Tag Filter and ⇧⌘L Copy Archive Link(s), which the preview sheet leaves enabled
            // beside this one, so the page link takes the remaining L.
            Button(ReaderCommand.copyPageLink.title) {
                if let doc, let linkContext { doc.copyArchivePageLink(context: linkContext) }
            }
            .keyboardShortcut(.copyPageLink)
            .disabled(noReadingPane || linkContext?.source(for: doc?.currentURL.map { LibraryIndexPath($0).value }) == nil)
        }

        // File
        CommandGroup(replacing: .newItem) {
            // Enabled from every Reader window and with none open: the owner pressed ⇧⌘O over a document
            // window and nothing happened (notes-1, row 1). The library window comes forward for the panel.
            Button(ReaderCommand.chooseFolder.title) {
                if let nav { nav.chooseRoot() } else {
                    router.requestChooseRoot { openWindow(id: WindowID.navigation) }
                }
            }
            .keyboardShortcut(.chooseFolder)
            Button("Add Archive Folder…") {
                router.requestOnNavigation(openNavigationWindow: { openWindow(id: WindowID.navigation) }) {
                    $0.chooseRoot(adding: true)
                }
            }
            if let nav, nav.library.usesCatalogue, let root = nav.rootStore.root {
                Button("Review Catalogue Sync Conflicts…") {
                    nav.cloudSyncLocation = .init(root)
                }
            }
            Menu("Open Recent") {
                let recent = RecentArchiveFolders.decode(recentFoldersData)
                let current = nav?.rootStore.root?.path
                ForEach(recent) { folder in
                    Button(folder.name) {
                        router.requestOnNavigation(openNavigationWindow: { openWindow(id: WindowID.navigation) }) {
                            $0.openRecentRoot(folder)
                        }
                    }
                    .help(folder.path)
                    .disabled(folder.path == current)   // the folder showing
                }
                if recent.isEmpty { Button("No Recent Folders") {}.disabled(true) }
                Divider()
                Button("Clear Menu") { RecentArchiveFolders.clear(in: .standard) }
                    .disabled(recent.isEmpty)
            }
            Menu("Recently Opened") {
                let recent = readingHistory.recentlyOpened.filter { record in
                    guard let model = router.nav else { return true }
                    return model.archiveStore(containingPath: record.path) != nil
                }
                if recent.isEmpty { Button("No Recently Opened Documents") {}.disabled(true) }
                ForEach(recent) { record in
                    let url = record.id.fileURL
                    let name = url.lastPathComponent
                    let duplicate = recent.filter { URL(fileURLWithPath: $0.path).lastPathComponent == name }.count > 1
                    Button(duplicate ? "\(name) — \(url.deletingLastPathComponent().path)" : name) {
                        if let root = router.nav?.archiveStore(containingPath: record.path)?.root, RecentReaderDocuments.canOpen(record.path, root: root) {
                            openWindow(id: WindowID.document, value: DocumentSelection(filePaths: [record.path]))
                        } else {
                            router.requestOnNavigation(openNavigationWindow: { openWindow(id: WindowID.navigation) }) { model in
                                guard let root = model.archiveStore(containingPath: record.path)?.root, RecentReaderDocuments.canOpen(record.path, root: root) else {
                                    model.statusMessage = "This document is no longer available in the open archive."
                                    model.announce(model.statusMessage)
                                    return
                                }
                                model.requestOpenViewer(DocumentSelection(filePaths: [record.path]))
                            }
                        }
                    }
                    .help(record.path)
                }
            }
            // Explicit recovery even though FSEvents normally keeps the library live. ⌘⌥R because
            // ⌘R is Mark Read.
            Button(ReaderCommand.rescan.title) { nav?.rescan() }
                .keyboardShortcut(.rescan)
                .disabled(nav == nil)
            Toggle("Use Catalogue Companions for This Folder", isOn: Binding(
                get: { nav?.scopedArchive?.library.usesCatalogue ?? false },
                set: { nav?.setScopedCatalogueMode($0) }
            ))
            .disabled(nav?.scopedArchive == nil || nav?.catalogueEditSaving == true || nav?.tagBatch != nil)
            Button(ReaderCommand.saveSearch.title) { nav?.showingSaveDialog = true }
                .disabled(nav == nil)
            Button("Review Documents…") { nav?.showingManualReview = true }
                .disabled(nav?.rootStore.root == nil)
            Button(ReaderCommand.containerLevels.title) { nav?.openContainerLevels() }
                .disabled(nav?.rootStore.root == nil)
            Divider()
            Button(ReaderCommand.connectImproveOCR.title) { tagSheetNav?.chooseImproveOCRFolder() }
                .disabled(tagSheetNav == nil)
        }

        // File ▸ Print… (W49.reader-print-open-app), in place of the system's item, which printed only the view with the
        // keyboard. A viewer in front (a document window, or the preview sheet) prints the file it shows; the list, the
        // one file selected.
        CommandGroup(replacing: .printItem) {
            Button(ReaderCommand.print.title) { if let doc { doc.printShownFile() } else { nav?.printSelection() } }
                .keyboardShortcut(.print)
                .disabled((doc.map { $0.printFileURL } ?? nav?.printFileURL) == nil)
        }

        // Go — Back and Forward, as in Finder and Preview (W40.reader-back-forward). A viewer in front (a document
        // window, or the preview sheet over the navigation window) steps through its page jumps; the navigation
        // window alone, through the folders, searches and filters it has shown.
        CommandMenu("Go") {
            Button(ReaderCommand.goBack.title) { if let doc { doc.goBack() } else { nav?.goBack() } }
                .keyboardShortcut(.goBack)
                .disabled(!(doc.map(\.canGoBack) ?? nav?.canGoBack ?? false))
            Button(ReaderCommand.goForward.title) { if let doc { doc.goForward() } else { nav?.goForward() } }
                .keyboardShortcut(.goForward)
                .disabled(!(doc.map(\.canGoForward) ?? nav?.canGoForward ?? false))
            if findSearchesLibrary {
                Divider()
                Button(ReaderCommand.enclosingFolder.title) { nav?.goToEnclosingFolder() }
                    .keyboardShortcut(.enclosingFolder).disabled(nav?.canGoToEnclosingFolder != true)
                Button(ReaderCommand.openSelectedDocument.title) { openSelection?() }
                    .keyboardShortcut(.openSelectedDocument).disabled(openSelection == nil || noSelection)
                Button(ReaderCommand.preview.title) { nav?.showingPreview = true }
                    .keyboardShortcut(.preview).disabled(noSelection)
            } else if documentTags != nil, let path = doc?.currentFilePath {
                Divider()
                Button(ReaderCommand.showEnclosingFolder.title) {
                    router.requestOnNavigation(openNavigationWindow: { openWindow(id: WindowID.navigation) }) {
                        $0.showEnclosingFolder(of: path)
                    }
                }
                .keyboardShortcut(.showEnclosingFolder)
                .disabled(router.navigationModel().archiveStore(containingPath: path) == nil)
            }
            if let doc {
                Divider()
                Button(ReaderCommand.previousPage.title) { doc.previous() }
                    .keyboardShortcut(.previousPage)
                Button(ReaderCommand.nextPage.title) { doc.next() }
                    .keyboardShortcut(.nextPage)
            }
            if documentTags != nil {
                Divider()
                Button(ReaderCommand.previousDocumentTab.title) { NSApp.keyWindow?.selectPreviousTab(nil) }
                    .keyboardShortcut(.previousDocumentTab).disabled(!hasDocumentTabs)
                Button(ReaderCommand.nextDocumentTab.title) { NSApp.keyWindow?.selectNextTab(nil) }
                    .keyboardShortcut(.nextDocumentTab).disabled(!hasDocumentTabs)
            }
            if let doc, let root = doc.bookmarkRoot {
                Divider()
                Menu("PDF Bookmarks") {
                    PDFBookmarkButtons(parent: root, model: doc)
                }
            }
            if let doc, !doc.pageLinks.isEmpty {
                Divider()
                Menu("Links on This Page") {
                    PDFPageLinkButtons(model: doc)
                }
            }
        }

        // Selection — the list's selection; its file commands also act on a document window's open file
        CommandMenu("Selection") {
            Button(ReaderCommand.open.title) { openSelection?() }
                .keyboardShortcut(.open)
                .disabled(openSelection == nil || noSelection)
            // These six follow the window in front too (W49.reader-doc-window-parity): a document window's open file.
            Button(ReaderCommand.revealInFinder.title) { if let nav { nav.revealInFinder() } else { docTags?.revealInFinder() } }
                .keyboardShortcut(.revealInFinder)
                .disabled(noFileTarget)
            // Was only in the list's right-click menu (W49.reader-print-open-app).
            Button(ReaderCommand.openInDefaultApp.title) {
                if let nav { nav.openInDefaultApp() } else { docTags?.openInDefaultApp() }
            }
            .disabled(noFileTarget)
            Button(ReaderCommand.copyLinks.title) { if let nav { nav.copyLinks() } else { docTags?.copyLinks() } }
                .keyboardShortcut(.copyLinks)
                .disabled(noFileTarget)
            Button(ReaderCommand.copyArchiveLinks.title) {
                if let nav { nav.copyArchiveLinks() } else { docTags?.copyArchiveLinks() }
            }
            .keyboardShortcut(.copyArchiveLinks)
            .disabled(noTagTarget)
            Button("Copy Archival Location") {
                if let nav { nav.copyArchivalLocation() } else { docTags?.copyArchivalLocation() }
            }
            .disabled(noTagTarget)
            Button("New Note in Archive Notebook") {
                if let nav { nav.newNoteInArchiveNotes() } else { docTags?.newNoteInArchiveNotes() }
            }
            .disabled(nav.map { $0.selectedFiles.count != 1 } ?? noTagTarget)
            Menu("Export") {
                Menu("Finding Aid for Current List") {
                    ForEach(ResearchExportFormat.findingAidFormats, id: \.self) { format in
                        Button("\(format.label)…") { nav?.exportResearch(format, currentList: true) }
                    }
                }
                .disabled(nav?.displayed.isEmpty ?? true)
                Menu(nav == nil ? "Finding Aid for This Document" : "Finding Aid for Selection") {
                    ForEach(ResearchExportFormat.findingAidFormats, id: \.self) { format in
                        Button("\(format.label)…") {
                            if let nav { nav.exportResearch(format) } else { docTags?.exportResearch(format) }
                        }
                    }
                }
                .disabled(noTagTarget)
                Divider()
                ForEach(ResearchExportFormat.referenceFormats, id: \.self) { format in
                    Button("\(format.label)…") {
                        if let nav { nav.exportResearch(format) } else { docTags?.exportResearch(format) }
                    }
                    .disabled(noTagTarget)
                }
                Divider()
                Button(ReaderCommand.exportToZotero.title) { if let nav { nav.exportToZotero() } else { docTags?.exportToZotero() } }
                    .disabled(noTagTarget)
                Button(ReaderCommand.addToZotero.title) { if let nav { nav.addToZotero() } else { docTags?.addToZotero() } }
                    .disabled(noTagTarget)
                Button(ReaderCommand.exportWithCatalogue.title) {
                    if let nav { nav.exportWithCatalogue() } else { docTags?.exportWithCatalogue() }
                }
                    .disabled(noTagTarget)
                Button(ReaderCommand.exportSharingCopy.title) {
                    if let nav { nav.exportWithCatalogue(sharing: true) } else { docTags?.exportWithCatalogue(sharing: true) }
                }
                    .disabled(noTagTarget)
                Button(ReaderCommand.saveCombinedSegments.title) { nav?.prepareCombinedSegments() }
                    .disabled(nav?.canPrepareCombinedSegments != true)
            }
            Menu("OCR") { ocrCommands }
            Divider()
            Button(ReaderCommand.selectRun.title) { nav?.extendSelectionToDocumentRun() }
                .disabled(noSelection)
            Divider()
            // G4 keyboard triage. Bare ] / [ also work when the list has key focus (text-field-safe);
            // the ⌥⌘ accelerators are the discoverable menu equivalents (⌘] / ⌘[ are Go ▸ Forward / Back).
            Button(ReaderCommand.nextUnread.title) { nav?.selectNextUnread() }
                .keyboardShortcut(.nextUnread).disabled(nav == nil)
            Button(ReaderCommand.previousUnread.title) { nav?.selectPreviousUnread() }
                .keyboardShortcut(.previousUnread).disabled(nav == nil)
        }

        // Tags — the list's selection, or the document window's open file (`docTags`)
        CommandMenu("Tags") {
            Button(ReaderCommand.markRead.title) { if let nav { nav.mark(.read) } else { docTags?.mark(.read) } }
                .keyboardShortcut(.markRead).disabled(noTagTarget)
            Button(ReaderCommand.markUnread.title) { if let nav { nav.mark(.unread) } else { docTags?.mark(.unread) } }
                .keyboardShortcut(.markUnread).disabled(noTagTarget)
            // G4 one-key triage: mark Read (via TagWriter, undoable) then jump to the next unread.
            // Bare \ also works when the list has key focus (text-field-safe).
            Button(ReaderCommand.markReadAndNext.title) {
                if let nav { nav.markReadAndAdvance() } else { docTags?.markReadAndNextUnread() }
            }
            .keyboardShortcut(.markReadAndNext).disabled(noTagTarget)
            if let target = tagSheetNav, let retry = target.batchRetry {
                Button("Retry Failed", action: retry)
                    .disabled(target.tagBatch != nil || target.catalogueEditSaving)
            }
            // W40.tag-window-reader: both open Window ▸ Tags, on the tag in question or on its Find Similar list.
            Button(ReaderCommand.renameTag.title) {
                guard let target = tagSheetNav else { return }
                let tag = target.tagsWindowSeed
                openWindow(id: WindowID.tags)
                target.showTagInTagsWindow(tag)
            }
            .disabled(tagSheetNav == nil)
            Button(ReaderCommand.findSimilarTags.title) {
                guard let target = tagSheetNav else { return }
                openWindow(id: WindowID.tags)
                target.showSimilarInTagsWindow()
            }
            .disabled(tagSheetNav == nil)
            Button(ReaderCommand.tagChanges.title) {
                if nav == nil { openWindow(id: WindowID.navigation) }
                tagSheetNav?.showingTagChanges = true
            }
            .disabled(tagSheetNav == nil)
            Button(ReaderCommand.toggleFlag.title) { if let nav { nav.toggleFlagSelection() } else { docTags?.toggleFlag() } }
                .keyboardShortcut(.toggleFlag).disabled(noTagTarget)
        }

        // View (nav window): sorting + clearing
        CommandMenu("Sort & Filter") {
            Button("Sort by Document Date") { nav?.sort = sortBy(.date) }.disabled(nav == nil)
            Button("Sort by File Name") { nav?.sort = sortBy(.name) }.disabled(nav == nil)
            Button("Sort by Quality") { nav?.sort = sortBy(.quality) }.disabled(nav == nil)
            Button("Sort by Read State") { nav?.sort = sortBy(.readState) }.disabled(nav == nil)
            Button("Sort by Flag") { nav?.sort = sortBy(.flag) }.disabled(nav == nil)
            Button("Sort by Needs Attention") { nav?.sort = sortBy(.attention) }.disabled(nav == nil)
            Divider()
            Button(ReaderCommand.clearAll.title) { nav?.clearUserFilters() }
            .keyboardShortcut(.clearAll)
            .disabled(nav == nil)
            Divider()
            Button(ReaderCommand.advancedSearch.title) { nav?.openAdvancedSearch() }
                .keyboardShortcut(.advancedSearch).disabled(nav == nil)
            Divider()
            Toggle(ReaderCommand.showPoorOCROnly.title, isOn: Binding(
                get: { nav?.filter.poorOCROnly ?? false },
                set: { value in nav?.changeFilters { $0.poorOCROnly = value } }))
                .disabled(nav == nil)
        }

        // Document (document window). ↑/↓ ALONE scroll the focused page (handled by the PDF view, not
        // bound here). The focused pane (⌘⌥←/→) is what ⌘+/⌘− zoom. A menu item holds one shortcut, so
        // ⌘= and the older ⌘↑/⌘↓ are answered by the panes themselves (`ReaderPDFView.performKeyEquivalent`).
        CommandMenu("Document") {
            if documentTags != nil {
                Button("Open Page in New Window") {
                    if let selection = doc?.newWindowSelection() {
                        openWindow(id: WindowID.document, value: selection)
                    }
                }
                .disabled(noReadingPane || doc?.imagePage == nil)
            }
            Divider()
            Button(ReaderCommand.zoomIn.title) { doc?.zoomFocusedIn() }
                .keyboardShortcut(.zoomIn).disabled(noReadingPane)
            Button(ReaderCommand.zoomOut.title) { doc?.zoomFocusedOut() }
                .keyboardShortcut(.zoomOut).disabled(noReadingPane)
            Button(ReaderCommand.fitPage.title) { doc?.fitFocused() }
                .keyboardShortcut(.fitPage).disabled(noReadingPane)
            Divider()
            // W40.reader-view-rotate: a turn is a view of the image page, remembered in the Reader's own store; the
            // file is never changed. In the preview sheet too, whose model is published to the scene.
            Button(ReaderCommand.rotateLeft.title) { doc?.rotateLeft() }
                .keyboardShortcut(.rotateLeft).disabled(!(doc?.canRotate ?? false))
            Button(ReaderCommand.rotateRight.title) { doc?.rotateRight() }
                .keyboardShortcut(.rotateRight).disabled(!(doc?.canRotate ?? false))
            Button(ReaderCommand.resetRotation.title) { doc?.resetRotation() }
                .disabled(!(doc?.canRotate ?? false) || !(doc?.isRotated ?? false))
            Divider()
            // These three need MORE than a published viewer: they need one whose view renders a find bar.
            // The preview sheet publishes a model so zoom/paging/copy/page-link reach it (W26.previewzoom),
            // which enables every `doc == nil` item (here and under Edit) — but it has no find bar and no way to type a
            // query, so ⌘F looked live and did nothing there (W26.previewzoom-fu1).
            // ⌘F is Find in every window (W40.fix-suite-shortcuts): with the navigation window in front, and no
            // preview sheet over it, it is Search OCR Text, as ⌥⌘F is. The preview sheet still has no find.
            Button(ReaderCommand.find.title) { if !noFind { doc?.beginFind() } else { nav?.requestFocusSearch() } }
                .keyboardShortcut(.find).disabled(noFind && !findSearchesLibrary)
            Button(ReaderCommand.findNext.title) { doc?.showingFind = true; doc?.findNext() }
                .keyboardShortcut(.findNext).disabled(noFind)
            Button(ReaderCommand.findPrevious.title) { doc?.showingFind = true; doc?.findPrevious() }
                .keyboardShortcut(.findPrevious).disabled(noFind)
            Divider()
            Button("Zoom In (Image)") { doc?.leftController.zoomIn() }.disabled(noReadingPane)
            Button("Zoom Out (Image)") { doc?.leftController.zoomOut() }.disabled(noReadingPane)
            Button("Zoom In (Text)") { doc?.zoomTextIn() }.disabled(noReadingPane)
            Button("Zoom Out (Text)") { doc?.zoomTextOut() }.disabled(noReadingPane)
            if let resetDocumentZoom {
                Button(ReaderCommand.resetZoom.title, action: resetDocumentZoom)
                    .keyboardShortcut(.resetZoom)
                    .disabled(noReadingPane || doc?.zoomIsDefault != false)
            }
        }
    }

    @ViewBuilder private var ocrCommands: some View {
        // W44.reocr-reader: the OCR Poor tag, written to the file through TagWriter, and the hand-off to the
        // Processor. The title says which way the toggle goes for what is selected.
        Button(nav?.poorOCRCommandTitle() ?? docTags?.poorOCRTitle ?? ReaderCommand.togglePoorOCR.title) {
            if let nav { nav.togglePoorOCR() } else { docTags?.togglePoorOCR() }
        }
        .keyboardShortcut(.togglePoorOCR).disabled(noTagTarget)
        Button(ReaderCommand.improveOCR.title) { if let nav { nav.improveOCR() } else { docTags?.improveOCR() } }
            .disabled(noTagTarget)
    }

    private func sortBy(_ field: SortField) -> [ARSortDescriptor] {
        [ARSortDescriptor(field: field, ascending: true), ARSortDescriptor(field: .name, ascending: true)]
    }
}

/// View ▸ Columns submenu. Extracted as its own `View` with `@ObservedObject` and value-captured
/// availability/visibility sets so SwiftUI re-evaluates `Toggle.disabled` when `classifications`
/// (or other optional column data) arrives after launch instead of keeping the initial `ForEach`
/// snapshot over the static `columnDefinitions` array (S-336).
private struct ColumnsMenu: View {
    @ObservedObject var nav: NavigationModel

    var body: some View {
        let hidden = nav.effectiveHiddenColumns
        let available = Set(AppKitTableView.columnDefinitions.map(\.id).filter { nav.isColumnAvailable($0) })
        Menu("Columns") {
            ForEach(AppKitTableView.columnDefinitions, id: \.id) { column in
                Toggle(column.chooserTitle, isOn: Binding(
                    get: { !hidden.contains(column.id) },
                    set: { nav.setColumn(column.id, visible: $0) }
                ))
                .disabled(column.id == "name" || !available.contains(column.id))
            }
        }
    }
}
