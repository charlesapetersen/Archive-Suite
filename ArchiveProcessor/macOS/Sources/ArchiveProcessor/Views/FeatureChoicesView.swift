import ProcessorCore
import SwiftUI

/// Held by the wizard, so Back preserves edits and Skip never writes them.
struct SetupFeatures: Equatable {
    var tagging: TaggingMode
    var dating: Bool
    var naming: Bool

    static let off = SetupFeatures(tagging: .none, dating: false, naming: false)

    init(tagging: TaggingMode = .automatic, dating: Bool = true, naming: Bool = true) {
        self.tagging = tagging
        self.dating = dating
        self.naming = naming
    }

    init(savedIn d: UserDefaults) {
        let taggingRaw = d.string(forKey: DefaultsKeys.taggingModeRaw)
        tagging = TaggingMode.fromPreference(taggingRaw)
        dating = TaggingMode.datingPreference(in: d)
        naming = d.bool(forKey: DefaultsKeys.enableCollectionSegmentation)
    }

    /// First-launch setup proposes all features on (owner, 2026-12-15); reopening the wizard loads saved flags (S-310).
    static func initial(launch: AdvisorWizard.Launch, savedIn d: UserDefaults = .standard) -> SetupFeatures {
        launch == .firstLaunch ? SetupFeatures() : SetupFeatures(savedIn: d)
    }

    var groupsDocuments: Bool { tagging.enablesTagging || dating }
    var needsModel: Bool { groupsDocuments || naming }

    @MainActor func save(_ d: UserDefaults = .standard) {
        let old = SetupFeatures(savedIn: d)
        if tagging != old.tagging {
            d.set(dating, forKey: DefaultsKeys.datingEnabled)
            TaggingMode.setPreference(tagging, in: d)
        } else if dating != old.dating {
            d.set(dating, forKey: DefaultsKeys.datingEnabled)
        }
        if groupsDocuments && !old.groupsDocuments { d.set(true, forKey: DefaultsKeys.reviewDocumentSegmentation) }
        if naming != old.naming {
            d.set(naming, forKey: DefaultsKeys.enableCollectionSegmentation)
            if naming { d.set(true, forKey: DefaultsKeys.confirmCollectionIDs) }
        }
    }
}

struct FeatureChoicesView: View {
    @Binding var features: SetupFeatures

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose what happens after reading across all collections. Skip to keep the current feature settings.")
                .accessibilityIdentifier("ap.features.title")
            option("Dates", "dating", isOn: $features.dating,
                   detail: "Look for each document’s date.")
            option("Tags", "grouping", isOn: Binding(
                get: { features.tagging == .automatic },
                set: { features.tagging = $0 ? .automatic : .none }),
                detail: "Use AI to suggest subject tags for each document.")
            option("Name files and folders from box labels", "naming", isOn: $features.naming,
                   detail: "Confirm collection names before filing numbered PDFs.")
        }
    }

    private func option(_ title: String, _ id: String, isOn: Binding<Bool>, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: isOn).toggleStyle(.checkbox).fontWeight(.medium).accessibilityIdentifier("ap.features." + id)
            Text(detail).font(.callout).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
        }
    }
}

extension DefaultsKeys {
    static func rotationReviewMode(_ defaults: UserDefaults = .standard) -> RotationReviewMode {
        let preference = defaults.string(forKey: reviewRotation)
        guard let preference, !preference.isEmpty else { return .uncertainOnly }
        return RotationReviewMode(preference: preference, legacyEnabled: defaults.bool(forKey: reviewRotation))
    }
}
