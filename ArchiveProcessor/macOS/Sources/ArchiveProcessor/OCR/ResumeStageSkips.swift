import Foundation

/// Which optional post-OCR stages an interrupted run's Resume passes over (W50.beta2-proc-r5-progress-and-skip-stage,
/// W50.beta2-proc-r5-resume-skip-dating). Skip Tagging drops the tagging pass and the dating folded into it; Skip Dating
/// keeps tagging but not its dating, and drops a PDF-text run's dating-only pass. Pure, so the unit tests walk it.
struct ResumeStageSkips: Equatable {
    var tagging = false
    var dating = false

    var isEmpty: Bool { !tagging && !dating }

    /// True when the whole pass is passed over: the tagging pass for Skip Tagging, the dating-only pass for Skip Dating.
    func skipsPass(datesOnly: Bool) -> Bool { datesOnly ? dating : tagging }

    /// True when the pass still runs but its dating does not (Skip Dating on a tagging pass).
    func dropsDating(datesOnly: Bool) -> Bool { !datesOnly && dating && !tagging }

    /// Called as a pass starts: when the card asked to skip it, uses the request up (a later run is unaffected) and
    /// returns the status line to show; nil when the pass should run.
    mutating func consume(datesOnly: Bool) -> String? {
        guard skipsPass(datesOnly: datesOnly) else { return nil }
        if datesOnly { dating = false } else { tagging = false }
        return statusMessage(datesOnly: datesOnly)
    }

    /// The plain status line when the pass is passed over.
    func statusMessage(datesOnly: Bool) -> String { "Skipped \(datesOnly ? "dating" : "tagging"). Writing PDFs…" }
}
