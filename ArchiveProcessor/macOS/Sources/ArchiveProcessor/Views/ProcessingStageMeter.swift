import SwiftUI

struct ProcessingStageProgress: Equatable {
    enum Stage: String {
        case readingPages = "Reading pages…"
        case retryingPages = "Trying another reader…"
        case classifyingPages = "Classifying pages…"
        case proposingBoundaries = "Proposing document boundaries…"
        case detectingLabels = "Identifying box and folder photos…"
        case readingLabels = "Reading box and folder labels…"
        case namingCollections = "Identifying collection names…"
        case writingPDFs = "Writing PDFs and searchable text…"
        case taggingDocuments = "Tagging documents"
        case datingDocuments = "Dating documents"
    }

    let stage: Stage
    let fraction: Double?
    let detail: String?
    /// The count a stage that names it in its label ("Tagging documents (3 of 70)…") shows.
    private let completed: Int?
    private let total: Int?

    var label: String {
        if let completed, let total { return "\(stage.rawValue) (\(completed) of \(total))…" }
        return [stage.rawValue, detail].compactMap { $0 }.joined(separator: " ")
    }

    init(_ stage: Stage, completed: Int = 0, total: Int = 0, detail: String? = nil) {
        self.stage = stage
        self.fraction = total > 0 ? Double(min(total, max(0, completed))) / Double(total) : nil
        self.detail = detail
        let namesCount = stage == .taggingDocuments || stage == .datingDocuments
        self.completed = namesCount && total > 0 ? completed : nil
        self.total = namesCount && total > 0 ? total : nil
    }

    /// Determinate stage progress from a pre-weighted 0…1 fraction (e.g. multi-PDF runs and multi-reader fallback passes, S-306).
    init(_ stage: Stage, fraction: Double, detail: String? = nil) {
        self.stage = stage
        self.fraction = min(1, max(0, fraction))
        self.detail = detail
        self.completed = nil
        self.total = nil
    }
}

struct ProcessingStageMeter: View {
    let stage: ProcessingStageProgress?
    let status: String
    let showsProgress: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsProgress {
                Group {
                    if let stage, let fraction = stage.fraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .accessibilityLabel(stage.stage.rawValue)
                            .accessibilityIdentifier("ap.ocr.activeProgress")
                            .id(stage.stage)
                    } else {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .scaleEffect(0.7)
                            .accessibilityLabel(stage?.stage.rawValue ?? status)
                            .accessibilityIdentifier("ap.ocr.activeSpinner")
                    }
                }
                // Keep the Files pane steady when a stage gains or loses a count.
                .frame(height: 16)
            }
            Text(status)
                .lineLimit(2, reservesSpace: true)
                .help(status)
                .accessibilityIdentifier("ap.ocr.activeStatus")
        }
    }
}
