import Combine
import Foundation
import ProcessorCore

/// W49.proc-managed-local-ocr — the page readers the app downloads and runs itself, with no server to install. The
/// curated set is the local route's measured picks (`LocalModelRoute.picks`), each pinned to the revision the bench
/// read: Qwen3.5 9B (91.95 NES on the owner's 96, the best reader measured on a Mac) and Qwen3-VL 8B (89.68), against
/// Apple Vision's 83.07. Gemma 3 12B is not offered: it read the 96 at 52.5 (`segbench-results/ocr-gemma3-12b.md`).
/// The raw value is stored in `DefaultsKeys.gatewayManagedModel`.
enum ManagedOCRModel: String, CaseIterable, Identifiable, Sendable {
    case qwen35_9B = "mlx-community/Qwen3.5-9B-4bit"
    case qwen3VL8B = "mlx-community/Qwen3-VL-8B-Instruct-4bit"
    case lightOnOCR3_4B = "prithivMLmods/LightOnOCR-3-4B-MLX/8bit"
    case ovisOCR3 = "ATH-MaaS/OvisOCR3"

    var id: String { rawValue }
    var canBeDefaultReader: Bool { LocalModelRoute.automaticPicks.contains(pick) }
    /// For accessibility identifiers.
    var shortID: String {
        switch self {
        case .qwen35_9B: "qwen35-9b"
        case .qwen3VL8B: "qwen3vl-8b"
        case .lightOnOCR3_4B: "lightonocr3-4b"
        case .ovisOCR3: "ovisocr3"
        }
    }

    /// The address a managed gateway carries. Nothing is sent to it: the supervisor gives each request its worker's.
    static let baseURL = "app-managed://this-mac"

    var benchmarkRouteID: String {
        switch self {
        case .qwen35_9B: "qwen3.5-9b-mlx4"
        case .qwen3VL8B: "qwen3-vl-8b-mlx4"
        case .lightOnOCR3_4B: "lightonocr-3-4b-mlx8"
        case .ovisOCR3: "ovisocr3-bf16"
        }
    }

    var pick: LocalModelRoute.Pick {
        switch self {
        case .qwen35_9B: LocalModelRoute.qwen35_9B4
        case .qwen3VL8B: LocalModelRoute.qwen3VL8B4
        case .lightOnOCR3_4B: LocalModelRoute.lightOnOCR3_4B8
        case .ovisOCR3: LocalModelRoute.ovisOCR3
        }
    }

    /// Revisions as `ocr_mac_local.py` and `rotation_routes.py` read them; peaks the whole process's on the 18 GB M3
    /// Pro (`ocr-mac-local*.md`, 99 full pages; in-app 4-line scratch proofs peaked at 7.95 GB for Qwen3.5 9B,
    /// 7.71 GB for Qwen3-VL 8B, and 7.24 GB for LightOnOCR-3 4B); downloads measured on this Mac (Qwen3.5 9B: 5.98 GB /
    /// 5.57 GiB, W49.proc-managed-ocr-9b-check; Qwen3-VL 8B: 5.8 GB / 5.4 GiB; LightOnOCR-3 4B 8-bit: 5.16 GB / 4.81 GiB,
    /// W49.proc-kind-split-mac-fu).
    var model: LocalModelSupervisor.Model {
        switch self {
        case .qwen35_9B:
            LocalModelSupervisor.Model(name: "Qwen3.5 9B", repo: rawValue,
                                       revision: "8b2b98c00a6b4d291155e4890773ca8f769aee53", peakGB: 9.1, downloadGB: 6.0)
        case .qwen3VL8B:
            LocalModelSupervisor.Model(name: "Qwen3-VL 8B", repo: rawValue,
                                       revision: "defcdea7cc7a4b0858fea563cbbce171d328e457", peakGB: 8.4, downloadGB: 5.8)
        case .lightOnOCR3_4B:
            LocalModelSupervisor.Model(name: "LightOnOCR-3 4B", repo: "prithivMLmods/LightOnOCR-3-4B-MLX",
                                       revision: "e93084acf44a380776866b23b122f48fe47cab7f", peakGB: 7.9, downloadGB: 5.2,
                                       subpath: "8bit")
        case .ovisOCR3:
            LocalModelSupervisor.Model(name: "OvisOCR3", repo: rawValue,
                                       revision: "5b252386ba615bd464a5a26597560eaba87dae5c",
                                       peakGB: pick.memoryGiB, downloadGB: 1.7)
        }
    }

    /// The shared software (uv, Python and mlx-vlm), measured: about 1.3 GB, once for every model.
    static let softwareGB = 1.3

    /// What it needs, said before the download starts.
    var sizeNote: String {
        let m = model
        return "\(Self.gb(m.downloadGB)) GB download · up to \(Self.gb(m.downloadGB + Self.softwareGB)) GB disk space "
            + "· \(Self.gb(m.peakGB)) GB memory in use."
    }

    var downloadNote: String {
        sizeNote + " From Hugging Face (Apache 2.0)."
    }

    private static func gb(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// The models this Mac can run, recommended first. OvisOCR3 is a page choice on the measured 18 GB class and up.
    static func offered(memoryGB: Double? = nil) -> [ManagedOCRModel] {
        guard ManagedGemma.supportedArchitecture else { return [] }
#if DEBUG
        let memoryGB = memoryGB ?? ProcessorUITestConfiguration.managedOCRMemoryGB ?? LocalModelRoute.thisMacMemoryGB
#else
        let memoryGB = memoryGB ?? LocalModelRoute.thisMacMemoryGB
#endif
        let suggested = LocalModelRoute.picks(memoryGB: memoryGB).compactMap { p in allCases.first { $0.pick == p } }
        return memoryGB >= 18 ? suggested + [.ovisOCR3] : suggested
    }

    static func stored(_ d: UserDefaults = .standard) -> ManagedOCRModel? {
        ManagedOCRModel(rawValue: d.string(forKey: DefaultsKeys.gatewayManagedModel) ?? "")
    }

    /// W49.proc-managed-mac-image-calls — the Mac's page-image calls to Qwen3-VL 8B (the date search in
    /// `DateRoute.runLocal`, the image half of `ItemFieldExtractor`'s `.mac` call). With the app's own copy installed,
    /// the request goes to its worker through `LocalModelSupervisor.withEndpoint` (its secret, one model loaded, one
    /// request at a time); otherwise to the mlx-vlm server only with internal storage. The body and its
    /// limits are the caller's either way. A managed failure throws, which the callers read as no reply.
    static func sendImageCall(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let supervisor = await LocalModelSupervisor.serving
        let model = qwen3VL8B.model
        guard await supervisor.isInstalled(model) else {
            // An external store must not turn a managed request into a server-side model fetch.
            if await supervisor.usesExternalWeights { throw LocalModelSupervisor.Failure.runtime }
            return try await supervisor.withExternalServerTurn(named: model.name) {
                try await NetworkSession.data(for: request, policy: .nonIdempotent, maxRetries: 0, followRedirects: false)
            }
        }
        return try await supervisor.withEndpoint(model) { url, secret in
            var pointed = request
            pointed.url = url
            pointed.setValue(secret, forHTTPHeaderField: "Authorization")
            return try await NetworkSession.data(for: pointed, policy: .nonIdempotent, maxRetries: 0, followRedirects: false)
        }
    }

    /// W49.proc-managed-item-fields-text — the Mac item-field call's Qwen3.5 4B text half (publication date).
    /// With the app's own Qwen3.5 4B installed, routes through `LocalModelSupervisor.withEndpoint` (one model loaded at
    /// a time, never beside Qwen3-VL 8B); otherwise falls back to the mlx-vlm server at 127.0.0.1:8080 only with internal storage.
    static func sendItemFieldTextCall(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let supervisor = await LocalModelSupervisor.serving
        let model = LocalModelSupervisor.qwen35_4b
        guard await supervisor.isInstalled(model) else {
            // An external store must not turn a managed request into a server-side model fetch.
            if await supervisor.usesExternalWeights { throw LocalModelSupervisor.Failure.runtime }
            return try await supervisor.withExternalServerTurn(named: model.name) {
                try await NetworkSession.data(for: request, policy: .nonIdempotent, maxRetries: 0, followRedirects: false)
            }
        }
        return try await supervisor.withEndpoint(model) { url, secret in
            var pointed = request
            pointed.url = url
            pointed.setValue(secret, forHTTPHeaderField: "Authorization")
            return try await NetworkSession.data(for: pointed, policy: .nonIdempotent, maxRetries: 0, followRedirects: false)
        }
    }
}

/// Independent download state for each specialist, sharing the supervisor and its selected store.
@MainActor
final class ManagedSpecialist: ObservableObject {
    static let segmenter = ManagedSpecialist(model: LocalSegmenter.model,
        supported: ManagedGemma.supportedArchitecture && LocalSegmenter.defaultWeightsPublished)
    static let publication = ManagedSpecialist(model: LocalModelSupervisor.qwen35_4b,
                                                supported: supportsPublicationDates)

    private static var supportsPublicationDates: Bool {
        guard ManagedGemma.supportedArchitecture else { return false }
#if DEBUG
        let memoryGB = ProcessorUITestConfiguration.managedOCRMemoryGB ?? LocalModelRoute.thisMacMemoryGB
#else
        let memoryGB = LocalModelRoute.thisMacMemoryGB
#endif
        return memoryGB >= 16
    }

    @Published private(set) var state: ManagedLocalOCR.State = .notInstalled
    @Published private(set) var partial = false
    private var installation: Task<Void, Never>?
    private let supervisor: LocalModelSupervisor

    let model: LocalModelSupervisor.Model
    let supported: Bool

    init(model: LocalModelSupervisor.Model, supported: Bool, supervisor: LocalModelSupervisor = .shared) {
        self.model = model
        self.supported = supported
        self.supervisor = supervisor
        refresh()
    }

    func refresh(changedFolder: Bool = false) {
        guard installation == nil, state != .removing else { return }
        if !changedFolder, case .failed = state, !supervisor.isInstalled(model) { return }
        state = supervisor.isInstalled(model) ? .installed : .notInstalled
        partial = state == .notInstalled && supervisor.downloadedBytes(model) > 0
    }

    func download() {
        guard installation == nil, state != .removing, supported || KeychainHelper.isHeadlessTestMode else { return }
        do {
            if let spaceIssue = try supervisor.spaceError(for: model) {
                state = .failed(spaceIssue)
                return
            }
        } catch {
            state = .failed(supervisor.storageIssue ?? error.localizedDescription)
            return
        }
        state = .installing("Preparing the download…", nil)
        installation = Task {
            defer { installation = nil }
            do {
                try await supervisor.install(model) { step in
                    guard case .installing = self.state else { return }
                    self.state = switch step {
                    case .waiting: .installing("Waiting for another model’s download to finish…", nil)
                    case .software: .installing("Installing shared software…", nil)
                    case .model(let share): .installing("Downloading \(self.model.name)…", share)
                    }
                }
                state = .installed
                partial = false
            } catch {
                if supervisor.downloadedBytes(model) > 0 { partial = true }
                if case LocalModelSupervisor.Failure.insufficientSpace(let message) = error {
                    state = .failed(message)
                } else {
                    state = Task.isCancelled || error is CancellationError
                        ? .failed("Download cancelled. What arrived is kept; Download again resumes it.")
                        : .failed(supervisor.storageIssue ?? "The model could not be downloaded. Check your connection and free disk space, then try again.")
                }
            }
        }
    }

    func cancel() { installation?.cancel() }
    func cancelAll() { installation?.cancel() }

    func remove() async {
        guard installation == nil, state != .removing else { return }
        let before = state
        state = .removing
        do {
            try await supervisor.remove(model)
            state = .notInstalled
            partial = false
        } catch LocalModelSupervisor.Failure.installing {
            state = before
        } catch {
            state = supervisor.isInstalled(model) ? before
                : .failed("The model could not be removed completely. Quit the app and try again.")
        }
    }
}

/// The downloads, removals and failures the operator sees for the managed page readers. `LocalModelSupervisor` installs
/// and runs them; this keeps each one's state for Settings › Models.
@MainActor
final class ManagedLocalOCR: ObservableObject {
    static let shared = ManagedLocalOCR()

    enum State: Equatable {
        case notInstalled
        case installing(String, Double?)
        case failed(String)
        case installed
        case removing
    }

    @Published private(set) var states: [ManagedOCRModel: State] = [:]
    /// Models with a download's files left on disk but not installed (a cancel or a failure): Remove deletes them.
    @Published private(set) var partial: Set<ManagedOCRModel> = []
    private var installations: [ManagedOCRModel: Task<Void, Never>] = [:]
    private let supervisor: LocalModelSupervisor

    init(supervisor: LocalModelSupervisor = .shared) {
        self.supervisor = supervisor
        refresh()
    }

    func refresh(changedFolder: Bool = false) {
        for m in ManagedOCRModel.allCases where installations[m] == nil && state(m) != .removing {
            if !changedFolder, case .failed = state(m), !supervisor.isInstalled(m.model) { continue }
            partial.remove(m)
            states[m] = supervisor.isInstalled(m.model) ? .installed : .notInstalled
            if states[m] == .notInstalled, supervisor.downloadedBytes(m.model) > 0 { partial.insert(m) }
        }
    }

    func state(_ m: ManagedOCRModel) -> State { states[m] ?? .notInstalled }

    /// Downloads the model (and the shared software, if it is missing). Also the retry after a failure: the installer
    /// keeps what already arrived and fetches the rest.
    func download(_ m: ManagedOCRModel) {
        guard installations[m] == nil, state(m) != .removing, ManagedOCRModel.offered().contains(m) || KeychainHelper.isHeadlessTestMode else { return }
        do {
            if let spaceIssue = try supervisor.spaceError(for: m.model) {
                states[m] = .failed(spaceIssue)
                return
            }
        } catch {
            states[m] = .failed(supervisor.storageIssue ?? error.localizedDescription)
            return
        }
        states[m] = .installing("Preparing the download…", nil)
        installations[m] = Task {
            defer { installations[m] = nil }
            do {
                try await supervisor.install(m.model) { step in
                    guard case .installing = self.states[m] else { return }
                    self.states[m] = switch step {
                    case .waiting: .installing("Waiting for another model’s download to finish…", nil)
                    case .software: .installing("Installing the reader’s software…", nil)
                    case .model(let share): .installing("Downloading \(m.model.name)…", share)
                    }
                }
                states[m] = .installed
                partial.remove(m)
            } catch {
                if supervisor.downloadedBytes(m.model) > 0 { partial.insert(m) }
                // A Reader chosen before its download finished (Local HD) is not left on a model that never arrived.
                let d = UserDefaults.standard
                if supervisor.storageIssue == nil, ManagedOCRModel.stored(d) == m, d.bool(forKey: DefaultsKeys.useGateway), !supervisor.isInstalled(m.model) {
                    ReaderChoice.appleVision.apply(d)
                }
                states[m] = Task.isCancelled || error is CancellationError
                    ? .failed("Download cancelled. What arrived is kept; Download again resumes it.")
                    : .failed(supervisor.storageIssue ?? Self.failure(error))
            }
        }
    }

    func cancel(_ m: ManagedOCRModel) { installations[m]?.cancel() }

    /// Cancels every in-flight download task (e.g. on app termination, S-058).
    func cancelAll() { for m in Array(installations.keys) { installations[m]?.cancel() } }

    /// Removes the model's files. If it was the Reader, Apple Vision becomes the Reader, so a run never waits on a model
    /// that is gone.
    func remove(_ m: ManagedOCRModel, defaults d: UserDefaults = .standard) async {
        guard installations[m] == nil, state(m) != .removing else { return }
        let before = state(m)
        states[m] = .removing
        do {
            try await supervisor.remove(m.model)
            states[m] = .notInstalled
            partial.remove(m)
        } catch let error as LocalModelStorage.Failure {
            states[m] = .failed(error.localizedDescription)
            return
        } catch LocalModelSupervisor.Failure.installing {
            states[m] = before
            return
        } catch {
            states[m] = supervisor.isInstalled(m.model) ? before
                : .failed("The model could not be removed completely. Quit the app and try again.")
            if supervisor.isInstalled(m.model) || supervisor.storageIssue != nil { return }
        }
        if ManagedOCRModel.stored(d) == m {
            if d.bool(forKey: DefaultsKeys.useGateway) { ReaderChoice.appleVision.apply(d) }
            d.set("", forKey: DefaultsKeys.gatewayManagedModel)
        }
    }

    /// Makes the installed model the Reader.
    func use(_ m: ManagedOCRModel, defaults d: UserDefaults = .standard) {
        guard m.canBeDefaultReader, state(m) == .installed else { return }
        ReaderChoice.managed(m).apply(d)
    }

    private static func failure(_ error: Error) -> String {
        if case LocalModelSupervisor.Failure.insufficientSpace(let message) = error {
            return message
        }
        if (error as? URLError)?.code == .notConnectedToInternet {
            return "You’re offline. Reconnect to the internet and try the download again."
        }
        let reason = switch error as? LocalModelSupervisor.Failure {
        case .runtime, .installer: "The installer could not be prepared."
        case .software: "The reader's software could not be installed."
        case .model: "The model could not be downloaded."
        case .tooLarge: "The model needs more memory than this Mac can spare."
        default: "The model could not be set up."
        }
        return reason + " Check your connection and free disk space, then try again."
    }
}
