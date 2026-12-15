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
        if reset { ManagedGemma.shared.refresh() }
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
    var busy = false
    var failures: [String] = []

    init() {
        let offered = ManagedOCRModel.offered()
        func record(_ model: Model, _ gb: Double, _ state: ManagedLocalOCR.State) {
            sizes[model] = Int((gb * 1000).rounded())
            switch state {
            case .installed: installed.insert(model)
            case .installing, .removing: busy = true
            case .failed(let why): failures.append("\(model.title) — \(why)")
            case .notInstalled: break
            }
        }
        for model in Model.allCases {
            guard let reader = model.reader, offered.contains(reader) else { continue }
            record(model, reader.model.downloadGB, ManagedLocalOCR.shared.state(reader))
        }
        if ManagedSpecialist.publication.supported {
            record(.publication, ManagedSpecialist.publication.model.downloadGB, ManagedSpecialist.publication.state)
        }
        let gemma = ManagedGemma.shared
        if ManagedGemma.supported {
            record(.gemma, ManagedGemma.model.downloadGB, gemma.installed ? .installed : .notInstalled)
            if gemma.installing { busy = true }
            else if let issue = gemma.installStatus { failures.append(issue) }
        }
        if ManagedGemma.supportedArchitecture {
            sizes[.layout] = NewspaperDetector.ppDocLayoutV3.weightsMB
            switch NewspaperLayoutDownload.shared.state {
            case .installed: installed.insert(.layout)
            case .fetching: busy = true
            case .failed(let why): failures.append(why)
            case .idle: break
            }
            if case .fetching = NewspaperLayoutDownload.scans.state { busy = true }
        }
        let segmenter = ManagedSpecialist.segmenter
        if segmenter.supported {
            record(.segmenter, segmenter.model.downloadGB, segmenter.state)
        }
    }

    func plan(budgetGB: Double, enabled: Set<LocalAIPlan.Capability>) -> LocalAIPlan {
        LocalAIPlan(budgetMB: Int((min(32, max(0, budgetGB)) * 1000).rounded()),
                    enabled: enabled, sizes: sizes, installed: installed)
    }

    func start(_ plan: LocalAIPlan) {
        guard !busy, !LocalAIStorageStatus.shared.switching, LocalModelStorage.shared.issue == nil else { return }
        for model in plan.downloads where sizes[model] != nil && !installed.contains(model) {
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
