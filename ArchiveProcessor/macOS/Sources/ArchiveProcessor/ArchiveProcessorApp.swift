import AppKit
import SwiftUI
import ArchiveCoreUI
import ArchiveCore
import ProcessorCore

@main
private enum ProcessorMain {
    @MainActor
    static func main() {
#if DEBUG
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--capture-chaos" {
            Task { @MainActor in await FileRelayTestDriver.CaptureChaosRelay.run(in: args[2]) }
            dispatchMain()
        }
        if args.count == 4, args[1] == "--corpus-conversion" {
            Task.detached {
                do {
                    try await CorpusConversionTool.run(args[2], input: args[3])
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("\(error)\n".utf8))
                    exit(1)
                }
            }
            dispatchMain()
        }
#endif
        ArchiveProcessorApp.main()
    }
}

struct ArchiveProcessorApp: App {
    @NSApplicationDelegateAdaptor(ProcessorAppDelegate.self) private var appDelegate
    // The Backup Folder has one active capture roster, even with multiple Process Files windows.
    @StateObject private var capture = CaptureSession()
    // All main windows share the startup prompt sequence.
    @State private var firstLaunchOnboarding = FirstLaunchOnboarding()

    init() {
        var appearanceForced = false
#if DEBUG
        ProcessorUITestConfiguration.ignoreSavedWindowStateIfHeadless()
        if ProcessorAppDelegate.launchesWindowlessTest {
            MainActor.assumeIsolated { _ = NSApplication.shared.setActivationPolicy(.prohibited) }
            return
        }
        // This happens before any view reads @AppStorage. The UI suite supplies disposable paths and
        // ARCHIVEPROC_HEADLESS=1, so it never opens a Keychain item or a remembered real folder.
        ProcessorUITestConfiguration.installScratchDefaults()
        MainActor.assumeIsolated {
            appearanceForced = UITestAppearance.applyIfRequested()   // layout guard light/dark (W40.e9)
            TransientRecorder.startIfRequested()  // the transient-state check (W40.e13)
            do {
                try PaidBatchUITestFixture.seedIfRequested()
            } catch {
                preconditionFailure("Could not seed the scratch paid batch: \(error)")
            }
            MoneyJourneyFixture.configureIfRequested()
            ProcessorUITestConfiguration.clearKeyChips()   // no chip left over from an earlier suite
            ProcessorUITestConfiguration.clearAdvancedSettingsIfRequested()
            MessageJourneyFixture.resetKeyWizardIfRequested()
            ProcessorUITestConfiguration.installScratchCollectionSettings()   // the range view's click check
            ProcessorUITestConfiguration.installScratchTagLists()   // the Tags window's check (W40.tag-window-processor)
        }
#endif
        // S-232: a Mac that never chose a reader reads with Apple Vision and No tagging from first launch, so the Setup
        // summary behind the Quick Start, and a run started before it is answered, do not fall back to a cloud reader.
        if !ArchiveTestHost.isUnitTestHost { MainActor.assumeIsolated { GeneralInterviewView.startWithAppleVision() } }
        // The Appearance setting (W48.appearance-processor), before the first window; a UI test's forced mode wins.
        if !appearanceForced { MainActor.assumeIsolated { AppAppearance.follow() } }
    }

    var body: some Scene {
        WindowGroup(id: ContentView.windowID) {
#if DEBUG
            if ProcessorAppDelegate.launchesWindowlessTest {
                ArchiveTestHost.HiddenWindowStub()
            } else {
                ContentView(capture: capture, firstLaunchOnboarding: $firstLaunchOnboarding)
            }
#else
            ContentView(capture: capture, firstLaunchOnboarding: $firstLaunchOnboarding)
#endif
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1000, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            ProcessorFileCommands()
            ProcessingCommands()
            ProcessorNavigationCommands()
            ProcessorToolsCommands()
            DiagnosticsCommands(guideAnchor: DiagnosticsCommands.processorGuideAnchor)
            UpdateCheckCommands()
            ProcessorHelpCommands()
        }

        // Window ▸ Tags (W40.tag-window-processor): the shared Tags window over the Processor's two lists.
        Window("Tags", id: ProcessorTagsWindow.id) {
            ProcessorTagsWindow()
        }
        .defaultSize(width: 560, height: 520)

        Window("Processing History", id: ProcessingHistoryView.windowID) {
            ProcessingHistoryView()
        }
        .defaultSize(width: 640, height: 480)

        Window("Tools", id: ToolsView.windowID) {
            ToolsView()
        }
        .defaultSize(width: 660, height: 520)

        Window("Review Saved Photos", id: ProcessorManualReviewWindow.windowID) {
            ProcessorManualReviewWindow()
        }
        .defaultSize(width: 1000, height: 740)

        Window("Import Existing Archive", id: ArchiveMigrationWizardWindow.windowID) {
            ArchiveMigrationWizardWindow()
        }
        .defaultSize(width: 920, height: 680)

        Settings {
            SettingsView()
        }
    }
}

private struct ProcessorHelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(before: .help) {
            Link(SettingsAdvisorIntake.guideTitle, destination: SettingsAdvisorIntake.guideURL)
            Button("Run History") {
                openWindow(id: ProcessingHistoryView.windowID)
            }
            Divider()
        }
    }
}
