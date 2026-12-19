import ProcessorCore
import SwiftUI
import VisionOCRKit

/// Compact popover for Scanned PDFs mode's processing options and extras (W52.proc-pdf-ui).
/// Edits `settings` directly; the parent view persists changes automatically.
struct ScannedPDFOptionsPopover: View {
    @Binding var settings: ScannedPDFSettings
    let isRunning: Bool
    let readerSections: [ScannedPDFReaderSection]
    @State private var presetNote: String?
    @State private var showsExtras: Bool
    @State private var showsPageKindReaders: Bool

    init(settings: Binding<ScannedPDFSettings>, isRunning: Bool, readerSections: [ScannedPDFReaderSection] = []) {
        _settings = settings
        self.isRunning = isRunning
        self.readerSections = readerSections
        let s = settings.wrappedValue
        let hasPageKindOverrides = !s.activePageKindReaderTags.isEmpty
        _showsExtras = State(initialValue: s.preserveAnnotations || s.linkPrintedNotes
                             || s.linkPrintedNavigation || s.splitFacingSpreads || hasPageKindOverrides)
        _showsPageKindReaders = State(initialValue: hasPageKindOverrides)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                // Only the options the run uses (S-342): Extract text writes no PDF, and only the built-in reader uses
                // spelling and context.
                if !settings.offeredPresets.isEmpty {
                    Section {
                        HStack(spacing: 6) {
                            ForEach(settings.offeredPresets) { preset in
                                Button(preset.label) {
                                    let changed = settings.apply(preset)
                                    presetNote = preset.summary(afterChanging: changed)
                                }
                                .help(preset.blurb)
                                .accessibilityIdentifier("ap.scannedPDF.options.preset.\(preset.rawValue)")
                            }
                        }
                        if let presetNote {
                            Text(presetNote)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ap.scannedPDF.options.presetNote")
                        }
                    } header: {
                        Text("Start from the kind of material")
                    }
                }

                Section {
                    if settings.writesPDF {
                        Toggle("Replace old selectable text", isOn: $settings.rebuildImages)
                            .accessibilityIdentifier("ap.scannedPDF.options.rebuildImages")
                    }
                    Toggle("Ask first if a PDF already has selectable text", isOn: $settings.warnDigitalText)
                        .accessibilityIdentifier("ap.scannedPDF.options.warnDigitalText")
                    if settings.writesPDF {
                        Toggle("Make text pages smaller", isOn: $settings.useJBIG2)
                            .accessibilityIdentifier("ap.scannedPDF.options.useJBIG2")
                        Picker("Photo detail", selection: $settings.photoDetail) {
                            ForEach(Prefs.PhotoDetail.allCases) { Text($0.label).tag($0) }
                        }
                        .accessibilityIdentifier("ap.scannedPDF.options.photoDetail")
                        Picker("Page appearance", selection: $settings.rebuildMode) {
                            ForEach(Flattener.Mode.allCases) { Text($0.label).tag($0) }
                        }
                        .accessibilityIdentifier("ap.scannedPDF.options.rebuildMode")
                        Toggle("Find words broken across two lines", isOn: $settings.joinHyphenated)
                            .accessibilityIdentifier("ap.scannedPDF.options.joinHyphenated")
                    }
                    if settings.readsAnyPageBuiltIn {
                        Toggle("Use spelling and context to help", isOn: $settings.languageCorrection)
                            .accessibilityIdentifier("ap.scannedPDF.options.languageCorrection")
                    }
                }

                Section {
                    FormDisclosure(title: "More options", identifier: "ap.scannedPDF.options.moreOptions",
                                   isExpanded: $showsExtras) {
                        if settings.writesPDF {
                            Toggle("Keep highlights and notes", isOn: $settings.preserveAnnotations)
                                .accessibilityIdentifier("ap.scannedPDF.options.preserveAnnotations")
                            Toggle("Link printed footnotes and endnotes", isOn: $settings.linkPrintedNotes)
                                .accessibilityIdentifier("ap.scannedPDF.options.linkPrintedNotes")
                            Toggle("Link printed contents and indexes", isOn: $settings.linkPrintedNavigation)
                                .accessibilityIdentifier("ap.scannedPDF.options.linkPrintedNavigation")
                        }
                        Toggle("Split facing-page spreads", isOn: $settings.splitFacingSpreads)
                            .accessibilityIdentifier("ap.scannedPDF.options.splitFacingSpreads")
                        if settings.splitFacingSpreads {
                            Picker("Page order", selection: $settings.facingSpreadOrder) {
                                ForEach(FacingSpread.Order.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .accessibilityIdentifier("ap.scannedPDF.options.facingSpreadOrder")
                        }
                        if !readerSections.isEmpty {
                            FormDisclosure(title: "Reader by page kind",
                                           identifier: "ap.scannedPDF.options.pageKindReaders",
                                           isExpanded: $showsPageKindReaders) {
                                Text("Leave a kind on Default reader to use the main reader.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                ForEach(PageKindName.classifierKinds, id: \.self) { kind in
                                    let selected = settings.activePageKindReaderTags[kind] ?? ""
                                    Picker(kind.label, selection: pageKindBinding(for: kind)) {
                                        Text("Default reader").tag("")
                                        Divider()
                                        ForEach(ScannedPDFReaderSection.sections(including: selected, base: readerSections)) { section in
                                            Section(section.title) {
                                                ForEach(section.options) { option in
                                                    Text(option.label).tag(option.tag)
                                                        .selectionDisabled(section.grayed)
                                                }
                                            }
                                        }
                                    }
                                    .accessibilityIdentifier("ap.scannedPDF.options.pageKind.\(kind.rawValue)")
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isRunning)
        }
        .frame(width: 440, height: 480)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.scannedPDF.optionsPopover")
    }

    private func pageKindBinding(for kind: PageKindName) -> Binding<String> {
        Binding(
            get: { settings.activePageKindReaderTags[kind] ?? "" },
            set: { settings.setPageKindReaderTag($0, for: kind) }
        )
    }
}
