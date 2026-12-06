import Foundation
import Combine
import AppKit
import ArchiveCore
import ArchiveCoreUI

extension NavigationModel {
    // MARK: Tag actions (all via TagWriter)

    /// Cache rows are useful for instant display, never for choosing write targets. Re-read only the
    /// cache-provenance subset before a bulk operation derives its selection/deltas; disk rows from
    /// this process can proceed directly. A now-untracked/unreadable/missing path is omitted, never
    /// coerced into an empty tag array and never written merely because an old cache row named it.
    /// `readState` widens the write boundary from MAIN to the read-state trees (MAIN and JPEGS): the
    /// owner marks JPEGs Read and Unread (W40.reader-jpeg-read). `outside` counts the rows refused for
    /// lying outside that boundary; it is part of `rejected`.
    func reverifyCacheRows(_ files: [ArchiveFile], readState: Bool = false)
        -> (files: [ArchiveFile], rejected: Int, outside: Int) {
        var verified: [ArchiveFile] = []
        var rejected = 0
        var outside = 0
        for file in files {
            // The granted root now covers the sibling JPEGS tree as well. Reader may discover rows
            // there; other tag mutations stay inside MAIN, whose ownership contract predates the wider
            // bookmark. Apply this before provenance handling so fresh and cached rows share the gate.
            guard readState ? isInsideReadStateTree(file.url) : isInsideMainArchive(file.url) else {
                rejected += 1
                outside += 1
                continue
            }
            guard file.provenance.isCache else { verified.append(file); continue }
            // Against `LibraryIndexPath(root)` this rejected every cache row under any root whose
            // spelling differs from the one the walker reports — a bulk tag write would have dropped
            // all of them. It was MASKED until now: `publishWarmSnapshot` filtered on the same
            // mistaken comparison, so no `.cache` row ever reached `files` to be rejected here. The
            // two had to move together, and this is the half with a write behind it.
            // (`W26.symroot-fu1`.)
            guard let rootPath = rootStore.discoveredPathPrefix,
                  LibraryIndexPath(file.url).isContained(in: LibraryIndexPath(rootPath)) else {
                rejected += 1
                continue
            }
            guard case let .tracked(entry) = CorpusWalker.inspect(file.url) else {
                rejected += 1
                continue
            }
            verified.append(ArchiveLibrary.row(entry, tagNames: entry.tagNames,
                                               labelNumber: entry.labelNumber))
        }
        return (verified, rejected, outside)
    }

    func reverifyCacheRow(_ file: ArchiveFile, readState: Bool = false) -> ArchiveFile? {
        let result = reverifyCacheRows([file], readState: readState)
        guard let verified = result.files.first else {
            statusMessage = result.outside > 0
                ? "\(file.name) is outside the folders whose tags Reader changes, so it was not changed."
                : "Could not verify \(file.name)."
            announce(statusMessage)
            return nil
        }
        return verified
    }

    func isInsideMainArchive(_ url: URL) -> Bool {
        guard let root = rootStore.root else { return false }
        let layout = ReaderArchiveLayout(grantedRoot: root)
        guard !layout.needsCommonParentGrant else { return false }
        let mainRoot = layout.mainRoot
        return rootStore.discoveredPathPrefix.map {
            ReaderArchiveLayout.isContained(url, inRootPath: $0)
        } == true && ReaderArchiveLayout.isContained(url, inRootPath: mainRoot.path)
    }

    /// The trees whose Read and Unread tags Reader may change: MAIN and, beside it under the granted
    /// parent, the JPEGS tree (W40.reader-jpeg-read). Every other tag change stays inside MAIN.
    func readStateRoots() -> [URL] {
        guard let root = rootStore.root else { return [] }
        let layout = ReaderArchiveLayout(grantedRoot: root)
        guard !layout.needsCommonParentGrant else { return [] }
        guard layout.mainRoot != root else { return [root] }
        guard ReaderArchiveLayout.isContained(layout.jpegRoot, inRootPath: root.path) else { return [layout.mainRoot] }
        return [layout.mainRoot, layout.jpegRoot]
    }

    func isInsideReadStateTree(_ url: URL) -> Bool {
        guard let prefix = rootStore.discoveredPathPrefix,
              ReaderArchiveLayout.isContained(url, inRootPath: prefix) else { return false }
        return readStateRoots().contains { ReaderArchiveLayout.isContained(url, inRootPath: $0.path) }
    }

    /// The library rows for these paths, in the order given; a path the library does not hold is left out.
    /// The document window names its open file by path, and acts through the same `TagWriter` actions as the
    /// list (W40.fix-reader-menus-follow-window), so the row still passes `reverifyCacheRows` before any write.
    func libraryFiles(atPaths paths: [String]) -> [ArchiveFile] {
        ReaderStages.measure("model.libraryFiles(atPaths:)") { libraryFilesStage(atPaths: paths) }
    }

    func libraryFilesStage(atPaths paths: [String]) -> [ArchiveFile] {
        library.files(atPaths: paths)
    }

    /// The tag actions' targets: the named paths when the document window asks, else the list's selection.
    func tagTargets(_ paths: [String]?) -> [ArchiveFile] {
        guard let paths else { return selectedFiles }
        return libraryFiles(atPaths: paths)
    }

    func reportNotInLibrary() {
        statusMessage = "This file is not in the archive's library, so its tags cannot be changed here."
        announce(statusMessage)
    }

    /// `paths` nil acts on the list's selection; the document window passes its open file.
    func mark(_ target: ReadState, paths: [String]? = nil) {
        if refuseWhileTagBatchRuns() { return }
        if library.usesCatalogue { markCatalogue(target, paths: paths); return }
        let targets = tagTargets(paths)
        if paths != nil, targets.isEmpty { reportNotInLibrary(); return }
        let reverified = ReaderStages.measure("model.reverifyCacheRows") {
            reverifyCacheRows(targets, readState: true)
        }
        let files = reverified.files
        let counts = MarkCounts(outside: reverified.outside, failed: reverified.rejected - reverified.outside)
        guard !files.isEmpty else {
            if reverified.rejected > 0 {
                statusMessage = reverified.outside == 0
                    ? "Could not verify \(reverified.rejected) selected file" + (reverified.rejected == 1 ? "." : "s.")
                    : Self.markStatus(target, counts)
                announce(statusMessage)
            }
            return
        }
        let group = UUID()                       // §12: the whole action is one ledger group, as it is one undo
        // The intent lists the files expected to change, so a crash leaves only those in doubt.
        let expected = files.filter { $0.readState.map { $0 != target } == true }.map(\.url)
        let retryRoot = rootStore.root
        runTagBatch("Marking \(target.rawValue)", count: files.count,
                    keys: { TagBatch.keys(path: files[$0].url.path, file: AuditLedger.fileNumber(files[$0].url)) },
                    group: group, files: expected, written: { $0.result },
                    lane: TagBatch.each { i -> TagBatchWrite in
            let f = files[i]
            let identity = f.liveIdentity()   // §6: capture lazily at edit time, per selected file
            // No `addIfMissing`: "Mark Read" never adds a read-state tag to a marker/neither file
            // (Safety §10, hard-coded); the status line says how many it left alone.
            return .attempt(f.url, identity: identity, readStateOnly: true,
                            write: { try TagWriter.setReadState(target, on: f.url, expecting: identity) },
                            retry: { try TagWriter.setReadState(target, on: f.url, expecting: $0) })
        }) { [self] outcomes, stale in
            var counts = counts
            var verified: [TagWriteResult] = []
            for i in files.indices {
                switch outcomes[i] {
                case .wrote(let r):
                    verified.append(r)               // verified ground truth (incl. no-op) — safe to display
                    if !r.isNoOp { counts.changed += 1 }  // real changes → undo
                    else if r.after.contains(where: isReadStateWord) { counts.already += 1 }
                    else { counts.noReadState += 1 }
                case .failed, .retry: counts.failed += 1
                case nil: counts.stopped += 1
                }
            }
            // Only verified (non-throwing) writes move a row — a failed write keeps the last-discovered value and
            // must NOT vanish from a filtered view (Safety §11). The row shows TagWriter's re-read `.after`.
            library.applyVerifiedWrites(verified.filter { !stale.contains($0.url) })
            refreshUndoHistory()
            offerTagRetry(outcomes, root: retryRoot)
            statusMessage = Self.markStatus(target, counts)
            announce(statusMessage)
        }
    }

    /// What one Mark Read / Mark Unread did, file by file. `stopped`: not reached before a cancel.
    struct MarkCounts: Equatable {
        var changed = 0, already = 0, noReadState = 0, outside = 0, failed = 0, stopped = 0
    }

    /// The status line for a mark: what changed, and why each file that did not change was left alone
    /// (W40.reader-jpeg-read: a bare "Marked 0 Read." told the owner nothing).
    static func markStatus(_ target: ReadState, _ c: MarkCounts) -> String {
        func isAre(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : many }
        var parts: [String] = []
        if c.failed > 0 {
            parts.append("Marked \(c.changed); \(c.failed) could not update.")
        } else if c.changed > 0 || c.already + c.noReadState + c.outside == 0 {
            parts.append("Marked \(c.changed) \(target.rawValue).")
        }
        if c.already > 0 {
            parts.append("\(c.already) \(isAre(c.already, "was", "were")) already \(target.rawValue).")
        }
        if c.noReadState > 0 {
            parts.append("\(c.noReadState) \(isAre(c.noReadState, "has", "have")) no Read or Unread tag, so "
                + "\(isAre(c.noReadState, "it was", "they were")) left alone.")
        }
        if c.outside > 0 {
            parts.append("\(c.outside) \(isAre(c.outside, "is", "are")) outside the folders whose tags Reader "
                + "changes, so \(isAre(c.outside, "it was", "they were")) not changed.")
        }
        return parts.joined(separator: " ") + cancelledNote(c.stopped)
    }

    func refreshUndoHistory() { ReaderStages.measure("model.refreshUndoHistory") { refreshUndoHistoryStage() } }

    func refreshUndoHistoryStage() {
        // While a batch runs, its own step is not offered yet and an older one must not be undone under it.
        // Catalogue Mode edits the companions, never Finder tags, so the tag ledger offers nothing there
        // (W49.reader-catalogue-undo-guard: its undo wrote onto an adopted PDF's tags behind the list).
        if tagBatch != nil || library.usesCatalogue {
            undoGroups = []; redoGroups = []
        } else if let root = rootStore.root {
            // MAIN, and the JPEGS tree whose read state Reader also changes (W40.reader-jpeg-read).
            let readStateRoots = readStateRoots()
            let roots = readStateRoots.isEmpty ? [ReaderArchiveLayout(grantedRoot: root).mainRoot] : readStateRoots
            undoGroups = AuditLedger.shared.undoGroups(in: roots)
            redoGroups = AuditLedger.shared.redoGroups(in: roots)
        } else { undoGroups = []; redoGroups = [] }
        undoDepth = undoGroups.count
        redoDepth = redoGroups.count
    }

    /// The names of the files the next `undoLast()` reverts, read fresh from the ledger. The document window
    /// says them, since its undo may revert a file other than the one it shows (W40.fix-reader-menus-follow-window).
    func nextUndoFileNames() -> [String] {
        refreshUndoHistory()
        return Self.fileNames(undoGroups.last ?? [])
    }

    /// When the change the next `undoLast()` reverts was made, read fresh from the ledger; for `redoLast()`, when
    /// its undo was. A window's rotations are ordered against these, most recent first (W40.reader-rotate-undo).
    func nextUndoDate() -> Date? { refreshUndoHistory(); return knownUndoDate }
    func nextRedoDate() -> Date? { refreshUndoHistory(); return knownRedoDate }
    /// The same from the history last read, without reading the ledger: for a menu title drawn in a view update.
    var knownUndoDate: Date? { undoGroups.last?.map(\.timestamp).max() }
    var knownRedoDate: Date? { redoGroups.last?.map(\.timestamp).max() }

    /// `nextUndoFileNames()` for `redoLast()`.
    func nextRedoFileNames() -> [String] {
        refreshUndoHistory()
        return Self.fileNames(redoGroups.last ?? [])
    }

    static func fileNames(_ batch: [AuditLedger.Entry]) -> [String] {
        var seen = Set<String>()
        return batch.map { URL(fileURLWithPath: $0.path).lastPathComponent }.filter { seen.insert($0).inserted }
    }

    /// `then` runs once the undo has reported, which for a large batch is after it has run off the main actor.
    func undoLast(then: (@MainActor () -> Void)? = nil) {
        if refuseWhileTagBatchRuns() { then?(); return }
        refreshUndoHistory()
        guard let batch = undoGroups.last else { then?(); return }
        reverse(batch, redo: false, then: then)
    }

    /// Redo Tag Change (⇧⌘Z; W40.fix-reader-redo): reverse the newest undo that no new change has followed.
    /// The undo's own lines are applied the way undo applies a forward line, so redo carries every guard
    /// undo does: identity, the main archive, the fresh read, no token past its count before the undo.
    func redoLast(then: (@MainActor () -> Void)? = nil) {
        if refuseWhileTagBatchRuns() { then?(); return }
        refreshUndoHistory()
        guard let batch = redoGroups.last else { then?(); return }
        reverse(batch, redo: true, then: then)
    }

    /// What one line of an undo or redo did. A line a cancel stopped has no outcome.
    enum Reversal: Sendable {
        case reversed(TagWriteResult)
        /// `retry`: the line comes back as its own undo step.
        case failed(retry: Bool)

        var result: TagWriteResult? { if case .reversed(let r) = self { r } else { nil } }
    }

    /// Apply the inverse of every line of `batch` (one ledger group): an undo of a forward action or a redo,
    /// or (`redo`) a redo of an undo.
    func reverse(_ batch: [AuditLedger.Entry], redo: Bool, then: (@MainActor () -> Void)?) {
        guard !library.usesCatalogue, let group = batch.first?.group else { then?(); return }
        let verb = redo ? "redo" : "undo", undone = redo ? "redone" : "undone"
        // Reserve durably before the first inverse. An append failure must never allow a later
        // relaunch to replay a non-idempotent occurrence addition.
        guard redo ? AuditLedger.shared.beginRedo(group) : AuditLedger.shared.beginUndo(group) else {
            statusMessage = "Could not record \(verb) safely; no files were changed."
            announce(statusMessage)
            then?()
            return
        }
        let bounds = tagWriteBounds()
        let reversal = UUID()
        // A lane holds every line of one file (`TagBatch.lanes`), so this per-lane order is the batch's order
        // for that file. A batch lists one file's writes newest first. Once one of them fails, its older
        // writes are left alone too: undoing an older write under a newer one that is still on disk, and then
        // retrying the newer one, could put back a tag the step removed. They share the first failure's fate.
        // A cancel stops a lane between lines, so an older line is never reversed under an unreversed newer one,
        // and the lines it leaves are kept to undo later, unless they share an earlier line's failure.
        let lane: @Sendable ([Int], TagBatch.Control) -> [(Int, Reversal)] = { members, control in
            var failedFiles: [AuditLedger.FileNumber: Bool] = [:]
            var out: [(Int, Reversal)] = []
            var stopped = false
            for i in members {
                let entry = batch[i]
                // Before the cancel check: a line that shares a failure's fate writes nothing, and one a cancel
                // left unreached would come back as an undo step of its own, under the newer line that failed.
                if let file = entry.file, let mayRetry = failedFiles[file] {
                    out.append((i, .failed(retry: mayRetry && (entry.attempt ?? 1) < AuditLedger.undoAttemptLimit)))
                    control.step()
                    continue
                }
                if stopped || control.isCancelled { stopped = true; continue }
                defer { control.step() }
                do {
                    let target = try AuditLedger.undoTarget(entry)
                    // A line that changes only Read/Unread may be reversed in the JPEGS tree too; any other
                    // line only inside MAIN, even when its file has since moved into JPEGS. Judged by the
                    // inverse, not the op: a redo line's op is `.undo` whatever it changed.
                    let readStateOnly = entry.inverse.label == nil
                        && (entry.inverse.add + entry.inverse.remove).allSatisfy(isReadStateWord)
                    guard bounds.allows(target.url, readStateOnly: readStateOnly) else {
                        throw TagWriteError.identityMismatch("file is outside the current archive")
                    }
                    let inverse = TagOccurrenceDelta(add: entry.inverse.add, remove: entry.inverse.remove,
                        color: entry.inverse.label.map { .restoreLabel($0) })
                    out.append((i, .reversed(try TagWriter.applyOccurrence(inverse, to: target.url,
                        expecting: target.identity,
                        undoing: .init(before: entry.before, afterLabel: entry.afterLabel), op: redo ? .redo : .undo))))
                } catch {
                    let mayRetry = AuditLedger.undoMayBeRetried(after: error, attempt: entry.attempt ?? 1)
                    out.append((i, .failed(retry: mayRetry)))
                    if let file = entry.file { failedFiles[file] = mayRetry }
                }
            }
            return out
        }
        runTagBatch(redo ? "Redoing" : "Undoing", count: batch.count,
                    keys: { TagBatch.keys(path: batch[$0].path, file: batch[$0].file) },
                    group: reversal, undoes: redo ? nil : group, redoes: redo ? group : nil,
                    written: { $0.result }, lane: lane) { [self] outcomes, stale in
            var verified: [TagWriteResult] = []
            var failures: [String] = []
            // Read back in the batch's order, whatever order the lanes finished in.
            var kept: [(entry: AuditLedger.Entry, attempted: Bool)] = []
            var retried = 0, stopped = 0
            for (i, entry) in batch.enumerated() {
                switch outcomes[i] {
                case .reversed(let r): verified.append(r)
                case .failed(let retry):
                    failures.append(URL(fileURLWithPath: entry.path).lastPathComponent)
                    if retry { kept.append((entry, true)); retried += 1 }
                case nil:
                    kept.append((entry, false)); stopped += 1
                }
            }
            // The batch is already consumed; only the members that failed for a cause that may pass come
            // back, as their own undo step (W40.fix-reader-undo-partial), with any a cancel never reached.
            // Re-recorded oldest first, as they were written, so the history reads them back newest first again.
            let keptOK = AuditLedger.shared.keepForRetry(kept.reversed(), of: group, redo: redo)
            // W40.tag-rename-suite: a recorded rename's entry follows an Undo or Redo that changed something. A retry
            // step reverses the group its lines were first part of.
            if !verified.isEmpty {
                tagChangeReversed(group: batch.first?.retryOf ?? group, by: reversal, redo: redo)
            }
            let keptRetries = keptOK ? retried : 0
            library.applyVerifiedWrites(verified.filter { !stale.contains($0.url) })
            // A retry step (a failure's, or what a cancel left) reverses the group its lines were first part of.
            folderDateRecordsFollow(verified, reversed: batch.first?.retryOf ?? group,
                                    reversal: reversal)   // W49.reader-folder-date-undo-fu
            refreshUndoHistory()
            let again = redo ? "Redo" : "Undo"
            var message = TagChangeStatus.reversal(verified, redo: redo)
            if !failures.isEmpty {
                message += "; \(failures.count) could not be \(undone) (\(failures.prefix(3).joined(separator: ", ")))."
                if keptRetries > 0 {
                    message += keptRetries == failures.count
                        ? " \(again) again to retry." : " \(again) again to retry \(keptRetries)."
                }
            } else { message += "." }
            if stopped > 0 {
                message += keptOK
                    ? " Cancelled; \(stopped) change\(stopped == 1 ? " was" : "s were") not \(undone). \(again) again to finish."
                    : " Cancelled; \(stopped) change\(stopped == 1 ? "" : "s") could not be kept to \(verb) later."
            }
            statusMessage = message
            announce(statusMessage)
            then?()
        }
    }

    // MARK: Keyboard triage (G4) — fast next/previous-unread navigation + mark-read-and-advance.
    //
    // These move the selection and, for the combined action, mark Read; ALL read-state mutation routes
    // through `mark(.read)` → `TagWriter` (with undo). They add NO new write path — the next/previous
    // helpers are pure selection math (`TriageNavigation`) and never touch a file.

    /// `atTop` puts the row at the top of the list (a relaunch's place) rather than just into view.
    func requestScroll(to id: ArchiveFile.ID, atTop: Bool = false) {
        if !atTop { pendingTopRow = nil }   // any other scroll is the user's, or a link's, and wins
        scrollTargetID = id; scrollTargetAtTop = atTop; scrollRequest &+= 1
    }

    /// W23.m4: ask the navigation window to open a document window on this selection (page included).
    /// A counter, like `requestScroll`, so two links to the same page both fire.
    func requestOpenViewer(_ selection: DocumentSelection) {
        openViewerSelection = selection
        openViewerRequest &+= 1
    }

    /// Select the next document still tagged `Unread` (after the current selection), scrolling it in.
    func selectNextUnread()     { advanceToUnread(forward: true) }
    /// Select the previous document still tagged `Unread` (before the current selection).
    func selectPreviousUnread() { advanceToUnread(forward: false) }

    func advanceToUnread(forward: Bool) {
        let rows = displayed
        guard !rows.isEmpty else { statusMessage = "No documents in view."; announce(statusMessage); return }
        let ids = rows.map(\.id)
        let sel = selection
        let positions = ids.enumerated().filter { sel.contains($0.element) }.map(\.offset)
        let isUnread: (Int) -> Bool = { rows[$0].readState == .unread }
        let target = forward
            ? TriageNavigation.nextUnread(after: positions.max(), count: rows.count, isUnread: isUnread)
            : TriageNavigation.previousUnread(before: positions.min(), count: rows.count, isUnread: isUnread)
        guard let t = target else {
            statusMessage = "No unread documents in view."; announce(statusMessage); return
        }
        let id = ids[t]
        statusMessage = (sel == [id]) ? "No further unread documents." : ""
        if !statusMessage.isEmpty { announce(statusMessage) }
        selection = [id]
        requestScroll(to: id)
    }

    /// One-key triage: mark the current selection Read (audited `TagWriter` + undo), then jump to the
    /// next still-unread document. The next target is resolved BEFORE the write — the just-read rows may
    /// leave a read-state-filtered view — and excludes the current selection so we never re-land on a row
    /// we just marked. If nothing unread remains, the selection stays and `mark`'s status stands.
    func markReadAndAdvance() {
        if refuseWhileTagBatchRuns() { return }
        let sel = selection
        guard !sel.isEmpty else { return }
        var target: ArchiveFile.ID?
        let rows = displayed
        if !rows.isEmpty {
            let ids = rows.map(\.id)
            let positions = ids.enumerated().filter { sel.contains($0.element) }.map(\.offset)
            let isNextUnread: (Int) -> Bool = { rows[$0].readState == .unread && !sel.contains(ids[$0]) }
            if let t = TriageNavigation.nextUnread(after: positions.max(), count: rows.count, isUnread: isNextUnread) {
                target = ids[t]
            }
        }
        if library.usesCatalogue {
            markCatalogue(.read) { [weak self] verified in
                guard let self, self.selection == sel, !verified.isEmpty, let target else { return }
                self.selection = [target]
                self.requestScroll(to: target)
            }
            return
        }
        mark(.read)                       // removes Unread / adds Read via TagWriter; pushes one undo step
        if let target {
            selection = [target]
            requestScroll(to: target)
        }
    }

    // MARK: Tag editing (single + group, all via TagWriter)

    /// Apply one edit operation to every selected file (per-file delta), with grouped undo.
    /// `paths` nil acts on the list's selection; the tag editor opened from the document window passes its file.
    func applyEdit(_ op: TagEditOp, paths: [String]? = nil, physicalPageIndex: Int? = nil) {
        if refuseWhileTagBatchRuns() { return }
        let op = inLibrarySpelling(op)
        if library.usesCatalogue {
            applyCatalogueTagEdit(op, paths: paths, physicalPageIndex: physicalPageIndex)
            return
        }
        let targets = tagTargets(paths)
        if paths != nil, targets.isEmpty { reportNotInLibrary(); return }
        let reverified = ReaderStages.measure("model.reverifyCacheRows") { reverifyCacheRows(targets) }
        let files = reverified.files
        guard !files.isEmpty else {
            if reverified.rejected > 0 {
                statusMessage = "Could not verify \(reverified.rejected) selected file"
                    + (reverified.rejected == 1 ? "." : "s.")
                announce(statusMessage)
            }
            return
        }
        let rejected = reverified.rejected
        let group = UUID()                       // §12: one ledger group, as it is one undo
        let planned = files.map { (f: $0, delta: TagEditing.userDelta(for: op, given: $0.tags)) }   // a date edit is its check too
            .filter { !$0.delta.isEmpty }
        let retryRoot = rootStore.root
        runTagBatch("Editing tags", count: planned.count,
                    keys: { TagBatch.keys(path: planned[$0].f.url.path, file: AuditLedger.fileNumber(planned[$0].f.url)) },
                    group: group, files: planned.map(\.f.url), written: { $0.result },
                    lane: TagBatch.each { i -> TagBatchWrite in
            let (f, delta) = planned[i]
            let identity = f.liveIdentity()   // §6: capture lazily at edit time, per selected file
            return .attempt(f.url, identity: identity,
                            write: { try TagWriter.apply(delta, to: f.url, expecting: identity) },
                            retry: { identity in
                try TagWriter.apply(delta, to: f.url, expecting: identity) { current, label in
                    TagEditing.userDelta(for: op, given: DocumentTags.parse(raw: current, labelNumber: label)) == delta
                }
            })
        }) { [self] outcomes, stale in
            var changed = 0, failures = rejected, stopped = 0
            var verified: [TagWriteResult] = []
            for i in planned.indices {
                switch outcomes[i] {
                case .wrote(let r):
                    verified.append(r)
                    if !r.isNoOp { changed += 1 }
                case .failed, .retry: failures += 1
                case nil: stopped += 1
                }
            }
            // one O(N+M) overlay pass (was per-file O(N*M))
            library.applyVerifiedWrites(verified.filter { !stale.contains($0.url) })
            if case .addSubject(let subject) = op, verified.contains(where: { DocumentTags.parse(raw: $0.after, labelNumber: $0.afterLabel).subjects.contains(subject) }) {
                // The next Return may precede the background autocomplete refresh.
                subjectSpellingByKey[tagKey(subject)] = subject
            }
            refreshUndoHistory()
            offerTagRetry(outcomes, root: retryRoot)
            statusMessage = "Edited \(changed) file\(changed == 1 ? "" : "s")"
                + (failures > 0 ? "; \(failures) could not update." : ".") + Self.cancelledNote(stopped)
            announce(statusMessage)
        }
    }

    // MARK: Corpus-wide tag rename (D1, Tier-2). Every file carrying `old` gets `old` removed + `new`
    // added, via the audited TagWriter — one grouped undo, partial failures surfaced, never all-or-nothing.

    /// Other apps' renames waiting for Apply or Skip, and withdrawals of ones applied here (W40.tag-rename-suite).
    /// The offers already shown this session, so a later rescan does not show the sheet again for them.
    /// Where the handled lists and the rename groups are kept: nil is the app's own settings; tests pass a suite.
    /// Window ▸ Tags (W40.tag-window-reader): its model once opened, and its list's rebuild state.
    /// The tag Tags ▸ Rename Tag… asked for before the list was built.
    /// How many catalogue records the last save changed (not merely verified), read by its `completed`.

    /// Number of files carrying `tag` (for a Tag Changes offer's count).
    func affectedFileCount(forTag tag: String) -> Int {
        library.files.filter { isInsideMainArchive($0.url) && $0.hasSubject(tag) }.count
    }

    /// Whether some file carries `tag` in another spelling, so renaming it to itself still re-spells it:
    /// the cloud shows the spelling most files use, and that is the one a rename most often unifies on.
    func hasOtherSpellings(of tag: String) -> Bool {
        library.files.contains { f in f.hasSubject(tag) && f.subjects.contains { $0 != tag && isSameTag($0, tag) } }
    }

    /// The tag Tags ▸ Rename Tag… opens the Tags window on: the active tag filter's, else the top visible tag.
    var tagsWindowSeed: String? { filter.subjects.sorted().first ?? tagCloud.first?.tag }

    /// `recording` false when applying another app's change, which is already in the archive's log (W40.tag-rename-suite);
    /// `completed` gets the number of files changed and that could not be once the batch has reported.
    func renameTag(from oldTag: String, to newTag: String, recording: Bool = true,
                   completed: (@MainActor (_ changed: Int, _ failed: Int) -> Void)? = nil) {
        if refuseWhileTagBatchRuns() { return }
        let old = oldTag                                    // tag identity — must match the sheet's
        let typed = newTag.trimmingCharacters(in: .whitespaces)  // affectedFileCount(forTag: oldTag)
        // Renaming into another existing tag merges into it in its spelling; a case-only rename of the
        // same tag is how its spelling is changed, so that keeps the case as typed.
        let new = isSameTag(typed, old) ? typed : spellingForNewTag(typed)
        guard !old.isEmpty, !new.isEmpty, new != old || hasOtherSpellings(of: old) else { completed?(0, 0); return }
        if library.usesCatalogue {
            let paths = library.files.filter { $0.hasSubject(old) }.map(\.path)
            // Recorded, and reported to `completed`, once the save has reported what it wrote. Its id is the journal
            // operation's, so the catalogue's Undo and Redo withdraw and restore it (`tagChangeReversed`).
            let operation = UUID()
            // Every document of a PDF that carries it, as `hasSubject` reads them all (W40.tag-window-reader-multidoc).
            let started = editCatalogueSubjects(paths: paths, operationID: operation,
                                                documents: { $0.contains { isSameTag($0, old) } },
                                                completed: { [weak self] verified in
                if recording, !verified.isEmpty { self?.recordTagChange(id: operation, from: old, to: new) }
                completed?(verified.count, paths.count - verified.count)
            }, allowsRetry: recording, retryRecorded: { [weak self] group in
                self?.recordTagChange(id: group, from: old, to: new)
            }) { subjects in
                if isSameTag(old, new) {
                    return subjects.map { isSameTag($0, old) ? new : $0 }
                }
                let retained = subjects.filter { !isSameTag($0, old) }
                return retained.contains { isSameTag($0, new) } ? retained : retained + [new]
            }
            if !started { completed?(0, max(paths.count, 1)) }
            return
        }
        let reverified = reverifyCacheRows(library.files.filter { $0.hasSubject(old) })
        let affected = reverified.files
        guard !affected.isEmpty else {
            statusMessage = reverified.rejected > 0
                ? "Could not verify \(reverified.rejected) matching file"
                    + (reverified.rejected == 1 ? "." : "s.")
                : "No files carry the tag “\(old)”."
            announce(statusMessage)
            completed?(0, reverified.rejected)
            return
        }
        let rejected = reverified.rejected
        // Capture each affected file's identity now (§6), when the rename is confirmed, then run the conditional
        // fresh-read rename independently. A file replaced under its path while the batch runs, or no longer
        // carrying `old`, is never retagged; one failure does not stop its neighbours.
        let urls = affected.map(\.url)
        let identities = affected.map { $0.liveIdentity() }
        let group = UUID()                                  // §12: one ledger group, as it is one undo
        let retryRoot = rootStore.root
        runTagBatch("Renaming “\(old)”", count: urls.count,
                    keys: { TagBatch.keys(path: urls[$0].path, file: AuditLedger.fileNumber(urls[$0])) },
                    group: group, files: urls, written: { $0.result },
                    lane: TagBatch.each { i -> TagBatchWrite in
            let url = urls[i]
            let identity = identities[i]
            return .attempt(url, identity: identity,
                            write: { try TagWriter.renameToken(from: old, to: new, on: url, expecting: identity) },
                            retry: { try TagWriter.renameToken(from: old, to: new, on: url, expecting: $0) })
        }) { [self] outcomes, stale in
            var changed = 0, failures = rejected, stopped = 0
            var verified: [TagWriteResult] = []
            for i in urls.indices {
                switch outcomes[i] {
                case .wrote(let r):
                    verified.append(r)
                    if !r.isNoOp { changed += 1 }
                case .failed, .retry: failures += 1
                case nil: stopped += 1
                }
            }
            library.applyVerifiedWrites(verified.filter { !stale.contains($0.url) })
            refreshUndoHistory()   // ONE grouped undo
            statusMessage = (failures == 0
                ? "Renamed “\(old)” → “\(new)” on \(changed) file\(changed == 1 ? "" : "s")."
                : "Renamed \(changed); \(failures) could not update.") + Self.cancelledNote(stopped)
            announce(statusMessage)
            // Its id is the ledger group, so this rename's Undo and Redo withdraw and restore it.
            if recording, changed > 0 { recordTagChange(id: group, from: old, to: new) }
            if recording {
                offerTagRetry(outcomes, root: retryRoot) { [weak self] retryGroup in
                    self?.recordTagChange(id: retryGroup, from: old, to: new)
                }
            }
            completed?(changed, failures + stopped)
        }
    }

}
