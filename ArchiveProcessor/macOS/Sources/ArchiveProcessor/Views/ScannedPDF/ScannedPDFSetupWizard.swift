import AppKit
import ProcessorCore
import SwiftUI
import VisionOCRKit

/// Scanned PDFs mode's three-step setup (W52.proc-pdf-settings-wizard): the reader, then where the results go and in what
/// form, then file size and the extras. It edits a copy of `ScannedPDFSettings` and saves it only on Done, so Cancel
/// leaves the saved choices as they were. Nothing here touches Archival Photos' settings. Shown on first use of the mode
/// and again from its Setup… button (W52.proc-pdf-ui).
struct ScannedPDFSetupWizard: View {
    enum Step: Int, CaseIterable {
        case reader, destination, sizeAndExtras

        var title: String {
            switch self {
            case .reader: return "Choose a reader"
            case .destination: return "Where results go"
            case .sizeAndExtras: return "File size and extras"
            }
        }
    }

    /// Called with the saved settings on Done, or nil on Cancel.
    let onFinish: (ScannedPDFSettings?) -> Void
    private let defaults: UserDefaults
    @State private var draft: ScannedPDFSettings
    @State private var step: Step = .reader
    @State private var presetNote: String?
    @State private var keyed: Set<LLMProvider> = []
    @State private var showsMore = false
    @State private var folderError: String?
    // Read so the Reader menu follows a model download, a key, the gateway or the agent set up in Settings meanwhile.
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

    init(initial: ScannedPDFSettings, defaults: UserDefaults = .standard,
         onFinish: @escaping (ScannedPDFSettings?) -> Void) {
        self.onFinish = onFinish
        self.defaults = defaults
        _draft = State(initialValue: initial)
        _showsMore = State(initialValue: initial.preserveAnnotations || initial.linkPrintedNotes
                           || initial.linkPrintedNavigation || initial.splitFacingSpreads)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Set up Scanned PDFs").font(.title3.bold())
                Text("Step \(step.rawValue + 1) of \(Step.allCases.count) — \(step.title)")
                    .accessibilityIdentifier("ap.scannedPDF.wizard.step")
            }
            Form {
                switch step {
                case .reader: readerStep
                case .destination: destinationStep
                case .sizeAndExtras: sizeStep
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 300, idealHeight: 440)
            HStack {
                Button("Cancel", role: .cancel) { onFinish(nil) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("ap.scannedPDF.wizard.cancel")
                Spacer()
                if step != .reader {
                    Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? .reader }
                        .accessibilityIdentifier("ap.scannedPDF.wizard.back")
                }
                if let next = Step(rawValue: step.rawValue + 1) {
                    Button("Continue") { step = next }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canLeave(step))
                        .accessibilityIdentifier("ap.scannedPDF.wizard.next")
                } else {
                    Button("Done") { finish() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.done")
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .accessibilityElement(children: .contain)   // so the id names the sheet without replacing its controls' own
        .accessibilityIdentifier("ap.scannedPDF.wizard")
        .onAppear { keyed = ScannedPDFReaderSection.keyedProviders() }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in
            keyed = ScannedPDFReaderSection.keyedProviders()
        }
    }

    /// A step's choices are complete: a reader this Mac offers, and a folder when results do not go beside the originals.
    private func canLeave(_ step: Step) -> Bool {
        switch step {
        case .reader: return readerOffered
        case .destination: return draft.besideOriginal || draft.outputFolderBookmark != nil
        case .sizeAndExtras: return true
        }
    }

    private func finish() {
        draft.hasCompletedSetup = true
        ScannedPDFSettingsStore.save(draft, to: defaults)
        onFinish(draft)
    }

    // MARK: Step 1 — the reader

    private var readerSections: [ScannedPDFReaderSection] {
        _ = (gatewayBaseURL, gatewayModelID, gatewayLocalModel, gatewayDisplayName, localAgentTool, offerExperimental,
             customModels.allCustomModels, openRouterListingData)
        return ScannedPDFReaderSection.available(current: draft.readerTag, keyed: keyed, defaults: defaults)
    }

    private var readerOffered: Bool { ScannedPDFReaderSection.offers(draft.readerTag, in: readerSections) }

    private var readerStep: some View {
        Section {
            Picker("Reader", selection: $draft.readerTag) {
                ForEach(readerSections) { section in
                    Section(section.title) {
                        ForEach(section.options) { Text($0.label).tag($0.tag).selectionDisabled(section.grayed) }
                    }
                }
            }
            .accessibilityIdentifier("ap.scannedPDF.wizard.reader")
            Text(readerNote)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ap.scannedPDF.wizard.readerNote")
        } footer: {
            Text("This choice is for scanned PDFs only; photographs keep the reader chosen in Settings. Saved keys, the subscription sign-in and downloaded models are shared.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var readerNote: String {
        guard readerOffered else {
            if ScannedPDFReaderSection.grayedOffMac(draft.readerTag, in: readerSections) {
                return "Keep pages on this Mac is on in Settings › General, so this reader, which sends pages away, is off. "
                    + "Choose a reader on this Mac, or turn that setting off."
            }
            return "This reader is not available on this Mac now. Choose another, or set it up in Settings first."
        }
        switch draft.reader {
        case .appleVision, .onDevice:
            return "Reads every page on this Mac, with no key and no charge."
        case .managed:
            return "Read on this Mac by the app itself, one page at a time, with no key and no charge."
        case .localAgent:
            return "Pages go to the command-line agent on its own sign-in. Set it up or check it in Settings › Subscriptions."
        case .gateway:
            return "Pages go to the gateway set up in Settings › Advanced."
        case .direct(let p, let id):
            if p == .openrouter, let model = p.models.first(where: { $0.id == id }) {
                return OpenRouterRoute.forModel(model.id)?.settingsNote ?? OpenRouterRoute.unmeasuredNote(model)
            }
            return "Pages go to \(p.rawValue) with your saved key, and each page is charged."
        case nil:
            return "Choose a reader this Mac offers."
        }
    }

    // MARK: Step 2 — destination and format

    private var destinationStep: some View {
        Group {
            Section {
                Picker("Make", selection: $draft.outputMode) {
                    ForEach(ScannedPDFSettings.OutputMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("ap.scannedPDF.wizard.output")
                Text(draft.outputMode == .searchablePDF
                     ? "A copy of each PDF you can search and select text in. The original is never changed."
                     : "The text of each PDF in a separate file. The original is never changed.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                if draft.outputMode == .extractText {
                    Picker("Text file", selection: $draft.textFormat) {
                        Text("Plain text (.txt)").tag(Prefs.TextFormat.text)
                        Text("JSON (.json)").tag(Prefs.TextFormat.json)
                        Text("JSON Lines (.jsonl)").tag(Prefs.TextFormat.jsonl)
                    }
                    .accessibilityIdentifier("ap.scannedPDF.wizard.textFormat")
                }
            }
            Section {
                Toggle("Save beside each original", isOn: $draft.besideOriginal)
                    .accessibilityIdentifier("ap.scannedPDF.wizard.besideOriginal")
                if !draft.besideOriginal, let folderError {
                    Text(folderError).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.folderError")
                }
                if !draft.besideOriginal {
                    HStack {
                        Text(draft.outputFolderPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen")
                            .lineLimit(1).truncationMode(.middle)
                            .accessibilityIdentifier("ap.scannedPDF.wizard.folderPath")
                        Spacer()
                        Button("Choose Folder…") { chooseFolder() }
                            .accessibilityIdentifier("ap.scannedPDF.wizard.chooseFolder")
                    }
                }
                Toggle("Open the folder when done", isOn: $draft.openWhenDone)
                    .accessibilityIdentifier("ap.scannedPDF.wizard.openWhenDone")
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder for the finished files."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            draft.outputFolderBookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                              relativeTo: nil)
            draft.outputFolderPath = url.path
            folderError = nil
        } catch {
            folderError = "The app could not keep access to “\(url.lastPathComponent)”. Choose another folder, or save beside each original."
        }
    }

    // MARK: Step 3 — file size and extras

    private var sizeStep: some View {
        Group {
            // Only the options the run uses (S-342): Extract text writes no PDF, and only the built-in reader uses
            // spelling and context.
            if !draft.offeredPresets.isEmpty {
                Section {
                    HStack {
                        ForEach(draft.offeredPresets) { preset in
                            Button(preset.label) {
                                let changed = draft.apply(preset)
                                presetNote = preset.summary(afterChanging: changed)
                            }
                            .help(preset.blurb)
                            .accessibilityIdentifier("ap.scannedPDF.wizard.preset.\(preset.rawValue)")
                        }
                    }
                    if let presetNote {
                        Text(presetNote).font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ap.scannedPDF.wizard.presetNote")
                    }
                } header: {
                    Text("Start from the kind of material")
                }
            }
            Section {
                if draft.writesPDF {
                    Toggle("Make text pages smaller", isOn: $draft.useJBIG2)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.useJBIG2")
                    Picker("Photo detail", selection: $draft.photoDetail) {
                        ForEach(Prefs.PhotoDetail.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("ap.scannedPDF.wizard.photoDetail")
                    Picker("Page appearance", selection: $draft.rebuildMode) {
                        ForEach(Flattener.Mode.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("ap.scannedPDF.wizard.rebuildMode")
                    Text(draft.rebuildMode.blurb).font(.caption)
                    Toggle("Replace old selectable text", isOn: $draft.rebuildImages)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.rebuildImages")
                }
                Toggle("Ask first if a PDF already has selectable text", isOn: $draft.warnDigitalText)
                    .accessibilityIdentifier("ap.scannedPDF.wizard.warnDigitalText")
                if draft.writesPDF {
                    Toggle("Find words broken across two lines", isOn: $draft.joinHyphenated)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.joinHyphenated")
                }
                if draft.readsAnyPageBuiltIn {
                    Toggle("Use spelling and context to help", isOn: $draft.languageCorrection)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.languageCorrection")
                }
            }
            Section {
                // The app's own disclosure (a chevron button), as in Settings: reachable by keyboard and by the UI suite.
                FormDisclosure(title: "More options", identifier: "ap.scannedPDF.wizard.moreOptions", isExpanded: $showsMore) {
                    if draft.writesPDF {
                        Toggle("Keep highlights and notes", isOn: $draft.preserveAnnotations)
                            .accessibilityIdentifier("ap.scannedPDF.wizard.preserveAnnotations")
                        Toggle("Link printed footnotes and endnotes", isOn: $draft.linkPrintedNotes)
                            .accessibilityIdentifier("ap.scannedPDF.wizard.linkPrintedNotes")
                        Toggle("Link printed contents and indexes", isOn: $draft.linkPrintedNavigation)
                            .accessibilityIdentifier("ap.scannedPDF.wizard.linkPrintedNavigation")
                    }
                    Toggle("Split facing-page spreads", isOn: $draft.splitFacingSpreads)
                        .accessibilityIdentifier("ap.scannedPDF.wizard.splitFacingSpreads")
                    if draft.splitFacingSpreads {
                        Picker("Page order", selection: $draft.facingSpreadOrder) {
                            ForEach(FacingSpread.Order.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("ap.scannedPDF.wizard.facingSpreadOrder")
                    }
                }
            }
        }
    }
}
