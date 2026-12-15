import Combine
import Foundation
import ProcessorCore

/// Keeps all the clients looking at the same store after a selection or a volume change.
/// Selecting a different store never migrates files, changes the Reader or queues work.
@MainActor
final class LocalAIStorageStatus: ObservableObject {
    static let shared = LocalAIStorageStatus()
    @Published private(set) var issue = LocalModelStorage.shared.issue
    @Published private(set) var folder = LocalModelStorage.shared.externalPath
    @Published private(set) var switching = false

    func refresh(changedFolder: Bool = false) {
        let previous = issue
        issue = LocalModelStorage.shared.issue
        folder = LocalModelStorage.shared.externalPath
        if issue != nil {
            LocalModelSupervisor.shared.weightsUnavailable()
            NewspaperLayoutDownload.shared.cancel()
            NewspaperLayoutDownload.scans.cancel()
        }
        let reset = changedFolder || previous != issue
        ManagedLocalOCR.shared.refresh(changedFolder: reset)
        ManagedSpecialist.publication.refresh(changedFolder: reset)
        ManagedSpecialist.segmenter.refresh(changedFolder: reset)
        if reset || (folder != nil && LocalModelSupervisor.runtimeInstalled && !ManagedGemma.shared.installed) {
            ManagedGemma.shared.refresh()
        }
        NewspaperLayoutDownload.shared.refresh()
        NewspaperLayoutDownload.scans.refresh()
    }

    func select(_ folder: URL?) async throws {
        guard !switching, !LocalAIInventory().busy else { throw LocalModelStorage.Failure.busy }
        switching = true
        defer { switching = false }
        try await LocalModelSupervisor.shared.setWeightsFolder(folder)
        refresh(changedFolder: true)
    }
}

extension LocalAIPlan.Model {
    var reader: ManagedOCRModel? {
        switch self {
        case .qwen9: .qwen35_9B
        case .qwenVL: .qwen3VL8B
        case .lightOn: .lightOnOCR3_4B
        case .ovis: .ovisOCR3
        default: nil
        }
    }

    @MainActor var title: String {
        switch self {
        case .layout: "Newspaper layout"
        case .segmenter: "Document breaks"
        case .gemma: ManagedGemma.model.name
        case .publication: ManagedSpecialist.publication.model.name
        default: reader?.model.name ?? ""
        }
    }
}

/// Snapshot used for both preview and confirmation. The managers own the tasks even
/// after Settings closes. Their supervisor serializes MLX installations.
@MainActor
struct LocalAIInventory {
    typealias Model = LocalAIPlan.Model
    var sizes: [Model: Int] = [:]
    var installed: Set<Model> = []
    /// A portable folder may have complete weights before this Mac has the support software.
    var needsSoftware: Set<Model> = []
    var downloading: Set<Model> = []
    var busy = false
    var failures: [String] = []

    init() {
        let offered = ManagedOCRModel.offered()
        func record(_ model: Model, _ managed: LocalModelSupervisor.Model, _ state: ManagedLocalOCR.State) {
            sizes[model] = Int((managed.downloadGB * 1000).rounded())
            if LocalModelStorage.shared.externalPath != nil, !LocalModelSupervisor.runtimeInstalled,
               LocalModelSupervisor.hasDownloadedWeights(managed) {
                installed.insert(model)
                needsSoftware.insert(model)
            }
            switch state {
            case .installed: installed.insert(model)
            case .installing: downloading.insert(model); busy = true
            case .removing: busy = true
            case .failed(let why): failures.append("\(model.title) — \(why)")
            case .notInstalled: break
            }
        }
        for model in Model.allCases {
            guard let reader = model.reader, offered.contains(reader) else { continue }
            record(model, reader.model, ManagedLocalOCR.shared.state(reader))
        }
        if ManagedSpecialist.publication.supported {
            record(.publication, ManagedSpecialist.publication.model, ManagedSpecialist.publication.state)
        }
        let gemma = ManagedGemma.shared
        if ManagedGemma.supported {
            record(.gemma, ManagedGemma.model, gemma.installed ? .installed : .notInstalled)
            if gemma.installing { downloading.insert(.gemma); busy = true }
            else if let issue = gemma.installStatus { failures.append(issue) }
        }
        if ManagedGemma.supportedArchitecture {
            sizes[.layout] = NewspaperDetector.ppDocLayoutV3.weightsMB
            switch NewspaperLayoutDownload.shared.state {
            case .installed: installed.insert(.layout)
            case .fetching: downloading.insert(.layout); busy = true
            case .failed(let why): failures.append(why)
            case .idle: break
            }
            switch NewspaperLayoutDownload.scans.state {
            case .fetching: busy = true
            case .failed(let why): failures.append("Scanned newspaper layout — \(why)")
            default: break
            }
        }
        let segmenter = ManagedSpecialist.segmenter
        if segmenter.supported {
            record(.segmenter, segmenter.model, segmenter.state)
        }
    }

    func plan(budgetGB: Double, enabled: Set<LocalAIPlan.Capability>) -> LocalAIPlan {
        LocalAIPlan(budgetMB: Int((min(32, max(0, budgetGB)) * 1000).rounded()),
                    enabled: enabled, sizes: sizes, installed: installed, downloading: downloading)
    }

    func savedPlan(_ d: UserDefaults = .standard) -> LocalAIPlan {
        let budget = d.object(forKey: DefaultsKeys.localAIWeightBudget) as? Double ?? 10
        return plan(budgetGB: budget, enabled: Self.enabled(omissions: d.string(forKey: DefaultsKeys.localAIOmissions) ?? ""))
    }

    static func enabled(omissions: String) -> Set<LocalAIPlan.Capability> {
        Set(LocalAIPlan.Capability.allCases).subtracting(
            omissions.split(separator: ",").compactMap { LocalAIPlan.Capability(rawValue: String($0)) })
    }

    /// Called synchronously after preflight and a successful save, on the main actor.
    fileprivate func start(_ plan: LocalAIPlan, setup: Model?) {
        let models = plan.downloads.filter { sizes[$0] != nil && !installed.contains($0) }
        for model in (setup.map { [$0] } ?? []) + models {
            switch model {
            case .layout: NewspaperLayoutDownload.shared.start()
            case .publication: ManagedSpecialist.publication.download()
            case .gemma: ManagedGemma.shared.download()
            case .segmenter: ManagedSpecialist.segmenter.download()
            default: if let reader = model.reader { ManagedLocalOCR.shared.download(reader) }
            }
        }
    }
}

/// Settings and Setup confirm the same models, location and space checks. Keep
/// the snapshot until the click, so a different folder or plan needs a new review.
@MainActor
struct LocalAIDownload: Equatable {
    let plan: LocalAIPlan
    let folder: String?
    let softwareSetup: LocalAIPlan.Model?

    init(plan: LocalAIPlan) {
        self.plan = plan
        folder = LocalModelStorage.shared.externalPath
        // Any MLX download also installs the shared software. Otherwise use a cached model to set it up.
        let cached = LocalAIInventory().needsSoftware
        softwareSetup = plan.downloads.contains(where: { $0 != .layout }) ? nil
            : LocalAIPlan.Model.allCases.first { cached.contains($0) && plan.selected.contains($0) }
    }

    var hasWork: Bool { !plan.downloads.isEmpty || softwareSetup != nil }
    var destination: String { folder ?? "this Mac’s Application Support folder" }

    var summary: String {
        let details = plan.downloads.isEmpty ? "The existing model files will be reused."
            : plan.downloads.map(\.title).joined(separator: " · ") + "\n"
                + "About \(Self.size(plan.downloadMB)) of model weights in \(destination)."
        return details + " " + softwareNote
    }

    static func size(_ mb: Int) -> String {
        mb < 1000 ? "\(mb) MB" : "\((Double(mb) / 1000).formatted(.number.precision(.fractionLength(0...2)))) GB"
    }

    private var softwareMB: Int {
        var mb = 0
        if softwareSetup != nil || plan.downloads.contains(where: { $0 != .layout }),
           !LocalModelSupervisor.runtimeInstalled {
            mb += Int(ManagedOCRModel.softwareGB * 1000)
        }
        if plan.downloads.contains(.layout), NewspaperDetector.ppDocLayoutV3.runtimeDownloadMB > 0 { mb += 433 }
        return mb
    }

    var softwareNote: String {
        let mb = softwareMB
        return mb == 0 ? "Support software stays on this Mac." : "Allow about \(Self.size(mb)) more on this Mac for shared software."
    }

    /// No suspension between validation, saving the wizard and dispatching
    /// to the managers. A failed save must never start background work.
    func confirm(budgetGB: Double, enabled: Set<LocalAIPlan.Capability>, save: () -> String? = { nil }) -> String? {
        let storage = LocalAIStorageStatus.shared
        let fresh = LocalAIInventory()
        guard !storage.switching, !fresh.busy else {
            return "Wait for the current model operation to finish, or choose to download later."
        }
        guard let root = try? LocalModelStorage.shared.weightsRoot() else {
            storage.refresh()
            return LocalModelStorage.Failure.unavailable.localizedDescription
        }
        guard self == LocalAIDownload(plan: fresh.plan(budgetGB: budgetGB, enabled: enabled)) else {
            return "The available models or folder changed. Review the selection and try again."
        }
        let internalDisk = URL.applicationSupportDirectory
        let location = folder == nil ? internalDisk : root
        let sharedDisk = LocalModelStorage.sharesRuntimeVolume(location)
        let support = softwareMB
        if let free = try? internalDisk.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free / 1_000_000 < support {
            return "Free up space on this Mac for the shared software."
        }
        if let free = try? location.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free / 1_000_000 < plan.downloadMB + (sharedDisk ? support : 0) {
            return "There isn’t enough space for these models. Reduce the limit or choose another drive."
        }
        if let error = save() { return error }
        fresh.start(plan, setup: softwareSetup)
        return nil
    }
}
