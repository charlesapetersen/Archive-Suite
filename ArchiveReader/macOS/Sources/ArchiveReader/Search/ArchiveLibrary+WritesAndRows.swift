import Foundation
import ArchiveCoreUI
import Combine
import os
import ArchiveCore

extension ArchiveLibrary {
    // MARK: - Verified writes

    /// Reflect a batch of *verified* `TagWriter` results in the model immediately, so rows leave a
    /// filtered view at once, and stamp them so a walk that started earlier cannot undo them.
    ///
    /// Pass only verified (non-throwing) results — a failed write must not move its row (Safety §11).
    /// The displayed value is `TagWriter`'s re-read `.after`/`.afterLabel` (ground truth), never a
    /// reconstruction from the model's own possibly-stale tags. Display-only: no disk write, no read.
    ///
    /// All five call sites (`mark`, group edit, inline edit, corpus-wide rename, undo) already hand in
    /// exactly that verified value, so this is now a **direct row replacement** rather than an overlay
    /// consulted on every subsequent emission.
    ///
    /// One deliberate behaviour change: a write that leaves the file with **no** Read/Unread tag drops
    /// the row from the library, because the membership predicate no longer holds. Spotlight used to do
    /// this a beat later, on its next update; doing it here is the same end state, immediately, and
    /// without a live query it is the only thing that would.
    func applyVerifiedWrites(_ results: [TagWriteResult]) {
        // A late result from a tag edit started before a mode switch cannot replace a catalogue row.
        guard !usesCatalogue, !results.isEmpty else { return }
        var replacements: [URL: VerifiedWrite] = [:]
        for r in results {
            clock += 1
            let write = VerifiedWrite(after: r.after, afterLabel: r.afterLabel, seq: clock)
            verifiedWrites[r.url] = write
            replacements[r.url] = write
        }
        ReaderStages.measure("library.applyVerifiedWrites") {
            // The written rows alone, found through the row index (W40.fix-reader-change-incremental). A
            // result whose path the index does not hold falls back to the scan by URL this used to be, so
            // a row is never missed because its spelling differs.
            let index = rowIndexForPatch()
            var patch: [(path: String, row: ArchiveFile?)] = []
            var unmatched: [URL: VerifiedWrite] = [:]
            for (url, write) in replacements {
                guard let position = index.position(of: url.path), files[position].url == url else {
                    unmatched[url] = write
                    continue
                }
                let f = files[position]
                patch.append((f.path, CorpusWalker.tracksReadState(write.after)
                              ? Self.rebuilt(f, after: write.after, afterLabel: write.afterLabel) : nil))
            }
            if !unmatched.isEmpty {
                for f in files {
                    guard let write = unmatched[f.url] else { continue }
                    patch.append((f.path, CorpusWalker.tracksReadState(write.after)
                                  ? Self.rebuilt(f, after: write.after, afterLabel: write.afterLabel) : nil))
                }
            }
            commit(patch)
        }
    }

    // MARK: - Row construction

    /// W40.suite-item-types: which Finder colour meant which item type in the root's older material
    /// (`ItemTypePreferences.rootColours`). One root is open at a time, and rows are built in static
    /// functions, some off the main actor, so the value is process-wide behind a lock.
    nonisolated private static let rootItemTypeColoursLock = OSAllocatedUnfairLock<ItemTypeColors>(initialState: .none)
    nonisolated static var rootItemTypeColours: ItemTypeColors {
        rootItemTypeColoursLock.withLock { $0 }
    }

    /// Set the root's colours and re-read every listed row's type through them. Reads nothing from disk:
    /// each row's raw tags and label are re-parsed as they are.
    func setRootItemTypeColours(_ colours: ItemTypeColors) {
        let changed = Self.rootItemTypeColoursLock.withLock { state -> Bool in
            defer { state = colours }
            return state != colours
        }
        guard changed, !usesCatalogue, !files.isEmpty else { return }
        commit(files.map { f in
            (f.path, ArchiveFile(url: f.url, name: f.name, fileType: f.fileType,
                                 tags: Self.parse(f.tags.raw, f.tags.labelNumber),
                                 contentModified: f.contentModified,
                                 contentIdentity: f.contentIdentity, isDataless: f.isDataless,
                                 provenance: f.provenance))
        })
    }

    nonisolated static func parse(_ raw: [String], _ labelNumber: Int?) -> DocumentTags {
        DocumentTags.parse(raw: raw, labelNumber: labelNumber, colours: rootItemTypeColours)
    }

    static func row(_ entry: CorpusEntry, tagNames: [String], labelNumber: Int?) -> ArchiveFile {
        ArchiveFile(url: entry.url,
                    name: entry.url.lastPathComponent,
                    fileType: shortType(uti: entry.contentTypeIdentifier, url: entry.url),
                    tags: parse(tagNames, labelNumber),
                    // `.contentModificationDateKey`, deliberately: a Finder-tag write changes ctime,
                    // not mtime, so this is the right key for the content-index freshness check and
                    // the wrong one for detecting a tag change (plan §5.12).
                    contentModified: entry.contentModified,
                    contentIdentity: entry.fingerprint.map(ContentIdentity.init),
                    isDataless: entry.isDataless,
                    provenance: .disk(readAt: Date()))
    }

    static func row(_ entry: LibraryIndexEntry,
                            provenance: ArchiveFileProvenance) -> ArchiveFile {
        let url = LibraryIndexPath(entry.path).fileURL
        return ArchiveFile(url: url,
                           name: entry.name,
                           fileType: shortType(uti: nil, url: url),
                           tags: parse(entry.tagNames, entry.labelNumber),
                           contentModified: Date(timeIntervalSince1970: entry.fingerprint.mtime),
                           contentIdentity: ContentIdentity(entry.fingerprint),
                           isDataless: entry.fingerprint.isDataless,
                           provenance: provenance)
    }

    static func rebuilt(_ f: ArchiveFile, after: [String], afterLabel: Int?) -> ArchiveFile {
        ArchiveFile(url: f.url, name: f.name, fileType: f.fileType,
                    tags: parse(after, afterLabel),
                    contentModified: f.contentModified,
                    contentIdentity: f.contentIdentity,
                    isDataless: f.isDataless,
                    provenance: .disk(readAt: Date()))
    }

    static func shortType(uti: String?, url: URL) -> String {
        if uti == "com.adobe.pdf" { return "PDF" }
        let ext = url.pathExtension.uppercased()
        return ext.isEmpty ? "File" : ext
    }
}
