import SwiftUI
import VisionOCRKit

/// W46.layout-newspapers — the newspaper detector's download, which the user starts (nothing is fetched at install): VisionOCRKit's
/// `NewspaperLayout.download`, checked against the size and SHA-256 the app carries and moved into place whole, so a cancel
/// or a bad file leaves nothing half installed. One download at a time for each detector.
@MainActor
final class NewspaperLayoutDownload: ObservableObject {
    static let shared = NewspaperLayoutDownload(detector: .ppDocLayoutV3)
    static let scans = NewspaperLayoutDownload(detector: .docLayoutYOLO)

    enum State: Equatable {
        case idle
        case fetching(Double)
        case failed(String)
        case installed
    }

    @Published private(set) var state: State = .idle
    // The denominator includes any missing shared software at the start.
    // Recomputing it mid-transfer would drop that part once installed.
    private(set) var transferMB = 0
    private var task: Task<Void, Never>?
    private let detector: NewspaperDetector

    private init(detector: NewspaperDetector) {
        self.detector = detector
        refresh()
    }

    /// Bookmark changes and mount events invalidate even a previously installed state.
    func refresh() {
        guard task == nil else { return }
        let current = NewspaperDetector.storageProblem.map(State.failed)
            ?? (detector.isInstalled() ? .installed : .idle)
        if state != current { state = current }
    }

    func start() {
        refresh()
        guard task == nil, state == .idle else { return }
#if DEBUG
        let skipSpaceCheck = LocalModelSupervisor.serving.availableBytesOverride == nil
            && ProcessorUITestConfiguration.standsInManagedDownload
#else
        let skipSpaceCheck = false
#endif
        if !skipSpaceCheck {
            let internalDisk = URL.applicationSupportDirectory
            guard let location = try? LocalModelStorage.shared.weightsRoot() else {
                state = .failed(LocalModelStorage.shared.issue ?? LocalModelStorage.Failure.unavailable.localizedDescription)
                return
            }
            if let spaceIssue = LocalModelSupervisor.checkDiskSpace(
                weightsMB: detector.weightsMB, softwareMB: detector.runtimeDownloadMB,
                internalDisk: internalDisk, weightsLocation: location,
                sharedDisk: LocalModelStorage.sharesRuntimeVolume(location),
                availableBytes: LocalModelSupervisor.serving.availableBytes(at:)
            ) {
                state = .failed(spaceIssue)
                return
            }
        }
        transferMB = detector.downloadMB
        state = .fetching(0)
        task = Task {
            do {
#if DEBUG
                if ProcessorUITestConfiguration.standsInManagedDownload {
                    state = .fetching(0.5)
                    try await Task.sleep(for: .seconds(24 * 3600))
                    throw CancellationError()
                }
#endif
                try await detector.download { share in
                    Task { @MainActor in
                        // A whole percent at a time: the fetch reports every chunk.
                        guard case .fetching(let shown) = self.state, share - shown >= 0.01 else { return }
                        self.state = .fetching(share)
                    }
                }
                finish(detector.isInstalled() ? .installed : .failed("The download did not install."))
            } catch is CancellationError {
                finish(.idle)
            } catch {
                finish(.failed(error.localizedDescription))
            }
        }
    }

    func cancel() { task?.cancel() }

    private func finish(_ state: State) {
        self.state = NewspaperDetector.storageProblem.map(State.failed) ?? state
        task = nil
    }
}

/// Under the layout rule on the settings sheet, while the detector is not downloaded.
struct NewspaperLayoutDownloadRow: View {
    @ObservedObject private var download = NewspaperLayoutDownload.shared

    var body: some View {
        HStack(spacing: 8) {
            switch download.state {
            case .idle:
                Button("Download the newspaper layout helper (\(NewspaperDetector.ppDocLayoutV3.downloadMB) MB)") { download.start() }
            case .fetching(let share):
                ProgressView(value: share).frame(width: 160)
                Text("\(Int(share * 100))%").font(.caption).monospacedDigit()
                Button("Cancel") { download.cancel() }
            case .failed(let why):
                Text(why).font(.caption).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { download.start() }
            case .installed:
                Text("The newspaper layout helper is downloaded.").font(.caption).foregroundStyle(.primary)
            }
        }
        .accessibilityIdentifier("ap.sheet.newspaperLayoutDownload")
    }
}

/// W47.wh-yolo-scans — under the scanned-newspaper switch while its detector is not downloaded. Its weights' licence is
/// shown before anything is fetched (owner, call 12): an AGPL-3.0 model is offered only as a separate download.
struct ScanNewspaperLayoutDownloadRow: View {
    @ObservedObject private var download = NewspaperLayoutDownload.scans

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                switch download.state {
                case .idle:
                    Button("Download the scanned-newspaper layout helper (\(NewspaperDetector.docLayoutYOLO.downloadMB) MB)") { download.start() }
                case .fetching(let share):
                    ProgressView(value: share).frame(width: 160)
                    Text("\(Int(share * 100))%").font(.caption).monospacedDigit()
                    Button("Cancel") { download.cancel() }
                case .failed(let why):
                    Text(why).font(.caption).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { download.start() }
                case .installed:
                    Text("The scanned-newspaper layout helper is downloaded.").font(.caption).foregroundStyle(.primary)
                }
            }
            Text("Licence: DocLayout-YOLO's weights (juliozhao/DocLayout-YOLO-DocStructBench-imgsz1280-2501) are "
                 + "\(ScanNewspaperLayout.licence). They are downloaded separately and are not part of the app.")
                .font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("ap.sheet.scanNewspaperLayoutDownload")
    }
}
