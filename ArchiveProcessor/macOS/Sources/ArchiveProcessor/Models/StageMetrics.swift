import Darwin
import Foundation

/// A Process Files run and its structured child tasks share one recorder. No URLs, prompts,
/// filenames, credentials or user-defined gateway/model strings enter the public log.
final class StageMetrics: @unchecked Sendable {
    @TaskLocal static var current: StageMetrics?
    @TaskLocal static var managedRequest = false

    private struct Stage {
        let name: String
        var start = ContinuousClock.now
        var elapsed = Duration.zero
        var calls: [String: Int] = [:]
        var loads = 0
        var appPeak: UInt64 = 0
        var workerPeak: UInt64 = 0

        func summary(inputs: Int) -> String {
            let duration = elapsed.components
            let seconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
            let locale = Locale(identifier: "en_US_POSIX")
            let wall = String(format: "%.2f", locale: locale, seconds)
            let perInput = inputs > 0 ? String(format: "%.3f", locale: locale, seconds / Double(inputs)) : "-"
            let models = calls.keys.sorted().map { "\($0)×\(calls[$0]!)" }.joined(separator: ", ")
            return "\(name) | \(models.isEmpty ? "-" : models) | \(calls.values.reduce(0, +)) | \(wall)"
                + " | \(appPeak / 1_000_000) | \(workerPeak / 1_000_000) | \(perInput) | \(loads)"
        }
    }

    static let header = "stage | model | calls | wall_s | app_MB | worker_MB | s/input | loads"
    private let lock = NSLock()
    private var stage: Stage?
    private weak var worker: Process?
    private var completed: [String: Stage] = [:]
    private var order: [String] = []
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))

    // Normalize each stage by the same run size, including skipped and failed inputs.
    private let inputs: Int
    init(inputs: Int = 0) {
        self.inputs = inputs
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
    }

    deinit { timer.cancel() }

    var lines: [String] { lock.withLock { order.compactMap { completed[$0]?.summary(inputs: inputs) } } }

    func finish() {
        transition(to: nil)
        timer.cancel()
        for line in lines {
            ProcessorLog.pipeline.notice("\(Self.header, privacy: .public) — \(line, privacy: .public)")
        }
    }

    func transition(to name: String?) {
        lock.withLock { transitionLocked(to: name) }
    }

    func endIfCurrent(_ name: String) {
        lock.withLock {
            if stage?.name == name { transitionLocked(to: nil) }
        }
    }

    private func transitionLocked(to name: String?) {
        guard name != stage?.name else { return }
        sampleLocked()
        if var stage {
            stage.elapsed += stage.start.duration(to: .now)
            if completed[stage.name] == nil { order.append(stage.name) }
            completed[stage.name] = stage
        }
        stage = name.map { completed[$0] ?? Stage(name: $0) }
        stage?.start = .now
        sampleLocked()
    }

    func call(_ model: String) {
        lock.withLock { stage?.calls[model, default: 0] += 1 }
    }

    func observe(_ process: Process, loaded: Bool) {
        lock.withLock {
            worker = process
            if loaded { stage?.loads += 1 }
            sampleLocked()
        }
    }

    func sample() { lock.withLock { sampleLocked() } }

    // Sample current physical footprint including GPU allocations, never a process lifetime
    // high-water mark carried over from an earlier stage or a previous run.
    private func sampleLocked() {
        guard let active = stage else { return }
        stage?.appPeak = max(active.appPeak, Self.bytes(getpid()))
        if let worker, worker.isRunning {
            stage?.workerPeak = max(active.workerPeak, Self.bytes(worker.processIdentifier))
        }
    }

    private static func bytes(_ pid: pid_t) -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? info.ri_phys_footprint : 0
    }
}
