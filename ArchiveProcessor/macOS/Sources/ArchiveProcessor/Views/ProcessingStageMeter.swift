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
        self.fraction = total > 0 ? min(1, Double(completed) / Double(total)) : nil
        self.detail = detail
        let namesCount = stage == .taggingDocuments || stage == .datingDocuments
        self.completed = namesCount && total > 0 ? completed : nil
        self.total = namesCount && total > 0 ? total : nil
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
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // A slow stage moves its bar a hair at a time; the spinner shows the work is still going.
                if showsProgress {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                        .frame(width: 14, height: 14)
                        .accessibilityIdentifier("ap.ocr.activeSpinner")
                }
                Text(status)
                    .lineLimit(2, reservesSpace: true)
                    .help(status)
                    .accessibilityIdentifier("ap.ocr.activeStatus")
            }
        }
    }
}
