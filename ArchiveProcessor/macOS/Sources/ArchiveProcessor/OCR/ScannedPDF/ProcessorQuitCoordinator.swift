import Foundation

/// Coordinates app-quit checks across Archival Photos (`OCRProcessor`) and Scanned PDFs (`ScannedPDFProcessor`)
/// runs so quitting while both work cancels Files and still waits for Scanned PDFs to remove its `.scannedpdf-*`
/// staging folder and split copy before terminating (W49.proc-s340-residuals).
@MainActor
final class ProcessorQuitCoordinator {
    enum Reply: Equatable {
        case terminateNow
        case terminateCancel
    }

    enum FilesAnswer: Equatable {
        case waitForPages
        case quitNow
        case cancel
    }

    struct Hooks {
        var isHeadless: () -> Bool = { false }
        var filesQuitApproved: () -> Bool
        var setFilesQuitApproved: (Bool) -> Void
        var filesRunningCount: () -> Int
        var filesAllCanWait: () -> Bool
        var beginFilesQuitWhenPagesSaved: () -> Bool
        var cancelFilesRuns: () -> Void
        var scannedPDFsRunning: () -> Bool
        var scannedPDFsStopping: () -> Bool
        var stopScannedPDFs: (@escaping @MainActor (Bool) -> Void) -> Void
        var askFilesQuit: (_ canWait: Bool, _ scannedPDFsAlsoRunning: Bool) -> FilesAnswer
        var askScannedPDFsQuit: () -> Bool
        var askWaitingQueueQuit: () -> Bool
        var terminateApp: () -> Void
    }

    /// Set as the Scanned PDFs runs a confirmed quit stopped have ended; the quit asked again then goes ahead without
    /// asking about them or the waiting queue a second time. Read once, by that quit.
    private var scannedPDFQuitConfirmed = false
    /// True when the Files quit alert already warned the user that Scanned PDFs would also be stopped.
    private var scannedPDFsApprovedWithFiles = false

    func shouldTerminate(using hooks: Hooks) -> Reply {
        let scannedPDFsConfirmed = scannedPDFQuitConfirmed
        scannedPDFQuitConfirmed = false
        if hooks.isHeadless() { return .terminateNow }
        // A Stop and Quit already under way quits once its runs have ended.
        if hooks.scannedPDFsStopping() { return .terminateCancel }
        if hooks.filesQuitApproved() {
            if !scannedPDFsConfirmed, hooks.scannedPDFsRunning() {
                if !scannedPDFsApprovedWithFiles {
                    guard hooks.askScannedPDFsQuit() else {
                        hooks.setFilesQuitApproved(false)
                        return .terminateCancel
                    }
                }
                scannedPDFsApprovedWithFiles = false
                stopScannedPDFsAndTerminate(using: hooks)
                return .terminateCancel
            }
            // Consume approval before returning .terminateNow so a later ManualReviewQuit Cancel never leaves it stuck.
            hooks.setFilesQuitApproved(false)
            scannedPDFsApprovedWithFiles = false
            return .terminateNow
        }
        guard hooks.filesRunningCount() > 0 else {
            scannedPDFsApprovedWithFiles = false
            if scannedPDFsConfirmed { return .terminateNow }
            guard hooks.scannedPDFsRunning() else {
                return hooks.askWaitingQueueQuit() ? .terminateNow : .terminateCancel
            }
            guard hooks.askScannedPDFsQuit() else { return .terminateCancel }
            stopScannedPDFsAndTerminate(using: hooks)
            return .terminateCancel
        }
        let canWait = hooks.filesAllCanWait()
        let scannedPDFsAtPrompt = hooks.scannedPDFsRunning()
        let answer = hooks.askFilesQuit(canWait, scannedPDFsAtPrompt)
        switch (canWait, answer) {
        case (true, .waitForPages):
            guard hooks.beginFilesQuitWhenPagesSaved() else {
                return shouldTerminate(using: hooks)
            }
            scannedPDFsApprovedWithFiles = scannedPDFsAtPrompt
            return .terminateCancel
        case (_, .quitNow):
            hooks.cancelFilesRuns()
            if hooks.scannedPDFsRunning() {
                // Files is already cancelled; mark it approved so when Scanned PDFs finishes cleaning up, the
                // follow-up terminate does not re-open the Files alert if its task is still unwinding.
                hooks.setFilesQuitApproved(true)
                scannedPDFsApprovedWithFiles = true
                stopScannedPDFsAndTerminate(using: hooks)
                return .terminateCancel
            }
            scannedPDFsApprovedWithFiles = false
            return .terminateNow
        default:
            scannedPDFsApprovedWithFiles = false
            return .terminateCancel
        }
    }

    private func stopScannedPDFsAndTerminate(using hooks: Hooks) {
        hooks.stopScannedPDFs { [weak self] _ in
            self?.scannedPDFQuitConfirmed = true
            hooks.terminateApp()
        }
    }
}
