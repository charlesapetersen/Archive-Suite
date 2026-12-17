import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import ImageIO

// MARK: - File Row (Process Files) — thin adapter over the shared ProcessableItemRow

/// Adapts the Files pane's `(url, job, presetClassification)` inputs into the shared `ProcessableItem`
/// read model and renders the shared row. Behavior/appearance are preserved: same status icons, same
/// classification capsule/tint, same rotation badge, same applied-tags layout, same red failure line.
struct FileRowView: View {
    let url: URL
    let job: OCRJob?
    let appliedTags: [String]
    var showTags: Bool = false
    var isFocused: Bool = false
    var isReOCRSource: Bool = false
    var isReadingFiles = false
    var willAutoFallback = false
    /// Per-item actions (populated for the Files disclosure); empty by default so the row stays compact.
    var actions: ProcessableItemActions = ItemActionHandler { _, _ in }
    var isExpanded: Bool = false
    /// Live Capture segmentation to show before a job exists (falls back to `job.classification`).
    var presetClassification: DocumentClassification? = nil
    @AppStorage(DefaultsKeys.taggingModeRaw) private var taggingModeRaw: String = TaggingMode.automatic.rawValue
    @AppStorage(DefaultsKeys.datingEnabled) private var savedDatingEnabled: Bool?
    @AppStorage(DefaultsKeys.segmentationApproach) private var segmentationApproachRaw: String =
        SegmentationApproach.defaultApproach.rawValue

    /// Document start/continuation only mean something when a model proposes the segmentation (per page in
    /// Automatic + Manual, or the window segmenter). When the user segments in the combined window, or with
    /// No-tagging / Copy-source, they are user-defined or unused, so they shouldn't clutter the file pane.
    /// Box/folder markers always show.
    private func shows(_ c: DocumentClassification) -> Bool {
        if c == .documentStart || c == .documentContinuation {
            return SegmentationPlan.resolve(
                tagging: TaggingMode.fromPreference(taggingModeRaw),
                approach: SegmentationApproach(rawValue: segmentationApproachRaw) ?? .defaultApproach,
                datingEnabled: TaggingMode.datingPreference(savedDatingEnabled, taggingRaw: taggingModeRaw)
            ).reviewShowsDocumentClasses
        }
        return true
    }

    var body: some View {
        ProcessableItemRow(item: fileItem, badgeStyle: .icon, isExpanded: isExpanded,
                           isFocused: isFocused, showTagsList: showTags, actions: actions,
                           isReadingFiles: isReadingFiles, willAutoFallback: willAutoFallback,
                           canRetryFile: !isReOCRSource && job?.status == .failed)
    }

    /// Build the normalized read model from this row's inputs.
    private var fileItem: FileItem {
        let cls = job?.classification ?? presetClassification
        let shownClass = (cls != nil && shows(cls!)) ? cls : nil
        return FileItem(url: url, job: job, shownClassification: shownClass, appliedTags: appliedTags,
                        availableActions: isExpanded ? Self.filesActions(for: job, isReOCRSource: isReOCRSource, isReadingFiles: isReadingFiles) : [])
    }

    /// Actions a Files row offers. Retry/rotation only make sense for a failed OCR; every row can
    /// view text / reclassify during review.
    static func filesActions(for job: OCRJob?, isReOCRSource: Bool = false, isReadingFiles: Bool = false) -> [ItemAction] {
        if isReOCRSource { return job?.result?.text != nil ? [.viewText] : [] }
        var acts: [ItemAction] = []
        if job?.status == .failed && !isReadingFiles {
            acts.append(contentsOf: [.retry, .changeRotation])
        }
        // viewText/reclassify only make sense when an OCR job exists for this row.
        if job != nil {
            if job?.result?.text != nil { acts.append(.viewText) }
            acts.append(.reclassify)
        }
        return acts
    }
}

/// Files-pane adapter: maps an `OCRJob` (+ source URL / preset classification) into a `ProcessableItem`.
struct FileItem: ProcessableItem {
    let itemID: String
    let title: String
    let subtitle: String?
    let state: ItemState
    let classification: DocumentClassification?
    let rotationDegrees: Int?
    let ocrText: String?
    let errorMessage: String?
    let errorCode: String?
    let providerModel: String?
    let availableActions: [ItemAction]
    let appliedTags: [String]

    init(url: URL, job: OCRJob?, shownClassification: DocumentClassification?,
         appliedTags: [String],
         availableActions: [ItemAction] = []) {
        self.itemID = job?.id.uuidString ?? url.path
        self.title = url.lastPathComponent
        // W50.rc-proc-vertical-cjk-warning: a vertical page Vision read a few characters of says so on its row (one it
        // read nothing of says so in its error), ahead of a newspaper layout note.
        self.subtitle = job?.result?.readPoorly?.verticalScript == true
            ? VerticalScript.rowNote : job?.result?.newspaperLayout?.summary
        self.state = Self.state(for: job)
        self.classification = shownClassification
        self.rotationDegrees = (job?.result?.rotationDegrees).flatMap { $0 != 0 ? $0 : nil }
        self.ocrText = job?.result?.text
        self.errorMessage = job?.result?.errorMessage
        self.errorCode = job?.result?.errorCode
        self.providerModel = nil    // Files pane historically doesn't surface provider·model here
        self.availableActions = availableActions
        self.appliedTags = appliedTags
    }

    private static func state(for job: OCRJob?) -> ItemState {
        guard let job else { return .pending }
        switch job.status {
        case .pending: return .pending
        case .processing: return .processing(label: "OCR…")
        case .succeeded: return .succeeded   // Files: succeeded ⟺ text != nil (see handleOCRResult)
        // 2026-07-29 — this used "errorMessage == nil" as a proxy for "the model returned nothing", which is
        // FALSE wherever a failure sets no message. The result was that a routing skip and a failed output
        // WRITE both surfaced as "No OCR text", blaming the model for neither of its own faults. An owner lost
        // two .jpg files to exactly that. `.ocrEmpty` is now reserved for its literal meaning — a result came
        // back and it had no text — and `.noOutput` (which already existed here, unused) carries the cases
        // where nothing was written at all.
        case .failed:
            guard let r = job.result else { return .failed(.noOutput) }   // never even reached OCR
            guard let _ = r.errorMessage else { return .failed(.ocrEmpty) }   // a result, but no text
            switch r.errorCode {
            case "not_a_pdf_in_reocr_run", "pdf_render_failed", "pdf_write_failed", "pdf_output_missing":
                return .failed(.noOutput)      // OCR was fine (or never ran) — no file was produced
            default:
                return .failed(.provider)      // a genuine provider/transport error
            }
        case .removed: return .removed
        }
    }
}

// MARK: - Per-item text viewer (Files pane inline disclosure)

struct FileTextViewerSheet: View {
    let text: String?
    let errorMessage: String?
    var flaggedPage: FlaggedOCRPage? = nil
    var isRebuiltPDF = false
    var onImproveOCR: (() -> Void)? = nil
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(flaggedPage?.name() ?? "OCR Text").font(.title2).fontWeight(.semibold)
            if let page = flaggedPage {
                if !isRebuiltPDF || page.number != nil {
                    ArchiveThumbnail(url: page.sourceURL, framed: true, pdfPageIndex: page.number.map { $0 - 1 })
                        .frame(maxWidth: .infinity, maxHeight: 260)
                        .accessibilityLabel("Source scan")
                }
                Text(isRebuiltPDF ? "OCR Text for the Whole PDF" : "OCR Text").font(.headline)
            }
            if let text, !text.isEmpty {
                ScrollView {
                    Text(text)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            } else {
                Text("No OCR text was returned for this file.")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let errorMessage, !errorMessage.isEmpty {
                GroupBox("Error") {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                if let onImproveOCR {
                    Button("Improve OCR…", action: onImproveOCR)
                        .accessibilityIdentifier("ap.ocr.improveInspectedPage")
                }
                Spacer()
                Button("Done") { onDismiss() }
                    .prominentButtonStyle()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 480)
    }
}
