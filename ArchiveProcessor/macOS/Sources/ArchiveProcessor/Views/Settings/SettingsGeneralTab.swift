import SwiftUI
import ArchiveCore

/// App-wide choices and the scope shared by the Settings window.
struct SettingsGeneralTab: View {
    @EnvironmentObject private var scope: SettingsScopeModel
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.gatewayLocalModel) private var gatewayLocalModel = false
    @AppStorage(DefaultsKeys.gatewayBaseURL) private var gatewayBaseURL = ""
    @AppStorage(DefaultsKeys.gatewayManagedModel) private var gatewayManagedModel = ""
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = AppAppearance.defaultValue
    @AppStorage(DefaultsKeys.hideSetupWizardCard) private var hideSetupWizardCard = false
    @ObservedObject private var modelStore = ModelSelectionStore.shared
    @State private var keyed: Set<LLMProvider> = []
    @State private var showNewProject = false
    @State private var newProjectName = ""
    @State private var interview: SettingsAdvisor.Target?
    @State private var projectToAsk: UUID?
    @State private var scopeExpanded = false
    @State private var heldExpanded = false

    var body: some View {
        Form {
            scopeSection
            privacyAndSetupSection
            Section {
                WorkflowPresetRow(keyed: keyed)
                    .id(SettingsSearchDestination.presets)
            } header: {
                HelpLabel("Workflow preset", help: "A preset fills in settings across several tabs. You can change those choices afterwards. The highlighted preset matches your current choices.")
            }
            appearanceSection
        }
        .formStyle(.grouped)
        .sheet(item: $interview) { target in
            SettingsAdvisorSheet(target: target) { _ in interview = nil; scope.reload() }
        }
        .onAppear {
            reloadKeys()
            scopeExpanded = isScopeCustomized
        }
        .onReceive(NotificationCenter.default.publisher(for: .apiKeyChanged)) { _ in reloadKeys() }
    }

    private func reloadKeys() {
        keyed = Set(LLMProvider.allCases.filter { $0 != .appleVision && KeychainHelper.exists(account: $0.rawValue) })
    }

    // MARK: Scope (collapsed until customized, W52.ux-processor-calm)

    private var isScopeCustomized: Bool {
        !scope.heldKeys.isEmpty
            || scope.doc?.projectID != nil
            || scope.problem != nil
            || scope.store.lastProblem != nil
    }

    private var scopeSummaryTitle: String {
        if let folder = scope.folder {
            if !scope.heldKeys.isEmpty {
                return "Scope: \(folder.lastPathComponent) (\(scope.heldKeys.count) custom)"
            }
            if scope.doc?.projectID != nil {
                return "Scope: \(folder.lastPathComponent) (project)"
            }
            return "Scope: \(folder.lastPathComponent) (inheriting defaults)"
        }
        return "Scope: General defaults"
    }

    @ViewBuilder private var scopeSection: some View {
        Section {
            // A button, not a `DisclosureGroup`: its triangle has no accessibility action (S-245). Only its header
            // carries the search's scroll ID: a second row with the same ID in the Form drew the header twice and
            // dropped the Editing picker (measured in the macOS 27.2 VM).
            FormDisclosure(title: scopeSummaryTitle, identifier: "ap.settings.scopeDisclosure",
                           help: "Each output folder is a collection with its own settings, kept in its hidden “.archivesuite/collection-settings.json”. Anything you leave unchanged inherits live from its project and your general defaults. API keys are never written there.",
                           scrollID: SettingsSearchDestination.scope, isExpanded: $scopeExpanded) {
                if let folder = scope.folder {
                    Picker("Editing", selection: $scope.scope) {
                        Text("General defaults").tag(SettingsScopeModel.Scope.general)
                        Text("Collection: \(folder.lastPathComponent)").tag(SettingsScopeModel.Scope.collection)
                    }
                    .accessibilityIdentifier("ap.settings.scope")
                    if scope.effectiveScope == .collection { collectionRows(folder) }
                } else {
                    Text("Choose an output folder in Process Files. Each output folder is a collection with its own settings; until then you edit your general defaults.")
                        .font(.caption).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Rows with a source line under them follow this choice; the others apply to every run on this Mac.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = scope.problem ?? scope.store.lastProblem {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .sheet(isPresented: $showNewProject, onDismiss: {
            if let id = projectToAsk { projectToAsk = nil; interview = .project(id) }
        }) {
            NameEntrySheet(title: "New Project",
                           message: "A project groups similar collections so they can share answers. A collection in it uses the project's answers unless it has its own.",
                           placeholder: "Project name", confirmLabel: "Create", name: $newProjectName) { name in
                guard let project = scope.store.addProject(named: name) else { return }
                scope.updateCollection { $0.projectID = project.id }
                projectToAsk = project.id
            }
        }
    }

    @ViewBuilder private func collectionRows(_ folder: URL) -> some View {
        HStack {
            Picker("Project", selection: Binding(
                get: { scope.doc?.projectID.flatMap { scope.store.project($0) != nil ? $0 : nil } },
                set: { id in scope.updateCollection { $0.projectID = id } })) {
                Text("None").tag(UUID?.none)
                ForEach(scope.store.projects) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .accessibilityIdentifier("ap.settings.project")
            Button("New project…") { newProjectName = ""; showNewProject = true }
        }
        if let id = scope.doc?.projectID, scope.store.project(id) == nil {
            Text("The project “\(scope.doc?.projectName ?? "")” is not on this Mac, so your general settings apply.")
                .font(.caption).foregroundStyle(.primary)
        }
        LabeledContent("Questions about this material") {
            HStack {
                Button(scope.heldKeys.isEmpty ? "Answer…" : "Answer again…") { interview = .collection(folder) }
                if let id = scope.doc?.projectID, scope.store.project(id) != nil {
                    Button("Project questions…") { interview = .project(id) }
                }
            }
        }
        let held = scope.heldKeys
        if held.isEmpty {
            Text("This collection has no settings of its own yet: everything comes from "
                 + (scope.resolver.project != nil ? "its project and " : "") + "your general defaults.")
                .font(.caption).foregroundStyle(.primary)
                .accessibilityIdentifier("ap.settings.collection.none")
        } else {
            FormDisclosure(title: "\(held.count) setting\(held.count == 1 ? "" : "s") held by this collection",
                           identifier: "ap.settings.collection.held", isExpanded: $heldExpanded) {
                ForEach(held, id: \.self) { key in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(key.label)
                            Text(key.describe(scope.resolve(key).value)).font(.caption).foregroundStyle(.primary)
                        }
                        Spacer()
                        UseInheritedSettingButton(key: key)
                    }
                }
            }
        }
        if scope.runCount > 0 {
            Text("\(scope.runCount) batch\(scope.runCount == 1 ? "" : "es") recorded with the settings each one used.")
                .font(.caption).foregroundStyle(.primary)
        }
    }

    // MARK: Privacy and setup

    private var grayOffMac: Bool {
        ReaderChoice.grayOffMac(staysOnMac: scope.resolve(.staysOnMac).value.bool == true)
    }

    private var privacyAndSetupSection: some View {
        Section {
            LayeredToggle(key: .staysOnMac) {
                HelpLabel("Keep pages on this Mac", help: "Keep page images on this Mac by choosing a local reader. If you also use a cloud model for text-only steps, extracted text may still be sent.")
            }
            .id(SettingsSearchDestination.keepPages)
            if grayOffMac {
                // A preset or model change can select a different reader without changing this switch.
                let _ = (useAppleVision, useGateway, useLocalAgent, selectedProvider, gatewayManagedModel)
                let isLocal = ReaderChoice.current(store: modelStore).readsOnThisMac(
                    gatewayLocal: GatewayConfig.customReadsOnThisMac(localModel: gatewayLocalModel, baseURL: gatewayBaseURL))
                Label {
                    Text(isLocal
                         ? "Cloud and subscription readers are unavailable while this is on."
                         : "The selected reader sends page images off this Mac. Choose a reader on this Mac or turn this off.")
                        .accessibilityIdentifier("ap.settings.readerOffMacGrayed")
                } icon: {
                    Image(systemName: isLocal ? "lock.shield" : "exclamationmark.triangle")
                        .accessibilityHidden(true)
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            }
            Button("Open Setup Wizard…") {
                interview = scope.effectiveScope == .collection
                    ? scope.folder.map(SettingsAdvisor.Target.collection) ?? .general : .general
            }
            .accessibilityIdentifier("ap.settings.setupQuestions")
            .id(SettingsSearchDestination.setup)
            Toggle("Hide the Setup Wizard card in Process Files", isOn: $hideSetupWizardCard)
                .accessibilityIdentifier("ap.settings.hideSetupWizardCard")
        }
    }

    @ViewBuilder private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("ap.settings.appearance")
            .id(SettingsSearchDestination.appearance)
        }
    }
}
