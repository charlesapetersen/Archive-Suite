#if DEBUG
import ArchiveCore
import AppKit
import Foundation
import PDFKit

/// DEBUG-only launch wiring for the off-screen Processor UI suite. The test runner creates unique
/// temporary input/output directories and passes them explicitly; no test can inherit a remembered
/// production output folder, an API key, or an interactive Keychain prompt.
enum ProcessorUITestConfiguration {
    private static let arguments = ProcessInfo.processInfo.arguments

    static var isActive: Bool { arguments.contains("-APUITestMode") }

    static let subscriptionCLIFixtures: String? = {
        guard isActive, let script = ProcessInfo.processInfo.environment["APUITestLocalAgentScript"] else { return nil }
        // Materialize the stand-ins from inside the app so they can be launched in the test environment.
        let bin = FileManager.default.temporaryDirectory
            .appendingPathComponent("ap-subscriptions-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            if !script.isEmpty {
                for tool in LocalAgentTool.allCases {
                    let executable = bin.appendingPathComponent(tool.binaryName)
                    try script.write(to: executable, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
                }
            }
            return bin.path
        } catch {
            preconditionFailure("Could not create the scratch subscription CLIs: \(error)")
        }
    }()

    /// W49.proc-stays-on-mac-gray-cloud: a UI-test launch offers cloud readers with "Keep pages on this Mac" on (its
    /// default), unless `-APUITestKeepPagesOnMac` asks for the grayed menu. Nothing is written; only the menu is affected.
    static var offersOffMacReaders: Bool { isActive && !arguments.contains("-APUITestKeepPagesOnMac") }

    /// W49.proc-s044-check: a dummy credential for the guest loopback gateway, headless Keychain stays untouched.
    static var usesStandInGateway: Bool { isActive && arguments.contains("-APUITestStandInGateway") }
    static var usesStandInSegmentation: Bool { isActive && arguments.contains("-APUITestStandInSegmentation") }
    static var usesStandInFlaggedWindow: Bool { isActive && arguments.contains("-APUITestStandInFlaggedWindow") }
    static var interruptsReviewedWrite: Bool { isActive && arguments.contains("-APUITestInterruptReviewedWrite") }
    static var refusesDriveClientSecret: Bool {
        isActive && KeychainHelper.isHeadlessTestMode && arguments.contains("-APUITestDriveKeychainFailure")
    }

    /// Record the stand-in's save and sign-in attempts without writing the credential or starting OAuth.
    static func recordDriveCredentialAttempt(_ operation: String) {
        guard refusesDriveClientSecret else { return }
        recordCredentialEvent(operation, log: "APUITEST_DRIVE_CREDENTIAL_LOG")
    }

    /// Each `-APUITestStandInKey <account>` supplies a dummy credential during a headless UI-test launch.
    static func standInKey(for account: String) -> String? {
        guard isActive, zip(arguments, arguments.dropFirst()).contains(where: { flag, value in
            flag == "-APUITestStandInKey" && value == account
        }) else { return nil }
        return "ap-uitest-stand-in-key"
    }

    /// Count secret requests even when the headless Keychain returns no key. Log account names only.
    static func recordKeychainSecretRead(_ account: String) {
        guard isActive else { return }
        recordCredentialEvent(account, log: "APUITEST_KEYCHAIN_READ_LOG")
    }

    private static func recordCredentialEvent(_ event: String, log: String) {
        guard let path = ProcessInfo.processInfo.environment[log] else { return }
        lockKeychainReadLog.withLock {
            let url = URL(fileURLWithPath: path)
            let prior = (try? Data(contentsOf: url)) ?? Data()
            do {
                try (prior + Data("\(event)\n".utf8)).write(to: url, options: .atomic)
            } catch {
                preconditionFailure("Could not write the scratch credential log: \(error)")
            }
        }
    }

    private static let lockKeychainReadLog = NSLock()

    /// W49.proc-fix-audit-badge-fixture: a UI-test launch starts with no key chip left in the app's defaults by an
    /// earlier suite (`testWizardReportsRefusedKeySave` leaves `keySaveFailed_OpenAI` set). Launch arguments such as
    /// `-keyValidated_Gemini YES` still apply: they sit in the argument domain, which this does not touch.
    static func clearKeyChips() {
        guard isActive else { return }
        let defaults = UserDefaults.standard
        guard let id = Bundle.main.bundleIdentifier, let stored = defaults.persistentDomain(forName: id) else { return }
        for key in stored.keys where key.hasPrefix("keyValidated_") || key.hasPrefix("keySaveFailed_") {
            defaults.removeObject(forKey: key)
        }
    }

    /// W49.proc-fix-advanced-reset-uitest-order: `-APUITestClearAdvanced` starts the launch with no Advanced setting in
    /// use, whatever an earlier test in the same guest left in the app's defaults or the general layer. Launch arguments
    /// still apply: they sit in the argument domain, which this does not touch.
    @MainActor static func clearAdvancedSettingsIfRequested() {
        guard isActive, arguments.contains("-APUITestClearAdvanced") else { return }
        let store = SettingsLayerStore.shared
        for group in SettingsAdvanced.groups {
            SettingsAdvanced.reset(group)
            for key in group.layered where store.general.entry(key) != nil {
                precondition(store.resetGeneral(key), "Could not clear the general layer's \(key.rawValue)")
            }
        }
    }

    /// Exercise the Intel download settings in the Apple silicon UI-test VM.
    static var simulatesIntelMac: Bool { isActive && arguments.contains("-APUITestIntelMac") }

    /// W49.proc-managed-local-ocr: the guest has too little memory for the managed page readers; this run says 18 GB.
    static var managedOCRMemoryGB: Double? { isActive && arguments.contains("-APUITestManagedOCR") ? 18 : nil }
    /// W49.proc-local-ocr-onboarding: in that run a started download fetches nothing and waits until cancelled.
    static var standsInManagedDownload: Bool { managedOCRMemoryGB != nil }

    /// Let the 32 GB wizard plan reach the simulated download on the smaller guest disk.
    static var managedDownloadAvailableBytes: Int? {
        standsInManagedDownload && arguments.contains("-APUITestManagedDownloadDiskSpace") ? 32_000_000_000 : nil
    }

    static var offersCollectionInterview: Bool { arguments.contains("-APUITestCollectionInterview") }

    static var outputDirectory: URL? { urlValue(after: "-APUITestOutputDirectory") }
    static var shortcutInput: URL? { isActive ? urlValue(after: "-APUITestShortcutInput") : nil }
    static var shortcutsImproveOCR: Bool { shortcutInput != nil && arguments.contains("-APUITestShortcutImproveOCR") }
    static var simulatesActiveShortcutRun: Bool { shortcutInput != nil && arguments.contains("-APUITestShortcutActiveRun") }

    static var manualReviewInput: URL? { manualReviewFolder(after: "-APUITestManualReviewInput") }
    static var manualReviewOutput: URL? { manualReviewFolder(after: "-APUITestManualReviewOutput") }

    static var migrationWizardSource: URL? { migrationWizardPath(after: "-APUITestMigrationSource") }
    static var migrationWizardMetadata: URL? { migrationWizardPath(after: "-APUITestMigrationMetadata") }
    static var migrationWizardDestination: URL? { migrationWizardPath(after: "-APUITestMigrationDestination") }

    static func isRunnerTemporaryDirectory(_ directory: URL) -> Bool {
        guard let appID = Bundle.main.bundleIdentifier else { return false }
        let runnerPath = "/Library/Containers/\(appID).uitests.xctrunner/Data/tmp"
        return directory.resolvingSymlinksInPath().path.hasSuffix(runnerPath)
    }

    private static func migrationWizardPath(after flag: String) -> URL? {
        guard isActive, KeychainHelper.isHeadlessTestMode, let url = urlValue(after: flag) else { return nil }
        let standardized = url.standardizedFileURL
        // Allow either the Migration-wizard-* folder itself or a direct child file inside it (metadata export).
        let candidates = [standardized, standardized.deletingLastPathComponent()]
        guard candidates.contains(where: { candidate in
            guard candidate.lastPathComponent.hasPrefix("Migration-wizard-") else { return false }
            let parent = candidate.deletingLastPathComponent().resolvingSymlinksInPath()
            return parent.path == "/private/tmp" || isRunnerTemporaryDirectory(parent)
        }) else { return nil }
        return standardized
    }

    static func interruptsManualReviewReceiptSave(input: URL, output: URL) -> Bool {
        arguments.contains("-APUITestInterruptManualReviewReceiptSave")
            && manualReviewInput?.standardizedFileURL == input.standardizedFileURL
            && manualReviewOutput?.standardizedFileURL == output.standardizedFileURL
    }

    private static func manualReviewFolder(after flag: String) -> URL? {
        guard isActive, KeychainHelper.isHeadlessTestMode, let folder = urlValue(after: flag),
              folder.lastPathComponent.hasPrefix("Manual-review-") else { return nil }
        let parent = folder.deletingLastPathComponent().resolvingSymlinksInPath()
        guard parent.path == "/private/tmp" || isRunnerTemporaryDirectory(parent) else { return nil }
        return folder
    }

    /// Registered defaults seed the visual fixture without writing the normal Processing History.
    static let scratchProcessingHistory: ProcessingHistoryStore? = {
        guard isActive, arguments.contains("-APUITestSampleHistory"),
              let defaults = UserDefaults(suiteName: ThrowawayDefaults.name("archive-processor-uitest-history")) else { return nil }
        let run = ProcessingRun(date: Date(), providerLabel: "Apple Vision", modelName: "Apple Vision",
                                fileCount: 6, succeeded: 5, failed: 1, batchMode: false,
                                modeLabel: "Standard", cost: 0)
        guard let history = try? JSONEncoder().encode([run]) else { return nil }
        defaults.register(defaults: [DefaultsKeys.processingHistory: history])
        return ProcessingHistoryStore(defaults: defaults)
    }()

    /// Every UI-test launch gets an app-owned scratch backup, including Live Capture paths. The test runner
    /// cannot create this inside the app sandbox, so derive it from this process's temporary directory.
    static var backupDirectory: URL? {
        guard isActive else { return nil }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-backup-\(ProcessInfo.processInfo.processIdentifier)",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    /// Opens the real Live Capture view with only its non-writing finishing-scrim state armed. This lets the
    /// VM UI test inspect the focus/AX barrier without starting a receiver, OCR, or a finalize operation.
    static var showsLiveCaptureFinishingScrim: Bool {
        isActive && arguments.contains("-APUITestLiveCaptureFinishingScrim")
    }
    /// Opens the emptied Captured pane with three synthetic staged documents and a partial-finish summary.
    /// The UI test can verify the count, confirmation copy, Cancel, and Clear without OCR or disk output.
    static var showsLiveCaptureEmptyPaneClear: Bool {
        isActive && arguments.contains("-APUITestLiveCaptureEmptyPaneClear")
    }
    static var showsLiveCaptureTrainingWarning: Bool {
        isActive && KeychainHelper.isHeadlessTestMode && arguments.contains("-APUITestLiveCaptureTrainingWarning")
    }

    static var showsLiveCaptureFinishSettle: Bool {
        isActive && KeychainHelper.isHeadlessTestMode && arguments.contains("-APUITestLiveCaptureFinishSettle")
    }

    /// Two distinct wired photos with a relay status snapshot, but no subsequent scan.
    @MainActor static func receiveFinishSettlePhotos(in session: CaptureSession) {
        guard showsLiveCaptureFinishSettle, session.config == nil, let outputDirectory else { return }
        var config = SessionProcessingConfig.fromDefaults()
        config.outputDirectory = outputDirectory
        config.provider = .appleVision
        config.model = LLMModel.appleVisionModels[0]
        config.apiKey = ""
        config.gateway = nil
        config.localAgent = nil
        config.visionTextLLM = nil
        config.taggingMode = .none
        config.rotationMode = .off
        config.mergeDocuments = false
        config.outputImageFile = false
        config.keepPreservationCopies = true
        config.cascade = .off

        LiveCaptureProcessor._recoveryTestOCRStub = OCRResult(text: "Scratch transcription", classification: nil,
                                                             errorMessage: nil, errorCode: nil)
        session._recoveryTestBeginLive(config: config, stagingDir: LiveCaptureProcessor.stagingDir(for: session))
        session.modelWiredReceiverWithDriveStartingForUITest()
        if arguments.contains("-APUITestShortFinishWait") { session.liveProcessor._uiTestUseShortFinishWait() }
        let sender = UUID()
        let scan = session.beginRelayScan()
        if arguments.contains("-APUITestPreviouslyUsedRelay") {
            session.updateRelayPhonePending(PhoneQueueStatus(sender: sender, revision: 1, pending: 1))
        }
        session.updateRelayPhonePending(PhoneQueueStatus(sender: sender, revision: 2, pending: 0))
        session.endRelayScan(scan, checkedPhoneStatus: true)
        session.relayReceiverDidFail("Scratch receiver unavailable")
        for seq in 1...2 {
            let image = NSImage(size: NSSize(width: 160, height: 200))
            image.lockFocus()
            (seq == 1 ? NSColor.white : NSColor.lightGray).setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 160, height: 200)).fill()
            image.unlockFocus()
            guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                  let jpeg = bitmap.representation(using: .jpeg, properties: [:]),
                  session.ingest(jpeg: jpeg, groupId: "scratch-wired", seq: seq, type: .document,
                                 quality: nil, year: nil, month: nil, deviceName: "Wired phone") != nil else { return }
        }
        _ = session.markSegmentComplete(groupId: "scratch-wired", quality: nil, year: nil, month: nil)
    }

    static var showsGemmaOffer: Bool { isActive && arguments.contains("-APUITestGemmaOffer") }
    /// W52.proc-pdf-settings-wizard: open the Scanned PDFs setup wizard at launch (the mode's own entry points arrive with
    /// W52.proc-pdf-ui). Its saved settings are forgotten at every UI-test launch (`installScratchDefaults`) unless the
    /// launch passes `-APUITestKeepScannedPDF`, the relaunch that checks they were saved.
    static var showsScannedPDFSetup: Bool { isActive && arguments.contains("-APUITestScannedPDFSetup") }
    static var showsLabelFallback: Bool { isActive && arguments.contains("-APUITestLabelFallback") }

    @MainActor static func receiveLabelFallback(in session: CaptureSession) {
        guard showsLabelFallback, KeychainHelper.isHeadlessTestMode, session.photos.isEmpty else { return }
        let fields = ContainerLabelReader.proposals(lines: ["Test Archives"], type: .box)
        let photo = session.ingest(jpeg: Data(), groupId: "scratch-label", seq: 1, type: .box,
                                   quality: nil, year: nil, month: nil, deviceName: "Scratch phone")
        if photo != nil {
            session.setContainerRead(groupId: "scratch-label", read: fields, fallback: .vision)
        }
    }

    /// Start the actual warning on the normal ingest path, with a disposable collection and an OCR stub.
    @MainActor static func receiveTrainingWarningPhotos(in session: CaptureSession) {
        guard showsLiveCaptureTrainingWarning, session.config == nil, let backupDirectory else { return }
        let output = backupDirectory.appendingPathComponent("training-warning-output", isDirectory: true)
        var settings = CollectionSettingsDocument(name: "Training warning test")
        settings.collection.set(.noTraining, .bool(true), source: .setByUser(Date()))
        guard (try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)) != nil,
              (try? CollectionSettingsFile.write(settings, in: output)) != nil else { return }

        var config = SessionProcessingConfig.fromDefaults()
        config.outputDirectory = output
        config.provider = .gemini
        config.model = LLMModel.geminiModels[0]
        config.gateway = nil
        config.localAgent = LocalAgentConfig(tool: .gemini, binaryPath: "")
        config.visionTextLLM = nil
        config.taggingMode = .none
        config.cascade = .off

        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 32)).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [:]) else { return }
        LiveCaptureProcessor._recoveryTestOCRStub = OCRResult(text: "Scratch transcription", classification: nil,
                                                             errorMessage: nil, errorCode: nil)
        session._recoveryTestBeginLive(config: config, stagingDir: LiveCaptureProcessor.stagingDir(for: session))
        for seq in 1...2 {
            session.ingest(jpeg: jpeg, groupId: "training-warning", seq: seq, type: .document,
                           quality: nil, year: nil, month: nil, deviceName: "Scratch phone")
        }
    }

    static var showsKeyboardRotationReview: Bool {
        isActive && arguments.contains("-APUITestKeyboardRotationReview")
    }

    @MainActor static func receiveKeyboardNavigationPhotos(in session: CaptureSession) {
        guard arguments.contains("-APUITestKeyboardCapture"), let photos = droppedImages, session.photos.isEmpty else {
            return
        }
        session.beginStageSessionForTest()
        for (index, photo) in photos.enumerated() {
            guard let data = try? Data(contentsOf: photo) else { continue }
            session.ingest(jpeg: data, groupId: "keyboard-\(index)", seq: index + 1,
                           type: index == 0 ? .folder : .document,
                           quality: nil, year: nil, month: nil, deviceName: "Scratch phone")
        }
    }

    /// Opens the review of flagged boundaries (W36.seg-opt-review) on two synthetic gaps, with no run, OCR,
    /// model call or output behind it. The answers land in a DEBUG-only label once Done is pressed.
    /// Opens the general interview as at first start (W46.settings-interviews); the UI suite's launches are headless,
    /// which otherwise skips it.
    static var showsGeneralInterview: Bool {
        isActive && arguments.contains("-APUITestGeneralInterview")
    }
    static var showsFlaggedReview: Bool {
        isActive && arguments.contains("-APUITestFlaggedReview")
    }
    /// The manual segment card over two synthetic pages (W40.processor-date-field); the saved draft is shown.
    static var showsManualSegTag: Bool {
        isActive && arguments.contains("-APUITestManualSegTag")
    }
    /// `-APUITestScanMemory seg|tag|labels|docs <pages>`: one review window over synthetic full-size scans, with the
    /// app's memory shown (W50.beta2-proc-r5-interactive-memory-followup).
    static var scanMemory: (window: String, pages: Int)? {
        guard isActive, let index = arguments.firstIndex(of: "-APUITestScanMemory"), arguments.indices.contains(index + 2),
              let pages = Int(arguments[index + 2]), (1...200).contains(pages) else { return nil }
        return (arguments[index + 1], pages)
    }
    /// Shows the Interrupted Run box for a synthetic record (W40.fix-processor-resume-run-key):
    /// `-APUITestPendingRun localAgent`, `managed`, or a provider raw value. Nothing is written to the
    /// pending-run file, so Resume Run finds no record and does nothing; the test reads only the box.
    static var syntheticPendingRun: (info: String, backend: OCRProcessor.PendingRunBackend)? {
        guard isActive, let index = arguments.firstIndex(of: "-APUITestPendingRun"),
              arguments.indices.contains(index + 1) else { return nil }
        let value = arguments[index + 1]
        if value == "localAgent" { return ("Interrupted run (UI test): results saved for 0/2 files via the Local Agent.", .localAgent) }
        if value == "managed" {
            let model = ManagedOCRModel.qwen35_9B
            let gateway = GatewayConfig(baseURL: ManagedOCRModel.baseURL, modelID: model.rawValue,
                                        displayName: model.pick.displayName, inputCostPer1M: 0, outputCostPer1M: 0,
                                        localModel: true, managedModel: model.rawValue)
            return ("Interrupted run via \(gateway.displayName).", .gateway(gateway))
        }
        guard let provider = LLMProvider(rawValue: value) else { return nil }
        return ("Interrupted run (UI test): results saved for 0/2 files via \(provider.rawValue).", .direct(provider))
    }

    /// Lets the off-screen layout test hold each progress stage long enough to measure the real view.
    @MainActor
    static func driveProgressLayout(_ processor: OCRProcessor) async {
        guard isActive, KeychainHelper.isHeadlessTestMode,
              let statusFile = urlValue(after: "-APUITestProgressLayout") else { return }
        while !FileManager.default.fileExists(atPath: statusFile.path) {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        processor.isProcessing = true
        processor.progress = 0.7
        _ = processor.beginDrainablePass()
        while processor.isProcessing && !Task.isCancelled {
            if let value = try? String(contentsOf: statusFile, encoding: .utf8) {
                let parts = value.split(separator: "|", maxSplits: 1)
                if parts.count == 2, let stage = ProcessingStageProgress.Stage(rawValue: String(parts[0])) {
                    let next = Int(parts[1]).map {
                        ProcessingStageProgress(stage, completed: $0, total: 4)
                    } ?? ProcessingStageProgress(stage)
                    if processor.stageProgress != next { processor.stageProgress = next }
                }
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }
    static var droppedURL: URL? {
        if let path = urlValue(after: "-APUITestDroppedPath") { return path }
        if isActive, arguments.contains("-APUITestSyntheticSuitePair") {
            return syntheticSuitePair(mixed: arguments.contains("-APUITestMixedKinds"))
        }
        guard arguments.contains("-APUITestSyntheticMultiPagePDF") else { return nil }
        return syntheticMultiPagePDF()
    }

    /// W52.proc-pdf-ui: a scratch two-page PDF for Scanned PDFs mode's Choose Files… button in the VM UI suite.
    /// W49.proc-s337-verify: with `-APUITestScannedPDFLockedSample`, the same pages locked with the password `uitest`.
    static var scannedPDFSampleURL: URL? {
        guard isActive, arguments.contains("-APUITestScannedPDFSample") else { return nil }
        guard arguments.contains("-APUITestScannedPDFLockedSample") else { return syntheticMultiPagePDF() }
        guard let plain = syntheticMultiPagePDF(), let document = PDFDocument(url: plain) else { return nil }
        let locked = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-locked.pdf")
        try? FileManager.default.removeItem(at: locked)
        let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: "uitest", .ownerPasswordOption: "uitest"]
        return document.write(to: locked, withOptions: options) ? locked : nil
    }

    /// What Scanned PDFs mode's Choose Files… adds in the VM UI suite: the sample above, or with
    /// `-APUITestScannedPDFDigitalPair` (W49.proc-s368-verify) that two-page scan followed by a six-page PDF that asks the
    /// selectable-text question.
    static var scannedPDFSampleURLs: [URL]? {
        guard isActive, arguments.contains("-APUITestScannedPDFDigitalPair") else { return scannedPDFSampleURL.map { [$0] } }
        guard let scan = syntheticMultiPagePDF(), let digital = syntheticDigitalPDF() else { return nil }
        return [scan, digital]
    }

    /// W49.proc-s368-verify: `-APUITestScannedPDFSlowReader` reads every Scanned PDFs page with a stand-in reader, not
    /// a real one: page 1 at once, page 2 after 15 seconds and any later page after 300 (cancellable), so a UI test can
    /// act while the two-page sample reads and stop the six-page one with page 1 journalled. No model, key or network.
    static var scannedPDFSlowReaderRoute: ScannedPDFRunRoute? {
        guard isActive, arguments.contains("-APUITestScannedPDFSlowReader") else { return nil }
        return ScannedPDFRunRoute(name: "UI test reader", builtIn: false, pageReader: { _, page in
            if page > 1 { try await Task.sleep(for: .seconds(page == 2 ? 15 : 300)) }
            return ScannedPDFPageReading(text: "Scratch page \(page)")
        })
    }

    /// Drive Settings changes while the real Scanned PDFs views are mounted. These fixtures only run with the
    /// headless UI test's scratch state and never make a live reader call.
    enum ScannedPDFReaderFixture: String {
        case override, custom, listing

        private static let gatewayModel = "fixture-reader"
        private static let modelID = "test/scanned-pdf-reader"
        private static let listingJSON = """
            {"data":[{"id":"test/scanned-pdf-reader","name":"Fixture Listed Reader",
            "architecture":{"input_modalities":["image"],"output_modalities":["text"]},"pricing":{"image":"0.01"}}]}
            """

        static var active: Self? {
            guard isActive, KeychainHelper.isHeadlessTestMode,
                  ProcessInfo.processInfo.environment["ARCHIVEPROC_TEST_STATE_ROOT"] != nil,
                  let argument = arguments.firstIndex(of: "-APUITestScannedPDFReaderFixture") else { return nil }
            return arguments.dropFirst(argument + 1).first.flatMap(Self.init(rawValue:))
        }

        func seed() {
            var settings = ScannedPDFSettings(readerTag: ScannedPDFSettings.builtInReaderTag)
            let defaults = UserDefaults.standard
            switch self {
            case .override:
                defaults.set("http://127.0.0.1:1", forKey: DefaultsKeys.gatewayBaseURL)
                defaults.set(true, forKey: DefaultsKeys.gatewayLocalModel)
                defaults.removeObject(forKey: DefaultsKeys.gatewayModelID)
                settings.setPageKindReaderTag(ReaderChoice.gateway.tag, for: .handwritten)
            case .custom:
                let provider = LLMProvider.gemini
                if !CustomModelStore.shared.models(for: provider).contains(where: { $0.id == Self.modelID }) {
                    CustomModelStore.shared.add(LLMModel(id: Self.modelID, displayName: "Fixture Custom Reader",
                                                        provider: provider, supportsThinking: false, returnsMd: false,
                                                        inputCostPer1M: 0, outputCostPer1M: 0, batchDiscount: 1))
                }
                settings.readerTag = ReaderChoice.direct(provider, Self.modelID).tag
            case .listing:
                let entries = OpenRouterListing.parse(Data(Self.listingJSON.utf8)) ?? []
                let data = try? JSONEncoder().encode(OpenRouterListing.Stored(entries: entries, fetched: Date()))
                defaults.set(data, forKey: OpenRouterListing.defaultsKey)
                settings.readerTag = ReaderChoice.direct(.openrouter, Self.modelID).tag
            }
            settings.hasCompletedSetup = true
            ScannedPDFSettingsStore.save(settings, to: defaults)
        }

        @MainActor func changeReaderAvailability() {
            let defaults = UserDefaults.standard
            switch self {
            case .override:
                let present = defaults.string(forKey: DefaultsKeys.gatewayModelID) == Self.gatewayModel
                defaults.set(present ? "" : Self.gatewayModel, forKey: DefaultsKeys.gatewayModelID)
            case .custom:
                CustomModelStore.shared.removeById(Self.modelID)
            case .listing:
                defaults.removeObject(forKey: OpenRouterListing.defaultsKey)
            }
        }
    }

    /// A scratch six-page PDF whose four sampled pages (2–5) are born digital, so a run asks whether to process it,
    /// while pages 1 and 6 are scans the run reads (born-digital pages pass through unread): a run stopped on page 6
    /// keeps a journal of page 1, and the mode offers "Resume unfinished…".
    private static func syntheticDigitalPDF() -> URL? {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-digital.pdf")
        try? FileManager.default.removeItem(at: output)
        var box = CGRect(x: 0, y: 0, width: 360, height: 288)
        guard let scan = CGContext(data: nil, width: 750, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        scan.setFillColor(gray: 0.95, alpha: 1)
        scan.fill(CGRect(x: 0, y: 0, width: 750, height: 600))
        scan.setFillColor(gray: 0.1, alpha: 1)
        for row in 0..<8 { scan.fill(CGRect(x: 60, y: 80 + row * 55, width: 520 + (row % 3) * 40, height: 18)) }
        guard let scanImage = scan.makeImage(), let pdf = CGContext(output as CFURL, mediaBox: &box, nil) else { return nil }
        let text = "This page was born digital: its words are real text, drawn by a word processor rather than "
            + "photographed, and there are well over one hundred and twenty letters on it."
        let attributed = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 14)
                                                                          ?? NSFont.systemFont(ofSize: 14)])
        for index in 0..<6 {
            pdf.beginPDFPage(nil)
            if index == 0 || index == 5 {
                pdf.draw(scanImage, in: box)
            } else {
                let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributed),
                                                     CFRange(location: 0, length: 0),
                                                     CGPath(rect: box.insetBy(dx: 36, dy: 36), transform: nil), nil)
                CTFrameDraw(frame, pdf)
            }
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return output
    }

    /// W40.e12: realistic volume for the visual review — 60 synthetic page images, some with long archival
    /// file names, built in this app's own temporary directory and admitted like a drop. Never a corpus file.
    static var droppedVolume: [URL]? {
        guard isActive, arguments.contains("-APUITestSyntheticVolume") else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-volume", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var urls: [URL] = []
        for i in 1...60 {
            let name = i % 7 == 0
                ? String(format: "Box 214 Folder 37 — Memorandum for the President from the Director of the Office of Management and Budget re FY1982 deficit projections, page %03d.png", i)
                : String(format: "IMG_%04d.png", 4100 + i)
            let url = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 160, bitsPerSample: 8,
                                           samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                rep.flatMap { NSGraphicsContext(bitmapImageRep: $0) }.map { ctx in
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = ctx
                    NSColor(white: 0.93, alpha: 1).setFill()
                    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 120, height: 160)).fill()
                    "p. \(i)".draw(at: NSPoint(x: 12, y: 70), withAttributes: [.font: NSFont.systemFont(ofSize: 16)])
                    NSGraphicsContext.restoreGraphicsState()
                }
                guard let png = rep?.representation(using: .png, properties: [:]),
                      (try? png.write(to: url, options: .atomic)) != nil else { continue }
            }
            urls.append(url)
        }
        return urls
    }

    /// W40.d2: the images in `-APUITestInputImages <dir>`, in name order, admitted like a drop so the review-dialog
    /// journey runs the real Start on real photos. The VM runner fills the folder in the guest with copies of a
    /// rehearsal box; the UI-test runner could not hand the app files of its own. Never a corpus folder.
    /// W49.proc-run-queue-verify: a scratch file put in the queue, paused, before the queue is restored, so a UI test
    /// can quit and relaunch with a saved queue (a run in progress cannot be held open in the VM to queue behind).
    static var queuedPath: URL? {
        guard isActive else { return nil }
        return urlValue(after: "-APUITestQueuedPath")
    }

    static var droppedImages: [URL]? {
        guard isActive, let dir = urlValue(after: "-APUITestInputImages"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        let images = names.filter { ["jpg", "jpeg", "png", "tif", "tiff", "heic"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted().map { dir.appendingPathComponent($0) }
        return images.isEmpty ? nil : images
    }

    /// The app owns the temporary executable so the runner's container cannot hide it from Process.
    private static func claudeFixture() -> URL? {
        let script: String
        if arguments.contains("-APUITestFacingSpreadReader") {
            script = #"""
                #!/bin/sh
                /bin/cat >/dev/null
                printf '%s\n' '{"type":"result","result":"[document_start]\n[rotate_0]\nScratch facing-pages reading."}'
                """#
        } else if arguments.contains("-APUITestLiveCaptureLabelReader") {
            script = #"""
                #!/bin/sh
                /bin/cat >/dev/null
                printf '%s\n' '{"type":"result","result":"[rotate_90]\nBOX NO. 17\nFOLDER NO. A"}'
                """#
        } else {
            let method: String
            if arguments.contains("-APUITestClaudeKey") {
                method = "api_key"
            } else if arguments.contains("-APUITestClaudePlan") {
                method = "claude.ai"
            } else {
                return nil
            }
            script = """
                #!/bin/sh
                [ "$1" = auth ] && [ "$2" = status ] || exit 1
                printf '%s\\n' '{"loggedIn":true,"authMethod":"\(method)","apiProvider":"firstParty"}'
                """
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ap-fake-claude-\(UUID().uuidString)")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return url
        } catch {
            preconditionFailure("Could not create the scratch Claude Code executable: \(error)")
        }
    }

    /// Apply deterministic, no-key defaults before SwiftUI creates any `@AppStorage` view. This is a
    /// launch argument rather than a scheme default so ordinary Debug launches remain unchanged.
    static func installScratchDefaults() {
        guard isActive else { return }
        let defaults = UserDefaults.standard
        if arguments.contains("-APUITestUnsetDocumentReview") {
            defaults.removeObject(forKey: DefaultsKeys.reviewDocumentSegmentation)
            defaults.removeObject(forKey: DefaultsKeys.reviewAllProposedBoundaries)
        }
        defaults.set(true, forKey: DefaultsKeys.hasSeenKeyOnboarding)
        defaults.set(true, forKey: DefaultsKeys.keychainExplained)
        defaults.set(!arguments.contains("-APUITestGeneralInterview"), forKey: DefaultsKeys.hasSeenGeneralInterview)
        defaults.set(false, forKey: DefaultsKeys.useGateway)
        defaults.set(false, forKey: DefaultsKeys.useAppleVision)   // a test that chose Vision or a server cannot leak it
        defaults.set(false, forKey: DefaultsKeys.gatewayLocalModel)
        defaults.set(arguments.contains("-APUITestLocalAgent"), forKey: DefaultsKeys.useLocalAgent)
        defaults.set(LocalAgentTool.claude.rawValue, forKey: DefaultsKeys.localAgentTool)
        defaults.set(claudeFixture()?.path ?? "", forKey: DefaultsKeys.localAgentBinaryPath)
        defaults.set("", forKey: DefaultsKeys.localAgentModel)
        if arguments.contains("-APUITestFreshReader") {   // a Mac that never chose a reader or tagging mode
            for key in [DefaultsKeys.useAppleVision, DefaultsKeys.useLocalAgent, DefaultsKeys.useGateway,
                        DefaultsKeys.overrideBreakConnection, DefaultsKeys.segmentationChatGPTRoute,
                        DefaultsKeys.outputImageFile, DefaultsKeys.localAIWeightBudget, DefaultsKeys.localAIOmissions,
                        DefaultsKeys.selectedProvider, DefaultsKeys.gatewayManagedModel, DefaultsKeys.taggingModeRaw, DefaultsKeys.datingEnabled,
                        DefaultsKeys.visionUseLLMJudgment, DefaultsKeys.ocrPostCorrection,
                        DefaultsKeys.enableCollectionSegmentation, DefaultsKeys.reviewRotation, DefaultsKeys.rotationModeRaw] {
                defaults.removeObject(forKey: key)
            }
        }
        if arguments.contains("-APUITestOpenRouterImageCharge") {
            let listing = #"""
                {"data":[{"id":"test/vision-per-image","name":"Fixture Image Reader",
                "architecture":{"input_modalities":["image"],"output_modalities":["text"]},"pricing":{"image":"0.01"}}]}
                """#
            if let entries = OpenRouterListing.parse(Data(listing.utf8)),
               let data = try? JSONEncoder().encode(OpenRouterListing.Stored(entries: entries, fetched: Date())) {
                var domain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
                domain[OpenRouterListing.defaultsKey] = data
                defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
            }
        }
        // A test's Scanned PDFs setup must not reach the next test either; the relaunch check keeps it.
        if !arguments.contains("-APUITestKeepScannedPDF") {
            defaults.removeObject(forKey: DefaultsKeys.scannedPDFSettings)
        }
        ScannedPDFReaderFixture.active?.seed()
        // A test that picks Light or Dark must not leave the next test in that mode; the relaunch check keeps it.
        if !arguments.contains("-APUITestKeepAppearance") {
            defaults.removeObject(forKey: AppAppearance.defaultsKey)
        }
    }

    /// `-APUITestRangeOverride` (W46.settings-range-view): the scratch output folder's collection overrides the dating
    /// card with Gemini 3.8 Flash, which cannot run without a key, so the card is Custom and the settings sheet's range
    /// tab offers the app's own pick as the way back. Written by the sheet's own writer into the test's disposable
    /// output folder only.
    @MainActor static func installScratchCollectionSettings() {
        guard isActive, arguments.contains("-APUITestRangeOverride"), let folder = outputDirectory else { return }
        _ = SettingsSheetWriter(store: .shared, folder: folder)
            .set(SettingsSheetModel.overrideKey("dating"), .string("gemini3.8-flash-oneshot"), doc: nil)
    }

    /// The Tags window's subject list under `-APUITestTagLists`: a fresh throwaway suite each launch, never the app's
    /// own settings, so the test run on a Mac leaves its real list alone.
    nonisolated(unsafe) static let tagListsDefaults: UserDefaults? = {   // UserDefaults is thread-safe
        guard isActive, arguments.contains("-APUITestTagLists"), KeychainHelper.isHeadlessTestMode else { return nil }
        return UserDefaults(suiteName: ThrowawayDefaults.name("uitest-tag-lists"))
    }()

    /// `-APUITestTagLists` (W40.tag-window-processor): the Tags window's two lists seeded, and the test's scratch output
    /// folder made a Reader archive (its root marker), so the window's renames are recorded in its change log. Headless
    /// only: the suggestions are then the test's own file (`ARCHIVEPROC_TAGVOCAB_FILE`, else the scratch store), the
    /// subject list `tagListsDefaults`.
    @MainActor static func installScratchTagLists() {
        guard let defaults = tagListsDefaults else { return }
        defaults.set("Labor\nStrikes\nCivil Rights", forKey: DefaultsKeys.tagVocabulary)
        ProcessorTagVocabulary.shared.add(rawTags: ["Labor", "Environment", "Environtment"])
        ProcessorTagVocabulary.shared.flush()
        if let folder = outputDirectory {
            do { _ = try RootMarker.ensure(at: folder, kind: .reader, name: "Scratch archive") } catch {
                preconditionFailure("Could not mark the scratch output folder: \(error)")
            }
        }
    }

    /// A headless driver launch (`ARCHIVEPROC_HEADLESS=1`, the gate's recovery and retry-backend checks) must not
    /// restore the window state an earlier run saved. When that state names the main window, SwiftUI's restorer
    /// returns no window and AppKit then opens no default one, so `ContentView.onAppear` never runs and no driver
    /// starts: the gate hung on exactly that on 2026-10-30. The flag goes in the argument domain, which is volatile,
    /// so nothing is written to the app's defaults. Called from `App.init`, before AppKit restores anything.
    static func ignoreSavedWindowStateIfHeadless() {
        guard ProcessInfo.processInfo.environment["ARCHIVEPROC_HEADLESS"] != nil else { return }
        let defaults = UserDefaults.standard
        var domain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        domain["ApplePersistenceIgnoreState"] = true
        defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    private static func urlValue(after flag: String) -> URL? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    /// W44 Improve OCR: a scratch shared support folder, already connected, in its own defaults suite, so the dialog can
    /// run and accept in the VM without the folder panel. Never the real support folder or the app's own settings.
    static var improveOCRSupport: (folder: URL, defaults: UserDefaults)? {
        guard isActive, arguments.contains("-APUITestImproveOCRSupport"),
              let defaults = UserDefaults(suiteName: improveOCRSuite) else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-support-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return (folder, defaults)
    }

    /// One throwaway suite per launch, in a temporary folder rather than `~/Library/Preferences`
    /// (W52.suite-test-userdefaults-drivers); each launch connects its own scratch folder anyway.
    private static let improveOCRSuite = ThrowawayDefaults.name("uitest-improveocr")

    /// W44 Improve OCR: a stand-in reader for the VM journey, which returns a fixed transcription. Apple Vision fails
    /// inside the macOS 27.2 guest ("Foundation._GenericObjCError 0", measured 2026-11-12) while it reads the same
    /// page on the host (`ReOCRJobTestDriver` case 12), so the VM test covers the dialog's run, compare and accept.
    static var improveOCRFakeReader: Bool { isActive && arguments.contains("-APUITestImproveOCRFakeReader") }

    /// W44 Improve OCR: a scratch archive in this app's temporary directory (a Reader root marker and one Processor
    /// two-page file, image and text), so the dialog has a suite pair inside a root. Never a corpus file.
    private static func syntheticSuitePair(mixed: Bool) -> URL? {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-archive-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        let folder = root.appendingPathComponent("Box 1", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = RootMarker(guid: UUID(), name: "UI test archive", kind: .reader, createdAt: Date())
        guard let markerData = try? JSONEncoder().encode(marker),
              (try? markerData.write(to: root.appendingPathComponent(RootMarker.filename), options: .atomic)) != nil else { return nil }
        let image = NSImage(size: NSSize(width: 1200, height: 1600))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1200, height: 1600)).fill()
        "A TYPED LETTER OF 1952".draw(at: NSPoint(x: 80, y: 900), withAttributes: [
            .font: NSFont(name: "Courier", size: 64) ?? NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [:]) else { return nil }
        let jpg = root.appendingPathComponent("scan.jpg"), pdf = folder.appendingPathComponent("Letter 1952.pdf")
        let generator = PDFGenerator()
        let first = mixed ? root.appendingPathComponent("typed.pdf") : pdf
        do {
            try jpeg.write(to: jpg)
            try generator.generate(imageURL: jpg, result: OCRResult(text: "A typcd lettcr, l952", classification: nil,
                                   errorMessage: nil, errorCode: nil), model: LLMModel.appleVisionModels[0],
                                   outputURL: first, originalFileName: "scan.jpg", pageKind: .typewritten)
            if mixed {
                let second = root.appendingPathComponent("printed.pdf")
                try generator.generate(imageURL: jpg, result: OCRResult(text: "Second page", classification: nil,
                                       errorMessage: nil, errorCode: nil), model: LLMModel.appleVisionModels[0],
                                       outputURL: second, originalFileName: "scan.jpg", pageKind: .printed)
                try generator.mergeDocumentPDFs(sourcePDFs: [first, second], outputURL: pdf)
            }
        } catch { return nil }
        return pdf
    }

    /// The app sandbox cannot read a temporary file owned by the separate XCUITest runner. Build the
    /// two-page input in this app's own temporary directory, then feed it through OCRView's normal URL
    /// admission path. This runs only under the explicit DEBUG test switch and never touches a corpus.
    private static func syntheticMultiPagePDF() -> URL? {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-uitest-two-page.pdf")
        let document = PDFDocument()
        for pageIndex in 1...2 {
            let image = NSImage(size: NSSize(width: 180, height: 240))
            image.lockFocus()
            NSColor.white.setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 180, height: 240)).fill()
            NSColor.black.setFill()
            "Scratch page \(pageIndex)".draw(at: NSPoint(x: 20, y: 110), withAttributes: [
                .font: NSFont.systemFont(ofSize: 18),
                .foregroundColor: NSColor.black
            ])
            image.unlockFocus()
            guard let page = PDFPage(image: image) else { return nil }
            document.insert(page, at: document.pageCount)
        }
        guard let data = document.dataRepresentation() else { return nil }
        do {
            try data.write(to: output, options: .atomic)
            return output
        } catch {
            return nil
        }
    }
}
#endif
