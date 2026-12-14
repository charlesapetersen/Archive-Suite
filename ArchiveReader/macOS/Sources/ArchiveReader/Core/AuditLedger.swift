import Foundation
import ArchiveCoreUI
import ArchiveCore
import os

// ============================================================================================
//  AuditLedger — Safety Protocol §12: an append-only record of every tag change the Reader makes.
//
//  One JSON line per VERIFIED, non-no-op `TagWriter` result, appended after the write returns.
//  Written to the Reader's own container (Application Support), never inside the archive: the
//  ledger's location is derived from the app's support directory and nothing else, so no scanned
//  URL can steer it. A failed write throws before it gets here, so the ledger holds only changes
//  that are on disk. A ledger that cannot be appended to never fails the tag write that already
//  happened; the error is logged.
//
//  Each line carries what the durable undo source needs (§9: undo is the inverse DELTA applied to a
//  fresh read, never a stored full array): the path, a bookmark, the file's device/inode at write
//  time, before/after tags and labels, the forward occurrence delta, its inverse, and a `group` so a
//  bulk action stays one undo step. An undo is itself a change and gets its own line, naming the
//  group it undoes in `undoes`.
//
//  Redo (W40.fix-reader-redo) is the undo of an undo: the undo's own lines carry the inverse of what
//  the undo wrote, and redo applies it to a fresh read the same way undo applies its inverse. A redo
//  is journalled like a forward action and names the undo it reverses in `redoes`; it is an undo
//  source again. Redo is offered only for the undos newer than the newest forward change, so a new
//  change ends it.
//
//  Durability (W40.fix-reader-ledger-durability). A forward action is write-ahead journalled: before
//  its first tag write, a synchronized `actionIntent` line names the group; once every record of the
//  action has been appended, a synchronized `actionDone` closes it. The records between them are not
//  synchronized one by one: the closing `fsync` makes them durable together. An intent with no
//  `actionDone` after it (the process or the machine died mid-action, or a record could not be
//  appended) is not closed. The intent lists the files the action expects to write (the caller declares
//  them; a write to a file it did not declare synchronizes another intent naming that file first), so
//  after a crash only those files are in doubt (W49.reader-undo-after-crash): an unclosed action whose
//  every listed file has its record and still reads as that record's after-state counts as complete;
//  otherwise neither the action nor any older change to a file it listed or recorded (nor one by the same
//  process, which ran beside it) is offered, while older actions on other files stay undoable. The live file is closed off as a numbered segment beside it
//  once it passes `segmentByteLimit`. Undo reads newest first as far as its 100-group window needs.
//  An explicit Settings action can prune eligible closed segments beyond that window.
// ============================================================================================

final class AuditLedger: @unchecked Sendable {

    static let shared = AuditLedger(fileURL: AuditLedger.defaultFileURL())

    /// The batch an entry belongs to, and the batch an undo reverses. Bound by the caller around a
    /// group of writes (`withContext`); an unbound write is its own single-entry group.
    struct Context: Sendable {
        var group: UUID
        var undoes: UUID?
        var redoes: UUID? = nil
        var journal: ActionJournal? = nil
    }
    @TaskLocal static var context: Context?

    /// Groups whose journal is open in this process: an action still running is never offered, nor proven
    /// complete by its files, which it may not have finished writing.
    private static let runningActions = OSAllocatedUnfairLock(initialState: Set<UUID>())

    /// Run `body` with every ledger entry it produces tagged with `group` (and `undoes` / `redoes`). A
    /// forward action or a redo is journalled (`writeAhead`), since either is an undo source; an undo is
    /// not, because `beginUndo` consumed its group durably first and an undo write is never itself an undo
    /// source. `files` are the files the action expects to write, listed in its intent: a bulk action
    /// declares them so that its intent costs one synchronized append, not one per file.
    static func withContext<T>(group: UUID, undoes: UUID? = nil, redoes: UUID? = nil, files: [URL] = [],
                               _ body: () throws -> T) rethrows -> T {
        // Nested inside the same action: keep its journal, so one `actionDone` cannot close the other's intent.
        if let outer = context, outer.group == group, outer.undoes == undoes, outer.redoes == redoes {
            return try body()
        }
        let journal = undoes == nil ? ActionJournal(group: group, declared: files) : nil
        defer { journal?.close() }
        return try $context.withValue(Context(group: group, undoes: undoes, redoes: redoes, journal: journal),
                                      operation: body)
    }

    /// `withContext` for a batch whose writes run in child tasks (`TagBatch`, W49.reader-batch-writes-async):
    /// every child inherits the context, and the journal closes only once `body`, and so every child, has returned.
    static func withBatchContext<T: Sendable>(group: UUID, undoes: UUID? = nil, redoes: UUID? = nil, files: [URL] = [],
                                              _ body: @Sendable () async -> T) async -> T {
        let journal = undoes == nil ? ActionJournal(group: group, declared: files) : nil
        defer { journal?.close() }
        return await $context.withValue(Context(group: group, undoes: undoes, redoes: redoes, journal: journal)) {
            await body()
        }
    }

    /// The write-ahead state of one forward action: whether its intent is durable, and whether any of
    /// its records failed (then the action is never closed, and its intent stays open), and which files its
    /// intents have listed.
    final class ActionJournal: @unchecked Sendable {
        let group: UUID
        private let declared: [URL]
        private let openLock = NSLock()
        private let stateLock = NSLock()
        private var ledger: AuditLedger?
        private var incomplete = false
        private var listedPaths: Set<String> = []
        private var listedFiles: Set<FileNumber> = []

        init(group: UUID, declared: [URL] = []) {
            self.group = group
            self.declared = declared
            AuditLedger.runningActions.withLock { _ = $0.insert(group) }
        }

        /// Held across the append, so a second write of the same action cannot start before the intent
        /// naming its file is synchronized. The first write lists every declared file and its own. A later
        /// write to a file no intent has listed lists it in an extending intent first, also once a record
        /// has failed, so a crash never leaves a written file outside every intent of its action.
        func open(on ledger: AuditLedger, for url: URL) {
            openLock.withLock {
                let (current, failed) = stateLock.withLock { (self.ledger, incomplete) }
                let number = AuditLedger.fileNumber(url)
                if let current {
                    // By device/inode when the file has one: a path listed for another object does not list it.
                    let listed = stateLock.withLock {
                        number.map(listedFiles.contains) ?? listedPaths.contains(url.path)
                    }
                    if !listed {
                        list([AuditLedger.IntentFile(path: url.path, file: number)], extending: true, on: current)
                    }
                } else if !failed {
                    // Not opened yet, or already closed: a write after close opens a new intent that is never
                    // closed. A first intent that failed leaves nothing to extend; the in-process gap covers it.
                    var seen: Set<String> = []
                    let files = (declared + [url]).filter { seen.insert($0.path).inserted }.map {
                        AuditLedger.IntentFile(path: $0.path,
                                               file: $0.path == url.path ? number : AuditLedger.fileNumber($0))
                    }
                    if list(files, extending: false, on: ledger) { stateLock.withLock { self.ledger = ledger } }
                }
            }
        }

        @discardableResult
        private func list(_ files: [AuditLedger.IntentFile], extending: Bool, on ledger: AuditLedger) -> Bool {
            var intent = AuditLedger.marker(.actionIntent, group: group)
            intent.files = files
            intent.launch = AuditLedger.launch
            if extending { intent.extends = true }
            guard ledger.append(intent, synchronize: true, recordsChange: true) else {
                markIncomplete()
                return false
            }
            stateLock.withLock {
                for f in files {
                    listedPaths.insert(f.path)
                    if let n = f.file { listedFiles.insert(n) }
                }
            }
            return true
        }

        func markIncomplete() { stateLock.withLock { incomplete = true } }

        /// A failed close leaves the intent open, which is the safe direction: it reads as a barrier.
        /// A write after close (a task that outlived the action) writes a new intent that is never
        /// closed: a barrier, never a record outside any journalled action.
        /// Under `openLock`, so a write after close cannot put its new intent before the `actionDone`.
        func close() {
            openLock.withLock {
                let ledger: AuditLedger? = stateLock.withLock {
                    defer { self.ledger = nil }
                    return incomplete ? nil : self.ledger
                }
                ledger?.append(AuditLedger.marker(.actionDone, group: group), synchronize: true)
                AuditLedger.runningActions.withLock { _ = $0.remove(group) }
            }
        }
    }

    enum Operation: String, Codable, Sendable {
        case apply, readState, rename, undo, undoAttempt, historyBarrier, actionIntent, actionDone,
             redo, redoAttempt
    }

    struct Delta: Codable, Equatable, Sendable {
        var add: [String]
        var remove: [String]
        /// The Finder label number to set, when the change sets one; nil = label untouched.
        var label: Int?
    }

    struct FileNumber: Codable, Hashable, Sendable {
        var device: Int64
        var inode: UInt64
    }

    /// One file an action's intent expects to write: its path, and its device/inode when it had one.
    struct IntentFile: Codable, Hashable, Sendable {
        var path: String
        var file: FileNumber?
    }

    struct Entry: Codable, Equatable, Sendable {
        var v: Int
        var timestamp: Date
        var op: Operation
        var group: UUID
        var undoes: UUID?
        var path: String
        var bookmark: Data?
        var file: FileNumber?
        var before: [String]
        var after: [String]
        var beforeLabel: Int?
        var afterLabel: Int?
        var delta: Delta
        var inverse: Delta
        /// Set when the write failed its post-write verification: the tags may or may not have changed,
        /// `before`/`after`/`delta`/`inverse` are empty, and the entry is never an undo source.
        var unverified: String?
        /// Set on a forward entry re-recorded by `keepForRetry`: the group whose undo first failed (or was
        /// cancelled) for this file, kept through later retries, and which attempt the next undo of it will be (the original undo was attempt 1).
        var retryOf: UUID?
        var attempt: Int?
        /// Set on a redo's lines and its `redoAttempt` marker: the undo group the redo reverses.
        var redoes: UUID?
        /// W44.reocr-reader: set when the write named `OCR Poor` and ran under the shared flag protocol: the file's
        /// root GUID and relative path, the operation, and the flag generation before and after.
        var flag: PoorOCRFlagGuard.Record? = nil
        /// On an `actionIntent`: the files the action expects to write, and whether this intent extends an
        /// earlier one of the same action (a write to a file the first did not list). An intent without
        /// `files` is a full barrier, as every intent was before W49.reader-undo-after-crash.
        var files: [IntentFile]? = nil
        var extends: Bool? = nil
        /// On an `actionIntent`: the process that wrote it. An action that ran beside a crashed one in the same
        /// process may have written a listed file before the crashed action's unrecorded write did.
        var launch: UUID? = nil
    }

    /// This process, as named in each intent it writes.
    static var launch: UUID { currentLaunch.withLock { $0 } }
    private static let currentLaunch = OSAllocatedUnfairLock(initialState: UUID())

    /// What a relaunch changes for the ledger, for tests that write after a simulated crash.
    static func simulateRelaunch() { currentLaunch.withLock { $0 = UUID() } }

    private let lock = NSLock()
    private var _fileURL: URL
    private var _hasRecordingGap = false
    private var _proven: [UUID: Int] = [:]   // unclosed actions whose files proved them complete, and on how many lines
    private var _recordingFailureCount: UInt64 = 0
    private var _segmentByteLimit: UInt64 = 4 << 20
    private static let log = Logger(subsystem: "com.archivelabapp.reader", category: "AuditLedger")

    init(fileURL: URL) { _fileURL = fileURL }

    var fileURL: URL {
        get { lock.withLock { _fileURL } }
        set { lock.withLock { _fileURL = newValue; _hasRecordingGap = false } }
    }

    /// A successful change missing from the ledger makes older inverses unsafe to offer as “last”.
    var hasRecordingGap: Bool { lock.withLock { _hasRecordingGap } }
    var recordingFailureCount: UInt64 { lock.withLock { _recordingFailureCount } }

    /// Size past which the live file becomes a numbered segment before the next append. About 4,000
    /// changes; it bounds what one undo refresh decodes, not what the disk keeps.
    var segmentByteLimit: UInt64 {
        get { lock.withLock { _segmentByteLimit } }
        set { lock.withLock { _segmentByteLimit = newValue } }
    }

    /// `~/Library/Containers/com.archivelabapp.reader/Data/Library/Application Support/ArchiveReader/
    /// audit-ledger.jsonl` in the sandboxed app. The unit-test host, and a UITest launch (which passes
    /// `-ARUITestRootPath` on the command line), get a per-launch scratch file, so tests never add lines
    /// to the owner's ledger: both run as `com.archivelabapp.reader` and share its container.
    /// The process ID alone is not unique: the container's tmp outlives the process, and a VM booted the
    /// same way each time hands the app the same PID again, so a fresh launch inherited an older run's
    /// undoable history (W40.fix-reader-vm-nav-red). Fixed for the life of the process. A UITest that
    /// relaunches the app and needs its history back passes its own `-ARUITestLedgerID` (DEBUG only), as
    /// `UndoFocusUITests` does to press ⌘Z straight after a relaunch (W40.fix-reader-undo-focus).
    static let testLaunchID: String = {
#if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-ARUITestRootPath"), let i = args.firstIndex(of: "-ARUITestLedgerID"), i + 1 < args.count {
            let id = args[i + 1].filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            if !id.isEmpty { return "shared-\(id)" }
        }
#endif
        return "\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
    }()

    static func defaultFileURL() -> URL {
        if ArchiveTestHost.isUnitTestHost || ProcessInfo.processInfo.arguments.contains("-ARUITestRootPath") {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("ArchiveReaderTestLedger-\(testLaunchID)", isDirectory: true)
                .appendingPathComponent("audit-ledger.jsonl")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("ArchiveReader", isDirectory: true)
            .appendingPathComponent("audit-ledger.jsonl")
    }

    // MARK: Recording

    /// Called by `TagWriter` before each write of a forward action: the first one of the action
    /// synchronizes the action's intent. A failure to write it warns and disables older undo like a
    /// failed record, and the write still goes ahead.
    func writeAhead(_ url: URL) {
        Self.context?.journal?.open(on: self, for: url)
    }

    static func marker(_ op: Operation, group: UUID) -> Entry {
        let none = Delta(add: [], remove: [], label: nil)
        return Entry(v: 1, timestamp: Date(), op: op, group: group, undoes: nil, path: "", bookmark: nil,
                     file: nil, before: [], after: [], beforeLabel: nil, afterLabel: nil, delta: none,
                     inverse: none, unverified: nil)
    }

    /// Append one line for a verified write. A no-op result records nothing.
    func record(_ op: Operation, _ r: TagWriteResult, file: FileNumber?, flag: PoorOCRFlagGuard.Record? = nil) {
        guard !r.isNoOp else { return }
        let ctx = Self.context ?? Context(group: UUID(), undoes: nil)
        let entry = Entry(
            v: 1, timestamp: Date(), op: op, group: ctx.group, undoes: ctx.undoes,
            path: r.url.path,
            bookmark: try? r.url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
            file: file,
            before: r.before, after: r.after, beforeLabel: r.beforeLabel, afterLabel: r.afterLabel,
            delta: Self.forwardDelta(r),
            inverse: Delta(add: r.occurrenceInverse.add, remove: r.occurrenceInverse.remove,
                           label: Self.label(of: r.occurrenceInverse.color)),
            unverified: nil, redoes: ctx.redoes, flag: flag)
        append(entry, recordsChange: true)
    }

    /// Append one line for a write that failed its post-write re-read (`.verificationFailed`).
    /// The change may or may not be on disk, so the action is never closed: its intent stays a barrier
    /// and no older inverse is offered across it.
    func recordUnverified(_ op: Operation, _ url: URL, _ why: String) {
        Self.context?.journal?.markIncomplete()
        let ctx = Self.context ?? Context(group: UUID(), undoes: nil)
        let none = Delta(add: [], remove: [], label: nil)
        append(Entry(
            v: 1, timestamp: Date(), op: op, group: ctx.group, undoes: ctx.undoes, path: url.path,
            bookmark: try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
            file: Self.fileNumber(url), before: [], after: [], beforeLabel: nil, afterLabel: nil,
            delta: none, inverse: none, unverified: why, redoes: ctx.redoes), recordsChange: true)
    }

    @discardableResult
    func append(_ entry: Entry, synchronize: Bool = false, recordsChange: Bool = false) -> Bool {
        do {
            var line = try Self.encoder.encode(entry)
            line.append(0x0A)
            try lock.withLock {
                let url = _fileURL
                let fm = FileManager.default
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try withLedgerWriteLock(url) {
                    closeSegmentIfFull(url)
                    if !fm.fileExists(atPath: url.path) {
                        // A new, empty ledger file in the app's own support directory — never a corpus path.
                        _ = fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    }
                    // Once storage recovers, persist a boundary before accepting newer actions. Never
                    // expose an older inverse across a successful but unrecorded (or uncertain) change.
                    let hadGap = _hasRecordingGap
                    if hadGap {
                        var prefix = try Self.encoder.encode(Self.marker(.historyBarrier, group: UUID()))
                        prefix.append(0x0A)
                        line.insert(contentsOf: prefix, at: 0)
                    }
                    // Append-only: seek to the end and add one line; nothing already written is touched. A
                    // crash mid-append can leave a last line with no newline; start a fresh line after it, so
                    // the torn fragment costs only itself and not the entry written next.
                    if Self.endsMidLine(url) { line.insert(0x0A, at: 0) }
                    let handle = try Self.appendHandle(url)
                    defer { try? handle.close() }
                    try handle.write(contentsOf: line)
                    if synchronize || hadGap { try Self.flushToStorage(handle) }
                }
                _hasRecordingGap = false
            }
            return true
        } catch {
            lock.withLock {
                if recordsChange {
                    _hasRecordingGap = true
                    _recordingFailureCount &+= 1
                }
            }
            if recordsChange { Self.context?.journal?.markIncomplete() }
            Self.log.error("audit ledger append failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // MARK: Reading

    /// Every entry in file order, segments included, without the write-ahead journal's markers. A line
    /// that does not decode (a torn last line after a crash) is skipped, never fatal: the rest of the
    /// history stays readable.
    func entries() -> [Entry] {
        allEntries().filter { $0.op != .actionIntent && $0.op != .actionDone }
    }

    /// `entries()` with the journal's `actionIntent` / `actionDone` markers.
    func allEntries() -> [Entry] {
        historyFilesNewestFirst().reversed().flatMap { Self.decodeEntries($0) ?? [] }
    }

    /// The live file first, then its segments from the newest.
    private func historyFilesNewestFirst() -> [URL] {
        let url = fileURL
        return [url] + Self.segments(of: url).reversed().map(\.url)
    }

    /// nil when a file that exists cannot be read: skipping it would expose older history across it.
    private static func decodeEntries(_ url: URL) -> [Entry]? {
        guard let data = try? Data(contentsOf: url) else {
            return FileManager.default.fileExists(atPath: url.path) ? nil : []
        }
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Entry.self, from: Data($0)) }
    }

    /// Latest 100 forward actions in this archive, including consumed actions in the bound. Counting
    /// only pending actions would resurrect older history each time the most recent action was undone.
    static let undoGroupLimit = 100

    func undoGroups(in root: URL) -> [[Entry]] { undoGroups(in: [root]) }

    /// `undoGroups(in:)` over every tree Reader may tag: MAIN, and the JPEGS tree for read state
    /// (W40.reader-jpeg-read).
    func undoGroups(in roots: [URL]) -> [[Entry]] {
        guard !hasRecordingGap else { return [] }
        var consumed = Set<UUID>()
        var closed = Set<UUID>()
        var order: [UUID] = []
        var groups: [UUID: [Entry]] = [:]
        var positions: [UUID: [Int]] = [:]          // each group member's line, counted from the newest
        var unclosed: [UUID: UnclosedAction] = [:]  // journalled lines read before their `actionDone`
        var launches: [UUID: UUID] = [:]            // the process each action's intents name
        var position = 0
        var stoppedEarly = false                    // at a barrier or a full window, not the start of history
        let files = historyFilesNewestFirst()
        history: for file in files {
          guard let lines = Self.decodeEntries(file) else { return [] }
          for entry in lines.reversed() where entry.v == 1 {
            position += 1
            if entry.op == .historyBarrier { stoppedEarly = true; break history }
            if entry.op == .actionDone { closed.insert(entry.group); continue }
            // A line of an action read before its `actionDone` (none, or a write after it): the action's
            // files are in doubt unless they prove it complete. Undo lines are not journalled.
            let journalled = entry.undoes == nil && entry.op != .undoAttempt && entry.op != .redoAttempt
            if journalled, !closed.contains(entry.group) || unclosed[entry.group] != nil {
                unclosed[entry.group, default: UnclosedAction(newest: position)].note(entry, at: position)
            }
            if entry.op == .actionIntent {
                if let launch = entry.launch { launches[entry.group] = launch }
                if entry.files != nil || closed.contains(entry.group) { continue }
                // An intent that lists no files left unclosed: any change may be on disk unrecorded.
                // Offer neither this action nor anything older.
                groups[entry.group] = nil
                order.removeAll { $0 == entry.group }
                stoppedEarly = true
                break history
            }
            if entry.unverified != nil { continue }
            if let undone = entry.undoes { consumed.insert(undone); continue }
            guard entry.op != .undo && entry.op != .undoAttempt && entry.op != .redoAttempt,
                  Self.isContained(entry, in: roots)
            else { continue }
            if groups[entry.group] == nil {
                guard order.count < Self.undoGroupLimit else { stoppedEarly = true; break history }
                order.append(entry.group)
                groups[entry.group] = []
            }
            // Already reversed: undo multiple writes to the same file in reverse write order.
            groups[entry.group, default: []].append(entry)
            positions[entry.group, default: []].append(position)
          }
        }
        // Another running copy cut a segment while this one read: the files read may have skipped its
        // newest lines. Offer nothing; the next refresh reads the settled files.
        guard historyFilesNewestFirst() == files else { return [] }
        let held = withheld(unclosed, groups: groups, positions: positions, launches: launches,
                                     stoppedEarly: stoppedEarly)
        return order.reversed().filter { !consumed.contains($0) && !held.contains($0) }.compactMap { groups[$0] }
    }

    /// What the history read of one action whose `actionDone` it did not reach first: its intents' files,
    /// its records (newest first) and any unverified line. Positions count lines from the newest.
    private struct UnclosedAction {
        var newest: Int
        var oldest = 0
        var lines = 0
        var opened = false           // its first (not extending) intent was read
        var intents = 0
        var listedPaths: Set<String> = []
        var listedFiles: Set<FileNumber> = []
        var records: [Entry] = []
        var unverified: [Entry] = []

        mutating func note(_ entry: Entry, at position: Int) {
            oldest = position
            lines += 1
            if entry.op == .actionIntent {
                intents += 1
                if entry.extends != true { opened = true }
                for f in entry.files ?? [] {
                    listedPaths.insert(f.path)
                    if let n = f.file { listedFiles.insert(n) }
                }
            } else if entry.unverified != nil {
                unverified.append(entry)
            } else {
                records.append(entry)
            }
        }

        var paths: [String] { Array(listedPaths) + (records + unverified).map(\.path) }
        var numbers: [FileNumber] { Array(listedFiles) + (records + unverified).compactMap(\.file) }

        /// Every listed file has its record, every record its listed file, nothing is unverified, and each
        /// file is still the recorded object and reads as its newest record's after-state: whatever was lost
        /// was only the `actionDone`. Reads the files, so only for an action with no `actionDone`.
        func provenComplete() -> Bool {
            guard opened, unverified.isEmpty, !records.isEmpty else { return false }
            let recordedPaths = Set(records.map(\.path))
            guard listedPaths.allSatisfy({ recordedPaths.contains($0) }),
                  records.allSatisfy({ listedPaths.contains($0.path) || $0.file.map(listedFiles.contains) == true })
            else { return false }
            var checked: Set<String> = []
            for record in records where checked.insert(record.path).inserted {
                let url = URL(fileURLWithPath: record.path)
                guard let number = record.file, AuditLedger.fileNumber(url) == number,
                      case let .success(names, label) = TagReading.read(url),
                      multisetEqual(names, record.after), (label ?? 0) == (record.afterLabel ?? 0)
                else { return false }
            }
            return true
        }
    }

    /// The offered groups an unclosed action takes out of the history: the action itself, unless its files
    /// prove it complete (never while it is still running here), and every group with a change older than
    /// the action's newest line to a file the action listed or recorded. Newer changes to those files are
    /// withheld too when the same process wrote them: it ran beside the action, which may have written the
    /// file after them unrecorded. A group taken out takes its own files with it, so nothing older is undone
    /// beneath a change that stays.
    ///
    /// A proof is kept for the life of this ledger object: it shows that only the `actionDone` was lost, which
    /// a later change to the files does not undo, and re-reading every file of a big batch on each refresh
    /// would cost the main thread.
    private func withheld(_ unclosed: [UUID: UnclosedAction], groups: [UUID: [Entry]],
                          positions: [UUID: [Int]], launches: [UUID: UUID], stoppedEarly: Bool) -> Set<UUID> {
        let running = Self.runningActions.withLock { $0 }
        // Records with no intent read are not journalled (a retry group) or were written before the journal,
        // unless the read stopped early: then the intent may lie beyond where it stopped.
        let candidates = unclosed.filter { group, action in
            action.intents > 0 || running.contains(group)
                || stoppedEarly && action.records.contains(where: { $0.retryOf == nil })
        }
        guard !candidates.isEmpty else { return [] }
        var byPath: [String: [(group: UUID, position: Int)]] = [:]
        var byNumber: [FileNumber: [(group: UUID, position: Int)]] = [:]
        for (group, members) in groups {
            for (e, position) in zip(members, positions[group] ?? []) {
                byPath[e.path, default: []].append((group, position))
                if let n = e.file { byNumber[n, default: []].append((group, position)) }
            }
        }
        func hits(_ paths: [String], _ numbers: [FileNumber]) -> [(group: UUID, position: Int)] {
            paths.flatMap { byPath[$0] ?? [] } + numbers.flatMap { byNumber[$0] ?? [] }
        }
        var withheld = Set<UUID>()
        var queue: [(paths: [String], numbers: [FileNumber], after: Int, unclosed: Bool, launch: UUID?)] = []
        for (group, action) in candidates {
            if !running.contains(group) {
                // Proven on exactly these lines: a line the action gained since (another copy's write) re-proves.
                if lock.withLock({ _proven[group] == action.lines }) { continue }
                // Another change to one of its files, made by the same process after the action began, may sit
                // between two of its writes, so the file's state no longer shows which of them landed. A change
                // whose process is unknown counts as the same one.
                let interleaved = hits(action.paths, action.numbers).contains {
                    $0.group != group && $0.position < action.oldest
                        && (launches[$0.group] == nil || launches[$0.group] == launches[group])
                }
                if !interleaved, action.provenComplete() {
                    lock.withLock { _proven[group] = action.lines }
                    continue
                }
            }
            withheld.insert(group)
            queue.append((action.paths, action.numbers, action.newest, true, launches[group]))
        }
        while let next = queue.popLast() {
            // For the unclosed action itself, a newer change by its process counts; an unknown process (a retry
            // group has no intent) counts as its own, as above.
            for hit in hits(next.paths, next.numbers) where !withheld.contains(hit.group)
                && (hit.position > next.after || next.unclosed
                    && (next.launch == nil || launches[hit.group] == nil || launches[hit.group] == next.launch)) {
                withheld.insert(hit.group)
                let members = groups[hit.group] ?? []
                queue.append((members.map(\.path), members.compactMap(\.file), positions[hit.group]?.first ?? 0,
                              false, nil))
            }
        }
        return withheld
    }

    /// The undos a redo may reverse, oldest first like `undoGroups`: every completed undo newer than the
    /// newest change that was not itself an undo or a redo. A new change ends the redo history, as it does
    /// in any editor; a redo does not (it is the history being walked). An undo's retry group (failed
    /// members re-recorded by `keepForRetry`) is part of that undo, not a new change. The same barriers
    /// stop it as stop undo: a recording gap, a history barrier, an unclosed action. Each group holds the
    /// undo's verified lines in reverse write order; a redo applies each line's `inverse`.
    func redoGroups(in root: URL) -> [[Entry]] { redoGroups(in: [root]) }

    func redoGroups(in roots: [URL]) -> [[Entry]] {
        guard !hasRecordingGap else { return [] }
        var consumed = Set<UUID>()
        var closed = Set<UUID>()
        var order: [UUID] = []
        var groups: [UUID: [Entry]] = [:]
        let files = historyFilesNewestFirst()
        history: for file in files {
          guard let lines = Self.decodeEntries(file) else { return [] }
          for entry in lines.reversed() where entry.v == 1 {
            switch entry.op {
            case .historyBarrier: break history
            case .actionDone: closed.insert(entry.group); continue
            case .actionIntent:
                if closed.contains(entry.group) { continue }
                break history   // unclosed: a change of this action may be on disk unrecorded
            case .undoAttempt: continue
            default: break
            }
            // A redo (its lines, its marker, or a retry of an undo of one) consumes the undo it reverses.
            if let redone = entry.redoes { consumed.insert(redone); continue }
            if entry.op == .undo, entry.undoes != nil {
                guard entry.unverified == nil, Self.isContained(entry, in: roots) else { continue }
                if groups[entry.group] == nil {
                    guard order.count < Self.undoGroupLimit else { break history }
                    order.append(entry.group)
                    groups[entry.group] = []
                }
                groups[entry.group, default: []].append(entry)
                continue
            }
            if entry.op == .undo || entry.retryOf != nil { continue }
            // A forward change, verified or not, in any archive: nothing older may be redone.
            break history
          }
        }
        guard historyFilesNewestFirst() == files else { return [] }
        return order.reversed().filter { !consumed.contains($0) }.compactMap { groups[$0] }
    }

    private static func isContained(_ entry: Entry, in roots: [URL]) -> Bool {
        let path = URL(fileURLWithPath: entry.path)
        if roots.contains(where: { ReaderArchiveLayout.isContained(path, inRootPath: $0.path) }) { return true }
        // Resolving the bookmark touches the filesystem, so only when the recorded path is not inside.
        guard let bookmark = bookmarkURL(entry) else { return false }
        return roots.contains { ReaderArchiveLayout.isContained(bookmark, inRootPath: $0.path) }
    }

    /// Consume BEFORE applying an occurrence inverse: replay can append duplicate occurrences. If the
    /// append/sync fails, the caller must refuse to write. A crash consumes the entire action; a member
    /// that failed is offered again only through `keepForRetry`, after its failure is known.
    func beginUndo(_ group: UUID) -> Bool {
        var attempt = Self.marker(.undoAttempt, group: UUID())
        attempt.undoes = group
        return append(attempt, synchronize: true)
    }

    /// `beginUndo` for a redo: consumes the undo group `group` durably before the first write.
    func beginRedo(_ group: UUID) -> Bool {
        var attempt = Self.marker(.redoAttempt, group: UUID())
        attempt.redoes = group
        return append(attempt, synchronize: true)
    }

    /// How many times one file's undo is attempted before it is dropped. Each retry sits on top of the
    /// history, so a cause that never passes would otherwise block every older undo behind it.
    static let undoAttemptLimit = 3

    /// Whether an undo member that failed with `error` may be offered again. Never an identity refusal:
    /// the file at the path is not the one recorded (or has gone, or is outside the archive), and a retry
    /// could tag a replacement (§6). Any other failure may pass (a lock, a coordination timeout, a
    /// concurrent edit seen at verification), and a retry is safe even if the failed write partly
    /// landed: `TagWriter.applyOccurrence(undoing:)` never moves a token past its count before the
    /// change and restores the label only while it still reads as the change left it, so a second
    /// application of the same inverse writes nothing it has already written (W45.undo-still-applied).
    static func undoMayBeRetried(after error: Error, attempt: Int) -> Bool {
        if case TagWriteError.identityMismatch = error { return false }
        return attempt < undoAttemptLimit
    }

    /// Per-member durable accounting for a partly failed undo: re-record each retryable failed member as
    /// a forward entry in ONE new group, so the next undo offers exactly those files and nothing that was
    /// already reversed. Called only AFTER `beginUndo` consumed `group` and the members were tried, so a
    /// crash in between loses the retry (the safe direction) and can never replay a reversed member.
    /// Returns false when the ledger could not record it; the caller reports the files as lost.
    /// For a partly failed redo (`redo`), `failed` are the undo's lines and stay undo lines, keeping their
    /// `undoes`, so the next redo offers exactly those files.
    func keepForRetry(_ failed: [Entry], of group: UUID, redo: Bool = false) -> Bool {
        keepForRetry(failed.map { ($0, true) }, of: group, redo: redo)
    }

    /// `attempted` false: a member a cancelled undo never reached (W49.reader-batch-writes-async). It comes back in
    /// the same retry group, but its attempt count stays, since nothing was tried on it.
    func keepForRetry(_ members: [(entry: Entry, attempted: Bool)], of group: UUID, redo: Bool = false) -> Bool {
        guard !members.isEmpty else { return true }
        let retryGroup = UUID()
        var lines = Data()
        do {
            for (var entry, attempted) in members {
                entry.timestamp = Date()
                entry.group = retryGroup
                if !redo { entry.undoes = nil }
                entry.retryOf = entry.retryOf ?? group   // the group first undone, through any chain of retries
                entry.attempt = (entry.attempt ?? 1) + (attempted ? 1 : 0)
                lines.append(try Self.encoder.encode(entry))
                lines.append(0x0A)
            }
        } catch {
            Self.log.error("audit ledger retry encode failed: \(String(describing: error), privacy: .public)")
            return false
        }
        // One write for the whole group, so a torn append can drop members but never split the group's
        // decodable lines between two undo steps (a torn last line does not decode and is skipped).
        return appendLines(lines)
    }

    /// Append pre-encoded lines in one synchronized write. Like `append`, it never edits an existing line.
    private func appendLines(_ lines: Data) -> Bool {
        do {
            try lock.withLock {
                let url = _fileURL
                let fm = FileManager.default
                guard !_hasRecordingGap, fm.fileExists(atPath: url.path) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try withLedgerWriteLock(url) {
                    closeSegmentIfFull(url)
                    if !fm.fileExists(atPath: url.path) {
                        _ = fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    }
                    var data = lines
                    if Self.endsMidLine(url) { data.insert(0x0A, at: 0) }
                    let handle = try Self.appendHandle(url)
                    defer { try? handle.close() }
                    try handle.write(contentsOf: data)
                    try Self.flushToStorage(handle)
                }
            }
            return true
        } catch {
            Self.log.error("audit ledger append failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// A bookmark is a locator, never authority to tag a different object. An existing recorded path
    /// must still identify the recorded file. If it moved, a resolvable bookmark may locate it inside
    /// the current archive; if bookmark resolution is unavailable, path + device/inode is the fallback.
    static func undoTarget(_ entry: Entry) throws -> (url: URL, identity: FileIdentity) {
        guard let expected = entry.file else {
            throw TagWriteError.identityMismatch("ledger has no recorded file identity")
        }
        let path = URL(fileURLWithPath: entry.path)
        let bookmarked = bookmarkURL(entry)
        let atPath = fileNumber(path)
        if let atPath, atPath != expected {
            throw TagWriteError.identityMismatch("file at the recorded path has been replaced")
        }
        if let bookmarked, fileNumber(bookmarked) != expected {
            throw TagWriteError.identityMismatch("bookmark disagrees with the recorded identity")
        }
        let target = atPath == expected ? path : (bookmarked ?? path)
        // Capture BETWEEN two persisted-identity reads. A swap before capture fails the second stat;
        // a swap after capture fails the shared writer's in-coordination FileIdentity check (§6).
        guard fileNumber(target) == expected, let identity = FileIdentity.capture(target),
              fileNumber(target) == expected else {
            throw TagWriteError.identityMismatch("recorded file is missing or its identity changed")
        }
        return (target, identity)
    }

    private static func bookmarkURL(_ entry: Entry) -> URL? {
        var stale = false
        return entry.bookmark.flatMap {
            try? URL(resolvingBookmarkData: $0, options: [.withoutUI, .withoutMounting],
                     relativeTo: nil, bookmarkDataIsStale: &stale)
        }
    }

    // MARK: Helpers

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Use the same lock across running Reader copies for append, rotation and deliberate pruning.
    private func withLedgerWriteLock<T>(_ url: URL, _ body: () throws -> T) throws -> T {
        let lockURL = url.appendingPathExtension("lock")
        let fd = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        return try body()
    }

    /// Explicit app-local maintenance. Only a contiguous prefix of closed segments can be removed.
    /// Keep the undo window in the current archive and its folders, and any segment that might
    /// hold another archive’s history, an open journal action or part of a retained group.
    func pruneClosedSegments(in roots: [URL]) throws -> Int {
        guard !roots.isEmpty else { return 0 }
        return try lock.withLock {
            let url = _fileURL
            guard !_hasRecordingGap, !Self.segments(of: url).isEmpty else { return 0 }
            return try withLedgerWriteLock(url) {
                let segments = Self.segments(of: url).map(\.url)
                let files = segments + [url]
                let histories = try files.map { try Self.readForPruning($0, live: $0 == url) }
                let rootPaths = roots.flatMap {
                    [$0.path, CorpusWalker.discoveredPathPrefix(for: $0) ?? $0.path]
                }
                let count = Self.prunablePrefix(histories, rootPaths: rootPaths)
                for segment in segments.prefix(count) {
                    try FileManager.default.removeItem(at: segment)
                }
                return count
            }
        }
    }

    private static func prunablePrefix(_ histories: [[Entry]], rootPaths: [String]) -> Int {
        func inArchive(_ path: String) -> Bool {
            rootPaths.contains { ReaderArchiveLayout.isContained(path: path, underRootPath: $0) }
        }
        func parent(of path: String) -> String {
            let bytes = path.utf8
            guard let slash = bytes.lastIndex(of: 0x2f), slash > bytes.startIndex else { return "/" }
            return String(decoding: bytes[..<slash], as: UTF8.self)
        }
        func parents(_ entry: Entry) -> Set<LibraryIndexPath>? {
            guard inArchive(entry.path) else { return nil }
            let resolved = CorpusWalker.discoveredPathPrefix(for: LibraryIndexPath(entry.path).fileURL) ?? entry.path
            guard inArchive(resolved) else { return nil }
            var result = [parent(of: entry.path), parent(of: resolved)]
            if entry.bookmark != nil {
                guard let bookmark = bookmarkURL(entry) else { return nil }
                let path = CorpusWalker.discoveredPathPrefix(for: bookmark) ?? bookmark.path
                guard inArchive(path) else { return nil }
                result.append(parent(of: path))
            }
            return Set(result.map(LibraryIndexPath.init))
        }
        var newestGroupFile: [UUID: Int] = [:]
        var closed = Set<UUID>()
        var unclosed = Set<UUID>()
        var scopes: [LibraryIndexPath: Set<UUID>] = [:]
        var boundary: [LibraryIndexPath: Int] = [:]
        var entryScopes: [Int: [Int: Set<LibraryIndexPath>]] = [:]
        var pastBarrier = false
        for i in histories.indices.reversed() {
            for j in histories[i].indices.reversed() {
                let entry = histories[i][j]
                if newestGroupFile[entry.group] == nil { newestGroupFile[entry.group] = i }
                if entry.op == .actionDone { closed.insert(entry.group) }
                if entry.op == .actionIntent, !closed.contains(entry.group) { unclosed.insert(entry.group) }
                if entry.op == .historyBarrier { pastBarrier = true }
                guard !entry.path.isEmpty, let parents = parents(entry) else { continue }
                entryScopes[i, default: [:]][j] = parents
                guard !pastBarrier, entry.undoes == nil, entry.redoes == nil,
                      entry.unverified == nil, entry.retryOf == nil,
                      [.apply, .readState, .rename].contains(entry.op) else { continue }
                // Count candidates in each containing folder so picking a nested archive later
                // cannot expose a shorter undo window. The 101st group preserves the stop point.
                for parentPath in parents {
                    var folder = parentPath.value
                    while inArchive(folder) || rootPaths.contains(where: { LibraryIndexPath($0) == LibraryIndexPath(folder) }) {
                        let key = LibraryIndexPath(folder)
                        if boundary[key] == nil {
                            scopes[key, default: []].insert(entry.group)
                            if scopes[key, default: []].count > undoGroupLimit {
                                scopes.removeValue(forKey: key)
                                boundary[key] = i
                            }
                        }
                        let enclosing = parent(of: folder)
                        if enclosing == folder { break }
                        folder = enclosing
                    }
                }
            }
        }
        var lastCrossing = -1
        var count = 0
        for i in histories.indices.dropLast() {
            let entries = histories[i]
            guard entries.indices.allSatisfy({ j in
                let entry = entries[j]
                let covered = entryScopes[i]?[j]?.allSatisfy { (boundary[$0] ?? -1) > i } == true
                return (entry.path.isEmpty || covered)
                    && (entry.files?.allSatisfy { inArchive($0.path) } ?? true)
                    && !unclosed.contains(entry.group)
            }) else { break }
            for entry in entries { lastCrossing = max(lastCrossing, newestGroupFile[entry.group] ?? i) }
            if lastCrossing <= i { count = i + 1 }
        }
        return count
    }

    private static func readForPruning(_ url: URL, live: Bool) throws -> [Entry] {
        if live, !FileManager.default.fileExists(atPath: url.path) { return [] }
        let data = try Data(contentsOf: url)
        return try data.split(separator: 0x0A).map { line in
            let entry = try decoder.decode(Entry.self, from: Data(line))
            guard entry.v == 1 else { throw CocoaError(.fileReadCorruptFile) }
            return entry
        }
    }

    /// Caller holds `lock`. Renames the full live file to the next numbered segment beside it
    /// (`audit-ledger.000001.jsonl`, …), so the next append starts a fresh live file. Nothing is
    /// rewritten or deleted by rotation. A group may span the cut; undo reads across it.
    /// A cut that fails (another running copy took the name first) is only logged: appending to the
    /// live file goes on, and the next append tries again.
    private func closeSegmentIfFull(_ url: URL) {
        var st = stat()
        guard stat(url.path, &st) == 0, UInt64(st.st_size) >= _segmentByteLimit else { return }
        let next = (Self.segments(of: url).last?.number ?? 0) + 1
        let segment = Self.segmentURL(of: url, number: next)
        do {
            try FileManager.default.moveItem(at: url, to: segment)
        } catch {
            Self.log.error("audit ledger segment cut failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// `O_APPEND`: every write lands at the end of the file as it is at that moment, so two running
    /// copies sharing the container's ledger never write over each other's lines.
    static func appendHandle(_ url: URL, creating: Bool = false) throws -> FileHandle {
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CLOEXEC | (creating ? O_CREAT | O_NOFOLLOW : 0), 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    static func segmentURL(of url: URL, number: Int) -> URL {
        let stem = url.deletingPathExtension().lastPathComponent
        let name = "\(stem).\(String(format: "%06d", number)).\(url.pathExtension)"
        return url.deletingLastPathComponent().appendingPathComponent(name)
    }

    /// The live file's closed segments, oldest first.
    static func segments(of url: URL) -> [(number: Int, url: URL)] {
        let stem = url.deletingPathExtension().lastPathComponent + "."
        let ext = "." + url.pathExtension
        let dir = url.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.compactMap { name -> (number: Int, url: URL)? in
            guard name.hasPrefix(stem), name.hasSuffix(ext), name.count > stem.count + ext.count else { return nil }
            let middle = name.dropFirst(stem.count).dropLast(ext.count)
            guard middle.allSatisfy(\.isASCII), middle.allSatisfy(\.isNumber), let n = Int(middle) else { return nil }
            return (n, dir.appendingPathComponent(name))
        }.sorted { $0.number < $1.number }
    }

    /// `F_FULLFSYNC`, so a synchronized line survives power loss and not only process death: plain
    /// `fsync(2)` on macOS leaves it in the drive's cache. Falls back to `fsync` where the file system
    /// does not support it.
    static func flushToStorage(_ handle: FileHandle) throws {
        guard fcntl(handle.fileDescriptor, F_FULLFSYNC) == -1 else { return }
        let code = errno
        guard code == ENOTSUP || code == EINVAL else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        try handle.synchronize()
    }

    private static func endsMidLine(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), end > 0 else { return false }
        try? h.seek(toOffset: end - 1)
        return (try? h.read(upToCount: 1)) != Data([0x0A])
    }

    /// `stat(2)`, not `URLResourceValues`: a reused `URL` answers from its resource-value cache.
    static func fileNumber(_ url: URL) -> FileNumber? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return FileNumber(device: Int64(st.st_dev), inode: UInt64(st.st_ino))
    }

    /// after − before, as multisets: what the write added and removed, each occurrence counted.
    static func forwardDelta(_ r: TagWriteResult) -> Delta {
        var remaining: [String: Int] = [:]
        for t in r.before { remaining[t, default: 0] += 1 }
        var add: [String] = []
        for t in r.after {
            if let n = remaining[t], n > 0 { remaining[t] = n - 1 } else { add.append(t) }
        }
        var removeBudget = remaining
        var remove: [String] = []
        for t in r.before {
            if let n = removeBudget[t], n > 0 { remove.append(t); removeBudget[t] = n - 1 }
        }
        let labelChanged = normalizedLabel(r.beforeLabel) != normalizedLabel(r.afterLabel)
        return Delta(add: add, remove: remove, label: labelChanged ? (r.afterLabel ?? 0) : nil)
    }

    private static func label(of color: TagDelta.ColorChange?) -> Int? {
        switch color {
        case .restoreLabel(let lbl): return lbl ?? 0
        case .set(let c): return c.rawValue
        case .clear: return 0
        case nil: return nil
        }
    }
}
