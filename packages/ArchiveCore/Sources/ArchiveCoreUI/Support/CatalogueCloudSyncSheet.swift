import ArchiveCore
import SwiftUI

public struct CatalogueCloudSyncSheet: View {
    public struct Location: Identifiable {
        public let id = UUID()
        public let url: URL

        public init(_ url: URL) { self.url = url }
    }

    let location: Location
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reviews: [CatalogueCloudSync.Review] = []
    @State private var issues: [String] = []
    @State private var choices: [[String]: CatalogueCloudSync.Choice] = [:]
    @State private var merged = 0
    @State private var included = 0
    @State private var checking = true
    @State private var savedError: String?
    @State private var worker: Task<Void, Never>?

    public init(location: Location, onChange: @escaping () -> Void = {}) {
        self.location = location
        self.onChange = onChange
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Catalogue Sync Conflicts").font(.title2.bold())
                Text(location.url.lastPathComponent).foregroundStyle(.secondary)
            }
            Text("Edits to different fields are combined automatically. When both copies changed a field, choose the value to keep. The sync copies stay in the folder.")
                .fixedSize(horizontal: false, vertical: true)
            if checking {
                ProgressView("Checking the folder…").frame(maxWidth: .infinity, minHeight: 180)
            } else if let review = reviews.first {
                reviewFields(review)
            } else {
                results
            }
            if let savedError { Text(savedError).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Done", role: .cancel) { dismiss() }
                    .disabled(checking)
                if let review = reviews.first {
                    Button("Save Resolution") { apply(review) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(checking || choices.count != review.fields.count)
                } else if !checking {
                    Button("Check Again") { start() }
                }
            }
        }
        .padding(24)
        .frame(width: 640)
        .interactiveDismissDisabled(checking)
        .onAppear { if worker == nil { start() } }
        .onDisappear { worker?.cancel() }
    }

    private func reviewFields(_ review: CatalogueCloudSync.Review) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(review.copy.canonicalPath).font(.headline).textSelection(.enabled)
            Text("Sync copy: \(review.copy.copyPath)").font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
            if reviews.count > 1 { Text("\(reviews.count) copies need a decision").font(.caption) }
            ScrollView {
                CatalogueCloudSyncFields(fields: review.fields, choices: $choices)
            }
            .frame(minHeight: 110, maxHeight: 260)
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 8) {
            if merged == 0, included == 0, issues.isEmpty {
                Text("No catalogue sync conflicts found.")
            }
            if merged > 0 { Text("Combined edits from \(merged) sync \(merged == 1 ? "copy" : "copies").") }
            if included > 0 { Text("The archive already includes decisions from \(included) sync \(included == 1 ? "copy" : "copies").") }
            if !issues.isEmpty {
                Text("Copies that need attention").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(issues.indices, id: \.self) { index in
                            Text(issues[index]).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 180)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func start() {
        run(resolving: nil)
    }

    private func apply(_ review: CatalogueCloudSync.Review) {
        run(resolving: review)
    }

    private func run(resolving review: CatalogueCloudSync.Review?) {
        checking = true
        savedError = nil
        let url = location.url
        let submitted = choices
        worker = Task {
            let work = Task.detached(priority: .utility) {
                try Self.check(url: url, resolving: review, choices: submitted)
            }
            do {
                let result = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                reviews = result.reviews
                issues = result.issues
                if review == nil { merged = 0 }
                merged += result.merged
                included = max(0, result.included - merged + result.merged)
                choices = [:]
                if result.merged > 0 { onChange() }
            } catch {
                guard !Task.isCancelled else { return }
                savedError = Self.message(for: error)
                reviews = []
            }
            checking = false
        }
    }

    private struct CheckResult: Sendable {
        var reviews: [CatalogueCloudSync.Review] = []
        var issues: [String] = []
        var merged = 0
        var included = 0
    }

    nonisolated private static func check(url: URL, resolving review: CatalogueCloudSync.Review?,
                                         choices: [[String]: CatalogueCloudSync.Choice]) throws -> CheckResult {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let resolved = CorpusWalker.withDatalessMaterializationDisabled { url.resolvingSymlinksInPath() }
        let reader = try CatalogueReader(grantedRoot: resolved, rootInstanceID: UUID(), mode: .adopted,
                                         allowsPlainPDFEdits: true, staysOnRootVolume: true)
        let writer = CatalogueWriter(reader: reader)
        var result = CheckResult()
        if let review {
            if case .merged = try writer.resolveCloudCopy(review, choices: choices) { result.merged += 1 }
        }
        let scan: CatalogueCloudSync.Scan
        do {
            scan = try writer.scanCloudConflicts()
            result.issues.append(contentsOf: scan.skippedFolders.map { "Couldn’t check folder “\($0)”. Make it available on this Mac, then check again." })
        } catch {
            result.issues.append(error.localizedDescription)
            return result
        }
        for copy in scan.copies {
            try Task.checkCancellation()
            if copy == review?.copy { result.included += 1; continue }
            if result.reviews.contains(where: { $0.copy.canonicalPath.utf8.elementsEqual(copy.canonicalPath.utf8) }) {
                continue
            }
            do {
                switch try writer.reconcileCloudCopy(copy) {
                case .merged: result.merged += 1
                case .alreadyIncluded: result.included += 1
                case .needsChoices(let review): result.reviews.append(review)
                }
            } catch {
                result.issues.append("\(copy.copyPath)\n\(message(for: error))")
            }
        }
        return result
    }

    nonisolated private static func message(for error: Error) -> String {
        if case .recoveryRequired(let artifact, _)? = error as? CatalogueWriter.Failure {
            return "The save could not be verified. The archive and sync copy can be checked again. The recovery file is “\(artifact)”."
        }
        return error.localizedDescription
    }
}

struct CatalogueCloudSyncFields: View {
    let fields: [CatalogueCloudSync.FieldConflict]
    @Binding var choices: [[String]: CatalogueCloudSync.Choice]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 6) {
                    let name = Self.fieldTitle(field.id.last ?? "")
                    let title = field.context.map { "\(name) · \($0)" } ?? name
                    Text(title).font(.headline)
                    Picker(title, selection: Binding(
                        get: { choices[field.id] },
                        set: { choices[field.id] = $0 }
                    )) {
                        Text("In the archive · \(field.current)").tag(Optional(CatalogueCloudSync.Choice.current))
                        Text("In the sync copy · \(field.incoming)").tag(Optional(CatalogueCloudSync.Choice.incoming))
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .accessibilityIdentifier("catalogue.sync.choice")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(2)
    }

    private static func fieldTitle(_ key: String) -> String {
        let words = key.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
