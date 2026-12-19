import AppKit
import ArchiveCoreUI

/// W49.proc-resume-standard-runs: a quit while a Files run works. The run's finished pages are already in its
/// manifest, so Resume Run continues after relaunch either way; what a quit can still lose is the pages being read at
/// that moment, which would be read (and paid for) again. So it offers to wait for them first.
final class ProcessorAppDelegate: NSObject, NSApplicationDelegate {
    private var navigationMonitor: Any?
    @MainActor private let quitCoordinator = ProcessorQuitCoordinator()
#if DEBUG
    nonisolated static var launchesWindowlessTest: Bool {
        LocalModelsTestDriver.isWindowlessLaunch || ProcessFilesTestDriver.isWindowlessSmokeLaunch || USBMuxBridgeTestDriver.AOA.requested
            || FileRelayTestDriver.isWindowlessLaunch || RunQuitResumeContract.isWindowlessLaunch
            || NewspaperLayoutTestDriver.isWindowlessLaunch
    }
#endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            workspace.addObserver(self, selector: #selector(modelVolumesChanged(_:)), name: name, object: nil)
        }
        navigationMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            ProcessorNavigationKeys.handle(event)
        }
        OCRProcessor.quitApp = { NSApp.terminate(nil) }
        // Warm the login-shell CLI scan early so synchronous lookups (billing, retry picker,
        // Codex segmentation, Settings) agree with the wizard and OCR from a Finder launch.
        let skipScanWarmup: Bool
#if DEBUG
        skipScanWarmup = Self.launchesWindowlessTest || ProcessInfo.processInfo.environment["ARCHIVEPROC_HEADLESS"] == "1"
#else
        skipScanWarmup = false
#endif
        if !skipScanWarmup {
            Task { _ = await LocalAgentDiscovery.shared.scan() }
        }
#if DEBUG
        if USBMuxBridgeTestDriver.AOA.requested {
            USBMuxBridgeTestDriver.AOA.runIfRequested()
        } else if LocalModelsTestDriver.isWindowlessLaunch {
            LocalModelsTestDriver.runIfRequested()
        } else if ProcessFilesTestDriver.isWindowlessSmokeLaunch {
            ProcessFilesTestDriver.runIfRequested()
        } else if RunQuitResumeContract.isWindowlessLaunch {
            RunQuitResumeContract.runIfRequested()
        } else if FileRelayTestDriver.isWindowlessLaunch {
            FileRelayTestDriver.runIfRequested(session: CaptureSession())
        } else if NewspaperLayoutTestDriver.isWindowlessLaunch {
            NewspaperLayoutTestDriver.runIfRequested()
        }
#endif
    }

    @objc private func modelVolumesChanged(_ notification: Notification) {
        guard LocalModelStorage.shared.externalPath != nil else { return }
        Task { @MainActor in LocalAIStorageStatus.shared.refresh() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let navigationMonitor { NSEvent.removeMonitor(navigationMonitor) }
        ManagedLocalOCR.shared.cancelAll()
        ManagedSpecialist.publication.cancelAll()
        ManagedSpecialist.segmenter.cancelAll()
        ManagedGemma.shared.stop()
        LocalModelSupervisor.shared.stopAll()
        LocalAgentClient.stopAllRunningProcesses(shuttingDown: true)
        // S-341: a Scanned PDFs run that is still going (a Files run's Quit Now, or a wait that ran out) stops its
        // children now; `RunControl.cancelAll` is compiled out of the VisionOCRKit package.
        MainActor.assumeIsolated { ScannedPDFProcessor.running.forEach { $0.cancel() } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reply = runsAllowQuit(sender)
        // S-094: a Manual Review edit still in its save debounce is saved before the app goes.
        return reply == .terminateNow ? ManualReviewQuit.terminateReply(sender) : reply
    }

    @MainActor
    private func runsAllowQuit(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reply = quitCoordinator.shouldTerminate(using: .init(
            isHeadless: {
#if DEBUG
                // A headless test launch has no one to answer; its scripts end it with a signal anyway.
                ProcessInfo.processInfo.environment["ARCHIVEPROC_HEADLESS"] == "1"
#else
                false
#endif
            },
            filesQuitApproved: { OCRProcessor.quitApproved },
            setFilesQuitApproved: { OCRProcessor.quitApproved = $0 },
            filesRunningCount: { OCRProcessor.processorsStillRunning.count },
            filesAllCanWait: { OCRProcessor.processorsStillRunning.allSatisfy(\.ocrPhaseActive) },
            beginFilesQuitWhenPagesSaved: {
                // The run went on while the alert was up, so its OCR pass may have ended meanwhile. Then there is
                // nothing to wait for, and the question is asked again as it now stands rather than answered by a
                // wait that never comes.
                let running = OCRProcessor.processorsStillRunning
                running.forEach { $0.beginQuitWhenPagesSaved() }
                guard !running.isEmpty, running.allSatisfy(\.quitWhenPagesSaved) else {
                    running.forEach { $0.quitWhenPagesSaved = false }
                    return false
                }
                return true
            },
            cancelFilesRuns: {
                // Stop first, as the Stop button does: the manifest stays, and what was read goes into the ledger.
                OCRProcessor.processorsStillRunning.forEach { $0.cancel() }
            },
            scannedPDFsRunning: { !ScannedPDFProcessor.running.isEmpty },
            scannedPDFsStopping: { ScannedPDFProcessor.isStoppingForQuit },
            stopScannedPDFs: { done in ScannedPDFProcessor.stopAllForQuit(done: done) },
            askFilesQuit: { canWait, scannedPDFsAlsoRunning in
                self.askFilesQuit(canWait: canWait, scannedPDFsAlsoRunning: scannedPDFsAlsoRunning)
            },
            askScannedPDFsQuit: { self.askToStopScannedPDFRuns() },
            askWaitingQueueQuit: { self.confirmWaitingQueueQuit() },
            terminateApp: { NSApp.terminate(nil) }
        ))
        return reply == .terminateNow ? .terminateNow : .terminateCancel
    }

    @MainActor
    private func askFilesQuit(canWait: Bool, scannedPDFsAlsoRunning: Bool) -> ProcessorQuitCoordinator.FilesAnswer {
        let running = OCRProcessor.processorsStillRunning
        let alert = NSAlert()
        alert.messageText = "A run is still processing files"
        if canWait, running.contains(where: { $0.drainablePassKind == .batchSubmission }) {
            // W49.proc-quit-waits-batch-submit: the create request is out. Cut off, its outcome is uncertain: a job
            // may exist and be billed with no ID here, which only the provider's console can then settle.
            alert.informativeText = "A paid batch is being sent to the provider. Quitting before its reply arrives "
                + "leaves the outcome uncertain: the job may run and be billed with no record of it here, and you "
                + "would have to check the provider's console. Waiting quits once the job is recorded; after you open "
                + "the app again, Resume collects its results."
            alert.addButton(withTitle: "Quit When the Batch Is Recorded")
            alert.addButton(withTitle: "Quit Now")
        } else if canWait {
            alert.informativeText = "The pages read so far are saved: after you open the app again, Resume Run "
                + "continues from the first page not finished. Quitting now loses the pages being read at this "
                + "moment, which would be read (and paid for) again."
            alert.addButton(withTitle: "Quit When Pages Are Saved")
            alert.addButton(withTitle: "Quit Now")
        } else {
            alert.informativeText = "The pages read so far are saved: after you open the app again, Resume Run "
                + "continues the run without reading them again. The step it is in now starts over, and a page "
                + "being read at this moment may be read again."
            alert.addButton(withTitle: "Quit")
        }
        if scannedPDFsAlsoRunning {
            alert.informativeText += "\n\nScanned PDFs are also being processed: quitting stops the file being "
                + "written now and waits for it to clean up before the app closes."
        }
        if let queued = Self.waitingQueueNote { alert.informativeText += "\n\n" + queued }
        alert.addButton(withTitle: "Cancel")
        let answer = alert.runModal()
        switch (canWait, answer) {
        case (true, .alertFirstButtonReturn):
            return .waitForPages
        case (true, .alertSecondButtonReturn), (false, .alertFirstButtonReturn):
            return .quitNow
        default:
            return .cancel
        }
    }

    /// S-341: a quit while Scanned PDFs works. Quitting at once would orphan its children (Vision OCR's reader, jbig2,
    /// qpdf) and leave its staging folder and split copy behind, so Quit stops the run, waits for it to clean up, and
    /// then quits.
    @MainActor private func askToStopScannedPDFRuns() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Scanned PDFs are still being processed"
        alert.informativeText = "Finished files are kept. Quitting stops the file being written now, and nothing is "
            + "saved for it; if its pages were recorded, Scanned PDFs offers to resume it after you open the app again."
        if let queued = Self.waitingQueueNote { alert.informativeText += "\n\n" + queued }
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The batches waiting in all windows, with any save warning.
    @MainActor private static var waitingQueueNote: String? {
        let stores = ProcessingQueueStore.saved
        let batchCount = stores.reduce(0) { $0 + $1.batchCount }
        guard batchCount > 0 else { return nil }
        let urlCount = stores.reduce(0) { $0 + $1.totalURLCount }
        let batches = batchCount == 1 ? "1 batch" : "\(batchCount) batches"
        let items = urlCount == 1 ? "1 file" : "\(urlCount) files"
        if let warning = stores.compactMap(\.saveWarning).first {
            return "There \(batchCount == 1 ? "is" : "are") \(batches) (\(items)) waiting. \(warning)"
        }
        return "\(batches) (\(items)) waiting in the queue \(batchCount == 1 ? "is" : "are") saved. When "
            + "you open Archive Processor again, the queue is listed, paused, until you choose Resume Queue."
    }

    @MainActor private func confirmWaitingQueueQuit() -> Bool {
        guard let note = Self.waitingQueueNote else { return true }
        let alert = NSAlert()
        alert.messageText = "Batches are waiting in the queue"
        alert.informativeText = note
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
