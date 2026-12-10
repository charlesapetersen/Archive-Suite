import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension AppKitTableView {
    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTokenFieldDelegate {
        var parent: AppKitTableView
        weak var tableView: NSTableView?
        var currentFontSize: CGFloat = 13
        var currentMarkerColours = ItemTypeColors.none
        var lastPushedSelection: Set<ArchiveFile.ID> = []
        var isUpdatingSelection = false
        var isSortingFromModel = false
        var lastScrollRequest = 0
        var lastDisplayedGeneration: Int = -1
        var lastSnippetFillGeneration: Int = 0
        /// The container catalog last drawn (W47.ct-reader-view), so a new one redraws the Container cells.
        var lastContainerGeneration = 0
        var lastItemFieldsGeneration = 0
        private(set) var currentSnapshotIDs: [ArchiveFile.ID] = []
        /// Each id's row in `currentSnapshotIDs`, rebuilt only when the snapshot changes.
        private(set) var rowByID: [ArchiveFile.ID: Int] = [:]
        /// The displayed generation the table last took. A tag edit keeps every id in place, so it only
        /// swaps this copy-on-write array and rebuilds nothing; the id→file dictionary it used to
        /// rebuild cost ~110 ms per edit at 116k rows (W40.fix-reader-list-recompute-at-size).
        private(set) var rows: [ArchiveFile] = []
        var editingItemID: ArchiveFile.ID?
        /// A new set or order of rows arrived while a tag cell was being edited, and waits for the edit to end.
        private var rowsWaitingForEdit = false
        var columnFitter: TableColumnFitter?

        var lastFocusRequest = 0

        init(_ parent: AppKitTableView) {
            self.parent = parent
            self.currentFontSize = parent.fontSize
        }

        /// Take a displayed generation; a new snapshot is applied only when its ids differ from the
        /// current one. Returns whether they did.
        // MARK: Place in the list (W40.fix-reader-restore-scroll)

        /// Report the top row after each scroll, so a relaunch can return to it, and tell the model when
        /// the user scrolls, so a place still being restored stops pulling the list back. Selector
        /// observers, which the notification center drops by itself when the coordinator goes.
        func observeScrolling(of scrollView: NSScrollView) {
            scrollView.contentView.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(clipBoundsChanged(_:)),
                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
            center.addObserver(self, selector: #selector(liveScrollStarted(_:)),
                               name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        }

        @objc private func clipBoundsChanged(_ note: Notification) {
            guard let clip = note.object as? NSClipView else { return }
            noteTopRow(in: clip)
        }

        @objc private func liveScrollStarted(_ note: Notification) { parent.model.userMovedInList() }

        /// The first row under the top edge of the visible area (below the header, if it overlaps).
        private func topRow(in clip: NSClipView) -> Int? {
            guard let tableView else { return nil }
            let row = tableView.row(at: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + clip.contentInsets.top))
            return row >= 0 && row < currentSnapshotIDs.count ? row : nil
        }

        private func noteTopRow(in clip: NSClipView) {
            guard let row = topRow(in: clip) else { return }
            parent.model.noteTopVisibleRow(currentSnapshotIDs[row])
        }

        /// Scroll so `row` is the first one shown, as far as the list's length allows.
        func scrollRowToTop(_ row: Int, in scrollView: NSScrollView) {
            guard let tableView else { return }
            let clip = scrollView.contentView
            var bounds = clip.bounds
            bounds.origin.y = tableView.rect(ofRow: row).minY - clip.contentInsets.top
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scrollView.reflectScrolledClipView(clip)
        }

        @discardableResult
        /// `orderGeneration` is the model's `displayedOrderGeneration`. While it is the one the snapshot was
        /// last checked at, the rows were only replaced in place, so comparing every id (79 ms at 116k rows,
        /// W40.reader-scale-measure) is skipped. nil always compares. `keepingPlace`: rows left or came in a list
        /// that kept its order, and the rows that stay keep their place on screen (`keepPlace`).
        /// `rowIndex` is `files`' index by id, if one was made with them (`NavigationModel.displayedRowIndex`).
        func showRows(_ files: [ArchiveFile], orderGeneration: Int? = nil, keepingPlace: Bool = false,
                      rowIndex: [ArchiveFile.ID: Int]? = nil) -> Bool {
            let sameOrder = orderGeneration != nil && orderGeneration == checkedOrderGeneration
                && files.count == currentSnapshotIDs.count
            let idsChanged = !sameOrder && ReaderStages.measure("table.showRows compare") {
                files.count != currentSnapshotIDs.count || !zip(files, currentSnapshotIDs).allSatisfy { $0.id == $1 }
            }
            // Return writes a tag cell's tags while it is still being edited (W40.fix-reader-tag-entry), and that
            // write can move or drop rows: a sort by tags, a tag filter. A new snapshot then would reload the cell
            // under its field editor, and the cell, reused for another row, would keep this file's id and tokens,
            // so the next tag typed would go to a file other than the one on screen. Rows and snapshot stay as
            // they are until the edit ends (`catchUpRows`).
            if idsChanged, editingItemID != nil {
                rowsWaitingForEdit = true
                return false
            }
            rows = files
            if idsChanged {
                let place = keepingPlace ? visiblePlace() : []
                applySnapshot(ReaderStages.measure("table.showRows ids") { files.map(\.id) }, rowIndex: rowIndex)
                keepPlace(place)
            }
            checkedOrderGeneration = orderGeneration
            return idsChanged
        }

        /// The rows on screen, top first, each with how far below the top of the visible area it starts.
        private func visiblePlace() -> [(id: ArchiveFile.ID, offset: CGFloat)] {
            guard let tableView, let clip = tableView.enclosingScrollView?.contentView else { return [] }
            let visible = tableView.rows(in: clip.bounds)
            guard visible.location != NSNotFound else { return [] }
            return (visible.location..<min(NSMaxRange(visible), currentSnapshotIDs.count)).map {
                (currentSnapshotIDs[$0], tableView.rect(ofRow: $0).minY - clip.bounds.minY)
            }
        }

        /// Point 12 of the owner's notes of 2026-11-10 (W40.reader-selection-current): when rows leave, the first row
        /// that was on screen and is still listed holds the list in place, so the rows around the ones that left do
        /// not jump: it stays where it was, or, when the rows above it on screen left, it moves up to where the first
        /// of them was, as the rows below a row that left close up. Nothing stays: the scroll is left as it is.
        private func keepPlace(_ place: [(id: ArchiveFile.ID, offset: CGFloat)]) {
            guard let tableView, let scrollView = tableView.enclosingScrollView, let offset = place.first?.offset,
                  let row = place.lazy.compactMap({ self.rowByID[$0.id] }).first
            else { return }
            let clip = scrollView.contentView
            var bounds = clip.bounds
            bounds.origin.y = tableView.rect(ofRow: row).minY - offset
            let origin = clip.constrainBoundsRect(bounds).origin
            guard origin != clip.bounds.origin else { return }
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
        }

        /// The `displayedOrderGeneration` at which the snapshot last matched the model's rows.
        private var checkedOrderGeneration: Int?

        /// The hidden columns the table last took.
        private var appliedHiddenColumns: Set<String>?

        /// Hide exactly `hidden`'s columns; returns whether any column changed.
        @discardableResult
        func applyHiddenColumns(_ hidden: Set<String>, to tableView: NSTableView) -> Bool {
            guard hidden != appliedHiddenColumns else { return false }
            appliedHiddenColumns = hidden
            var changed = false
            for col in tableView.tableColumns {
                let hide = hidden.contains(col.identifier.rawValue) && col.identifier.rawValue != "name"
                if col.isHidden != hide { col.isHidden = hide; changed = true }
            }
            return changed
        }

        /// The flagged set the table last drew.
        private var lastFlagged: Set<UTF8Key>?

        /// Redraw the ⚑ cell of every row whose flag changed since the last call, and return those rows. Only
        /// the flag column is reloaded, so a tag cell being edited keeps its field editor.
        @discardableResult
        func reloadFlagChanges(_ flagged: Set<UTF8Key>) -> IndexSet {
            defer { lastFlagged = flagged }
            guard let last = lastFlagged, last != flagged, let tableView else { return [] }
            let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("flag"))
            guard column >= 0 else { return [] }
            let changed = last.symmetricDifference(flagged)
            let rowSet = IndexSet(currentSnapshotIDs.indices.filter { changed.contains(UTF8Key(currentSnapshotIDs[$0].path)) })
            if !rowSet.isEmpty {
                tableView.reloadData(forRowIndexes: rowSet, columnIndexes: IndexSet(integer: column))
            }
            return rowSet
        }

        /// The file shown under `id`, or nil when `rows` and the snapshot disagree about it.
        func file(for id: ArchiveFile.ID) -> ArchiveFile? {
            guard let i = rowByID[id], i < rows.count, rows[i].id == id else { return nil }
            return rows[i]
        }

        /// Each step is its own stage, so the at-size lanes show which one grows with the row count
        /// (W40.fix-reader-scope-exit-main).
        ///
        /// The table reloads: it asks only for the rows it shows. A diffable data source, which this replaced
        /// (W40.fix-reader-table-apply-at-size), copied and hashed every id into its snapshot and diffed it
        /// against the last one, ~350 ms at 116k rows on top of the reload, for an apply that was never
        /// animated: the rows that stay are found again by id (`rowByID`, `keepPlace`, `syncSelection`).
        /// `rowIndex`: `ids`' index, when the model's background build made it (`displayedRowIndex`).
        func applySnapshot(_ ids: [ArchiveFile.ID], rowIndex: [ArchiveFile.ID: Int]? = nil) {
            guard ReaderStages.measure("table.apply compare", { ids != currentSnapshotIDs }) else { return }
            currentSnapshotIDs = ids
            rowByID = rowIndex ?? ReaderStages.measure("table.apply rowByID") { ArchiveFile.rowIndex(ids) }
            // A selection change the reload itself reports is the table trimming row indices past the new
            // end, not the user choosing rows; written back it would retarget the model's selection to
            // whatever rows now sit under the old indices. The caller re-pushes the model's selection
            // afterwards (`W40.fix-reader-phantom-selection`).
            isUpdatingSelection = true
            defer { isUpdatingSelection = false }
            ReaderStages.measure("table.apply reload") { tableView?.reloadData() }
        }

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int { currentSnapshotIDs.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            applyHeaderSort(tableView.sortDescriptors)
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, row < currentSnapshotIDs.count else { return nil }
            return ReaderStages.measure("table.makeCell") {
                makeCell(tableView: tableView, column: tableColumn, itemID: currentSnapshotIDs[row])
            }
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            makeRowView(tableView: tableView, itemID: row < currentSnapshotIDs.count ? currentSnapshotIDs[row] : nil)
        }

        func syncSelection(_ sel: Set<ArchiveFile.ID>) {
            guard let tableView else { return }
            isUpdatingSelection = true
            defer { isUpdatingSelection = false; lastPushedSelection = sel }
            var indexSet = IndexSet()
            for id in sel { if let i = rowByID[id] { indexSet.insert(i) } }
            // The cursor goes in last, so the table's last selected row is the model's cursor and a plain arrow
            // moves on from it (W40.reader-selection-current).
            if indexSet.count > 1, let cursor = parent.model.selectionCursor.flatMap({ rowByID[$0] }), indexSet.contains(cursor) {
                tableView.selectRowIndexes(indexSet.subtracting(IndexSet(integer: cursor)), byExtendingSelection: false)
                tableView.selectRowIndexes(IndexSet(integer: cursor), byExtendingSelection: true)
            } else {
                tableView.selectRowIndexes(indexSet, byExtendingSelection: false)
            }
        }

        // MARK: The file on view (W40.reader-selection-current)

        /// The path the rows were last marked for.
        private var markedOnView: String?

        /// The rows moved under the row views: mark them again.
        func remarkFileOnView() {
            let path = markedOnView
            markedOnView = nil
            markFileOnView(path)
        }

        /// Mark the row showing `path` "on view", and unmark the rest, on the row views the table holds now; a row
        /// view made later is marked as it is made (`makeRowView`).
        func markFileOnView(_ path: String?) {
            guard path != markedOnView, let tableView else { return }
            let previous = markedOnView
            markedOnView = path
            let ids = currentSnapshotIDs
            var changed = IndexSet()
            tableView.enumerateAvailableRowViews { rowView, row in
                guard let rowView = rowView as? ListRowView, row < ids.count else { return }
                let onView = self.isOnView(ids[row], path)
                if onView || self.isOnView(ids[row], previous) { changed.insert(row) }
                rowView.isOnView = onView
            }
            // The name cells of the rows that changed say "on view" again (`makeCell`). Only that column is
            // reloaded, so a tag cell being edited keeps its field editor.
            let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            if column >= 0, !changed.isEmpty {
                tableView.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: column))
            }
        }

        private func isOnView(_ id: ArchiveFile.ID, _ path: String?) -> Bool {
            guard let path else { return false }
            return file(for: id)?.path == path
        }

        /// The row view for `itemID`'s row (`tableView(_:rowViewForRow:)`).
        func makeRowView(tableView: NSTableView, itemID: ArchiveFile.ID?) -> NSTableRowView {
            let rowView = tableView.makeView(withIdentifier: ListRowView.reuseID, owner: nil) as? ListRowView ?? ListRowView()
            rowView.identifier = ListRowView.reuseID
            rowView.isOnView = itemID.map { isOnView($0, markedOnView) } ?? false
            return rowView
        }

        // MARK: Cell factory

        func makeCell(tableView: NSTableView, column: NSTableColumn, itemID: ArchiveFile.ID) -> NSView {
            let colID = column.identifier.rawValue
            let file = self.file(for: itemID)

            // Tags column: inline-editable NSTokenField cell
            if colID == "tags" {
                return makeTagTokenCell(tableView: tableView, itemID: itemID, file: file)
            }
            if colID == "quality" {
                return makeQualityMenuCell(tableView: tableView, file: file)
            }

            let cellID = NSUserInterfaceItemIdentifier("cell.\(colID)")
            let cell: TintedTextCellView
            if let reused = tableView.makeView(withIdentifier: cellID, owner: nil) as? TintedTextCellView {
                cell = reused
            } else {
                if colID == "warning" || colID == "date" {
                    cell = Self.installLabel(in: FileHealthCellView(), identifier: cellID)
                } else {
                    cell = colID == "read" ? Self.makeReadStateCell(identifier: cellID) : Self.makeTextCell(identifier: cellID)
                }
            }

            guard let file else {
                (cell as? FileHealthCellView)?.configure(detail: nil, onAction: { _ in })
                cell.textField?.stringValue = ""
                (cell as? ReadStateCellView)?.file = nil
                return cell
            }

            let tf = cell.textField!
            let regularFont = NSFont.systemFont(ofSize: currentFontSize)
            tf.font = regularFont
            cell.tint = nil
            tf.textColor = .labelColor
            tf.toolTip = nil
            tf.setAccessibilityLabel(nil)
            tf.setAccessibilityIdentifier("ar.cell.\(colID).\(itemID.path)")

            switch colID {
            case "flag":
                let flagged = file.isCatalogue ? file.catalogueFlag == true : parent.model.flags.isFlagged(file.path)
                tf.stringValue = flagged ? "⚑" : ""
                if file.isCatalogue, file.catalogueFlag == nil {
                    tf.setAccessibilityLabel(file.canEditFileFacets ? "Flag unassessed" : "Flag unavailable")
                } else {
                    tf.setAccessibilityLabel(flagged ? "Flagged" : "Not flagged")
                }
                cell.tint = flagged ? ReaderColors.warningCellTint : nil

            case "warning":
                if let status = parent.model.formatStatus(for: file.path), status.needsAttention {
                    tf.stringValue = "⚠"
                    cell.tint = ReaderColors.warningCellTint
                    tf.toolTip = status.label
                    tf.setAccessibilityLabel("OCR warning")
                } else {
                    tf.stringValue = ""
                    tf.setAccessibilityLabel("No OCR warning")
                }

            case "date":
                tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                tf.lineBreakMode = .byTruncatingTail
                let calendar = parent.model.displayCalendar(for: file)   // W24.cal1-reader; nil = as tagged
                let showsRepresentativeDate = !file.isCatalogue || file.canEditDocumentFacets
                let documentDate = if !showsRepresentativeDate {
                    file.catalogueDocuments.count > 1 ? "Multiple documents" : "Unavailable"
                } else {
                    file.dateCellText(in: calendar)
                }
                let roles = parent.model.filter.matchingDateRoles(file)
                let match: (label: String, shown: String, explanation: String)? = switch (roles.contains(.own), roles.contains(.sentWith)) {
                case (true, false):
                    ("Own date", (showsRepresentativeDate ? file.dateText(in: calendar, role: .own) : nil) ?? documentDate,
                     "The document’s own date matched the year range.")
                case (false, true):
                    ("Sent With", (showsRepresentativeDate ? file.dateText(in: calendar, role: .sentWith) : nil) ?? documentDate,
                     "The Sent With date matched the year range.")
                case (true, true):
                    ("Both dates", documentDate, "The document date and Sent With date matched the year range.")
                case (false, false): nil
                }
                let dateText = match.map {
                    parent.model.filter.dateRangeRoles == .own ? $0.shown : "\($0.label) · \($0.shown)"
                } ?? documentDate
                let showsInterval = file.tags.historicalDate?.precision == .interval || file.tags.sentWith?.precision == .interval
                let fullDate = match?.shown ?? (showsRepresentativeDate && showsInterval ? documentDate : nil)
                tf.toolTip = [match?.explanation, fullDate, file.storedDateTooltip(in: calendar)]
                    .compactMap { $0 }.joined(separator: "\n")
                if let match {
                    cell.tint = ReaderColors.informationalCellTint
                    tf.setAccessibilityLabel("\(dateText). \(match.explanation)")
                }
                // W40.fix-reader-date-ambiguity: two tags for one date facet are flagged on the row, and the
                // tooltip names the one the last-wins rule set aside.
                if let ambiguity = file.dateAmbiguityText {
                    tf.stringValue = dateText + " \u{26A0}\u{FE0E}"
                    tf.toolTip = [ambiguity, tf.toolTip].compactMap { $0 }.joined(separator: "\n")
                    tf.setAccessibilityLabel("\(dateText), ambiguous date. \(ambiguity) \(match?.explanation ?? "")")
                    cell.tint = ReaderColors.warningCellTint
                } else {
                    tf.stringValue = dateText
                }
                tf.textColor = file.sortDate == nil ? .secondaryLabelColor : .labelColor
                if file.dateCellIsSpeculative {
                    tf.font = NSFontManager.shared.convert(regularFont, toHaveTrait: .italicFontMask)
                }

            case "name":
                // W40.suite-item-types: the type's marker is the user's colour for it, or the type's name.
                let type = file.itemType
                let dotColor = type.flatMap { parent.model.itemTypeMarkerColours.colour(for: $0) }
                    .map(ItemTypePreferences.nsColor)
                let disambiguator = parent.model.workspaceDisambiguator(for: file)
                Self.configureNameTextField(tf, name: file.name, dotColor: dotColor,
                                            typeLabel: dotColor == nil ? type?.displayName : nil,
                                            disambiguator: disambiguator,
                                            snippet: parent.model.searchSnippet(for: file.path),
                                            fontSize: currentFontSize)
                // VoiceOver reads a row by its cells, so the name says it too (W40.reader-selection-current).
                if file.path == markedOnView { tf.setAccessibilityLabel("\(file.name), on view") }

            case "type":
                tf.stringValue = file.fileType
                cell.tint = ReaderColors.informationalCellTint

            case "classification":
                Self.configureProvenanceTextField(
                    tf, classification: parent.model.classification(for: file.path),
                    fontSize: currentFontSize
                )

            case AppKitTableView.itemFieldsColumnID:
                if file.isCatalogue {
                    tf.stringValue = file.catalogueItemFieldsText ?? (file.catalogueDocuments.isEmpty ? "Unavailable" : "")
                    tf.lineBreakMode = .byTruncatingTail
                    tf.toolTip = file.catalogueFieldLabels.map { "\($0.field.label): \($0.value)" }.joined(separator: "\n")
                } else {
                    Self.configureItemFieldsTextField(tf, fields: parent.model.itemFields(for: file.path))
                }

            case AppKitTableView.containerColumnID:
                let row = parent.model.containerRow(for: file.path)
                if let row, !row.disagreements.isEmpty {
                    tf.stringValue = row.cell + " \u{26A0}\u{FE0E}"
                    cell.tint = ReaderColors.warningCellTint
                    tf.setAccessibilityLabel("\(row.cell), sources disagree")
                } else {
                    tf.stringValue = row?.cell ?? ""
                }
                tf.toolTip = row?.toolTip

            case "read":
                Self.configureReadStateCell(cell, state: file.readState)
                if let readCell = cell as? ReadStateCellView {
                    readCell.file = file.canEditFileFacets ? file : nil
                    readCell.onAction = { [weak self] action, file in self?.performReadAction(action, on: file) }
                }
                if file.canEditFileFacets {
                    tf.toolTip = "Click to switch Read and Unread · right-click for more"
                } else {
                    tf.toolTip = "Catalogue read state is unavailable"
                    tf.setAccessibilityLabel("Read state unavailable")
                }

            default:
                tf.stringValue = ""
            }

            if let healthCell = cell as? FileHealthCellView {
                let detail = FileHealthDetail(file: file, status: parent.model.formatStatus(for: file.path))
                let hasWarning = colID == "warning" ? detail.pdfIssue != nil : file.dateIsAmbiguous
                if hasWarning {
                    healthCell.configure(detail: detail) { [weak self] action in
                        guard let self else { return }
                        // The popover acts on the file it names, even after cell reuse or a selection change.
                        switch action {
                        case .openDocument: self.parent.onOpenFile(file)
                        case .revealInFinder: NSWorkspace.shared.activateFileViewerSelecting([file.url])
                        case .editInfo:
                            guard self.parent.model.displayed.contains(where: { $0.id == file.id }) else { return }
                            self.parent.model.selection = [file.id]
                            self.parent.model.showingEditor = true
                        }
                    }
                } else {
                    healthCell.configure(detail: nil, onAction: { _ in })
                }
            }
            return cell
        }

        /// The actual in-table Quality editor. The former SwiftUI `QualityCell` stopped being part of
        /// the rendered hierarchy when this list moved to AppKit, so keeping its menu alone would leave
        /// the visible Quality column read-only. This popup keeps the one-file edit path beside the
        /// value it changes and still routes every selection through `NavigationModel.applyEdit` →
        /// `TagWriter`.
        private func makeQualityMenuCell(tableView: NSTableView, file: ArchiveFile?) -> NSView {
            let cellID = NSUserInterfaceItemIdentifier("cell.quality")
            let cell = tableView.makeView(withIdentifier: cellID, owner: nil) as? QualityCellView
                ?? QualityCellView.make(identifier: cellID)
            cell.onChoose = { [weak self] quality, file in
                self?.parent.model.applyEdit(.setQuality(quality), to: file)
            }
            cell.textField?.font = NSFont.systemFont(ofSize: currentFontSize)
            cell.file = file
            return cell
        }

        /// The Read cell's gestures write through the same `TagWriter` read-state path as ⌘R and ⌘U, for
        /// the one file the cell shows (W40.fix-reader-read-toggle).
        private func performReadAction(_ action: ReadStateCellView.Action, on file: ArchiveFile) {
            switch action {
            case .toggle: parent.model.toggleReadState(for: file)
            case .set(let state): parent.model.setReadStateInline(state, for: file)
            case .clear: parent.model.clearReadState(for: file)
            }
        }

        /// A plain text cell (every column but tags and quality), exposed internally so the headless
        /// pixel guard lays out the same view the table does.
        static func makeTextCell(identifier: NSUserInterfaceItemIdentifier) -> TintedTextCellView {
            installLabel(in: TintedTextCellView(), identifier: identifier)
        }

        /// The Read column's text cell, which also takes the column's click and right-click.
        static func makeReadStateCell(identifier: NSUserInterfaceItemIdentifier) -> ReadStateCellView {
            installLabel(in: ReadStateCellView(), identifier: identifier)
        }

        private static func installLabel<Cell: TintedTextCellView>(in cell: Cell,
                                                                   identifier: NSUserInterfaceItemIdentifier) -> Cell {
            cell.identifier = identifier
            let tf = NSTextField(labelWithString: "")
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.lineBreakMode = .byTruncatingMiddle
            tf.cell?.truncatesLastVisibleLine = true
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                tf.topAnchor.constraint(greaterThanOrEqualTo: cell.topAnchor, constant: 2),
                tf.bottomAnchor.constraint(lessThanOrEqualTo: cell.bottomAnchor, constant: -2),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        /// Small labels need AA text contrast even on the selected row. Weight distinguishes Unread without
        /// relying on the system accent, whose contrast against an ordinary row can be below 4.5:1.
        static func configureReadStateCell(_ cell: TintedTextCellView, state: ReadState?) {
            cell.textField?.stringValue = state?.rawValue ?? "—"
            let size = cell.textField?.font?.pointSize ?? NSFont.systemFontSize
            cell.textField?.font = .systemFont(ofSize: size, weight: state == .unread ? .semibold : .regular)
            cell.tint = ReaderColors.informationalCellTint
        }

        /// The Name cell's formatter, exposed internally so the headless pixel guard renders the same
        /// field the table draws. W40.fix-reader-long-name-overrun: under `usesAutomaticRowHeights` the
        /// field's default horizontal compression resistance beat the column's width, so a long name's
        /// field grew to the whole name (934 pt in a 320-pt column) and drew across Type and File tags.
        /// The field now yields horizontally, and every line carries its own truncating paragraph style
        /// (an `attributedStringValue` without one ignores the field's `lineBreakMode`: no ellipsis).
        static func configureNameTextField(_ tf: NSTextField, name: String, dotColor: NSColor?,
                                           typeLabel: String? = nil,
                                           disambiguator: String?, snippet: [SearchSnippet.Segment]?,
                                           fontSize: CGFloat) {
            let nameLine = NSMutableAttributedString()
            if let dotColor {
                nameLine.append(NSAttributedString(string: "● ", attributes: [
                    .foregroundColor: dotColor,
                    .font: NSFont.systemFont(ofSize: fontSize * 0.7),
                ]))
            } else if let typeLabel {
                nameLine.append(NSAttributedString(string: "\(typeLabel) · ", attributes: [
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .font: NSFont.systemFont(ofSize: fontSize * 0.85, weight: .medium),
                ]))
            }
            nameLine.append(NSAttributedString(string: name, attributes: [
                .foregroundColor: NSColor.labelColor,
                .font: NSFont.systemFont(ofSize: fontSize),
            ]))
            if let disambiguator {
                nameLine.append(NSAttributedString(string: "  ⌕ \(disambiguator)", attributes: [
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .font: NSFont.systemFont(ofSize: fontSize * 0.85),
                ]))
            }
            // The name middle-truncates (extension visible); a snippet line below it tail-truncates.
            let nameStyle = NSMutableParagraphStyle()
            nameStyle.lineBreakMode = .byTruncatingMiddle
            nameLine.addAttribute(.paragraphStyle, value: nameStyle,
                                  range: NSRange(location: 0, length: nameLine.length))
            // The field must never ask for more width than its column gives it.
            tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            if let snippet {
                // Full-text search hit: add a dimmed keyword-in-context OCR excerpt beneath the name
                // (usesAutomaticRowHeights grows the row).
                nameLine.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: nameStyle]))
                nameLine.append(snippetLine(snippet, baseSize: fontSize))
                // Put the field into the same multi-line-capable state the tags cell (TagTokenCellView)
                // needs, so `usesAutomaticRowHeights` actually grows the row. A `labelWithString:` field
                // is single-line by default (`usesSingleLineMode`/`wraps=false`), so the appended second
                // line + "\n" was being clipped and the row never grew — the snippet was invisible.
                tf.usesSingleLineMode = false
                (tf.cell as? NSTextFieldCell)?.wraps = true
                (tf.cell as? NSTextFieldCell)?.isScrollable = false
                tf.setContentCompressionResistancePriority(.required, for: .vertical)
                tf.maximumNumberOfLines = 2
                tf.lineBreakMode = .byTruncatingTail
            } else {
                // Reset to single-line: cells are reused, so a row that was a 2-line hit may now
                // render a non-hit row.
                tf.usesSingleLineMode = true
                (tf.cell as? NSTextFieldCell)?.wraps = false
                tf.maximumNumberOfLines = 1
                tf.lineBreakMode = .byTruncatingMiddle
            }
            tf.attributedStringValue = nameLine
        }

        /// The dimmed keyword-in-context second line for a full-text hit: matched OCR terms emphasised
        /// (bold + a faint yellow wash) against secondary-color context. All-adaptive colors so it reads
        /// in light and dark mode; the whole line tail-truncates.
        static func snippetLine(_ segments: [SearchSnippet.Segment], baseSize: CGFloat) -> NSAttributedString {
            let size = max(9, baseSize * 0.85)
            let base = NSFont.systemFont(ofSize: size)
            let bold = NSFont.boldSystemFont(ofSize: size)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let out = NSMutableAttributedString()
            for seg in segments {
                var attrs: [NSAttributedString.Key: Any] = [.paragraphStyle: style]
                if seg.isMatch {
                    attrs[.font] = bold
                    attrs[.foregroundColor] = NSColor.labelColor
                    attrs[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.30)
                } else {
                    attrs[.font] = base
                    attrs[.foregroundColor] = NSColor.secondaryLabelColor
                }
                out.append(NSAttributedString(string: seg.text, attributes: attrs))
            }
            return out
        }

        /// The actual provenance-cell formatter, exposed internally so the headless pixel guard renders
        /// the same AppKit control and styling the table uses rather than a look-alike test view.
        static func configureProvenanceTextField(_ textField: NSTextField,
                                                 classification: String?, fontSize: CGFloat) {
            textField.stringValue = classification ?? "—"
            textField.font = NSFont.systemFont(ofSize: fontSize)
            textField.textColor = .secondaryLabelColor
            textField.lineBreakMode = .byTruncatingTail
            textField.toolTip = classification
        }

        /// The Item fields cell's formatter, for the table and its headless pixel guard (W49.reader-item-fields-search).
        static func configureItemFieldsTextField(_ textField: NSTextField, fields: IndexedItemFields?) {
            textField.stringValue = fields?.columnText ?? ""
            textField.lineBreakMode = .byTruncatingTail
            textField.toolTip = fields?.columnToolTip
        }

        // MARK: NSTableViewDelegate

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdatingSelection, let tableView else { return }
            parent.model.userMovedInList()
            let indices = tableView.selectedRowIndexes
            var newSel = Set<ArchiveFile.ID>()
            for i in indices {
                if i < currentSnapshotIDs.count {
                    newSel.insert(currentSnapshotIDs[i])
                }
            }
            lastPushedSelection = newSel
            parent.selection = newSel
            // The cursor is the row the table last selected; the other end, the selected row farthest from it.
            let last = tableView.selectedRow
            let cursor = last >= 0 && last < currentSnapshotIDs.count && indices.contains(last) ? last : nil
            let otherEnd = cursor.flatMap { c in [indices.first, indices.last].compactMap { $0 }.max { abs($0 - c) < abs($1 - c) } }
            parent.model.noteSelectionEnds(cursor: cursor.map { currentSnapshotIDs[$0] },
                                           otherEnd: otherEnd.map { currentSnapshotIDs[$0] })
        }

        /// Applies a header-click sort to the model. Invoked from the coordinator's data-source
        /// `sortDescriptorsDidChange` (that callback is the data source's, not the delegate's). The
        /// `isSortingFromModel` guard stops the model→table push (updateNSView) from feeding back.
        func applyHeaderSort(_ descriptors: [NSSortDescriptor]) {
            guard !isSortingFromModel else { return }
            let descs = descriptors.compactMap { sd -> ARSortDescriptor? in
                guard let key = sd.key, let field = SortField(rawValue: key) else { return nil }
                return ARSortDescriptor(field: field, ascending: sd.ascending)
            }
            if !descs.isEmpty {
                parent.model.sort = descs
            }
        }

        @objc func tableViewDoubleClicked(_ sender: Any?) {
            guard let tableView, tableView.clickedRow >= 0 else { return }
            parent.onDoubleClick()
        }

        // MARK: Inline tag editing (NSTokenFieldDelegate)

        private func makeTagTokenCell(tableView: NSTableView, itemID: ArchiveFile.ID, file: ArchiveFile?) -> NSView {
            let cellID = NSUserInterfaceItemIdentifier("cell.tags.token")
            let tagCell: TagTokenCellView
            if let reused = tableView.makeView(withIdentifier: cellID, owner: nil) as? TagTokenCellView {
                tagCell = reused
            } else {
                tagCell = TagTokenCellView()
                tagCell.identifier = cellID
                tagCell.tokenField.delegate = self
            }
            // Freeze during edit: don't clobber the in-progress token field or its target file.
            if tagCell.tokenField.currentEditor() == nil {
                tagCell.tokenField.objectValue = file?.subjects ?? []
                tagCell.tokenField.isEditable = file?.canEditDocumentFacets == true
                tagCell.tokenField.placeholderString = file?.canEditDocumentFacets == false ? nil : "Add tags…"
                tagCell.itemID = itemID
                tagCell.shownIdentity = file?.contentIdentity
                tagCell.editBase = nil
                tagCell.editIdentity = nil
                tagCell.editTargetReplaced = false
                tagCell.subjectSave = nil
            }
            tagCell.tokenField.font = .systemFont(ofSize: currentFontSize)
            // Per-row accessibility id so XCUITest can target a specific row's tag cell
            tagCell.tokenField.setAccessibilityIdentifier("ar.cell.tags.\(file?.name ?? "")")
            // Named, so a row with no subjects (a Box or Folder item, whose type is its own field since
            // W40.suite-item-types) still describes its empty field.
            tagCell.tokenField.setAccessibilityLabel("File tags")
            return tagCell
        }

        func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String,
                        indexOfToken tokenIndex: Int,
                        indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
            let found = TagEntry.completions(for: substring, in: parent.model.allSubjects)
            selectedIndex?.pointee = TagEntry.filledInIndex(for: substring, in: found)
            return found
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            guard let tf = obj.object as? NSTokenField,
                  let tagCell = tf.superview as? TagTokenCellView else { return }
            tagCell.editBase = (tf.objectValue as? [String]) ?? []
            // The field shows the tags of the file recorded with them, which may have been replaced since.
            let row = tagCell.itemID.flatMap { file(for: $0) }
            tagCell.editTargetReplaced = row?.stillHolds(tagCell.shownIdentity) == false
            tagCell.editIdentity = row?.liveIdentity()
            tagCell.subjectSave = nil
            editingItemID = tagCell.itemID
        }

        /// Return commits the inline edit (R-23). The token field handles the key first, so pending text becomes a
        /// token and an open completion is taken. With text typed, the tags are written on the next turn and the
        /// field keeps the keyboard, so the next tag can be typed at once (W40.fix-reader-tag-entry).
        /// Return also retries a tokenized draft if its save was refused. With no pending change,
        /// Return gives focus back to the list.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let tagCell = control.superview as? TagTokenCellView,
                  commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let typed = !TagEntry.pendingText(in: textView).isEmpty
            let retry = !typed && (tagCell.subjectSave != nil || tagCell.editBase.map {
                !TagEditing.subjectDelta(from: $0, to: tagCell.tokenField.chipTitles).isEmpty
            } == true)
            DispatchQueue.main.async { [weak self, weak control, weak tagCell] in
                guard let self, let control, let tagCell, control.currentEditor() != nil else { return }
                if typed || retry {
                    self.commitInProgress(tagCell, edited: tagCell.tokenField.chipTitles)
                } else if let tableView = self.tableView {
                    tableView.window?.makeFirstResponder(tableView)
                }
            }
            // On a bare Return, AppKit would end editing before a retry could update the base.
            return retry
        }

        /// Only the submitted tokens become the new base after verification. The editor may already
        /// contain newer input by then.
        private func commitInProgress(_ tagCell: TagTokenCellView, edited: [String]) {
            if let save = tagCell.subjectSave {
                save.nextTokens = edited
                return
            }
            guard let base = tagCell.editBase,
                  let fileID = tagCell.itemID, let file = self.file(for: fileID) else { return }
            if tagCell.editTargetReplaced { parent.model.refuseReplacedSubjectEdit(file); return }
            let save = TagTokenCellView.SubjectSave(tokens: edited)
            tagCell.subjectSave = save
            let model = parent.model
            let rootID = model.catalogueReader?.rootInstanceID
            let pinned = tagCell.editIdentity
            let identity = pinned ?? (rootID == nil ? nil : file.liveIdentity())
            model.commitSubjectEdit(from: base, to: edited, for: file,
                                    expecting: pinned) { [weak self, weak tagCell, weak model] verified in
                let activeCell = tagCell.flatMap { $0.subjectSave === save ? $0 : nil }
                activeCell?.subjectSave = nil
                if verified { activeCell?.editBase = edited }
                guard let next = save.nextTokens,
                      !TagEditing.subjectDelta(from: save.tokens, to: next).isEmpty,
                      let model, let rootID, model.catalogueReader?.rootInstanceID == rootID,
                      model.library.usesCatalogue,
                      let identity, let current = file.liveIdentity(), identity.matches(current)
                else { return }
                if let activeCell {
                    self?.commitInProgress(activeCell, edited: next)
                } else if save.editingEnded {
                    model.commitSubjectEdit(from: verified ? edited : base, to: next, for: file, expecting: pinned)
                }
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let tf = obj.object as? NSTokenField,
                  let tagCell = tf.superview as? TagTokenCellView,
                  let base = tagCell.editBase,
                  let fileID = tagCell.itemID,
                  let file = self.file(for: fileID) else {
                editingItemID = nil
                catchUpRows()
                return
            }
            let save = tagCell.subjectSave
            let pinned = tagCell.editIdentity
            let replaced = tagCell.editTargetReplaced
            tagCell.subjectSave = nil
            tagCell.editBase = nil
            tagCell.editIdentity = nil
            tagCell.editTargetReplaced = false
            editingItemID = nil
            let edited = tagCell.tokenField.chipTitles
            if let save {
                // Apply any additional edits from the verified base once the first save settles.
                save.editingEnded = true
                save.nextTokens = edited
            } else if !TagEditing.subjectDelta(from: base, to: edited).isEmpty {
                if replaced {
                    parent.model.refuseReplacedSubjectEdit(file)
                } else {
                    parent.model.commitSubjectEdit(from: base, to: edited, for: file, expecting: pinned)
                }
            }
            catchUpRows()
        }

        /// Takes the rows that arrived during an edit, on the next turn, once the field editor has gone.
        private func catchUpRows() {
            guard rowsWaitingForEdit else { return }
            rowsWaitingForEdit = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.editingItemID == nil, let tableView = self.tableView else { return }
                if self.showRows(self.parent.model.displayed, rowIndex: self.parent.model.displayedRowIndex) {
                    self.syncSelection(self.parent.selection)
                } else {
                    tableView.reloadData()
                }
            }
        }
    }
}
