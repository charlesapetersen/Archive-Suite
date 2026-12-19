import AppKit
import SwiftUI

/// One file row in Scanned PDFs mode: status, determinate page progress, before → after size, contextual password
/// field (only for locked PDFs), and expandable/copyable run notes (W52.proc-pdf-ui).
struct ScannedPDFJobRow: View {
    let job: ScannedPDFJob
    let isLocked: Bool
    let isRunning: Bool
    let initialPassword: String
    let onPasswordCommit: (String) -> Void
    let onRemove: () -> Void
    let onReveal: (URL) -> Void

    @State private var passwordText: String
    @State private var showsNotes = false

    init(job: ScannedPDFJob, isLocked: Bool, isRunning: Bool, initialPassword: String,
         onPasswordCommit: @escaping (String) -> Void, onRemove: @escaping () -> Void,
         onReveal: @escaping (URL) -> Void) {
        self.job = job
        self.isLocked = isLocked
        self.isRunning = isRunning
        self.initialPassword = initialPassword
        self.onPasswordCommit = onPasswordCommit
        self.onRemove = onRemove
        self.onReveal = onReveal
        _passwordText = State(initialValue: initialPassword)
    }

    private var needsPasswordField: Bool {
        // A typed password keeps the field: the first keystroke takes the file out of `.needsPassword`.
        job.status == .needsPassword || isLocked || !passwordText.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                statusIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.source.lastPathComponent)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 8) {
                        Text(statusLabel)
                            .font(.caption)
                            .foregroundStyle(statusColor)
                        if job.pageCount > 0 {
                            Text(job.pageCount == 1 ? "1 page" : "\(job.pageCount) pages")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let sizeSummary {
                            Text(sizeSummary)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("ap.scannedPDF.row.sizes")
                        }
                    }
                }
                Spacer(minLength: 8)
                if job.status == .succeeded, let output = job.output {
                    Button {
                        onReveal(output)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
                }
                if !isRunning {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from list")
                    .accessibilityLabel("Remove \(job.source.lastPathComponent)")
                }
            }

            if job.status == .running {
                if job.fraction > 0 {
                    ProgressView(value: job.fraction, total: 1.0)
                        .progressViewStyle(.linear)
                } else {
                    // Never show an indeterminate sweeping bar (owner UI convention, 2026-12-15).
                    HStack(spacing: 6) {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                        Text(job.message.isEmpty ? "Starting…" : job.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if needsPasswordField && !isRunning {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    // Applied as typed: clicking Start or Retry Failed does not take focus from the field on macOS, so
                    // a password applied only on Return or on leaving the field was lost (S-339). Untouched, the field
                    // writes nothing.
                    SecureField("Password", text: $passwordText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .onChange(of: passwordText) { _, typed in onPasswordCommit(typed) }
                        .accessibilityIdentifier("ap.scannedPDF.row.password")
                }
            }

            if !job.message.isEmpty && job.status != .running {
                Text(job.message)
                    .font(.caption)
                    .foregroundStyle(job.status == .failed ? .red : (job.status == .needsPassword ? .orange : .secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !job.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Button {
                            showsNotes.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showsNotes ? "chevron.down" : "chevron.right")
                                    .font(.caption2)
                                Text(job.notes.count == 1 ? "1 note" : "\(job.notes.count) notes")
                                    .font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ap.scannedPDF.row.notesToggle")

                        if showsNotes {
                            Button("Copy Notes") {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(job.notes.joined(separator: "\n"), forType: .string)
                            }
                            .font(.caption)
                            .buttonStyle(.link)
                            .accessibilityIdentifier("ap.scannedPDF.row.copyNotes")
                        }
                    }

                    if showsNotes {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(job.notes.enumerated()), id: \.offset) { _, note in
                                Text("• \(note)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.leading, 14)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.scannedPDF.row")
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch job.status {
        case .queued:
            Image(systemName: "doc.text").foregroundStyle(.secondary)
        case .running:
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(Color.accentColor)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "stop.circle").foregroundStyle(.secondary)
        case .skipped:
            Image(systemName: "forward.circle").foregroundStyle(.secondary)
        case .needsPassword:
            Image(systemName: "lock.fill").foregroundStyle(.orange)
        }
    }

    private var statusLabel: String {
        switch job.status {
        case .queued: return "Ready"
        case .running: return job.fraction > 0 ? "\(Int((job.fraction * 100).rounded()))%" : "Working"
        case .succeeded: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .skipped: return "Skipped"
        case .needsPassword: return "Password needed"
        }
    }

    private var statusColor: Color {
        switch job.status {
        case .succeeded: return .green
        case .failed: return .red
        case .needsPassword: return .orange
        default: return .secondary
        }
    }

    private var sizeSummary: String? {
        guard let before = job.beforeBytes, let after = job.afterBytes else { return nil }
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        return "\(fmt.string(fromByteCount: before)) → \(fmt.string(fromByteCount: after))"
    }
}
