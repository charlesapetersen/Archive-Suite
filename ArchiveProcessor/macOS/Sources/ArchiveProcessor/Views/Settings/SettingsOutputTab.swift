import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArchiveCore
import ProcessorCore

/// Settings › Output (W49.proc-settings-redesign-core, §5.2): preservation copies, the PDF's form and sizes, the
/// separate image, straightening and rotation, skipping processed files, Finder colours and the subject vocabulary.
struct SettingsOutputTab: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalServer = false
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL = ""
    private var gatewayReadsOnThisMac: Bool {
        ManagedOCRModel(rawValue: gatewayManagedModel) != nil
            || GatewayConfig.customReadsOnThisMac(localModel: gatewayLocalServer, baseURL: gatewayBaseURL)
    }
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.preOCRedInput) private var preOCRedInput = false
    @AppStorage(DefaultsKeys.skipAlreadyProcessed) private var skipAlreadyProcessed = false
    @AppStorage(DefaultsKeys.outputImageFile) private var outputImageFile = true
    @AppStorage(DefaultsKeys.pdfImageSizeMB) private var pdfImageSizeMB: Double = SessionProcessingConfig.defaultPDFImageMB
    @AppStorage(DefaultsKeys.exportedImageSizeMB) private var exportedImageSizeMB: Double = 3.0
    @AppStorage(DefaultsKeys.textColumns) private var textColumns: Int = 1
    @AppStorage(DefaultsKeys.rotationModeRaw) private var rotationModeRaw: String = RotationMode.standard.rawValue
    @AppStorage(DefaultsKeys.reviewRotation) private var rotationReviewRaw = ""
    @AppStorage(DefaultsKeys.itemTypeColourBox) private var itemTypeColourBox: Int = 0
    @AppStorage(DefaultsKeys.itemTypeColourFolder) private var itemTypeColourFolder: Int = 0
    @AppStorage(DefaultsKeys.tagVocabulary) private var tagVocabulary: String = ""
    @State private var editingVocabulary = false
    @Environment(\.openWindow) private var openWindow

    private typealias SizingBounds = SessionProcessingConfig.Bounds
    private var rotationMode: RotationMode { RotationMode(rawValue: rotationModeRaw) ?? .standard }

    private var hasMeasuredRotation: Bool {
        guard !useAppleVision, !useGateway || GatewayConfig.fromDefaults() != nil else { return false }
        return LLMRotationDetector.hasMeasuredRoute(provider: selectedProvider, usesGateway: useGateway,
                                                    usesLocalAgent: useLocalAgent, gatewayIsLocal: gatewayReadsOnThisMac)
    }

    /// A direct Gemini, Claude or OpenAI key: rotation calls ask the run's own OCR model (owner, 2026-11-24).
    private var asksOCRModelForRotation: Bool {
        !useAppleVision && !useGateway && !useLocalAgent && [.gemini, .anthropic, .openai].contains(selectedProvider)
    }

    var body: some View {
        Form {
            preservationSection
            orientationSection
            filingSection
        }
        .formStyle(.grouped)
        // W16.cfg6-fu3: write back exactly what a run would read, so a typed 500 snaps to the 20 a run uses.
        .onAppear { SessionProcessingConfig.normalizeSizingDefaults() }
        .onChange(of: pdfImageSizeMB) { _, _ in SessionProcessingConfig.normalizeSizingDefaults() }
        .onChange(of: exportedImageSizeMB) { _, _ in SessionProcessingConfig.normalizeSizingDefaults() }
        .sheet(isPresented: $editingVocabulary) {
            TagVocabularySheet(vocabulary: $tagVocabulary,
                               onOpenTagsWindow: {
                                   editingVocabulary = false
                                   openWindow(id: ProcessorTagsWindow.id)
                               }) { editingVocabulary = false }
        }
    }

    // MARK: Preservation and PDF

    private var searchable: [String] { scope.resolve(.searchableFor).value.strings ?? [] }

    private enum PDFForm: Hashable { case imageAndText, searchable, custom }

    private var pdfForm: Binding<PDFForm> {
        Binding(get: {
            let entries = searchable
            if entries.isEmpty { return .imageAndText }
            return entries == SettingsAdvanced.searchableEverywhere ? .searchable : .custom
        }, set: { form in
            switch form {
            case .imageAndText: scope.set(.searchableFor, .strings([]))
            case .searchable: scope.set(.searchableFor, .strings(SettingsAdvanced.searchableEverywhere))
            case .custom: break
            }
        })
    }

    @ViewBuilder private var preservationSection: some View {
        Section("Preservation and PDF") {
            LayeredToggle(key: .keepPreservationCopies) {
                HelpLabel("Keep untouched originals", help: "The exact originals are kept beside your reading PDFs, in a Preservation folder. This uses extra space. Archive Reader can show the originals; when you share only a PDF, they stay behind.")
            }
            .id(SettingsSearchDestination.preservation)
            VStack(alignment: .leading, spacing: 2) {
                Picker(selection: pdfForm) {
                    Text("Image + separate text page").tag(PDFForm.imageAndText)
                    Text("One searchable page where possible").tag(PDFForm.searchable)
                    if pdfForm.wrappedValue == .custom { Text("Per format (set in Advanced)").tag(PDFForm.custom) }
                } label: {
                    HelpLabel("PDF format", help: "Image + separate text page: each page image is followed by a page of its text. One searchable page: the reading sits invisibly on the page image, so you can search and select it there. Handwritten, mixed and register pages keep their separate text page either way. Per-format choices are in Settings › Advanced.")
                }
                .accessibilityIdentifier("ap.settings.pdfFormat")
                LayeredSourceLine(key: .searchableFor)
            }
            .id(SettingsSearchDestination.pdf)
            LayeredToggle(key: .linkPrintedNavigation) {
                HelpLabel("Link printed contents and indexes", help: "Add PDF bookmarks from the printed table of contents and clickable links to pages in the same PDF. For a book scanned as separate images, turn on Merge documents in Processing. Links need recognizable printed page numbers.")
            }
            .id(SettingsSearchDestination.printedNavigation)
            sizeRow("PDF image target", value: $pdfImageSizeMB, identifier: "ap.settings.pdfImageSize",
                    help: "Target size for the image in each output PDF (default 1.5 MB). Larger images are downscaled toward it; smaller ones are kept as they are. Not used for pre-OCRed input.")
                .disabled(preOCRedInput)
            HStack {
                HelpLabel("Text columns", help: "Columns on the text page of each PDF. Use 2 or 3 for multi-column sources like newspapers.")
                Spacer()
                Picker("Text columns", selection: $textColumns) {
                    Text("1").tag(1)
                    Text("2").tag(2)
                    Text("3").tag(3)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 120)
            }
            .disabled(preOCRedInput)
            Toggle(isOn: $outputImageFile) {
                HelpLabel("Also export a separate JPEG image", help: "On: each document is saved as a PDF and a separate image file. Off: only the PDF.")
            }
            .disabled(preOCRedInput)
            .accessibilityIdentifier("ap.settings.outputImageFile")
            if outputImageFile {
                sizeRow("Exported image target", value: $exportedImageSizeMB, identifier: "ap.settings.exportedImageSize",
                        help: "Target size for the separate image file (default 3 MB). Already-small JPEGs are kept byte for byte.")
                    .disabled(preOCRedInput)
            }
        }
    }

    private func sizeRow(_ title: String, value: Binding<Double>, identifier: String, help: String) -> some View {
        HStack {
            HelpLabel(title, help: help)
            Spacer()
            TextField(title, value: value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder).frame(width: 52).multilineTextAlignment(.trailing)
                .accessibilityIdentifier(identifier)
            Text("MB").foregroundStyle(.primary)
            Stepper(title, value: value, in: SizingBounds.imageMB, step: 0.5).labelsHidden()
        }
    }

    // MARK: Orientation

    @ViewBuilder private var orientationSection: some View {
        Section("Page orientation and cleanup") {
            LayeredToggle(key: .straightenReadingCopy) {
                HelpLabel("Straighten sloping pages", help: "The copy you read is turned so its lines run level. The preserved original is never changed.")
            }
            .id(SettingsSearchDestination.orientation)
            LayeredToggle(key: .linkPrintedNotes) {
                HelpLabel("Link printed footnotes and endnotes", help: "Detect printed footnote and endnote markers on typed or printed pages and add clickable PDF links. Handwritten pages and box/folder labels are skipped automatically.")
            }
            LayeredToggle(key: .exportTablesAsCSV) {
                HelpLabel("Export form and table pages as CSV", help: "When the text read from a page holds a table (set out with | dividers or as an HTML table), a CSV file of it is saved beside the PDF, under the same name. A multi-page document gets one CSV. Columns that are only lined up on the page are not detected.")
            }
            Picker(selection: $rotationModeRaw) {
                ForEach(RotationMode.allCases) { Text($0.displayName).tag($0.rawValue) }
            } label: {
                HelpLabel("Detect rotation", help: "\(rotationMode.detail)\n\nThe local checks make no API calls. In the recommended mode, a remote gateway, OpenRouter or a direct Gemini, Claude or OpenAI key (which asks your OCR model) can make one call on about 1 page in 10.")
            }
            .disabled(preOCRedInput)
            .accessibilityIdentifier("ap.settings.rotationMode")
            if rotationMode.orderings > 0, !preOCRedInput, !LLMRotationDetector.hasRoute(
                provider: useAppleVision ? .appleVision : selectedProvider,
                usesGateway: useGateway && GatewayConfig.fromDefaults() != nil, usesLocalAgent: useLocalAgent,
                gatewayIsLocal: gatewayReadsOnThisMac) {
                Text("This reader has no LLM rotation check, so pages are checked with Local Vision instead.")
                    .font(.caption).foregroundStyle(.primary)
                    .accessibilityIdentifier("ap.settings.rotationFallback")
            }
            if rotationMode == .agreement, !preOCRedInput, !hasMeasuredRotation, !asksOCRModelForRotation {
                Text("A page the two local checks disagree on is left as it is and counted in the run’s summary.")
                    .font(.caption).foregroundStyle(.primary)
                    .accessibilityIdentifier("ap.settings.rotationUnsure")
            }
            if !preOCRedInput, hasMeasuredRotation, !useGateway, rotationMode == .agreement || rotationMode.orderings > 0 {
                Text("Cloud rotation checks use Gemini 3.7 Flash through OpenRouter. The estimate includes these calls.")
                    .font(.caption).foregroundStyle(.primary)
                    .accessibilityIdentifier("ap.settings.openRouterRotation")
            }
            if !preOCRedInput, asksOCRModelForRotation, rotationMode == .agreement || rotationMode.orderings > 0 {
                Text("Cloud rotation checks ask your OCR model. The estimate includes these calls.")
                    .font(.caption).foregroundStyle(.primary)
                    .accessibilityIdentifier("ap.settings.ocrModelRotation")
            }
            Picker(selection: Binding(
                get: { RotationReviewMode(rawValue: rotationReviewRaw) ?? DefaultsKeys.rotationReviewMode() },
                set: { rotationReviewRaw = $0.rawValue }
            )) {
                Text("Uncertain rotations only").tag(RotationReviewMode.uncertainOnly)
                Text("All pages").tag(RotationReviewMode.allPages)
                Text("Off").tag(RotationReviewMode.off)
            } label: {
                HelpLabel("Review rotation before saving", help: "Check the pages whose orientation was uncertain, or check every page. In Process Live this review appears at Finish.")
            }
            .disabled(rotationMode == .off || preOCRedInput)
            .accessibilityIdentifier("ap.settings.reviewRotation")
        }
    }

    // MARK: Filing

    private func colourPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(selection: selection) {
            Text("None").tag(0)
            ForEach(FinderLabel.allCases, id: \.self) { Text($0.tokenName).tag($0.rawValue) }
        } label: {
            HelpLabel(title, help: "Box and folder photos are always tagged “Box” or “Folder”. A colour here is also written as the file's Finder colour label, for your own browsing.")
        }
    }

    @ViewBuilder private var filingSection: some View {
        Section("Filing and subjects") {
            Toggle(isOn: $skipAlreadyProcessed) {
                HelpLabel("Skip files already processed in the output folder", help: "On a re-run, skip any input whose output PDF already exists and is no older than the source. Whenever anything is ambiguous it processes the file rather than risk a silent miss. Ignored for collection-organized or merged runs.")
            }
            .accessibilityIdentifier("ap.settings.skipProcessed")
            .id(SettingsSearchDestination.filing)
            colourPicker("Box Finder colour", selection: $itemTypeColourBox)
            colourPicker("Folder Finder colour", selection: $itemTypeColourFolder)
            let tags = tagVocabulary.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            LabeledContent {
                HStack {
                    Button("Edit or import…") { editingVocabulary = true }
                        .accessibilityIdentifier("ap.settings.vocabulary.edit")
                    // Rename, merge or remove a tag in both lists, told to the other apps (W40.tag-window-processor).
                    Button("Tags Window") { openWindow(id: ProcessorTagsWindow.id) }
                        .accessibilityIdentifier("ap.settings.vocabulary.tagsWindow")
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HelpLabel("Subject vocabulary", help: "When set, Automatic tagging chooses subject tags only from this list. Leave it empty for free-form tags. Edit or import replaces the list for future runs without telling Reader or Notes; use Tags Window to rename, merge or remove a tag across the suite.")
                    Text(tags.isEmpty ? "Free-form (none set)" : "\(tags.count) tag\(tags.count == 1 ? "" : "s"): "
                         + tags.prefix(3).joined(separator: ", ") + (tags.count > 3 ? "…" : ""))
                        .font(.caption).foregroundStyle(.primary)
                        .accessibilityIdentifier("ap.settings.vocabulary.summary")
                }
            }
        }
    }
}

/// The subject vocabulary's editor: one tag per line, a CSV or text file by Import or by drop.
/// Whole-list replacement for future Automatic tagging runs; renames/merges across Reader and Notes go through Tags Window (S-062).
struct TagVocabularySheet: View {
    @Binding var vocabulary: String
    var onOpenTagsWindow: (() -> Void)? = nil
    var onDone: () -> Void
    /// Why the last import left the list as it was (W49.proc-s223-verify). Shown under the editor only then, and gone
    /// once the list is edited or a file imports.
    @State private var importHint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Subject vocabulary").font(.title3).fontWeight(.semibold)
            Text("One tag per line. Automatic tagging chooses subject tags only from this list; leave it empty for free-form tags. You can also drop a CSV or text file on the box.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("Changes here replace the list for future runs and are not sent to Archive Reader or Archive Notes. To rename, merge or remove a tag across the suite, use Tags Window.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $vocabulary)
                .font(.body)
                .frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in loadFromDrop(providers) }
                .accessibilityIdentifier("ap.settings.vocabulary.editor")
                .onChange(of: vocabulary) { importHint = nil }
            if let importHint {
                Text(importHint)
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.settings.vocabulary.importHint")
            }
            HStack {
                Button("Import from CSV…") { importCSV() }
                if let onOpenTagsWindow {
                    Button("Tags Window") { onOpenTagsWindow() }
                }
                Spacer()
                Button("Done") { onDone() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func importCSV() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.commaSeparatedText, .plainText, .text]
        panel.message = "Choose a CSV or text file of subject tags (comma- or line-separated)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(from: url)
    }

    private func loadFromDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            DispatchQueue.main.async { load(from: url) }
        }
        return true
    }

    private func load(from url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            importHint = "Nothing was imported: “\(url.lastPathComponent)” could not be opened."
            return
        }
        switch VocabularyImport.importing(data, isCSV: url.pathExtension.lowercased() == "csv") {
        case .tags(let tags):
            vocabulary = tags.joined(separator: "\n")
            importHint = nil
        case .refused(let reason):
            importHint = reason
        }
    }
}
