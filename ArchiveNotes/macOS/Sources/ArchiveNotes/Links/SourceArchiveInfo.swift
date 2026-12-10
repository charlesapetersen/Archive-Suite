import AppKit
import ArchiveCore
import ArchiveNotesCore

/// W47.ct-zotero — what a source block's archive knows about its document: the archival location the chip shows, and
/// the CSL-JSON "Copy for Zotero" puts on the clipboard (`ZoteroExport`, the same export as the Reader's), and what
/// "Add to Zotero" sends to the Zotero on this Mac with the subjects as tags (W47.ct-zotero-tags). It resolves
/// only the exact, already-granted path of a Reader link, as the thumbnail renderer does: a chip never starts a
/// basename walk or asks for a folder. The facts are the linked page's document in the PDF's catalogue record
/// (`CatalogueSourceFacts`, W49.storage-notes-zotero), the same read the Reader's export makes; the note's own front
/// matter is never part of them. Read only; it holds its own short security scope for each read, so it cannot close
/// the visible preview's.
@MainActor
final class SourceArchiveInfo {
    /// Set once by `SourceBlockPreviewState`, which owns the app's root store.
    static var shared: SourceArchiveInfo?

    private let rootStore: ReaderRootStore
    /// The container line by link, for a short while: a chip is rebuilt whenever its note restyles.
    private var lines: [String: (line: String?, at: Date)] = [:]
    static let lineLifetime: TimeInterval = 60

    /// Reads a PDF's embedded catalogue identity; tests pass a fixture reader.
    private let identifyPDF: CatalogueReader.IdentifyPDF

    init(rootStore: ReaderRootStore, identifyPDF: @escaping CatalogueReader.IdentifyPDF = CataloguePDFIdentity.identify) {
        self.rootStore = rootStore
        self.identifyPDF = identifyPDF
    }

    /// The chip's location line ("Hoover Institution Archives · Albert Glotzer Papers · Box 17, Folder 8"); nil when
    /// the source cannot be reached or has no container value.
    func containerLine(for anchor: SourceAnchor) async -> String? {
        guard let link = anchor.link else { return nil }
        if let cached = lines[link], Date().timeIntervalSince(cached.at) < Self.lineLifetime { return cached.line }
        let line = await read(anchor) { pdf, lookup in
            Self.containerLine(lookup.shown(for: pdf).mapValues(\.text))
        } ?? nil
        lines[link] = (line, Date())
        return line
    }

    /// Everything gathered for the source, as a CSL-JSON array; nil when the source cannot be reached.
    func zoteroJSON(for anchor: SourceAnchor) async -> Data? {
        await zoteroSources(for: anchor).map { ZoteroExport.export($0) }
    }

    /// Everything gathered for the source (W47.ct-zotero-tags: Add to Zotero sends it): one item for a page link,
    /// one per document for a link to a whole file that holds several; nil when it cannot be reached.
    func zoteroSources(for anchor: SourceAnchor) async -> [ZoteroSource]? {
        await zoteroSources(for: [anchor]).first ?? nil
    }

    /// One catalogue pass per granted root, even for a folder with links to many split documents.
    /// Preserve input order and leave one nil for every unreadable or ungranted source.
    func zoteroSources(for anchors: [SourceAnchor]) async -> [[ZoteroSource]?] {
        var groups: [URL: [ExportRead]] = [:]
        for (index, anchor) in anchors.enumerated() {
            guard let link = anchor.link, let url = URL(string: link),
                  case .readerReveal(let root, let path, let page, _) = DurableLink(url: url), !path.isEmpty,
                  let rootURL = rootStore.knownRoot(for: root) else { continue }
            groups[rootURL, default: []].append(ExportRead(index: index, link: link, root: root,
                                                           selection: .init(relativePath: path, page: page)))
        }
        let reads = groups, count = anchors.count
        let identify = identifyPDF
        return await Task.detached(priority: .utility) {
            var results = [[ZoteroSource]?](repeating: nil, count: count)
            for (root, links) in reads {
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let canonicalRoot = ReaderRootContainment.canonical(root)
                // Only links whose archive is still the one at this folder (S-170).
                let held = Set(links.map(\.root)).filter { !ReaderRootStore.holdsOtherIdentity(root, guid: $0) }
                CorpusWalker.withDatalessMaterializationDisabled {
                    let available = links.compactMap { link -> (ExportRead, URL)? in
                        guard held.contains(link.root) else { return nil }
                        let file = root.appendingPathComponent(link.selection.relativePath)
                        var isDirectory: ObjCBool = false
                        guard ReaderRootContainment.isContained(file, inCanonicalRoot: canonicalRoot),
                              FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
                              !isDirectory.boolValue else { return nil }
                        return (link, file)
                    }
                    let resolutions = CatalogueSourceFacts.resolve(available.map { $0.0.selection }, grantedRoot: root,
                                                                   inventoryForForeignOwners: true, identifyPDF: identify)
                    let lookup = ContainerLookup(treeRoot: ContainerLookup.treeRoot(forGrantedRoot: root))
                    for ((read, pdf), resolution) in zip(available, resolutions) {
                        results[read.index] = ZoteroSource.gather(resolution, pdf: pdf,
                                                                 container: lookup.shown(for: pdf).mapValues(\.text),
                                                                 link: read.link)
                    }
                }
            }
            return results
        }.value
    }

    private struct ExportRead: Sendable {
        let index: Int
        let link: String
        let root: UUID
        let selection: CatalogueSourceFacts.Selection
    }

    /// Repository, collection and the composed location (`ContainerCSL`'s `archive_location`), joined by ` · `.
    nonisolated static func containerLine(_ shown: [ContainerField: String]) -> String? {
        let location = ContainerCSL(shown: shown).variables["archive_location"]
        let parts = [shown[.repository], shown[.collectionTitle] ?? shown[.collectionNumber], location].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Runs `body` off the main actor on the PDF a Reader link names, inside its granted root, with a container lookup
    /// over the root's tree. Nil when the link is not a Reader link, its root is not granted, or the file is not at
    /// its recorded path.
    private func read<T: Sendable>(_ anchor: SourceAnchor,
                                   _ body: @escaping @Sendable (URL, ContainerLookup) -> T) async -> T? {
        guard let linkString = anchor.link, let linkURL = URL(string: linkString),
              case .readerReveal(let rootGUID, let relativePath, _, _) = DurableLink(url: linkURL),
              let rootURL = rootStore.knownRoot(for: rootGUID) else { return nil }
        let startedScope = rootURL.startAccessingSecurityScopedResource()
        defer { if startedScope { rootURL.stopAccessingSecurityScopedResource() } }
        let fileURL = rootURL.appendingPathComponent(relativePath)
        guard ReaderRootContainment.isContained(fileURL, inCanonicalRoot: ReaderRootContainment.canonical(rootURL))
        else { return nil }
        return await Task.detached(priority: .utility) { () -> T? in
            guard !ReaderRootStore.holdsOtherIdentity(rootURL, guid: rootGUID),
                  FileManager.default.fileExists(atPath: fileURL.standardizedFileURL.path) else { return nil }
            return body(fileURL, ContainerLookup(treeRoot: ContainerLookup.treeRoot(forGrantedRoot: rootURL)))
        }.value
    }
}
