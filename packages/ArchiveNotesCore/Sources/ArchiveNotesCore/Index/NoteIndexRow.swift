import Foundation
import ArchiveCore
import OSLog

/// A row of extracted content ready for batch insertion into the index. `Sendable` so
/// task-group children can return it safely from off-actor extraction.
public struct NoteIndexRow: Sendable {
    public let id: UUID
    public let mtime: Double
    public let title: String
    public let kind: Item.Kind
    public let tags: String          // space-joined for FTS
    public let body: String          // markdown body text
    public let date: String?
    public let datePrecision: Item.DatePrecision?
    public let dateUncertain: Bool
    public let sortDate: Int?
    public let quality: Int?
    public let created: Date
    public let modified: Date
    public let managedTags: String   // JSON array for the items table
    /// Distinct source-note count (extract provenance) — the "Sources" column (W7-S4). 0 for notes
    /// and source-less extracts. Projected into `items.source_count` so the list never reads `.md`.
    public let sourceCount: Int
    public var roundup: Bool = false
    /// W37.dual-date: the role-labelled sent-with date, stored in its own columns of the SAME items
    /// row — either date matches a filter without a second row per UUID. `sortDate` above already
    /// carries the own-date-else-sent-with fallback.
    public var sentWith: ArchiveDate? = nil
    public var sentWithUncertain: Bool = false
    var additionalDates: [DateValue] = []
    /// W24.cal1-toggle: the item's display calendar (`items.display_calendar`); nil = as stored.
    public var displayCalendar: DisplayCalendar? = nil
    /// W49.notes-linked-doc-search: the display names of the documents the item's blocks link to, one per line,
    /// for the FTS `links` column (weight 3). A name lives in the block header, which the body never carries;
    /// only a thumbnail's `![display](thumb)` line put it in the body, so a text-only source was unsearchable.
    public var linkedDocs: String = ""
    /// One row per valid passage, including repeated references to the same source block.
    var extractPassages: [ExtractPassage] = []
    /// In-memory evidence for a row built from a real file. The index rechecks it when the row arrives.
    let fileRef: ItemRef?
    let capturedAt: ContinuousClock.Instant
}

extension NoteIndexRow {
    private static let log = Logger(subsystem: "com.archivelabapp.notebook", category: "Index")

    /// Build a row from an item and mtime when there is no file reference to recheck.
    public init(item: Item, mtime: Double) {
        self.init(item: item, mtime: mtime, fileRef: nil)
    }

    /// Project the item returned by a save along with the ref captured by that same transaction.
    public init(item: Item, ref: ItemRef) {
        self.init(item: item, mtime: ref.mtime, fileRef: ref)
    }

    private init(item: Item, mtime: Double, fileRef: ItemRef?) {
        let capturedAt = fileRef?.capturedAt ?? .now
        let bodyText = item.blocks.map(\.markdown).joined(separator: "\n")
        // Without the underline and highlight tags (W40.notes-underline-highlight): indexed, `<mark>` made every
        // highlighted note match a search for "mark", and `wo<u>rd</u>` would not match "word".
        let fullBody = MarkdownSearchText.strippingTags(item.trailingBodyRaw.map { $0 + "\n" + bodyText } ?? bodyText)
        let encoder = JSONEncoder()
        let tagsJSON = (try? encoder.encode(item.tags)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let passages = item.blocks.compactMap(ExtractPassage.init)
        self.init(
            id: item.id,
            mtime: mtime,
            title: item.title,
            kind: item.kind,
            tags: item.tags.joined(separator: " "),
            body: fullBody,
            date: item.date,
            datePrecision: item.datePrecision,
            dateUncertain: item.dateUncertain,
            sortDate: item.sortDate,
            quality: item.quality,
            created: item.created,
            modified: item.modified,
            managedTags: tagsJSON,
            sourceCount: Set(passages.map(\.noteID)).count,
            roundup: item.roundup,
            sentWith: item.sentWith,
            sentWithUncertain: item.sentWith != nil && item.sentWithUncertain,
            additionalDates: DateValue.distinct(item.additionalDates),
            displayCalendar: item.displayCalendar,
            linkedDocs: Self.linkedDocNames(item.blocks),
            extractPassages: item.kind == .extract ? passages : [],
            fileRef: fileRef,
            capturedAt: capturedAt
        )
    }

    /// Read a changed Markdown file off the index actor. Capture its version before decoding so the
    /// eventual upsert can discard the result if a save or replacement intervened.
    public init?(reading url: URL) {
        guard let id = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent),
              let mtime = ItemRef.modificationTime(at: url) else { return nil }
        let ref = ItemRef(id: id, url: url, mtime: mtime, identity: FileIdentity.capture(url))
        let item: Item
        do {
            item = try NoteStore.loadMarkdown(for: id, at: url)
        } catch NoteStore.StoreError.identityMismatch(let container, let markdown) {
            Self.log.error("Skipped note with folder ID \(container.uuidString) and Markdown ID \(markdown.uuidString)")
            return nil
        } catch {
            return nil
        }
        self.init(item: item, ref: ref)
    }

    /// Each distinct non-empty source display name, in block order.
    static func linkedDocNames(_ blocks: [Block]) -> String {
        var seen: Set<String> = []
        var names: [String] = []
        for block in blocks {
            guard let name = block.source?.display?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert(name).inserted else { continue }
            names.append(name)
        }
        return names.joined(separator: "\n")
    }
}

/// Lightweight projection of an indexed item — every field the list/sort UI needs
/// without reading .md files (closes the W6 gap per §16.5).
public struct ItemSummary: Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let kind: Item.Kind
    public let date: String?
    public let datePrecision: Item.DatePrecision?
    public let dateUncertain: Bool
    public let sortDate: Int?
    public let quality: Int?
    public let created: Date
    public let modified: Date
    public let mtime: Double
    public let managedTags: [String]
    /// Distinct source-note count for the extract "Sources" column (W7-S4). Trailing + defaulted so
    /// existing `ItemSummary(...)` call sites (tests, older projections) keep compiling; the index
    /// projection (`NotesIndex.readSummaryRow`) supplies the real value from `items.source_count`.
    public var sourceNoteCount: Int = 0
    public var roundup: Bool = false
    /// W37.dual-date: the covering letter's date (nil when none) and its own uncertainty flag.
    public var sentWith: ArchiveDate? = nil
    public var sentWithUncertain: Bool = false
    public var additionalDates: [DateValue] = []
    /// W24.cal1-toggle: the calendar the dates are shown in when Settings allows it; nil = as stored.
    public var displayCalendar: DisplayCalendar? = nil
}

extension ItemSummary {
    /// The summary straight from an on-disk `Item`, for listing the notes while the index cannot be
    /// opened (W40.fix-notes-index-failure-empty). Field-for-field what `NotesIndex.readSummaryRow`
    /// reads back from the row `NoteIndexRow(item:mtime:)` writes, so the list looks the same either way.
    public init(item: Item, mtime: Double) {
        self.init(id: item.id, title: item.title, kind: item.kind, date: item.date,
                  datePrecision: item.datePrecision, dateUncertain: item.dateUncertain,
                  sortDate: item.sortDate, quality: Self.supportedQuality(item.quality),
                  created: item.created, modified: item.modified, mtime: mtime,
                  managedTags: item.tags, sourceNoteCount: item.blocks.distinctSourceNoteCount,
                  roundup: item.roundup, sentWith: item.sentWith,
                  sentWithUncertain: item.sentWith != nil && item.sentWithUncertain,
                  additionalDates: DateValue.distinct(item.additionalDates),
                  displayCalendar: item.displayCalendar)
    }

    // Summaries use the three-star scale. The saved metadata keeps its original value.
    static func supportedQuality(_ value: Int?) -> Int? {
        guard let value, (1...3).contains(value) else { return nil }
        return value
    }

    /// The own date's sort key alone, never the fallback. Without a sent-with date the stored
    /// `sortDate` IS the own key (so a summary built from just a sort key keeps filtering as before);
    /// with one, re-derive it from `date`/`datePrecision` by the same parse `Item.ownSortDate` uses.
    public var ownSortDate: Int? {
        sentWith == nil ? sortDate : Item.sortKey(date: date, precision: datePrecision)
    }

    /// True when the list sorts this row by its sent-with date because it has no own date.
    public var sortsBySentWith: Bool { ownSortDate == nil && sentWith != nil }

    /// Each role's sort key, for a date filter that matches either date (`DateRangeFilter`).
    public var dateKeysByRole: [DateRole: Int] { Item.dateKeysByRole(own: ownSortDate, sentWith: sentWith) }

    /// Test each date separately so a range never borrows a bound from a different date.
    /// An unbounded range tests whether the role has any date.
    public func hasDate(for role: DateRole, overlapping range: DateRangeFilter) -> Bool {
        switch role {
        case .own:
            let ownMatches = Item.archiveDate(date, precision: datePrecision).map(range.overlaps)
                ?? ownSortDate.map(range.contains) ?? false
            return ownMatches || additionalDates.contains {
                $0.archiveDate.map(range.overlaps) ?? $0.sortKey.map(range.contains) ?? false
            }
        case .sentWith:
            return sentWith.map(range.overlaps) == true
        }
    }
}
