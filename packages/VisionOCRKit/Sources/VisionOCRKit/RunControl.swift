import Foundation

/// Shared between the UI and the worker threads, so Cancel can take effect
/// mid-file without hopping actors. Plain lock rather than actor isolation:
/// `Process.terminate()` has to be callable straight from the click.
///
/// Tracks every in-flight process, since several files run at once.
public final class RunControl: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _processes: [ObjectIdentifier: Process] = [:]

    #if !SWIFT_PACKAGE
    // MARK: - Live batches, so quitting doesn't orphan children

    /// Every control belonging to a batch that is still running.
    ///
    /// A child of a process that exits is reparented to launchd and keeps going,
    /// so quitting mid-run used to leave mac-ocr, jbig2 and qpdf grinding away
    /// invisibly — on a large book, for minutes, competing for the machine with
    /// whatever the user did next. The app delegate stops them on the way out.
    /// **Weak.** A strong registry would keep every batch's control — and the
    /// `Process` objects it holds — alive for the life of the app, and `deinit`
    /// would never run to remove the entry. Caught by the deregistration test,
    /// which is why that test exists.
    /// A box rather than `NSHashTable.weakObjects()`: that is an Objective-C
    /// collection, and it did not give Swift-weak semantics for this plain Swift
    /// class — the deallocation test caught it still holding on. An explicit
    /// `weak` has no such ambiguity.
    private final class WeakControl {
        weak var value: RunControl?
        init(_ value: RunControl) { self.value = value }
    }
    private static let registryLock = NSLock()
    private static var live: [ObjectIdentifier: WeakControl] = [:]

    /// Live controls, dropping any that have since been deallocated.
    /// Pruning on read means there is no deinit to get wrong.
    private static func liveControls() -> [RunControl] {
        registryLock.lock(); defer { registryLock.unlock() }
        live = live.filter { $0.value.value != nil }
        return live.values.compactMap(\.value)
    }

    /// True while any batch is running. Drives the "really quit?" prompt.
    static var isAnyRunning: Bool { liveControls().contains { !$0.isFinished } }

    /// Pre-flights that have started and not yet reached `run()`.
    ///
    /// A5.4. A `RunControl` does not exist until `run()`, so for the whole
    /// committed-but-not-running window — `start()` has been pressed, the
    /// born-digital scan is going, the alert may be up — `isAnyRunning` is
    /// **false**. The quit gate reads `isAnyRunning` and the model reads
    /// `isCommitted`, so closing the window during "Checking…" quit the app with a
    /// batch the user had pressed Start on. Lost work rather than lost content, and
    /// C20's two-definitions shape: one question, two answers.
    private static var preflights = 0

    static func beginPreflight() {
        registryLock.lock(); preflights += 1; registryLock.unlock()
    }
    static func endPreflight() {
        registryLock.lock(); preflights = max(0, preflights - 1); registryLock.unlock()
    }

    /// True while any batch is *committed*, which is what both the quit gate and
    /// the model mean by "there is a batch". The one definition.
    static var isAnyCommitted: Bool {
        registryLock.lock()
        let waiting = preflights
        registryLock.unlock()
        return waiting > 0 || isAnyRunning
    }

    /// Cancels every live batch. Best effort by design: the app is quitting, and
    /// a child that ignores SIGTERM is not worth blocking the quit for.
    static func cancelAll() {
        for control in liveControls() { control.cancel() }
    }

    /// Set once the batch is over, so a control awaiting deallocation does not
    /// keep reporting itself as running.
    private var _finished = false
    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return _finished
    }

    /// Marks the batch done and drops any remaining process references.
    func finished() {
        lock.lock()
        _finished = true
        _processes.removeAll()
        lock.unlock()
    }
    #endif

    let pdfChildBudget: PDFChildBudget?

    public init(pdfChildBudget: PDFChildBudget? = nil) {
        self.pdfChildBudget = pdfChildBudget
        #if !SWIFT_PACKAGE
        Self.registryLock.lock()
        Self.live[ObjectIdentifier(self)] = WeakControl(self)
        Self.registryLock.unlock()
        #endif
    }

    public var isCancelled: Bool {
        if let pdfChildBudget, (try? pdfChildBudget.check()) == nil { return true }
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }

    /// The process group each adopted child leads, read **at adoption** while the
    /// child is certainly alive.
    ///
    /// A9.3's other half. `Runner.stop` cannot recover a group once Foundation has
    /// reaped the child, so by the time `cancel()` runs it may be too late to ask.
    /// Captured here, where the child has just been launched.
    private var _groups: [ObjectIdentifier: pid_t] = [:]

    func adopt(_ process: Process) {
        let group = Runner.processGroup(of: process)
        lock.lock()
        let alreadyCancelled = _cancelled
        if !alreadyCancelled {
            _processes[ObjectIdentifier(process)] = process
            if let group { _groups[ObjectIdentifier(process)] = group }
        }
        lock.unlock()
        // Cancel may have landed between launch and adoption; don't strand it.
        if alreadyCancelled { Runner.stop(process, knownGroup: group, graceSeconds: 0.5) }
    }

    func release(_ process: Process) {
        lock.lock()
        _processes[ObjectIdentifier(process)] = nil
        _groups[ObjectIdentifier(process)] = nil
        lock.unlock()
    }

    /// Adopts whatever `body` registers, and releases it again on the way out.
    ///
    /// Every adoption must be paired or the batch accumulates one live `Process`
    /// — and its pipe file descriptors — per child. The JBIG2 route launches one
    /// child *per page*, so a 600-page book leaked 600 of them and held them
    /// until the whole batch finished; long enough to exhaust the descriptor
    /// limit. Using this instead of a bare `adopt` makes the pairing structural.
    /// Every child `body` registers is released, not only the last: `setOutline`
    /// and `carryDocumentInfo` launch several in one scope (C48's review).
    func adopting<T>(_ body: ((Process) -> Void) throws -> T) rethrows -> T {
        var adopted: [Process] = []
        defer { for process in adopted { release(process) } }
        return try body { process in
            adopted.append(process)
            self.adopt(process)
        }
    }

    /// How many children are currently adopted. For tests: an adoption that is
    /// never released is a leak, and this is what makes it visible.
    var adoptedCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _processes.count
    }

    public func cancel() {
        lock.lock()
        _cancelled = true
        let running = _processes.map { ($0.value, _groups[$0.key]) }
        _processes.removeAll()
        _groups.removeAll()
        lock.unlock()

        // SIGTERM to everything first, synchronously: it is immediate, it reaches
        // the whole group, and it is what makes Cancel feel like Cancel.
        for (process, _) in running { process.terminate() }

        // **Then escalate, off this thread** (A9.5). `cancel` and `cancelAll` used
        // to send a bare `terminate()` and stop there — no wait, no SIGKILL — so a
        // child ignoring SIGTERM survived both Cancel and quit, and `adopting`'s
        // `defer` then unregistered it: alive and unreferenced. R21 built the
        // escalation and `ARCHITECTURE` claims this path uses it; it never called it.
        //
        // Off the main thread because `Runner.stop` waits up to `graceSeconds` per
        // child, and `cancel()` is called from the UI and from the quit gate. Doing
        // it inline would trade an orphaned child for a frozen window, which is
        // A9.6's defect in a new place. `terminate()` has already gone out, so this
        // usually finds an exited child and just collects its group.
        guard !running.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            for (process, group) in running {
                Runner.stop(process, knownGroup: group, graceSeconds: 2)
            }
        }
    }
}

// Here rather than in PDFChildBudget.swift, which the recognition helper compiles without this file.
extension PDFChildBudget {
    /// `capture(_:)` with the child adopted on `control` while it runs, so Cancel, or a quit, stops it at once rather
    /// than leaving it to this budget's next poll (S-341: the poll dies with the app, the child does not).
    public func capture(_ process: Process, adoptingOn control: RunControl) throws -> (out: Data, err: Data) {
        try control.adopting { adopt in
            try Self.capture(process, stdout: true, stderr: true, budget: self, register: adopt)
        }
    }
}
