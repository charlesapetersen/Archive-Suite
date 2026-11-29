import SwiftUI

/// Models built into or downloaded to this Mac.
struct SettingsModelsTab: View {
    @ObservedObject private var gemma = ManagedGemma.shared
    @ObservedObject private var managedOCR = ManagedLocalOCR.shared
    @ObservedObject private var managedItemFieldsText = ManagedItemFieldsText.shared
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @State private var confirmOCRDownload: ManagedOCRModel?
    @State private var confirmOCRRemove: ManagedOCRModel?
    @State private var confirmItemFieldsDownload = false
    @State private var confirmItemFieldsRemove = false
    @State private var confirmGemmaDownload = false

    var body: some View {
        Form {
            localModelsSection
        }
        .formStyle(.grouped)
        .confirmationDialog(gemma.installed ? "Retry Gemma setup?" : "Download Gemma 3 12B?",
                            isPresented: $confirmGemmaDownload, titleVisibility: .visible) {
            Button(gemma.installed ? "Retry Setup" : "Download") { gemma.download() }
        } message: {
            Text(ManagedGemma.sizeNote)
        }
        .confirmationDialog("Download \(confirmOCRDownload?.model.name ?? "the model")?",
                            isPresented: Binding(get: { confirmOCRDownload != nil }, set: { if !$0 { confirmOCRDownload = nil } }),
                            titleVisibility: .visible, presenting: confirmOCRDownload) { m in
            Button("Download") { managedOCR.download(m) }
        } message: { m in
            Text(m.downloadNote)
        }
        .confirmationDialog("Remove \(confirmOCRRemove?.model.name ?? "the model")?",
                            isPresented: Binding(get: { confirmOCRRemove != nil }, set: { if !$0 { confirmOCRRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmOCRRemove) { m in
            Button("Remove", role: .destructive) { Task { await managedOCR.remove(m) } }
        } message: { m in
            Text("Deletes its files (up to \(Int(m.model.downloadGB.rounded())) GB) from this Mac. If it is the Reader, Apple Vision becomes the Reader. You can download it again later.")
        }
        .confirmationDialog("Download Qwen3.5 4B?",
                            isPresented: $confirmItemFieldsDownload, titleVisibility: .visible) {
            Button("Download") { managedItemFieldsText.download() }
        } message: {
            Text(ManagedItemFieldsText.sizeNote + " It comes from Hugging Face under the Apache 2.0 licence.")
        }
        .confirmationDialog("Remove Qwen3.5 4B?",
                            isPresented: $confirmItemFieldsRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await managedItemFieldsText.remove() } }
        } message: {
            Text("Deletes its files (about 3.1 GB) from this Mac. Without it, Mac item publication dates need an mlx-vlm server on port 8080. You can download it again later.")
        }
    }

    // MARK: Managed page readers (W49.proc-managed-local-ocr)

    @ViewBuilder private func managedOCRRow(_ m: ManagedOCRModel, recommended: Bool) -> some View {
        let state = managedOCR.state(m)
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("\(m.pick.name), \(m.pick.precision) (page reader\(recommended ? ", recommended" : ""))") {
                HStack(spacing: 8) {
                    switch state {
                    case .notInstalled, .failed:
                        Button(state == .notInstalled ? "Download…" : "Try Again…") { confirmOCRDownload = m }
                            .accessibilityIdentifier("ap.managedOCR.download.\(m.shortID)")
                        if managedOCR.partial.contains(m) {
                            Button("Remove…") { confirmOCRRemove = m }
                                .accessibilityIdentifier("ap.managedOCR.remove.\(m.shortID)")
                        }
                    case .removing:
                        ProgressView().controlSize(.small)
                    case .installing(_, let share):
                        if let share {
                            ProgressView(value: share).frame(width: 120)
                            Text("\(Int(share * 100))%").font(.caption).monospacedDigit()
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Button("Cancel") { managedOCR.cancel(m) }
                            .accessibilityIdentifier("ap.managedOCR.cancel.\(m.shortID)")
                    case .installed:
                        if useGateway && gatewayManagedModel == m.rawValue {
                            Text("The Reader").foregroundStyle(.primary)
                        } else {
                            Button("Use as Reader") { managedOCR.use(m) }
                                .accessibilityIdentifier("ap.managedOCR.use.\(m.shortID)")
                        }
                        Button("Remove…") { confirmOCRRemove = m }
                            .accessibilityIdentifier("ap.managedOCR.remove.\(m.shortID)")
                    }
                }
            }
            Group {
                switch state {
                case .installing(let status, _): Text(status)
                case .failed(let why): Text(why)
                case .removing: Text("Removing…")
                case .notInstalled: Text(managedOCR.partial.contains(m)
                                         ? m.sizeNote + " Part of a download is on this Mac; Download resumes it."
                                         : m.sizeNote)
                case .installed: EmptyView()
                }
                Text(m.pick.summary)
            }
            .font(.caption).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.managedOCR.\(m.shortID)")
    }

    // MARK: Local models

    @ViewBuilder private var localModelsSection: some View {
        Section {
            LabeledContent("Apple Vision (built in)") {
                Text("Ready · typed and printed pages").foregroundStyle(.primary)
            }
            .id(SettingsSearchDestination.models)
            let offered = ManagedOCRModel.offered()
            ForEach(offered) { m in managedOCRRow(m, recommended: m == offered.first) }
            if offered.isEmpty {
                Text("Page readers to download need an Apple silicon Mac with at least 16 GB of memory. Apple Vision reads pages on this Mac.")
                    .font(.caption).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Gemma 3 12B (box and folder labels)") {
                    if gemma.installed, gemma.runtimeStatus == nil {
                        Text("Installed").foregroundStyle(.primary)
                    } else if ManagedGemma.supported {
                        if gemma.installing {
                            Button("Pause Download") { gemma.pauseDownload() }
                        } else {
                            Button(gemma.installed ? "Retry Setup…" : "Download…") { confirmGemmaDownload = true }
                                .accessibilityIdentifier("ap.gemma.settingsDownload")
                        }
                    } else {
                        Text("Not available on this Mac").foregroundStyle(.primary)
                    }
                }
                Group {
                    if let status = gemma.runtimeStatus { Text(status) }
                    else if !gemma.installed && ManagedGemma.supported { Text(ManagedGemma.sizeNote) }
                    else if !ManagedGemma.supported { Text(ManagedGemma.requirements) }
                    if let status = gemma.installStatus { Text(status) }
                    Link("Gemma terms", destination: ManagedGemmaBanner.termsURL)
                }
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .id(SettingsSearchDestination.gemma)
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Qwen3.5 4B (item publication dates)") {
                    HStack(spacing: 8) {
                        if !ManagedItemFieldsText.supported && managedItemFieldsText.state == .notInstalled {
                            Text("Needs 16 GB Apple silicon").foregroundStyle(.primary)
                        } else {
                            switch managedItemFieldsText.state {
                            case .notInstalled, .failed:
                                Button(managedItemFieldsText.state == .notInstalled ? "Download…" : "Try Again…") {
                                    confirmItemFieldsDownload = true
                                }
                                .accessibilityIdentifier("ap.managedItemFieldsText.download")
                                if managedItemFieldsText.partial {
                                    Button("Remove…") { confirmItemFieldsRemove = true }
                                        .accessibilityIdentifier("ap.managedItemFieldsText.remove")
                                }
                            case .removing:
                                ProgressView().controlSize(.small)
                            case .installing(_, let share):
                                if let share {
                                    ProgressView(value: share).frame(width: 120)
                                    Text("\(Int(share * 100))%").font(.caption).monospacedDigit()
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                                Button("Cancel") { managedItemFieldsText.cancel() }
                                    .accessibilityIdentifier("ap.managedItemFieldsText.cancel")
                            case .installed:
                                Text("Installed").foregroundStyle(.primary)
                                Button("Remove…") { confirmItemFieldsRemove = true }
                                    .accessibilityIdentifier("ap.managedItemFieldsText.remove")
                            }
                        }
                    }
                }
                Group {
                    switch managedItemFieldsText.state {
                    case .installing(let status, _): Text(status)
                    case .failed(let why): Text(why)
                    case .removing: Text("Removing…")
                    case .notInstalled:
                        Text(managedItemFieldsText.partial
                             ? ManagedItemFieldsText.sizeNote + " Part of a download is on this Mac; Download resumes it."
                             : ManagedItemFieldsText.sizeNote)
                    case .installed:
                        Text("Reads publication dates for Fill item fields on this Mac alongside Qwen3-VL 8B (one model loaded at a time).")
                    }
                }
                .font(.caption).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ap.managedItemFieldsText")
            .id(SettingsSearchDestination.itemModel)
            VStack(alignment: .leading, spacing: 4) {
                Text("Newspaper layout helper")
                NewspaperLayoutDownloadRow()
            }
            .id(SettingsSearchDestination.newspaperHelper)
            Text("App-managed models run one at a time, so a download never doubles the memory a run needs. The hand placer and the scanned-newspaper detector are with their switches in Settings › Advanced.")
                .font(.caption2).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Local models on this Mac (\(Int(SettingsLayerStore.thisMacMemoryGB.rounded())) GB memory)")
        }
        .accessibilityIdentifier("ap.settings.localModels")
    }
}
