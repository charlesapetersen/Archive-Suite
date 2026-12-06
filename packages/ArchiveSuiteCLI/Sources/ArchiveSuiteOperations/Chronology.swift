import ArchiveCore
import Foundation

struct ChronologyFilter {
    private let bounds: ClosedRange<Int>?
    private let person: String?
    private let sort: ReadRequest.Sort

    init(_ options: ReadRequest.Chronology) throws {
        let from = try options.dateFrom.map(Self.dateExtent)
        let to = try options.dateTo.map(Self.dateExtent)
        let lower = from?.lowerBound ?? Int.min
        let upper = to?.upperBound ?? Int.max
        guard lower <= upper else { throw ReadFailure.invalidRequest }
        bounds = from == nil && to == nil ? nil : lower...upper
        person = try options.person.map(Self.filterText)
        sort = options.sort
    }

    static func filterText(_ raw: String) throws -> String {
        let value = try Wire.query(raw)
        guard !value.isEmpty else { throw ReadFailure.invalidRequest }
        return value
    }

    static func dateExtent(_ raw: String) throws -> ClosedRange<Int> {
        guard let extent = AdvancedSearchText.dateKeys(try Wire.query(raw)) else { throw ReadFailure.invalidRequest }
        return extent.lower...extent.upper
    }

    static func matchesTag(_ tag: String?, in tags: [String]) -> Bool {
        guard let tag else { return true }
        return tags.contains { $0.compare(tag, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    func matches(date: String?, people: [String], exactDate: ClosedRange<Int>? = nil) -> Bool {
        if bounds != nil || exactDate != nil {
            guard let date, let extent = AdvancedSearchText.dateKeys(date) else { return false }
            let range = extent.lower...extent.upper
            if let bounds, !bounds.overlaps(range) { return false }
            if let exactDate, !exactDate.overlaps(range) { return false }
        }
        guard let person else { return true }
        return people.contains { $0.range(of: person, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    func ordered(_ hits: [SearchIndex.Hit], date: (String) -> Int?) -> [SearchIndex.Hit] {
        guard sort != .relevance else { return hits }
        return hits.map { ($0, date($0.ref)) }.sorted { lhs, rhs in
            switch (lhs.1, rhs.1) {
            case let (a?, b?) where a != b: return sort == .dateAsc ? a < b : a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.0.ref < rhs.0.ref
            }
        }.map(\.0)
    }

    var binding: [String] {
        [bounds.map { String($0.lowerBound) } ?? "", bounds.map { String($0.upperBound) } ?? "",
         person ?? "", sort.rawValue]
    }
}
