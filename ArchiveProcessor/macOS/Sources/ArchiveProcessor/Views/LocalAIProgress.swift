import ProcessorCore
import SwiftUI

/// The planner, wizard and Process Files follow the same manager lifetimes.
/// Only the supervisor knows which of the queued MLX models has the current turn.
@MainActor
struct LocalAIObservation: DynamicProperty {
    @ObservedObject var storage = LocalAIStorageStatus.shared
    @ObservedObject private var ocr = ManagedLocalOCR.shared
    @ObservedObject private var segmenter = ManagedSpecialist.segmenter
    @ObservedObject private var fields = ManagedSpecialist.publication
    @ObservedObject private var gemma = ManagedGemma.shared
    @ObservedObject var newspaper = NewspaperLayoutDownload.shared
    @ObservedObject var scans = NewspaperLayoutDownload.scans

    var inventory: LocalAIInventory { LocalAIInventory() }
}

struct LocalAIProgress: View {
    let identifier: String
    @ObservedObject private var supervisor = LocalModelSupervisor.shared
    private var localAI = LocalAIObservation()

    @State private var dismissed: String?

    var body: some View {
        let failure = localAI.inventory.failures.first
        Group {
            if let model = supervisor.installingModel {
                row(model.name, mb: Int((model.downloadGB * 1000).rounded()), fraction: supervisor.downloadFraction)
            }
            if case .fetching(let fraction) = localAI.newspaper.state {
                row("Newspaper layout", mb: localAI.newspaper.transferMB, fraction: fraction, suffix: ".layout")
            }
            if case .fetching(let fraction) = localAI.scans.state {
                row("Scanned newspaper layout", mb: localAI.scans.transferMB, fraction: fraction, suffix: ".scans")
            }
            if let failure, failure != dismissed {
                HStack(alignment: .top) {
                    Text(failure + " Check Settings › Models.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(identifier + ".failure")
                    Button { dismissed = failure } label: {
                        Label("Dismiss download message", systemImage: "xmark.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onChange(of: failure) { dismissed = nil }
    }

    private func row(_ name: String, mb: Int, fraction: Double?, suffix: String = "") -> some View {
        let progress = LocalModelProgress(totalMB: mb, fraction: fraction)
        let status = progress.fraction.map { "Downloading · \(Int($0 * 100))%" } ?? "Preparing software"
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(name) · \(status) · about \(LocalAIDownload.size(progress.remainingMB)) left")
                .font(.callout).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier + suffix)
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Downloading \(name)")
                    .id(name)
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityLabel("Preparing software for \(name)")
            }
        }
    }
}
