import ProcessorCore
import SwiftUI

struct SettingsModelsTab: View {
    @Binding var advanced: Bool
    @ObservedObject private var storage = LocalAIStorageStatus.shared

    var body: some View {
        VStack(spacing: 0) {
            Picker("Local AI on this Mac", selection: $advanced) {
                Text("Storage & capabilities").tag(false)
                Text("Advanced").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.top, 12)
            .accessibilityIdentifier("ap.models.tabs")
            if advanced { IndividualModelDownloads() }
            else { LocalAISettings() }
        }
        .onAppear { storage.refresh() }
    }
}

/// A download planner, independent of the Reader and the processing switches.
struct LocalAISettings: View {
    var inWizard = false
    typealias Feature = LocalAIPlan.Capability
    @ObservedObject private var storage = LocalAIStorageStatus.shared
    private var localAI = LocalAIObservation()
    @AppStorage(DefaultsKeys.localAIWeightBudget) private var budget = 10.0
    @AppStorage(DefaultsKeys.localAIOmissions) private var omissions = Feature.alternatives.rawValue
    @State private var confirmation: LocalAIDownload?
    @State private var problem: String?

    private var enabled: Set<Feature> {
        Set(Feature.allCases).subtracting(omissions.split(separator: ",").compactMap { Feature(rawValue: String($0)) })
    }

    private func binding(_ feature: Feature) -> Binding<Bool> {
        Binding(get: { enabled.contains(feature) }, set: { include in
            var next = enabled
            if include { next.insert(feature) } else { next.remove(feature) }
            omissions = Feature.allCases.filter { !next.contains($0) }.map(\.rawValue).joined(separator: ",")
        })
    }

    var body: some View {
        let inventory = localAI.inventory
        let plan = inventory.plan(budgetGB: budget, enabled: enabled)
        Group {
            if inWizard {
                VStack(alignment: .leading, spacing: 10) { sections(plan, inventory) }
            } else {
                Form { sections(plan, inventory) }.formStyle(.grouped)
            }
        }
        .onAppear { if inWizard { storage.refresh() } }
        .confirmationDialog("Download the selected models?", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible, presenting: confirmation) { approved in
                Button("Download") {
                    problem = approved.confirm()
                }
            } message: { approved in
                Text(approved.summary)
            }
        .alert("Local AI on this Mac", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    @ViewBuilder private func sections(_ plan: LocalAIPlan, _ inventory: LocalAIInventory) -> some View {
        if ManagedGemma.supportedArchitecture {
            Section("Local AI on this Mac") {
                HStack {
                    Text("Space for models").accessibilityIdentifier("ap.settings.localModels")
                    Slider(value: $budget, in: 0...32, step: 0.5)
                        .accessibilityLabel("Model storage in GB")
                        .accessibilityIdentifier("ap.models.budget")
                    Text("\(budget.formatted()) GB").monospacedDigit().frame(width: 65, alignment: .trailing)
                }
                .id(SettingsSearchDestination.models)
                if let issue = storage.issue {
                    Text(issue).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else {
                    summary(plan, inventory)
                }
            }
            if inWizard { folderSection(inventory) }
            Section("Include in this download") {
                ForEach(Feature.allCases, id: \.self) { feature in
                    if feature != .alternatives || enabled.contains(.reading) {
                        capability(feature, plan, inventory)
                    }
                }
                Text("These choices only plan downloads. Choose your reader and turn features on separately. Lowering the limit keeps existing files.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !inWizard { folderSection(inventory) }
        } else {
            Section("Local AI on this Mac") {
                Text("Downloadable readers and specialized models require Apple silicon.")
                    .id(SettingsSearchDestination.models)
            }
            .accessibilityIdentifier("ap.settings.localModels")
        }
    }

    @ViewBuilder private func summary(_ plan: LocalAIPlan, _ inventory: LocalAIInventory) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                let next = inventory.downloading.isEmpty
                    ? "\(LocalAIDownload.size(plan.downloadMB)) to add"
                    : "\(inventory.downloading.count) downloading or queued"
                Text("About \(LocalAIDownload.size(plan.installedMB)) installed · \(next)")
                    .help("Estimates for completed models in this plan. Partial downloads and separate Advanced tools may take additional space.")
                    .monospacedDigit().accessibilityIdentifier("ap.models.estimate")
                Spacer()
                if inventory.busy {
                    Text("Cancel in Advanced").font(.caption)
                } else {
                    Button("Download…") { confirmation = LocalAIDownload(plan: plan) }
                        .disabled(plan.downloads.isEmpty || storage.switching)
                        .accessibilityIdentifier("ap.models.download")
                }
            }
            if inventory.busy { LocalAIProgress(identifier: "ap.models.progress") }
            if Double(plan.installedMB) > budget * 1000 {
                Text("Already over the limit. Existing downloads will stay in place.").font(.caption)
            } else if !plan.downloads.isEmpty {
                Text(LocalAIDownload(plan: plan).softwareNote).font(.caption).foregroundStyle(.secondary)
            }
            if plan.downloads.contains(.gemma) { Link("Gemma terms", destination: ManagedGemmaBanner.termsURL).font(.caption) }
            if !inventory.busy, let failure = inventory.failures.first {
                Text(failure + " See Advanced for details.").font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func capability(_ feature: Feature, _ plan: LocalAIPlan, _ inventory: LocalAIInventory) -> some View {
        let (name, status) = description(feature, plan, inventory)
        return HStack {
            Toggle(name, isOn: binding(feature)).toggleStyle(.checkbox)
                .accessibilityIdentifier("ap.models.\(feature.rawValue)")
            Spacer()
            if enabled.contains(feature), storage.issue == nil {
                Text(status).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func description(_ feature: Feature, _ plan: LocalAIPlan, _ inventory: LocalAIInventory) -> (String, String) {
        func status(_ model: LocalAIPlan.Model) -> String {
            if inventory.installed.contains(model) { return "Installed" }
            if inventory.downloading.contains(model) { return "Downloading or queued" }
            guard let mb = inventory.sizes[model] else { return "Unavailable on this Mac" }
            return plan.downloads.contains(model) ? "Included" : "Needs \(LocalAIDownload.size(mb))"
        }
        switch feature {
        case .reading:
            let reader = LocalAIPlan.Model.allCases.first { $0.batchReader && plan.selected.contains($0) }
            let hint = reader.map(status) ?? (plan.selected.contains(.ovis) ? "Individual photos only" : status(.lightOn))
            return ("Page reading", hint)
        case .newspapers: return ("Newspaper layout", status(.layout))
        case .breaks: return ("Document breaks", status(.segmenter))
        case .dates:
            let hint: String
            switch (plan.selected.contains(.qwenVL), plan.selected.contains(.publication)) {
            case (true, true) where !inventory.downloading.isDisjoint(with: [.qwenVL, .publication]):
                hint = "Downloading or queued"
            case (true, true): hint = inventory.installed.isSuperset(of: [.qwenVL, .publication]) ? "Installed" : "Included"
            case (true, false): hint = "Images only · publication dates need 3.1 GB more"
            case (false, true): hint = "Publication dates only"
            case (false, false): hint = status(.publication)
            }
            return ("Dates & item details", hint)
        case .labels: return ("Box & folder labels", status(.gemma))
        case .alternatives: return ("Additional readers", "Individual photos, handwriting and alternative readings")
        }
    }

    private func folderSection(_ inventory: LocalAIInventory) -> some View {
        Section("Model folder") {
            HStack {
                Text(storage.folder ?? "On this Mac").lineLimit(1).truncationMode(.middle)
                    .help(storage.folder ?? "Application Support")
                Spacer()
                if storage.folder != nil { Button("Use This Mac") { select(nil) } }
                Button("Choose Folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    panel.prompt = "Use Folder"
                    if panel.runModal() == .OK, let url = panel.url { select(url) }
                }
                .accessibilityIdentifier("ap.models.folder")
            }
            .disabled(inventory.busy || storage.switching)
            Text("Choose a folder on an external drive to store weights there. Existing files stay in their original folder. Reconnect the drive to use its models. Python and support software stay on this Mac.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if storage.issue != nil { Button("Check Again") { storage.refresh() } }
        }
    }

    private func select(_ url: URL?) {
        Task {
            do { try await storage.select(url) }
            catch { problem = error.localizedDescription }
        }
    }
}
