import ProcessorCore
import SwiftUI

/// Compact bar shown in Archive Processor whenever one or more batches are queued
/// behind an active run (`W49.proc-run-queue`).
struct ProcessingQueueBar: View {
    @ObservedObject var store: ProcessingQueueStore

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

                    Button("Clear") {
                        store.clearWaiting()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            .accessibilityIdentifier("ap.runQueue.bar")
        }
    }
}
