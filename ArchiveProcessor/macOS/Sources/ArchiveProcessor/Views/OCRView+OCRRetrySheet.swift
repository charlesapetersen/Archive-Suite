import ProcessorCore
import SwiftUI

// MARK: - OCR Retry Sheet

struct OCRRetrySheet: View {
    @ObservedObject var processor: OCRProcessor
    @State private var backends: [OCRRetryBackend] = []
    @State private var selection = OCRRetrySelection()

    private var originalReader: String {
        processor.activeRunConfig?.gateway?.managedOCR?.model.name ?? processor.retryBackendDescription
    }

    private var selectedID: Binding<String?> {
        Binding(get: { selection.selectedID }, set: { selection.pick($0) })
    }

    private var selectedBackend: OCRRetryBackend? { backends.first { $0.id == selection.selectedID } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("OCR Failures")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text(OCRFailurePresentation.retrySummary(failedCount: processor.failedFileIndices.count))
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                Spacer()
            }
            .padding()

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(processor.failedFileIndices, id: \.self) { index in
                        let job = processor.jobs[index]
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                                    .font(.caption)
                                Text(job.sourceURL.lastPathComponent)
                                    .font(.system(size: 11, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            if let msg = job.result?.errorMessage {
                                let code = job.result?.errorCode
                                Text(OCRFailurePresentation.plainReason(errorCode: code, errorMessage: msg))
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("ap.ocr.retryFailureReason")
                                if OCRFailurePresentation.hasTechnicalDetails(errorCode: code, errorMessage: msg) {
                                    DisclosureGroup("Details") {
                                        Text(msg).font(.caption2).textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .font(.caption)
                                    .accessibilityIdentifier("ap.ocr.retryFailureDetails")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal)
            }
            .frame(maxHeight: 200)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Picker("Retry backend", selection: selectedID) {
                    Text("Original reader · \(originalReader)").tag(nil as String?)
                    ForEach(OCRRetryBackend.Group.allCases, id: \.self) { group in
                        let choices = backends.filter { $0.group == group }
                        if !choices.isEmpty {
                            Section(group.rawValue) {
                                ForEach(choices) { backend in
                                    Text(backend.name).tag(Optional(backend.id))
                                }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("ap.ocr.retryBackend")
                if let selectedBackend, selectedBackend.group != .local {
                    Text(selectedBackend.group == .api
                         ? "Sends these pages to the selected service. API charges may apply."
                         : "Sends these pages using your subscription sign-in.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()

            Divider()

            HStack {
                Button("Cancel", role: .cancel) {
                    processor.cancel()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Continue Without Retrying") {
                    processor.continueWithoutRetry()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(OCRFailurePresentation.retryButtonTitle(failedCount: processor.failedFileIndices.count)) {
                    processor.retryFailedFiles(using: selectedBackend)
                }
                .prominentButtonStyle()
            }
            .padding()
        }
        .frame(minWidth: 550, idealWidth: 650, minHeight: 400, idealHeight: 500)
        .interactiveDismissDisabled()
        .onAppear {
            refreshBackends()
        }
        .task {
            _ = await LocalAgentDiscovery.shared.scan()
            refreshBackends()
        }
    }

    private func refreshBackends() {
        let keepPages = processor.activeResolvedSettings?.values[SettingsKey.staysOnMac.rawValue]
        backends = OCRRetryBackend.available(
            original: processor.activeRunConfig,
            staysOnMac: keepPages?.layer != nil && keepPages?.value.bool == true,
            hasMonthlyLimit: processor.paidRequestScope?.limit != nil)
        // W50.beta2-proc-r5-local-pipeline-parity: the reader that just failed is not the first offer.
        selection.offerDefault(OCRRetryBackend.defaultChoice(
            among: backends,
            failures: processor.failedFileIndices.compactMap { processor.jobs.indices.contains($0) ? processor.jobs[$0].result : nil })?.id)
    }
}
