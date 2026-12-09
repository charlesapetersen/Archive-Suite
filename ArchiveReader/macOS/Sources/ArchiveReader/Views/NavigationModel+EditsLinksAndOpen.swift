import Foundation
import Combine
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationModel {
    // MARK: Inline single-file edits (from the list cells). Editing MULTIPLE files uses the ⌥⌘I
    // group editor; these act on exactly one file, still via the audited TagWriter + grouped undo.

    func applyEdit(_ op: TagEditOp, to file: ArchiveFile) {
        if refuseWhileTagBatchRuns() { return }
        if library.usesCatalogue { applyEdit(op, paths: [file.path]); return }
        guard let file = reverifyCacheRow(file) else { return }
        applyDelta(TagEditing.userDelta(for: inLibrarySpelling(op), given: file.tags), to: file)
    }

    /// An added subject is written in the library's spelling of it (`spellingForNewTag`).
    func inLibrarySpelling(_ op: TagEditOp) -> TagEditOp {
        guard case .addSubject(let s) = op else { return op }
        return .addSubject(spellingForNewTag(s.trimmingCharacters(in: .whitespaces)))
    }

    /// Commit an inline subject-token edit. `base` is the token set the user STARTED editing from
    /// (snapshotted by the field at edit-begin) — NOT the file's current `subjects`, which may have moved
    /// under an active edit (a repeat emission from a re-walk / group edit / undo to the same file).
    /// Diffing against the
    /// edit-start base means the delta names ONLY what the user actually changed, so `TagWriter`'s fresh
    /// read preserves any concurrent third-party tag (never dropping an untouched token). Applied as ONE
    /// delta = one write + one undo step; a no-op edit writes nothing. Subjects only — other facets stay.
    /// Returns whether a save started or the edit was resolved synchronously. The completion reports whether
    /// the edit was verified, including after an asynchronous catalogue save.
    /// `identity`: the file the field showed when the edit began (S-145). A different file filed under the same
    /// path since then is refused, so the delta never lands on a document the user was not editing.
    @discardableResult
    func commitSubjectEdit(from base: [String], to edited: [String], for file: ArchiveFile,
                           expecting identity: FileIdentity? = nil,
                           completed: ((Bool) -> Void)? = nil) -> Bool {
        func finish(_ verified: Bool) -> Bool {
            completed?(verified)
            return verified
        }
        if refuseWhileTagBatchRuns() { return finish(false) }
        if let identity, file.liveIdentity().map(identity.matches) != true {
            refuseReplacedSubjectEdit(file)
            return finish(false)
        }
        if library.usesCatalogue {
            let delta = TagEditing.subjectDelta(from: base, to: edited.map(spellingForNewTag))
            guard !delta.isEmpty else { return finish(true) }
            // This edit has one target and one document owner. For a split document the verified
            // path can be the owner's PDF, so success is a verified record, regardless of its path.
            let started = editCatalogueSubjects(paths: [file.path], completed: { completed?(!$0.isEmpty) }) { subjects in
                let retained = subjects.filter { subject in !delta.remove.contains { isSameTag($0, subject) } }
                return retained + delta.add.filter { new in !retained.contains { isSameTag($0, new) } }
            }
            return started || finish(false)
        }
        guard let file = reverifyCacheRow(file) else { return finish(false) }
        return finish(applyDelta(TagEditing.subjectDelta(from: base, to: edited.map(spellingForNewTag)), to: file,
                                 expecting: identity))
    }

    /// Another file was filed under the edited file's path during an inline edit (S-145); nothing is written.
    func refuseReplacedSubjectEdit(_ file: ArchiveFile) {
        statusMessage = "\(file.name) was replaced while its tags were being edited, so it was not changed."
        announce(statusMessage)
    }

    func setReadStateInline(_ target: ReadState, for file: ArchiveFile) {
        if refuseWhileTagBatchRuns() { return }
        if library.usesCatalogue { markCatalogue(target, paths: [file.path]); return }
        guard let file = reverifyCacheRow(file, readState: true) else { return }
        let identity = file.liveIdentity()   // §6: capture lazily at edit time
        let group = UUID()
        do {
            let r = try AuditLedger.withContext(group: group) {
                try TagWriter.setReadState(target, on: file.url, addIfMissing: true, expecting: identity)
            }
            reflect(r)
        }
        catch { statusMessage = "Could not update \(file.name)."; announce(statusMessage) }
    }

    /// A click on the Read cell: Read → Unread; Unread/none → Read.
    func toggleReadState(for file: ArchiveFile) {
        if library.usesCatalogue {
            setReadStateInline(file.readState == .read ? .unread : .read, for: file)
            return
        }
        guard let file = reverifyCacheRow(file, readState: true) else { return }
        setReadStateInline(file.readState == .read ? .unread : .read, for: file)
    }

    /// The Read cell's Clear Read State. Both tokens are named, not the row's: `TagWriter` re-reads the file and
    /// matches Read/Unread in any case, so a row that is behind the file still clears whatever the file holds.
    func clearReadState(for file: ArchiveFile) {
        if refuseWhileTagBatchRuns() { return }
        if library.usesCatalogue {
            applyCatalogueFileField(.readState, .clear, paths: [file.path])
            return
        }
        guard let file = reverifyCacheRow(file, readState: true) else { return }
        applyDelta(TagDelta(remove: ReadState.allCases.map(\.rawValue)), to: file, readState: true)
    }

    /// `readState`: the delta touches only Read/Unread, so the JPEGS tree is in bounds too.
    /// `pinned`: an identity the edit captured when it began; otherwise it is captured now (§6).
    @discardableResult
    func applyDelta(_ delta: TagDelta, to file: ArchiveFile, readState: Bool = false,
                    expecting pinned: FileIdentity? = nil) -> Bool {
        guard !delta.isEmpty else { return true }
        guard let file = reverifyCacheRow(file, readState: readState) else { return false }
        let identity = pinned ?? file.liveIdentity()   // §6: capture lazily at edit time
        let group = UUID()
        do {
            let r = try AuditLedger.withContext(group: group) { try TagWriter.apply(delta, to: file.url, expecting: identity) }
            reflect(r)
            return true
        }
        catch { statusMessage = "Could not edit \(file.name)."; announce(statusMessage); return false }
    }

    /// Reflect one verified inline write in the display (overlay) and push it as its own undo step.
    func reflect(_ r: TagWriteResult) {
        library.applyVerifiedWrites([r])
        if !r.isNoOp { refreshUndoHistory() }
        if AuditLedger.shared.hasRecordingGap || AuditLedger.shared.recordingFailureCount != seenRecordingFailures {
            statusMessage = "Edited a file."
            announce(statusMessage)
        }
    }

    /// Library data-quality snapshot (for the health popover).
    struct DataQuality: Sendable {
        var total = 0, noDate = 0, noQuality = 0, dateUncertain = 0, bothReadUnread = 0, markers = 0
    }
    var dataQuality: DataQuality {
        var q = DataQuality(); q.total = presentationLibrary.files.count
        for f in presentationLibrary.files {
            if f.tags.ownSortDate == nil { q.noDate += 1 }
            if f.tags.quality == nil { q.noQuality += 1 }
            if f.tags.dateUncertain { q.dateUncertain += 1 }
            if f.itemType != nil { q.markers += 1 }
            if f.hasBothReadStates { q.bothReadUnread += 1 }   // corruption: both state tokens
        }
        return q
    }

    /// VoiceOver announcement (accessibility). Silent no-op if there is no key window.
    func announce(_ messageToAnnounce: String) {
        let message: String
        if AuditLedger.shared.hasRecordingGap {
            if !statusMessage.contains("Audit history could not be saved") {
                statusMessage += " Audit history could not be saved; undo is unavailable."
            }
            message = statusMessage
        } else if AuditLedger.shared.recordingFailureCount != seenRecordingFailures {
            statusMessage += " Some audit history could not be saved; undo history is incomplete."
            message = statusMessage
        } else { message = messageToAnnounce }
        seenRecordingFailures = AuditLedger.shared.recordingFailureCount
        guard !message.isEmpty, let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: message,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The library's spelling of `candidate` when it is the same tag typed in another case, for the note
    /// that it will be written in that spelling; nil when the tag is new or typed as it is spelt.
    func existingSpelling(differingFrom candidate: String) -> String? {
        let c = candidate.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty, let s = librarySpelling(of: c), s != c else { return nil }
        return s
    }

    // MARK: Copy links

    func copyLinks() {
        let urls = selectedFiles.map(\.url)
        guard !urls.isEmpty else { return }
        statusMessage = Self.copyLinks(urls)
    }

    /// Puts the links on the clipboard and returns the status line; the document window copies its own file's.
    static func copyLinks(_ urls: [URL]) -> String {
        let text = AppSettings.linkFormatter.clipboardString(for: urls)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return "Copied \(urls.count) link\(urls.count == 1 ? "" : "s")."
    }

    /// Keep the status line to the copy confirmation (owner, reader-2 row 25).
    static func archiveLinksCopiedMessage(count: Int) -> String {
        "Copied \(count) archive link\(count == 1 ? "" : "s")."
    }

    /// `paths` nil copies the list's selection; the document window passes its open file.
    func copyArchiveLinks(paths: [String]? = nil) {
        if hasAdditionalArchives {
            copyWorkspaceArchiveLinks(paths: paths)
            return
        }
        let files = tagTargets(paths)
        guard !files.isEmpty, let rootPath = rootStore.discoveredPathPrefix else {
            statusMessage = "Choose an archive folder first."
            return
        }
        guard let target = prepareArchiveLinkCopy(for: paths == nil ? nil : files.first?.url), let marker = target.marker,
              let jpegPartnerIndex = library.jpegPartnerIndex else { return }
        let mainRootPath = target.mainRootPath
        // Durable links are the primary copy result. Put them on the clipboard before optional page
        // previews render, then replace this item only if we still own the clipboard.
        let immediateItem = ArchiveLinkWriter.pasteboardItemWithoutThumbnails(
            for: files, rootPath: rootPath, marker: marker, mainRootPath: mainRootPath,
            jpegPartnerIndex: jpegPartnerIndex
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([immediateItem])
        let expectedChangeCount = NSPasteboard.general.changeCount
        archiveCopyGeneration &+= 1
        let generation = archiveCopyGeneration
        statusMessage = Self.archiveLinksCopiedMessage(count: files.count)
        Task {
            let item = await ArchiveLinkWriter.pasteboardItem(
                for: files, rootPath: rootPath, marker: marker, thumbnailer: thumbnailer,
                mainRootPath: mainRootPath, jpegPartnerIndex: jpegPartnerIndex
            )
            guard archiveCopyGeneration == generation,
                  NSPasteboard.general.changeCount == expectedChangeCount else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
        }
    }

    /// Shared by navigation and document/preview copies. No marker write until every read-side
    /// prerequisite is ready. Return the committed target synchronously (Combine publishes later).
    func prepareArchiveLinkCopy(for fileURL: URL? = nil) -> ArchiveLinkTarget? {
        let filePath = fileURL.map { LibraryIndexPath($0).value }
        let store = filePath.flatMap(archiveStore(containingPath:)) ?? rootStore
        guard let archive = workspaceRoots.first(where: { $0.store === store }),
              let root = store.root, let rootPath = store.discoveredPathPrefix else {
            statusMessage = "Choose an archive folder first."
            return nil
        }
        if let fileURL, !ReaderArchiveLayout.isContained(fileURL, inRootPath: rootPath) {
            statusMessage = "This document belongs to a different archive. Reopen its archive folder to copy a link."
            return nil
        }
        // Preserve the precise refusal even while the optional JPEG partner scan is pending.
        if let reason = RootMarkerState.reading(root).degradation {
            statusMessage = reason.message
            return nil
        }
        guard archive.library.jpegPartnerScanStatus == .ready,
              let index = archive.library.jpegPartnerIndex, index.isClean else {
            statusMessage = jpegPartnerUnavailableMessage(for: archive.library)
            announce(statusMessage)
            return nil
        }
        if let marker = RootMarkerState.reading(root).durableMarker,
           workspaceRoots.contains(where: { item in
               item.store !== store && item.store.root.map { RootMarkerState.reading($0).durableMarker?.guid == marker.guid } == true
           }) {
            statusMessage = "More than one open folder has this archive’s identity. Close one copy before copying its link."
            return nil
        }
        guard let marker = store.prepareMarkerForLinkCopy() else {
            statusMessage = store.markerState.degradation?.message ?? "Choose an archive folder first."
            return nil
        }
        publishLinkTarget()
        return ArchiveLinkTarget(rootPath: rootPath, marker: marker,
                                 mainRootPath: ReaderArchiveLayout(grantedRoot: root).mainRoot.path,
                                 preferenceGUID: store.preferenceGUID)
    }

    var jpegPartnerUnavailableMessage: String { jpegPartnerUnavailableMessage(for: library) }

    func jpegPartnerUnavailableMessage(for archive: ArchiveLibrary) -> String {
        switch archive.jpegPartnerScanStatus {
        case .needsCommonParentGrant:
            return "Choose the common folder containing both “\(ReaderArchiveLayout.mainDirectoryName)” and “\(ReaderArchiveLayout.jpegDirectoryName)” to use JPEG partners."
        case .scanning:
            return "JPEG partner scan is still running. Try copying the link again when it finishes."
        case .incomplete:
            return "Reader could not verify the JPEG partner index. Rescan the archive before copying a durable link."
        case .notConfigured, .ready:
            return "Choose an archive folder before copying a durable link."
        }
    }

    // MARK: Open / reveal

    func documentSelection() -> DocumentSelection {
        DocumentSelection(filePaths: selectedFiles.map(\.path))
    }

    /// The files whose image pages the preview is likely to show next, most likely first: the selection's
    /// first two files (Space opens on the first, → steps to the second), and with the preview up, the rows
    /// above and below a single selection, where ↑/↓ go (W40.fix-reader-preview-image-speed).
    func previewPrefetchPaths(neighbours: Bool) -> [String] {
        let files = selectedFiles
        guard let first = files.first else { return [] }
        var paths = files.prefix(2).map(\.path)
        guard neighbours, files.count == 1,
              let i = displayedPositions(of: [first.id])?.first ?? displayed.firstIndex(where: { $0.id == first.id })
        else { return paths }
        if i + 1 < displayed.count { paths.append(displayed[i + 1].path) }
        if i > 0 { paths.append(displayed[i - 1].path) }
        return paths
    }

    /// Move the selection one row up/down the *currently displayed* list (single-select), for browsing
    /// via the preview's ↑/↓. Anchors on the current selection's position in `displayed`.
    func moveSelectionInList(_ delta: Int) {
        guard !displayed.isEmpty else { return }
        let next: ArchiveFile.ID = ReaderStages.measure("model.moveSelectionInList.find") {
            let positions = currentSelectionPositions()
            let anchor = delta < 0 ? (positions.min() ?? 0) : (positions.max() ?? -1)
            return displayed[max(0, min(displayed.count - 1, anchor + delta))].id
        }
        selection = [next]
        requestScroll(to: next)
    }

    /// ⇧↑/⇧↓, in the list and in the preview sheet alike (W40.reader-selection-current): move the cursor one row
    /// and select every row from the anchor to it, so going back past the anchor shrinks the run and then grows
    /// it the other way, as an `NSTableView` does. Rows selected outside that run (⌘-clicked) stay selected. With
    /// no ends to go by (⌘-clicked rows, or a re-sort scattered the run) the run starts at the selection's last row
    /// for ⇧↓ and its first for ⇧↑, so one key adds one row. With nothing selected it is a plain move.
    func extendSelectionInList(_ delta: Int) {
        guard !displayed.isEmpty else { return }
        let positions = currentSelectionPositions()
        guard let first = positions.first, let last = positions.last else { moveSelectionInList(delta); return }
        var anchor = delta > 0 ? last : first, from = anchor
        if let a = selectionAnchor.flatMap(position(ofListed:)), let c = selectionCursor.flatMap(position(ofListed:)) {
            anchor = a; from = c
        }
        let cursor = max(0, min(displayed.count - 1, from + delta))
        let anchorID = displayed[anchor].id, cursorID = displayed[cursor].id
        let oldRun = displayed[min(anchor, from)...max(anchor, from)].lazy.map(\.id)
        let outside = selection.count > oldRun.count ? selection.subtracting(oldRun) : []
        selection = outside.union(displayed[min(anchor, cursor)...max(anchor, cursor)].lazy.map(\.id))
        selectionAnchor = anchorID
        selectionCursor = cursorID
        requestScroll(to: cursorID)
    }

    /// The list reports the ends after the user changed its selection (`tableViewSelectionDidChange`): the
    /// cursor is the row it last selected; the anchor stays while it is still selected and is not the cursor,
    /// else the selected row farthest from the cursor takes its place. A ⌘-click leaves rows unselected between
    /// the anchor and the row clicked; that row is then the anchor too, as it is the table's.
    func noteSelectionEnds(cursor: ArchiveFile.ID?, otherEnd: ArchiveFile.ID?) {
        guard selection.count > 1 else { return }       // one row is both ends already (`followSelectionEnds`)
        if let cursor, selection.contains(cursor) { selectionCursor = cursor }
        if selectionAnchor == nil || selectionAnchor == selectionCursor, let otherEnd, selection.contains(otherEnd) {
            selectionAnchor = otherEnd
        }
        if let a = selectionAnchor, let c = selectionCursor, a != c,
           let pa = position(ofListed: a), let pc = position(ofListed: c),
           !displayed[min(pa, pc)...max(pa, pc)].allSatisfy({ selection.contains($0.id) }) {
            selectionAnchor = c
        }
    }

    func followSelectionEnds() {
        if selection.count == 1 {
            selectionAnchor = selection.first; selectionCursor = selectionAnchor
            return
        }
        if let a = selectionAnchor, !selection.contains(a) { selectionAnchor = nil }
        if let c = selectionCursor, !selection.contains(c) { selectionCursor = nil }
    }

    /// The selection's positions in `displayed`, ascending.
    func currentSelectionPositions() -> [Int] {
        let sel = selection
        return selectionPositions.flatMap { $0.order == displayedOrderGeneration && $0.ids == sel ? $0.positions : nil }
            ?? displayedPositions(of: sel)?.sorted()
            ?? displayed.indices.filter { sel.contains(displayed[$0].id) }
    }

    /// After the list is rebuilt or reordered, the ends stand only while the run between them is still the
    /// selection: a re-sort can carry them far apart, and one ⇧↓ would then select every row between
    /// (W40.reader-selection-current). An `NSTableView` forgets its anchor on a reload in the same way.
    func checkSelectionEnds() {
        guard selection.count > 1, let a = selectionAnchor, let c = selectionCursor else { return }
        guard let pa = position(ofListed: a), let pc = position(ofListed: c), abs(pa - pc) + 1 == selection.count else {
            selectionAnchor = nil; selectionCursor = nil
            return
        }
    }

    func position(ofListed id: ArchiveFile.ID) -> Int? {
        displayedPositions(of: [id])?.first ?? displayed.firstIndex { $0.id == id }
    }

    // MARK: The file on view (W40.reader-selection-current)

    /// The preview sheet or a document window now shows `path` (nil: nothing loaded).
    func noteFileOnView(_ path: String?, by owner: AnyObject) {
        fileOnViewOwner = ObjectIdentifier(owner)
        if fileOnViewPath != path { fileOnViewPath = path }
    }

    /// `owner` closed. Nothing is on view any more, unless someone else has reported since.
    func endFileOnView(by owner: AnyObject) {
        guard fileOnViewOwner == ObjectIdentifier(owner) else { return }
        fileOnViewOwner = nil
        if fileOnViewPath != nil { fileOnViewPath = nil }
    }

    /// The cursor's path, which the preview sheet opens on after ⇧↑/⇧↓ so the row just added is the one shown.
    var selectionCursorPath: String? {
        guard let cursor = selectionCursor else { return nil }
        return selectedFiles.first { $0.id == cursor }?.path
    }

    /// Reveal (and select) the chosen files in Finder. Read-only — opens Finder pointing at the files;
    /// never moves, renames, or alters anything.
    func revealInFinder() {
        let urls = selectedFiles.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private static let openInDefaultAppConfirmThreshold = 10
    private static let openInDefaultAppHardCap = 50

    /// Open the selected files in their default app (e.g. Preview). Read-only — just launches/opens.
    /// Confirms before opening large selections and caps at 50 files per invocation (W49.suite-audit-hygiene).
    func openInDefaultApp() {
        let urls = selectedFiles.map(\.url)
        guard !urls.isEmpty else { return }
        let limited = Array(urls.prefix(Self.openInDefaultAppHardCap))
        if urls.count > Self.openInDefaultAppConfirmThreshold {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = urls.count > Self.openInDefaultAppHardCap
                ? "Open the first \(Self.openInDefaultAppHardCap) of \(urls.count) files in their default app?"
                : "Open \(urls.count) files in their default app?"
            alert.informativeText = "Opening many documents at once can slow down macOS or Preview."
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for url in limited where liveDocumentIsGranted(url) { NSWorkspace.shared.open(url) }
    }

    /// File ▸ Print… from the list prints one file; with several selected it is off (W49.reader-print-open-app).
    var printFileURL: URL? { selectedFiles.count == 1 ? selectedFiles.first?.url : nil }

    func printSelection() {
        guard let url = printFileURL, liveDocumentIsGranted(url) else { return }
        if let refusal = ReaderPrinting.print(url) { statusMessage = refusal }
    }
}
