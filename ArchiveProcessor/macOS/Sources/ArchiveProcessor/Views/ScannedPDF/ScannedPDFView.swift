import AppKit
import PDFKit
import ProcessorCore
import SwiftUI
import UniformTypeIdentifiers
import VisionOCRKit

/// Scanned PDFs mode workspace (W52.proc-pdf-ui; plan `execution-plans/scanned-pdf-mode.md` §4 Stage 6).
/// Calm, progressive-disclosure workspace for books, articles, and pre-compressed PDFs headed for Zotero or a general
/// PDF reader. Carries zero archival-photo chrome (no tagging, segmentation, box/folder labels, preservation copy, or
/// archival review sheets).
struct ScannedPDFView: View {
    @ObservedObject var processor: ScannedPDFProcessor
    @Binding var settings: ScannedPDFSettings
    let isActive: Bool
    let onOpenSetup: () -> Void
    /// Asked to bring this mode on screen when a run needs an answer while Archival Photos is shown.
    var onNeedsAttention: @MainActor () -> Void = {}

    @State private var keyed: Set<LLMProvider> = []
    @State private var isDropTargeted = false
    @State private var showsOptions = false
    @State private var folderError: String?
    @State private var unfinishedRuns: [ScannedPDFCheckpointStore.Summary] = []
    @State private var dismissedUnfinished = false
    @State private var dismissedIgnored = false
    @State private var lockedJobIDs: Set<UUID> = []
    /// Each listed file is opened once to see whether it is locked, not again on every add or removal (S-345).
    @State private var lockInspection = ScannedPDFLockInspection()

    // Interactive run prompts (contextual sheets only when needed).
    @StateObject private var digitalTextPrompt =
        ScannedPDFPromptSlot<ScannedPDFJob, ScannedPDFProcessor.DigitalTextChoice>(fallback: .skip)
    @StateObject private var spreadPrompt =
        ScannedPDFPromptSlot<FacingSpreadProposal, FacingSpreadProposal.Choice>(fallback: .keepWhole)
    @StateObject private var attentionGate = ScannedPDFAttentionGate()

    // Observed so the reader summary updates if the user installs a model or changes Settings meanwhile.
    @ObservedObject private var managedOCR = ManagedLocalOCR.shared
    @ObservedObject private var customModels = CustomModelStore.shared
    // Read so the Reader menu grays readers that send pages away while "Keep pages on this Mac" is on (S-343).
    @ObservedObject private var settingsLayers = SettingsLayerStore.shared
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL = ""
    @AppStorage(DefaultsKeys.gatewayModelID) private var gatewayModelID = ""
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalModel = false
    @AppStorage(DefaultsKeys.gatewayDisplayName) private var gatewayDisplayName = ""
    @AppStorage(OpenRouterListing.defaultsKey) private var openRouterListingData: Data?
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentTool: LocalAgentTool = .claude
    @AppStorage(DefaultsKeys.offerExperimentalRoutes) private var offerExperimental = false

    private var readerSections: [ScannedPDFReaderSection] {
        _ = (gatewayBaseURL, gatewayModelID, gatewayLocalModel, gatewayDisplayName, localAgentTool, offerExperimental,
             customModels.allCustomModels, openRouterListingData)
        return ScannedPDFReaderSection.available(current: settings.readerTag, keyed: keyed)
    }

    private var readerOffered: Bool {
        ScannedPDFReaderSection.offers(settings.readerTag, in: readerSections)
    }

    /// The same availability check drives the warning, Start (including the menu command), and Retry Failed.
    private var readerWarning: String? {
        let sections = readerSections
        if !ScannedPDFReaderSection.offers(settings.readerTag, in: sections) {
            return ScannedPDFReaderSection.grayedOffMac(settings.readerTag, in: sections)
                ? "Keep pages on this Mac is on: choose a reader on this Mac in Setup…"
                : "Choose an available reader in Setup…"
        }
        let unavailableOverrides = settings.activePageKindReaderTags.values.filter {
            !ScannedPDFReaderSection.offers($0, in: sections)
        }
        guard !unavailableOverrides.isEmpty else { return nil }
        if unavailableOverrides.allSatisfy({ ScannedPDFReaderSection.grayedOffMac($0, in: sections) }) {
            return "Keep pages on this Mac is on: choose readers on this Mac in Options › Reader by page kind."
        }
        return "Choose an available reader in Options › Reader by page kind."
    }

    private var readerLabel: String {
        for section in readerSections {
            if let option = section.options.first(where: { $0.tag == settings.readerTag }) {
                return option.label
            }
        }
        return "Choose a reader"
    }

    private var hasQueuedJobs: Bool {
        processor.jobs.contains { $0.status == .queued }
    }

    private var hasValidDestination: Bool {
        settings.besideOriginal || settings.outputFolderBookmark != nil
    }

    private var canStart: Bool {
        !processor.isRunning && hasQueuedJobs && hasValidDestination && readerWarning == nil
    }

    var body: some View {
        answeringMenuCommands(modeContent)
    }

    /// The Processing and File menus act on this mode while it is shown (S-340), each only when its button here is on
    /// screen and enabled, with no sheet over it, as in Process Files (W40.fix-suite-shortcuts). Apart from `modeContent`
    /// so the type checker takes the two chains one at a time.
    private func answeringMenuCommands(_ content: some View) -> some View {
        content
        .onReceive(NotificationCenter.default.publisher(for: .startProcessingRequested)) { _ in
            guard isActive, !TextEditingGuard.isEditingText, !SheetGuard.sheetIsUp, canStart else { return }
            processor.start(settings: settings)
        }
        .onReceive(NotificationCenter.default.publisher(for: .stopProcessingRequested)) { _ in
            guard isActive, !TextEditingGuard.isEditingText, !SheetGuard.sheetIsUp, processor.isRunning else { return }
            processor.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .addFilesRequested)) { _ in
            guard isActive, !SheetGuard.sheetIsUp, !processor.isRunning else { return }
            chooseFiles()
        }
        .onReceive(NotificationCenter.default.publisher(for: .chooseOutputFolderRequested)) { _ in
            guard isActive, !SheetGuard.sheetIsUp, !processor.isRunning, !settings.besideOriginal else { return }
            chooseOutputFolder()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAdvisorRequested)) { _ in
            guard isActive, !SheetGuard.sheetIsUp, !processor.isRunning else { return }
            onOpenSetup()
        }
        // W49.proc-s340-residuals: if a run question was asked while an Archival Photos sheet or modal panel was up,
        // retry bringing Scanned PDFs forward once that sheet ends (or this window becomes key again).
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { note in
            guard attentionGate.matchesNotificationWindow(note.object as? NSWindow) else { return }
            scheduleAttentionRetry()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard attentionGate.matchesNotificationWindow(note.object as? NSWindow) else { return }
            scheduleAttentionRetry()
        }
    }

    private var modeContent: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()
            destinationBar
            Divider()

            if !unfinishedRuns.isEmpty && !dismissedUnfinished && !processor.isRunning {
                unfinishedBanner
                Divider()
            }

            if !processor.ignored.isEmpty && !dismissedIgnored {
                ignoredNotice
                Divider()
            }

            if processor.jobs.isEmpty {
                emptyDropZone
            } else {
                fileListArea
            }

            Divider()
            bottomActionBar
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.scannedPDF.view")
        .background(ScannedPDFHostWindowReader { window in attentionGate.hostWindow = window })
        .onAppear {
            keyed = ScannedPDFReaderSection.keyedProviders()
            attentionGate.setActive(isActive)
            wireCallbacks()
            refreshUnfinished()
        }
        .onDisappear {
            // The window is closing and takes this list with it: stop the run rather than leave it waiting on a
            // prompt nobody can answer (S-337).
            processor.cancel()
            digitalTextPrompt.cancel()
            spreadPrompt.cancel()
            attentionGate.clear()
        }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in
            keyed = ScannedPDFReaderSection.keyedProviders()
        }
        .onChange(of: settings) { _, updated in
            ScannedPDFSettingsStore.save(updated)
        }
        .onChange(of: isActive) { _, active in
            attentionGate.setActive(active)
            if active {
                keyed = ScannedPDFReaderSection.keyedProviders()
                refreshUnfinished()
            }
        }
        .onChange(of: processor.isRunning) { _, running in
            if !running { refreshUnfinished() }
        }
        .onChange(of: processor.jobs.map(\.id)) { _, _ in
            inspectLockedJobs()
        }
        .onChange(of: processor.ignored) { _, ignored in
            if !ignored.isEmpty { dismissedIgnored = false }
        }
        // Presented only while this mode is on screen (S-341): hidden, the question waits, and leaving this mode with it
        // up does not answer it; it comes back on return. Only a choice, or the sheet's own Escape, answers it.
        .sheet(item: shownWhileActive($digitalTextPrompt.item), onDismiss: {
            if digitalTextPrompt.item == nil { digitalTextPrompt.didDismiss() }
        }) { job in
            digitalTextSheet(for: job)
        }
        .sheet(item: shownWhileActive($spreadPrompt.item), onDismiss: {
            if spreadPrompt.item == nil { spreadPrompt.didDismiss() }
        }) { proposal in
            FacingSpreadReviewView(proposal: proposal) { choice in
                spreadPrompt.choose(choice)
            }
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("Reader:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(readerLabel)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(readerOffered ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.orange))
                    .accessibilityIdentifier("ap.scannedPDF.readerSummary")
                Button("Setup…", action: onOpenSetup)
                    .disabled(processor.isRunning)
                    .accessibilityIdentifier("ap.scannedPDF.setupButton")
            }

            Spacer(minLength: 12)

            Picker("", selection: $settings.outputMode) {
                ForEach(ScannedPDFSettings.OutputMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 230)
            .disabled(processor.isRunning)
            .accessibilityIdentifier("ap.scannedPDF.outputMode")

            if settings.outputMode == .extractText {
                Picker("", selection: $settings.textFormat) {
                    Text(".txt").tag(Prefs.TextFormat.text)
                    Text(".json").tag(Prefs.TextFormat.json)
                    Text(".jsonl").tag(Prefs.TextFormat.jsonl)
                }
                .labelsHidden()
                .frame(width: 82)
                .disabled(processor.isRunning)
                .accessibilityIdentifier("ap.scannedPDF.textFormat")
            }

            Button {
                showsOptions.toggle()
            } label: {
                Label("Options", systemImage: "slider.horizontal.3")
            }
            .disabled(processor.isRunning)
            .accessibilityIdentifier("ap.scannedPDF.optionsButton")
            .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
                ScannedPDFOptionsPopover(settings: $settings, isRunning: processor.isRunning,
                                         readerSections: readerSections)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Destination Bar

    private var destinationBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Toggle("Save beside each original", isOn: $settings.besideOriginal)
                    .disabled(processor.isRunning)
                    .accessibilityIdentifier("ap.scannedPDF.besideOriginal")

                if !settings.besideOriginal {
                    Text(settings.outputFolderPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen")
                        .font(.callout)
                        .foregroundStyle(settings.outputFolderBookmark == nil ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("ap.scannedPDF.folderPath")
                    Button("Choose Folder…") { chooseOutputFolder() }
                        .disabled(processor.isRunning)
                        .accessibilityIdentifier("ap.scannedPDF.chooseFolder")
                }

                Spacer(minLength: 8)

                Toggle("Open folder when done", isOn: $settings.openWhenDone)
                    .disabled(processor.isRunning)
                    .accessibilityIdentifier("ap.scannedPDF.openWhenDone")
            }
            if !settings.besideOriginal, let folderError {
                Text(folderError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    // MARK: - Contextual Banners

    private var unfinishedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle")
                .foregroundStyle(Color.accentColor)
            Text(unfinishedSummaryText)
                .font(.callout)
                .lineLimit(2)
            Spacer()
            Button("Resume unfinished…") { resumeUnfinishedRuns() }
                .accessibilityIdentifier("ap.scannedPDF.resumeButton")
            Button {
                dismissedUnfinished = true
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss unfinished notice")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.scannedPDF.resumeBanner")
    }

    private var unfinishedSummaryText: String {
        if unfinishedRuns.count == 1, let first = unfinishedRuns.first {
            return "Unfinished run: \(first.source.lastPathComponent) (\(first.pagesRead) of \(first.pageCount) pages read)."
        }
        return "\(unfinishedRuns.count) unfinished PDF runs can pick up where they stopped."
    }

    private var ignoredNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(ignoredSummaryText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            Button {
                dismissedIgnored = true
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss ignored files notice")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.scannedPDF.ignoredNotice")
    }

    private var ignoredSummaryText: String {
        let names = processor.ignored.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
        let extra = processor.ignored.count > 3 ? " and \(processor.ignored.count - 3) more" : ""
        let noun = processor.ignored.count == 1 ? "non-PDF file" : "non-PDF files"
        return "Ignored \(processor.ignored.count) \(noun): \(names)\(extra)."
    }

    // MARK: - Drop Zone & File List

    private var emptyDropZone: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "doc.text.viewfinder")
                .font(.system(size: 40))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            Text("Drop scanned PDFs or folders here")
                .font(.title3.weight(.medium))
            Text("Creates searchable PDFs or extracted text. Original files are never changed.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Choose Files…") { chooseFiles() }
                .controlSize(.large)
                .accessibilityIdentifier("ap.scannedPDF.chooseFiles")
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [6, 4])
                )
                .padding(16)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.scannedPDF.dropZone")
    }

    private var fileListArea: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(processor.jobs.count == 1 ? "1 PDF" : "\(processor.jobs.count) PDFs")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ap.scannedPDF.fileCount")
                Spacer()
                Button("Add…") { chooseFiles() }
                    .disabled(processor.isRunning)
                    .accessibilityIdentifier("ap.scannedPDF.addFiles")
                Button("Clear List") {
                    processor.clear()
                    lockedJobIDs = []
                }
                .disabled(processor.isRunning)
                .accessibilityIdentifier("ap.scannedPDF.clearList")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(processor.jobs) { job in
                        ScannedPDFJobRow(
                            job: job,
                            isLocked: lockedJobIDs.contains(job.id),
                            isRunning: processor.isRunning,
                            initialPassword: processor.password(for: job.id) ?? "",
                            onPasswordCommit: { processor.setPassword($0, for: job.id) },
                            onRemove: {
                                processor.remove([job.id])
                                lockedJobIDs.remove(job.id)
                            },
                            onReveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
                        )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        }
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        let warning = readerWarning
        return HStack(spacing: 12) {
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !hasValidDestination {
                Label("Choose an output folder or save beside each original.", systemImage: "folder.badge.questionmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let progressSummary {
                Text(progressSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if processor.hasRetryable {
                Button("Retry Failed") {
                    processor.retryFailed(settings: settings)
                }
                .disabled(!hasValidDestination || warning != nil)
                .accessibilityIdentifier("ap.scannedPDF.retryFailed")
            }

            if processor.isRunning {
                Button("Cancel", role: .cancel) {
                    processor.cancel()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("ap.scannedPDF.cancel")
            } else {
                Button("Start") {
                    processor.start(settings: settings)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canStart)
                .accessibilityIdentifier("ap.scannedPDF.start")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var progressSummary: String? {
        guard !processor.jobs.isEmpty else { return nil }
        let done = processor.jobs.filter { $0.status == .succeeded }.count
        let failed = processor.jobs.filter { $0.status == .failed }.count
        if processor.isRunning {
            return "\(done) of \(processor.jobs.count) finished"
        }
        if done > 0 || failed > 0 {
            var parts: [String] = []
            if done > 0 { parts.append("\(done) finished") }
            if failed > 0 { parts.append("\(failed) failed") }
            return parts.joined(separator: " · ")
        }
        return nil
    }

    // MARK: - Interactive Sheets

    private func digitalTextSheet(for job: ScannedPDFJob) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("This PDF already has selectable text")
                .font(.headline)
            Text("“\(job.source.lastPathComponent)” already contains embedded text. Process it anyway, or skip it?")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Skip All") { resolveDigitalText(.skipAll) }
                Button("Process All") { resolveDigitalText(.proceedAll) }
                Spacer()
                Button("Skip") { resolveDigitalText(.skip) }
                    .keyboardShortcut(.cancelAction)
                Button("Process") { resolveDigitalText(.proceed) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    /// `item` while this mode is on screen, else nil; a nil set (the sheet's Escape) still reaches `item`.
    private func shownWhileActive<Item>(_ item: Binding<Item?>) -> Binding<Item?> {
        // Hidden, a nil written back as SwiftUI closes the sheet is not the user's Escape, so it does not reach `item`.
        Binding(get: { isActive ? item.wrappedValue : nil }, set: { if isActive || $0 != nil { item.wrappedValue = $0 } })
    }

    private func resolveDigitalText(_ choice: ScannedPDFProcessor.DigitalTextChoice) {
        digitalTextPrompt.choose(choice)
    }

    // MARK: - Actions & Callbacks

    private func scheduleAttentionRetry() {
        let attentionGate = attentionGate
        let processor = processor
        let digitalTextPrompt = digitalTextPrompt
        let spreadPrompt = spreadPrompt
        let onNeedsAttention = onNeedsAttention
        attentionGate.scheduleRetry(
            sheetIsUp: { attentionGate.isHostWindowBlocked(fallbackSheetIsUp: SheetGuard.sheetIsUp) },
            hasWaitingPrompt: { processor.isRunning && (digitalTextPrompt.isWaiting || spreadPrompt.isWaiting) },
            activate: onNeedsAttention
        )
    }

    private func wireCallbacks() {
        let digitalTextPrompt = digitalTextPrompt
        let spreadPrompt = spreadPrompt
        let attentionGate = attentionGate
        let onNeedsAttention = onNeedsAttention
        processor.digitalTextPrompt = { job in
            attentionGate.requestAttention(
                sheetIsUp: attentionGate.isHostWindowBlocked(fallbackSheetIsUp: SheetGuard.sheetIsUp),
                activate: onNeedsAttention
            )
            return await digitalTextPrompt.ask(job)
        }
        processor.spreadReview = { job, plan in
            var approved = Set<Int>()
            let password = processor.password(for: job.id)
            for spread in plan.spreads {
                if Task.isCancelled { break }
                let source = job.source
                let pageIndex = spread.sourcePageIndex
                let image = try? await ScannedPDFEngine.blocking {
                    ScannedPDFSpreads.preview(in: source, password: password, pageIndex: pageIndex)
                }
                guard let image else { continue }
                let proposal = FacingSpreadProposal(
                    name: "\(job.source.lastPathComponent) — page \(pageIndex + 1)",
                    image: image,
                    crop: spread.crop,
                    isPDFPage: true
                )
                attentionGate.requestAttention(
                    sheetIsUp: attentionGate.isHostWindowBlocked(fallbackSheetIsUp: SheetGuard.sheetIsUp),
                    activate: onNeedsAttention
                )
                let choice = await spreadPrompt.ask(proposal)
                if Task.isCancelled { break }
                if choice == .split {
                    approved.insert(pageIndex)
                }
            }
            return approved
        }
    }

    private func chooseFiles() {
        guard !processor.isRunning else { return }
#if DEBUG
        if let samples = ProcessorUITestConfiguration.scannedPDFSampleURLs {
            processor.add(samples)
            return
        }
#endif
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf, .folder]
        panel.prompt = "Add"
        panel.message = "Choose scanned PDFs or folders of PDFs."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await processor.addCollecting(urls) }
    }

    private func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder for the finished files."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            settings.outputFolderBookmark = try url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            settings.outputFolderPath = url.path
            folderError = nil
        } catch {
            folderError = "The app could not keep access to “\(url.lastPathComponent)”. Choose another folder, or save beside each original."
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !processor.isRunning else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                await processor.addCollecting(urls)
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    cont.resume(returning: url)
                } else if let url = item as? URL {
                    cont.resume(returning: url)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func refreshUnfinished() {
        Task {
            let found = await processor.unfinishedRuns()
            let existing = found.filter { FileManager.default.fileExists(atPath: $0.source.path) }
            unfinishedRuns = existing
            if existing.isEmpty { dismissedUnfinished = false }
        }
    }

    private func resumeUnfinishedRuns() {
        let urls = unfinishedRuns.map(\.source).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else {
            refreshUnfinished()
            return
        }
        // A file still in the list as cancelled, failed or skipped is queued again (S-338, S-369). If the run cannot
        // start, the notice stays and the bar below says why (no reader or no output folder).
        Task {
            guard await processor.resumeCollecting(urls), canStart else { return }
            dismissedUnfinished = true
            processor.start(settings: settings)
        }
    }

    private func inspectLockedJobs() {
        let toCheck = lockInspection.pending(processor.jobs.map { ($0.id, $0.source) })
        guard !toCheck.isEmpty else { return }
        Task {
            let newlyLocked: Set<UUID> = (try? await ScannedPDFEngine.blocking {
                var locked = Set<UUID>()
                for (id, url) in toCheck {
                    if let doc = PDFDocument(url: url), doc.isLocked {
                        locked.insert(id)
                    }
                }
                return locked
            }) ?? []
            if !newlyLocked.isEmpty {
                lockedJobIDs.formUnion(newlyLocked)
            }
        }
    }
}

/// Captures the hosting `NSWindow` so `ScannedPDFAttentionGate` checks this window's own sheet state and ignores
/// sheet/key notifications from secondary windows (Settings, Tools, Tags, etc.).
private struct ScannedPDFHostWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window { onWindow(window) }
    }
}
