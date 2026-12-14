import AppKit
import ArchiveCore
import PDFKit

extension NavigationModel {
    func researchExportFiles(paths: [String]? = nil, currentList: Bool) -> [ArchiveFile] {
        // displayed is the final sorted result, after Smart Folder scope and the filter bar.
        if currentList { return displayed }
        return workspaceActionFiles(paths: paths)
    }

    func exportResearch(_ format: ResearchExportFormat, paths: [String]? = nil, currentList: Bool = false,
                        report: ((String) -> Void)? = nil) {
        let files = researchExportFiles(paths: paths, currentList: currentList)
        guard !files.isEmpty else { return }
        let gather: @Sendable () throws -> [ResearchExportRow]
        do {
            gather = try researchExportGatherer(files, format: format)
        } catch {
            reportResearchStatus(error.localizedDescription, report: report)
            return
        }

        let protection = SegmentExportDestination.Protection(folders: Array(Set(zoteroProtectedFolders(files))))
        let baseName = format.isFindingAid ? "Finding Aid" : "Archive References"
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        let scope = currentList ? "the current list" : "the selection"
        panel.message = "Choose a folder outside the archive for \(baseName).\(format.rawValue) from \(scope)."
        panel.prompt = "Export"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        reportResearchStatus("Exporting \(files.count) \(files.count == 1 ? "file" : "files")…", report: report)
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let rows = try gather()
                    let output = try SegmentExportDestination.publishMetadata(
                        ResearchExport.render(rows, as: format), parent: destination, baseName: baseName,
                        extension: format.rawValue, protection: protection
                    )
                    return (rows.count, output.lastPathComponent)
                }
            }.value
            switch result {
            case .success(let (count, name)):
                self?.reportResearchStatus("Exported \(count) \(count == 1 ? "record" : "records") to “\(name)”.",
                                           report: report)
            case .failure(let error):
                self?.reportResearchStatus("Could not save the export. \(error.localizedDescription)", report: report)
            }
        }
    }

    private struct ResearchExportBatch: Sendable {
        let root: URL
        let tree: URL
        let catalogue: Bool
        let memory: CatalogueReader.ReadMemory?
        let target: ArchiveLinkTarget?
        let index: JPEGPartnerIndex?
        var entries: [(offset: Int, file: ArchiveFile, source: ZoteroSource)] = []
    }

    /// A catalogue export may walk an archive to find a split document's owner. Gather once per archive.
    func researchExportGatherer(_ files: [ArchiveFile], format: ResearchExportFormat)
        throws -> @Sendable () throws -> [ResearchExportRow] {
        var batches: [ObjectIdentifier: ResearchExportBatch] = [:]
        for (offset, file) in files.enumerated() {
            guard let archive = workspaceArchive(containingPath: file.path), let root = archive.store.root else {
                throw ResearchExportFailure.refusal("An archive for this export is no longer open. Reopen it and try again.")
            }
            let key = ObjectIdentifier(archive.store)
            if batches[key] == nil {
                let context = workspaceResearchLinkTarget(for: archive, requiringJPEGScan: true)
                if format.isFindingAid, let refusal = context.refusal { throw ResearchExportFailure.refusal(refusal) }
                batches[key] = ResearchExportBatch(
                    root: root, tree: ReaderArchiveLayout(grantedRoot: root).mainRoot,
                    catalogue: archive.library.usesCatalogue, memory: archive.library.catalogueSnapshot?.memory,
                    target: context.target, index: archive.library.jpegPartnerIndex
                )
            }
            let source = ZoteroSource(fileName: file.name, tags: file.tags,
                                      container: Self.zoteroContainer(containerRow(for: file.path)))
            batches[key]?.entries.append((offset, file, source))
        }
        let prepared = Array(batches.values)
        let count = files.count
        return {
            // Restore list order while keeping all logical documents from each file together.
            var byFile = [[ResearchExportRow]](repeating: [], count: count)
            for batch in prepared {
                let rows = try Self.gatherResearchRowsByFile(
                    batch.entries.map(\.file), sources: batch.entries.map(\.source), root: batch.root, tree: batch.tree,
                    catalogue: batch.catalogue, memory: batch.memory, target: batch.target, index: batch.index, format: format
                )
                for (entry, records) in zip(batch.entries, rows) { byFile[entry.offset] = records }
            }
            return byFile.flatMap { $0 }
        }
    }

    /// Reads metadata off the UI thread without materializing offline cloud documents.
    nonisolated static func gatherResearchRowsByFile(
        _ files: [ArchiveFile], sources: [ZoteroSource], root: URL, tree: URL?, catalogue: Bool,
        memory: CatalogueReader.ReadMemory? = nil, target: ArchiveLinkTarget?, index: JPEGPartnerIndex?,
        format: ResearchExportFormat
    ) throws -> [[ResearchExportRow]] {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        return try CorpusWalker.withDatalessMaterializationDisabled {
            let lookup = tree.map(ContainerLookup.init(treeRoot:))
            let rootPath = CorpusWalker.discoveredPathPrefix(for: root) ?? root.path
            let relative = files.map { ReaderCatalogueScan.relativePath(of: $0.url, under: rootPath) }
            var resolutions = (catalogue ? CatalogueSourceFacts.resolve(
                relative.compactMap { $0.map { CatalogueSourceFacts.Selection(relativePath: $0) } },
                grantedRoot: root, inventoryForForeignOwners: true, memory: memory
            ) : []).makeIterator()
            let legacy = catalogue ? [] : gatherZotero(sources, urls: files.map(\.url), tree: tree)
            return try files.indices.map { offset -> [ResearchExportRow] in
                let file = files[offset]
                func archiveURL(page: Int?) throws -> String? {
                    let url = target.flatMap { target in
                        index.flatMap { ArchiveLinkWriter.durableLink(for: file.url, page: page, target: target,
                                                                      jpegPartnerIndex: $0) }
                    }?.url.absoluteString
                    if url == nil, format.isFindingAid { throw ResearchExportFailure.archiveLink }
                    return url
                }
                var source = sources[offset]
                let resolution = relative[offset] == nil ? nil : resolutions.next()
                if case .catalogue(let facts) = resolution, !facts.isEmpty {
                    if source.container.isEmpty { source.container = lookup?.shown(for: file.url).mapValues(\.text) ?? [:] }
                    let record = (try? facts.first?.file.get())?.pair.record
                    let counts = Dictionary(grouping: record?.pages ?? [], by: \.documentID).mapValues(\.count)
                    return try facts.map { fact in
                        let page = facts.count > 1 ? fact.page.map { $0.physicalIndex + 1 } : nil
                        let source = try ZoteroSource(fileName: file.name, facts: fact, container: source.container,
                                                      link: archiveURL(page: page))
                        let count = fact.page.flatMap { counts[$0.documentID] }
                        return ResearchExportRow(source: source, pageCount: count, readState: file.readState,
                                                 quality: file.quality, occurrencePath: file.path)
                    }
                }
                if catalogue {
                    let shown = source.container.isEmpty ? lookup?.shown(for: file.url).mapValues(\.text) ?? [:] : source.container
                    source = ZoteroSource.gather(resolution ?? .unavailable(.invalid(.root)), pdf: file.url,
                                                 container: shown).first ?? source
                } else {
                    source = legacy[offset]
                }
                source.link = try archiveURL(page: nil)
                let count = format.isFindingAid ? Self.researchPDFPageCount(file) : nil
                return [ResearchExportRow(source: source, pageCount: count, readState: file.readState,
                                                 quality: file.quality, occurrencePath: file.path)]
            }
        }
    }

    nonisolated private static func researchPDFPageCount(_ file: ArchiveFile) -> Int? {
        guard !file.isDataless, file.url.pathExtension.lowercased() == "pdf",
              let pdf = PDFDocument(url: file.url), !pdf.isLocked, pdf.pageCount > 0 else { return nil }
        return pdf.pageCount
    }

    func copyArchivalLocation(paths: [String]? = nil, pasteboard: NSPasteboard = .general,
                              report: ((String) -> Void)? = nil) {
        let files = workspaceActionFiles(paths: paths)
        var lookups: [ObjectIdentifier: ContainerLookup] = [:]
        var seen = Set<String>()
        let locations = files.compactMap { file -> String? in
            guard let store = archiveStore(containingPath: file.path), let root = store.root else { return nil }
            let fields: [ContainerField: String]
            if let row = containerRow(for: file.path) {
                fields = Self.zoteroContainer(row)
            } else {
                let key = ObjectIdentifier(store)
                let lookup = lookups[key] ?? ContainerLookup(treeRoot: ReaderArchiveLayout(grantedRoot: root).mainRoot)
                lookups[key] = lookup
                fields = lookup.shown(for: file.url).mapValues(\.text)
            }
            let text = ResearchExport.archivalLocation(fields)
            return !text.isEmpty && seen.insert(text).inserted ? text : nil
        }
        guard !locations.isEmpty else {
            reportResearchStatus("No archival location is recorded for the selection.", report: report)
            return
        }
        pasteboard.clearContents()
        let copied = pasteboard.setString(locations.joined(separator: "\n"), forType: .string)
        reportResearchStatus(copied ? "Copied archival location." : "Could not copy the archival location.", report: report)
    }

    func newNoteInArchiveNotes(paths: [String]? = nil, report: ((String) -> Void)? = nil) {
        let context = notesSourceLink(paths: paths)
        guard let source = context.link else {
            if let refusal = context.refusal { reportResearchStatus(refusal, report: report) }
            return
        }
        let bundleID = "com.archivelabapp.notebook"
        // Prefer the running copy: it owns the library the user has open, even when a second
        // Archive Notes installation is registered with Launch Services.
        let runningNotes = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated && $0.activationPolicy == .regular }
        guard let notes = runningNotes?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            reportResearchStatus("Archive Notes could not be found. Install it, then try again.", report: report)
            return
        }
        // A website can open a custom URL but cannot set this private, per-request pasteboard.
        // Notes consumes it once. The general pasteboard is untouched.
        let token = UUID()
        let url = NotesHandoff.newNoteURL(token: token)
        let ticket = NSPasteboard(name: .init(NotesHandoff.pasteboardName(token: token)))
        ticket.prepareForNewContents(with: .currentHostOnly)
        guard ticket.setString(source.url.absoluteString, forType: .string) else {
            ticket.releaseGlobally()
            reportResearchStatus("Could not send the source to Archive Notes.", report: report)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { ticket.releaseGlobally() }
        Task { [weak self] in
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: notes, configuration: .init())
            } catch {
                ticket.releaseGlobally()
                self?.reportResearchStatus("Could not open Archive Notes. \(error.localizedDescription)", report: report)
            }
        }
    }

    func notesSourceLink(paths: [String]? = nil) -> (link: DurableLink?, refusal: String?) {
        let files = workspaceActionFiles(paths: paths)
        guard files.count == 1, let file = files.first else { return (nil, nil) }
        let wrongArchive = "This document belongs to a different archive."
        guard let archive = workspaceArchive(containingPath: file.path) else { return (nil, wrongArchive) }
        let context = workspaceResearchLinkTarget(for: archive, requiringJPEGScan: true)
        guard let target = context.target else { return (nil, context.refusal) }
        guard let source = ArchiveLinkWriter.durableLink(for: file.url, target: target,
                                                        jpegPartnerIndex: archive.library.jpegPartnerIndex) else {
            return (nil, wrongArchive)
        }
        return (source, nil)
    }

    func workspaceResearchLinkTarget(for archive: WorkspaceArchive, requiringJPEGScan: Bool = false)
        -> (target: ArchiveLinkTarget?, refusal: String?) {
        let store = archive.store
        let context = researchLinkTarget(for: store, requiringJPEGScanIn: requiringJPEGScan ? archive.library : nil)
        if let marker = context.target?.marker,
           workspaceRoots.contains(where: { item in
               guard item.store !== store, let root = item.store.root else { return false }
               return RootMarkerState.reading(root).durableMarker?.guid == marker.guid
           }) {
            return (nil, "More than one open folder has this archive’s identity. Close one copy and try again.")
        }
        return context
    }

    /// These commands read an existing identity. Choosing the archive folder is the normal way to establish it.
    private func researchLinkTarget(for store: RootFolderStore, requiringJPEGScanIn archive: ArchiveLibrary?)
        -> (target: ArchiveLinkTarget?, refusal: String?) {
        guard let root = store.root, let rootPath = store.discoveredPathPrefix else {
            return (nil, "Choose an archive folder first.")
        }
        let markerState = RootMarkerState.reading(root)
        guard let marker = markerState.durableMarker else {
            return (nil, markerState.degradation?.message
                ?? "Choose the archive folder again to set up durable archive links.")
        }
        if let archive, archive.jpegPartnerScanStatus != .ready || archive.jpegPartnerIndex?.isClean != true {
            return (nil, jpegPartnerUnavailableMessage(for: archive))
        }
        return (ArchiveLinkTarget(rootPath: rootPath, marker: marker,
                                  mainRootPath: ReaderArchiveLayout(grantedRoot: root).mainRoot.path), nil)
    }

    private func reportResearchStatus(_ message: String, report: ((String) -> Void)?) {
        statusMessage = message
        announce(message)
        report?(message)
    }
}

private enum ResearchExportFailure: LocalizedError {
    case refusal(String)
    case archiveLink

    var errorDescription: String? {
        switch self {
        case .refusal(let message): message
        case .archiveLink:
            "Reader could not make a durable link for a file in the export. Reopen the archive and try again."
        }
    }
}
