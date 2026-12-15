import SwiftUI

struct IndividualModelDownloads: View {
    @ObservedObject private var storage = LocalAIStorageStatus.shared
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
            if let issue = storage.issue {
                Text(issue).fixedSize(horizontal: false, vertical: true)
            } else {
                localModelsSection
            }
        }
        .formStyle(.grouped)
        .disabled(storage.switching)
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
            Text("Frees up to \(Int(m.model.downloadGB.rounded())) GB. If this is your Reader, processing switches to Apple Vision.")
        }
        .confirmationDialog("Download Qwen3.5 4B?",
                            isPresented: $confirmItemFieldsDownload, titleVisibility: .visible) {
            Button("Download") { managedItemFieldsText.download() }
        } message: {
            Text(ManagedItemFieldsText.sizeNote + " From Hugging Face (Apache 2.0).")
        }
        .confirmationDialog("Remove Qwen3.5 4B?",
                            isPresented: $confirmItemFieldsRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await managedItemFieldsText.remove() } }
        } message: {
            Text("Frees about 3.1 GB. Removes this folder’s publication date helper.")
        }
    }

    // MARK: Managed page readers (W49.proc-managed-local-ocr)

    @ViewBuilder private func managedOCRRow(_ m: ManagedOCRModel, recommended: Bool) -> some View {
        let state = managedOCR.state(m)
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(recommended ? "\(m.pick.name) (recommended)" : m.pick.name) {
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
                            Text("Current Reader").foregroundStyle(.primary)
                        } else if m.canBeDefaultReader {
                            Button("Use as Reader") { managedOCR.use(m) }
                                .accessibilityIdentifier("ap.managedOCR.use.\(m.shortID)")
                        }
                        Button("Remove…") { confirmOCRRemove = m }
                            .accessibilityIdentifier("ap.managedOCR.remove.\(m.shortID)")
                    }
                }
            }
            readerMetrics(m)
            if m == .ovisOCR3 {
                Text("For individual photographs of print and typescript. Choose OvisOCR3 from the page menu in Process Files. See Local model benchmarks for setup.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.managedOCR.ovisocr3.pageUsage")
            }
            Group {
                switch state {
                case .installing(let status, _): Text(status)
                case .failed(let why): Text(why)
                case .removing: Text("Removing…")
                case .notInstalled where managedOCR.partial.contains(m): Text("Download resumes where it left off.")
                case .notInstalled, .installed: EmptyView()
                }
            }
            .font(.caption).foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.managedOCR.\(m.shortID)")
    }

    private func readerMetrics(_ model: ManagedOCRModel) -> some View {
        let routeID: String = switch model {
        case .qwen35_9B: "qwen3.5-9b-mlx4"
        case .qwen3VL8B: "qwen3-vl-8b-mlx4"
        case .lightOnOCR3_4B: "lightonocr-3-4b-mlx8"
        case .ovisOCR3: "ovisocr3-bf16"
        }
        // W46.model-sweep-photo-layout's 96 staged photographs, with the app's 4,096-token cap.
        let score = model == .ovisOCR3 ? 92.07 : SettingsRouteTable.bundled?.stage("reading")?.route(routeID)?.strict("overall")
        return HStack(spacing: 16) {
            readerMetric("Download", systemImage: "arrow.down.circle",
                         value: "\(model.model.downloadGB.formatted(.number.precision(.fractionLength(0...1)))) GB")
                .accessibilityIdentifier("ap.managedOCR.metric.download")
            readerMetric("Speed", systemImage: "speedometer", value: "\(Int(model.pick.secondsPerPage.rounded())) s/page")
                .accessibilityIdentifier("ap.managedOCR.metric.speed")
            readerMetric("Quality", systemImage: "text.badge.checkmark",
                         value: score.map { "\(Int($0.rounded()))/100" } ?? "Unavailable")
                .help("Overall text match on test pages. Failed pages score zero.")
                .accessibilityIdentifier("ap.managedOCR.metric.quality")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.managedOCR.metrics.\(model.shortID)")
    }

    private func readerMetric(_ name: String, systemImage: String, value: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.secondary)
                Text(value).fontWeight(.medium).monospacedDigit()
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.secondary)
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(value)")
    }

    // MARK: Local models

    @ViewBuilder private var localModelsSection: some View {
        Section {
            if ManagedGemma.supportedArchitecture {
                let offered = ManagedOCRModel.offered()
                ForEach(offered) { m in managedOCRRow(m, recommended: m == offered.first) }
                if offered.isEmpty {
                    Text("Downloadable readers need at least 16 GB of memory.")
                        .font(.caption).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Link("Local model benchmarks", destination: Handbook.Section.localModels.url)
                        .accessibilityIdentifier("ap.settings.localModelBenchmarks")
                }
            } else {
                Text("Downloadable readers and specialized models require Apple silicon.")
                    .font(.caption)
            }
        } header: {
            Text("Page readers")
        }
        .id(SettingsSearchDestination.readers)
        .accessibilityIdentifier("ap.settings.individualModels")
        if ManagedGemma.supportedArchitecture {
            specializedModelsSection
        }
    }

    private var specializedModelsSection: some View {
        Section {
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
                    else if !gemma.installed && ManagedGemma.supported { Text("8 GB download") }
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
                    case .notInstalled where ManagedItemFieldsText.supported:
                        Text(managedItemFieldsText.partial ? "Download resumes where it left off." : "3.1 GB download")
                    case .notInstalled, .installed: EmptyView()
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
        } header: {
            Text("Specialized models")
        }
    }
}
