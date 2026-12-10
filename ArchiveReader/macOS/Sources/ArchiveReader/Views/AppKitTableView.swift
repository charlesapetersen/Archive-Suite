import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

// MARK: - NSViewRepresentable bridge

/// A high-performance AppKit `NSTableView` wrapped for SwiftUI. Replaces the SwiftUI `Table` for
/// the navigation window: virtualized rows (cell reuse), a reload that asks only for the rows on screen,
/// and AppKit-native column-header sorting. The data model (`NavigationModel.displayed`) and tag
/// mutations (`NavigationModel`) are unchanged — this is a VIEW-layer swap only.
struct AppKitTableView: NSViewRepresentable {
    struct ColumnDefinition {
        let id: String
        let title: String
        let width: CGFloat
        let minWidth: CGFloat
        let maxWidth: CGFloat
        let sortField: SortField?
        /// Gives and takes width when the table's space changes (the tag cloud opening, the window resizing).
        var flexible = false
        /// The name in the header's menu, where a bare ⚑ or ⚠︎ says nothing.
        var menuTitle: String? = nil
        /// The header's tooltip: what the column shows and how it sorts (W40.fix-reader-columns).
        var toolTip = ""

        var chooserTitle: String { menuTitle ?? title }
    }

    /// The page-2 `Classification:` column. Its id predates the column's name, Capture marker.
    static let captureMarkerColumnID = "classification"

    /// Where each file sits in its archive (W47.ct-reader-view).
    static let containerColumnID = "container"

    /// Page 2's item fields with the user's corrections (W49.reader-item-fields-search).
    static let itemFieldsColumnID = "itemFields"

    static let optionalColumnIDs: Set<String> = ["type", captureMarkerColumnID, containerColumnID, itemFieldsColumnID]

    /// One source for construction, the View and header menus, and tests.
    static let columnDefinitions: [ColumnDefinition] = [
        .init(id: "flag", title: "⚑", width: 26, minWidth: 26, maxWidth: 30, sortField: .flag,
              menuTitle: "⚑ Flag",
              toolTip: "Flag: your own mark for files to come back to. The Reader keeps it; the file is not changed. "
                  + "Click to sort flagged files first; Toggle Flag is in the Tags menu."),
        .init(id: "warning", title: "⚠︎", width: 24, minWidth: 24, maxWidth: 28, sortField: .attention,
              menuTitle: "⚠︎ Needs attention",
              toolTip: "Needs attention: a PDF that could not be opened or has no selectable text. "
                  + "Click to sort these files first; click a file’s warning for its reason and next steps."),
        .init(id: "date", title: "Document date", width: 140, minWidth: 110, maxWidth: 220, sortField: .date,
              toolTip: "The document's own date, from its tags. Click to sort; undated files go last."),
        // File name's and File tags' minimums are what lets every column fit at the 900-pt window beside the
        // default sidebar, Read included (W40.fix-reader-narrow-read-column); `TableColumnFitter` has the sums.
        .init(id: "name", title: "File name", width: 320, minWidth: 140, maxWidth: 800, sortField: .name, flexible: true,
              toolTip: "The file's name. Always shown. Click to sort."),
        .init(id: "type", title: "Type", width: 56, minWidth: 44, maxWidth: 80, sortField: .fileType,
              toolTip: "The file's type, such as PDF or JPEG. Click to sort."),
        .init(id: captureMarkerColumnID, title: "Capture marker", width: 132, minWidth: 100, maxWidth: 220, sortField: nil,
              toolTip: "What the Processor recorded on page 2 when it made the file: Box, Folder, Document Start "
                  + "or Continuation. Files made before the apps have none, so the column is offered only once "
                  + "a file in the library has one. It names the kind of capture, not the box or folder a file is in."),
        .init(id: containerColumnID, title: "Container", width: 170, minWidth: 100, maxWidth: 360, sortField: .container,
              toolTip: "The box and folder a file is in, or its collection when no box is known: from the folder "
                  + "names, as the folder levels read them (File ▸ Container Levels…), and from the container "
                  + "records the apps keep beside the files. ⚠︎ marks sources that disagree. Offered once a file "
                  + "in the library has one. Click to sort."),
        .init(id: itemFieldsColumnID, title: "Item fields", width: 200, minWidth: 100, maxWidth: 500,
              sortField: .itemFields,
              toolTip: "The document's title, byline, publication and other item fields, as the Inspector shows "
                  + "them: from page 2, with your corrections in their place. Offered once a file in the library "
                  + "has one. Point at a cell for each field. Click to sort, by the title first; files with none "
                  + "go last."),
        .init(id: "tags", title: "File tags", width: 300, minWidth: 100, maxWidth: 600, sortField: .subjects, flexible: true,
              toolTip: "The file's topic tags. Click a cell to edit them; click the header to sort."),
        // Quality holds a 75-pt pop-up inset 1 pt each side, so 78 is the narrowest it fits in. At 72 it overhung
        // its cell, unseen while the column sat scrolled off past the window (W40.fix-reader-tagcloud-width).
        .init(id: "quality", title: "Quality", width: 80, minWidth: 78, maxWidth: 100, sortField: .quality,
              toolTip: "The scan's quality, Q1 (best) to Q3. Choose it in the cell. Click to sort."),
        .init(id: "read", title: "Read", width: 84, minWidth: 70, maxWidth: 110, sortField: .readState,
              toolTip: "Whether you have read the file. Click the cell to change it; click the header to sort."),
    ]

    /// The columns. How they share the width is `TableColumnFitter`'s job, started once the table is in its scroll
    /// view (`fitColumns(of:)`).
    @MainActor
    static func addColumns(to tableView: NSTableView) {
        for col in columnDefinitions {
            let tc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(col.id))
            if col.id == "flag" || col.id == "warning" {
                tc.headerCell = IconSortHeaderCell(textCell: col.title)
            }
            tc.title = col.title
            tc.width = col.width
            tc.minWidth = col.minWidth
            tc.maxWidth = col.maxWidth
            tc.resizingMask = .userResizingMask
            tc.headerToolTip = col.toolTip
            if let sf = col.sortField {
                tc.sortDescriptorPrototype = NSSortDescriptor(key: sf.rawValue, ascending: true)
            }
            tableView.addTableColumn(tc)
        }
    }

    /// Start fitting the columns to the scroll view's width (W40.fix-reader-tagcloud-width). The table must
    /// already be the scroll view's document view; the caller keeps the fitter.
    @MainActor
    static func fitColumns(of tableView: NSTableView) -> TableColumnFitter {
        TableColumnFitter(tableView: tableView, flexibleIDs: columnDefinitions.filter(\.flexible).map(\.id))
    }

    @ObservedObject var model: NavigationModel
    @Binding var selection: Set<ArchiveFile.ID>
    var fontSize: CGFloat
    var scrollRequest: Int
    var scrollTargetID: ArchiveFile.ID?
    /// Put `scrollTargetID` at the top of the list rather than just into view (a relaunch's place).
    var scrollTargetAtTop = false
    var onDoubleClick: () -> Void
    var buildContextMenu: (Set<ArchiveFile.ID>) -> NSMenu?
    var onOpenFile: (ArchiveFile) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator

        let scrollView = PixelAlignedScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let tableView = ContextMenuTableView()
        tableView.setAccessibilityIdentifier("ar.table")
        tableView.setAccessibilityLabel("Archive files")
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.rowHeight = max(20, fontSize * 1.8)
        tableView.usesAutomaticRowHeights = true
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        let headerView = ColumnPickerHeaderView()
        headerView.setAccessibilityIdentifier("ar.table.header")
        headerView.currentSort = { [weak coordinator] in coordinator?.parent.model.sort ?? LibrarySort.default }
        headerView.onSetSecondarySort = { [weak coordinator] field, ascending in
            guard let c = coordinator else { return }
            var sort = c.parent.model.sort
            // Keep the primary, replace/add the secondary
            sort = [sort.first ?? ARSortDescriptor(field: .date, ascending: true),
                    ARSortDescriptor(field: field, ascending: ascending)]
            c.parent.model.sort = sort
        }
        headerView.onRemoveSecondarySort = { [weak coordinator] in
            guard let c = coordinator else { return }
            if let primary = c.parent.model.sort.first {
                c.parent.model.sort = [primary]
            }
        }
        headerView.onResetSort = { [weak coordinator] in
            coordinator?.parent.model.sort = LibrarySort.default
        }
        headerView.isColumnAvailable = { [weak coordinator] id in coordinator?.parent.model.isColumnAvailable(id) ?? true }
        headerView.onSetColumnVisible = { [weak coordinator] id, visible in
            coordinator?.parent.model.setColumn(id, visible: visible)
        }
        tableView.headerView = headerView
        tableView.target = coordinator
        tableView.doubleAction = #selector(Coordinator.tableViewDoubleClicked(_:))
        tableView.contextMenuProvider = { [weak coordinator] selIDs in
            coordinator?.parent.buildContextMenu(selIDs)
        }

        Self.addColumns(to: tableView)

        coordinator.applyHiddenColumns(model.effectiveHiddenColumns, to: tableView)

        scrollView.documentView = tableView
        coordinator.tableView = tableView
        coordinator.observeScrolling(of: scrollView)
        tableView.onUserInput = { [weak coordinator] in coordinator?.parent.model.userMovedInList() }
        tableView.onOpenSelection = { [weak coordinator] in coordinator?.parent.onDoubleClick() }
        tableView.onPreviewSelection = { [weak coordinator] in coordinator?.parent.onPreviewSelection?() }
        tableView.onExtendSelection = { [weak coordinator] in coordinator?.parent.model.extendSelectionInList($0) }
        scrollView.onScrollWheel = tableView.onUserInput
        coordinator.columnFitter = Self.fitColumns(of: tableView)

        // The coordinator is both data source and delegate: the rows are `currentSnapshotIDs`, and cells and row
        // views come from the delegate (W40.fix-reader-table-apply-at-size).
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        tableView.sortDescriptors = sortDescriptorsFromModel()

        coordinator.showRows(model.displayed, rowIndex: model.displayedRowIndex)
        coordinator.syncSelection(selection)

        return scrollView
    }

    var focusRequest = 0
    var onPreviewSelection: (() -> Void)?

    @MainActor
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        guard let tableView = coordinator.tableView else { return }
        if coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async { [weak tableView] in
                guard let tableView, let window = tableView.window, window.attachedSheet == nil else { return }
                window.makeFirstResponder(tableView)
            }
        }

        coordinator.parent = self

        // Font size
        if coordinator.currentFontSize != fontSize {
            coordinator.currentFontSize = fontSize
            tableView.rowHeight = max(20, fontSize * 1.8)
            let visRange = tableView.rows(in: tableView.visibleRect)
            if visRange.length > 0 {
                tableView.reloadData(forRowIndexes: IndexSet(integersIn: visRange.location..<(visRange.location + visRange.length)),
                                     columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            } else {
                tableView.reloadData()
            }
        }

        // W40.suite-item-types: a new marker colour redraws the visible names.
        if coordinator.currentMarkerColours != model.itemTypeMarkerColours {
            coordinator.currentMarkerColours = model.itemTypeMarkerColours
            let rowSet = Self.loadedRows(of: tableView)
            if !rowSet.isEmpty {
                tableView.reloadData(forRowIndexes: rowSet,
                                     columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            }
        }

        // Only diff the snapshot when `displayed` actually changed.
        let gen = model.displayedGeneration
        var rowsChanged = false
        if coordinator.lastDisplayedGeneration != gen {
            // Only row patches since the rows the table last took: the surviving rows keep their place.
            let onlyPatched = coordinator.lastDisplayedGeneration >= 0
                && model.lastRebuildGeneration <= coordinator.lastDisplayedGeneration
            coordinator.lastDisplayedGeneration = gen
            if coordinator.showRows(model.displayed, orderGeneration: model.displayedOrderGeneration,
                                    keepingPlace: onlyPatched, rowIndex: model.displayedRowIndex) {
                rowsChanged = true
            } else {
                // IDs unchanged but values may have changed (tag edit, flag toggle, a search cleared) — reload
                // every row the table holds a view for, not only the visible rect: rows prepared just past it
                // kept a cleared search's snippet and showed it when the shorter rows brought them on screen
                // (W40.fix-reader-ocr-clear-preview). Their heights may change with the snippet line.
                // Exclude the row with an active tag edit to prevent editor dismissal.
                var rowSet = Self.loadedRows(of: tableView)
                if let editID = coordinator.editingItemID,
                   let editIdx = coordinator.rowByID[editID] {
                    rowSet.remove(editIdx)
                }
                if !rowSet.isEmpty {
                    tableView.reloadData(
                        forRowIndexes: rowSet,
                        columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
                    tableView.noteHeightOfRows(withIndexesChanged: rowSet)
                }
            }
        }

        // Search snippets filled in after the hits were listed (W40.fix-reader-fts-snippets): redraw the
        // loaded rows (visible or prepared past the visible rect) that got one, and let them grow by the line.
        if coordinator.lastSnippetFillGeneration != model.snippetFillGeneration {
            coordinator.lastSnippetFillGeneration = model.snippetFillGeneration
            let filled = model.takeFilledSnippetPaths()
            let ids = coordinator.currentSnapshotIDs
            var rowSet = Self.loadedRows(of: tableView).filteredIndexSet {
                $0 < ids.count && filled.contains(UTF8Key(ids[$0].path))
            }
            if let editID = coordinator.editingItemID, let editIdx = coordinator.rowByID[editID] {
                rowSet.remove(editIdx)
            }
            if !rowSet.isEmpty {
                tableView.reloadData(forRowIndexes: rowSet,
                                     columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
                tableView.noteHeightOfRows(withIndexesChanged: rowSet)
            }
        }

        // A new container catalog: redraw the loaded rows' Container cells.
        if coordinator.lastContainerGeneration != model.containerCatalogRevision {
            coordinator.lastContainerGeneration = model.containerCatalogRevision
            let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(Self.containerColumnID))
            let rowSet = Self.loadedRows(of: tableView)
            if column >= 0, !rowSet.isEmpty {
                tableView.reloadData(forRowIndexes: rowSet, columnIndexes: IndexSet(integer: column))
            }
        }

        // Item fields read again (a pass, or a correction): redraw the loaded rows' Item fields cells.
        if coordinator.lastItemFieldsGeneration != model.itemFieldsRevision {
            coordinator.lastItemFieldsGeneration = model.itemFieldsRevision
            let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(Self.itemFieldsColumnID))
            let rowSet = Self.loadedRows(of: tableView)
            if column >= 0, !rowSet.isEmpty {
                tableView.reloadData(forRowIndexes: rowSet, columnIndexes: IndexSet(integer: column))
            }
        }

        // Shown or hidden from the header's menu, or Capture marker's first value arriving.
        if coordinator.applyHiddenColumns(model.effectiveHiddenColumns, to: tableView) {
            coordinator.columnFitter?.fit()
        }

        // Flags live in `FlagStore`, not in the rows, so a toggle leaves `displayedGeneration` alone and the
        // reload above never ran: the ⚑ cell kept its old value (W40.fix-reader-flag).
        coordinator.reloadFlagChanges(model.flags.flagged)

        // Selection sync (SwiftUI → AppKit). Also after the rows change: the highlight is row indices,
        // and a new snapshot shifts or drops them while the model's selection stays the same, so the
        // `lastPushedSelection` check alone left a selection unhighlighted — the "2 selected", nothing highlighted, of
        // `W40.fix-reader-phantom-selection`.
        if rowsChanged || coordinator.lastPushedSelection != selection {
            coordinator.syncSelection(selection)
        }
        if rowsChanged { coordinator.remarkFileOnView() }
        coordinator.markFileOnView(model.fileOnViewPath)

        // Sort descriptors
        let modelDescs = sortDescriptorsFromModel()
        if tableView.sortDescriptors != modelDescs {
            coordinator.isSortingFromModel = true
            tableView.sortDescriptors = modelDescs
            coordinator.isSortingFromModel = false
        }

        // Scroll-to-row (keyboard triage)
        if coordinator.lastScrollRequest != scrollRequest, let target = scrollTargetID {
            coordinator.lastScrollRequest = scrollRequest
            if let idx = coordinator.rowByID[target] {
                tableView.scrollRowToVisible(idx)
                if scrollTargetAtTop { coordinator.scrollRowToTop(idx, in: scrollView) }
            }
        }
    }

    /// Every row the table holds a view for: the visible ones and those it prepared past the visible rect.
    /// A cell that is not reloaded keeps what it last drew, and a prepared row comes on screen without
    /// being asked for again.
    @MainActor
    static func loadedRows(of tableView: NSTableView) -> IndexSet {
        var rows = IndexSet()
        tableView.enumerateAvailableRowViews { _, row in if row >= 0 { rows.insert(row) } }
        return rows
    }

    func sortDescriptorsFromModel() -> [NSSortDescriptor] {
        model.sort.map { NSSortDescriptor(key: $0.field.rawValue, ascending: $0.ascending) }
    }

}
