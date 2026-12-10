import Foundation

extension NavigationModel {
    /// FTS5 relevance is calibrated against each SQLite corpus. Interleave the ordered results
    /// so root order breaks ties without treating scores from different databases as comparable.
    func workspaceRankedSearch(
        snippetLimit: Int,
        _ query: @MainActor (ContentIndexer, Bool, Int) async -> ContentIndex.RankedSearch
    ) async -> ContentIndex.RankedSearch {
        guard hasAdditionalArchives else { return await query(indexer, library.usesCatalogue, snippetLimit) }
        let sources = workspaceRoots.filter { $0.store.root != nil }
        let perRootLimit = (snippetLimit + max(1, sources.count) - 1) / max(1, sources.count)
        var results: [ContentIndex.RankedSearch] = []
        for root in sources {
            guard !Task.isCancelled else { break }
            results.append(await query(root.indexer, root.library.usesCatalogue, perRootLimit))
        }
        var snippets: [UTF8Key: String] = [:]
        for result in results { snippets.merge(result.snippets) { first, _ in first } }
        // Only keep iterators with more hits. An empty or small root adds no work to the long tail.
        var remaining = results.map { $0.paths[...] }
        var paths: [String] = []
        paths.reserveCapacity(remaining.reduce(0) { $0 + $1.count })
        while !remaining.isEmpty {
            remaining = remaining.compactMap { slice in
                guard let first = slice.first else { return nil }
                paths.append(first)
                return slice.count == 1 ? nil : slice.dropFirst()
            }
            if remaining.count == 1 { paths.append(contentsOf: remaining.removeLast()) }
        }
        return ContentIndex.RankedSearch(paths: paths, snippets: snippets,
                                        approximateBranches: results.flatMap(\.approximateBranches))
    }

    func workspaceIndexValues<Key: Hashable, Value>(for paths: [String],
                                     _ query: @MainActor (ContentIndexer, [String]) async -> [Key: Value]) async -> [Key: Value] {
        guard hasAdditionalArchives else { return await query(indexer, paths) }
        let prefixes = workspaceRoots.compactMap { item in
            item.store.discoveredPathPrefix.map { (ObjectIdentifier(item.store), LibraryIndexPath($0)) }
        }
        let groups = Dictionary(grouping: paths) { path in
            let row = LibraryIndexPath(path)
            return prefixes.first(where: { row.isContained(in: $0.1) })?.0
        }
        var result: [Key: Value] = [:]
        for item in workspaceRoots {
            guard let group = groups[ObjectIdentifier(item.store)], !Task.isCancelled else { continue }
            result.merge(await query(item.indexer, group)) { first, _ in first }
        }
        return result
    }

    func workspaceSnippets(_ query: String, for paths: [String],
                           approximateBranches: [ContentIndex.ApproximateBranch],
                           historicalSpelling: Bool) async -> (snippets: [UTF8Key: String], attempted: Int) {
        guard hasAdditionalArchives else {
            return await indexer.snippets(query, for: paths, bodyOnly: library.usesCatalogue,
                                          approximateBranches: approximateBranches, historicalSpelling: historicalSpelling)
        }
        let values = await workspaceIndexValues(for: paths) { index, group in
            let mode = workspaceRoots.first(where: { $0.indexer === index })?.library.usesCatalogue ?? false
            return await index.snippets(query, for: group, bodyOnly: mode, approximateBranches: approximateBranches,
                                        historicalSpelling: historicalSpelling).snippets
        }
        return (values, paths.count)
    }
}
