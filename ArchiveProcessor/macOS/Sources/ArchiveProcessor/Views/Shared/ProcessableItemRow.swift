import SwiftUI
import ArchiveCoreUI
import ProcessorCore

// MARK: - Shared status badge (Files SF-symbol set ⇄ Live colored dot)

/// Leading status indicator, driven by the shared `ItemState`. `.icon` renders the Process-Files
/// SF-Symbol set; `.dot` renders the Live-Capture colored dot. Both derive from the same state, so the
/// two panes stay visually in sync. `succeededNoText` is amber (a warning), never red.
struct StatusBadge: View {
    enum Style { case icon, dot }
    let state: ItemState
    var style: Style = .icon

    var body: some View {
        switch style {
        case .icon: iconBody
        case .dot:
            Circle().fill(color).frame(width: 6, height: 6)
        }
    }

    @ViewBuilder
    private var iconBody: some View {
        switch state {
        case .processing:
            ProgressView().scaleEffect(0.6)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
        case .succeededNoText:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).font(.caption)
        case .succeededPlaceholderImage:
            // Filed, but the scan is missing from the PDF (W23.h5) — a photo-shaped amber warning.
            Image(systemName: "photo.badge.exclamationmark.fill").foregroundStyle(.orange).font(.caption)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.caption)
        case .removed:
            Image(systemName: "trash.circle.fill").foregroundStyle(.secondary).font(.caption)
        case .pending:
            Image(systemName: "circle").foregroundStyle(.tertiary).font(.caption)
        }
    }

    /// Dot color (Live style). Mirrors the old `phaseColor` mapping, plus amber for `succeededNoText`.
    var color: Color {
        switch state {
        case .pending: return .secondary
        case .processing(let label): return label.hasPrefix("Tag") ? .blue : .orange
        case .succeeded: return .green
        case .succeededNoText, .succeededPlaceholderImage: return .orange
        case .failed: return .red
        case .removed: return .secondary
        }
    }
}

// MARK: - Closure-backed action handler

/// Lets a pane supply its action handler as a closure instead of conforming a class to the protocol.
struct ItemActionHandler: ProcessableItemActions {
    let handler: @MainActor (ItemAction, String) -> Void
    func perform(_ action: ItemAction, on itemID: String) { handler(action, itemID) }
}

// MARK: - Shared row (the union of the two panes' rows)

/// One compact row rendering any `ProcessableItem`. Collapsed by default so the common case stays small;
/// expands inline (on selection) to an OCR-text preview + an action-button row built from
/// `availableActions`. Shows a failure reason and adds an amber line for
/// `succeededNoText` / `succeededPlaceholderImage`, now available to both panes.
struct ProcessableItemRow: View {
    let item: any ProcessableItem
    var badgeStyle: StatusBadge.Style = .icon
    var isExpanded: Bool = false
    var isFocused: Bool = false
    /// Files pane: when true, applied tags render as a capsule list below the row (final-review layout);
    /// when false, up to two applied tags render inline after the classification capsule.
    var showTagsList: Bool = false
    let actions: ProcessableItemActions
    var isReadingFiles = false
    /// True only when a scheduled automatic fallback pass will still retry this failed row (S-326).
    var willAutoFallback = false
    var canRetryFile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                StatusBadge(state: item.state, style: badgeStyle)
                    .frame(width: 14, alignment: .center)
                Text(item.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let rotation = item.rotationDegrees, rotation != 0 {
                    Text("Rotated \(rotation)°")
                        .font(.caption2)
                        .help("Rotation applied when processing this file.")
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15))
                        .foregroundStyle(.primary)
                        .clipShape(Capsule())
                }
                if let classification = item.classification {
                    Text(classification.displayName)
                        .font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(classificationColor(classification).opacity(0.15))
                        .foregroundStyle(.primary)
                        .clipShape(Capsule())
                }
                if !showTagsList, !item.appliedTags.isEmpty {
                    Text(item.appliedTags.prefix(2).joined(separator: " \u{00B7} "))
                        .font(.caption2).foregroundStyle(.primary).lineLimit(1)
                }
            }

            // Applied-tags capsule list (Files final-review layout).
            if showTagsList, !item.appliedTags.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(item.appliedTags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                .padding(.leading, 22)
            }

            // Secondary line: subtitle (page count / classification name) + provider·model.
            if item.subtitle != nil || item.providerModel != nil {
                HStack(spacing: 6) {
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.caption2).foregroundStyle(.primary)
                    }
                    if item.subtitle != nil && item.providerModel != nil {
                        Text("·").font(.caption2).foregroundStyle(.primary)
                    }
                    if let pm = item.providerModel {
                        Text(pm).font(.caption2).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 22)
            }

            // Wrap the reason so it stays legible in a narrow panel. The status icon marks the failed item.
            if case .failed = item.state, let msg = failureText {
                VStack(alignment: .leading, spacing: 2) {
                    if isReadingFiles && willAutoFallback {
                        // W50.beta2-proc-r5-local-pipeline-parity / S-326: quiet note only when a fallback pass is actually scheduled.
                        Text(OCRFailurePresentation.setAsideNote)
                            .font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ap.files.setAside")
                    } else {
                        Text(OCRFailurePresentation.plainReason(errorCode: item.errorCode, errorMessage: item.errorMessage)
                             .nonEmpty ?? msg)
                            .font(.caption2).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ap.files.failureReason")
                        if OCRFailurePresentation.hasTechnicalDetails(errorCode: item.errorCode, errorMessage: item.errorMessage) {
                            DisclosureGroup("Details") {
                                Text(msg).font(.caption2).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.caption2)
                            .accessibilityIdentifier("ap.files.failureDetails")
                        }
                        if let hint = Self.remediationHint(errorCode: item.errorCode, errorMessage: item.errorMessage,
                                                          whileProcessing: isReadingFiles, canRetryFile: canRetryFile) {
                            Text(hint)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ap.files.remediationHint")
                        }
                    }
                }
                .padding(.leading, 22)
            } else if case .succeededNoText = item.state {
                Text("No readable text was found — filed as image-only. Click this row to inspect or re-run with a different reader.")
                    .font(.caption2).foregroundStyle(.orange)
                    .padding(.leading, 22)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.files.remediationHint")
            } else if case .succeededPlaceholderImage = item.state {
                Text("Filed, but the original scan could NOT be embedded — the PDF has a placeholder image page. The source photo was KEPT in the Backup Folder; re-run the page to get the image into the archive.")
                    .font(.caption2).foregroundStyle(.orange)
                    .padding(.leading, 22)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // W49.proc-fix-s045 — beside the line above: the document filed, but its tagging call failed.
            if let warning = item.warningMessage, !isFailed {
                Text(warning)
                    .font(.caption2).foregroundStyle(.orange)
                    .padding(.leading, 22)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isExpanded { expandedDetail }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(classificationBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.accentColor, lineWidth: 2)
                .opacity(isFocused ? 1 : 0)
        )
    }

    // MARK: Expanded detail (OCR text preview + action buttons)

    @ViewBuilder
    private var expandedDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let text = item.ocrText, !text.isEmpty {
                GroupBox {
                    ScrollView {
                        Text(String(text.prefix(500)))
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 140)
                }
            }
            if !item.availableActions.isEmpty {
                let id = item.itemID
                FlowLayout(spacing: 6) {
                    ForEach(item.availableActions, id: \.self) { action in
                        Button {
                            actions.perform(action, on: id)
                        } label: {
                            Label(action.label, systemImage: action.systemImage)
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(.leading, 22)
        .padding(.top, 2)
    }

    // MARK: Styling helpers (shared with the old FileRowView)

    /// The failure line text: prefer the OCR error message (+ code), else the failure-kind label.
    private var failureText: String? {
        if let msg = item.errorMessage, !msg.isEmpty {
            if let code = item.errorCode, !code.isEmpty { return "\(msg) (\(code))" }
            return msg
        }
        if case .failed(let kind) = item.state { return kind.label }
        return nil
    }

    /// Plain-English remediation note explaining why a file was skipped or failed and what to do next (W52.ux-processor-calm).
    static func remediationHint(errorCode: String?, errorMessage: String? = nil,
                                whileProcessing: Bool = false, canRetryFile: Bool = false) -> String? {
        // W50.rc-proc-vertical-cjk-warning: a vertical page Vision could not read names the readers that can.
        if errorMessage == VerticalScript.message { return VerticalScript.failureHint }
        switch errorCode {
        case "not_a_pdf_in_reocr_run":
            return "Why skipped: “PDFs that already have text” is on in Settings › Advanced, which only accepts PDFs. Turn it off to read image files."
        case "pdf_render_failed":
            return "Why failed: the PDF page could not be rendered as an image. Check whether the file opens in Preview."
        case "pdf_write_failed", "pdf_output_missing":
            return "Why failed: the output PDF could not be saved. Check free disk space and folder permissions."
        default:
            break
        }
        return OCRFailurePresentation.retryHint(whileProcessing: whileProcessing, canRetryFile: canRetryFile)
    }

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    private var classificationBackground: Color {
        guard let classification = item.classification else { return .clear }
        switch classification {
        case .documentStart: return .blue.opacity(0.06)
        case .documentContinuation: return .green.opacity(0.06)
        case .boxLabel: return .red.opacity(0.06)
        case .folderLabel: return .purple.opacity(0.06)
        }
    }

    private func classificationColor(_ c: DocumentClassification) -> Color {
        switch c {
        case .boxLabel: return .red
        case .folderLabel: return .purple
        case .documentStart: return .blue
        case .documentContinuation: return .gray
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
