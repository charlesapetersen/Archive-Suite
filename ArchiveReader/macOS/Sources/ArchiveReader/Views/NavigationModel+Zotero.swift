import AppKit
import ArchiveCore
import ArchiveCoreUI
import UniformTypeIdentifiers

// MARK: - Export to Zotero (W47.ct-zotero; `SPEC/containers.md` §Zotero)
//
// Selection ▸ Export to Zotero… saves one CSL-JSON file for the selected documents, with everything gathered for each
// (`ZoteroExport`): the container as the Container column shows it, the date from its tags, the page-2 header's item
// fields and the user’s corrections. The archive is only read; the file is saved where the
// user chooses, outside the archive folder, and Zotero takes it with File ▸ Import. Selection ▸ Add to Zotero sends the
// same items, with the subjects as tags, to the Zotero open on this Mac (W47.ct-zotero-tags). A folder that uses
// catalogue companions exports each PDF's catalogue record instead, through the read Notes makes for a source link
// (`CatalogueSourceFacts`, W49.storage-notes-zotero). A readable record gives one item per document.

extension NavigationModel {
    /// `paths` nil exports the list's selection; the document window passes its open file, and `report` receives each
    /// status line so its own status bar can show it (W49.reader-doc-window-parity).
    func exportToZotero(paths: [String]? = nil, report: ((String) -> Void)? = nil) {
        let files = workspaceActionFiles(paths: paths)
        guard !files.isEmpty else { return }
        guard let gather = zoteroGathererWithLinks(files) else {
            reportZoteroLinkFailure(report)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.zoteroExportName(files.map(\.url))
        panel.message = "Import the file in Zotero with File ▸ Import."
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let protecting = zoteroProtectedFolders(files)
        if let refusal = Self.zoteroDestinationRefusal(destination, protecting: protecting) {
            statusMessage = refusal
            announce(refusal)
            report?(refusal)
            return
        }
        statusMessage = "Exporting \(files.count) document\(files.count == 1 ? "" : "s") for Zotero…"
        report?(statusMessage)
        Task { [weak self] in
            // A file that holds several documents gives one item each (W49.storage-notes-zotero).
            let written: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
                Result { try Self.writeZoteroExport(gather, to: destination, protecting: protecting) }
            }.value
            guard let self else { return }
            switch written {
            case .success(let count):
                self.statusMessage = Self.zoteroExportedMessage(count: count, name: destination.lastPathComponent)
            case .failure(let error):
                self.statusMessage = "Could not save \(destination.lastPathComponent): \(error.localizedDescription)"
            }
            self.announce(self.statusMessage)
            report?(self.statusMessage)
        }
    }

    /// Selection ▸ Add to Zotero (W47.ct-zotero-tags): the same items straight into the Zotero open on this Mac, through
    /// its connector (`ZoteroConnector`), with the subjects as tags, which the CSL-JSON file cannot carry. Zotero saves
    /// them into the library or collection selected in it. Nothing is written on this Mac.
    func addToZotero(paths: [String]? = nil, report: ((String) -> Void)? = nil) {
        let files = workspaceActionFiles(paths: paths)
        guard !files.isEmpty else { return }
        guard let gather = zoteroGathererWithLinks(files) else {
            reportZoteroLinkFailure(report)
            return
        }
        let connector = ZoteroConnector.appConnector()
        let window = NSApp.keyWindow
        statusMessage = "Adding \(files.count) document\(files.count == 1 ? "" : "s") to Zotero…"
        report?(statusMessage)
        Task { [weak self, weak window] in
            let sources = await Task.detached(priority: .userInitiated) { gather() }.value
            let result = await connector.save(sources)
            guard let self else { return }
            self.statusMessage = result.summary
            self.announce(self.statusMessage)
            report?(self.statusMessage)
            ZoteroExportPresentation.show(result, in: window, showSummary: false)
        }
    }

    private func reportZoteroLinkFailure(_ report: ((String) -> Void)?) {
        let message = "Reader could not make a durable link for this selection. Reopen the archive folder and try again."
        statusMessage = message
        announce(message)
        report?(message)
    }

    private struct ZoteroArchiveBatch: Sendable {
        let root: URL
        let target: ArchiveLinkTarget
        let index: JPEGPartnerIndex?
        let usesCatalogue: Bool
        let memory: CatalogueReader.ReadMemory?
        var entries: [(offset: Int, url: URL, source: ZoteroSource)] = []
    }

    func zoteroGathererWithLinks(_ files: [ArchiveFile]) -> (@Sendable () -> [ZoteroSource])? {
        var batches: [ObjectIdentifier: ZoteroArchiveBatch] = [:]
        for (offset, file) in files.enumerated() {
            guard let archive = workspaceArchive(containingPath: file.path), let root = archive.store.root else {
                return nil
            }
            let key = ObjectIdentifier(archive.store)
            if batches[key] == nil {
                guard let target = workspaceResearchLinkTarget(for: archive).target else { return nil }
                batches[key] = ZoteroArchiveBatch(
                    root: root, target: target, index: archive.library.jpegPartnerIndex.flatMap { $0.isClean ? $0 : nil },
                    usesCatalogue: archive.library.usesCatalogue, memory: archive.library.catalogueSnapshot?.memory
                )
            }
            guard let target = batches[key]?.target,
                  let link = ArchiveLinkWriter.durableLink(for: file.url, target: target,
                                                          jpegPartnerIndex: batches[key]?.index) else { return nil }
            let source = ZoteroSource(fileName: file.name, container: Self.zoteroContainer(containerRow(for: file.path)),
                                     link: link.url.absoluteString)
            batches[key]?.entries.append((offset, file.url, source))
        }

        // A catalogue may need one inventory walk per archive. Keep each row's place even when it yields several items.
        let prepared = Array(batches.values)
        let count = files.count
        return {
            CorpusWalker.withDatalessMaterializationDisabled {
                var byFile = [[ZoteroSource]](repeating: [], count: count)
                for batch in prepared {
                    for (entry, sources) in zip(batch.entries, Self.gatherZoteroBatch(batch)) {
                        byFile[entry.offset] = sources
                    }
                }
                return byFile.flatMap { $0 }
            }
        }
    }

    nonisolated private static func gatherZoteroBatch(_ batch: ZoteroArchiveBatch) -> [[ZoteroSource]] {
        let scoped = batch.root.startAccessingSecurityScopedResource()
        defer { if scoped { batch.root.stopAccessingSecurityScopedResource() } }
        let tree = ReaderArchiveLayout(grantedRoot: batch.root).mainRoot
        let urls = batch.entries.map(\.url)
        if batch.usesCatalogue {
            return gatherCatalogueZoteroByFile(batch.entries.map(\.source), urls: urls, tree: tree, root: batch.root,
                                               memory: batch.memory, identifyPDF: CataloguePDFIdentity.identify)
        }
        let sources = batch.entries.map { entry in
            var source = entry.source
            switch CorpusWalker.inspect(entry.url, predicate: { _ in true }) {
            case .tracked(let entry) where !entry.isDataless:
                source.tags = DocumentTags.parse(raw: entry.tagNames, labelNumber: entry.labelNumber)
            case .tracked:
                source.catalogueUnavailable = "the archive file is not downloaded"
            default:
                source.catalogueUnavailable = "the archive file could not be read"
            }
            return source
        }
        return gatherZotero(sources, urls: urls, tree: tree).map { [$0] }
    }

    /// The catalogue's sources for `urls` under the granted `root`: each file's record read again from disk, as
    /// Notes reads a source link, with the container as the list shows it. Read only.
    nonisolated static func gatherCatalogueZotero(_ sources: [ZoteroSource], urls: [URL], tree: URL?, root: URL,
                                                  memory: CatalogueReader.ReadMemory? = nil,
                                                  identifyPDF: @escaping CatalogueReader.IdentifyPDF
                                                      = CataloguePDFIdentity.identify) -> [ZoteroSource] {
        gatherCatalogueZoteroByFile(sources, urls: urls, tree: tree, root: root, memory: memory,
                                   identifyPDF: identifyPDF).flatMap { $0 }
    }

    nonisolated private static func gatherCatalogueZoteroByFile(
        _ sources: [ZoteroSource], urls: [URL], tree: URL?, root: URL, memory: CatalogueReader.ReadMemory?,
        identifyPDF: @escaping CatalogueReader.IdentifyPDF
    ) -> [[ZoteroSource]] {
        let lookup = tree.map(ContainerLookup.init(treeRoot:))
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let rootPath = CorpusWalker.withDatalessMaterializationDisabled { CorpusWalker.discoveredPathPrefix(for: root) }
            ?? root.standardizedFileURL.path
        let relative = urls.map { ReaderCatalogueScan.relativePath(of: $0, under: rootPath) }
        // An explicit export may walk the root once to find a split document's owner.
        var resolved = CatalogueSourceFacts.resolve(relative.compactMap { $0.map { .init(relativePath: $0) } },
                                                    grantedRoot: root, inventoryForForeignOwners: true,
                                                    memory: memory, identifyPDF: identifyPDF).makeIterator()
        return zip(sources, zip(urls, relative)).map { source, file -> [ZoteroSource] in
            let (url, path) = file
            let resolution = path == nil ? .unavailable(.invalid(.root)) : resolved.next() ?? .unavailable(.invalid(.root))
            let container = source.container.isEmpty ? lookup?.shown(for: url).mapValues(\.text) ?? [:] : source.container
            return ZoteroSource.gather(resolution, pdf: url, container: container, link: source.link)
        }
    }

    /// Fills each source from its file: the container (when the catalog had none), page 2's item fields and the user's
    /// item-field values (W40.reader-item-field-edit), read once per folder. Read only.
    nonisolated static func gatherZotero(_ sources: [ZoteroSource], urls: [URL], tree: URL?,
                                         catalogueRoot: URL? = nil,
                                         memory: CatalogueReader.ReadMemory? = nil) -> [ZoteroSource] {
        if let catalogueRoot {
            return gatherCatalogueZotero(sources, urls: urls, tree: tree, root: catalogueRoot, memory: memory)
        }
        let lookup = tree.map(ContainerLookup.init(treeRoot:))
        var corrections: [String: UserItemFields?] = [:]
        return zip(sources, urls).map { source, url -> ZoteroSource in
            var s = source
            guard s.catalogueUnavailable == nil else { return s }
            if s.container.isEmpty, let lookup { s.container = lookup.shown(for: url).mapValues(\.text) }
            s.itemFields = ZoteroSource.headerItemFields(pdf: url)
            let folder = url.deletingLastPathComponent().path
            if corrections[folder] == nil { corrections[folder] = .some(UserItemFields.load(folderOf: url)) }
            s.userItemFields = corrections[folder]??.values(for: url.lastPathComponent) ?? [:]
            return s
        }
    }

    /// The container as the Container column shows it.
    static func zoteroContainer(_ row: ContainerRow?) -> [ContainerField: String] {
        Dictionary(row?.summary.map { ($0.field, $0.text) } ?? [], uniquingKeysWith: { first, _ in first })
    }

    /// The file's name: the document's own for one, else a general one.
    static func zoteroExportName(_ urls: [URL]) -> String {
        urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent + " (Zotero).json" : "Zotero export.json"
    }

    /// The folders an export may not be saved in: the granted folder and its JPEG folder, the sibling of a main or JPEG
    /// folder granted alone, and the folder of every selected file.
    func zoteroProtectedFolders(_ files: [ArchiveFile]) -> [URL] {
        var folders = files.map { $0.url.deletingLastPathComponent() }
        for granted in workspaceRoots.compactMap({ $0.store.root }) {
            folders.append(granted)
            let layout = ReaderArchiveLayout(grantedRoot: granted)
            folders.append(layout.jpegRoot)
            // The main or JPEG folder granted alone: its sibling (never the whole parent, which may be the home folder).
            if layout.needsCommonParentGrant {
                let parent = granted.deletingLastPathComponent()
                folders.append(parent.appendingPathComponent(ReaderArchiveLayout.mainDirectoryName, isDirectory: true))
                folders.append(parent.appendingPathComponent(ReaderArchiveLayout.jpegDirectoryName, isDirectory: true))
            }
        }
        folders.append(contentsOf: archivePrefixes.map { URL(fileURLWithPath: $0, isDirectory: true) })
        return folders
    }

    /// Why the export may not be saved at `destination`: in or under one of `protecting`, the archive's folders, where
    /// saving an export could collide with archive metadata. Nil when the destination is permitted.
    nonisolated static func zoteroDestinationRefusal(_ destination: URL, protecting: [URL]) -> String? {
        // The file does not exist yet, so its folder is the one resolved (a link to the archive is the archive).
        // Compared case-folded: APFS is usually case-insensitive, and refusing one folder too many is safe.
        func resolved(_ url: URL) -> String {
            (CorpusWalker.discoveredPathPrefix(for: url) ?? url.standardizedFileURL.path).lowercased()
        }
        let folder = resolved(destination.deletingLastPathComponent())
        let inside = protecting.contains { protected in
            let root = resolved(protected)
            return folder == root || ReaderArchiveLayout.isContained(path: folder, underRootPath: root)
        }
        return inside ? "Save the Zotero export outside the archive folder." : nil
    }

    /// Opens the destination and checks it again where it really is, then gathers the records and writes them through
    /// that open file, so the file checked is the one written (S-146). A file this export created is removed again
    /// when the write fails.
    nonisolated static func writeZoteroExport(_ gather: () -> [ZoteroSource], to destination: URL,
                                              protecting: [URL]) throws -> Int {
        let file = try ZoteroExportFile(destination, protecting: protecting)
        do {
            let sources = gather()
            try file.publish(ZoteroExport.export(sources))
            return sources.count
        } catch {
            file.discard()
            throw error
        }
    }

    static func zoteroExportedMessage(count: Int, name: String) -> String {
        "Saved \(count) document\(count == 1 ? "" : "s") for Zotero in “\(name)”. In Zotero, choose File ▸ Import."
    }
}
