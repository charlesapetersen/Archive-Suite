import AppKit
import SwiftUI

struct SegmentExportSheet: View {
    let draft: SegmentPDFExport.Draft
    let report: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = "Combined segments"
    @State private var destination: URL?
    @State private var saving: Task<URL, Error>?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Selected Segments as One PDF")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("ar.segmentExport.title")
            Text("\(draft.pageCount) PDF pages across \(draft.documentCount) \(draft.documentCount == 1 ? "document" : "documents"), in filename order.")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("ar.segmentExport.summary")
            ForEach(Array(draft.warnings.enumerated()), id: \.offset) { item in
                Label(item.element, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ar.segmentExport.warning.\(item.offset)")
            }
            List(draft.ranges) { range in
                VStack(alignment: .leading, spacing: 3) {
                    Text(rangeTitle(range))
                        .fontWeight(.medium)
                    Text(sourceTitle(range))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(rangeTitle(range)), \(sourceTitle(range))")
                .accessibilityIdentifier("ar.segmentExport.range.\(range.id)")
            }
            .frame(minHeight: 130, maxHeight: 240)
            Text("The new folder will contain the combined PDF and its catalogue record. Keep them together to retain the document details and page sources.")
                .foregroundStyle(.secondary)
            TextField("Export name", text: $name)
                .accessibilityIdentifier("ar.segmentExport.name")
                .disabled(saving != nil)
            if !SegmentExportDestination.validName(name) {
                Text(SegmentPDFExport.Failure.invalidName.localizedDescription)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Choose Folder…", action: chooseDestination)
                    .accessibilityIdentifier("ar.segmentExport.choose")
                    .disabled(saving != nil)
                Text(destination?.path ?? "Choose where to create the export folder.")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ar.segmentExport.status")
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    if let saving { saving.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("ar.segmentExport.cancel")
                Button("Save PDF") { save() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("ar.segmentExport.save")
                    .disabled(destination == nil || saving != nil || !SegmentExportDestination.validName(name))
            }
        }
        .padding(20)
        .frame(width: 540)
        .interactiveDismissDisabled(saving != nil)
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Export Folder"
        panel.directoryURL = destination
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        destination = folder
        message = nil
    }

    private func save() {
        guard let destination, saving == nil else { return }
        let name = name
        let draft = draft
        let job = Task.detached(priority: .userInitiated) {
            try SegmentExportDestination.publish(draft, parent: destination, name: name)
        }
        saving = job
        message = "Saving the PDF and catalogue record…"
        Task {
            let result = await job.result
            saving = nil
            switch result {
            case .success(let url):
                report("Saved \(draft.pageCount) pages to “\(url.lastPathComponent)” with a catalogue record.")
                dismiss()
            case .failure(is CancellationError):
                dismiss()
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }

    private func rangeTitle(_ range: SegmentPDFExport.PreviewRange) -> String {
        let position = "\(pageLabel(range.output)) · Document \(range.documentNumber)"
        let filename = (range.sourcePath as NSString).lastPathComponent
        return range.document == filename ? position : position + " · " + range.document
    }

    private func sourceTitle(_ range: SegmentPDFExport.PreviewRange) -> String {
        "\(range.sourcePath) · Source \(pageLabel(range.source).lowercased())"
    }

    private func pageLabel(_ range: Range<Int>) -> String {
        range.count == 1 ? "Page \(range.lowerBound + 1)" : "Pages \(range.lowerBound + 1)–\(range.upperBound)"
    }
}


struct SegmentExportPreparation: View {
    let error: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error {
                Text(error)
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Preparing the combined PDF preview…")
                }
            }
            Button(error == nil ? "Cancel" : "Close", action: close)
                .keyboardShortcut(.cancelAction)
        }
        .padding(20)
        .frame(minWidth: 350)
    }
}
