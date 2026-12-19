import ArchiveCore
import ArchiveCoreUI
import ProcessorCore
import SwiftUI

struct ContentView: View {
    static let windowID = "archive-processor-main"

    @StateObject private var processor = OCRProcessor()
    @StateObject private var scannedPDFProcessor = ScannedPDFProcessor()
    @ObservedObject var capture: CaptureSession
    @Binding var firstLaunchOnboarding: FirstLaunchOnboarding
    @ObservedObject private var gemma = ManagedGemma.shared
    @AppStorage(DefaultsKeys.readContainerLabels) private var readContainerLabels = true
    @State private var workspace: WorkspaceMode = .archivalPhotos
    @State private var hasShownScannedPDFs = false
    @State private var scannedPDFSettings: ScannedPDFSettings = ScannedPDFSettings.load()
    @State private var showsScannedPDFWizard = false
#if DEBUG
    @State private var shortcutTestDialog = ""
    @State private var showsScannedPDFSetup = ProcessorUITestConfiguration.showsScannedPDFSetup
    @State private var scannedPDFSetupResult = ""
    @State private var mode: Mode = (
        ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSTART"] == "1"
        || ProcessorUITestConfiguration.showsLiveCaptureFinishingScrim
        || ProcessorUITestConfiguration.showsLiveCaptureEmptyPaneClear
        || ProcessorUITestConfiguration.showsLiveCaptureTrainingWarning
        || ProcessorUITestConfiguration.showsLabelFallback
        || ProcessorUITestConfiguration.showsLiveCaptureFinishSettle
    ) ? .live : .files
#else
    @State private var mode: Mode =
        ProcessInfo.processInfo.environment["LIVECAPTURE_AUTOSTART"] == "1" ? .live : .files
#endif
    @AppStorage(DefaultsKeys.hasSeenKeyOnboarding) private var hasSeenKeyOnboarding = false
    @AppStorage(DefaultsKeys.hasSeenGeneralInterview) private var hasSeenGeneralInterview = false
    @State private var hasShownFiles = false
    @State private var cloudSyncLocation: CatalogueCloudSyncSheet.Location?
    @State private var onboardingSheet: FirstLaunchOnboarding.Sheet?

    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    /// Re-renders when the login-shell CLI scan lands after this view mounted (S-355).
    @ObservedObject private var agentDiscovery = LocalAgentDiscovery.Observer.shared

    private var claudeBinary: String? {
        if KeychainHelper.isHeadlessTestMode && localAgentBinaryPath.isEmpty { return nil }
        return ClaudeCLIBilling.binaryPath(tool: localAgentTool, override: localAgentBinaryPath)
    }

    enum WorkspaceMode: String, CaseIterable {
        case archivalPhotos = "Archival Photos"
        case scannedPDFs = "Scanned PDFs"
    }

    enum Mode: String, CaseIterable { case files = "Process Files", live = "Live Capture" }

    var body: some View {
        Group {
#if DEBUG
            if ProcessInfo.processInfo.environment["PROCESSFILES_TESTMODE"] == "1" {
                // Headless Process Files test: ProcessFilesTestDriver drives `processor` directly,
                // so render a STATIC placeholder (never OCRView / its review sheets / tag card). The
                // pipeline's rapid @Published churn re-rendering that heavy review UI crashes the
                // SwiftUI view graph under programmatic driving; the pipeline logic + output are
                // unaffected by what's on screen, so suppressing the UI lets the test exercise the
                // real OCR → segmentation → tagging → PDF path without the render crash.
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Headless Process Files test in progress…")
                    Text("This window intentionally shows no UI.").font(.caption).foregroundStyle(.primary)
                }
                .frame(minWidth: 480, minHeight: 220)
            } else {
                mainContent
            }
#else
            mainContent
#endif
        }
        .onAppear {
            processor.captureSession = capture
#if DEBUG
            MoneyJourneyFixture.receiveScratchPhotosIfRequested(in: capture)
            ProcessorUITestConfiguration.receiveTrainingWarningPhotos(in: capture)
            ProcessorUITestConfiguration.receiveFinishSettlePhotos(in: capture)
            ProcessorUITestConfiguration.receiveLabelFallback(in: capture)
            if ProcessorUITestConfiguration.showsGemmaOffer { gemma.showOfferForUITest() }
            if ProcessorUITestConfiguration.showsLiveCaptureFinishingScrim {
                capture.liveProcessor._uiTestHoldFinishPreparation()
            }
            if ProcessorUITestConfiguration.showsLiveCaptureEmptyPaneClear {
                capture.liveProcessor._uiTestShowEmptyPaneClear()
            }
            if ProcessorUITestConfiguration.simulatesActiveShortcutRun {
                processor.isProcessing = true
            }
            ProcessorUITestConfiguration.receiveKeyboardNavigationPhotos(in: capture)
            if ProcessorUITestConfiguration.showsKeyboardRotationReview,
               let photos = ProcessorUITestConfiguration.droppedImages {
                processor.documentReviewFiles = photos
                processor.jobs = photos.map { OCRJob(sourceURL: $0) }
                processor.documentReviewItems = photos.enumerated().map { index, url in
                    DocumentReviewItem(fileIndex: index, fileName: url.lastPathComponent, fileURL: url,
                                       rotationDegrees: index == 0 ? 180 : 0)
                }
                processor.reviewRotationOnly = true
                processor.awaitingDocumentReview = true
            }
            if ProcessorUITestConfiguration.showsFlaggedReview {
                processor._uiTestShowFlaggedReview()
            }
            if ProcessorUITestConfiguration.usesStandInSegmentation {
                processor.windowTransportOverride = SegmentationReviewTestDriver.FakeTransport(verdicts: [:])
            }
            if ProcessorUITestConfiguration.usesStandInFlaggedWindow {
                processor.windowTransportOverride = SegmentationReviewTestDriver.FakeTransport(
                    verdicts: [3: ("continue", 0.51)])
            }
            if ProcessorUITestConfiguration.interruptsReviewedWrite {
                OCRProcessor.deferredWritePassHook = { processor in
                    guard processor.savedPostOCRProgress.fullSegmentationReview?.collectionPhase == .frozenAutomatic else { return }
                    OCRProcessor.deferredWritePassHook = nil
                    processor.cancel()
                }
            }
            if ProcessorUITestConfiguration.showsManualSegTag {
                processor._uiTestShowManualSegTag()
            }
            if let memory = ProcessorUITestConfiguration.scanMemory {
                processor._uiTestShowScanMemory(window: memory.window, pages: memory.pages)
            }
#endif
#if DEBUG
            // W40.a5: the env-gated drivers are Debug-only; a Release build carries none of them.
            LiveCaptureTestDriver.runIfRequested(session: capture)
            FileRelayTestDriver.runIfRequested(session: capture)
            ProcessFilesTestDriver.runIfRequested()
            AdoptionCommand.runIfRequested()                 // W49 the pre-app archive's adoption steps (env-gated)
            AdoptionTestDriver.runIfRequested()              // $0 W49 adoption on scratch fixtures (env-gated)
            KeyWizardTestDriver.runIfRequested()              // $0 W49 S-024: the key row after a refused save
            LiveCaptureRecoveryTestDriver.runIfRequested()   // $0 data-safety self-test (env-gated)
            BatchResumeTestDriver.runIfRequested()           // $0 Process-Files crash-resume self-test (env-gated)
            CollectionOrganizeTestDriver.runIfRequested()    // $0 merged-doc image-filing self-test (env-gated)
            MergeSafetyTestDriver.runIfRequested()           // $0 merged-doc tag-transfer safety test (env-gated)
            ProcessFilesTagWarningTestDriver.runIfRequested() // $0 untagged/placeholder output warning contract (env-gated)
            ManifestPersistenceTestDriver.runIfRequested()   // $0 completedDocGroups manifest round-trip (env-gated)
            MultiPageReOCRTestDriver.runIfRequested()        // $0 multi-page PDF re-OCR assembly + overwrite guard (env-gated)
            ProcessingHistoryTestDriver.runIfRequested()     // $0 cost/run-log record + bounded-persist self-test (env-gated)
            IncrementalSkipTestDriver.runIfRequested()       // $0 incremental-processing skip-decision self-test (env-gated)
            DualDateTestDriver.runIfRequested()              // $0 W37 enclosure relation + Sent With date self-test (env-gated)
            LocalAgentTestDriver.runIfRequested()            // $0 Local Agent CLI backend + PendingRun resume self-test (env-gated)
            NetworkSessionTestDriver.runIfRequested()        // $0 injected HTTP retry/limiter safety test (env-gated)
            USBMuxBridgeTestDriver.runIfRequested()          // $0 W40 iPhone cable route against a fake usbmuxd (env-gated)
            VisionHybridTestDriver.runIfRequested()          // $0 Vision OCR + text-only judgement request-shape contract
            RetryBackendTestDriver.runIfRequested()          // $0 Process Files retry backend-lock contract
            OCRRefusalFallbackTestDriver.runIfRequested()    // $0 W41 second reader for pages Gemini refuses
            OCRCascadeTestDriver.runIfRequested()            // $0 W41 cheap-first OCR cascade, no wire
            InstitutionalComputeImportTestDriver.runIfRequested()       // $0 W41 an institutional-computing bulk run's text, no wire
            DeferredOutputContract.runIfRequested()           // $0 W49 a standard run writes each PDF once, after the reviews
            OutputFileSafetyContract.runIfRequested()         // $0 W49 OutputFileSafety identity, relocation and working-PDF guards
            HeaderParityContract.runIfRequested()             // $0 W49 Process Files and Live Capture write the same page 2
            ResumeReviewGatesProbe.runIfRequested()           // $0 W49 which review gates a resumed paid batch raises
            OpenRouterTestDriver.runIfRequested()             // $0 W41 OpenRouter request pinning, no wire
            NewspaperLayoutTestDriver.runIfRequested()
            PageReaderTestDriver.runIfRequested()             // $0 W42 one way to read a page, no wire
            PageReaderLiveDriver.runIfRequested()             // PAID W42 OpenRouter smoke read (env + key gated)
            TextLayerTestDriver.runIfRequested()              // $0 W42 the image page's searchable layer, scratch only
            HandLayerMeasureTestDriver.runIfRequested()       // $0 W42.int-s5-hands the hand placer measured on scratch pages
            OutputMeasureTestDriver.runIfRequested()          // $0 W42 the output forms measured on a scratch smoke set
            ProviderErrorTestDriver.runIfRequested()         // $0 W40 a 402 reads as credit/billing, not a rate limit
            LocalModelsTestDriver.runIfRequested()           // $0 W41 local open-weight model route, no wire
            LabelGemmaVerifyTestDriver.runIfRequested()      // $0 W49 Gemma label requests on a server on this Mac, scratch only
            OCRPageGuidanceTestDriver.runIfRequested()       // $0 W41 picker note: which model reads which pages
            OCRPageKindTestDriver.runIfRequested()           // $0 W41 page kind → its reader, no wire
            RotationRuleTestDriver.runIfRequested()          // $0 W46 rotation agreement rule + gateway route, no wire
            VisionPhotoRetryContract.runIfRequested()       // $0 local photo reread, journal and resume
            ReadQualityFlagTestDriver.runIfRequested()       // $0 W46 read-poorly flag: Vision confidence, summary, history
            SegmentationEngineTestDriver.runIfRequested()    // $0 W36 window segmenter on recorded answers
            SegmentationChooserTestDriver.runIfRequested()   // $0 W36 approach chooser rows + render guard
            SettingsSolverTestDriver.runIfRequested()        // $0 W46 settings solver on the profile cases
            SettingsSheetTestDriver.runIfRequested()         // $0 W46 settings sheet: its words and its offscreen pages
            SettingsTabsTestDriver.runIfRequested()          // $0 W49 Settings tabs: one home tab per key
            EntityFeatureTestDriver.runIfRequested()         // $0 W46 entity feature: prompt, evidence, policy, sidecar
            DateRouteTestDriver.runIfRequested()             // $0 W46 dating route: bench cases, decision, sidecar
            ItemFieldsTestDriver.runIfRequested()            // $0 W47 item fields: parse, fill policy, catalogue
            LiveCaptureTaggingFailureTestDriver.runIfRequested() // $0 S-045, synthetic Live Capture with a refused tagging call
            TaggingFailureTestDriver.runIfRequested()        // $0 W49 a failed tagging call is reported, no wire
            ReOCRRankingTestDriver.runIfRequested()          // $0 W44 Improve OCR ranked readers, no wire
            ImproveOCRRequestStoreTestDriver.runIfRequested() // $0 W44 Improve OCR hand-off store, scratch only
            ReOCRPreservationCheckTestDriver.runIfRequested() // $0 W44 Improve OCR byte-preservation check, in memory
            ReOCRIncrementalWriterTestDriver.runIfRequested() // $0 W44 Improve OCR writer on the pinned PDFium, scratch only
            ReOCRFileWriterTestDriver.runIfRequested()       // $0 W44 Improve OCR publication + crash recovery, scratch only
            ReOCRPairsTestDriver.runIfRequested()            // $0 W44 Improve OCR pair validation + replacement pages, scratch only
            ReOCRJobTestDriver.runIfRequested()              // $0 W44 Improve OCR one file's run with a fake reader, scratch only
            SettingsLayersTestDriver.runIfRequested()        // $0 W46 settings layers + the collection's document, scratch only
            ReviewCorrectionsTestDriver.runIfRequested()     // $0 W46 the collection's review records for the kit, scratch only
            SettingsInterviewsTestDriver.runIfRequested()    // $0 W46 the general and the collection interviews, scratch only
            SegmentationReviewTestDriver.runIfRequested()    // $0 W36 flagged-boundary review + window stage
            FlaggedCheckTimingTestDriver.runIfRequested(processor: processor) // $0 W46 timing the flagged checks (owner session)
            SegmentationPlanTestDriver.runIfRequested()      // $0 W36 Claude plan route: meter, calibration, cancel
            SegmentationChatGPTTestDriver.runIfRequested()   // $0 W36 ChatGPT plan route: Sign in with ChatGPT, fake server
            SegmentationProofDriver.runIfRequested()         // PAID (cents) W36 one real folder through real models
#endif
            Task { @MainActor in
                presentNextOnboardingSheet()
            }
        }
#if DEBUG
        .overlay(alignment: .bottomLeading) {
            if let result = processor.uiTestFlaggedResult {
                Text(result).font(.caption).padding(4).accessibilityIdentifier("ap.uitest.flaggedResult")
            }
            if !scannedPDFSetupResult.isEmpty {
                Text(scannedPDFSetupResult).font(.caption).padding(4).accessibilityIdentifier("ap.uitest.scannedPDFSetup")
            }
        }
        .sheet(isPresented: $showsScannedPDFSetup) {
            // W52.proc-pdf-settings-wizard: the wizard on its own until W52.proc-pdf-ui gives the mode its entry points.
            ScannedPDFSetupWizard(initial: ScannedPDFSettings.load()) { saved in
                showsScannedPDFSetup = false
                let s = ScannedPDFSettings.load()
                scannedPDFSetupResult = saved == nil ? "cancelled"
                    : "saved \(s.outputMode.rawValue) \(s.textFormat.rawValue) setup=\(s.hasCompletedSetup) "
                      + "jbig2=\(s.useJBIG2) photo=\(s.photoDetail.rawValue) notes=\(s.linkPrintedNotes) reader=\(s.readerTag)"
            }
        }
#endif
        .task(id: claudeBinary) {
            await ClaudeCLIUsage.shared.refresh(binary: claudeBinary, force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await ClaudeCLIUsage.shared.refresh(binary: claudeBinary, force: true) }
        }
        .onChange(of: readContainerLabels) { _, enabled in
            if !enabled { gemma.stop() }
        }
        .onOpenURL { url in
            // W44: a hand-off from the Reader only opens the Improve OCR dialog, on the Process Files tab.
            guard url.scheme == ImproveOCRRequest.scheme else { return }
            ImproveOCRHandoff.pending = url
            workspace = .archivalPhotos
            mode = .files
            DispatchQueue.main.async { NotificationCenter.default.post(name: .improveOCRHandoff, object: nil) }
        }
        .onChange(of: workspace) { _, currentWorkspace in
            if currentWorkspace == .scannedPDFs {
                hasShownScannedPDFs = true
                scannedPDFSettings = ScannedPDFSettings.load()
                if ScannedPDFSetupWizardPolicy.opensOnArrival(hasCompletedSetup: scannedPDFSettings.hasCompletedSetup,
                                                              isRunning: scannedPDFProcessor.isRunning) {
                    showsScannedPDFWizard = true
                }
            } else if mode == .files {
                presentNextOnboardingSheet()
            }
        }
        .onChange(of: mode) { _, currentMode in
            if workspace == .archivalPhotos && currentMode == .files { presentNextOnboardingSheet() }
        }
        .sheet(isPresented: $showsScannedPDFWizard) {
            let wizard = ScannedPDFSetupWizard(initial: scannedPDFSettings) { saved in
                showsScannedPDFWizard = false
                if let saved { scannedPDFSettings = saved }
            }
#if DEBUG
            if ProcessorUITestConfiguration.ScannedPDFReaderFixture.active == .listing {
                VStack {
                    wizard
                    scannedPDFReaderFixtureButton
                }
            } else {
                wizard
            }
#else
            wizard
#endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .reviewCatalogueSyncConflicts)) { _ in
            guard NSApp.keyWindow?.isMainWindow == true, cloudSyncLocation == nil else { return }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.directoryURL = ModelSelectionStore.savedOutputDirectory()
            panel.prompt = "Check Catalogue"
            panel.message = "Choose a Catalogue Mode archive to check for overlapping edits from a cloud drive."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            cloudSyncLocation = .init(url)
        }
        .sheet(item: $cloudSyncLocation) { location in
            CatalogueCloudSyncSheet(location: location)
        }
        .sheet(item: $onboardingSheet, onDismiss: {
            firstLaunchOnboarding.sheetDidDismiss()
            presentNextOnboardingSheet()
        }) { sheet in
            switch sheet {
            case .generalInterview:
                SettingsAdvisorSheet(target: .general, launch: .firstLaunch) { _ in
                    hasSeenGeneralInterview = true
                    hasSeenKeyOnboarding = true
                    onboardingSheet = nil
                }
            case .keyWizard:
                ProviderKeyWizard(allowCredentialInteraction: false) {
                    hasSeenKeyOnboarding = true
                    onboardingSheet = nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .processorShortcutShowFiles)) { _ in
            workspace = .archivalPhotos
            mode = .files
        }
        .onReceive(NotificationCenter.default.publisher(for: .cycleProviderRequested)) { _ in
            // ⌘⌥P: cycle the provider from either Archival Photos tab, but stand down while a text field is
            // being edited so the shortcut never fires mid-typing.
            // Archival Photos only: Scanned PDFs picks its reader in its own Setup, so the shortcut must not change
            // this mode's provider unseen from there (S-340).
            guard workspace == .archivalPhotos, !TextEditingGuard.isEditingText else { return }
            ProviderCycler.advance()
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("", selection: $workspace) {
                    ForEach(WorkspaceMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
                .accessibilityIdentifier("ap.workspace.picker")

                if workspace == .archivalPhotos {
                    Divider()
                        .frame(height: 18)
                    Picker("", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    .accessibilityIdentifier("ap.mode.picker")   // finds the main window in every mode (UI tests)
#if DEBUG
                    if let url = ProcessorUITestConfiguration.shortcutInput {
                        Button("Send Shortcut Input") {
                            Task {
                                if ProcessorUITestConfiguration.shortcutsImproveOCR {
                                    let files = (try? FileManager.default.contentsOfDirectory(
                                        at: url, includingPropertiesForKeys: nil)) ?? []
                                    shortcutTestDialog = await ImproveOCRFilesIntent.submit(
                                        files.sorted { $0.lastPathComponent < $1.lastPathComponent })
                                } else {
                                    shortcutTestDialog = await ProcessorShortcutBridge.enqueueURLs([url]).dialog
                                }
                            }
                        }
                        .accessibilityIdentifier("ap.uitest.shortcutInput")
                        Text(shortcutTestDialog).accessibilityIdentifier("ap.uitest.shortcutDialog")
                    }
#endif
                    if mode == .live && capture.serverRunning {
                        Label("Live", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                Spacer()
#if DEBUG
                if workspace == .scannedPDFs, let fixture = ProcessorUITestConfiguration.ScannedPDFReaderFixture.active,
                   fixture != .listing {
                    scannedPDFReaderFixtureButton
                }
#endif
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if workspace == .archivalPhotos && mode == .live && readContainerLabels
                && (gemma.offerVisible || gemma.installStatus != nil) {
                ManagedGemmaBanner(reader: gemma)
            }
            Divider()

            ZStack {
                if (workspace == .archivalPhotos && mode == .files) || hasShownFiles {
                    // Keep the file list and any in-flight intake alive when looking at Live Capture or Scanned PDFs.
                    let filesActive = workspace == .archivalPhotos && mode == .files
                    OCRView(processor: processor, capture: capture, isActive: filesActive,
                            inArchivalPhotos: workspace == .archivalPhotos)
                        .opacity(filesActive ? 1 : 0)
                        .accessibilityHidden(!filesActive)
                        .disabled(!filesActive)
                        .allowsHitTesting(filesActive)
                        .onAppear { hasShownFiles = true }
                }
                if workspace == .archivalPhotos && mode == .live {
                    LiveCaptureView(session: capture, processor: processor, liveProc: capture.liveProcessor,
                                    onProcess: { mode = .files })
                }
                if workspace == .scannedPDFs || hasShownScannedPDFs {
                    let pdfsActive = workspace == .scannedPDFs
                    ScannedPDFView(
                        processor: scannedPDFProcessor,
                        settings: $scannedPDFSettings,
                        isActive: pdfsActive,
                        onOpenSetup: { showsScannedPDFWizard = true },
                        // A run's question (already selectable text, a facing-page spread) needs this mode on screen:
                        // a sheet from the hidden, disabled view would appear over Archival Photos (S-341).
                        // ScannedPDFView defers the switch while an Archival Photos sheet is up and retries when it closes.
                        onNeedsAttention: { workspace = .scannedPDFs }
                    )
                    .opacity(pdfsActive ? 1 : 0)
                    .accessibilityHidden(!pdfsActive)
                    .disabled(!pdfsActive)
                    .allowsHitTesting(pdfsActive)
                    .onAppear { hasShownScannedPDFs = true }
                }
            }
        }
        .frame(minWidth: 820, minHeight: 480, maxHeight: .infinity)
        .focusedSceneValue(
            \.canImportInstitutionalCompute,
            workspace == .archivalPhotos && (mode == .files || hasShownFiles) && !processor.isProcessing
        )
        .background(MainWindowSetup(identifier: Self.windowID))
        .windowNavigation([
            .showSection(0): { workspace = .archivalPhotos; mode = .files },
            .showSection(1): { workspace = .archivalPhotos; mode = .live },
            .previousSection: { if workspace == .archivalPhotos { cycleMode(-1) } },
            .nextSection: { if workspace == .archivalPhotos { cycleMode(1) } },
        ])
    }

#if DEBUG
    private var scannedPDFReaderFixtureButton: some View {
        Button("Change test reader") {
            ProcessorUITestConfiguration.ScannedPDFReaderFixture.active?.changeReaderAvailability()
        }
        .accessibilityIdentifier("ap.uitest.scannedPDF.changeReader")
    }
#endif

    private func cycleMode(_ direction: Int) {
        if let next = ProcessorNavigation.neighbor(in: Mode.allCases, from: mode, by: direction, wrapping: true) {
            mode = next
        }
    }

    private func presentNextOnboardingSheet() {
        var askedByUITest = false
#if DEBUG
        askedByUITest = ProcessorUITestConfiguration.showsGeneralInterview
#endif
        let isHeadless = KeychainHelper.isHeadlessTestMode
        guard let next = firstLaunchOnboarding.takeNextSheet(
            needsGeneralInterview: askedByUITest || (!isHeadless && !hasSeenGeneralInterview),
            needsKeyWizard: !isHeadless && !hasSeenKeyOnboarding
                && !MacInventory.keyAccounts.contains { KeychainHelper.exists(account: $0.account) }
        ) else { return }
        onboardingSheet = next
    }
}

/// Identifies the main window for the Migration Wizard and fits a restored frame to the current display.
private struct MainWindowSetup: NSViewRepresentable {
    let identifier: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.identifier = NSUserInterfaceItemIdentifier(identifier)
            // The scene's default size applies to new windows. A saved frame from a larger display
            // may otherwise put the sidebar footer below the Dock after switching to a laptop screen.
            guard !window.styleMask.contains(.fullScreen),
                  let visible = (window.screen ?? NSScreen.main)?.visibleFrame,
                  !visible.contains(window.frame) else { return }
            var frame = window.frame
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
            window.setFrame(frame, display: true)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if nsView.window?.identifier?.rawValue != identifier {
            nsView.window?.identifier = NSUserInterfaceItemIdentifier(identifier)
        }
    }
}
