import Foundation
import CoreGraphics
import ArchiveNotesCore

/// `UserDefaults` keys for the Notes browser layout + window state (W6-S1). Kept in one place so
/// the shell view and the persistence accessor agree — mirrors ArchiveReader's `SettingsKey`
/// (`Core/AppSettings.swift`) and the Notes `ZoteroSettingsKey` idiom. `an.`-prefixed to stay clear
/// of Reader's `ar.` keys (distinct bundle domains already isolate them; the prefix is
/// belt-and-suspenders + self-documenting, per 06-viewers §1).
enum NotesLayoutSettingsKey {
    static let windowW = "an.windowWidth"
    static let windowH = "an.windowHeight"
    static let treeWidth = "an.treeWidth"
    static let detailWidth = "an.detailWidth"
    static let showTree = "an.showTree"
    static let hiddenColumns = "an.hiddenColumns"   // [String] — item-list columns hidden (W6-S3)
    // Per-window kind featuring (W7-S4, 07-extracts §4): the Note vs Extract window each remember the
    // last kind their segmented control showed, separately.
    static let noteWindowKind = "an.noteWindow.kindFilter"
    static let extractWindowKind = "an.extractWindow.kindFilter"
    static let noteWindowLastOpen = "an.noteWindow.lastOpenItem"       // UUID string — reopened at launch
    static let extractWindowLastOpen = "an.extractWindow.lastOpenItem"
    // Per-window hidden columns (W14.4): each window remembers its own hidden-column set so the
    // extract-only "sources" column can default hidden in the Note window (always blank there) while
    // staying visible in the Extracts window. `hiddenColumns` above stays as the pre-W14.4 global
    // legacy key (now read-only — it seeds a first-open per-window default).
    static let noteWindowHiddenColumns = "an.noteWindow.hiddenColumns"
    static let extractWindowHiddenColumns = "an.extractWindow.hiddenColumns"
    /// The inspector panel at the window's right shown (W40.notes-detail-layout), shared by both windows.
    static let showInspector = "an.showInspector"
    /// The inspector panel's width (W40.notes-detail-layout).
    static let inspectorWidth = "an.inspectorWidth"
    /// Side by side or list above note (W48.notes-stacked-layout), shared by both windows; a `NotesLayoutMode` raw value.
    static let layoutMode = "an.layoutMode"
    /// The item list's height in the stacked layout (W48.notes-stacked-layout).
    static let listHeight = "an.listHeight"
    /// The note pane's parts that View menu items show or hide (W40.notes-window-panes; notes-2 row 22), shared by
    /// both windows: the formatting bar above the editor, the title/date header, the tag bar under it.
    /// Hidden, the note's title and tags are still edited in the inspector.
    static let showFormattingBar = "an.showFormattingBar"
    static let showNoteHeader = "an.showNoteHeader"
    static let showTagBar = "an.showTagBar"
}

/// How the browser arranges the item list and the note (W48.notes-stacked-layout). The folder tree stays on the
/// left in both; `stacked` puts the list above the note with a horizontal divider between them.
enum NotesLayoutMode: String, CaseIterable, Sendable {
    case sideBySide, stacked

    /// The View menu's name for the mode.
    var title: String { self == .stacked ? "List Above Note" : "Side by Side" }
}

/// Resolved, validated Notes layout/window settings. A pure value type so the resolution logic is
/// testable against a scratch `UserDefaults` without touching `.standard` (mirrors `ZoteroSettings`).
///
/// Out-of-range panel widths clamp to their divider range (a corrupt/foreign value can never wedge
/// the layout); a never-saved or undersized window size resolves to `nil` → the window opens at its
/// default size.
struct NotesLayoutSettings: Equatable, Sendable {
    var windowSize: CGSize?
    var treeWidth: Double
    var detailWidth: Double
    var showTree: Bool
    var showInspector: Bool
    var showFormattingBar: Bool
    var showNoteHeader: Bool
    var showTagBar: Bool
    var inspectorWidth: Double
    var hiddenColumns: Set<String>
    var layoutMode: NotesLayoutMode
    var listHeight: Double

    static let defaultTreeWidth = 220.0,  treeWidthMin = 160.0,  treeWidthMax = 400.0
    static let defaultDetailWidth = 360.0, detailWidthMin = 260.0, detailWidthMax = 700.0
    /// The inspector panel holding a note's fields and locations (W40.notes-detail-layout).
    static let defaultInspectorWidth = 260.0, inspectorWidthMin = 220.0, inspectorWidthMax = 360.0
    /// The stacked list keeps its filter bar (three rows), header and a row: at 140 pt, before the list was clipped
    /// to its share, the bar spilled up under the toolbar in the VM's visual tour. The default shows about seven rows
    /// in a 900 pt window (at 240 pt it showed four or five, the filter bar taking most of it). The divider was
    /// 220–440 pt, and the owner wanted it to drag further both ways (notes-1, row 45): the floor is now the bar, the
    /// header and a row, and the ceiling is only a guard on a stored value, so going down the note's own floor
    /// (`stackedDetailMinHeight`, cut in `stackedListRange`) is what stops the divider.
    static let defaultListHeight = 300.0, listHeightMin = 160.0, listHeightMax = 1600.0
    /// The list pane's floor: its fixed filter controls need 527 pt in the VM; 540 keeps its minimum proposal
    /// in step with what it draws. The panes' layouts quote it instead of measuring the pane (see `StackedPanesLayout`).
    static let listMinWidth = 540.0
    /// The note pane's floor in the stacked layout: its header, the editor and the tag bar under it. It was 480 pt
    /// while the locations and the details sat above the editor; they are in the inspector now
    /// (W40.notes-detail-layout), so the list drags further down (notes-1, row 45). The list gives way first.
    static let stackedDetailMinHeight = 320.0
    /// The divider's own thickness, between the list and the note.
    static let stackedDividerHeight = 7.0
    /// The stacked panes' minimum height: the list at its floor and the note at its.
    static var stackedMinHeight: Double { listHeightMin + stackedDividerHeight + stackedDetailMinHeight }
    /// A saved window dimension below this is treated as "unset" (guards a zero/garbage frame).
    static let windowFloor = 200.0

    /// The divider clamp ranges, as `CGFloat` for `PanelDivider` (the layout's single source of truth).
    static var treeWidthRange: ClosedRange<CGFloat> { CGFloat(treeWidthMin)...CGFloat(treeWidthMax) }
    static var detailWidthRange: ClosedRange<CGFloat> { CGFloat(detailWidthMin)...CGFloat(detailWidthMax) }
    static var inspectorWidthRange: ClosedRange<CGFloat> { CGFloat(inspectorWidthMin)...CGFloat(inspectorWidthMax) }
    static var listHeightRange: ClosedRange<CGFloat> { CGFloat(listHeightMin)...CGFloat(listHeightMax) }

    /// The stacked list height to lay out with: a stored value outside the divider's range, or not a number,
    /// lands inside it, so a corrupt key cannot hide the list or the note.
    static func clampedListHeight(_ h: Double) -> Double {
        h.isFinite ? min(listHeightMax, max(listHeightMin, h)) : defaultListHeight
    }

    /// How tall the stacked list may be in panes `paneHeight` tall: its range, cut so the note below keeps
    /// `stackedDetailMinHeight`, never below the list's own floor. `paneHeight` 0 (not measured yet) cuts nothing.
    static func stackedListRange(paneHeight: Double) -> ClosedRange<CGFloat> {
        guard paneHeight > 0, paneHeight.isFinite else { return listHeightRange }
        let fits = paneHeight - stackedDividerHeight - stackedDetailMinHeight
        return CGFloat(listHeightMin)...CGFloat(max(listHeightMin, min(listHeightMax, fits)))
    }

    /// The list height the stacked layout draws: the remembered one, inside what fits. The remembered value is
    /// left alone, so a window made taller again gives the list back its height.
    static func stackedListHeight(stored: Double, paneHeight: Double) -> Double {
        let range = stackedListRange(paneHeight: paneHeight)
        return min(Double(range.upperBound), clampedListHeight(stored))
    }

    /// Read + validate from a defaults store (point-of-use).
    init(reading d: UserDefaults) {
        let w = d.double(forKey: NotesLayoutSettingsKey.windowW)
        let h = d.double(forKey: NotesLayoutSettingsKey.windowH)
        windowSize = (w > Self.windowFloor && h > Self.windowFloor) ? CGSize(width: w, height: h) : nil

        let tw = d.object(forKey: NotesLayoutSettingsKey.treeWidth) as? Double ?? Self.defaultTreeWidth
        treeWidth = min(Self.treeWidthMax, max(Self.treeWidthMin, tw))

        let dw = d.object(forKey: NotesLayoutSettingsKey.detailWidth) as? Double ?? Self.defaultDetailWidth
        detailWidth = min(Self.detailWidthMax, max(Self.detailWidthMin, dw))

        showTree = d.object(forKey: NotesLayoutSettingsKey.showTree) as? Bool ?? true
        showInspector = d.object(forKey: NotesLayoutSettingsKey.showInspector) as? Bool ?? false
        showFormattingBar = d.object(forKey: NotesLayoutSettingsKey.showFormattingBar) as? Bool ?? true
        showNoteHeader = d.object(forKey: NotesLayoutSettingsKey.showNoteHeader) as? Bool ?? true
        showTagBar = d.object(forKey: NotesLayoutSettingsKey.showTagBar) as? Bool ?? true
        let iw = d.object(forKey: NotesLayoutSettingsKey.inspectorWidth) as? Double ?? Self.defaultInspectorWidth
        inspectorWidth = min(Self.inspectorWidthMax, max(Self.inspectorWidthMin, iw))
        hiddenColumns = Set(d.stringArray(forKey: NotesLayoutSettingsKey.hiddenColumns) ?? [])

        layoutMode = d.string(forKey: NotesLayoutSettingsKey.layoutMode).flatMap(NotesLayoutMode.init(rawValue:))
            ?? .sideBySide
        listHeight = Self.clampedListHeight(d.object(forKey: NotesLayoutSettingsKey.listHeight) as? Double
            ?? Self.defaultListHeight)
    }
}

/// Point-of-use accessor over `UserDefaults.standard`, mirroring `ZoteroSettingsStore` and
/// ArchiveReader's `AppSettings`. The shell persists the window size here on close and restores it
/// on open (DV-1 pattern); the live panel-width binding uses `@AppStorage` over the same keys.
enum NotesAppSettings {
    private static var d: UserDefaults { .standard }

    static var current: NotesLayoutSettings { NotesLayoutSettings(reading: d) }

    /// Remembered browser-window size. `nil` until the window has been resized past the sanity floor.
    /// `into:` is injectable so the persist/restore round-trip is testable against a scratch domain.
    static var windowSize: CGSize? { current.windowSize }
    static func setWindowSize(_ s: CGSize, into store: UserDefaults = .standard) {
        store.set(Double(s.width), forKey: NotesLayoutSettingsKey.windowW)
        store.set(Double(s.height), forKey: NotesLayoutSettingsKey.windowH)
    }

    /// Persist a browser window's final size unless its disappearance was caused by the UI harness.
    /// The harness deliberately closes the auto-opened Extracts scene before every test; letting that
    /// close write the shared Notes/Extracts size keys recreates the off-screen-control failure mode
    /// from W21.vmgui-c. Ordinary Debug and Release closes still use the existing persistence path.
    static func persistWindowSizeOnDisappear(
        _ size: CGSize,
        isUITestHarness: Bool,
        into store: UserDefaults = .standard
    ) {
        guard !isUITestHarness else { return }
        setWindowSize(size, into: store)
    }

    /// Item-list columns the user has hidden (W6-S3 consumes this; the key lives here so the layout
    /// key set is centralized). Mirrors Reader's `AppSettings.hiddenColumns`.
    static func setHiddenColumns(_ hidden: Set<String>, into store: UserDefaults = .standard) {
        store.set(Array(hidden).sorted(), forKey: NotesLayoutSettingsKey.hiddenColumns)
    }

    /// The `KindFilter` the given window last showed (W7-S4, 07-extracts §4). Each window features its
    /// own kind by default (Note→`.notes`, Extract→`.extracts`); once the user retargets the segmented
    /// control, that choice is remembered per window. `nil` (never set / unrecognized raw value) ⟹ the
    /// caller falls back to the window default. `from:`/`into:` injectable so the round-trip is testable
    /// against a scratch domain (mirrors `setWindowSize` / `setHiddenColumns`).
    static func windowKindFilter(for windowKind: Item.Kind, from store: UserDefaults = .standard) -> KindFilter? {
        store.string(forKey: kindKey(windowKind)).flatMap(KindFilter.init(rawValue:))
    }
    static func setWindowKindFilter(_ kind: KindFilter, for windowKind: Item.Kind, into store: UserDefaults = .standard) {
        store.set(kind.rawValue, forKey: kindKey(windowKind))
    }
    /// The note a window had open when Notes quit, reopened at the next launch (owner, notes-2 row 6). Per window,
    /// as `windowKindFilter` is; `nil` clears it.
    static func lastOpenItem(for windowKind: Item.Kind, from store: UserDefaults = .standard) -> UUID? {
        store.string(forKey: lastOpenKey(windowKind)).flatMap(UUID.init(uuidString:))
    }
    static func setLastOpenItem(_ id: UUID?, for windowKind: Item.Kind, into store: UserDefaults = .standard) {
        if let id { store.set(id.uuidString, forKey: lastOpenKey(windowKind)) }
        else { store.removeObject(forKey: lastOpenKey(windowKind)) }
    }
    private static func lastOpenKey(_ windowKind: Item.Kind) -> String {
        windowKind == .extract ? NotesLayoutSettingsKey.extractWindowLastOpen : NotesLayoutSettingsKey.noteWindowLastOpen
    }
    private static func kindKey(_ windowKind: Item.Kind) -> String {
        windowKind == .extract ? NotesLayoutSettingsKey.extractWindowKind : NotesLayoutSettingsKey.noteWindowKind
    }

    /// Item-list columns hidden in the given window (W14.4). Visibility is remembered per window
    /// (mirrors `windowKindFilter`), so the extract-only **Sources** column defaults to hidden in the
    /// Note window — where `sourcesText` is always blank — while staying visible in the Extracts
    /// window. When a window's key is unset (never toggled) the per-window `defaultHiddenColumns`
    /// apply; once the user toggles any column in the header picker, that window's explicit set is
    /// persisted and used verbatim (an explicitly-empty set ⟹ "show all", distinct from "never set").
    /// `from:`/`into:` injectable so the round-trip is testable against a scratch domain.
    ///
    /// An **opt-in** column (`optInColumns`) is hidden until the user shows it, in a saved set too: the saved array
    /// records a shown opt-in column as `shown:<id>`, so a set saved before the column existed keeps it hidden.
    static func windowHiddenColumns(for windowKind: Item.Kind, from store: UserDefaults = .standard) -> Set<String> {
        if let saved = store.stringArray(forKey: hiddenColumnsKey(windowKind)) {
            // explicit per-window choice (an empty array = user showed everything but the opt-in columns)
            let shown = Set(saved.filter { $0.hasPrefix(shownPrefix) }.map { String($0.dropFirst(shownPrefix.count)) })
            return Set(saved.filter { !$0.hasPrefix(shownPrefix) }).union(optInColumns.subtracting(shown))
        }
        let legacy = Set(store.stringArray(forKey: NotesLayoutSettingsKey.hiddenColumns) ?? [])
        return defaultHiddenColumns(for: windowKind, legacy: legacy)
    }
    static func setWindowHiddenColumns(_ hidden: Set<String>, for windowKind: Item.Kind, into store: UserDefaults = .standard) {
        let shown = optInColumns.subtracting(hidden).map { shownPrefix + $0 }
        store.set((Array(hidden.subtracting(optInColumns)) + shown).sorted(), forKey: hiddenColumnsKey(windowKind))
    }
    /// Columns hidden until the user shows them. **Sent with** (W40.suite-date-design) and **Folders**
    /// (`instances`, W52.ux-notes-calm): few items need them on the default table, so the list stays calm until asked.
    static let optInColumns: Set<String> = ["sentWith", "instances"]
    private static let shownPrefix = "shown:"
    /// The hidden-column set for a freshly-opened window (no explicit per-window choice yet): the Note
    /// window hides the always-blank "sources" column; the Extract window hides nothing. Any `legacy`
    /// global hides (the pre-W14.4 shared key) are folded in so an upgrading user keeps prior choices.
    static func defaultHiddenColumns(for windowKind: Item.Kind, legacy: Set<String> = []) -> Set<String> {
        let base: Set<String> = windowKind == .extract ? [] : ["sources"]
        return base.union(legacy).union(optInColumns)
    }
    private static func hiddenColumnsKey(_ windowKind: Item.Kind) -> String {
        windowKind == .extract ? NotesLayoutSettingsKey.extractWindowHiddenColumns : NotesLayoutSettingsKey.noteWindowHiddenColumns
    }
}
