// NotesFilter.swift — the filter bar's state (smart folders store `NotesAdvancedSearch` rules since
// W40.notes-advanced-search; `NotesAdvancedSearch(filter:keyword:)` turns this into them)
// Canonical definition: 00-overview.md §16.3 (Interface Contract)

import Foundation
import ArchiveCore

/// How multiple tag filters combine.
public enum TagCombine: String, Codable, Sendable {
    case all
    case any
}

/// Which item kinds to include.
public enum KindFilter: String, Codable, Sendable {
    case notes
    case extracts
    case all
}

/// The per-window filter bar's state. A smart folder stores rules instead (`NotesAdvancedSearch`).
/// All fields have sensible defaults so an empty `NotesFilter()` matches everything.
public struct NotesFilter: Codable, Equatable, Sendable {
    public var searchText: String = ""
    public var tags: [String] = []
    public var tagCombine: TagCombine = .all
    public var kind: KindFilter = .all
    public var qualities: Set<Int> = []
    /// Inclusive lower bound for sort-date filtering (Int matching DocumentTags.sortDate convention).
    public var dateFrom: Int? = nil
    /// Inclusive upper bound for sort-date filtering.
    public var dateTo: Int? = nil
    /// Scope to a specific folder (smart-folder-as-root).
    public var folderId: UUID? = nil
    /// nil = any; true = round-up notes; false = other items.
    public var roundup: Bool? = nil
    /// Which date the date bounds test (W40.suite-date-design): the item's own date unless the user also asks for
    /// the sent-with date. `nil` is a filter saved before this field, when the bounds tested either date. Use
    /// `dateRangeRoles`.
    public var dateRangeRole: DateRoleChoice? = .own
    public var dateRangeRoles: DateRoleChoice {
        get { dateRangeRole ?? .either }
        set { dateRangeRole = newValue }
    }

    /// The bounds as Core's range predicate (`DateRangeFilter`).
    public var dateRange: DateRangeFilter { DateRangeFilter(lower: dateFrom, upper: dateTo) }

    /// Which of the chosen date roles of `item` lie inside the date bounds — empty when unbounded or none does.
    /// Lets a caller say which date matched (the item is still listed once).
    public func matchingDateRoles(_ item: ItemSummary) -> [DateRole] {
        let range = dateRange
        guard !range.isUnbounded else { return [] }
        return dateRangeRoles.roles.filter { item.hasDate(for: $0, where: range.contains) }
    }

    /// Whether this filter is effectively empty (matches everything).
    public var isEmpty: Bool {
        searchText.trimmingCharacters(in: .whitespaces).isEmpty
            && tags.isEmpty
            && kind == .all
            && qualities.isEmpty
            && dateFrom == nil
            && dateTo == nil
            && folderId == nil
            && roundup == nil
    }

    /// Whether this filter narrows anything (the inverse of `isEmpty`).
    public var isActive: Bool { !isEmpty }

    /// Does `item` pass this filter? Mirrors Reader's `LibraryFilter.matches`
    /// (`Core/LibraryFilter.swift:44-72`) over `ItemSummary` + front-matter facets. Folder scope is a
    /// **graph membership** test, not a path prefix: the caller resolves `folderId` → the subtree's
    /// item ids (`OrganizationStore.subtreeItemIDs`) once per recompute and passes it as `folderItemIDs`.
    ///
    /// Pure + `Sendable`-safe (no store access). `searchText` is a **title substring** here; live keyword
    /// search runs through FTS in the navigation model instead (06-viewers §4).
    public func matches(_ item: ItemSummary, folderItemIDs: Set<UUID>?) -> Bool {
        if let roundup, item.roundup != roundup { return false }
        // Folder scope — membership in the folder's subtree (graph, not path prefix).
        if folderId != nil {
            guard let folderItemIDs, folderItemIDs.contains(item.id) else { return false }
        }
        // Kind.
        switch kind {
        case .all:     break
        case .notes:    if item.kind != .note    { return false }
        case .extracts: if item.kind != .extract { return false }
        }
        // Quality (empty set = any). Items with no quality are excluded when a level is required.
        if !qualities.isEmpty {
            guard let q = item.quality, qualities.contains(q) else { return false }
        }
        // Date range over the SPEC sort key (year*10000 + month*100 + day), matching the item's own dates, or
        // its sent-with date as well when asked. Each value is tested on
        // its own — both bounds must hold for the SAME value, so own 1950 + sent 1970 never matches
        // 1960–1965. Undated items are excluded whenever any bound is set.
        if !dateRange.isUnbounded, matchingDateRoles(item).isEmpty { return false }
        // Match whole tags case-insensitively, as the saved Advanced Search rules do.
        if !tags.isEmpty {
            let itemTags = Set(item.managedTags.map { $0.lowercased() })
            let wanted = Set(tags.map { $0.lowercased() })
            switch tagCombine {
            case .all: if !wanted.isSubset(of: itemTags)   { return false }
            case .any: if wanted.isDisjoint(with: itemTags) { return false }
            }
        }
        // Title substring (durable keyword; case-insensitive).
        let q = searchText.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, item.title.range(of: q, options: .caseInsensitive) == nil { return false }
        return true
    }

    public init(searchText: String = "", tags: [String] = [], tagCombine: TagCombine = .all,
                kind: KindFilter = .all, qualities: Set<Int> = [], dateFrom: Int? = nil, dateTo: Int? = nil,
                folderId: UUID? = nil, roundup: Bool? = nil, dateRangeRole: DateRoleChoice? = .own) {
        self.searchText = searchText
        self.tags = tags
        self.tagCombine = tagCombine
        self.kind = kind
        self.qualities = qualities
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.folderId = folderId
        self.roundup = roundup
        self.dateRangeRole = dateRangeRole
    }
}

extension NotesFilter {
    /// Tolerant decode: every key is optional-with-default, so a smart folder persisted by an older
    /// build (before a field existed) still decodes rather than throwing.
    /// The synthesized `encode(to:)` is unchanged. Mirrors
    /// `LibraryFilter.init(from:)` (`Core/LibraryFilter.swift:80-91`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            searchText:  try c.decodeIfPresent(String.self,      forKey: .searchText)  ?? "",
            tags:        try c.decodeIfPresent([String].self,    forKey: .tags)        ?? [],
            tagCombine:  try c.decodeIfPresent(TagCombine.self,  forKey: .tagCombine)  ?? .all,
            kind:        try c.decodeIfPresent(KindFilter.self,  forKey: .kind)        ?? .all,
            qualities:   try c.decodeIfPresent(Set<Int>.self,    forKey: .qualities)   ?? [],
            dateFrom:    try c.decodeIfPresent(Int.self,         forKey: .dateFrom),
            dateTo:      try c.decodeIfPresent(Int.self,         forKey: .dateTo),
            folderId:    try c.decodeIfPresent(UUID.self,        forKey: .folderId),
            roundup:     try c.decodeIfPresent(Bool.self,        forKey: .roundup),
            // Absent in a filter saved before the role existed: nil, which tests either date as it did then.
            dateRangeRole: try c.decodeIfPresent(DateRoleChoice.self, forKey: .dateRangeRole)
        )
    }
}
