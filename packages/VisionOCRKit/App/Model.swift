import AppKit
import PDFKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    /// Files handed to the app by Finder — dropped on the Dock icon, or opened
    /// with "Open With" — rather than dropped on the window.
    ///
    /// Declared here rather than beside the app delegate that posts it because
    /// `run_tests.sh` compiles the views but not `App.swift` (its `@main` would
    /// collide with the test script's top-level code), and a name only the app
    /// target can see breaks that build.
    static let visionOCROpenFiles = Notification.Name("VisionOCROpenFiles")
}

/// File types mac-ocr can read. PDFs are the point; images come free.
let supportedExtensions: Set<String> = [
    "pdf", "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "bmp", "gif", "webp",
]

/// Turns the item providers from a Finder drop into file URLs.
///
/// Lives outside the view so the decode can be tested against a real
/// NSItemProvider. The callbacks fire on arbitrary threads in arbitrary order,
/// so results are slotted by index and handed back once, on the main queue,
/// in the order they were dropped.
func resolveDroppedURLs(
    _ providers: [NSItemProvider],
    completion: @escaping ([URL]) -> Void
) {
    guard !providers.isEmpty else { completion([]); return }

    let group = DispatchGroup()
    let lock = NSLock()
    var slots = [URL?](repeating: nil, count: providers.count)

    for (i, provider) in providers.enumerated() {
        group.enter()
        provider.loadDataRepresentation(
            forTypeIdentifier: UTType.fileURL.identifier
        ) { data, _ in
            defer { group.leave() }
            // Finder hands over a bookmark-style URL blob, not a UTF-8 path.
            guard let data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            lock.lock(); slots[i] = url; lock.unlock()
        }
    }

    group.notify(queue: .main) { completion(slots.compactMap { $0 }) }
}

/// Expands dropped folders, keeps only what mac-ocr can read, and drops
/// duplicates — preserving the order things were dropped in.
///
/// `existing` is the list already on screen, so re-dropping a file is a no-op.
/// Returns the new files plus a count of unsupported ones, for the UI notice.
func collectInputFiles(
    from urls: [URL],
    existing: [URL] = []
) -> (files: [URL], ignored: Int) {
    var seen = Set(existing.map(\.standardizedFileURL.path))
    var accepted: [URL] = []
    var ignored = 0

    for url in urls {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false

        if isDir {
            // A dropped folder contributes the supported files inside it. Files
            // it doesn't contain aren't "unsupported", so nothing is counted.
            for candidate in filesInFolder(url) {
                let path = candidate.standardizedFileURL.path
                guard !seen.contains(path) else { continue }
                seen.insert(path)
                accepted.append(candidate)
            }
            continue
        }

        guard supportedExtensions.contains(url.pathExtension.lowercased()) else {
            ignored += 1
            continue
        }
        let path = url.standardizedFileURL.path
        guard !seen.contains(path) else { continue }
        seen.insert(path)
        accepted.append(url)
    }

    return (accepted, ignored)
}

private func filesInFolder(_ folder: URL) -> [URL] {
    guard let walker = FileManager.default.enumerator(
        at: folder,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants]
    ) else { return [] }
    return walker.compactMap { $0 as? URL }
        .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
        .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
}

@MainActor
final class OCRModel: ObservableObject {
    @Published var files: [URL] = []

    // Destination lives here rather than in @AppStorage because Runner reads it
    // back out of UserDefaults — one owner, written on every change.
    @Published var outputFolder: URL? {
        didSet {
            Prefs.store.set(outputFolder?.path ?? "", forKey: Prefs.outputFolder)
        }
    }
    @Published var besideOriginal: Bool {
        didSet { Prefs.store.set(besideOriginal, forKey: Prefs.besideOriginal) }
    }

    init() {
        let saved = Prefs.store.string(forKey: Prefs.outputFolder) ?? ""
        var isDir: ObjCBool = false
        if !saved.isEmpty,
           FileManager.default.fileExists(atPath: saved, isDirectory: &isDir), isDir.boolValue {
            outputFolder = URL(fileURLWithPath: saved)
        }
        besideOriginal = Prefs.store.bool(forKey: Prefs.besideOriginal)
    }

    /// Re-reads the destination from `UserDefaults`.
    ///
    /// "Reset to Defaults" removes those keys, but this object owns the live
    /// values and writes them straight back on the next change — so without this
    /// the reset silently failed for the two settings the main window shows.
    func reloadDestination() {
        let saved = Prefs.store.string(forKey: Prefs.outputFolder) ?? ""
        var isDir: ObjCBool = false
        outputFolder = (!saved.isEmpty
                        && FileManager.default.fileExists(atPath: saved, isDirectory: &isDir)
                        && isDir.boolValue) ? URL(fileURLWithPath: saved) : nil
        besideOriginal = Prefs.store.bool(forKey: Prefs.besideOriginal)
    }

    @Published var isRunning = false
    @Published var completed = 0            // files finished, however they ended
    @Published var total = 0
    @Published var inFlight: [URL] = []     // files currently being OCR'd
    /// What each in-flight file is doing, and how far through it is (0...1).
    ///
    /// The bar used to be bound to files-completed, so a single 200-page book left
    /// it pinned at zero for minutes. This carries intra-file progress so it
    /// actually moves.
    ///
    /// Keyed by URL, not by file name. Two inputs called `scan.pdf` in different
    /// folders shared one key: at concurrency 2 `inFlight` held two entries but
    /// `stages` one, so the bar read 0.25 where it should have read 0.5, and
    /// `inFlight.removeAll { $0 == name }` dropped *both* when the first
    /// finished. Names are for display; identity is the URL.
    @Published var stages: [URL: (label: String, fraction: Double)] = [:]

    /// How each file of the current batch ended, for the row it sits on.
    ///
    /// The log already records this, but only as text and only in a pane that
    /// appears *after* the run. On a 78-file batch that means the list you are
    /// watching says nothing about the sixty files already finished.
    @Published var outcomes: [URL: Runner.Result.Outcome] = [:]

    /// Files the user chose to leave alone at the digital-text prompt.
    @Published var skipped: Set<URL> = []

    /// What to draw beside a file. One place, in the model, because the suite
    /// compiles the views but never instantiates one — logic left in a `View`
    /// body is logic no check can reach.
    enum FileStatus: Equatable {
        case pending            // queued, not started
        case running(String?)   // in flight, with the stage label if there is one
        case succeeded
        case failed
        case cancelled
        /// Left out of the batch by "Skip Those", because it already had text.
        /// Its own state rather than `pending`: those files sit in the list for
        /// ever afterwards showing the waiting glyph and speaking "waiting",
        /// which describes something that is never going to happen (U26).
        case skipped

        var isRunning: Bool { if case .running = self { return true }; return false }
    }

    func status(url file: URL) -> FileStatus {
        // In flight wins over a recorded outcome: a file re-run in a later batch
        // is running now, whatever happened to it last time.
        if inFlight.contains(file) { return .running(stages[file]?.label) }
        switch outcomes[file] {
        case .succeeded: return .succeeded
        case .failed: return .failed
        case .cancelled: return .cancelled
        case nil: return skipped.contains(file) ? .skipped : .pending
        }
    }

    /// Spoken and shown. Keep it short — VoiceOver reads it per row.
    func statusDescription(url file: URL) -> String {
        switch status(url: file) {
        case .pending: return "waiting"
        case .running(let stage): return stage.map { "in progress, \($0)" } ?? "in progress"
        case .succeeded: return "done"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        case .skipped: return "skipped — it kept its own text"
        }
    }

    /// Overall fraction across the batch, counting partial work on the files
    /// currently running.
    var overallFraction: Double {
        guard total > 0 else { return 0 }
        let partial = stages.values.reduce(0) { $0 + min(max($1.fraction, 0), 1) }
        let raw = (Double(completed) + partial) / Double(total)
        // Hold back a visible sliver while anything is still running.
        //
        // 254 of 255 files done is 99.6% complete and draws as a full bar. That
        // is arithmetically honest and practically a lie: someone watching a
        // 63 MB broadsheet grind through recognition saw a finished bar for
        // several minutes and concluded the app had hung. The bar is the thing
        // you read from across the room, so it must not say "finished" until it
        // is (U25).
        let stillWorking = isRunning && (completed < total || !inFlight.isEmpty)
        return stillWorking ? min(raw, 0.97) : min(raw, 1)
    }

    /// True when there is genuinely nothing to report, so the bar should be
    /// indeterminate rather than showing a number nobody measured.
    /// A negative fraction is how a stage says "working, no idea".
    ///
    /// Only for a single file. Across a batch, "3 of 8 done" is real information
    /// even when no individual file can measure itself — going indeterminate
    /// there would discard progress the user can actually use.
    var progressIsIndeterminate: Bool {
        total <= 1 && !stages.isEmpty && stages.values.allSatisfy { $0.fraction < 0 }
    }
    @Published var log: [LogLine] = []

    private var control: RunControl?
    private var queue: OperationQueue?

    /// Inputs whose output `uniqueOutputs` had to rename, and what it became.
    /// Only the renamed ones — the log mentions it for exactly these.
    private var renamedOutputs: [URL: URL] = [:]

    /// Where every input's result was written. The log names it on success:
    /// a base name alone is not enough to find a file afterwards, especially
    /// with "beside each original" or a partly-failed batch.
    private var resolvedOutputs: [URL: URL] = [:]

    /// Every path an earlier attempt in this retry chain was reading from or
    /// writing to — its inputs *and* its outputs, accumulated across however many
    /// retries there have been.
    ///
    /// R60 is what this is for. A retry runs a *subset* of a previous batch, and
    /// `uniqueOutputs`' protection is only as wide as the list it is handed, so
    /// the sibling that was keeping a name reserved is gone and the retry takes
    /// it. A set of paths rather than a map keyed by input, because a third
    /// attempt has to remember what the first one reserved.
    private var claimedByEarlierAttempts: Set<URL> = []

    /// Each input's output on the previous attempt, so a retry can *reuse* its own
    /// slot. Without it, carrying the earlier attempt's outputs forward
    /// over-reserves: the retried file's own previous name is in that set, so it
    /// is pushed to a third name and renamed again on every retry.
    private var previousOutputs: [URL: URL] = [:]

    /// Everything `retryFailures` cleared, held until the run it asked for either
    /// starts or is declined.
    ///
    /// A5.2. `retryFailures` narrows `files` to the failures and erases every
    /// verdict, and put them back with `guard isCommitted else { … }` — which
    /// **never runs**, because under the shipped defaults `start()` returns with
    /// `isPreflighting` already true, so `isCommitted` is true and the guard
    /// passes. Every refusal arriving after the pre-flight left the user holding a
    /// list narrowed to the failures, no verdicts, and `canRetryFailures` false so
    /// the record of what failed was unrecoverable — under a log line reading
    /// "Start cancelled — nothing was changed."
    ///
    /// Restored on exactly the paths that clear `continuesRetryChain`, because the
    /// two have the same lifetime: a retry chain continues iff a run began.
    private var retryPutBack: (files: [URL],
                               outcomes: [URL: Runner.Result.Outcome],
                               stages: [URL: (label: String, fraction: Double)],
                               skipped: Set<URL>)?

    /// True from `retryFailures` until the run it asks for reaches `run()`.
    ///
    /// A property rather than a parameter threaded through `start`: `start`
    /// reaches `run` through five branches and an async pre-flight, and a sixth
    /// branch added later would default to "a new chain" — which is the safe
    /// direction for over-reserving and the *unsafe* direction for R60.
    private var continuesRetryChain = false

    struct LogLine: Identifiable {
        let id = UUID()
        let text: String
        let kind: Kind
        enum Kind { case info, success, failure }

        /// Spoken outcome, because colour is not available to everyone and the
        /// glyph alone ("✓") is not announced usefully. This is a tool whose
        /// entire job is telling you what happened to your documents.
        var spoken: String {
            switch kind {
            case .success: return "Succeeded: \(text)"
            case .failure: return "Failed: \(text)"
            case .info: return text
            }
        }

        var color: Color {
            switch kind {
            case .info: return .secondary
            case .success: return .green
            case .failure: return .red
            }
        }
    }

    /// Speaks something to VoiceOver at the moment it happens.
    ///
    /// U8 made the interface *readable* — every control labelled, the progress
    /// bar carrying a value, each log line carrying its outcome. It did not make
    /// it *spoken*: a batch could start, grind through eighty archival scans and
    /// finish in complete silence, and the only way to learn that was to
    /// navigate back and re-read the progress row. An announcement is the one
    /// AppKit mechanism that reaches a user who is not looking at the window.
    ///
    /// Three moments, chosen because they are the ones a sighted user gets for
    /// free from the window: the batch starting, each file landing, and the
    /// summary. The summary goes out at high priority so it is not dropped in
    /// favour of whatever VoiceOver happens to be saying.
    ///
    /// `NSApp` is nil in the test binary, which never builds an application
    /// object; announcing into nothing is not worth a crash.
    private func announce(_ message: String, important: Bool = false) {
        guard let app = NSApp, let element = app.mainWindow ?? app.windows.first else { return }
        let priority = important
            ? NSAccessibilityPriorityLevel.high
            : NSAccessibilityPriorityLevel.medium
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: priority.rawValue])
    }

    /// Writing beside each original needs no folder; anything else does.
    var destinationReady: Bool { besideOriginal || outputFolder != nil }

    /// True from the moment Start freezes the batch until the run is over.
    ///
    /// `isRunning` is not that moment. C17's pre-flight sits between the click
    /// and `run()`, and `start()` captures `let candidates = files` before
    /// dispatching it — so for the whole of "Checking…" the batch contents were
    /// already decided while `isRunning` was still false and every control that
    /// edits them was still live. That is U1 again by another route (U19).
    ///
    /// One flag, because the bug was seven `.disabled(model.isRunning)` and one
    /// `guard` that each had to be remembered separately when C17 added a state.
    var isCommitted: Bool { isRunning || isPreflighting }

    var canStart: Bool {
        // `isImporting` too: a folder drop is walked off the main actor (U20),
        // and Start was available during the walk, so the batch could be frozen
        // while files were still arriving. The flag was published for this and
        // nothing read it (U21).
        !files.isEmpty && !isCommitted && !isImporting && destinationReady
    }

    /// The files the last batch failed on, in list order.
    ///
    /// Order matters and is not arbitrary: `files` is the order the user added
    /// them, and a retry that reshuffled them would make the second run's log
    /// hard to line up against the first. `outcomes` is a dictionary and has no
    /// order of its own, which is exactly the trap.
    var failedFiles: [URL] { files.filter { outcomes[$0] == .failed } }

    /// Retrying is not "start again". A four-file failure out of seventy-eight
    /// currently means re-dropping four files by hand, and the model already
    /// knows which they were.
    ///
    /// Gated on the same flag as everything else that mutates a batch. Every
    /// door into a committed batch is shut by `isCommitted`, and adding a
    /// seventh door with its own condition is precisely how U19, U20 and U21
    /// happened — the states-by-doors table in `Tests/main.swift` has a row for
    /// this one.
    var canRetryFailures: Bool {
        !isCommitted && !isImporting && destinationReady && !failedFiles.isEmpty
    }

    /// Runs the last batch's failures again, and nothing else.
    ///
    /// Deliberately goes through `start()`'s pre-flight rather than straight to
    /// `run`: the digital-text warning (C17) applies to a retried file exactly
    /// as it did the first time, and a path that skipped it would be a way to
    /// discard real text without being asked. The pre-flight reads `files`, so
    /// the list is narrowed to the failures first — which is also what the user
    /// sees, so the window agrees with what is about to happen.
    @discardableResult
    func retryFailures() -> Bool {
        guard canRetryFailures else { return false }
        let retry = failedFiles
        // Put back if the run does not happen. `canRetryFailures` cannot see
        // every reason `start` declines — a binary that has gone missing since
        // the last batch is one — and without this the user is left holding a
        // list narrowed to the failures, with every verdict erased and only a
        // line in the log. Restoring is three lines; reasoning about which
        // refusals are possible is how U21 happened.
        //
        // A5.2: it has to survive `start()` *returning*, because the refusal that
        // matters arrives later, from the async pre-flight. Held in
        // `retryPutBack` and released by `abandonRetry()` on every path that
        // declines, or dropped by `run()` when a batch really begins. Everything
        // this function clears is captured, so "nothing was changed" is true of
        // the rows and the progress labels too, not only of the list.
        retryPutBack = (files: files, outcomes: outcomes,
                        stages: stages, skipped: skipped)
        let previousFiles = files
        let previousOutcomes = outcomes
        // The note goes through `start`, because `run` clears the log as its
        // first act and a line written here would vanish. The previous run's
        // record is not lost with it — the report on disk is what that batch
        // left behind, which is the first time clearing the log has been safe.
        files = retry
        // Their old verdicts are about the previous run. Left in place, the rows
        // would show ✗ while the files sat waiting, and `failedFiles` would
        // still list them after a successful retry (U26's shape: a status that
        // describes something that is no longer going to happen).
        outcomes.removeAll()
        stages.removeAll()
        skipped.subtract(retry)
        // Set before `start`, because `run` reads it. R60: this run must not be
        // allowed to claim a path the batch it descends from had reserved.
        continuesRetryChain = true
        start(note: "Retrying \(retry.count) file\(retry.count == 1 ? "" : "s") "
                  + "that failed in the previous run.")
        guard isCommitted else {
            // The synchronous refusals — `start` returning at its own first guard.
            // `previousFiles`/`previousOutcomes` are kept as the local, obvious
            // path for this case; `abandonRetry` covers the asynchronous ones.
            files = previousFiles
            outcomes = previousOutcomes
            abandonRetry()
            return false
        }
        return true
    }

    /// Undo a `retryFailures` whose run never began.
    ///
    /// Called from every path that declines after the list has been narrowed:
    /// `start`'s own first guard, the pre-flight's Cancel, and the Skip Those
    /// branch that leaves nothing to run. Those are exactly the paths that clear
    /// `continuesRetryChain`, which is not a coincidence — a chain continues if
    /// and only if a run began, so the two are cleared together and neither can
    /// be added to without the other being considered.
    private func abandonRetry() {
        continuesRetryChain = false
        guard let put = retryPutBack else { return }
        retryPutBack = nil
        files = put.files
        outcomes = put.outcomes
        stages = put.stages
        skipped = put.skipped
    }

    // MARK: - The drop box

    /// What happened to a set of dropped or chosen files.
    enum AddResult {
        /// Added. `ignored` counts files whose type this app cannot read.
        case added(ignored: Int)
        /// Refused because a batch is running.
        case refusedRunInProgress
    }

    /// Adds files, expanding any dropped folders and skipping duplicates and
    /// unsupported types — unless a run is in flight.
    ///
    /// `start()` freezes the batch (`let batch = files`), so anything added
    /// during a run is never enqueued — it just sits in the list while the
    /// summary reports "40 of 40 succeeded" above 43 rows, with no output on
    /// disk for three of them and nothing saying so. The UI was actively
    /// soliciting that mistake: the drop border still highlighted and the header
    /// count incremented, both of which read as "accepted into the job".
    ///
    /// Refusing is the honest option, and it is enforced here rather than in the
    /// view because there are three ways in — the button, the drop zone, and
    /// files handed over by Finder — and gating only the button left the other
    /// two open.
    @discardableResult
    func add(_ urls: [URL]) -> AddResult {
        // isCommitted, not isRunning: the batch is frozen from the click, not
        // from the moment the first subprocess starts (U19).
        guard !isCommitted else { return .refusedRunInProgress }
        let result = collectInputFiles(from: urls, existing: files)
        files.append(contentsOf: result.files)
        return .added(ignored: result.ignored)
    }

    /// How many drops or Add…s are being expanded off the main actor right now.
    ///
    /// A **count**, not a flag: `isImporting` was a boolean set true by every
    /// `add` and cleared by every completion, so the first walk to land lowered
    /// the interlock while the others were still going (A5.3).
    @Published var importsInFlight = 0

    /// True while any drop or Add… is being expanded off the main actor.
    var isImporting: Bool { importsInFlight > 0 }

    /// The same as `add`, with the directory walk moved off the main actor.
    ///
    /// `add` is `@MainActor` and `filesInFolder` enumerates a whole subtree,
    /// materialises every URL, filters it and then sorts with
    /// `localizedStandardCompare` — the collated comparison. On a scanned-archive
    /// folder of tens of thousands of files, or any folder on a mounted share
    /// where each directory read is a round trip, that ran on the main thread
    /// with the drop highlight still lit and nothing able to respond, including
    /// Cancel. On a stalled mount it did not return at all (U20).
    ///
    /// The expansion happens on a background queue; the cheap part — deduplicating
    /// against what is already listed — happens back on the main actor against
    /// the *current* list rather than a snapshot, so two overlapping drops cannot
    /// each miss the other's files.
    ///
    /// U5 and C17 moved the login-shell lookup and the digital-text scan off the
    /// main thread for exactly this reason. The import path never got it.
    func add(_ urls: [URL], then completion: @escaping (AddResult) -> Void) {
        guard !isCommitted else { completion(.refusedRunInProgress); return }
        importsInFlight += 1
        DispatchQueue.global(qos: .userInitiated).async {
            // No `existing:` here — this pass is only the expensive expansion.
            let expanded = collectInputFiles(from: urls)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // `max(0,)` so a stray extra completion cannot drive the count
                    // negative and leave the interlock permanently down — the
                    // failure this whole change is about, one layer along.
                    self.importsInFlight = max(0, self.importsInFlight - 1)
                    // Re-checked: Start can have been pressed while we walked.
                    guard !self.isCommitted else {
                        completion(.refusedRunInProgress)
                        return
                    }
                    // Cheap now — nothing left to expand, so this is a dedupe
                    // against the list as it stands at this instant.
                    let result = collectInputFiles(from: expanded.files,
                                                   existing: self.files)
                    self.files.append(contentsOf: result.files)
                    completion(.added(ignored: expanded.ignored + result.ignored))
                }
            }
        }
    }

    /// Guarded here, not only in the view, for the reason `add` gives above: a
    /// committed batch must be immutable through **every** door, and a view
    /// modifier only closes the one door that exists today. `add` was written
    /// that way after U1; `remove` and `clearFiles` were not, and the sibling
    /// sweep in CONTRIBUTING 4b is what noticed (U23).
    @discardableResult
    func remove(_ url: URL) -> Bool {
        guard !isCommitted else { return false }
        files.removeAll { $0 == url }
        // With it: a file removed and dropped again showed last run's tick
        // before it had done anything this time (U26).
        outcomes[url] = nil
        stages[url] = nil
        skipped.remove(url)          // a row state like any other (U25 sweep)
        return true
    }

    /// The whole log as text, for the Copy button.
    var logText: String { log.map(\.text).joined(separator: "\n") }

    /// How many files had a problem — **files, not log lines**.
    ///
    /// The heading counted lines with `kind == .failure`, and a failure appends
    /// two of them (the name, then the message), so one bad file read as "2
    /// problems" and a run with one failure plus a stray line read as three.
    /// Counting outcomes makes it one per file by construction (U25).
    var problemCount: Int { outcomes.values.filter { $0 == .failed }.count }

    /// The log with failures first, which is what the doc comment on the
    /// results pane has always claimed and the code never did — it rendered
    /// `log` in arrival order, so on a 255-file run the one red entry sat two
    /// hundred rows down a scroll view. A failure you have to hunt for is not
    /// reporting (U25).
    ///
    /// Stable within each group: the order files finished in is information.
    var logFailuresFirst: [LogLine] {
        log.filter { $0.kind == .failure } + log.filter { $0.kind != .failure }
    }

    /// Which line the results pane should bring into view when the log changes.
    enum LogAnchor { case newest, firstProblem }

    /// While the run is going, follow the newest line: that is the live record
    /// of what is happening, and it is what someone watching a long batch is
    /// reading. Only once it is over does the pane jump to the top, where the
    /// failures now are.
    ///
    /// The first version of this pinned to the first problem whenever there was
    /// one, which sounds right and is not: on a 255-file run where file 3
    /// fails, each of the remaining 252 files appends a line, and every one of
    /// them yanks the view back to the top. The log would stop following the
    /// run at the moment it became most worth following (U25).
    var logAnchor: LogAnchor {
        if isRunning { return .newest }
        return problemCount > 0 ? .firstProblem : .newest
    }

    /// Empties the file list. **Not** the log: it is the only record of which
    /// files failed and where the outputs went, and clearing the list to queue
    /// the next batch is a normal thing to do straight after reading it.
    @discardableResult
    func clearFiles() -> Bool {
        // `!isImporting` for the same reason as `start`: measured 0 → 8,000 files
        // after a Clear the user explicitly asked for, because the walk that was
        // still running appended into the list Clear had just emptied.
        guard !isCommitted, !isImporting else { return false }
        files.removeAll()
        // The log is deliberately kept — it is the record of the last batch —
        // but the per-row state is about *these* rows, and there are none.
        outcomes.removeAll()
        stages.removeAll()
        skipped.removeAll()
        return true
    }

    /// Empties the log, separately and deliberately.
    func clearLog() {
        log.removeAll()
    }

    // MARK: - Running the batch

    /// What to do about inputs that already carry real digital text.
    enum DigitalTextChoice { case ocrAnyway, skipThem, useExisting, cancel }

    /// Stands in for the modal alert, so the decision step can be tested.
    ///
    /// `askAboutDigitalText` runs an `NSAlert`, which a headless suite cannot
    /// drive — and U21 is precisely a defect in what is true *while that alert
    /// is up*, so leaving it untestable is how U21 got shipped. A test sets this,
    /// records the state it is called with, and returns a decision. Nil in the
    /// app, always.
    nonisolated(unsafe) static var digitalTextDecisionForTesting:
        ((_ digital: [URL], _ total: Int) -> DigitalTextChoice)?

    /// Writes a PDF's own embedded text out, instead of OCRing a picture of it.
    ///
    /// Only for the plain-text format. `json` and `jsonl` are Vision's
    /// observation schema — per-line bounding boxes and confidences — and a PDF's
    /// text layer cannot honestly be dressed up as that. Offering it would mean
    /// fabricating geometry, which is worse than the problem.
    ///
    /// Page breaks are a blank line, which is what `mac-ocr --format text`
    /// produces between pages, so a downstream script does not need to care
    /// which route produced the file.
    /// Returns the 1-based numbers of pages that contributed nothing **and had
    /// something to contribute** — an image with no text layer, which is content
    /// OCR could have recovered and this route silently skipped (C19).
    ///
    /// A page with neither text nor an image is a genuinely blank leaf and is not
    /// reported: crying loss over the blank verso of a chapter opener would train
    /// people to ignore the warning that matters.
    @discardableResult
    nonisolated static func writeEmbeddedText(
        from input: URL, to output: URL, password: String?
    ) throws -> [Int] {
        guard let doc = Flattener.open(input, password: password) else {
            throw SearchablePDF.Failure.unreadable
        }
        var pages: [String] = []
        var skipped: [Int] = []
        // Real extracted text, ignoring the markers below. The guard at the end
        // has to be "did we get anything out of this file", and once markers are
        // written into the body they would otherwise satisfy it on their own —
        // turning the all-scan refusal into a file full of apologies.
        var foundText = false
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else {
                // Unreadable page. Nothing to extract and no way to tell what was
                // there, which is exactly the case invariant 1 is about.
                skipped.append(i + 1)
                pages.append("[page \(i + 1): could not be read — no text extracted]")
                continue
            }
            let text = page.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               Flattener.pageIsAnImage(page) {
                // The marker goes in the file, not only in the log. A run that
                // drops thirty pages of appendix must not produce an artifact
                // that reads as complete — a downstream script never sees the
                // log line, and the gap between two "\n\n" is invisible.
                skipped.append(i + 1)
                pages.append("[page \(i + 1): image with no text layer — "
                             + "not OCR'd, re-run in Searchable PDF mode to read it]")
            } else {
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    foundText = true
                }
                pages.append(text)
            }
        }
        let body = pages.joined(separator: "\n\n")
        guard foundText else { throw SearchablePDF.Failure.noTextFound }
        // Staged and moved, like every other write here: invariant 2 applies to
        // this path too, and it is the one that overwrites a previous result.
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mac-ocr-gui-extract-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try body.write(to: scratch, atomically: true, encoding: .utf8)
        try SearchablePDF.publish(scratch, to: output)
        return skipped
    }

    /// True while the pre-flight scan is reading the inputs. Start is disabled
    /// meanwhile, so the scan cannot be launched twice.
    @Published var isPreflighting = false

    /// Inputs whose own text is better than anything this run will produce.
    ///
    /// Sampling every file costs one `PDFDocument` open each, so it happens off
    /// the main actor — a 78-file batch would otherwise freeze the window for
    /// the length of the scan, which is the U5 mistake with a different cause.
    nonisolated static func filesWithDigitalText(
        in files: [URL], password: String?
    ) -> [URL] {
        files.filter { Flattener.hasDigitalText($0, password: password) }
    }

    /// What to report for a thrown error, **asking the control before calling a
    /// cancellation a failure**.
    ///
    /// R63. The Extract Text route caught everything and reported `.failed` with
    /// the error's description — and `Recogniser.extract` throws
    /// `Failure.cancelled` when the user cancels, whose description is
    /// "Cancelled." So cancelling a Plain Text run put a red ✗ against every
    /// in-flight file, with "Cancelled." as the reason it *failed*, and counted
    /// them as failures in the run report and in `failedFiles` — which is what
    /// Retry Failed then offers to re-run.
    ///
    /// The searchable route already gets this right, in **seven** separate places,
    /// each with a comment saying why (R14: "a cancelled jbig2 child surfaces here
    /// as a throw, and is a cancellation, not a broken file"). This is that rule
    /// as a function, so the eighth site cannot hold a different opinion.
    nonisolated static func outcome(for error: Error,
                                    cancelled: Bool) -> (Runner.Result.Outcome, String) {
        cancelled ? (.cancelled, "Cancelled.") : (.failed, error.localizedDescription)
    }

    /// Whether the born-digital pre-flight applies in this state — **and
    /// therefore whether the settings panel has to show its toggle** (A10.1).
    ///
    /// One predicate with two readers, on purpose. `start()` decided this inline
    /// and `SettingsView` drew the control under a *different* condition
    /// (`case .searchablePDF` **and** `if rebuildImages`), so in Extract Text the
    /// setting was live and its only control was in the other mode, under a toggle
    /// that mode does not have. Tick "Don't ask again" once there and Extract Text
    /// silently OCRs a picture of good text — the loss the alert itself puts at 9%
    /// of the words — with **no control in the panel able to turn it back on**.
    /// The routes back were Reset to Defaults, or switching mode, opening
    /// Settings, and switching back.
    ///
    /// U19 and U23 are about a property enforced only in the view. This is the
    /// inverse: a live setting *hidden* by the view in a state where it still
    /// applies. Both are fixed the same way — one function, and nobody gets to
    /// hold a second opinion.
    nonisolated static func warnsAboutDigitalText(mode: Prefs.Mode,
                                                  rebuildImages: Bool) -> Bool {
        switch mode {
        // Searchable PDF + rebuild *destroys* the existing text (C17).
        case .searchablePDF: return rebuildImages
        // Extract Text destroys nothing — but it still hands back OCR of a picture
        // of text the file was carrying perfectly well, which for plain text this
        // app can simply read out instead.
        case .text: return true
        }
    }

    nonisolated static func digitalTextWarning(for digital: [URL], of total: Int,
                                              mode: Prefs.Mode) -> String {
        let names = digital.prefix(5).map(\.lastPathComponent).joined(separator: "\n• ")
        let more = digital.count > 5 ? "\n• …and \(digital.count - 5) more" : ""
        let subject = digital.count == 1 ? "This file already contains" : "These files already contain"
        let scope = digital.count == total
            ? ""
            : " (\(digital.count) of \(total) in the batch)"
        // Mode-aware, because the un-qualified wording named a harm that cannot
        // happen in Extract Text — nothing is rebuilt and nothing is discarded,
        // and `start()`'s own comment says so. A message describing destruction
        // that is not on offer pushes the user toward Cancel for the wrong reason,
        // which is A3.3's shape in an alert instead of an error (A5.4, corrected by
        // A10.1: it is wrong for *every* Extract Text format, not only json).
        let harm = mode == .text
            ? "\n\nOCR would read a picture of that text instead of the text itself, and "
                + "come out worse — measured on one such book, 9% of the words were lost and "
                + "about one word in seven of the rest was an OCR error. Nothing is "
                + "overwritten either way; this is about which text ends up in the output.\n\n"
                + "If the existing text is broken, OCR is the right thing to use."
            : "\n\nRebuilding the pages as images discards that text and replaces it with "
                + "Vision's, which is usually worse — measured on one such book, 9% of the "
                + "words were lost and about one word in seven of the rest was an OCR "
                + "error.\n\nIf the existing text is broken, re-OCRing is the right thing "
                + "to do."
        return "\(subject) selectable text that was not produced by OCR\(scope):\n\n• "
            + names + more + harm
    }

    /// `note`, when there is one, is the first line of the run log: why this
    /// batch exists, when it is not simply "the user pressed Start". Passed
    /// through rather than stored on the model — a stored one survives every
    /// path that declines to run (no binary, the pre-flight cancelled) and
    /// reappears as the header of an unrelated batch later.
    func start(note: String? = nil) {
        // `!isImporting` is here and not only in `canStart`: a guard that lives in
        // the view is a guard for the button, and U19 and U23 are both entries
        // about a door someone else can walk through. A batch frozen while a walk
        // is still expanding is U1's "8,001 rows over Done — 1 of 1 succeeded".
        guard !files.isEmpty, !isRunning, !isPreflighting, !isImporting else { return }

        // Two different wrongs, both worth stopping for — and the condition lives
        // in `warnsAboutDigitalText` rather than here, because the settings panel
        // has to draw the toggle under exactly this condition and used not to
        // (A10.1).
        let d = Prefs.store
        let mode = Prefs.Mode(rawValue: d.string(forKey: Prefs.mode) ?? "") ?? .searchablePDF
        guard Self.warnsAboutDigitalText(
                  mode: mode, rebuildImages: d.bool(forKey: Prefs.rebuildImages)),
              d.bool(forKey: Prefs.warnDigitalText) else {
            run(files, note: note)
            return
        }

        let candidates = files
        let saved = d.string(forKey: Prefs.password) ?? ""
        let password = saved.isEmpty ? nil : saved
        isPreflighting = true
        // Paired with the `defer` below, so the quit gate can see this window too.
        RunControl.beginPreflight()
        DispatchQueue.global(qos: .userInitiated).async {
            let digital = OCRModel.filesWithDigitalText(in: candidates, password: password)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Cleared when the DECISION is over, not when the scan is.
                // `askAboutDigitalText` below runs a modal NSAlert, and
                // main-queue work executes behind one — NSModalPanelRunLoopMode
                // is in the main run loop's mode set, which was checked rather
                // than assumed. So clearing the flag first left isCommitted
                // false while the alert was up, and U20's async import appended
                // to a batch that had already been frozen: "Done — 1 of 1
                // succeeded" over a list of 301, which is U1 for the third time
                // (U21).
                //
                // `defer`, because four of the five branches below hand off to
                // `run()`, which sets isRunning synchronously — so isCommitted
                // never goes false between the two — and the fifth has to clear
                // it on the way out.
                defer { self.isPreflighting = false; RunControl.endPreflight() }
                guard !digital.isEmpty else {
                    self.run(candidates, note: note); return
                }

                let choice = Self.digitalTextDecisionForTesting?(digital, candidates.count)
                    ?? self.askAboutDigitalText(digital, of: candidates.count)
                switch choice {
                case .ocrAnyway:
                    self.run(candidates, note: note)
                case .useExisting:
                    self.run(candidates, readingTextFrom: Set(digital), note: note)
                case .skipThem:
                    let rest = candidates.filter { !digital.contains($0) }
                    // `formUnion`, not assignment (A5.4). `run` is careful to
                    // `subtract` from this set; assigning here discarded every
                    // mark an earlier decision had left, so a second Skip Those
                    // in one session forgot what the first one skipped and the
                    // rows lost their ⊘.
                    self.skipped.formUnion(digital)
                    let skipped = "Skipped \(digital.count) file(s) that already had "
                        + "selectable text; their own text is kept."
                    guard !rest.isEmpty else {
                        self.log.append(LogLine(text: skipped + " Nothing left to run.",
                                                kind: .info))
                        // No run, so no chain continues from here (R60) and a
                        // retry that got this far is put back (A5.2).
                        self.abandonRetry()
                        return
                    }
                    self.run(rest, note: note, leftOut: digital)
                    self.log.append(LogLine(text: skipped, kind: .info))
                case .cancel:
                    self.log.append(LogLine(text: "Start cancelled — nothing was changed.",
                                            kind: .info))
                    // The sentence above is the reason this call is here: it was
                    // false for a retry, which had had its list narrowed and every
                    // verdict erased by the time the alert went up (A5.2).
                    self.abandonRetry()
                }
            }
        }
    }

    /// Puts the question on screen. Returns what the user chose.
    ///
    /// The options differ by mode because the wrong thing differs by mode. In
    /// Searchable PDF the text is about to be destroyed, so the alternative is
    /// to leave those files alone. In Extract Text nothing is destroyed and
    /// there is a strictly better answer available — read the text out — so
    /// that is offered, and made the default.
    private func askAboutDigitalText(_ digital: [URL], of total: Int) -> DigitalTextChoice {
        let d = Prefs.store
        let mode = Prefs.Mode(rawValue: d.string(forKey: Prefs.mode) ?? "") ?? .searchablePDF
        let format = Prefs.TextFormat(rawValue: d.string(forKey: Prefs.textFormat) ?? "") ?? .text
        // Only plain text can be read out honestly: json and jsonl are Vision's
        // observation schema, and a text layer has no bounding boxes to put in it.
        let canReadInstead = mode == .text && format == .text

        let alert = NSAlert()
        alert.messageText = digital.count == 1
            ? "This PDF already has selectable text."
            : "\(digital.count) of these PDFs already have selectable text."
        alert.informativeText = Self.digitalTextWarning(for: digital, of: total, mode: mode)
        alert.alertStyle = .warning

        var actions: [DigitalTextChoice] = []
        if canReadInstead {
            alert.addButton(withTitle: "Use Existing Text"); actions.append(.useExisting)
            alert.addButton(withTitle: "OCR Anyway"); actions.append(.ocrAnyway)
        } else {
            alert.addButton(withTitle: "OCR Anyway"); actions.append(.ocrAnyway)
            if digital.count != total {
                alert.addButton(withTitle: "Skip Those"); actions.append(.skipThem)
            }
        }
        alert.addButton(withTitle: "Cancel"); actions.append(.cancel)
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"

        let response = alert.runModal()
        if alert.suppressionButton?.state == .on {
            d.set(false, forKey: Prefs.warnDigitalText)
        }
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard index >= 0, index < actions.count else { return .cancel }
        return actions[index]
    }

    /// Runs a batch that has already been through the pre-flight.
    ///
    /// `readingTextFrom` names inputs whose own embedded text is to be written
    /// out instead of OCRing them — the Extract Text answer to C17's problem.
    /// They still travel through the same queue, tally and log, so a mixed batch
    /// reports as one batch.
    private func run(_ batch: [URL], readingTextFrom extract: Set<URL> = [],
                     note: String? = nil, leftOut: [URL] = []) {
        guard !batch.isEmpty, !isRunning else { return }

        // A5.4. Cancel pressed during the pre-flight, when there was no
        // `RunControl` yet to record it. Honoured here rather than dropped, and
        // *before* `log = []` below, which is what used to erase the "Cancelling…"
        // line and leave the user watching the batch start anyway.
        if cancelledDuringPreflight {
            cancelledDuringPreflight = false
            log.append(LogLine(text: "Start cancelled — nothing was changed.",
                               kind: .info))
            abandonRetry()
            return
        }

        // Re-checked here, not only at the click. The file list is frozen when
        // Start is pressed but the destination is read at this point, so the two
        // halves of the batch definition were taken at different moments — and
        // unticking "Save beside each original" during the pre-flight left
        // destinationReady false while `uniqueOutputs` quietly fell back to
        // `file.deletingLastPathComponent()`, writing the whole batch beside the
        // originals instead of into a folder the user never chose (U19).
        guard destinationReady else {
            isPreflighting = false
            log.append(LogLine(
                text: "Nothing was written: choose an output folder, or turn on "
                    + "\"Save beside each original\".",
                kind: .failure))
            return
        }
        let destination = besideOriginal ? nil : outputFolder
        let control = RunControl()
        self.control = control

        // Running several files at once is ~3x faster than one at a time. An
        // OperationQueue rather than a TaskGroup because the per-file work
        // blocks on children, and blocking Swift-concurrency's cooperative
        // threads is exactly what it asks you not to do.
        let limit = max(1, min(Prefs.store.integer(forKey: Prefs.concurrency),
                               Prefs.maxConcurrency))

        // **Where the ~3x actually comes from.** It was never threads: Vision
        // does not parallelise across concurrent requests inside one process
        // (1.08x at six), so while recognition ran in-process this queue bought
        // almost nothing and the corpus gate took 187 minutes against 75. It is
        // process-level parallelism, and R40 puts it back by giving each file's
        // recognition its own helper process. At most one helper per file in
        // flight, so this queue's limit is also the helper count.
        //
        // Not worth it for a batch that cannot be concurrent: with one file, or
        // with the setting turned down to one, there is nothing to overlap with
        // and the helper would only pay Vision's ~0.20s start-up a second time.
        let useHelper = Recogniser.helperIsWorthIt(concurrency: limit,
                                                   files: batch.count)
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = limit
        opQueue.qualityOfService = .userInitiated
        self.queue = opQueue

        isRunning = true
        completed = 0
        total = batch.count
        inFlight = []
        // Only this batch's files: a list still showing last run's ticks beside
        // files that have not started again would be a lie about the present.
        outcomes = [:]
        stages = [:]
        // …but only for the files in *this* batch. `skipThem` sets `skipped`
        // and then calls straight into here, so clearing the whole set wiped
        // the mark two lines after it was made and U26's skipped glyph could
        // never appear at all. Subtracting the batch keeps that mark while
        // still clearing anything stale about a file that is running now.
        skipped.subtract(batch)

        // The log used to open with the pipeline's steps — the mac-ocr command
        // line, the rebuild, the JBIG2 merge. That is a developer's view of the
        // run, and this app is for people who want their scans searchable. The
        // steps still exist in Settings' command preview, where someone looking
        // for them will look. What the window shows is progress, and afterwards
        // what happened to each file.
        log = []
        // Why this batch exists, when it is not simply "the user pressed Start".
        // Passed in by `retryFailures` through `start`. A parameter rather than
        // model state, so a path that declines to run cannot leave it behind to
        // head an unrelated batch later.
        if let note { log.append(LogLine(text: note, kind: .info)) }
        // Both clocks. The wall clock is what a person reads off a report —
        // "which run was this?" — and the monotonic one is what the elapsed
        // time has to come from, because an overnight batch is exactly when a
        // clock adjustment lands and R30 is what happens when the two are
        // confused.
        runStarted = Date()
        runStartedMonotonic = DispatchTime.now()

        announce(batch.count == 1
                 ? "Started OCR on \(batch[0].lastPathComponent)."
                 : "Started OCR on \(batch.count) files.")

        // Read once, on the main actor, rather than from each worker thread.
        // Every per-file setting travels in this snapshot; the Settings sheet
        // stays open during a run, and re-reading UserDefaults per file made a
        // mid-batch change apply to some files and not others.
        let settings = Prefs.Snapshot.current()
        let isSearchable = settings.mode == .searchablePDF
        let needsRebuild = Prefs.store.bool(forKey: Prefs.rebuildImages) && isSearchable
        let rebuildMode = Flattener.Mode(
            rawValue: Prefs.store.string(forKey: Prefs.rebuildMode) ?? "")
            ?? .auto
        let besideOriginal = self.besideOriginal
        let password = settings.password.isEmpty ? nil : settings.password

        // Said once, up front, because the alternative is finding out 255 times.
        // An unsupported `-l` code is not ignored: mac-ocr exits 64 with
        // "Unsupported recognition language" and every file in the batch fails.
        // The usual way to get here is ticking Fast, which drops the list from
        // 30 languages to 6. Settings warns at the point of the mistake; this is
        // for the run that was already configured before anyone read that.
        //
        // Read from `settings`, not from UserDefaults again: every per-file
        // setting travels in the snapshot, and a second reader of the same key
        // is how a mid-batch change came to apply to some files and not others.
        let unsupported = Recogniser.unsupportedLanguages(in: settings.languages,
                                                         fast: settings.fast)
        if !unsupported.isEmpty {
            log.append(LogLine(
                text: "\(unsupported.joined(separator: ", ")) "
                    + (unsupported.count == 1 ? "is" : "are")
                    + " not a recognition language this Mac supports"
                    + (settings.fast ? " with Fast on" : "")
                    + " — every file will fail. Settings ▸ Recognition ▸ Languages.",
                kind: .failure))
        }

        // Said once for the batch, not once per file — a 255-file run would
        // otherwise carry 255 copies of it. A build with no helper in it still
        // works; it is just back to the throughput R40 is about, and going
        // quiet about that is how a 2.5x regression shipped unnoticed once.
        if useHelper, Recogniser.helperPath() == nil {
            log.append(LogLine(
                text: "The recognition helper is missing from this build, so "
                    + "recognition cannot use more than one core at a time and "
                    + "this batch will take considerably longer.",
                kind: .info))
        }

        let textExt = settings.textFormat.fileExtension
        let outputSuffix = isSearchable ? ".ocr" : ""
        let outputExt = isSearchable ? "pdf" : textExt

        // A fresh Start begins a new chain of reservations; a retry continues the
        // previous one's. **Not cleared from `add`, `remove` or `clearFiles`**,
        // and that is a correction to R60's own recorded fix direction: clearing
        // at a door reopens the defect whenever a retry follows the door. Drop a
        // folder holding a previous run's results, have one file fail, add an
        // unrelated file, then press Retry Failed — the list changed, so the
        // reservations would be gone, and the retry takes the protected name
        // again. The chain ends where a chain can actually end: at a Start that
        // is not a retry.
        if continuesRetryChain {
            continuesRetryChain = false
        } else {
            claimedByEarlierAttempts = []
            previousOutputs = [:]
        }
        // A run is really beginning, so there is nothing to put back: dropped, not
        // restored (A5.2). This is the one exit from `retryPutBack` that is not
        // `abandonRetry`, and it is the definition of the two states — a retry
        // either ran or it did not.
        retryPutBack = nil
        // Each retried input's own slot from the previous attempt, given back so
        // it is reused rather than renamed again.
        let releasing = Set(batch.compactMap { previousOutputs[$0] })
        let outputs = Self.uniqueOutputs(
            for: batch, besideOriginal: besideOriginal, folder: destination,
            suffix: outputSuffix, extension: outputExt,
            alsoClaimed: claimedByEarlierAttempts, releasing: releasing)

        // Recorded *after* resolving, so the next attempt in this chain knows
        // both what this one read and what it wrote. `files`, not `batch`: a file
        // the user chose to skip is still a file on disk that this batch had in
        // hand, and over-reserving only ever renames an output — visibly, through
        // `renamedOutputs` — where under-reserving destroys one.
        claimedByEarlierAttempts.formUnion(files)
        claimedByEarlierAttempts.formUnion(outputs.values)
        for (input, output) in outputs { previousOutputs[input] = output }

        // uniqueOutputs appends " 2" when two inputs would claim one path. That
        // rename was invisible: a user with two files called scan.pdf saw two
        // ✓ scan.pdf lines and no way to tell which became "scan 2.ocr.pdf".
        resolvedOutputs = outputs
        renamedOutputs = outputs.filter { input, output in
            let base = input.deletingPathExtension().lastPathComponent
            return output.lastPathComponent != "\(base)\(outputSuffix).\(outputExt)"
        }

        tally = (0, 0, 0)
        stages = [:]
        // Per batch, like `tally`: a count left over from the last run would
        // describe the wrong batch in this run's report (R41).
        recognitionFallbacks = 0
        jbig2Files = 0
        finishUp = { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.inFlight = []
            // Tell the control it is over before dropping it: the app delegate
            // asks the registry whether anything is running, and a control
            // awaiting deallocation must not answer yes.
            self.control?.finished()
            self.control = nil
            self.queue = nil
            self.finishUp = nil

            let (ok, bad, stopped) = self.tally
            var summary = "Done — \(ok) of \(batch.count) succeeded"
            if bad > 0 { summary += ", \(bad) failed" }
            if stopped > 0 { summary += ", \(stopped) cancelled" }
            self.log.append(LogLine(
                text: summary + ".",
                kind: bad > 0 ? .failure : (stopped > 0 ? .info : .success)))
            self.announce(summary + ".", important: true)

            // The written report, last — so the log it copies is complete,
            // including the summary line above. Writing it before that point
            // would produce a report of a run that had not finished.
            self.writeReport(batch: batch, leftOut: leftOut, settings: settings,
                             rebuildImages: needsRebuild, rebuildMode: rebuildMode,
                             concurrency: limit,
                             // `isSearchable` too (A9.4). `recognitionInHelpers`
                             // was computed with no reference to the mode, so an
                             // Extract Text batch — which calls
                             // `Recogniser.extract`, a function with no helper
                             // parameter at all — reported "Recognition runs in:
                             // helper processes" over a run that never launched
                             // one. And `recognitionFallbacks` stays 0, because
                             // nothing fell back when nothing was tried, so the
                             // qualifier that would have made the row honest never
                             // appeared either. R41's own defect, restored inside
                             // R41's own row for a different reason.
                             recognitionInHelpers: isSearchable && useHelper
                                 && Recogniser.helperPath() != nil,
                             recognitionFallbacks: self.recognitionFallbacks,
                             jbig2Files: self.jbig2Files,
                             destination: destination)

            if ok > 0,
               Prefs.store.bool(forKey: Prefs.openWhenDone),
               let folder = OCRModel.folderToReveal(destination: destination,
                                                    inputs: batch) {
                NSWorkspace.shared.open(folder)
            }
        }

        for file in batch {
            opQueue.addOperation { [weak self] in
                // Cancelled while queued: never launch it at all.
                if control.isCancelled {
                    DispatchQueue.main.async { self?.finish(file, outcome: .cancelled, message: "") }
                    return
                }

                DispatchQueue.main.async { self?.inFlight.append(file) }

                let report: (Runner.Result.Outcome, String) -> Void = { outcome, message in
                    DispatchQueue.main.async {
                        self?.stages[file] = nil
                        self?.finish(file, outcome: outcome, message: message)
                    }
                }
                // Phase label plus an absolute fraction for this file.
                let note: (String, Double) -> Void = { label, fraction in
                    DispatchQueue.main.async {
                        self?.stages[file] = (label, fraction)
                    }
                }
                // Said once per file at most: recognition fell back out of its
                // helper process, so this file was done the slow way. Counted as
                // well as logged, because the run report has to describe what
                // happened rather than what was configured (R41).
                let fellBack: (String) -> Void = { text in
                    DispatchQueue.main.async {
                        self?.recognitionFallbacks += 1
                        self?.log.append(LogLine(
                            text: "\(file.lastPathComponent): \(text)", kind: .info))
                    }
                }
                // Counted, not logged: the route is not news to the user, but the
                // report has to be able to say what actually happened (A9.2).
                let tookJBIG2Route: () -> Void = {
                    DispatchQueue.main.async { self?.jbig2Files += 1 }
                }
                // Logged, not counted, and that is the other way round from the two
                // above. C28: this is the one path in the pipeline that can degrade
                // ink the recogniser missed, and invariant 1 says a path that can drop
                // a line has to say so. Said once per file at most.
                let shrunkTextPageNote: (String) -> Void = { text in
                    DispatchQueue.main.async {
                        self?.log.append(LogLine(
                            text: "\(file.lastPathComponent): \(text)", kind: .info))
                    }
                }
                // C29, and the same shape for the same reason: a rebuild replaces a
                // born-digital page's exact text with OCR of a raster of it, which is
                // a text layer dropped, which invariant 1 says has to be said out
                // loud. ⚠️ A separate closure from the one above, but NOT because
                // sharing would lose a report — this one is byte-identical to it and
                // both are logged, so one closure called twice would log both lines.
                // See the parameter's own doc comment: the "would swallow the other"
                // reason was refuted from these two call sites.
                let digitalTextPageNote: (String) -> Void = { text in
                    DispatchQueue.main.async {
                        self?.log.append(LogLine(
                            text: "\(file.lastPathComponent): \(text)", kind: .info))
                    }
                }

                if isSearchable {
                    SearchablePDF.makeSearchablePDF(
                        file: file,
                        output: outputs[file] ?? file.deletingLastPathComponent()
                            .appendingPathComponent(
                                file.deletingPathExtension().lastPathComponent + ".ocr.pdf"),
                        rebuild: needsRebuild, rebuildMode: rebuildMode,
                        password: password, settings: settings,
                        control: control, useHelper: useHelper,
                        progress: note, fellBack: fellBack,
                        tookJBIG2Route: tookJBIG2Route,
                        shrunkTextPageNote: shrunkTextPageNote,
                        digitalTextPageNote: digitalTextPageNote,
                        // The same logged channel: one closure called twice logs both
                        // lines (the parameter's doc comment), so sharing it loses none.
                        unreadLineNote: digitalTextPageNote,
                        modelFallbackNote: digitalTextPageNote, report: report)
                    return
                }

                // The file already had better text than OCR would produce, and
                // the user said to use it. No subprocess, no rebuild — just read
                // it out. Fast enough that the bar never needs to move.
                if extract.contains(file) {
                    note("Reading the existing text", -1)
                    let target = outputs[file] ?? file.deletingLastPathComponent()
                        .appendingPathComponent(
                            file.deletingPathExtension().lastPathComponent + "." + textExt)
                    do {
                        let skipped = try Self.writeEmbeddedText(
                            from: file, to: target, password: password)
                        if skipped.isEmpty {
                            report(.succeeded, "used the PDF's own text; no OCR was run")
                        } else {
                            // Invariant 1: this path can drop a page, so it says
                            // which. The file carries the same note in place.
                            let list = skipped.count > 6
                                ? skipped.prefix(6).map(String.init).joined(separator: ", ")
                                    + " and \(skipped.count - 6) more"
                                : skipped.map(String.init).joined(separator: ", ")
                            report(.succeeded,
                                   "used the PDF's own text; no OCR was run — but "
                                   + "\(skipped.count) page\(skipped.count == 1 ? "" : "s") "
                                   + "(\(list)) carry an image with no text and were "
                                   + "not read. Re-run in Searchable PDF mode for those.")
                        }
                    } catch {
                        report(.failed, error.localizedDescription)
                    }
                    return
                }

                // No fraction: recognition of a whole file reports nothing
                // useful part-way for the single-page images this mode is
                // usually given. Claiming 0.5 pinned the bar at exactly half
                // for the whole of a single-file run, which reads as a stall.
                // An indeterminate bar is the honest shape.
                note("Recognising", -1)
                let target = outputs[file] ?? destination?
                    .appendingPathComponent(
                        file.deletingPathExtension().lastPathComponent + "." + textExt)
                    ?? file.deletingLastPathComponent().appendingPathComponent(
                        file.deletingPathExtension().lastPathComponent + "." + textExt)
                do {
                    try Recogniser.extract(from: file, to: target, settings: settings,
                                           password: password,
                                           isCancelled: { control.isCancelled })
                    report(.succeeded, "")
                } catch {
                    let (outcome, message) = Self.outcome(for: error,
                                                          cancelled: control.isCancelled)
                    report(outcome, message)
                }
            }
        }

    }


    /// Assigns every input a distinct output path.
    ///
    /// Two files with the same base name in different folders both mapped to one
    /// output, so the second silently overwrote the first — and under
    /// concurrency they raced for the same path. Resolved once, up front, on the
    /// main actor.
    ///
    /// Outputs are also kept off **every input in the batch**, not merely off
    /// each other. Re-running a folder that already holds a previous run's
    /// results puts both `scan.pdf` and `scan.ocr.pdf` in the batch, and
    /// `scan.pdf` would claim `scan.ocr.pdf` as its destination — a path another
    /// worker is concurrently reading. `publish` would then replace a file
    /// mid-read. Seeding `claimed` with the inputs pushes the collision to
    /// `scan 2.ocr.pdf` instead.
    ///
    /// **And that protection is only as wide as the list it is given, which is
    /// how R60 destroyed a file.** `retryFailures` narrows `files` to the
    /// failures, so the sibling that was doing the protecting is no longer in the
    /// batch and the retry claims the name that had been reserved away from it.
    /// `alsoClaimed` carries the earlier attempt's inputs *and* its outputs
    /// forward; `releasing` gives each retried input its own previous slot back,
    /// so a retry reuses `scan 2.ocr.pdf` rather than being pushed to a third
    /// name on every attempt. Both are needed and neither is sufficient — R60
    /// records the two ways a one-sided version of this fails its own test.
    nonisolated static func uniqueOutputs(
        for files: [URL],
        besideOriginal: Bool,
        folder: URL?,
        suffix: String,
        extension ext: String,
        alsoClaimed: Set<URL> = [],
        releasing: Set<URL> = []
    ) -> [URL: URL] {
        func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }
        // Union in this order deliberately: an input of *this* batch is claimed
        // even if `releasing` names it, because a path being read right now is
        // the case the whole function exists for.
        var claimed = Set(alsoClaimed.map(key)).subtracting(releasing.map(key))
        claimed.formUnion(files.map(key))
        var result: [URL: URL] = [:]
        for file in files {
            let dir = besideOriginal ? file.deletingLastPathComponent()
                                     : (folder ?? file.deletingLastPathComponent())
            let base = file.deletingPathExtension().lastPathComponent
            var candidate = dir.appendingPathComponent("\(base)\(suffix).\(ext)")
            var n = 2
            // Lowercased: the default APFS volume is case-insensitive, so
            // "Scan.ocr.pdf" and "scan.ocr.pdf" are one file and two workers
            // raced for it, silently discarding one result.
            while claimed.contains(candidate.standardizedFileURL.path.lowercased()) {
                candidate = dir.appendingPathComponent("\(base) \(n)\(suffix).\(ext)")
                n += 1
            }
            claimed.insert(candidate.standardizedFileURL.path.lowercased())
            result[file] = candidate
        }
        return result
    }

    /// Running totals for the batch in flight. Main-actor only.
    private var tally: (succeeded: Int, failed: Int, cancelled: Int) = (0, 0, 0)

    /// How many files in this batch gave up on their helper process and
    /// recognised in the app instead (R40's fallback). Counted so the run report
    /// can say what *happened* rather than what was configured — a helper that is
    /// present and broken used to be reported as though it had been used (R41).
    private var recognitionFallbacks = 0
    /// Files whose published copy really carries JBIG2 streams (A9.2).
    private var jbig2Files = 0

    /// When the batch in flight began, on both clocks. See `run(_:binary:)`.
    private var runStarted: Date?
    private var runStartedMonotonic: DispatchTime?

    /// Where the last finished batch's report was written, if one was.
    /// Published so the results pane can offer to reveal it.
    @Published var lastReport: URL?

    /// Writes the run report, and says in the log what it did.
    ///
    /// Never throws and never fails the batch: the documents are already
    /// written and a missing report is not a lost page. But it does not fail
    /// *silently* either — the point of the feature is knowing what happened,
    /// and a report that was not written while the log claims one exists is the
    /// same shape as the bug it fixes.
    private func writeReport(batch: [URL], leftOut: [URL], settings: Prefs.Snapshot,
                             rebuildImages: Bool, rebuildMode: Flattener.Mode,
                             concurrency: Int, recognitionInHelpers: Bool,
                             recognitionFallbacks: Int, jbig2Files: Int,
                             destination: URL?) {
        lastReport = nil
        guard Prefs.store.bool(forKey: Prefs.writeRunReport) else { return }
        let finished = Date()
        let elapsed = runStartedMonotonic.map {
            Double(DispatchTime.now().uptimeNanoseconds &- $0.uptimeNanoseconds) / 1_000_000_000
        } ?? 0
        let context = RunReport.Context(
            version: Updater.currentVersion,
            started: runStarted ?? finished,
            finished: finished,
            elapsed: elapsed,
            settings: settings,
            rebuildImages: rebuildImages,
            rebuildMode: rebuildMode,
            concurrency: concurrency,
            recognitionInHelpers: recognitionInHelpers,
            recognitionFallbacks: recognitionFallbacks,
            jbig2Files: jbig2Files,
            destination: destination,
            // `batch` is what ran; "Skip Those" hands `run` the remainder and
            // keeps the skipped ones out of it. Counting only `batch` would let
            // a report say "10 files, 10 succeeded" about a drop of fourteen —
            // an omission of exactly the shape invariant 1 forbids. Passed in
            // rather than read off `self.skipped`, which also holds marks from
            // earlier runs.
            inputs: batch + leftOut,
            outcomes: outcomes,
            skipped: Set(leftOut),
            log: log.map(\.text))
        switch RunReport.write(context) {
        case .success(let url):
            lastReport = url
            log.append(LogLine(text: "Run report: \(url.path)", kind: .info))
        case .failure(let error):
            log.append(LogLine(
                text: "Couldn't write the run report: \(error.localizedDescription)",
                kind: .failure))
        }
    }

    /// Wraps up the batch. Held as a closure so it captures the batch's
    /// destination and size, and runs exactly once — when the last file lands.
    private var finishUp: (() -> Void)?

    /// Where "open the output folder when finished" should point.
    ///
    /// `destination` is nil precisely when "save beside each original" is on,
    /// which is the case the setting most obviously means to cover — so falling
    /// back to the first input's folder is the whole point, not an edge case.
    /// Guarding on `let folder = destination` instead made the setting do
    /// nothing in exactly that configuration.
    nonisolated static func folderToReveal(destination: URL?, inputs: [URL]) -> URL? {
        if let destination { return destination }
        return inputs.first?.deletingLastPathComponent()
    }

    /// Records one finished file. Log order is completion order, which with
    /// several files in flight won't match the list order — that's honest.
    ///
    /// Every queued file reports exactly once, even when cancelled before it
    /// launched, so `completed` always reaches `total` and the batch finishes.
    private func finish(_ file: URL, outcome: Runner.Result.Outcome, message: String) {
        guard isRunning else { return }
        let name = file.lastPathComponent
        inFlight.removeAll { $0 == file }
        // Before `completed`, so a view recomputing on either one never sees a
        // file that is neither in flight nor finished.
        outcomes[file] = outcome
        stages[file] = nil
        completed += 1

        switch outcome {
        case .succeeded:
            tally.succeeded += 1
            log.append(LogLine(text: "✓ \(name)", kind: .success))
            // Where it went. With "beside each original" there is no single
            // destination on screen to infer it from, and after a partly-failed
            // batch the user needs to find the ones that worked.
            if let output = resolvedOutputs[file] {
                let note = renamedOutputs[file] != nil
                    ? "    → \(output.path)  (renamed; another input claimed that name)"
                    : "    → \(output.path)"
                log.append(LogLine(text: note, kind: .info))
            }
            // mac-ocr is silent on success; surface it if it isn't.
            if !message.isEmpty {
                log.append(LogLine(text: "    \(message)", kind: .info))
            }
        case .cancelled:
            tally.cancelled += 1
            log.append(LogLine(text: "⊘ \(name) — cancelled", kind: .info))
        case .failed:
            tally.failed += 1
            log.append(LogLine(text: "✗ \(name)", kind: .failure))
            log.append(LogLine(text: "    \(message)", kind: .failure))
        }

        // Spoken as it happens. Suppressed for the file that ends the batch,
        // because `finishUp` announces the summary a moment later and saying
        // both is just noise — on a single-file run it would be three
        // announcements for one document.
        if completed < total {
            let progressed = total > 1 ? " — \(completed) of \(total)" : ""
            switch outcome {
            case .succeeded: announce("\(name) finished\(progressed).")
            case .cancelled: announce("\(name) cancelled\(progressed).")
            case .failed: announce("\(name) failed\(progressed). \(message)")
            }
        }

        if completed >= total { finishUp?() }
    }

    func cancel() {
        // Not opQueue.cancelAllOperations(): a cancelled Operation never runs,
        // so it would never report back and the batch would never finish.
        // control.isCancelled makes each queued file return immediately instead.
        //
        // A5.4: unguarded, this was a **silent no-op** in the committed-but-not-
        // running states. `control` does not exist until `run()`, so during the
        // pre-flight it cancelled nothing — and the "Cancelling…" line it appended
        // was then erased by `run()`'s `log = []`, so the user pressed Cancel, saw
        // a line appear, and watched the batch start anyway. Not reachable from
        // today's UI, because the button is rendered only `if model.isRunning` —
        // one `if` in a view standing between this and a lie, which is the U19/U23
        // shape this codebase keeps paying for.
        guard let control else {
            // Committed but not running: the pre-flight is the thing to stop, and
            // the honest way to stop it is to refuse the run it is about to ask
            // for. `abandonRetry` also puts back a retry that got this far (A5.2).
            if isPreflighting {
                cancelledDuringPreflight = true
                log.append(LogLine(text: "Cancelling…", kind: .info))
            }
            return
        }
        control.cancel()
        log.append(LogLine(text: "Cancelling…", kind: .info))
    }

    /// Set by `cancel()` during the pre-flight, when there is no `RunControl` yet
    /// to carry the fact (A5.4). Read and cleared by `run()`.
    private var cancelledDuringPreflight = false
}
