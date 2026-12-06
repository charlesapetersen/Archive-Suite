import AppKit
import ArchiveCore
import ArchiveCoreUI
import ArchiveNotesCore

@MainActor
enum NotesZoteroActions {
    enum FolderDestination { case zotero, cslJSON }

    static func add(_ sources: [ZoteroSource], in window: NSWindow?, skipped: String = "") async {
        let settings = ZoteroSettingsStore.current
        let isLocal = ["127.0.0.1", "localhost", "::1"].contains(settings.host.lowercased())
        let connector = ZoteroConnector.appConnector(port: isLocal ? settings.port : ZoteroConnector.defaultPort)
        let result = await connector.save(sources)
        ZoteroExportPresentation.show(result, in: window, showSummary: true, additionalSummary: skipped,
                                      open: openExternalURL)
    }

    static func exportFolder(_ folder: VFolder, to destination: FolderDestination, model: NotesModel,
                             registry: EditorFlushRegistry, archiveRoots: [URL], window: NSWindow?) async {
        let storeRoot = model.storeRootURL
        guard await registry.flushAll() else {
            ZoteroExportPresentation.showMessage("Couldn’t Export Folder Sources",
                "Save the open note edits and try again.", in: window)
            return
        }
        guard model.storeRootURL == storeRoot else { return }
        let ids = model.organization.subtreeItemIDs(of: folder.id).sorted { $0.uuidString < $1.uuidString }
        let (notes, unreadableNotes) = await model.exportSources(for: ids)
        let anchors = folderAnchors(notes)
        let gathered = await SourceArchiveInfo.shared?.zoteroSources(for: anchors)
            ?? [[ZoteroSource]?](repeating: nil, count: anchors.count)
        let unreadableSources = gathered.count(where: { $0 == nil })
        let sources = ZoteroExport.uniqueSources(gathered.compactMap { $0 }.flatMap { $0 })
        var skipped = ""
        if !unreadableNotes.isEmpty { skipped += " \(unreadableNotes.count) notes could not be read." }
        if unreadableSources > 0 { skipped += " \(unreadableSources) archive sources could not be opened." }
        guard !sources.isEmpty else {
            let message = anchors.isEmpty ? "This folder contains no readable links to archive documents."
                : "Could not open any of this folder’s archive sources."
            ZoteroExportPresentation.showMessage("Export Folder Sources", message + skipped, in: window)
            return
        }
        switch destination {
        case .zotero:
            await add(sources, in: window, skipped: skipped)
        case .cslJSON:
            await saveJSON(sources, folder: folder.name, storeRoot: storeRoot, archiveRoots: archiveRoots,
                           skipped: skipped, window: window)
        }
    }

    static func folderAnchors(_ notes: [NoteExportSource]) -> [SourceAnchor] {
        var seen: Set<String> = []
        return notes.flatMap { $0.item.blocks }.compactMap { block in
            guard block.kind == .readerDoc || block.kind == .readerPage, let anchor = block.source,
                  let link = anchor.link, seen.insert(link).inserted else { return nil }
            return anchor
        }
    }

    private static func saveJSON(_ sources: [ZoteroSource], folder: String, storeRoot: URL?, archiveRoots: [URL],
                                 skipped: String, window: NSWindow?) async {
        let picker = NSOpenPanel()
        picker.title = "Save Folder Sources as CSL-JSON"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.prompt = "Export"
        let response = if let window { await picker.beginSheetModal(for: window) } else { picker.runModal() }
        guard response == .OK, let destination = picker.url else { return }
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
        do {
            let data = ZoteroExport.export(sources)
            let url = try NoteExportWriter.writeZoteroJSON(data, folder: folder, into: destination,
                                                            storeRoot: storeRoot, archiveRoots: archiveRoots)
            ZoteroExportPresentation.showMessage("Folder Sources Exported",
                "Saved \(sources.count) sources in “\(url.lastPathComponent)”. Import it in Zotero with File ▸ Import." + skipped,
                in: window)
        } catch {
            ZoteroExportPresentation.showMessage("Couldn’t Save Folder Sources", error.localizedDescription, in: window)
        }
    }

    static func refresh(_ ids: [UUID], model: NotesModel, status: ZoteroStatusModel, window: NSWindow?) async {
        let storeRoot = model.storeRootURL
        do {
            try await status.withCitationRefresh { client, style in
                let (notes, unreadable) = await model.exportSources(for: ids)
                var refreshed = 0
                var failures: [String] = []
                var fetched: [String: Result<String, Error>] = [:]
                for note in notes {
                    for ref in note.item.zotero {
                        let result: Result<String, Error>
                        if let previous = fetched[ref.selectLink] {
                            result = previous
                        } else {
                            do { result = .success(try await client.refreshCitation(ref, styleID: style)) }
                            catch { result = .failure(error) }
                            fetched[ref.selectLink] = result
                        }
                        switch result {
                        case .success(let citation):
                            if model.storeRootURL == storeRoot,
                               await model.cacheZoteroCitation(citation, for: ref, in: note.item.id) {
                                refreshed += 1
                            } else {
                                failures.append("A citation changed or could not be saved.")
                            }
                        case .failure(let error):
                            failures.append(error.localizedDescription)
                        }
                    }
                }
                var detail = fetched.isEmpty ? "No attached Zotero citations in the selected notes."
                    : "Refreshed \(refreshed) citation\(refreshed == 1 ? "" : "s")."
                if !unreadable.isEmpty { detail += " \(unreadable.count) notes could not be read." }
                if let first = failures.first { detail += " \(failures.count) citations could not be refreshed. \(first)" }
                ZoteroExportPresentation.showMessage("Refresh Zotero Citations", detail, in: window)
            }
        } catch {
            ZoteroExportPresentation.showMessage("Refresh Zotero Citations", error.localizedDescription, in: window)
        }
    }
}
