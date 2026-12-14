import SwiftUI
import ArchiveCore

/// Notes ⌘, Options — the Appearance choice (W48.appearance-notes), Zotero integration (05-zotero §D.8) and the display-calendar switch (W24.cal1-toggle). `@AppStorage` binds directly to the
/// `ZoteroSettingsKey` defaults so edits persist immediately; the models resolve/validate those
/// raw values through `ZoteroSettings(reading:)` at point of use.
struct NotesSettingsView: View {
    @AppStorage(ZoteroSettingsKey.enabled) private var enabled = true
    @AppStorage(ZoteroSettingsKey.clipboardDetect) private var clipboardDetect = true
    @AppStorage(ZoteroSettingsKey.styleID) private var styleID = ZoteroSettings.defaultStyleID
    @AppStorage(ZoteroSettingsKey.host) private var host = ZoteroSettings.defaultHost
    @AppStorage(ZoteroSettingsKey.port) private var port = ZoteroSettings.defaultPort
    @AppStorage(DisplayCalendarSettings.enabledKey) private var calendarsEnabled = false
    // Applied app-wide by `AppAppearance.follow()`, which watches this key (W48.appearance-notes).
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = AppAppearance.defaultValue

    @State private var forceCustomStyle = false
    @State private var showsAdvancedConnection = false

    private var selectedPreset: ZoteroCitationStylePreset {
        if forceCustomStyle { return .custom }
        return ZoteroCitationStylePreset.preset(for: styleID)
    }

    private var presetBinding: Binding<ZoteroCitationStylePreset> {
        Binding(
            get: { selectedPreset },
            set: { next in
                if next == .custom {
                    forceCustomStyle = true
                } else {
                    forceCustomStyle = false
                    styleID = next.rawValue
                }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("an.settings.appearance")
            }

            Section {
                Toggle("Enable Zotero integration", isOn: $enabled)
                    .accessibilityIdentifier("an.settings.zotero.enabled")
                if enabled {
                    Toggle("Detect Zotero links on the clipboard", isOn: $clipboardDetect)
                    Picker("Citation style", selection: presetBinding) {
                        ForEach(ZoteroCitationStylePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .accessibilityIdentifier("an.settings.zotero.stylePreset")
                    if selectedPreset == .custom {
                        TextField("CSL style ID", text: $styleID,
                                  prompt: Text(ZoteroSettings.defaultStyleID))
                            .accessibilityIdentifier("an.settings.zotero.styleID")
                    }
                    // A button, not a `DisclosureGroup`: SwiftUI's triangle carries no accessibility action, so
                    // VoiceOver could not open it (S-217; the pattern is Processor's `SheetDisclosure`).
                    Button { showsAdvancedConnection.toggle() } label: {
                        Label("Advanced Connection",
                              systemImage: showsAdvancedConnection ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showsAdvancedConnection ? "expanded" : "collapsed")
                    .accessibilityIdentifier("an.settings.zotero.advancedConnection")
                    if showsAdvancedConnection {
                        TextField("Host", text: $host, prompt: Text(ZoteroSettings.defaultHost))
                            .accessibilityIdentifier("an.settings.zotero.host")
                        TextField("Port", value: $port, format: .number.grouping(.never))
                            .accessibilityIdentifier("an.settings.zotero.port")
                        // The Zotero client is made once, at launch, from these (W49.notes-polish-small).
                        Text("A change to Host or Port takes effect the next time you open Archive Notebook.")
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("an.settings.zotero.relaunchHint")
                    }
                }
            } header: {
                Text("Zotero")
            } footer: {
                Text("Reads item metadata over Zotero's local API or Better BibTeX to auto-fill a "
                   + "note's date/title and a formatted citation. Attaching a link and opening "
                   + "a citation in Zotero work even when Zotero isn't running.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }

            // W24.cal1-toggle. Off by default; off, every date reads exactly as stored.
            Section {
                Toggle("Show dates in other calendars", isOn: $calendarsEnabled)
                    .accessibilityIdentifier("an.settings.calendars")
            } header: {
                Text("Dates")
            } footer: {
                Text("Lets each note choose a calendar (Julian, French Republican, Hebrew, Islamic…) "
                   + "for showing its dates. Dates are always stored in ISO 8601; choosing a calendar "
                   + "changes only how they are shown.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            showsAdvancedConnection = host.trimmingCharacters(in: .whitespaces) != ZoteroSettings.defaultHost
                || port != ZoteroSettings.defaultPort
        }
        // Fits all grouped sections including the Dates footer cleanly even when Custom CSL style is shown.
        .frame(width: 460, height: 540)
    }
}
