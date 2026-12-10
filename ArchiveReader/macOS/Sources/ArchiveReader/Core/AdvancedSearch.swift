import Foundation
import ArchiveCore

// MARK: - Advanced Search (W40.reader-advanced-search)
//
// `RuleCombine`, `RuleOperator`, `DateRoleChoice` and the text and date parsing are ArchiveCore's
// (`Search/AdvancedSearchRules.swift`), shared with Notes' Advanced Search (W40.notes-advanced-search).
//
// Finder-style rules: "all" or "any of the following rules", each row a field, an operator and a value, and a
// row may be a group with its own all/any. This is what a smart folder stores. Pure and UI-free: the text rules
// are answered by the content index (`ftsExpression`), whose hits the caller passes in as `RuleContext`; every
// other rule is an in-memory test of the file. Display/filter only — never drives a write.
//
// A rule with no value yet (an empty text box, no tags picked) is inactive and is skipped, so the starter rows
// change nothing until they are filled in. "has none of these tags" exists here only: the filter bar keeps its
// no-NOT rule (owner, 2026-11-04).

enum RuleField: String, Codable, Sendable, CaseIterable {
    /// OCR text, file name, classification and processing header ("Any text").
    case text
    /// The OCR body and, for legacy roots, the document's searchable item fields.
    case ocrText
    case catalogueFields
    /// The file name, as a substring (like the filter bar's name box), not through the index.
    case fileName
    case tags
    case quality
    case readState
    /// The file's kind: PDF or an image format (`ArchiveFile.fileType`), so a search can leave out the JPEGs
    /// (W40.reader-search-filetype). Not the Box/Folder item type, which is a tag.
    case fileType
    case date
    case folder
    case needsAttention
    case ambiguousDate
    case poorOCR
    case flagged
    /// Tagged both Read and Unread (W49.reader-ux-gaps-small), so the health filter can be saved.
    case bothReadStates
    /// A container facet's value (W47.ct-reader-facet-rules): `SearchRule.containerFacet` and `text`, compared by
    /// `ContainerFacet.key` against the model's `ContainerCatalog` through `RuleContext.containers`.
    case container
    /// A nested list of rules with its own all/any (`SearchRule.combine`, `children`).
    case group

    var isText: Bool { self == .text || self == .ocrText }

    /// What a row's `text` holds for this field; a field change to another kind clears it, so OCR words never
    /// become a folder path or a date.
    var textKind: Int {
        switch self {
        case .text, .ocrText, .catalogueFields, .fileName: return 0
        case .folder: return 1
        case .date: return 2
        case .container: return 4
        default: return 3
        }
    }

    /// The operators a row for this field offers, the first being the default.
    var operators: [RuleOperator] {
        switch self {
        case .catalogueFields: return [.allWords, .phrase, .anyWords]
        case .text, .ocrText: return [.allWords, .phrase, .anyWords, .noWords]
        case .fileName: return [.contains, .doesNotContain, .beginsWith, .endsWith]
        case .tags: return [.hasAll, .hasAny, .hasNone]
        case .quality, .readState, .fileType, .folder, .container: return [.is, .isNot]
        case .date: return [.between, .after, .before, .undated]
        case .needsAttention, .ambiguousDate, .poorOCR, .flagged, .bothReadStates: return [.is, .isNot]
        case .group: return [.is]
        }
    }
}

/// One row. Which value fields it reads depends on `field`; the others keep their defaults, so a row whose field
/// is changed in the form keeps nothing stale that matters.
struct SearchRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var field: RuleField
    var op: RuleOperator
    /// Words or phrase (text fields), the name text (file name), the folder path, the "from" or only date.
    var text: String = ""
    /// An all-words OCR rule can retry with nearby spellings when its literal query is empty.
    var allowSimilarSpellings = false
    /// The "to" date of `between`.
    var text2: String = ""
    var tags: [String] = []
    /// Quality levels (`QualityLevels.all`); 0 stands for "no quality tag".
    var qualities: Set<Int> = []
    var read: ReadFilter = .unread
    /// A file-type row's kind, one of `AdvancedSearch.fileTypeChoices`.
    var fileType: String = "PDF"
    /// Which date a date row tests. A new row tests the document's own date (W40.suite-date-design: Date means the
    /// own date; the sent-with date is searched on its own). A row saved without the key keeps `either`, what it
    /// meant when saved; every row written since W37 carries the key.
    var dateRole: DateRoleChoice = .own
    /// A container row's facet; its value is `text`.
    var containerFacet: ContainerFacet = .container
    /// A group row's own all/any and rules.
    var combine: RuleCombine = .all
    var children: [SearchRule] = []

    // Populated only on the prepared copy used to scan many rows. Saved rules keep their input text.
    fileprivate var preparedDateBounds: DateRangeFilter?

    private enum CodingKeys: String, CodingKey {
        case id, field, op, text, allowSimilarSpellings, text2, tags, qualities, read, fileType
        case dateRole, containerFacet, combine, children
    }

    init(field: RuleField, op: RuleOperator? = nil) {
        self.field = field
        self.op = op ?? field.operators[0]
    }

    /// Every key but the field is optional on decode, so a rule saved before a value field existed still loads
    /// (a smart folder that fails to decode would be lost from the store on its next save).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        field = try c.decode(RuleField.self, forKey: .field)
        op = try c.decodeIfPresent(RuleOperator.self, forKey: .op) ?? field.operators[0]
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        allowSimilarSpellings = try c.decodeIfPresent(Bool.self, forKey: .allowSimilarSpellings) ?? false
        text2 = try c.decodeIfPresent(String.self, forKey: .text2) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        // A row saved when the form offered 4 and 5 still loads; those levels match nothing, so they are dropped
        // (W40.reader-quality-levels).
        qualities = (try c.decodeIfPresent(Set<Int>.self, forKey: .qualities) ?? [])
            .filter { $0 == 0 || QualityLevels.all.contains($0) }
        read = try c.decodeIfPresent(ReadFilter.self, forKey: .read) ?? .unread
        fileType = try c.decodeIfPresent(String.self, forKey: .fileType) ?? "PDF"
        dateRole = try c.decodeIfPresent(DateRoleChoice.self, forKey: .dateRole) ?? .either
        containerFacet = try c.decodeIfPresent(ContainerFacet.self, forKey: .containerFacet) ?? .container
        combine = try c.decodeIfPresent(RuleCombine.self, forKey: .combine) ?? .all
        children = try c.decodeIfPresent([SearchRule].self, forKey: .children) ?? []
    }

    static func group(_ combine: RuleCombine, _ children: [SearchRule]) -> SearchRule {
        var r = SearchRule(field: .group); r.combine = combine; r.children = children
        return r
    }

    /// Facets that every match of this conjunction must satisfy. An Any group's alternatives do not constrain
    /// each other, but an All group inside it can still constrain the choices within that branch.
    static func requiredContainerFacets(in rules: [SearchRule], combine: RuleCombine, excluding id: UUID? = nil)
        -> Set<ContainerCatalog.FacetConstraint> {
        guard combine == .all else { return [] }
        return rules.reduce(into: []) { constraints, rule in
            if rule.id != id { constraints.formUnion(rule.requiredContainerFacets) }
        }
    }

    private var requiredContainerFacets: Set<ContainerCatalog.FacetConstraint> {
        if field == .container, isActive {
            return [.init(containerFacet, text, isExcluded: op == .isNot)]
        }
        guard field == .group else { return [] }
        if combine == .all { return Self.requiredContainerFacets(in: children, combine: .all) }
        // When an Any group is itself required, only facets shared by every active branch are required.
        let active = children.filter(\.isActive)
        guard let first = active.first else { return [] }
        return active.dropFirst().reduce(first.requiredContainerFacets) {
            $0.intersection($1.requiredContainerFacets)
        }
    }

    /// Whether the row has a value to test. An inactive row is skipped (it neither passes nor fails).
    var isActive: Bool {
        switch field {
        case .text, .ocrText, .catalogueFields: return !AdvancedSearch.words(text).isEmpty
        case .fileName, .container: return !text.trimmingCharacters(in: .whitespaces).isEmpty
        case .folder: return !text.isEmpty
        case .tags: return !tags.isEmpty
        case .quality: return !qualities.isEmpty
        case .readState: return read != .all
        case .fileType: return !fileType.isEmpty
        case .date: return op == .undated || dateBounds != nil
        case .needsAttention, .ambiguousDate, .poorOCR, .flagged, .bothReadStates: return true
        case .group: return children.contains(where: \.isActive)
        }
    }

    /// A date rule's inclusive key bounds (`DocumentTags.sortDateKey` space), or nil while a value it needs is
    /// missing or unreadable. A year runs from its first to its last day, a month likewise.
    var dateBounds: DateRangeFilter? { AdvancedSearchText.dateBounds(op: op, from: text, to: text2) }

    var catalogueExpression: String? {
        guard field == .catalogueFields, isActive else { return nil }
        return AdvancedSearch.ftsExpression(op: op, text: text, column: nil)
    }

    var supportsSimilarSpellings: Bool { field == .ocrText && op == .allWords }

    /// The FTS5 expression whose hits a text rule needs, or nil for other rules. For `noWords` it is the files
    /// to leave out (any of the words).
    var ftsExpression: String? { ftsExpression(catalogueMode: false) }

    func ftsExpression(catalogueMode: Bool) -> String? {
        guard field.isText, isActive else { return nil }
        let column: String?
        if catalogueMode {
            column = field == .ocrText ? "body" : "{body classification name processing_header}"
        } else {
            column = field == .ocrText ? ContentIndex.ocrTextColumns : nil
        }
        return AdvancedSearch.ftsExpression(op: op, text: text, column: column)
    }
}

/// What the in-memory test cannot see on the file: the content index's answers.
struct RuleContext: Sendable {
    /// Per text rule id, the paths matching its `ftsExpression`. A text rule missing here (its query has not
    /// returned yet) is skipped like an inactive one. Keyed by the path's bytes, as the library keys rows (S-152).
    var textHits: [UUID: Set<UTF8Key>] = [:]
    var catalogueHits: [UUID: [UTF8Key: [UUID: Data]]] = [:]
    var needsAttention: Set<UTF8Key> = []   // by bytes (S-242)
    var flagged: Set<UTF8Key> = []   // by bytes (S-243)
    /// The listed files' containers, by path's bytes, from the catalog built for the open root. nil while there is none
    /// (not built yet, or built for another root): a container rule is then skipped like a pending text rule.
    var containers: [UTF8Key: ContainerRow]? = nil
}

struct AdvancedSearch: Codable, Equatable, Sendable {
    var combine: RuleCombine = .all
    var rules: [SearchRule] = []

    /// The form's opening rows (owner, 2026-11-04): OCR text, tags and a date, so it reads like sections at
    /// first. Empty, so they match everything until filled in.
    static var starter: AdvancedSearch {
        AdvancedSearch(combine: .all, rules: [SearchRule(field: .ocrText), SearchRule(field: .tags),
                                              SearchRule(field: .date)])
    }

    var isActive: Bool { rules.contains(where: \.isActive) }

    /// Every active text rule, groups included, for the caller to run through the index.
    var textRules: [SearchRule] {
        func walk(_ rules: [SearchRule]) -> [SearchRule] {
            rules.flatMap { $0.field == .group ? walk($0.children) : ($0.ftsExpression == nil ? [] : [$0]) }
        }
        return walk(rules)
    }

    var catalogueRules: [SearchRule] {
        func walk(_ rules: [SearchRule]) -> [SearchRule] {
            rules.flatMap { $0.field == .group ? walk($0.children) : ($0.catalogueExpression == nil ? [] : [$0]) }
        }
        return walk(rules)
    }

    var hasTextRules: Bool { !textRules.isEmpty || !catalogueRules.isEmpty }

    /// Whether an active rule, groups included, tests `field`.
    func uses(_ field: RuleField) -> Bool {
        func walk(_ rules: [SearchRule]) -> Bool {
            rules.contains { $0.isActive && ($0.field == field || ($0.field == .group && walk($0.children))) }
        }
        return walk(rules)
    }

    /// One expression for ranking and snippets: the positive text rules OR-ed. nil when there are none.
    var rankingExpression: String? { rankingExpression(catalogueMode: false) }

    func rankingExpression(catalogueMode: Bool, resolvedExpressions: [UUID: String] = [:]) -> String? {
        let parts = textRules.filter { $0.op != .noWords }.compactMap {
            resolvedExpressions[$0.id] ?? $0.ftsExpression(catalogueMode: catalogueMode)
        }
        guard !parts.isEmpty else { return nil }
        return parts.count == 1 ? parts[0] : parts.map { "(\($0))" }.joined(separator: " OR ")
    }

    func matches(_ file: ArchiveFile, _ context: RuleContext) -> Bool {
        matches(file, context, prepared: false)
    }

    /// The same search ready for a pass over many rows: inactive rows (and groups left with none) taken out
    /// and file-name text trimmed, so `matchesPrepared` parses nothing per row. An inactive row is skipped
    /// either way, so the answer is the same (W40.fix-reader-advanced-many-rules).
    func prepared() -> AdvancedSearch {
        func prune(_ rules: [SearchRule]) -> [SearchRule] {
            rules.compactMap { r in
                guard r.isActive else { return nil }
                var r = r
                if r.field == .group { r.children = prune(r.children) }
                if r.field == .fileName { r.text = r.text.trimmingCharacters(in: .whitespaces) }
                if r.field == .container { r.text = ContainerFacet.key(r.text) }
                if r.field == .date { r.preparedDateBounds = r.dateBounds }
                return r
            }
        }
        return AdvancedSearch(combine: combine, rules: prune(rules))
    }

    /// `matches` for a search from `prepared()`.
    func matchesPrepared(_ file: ArchiveFile, _ context: RuleContext) -> Bool {
        matches(file, context, prepared: true)
    }

    private func matches(_ file: ArchiveFile, _ context: RuleContext, prepared: Bool) -> Bool {
        if file.isCatalogue, !file.catalogueDocuments.isEmpty {
            return file.catalogueDocuments.contains { document in
                Self.evaluate(rules, combine, file, context, document: document, prepared: prepared)
            }
        }
        return Self.evaluate(rules, combine, file, context, document: nil, prepared: prepared)
    }

    private static func evaluate(_ rules: [SearchRule], _ combine: RuleCombine, _ file: ArchiveFile,
                                 _ context: RuleContext, document: ItemFacts?, prepared: Bool) -> Bool {
        var anyTested = false
        for rule in rules {
            guard let result = test(rule, file, context, document: document, prepared: prepared) else { continue }
            anyTested = true
            if combine == .all, !result { return false }
            if combine == .any, result { return true }
        }
        return combine == .all || !anyTested
    }

    /// nil = the rule is skipped (inactive, or its index answer has not arrived).
    private static func test(_ rule: SearchRule, _ file: ArchiveFile, _ context: RuleContext,
                             document: ItemFacts?, prepared: Bool) -> Bool? {
        guard prepared || rule.isActive else { return nil }
        let positive = rule.op != .isNot
        switch rule.field {
        case .text, .ocrText:
            guard let hits = context.textHits[rule.id] else { return nil }
            return rule.op == .noWords ? !hits.contains(UTF8Key(file.path)) : hits.contains(UTF8Key(file.path))
        case .catalogueFields:
            guard let resolved = try? document?.document.get() else { return false }
            let digest = context.catalogueHits[rule.id]?[UTF8Key(file.path)]?[resolved.document.id]
            return digest == resolved.owner.revision.companionSHA256
        case .fileName:
            let q = prepared ? rule.text : rule.text.trimmingCharacters(in: .whitespaces)
            let opts: String.CompareOptions = [.caseInsensitive]   // as the filter bar's name box
            switch rule.op {
            case .doesNotContain: return file.name.range(of: q, options: opts) == nil
            case .beginsWith: return file.name.range(of: q, options: opts.union(.anchored)) != nil
            case .endsWith: return file.name.range(of: q, options: opts.union([.anchored, .backwards])) != nil
            default: return file.name.range(of: q, options: opts) != nil
            }
        case .tags:
            let hasSubject: (String) -> Bool
            if file.isCatalogue {
                guard let subjects = ReaderCatalogueFacets.document(document)?.subjects else { return false }
                let keys = Set((subjects.readerValue ?? []).map(tagKey))
                hasSubject = { keys.contains(tagKey($0)) }
            } else {
                hasSubject = file.hasSubject
            }
            switch rule.op {
            case .hasAny: return rule.tags.contains(where: hasSubject)
            case .hasNone: return !rule.tags.contains(where: hasSubject)
            default: return rule.tags.allSatisfy(hasSubject)
            }
        case .quality:
            if file.isCatalogue, file.catalogueFileFields?.quality == nil { return false }
            return rule.qualities.contains(file.quality ?? 0) == positive
        case .readState:
            if file.isCatalogue,
               file.readState == nil, file.catalogueFileFields?.readState?.readerIsCleared != true { return false }
            let state: Bool
            switch rule.read {
            case .all: return nil
            case .read: state = file.readState == .read
            case .unread: state = file.readState == .unread
            case .noReadState: state = file.readState == nil
            }
            return state == positive
        case .fileType:
            return (Self.fileTypeChoice(file.fileType) == rule.fileType) == positive
        case .date:
            let tags: DocumentTags
            if file.isCatalogue {
                guard let fields = ReaderCatalogueFacets.document(document) else { return false }
                if rule.op == .undated, !ReaderCatalogueFacets.hasAssessedDate(fields, roles: rule.dateRole.roles) {
                    return false
                }
                tags = ReaderCatalogueFacets.tags(file: nil, document: document)
            } else {
                tags = file.tags
            }
            let roles = rule.dateRole.roles
            if rule.op == .undated {
                return !roles.contains { $0 == .own ? tags.ownSortDate != nil : tags.sentWith != nil }
            }
            guard let range = prepared ? rule.preparedDateBounds : rule.dateBounds else { return nil }
            return roles.contains { tags.matches($0, in: range) }
        case .folder:
            let dir = rule.text.hasSuffix("/") ? String(rule.text.dropLast()) : rule.text
            return (file.path == dir || file.path.hasPrefix(dir + "/")) == positive
        case .needsAttention: return context.needsAttention.contains(UTF8Key(file.path)) == positive
        case .ambiguousDate:
            if file.isCatalogue, ReaderCatalogueFacets.document(document) == nil { return false }
            return file.dateIsAmbiguous == positive
        case .poorOCR:
            if file.isCatalogue {
                guard let value = file.catalogueFileFields?.ocrPoor?.readerValue else { return false }
                return value == positive
            }
            return file.tags.hasPoorOCR == positive
        case .bothReadStates: return file.hasBothReadStates == positive
        case .flagged:
            if file.isCatalogue {
                guard let flag = file.catalogueFlag else { return false }
                return flag == positive
            }
            return context.flagged.contains(UTF8Key(file.path)) == positive
        case .container:
            guard let containers = context.containers else { return nil }
            let key = prepared ? rule.text : ContainerFacet.key(rule.text)
            return (containers[UTF8Key(file.path)]?.facetKeys[rule.containerFacet] == key) == positive
        case .group: return evaluate(rule.children, rule.combine, file, context, document: document, prepared: prepared)
        }
    }

    /// The kinds a file-type row offers. The library labels a file by its extension in capitals ("PDF", "JPG"),
    /// so spellings of one format are folded together by `fileTypeChoice`.
    static let fileTypeChoices = ["PDF", "JPEG", "PNG", "TIFF", "HEIC", "GIF", "BMP"]

    /// The choice a file's `fileType` label falls under: JPG is JPEG, TIF is TIFF, HEIF is HEIC; any other label
    /// is itself, so it matches no choice and passes every "is not".
    static func fileTypeChoice(_ label: String) -> String {
        switch label.uppercased() {
        case "JPG", "JPE": return "JPEG"
        case "TIF": return "TIFF"
        case "HEIF": return "HEIC"
        case let other: return other
        }
    }

    // MARK: Text and dates (shared with Notes: ArchiveCore `AdvancedSearchText`)

    static func words(_ text: String) -> [String] { AdvancedSearchText.words(text) }

    static func ftsExpression(op: RuleOperator, text: String, column: String?) -> String? {
        AdvancedSearchText.ftsExpression(op: op, text: text, column: column)
    }

    static func dateKeys(_ text: String) -> (lower: Int, upper: Int)? { AdvancedSearchText.dateKeys(text) }
}

extension Array where Element == SearchRule {
    /// The form's + and group buttons: a new OCR text row (or a group holding one) after the row `id`, or at the
    /// end when there is none. There is no limit on how many. Returns the new row's id, to scroll to it.
    @discardableResult
    mutating func insertRule(after id: UUID?, group: Bool = false) -> UUID {
        let new = group ? SearchRule.group(.any, [SearchRule(field: .ocrText)]) : SearchRule(field: .ocrText)
        let i = id.flatMap { id in firstIndex { $0.id == id } }.map { $0 + 1 } ?? endIndex
        insert(new, at: i)
        return new.id
    }
}

// MARK: - From the filter bar

extension AdvancedSearch {
    /// The rules that say what a filter-bar state and Find query say, for saving it as a smart folder. The Find
    /// box's own rule is kept: its last word matches as a prefix when longer than two characters.
    init(filter f: LibraryFilter, fullTextQuery: String, catalogueMode: Bool = false) {
        var rules: [SearchRule] = []
        let findWords = AdvancedSearch.words(fullTextQuery)
        if !findWords.isEmpty {
            var r = SearchRule(field: .ocrText, op: .allWords)   // the box searches the OCR text alone
            r.allowSimilarSpellings = true
            var ws = findWords
            if let last = ws.last, last.count > 2, !last.hasSuffix("*") { ws[ws.count - 1] = last + "*" }
            r.text = ws.joined(separator: " ")
            rules.append(r)
        }
        if let p = f.pathPrefix, !p.isEmpty {
            var r = SearchRule(field: .folder); r.text = p; rules.append(r)
        }
        if !f.subjects.isEmpty {
            var r = SearchRule(field: .tags, op: .hasAll)
            r.tags = f.subjects.sorted(); rules.append(r)
        }
        if !f.qualities.isEmpty {
            var r = SearchRule(field: .quality); r.qualities = f.qualities; rules.append(r)
        }
        if f.read != .all {
            var r = SearchRule(field: .readState); r.read = f.read; rules.append(r)
        }
        if f.dateRange != nil {
            var r = SearchRule(field: .date, op: .between)
            r.text = LibraryFilter.yearText(f.dateFromYear)
            r.text2 = LibraryFilter.yearText(f.dateToYear)
            r.dateRole = f.dateRangeRoles
            rules.append(r)
        }
        let name = f.searchText.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            var r = SearchRule(field: .fileName); r.text = name; rules.append(r)
        }
        if f.needsAttentionOnly { rules.append(SearchRule(field: .needsAttention)) }
        if f.ambiguousDatesOnly { rules.append(SearchRule(field: .ambiguousDate)) }
        if f.bothReadStatesOnly { rules.append(SearchRule(field: .bothReadStates)) }
        if f.poorOCROnly {
            if catalogueMode {
                rules.append(SearchRule(field: .poorOCR))
            } else {
                var rule = SearchRule(field: .tags, op: .hasAll)
                rule.tags = [DocumentTags.poorOCRTag]
                rules.append(rule)
            }
        }
        for (facet, value) in f.activeContainerFacets {
            var r = SearchRule(field: .container); r.containerFacet = facet; r.text = value; rules.append(r)
        }
        self.init(combine: .all, rules: rules)
    }

    /// `self` narrowed by `more`: both must match. Flat when `self` is "all", else `self` becomes a group.
    func narrowed(by more: AdvancedSearch) -> AdvancedSearch {
        guard more.isActive else { return self }
        guard isActive else { return more }
        let mine = combine == .all ? rules : [SearchRule.group(combine, rules)]
        let theirs = more.combine == .all ? more.rules : [SearchRule.group(more.combine, more.rules)]
        return AdvancedSearch(combine: .all, rules: mine + theirs)
    }

    /// The rules with every folder rule outside `rootPath` dropped (groups included), and whether any was.
    func droppingFolders(outside rootPath: String?) -> (search: AdvancedSearch, dropped: Bool) {
        droppingFolders(outside: rootPath.map { [$0] } ?? [])
    }

    func droppingFolders(outside rootPaths: [String]) -> (search: AdvancedSearch, dropped: Bool) {
        var dropped = false
        func clean(_ rules: [SearchRule]) -> [SearchRule] {
            rules.compactMap { r in
                if r.field == .group { var g = r; g.children = clean(r.children); return g }
                guard r.field == .folder, !r.text.isEmpty,
                      !rootPaths.contains(where: { NavigationModel.sanitizedPathPrefix(r.text, against: $0) != nil }) else { return r }
                dropped = true
                return nil
            }
        }
        return (AdvancedSearch(combine: combine, rules: clean(rules)), dropped)
    }
}
