import SwiftUI
import ArchiveCore

struct SettingsAppearanceTab: View {
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = AppAppearance.defaultValue

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("ap.settings.appearance")
            .id(SettingsSearchDestination.appearance)
        }
        .formStyle(.grouped)
    }
}
