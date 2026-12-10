import ArchiveCoreUI
import ProcessorCore
import SwiftUI

/// Compact bar shown in Archive Processor whenever one or more batches are queued
/// behind an active run (`W49.proc-run-queue`).
struct ProcessingQueueBar: View {
    @ObservedObject var store: ProcessingQueueStore
    /// What an unpaused queue waits for (`ProcessingRunQueue.wait`), nil when it is about to start its next batch.
    var wait: ProcessingRunQueue.Wait?
    var isActive: Bool

    @State private var selectedID: UUID?
    @State private var preview: URL?
    @State private var showsFilter = false
    @State private var query = ""
    @FocusState private var batchesFocused: Bool
    @State private var filterFocused = false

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
        if let warning = store.saveWarning {
            Label(warning, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("ap.runQueue.saveWarning")
        }
        if !store.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    // The count is primary text so it reads at 4.5:1 in Light; only the icon carries the paused
                    // orange (W50.rc2-proc-contrast: orange text measured 2.12:1).
                    Label {
                        Text("Queued: \(store.batchCount) \(store.batchCount == 1 ? "batch" : "batches") (\(store.totalURLCount) \(store.totalURLCount == 1 ? "item" : "items"))")
                    } icon: {
                        Image(systemName: store.isPaused ? "pause.circle" : "list.bullet.rectangle")
                            .foregroundStyle(store.isPaused ? .orange : .secondary)
                    }
                    .font(.caption.weight(.semibold))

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
                        .accessibilityIdentifier("ap.runQueue.note")
                }

                if showsFilter {
                    NavigationFilter("Filter Waiting Batches", query: $query, focus: $filterFocused,
                                     resume: focusBatches, close: closeFilter)
                }
                VStack(spacing: 6) {
                    ForEach(displayedBatches) { batch in
                        HStack(spacing: 6) {
                            Text(batch.label)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedID = batch.id; focusBatches() }
                                .accessibilityAddTraits(selectedID == batch.id ? .isSelected : [])
                                .accessibilityIdentifier("ap.runQueue.batch.\(batch.label)")
                            Button {
                                store.remove(id: batch.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(batch.label) from queue")
                            .help("Remove from queue")
                        }
                        .background(batch.id == selectedID ? Color.accentColor.opacity(0.18) : .clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                    }
                    if displayedBatches.isEmpty {
                        Text("No matching batches").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .focusable(isActive)
                .focused($batchesFocused)
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard batchesFocused, press.isUnmodifiedNavigationKey else { return .ignored }
                    move(press.key == .upArrow ? -1 : 1)
                    return .handled
                }
                if !showsFilter && store.batchCount > displayedBatches.count {
                    Text("+ \(store.batchCount - displayedBatches.count) more queued…")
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
            .filePreviewSheet($preview, onDismiss: focusBatches)
            .windowNavigation(isActive && (batchesFocused || filterFocused || showsFilter) ? navigation : [:],
                              contentFocused: batchesFocused, filterFocused: filterFocused)
            .onChange(of: isActive) { _, active in
                if !active {
                    batchesFocused = false
                    filterFocused = false
                }
            }
        }
    }

    private var filteredBatches: [ProcessingRunQueue.Batch] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.waiting.filter { batch in
            query.isEmpty || batch.label.localizedStandardContains(query)
                || batch.urls.contains { $0.lastPathComponent.localizedStandardContains(query) }
        }
    }

    private var displayedBatches: [ProcessingRunQueue.Batch] {
        let batches = filteredBatches
        guard let index = batches.firstIndex(where: { $0.id == selectedID }), index >= 4 else {
            return Array(batches.prefix(4))
        }
        return Array(batches[(index - 3)...index])
    }

    private var navigation: WindowNavigation.Actions {
        var commands: WindowNavigation.Actions = [.find: {
                batchesFocused = false
                showsFilter = true
                filterFocused = true
            }]
        let order = filteredBatches.map(\.id)
        if ProcessorNavigation.neighbor(in: order, from: selectedID, by: -1) != nil {
            commands[.previousItem] = { move(-1) }
        }
        if ProcessorNavigation.neighbor(in: order, from: selectedID, by: 1) != nil {
            commands[.nextItem] = { move(1) }
        }
        if let selected = filteredBatches.first(where: { $0.id == selectedID }) {
            if let first = selected.urls.first { commands[.preview] = { preview = first } }
            commands[.remove] = {
                guard !TextEditingGuard.isEditingText else { return }
                store.remove(id: selected.id)
                selectedID = nil
            }
        }
        if showsFilter { commands[.escape] = closeFilter }
        return commands
    }

    private func move(_ direction: Int) {
        let ids = filteredBatches.map(\.id)
        if let id = ProcessorNavigation.neighbor(in: ids, from: selectedID, by: direction) {
            selectedID = id
            focusBatches()
        }
    }

    private func focusBatches() {
        filterFocused = false
        batchesFocused = true
    }

    private func closeFilter() {
        guard filterFocused || !TextEditingGuard.isEditingText else { return }
        showsFilter = false
        query = ""
        focusBatches()
    }
}
