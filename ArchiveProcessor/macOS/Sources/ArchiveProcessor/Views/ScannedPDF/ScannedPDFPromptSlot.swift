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
