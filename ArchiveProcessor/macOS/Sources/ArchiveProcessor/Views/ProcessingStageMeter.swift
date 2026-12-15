import SwiftUI

struct ProcessingStageProgress: Equatable {
    enum Stage: String {
        case readingPages = "Reading pages…"
        case classifyingPages = "Classifying pages…"
        case proposingBoundaries = "Proposing document boundaries…"
        case detectingLabels = "Identifying box and folder photos…"
        case readingLabels = "Reading box and folder labels…"
        case namingCollections = "Identifying collection names…"
        case writingPDFs = "Writing PDFs and searchable text…"
    }

    let stage: Stage
    let fraction: Double?
    let detail: String?

    var label: String {
        [stage.rawValue, detail].compactMap { $0 }.joined(separator: " ")
    }

    init(_ stage: Stage, completed: Int = 0, total: Int = 0, detail: String? = nil) {
        self.stage = stage
        self.fraction = total > 0 ? min(1, Double(completed) / Double(total)) : nil
        self.detail = detail
    }
}

struct ProcessingStageMeter: View {
    let stage: ProcessingStageProgress?
    let status: String
    let showsProgress: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsProgress {
                ProgressView(value: stage?.fraction)
                    .progressViewStyle(.linear)
                    .accessibilityLabel(stage?.stage.rawValue ?? status)
                    .accessibilityIdentifier("ap.ocr.activeProgress")
            }
            // Keep the file list steady when a longer pause or diagnostic replaces the stage label.
            Text(status)
                .lineLimit(2, reservesSpace: true)
                .help(status)
                .accessibilityIdentifier("ap.ocr.activeStatus")
        }
    }
}
