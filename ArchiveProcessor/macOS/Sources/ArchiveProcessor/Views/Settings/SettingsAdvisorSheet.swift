import SwiftUI
import ArchiveCoreUI
import UniformTypeIdentifiers
import ProcessorCore

/// Standalone by default. The first-launch host supplies .firstLaunch and
/// dismisses on completion, then presents Part 3 from its own onDismiss.
struct SettingsAdvisorSheet: View {
    typealias Tab = AdvisorWizard.AdvancedTab
    let target: SettingsAdvisor.Target
    /// Files already chosen for the batch, measured without asking for them again.
    var files: [URL] = []
    /// The batch the figures are for, until the user changes it.
    var pages: Int = 1000
    var launch: AdvisorWizard.Launch = .standalone
    var onDone: (AdvisorWizard.Completion) -> Void

    @ObservedObject private var store = SettingsLayerStore.shared
    @ObservedObject private var modelStore = ModelSelectionStore.shared
    @ObservedObject private var claudeUsage = ClaudeCLIUsage.shared
    @AppStorage(DefaultsKeys.segmentationApproach) private var segmentationRaw = SegmentationApproach.defaultApproach.rawValue
    @AppStorage(DefaultsKeys.selectedProvider) private var selectedProvider: LLMProvider = .gemini
    @AppStorage(DefaultsKeys.useAppleVision) private var useAppleVision = false
    @AppStorage(DefaultsKeys.useGateway) private var useGateway = false
    @AppStorage(DefaultsKeys.useLocalAgent) private var useLocalAgent = false
    @AppStorage(DefaultsKeys.localAgentTool) private var localAgentToolRaw = LocalAgentTool.claude.rawValue
    @AppStorage(DefaultsKeys.localAgentBinaryPath) private var localAgentBinaryPath = ""
    @AppStorage(DefaultsKeys.localAgentModel) private var localAgentModel = ""
    @AppStorage(OpenRouterListing.defaultsKey) private var openRouterListingData: Data?

    @State private var wizard = AdvisorWizard()
    @State private var pageInput: String?
    @State private var budgetInput: String?
    @State private var loaded = false
    @State private var doc: CollectionSettingsDocument?
    @State private var draft = SettingsAdvisor.Draft(answers: CollectionInterviewAnswers(), pages: 1000)
    @State private var problem: String?
    @State private var applying = false
    /// The Claude plan's sign-in check, still running after Apply saved; Cancel stops it before it switches the reader.
    @State private var planTask: Task<Void, Never>?
    /// Something was saved: Cancel no longer means nothing was.
    @State private var saved = false
    @State private var measuring = false
    @State private var measuredCount = 0
    @State private var measureTotal = 0
    @State private var pickedFiles: [URL]?
    @State private var measureTask: Task<Void, Never>?

    private var isPostIntake: Bool { !files.isEmpty }
    private var base: SettingsResolver { SettingsAdvisor.baseResolver(target, store: store, doc: doc) }

    private var claudeBinary: String? {
        ClaudeCLIBilling.binaryPath(tool: LocalAgentTool(rawValue: localAgentToolRaw) ?? .claude, override: localAgentBinaryPath)
    }

    private var model: SettingsSheetModel? {
        guard loaded, let table = SettingsRouteTable.bundled, table.problems().isEmpty else { return nil }
        _ = openRouterListingData
        let billing = claudeUsage.billing(for: claudeBinary)
        var running = SettingsAdvisor.running(
            segmentation: SegmentationApproach(rawValue: segmentationRaw) ?? .defaultApproach,
            useAppleVision: useAppleVision, useGateway: useGateway, useLocalAgent: useLocalAgent,
            provider: selectedProvider, model: modelStore.model(for: selectedProvider), table: table,
            localAgentTool: LocalAgentTool(rawValue: localAgentToolRaw) ?? .claude, localAgentModel: localAgentModel,
            appleVisionModelID: modelStore.model(for: .appleVision).id, claudeBilling: billing)
        if !useAppleVision, !useGateway, !useLocalAgent,
           let warning = modelStore.unavailableOpenRouterSelection(for: selectedProvider) {
            running.readingRouteID = nil
            running.unavailableModelWarning = warning
        }
        return SettingsSheetModel(table: table, pairs: OCRPairMatrix.bundled,
                                  resolver: SettingsAdvisor.resolver(base, target: target, draft: draft),
                                  macMemoryGB: SettingsLayerStore.thisMacMemoryGB, pages: draft.pages,
                                  month: store.monthSpend(), running: running, claudeBilling: billing)
    }

    private var projectName: String? {
        switch target {
        case .project(let id): return store.project(id)?.name
        default: return nil
        }
    }

    var body: some View {
        let m = wizard.canFinish ? model : nil
        VStack(spacing: 0) {
            header.disabled(busy || saved)
            Divider()
            if loaded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let tab = wizard.advancedTab {
                            if tab == .advisor {
                                inputs
                                SettingsAdvisorIntakeNotes(caveats: caveats)
                            }
                            if let m { SettingsAdvisorPage(model: m, tab: tab, choose: choose) }
                            else { missingFigures }
                        } else {
                            AdvisorProgress(step: wizard.step)
                            Text(m.map(SettingsAdvisor.noReadingMatch) == true ? "Before you process these pages" : wizard.step.question)
                                .font(.title2.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            switch wizard.step {
                            case .material:
                                AdvisorMaterialChoices(draft: $draft).disabled(busy)
                                Divider()
                                kindsRow
                            case .writing:
                                writingStep
                            case .limits:
                                limitsStep
                            case .review:
                                if let m { AdvisorRecommendation(model: m) }
                                else { missingFigures }
                            }
                        }
                    }
                    .disabled(saved)
                    .padding(wizard.advancedTab == nil ? 24 : 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(wizard.advancedTab?.rawValue ?? wizard.step.question)
            } else { Spacer() }
            Divider()
            footer(m)
        }
        .frame(minWidth: 760, idealWidth: 800, minHeight: 520, idealHeight: 590)
        .interactiveDismissDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ap.advisor")
        .onAppear(perform: load)
        .task(id: pickedFiles) {
            guard let urls = pickedFiles else { return }
            defer { pickedFiles = nil }
            guard await CloudDriveWarning.confirmUse(of: urls) else { return }
            measure(urls, expandFolders: true)
        }
        .onDisappear {
            pickedFiles = nil
            measureTask?.cancel()
            planTask?.cancel()
        }
    }

    private func load() {
        guard !loaded else { return }
        if case .collection(let folder) = target {
            switch CollectionSettingsFile.read(in: folder) {
            case .document(let d): doc = d
            case .missing: doc = nil
            case .unreadable:
                problem = "This collection's settings file could not be read. It will be set aside, not deleted, when you save."
            case .refused(let e): problem = "This collection's settings were left alone: \(e.description)."
            }
        }
        draft = SettingsAdvisor.draft(target, base: base, pages: pages)
        loaded = true
    }

    // MARK: Header and footer

    private var busy: Bool { !loaded || measuring || pickedFiles != nil || applying }
    private var missingFigures: some View {
        Text("The measured figures are missing from this build. You can still save your answers.")
    }

    private var readingVerticalWithVision: Bool {
        draft.answers.verticalText && useAppleVision && modelStore.model(for: .appleVision).id != OnDeviceModelClient.modelID
    }

    private var caveats: [String] {
        SettingsAdvisor.intakeCaveats(draft.answers,
            runningRouteID: readingVerticalWithVision ? "apple-vision" : nil)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(launch == .firstLaunch ? "Part 2 of 3 · Accuracy & Cost Advisor" : "Accuracy & Cost Advisor")
                    .font(.headline)
                Text(SettingsAdvisor.title(target, projectName: projectName))
                    .foregroundStyle(.primary.opacity(0.78)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if wizard.advancedTab != nil {
                Picker("Show", selection: Binding(get: { wizard.advancedTab ?? .advisor },
                                                  set: { wizard.advancedTab = $0 })) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                .accessibilityIdentifier("ap.advisor.tab")
                Button("Back to wizard") { wizard.advancedTab = nil }
                    .accessibilityIdentifier("ap.advisor.basic")
            } else {
                Button("Advanced…") {
                    commitInputs()
                    wizard.advancedTab = .advisor
                }
                .disabled(inputProblem != nil)
                .help("Adjust percentages, spending rules and individual choices, or explore the Range charts.")
                .accessibilityIdentifier("ap.advisor.advanced")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func footer(_ m: SettingsSheetModel?) -> some View {
        let saveByDefault = isPostIntake || m.map(SettingsAdvisor.noReadingMatch) != false
        return VStack(alignment: .leading, spacing: 7) {
            if applying {
                Text("Answers saved. Checking your Claude subscription before switching readers…")
            } else if !saved, let m, let words = SettingsAdvisor.runChangeWords(m) {
                Label("Apply changes Process Files for all collections: \(words).",
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.runChanges")
            }
            if wizard.canFinish, !saved, readingVerticalWithVision {
                Text("Save answers leaves Apple Vision on. Switch readers before processing vertical text.")
                    .font(.callout)
            }
            if let message = problem {
                Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Link("Advisor guide and benchmarks", destination: Handbook.Section.advisor.url)
                    .accessibilityIdentifier("ap.advisor.bench")
                Spacer()
                Button(saved ? "Close" : launch == .firstLaunch ? "Skip for now" : "Cancel") {
                    measureTask?.cancel()
                    planTask?.cancel()
                    onDone(AdvisorWizard.dismissal(launch: launch, alreadySaved: saved))
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("ap.advisor.cancel")
                if !saved {
                    if wizard.canGoBack {
                        Button("Back") { commitInputs(); wizard.back() }
                            .disabled(busy || inputProblem != nil)
                            .accessibilityIdentifier("ap.advisor.back")
                    }
                    if wizard.canFinish {
                        Button("Save answers") { saveAnswers() }
                            .keyboardShortcut(saveByDefault ? .defaultAction : nil)
                            .disabled(busy)
                            .help("Save answers only. Keep the current reader and document grouping.")
                            .accessibilityIdentifier("ap.advisor.save")
                        Button(SettingsAdvisor.applyTitle(target)) { if let m { apply(m) } }
                            .keyboardShortcut(saveByDefault ? nil : .defaultAction)
                            .disabled(m == nil || busy)
                            .help("Save the answers and use the proposed settings.")
                            .accessibilityIdentifier("ap.advisor.apply")
                    } else {
                        Button(wizard.step == .limits ? "See recommendation" : "Next") {
                            commitInputs()
                            wizard.next()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || inputProblem != nil)
                        .accessibilityIdentifier("ap.advisor.next")
                    }
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder private var writingStep: some View {
        Text("Dates, languages and scripts help us compare your pages with similar examples. Skip anything you’re unsure of.")
        periodAndLanguages
        writingRows
        if !caveats.isEmpty {
            if draft.answers.verticalText {
                Label(readingVerticalWithVision
                      ? "Process Files still uses Apple Vision. Choose another reader before processing vertical text."
                      : "Apple Vision struggles with vertical text, so the Advisor excludes it.",
                      systemImage: "exclamationmark.triangle")
            }
            SheetDisclosure("What to check on a sample", identifier: "ap.advisor.advice") {
                SettingsAdvisorIntakeNotes(caveats: caveats)
            }
        } else {
            Link(SettingsAdvisorIntake.guideTitle, destination: SettingsAdvisorIntake.guideURL)
                .accessibilityIdentifier("ap.advisor.historicalOCRGuide")
        }
    }

    private var inputProblem: String? {
        if let pageInput, AdvisorWizard.pages(pageInput) == nil { return "Enter a whole number of pages greater than zero." }
        if let budgetInput, !budgetInput.isEmpty, AdvisorWizard.dollars(budgetInput) == nil {
            return "Enter a dollar amount with up to two decimal places, or leave it blank to keep your limit."
        }
        return nil
    }

    private func commitInputs() {
        if let pageInput, let pages = AdvisorWizard.pages(pageInput) { draft.pages = pages }
        if let budgetInput, let amount = AdvisorWizard.dollars(budgetInput) { draft.setBudget(amount) }
        pageInput = nil
        budgetInput = nil
    }

    @ViewBuilder private var limitsStep: some View {
        let resolved = SettingsAdvisor.resolver(base, target: target, draft: draft)
        let cap = resolved.batchSpendingCapUSD
        let current = cap.map { $0.formatted(.currency(code: "USD")) } ?? "No limit per batch"
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 18) {
            GridRow {
                Text("About how many pages?")
                HStack {
                    TextField("Pages", text: Binding(get: { pageInput ?? String(draft.pages) }, set: { pageInput = $0 }))
                        .frame(width: 100)
                        .accessibilityIdentifier("ap.advisor.pages")
                    Text("For this estimate only").foregroundStyle(.primary.opacity(0.78))
                }
            }
            GridRow {
                Text("Most to spend")
                if habit == .none {
                    Text("$0 · Spending is off in Settings › Processing")
                        .accessibilityIdentifier("ap.advisor.spendingOff")
                } else if target == .general {
                    Text("\(current) · Change in Settings › Processing")
                        .accessibilityIdentifier("ap.advisor.generalLimit")
                } else {
                    HStack {
                        TextField(current, text: Binding(get: { budgetInput ?? "" }, set: { budgetInput = $0 }))
                            .frame(width: 100).accessibilityLabel("Most to spend in US dollars")
                            .accessibilityIdentifier("ap.advisor.budget")
                        Text("USD · Leave blank to keep your limit").foregroundStyle(.primary.opacity(0.78))
                    }
                }
            }
            if let monthly = resolved.monthlyLimitUSD {
                GridRow {
                    Text("Left this month")
                    Text(max(0, monthly - store.monthSpend().usd).formatted(.currency(code: "USD")))
                }
            }
            GridRow {
                Text("Time limit")
                Stepper(value: bind(\.hours, .hours), in: 1...168) {
                    Text("\(draft.answers.hours.formatted()) \(draft.answers.hours == 1 ? "hour" : "hours") of computer time")
                }
                .fixedSize().accessibilityIdentifier("ap.advisor.hours")
            }
        }
        .textFieldStyle(.roundedBorder)
        if let inputProblem { Text(inputProblem).foregroundStyle(.red) }
        Divider()
        Text("When results are close, what matters most?").font(.headline)
        Picker("Preference", selection: bind(\.preference, .preference)) {
            Text("Best accuracy").tag(SettingsPreference.bestMeasured)
            Text("Lower cost").tag(SettingsPreference.cheapestWithinPoint)
            Text("Less time").tag(SettingsPreference.fastestWithinPoint)
        }
        .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 420)
        .accessibilityIdentifier("ap.advisor.preference")
        Text("Lower cost and less time allow up to one point less accuracy.").foregroundStyle(.primary.opacity(0.78))
    }

    // MARK: Inputs

    private var habit: MoneyHabit {
        SettingsResolver(general: store.general).resolve(.moneyHabit).value.string.flatMap(MoneyHabit.init(rawValue:)) ?? .none
    }

    /// The layers above the target, for "Use inherited limit".
    private var inheritedResolver: SettingsResolver {
        switch target {
        case .collection: return SettingsResolver(general: store.general, project: base.project)
        case .project: return SettingsResolver(general: store.general)
        case .general: return SettingsResolver(general: SettingsLayer(kind: .general, name: "General"))
        }
    }

    private enum BatchLimit: Hashable { case inherited, unlimited, amount }

    private var batchLimit: Binding<BatchLimit> {
        Binding {
            guard draft.answers.isAnswered(.batchCeilingUSD) else { return .inherited }
            return draft.answers.noBatchCeiling ? .unlimited : .amount
        } set: { limit in
            draft.answers.noBatchCeiling = limit == .unlimited
            if limit == .inherited {
                draft.answers.inheritBatchCeiling()
                draft.answers.batchCeilingUSD = inheritedResolver.batchSpendingCapUSD ?? 0
            } else {
                draft.answers.touch(.batchCeilingUSD)
            }
        }
    }

    private func bind<T>(_ path: WritableKeyPath<CollectionInterviewAnswers, T>, _ key: SettingsKey) -> Binding<T> {
        Binding(get: { draft.answers[keyPath: path] }, set: { draft.answers[keyPath: path] = $0; draft.answers.touch(key) })
    }

    /// A value the public test sets are derived from: the mix is written with it.
    private func derives<T>(_ path: WritableKeyPath<CollectionInterviewAnswers, T>, _ key: SettingsKey) -> Binding<T> {
        Binding(get: { draft.answers[keyPath: path] },
                set: { draft.answers[keyPath: path] = $0; draft.answers.touch(key); draft.answers.touch(.mix) })
    }

    private var inputs: some View {
        SheetBox {
            Text("Batch settings").font(.headline)
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("Batch pages")
                        HStack {
                            TextField("Batch pages", value: Binding(get: { draft.pages }, set: { draft.pages = max(1, $0) }),
                                      format: .number)
                                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 90)
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("ap.advisor.pages")
                            Text("For this estimate only").font(.caption2).foregroundStyle(.primary)
                        }
                    }
                    GridRow {
                        Text("Batch spending limit")
                        if target == .general {
                            Text(generalLimitWords).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ap.advisor.generalLimit")
                        } else {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Picker("Batch spending limit", selection: batchLimit) {
                                    Text("Use inherited limit").tag(BatchLimit.inherited)
                                    Text("No limit").tag(BatchLimit.unlimited)
                                    Text("Set an amount").tag(BatchLimit.amount)
                                }
                                .labelsHidden().fixedSize()
                                .accessibilityIdentifier("ap.advisor.batchLimit")
                                if batchLimit.wrappedValue == .amount {
                                    TextField("Most to spend", value: bind(\.batchCeilingUSD, .batchCeilingUSD),
                                              format: .currency(code: "USD"))
                                        .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 100)
                                        .multilineTextAlignment(.trailing)
                                        .accessibilityIdentifier("ap.advisor.batchCeiling")
                                }
                            }
                            if let note = limitNote {
                                Text(note).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        }
                    }
                    GridRow {
                        Text("Time limit")
                        Stepper(value: bind(\.hours, .hours), in: 1...168) {
                            Text(draft.answers.hours == 1 ? "1 hour" : "\(Int(draft.answers.hours)) hours")
                        }
                        .accessibilityIdentifier("ap.advisor.hours")
                    }
                    if !isPostIntake {
                        GridRow {
                            Text("Document types")
                            kindsRow
                        }
                    }
                    GridRow {
                        Text("When two choices are close")
                        Picker("When two choices are close", selection: bind(\.preference, .preference)) {
                            Text("Best accuracy").tag(SettingsPreference.bestMeasured)
                            Text("Cheapest within 1 pt").tag(SettingsPreference.cheapestWithinPoint)
                            Text("Fastest within 1 pt").tag(SettingsPreference.fastestWithinPoint)
                        }
                        .labelsHidden().pickerStyle(.segmented).fixedSize()
                        .accessibilityIdentifier("ap.advisor.preference")
                    }
                }
                SheetDisclosure("Edit document mix", identifier: "ap.advisor.shares") { sharesRows }
                SheetDisclosure("Writing and layout", identifier: "ap.advisor.writing") { writingRows }
                SheetDisclosure("Dates, languages and priorities",
                                identifier: "ap.advisor.more") { moreRows }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("ap.advisor.inputs")
    }

    /// The general layer's limit is Settings › Processing's spending limit; the Advisor only says what it is.
    private var generalLimitWords: String {
        let cap = base.batchSpendingCapUSD
        let words = cap.map { $0 == 0 ? "nothing" : $0.formatted(.currency(code: "USD")) } ?? "no limit"
        return "\(words.prefix(1).uppercased() + words.dropFirst()) (Settings › Processing)"
    }

    private var limitNote: String? {
        if habit == .none {
            return "Spending is off in Settings › Processing."
        }
        var parts: [String] = []
        if batchLimit.wrappedValue == .inherited {
            parts.append(inheritedResolver.batchSpendingCapUSD.map { "Inherited: " + $0.formatted(.currency(code: "USD")) }
                         ?? "No inherited limit.")
        }
        if habit == .perMonth { parts.append("Your monthly limit still applies.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    @ViewBuilder private var kindsRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(draft.answers.documentKindShares.isEmpty && wizard.advancedTab == nil
                     ? "Unsure? Continue with a sample mix of pages." : SettingsAdvisor.mixSummary(draft.answers))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.mix")
                Spacer()
                if measuring {
                    if measureTotal == 0 {
                        ProgressView().controlSize(.small)
                        Text("Finding pages…").font(.caption)
                    } else {
                        ProgressView(value: Double(measuredCount), total: Double(measureTotal)).frame(width: 80)
                        Text("\(measuredCount) of \(measureTotal)").font(.caption).monospacedDigit()
                    }
                    Button("Stop") { measureTask?.cancel() }.controlSize(.small)
                } else {
                    Button(measureButtonTitle) {
                        if isPostIntake { measure(files) } else { chooseFiles() }
                    }
                        .controlSize(.small)
                        .disabled(pickedFiles != nil)
                        .help("Check up to \(KindMeasurement.sampleLimit) pages on this Mac for document types.")
                        .accessibilityIdentifier("ap.advisor.measure")
                }
            }
            if let measurementText {
                Text(measurementText).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var measureButtonTitle: String {
        if isPostIntake { return "Measure added files" }
        return draft.answers.measurement == nil ? "Measure from files…" : "Measure again…"
    }

    private var measurementText: String? {
        let a = draft.answers
        if let from = a.mixInheritedFrom { return wizard.advancedTab == nil ? nil : "Mix from \(from)" }
        guard let m = a.measurement else { return nil }
        var parts = ["Sample: \(m.sample) page\(m.sample == 1 ? "" : "s")"]
        if m.unsure > 0 { parts.append("\(m.unsure) uncertain") }
        if m.unknown > 0 { parts.append("\(m.unknown) unreadable") }
        if a.correctedMix { parts.append("Mix edited") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var sharesRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(CollectionInterviewAnswers.measuredKinds, id: \.self) { kind in
                percentRow(PageKindName.label(kind), id: kind, value: Binding(
                    get: { draft.answers.measuredShares[kind] ?? 0 },
                    set: { draft.answers.measuredShares[kind] = $0; draft.answers.correctedMix = true; draft.answers.touch(.mix) }))
            }
            ForEach(CollectionInterviewAnswers.unmeasuredKinds, id: \.self) { kind in
                percentRow(CollectionInterviewAnswers.unmeasuredLabel(kind), id: kind, note: "not measured", value: Binding(
                    get: { draft.answers.unmeasuredShares[kind] ?? 0 },
                    set: { draft.answers.unmeasuredShares[kind] = $0; draft.answers.touch(.mix) }))
            }
            Text("Estimate the share for types the app cannot detect.")
                .font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func percentRow(_ label: String, id: String, note: String? = nil, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(label)
            if let note { Text(note).font(.caption2).foregroundStyle(.primary) }
            Spacer()
            TextField(label, value: value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 60)
                .accessibilityIdentifier("ap.advisor.share.\(id)")
            Text("%")
        }
        .frame(maxWidth: 420)
    }

    @ViewBuilder private var moreRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Start from", selection: Binding(get: { draft.answers.startingPoint },
                                                        set: { if let p = $0 { draft.answers.fill(p) } })) {
                    Text("Choose…").tag(SettingsStartingPoint?.none)
                    ForEach(SettingsStartingPoint.allCases, id: \.self) { Text($0.name).tag(SettingsStartingPoint?.some($0)) }
                }
                .fixedSize()
                .help("Fill in editable batch limits.")
            }
            if draft.answers.filled.contains(SettingsKey.batchCeilingUSD.rawValue),
               let note = CollectionInterviewAnswers.moneyNote(point: draft.answers.startingPoint, habit: habit) {
                Text(note).font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
            periodAndLanguages
            Text("What matters most").font(.callout.weight(.semibold)).padding(.top, 4)
            ForEach(Array(draft.answers.order.enumerated()), id: \.element) { i, p in
                HStack {
                    Text("\(i + 1).").monospacedDigit()
                    Text(CollectionInterviewAnswers.priorityLabel(p))
                    Spacer()
                    TextField("weight", value: Binding(get: { draft.answers.weights[p] ?? 0 },
                                                       set: { draft.answers.weights[p] = max(0, $0); draft.answers.touch(.priorities) }),
                              format: .number.precision(.fractionLength(0)))
                        .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 50)
                        .accessibilityIdentifier("ap.advisor.weight.\(p.rawValue)")
                    Button { draft.answers.move(p, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(i == 0)
                        .accessibilityLabel("Move \(CollectionInterviewAnswers.priorityLabel(p)) up")
                    Button { draft.answers.move(p, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(i == draft.answers.order.count - 1)
                        .accessibilityLabel("Move \(CollectionInterviewAnswers.priorityLabel(p)) down")
                }
                .frame(maxWidth: 480)
            }
            Text("Set a weight for each priority. Set Names to 0 to skip finding names.")
                .font(.caption2).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            Stepper(value: bind(\.checkingMinutes, .checkingMinutes), in: 0...600, step: 5) {
                Text("Document-break checking: \(Int(draft.answers.checkingMinutes)) min")
            }
            .help("Time you can spend checking uncertain document breaks.")
        }
    }

    @ViewBuilder private var periodAndLanguages: some View {
        HStack(spacing: 4) {
            Text("Approximate years")
            TextField("from", value: derives(\.periodFrom, .period), format: .number.grouping(.never))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 70)
                .accessibilityLabel("Start year")
            Text("to")
            TextField("to", value: derives(\.periodTo, .period), format: .number.grouping(.never))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 70)
                .accessibilityLabel("End year")
        }
        SheetDisclosure("Languages: \(languageSummary)") {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(CollectionInterviewAnswers.languageChoices, id: \.code) { choice in
                    Toggle(choice.label, isOn: Binding(
                        get: { draft.answers.languages.contains(choice.code) },
                        set: { on in
                            draft.answers.languages.removeAll { $0 == choice.code }
                            if on { draft.answers.languages.append(choice.code) }
                            draft.answers.touch(.languages); draft.answers.touch(.mix)
                        }))
                }
            }
        }
    }

    private var writingRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Text runs in vertical columns", isOn: bind(\.verticalText, .verticalText))
                .help("Turn on for pages written in vertical columns. The Advisor then skips Apple Vision.")
                .accessibilityIdentifier("ap.advisor.verticalText")
            Toggle("I need to keep the original spelling", isOn: bind(\.diplomaticSpelling, .diplomaticSpelling))
                .help("Turn on if the transcription must keep the original spelling.")
                .accessibilityIdentifier("ap.advisor.diplomaticSpelling")
            SheetDisclosure("Script: \(scriptSummary)") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach([CollectionScript.kurrent, .fraktur], id: \.self) { s in
                        Toggle(s.label, isOn: Binding(
                            get: { draft.answers.latinForms.contains(s) },
                            set: {
                                if $0 { draft.answers.latinForms.insert(s) } else { draft.answers.latinForms.remove(s) }
                                draft.answers.touch(.scripts); draft.answers.touch(.mix)
                            }))
                    }
                    ForEach(CollectionScript.allCases.filter { !$0.isLatinForm }, id: \.self) { s in
                        percentRow(s.label, id: "script.\(s.rawValue)", value: Binding(
                            get: { draft.answers.scriptShares[s] ?? 0 },
                            set: { draft.answers.scriptShares[s] = $0; draft.answers.touch(.scripts); draft.answers.touch(.mix) }))
                    }
                }
            }
        }
    }

    private var languageSummary: String {
        let names = draft.answers.languages.compactMap { c in CollectionInterviewAnswers.languageChoices.first { $0.code == c }?.label }
        return names.isEmpty ? "not given" : names.joined(separator: ", ")
    }

    private var scriptSummary: String {
        let a = draft.answers
        var parts = a.latinForms.sorted { $0.rawValue < $1.rawValue }.map(\.label)
        parts += a.scriptShares.filter { $0.value > 0 }.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.label) \(String(format: "%g", $0.value))%" }
        return parts.isEmpty ? "the Latin alphabet" : parts.joined(separator: ", ")
    }

    // MARK: Choosing, saving and applying

    /// A stage row's or a range mark's choice: a route, or the app's pick again (nil).
    private func choose(_ stage: String, _ routeID: String?) {
        draft.choices[stage] = routeID.map(SettingsAdvisor.Choice.route) ?? .appPick
    }

    private func saveAnswers() {
        let out = SettingsAdvisor.save(draft, to: target, store: store, doc: doc, choices: false)
        doc = out.doc
        if out.ok { onDone(.savedAnswers) } else { problem = out.problem }
    }

    private func apply(_ m: SettingsSheetModel) {
        let changes = SettingsAdvisor.runChanges(m)
        let out = SettingsAdvisor.save(draft, to: target, store: store, doc: doc, choices: true)
        doc = out.doc
        guard out.ok else { problem = out.problem; return }
        saved = true
        var plan: String?
        for change in changes {
            if case .readingByPlan(let model) = change { plan = model } else { SettingsAdvisor.applyRun(change) }
        }
        guard let plan else { onDone(.applied); return }
        // The plan is switched on only once Claude Code's subscription sign-in is confirmed.
        applying = true
        let binary = claudeBinary
        planTask = Task {
            let billing = await claudeUsage.refresh(binary: binary, force: true)
            applying = false
            guard !Task.isCancelled else { return }
            guard binary == claudeBinary, billing == .subscription else {
                problem = "Your answers and choices are saved, but Claude Code's subscription sign-in could not be confirmed, so the reader is unchanged. Check its sign-in in Settings › Accounts."
                return
            }
            SettingsAdvisor.applyRun(.readingByPlan(model: plan))
            onDone(.applied)
        }
    }

    // MARK: Measuring

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .pdf, .folder]
        panel.prompt = "Measure"
        panel.message = "Choose photos, PDFs or a folder of files to measure."
        guard panel.runModal() == .OK else { return }
        pickedFiles = panel.urls
    }

    private func measure(_ urls: [URL], expandFolders: Bool = false) {
        problem = nil
        measuring = true
        measuredCount = 0
        measureTotal = 0
        measureTask = Task {
            defer { measuring = false }
            let sampling = Task.detached(priority: .utility) {
                KindMeasurement.sample(expandFolders ? KindMeasurement.inputFiles(in: urls) : urls)
            }
            let sample = await withTaskCancellationHandler {
                await sampling.value
            } onCancel: {
                sampling.cancel()
            }
            guard !Task.isCancelled else { return }
            guard !sample.isEmpty else {
                problem = "No readable PDF pages or supported photos (JPEG, PNG, HEIC or TIFF) were found."
                return
            }
            measureTotal = sample.count
            var kinds: [PageKind?] = []
            for page in sample {
                if Task.isCancelled { return }
                let kind = await Task.detached(priority: .utility) { await page.classify() }.value
                kinds.append(kind)
                measuredCount = kinds.count
            }
            guard !Task.isCancelled else { return }
            let m = KindMeasurement.tally(kinds)
            if m.counts.isEmpty {
                if #available(macOS 26, *) {
                    problem = "The app could not tell the kind of document on any of the sampled pages."
                } else {
                    problem = "Measuring kinds of document requires macOS 26 or later."
                }
            } else {
                draft.answers.take(m)
            }
        }
    }
}

/// The Advisor's page for one tab, from a model alone, so the self-test renders exactly what the sheet draws: this
/// batch's totals and the four stage rows, or the Range charts.
struct SettingsAdvisorPage: View {
    let model: SettingsSheetModel
    let tab: SettingsAdvisorSheet.Tab
    var choose: (String, String?) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch tab {
            case .advisor: advisor
            case .range: SettingsRangeTab(model: model, choose: choose)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var advisor: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(model.totals) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.label).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Text(t.value).font(.title3.weight(.semibold))
                    if let d = t.detail {
                        Text(d).font(.caption2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ap.advisor.totals")
        if !model.toRelax.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("To do better").font(.caption.weight(.semibold))
                ForEach(model.toRelax, id: \.self) { Text("• \($0)").font(.caption).fixedSize(horizontal: false, vertical: true) }
            }
        }
        ForEach(model.cards) { card in
            AdvisorStageRow(card: card, choose: { choose(card.id, $0) })
        }
    }
}

/// One stage's row: the pick with its measured figure, cost and time, the next step up, and a way to choose another.
struct AdvisorStageRow: View {
    let card: SettingsSheetModel.Card
    var choose: (String?) -> Void
    /// The Advanced route rows are listed while Settings › Advanced offers them, and the row's own choice always.
    @AppStorage(DefaultsKeys.offerExperimentalRoutes) private var offerExperimental = false
    private var tier: RouteTier { offerExperimental ? .advanced : .standard }
    private func showsInSummary(_ part: SettingsSheetModel.PartRow) -> Bool {
        part.id == card.parts.first?.id || part.warning || part.id == "checking"
    }

    var body: some View {
        SheetBox {
            HStack(alignment: .firstTextBaseline) {
                Text(card.title).font(.headline)
                Spacer()
                Text(card.weight).font(.caption)
            }
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(card.routeName).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    chip(card.family)
                    if card.isCustom { chip("Your choice") }
                }
                ForEach(card.parts.filter(showsInSummary), content: partFigure)
                Text("Cost \(card.cost) · Time \(card.time) · Memory \(card.memory)").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                if let trainingCost = card.trainingCost {
                    Label { Text(trainingCost).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "lock.shield").foregroundStyle(.orange)
                    }
                    .font(.caption)
                }
                Text(nextStep).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ap.advisor.next.\(card.id)")
                if let now = card.runsNow {
                    Text(now).font(.caption).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ap.advisor.now.\(card.id)")
                }
                HStack {
                    Menu("Choose another…") {
                        ForEach(card.options.filter { $0.tier <= tier || $0.id == card.routeID }) { o in
                            Button(o.blocked.map { "\(o.name) (\($0))" } ?? o.name) { choose(o.id) }
                                .disabled(o.blocked != nil || o.id == card.routeID)
                        }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("ap.advisor.override.\(card.id)")
                    if card.isCustom || card.hasOverride {
                        Button("Use recommendation") { choose(nil) }
                            .help("Apply clears any saved override for this step, including an inherited one.")
                            .accessibilityIdentifier("ap.advisor.reset.\(card.id)")
                    }
                    Spacer()
                }
                SheetDisclosure("Details and benchmarks", identifier: "ap.advisor.details.\(card.id)") { details }
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("ap.advisor.stage.\(card.id)")
    }

    /// "Next step up: X would give +2.1 points: raise the ceiling by $1.20."
    private var nextStep: String {
        guard let b = card.better.first else { return "Next step up: nothing measured does better here." }
        return "Next step up: \(b.name) would give \(b.gain): \(b.reason)."
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.why).fixedSize(horizontal: false, vertical: true)
            ForEach(card.parts.filter { !showsInSummary($0) }, content: partFigure)
            ForEach(card.labels, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            Link("How this was measured", destination: handbook.url)
                .font(.caption)
                .accessibilityIdentifier("ap.advisor.handbook.\(card.id)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func partFigure(_ part: SettingsSheetModel.PartRow) -> some View {
        let route = part.routeName.flatMap { $0 == card.routeName ? nil : $0 }
        let figure = "\(part.label): \(part.figure)" + (route.map { " · \($0)" } ?? "")
        if part.warning {
            Label { Text(figure).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } else {
            Text(figure).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The Settings Handbook section that writes out how this stage's figures were measured.
    private var handbook: Handbook.Section {
        switch card.id {
        case "reading": return .reading
        case "segmentation": return .documentBreaks
        case "dating", "entities": return .datesAndNames
        default: return .handbook
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}

/// A button that opens the Advisor for Process Files' output folder (the collection), scaled to `pages`.
struct SettingsAdvisorButton: View {
    let title: String
    let pages: Int
    @State private var showing = false

    /// The folder Process Files writes into, resolved as it resolves it.
    static func outputFolder() -> URL? {
        #if DEBUG
        if let folder = ProcessorUITestConfiguration.outputDirectory { return folder }
        #endif
        return ModelSelectionStore.savedOutputDirectory()
    }

    var body: some View {
        Button(title) { showing = true }
            .sheet(isPresented: $showing) {
                SettingsAdvisorSheet(target: Self.outputFolder().map(SettingsAdvisor.Target.collection) ?? .general,
                                     pages: max(1, pages)) { _ in showing = false }
            }
    }
}
