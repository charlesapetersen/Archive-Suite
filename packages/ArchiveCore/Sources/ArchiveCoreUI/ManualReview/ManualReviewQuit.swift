import AppKit
import ArchiveCore

/// Saves the review edits still waiting for their debounce before the app quits (S-094). An edit made within the
/// coordinator's 250 ms debounce of ⌘Q was lost, because nothing flushed it.
@MainActor
public enum ManualReviewQuit {
    /// Call from `applicationShouldTerminate` where the app would otherwise answer `.terminateNow`.
    public static func terminateReply(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard ManualReviewSaveCoordinator.hasLive else { return .terminateNow }
        Task { @MainActor in
            let failures = await ManualReviewSaveCoordinator.flushAll()
            guard let failure = failures.first else {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            let alert = NSAlert()
            alert.messageText = "A review change could not be saved"
            alert.informativeText = failure.localizedDescription + " Quitting now loses it."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit Anyway")
            sender.reply(toApplicationShouldTerminate: alert.runModal() == .alertSecondButtonReturn)
        }
        return .terminateLater
    }

    /// Tells of a save that failed after its editor closed, since no view is left to show it.
    public static func alertUnsaved(_ failure: Error) {
        let alert = NSAlert()
        alert.messageText = "The last review change could not be saved"
        alert.informativeText = failure.localizedDescription + " Open the review again to check it."
        alert.runModal()
    }
}
