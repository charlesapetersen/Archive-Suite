import AppKit
import Foundation

/// One of Scanned PDFs mode's run prompts (the selectable-text question, the facing-spread review), presented as a
/// `.sheet(item:onDismiss:)` while the run waits for the answer (W49.proc-s337-verify, S-337).
///
/// A choice made in the sheet is held until the sheet's `onDismiss`, and only then is the run resumed. Resuming at the
/// button let the run present the next prompt before AppKit had finished closing the first sheet; that sheet's late
/// `onDismiss` then answered the next prompt with the fallback, unseen. The wait also ends when the asking task is
/// cancelled (Cancel) or the view goes away (`cancel()`), so a run never hangs on a sheet nobody can answer.
@MainActor
final class ScannedPDFPromptSlot<Item: Identifiable & Sendable, Choice: Sendable>: ObservableObject {
    /// Bound to the sheet; non-nil while a prompt is showing.
    @Published var item: Item?

    private var continuation: CheckedContinuation<Choice, Never>?
    private var waitID: UUID?
    private var chosen: Choice?
    private let fallback: Choice

    /// `fallback` answers a prompt that is dismissed without a choice, cancelled, or abandoned.
    init(fallback: Choice) {
        self.fallback = fallback
    }

    var isWaiting: Bool { continuation != nil }

    /// Shows `item` and waits for its answer; the fallback at once if the task is already cancelled.
    func ask(_ item: Item) async -> Choice {
        if Task.isCancelled { return fallback }
        // A previous prompt still waiting (it cannot be: the run asks one at a time) ends first.
        end(with: fallback)
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                continuation = cont
                waitID = id
                chosen = nil
                self.item = item
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(ifWaiting: id) }
        }
    }

    /// A choice made in the sheet: recorded, and the sheet closed. The run resumes in `didDismiss()`.
    func choose(_ choice: Choice) {
        guard continuation != nil else { return }
        chosen = choice
        item = nil
    }

    /// The sheet's `onDismiss`: resumes the run with the choice made, else the fallback.
    func didDismiss() {
        end(with: chosen)
    }

    /// Ends a waiting prompt with the fallback (the view went away).
    func cancel() {
        end(with: fallback)
    }

    private func cancel(ifWaiting id: UUID) {
        end(with: fallback, ifWaiting: id)
    }

    private func end(with choice: Choice?, ifWaiting id: UUID? = nil) {
        guard let cont = continuation else {
            chosen = nil
            return
        }
        if let id, id != waitID { return }
        continuation = nil
        waitID = nil
        let answer = choice ?? chosen ?? fallback
        chosen = nil
        item = nil
        cont.resume(returning: answer)
    }
}

/// Whether arriving in Scanned PDFs opens its Setup Wizard by itself: on first use, and never while a run is going
/// (W49.proc-s368-verify, S-368). A run's question brings this mode forward with its own sheet; a wizard opened then
/// took that sheet's place, so the run waited on a question nobody could see or took its fallback unseen, and the
/// wizard let the settings change mid-run, which `Setup…` (disabled while running) never allows.
enum ScannedPDFSetupWizardPolicy {
    static func opensOnArrival(hasCompletedSetup: Bool, isRunning: Bool) -> Bool {
        !hasCompletedSetup && !isRunning
    }
}

/// Tracks a Scanned PDFs run question asked while another workspace had a sheet or modal panel up
/// (W49.proc-s340-residuals). Once that sheet closes, switches to Scanned PDFs if the question is still waiting.
@MainActor
final class ScannedPDFAttentionGate: ObservableObject {
    weak var hostWindow: NSWindow?
    private(set) var isActive = false
    private(set) var isPending = false
    private var retryTask: Task<Void, Never>?

    func setActive(_ active: Bool) {
        isActive = active
        if active { clear() }
    }

    func clear() {
        isPending = false
        retryTask?.cancel()
        retryTask = nil
    }

    /// True when the notification belongs to our host window (or no host window is recorded yet), so sheets on other
    /// windows never cause this window to switch underneath its own open sheet.
    func matchesNotificationWindow(_ window: NSWindow?) -> Bool {
        guard let hostWindow, let window else { return true }
        return window === hostWindow
    }

    /// True when either an app-modal panel/alert is up or this window (falling back to `SheetGuard`) has a sheet.
    func isHostWindowBlocked(fallbackSheetIsUp: Bool) -> Bool {
        if NSApp.modalWindow != nil { return true }
        if let hostWindow {
            return hostWindow.attachedSheet != nil || hostWindow.isSheet
        }
        return fallbackSheetIsUp
    }

    /// Switches immediately if Scanned PDFs is hidden and no sheet is up; otherwise remembers to retry once the
    /// blocking sheet closes.
    func requestAttention(sheetIsUp: Bool, activate: () -> Void) {
        guard !isActive else {
            clear()
            return
        }
        if sheetIsUp {
            isPending = true
        } else {
            clear()
            activate()
        }
    }

    /// Coalesces rapid sheet-end / key-window notifications and checks after a short delay so chained sheets
    /// (such as onboarding → key wizard or open panel → sync sheet) can attach first.
    func scheduleRetry(
        delay: Duration = .milliseconds(100),
        sheetIsUp: @escaping @MainActor () -> Bool,
        hasWaitingPrompt: @escaping @MainActor () -> Bool,
        activate: @escaping @MainActor () -> Void
    ) {
        guard isPending else { return }
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            self.retryIfNeeded(sheetIsUp: sheetIsUp(), hasWaitingPrompt: hasWaitingPrompt(), activate: activate)
        }
    }

    /// Retries a deferred attention request once a sheet closes or the window becomes key again.
    func retryIfNeeded(sheetIsUp: Bool, hasWaitingPrompt: Bool, activate: () -> Void) {
        guard isPending else { return }
        if isActive || !hasWaitingPrompt {
            clear()
            return
        }
        guard !sheetIsUp else { return }
        clear()
        activate()
    }
}
