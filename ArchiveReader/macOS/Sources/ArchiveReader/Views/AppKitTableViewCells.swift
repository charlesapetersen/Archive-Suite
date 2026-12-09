import SwiftUI
import AppKit
import ArchiveCore
import ArchiveCoreUI

// MARK: - Row marked "on view"

/// A list row that can be marked as the file on view in the preview sheet or the frontmost document window
/// (W40.reader-selection-current): an outline inside the row, over the selection highlight or the plain row, so
/// among several selected rows the one being read stands out. White on the active selection, the label colour on
/// an inactive one (the list is inactive while the sheet or a document window has the keyboard), the accent colour
/// on an unselected row. VoiceOver hears "on view" from the row's name cell (`makeCell`): a label set on the row view
/// itself never reached the accessibility tree (measured in the VM).
final class ListRowView: NSTableRowView {
    static let reuseID = NSUserInterfaceItemIdentifier("ar.row")
    static let outlineWidth: CGFloat = 2

    var isOnView = false {
        didSet {
            guard isOnView != oldValue else { return }
            needsDisplay = true
        }
    }

    /// The system's highlight colour for the row's state, painted by the row view itself: the colours AppKit uses
    /// for a plain-style table, so nothing changes on screen, but it is drawn where `cacheDisplay` sees it, so the
    /// render guard measures the outline against the real highlight (`SelectedRowContrastTests` found that headless
    /// rendering leaves the system's own highlight out).
    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        (isEmphasized ? NSColor.selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor).setFill()
        bounds.fill()
    }

    override var isSelected: Bool { didSet { if isOnView, isSelected != oldValue { needsDisplay = true } } }
    override var isEmphasized: Bool { didSet { if isOnView, isEmphasized != oldValue { needsDisplay = true } } }

    /// The outline's colour in the row's current state.
    var outlineColor: NSColor {
        guard isSelected else { return .controlAccentColor }
        return isEmphasized ? .alternateSelectedControlTextColor : .labelColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isOnView else { return }
        let inset = Self.outlineWidth / 2 + 0.5
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: 4, yRadius: 4)
        path.lineWidth = Self.outlineWidth
        effectiveAppearance.performAsCurrentDrawingAppearance { outlineColor.setStroke(); path.stroke() }
    }
}

// MARK: - Text cell whose colour follows the selection

/// A plain text cell whose colour can follow the row's selection (W40.fix-reader-selected-row-contrast).
/// `NSTableCellView` hands the row's background style to its text field, and AppKit then draws `labelColor` and
/// `secondaryLabelColor` in the selected-row text colours itself; an explicit colour such as the accent it leaves
/// alone, which is how the Read column's blue "Unread" came to be drawn on the blue selection. A cell with a `tint`
/// draws `tint.normal` on an ordinary row, `tint.emphasized` on an active selection, and `tint.inactiveSelected`
/// on an inactive selection; without one it is a plain text cell whose caller sets the colour.
@MainActor
class TintedTextCellView: NSTableCellView {
    var tint: (normal: NSColor, emphasized: NSColor, inactiveSelected: NSColor)? {
        didSet { applyTint() }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTint() }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        // AppKit gives both an ordinary row and an inactive selection `.normal`. Recheck the row before
        // drawing as well, so selecting/deselecting while the table lacks focus cannot leave the old tint.
        applyTint()
    }

    private func applyTint() {
        guard let tint, let textField else { return }
        let selected = (superview as? NSTableRowView)?.isSelected == true
        let color = backgroundStyle == .emphasized
            ? tint.emphasized : (selected ? tint.inactiveSelected : tint.normal)
        if textField.textColor != color { textField.textColor = color }
    }
}

// MARK: - Read cell: click to switch, right-click for the menu

/// The Read column's cell (W40.fix-reader-read-toggle, ledger R-25). A click on the cell switches its file between
/// Unread and Read; a right-click or Control-click offers Read, Unread and Clear Read State, the only way to clear
/// the state. It acts on its own row's file and leaves the selection alone, so a click elsewhere in the row still only
/// selects, and ⌘- or ⇧-clicks on it go to the table to extend the selection.
///
/// A double-click goes to the table, which opens the file, and writes nothing: the switch waits out the double-click
/// interval and a second click cancels it. The switch is made on the release, inside the cell, and a press that drags
/// writes nothing. Every gesture acts on the file the cell showed when it began, so a row
/// refresh that reuses the cell for another file while a menu is open or a switch is waiting cannot retarget it.
@MainActor
final class ReadStateCellView: TintedTextCellView {
    enum Action: Equatable { case toggle, set(ReadState), clear }

    /// The file the row shows; nil on a row with no file, which leaves every click to the table.
    var file: ArchiveFile?
    var onAction: ((Action, ArchiveFile) -> Void)?
    /// How long a click waits to find out whether it is the first of a double-click.
    var toggleDelay: TimeInterval = NSEvent.doubleClickInterval
    private var pendingToggle: DispatchWorkItem?
    /// The file a plain press began on, until its release.
    private var armedFile: ArchiveFile?

    /// The label is the deepest view under the pointer; the cell takes the gesture itself.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return file == nil ? hit : self
    }

    // NSTableView may take a press on a plain (non-control) cell view itself, so the gestures are written as
    // `handle…` methods that both this view's overrides and `ContextMenuTableView`'s call; whichever receives the
    // event, the cell acts once. Each returns false when the event belongs to the table.

    override func mouseDown(with event: NSEvent) {
        if !handleMouseDown(event) { super.mouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        if !handleMouseDragged() { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        if !handleMouseUp(event) { super.mouseUp(with: event) }
    }

    func handleMouseDown(_ event: NSEvent) -> Bool {
        guard let file else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return true
        }
        if !modifiers.isDisjoint(with: [.command, .shift]) { return false }   // the table extends the selection
        pendingToggle?.cancel()
        pendingToggle = nil
        armedFile = nil
        guard event.clickCount == 1 else {
            // The table opens the selection, and the first click selected nothing: select this row first.
            if let table = enclosingTable, case let row = table.row(for: self), row >= 0 {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            return false
        }
        armedFile = file
        return true
    }

    /// A press that moves is not a click: it writes nothing.
    func handleMouseDragged() -> Bool {
        guard armedFile != nil else { return false }
        armedFile = nil
        return true
    }

    /// The switch is armed by the press and made by a release inside the cell, so a press that slides off and is
    /// released elsewhere writes nothing; it then waits out the double-click interval.
    func handleMouseUp(_ event: NSEvent) -> Bool {
        guard let file = armedFile else { return false }
        armedFile = nil
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return true }
        let toggle = DispatchWorkItem { [weak self] in
            self?.pendingToggle = nil
            self?.onAction?(.toggle, file)
        }
        pendingToggle = toggle
        DispatchQueue.main.asyncAfter(deadline: .now() + toggleDelay, execute: toggle)
        return true
    }

    private var enclosingTable: NSTableView? {
        var view = superview
        while let v = view, !(v is NSTableView) { view = v.superview }
        return view as? NSTableView
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let file else { return super.menu(for: event) }
        let menu = NSMenu(title: "Read State")
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Action, on: Bool = false) {
            let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Choice(action: action, file: file)
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        add("Read", .set(.read), on: file.readState == .read)
        add("Unread", .set(.unread), on: file.readState == .unread)
        if file.readState != nil {
            menu.addItem(.separator())
            add("Clear Read State", .clear)
        }
        return menu
    }

    /// What a menu item does, and to the file the menu was opened on.
    private final class Choice: NSObject {
        let action: Action
        let file: ArchiveFile
        init(action: Action, file: ArchiveFile) { self.action = action; self.file = file }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? Choice else { return }
        onAction?(choice.action, choice.file)
    }
}

// MARK: - Tag token cell view for inline tag editing

/// Custom cell for the "File tags" column: an `NSTokenField` that renders subject tags as removable
/// chips and supports inline add/remove with autocomplete. The cell stores the file ID and edit-start
/// base so the coordinator's delegate methods can commit through `TagWriter`.
@MainActor
final class TagTokenCellView: NSTableCellView {
    let tokenField: WrappingTokenField = {
        let tf = WrappingTokenField()
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.tokenStyle = .rounded
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.placeholderString = "Add tags\u{2026}"
        tf.tokenizingCharacterSet = CharacterSet(charactersIn: ",")
        tf.lineBreakMode = .byWordWrapping
        tf.usesSingleLineMode = false
        if let cell = tf.cell as? NSTokenFieldCell { cell.wraps = true; cell.isScrollable = false }
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.required, for: .vertical)
        return tf
    }()
    var itemID: ArchiveFile.ID?
    /// The discovered identity of the file whose tags the field shows, recorded with them.
    var shownIdentity: ContentIdentity?
    var editBase: [String]?
    /// The file the edit started on (S-145). A commit is refused if another file now sits at its path.
    var editIdentity: FileIdentity?
    /// The row's file had already been replaced when the edit began, so the field's tags are another file's.
    var editTargetReplaced = false
    /// A Return submission and any later draft the user submits while that save is in flight.
    final class SubjectSave {
        let tokens: [String]
        var nextTokens: [String]?
        var editingEnded = false

        init(tokens: [String]) { self.tokens = tokens }
    }
    var subjectSave: SubjectSave?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(tokenField)
        NSLayoutConstraint.activate([
            tokenField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            tokenField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            tokenField.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            tokenField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        tokenField.onEditingChange = { [weak self] in self?.editingStateChanged() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The row's selection state is what the field draws its chips by (W40.fix-reader-selected-row-contrast):
    /// filled on an ordinary row, outlined in the selected-row text colour on an emphasized one.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            guard backgroundStyle != oldValue else { return }
            tokenField.cell?.backgroundStyle = backgroundStyle
            tokenField.needsDisplay = true
        }
    }

    /// The height this cell last asked its row to grow to, so a table that keeps a row short is asked once.
    private var lastNotedHeight: CGFloat?

    /// The field wraps its tokens to its width, so the height it asks for must follow that width, and the row must
    /// be measured again when it changes: automatic row heights measure a row once, before this cell has a width, so
    /// a row whose tags wrap stayed one line tall and drew the second line below itself (W40.fix-reader-tagcloud-width,
    /// seen at File tags 160 and 214 pt). Re-noted on the next turn, not inside this layout pass.
    override func layout() {
        super.layout()
        let width = tokenField.frame.width
        guard width > 0 else { return }
        if tokenField.preferredMaxLayoutWidth != width {
            let before = tokenField.intrinsicContentSize.height
            tokenField.preferredMaxLayoutWidth = width
            tokenField.invalidateIntrinsicContentSize()
            lastNotedHeight = nil
            if tokenField.intrinsicContentSize.height != before {
                noteRowHeight()
                return
            }
        }
        // Before the field had a width it was measured as one line; a field whose chips wrap is then too short.
        let needed = tokenField.intrinsicContentSize.height
        guard tokenField.bounds.height + 0.5 < needed, lastNotedHeight != needed else { return }
        lastNotedHeight = needed
        noteRowHeight()
    }

    /// The field editor lays the tokens out natively while the Reader's chips are drawn otherwise, and the two can
    /// wrap differently; told after the editor comes or goes.
    private func editingStateChanged() {
        tokenField.needsDisplay = true
        tokenField.invalidateIntrinsicContentSize()
        let width = tokenField.preferredMaxLayoutWidth > 0 ? tokenField.preferredMaxLayoutWidth : tokenField.frame.width
        guard width > 0,
              tokenField.height(editing: true, width: width) != tokenField.height(editing: false, width: width)
        else { return }
        noteRowHeight()
    }

    private func noteRowHeight() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let table = self.enclosingTableView else { return }
            let row = table.row(for: self)
            if row >= 0 { table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row)) }
        }
    }

    private var enclosingTableView: NSTableView? {
        var view = superview
        while let v = view, !(v is NSTableView) { view = v.superview }
        return view as? NSTableView
    }
}

/// A token field whose height is that of its tokens wrapped to `preferredMaxLayoutWidth`. NSTokenField's own
/// intrinsic height is one line however many lines its tokens wrap to.
///
/// W40.fix-reader-selected-row-contrast: while no field editor is up, the field draws the Reader's own chips
/// (`TagChips`) and is as tall as they are, so a selected row's chips are outlined in the selected-row text colour
/// instead of filled with a tint of it. The native tokens return while the field is being edited.
final class WrappingTokenField: NSTokenField {
    /// Called on the next turn after the field editor comes or goes.
    var onEditingChange: (() -> Void)?

    /// The subjects as the field holds them (`objectValue` is the represented objects, strings here).
    var chipTitles: [String] { (objectValue as? [Any])?.compactMap { $0 as? String } ?? [] }

    /// Whether the row is selected and emphasized: the cell's background style, which the row view sets.
    var isEmphasized: Bool { cell?.backgroundStyle == .emphasized }

    var isBeingEdited: Bool { currentEditor() != nil }

    private var chipFont: NSFont { font ?? .systemFont(ofSize: NSFont.systemFontSize) }

    /// One line of native tokens, which is the chips' line height too, so a row measured for the chips is the row
    /// the tokens had, and the field editor needs no other height for one line.
    private var nativeLineHeight: CGFloat {
        nativeHeight(width: .greatestFiniteMagnitude) ?? TagChips.chipHeight(for: chipFont)
    }

    /// Native heights by width, for the subjects and font they were measured with: the chips ask on every layout
    /// and draw, and a field's subjects change far less often than it is drawn.
    private var nativeHeights: (titles: [String], font: NSFont, byWidth: [CGFloat: CGFloat]) = ([], .systemFont(ofSize: 0), [:])

    private func nativeHeight(width: CGFloat) -> CGFloat? {
        guard let cell else { return nil }
        let titles = chipTitles, font = chipFont
        if nativeHeights.titles != titles || nativeHeights.font != font || nativeHeights.byWidth.count > 32 {
            nativeHeights = (titles, font, [:])   // a window resize passes through many widths
        }
        if let known = nativeHeights.byWidth[width] { return known }
        let height = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height)
        nativeHeights.byWidth[width] = height
        return height
    }

    /// The chips as this field lays them out at `width`, on at least as many lines as the native tokens take there.
    /// The chips are narrower than native tokens, so at some widths they fit one line where the tokens wrap to two;
    /// the row was then one line tall while accessibility, which reports the native tokens, put the second token
    /// below it (the layout guard: `1983` 17 pt under its 22-pt row at File tags 193 pt, W40.fix-reader-vm-suite-red).
    /// So the chips wrap at the widest narrower width that gives them the tokens' line count.
    func chipsLayout(width: CGFloat) -> TagChips.Layout {
        let titles = chipTitles, font = chipFont, line = nativeLineHeight
        let layout = TagChips.layout(titles, font: font, width: width, lineHeight: line)
        guard titles.count > 1, width < .greatestFiniteMagnitude, let native = nativeHeight(width: width) else {
            return layout
        }
        let nativeLines = Self.lineCount(height: native, lineHeight: line)
        guard Self.lineCount(of: layout) < nativeLines else { return layout }
        var fits = TagChips.leadingInset + 1, wraps = width   // the chips' line count is falling in the width
        while wraps - fits > 0.5 {
            let mid = ((fits + wraps) / 2).rounded()
            if mid >= wraps || mid <= fits { break }
            let lines = Self.lineCount(of: TagChips.layout(titles, font: font, width: mid, lineHeight: line))
            if lines >= nativeLines { fits = mid } else { wraps = mid }
        }
        return TagChips.layout(titles, font: font, width: fits, lineHeight: line)
    }

    private static func lineCount(of layout: TagChips.Layout) -> Int { Set(layout.chips.map(\.frame.minY)).count }

    /// Native lines in a native height: the first line is `lineHeight`, each further one a line plus a gap under one.
    private static func lineCount(height: CGFloat, lineHeight: CGFloat) -> Int {
        Int(((height - lineHeight + 0.5) / lineHeight).rounded(.down)) + 1
    }

    override var intrinsicContentSize: NSSize {
        let width = preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : frame.width
        return NSSize(width: NSView.noIntrinsicMetric, height: height(editing: isBeingEdited, width: width))
    }

    /// The height the field needs at `width`: the native tokens' while editing, the Reader's chips' otherwise.
    /// Before the field has a width (a row's first measurement) it is one line, the usual row; a row whose tags
    /// wrap is measured again once the cell is laid out (`TagTokenCellView.layout`).
    func height(editing: Bool, width: CGFloat) -> CGFloat {
        let width = width > 0 ? width : CGFloat.greatestFiniteMagnitude
        let native = nativeHeight(width: width) ?? nativeLineHeight
        if editing { return native }
        // As tall as the native tokens too, which accessibility reports even while the chips are drawn.
        return chipTitles.isEmpty ? chipsLayout(width: width).height : max(chipsLayout(width: width).height, native)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isBeingEdited else { return super.draw(dirtyRect) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        bounds.clip()
        let layout = chipsLayout(width: bounds.width)
        if layout.chips.isEmpty {
            TagChips.drawPlaceholder(placeholderString ?? "", in: bounds, flipped: isFlipped,
                                     font: chipFont, emphasized: isEmphasized, lineHeight: nativeLineHeight)
        } else {
            TagChips.draw(layout, in: bounds, flipped: isFlipped, font: chipFont, emphasized: isEmphasized)
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Measure the visible chips before AppKit switches to the native editor. On entry it can
        // leave the existing tokens selected even when the press was in blank space after them.
        let append = isClickAfterChips(event)
        super.mouseDown(with: event)
        if append, let editor = currentEditor() as? NSTextView {
            editor.moveToEndOfDocument(nil)
        }
    }

    private func isClickAfterChips(_ event: NSEvent) -> Bool {
        guard isEditable, event.clickCount == 1,
              event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else { return false }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), let lastChip = chipsLayout(width: bounds.width).chips.last else { return false }
        let y = isFlipped ? point.y - bounds.minY : bounds.maxY - point.y
        return y >= lastChip.frame.maxY || (y >= lastChip.frame.minY && point.x - bounds.minX >= lastChip.frame.maxX)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { DispatchQueue.main.async { [weak self] in self?.onEditingChange?() } }
        return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        DispatchQueue.main.async { [weak self] in self?.onEditingChange?() }
    }
}


// MARK: - Quality cell: the value as text, its menu on a click

/// The Quality column's cell (W40.fix-reader-quality-popups). Each row was an `NSPopUpButton`, which on macOS 27
/// lays itself out through its own SwiftUI graph, ~3 ms a row whatever its items, so the column cost a new list
/// ~110 ms of main thread at 33 rows against ~18 ms for a text column. The cell shows the value as text with a
/// popup's chevron, and a plain click opens the same menu a popup would, over the cell with the value checked, so
/// only a click makes a menu. To accessibility its `Button` is the popup it replaces (`ar.quality.menu.<name>`, its label and
/// value; a press opens the menu). A choice writes to the file the menu was opened on, so a row refresh that reuses
/// the cell while the menu is open cannot retarget it; `NavigationModel.applyEdit` revalidates that file.
///
/// ⌘- and ⇧-clicks and double-clicks go to the table, as the Read cell's do; `ContextMenuTableView` hands the cell
/// the press when the table would otherwise take it.
@MainActor
final class QualityCellView: NSTableCellView {
    /// The file the row shows; nil on a row with no file, which shows nothing and leaves every click to the table.
    var file: ArchiveFile? { didSet { refresh() } }
    var onChoose: ((Int?, ArchiveFile) -> Void)?
    private let chevron = NSImageView()
    /// The popup to accessibility, filling the cell, so the cell itself stays the row's cell.
    let button = Button()

    static func make(identifier: NSUserInterfaceItemIdentifier) -> QualityCellView {
        let cell = QualityCellView()
        cell.identifier = identifier
        let button = cell.button
        button.cell = cell
        button.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(button)
        let tf = NSTextField(labelWithString: "")
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.lineBreakMode = .byClipping
        tf.setAccessibilityElement(false)
        button.addSubview(tf)
        cell.textField = tf
        let chevron = cell.chevron
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        chevron.setAccessibilityElement(false)
        button.addSubview(chevron)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            button.topAnchor.constraint(equalTo: cell.topAnchor),
            button.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
            tf.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
            tf.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -2),
            tf.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            chevron.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
            chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        cell.applyChevronTint()
        return cell
    }

    /// "Q1"…"Q3", or "None" for a file with no quality.
    static func title(for quality: Int?) -> String { quality.map { "Q\($0)" } ?? "None" }

    private static func qualityLabel(for file: ArchiveFile) -> String {
        guard file.canEditFileFacets else { return "Unavailable" }
        guard !file.isCatalogue || file.catalogueFileFields?.quality != nil else { return "Unassessed" }
        return title(for: file.quality)
    }

    private func refresh() {
        textField?.stringValue = file.map(Self.qualityLabel) ?? ""
        chevron.isHidden = file?.canEditFileFacets != true
        toolTip = file.map { $0.canEditFileFacets ? "Set this file's quality" : "Catalogue quality is unavailable" }
        button.setAccessibilityIdentifier(file.map { "ar.quality.menu.\($0.name)" } ?? "")
        button.setAccessibilityLabel(file.map { "Quality for \($0.name)" })
    }

    // The label follows the row's selection by itself; the chevron's tint is set, so it is switched here.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyChevronTint() }
    }

    private func applyChevronTint() {
        chevron.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
    }

    // MARK: Accessibility: the popup it replaces

    /// The view accessibility sees as the popup: its identifier, label and value, and a press that opens the menu
    /// on the next turn, so the press returns while the menu tracks.
    @MainActor
    final class Button: NSView {
        weak var cell: QualityCellView?
        override func isAccessibilityElement() -> Bool { cell?.file != nil }
        override func accessibilityRole() -> NSAccessibility.Role? { .popUpButton }
        override func accessibilityValue() -> Any? { cell?.file.map(QualityCellView.qualityLabel) }
        override func accessibilityPerformPress() -> Bool {
            guard cell?.file?.canEditFileFacets == true else { return false }
            DispatchQueue.main.async { [weak self] in self?.cell?.openMenu() }
            return true
        }
    }

    // MARK: The click

    /// The labels are the deepest views under the pointer; the cell takes the click itself.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return file == nil ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        if !handleMouseDown(event) { super.mouseDown(with: event) }
    }

    /// Opens the menu for a plain single click and returns true; false when the press belongs to the table.
    func handleMouseDown(_ event: NSEvent) -> Bool {
        guard file?.canEditFileFacets == true, event.clickCount == 1 else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.isDisjoint(with: [.command, .shift, .control]) else { return false }
        openMenu()
        return true
    }

    /// The menu a popup shows: None, then each level, the value checked and placed over the cell. It tracks until the
    /// user chooses or dismisses it.
    func openMenu() {
        guard let menu = makeMenu() else { return }
        let current = menu.items.first { $0.state == .on }
        menu.minimumWidth = bounds.width
        menu.popUp(positioning: current, at: NSPoint(x: 0, y: isFlipped ? bounds.minY : bounds.maxY), in: self)
    }

    func makeMenu() -> NSMenu? {
        guard let file, file.canEditFileFacets else { return nil }
        let menu = NSMenu(title: "Quality")
        menu.autoenablesItems = false
        for quality in [nil] + QualityLevels.all.map(Optional.some) {
            let item = NSMenuItem(title: Self.title(for: quality), action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Choice(quality: quality, file: file)
            let assessed = !file.isCatalogue || file.catalogueFileFields?.quality != nil
            item.state = assessed && quality == file.quality ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// The value a menu item sets, and the file the menu was opened on.
    private final class Choice: NSObject {
        let quality: Int?
        let file: ArchiveFile
        init(quality: Int?, file: ArchiveFile) { self.quality = quality; self.file = file }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? Choice else { return }
        onChoose?(choice.quality, choice.file)
    }
}
