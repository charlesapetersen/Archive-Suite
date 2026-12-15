import ProcessorCore
import SwiftUI

/// Held by the wizard, so Back preserves edits and Skip never writes them.
struct SetupFeatures {
    var tagging: TaggingMode
    var dating: Bool
    var rotation: RotationReviewMode
    var naming: Bool

    init(_ d: UserDefaults = .standard) {
        let taggingRaw = d.string(forKey: DefaultsKeys.taggingModeRaw)
        tagging = TaggingMode.fromPreference(taggingRaw)
        dating = TaggingMode.datingPreference(in: d)
        rotation = DefaultsKeys.rotationReviewMode(d)
        naming = d.bool(forKey: DefaultsKeys.enableCollectionSegmentation)
    }

    var groupsDocuments: Bool { tagging.enablesTagging || dating }
    var needsModel: Bool { groupsDocuments || naming }

    @MainActor func save(_ d: UserDefaults = .standard) {
        let old = SetupFeatures(d)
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
        if rotation != old.rotation {
            d.set(rotation.rawValue, forKey: DefaultsKeys.reviewRotation)
            if rotation != .off && d.string(forKey: DefaultsKeys.rotationModeRaw) == RotationMode.off.rawValue {
                d.set(RotationMode.standard.rawValue, forKey: DefaultsKeys.rotationModeRaw)
            }
        }
    }
}

struct FeatureChoicesView: View {
    @Binding var features: SetupFeatures

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose what happens after reading across all collections. Skip to keep the current feature settings.")
                .accessibilityIdentifier("ap.features.title")
            option("Add subject tags", "grouping", isOn: Binding(
                get: { features.tagging.enablesTagging },
                set: { features.tagging = $0 ? .human : .none }),
                detail: "Enter subjects yourself or use AI below.")
            option("Suggest subject tags with AI", "tagging", isOn: Binding(
                get: { features.tagging == .automatic },
                set: { features.tagging = $0 ? .automatic : .human }),
                detail: "Suggest subjects for each document.")
            option("Suggest document dates", "dating", isOn: $features.dating,
                   detail: "Group pages into documents and look for each document’s date.")
            option("Review uncertain rotations", "rotation", isOn: Binding(
                get: { features.rotation != .off }, set: { features.rotation = $0 ? .uncertainOnly : .off }),
                detail: features.rotation == .allPages ? "Keep your current review of all pages." : "Pause only for pages the reader could not confidently turn upright.")
            option("Name files and folders from box labels", "naming", isOn: $features.naming,
                   detail: "Confirm collection names before filing numbered PDFs.")
        }
    }

    private func option(_ title: String, _ id: String, isOn: Binding<Bool>, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: isOn).fontWeight(.medium).accessibilityIdentifier("ap.features." + id)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
        }
    }
}

extension DefaultsKeys {
    static func rotationReviewMode(_ defaults: UserDefaults = .standard) -> RotationReviewMode {
        RotationReviewMode(preference: defaults.string(forKey: reviewRotation),
                           legacyEnabled: defaults.bool(forKey: reviewRotation))
    }
}
