import AppKit
import ArchiveCore
import ArchiveCoreUI
import ProcessorCore
import SwiftUI
import UniformTypeIdentifiers

/// W52.proc-migration-wizard-ui: guided in-app Archive Migration Wizard opened from
/// File ▸ Import Existing Archive… (zero extra chrome on default Process Files).
struct ArchiveMigrationWizardWindow: View {
    static let windowID = "archive-migration-wizard"

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @StateObject private var model: MigrationWizardModel
    @State private var showAdvancedOriginals = false
    @State private var showUnmatchedRows = false
    @State private var showUnmappedDetails = false
    @State private var copiedReceipt = false

    init() {
        let stateRoot = Self.defaultStateRootURL()
        _model = StateObject(wrappedValue: MigrationWizardModel(
            stateRootURL: stateRoot,
            preparePDF: { bytes, identity in
                try SearchableArchival.catalogueCopy(of: bytes, identity: identity)
            },
            handoffHandler: { folders in
                let admission = await ProcessorShortcutBridge.enqueueMigrationIntake(folders)
                switch admission {
                case .added(let count):
                    return .sent(count: count, message: "Sent \(count) \(count == 1 ? "image" : "images") to Process Files with approved metadata.")
                case .queued(let count):
                    return .sent(count: count, message: "Queued \(count) \(count == 1 ? "image" : "images") behind the active Process Files run.")
                case .waitingForFilesTab:
                    return .sent(count: folders.count, message: "Queued \(folders.count) staged \(folders.count == 1 ? "folder" : "folders") for Process Files.")
                case .awaitingFolderChoice:
                    return .sent(count: folders.count, message: "Opened folder confirmation in Process Files.")
                case .refused(let reason):
                    return .failed(reason)
                }
            }
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            stepHeader
            Divider()
            stepBody
            Divider()
            footerBar
        }
        .frame(minWidth: 780, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear {
            model.cancelActiveOperation()
        }
    }

    // MARK: - Top Stepper

    private var stepHeader: some View {
        HStack(spacing: 12) {
            ForEach(MigrationWizardStep.allCases) { item in
                let isCurrent = model.step == item
                let isCompleted = item.rawValue < model.step.rawValue
                HStack(spacing: 6) {
                    Image(systemName: isCompleted ? "checkmark.circle.fill" : (isCurrent ? "circle.inset.filled" : "circle"))
                        .font(.subheadline)
                        .foregroundStyle(isCompleted ? .green : (isCurrent ? Color.accentColor : .secondary))
                    Text(item.shortTitle)
                        .font(.subheadline)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                        .lineLimit(1)
                }
                if item != MigrationWizardStep.allCases.last {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    // MARK: - Step Body

    @ViewBuilder
    private var stepBody: some View {
        switch model.step {
        case .source:
            sourceStepView
        case .mappingAndReview:
            mappingAndReviewStepView
        case .destinationAndFiling:
            destinationAndFilingStepView
        case .handoff:
            handoffStepView
        }
    }

    // MARK: - Step 1: Source & Metadata

    private var sourceStepView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Import an Existing Archive")
                        .font(.title2.weight(.semibold))
                    Text("Bring an existing folder of scans, Zotero library, Tropy project, DEVONthink export, or spreadsheet register into Archive Lab without editing files by hand.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !model.interruptedFilings.isEmpty {
                    groupCard("Interrupted Filing") {
                        ForEach(model.interruptedFilings) { saved in
                            HStack {
                                Text(saved.destination.path)
                                    .font(.callout)
                                    .textSelection(.enabled)
                                Spacer()
                                Button("Reopen Filing") {
                                    Task { await model.reopenInterruptedFiling(saved) }
                                }
                                .accessibilityLabel("Reopen filing in \(saved.destination.path)")
                                .accessibilityIdentifier("migrationWizard.reopenFiling")
                            }
                        }
                    }
                }

                // Read-only assurance
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your source folder stays strictly read-only")
                            .font(.subheadline.weight(.medium))
                        Text("Archive Processor only reads from your source folder and writes approved copies into a separate destination folder you choose later.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.green.opacity(0.22), lineWidth: 1))

                // Source folder selection
                groupCard("Source Folder") {
                    HStack(spacing: 12) {
                        Image(systemName: "folder")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            if let source = model.sourceFolder {
                                Text(source.lastPathComponent)
                                    .font(.body.weight(.medium))
                                Text(source.path)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Text("No source folder chosen")
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                Text("Choose the folder containing your existing PDFs or scan images.")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                        Button("Choose Source Folder\u{2026}") {
                            chooseSourceFolder()
                        }
                        .accessibilityIdentifier("migrationWizard.chooseSource")
                    }
                }

                // Preset & optional metadata file
                groupCard("Source Format & Metadata") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Archive type")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Picker("Archive type", selection: Binding(
                                get: { model.preset },
                                set: { model.selectPreset($0) }
                            )) {
                                Text("Folder of Scans / PDFs").tag(MigrationSourcePreset.folder)
                                Text("Zotero CSV").tag(MigrationSourcePreset.zotero)
                                Text("Tropy JSON-LD").tag(MigrationSourcePreset.tropy)
                                Text("DEVONthink Export").tag(MigrationSourcePreset.devonthink)
                                Text("Spreadsheet (CSV / TSV / Excel)").tag(MigrationSourcePreset.spreadsheet)
                            }
                            .labelsHidden()
                            .frame(width: 260)
                            .accessibilityIdentifier("migrationWizard.presetPicker")
                        }

                        if let note = model.detectedPresetNote {
                            Label(note, systemImage: "sparkles")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("migrationWizard.detectedPresetNote")
                        }

                        Divider()

                        HStack(spacing: 12) {
                            Image(systemName: "tablecells")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                if let meta = model.metadataFile {
                                    Text(meta.lastPathComponent)
                                        .font(.body.weight(.medium))
                                    Text(meta.path)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                } else {
                                    Text(model.presetRequiresMetadata
                                         ? "Choose a metadata export file"
                                         : "Optional metadata file (Zotero CSV, Tropy JSON-LD, CSV, TSV, Excel)")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    Text(metadataHint(for: model.preset))
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            if model.metadataFile != nil {
                                Button("Clear") {
                                    model.selectMetadataFile(nil)
                                }
                                .buttonStyle(.borderless)
                            }
                            Button("Choose Metadata File\u{2026}") {
                                chooseMetadataFile()
                            }
                            .accessibilityIdentifier("migrationWizard.chooseMetadata")
                        }

                        if model.metadataFile?.pathExtension.lowercased() == "xlsx" {
                            HStack {
                                Text("Worksheet name (optional)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("First worksheet if left blank", text: $model.worksheetName)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 260)
                                    .accessibilityIdentifier("migrationWizard.worksheetField")
                            }
                        }
                    }
                }

                // Progressive disclosure: separate originals folder
                // A button, not a `DisclosureGroup`: its triangle has no accessibility action (S-245).
                FormDisclosure(title: "Advanced: Separate originals folder", identifier: "migrationWizard.advancedOriginals",
                               isExpanded: $showAdvancedOriginals) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let originals = model.originalsFolder {
                                Text(originals.lastPathComponent).font(.callout.weight(.medium))
                                Text(originals.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            } else {
                                Text("Pair a separate folder of untouched original scans alongside your PDFs.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if model.originalsFolder != nil {
                            Button("Clear") { model.selectOriginalsFolder(nil) }
                                .buttonStyle(.borderless)
                        }
                        Button("Choose Originals Folder\u{2026}") {
                            chooseOriginalsFolder()
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .disabled(model.isBusy)
        .task { await model.findInterruptedFilings() }
    }

    // MARK: - Step 2: Mapping & Review

    private var mappingAndReviewStepView: some View {
        VStack(spacing: 0) {
            if model.activeTable != nil || model.hasImageGroups {
                mappingControlsBar
                Divider()
            }

            triageToolbar
            Divider()

            // Split record list and inline detail preview
            HStack(spacing: 0) {
                recordListPane
                    .frame(width: 310)
                Divider()
                recordDetailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var mappingControlsBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                if let table = model.activeTable {
                    Toggle("Apply metadata from \(table.path)", isOn: Binding(
                        get: { model.useRegister },
                        set: { newValue in
                            model.setUseRegister(newValue)
                            Task { await model.refreshPreviewWithCurrentMapping() }
                        }
                    ))
                    .font(.subheadline.weight(.medium))
                    .disabled(model.isBusy)
                }
                Spacer()
                if model.hasImageGroups {
                    HStack(spacing: 8) {
                        Text("Image folders:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Image folders", selection: Binding(
                            get: { model.imageMode },
                            set: { newMode in
                                model.setImageMode(newMode)
                                Task { await model.refreshPreviewWithCurrentMapping() }
                            }
                        )) {
                            Text("Stage for OCR").tag(MigrationSpec.ImageMode.stage)
                            Text("Wrap as PDF").tag(MigrationSpec.ImageMode.wrap)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                        .disabled(model.isBusy)
                        .accessibilityIdentifier("migrationWizard.imageModePicker")
                    }
                }
            }

            if let table = model.activeTable, model.useRegister {
                HStack(spacing: 12) {
                    Text("Match column:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Match column", selection: Binding(
                        get: { model.joinColumn },
                        set: { model.setJoinColumn($0) }
                    )) {
                        ForEach(table.columns, id: \.self) { col in
                            Text(col).tag(col)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("migrationWizard.joinColumnPicker")

                    Text("by")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Match by", selection: Binding(
                        get: { model.joinMatchBy },
                        set: { model.setJoinMatchBy($0) }
                    )) {
                        Text("Relative path").tag(MigrationSpec.Match.path)
                        Text("Filename").tag(MigrationSpec.Match.filename)
                        Text("Name without extension").tag(MigrationSpec.Match.stem)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("migrationWizard.joinMatchPicker")

                    Spacer()

                    Button {
                        model.addColumnRule()
                    } label: {
                        Label("Add Field", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("migrationWizard.addFieldMapping")

                    if model.hasUnappliedMappingChanges {
                        Button("Update Preview") {
                            Task { await model.refreshPreviewWithCurrentMapping() }
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isBusy)
                        .accessibilityIdentifier("migrationWizard.updatePreview")
                    } else {
                        Button("Update Preview") {
                            Task { await model.refreshPreviewWithCurrentMapping() }
                        }
                        .controlSize(.small)
                        .disabled(model.isBusy)
                        .accessibilityIdentifier("migrationWizard.updatePreview")
                    }
                }

                if model.hasUnappliedMappingChanges {
                    Label("Mapping changed — click Update Preview before continuing.", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityIdentifier("migrationWizard.unappliedMappingNotice")
                }

                if !model.columnRules.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.columnRules) { rule in
                                HStack(spacing: 6) {
                                    Picker("Column", selection: Binding(
                                        get: { rule.column },
                                        set: { model.updateColumn(for: rule.id, to: $0) }
                                    )) {
                                        ForEach(table.columns, id: \.self) { col in
                                            Text(col).tag(col)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(maxWidth: 130)
                                    .disabled(model.isBusy)

                                    Image(systemName: "arrow.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)

                                    Picker("Field", selection: Binding(
                                        get: { rule.field },
                                        set: { model.updateField(for: rule.id, to: $0) }
                                    )) {
                                        ForEach(MigrationWizardFieldOption.all) { option in
                                            Text(option.label).tag(option.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(maxWidth: 130)
                                    .disabled(model.isBusy)

                                    Button {
                                        model.removeColumnRule(id: rule.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(model.isBusy)
                                    .help("Remove mapping")
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
    }

    private var triageToolbar: some View {
        HStack(spacing: 12) {
            Picker("Filter", selection: $model.filter) {
                ForEach(MigrationWizardFilter.allCases) { item in
                    Text(filterLabel(for: item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("migrationWizard.filterPicker")

            Spacer()

            if let orphans = model.review?.plan.orphans, !orphans.isEmpty {
                Button("\(orphans.count) unmatched") {
                    showUnmatchedRows.toggle()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .popover(isPresented: $showUnmatchedRows) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Unmatched metadata rows")
                            .font(.headline)
                        Text("These rows did not match any file in the source folder and will not be imported.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(orphans.enumerated()), id: \.offset) { _, orphan in
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(orphan.source).font(.caption.weight(.medium))
                                        Text(orphan.raw.isEmpty ? "(empty join value)" : orphan.raw)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                        .frame(maxHeight: 200)
                    }
                    .padding(14)
                    .frame(width: 320)
                }
            }

            Button("Approve All Ready") {
                model.approveAllReady()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
            .accessibilityIdentifier("migrationWizard.approveAll")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var recordListPane: some View {
        Group {
            if model.filteredEntries.isEmpty {
                VStack(spacing: 8) {
                    Text("No records in this filter")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.filteredEntries, selection: $model.selectedEntryID) { entry in
                    let decision = model.decision(for: entry)
                    HStack(spacing: 8) {
                        Image(systemName: entry.mode == "pdf" ? "doc.text" : "photo.stack")
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entryDisplayName(entry))
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            HStack(spacing: 6) {
                                Text(entrySubtitle(entry))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if !entry.issues.isEmpty {
                                    Image(systemName: entry.issues.contains(where: \.blocking)
                                          ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(entry.issues.contains(where: \.blocking) ? .red : .orange)
                                }
                            }
                        }
                        Spacer(minLength: 4)
                        decisionBadge(decision)
                    }
                    .padding(.vertical, 3)
                    .tag(entry.id)
                }
                .listStyle(.inset)
                .accessibilityIdentifier("migrationWizard.recordList")
            }
        }
    }

    private var recordDetailPane: some View {
        Group {
            if let entry = model.selectedEntry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Header + decision controls
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entryDisplayName(entry))
                                    .font(.title3.weight(.semibold))
                                Text(entrySubtitle(entry))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                decisionButton("Approve", systemImage: "checkmark", decision: .accept, entry: entry,
                                               identifier: "migrationWizard.decision.accept")
                                    .disabled(!entry.canAccept)
                                decisionButton("Skip", systemImage: "forward", decision: .skip, entry: entry,
                                               identifier: "migrationWizard.decision.skip")
                                decisionButton("Needs check", systemImage: "questionmark.circle", decision: .review, entry: entry,
                                               identifier: "migrationWizard.decision.review")
                            }
                        }

                        // Paths
                        groupCard("Files & Destination") {
                            VStack(alignment: .leading, spacing: 6) {
                                LabeledContent("Destination") {
                                    Text(entry.target ?? "Unresolved")
                                        .font(.callout)
                                        .foregroundStyle(entry.target == nil ? .red : .primary)
                                }
                                LabeledContent("Source (\(entry.sourcePaths.count))") {
                                    Text(entry.sourcePaths.prefix(3).joined(separator: ", ")
                                         + (entry.sourcePaths.count > 3 ? " (+\(entry.sourcePaths.count - 3) more)" : ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }

                        // Issues if any
                        if !entry.issues.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(entry.issues.enumerated()), id: \.offset) { _, issue in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: issue.blocking ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                            .foregroundStyle(issue.blocking ? .red : .orange)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(issue.blocking ? "Blocking issue" : "Heads up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(issue.blocking ? .red : .orange)
                                            Text(issue.detail)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.25), lineWidth: 1))
                        }

                        // Proposed metadata fields
                        let mergedFields = entry.documentFields
                            .merging(entry.fileFields) { current, _ in current }
                            .merging(entry.containers) { current, _ in current }

                        groupCard("Proposed Metadata") {
                            if mergedFields.isEmpty {
                                Text("No metadata fields mapped for this item. Its file and folder structure will still be preserved.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(mergedFields.keys.sorted(), id: \.self) { key in
                                        if let fact = mergedFields[key] {
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(alignment: .firstTextBaseline) {
                                                    Text(MigrationWizardFieldOption.label(for: key))
                                                        .font(.caption.weight(.medium))
                                                        .foregroundStyle(.secondary)
                                                        .frame(width: 120, alignment: .leading)
                                                    Text(fact.value.display)
                                                        .font(.callout)
                                                        .textSelection(.enabled)
                                                    Spacer()
                                                }
                                                if let source = fact.evidence.first?.source {
                                                    Text("From \(source)")
                                                        .font(.caption2)
                                                        .foregroundStyle(.tertiary)
                                                        .padding(.leading, 120)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Optional reviewer note
                        groupCard("Reviewer Note (Optional)") {
                            TextField("Add a note for the migration receipt…", text: Binding(
                                get: { model.notes[entry.id] ?? "" },
                                set: { model.notes[entry.id] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("migrationWizard.noteField")
                        }

                        if !entry.unmapped.isEmpty {
                            FormDisclosure(title: "Unmapped source values (\(entry.unmapped.count))",
                                           identifier: "migrationWizard.unmappedDetails", isExpanded: $showUnmappedDetails) {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(Array(entry.unmapped.prefix(20).enumerated()), id: \.offset) { _, obs in
                                        HStack(alignment: .firstTextBaseline) {
                                            Text(obs.key)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.secondary)
                                            Text(obs.raw)
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .padding(.top, 4)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(18)
                }
            } else {
                Text("Select a record to inspect its proposed metadata.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Step 3: Destination & Filing

    private var destinationAndFilingStepView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(filingTitle)
                        .font(.title2.weight(.semibold))
                    Text(filingDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                // Destination folder picker
                groupCard("Destination Archive Folder") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.badge.plus")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                if let dest = model.destinationFolder {
                                    Text(dest.lastPathComponent)
                                        .font(.body.weight(.medium))
                                    Text(dest.path)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                } else {
                                    Text("No destination folder chosen")
                                        .font(.body)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if !model.isDestinationLocked {
                                Button("Choose Destination\u{2026}") {
                                    chooseDestinationFolder()
                                }
                                .disabled(model.isBusy)
                                .accessibilityIdentifier("migrationWizard.chooseDestination")
                            } else if let dest = model.destinationFolder {
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                                }
                            }
                        }

                        if model.destinationFolder != nil {
                            switch model.destinationValidation {
                            case .valid:
                                Label("Separate destination verified — source archive stays strictly read-only.",
                                      systemImage: "checkmark.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                    .accessibilityIdentifier("migrationWizard.destinationValid")
                            case .invalid(let reason):
                                Label(reason, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .accessibilityIdentifier("migrationWizard.destinationInvalid")
                            }
                        }
                    }
                }

                // Summary of what will be filed
                groupCard("Approved Selection") {
                    HStack(spacing: 24) {
                        statBlock(title: "PDFs", value: "\(model.approvedPDFCount)")
                        statBlock(title: model.imageMode == .stage ? "Staged for OCR" : "Wrapped PDFs",
                                  value: "\(model.approvedImageGroupCount)")
                        statBlock(title: "Skipped", value: "\(model.skippedCount)")
                        Spacer()
                    }
                }

                // Live progress while filing
                if model.isBusy, let progress = model.progress {
                    groupCard("Filing Progress") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(progress.phaseTitle)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                if let total = progress.total, total > 0 {
                                    Text("\(progress.completed) / \(total)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let total = progress.total, total > 0 {
                                ProgressView(value: Double(progress.completed), total: Double(total))
                            } else {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .controlSize(.small)
                                    .accessibilityLabel(progress.phaseTitle)
                            }
                            if let detail = progress.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }

                // Verification receipt
                if let result = model.filingResult {
                    groupCard("Verification Receipt") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Verified \(result.filedPDFs.count) filed PDF\(result.filedPDFs.count == 1 ? "" : "s") and \(result.processorIntakeFolders.count) staged OCR \(result.processorIntakeFolders.count == 1 ? "folder" : "folders").",
                                      systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.green)
                                Spacer()
                                Button(copiedReceipt ? "Copied" : "Copy Receipt") {
                                    let text = model.receiptText.isEmpty ? model.verificationText : model.receiptText
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(text, forType: .string)
                                    copiedReceipt = true
                                }
                                .controlSize(.small)
                            }

                            ScrollView {
                                Text(model.receiptText.isEmpty ? model.verificationText : model.receiptText)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .padding(10)
                                    .accessibilityIdentifier("migrationWizard.receiptText")
                            }
                            .frame(minHeight: 150, maxHeight: 220)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var filingTitle: String {
        if model.filingResult != nil { return "Migration Filed & Verified" }
        if model.isDestinationLocked { return "Resume Filing" }
        return "Choose Destination & File Copies"
    }

    private var filingDescription: String {
        if model.filingResult != nil {
            return "Every approved copy was written and verified against its source checksum."
        }
        if model.isDestinationLocked {
            return "Resume with your saved review and destination. Copies already filed will be verified and reused."
        }
        return "Choose a separate destination folder for your new Archive Lab archive. Your source folder will not be touched."
    }

    // MARK: - Step 4: OCR Queue Handoff

    private var handoffStepView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hand Off Staged Images for OCR")
                        .font(.title2.weight(.semibold))
                    Text("Each staged folder carries its verified page order and approved metadata (`migration-intake.json`), so Archive Processor applies them automatically when you run OCR.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if model.stagedIntakeSummaries.isEmpty {
                    groupCard("No Staged Image Folders") {
                        Text("All approved items were filed as PDFs. You can open the destination folder directly in Archive Reader.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    groupCard("Staged Image Folders (\(model.stagedIntakeSummaries.count))") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(model.stagedIntakeSummaries) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Image(systemName: "photo.stack")
                                            .foregroundStyle(.secondary)
                                        Text(item.targetPath)
                                            .font(.callout.weight(.medium))
                                        Spacer()
                                        Text("\(item.pageCount) \(item.pageCount == 1 ? "page" : "pages")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if !item.fieldSummary.isEmpty {
                                        Text(item.fieldSummary.map { "\($0.label): \($0.value)" }.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.vertical, 4)
                                if item.id != model.stagedIntakeSummaries.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task {
                                if NSApp.windows.first(where: { $0.identifier?.rawValue == ContentView.windowID }) == nil {
                                    openWindow(id: ContentView.windowID)
                                }
                                await model.handoffToOCRQueue()
                                if case .sent = model.handoffStatus {
                                    NSApp.windows.first(where: { $0.identifier?.rawValue == ContentView.windowID })?.makeKeyAndOrderFront(nil)
                                }
                            }
                        } label: {
                            Label(model.hasCompletedHandoff ? "Sent to Process Files Queue" : "Send to Process Files Queue",
                                  systemImage: model.hasCompletedHandoff ? "checkmark.circle.fill" : "arrow.right.doc.on.clipboard")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isHandingOff || model.hasCompletedHandoff)
                        .accessibilityIdentifier("migrationWizard.sendToOCRQueue")

                        if let folders = model.filingResult?.processorIntakeFolders, !folders.isEmpty {
                            Button("Reveal Staged Folders in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting(folders)
                            }
                        }
                    }

                    if let status = model.handoffStatus {
                        switch status {
                        case .sent(_, let message):
                            Label(message, systemImage: "checkmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(.green)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel(Text(message))
                                .accessibilityIdentifier("migrationWizard.handoffStatus")
                        case .failed(let message):
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.red)
                                .accessibilityLabel(Text(message))
                                .accessibilityIdentifier("migrationWizard.handoffStatus")
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 12) {
            if model.step != .source {
                Button("Back") {
                    model.goBack()
                }
                .disabled(model.isBusy || (model.step == .destinationAndFiling && model.isDestinationLocked))
                .accessibilityIdentifier("migrationWizard.backButton")
            }

            if model.step == .destinationAndFiling && model.isDestinationLocked && model.filingResult == nil && !model.isBusy {
                Button("Start Over") {
                    model.resetForNewMigration()
                }
                .accessibilityIdentifier("migrationWizard.startOverButton")
            }

            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
                Text(model.progress?.phaseTitle ?? "Working…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button("Cancel") {
                    model.cancelActiveOperation()
                }
                .controlSize(.small)
                .accessibilityIdentifier("migrationWizard.cancelButton")
            } else if model.step != .handoff, let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .accessibilityIdentifier("migrationWizard.errorBanner")
            }

            Spacer()

            switch model.step {
            case .source:
                Button("Scan Archive") {
                    Task { await model.scanAndPropose() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canScan)
                .accessibilityIdentifier("migrationWizard.scanButton")

            case .mappingAndReview:
                Button("Continue to Destination") {
                    Task { await model.commitReviewAndContinue() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canProceedToDestination)
                .accessibilityIdentifier("migrationWizard.continueToDestination")

            case .destinationAndFiling:
                if model.filingResult == nil {
                    Button(model.wasInterrupted ? "Resume Filing" : "File Approved Copies") {
                        Task { await model.fileApprovedCopies() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canStartFiling)
                    .accessibilityIdentifier("migrationWizard.fileButton")
                } else if model.hasStagedIntakeForHandoff {
                    Button("Continue to OCR Handoff") {
                        model.continueToHandoff()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("migrationWizard.continueToHandoff")
                } else {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("migrationWizard.doneButton")
                }

            case .handoff:
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("migrationWizard.doneButton")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    // MARK: - Small UI Helpers

    private func groupCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }

    private func statBlock(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func decisionBadge(_ decision: MigrationManifest.Decision) -> some View {
        let (label, color): (String, Color) = switch decision {
        case .accept: ("Approved", .green)
        case .skip: ("Skipped", .secondary)
        case .review: ("Check", .orange)
        }
        return Text(label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func decisionButton(_ title: String, systemImage: String, decision: MigrationManifest.Decision,
                                entry: MigrationManifest.Entry, identifier: String) -> some View {
        let selected = model.decision(for: entry) == decision
        return Button {
            model.setDecision(decision, for: entry.id)
        } label: {
            Label(title, systemImage: systemImage)
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .tint(selected ? (decision == .accept ? .green : (decision == .review ? .orange : .secondary)) : nil)
        .accessibilityIdentifier(identifier)
    }

    private func filterLabel(for item: MigrationWizardFilter) -> String {
        switch item {
        case .all: "All (\(model.review?.plan.entries.count ?? 0))"
        case .needsCheck: "Check (\(model.needsCheckCount))"
        case .approved: "Approved (\(model.approvedCount))"
        case .skipped: "Skipped (\(model.skippedCount))"
        case .warnings: "Warnings (\(model.warningCount))"
        }
    }

    private func entryDisplayName(_ entry: MigrationManifest.Entry) -> String {
        if let title = entry.documentFields["title"]?.value.display, !title.isEmpty {
            return title
        }
        return entry.sourceKey.isEmpty ? "Root images" : (entry.sourceKey as NSString).lastPathComponent
    }

    private func entrySubtitle(_ entry: MigrationManifest.Entry) -> String {
        if entry.mode == "pdf" {
            return "PDF · \(entry.sourceKey)"
        }
        let count = entry.sourcePaths.count
        let modeText = entry.mode == "wrap-image-pdf" ? "Wrap as PDF" : "Stage for OCR"
        return "\(count) \(count == 1 ? "image" : "images") · \(modeText)"
    }

    private func metadataHint(for preset: MigrationSourcePreset) -> String {
        switch preset {
        case .folder: "Leave empty to organize from folders and filenames alone, or pick an export file to auto-detect."
        case .zotero: "Export your Zotero collection as CSV (with the File Attachments column)."
        case .tropy: "Export your Tropy project as JSON-LD (.jsonld or .json)."
        case .devonthink: "Optional Metadata Overview TSV, CSV, or Excel file alongside your Files and Folders export."
        case .spreadsheet: "Choose a UTF-8 CSV, TSV, or Excel (.xlsx) register with one row per document."
        }
    }

    // MARK: - Open Panels (with DEBUG UI-test seam)

    private func chooseSourceFolder() {
#if DEBUG
        if let testURL = ProcessorUITestConfiguration.migrationWizardSource {
            model.selectSourceFolder(testURL)
            return
        }
#endif
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Source"
        panel.message = "Choose your existing archive folder (read-only)."
        if panel.runModal() == .OK, let url = panel.url {
            model.selectSourceFolder(url)
        }
    }

    private func chooseMetadataFile() {
#if DEBUG
        if let testURL = ProcessorUITestConfiguration.migrationWizardMetadata {
            model.selectMetadataFile(testURL)
            return
        }
#endif
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .commaSeparatedText,
            .tabSeparatedText,
            .json,
            UTType(filenameExtension: "jsonld") ?? .json,
            UTType(filenameExtension: "xlsx") ?? .data
        ]
        panel.prompt = "Choose Metadata"
        panel.message = "Choose a Zotero CSV, Tropy JSON-LD, DEVONthink TSV, or spreadsheet register."
        if panel.runModal() == .OK, let url = panel.url {
            model.selectMetadataFile(url)
        }
    }

    private func chooseOriginalsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Originals"
        panel.message = "Choose a separate folder of original scans to pair alongside PDFs."
        if panel.runModal() == .OK, let url = panel.url {
            model.selectOriginalsFolder(url)
        }
    }

    private func chooseDestinationFolder() {
#if DEBUG
        if let testURL = ProcessorUITestConfiguration.migrationWizardDestination {
            model.selectDestinationFolder(testURL)
            return
        }
#endif
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Destination"
        panel.message = "Choose an existing separate empty folder for the derived Archive Lab archive. Your source folder stays strictly read-only."
        if panel.runModal() == .OK, let url = panel.url {
            model.selectDestinationFolder(url)
        }
    }

    private static func defaultStateRootURL() -> URL {
#if DEBUG
        if ProcessorUITestConfiguration.isActive {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("ap-migration-state-\(UUID().uuidString)", isDirectory: true)
        }
#endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support
            .appendingPathComponent("ArchiveProcessor", isDirectory: true)
            .appendingPathComponent("MigrationSessions", isDirectory: true)
    }
}
