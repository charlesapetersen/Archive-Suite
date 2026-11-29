import Foundation

/// A desktop extension can narrow current CLI grants. It cannot establish or persist a grant.
package struct DesktopSelection: Sendable {
    let archivePaths: Set<Data>
    let notesPath: Data?
    let excludePaths: [String]

    package init(archives: [String], notes: String, exclusions: String, readOnly: String) throws {
        let archives = archives.filter { !$0.isEmpty }
        guard readOnly == "true", archives.count <= 64,
              archives.allSatisfy({ $0.hasPrefix("/") }),
              notes.isEmpty || (notes.hasPrefix("/") && notes.hasSuffix(".archivenotes")),
              exclusions.utf8.count <= Wire.requestLimit,
              let paths = try? JSONDecoder().decode([String].self, from: Data(exclusions.utf8)),
              paths.count <= 256 else { throw ReadFailure.invalidRequest }
        for path in paths { _ = try LocalFiles.components(path) }
        archivePaths = Set(archives.map { Data($0.utf8) })
        notesPath = notes.isEmpty ? nil : Data(notes.utf8)
        excludePaths = paths
    }

    func includes(_ grant: Grant) -> Bool {
        let path = Data(grant.input.path.utf8)
        switch grant.input.kind {
        case .archive: return archivePaths.contains(path)
        case .notes: return notesPath == path
        }
    }

    func cachePolicy(for grants: [Grant]) throws -> String {
        let selected = grants.filter(includes).map { $0.id.uuidString }.sorted()
        return Wire.sha(try Wire.encode([selected, excludePaths]))
    }
}
