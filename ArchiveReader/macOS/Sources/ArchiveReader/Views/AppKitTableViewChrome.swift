import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

// MARK: - Compact sortable icon headers

/// AppKit suppresses the sort indicator in these narrow columns. Draw the icon and the primary-sort
/// caret together, without the native text header's padding, so the minimum-width window still fits.
@MainActor
final class IconSortHeaderCell: NSTableHeaderCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let header = controlView as? NSTableHeaderView, let table = header.tableView,
              let column = table.tableColumns.first(where: { $0.headerCell === self }) else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        // Use the whole header even if AppKit reserves its usual sort-indicator inset.
        let cellFrame = header.headerRect(ofColumn: table.column(withIdentifier: column.identifier))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        cellFrame.clip()
        let primary = table.sortDescriptors.first
        let active = primary?.key == column.sortDescriptorPrototype?.key
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.headerTextColor
        ]
        let size = (stringValue as NSString).size(withAttributes: attributes)
        let title = NSRect(x: cellFrame.minX + 4, y: cellFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        (stringValue as NSString).draw(in: title, withAttributes: attributes)
        guard active, let primary else { return }
        let caret = NSBezierPath()
        let x = cellFrame.maxX - 8, y = cellFrame.midY
        let tip: CGFloat = primary.ascending == controlView.isFlipped ? -2 : 2
        caret.move(to: NSPoint(x: x - 3, y: y - tip))
        caret.line(to: NSPoint(x: x, y: y + tip))
        caret.line(to: NSPoint(x: x + 3, y: y - tip))
        caret.lineWidth = 1.25
        caret.lineCapStyle = .round
        caret.lineJoinStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        caret.stroke()
    }

    // The compact drawing above owns the indicator, including when a user widens the column.
    override func drawSortIndicator(withFrame cellFrame: NSRect, in controlView: NSView,
                                    ascending: Bool, priority: Int) {}
}

// MARK: - Column-picker header view

/// Right-click the table header → a menu with checkmark toggles for each column plus sort options.
/// "File name" is always visible (disabled toggle); the other available columns can be hidden.
/// Choices write `NavigationModel.hiddenColumns`. If the clicked column is sortable, a
/// secondary-sort section lets the user set it without Option-clicking.
@MainActor
final class ColumnPickerHeaderView: NSTableHeaderView {
    /// Callback to set a secondary sort field. Parameters: (field, ascending).
    var onSetSecondarySort: ((SortField, Bool) -> Void)?
    /// Callback to remove the secondary sort (collapse to primary only).
    var onRemoveSecondarySort: (() -> Void)?
    /// Callback to reset sort to the default (date, then name).
    var onResetSort: (() -> Void)?
    /// Show or hide a column: (id, visible).
    var onSetColumnVisible: ((String, Bool) -> Void)?
    /// Whether a column can be shown now (Capture marker waits for a file that has one).
    var isColumnAvailable: ((String) -> Bool)?
    /// Returns the current sort descriptors so the menu can reflect active state.
    var currentSort: (() -> [ARSortDescriptor])?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let tv = tableView else { return nil }
        let menu = NSMenu(title: "Columns")
        // Availability is explicit: AppKit must not re-enable the fixed name or absent Capture marker.
        menu.autoenablesItems = false

        // Column visibility toggles
        for col in tv.tableColumns {
            let id = col.identifier.rawValue
            let available = isColumnAvailable?(id) ?? true
            let title = Self.chooserTitle(id: id, fallback: col.title)
            let item = NSMenuItem(title: available ? title : "\(title) (no file has one yet)",
                                  action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = col.isHidden ? .off : .on
            item.toolTip = col.headerToolTip
            if id == "name" || !available { item.isEnabled = false }
            menu.addItem(item)
        }

        // Detect which column was right-clicked and offer secondary-sort options
        let point = convert(event.locationInWindow, from: nil)
        let colIndex = column(at: point)
        if colIndex >= 0 {
            let col = tv.tableColumns[colIndex]
            if let sd = col.sortDescriptorPrototype, let key = sd.key, let field = SortField(rawValue: key) {
                let sort = currentSort?() ?? []
                let isPrimary = sort.first?.field == field
                let isSecondary = sort.count > 1 && sort[1].field == field

                menu.addItem(.separator())
                let header = NSMenuItem(title: "Sort — \(Self.chooserTitle(id: col.identifier.rawValue, fallback: col.title))",
                                        action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)

                if !isPrimary {
                    let ascItem = NSMenuItem(title: "Set as Secondary Sort (A→Z)", action: #selector(setSecondaryAsc(_:)), keyEquivalent: "")
                    ascItem.target = self
                    ascItem.representedObject = field.rawValue
                    if isSecondary && sort[1].ascending { ascItem.state = .on }
                    menu.addItem(ascItem)

                    let descItem = NSMenuItem(title: "Set as Secondary Sort (Z→A)", action: #selector(setSecondaryDesc(_:)), keyEquivalent: "")
                    descItem.target = self
                    descItem.representedObject = field.rawValue
                    if isSecondary && !sort[1].ascending { descItem.state = .on }
                    menu.addItem(descItem)
                }

                if sort.count > 1 {
                    let removeItem = NSMenuItem(title: "Remove Secondary Sort", action: #selector(removeSecondary(_:)), keyEquivalent: "")
                    removeItem.target = self
                    menu.addItem(removeItem)
                }

                let resetItem = NSMenuItem(title: "Default Sort (date, then name)", action: #selector(resetSort(_:)), keyEquivalent: "")
                resetItem.target = self
                menu.addItem(resetItem)
            }
        }

        return menu
    }

    private static func chooserTitle(id: String, fallback: String) -> String {
        AppKitTableView.columnDefinitions.first { $0.id == id }?.chooserTitle ?? fallback
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, id != "name",
              isColumnAvailable?(id) ?? true,
              let col = tableView?.tableColumns.first(where: { $0.identifier.rawValue == id }) else { return }
        onSetColumnVisible?(id, col.isHidden)
    }

    @objc private func setSecondaryAsc(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let field = SortField(rawValue: key) else { return }
        onSetSecondarySort?(field, true)
    }
    @objc private func setSecondaryDesc(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let field = SortField(rawValue: key) else { return }
        onSetSecondarySort?(field, false)
    }
    @objc private func removeSecondary(_ sender: NSMenuItem) {
        onRemoveSecondarySort?()
    }
    @objc private func resetSort(_ sender: NSMenuItem) {
        onResetSort?()
    }
}


// MARK: - Context-menu NSTableView subclass

@MainActor
final class ContextMenuTableView: NSTableView {
    var contextMenuProvider: ((Set<ArchiveFile.ID>) -> NSMenu?)?
    /// A key or click the user pressed in the list (W40.fix-reader-restore-scroll).
    var onUserInput: (() -> Void)?
    /// The Read cell a press began on, which gets the rest of that press (W40.fix-reader-read-toggle).
    private var readCellPress: ReadStateCellView?

    /// The list takes the keyboard when the window opens, unless text is already being typed. With no
    /// focused view the window published no `NavigationModel` to the menus, so after a launch ⌘Z (and the
    /// other Tags shortcuts) did nothing until the list was clicked (W40.fix-reader-undo-focus; reader-1 row 37).
    private var tookInitialFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !tookInitialFocus else { return }
        tookInitialFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !(window.firstResponder is NSText) else { return }
            window.makeFirstResponder(self)
        }
    }

    /// The Read cell under `event`, if the press is inside one that shows a file.
    private func readCell(at event: NSEvent) -> ReadStateCellView? {
        guard let cell: ReadStateCellView = cell(at: event, column: "read"), cell.file != nil else { return nil }
        return cell
    }

    /// The `Cell` in `column` under `event`, if the press is inside it.
    private func cell<Cell: NSView>(at event: NSEvent, column id: String) -> Cell? {
        let point = convert(event.locationInWindow, from: nil)
        let (row, column) = (row(at: point), column(at: point))
        guard row >= 0, column >= 0, tableColumns[column].identifier.rawValue == id,
              let cell = view(atColumn: column, row: row, makeIfNecessary: false) as? Cell,
              cell.bounds.contains(cell.convert(event.locationInWindow, from: nil)) else { return nil }
        return cell
    }

    /// ⇧↑/⇧↓ go to the model, which extends from the anchor it keeps, so the list and the preview sheet extend
    /// the same run (W40.reader-selection-current). The table's own anchor is private and is lost whenever the
    /// model sets the selection.
    var onExtendSelection: ((Int) -> Void)?
    var onOpenSelection: (() -> Void)?
    var onPreviewSelection: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        onUserInput?()   // Page Down, Home and End move the list without changing the selection
        if window?.firstResponder === self, numberOfSelectedRows > 0, CommandKey(event: event) == ReaderCommand.listPreview.key,
           let onPreviewSelection {
            if !event.isARepeat { onPreviewSelection() }
            return
        }
        if let delta = Self.extendDelta(event), let onExtendSelection { onExtendSelection(delta); return }
        super.keyDown(with: event)
    }

    /// Route before the window handles Return as a default button. A field editor, including one
    /// inside the table, owns its own first responder and keeps Return.
    static func openSelection(for event: NSEvent) -> Bool {
        guard isUnmodifiedReturn(event), let window = event.window ?? NSApp.keyWindow,
              window.isKeyWindow, let table = window.firstResponder as? ContextMenuTableView,
              table.numberOfSelectedRows > 0, AppSettings.returnOpensSelection,
              let open = table.onOpenSelection else { return false }
        if !event.isARepeat { open() }
        return true
    }

    static func isUnmodifiedReturn(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.keyCode == 36
            && event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty
    }

    /// -1 for ⇧↑, 1 for ⇧↓, nil for any other key or modifier.
    static func extendDelta(_ event: NSEvent) -> Int? {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        guard modifiers == .shift else { return nil }
        switch event.specialKey {
        case .upArrow?: return -1
        case .downArrow?: return 1
        default: return nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        onUserInput?()
        readCellPress = nil
        if let cell = readCell(at: event), cell.handleMouseDown(event) {
            readCellPress = cell
            return
        }
        if let cell: QualityCellView = cell(at: event, column: "quality"), cell.handleMouseDown(event) { return }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let cell = readCellPress, cell.handleMouseDragged() { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if let cell = readCellPress {
            readCellPress = nil
            if cell.handleMouseUp(event) { return }
        }
        super.mouseUp(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        if let cell = readCell(at: event) { return cell.menu(for: event) }   // the cell's own Read / Unread / Clear
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)

        if clickedRow >= 0 && !selectedRowIndexes.contains(clickedRow) {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }

        guard let allIDs = (dataSource as? AppKitTableView.Coordinator)?.currentSnapshotIDs else { return nil }
        var selIDs = Set<ArchiveFile.ID>()
        for i in selectedRowIndexes {
            if i < allIDs.count { selIDs.insert(allIDs[i]) }
        }

        return contextMenuProvider?(selIDs)
    }
}
