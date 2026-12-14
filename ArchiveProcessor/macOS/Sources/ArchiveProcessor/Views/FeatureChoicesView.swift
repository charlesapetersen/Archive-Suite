import ArchiveCoreUI
import ProcessorCore
import SwiftUI

/// These are Process Files preferences shared by all collections. Keep a draft
/// so skipping the sheet never changes the choices just made in the Advisor.
struct FeatureChoicesView: View {
    var firstLaunch = false
    var onDone: () -> Void

    @State private var tagging = TaggingMode.fromPreference(UserDefaults.standard.string(forKey: DefaultsKeys.taggingModeRaw))
    @State private var rotation = DefaultsKeys.rotationReviewMode()
    @State private var naming = UserDefaults.standard.bool(forKey: DefaultsKeys.enableCollectionSegmentation)
    @AppStorage(DefaultsKeys.useAppleVision) private var vision = false
    @AppStorage(DefaultsKeys.visionUseLLMJudgment) private var cloudText = false
    @AppStorage(DefaultsKeys.rotationModeRaw) private var rotationMode = RotationMode.standard.rawValue
    @State private var textProvider: LLMProvider?
    @State private var keyed: [LLMProvider] = []
    @State private var showKeys = false

    private var visionOnly: Bool { vision && !cloudText }
    private var needsProvider: Bool { visionOnly && textProvider == nil }
    private var needsText: Bool { tagging.enablesTagging || naming }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(firstLaunch ? "Part 3 of 3 · Feature Choices" : "Feature Choices")
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("ap.features.title")
                Text("Choose what happens after reading. These choices apply across collections.")
                    .foregroundStyle(.secondary)
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if visionOnly { textOptions }
                    option("Group pages into documents", "grouping", isOn: Binding(
                        get: { tagging.enablesTagging },
                        set: { tagging = $0 ? .human : .none }),
                        detail: "Review document breaks and enter tags by hand, or let AI suggest tags below. Adjust grouping in Settings › Processing.")
                        .disabled(needsProvider && !tagging.enablesTagging)
                    option("Suggest tags and dates with AI", "tagging", isOn: Binding(
                        get: { tagging == .automatic },
                        set: { tagging = $0 ? .automatic : .human }),
                        detail: "Suggest subjects and dates for each document. This also turns on grouping. Model charges may apply.")
                        .disabled(needsProvider && tagging != .automatic)
                    option("Review uncertain rotations", "rotation", isOn: Binding(
                        get: { rotation != .off }, set: { rotation = $0 ? .uncertainOnly : .off }),
                        detail: rotationHint)
                        .disabled(rotationMode == RotationMode.off.rawValue)
                    option("Name files and folders from box labels", "naming", isOn: $naming,
                           detail: "Identify collections from box photos and confirm their names before filing numbered PDFs in each collection folder.")
                        .disabled(needsProvider && !naming)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            HStack {
                Button(firstLaunch ? "Skip for now" : "Cancel", action: onDone)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("ap.features.skip")
                Spacer()
                Button(firstLaunch ? "Finish setup" : "Save", action: save)
                    .disabled(needsProvider && needsText)
                    .prominentButtonStyle().keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("ap.features.save")
            }.padding(16)
        }
        .frame(width: 560, height: 510)
        .interactiveDismissDisabled(firstLaunch)
        .onAppear(perform: reloadKeys)
        .sheet(isPresented: $showKeys) {
            ProviderKeyWizard { showKeys = false; reloadKeys() }
        }
    }

    private var rotationHint: String {
        if rotationMode == RotationMode.off.rawValue { return "Turn on rotation in Settings › Output first." }
        if rotation == .allPages { return "You currently review every page. Keep this on to preserve that choice." }
        return "Pause before saving to check pages the reader could not confidently turn upright."
    }

    private func option(_ title: String, _ id: String, isOn: Binding<Bool>, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: isOn).fontWeight(.medium)
                .accessibilityIdentifier("ap.features." + id)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
        }
    }

    private var textOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Apple Vision alone can review rotation. For grouping, tags or naming, choose a model to receive extracted text. API charges may apply. You can also choose a downloaded reader later in Quick Start.")
                .fixedSize(horizontal: false, vertical: true)
            if keyed.isEmpty {
                Button("Add API key…") { showKeys = true }
            } else {
                Picker("Cloud text model", selection: $textProvider) {
                    Text("Keep text on this Mac").tag(LLMProvider?.none)
                    ForEach(keyed, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.accessibilityIdentifier("ap.features.textProvider")
            }
        }.font(.callout)
    }

    private func reloadKeys() {
        guard visionOnly else { return }
        keyed = LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) }
    }

    private func save() {
        let d = UserDefaults.standard
        if visionOnly, needsText, let textProvider {
            d.set(textProvider.rawValue, forKey: DefaultsKeys.selectedProvider)
            cloudText = true
        }
        if TaggingMode.fromPreference(d.string(forKey: DefaultsKeys.taggingModeRaw)) != tagging {
            d.set(tagging.rawValue, forKey: DefaultsKeys.taggingModeRaw)
            if tagging.enablesTagging { d.set(true, forKey: DefaultsKeys.reviewDocumentSegmentation) }
        }
        if naming != d.bool(forKey: DefaultsKeys.enableCollectionSegmentation) {
            d.set(naming, forKey: DefaultsKeys.enableCollectionSegmentation)
            if naming { d.set(true, forKey: DefaultsKeys.confirmCollectionIDs) }
        }
        if rotation != DefaultsKeys.rotationReviewMode(d) {
            d.set(rotation.rawValue, forKey: DefaultsKeys.reviewRotation)
        }
        onDone()
    }
}
