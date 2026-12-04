import ProcessorCore
import SwiftUI

/// Compact bar shown in Archive Processor whenever one or more batches are queued
/// behind an active run (`W49.proc-run-queue`).
struct ProcessingQueueBar: View {
    @ObservedObject var store: ProcessingQueueStore
    /// What an unpaused queue waits for (`ProcessingRunQueue.wait`), nil when it is about to start its next batch.
    var wait: ProcessingRunQueue.Wait?

    /// W49.proc-run-queue-verify: what the queue is doing and what Stop does to it, in a line.
    private var note: String? {
        switch store.pauseReason {
        case .stop: return "Paused because the run stopped. Resume Queue starts the next batch."
        case .reopened: return "Saved when Archive Processor last quit. Resume Queue starts the next batch."
        case .user: return "Paused. Resume Queue starts the next batch when no run is going."
        case nil: break
        }
        switch wait {
        case .run: return "Starts when this run finishes. Stop also pauses the queue."
        case .review: return "Starts when this run’s review is finished. Stop also pauses the queue."
        case .recovery: return "Starts after the interrupted run or pending batch above is resumed or dismissed."
        case .listedFiles: return "Starts after the files listed below are processed or cleared."
        case .intake: return "Starts once the files being added are listed."
        case nil: return nil
        }
    }

    var body: some View {
        if !store.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label(
                        "Queued: \(store.batchCount) \(store.batchCount == 1 ? "batch" : "batches") (\(store.totalURLCount) \(store.totalURLCount == 1 ? "item" : "items"))",
                        systemImage: store.isPaused ? "pause.circle" : "list.bullet.rectangle"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(store.isPaused ? .orange : .secondary)

                    Spacer()

                    Button(store.isPaused ? "Resume Queue" : "Pause Queue") {
                        store.togglePause()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityIdentifier("ap.runQueue.pauseToggle")

                    Button("Clear") {
                        store.clearWaiting()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ap.runQueue.note")
                }

                ForEach(store.waiting.prefix(4)) { batch in
                    HStack(spacing: 6) {
                        Text(batch.label)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            store.remove(id: batch.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove from queue")
                    }
                }
                if store.batchCount > 4 {
                    Text("+ \(store.batchCount - 4) more queued…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain)   // its note and buttons keep their own identifiers
            .accessibilityIdentifier("ap.runQueue.bar")
        }
    }
}
