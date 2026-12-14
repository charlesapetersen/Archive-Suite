import SwiftUI
import ArchiveCore

/// W47.ct-processor-capture — the marker card: a box or folder label photo's read fields, shown through
/// `ContainerDisplay.values` with the output folder's standard names (W47.ct-normalise), for the operator to correct in
/// the reading room. Save makes every value the operator's (source `user`); Review Later leaves the proposals as they
/// are (source `label`), for the Reader's editor. Either way they are written beside the collection's files at Finish.
struct ContainerLabelCard: View {
    let group: CaptureGroup
    let type: ItemType
    @ObservedObject var session: CaptureSession

    /// The text in each field, and what it started as (the shown value), so an untouched field keeps its value as
    /// written rather than the title-cased or standard name it was shown as.
    @State private var texts: [ContainerField: String] = [:]
    @State private var shown: [ContainerField: String] = [:]
    @State private var persistFailure: String? = nil
    @State private var previewDegrees = 0
    @State private var previewNeedsCheck = false

    static func fields(for type: ItemType) -> [ContainerField] {
        switch type {
        case .box: return [.repository, .collectionTitle, .collectionSubtitle, .collectionNumber, .accession, .series,
                           .seriesTitle, .container, .boxTitle, .date, .other]
        case .folder: return [.folder, .folderTitle, .date, .other]
        }
    }

    private var read: ContainerFieldSet { session.containerFields[group.id] ?? ContainerFieldSet() }
    private var labelName: String { type == .box ? "Box label" : "Folder label" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(labelName).font(.title2).fontWeight(.semibold)

            HStack(alignment: .top, spacing: 20) {
                if let photo = group.photos.first { preview(photo) }

                VStack(alignment: .leading, spacing: 10) {
                    let fallback = session.containerFallbacks[group.id]
                    let missingNumber = shown[type == .box ? .container : .folder] == nil
                    Text(fallback == .unread
                         ? "The app could not read this label. Enter any details you can see."
                         : read.isEmpty ? "No suggestions were found."
                         : "Check the suggested values against the photo.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    if missingNumber {
                        Text(type == .box
                             ? "If the photo shows a box number, enter it below."
                             : "If the photo shows a folder number or letter, enter it below.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ap.container.missingNumber")
                    }
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        ForEach(Self.fields(for: type), id: \.self) { field in
                            GridRow {
                                Text(fieldLabel(field)).font(.callout)
                                    .gridColumnAlignment(.trailing)
                                TextField(fieldLabel(field), text: binding(field), prompt: Text(""))
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityIdentifier("ap.container.\(field.rawValue)")
                            }
                        }
                    }
                    if let fallback, fallback != .unread, !read.isEmpty {
                        Label(fallback.cardNote, systemImage: "info.circle")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ap.container.fallback")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let persistFailure {
                Label(persistFailure, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Review Later") { skip() }
                    .help("Keep any suggestions for review in Archive Reader.")
                Spacer()
                Button(type == .box ? "Save Box Label" : "Save Folder Label") { save() }
                    .keyboardShortcut(.defaultAction)
                    .prominentButtonStyle()
            }
        }
        .padding(20)
        .frame(width: 800)
        .onAppear(perform: load)
    }

    private func preview(_ photo: CapturedPhoto) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ArchiveThumbnail(url: photo.url, maxSize: 1000, rotationDegrees: previewDegrees)
                .frame(width: 320, height: 320)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Label photo, \(previewDegrees)° clockwise")
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("ap.container.preview")

            if previewNeedsCheck {
                Label("Check the photo’s orientation", systemImage: "exclamationmark.circle")
                    .font(.caption)
            }
            HStack {
                Button { turnPreview(-90) } label: { Label("Turn Left", systemImage: "rotate.left") }
                Button { turnPreview(90) } label: { Label("Turn Right", systemImage: "rotate.right") }
            }
            Text("Preview only. To turn any page at Finish, choose All pages under Review rotation before saving in Settings › Output.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 320, alignment: .leading)
    }

    private func turnPreview(_ delta: Int) {
        previewDegrees = (previewDegrees + delta + 360) % 360
        previewNeedsCheck = false
    }

    private func fieldLabel(_ field: ContainerField) -> String {
        switch field {
        case .container: "Box number"
        case .folder: "Folder number"
        default: field.label
        }
    }

    private func binding(_ field: ContainerField) -> Binding<String> {
        Binding(get: { texts[field] ?? "" }, set: { texts[field] = $0 })
    }

    private func load() {
        persistFailure = nil
        if let photo = group.photos.first {
            let orientation = session.liveProcessor.labelPreviewOrientation(for: photo)
            previewDegrees = orientation.degrees
            previewNeedsCheck = orientation.needsCheck
        }
        let record = ResolvedContainer(values: read.values)
        let display = ContainerDisplay.values(record, names: session.liveProcessor.containerNames)
        var t: [ContainerField: String] = [:]
        for field in Self.fields(for: type) { if let s = display[field]?.text { t[field] = s } }
        texts = t
        shown = t
    }

    /// What Save stores, as the operator's (source `user`):
    /// - a field left as shown keeps the read's value as written, and the reader that proposed it, even where the
    ///   display was a standard name or showed nothing; a field the read did not give (a standard name's fill from
    ///   another field) stores nothing, since the display is not a value;
    /// - an edited field stores the text typed, trimmed; an emptied one stores nothing.
    static func confirmed(texts: [ContainerField: String], shown: [ContainerField: String], read: ContainerFieldSet,
                          fields: [ContainerField], at date: Date) -> ContainerFieldSet {
        var out = ContainerFieldSet()
        for field in fields {
            let typed = texts[field] ?? ""
            if typed == (shown[field] ?? "") {
                if let original = read[field] { out[field] = original.confirmed(at: date) }
                continue
            }
            let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { out[field] = ContainerValue(text, source: .user, at: date) }
        }
        return out
    }

    private func save() {
        let fields = Self.confirmed(texts: texts, shown: shown, read: read, fields: Self.fields(for: type), at: Date())
        persistFailure = session.applyContainerFields(groupId: group.id, fields: fields)
            ? nil : CaptureSession.tagDecisionNotDurableMessage
    }

    private func skip() {
        persistFailure = session.skipMacTags(groupId: group.id) ? nil : CaptureSession.tagDecisionNotDurableMessage
    }
}
