import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

/// The file-navigation window — a Finder-Smart-Folder-like browser over the tagged corpus.
struct NavigationWindowView: View {
    @ObservedObject var model: NavigationModel
    @EnvironmentObject var deepLinkRouter: DeepLinkRouter
    @EnvironmentObject var linkContext: ArchiveLinkContext
    @Environment(\.openWindow) var openWindow
    /// The window's undo manager, which its container edits are registered on; published for Edit ▸ Undo.
    @Environment(\.undoManager) var undoManager
    @State var showingHealth = false
    @State var showingFilters = false
    enum FilterPanel { case overview, dates, containers }
    @State var filterPanel: FilterPanel = .overview
    @State var dateFromDraft = ""
    @State var dateToDraft = ""
    @State var dateRoleDraft: DateRoleChoice = .own
    @AppStorage("ar.showTagCloud") var showingTagCloud = false
    @AppStorage("ar.showSidebar") var showingSidebar = true
    @AppStorage("ar.sidebarWidth") var sidebarWidth = 210.0
    @AppStorage("ar.infoWidth") var infoWidth = 380.0
    @AppStorage("ar.infoVisible") var infoVisible = false
    @AppStorage("ar.tagCloudWidth") var tagCloudWidth = 240.0
    @AppStorage("ar.tagCloudMinCount") var tagCloudMinCount = 1   // W40.fix-reader-tagcloud-threshold
    @AppStorage("ar.listFontSize") var listFontSize = 13.0   // C3 row density / readability
    @AppStorage(DisplayCalendarSettings.enabledKey) var calendarsEnabled = false   // W24.cal1-reader
    @State var renameText = ""
    /// The filter bar's Save to "<name>" is asking before it replaces the smart folder's rules.
    @State var confirmingSaveFiltersToScope = false
    @FocusState var searchFocused: Bool     // C5: ⌥⌘F focuses OCR search
    @FocusState private var sidebarFocused: Bool
    @FocusState private var inspectorFocused: Bool
    @State private var listFocusRequest = 0
    @State var tagFilterFocusToken = 0       // C5: ⌘L focuses the tag filter
    /// The preview sheet's viewer model while that sheet is up — see `publishedPreviewViewer`.
    @State var previewViewer: DocumentViewerModel?
    /// The window's content size, so the preview sheet can be sized to fit inside it (W40.fix-reader-preview-sheet-oversize).
    @State var contentSize: CGSize = .zero
    @State var window: NSWindow?
    /// The window's frame before it was widened for a panel, and the frame it was given, so closing the panel can
    /// put it back (W40.fix-reader-inspector-narrow).
    @State var widening: (from: NSRect, to: NSRect)?


    init(model: NavigationModel) { self.model = model }

    var body: some View {
        HStack(spacing: 0) {
            if showingSidebar {
                SidebarView(model: model, keyboardFocus: $sidebarFocused)
                    .frame(width: sidebarWidth)
                    .transition(.move(edge: .leading))
                PanelDivider(width: $sidebarWidth, panelOnLeft: true, range: 140...350, label: "Sidebar width", id: "ar.divider.sidebar")
            }
            VStack(spacing: 0) {
                filterBar
                Divider()
                HStack(spacing: 0) {
                    table
                    if showingTagCloud {
                        PanelDivider(width: $tagCloudWidth, panelOnLeft: false, range: 160...400, label: "Tags in view width", id: "ar.divider.tagCloud")
                        tagCloudPanel
                            .transition(.move(edge: .trailing))
                    }
                }
                Divider()
                statusBar
            }
            if model.showingEditor {
                PanelDivider(width: $infoWidth, panelOnLeft: false, range: 340...480,
                             label: "Inspector width", id: "ar.divider.info")
            }
            // Keep the editor mounted when hidden: an invalid draft and its hint survive ⌥⌘I. Hidden, it holds
            // the selection it had and observes nothing (`inspectorTarget`).
            TagInspectorView(model: model, paths: model.inspectorTarget.paths,
                             identity: String(model.inspectorTarget.generation), isVisible: model.showingEditor) {
                model.showingEditor = false
            }
            .equatable()
            .frame(width: model.showingEditor ? infoWidth : 0)
            .clipped().opacity(model.showingEditor ? 1 : 0)
            .disabled(!model.showingEditor).accessibilityHidden(!model.showingEditor)
            .environment(\.inspectorCloseFocus, $inspectorFocused)
        }
        .frame(minWidth: minimumWidth, minHeight: 560)
        .background(ReaderWindowNavigation(escapeSearch: { _ in
            guard searchFocused else { return false }
            focusDocumentList()
            return true
        }) { forward in
            if forward { model.goForward() } else { model.goBack() }
        })
        .background(WindowAccessor { found in
            found.tabbingMode = .disallowed
            // Also called from `updateNSView`, where state must not change: the next turn of the run loop.
            DispatchQueue.main.async {
                guard window !== found else { return }
                window = found
                fitWindow(toMinimum: minimumWidth)
            }
        })
        .onChange(of: minimumWidth) { _, width in fitWindow(toMinimum: width) }
        .overlay(alignment: .top) { TitleBarBackdrop() }   // W40.fix-reader-titlebar-gradient
        .onGeometryChange(for: CGSize.self) { $0.size } action: { contentSize = $0 }
        .animation(.easeInOut(duration: 0.2), value: showingSidebar)
        .animation(.easeInOut(duration: 0.2), value: showingTagCloud)
        .toolbar { toolbarContent }
        .onChange(of: model.filter) { model.filterOrSortChanged() }
        .onChange(of: model.sort) { model.filterOrSortChanged() }
        .onChange(of: calendarsEnabled) { model.refreshDisplayedRows() }
        .onChange(of: model.showingEditor) { _, visible in
            infoVisible = visible
            if !visible { focusDocumentList() }
        }
        .onChange(of: showingSidebar) { _, visible in
            if !visible, sidebarFocused { focusDocumentList() }
        }
        .onChange(of: searchFocused) { _, focused in
            if !focused { model.endFilterTextEdit(.ocr) }
        }
        .sheet(item: $model.cloudSyncLocation) { location in
            CatalogueCloudSyncSheet(location: location) { model.rescan() }
        }
        .sheet(isPresented: $model.showingTagChanges) { TagChangesSheet(model: model) }
        .sheet(isPresented: $model.showingSaveDialog) { SaveSearchSheet(model: model) }
        .sheet(isPresented: Binding(get: { model.containerLevelsDraft != nil },
                                    set: { if !$0, model.containerLevelsDraft != nil { model.dismissContainerLevels() } })) {
            if let edit = model.containerLevelsDraft {
                ContainerLevelsSheet(draft: edit.draft, mapDirectory: edit.mapDirectory, error: model.containerLevelsError,
                                     saving: model.containerLevelsSaving,
                                     onSave: { model.saveContainerLevels(edit, map: $0.map) },
                                     onCancel: { model.dismissContainerLevels() })
                    .id(edit.id)
            }
        }
        .sheet(isPresented: $model.showingManualReview) { ReaderManualReviewSheet(model: model) }
        .sheet(isPresented: $model.showingSegmentExport, onDismiss: model.dismissSegmentExport) {
            if let draft = model.segmentExport {
                SegmentExportSheet(draft: draft) { model.reportSegmentExport($0) }
            } else {
                SegmentExportPreparation(error: model.segmentExportError) { model.showingSegmentExport = false }
            }
        }
        .sheet(item: $model.advancedSearchRequest) { request in AdvancedSearchSheet(model: model, request: request) }
        .alert("Rename Smart Folder", isPresented: Binding(
            get: { model.renamingSearch != nil },
            set: { if !$0 { model.renamingSearch = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let s = model.renamingSearch { model.savedSearches.rename(s.id, to: renameText) }
                model.renamingSearch = nil
            }
            Button("Cancel", role: .cancel) { model.renamingSearch = nil }
        }
        .onChange(of: model.renamingSearch) { _, s in if let s { renameText = s.name } }
        .alert(model.savedScope.map { SmartFolderReplace.title($0.name) } ?? "",
               isPresented: $confirmingSaveFiltersToScope) {
            Button("Replace") { model.saveFiltersToScope() }.accessibilityIdentifier("ar.filter.saveTo.replace")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(SmartFolderReplace.message)
        }
        .onChange(of: model.focusSearchRequest) { focusNavigationPane(.search) }
        .onChange(of: model.focusTagFilterRequest) {
            filterPanel = .overview
            showingFilters = true
            tagFilterFocusToken &+= 1
        }       // C5 ⌘L
        .sheet(isPresented: $model.showingPreview, onDismiss: focusDocumentList) {
            PreviewSheet(selection: model.documentSelection(), nav: model, published: $previewViewer,
                         size: PreviewSheet.fittedSize(in: contentSize)) {
                model.showingPreview = false
                openSelection()   // "Open" → jump to the full document window
            }
        }
        .previewImagePrefetch(model: model)   // W40.fix-reader-preview-image-speed
        .navigationTitle("Archive Reader")
        .focusedSceneObject(model)
        .focusedSceneObject(publishedPreviewViewer)   // W26.previewzoom — the preview sheet's viewer
        .focusedSceneValue(\.openSelection) { openSelection() }
        .focusedSceneValue(\.focusNavigationPane) { focusNavigationPane($0) }
        .focusedSceneValue(\.windowUndoManager, undoManager)   // W49.reader-undo-menu-names
        // W23.m4 — page-link publication + the deep-link "open the viewer ON the cited page" bridge.
        // Extracted into one modifier: adding them inline blew this body's type-check budget.
        .archivePageLinkBridge(model: model, context: linkContext, windows: deepLinkRouter.documentWindows,
                               openWindow: openWindow)
        .onAppear { deepLinkRouter.nav = model; model.attach(linkContext: linkContext); model.showingEditor = infoVisible }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.applicationDidBecomeActive()
        }
    }

    // MARK: Minimum width (W40.fix-reader-inspector-narrow)

    /// The content column's own minimum: the filter bar and table at their compact widths. Measured by
    /// `NavigationWindowMinimumWidthTests`, which fails if the column needs more.
    static let contentColumnMinWidth: CGFloat = 600

    /// The window's minimum width for the panels showing. Its sidebar and Inspector have fixed widths, so with
    /// both open a 900-pt window left the content column less than it needs, and the row ran past the window's
    /// right edge with the Inspector's Close button outside it. The panels and the column are added up instead;
    /// 900 pt stays the floor.
    static func minimumWidth(sidebar: CGFloat?, inspector: CGFloat?) -> CGFloat {
        let panels = [sidebar, inspector].compactMap { $0 }.map { $0 + PanelDivider.width }.reduce(0, +)
        return max(900, panels + contentColumnMinWidth)
    }

    var minimumWidth: CGFloat {
        Self.minimumWidth(sidebar: showingSidebar ? sidebarWidth : nil, inspector: model.showingEditor ? infoWidth : nil)
    }

    /// A larger minimum does not move a window that is already narrower, so it is widened here, as Pages widens its
    /// window for the Inspector; and when the panel closes it goes back to the frame it had, unless it has been
    /// moved or resized since.
    func fitWindow(toMinimum width: CGFloat) {
        guard let window else { return }
        if let grown = Self.widened(window.frame, toContentWidth: width, in: window) {
            let from = widening?.from ?? window.frame
            window.setFrame(grown, display: true)
            widening = (from, window.frame)
        } else if let w = widening {
            if window.frame != w.to { widening = nil }   // the reader has moved or resized it: theirs now
            else if window.contentRect(forFrameRect: w.from).width >= width - 0.5 {
                window.setFrame(w.from, display: true)
                widening = nil
            }
        }
    }

    /// `frame` widened so its content is `width` wide, moved left where the screen's right edge is in the way;
    /// `nil` when it is already wide enough.
    static func widened(_ frame: NSRect, toContentWidth width: CGFloat, in window: NSWindow) -> NSRect? {
        let content = window.contentRect(forFrameRect: frame)
        guard content.width < width - 0.5 else { return nil }
        var grown = frame
        grown.size.width += width - content.width
        if let visible = window.screen?.visibleFrame, grown.maxX > visible.maxX {
            grown.origin.x = max(visible.minX, visible.maxX - grown.width)
        }
        return grown
    }

    /// The preview sheet's `DocumentViewerModel`, published to the SCENE so `ArchiveReaderCommands`'
    /// `@FocusedObject var doc` sees it and the Document menu's zoom/fit commands (⌘0, ⌘↑, ⌘↓) act on the
    /// preview — and `nil` the instant that sheet is gone (W26.previewzoom).
    ///
    /// 🔺 **Why the nav window publishes a model it does not own.** The obvious fix was to change the
    /// sheet's own `.focusedObject(model)` to `.focusedSceneObject(model)`. That half works and is a trap:
    /// **a focused-scene value is NOT retracted when the view that set it is torn down.** Measured in the
    /// VM, 2026-08-10 — with the sheet publishing itself, `Fit Page` was correctly enabled while the sheet
    /// was open and *stayed enabled after it was dismissed*, a live command pointing at a dead preview
    /// model (and ⌘C / ⌘⇧C in the Document menu then shadow the Selection menu's own bindings in the nav
    /// window). A view that has been destroyed cannot publish `nil`, so the publisher has to be something
    /// that outlives the sheet. This view does; `PreviewSheet.published` is the binding it reports through.
    ///
    /// The `showingPreview` gate is deliberately belt-and-braces over that binding: `onDisappear` is not
    /// guaranteed on every teardown path, but the sheet cannot be on screen with its own `isPresented`
    /// binding false, so gating on it cannot leave a stale publication behind.
    var publishedPreviewViewer: DocumentViewerModel? {
        model.showingPreview ? previewViewer : nil
    }

    // MARK: Table (AppKit NSTableView for virtualized, high-performance scrolling at scale)

    var table: some View {
        AppKitTableView(
            model: model,
            selection: $model.selection,
            fontSize: listFontSize,
            scrollRequest: model.scrollRequest,
            scrollTargetID: model.scrollTargetID,
            scrollTargetAtTop: model.scrollTargetAtTop,
            onDoubleClick: { openSelection() },
            buildContextMenu: { _ in buildNSContextMenu() },
            onOpenFile: { file in
                model.showingPreview = false
                openWindow(id: WindowID.document, value: DocumentSelection(filePaths: [file.path]))
            },
            focusRequest: listFocusRequest,
            onPreviewSelection: { if !model.selectedFiles.isEmpty { model.showingPreview = true } }
        )
        .overlay { tableOverlay }
        // G4 keyboard triage — a focus-scoped key cluster (fires only when the list has key focus, so it
        // never triggers while typing in the filter / search fields, and bare keys don't shadow the ⌘
        // menu accelerators). Physical cluster on a US layout: [ = previous unread, ] = next unread,
        // \ = mark read & advance.
        .onKeyPress(characters: CharacterSet(charactersIn: "[]\\"), phases: .down) { press in
            guard press.modifiers.isEmpty, !Self.isEditingText else { return .ignored }
            switch press.characters {
            case "]":  model.selectNextUnread();     return .handled
            case "[":  model.selectPreviousUnread(); return .handled
            case "\\": model.markReadAndAdvance();    return .handled
            default:   return .ignored
            }
        }
    }

    /// Whether the key window's first responder is a field editor, i.e. text is being typed somewhere inside it.
    static var isEditingText: Bool { NSApp.keyWindow?.firstResponder is NSText }

    func focusDocumentList() { focusNavigationPane(.list) }

    private func focusNavigationPane(_ pane: LibraryFocusPane) {
        let destination = pane.available(sidebar: showingSidebar, inspector: model.showingEditor)
        showingFilters = false
        switch destination {
        case .sidebar: sidebarFocused = true
        case .list:
            searchFocused = false
            sidebarFocused = false
            inspectorFocused = false
            listFocusRequest &+= 1
        case .search: searchFocused = true
        case .inspector: inspectorFocused = true
        }
    }

    /// Build an NSMenu for the table's right-click context menu (bridges SwiftUI actions to AppKit).
    func buildNSContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open in Document View", action: #selector(ContextMenuActions.openInDocView), keyEquivalent: "")
        menu.addItem(withTitle: "Preview", action: #selector(ContextMenuActions.preview), keyEquivalent: "")
        // W40.reader-show-in-all-files: only where something narrows the list.
        if model.canShowInAllFiles {
            menu.addItem(withTitle: "Show in All Files", action: #selector(ContextMenuActions.showInAllFiles), keyEquivalent: "")
        }
        menu.addItem(withTitle: ReaderCommand.revealInFinder.title, action: #selector(ContextMenuActions.revealInFinder), keyEquivalent: "")
        menu.addItem(withTitle: ReaderCommand.openInDefaultApp.title, action: #selector(ContextMenuActions.openInDefaultApp), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Link(s)", action: #selector(ContextMenuActions.copyLinks), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Archive Link(s)", action: #selector(ContextMenuActions.copyArchiveLinks), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Archival Location", action: #selector(ContextMenuActions.copyArchivalLocation),
                     keyEquivalent: "")
        menu.addItem(withTitle: "New Note in Archive Notes", action: #selector(ContextMenuActions.newNoteInArchiveNotes),
                     keyEquivalent: "")
        let export = NSMenuItem(title: "Export", action: nil, keyEquivalent: "")
        let exportMenu = NSMenu()
        export.submenu = exportMenu
        for format in ResearchExportFormat.findingAidFormats + ResearchExportFormat.referenceFormats {
            let title = format.isFindingAid ? "Finding Aid (\(format.label))…" : "\(format.label)…"
            let item = exportMenu.addItem(withTitle: title, action: #selector(ContextMenuActions.exportResearch(_:)),
                                          keyEquivalent: "")
            item.representedObject = format.rawValue
        }
        exportMenu.addItem(withTitle: ReaderCommand.exportToZotero.title, action: #selector(ContextMenuActions.exportToZotero), keyEquivalent: "")
        exportMenu.addItem(withTitle: ReaderCommand.addToZotero.title, action: #selector(ContextMenuActions.addToZotero), keyEquivalent: "")
        exportMenu.addItem(withTitle: ReaderCommand.exportWithCatalogue.title, action: #selector(ContextMenuActions.exportWithCatalogue),
                     keyEquivalent: "")
        exportMenu.addItem(withTitle: ReaderCommand.exportSharingCopy.title, action: #selector(ContextMenuActions.exportSharingCopy),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Review Documents…",
                     action: #selector(ContextMenuActions.reviewDocuments), keyEquivalent: "")
        exportMenu.addItem(withTitle: ReaderCommand.saveCombinedSegments.title,
                     action: #selector(ContextMenuActions.saveCombinedSegments), keyEquivalent: "")
        menu.addItem(export)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Mark Read", action: #selector(ContextMenuActions.markRead), keyEquivalent: "")
        menu.addItem(withTitle: "Mark Unread", action: #selector(ContextMenuActions.markUnread), keyEquivalent: "")
        menu.addItem(withTitle: "Toggle Flag", action: #selector(ContextMenuActions.toggleFlag), keyEquivalent: "")
        let ocr = NSMenuItem(title: "OCR", action: nil, keyEquivalent: "")
        let ocrMenu = NSMenu()
        ocr.submenu = ocrMenu
        ocrMenu.addItem(withTitle: model.poorOCRCommandTitle(), action: #selector(ContextMenuActions.togglePoorOCR),
                        keyEquivalent: "")
        ocrMenu.addItem(withTitle: ReaderCommand.improveOCR.title, action: #selector(ContextMenuActions.improveOCR),
                        keyEquivalent: "")
        menu.addItem(ocr)
        menu.addItem(withTitle: "Show Inspector", action: #selector(ContextMenuActions.editTags), keyEquivalent: "")
        // W24.cal1-reader: only with Options ▸ Dates ▸ "Show dates in other calendars" on, and a root
        // marker to key the choice by (without one a pick could not be stored).
        let calendarMenu = calendarsEnabled && model.canChooseDisplayCalendar ? displayCalendarMenu() : nil
        if let calendarMenu {
            let item = NSMenuItem(title: "Show Date In", action: nil, keyEquivalent: "")
            item.submenu = calendarMenu
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Select Document Run", action: #selector(ContextMenuActions.selectDocRun), keyEquivalent: "")

        // Wire each item's target to a trampoline that captures the model.
        let trampoline = ContextMenuActions(model: model, openSelection: { openSelection() })
        // Prevent deallocation during menu tracking by retaining via objc association.
        objc_setAssociatedObject(menu, "trampoline", trampoline, .OBJC_ASSOCIATION_RETAIN)
        for item in menu.items where !item.isSeparatorItem {
            item.target = trampoline
        }
        for item in exportMenu.items + ocrMenu.items + (calendarMenu?.items ?? []) { item.target = trampoline }
        return menu
    }

    /// One item per calendar (the names Notes' picker uses), the selection's shared choice checked.
    func displayCalendarMenu() -> NSMenu {
        let menu = NSMenu(title: "Show Date In")
        let current = model.selectionDisplayCalendar
        for calendar in DisplayCalendar.allCases {
            let item = NSMenuItem(title: calendar.displayName, action: #selector(ContextMenuActions.setDisplayCalendar(_:)),
                                  keyEquivalent: "")
            item.representedObject = calendar.rawValue
            item.state = calendar == current ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// Status overlay on the results area so the user always knows what's happening.
    ///
    /// ⚠️ **This is where the 2026-08-04 incident was actually rendered.** The old final branch read
    /// *"No Read/Unread-tagged PDFs were found in this folder"* — a claim about the corpus — whenever
    /// the list was empty and discovery was not gathering, which was also true when Spotlight had gone
    /// blind over 1,849 tagged files. What the app may say is now decided by `LibraryEmptyState`
    /// (pure, unit-tested): the "nothing is tagged" wording is reachable **only** from a pass that
    /// completed, read everything it saw, held its root still, and counted at least one file — and it
    /// must quote that count.
    @ViewBuilder private var tableOverlay: some View {
        // A first scan is the one phase where a list-blanking spinner is honest: there are no rows yet.
        if model.presentationLibrary.phase.isFirstScan {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text("Finding tagged documents…").font(.headline).foregroundStyle(.secondary)
                Text(firstScanDetail).font(.callout).foregroundStyle(.tertiary)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        } else {
            switch model.emptyListState {
            case .none where !model.library.usesCatalogue && model.library.catalogueCompanionsSeen > 0:
                // A listed folder that also holds catalogue output (whose PDFs carry no Finder tags) says so at the foot of the list.
                let records = model.library.catalogueCompanionsSeen
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Text("This folder also holds \(records) catalogue record\(records == 1 ? "" : "s"); "
                             + "PDFs without Finder tags are listed only with the catalogue companions.")
                            .font(.callout)
                        Button("Use Catalogue Companions for This Folder") { model.setCatalogueMode(true) }
                            .controlSize(.small)
                            .accessibilityIdentifier("ar.list.useCatalogue")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("ar.list.catalogueRecords")
                    .padding(.bottom, 10)
                }
            case .none:
                EmptyView()
            // W49.reader-ux-gaps-small: both states carry their way out, as the others do.
            case .noRoot:
                ContentUnavailableView {
                    Label("No archive folder chosen", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("Choose the folder with your archive PDFs. If you’re starting with scans or photos, "
                         + "use Archive Processor to turn them into PDFs first.\n\n" + CloudDriveWarning.catalogueAdvice)
                } actions: {
                    chooseFolderButton
                }
            case .scanning:
                ContentUnavailableView(model.library.usesCatalogue ? "Looking for PDFs…" : "Looking for tagged documents…",
                                       systemImage: "magnifyingglass",
                                       description: Text("Scanning \(model.presentationLibrary.scopeDescription)."))
            case let .couldNotLook(failure):
                ContentUnavailableView {
                    Label(failure.message, systemImage: "exclamationmark.triangle.fill")
                } description: {
                    Text(failure.detail)
                } actions: {
                    HStack {
                        Button("Rescan") { model.rescan() }
                            .accessibilityIdentifier("ar.empty.rescan")
                        chooseFolderButton
                    }
                }
            // The second sentence squares the scanned count with the status bar's "0 total", which counts
            // only listed (tagged) documents; both offer the way out (W40.fix-reader-visual-polish).
            // The button sits outside the combined element, which UI tests read as one sentence, so it stays
            // its own pressable control.
            case .nothingTagged where !model.library.usesCatalogue && model.library.catalogueCompanionsSeen > 0:
                // W49.storage-finder: new Processor output keeps its fields in catalogue records, with no Finder tags.
                let records = model.library.catalogueCompanionsSeen
                VStack(spacing: 0) {
                    ContentUnavailableView(
                        "No tagged documents", systemImage: "doc.text.magnifyingglass",
                        description: Text("\(records) PDF\(records == 1 ? " here keeps its" : "s here keep their") fields in "
                                          + "a catalogue companion file, not in Finder tags. Use the catalogue companions "
                                          + "to list " + (records == 1 ? "it." : "them.")))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ar.empty.catalogueRecords")
                    HStack {
                        Button("Use Catalogue Companions for This Folder") { model.setCatalogueMode(true) }
                            .accessibilityIdentifier("ar.empty.useCatalogue")
                        chooseFolderButton
                    }
                    .padding(.bottom, 16)
                }
                .emptyStateBackdrop()
            case let .nothingTagged(scanned):
                let scannedMessage = "Scanned \(scanned) file\(scanned == 1 ? "" : "s") in this folder."
                VStack(spacing: 0) {
                    ContentUnavailableView(
                        model.library.usesCatalogue ? "No PDFs found" : "No tagged documents", systemImage: "tray",
                        description: Text(scannedMessage + (model.library.usesCatalogue ? ""
                                          : " None carry a Read or Unread tag. The list shows only documents that do.")
                                          + " If these are scans or photos, make PDFs in Archive Processor first."))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ar.empty.nothingTagged")
                    chooseFolderButton.padding(.bottom, 16)
                }
                .emptyStateBackdrop()
            case .folderIsEmpty:
                VStack(spacing: 0) {
                    ContentUnavailableView("Nothing in this folder", systemImage: "tray",
                                           description: Text("Save PDFs here with Archive Processor, then rescan, or choose another folder."))
                    HStack {
                        Button("Rescan") { model.rescan() }
                            .accessibilityIdentifier("ar.empty.rescan")
                        chooseFolderButton
                    }
                    .padding(.bottom, 16)
                }
                .emptyStateBackdrop()
            case .ocrSearchUnavailable:
                OCRSearchUnavailableView(rescan: model.rescan)
                    .emptyStateBackdrop()
            // W40.fix-reader-filter-bar (reader-1 row 8): says which filter hid the rows and offers to clear it.
            case .filteredOut:
                VStack(spacing: 0) {
                    ContentUnavailableView("No matches", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text(model.emptyListExplanation))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ar.empty.filteredOut")
                    filteredOutActions.padding(.bottom, 16)
                }
                .emptyStateBackdrop()
            }
        }
    }

    /// One button per filter that alone hides the rows, then Clear All (the filter bar's Clear: a smart folder
    /// stays, which is why leaving one is its own button when it is the cause).
    var filteredOutActions: some View {
        let chips = model.listConstraints
        let causes = chips.filter { model.emptyListCauses.contains($0.facet) }
        return VStack(spacing: 6) {
            ForEach(causes) { chip in
                Button(chip.facet == .smartFolder ? "Leave \(chip.label)" : "Clear \(chip.label)") {
                    model.removeFilter(chip.facet)
                }
                .accessibilityIdentifier("ar.empty.clear.\(chip.accessibilityIdentifier)")
            }
            if chips.contains(where: { $0.facet != .smartFolder }) {
                Button("Clear All") { model.clearUserFilters() }
                    .help(model.clearAllHelp)
                    .accessibilityIdentifier("ar.empty.clearAll")
            }
        }
    }

    var chooseFolderButton: some View {
        Button("Choose Folder…") { model.chooseRoot() }
            .accessibilityIdentifier("ar.empty.chooseFolder")
    }

    /// Live progress under the first-scan spinner — a real count, which the Spotlight path could never
    /// give (it reported only "gathering" until it was done).
    var firstScanDetail: String {
        guard case let .firstScan(done, seen) = model.presentationLibrary.phase, seen > 0 else {
            return "in \(model.presentationLibrary.scopeDescription)"
        }
        return "\(done) tagged of \(seen) scanned in \(model.presentationLibrary.scopeDescription)"
    }

    /// Subject tags plus date/quality tokens, comma-joined for the "File tags" column.
}
