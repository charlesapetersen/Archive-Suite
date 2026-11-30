import Foundation
import ArchiveCore

// ============================================================================================
//  TagWriter — Reader's DELTA ADAPTER over ArchiveCore.CoordinatedTagWriter.
//
//  This is the Reader's write surface. Every Reader tag mutation — Read/Unread triage,
//  subject/date/quality edits, group edits — goes through here. It translates Reader-specific
//  delta/color semantics into a transform closure and hands it to the shared primitive.
//  See CLAUDE.md → Safety Protocol.
// ============================================================================================

enum TagWriter {

    // MARK: Public API

    /// Apply a delta to one file's tags, safely. Returns the result (with an inverse for undo), or
    /// throws having made no lasting unintended change. An empty or no-effect delta writes nothing.
    ///
    /// `expecting`: pass the `FileIdentity` captured when the row was discovered/selected to have the
    /// write target's identity re-verified inside coordination (Safety §6); a file moved/replaced
    /// under the same path aborts with `.identityMismatch`. `nil` (default) skips the check.
    static func apply(_ delta: TagDelta, to url: URL, expecting identity: FileIdentity? = nil,
                      onlyIf matches: (([String], Int?) -> Bool)? = nil) throws -> TagWriteResult {
        try recorded(.apply, url, poorOCR: PoorOCRFlagGuard.requested(add: delta.add, remove: delta.remove)) {
            var refused = false
            let result = try journalledWrite(url, expectedIdentity: identity) { current, label in
                if matches?(current, label) == false {
                    refused = true
                    return nil
                }
                var removals = delta.remove
                var additions = delta.add
                var targetLabel = label

                switch delta.color {
                case .set(let c):
                    additions.append(c.tokenName)
                    if let current = FinderLabel(labelNumber: label), current != c {
                        removals.append(current.tokenName)
                    }
                    targetLabel = c.rawValue
                case .clear:
                    if let current = FinderLabel(labelNumber: label) {
                        removals.append(current.tokenName)
                    }
                    targetLabel = 0
                case .restoreLabel(let lbl):
                    targetLabel = lbl
                case nil:
                    break
                }

                // §5 lossless compute — remove matched tokens, keep the rest verbatim & in place.
                var newTags = current.filter { token in
                    !removals.contains { shouldRemoveTag(token, matching: $0) }
                }
                // Append additions not already present in any case (tags that differ only in case are one tag).
                for add in additions where !newTags.contains(where: { isSameTag($0, add) }) {
                    newTags.append(add)
                }

                if newTags == current && normalizedLabel(targetLabel) == normalizedLabel(label) { return nil }
                return (newTags, targetLabel)
            }
            if refused { throw ManualReviewError.changedInput(url.lastPathComponent) }
            return result
        }
    }

    /// Undo/restore path: apply an OCCURRENCE-AWARE (multiset) inverse to one file's tags. Unlike the
    /// set-based `apply(_:to:)` above — whose add step appends a token only when ABSENT (see line ~52), so
    /// it can never re-introduce a duplicate even given a correct inverse — this restores each token's exact
    /// OCCURRENCE COUNT. It runs as a **bounded reconcile step**: the transform receives the FRESH on-disk
    /// state (read inside `CoordinatedTagWriter`'s coordination block, §2/§3) and reconciles the delta
    /// against it by multiset count. Safety §9 holds: only the tokens named in the delta are touched, each by
    /// no more than its listed multiplicity, so an unrelated concurrent edit — and any extra copy a
    /// concurrent edit added of a *named* token — survives. Occurrence-only (count, not order; macOS reorders
    /// tags on write anyway, and the SPEC compares tag arrays as a multiset).
    ///
    /// The `TagOccurrenceDelta` consumed here is only ever an undo inverse (`tagOccurrenceInverse`), whose
    /// `color` is `.restoreLabel(_:)` or nil and whose color-TOKEN changes already ride in the add/remove
    /// multisets — so color here only restores the label number (mirroring `.restoreLabel` in `apply`); the
    /// `.set`/`.clear` arms are handled defensively but never arise on this path. `expecting:` re-verifies §6
    /// identity exactly like `apply`. Read/Unread tokens are matched EXACTLY (not case-folded): the inverse
    /// carries the exact token read from disk, so exact match both restores correctly and avoids disturbing a
    /// token a concurrent edit re-cased.
    ///
    /// `undoing` is the change the inverse reverses (W45.undo-still-applied). The inverse never moves a
    /// token's count past the count it had before that change: a token someone has put back since is not
    /// added again, and a second undo of the same step (an undo line that never reached the ledger, or
    /// another running copy undoing it at the same moment; the coordinated write serializes the two, so
    /// the later one reads the earlier one's result) writes nothing. The label is restored only while it
    /// still reads as the change left it; when someone has changed it since, the colour tokens in the
    /// inverse are left alone too, so a file never ends with a second colour token beside the new one.
    ///
    /// A redo is this same step on an undo's line (`op: .redo`): its inverse, against the tags before the
    /// undo (W40.fix-reader-redo).
    static func applyOccurrence(_ delta: TagOccurrenceDelta, to url: URL,
                                expecting identity: FileIdentity? = nil,
                                undoing change: UndoneChange,
                                op: AuditLedger.Operation = .undo) throws -> TagWriteResult {
        try recorded(op, url, poorOCR: PoorOCRFlagGuard.requested(add: delta.add, remove: delta.remove)) {
            try journalledWrite(url, expectedIdentity: identity) { current, label in
            var targetLabel = label
            switch delta.color {
            case .restoreLabel(let lbl): targetLabel = lbl
            case .set(let c):            targetLabel = c.rawValue      // never produced by an inverse; defensive
            case .clear:                 targetLabel = 0               // "
            case nil:                    break
            }
            let colourChangedSince = delta.color != nil
                && normalizedLabel(label) != normalizedLabel(change.afterLabel)
            if colourChangedSince { targetLabel = label }
            let colourTokens: Set<String> = colourChangedSince ? Set(FinderLabel.allCases.map(\.tokenName)) : []

            // §9 occurrence-precise reconcile against the FRESH read: strip at most the listed number of
            // occurrences of each removed token (a copy a concurrent edit added survives), keep every other
            // token verbatim & in place, then append at most the listed occurrences of each added token —
            // this last step is what re-introduces a duplicate the set path (line ~52) refuses to. Neither
            // step takes a token past its count before the change.
            func count(_ tags: [String]) -> [String: Int] { tags.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
            let was = count(change.before), now = count(current)
            var removalBudget: [String: Int] = [:]
            for (t, n) in count(delta.remove) where !colourTokens.contains(t) {
                removalBudget[t] = min(n, max(0, now[t, default: 0] - was[t, default: 0]))
            }
            var additionBudget: [String: Int] = [:]
            for (t, n) in count(delta.add) where !colourTokens.contains(t) {
                additionBudget[t] = min(n, max(0, was[t, default: 0] - now[t, default: 0]))
            }
            var newTags: [String] = []
            newTags.reserveCapacity(current.count + delta.add.count)
            for token in current {
                if let n = removalBudget[token], n > 0 { removalBudget[token] = n - 1 }  // cancel one occurrence
                else { newTags.append(token) }                                           // keep verbatim
            }
            for token in delta.add {
                if let n = additionBudget[token], n > 0 { additionBudget[token] = n - 1; newTags.append(token) }
            }

            if newTags == current && normalizedLabel(targetLabel) == normalizedLabel(label) { return nil }
            return (newTags, targetLabel)
        } }
    }

    /// The change an undo reverses, as `applyOccurrence(undoing:)` checks the fresh read against it: the
    /// tags before the change and the label after it.
    struct UndoneChange: Sendable {
        let before: [String]
        let afterLabel: Int?
        init(before: [String], afterLabel: Int?) { self.before = before; self.afterLabel = afterLabel }
        init(_ r: TagWriteResult) { self.init(before: r.before, afterLabel: r.afterLabel) }
    }

    /// Apply the same delta to a group of files. Each file is an INDEPENDENT, idempotent unit — never
    /// all-or-nothing. Returns a per-file Result so the caller can surface partial failures.
    /// (No §6 identity check on this path — group edits that want it use the `to items:` overload below,
    /// passing a per-file `FileIdentity` captured at selection/edit.)
    static func apply(_ delta: TagDelta, to urls: [URL]) -> [(url: URL, result: Result<TagWriteResult, Error>)] {
        urls.map { url in (url, Result { try apply(delta, to: url) }) }
    }

    /// Group apply WITH per-file §6 identity re-verification — the identity-carrying sibling of the
    /// `to urls:` overload above, for the group/batch call sites (e.g. corpus-wide tag rename). Each
    /// `(url, identity)` pair is an INDEPENDENT, idempotent unit (never all-or-nothing): the file is
    /// tagged only if the resolved write target still matches the captured `identity`; a `nil` identity
    /// skips the check for that file, exactly like the single-file default. An identity mismatch surfaces
    /// as `.failure(TagWriteError.identityMismatch)` for that one file while the rest still apply. The
    /// returned array is 1:1 and in the same order as `items`.
    static func apply(_ delta: TagDelta,
                      to items: [(url: URL, identity: FileIdentity?)]
    ) -> [(url: URL, result: Result<TagWriteResult, Error>)] {
        items.map { item in (item.url, Result { try apply(delta, to: item.url, expecting: item.identity) }) }
    }

    /// Fast-path triage: set Read/Unread by swapping the existing token.
    /// By default does NOT add a read-state token to a file that has none (protects box/folder
    /// markers, Safety §10); pass `addIfMissing: true` for an explicit "mark Read" on such files.
    static func setReadState(_ target: ReadState, on url: URL, addIfMissing: Bool = false,
                             expecting identity: FileIdentity? = nil) throws -> TagWriteResult {
        try recorded(.readState, url) { try journalledWrite(url, expectedIdentity: identity) { current, label in
            let hasReadState = current.contains { isReadStateWord($0) }
            guard hasReadState || addIfMissing else { return nil }
            let alreadyTarget = current.contains { isSameTag($0, target.rawValue) }
            let hasOpposite = current.contains { isReadStateWord($0) && !isSameTag($0, target.rawValue) }
            if alreadyTarget && !hasOpposite { return nil }
            var newTags = current.filter { !isReadStateWord($0) }
            newTags.append(target.rawValue)
            if newTags == current { return nil }
            return (newTags, label)
        } }
    }

    /// Conditional corpus-wide rename. The selection that nominated `url` may have come from a
    /// persisted cache, so it is not authority that `old` is still present. Re-check inside the same
    /// coordinated fresh-read transform that writes; if the token disappeared meanwhile, return a
    /// verified no-op instead of unconditionally adding `new` to the wrong selection set.
    /// `old` is matched by tag identity, so every case of it goes; a case-only rename re-spells the tag,
    /// and a file already carrying exactly `new` alone is left unwritten (W40.fix-tags-case-insensitive).
    static func renameToken(from old: String, to new: String, on url: URL,
                            expecting identity: FileIdentity? = nil) throws -> TagWriteResult {
        try recorded(.rename, url, poorOCR: PoorOCRFlagGuard.requested(add: [new], remove: [old])) { try journalledWrite(url, expectedIdentity: identity) { current, label in
            guard current.contains(where: { shouldRemoveTag($0, matching: old) }) else { return nil }
            var renamed = current.filter { !shouldRemoveTag($0, matching: old) }
            if !renamed.contains(where: { isSameTag($0, new) }) { renamed.append(new) }
            if multisetEqual(renamed, current) { return nil }
            return (renamed, label)
        } }
    }

    /// A change from the Tags window (W40.tag-window-reader): a rename, merge or remove as ArchiveCore
    /// `TagChangePlan`, made on the FRESH read inside coordination (`plan.applied(to:)`), so a tag added since the
    /// window listed the file is kept, and a file that no longer carries a source tag is left unwritten. Only the
    /// source tags' tokens move; the suite's own tokens and the label never do.
    static func applyPlan(_ plan: TagChangePlan, on url: URL, expecting identity: FileIdentity? = nil) throws -> TagWriteResult {
        let op: AuditLedger.Operation = plan.kind == .remove ? .apply : .rename
        return try recorded(op, url, poorOCR: PoorOCRFlagGuard.requested(add: plan.target.map { [$0] } ?? [],
                                                                         remove: plan.sources)) {
            try journalledWrite(url, expectedIdentity: identity) { current, label in
                plan.applied(to: current).map { ($0, label) }
            }
        }
    }

    /// The shared writer, with the action's write-ahead intent made durable once the transform has
    /// decided to write, inside coordination and before any tag reaches the disk
    /// (W40.fix-reader-ledger-durability). A no-op or a refused write journals nothing.
    private static func journalledWrite(_ url: URL, expectedIdentity identity: FileIdentity?,
                                        transform: ([String], Int?) -> ([String], Int?)?) throws -> TagWriteResult {
        try CoordinatedTagWriter.write(url, expectedIdentity: identity) { current, label in
            let change = transform(current, label)
            if change != nil { AuditLedger.shared.writeAhead(url) }
            return change
        }
    }

    /// Safety §12: every verified write that changed something gets one audit-ledger line. A write that
    /// failed after it may have reached the disk gets a line too, marked with the error: a failed
    /// post-write verification, or a raw Foundation error from the label write, which comes after the
    /// tag write. `unreadable`, `identityMismatch` and `coordinationFailed` are refused before any write
    /// and leave nothing to record.
    ///
    /// `poorOCR` is the value the write asks for `OCR Poor` when its delta names the tag: the write then runs under
    /// the shared flag protocol (`PoorOCRFlagGuard`, W44.reocr-reader), whose lock is taken before coordination, and
    /// the ledger line carries what it recorded.
    private static func recorded(_ op: AuditLedger.Operation, _ url: URL, poorOCR: Bool? = nil,
                                 _ write: () throws -> TagWriteResult) throws -> TagWriteResult {
        // An unbound write is its own action, journalled like any other: intent before, done after.
        guard AuditLedger.context != nil else {
            return try AuditLedger.withContext(group: UUID()) { try recorded(op, url, poorOCR: poorOCR, write) }
        }
        // Bind the persisted inode to the object present before the write. Capturing only after
        // coordination could record a replacement's identity against the original file's inverse.
        let number = AuditLedger.fileNumber(url)
        let identity = FileIdentity.capture(url)
        let stableBefore = number != nil && AuditLedger.fileNumber(url) == number
        do {
            var flag: PoorOCRFlagGuard.Record?
            let result = try PoorOCRFlagGuard.run(requested: poorOCR, url: url, record: &flag, write)
            let sameObject = identity.flatMap { original in
                FileIdentity.capture(result.url).map { $0.matches(original) }
            } == true
            let recordedFile = stableBefore && sameObject && AuditLedger.fileNumber(result.url) == number ? number : nil
            AuditLedger.shared.record(op, result, file: recordedFile, flag: flag)
            return result
        } catch let error as PoorOCRFlagGuard.Refusal {
            throw error   // refused before any tag write: nothing to record
        } catch let error as TagWriteError {
            if case .verificationFailed(let why) = error { AuditLedger.shared.recordUnverified(op, url, why) }
            throw error
        } catch {
            AuditLedger.shared.recordUnverified(op, url, String(describing: error))
            throw error
        }
    }
}
