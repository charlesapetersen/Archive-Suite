import AppKit
import ArchiveCoreUI

/// S-094: a Manual Review edit still in its save debounce is saved before the app quits.
final class ReaderAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        ManualReviewQuit.terminateReply(sender)
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        PageTurnStore.shared.flush()
    }
}
