#if DEBUG // a test driver, compiled out of Release
import Foundation
import ArchiveCore
import ProcessorCore

/// Headless, $0 self-test of the Settings window's tabs (W49.proc-settings-redesign-core), gated by
/// `SETTINGS_TABS_TEST=1` (does nothing in normal use). Checks that every setting the window sets has exactly one home
/// tab (`SettingsTabOwnership`), that the Advanced groups know their defaults and count and reset as the Processing tab
/// says, that every measured route row has a tier, and that the reader and the presets read the stored flags as a run
/// does, and that what the tabs store reaches a run's `ResolvedRunConfig` and survives its JSON round trip. No model call, no network, no Keychain read, no window; scratch defaults domains only. Writes the table as
/// `OWNER <key> <tab>` lines, which `scripts/test-settings-tabs.sh` holds each tab's source file to.
@MainActor
enum SettingsTabsTestDriver {
    private static var didRun = false
    private static var lines: [String] = []
    private static var failures = 0

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["SETTINGS_TABS_TEST"] == "1" else { return }
        didRun = true
        Task { @MainActor in run() }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { lines.append("PASS \(name)") } else {
            failures += 1
            lines.append("FAIL \(name) \(detail())")
        }
    }

    static func run() {
        defer { finish() }
        ownership()
        check("search matches words case-insensitively across the index",
              SettingsSearchDestination.matches("  DARK mode  ").first == .appearance)
        check("search can match a model name or a non-Processing control",
              SettingsSearchDestination.matches("Qwen3-VL").first == .readers
              && SettingsSearchDestination.matches("external drive").first == .models
              && SettingsSearchDestination.matches("processing log").first == .log)
        check("search finds specific Advanced controls by their label",
              SettingsSearchDestination.matches("Custom OCR prompt").first == .customPrompt
              && SettingsSearchDestination.matches("Minimum confidence").first == .visionTuning)
        check("search reports no results for a blank or unmatched query",
              SettingsSearchDestination.matches("  ").isEmpty
              && SettingsSearchDestination.matches("Export segment JSON").isEmpty)
        let inventory = LocalAIInventory()
        check("local AI model mapping covers every managed reader once",
              LocalAIPlan.Model.allCases.compactMap(\.reader) == ManagedOCRModel.allCases)
        let breaks = inventory.plan(budgetGB: 32, enabled: [.breaks])
        check("local AI counts published document breaks once on supported Macs",
              ManagedGemma.supportedArchitecture
                ? inventory.sizes[.segmenter] == 2700 && breaks.selected.contains(.segmenter)
                    && breaks.downloads == (inventory.installed.contains(.segmenter) ? [] : [.segmenter])
                : inventory.sizes[.segmenter] == nil && breaks.downloads.isEmpty)
        check("local AI budget and opt-outs are local to Models",
              [DefaultsKeys.localAIWeightBudget, DefaultsKeys.localAIOmissions].allSatisfy {
                  SettingsTabOwnership.owner(of: $0) == .models
              })
        if ManagedGemma.supportedArchitecture {
            check("layout in the model budget excludes the common runtime",
                  inventory.sizes[.layout] == NewspaperDetector.ppDocLayoutV3.weightsMB && inventory.sizes[.layout] == 134)
        }
        advanced()
        routeTiers()
        readerAndPresets()
        localHD()
        scannedPDFReaders()
        runConfigRoundTrip()
        datingPreferences()
        surfaceBudgetChecks()
        subscriptionToolSwitchChecks()
    }

    // 1-3. Tabs in toolbar order and a single home for each setting.
    private static func ownership() {
        check("1 tabs in order", SettingsTab.allCases.map(\.title) == [
            "General", "Processing", "Output", "Capture", "Models", "Subscriptions", "APIs", "Advanced",
        ])
        var seen: [String: SettingsTab] = [:]
        var twice: [String] = []
        for (key, tab) in SettingsTabOwnership.owners {
            if let other = seen[key], other != tab { twice.append("\(key): \(other.title), \(tab.title)") }
            seen[key] = tab
            lines.append("OWNER \(key) \(tab.rawValue)")
        }
        // The Advanced defaults, for the script's check against the app's own declarations (tab-separated).
        for key in SettingsAdvanced.groups.flatMap(\.keys) {
            switch SettingsAdvanced.defaultValue(key) {
            case let b as Bool: lines.append("DEFAULT \(key)\t\(b)")
            case let n as Double: lines.append("DEFAULT \(key)\t\(n)")
            case let s as String: lines.append("DEFAULT \(key)\t\"\(s)\"")
            default: break
            }
        }
        check("2 no setting has two home tabs", twice.isEmpty, twice.joined(separator: "; "))
        // The settings the window must still set (processor-settings-redesign.md §6.2, call 13: nothing dropped).
        let expected = [
            DefaultsKeys.selectedProvider, DefaultsKeys.selectedThinking, DefaultsKeys.useGateway, DefaultsKeys.useLocalAgent,
            DefaultsKeys.useAppleVision, DefaultsKeys.gatewayBaseURL, DefaultsKeys.gatewayModelID, DefaultsKeys.gatewayDisplayName,
            DefaultsKeys.gatewayInputCost, DefaultsKeys.gatewayOutputCost, DefaultsKeys.gatewayUpstreamProvider,
            DefaultsKeys.gatewayLocalModel, DefaultsKeys.gatewayLocalEscalates, DefaultsKeys.visionUseLLMJudgment,
            DefaultsKeys.visionLanguages, DefaultsKeys.visionFastRecognition, DefaultsKeys.visionMinimumConfidence,
            DefaultsKeys.visionCustomVocabulary, DefaultsKeys.ocrCascadeRoute, DefaultsKeys.ocrCascadeOnDisagreement,
            DefaultsKeys.ocrPostCorrection, DefaultsKeys.ocrPageKindRouting, DefaultsKeys.visionPhotoRetry, DefaultsKeys.taggingModeRaw,
            DefaultsKeys.tagVocabulary,
            DefaultsKeys.enableCollectionSegmentation, DefaultsKeys.confirmCollectionIDs, DefaultsKeys.reviewDocumentSegmentation,
            DefaultsKeys.reviewAllProposedBoundaries,
            DefaultsKeys.sendPreviousImage, DefaultsKeys.macItemFields, DefaultsKeys.mergeDocuments,
            DefaultsKeys.customOCRPrompt, DefaultsKeys.segmentationApproach, DefaultsKeys.localSegmenterPartner,
            DefaultsKeys.localSegmenterBaseURL, DefaultsKeys.localSegmenterModelID, DefaultsKeys.rotationModeRaw,
            DefaultsKeys.reviewRotation, DefaultsKeys.imageResolutionPercent, DefaultsKeys.standardImageSizeMB,
            DefaultsKeys.pdfImageSizeMB, DefaultsKeys.exportedImageSizeMB, DefaultsKeys.outputImageFile, DefaultsKeys.textColumns,
            DefaultsKeys.skipAlreadyProcessed, DefaultsKeys.preOCRedInput, DefaultsKeys.batchMode, DefaultsKeys.ocrWorkerCount,
            DefaultsKeys.writeLogFile, DefaultsKeys.liveProcessingMode, DefaultsKeys.readContainerLabels, DefaultsKeys.driveClientId,
            DefaultsKeys.localAgentTool, DefaultsKeys.localAgentBinaryPath, DefaultsKeys.localAgentModel,
            DefaultsKeys.offerExperimentalRoutes, AppAppearance.defaultsKey,
        ] + [SettingsKey.straightenReadingCopy, .linkPrintedNotes, .linkPrintedNavigation, .exportTablesAsCSV, .placeHandOnImage, .searchableFor, .dateImageEveryDocument, .dateLocalImage,
             .lowConfidenceNames, .numericDatesDayFirst, .dateYearRange, .dateOldStyleDualYears, .scanNewspapersDocLayoutYOLO, .staysOnMac, .noTraining,
             .keepPreservationCopies, .moneyHabit, .monthCeilingUSD, .batchCeilingUSD, .weeklyPlanLimit].map(\.rawValue)
            + LLMProvider.allCases.filter { $0 != .appleVision }.map { "keychain:\($0.rawValue)" }
        let homeless = expected.filter { seen[$0] == nil }
        check("2 every setting the window sets has a home tab", homeless.isEmpty, homeless.joined(separator: ", "))
        for key in [DefaultsKeys.taggingModeRaw, DefaultsKeys.segmentationApproach] {
            check("3 \(key) belongs to Processing", SettingsTabOwnership.owner(of: key) == .processing, seen[key]?.home ?? "nil")
        }
        let moved: [(SettingsTab, [String])] = [
            (.general, [AppAppearance.defaultsKey, SettingsKey.staysOnMac.rawValue, DefaultsKeys.hideSetupWizardCard]),
            (.subscriptions, [DefaultsKeys.localAgentTool, SettingsKey.weeklyPlanLimit.rawValue]),
            (.apis, [DefaultsKeys.batchMode, SettingsKey.noTraining.rawValue, SettingsKey.moneyHabit.rawValue,
                     SettingsKey.monthCeilingUSD.rawValue, SettingsKey.batchCeilingUSD.rawValue, "keychain:Gateway"]),
            (.advanced, [SettingsKey.dateYearRange.rawValue, SettingsKey.dateOldStyleDualYears.rawValue,
                         SettingsKey.dateImageEveryDocument.rawValue]),
        ]
        for (tab, keys) in moved {
            for key in keys {
                check("3 \(key) belongs to \(tab.title)", seen[key] == tab, seen[key]?.home ?? "nil")
            }
        }
        check("3 new runs skip tagging for the retired preference",
              TaggingMode.fromPreference(TaggingMode.copySource.rawValue) == .none, "")
    }

    // 4. The Advanced groups: a reason each, a default each key, and a count and a reset that mean what they say.
    private static func advanced() {
        for g in SettingsAdvanced.groups {
            check("4 \(g.id) says why it is Advanced", !g.why.isEmpty)
            for key in g.keys {
                check("4 \(key) knows its default", SettingsAdvanced.defaultValue(key) != nil)
            }
        }
        let suite = ThrowawayDefaults.name("settings-tabs-test")
        guard let d = UserDefaults(suiteName: suite) else { return check("4 a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        let general = SettingsResolver(general: SettingsLayer(kind: .general, name: "General"), project: nil, collection: nil)
        check("4 nothing set: nothing in use", SettingsAdvanced.activeGroups(in: d, resolver: general).isEmpty)
        d.set(4, forKey: DefaultsKeys.ocrWorkerCount)
        d.set(100.0, forKey: DefaultsKeys.imageResolutionPercent)
        d.set(LocalSegmenter.defaultBaseURL, forKey: DefaultsKeys.localSegmenterBaseURL)
        check("4 a stored default is not in use", SettingsAdvanced.activeGroups(in: d, resolver: general).isEmpty,
              SettingsAdvanced.activeGroups(in: d, resolver: general).map(\.id).joined(separator: ", "))
        d.set(8, forKey: DefaultsKeys.ocrWorkerCount)
        d.set(ThinkingLevel.high.rawValue, forKey: DefaultsKeys.selectedThinking)
        let active = SettingsAdvanced.activeGroups(in: d, resolver: general).map(\.id)
        check("4 a changed value is in use", active == ["thinking", "workers"], active.joined(separator: ", "))
        var layer = SettingsLayer(kind: .collection, name: "Letters")
        layer.set(.lowConfidenceNames, .bool(true), source: .setByUser(Date()))
        let collection = SettingsResolver(general: general.general, project: nil, collection: layer)
        check("4 a collection's layered switch is in use there",
              SettingsAdvanced.activeGroups(in: d, resolver: collection).map(\.id).contains("low-confidence-names"))
        check("4 and not in the general defaults",
              !SettingsAdvanced.activeGroups(in: d, resolver: general).map(\.id).contains("low-confidence-names"))
        if let workers = SettingsAdvanced.group("workers") { SettingsAdvanced.reset(workers, in: d) }
        check("4 Reset removes the stored value", d.object(forKey: DefaultsKeys.ocrWorkerCount) == nil
              && !SettingsAdvanced.activeGroups(in: d, resolver: general).map(\.id).contains("workers"))
        // A launch argument arrives as text: "NO" and "4" are the defaults, not changes.
        d.removeObject(forKey: DefaultsKeys.selectedThinking)
        d.set("NO", forKey: DefaultsKeys.offerExperimentalRoutes)
        d.set("4", forKey: DefaultsKeys.ocrWorkerCount)
        check("4 a default given as text is not in use", SettingsAdvanced.activeGroups(in: d, resolver: general).isEmpty,
              SettingsAdvanced.activeGroups(in: d, resolver: general).map(\.id).joined(separator: ", "))
        d.removeObject(forKey: DefaultsKeys.offerExperimentalRoutes)
        var forms = SettingsLayer(kind: .collection, name: "Letters")
        forms.set(.searchableFor, .strings(SettingsAdvanced.searchableEverywhere), source: .setByUser(Date()))
        check("4 the Output tab's searchable PDF form is not an Advanced setting",
              !SettingsAdvanced.activeGroups(in: d, resolver: SettingsResolver(general: general.general, project: nil, collection: forms))
                .map(\.id).contains("searchable"))
        forms.set(.searchableFor, .strings(["jpeg/*"]), source: .setByUser(Date()))
        check("4 a per-format searchable list is",
              SettingsAdvanced.activeGroups(in: d, resolver: SettingsResolver(general: general.general, project: nil, collection: forms))
                .map(\.id).contains("searchable"))
        check("4 lower-scoring choices are off by default", RouteTier.current(d) == .standard)
        d.set(true, forKey: DefaultsKeys.offerExperimentalRoutes)
        check("4 the Advanced switch offers them", RouteTier.current(d) == .advanced
              && SettingsAdvanced.activeGroups(in: d, resolver: general).map(\.id).contains("experimental"))
    }

    // 5. Every route row has a tier; a lost or floor row, a trained model and a lower-scoring reader are Advanced,
    // say why, and are never a card's pick.
    private static func routeTiers() {
        guard let table = SettingsRouteTable.bundled else { return check("5 the bundled table loads", false) }
        var routes = 0
        var wrong: [String] = []
        for stage in table.stages {
            for r in stage.routes {
                routes += 1
                let tier = SettingsAdvanced.tier(of: r)
                if !r.offered || r.afterTraining || r.lowerScoring {
                    if tier != .advanced { wrong.append("\(stage.id)/\(r.id)") }
                    check("5 \(stage.id)/\(r.id) says why it is Advanced", !(SettingsAdvanced.why(r) ?? "").isEmpty)
                } else if tier != .standard {
                    wrong.append("\(stage.id)/\(r.id)")
                }
            }
        }
        check("5 every route row has a tier", routes > 0 && wrong.isEmpty, "\(routes) rows; wrong: " + wrong.joined(separator: ", "))
        if let fm = table.stage("reading")?.route("apple-fm-27") {
            let fmWhy = SettingsAdvanced.why(fm) ?? ""
            let strictText = fm.strict("overall").map { String(format: "%.1f", $0) } ?? ""
            check("5 the on-device row reports the rescored Apple Vision comparison (S-283)",
                  fmWhy.hasPrefix("Apple Vision scored 83.2")
                    && !strictText.isEmpty && fmWhy.contains("against \(strictText) for the on-device model")
                    && !fmWhy.contains("83.1") && !fmWhy.contains("42.4"),
                  fmWhy)
            let otherAdvanced = table.stages.flatMap(\.routes)
                .filter { $0.id != "apple-fm-27" && SettingsAdvanced.tier(of: $0) == .advanced }
            check("5 other Advanced rows still describe their own route (S-283)",
                  !otherAdvanced.isEmpty && otherAdvanced.allSatisfy { r in
                      let w = SettingsAdvanced.why(r) ?? ""
                      return !w.isEmpty && !w.contains("for the on-device model")
                  })
        } else {
            check("5 apple-fm-27 is a reading row", false)
        }
        trainedGateWords(table)
        let model = SettingsSheetModel(
            table: table, pairs: OCRPairMatrix.bundled,
            resolver: SettingsResolver(general: SettingsLayer(kind: .general, name: "General"), project: nil, collection: nil),
            macMemoryGB: 16, pages: 1000,
            running: .init(readingRouteID: "apple-vision", readingName: "Apple Vision on this Mac", segmentation: .manual),
            claudeBilling: .unknown)
        for card in model.cards {
            let stageRoutes = table.stage(card.id)?.routes ?? []
            let route = card.routeID.flatMap { id in stageRoutes.first { $0.id == id } }
            check("5 the \(card.id) card's pick is not an Advanced row",
                  card.isCustom || route.map { SettingsAdvanced.tier(of: $0) != .advanced } ?? true, card.routeID ?? "none")
            check("5 the \(card.id) card's choices each carry their row's tier", card.options.allSatisfy { o in
                stageRoutes.first { $0.id == o.id }.map { SettingsAdvanced.tier(of: $0) == o.tier } ?? false
            })
        }
    }

    // 5b. A trained model's Advanced reason says what its gate measured (W47.settings-trained-label): "small held-out
    // set" only when the manifest's gate.label says so, with the kit README's rate for that many documents; otherwise the
    // manifest's held-out figure. Manifests are read through the seam; no file is touched.
    private static func trainedGateWords(_ table: SettingsRouteTable) {
        guard let row = table.stages.lazy.flatMap(\.routes).first(where: \.afterTraining) else {
            return check("5b the bundled table has an after-training row", false)
        }
        func manifest(_ heldout: String, _ gate: String) -> String {
            #"{"kit_version":"seg-kit-1","prompt_id":"c1","anchor":{"box":"Lincoln","pages_exact":34.87},"heldout":"#
                + heldout + #","gate":"# + gate + "}"
        }
        let small2 = manifest(#"{"gate_folders":1,"gate_documents":2,"gate_gaps":180}"#,
                              #"{"passed":true,"label":"small held-out set","labels":["run 1: small held-out set"]}"#)
        let small6 = manifest(#"{"gate_folders":1,"gate_documents":6,"gate_gaps":120}"#,
                              #"{"passed":true,"label":"small held-out set","labels":[]}"#)
        let smallGaps = manifest(#"{"gate_folders":3,"gate_documents":40,"gate_gaps":90}"#,
                                 #"{"passed":true,"label":"small held-out set","labels":[]}"#)
        let full = manifest(#"{"gate_folders":4,"gate_documents":31,"gate_gaps":412}"#,
                            #"{"passed":true,"label":null,"labels":[]}"#)
        let failed = manifest(#"{"gate_folders":4,"gate_documents":31,"gate_gaps":412}"#,
                              #"{"passed":false,"label":null,"labels":[]}"#)
        func read(_ json: String?) -> (URL) -> Data? {
            { url in url.lastPathComponent == LocalSegmenter.manifestName ? json.map { Data($0.utf8) } : nil }
        }
        func loaded(_ json: String) -> LocalSegmenter.Manifest? {
            LocalSegmenter.loadedManifest(modelID: "/models/mine", read: read(json))
        }
        func why(_ json: String?) -> String {
            SettingsAdvanced.why(row, trained: json.flatMap(loaded)) ?? "nil"
        }
        let none = why(nil), w2 = why(small2), w6 = why(small6), wg = why(smallGaps), wf = why(full), wx = why(failed)
        check("5b no loaded model: no held-out claim", !none.contains("small") && !none.contains("checked on"), none)
        check("5b small, two documents: the label and a quarter of the time",
              w2.contains("small held-out set") && w2.contains("180 known held-out gaps in 2 documents")
              && w2.contains("3.5 points worse") && w2.contains("a quarter of the time"), w2)
        check("5b small, six documents: one time in ten", w6.contains("small held-out set") && w6.contains("one time in ten"), w6)
        check("5b small on gaps alone: the interval is wider", wg.contains("small held-out set")
              && wg.contains("fewer than 267 known gaps") && !wg.contains("quarter"), wg)
        check("5b a full gate: its figure and never \"small\"",
              !wf.contains("small") && wf.contains("412 known held-out gaps in 31 documents"), wf)
        check("5b a failed gate is not called checked", wx.contains("did not pass") && !wx.contains("checked"), wx)
        check("5b the shipped build has no manifest to describe",
              LocalSegmenter.loadedManifest(modelID: LocalSegmenter.defaultModelID, read: read(full)) == nil)
        check("5b a refused model has none", LocalSegmenter.loadedManifest(modelID: "/models/mine", read: read(nil)) == nil)
        let note = LocalSegmenterControls.modelNote("/models/mine", read: read(small2)) ?? ""
        check("5b the Model field's note says the gate's words", note.hasPrefix("Your model is a trained model checked on a "
              + "small held-out set") && note.hasSuffix("."), note)
        check("5b the Model field's note gives a refusal's reason",
              LocalSegmenterControls.modelNote("/models/mine", read: read(nil))?.contains("has no") == true)
        check("5b unpublished default model shows the 1.0 gate note (W50.rc-local-seg-gate)",
              LocalSegmenterControls.modelNote(LocalSegmenter.defaultModelID, published: false) == LocalSegmenter.unpublishedDefaultMessage
              && LocalSegmenterControls.modelNote("", published: false) == LocalSegmenter.unpublishedDefaultMessage)
        check("5b once published, the shipped model has no note",
              LocalSegmenterControls.modelNote(LocalSegmenter.defaultModelID) == nil
              && LocalSegmenterControls.modelNote("") == nil)
    }

    // 6. The reader menu and the presets read the four backend flags exactly as a run does.
    private static func readerAndPresets() {
        let suite = ThrowawayDefaults.name("settings-reader-test")
        guard let d = UserDefaults(suiteName: suite) else { return check("6 a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        for choice in [ReaderChoice.appleVision, .onDevice, .localAgent, .gateway, .direct(.gemini, "gemini-x"),
                       .direct(.openrouter, "vendor/model:free")] {
            check("6 \(choice.tag) round-trips its tag", ReaderChoice(tag: choice.tag) == choice)
        }
        d.set(true, forKey: DefaultsKeys.useLocalAgent)
        check("6 the Local Agent flag reads as the CLI reader", ReaderChoice.current(d) == .localAgent)
        let config = ResolvedRunConfig.fromDefaults(d)
        check("6 and a run reads it the same way", config.localAgent != nil)
        d.set(false, forKey: DefaultsKeys.useLocalAgent)
        d.set(true, forKey: DefaultsKeys.useGateway)
        check("6 the gateway flag reads as the gateway", ReaderChoice.current(d) == .gateway)
        check("6 a gateway that is not local is no Local HD preset", !WorkflowPreset.localHD.matches(d, cluster: false))
        d.set(true, forKey: DefaultsKeys.gatewayLocalModel)
        d.set("fixture", forKey: DefaultsKeys.gatewayModelID)
        d.set("https://gateway.example/v1", forKey: DefaultsKeys.gatewayBaseURL)
        check("6 a remote URL marked local is no Local HD preset", !WorkflowPreset.localHD.matches(d, cluster: false))
        d.set("http://127.0.0.1:1234/v1", forKey: DefaultsKeys.gatewayBaseURL)
        check("6 a local gateway is the Local HD preset", WorkflowPreset.localHD.matches(d, cluster: false)
              && !WorkflowPreset.cloud.matches(d, cluster: false))
        d.set(false, forKey: DefaultsKeys.useGateway)
        d.set(LLMProvider.anthropic.rawValue, forKey: DefaultsKeys.selectedProvider)
        if case .direct(let p, _) = ReaderChoice.current(d) {
            check("6 no flag reads as the selected provider's model", p == .anthropic)
        } else {
            check("6 no flag reads as the selected provider's model", false)
        }
        check("6 a direct key is the Cloud preset", WorkflowPreset.cloud.matches(d, cluster: false)
              && !WorkflowPreset.fastFree.matches(d, cluster: false))
        check("6 the Cluster preset follows the cluster answer", WorkflowPreset.cluster.matches(d, cluster: true)
              && !WorkflowPreset.cluster.matches(d, cluster: false))
        // 6s (W49.proc-stays-on-mac-gray-cloud): "Keep pages on this Mac" grays out exactly the readers that send pages away.
        let onMac: [ReaderChoice] = [.appleVision, .onDevice, .managed(.qwen35_9B)]
        let away: [ReaderChoice] = [.localAgent, .direct(.gemini, "gemini-x"), .direct(.openrouter, "vendor/model:free")]
        check("6s Apple Vision, the on-device model and a managed model read on this Mac",
              onMac.allSatisfy { $0.readsOnThisMac(gatewayLocal: false) })
        check("6s the CLI and every API reader send pages away", away.allSatisfy { !$0.readsOnThisMac(gatewayLocal: true) })
        check("6s the gateway reads on this Mac only when it is the user's own local server",
              ReaderChoice.gateway.readsOnThisMac(gatewayLocal: true) && !ReaderChoice.gateway.readsOnThisMac(gatewayLocal: false))
        check("6s the switch grays them out, and off it offers them", ReaderChoice.grayOffMac(staysOnMac: true)
              && !ReaderChoice.grayOffMac(staysOnMac: false))
        check("6s with the switch on, the Cloud preset is unavailable and says why",
              WorkflowPreset.cloud.unavailableReason(grayOffMac: true)?.contains("Keep pages on this Mac") == true
              && WorkflowPreset.cloud.unavailableReason(grayOffMac: false) == nil
              && WorkflowPreset.fastFree.unavailableReason(grayOffMac: true) == nil)
    }

    // 6p (W49.proc-s342-verify, S-343). The Scanned PDFs reader menu offers what a run can resolve: a gateway address
    // that normalises to nothing is not set up, the on-device model only with experimental readers on, and readers that
    // send pages away not while "Keep pages on this Mac" is on.
    private static func scannedPDFReaders() {
        let suite = ThrowawayDefaults.name("settings-scannedpdf-readers-test")
        guard let d = UserDefaults(suiteName: suite) else { return check("6p a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        func offered(_ tag: String, keyed: Set<LLMProvider> = []) -> Bool {
            ScannedPDFReaderSection.offers(tag, in: ScannedPDFReaderSection.available(
                current: ReaderChoice.appleVision.tag, keyed: keyed, installed: { _ in false }, grayOffMac: false,
                defaults: d))
        }
        d.set("some-model", forKey: DefaultsKeys.gatewayModelID)
        for url in ["   ", "/", " /chat/completions "] {
            d.set(url, forKey: DefaultsKeys.gatewayBaseURL)
            check("6p a gateway address that normalises to nothing is not offered (\(url.debugDescription))",
                  !offered(ReaderChoice.gateway.tag) && GatewayConfig.customFromDefaults(d) == nil)
        }
        d.set("https://gateway.example/v1", forKey: DefaultsKeys.gatewayBaseURL)
        check("6p a set-up gateway is offered", offered(ReaderChoice.gateway.tag))
        d.set(false, forKey: DefaultsKeys.offerExperimentalRoutes)
        check("6p experimental readers off: the on-device model is neither offered nor resolved",
              !offered(ReaderChoice.onDevice.tag)
              && (try? ScannedPDFReaderRoute.resolve(ReaderChoice.onDevice.tag, defaults: d, pagesStayOnMac: false)) == nil)
        // "Keep pages on this Mac" grays the subscription and cloud groups, as the Settings Reader menu does, and a run
        // refuses a reader that sends pages away (a page-kind reader included), while one on this Mac still resolves.
        let gemini = ReaderChoice.direct(.gemini, LLMProvider.gemini.models[0].id).tag
        let away = [ReaderChoice.localAgent.tag, ReaderChoice.gateway.tag, gemini]
        let kept = ScannedPDFReaderSection.available(current: gemini, keyed: [.gemini], installed: { _ in false },
                                                     grayOffMac: true, defaults: d)
        check("6p pages on this Mac: the CLI, the remote gateway and a keyed cloud model are shown grayed, not offered",
              away.allSatisfy {
                  !ScannedPDFReaderSection.offers($0, in: kept) && ScannedPDFReaderSection.grayedOffMac($0, in: kept)
              } && !kept.contains { $0.title == "No longer available" })
        check("6p pages on this Mac: Apple Vision is still offered",
              ScannedPDFReaderSection.offers(ReaderChoice.appleVision.tag, in: kept)
              && !ScannedPDFReaderSection.grayedOffMac(ReaderChoice.appleVision.tag, in: kept))
        let unlocked = ScannedPDFReaderSection.available(current: gemini, keyed: [.gemini], installed: { _ in false },
                                                         grayOffMac: false, defaults: d)
        check("6p switch off: they are offered", away.allSatisfy { ScannedPDFReaderSection.offers($0, in: unlocked) })
        func refusal(_ tag: String, stays: Bool) -> String? {
            do { _ = try ScannedPDFReaderRoute.resolve(tag, defaults: d, pagesStayOnMac: stays); return nil }
            catch { return error.localizedDescription }
        }
        check("6p pages on this Mac: a run refuses the CLI and the remote gateway and says why",
              [ReaderChoice.localAgent.tag, ReaderChoice.gateway.tag].allSatisfy {
                  refusal($0, stays: true)?.contains("Keep pages on this Mac") == true
                  && refusal($0, stays: false)?.contains("Keep pages on this Mac") != true
              })
        check("6p pages on this Mac: Apple Vision still resolves", refusal(ReaderChoice.appleVision.tag, stays: true) == nil)
        d.set("http://127.0.0.1:8080/v1", forKey: DefaultsKeys.gatewayBaseURL)
        d.set(true, forKey: DefaultsKeys.gatewayLocalModel)
        check("6p pages on this Mac: the user's own local server is offered and resolves",
              ScannedPDFReaderSection.offers(ReaderChoice.gateway.tag, in: ScannedPDFReaderSection.available(
                  current: ReaderChoice.appleVision.tag, keyed: [], installed: { _ in false }, grayOffMac: true, defaults: d))
              && refusal(ReaderChoice.gateway.tag, stays: true) == nil)
    }

    // 6h (W49.proc-local-ocr-onboarding). Local HD recognises a managed Reader, uses a downloaded model first, keeps
    // the user's own server, offers the recommended download otherwise, and never rewrites the server fields.
    private static func localHD() {
        let suite = ThrowawayDefaults.name("settings-localhd-test")
        guard let d = UserDefaults(suiteName: suite) else { return check("6h a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        let both: [ManagedOCRModel] = [.qwen35_9B, .qwen3VL8B]
        ReaderChoice.managed(.qwen3VL8B).apply(d)
        check("6h a managed Reader is the Local HD preset", WorkflowPreset.localHD.matches(d, cluster: false)
              && !WorkflowPreset.cloud.matches(d, cluster: false) && !WorkflowPreset.fastFree.matches(d, cluster: false))
        ReaderChoice.localAgent.apply(d)
        d.set("https://gateway.example/v1", forKey: DefaultsKeys.gatewayBaseURL)
        d.set("remote-model", forKey: DefaultsKeys.gatewayModelID)
        check("6h nothing downloaded and a remote gateway: Local HD offers the recommended download",
              WorkflowPreset.localHDPlan(d, offered: both, installed: { _ in false }) == .download(.qwen35_9B))
        check("6h a downloaded model is used first",
              WorkflowPreset.localHDPlan(d, offered: both, installed: { $0 == .qwen3VL8B }) == .managed(.qwen3VL8B))
        check("6h below 16 GB with no server of its own, Local HD is unavailable",
              WorkflowPreset.localHDPlan(d, offered: [], installed: { _ in false }) == .unavailable)
        d.set("http://127.0.0.1:1234/v1", forKey: DefaultsKeys.gatewayBaseURL)
        d.set("qwen/qwen3.5-9b", forKey: DefaultsKeys.gatewayModelID)
        d.set(true, forKey: DefaultsKeys.gatewayLocalModel)
        check("6h the user's own local server is kept when no model is downloaded",
              WorkflowPreset.localHDPlan(d, offered: both, installed: { _ in false }) == .ownServer
              && WorkflowPreset.localHDPlan(d, offered: [], installed: { _ in false }) == .ownServer)
        d.set("https://gateway.example/v1", forKey: DefaultsKeys.gatewayBaseURL)
        d.set("remote-model", forKey: DefaultsKeys.gatewayModelID)
        d.set(false, forKey: DefaultsKeys.gatewayLocalModel)
        // This Mac's own plan: a downloaded or offered model becomes the Reader; where none can run, nothing changes.
        let plan = WorkflowPreset.localHDPlan(d)
        WorkflowPreset.localHD.apply(d, keyed: [], scope: SettingsScopeModel())
        switch plan {
        case .managed(let m), .download(let m):
            check("6h applied, Local HD makes its model the Reader", ReaderChoice.current(d) == .managed(m))
        case .ownServer, .unavailable:
            check("6h applied where no model can run, Local HD leaves the Reader", ReaderChoice.current(d) == .localAgent)
        }
        ReaderChoice.prepareFirstRun(d)
        check("6h closing the first-run interview keeps a reader already chosen", ReaderChoice.current(d) != .appleVision)
        check("6h and leaves the user's gateway fields as they were",
              d.string(forKey: DefaultsKeys.gatewayBaseURL) == "https://gateway.example/v1"
              && d.string(forKey: DefaultsKeys.gatewayModelID) == "remote-model"
              && !d.bool(forKey: DefaultsKeys.gatewayLocalModel))
    }

    // 7. What the tabs store is what a run reads (W49.proc-settings-docs-tests-cleanup): a value set on Processing,
    // Output or Advanced reaches `ResolvedRunConfig`, a second read gives the same value, and the config a pending run
    // carries comes back from JSON unchanged.
    private static func runConfigRoundTrip() {
        let suite = ThrowawayDefaults.name("settings-runconfig-test")
        guard let d = UserDefaults(suiteName: suite) else { return check("7 a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        check("7 a fresh setup exports PDFs only", !ResolvedRunConfig.fromDefaults(d).outputImageFile)
        d.set(ChatGPTRoute.plan.rawValue, forKey: DefaultsKeys.segmentationChatGPTRoute)
        d.set(LocalAgentTool.codex.rawValue, forKey: DefaultsKeys.localAgentTool)
        d.set(true, forKey: DefaultsKeys.useLocalAgent)
        check("7 document breaks follow the Codex reader", ChatGPTRoute.stored(d) == .codexCLI)
        d.set(true, forKey: DefaultsKeys.overrideBreakConnection)
        check("7 explicit Advanced override wins", ChatGPTRoute.stored(d) == .plan)
        d.set(false, forKey: DefaultsKeys.overrideBreakConnection)
        d.set(false, forKey: DefaultsKeys.useLocalAgent)
        check("7 key connection follows the reader", ChatGPTRoute.stored(d) == .apiKey)
        d.set(LLMProvider.anthropic.rawValue, forKey: DefaultsKeys.selectedProvider)
        d.set(TaggingMode.autoDate.rawValue, forKey: DefaultsKeys.taggingModeRaw)
        d.set(SegmentationApproach.gemini.rawValue, forKey: DefaultsKeys.segmentationApproach)
        d.set(true, forKey: DefaultsKeys.mergeDocuments)
        d.set("Letters\n  Budget \n\n", forKey: DefaultsKeys.tagVocabulary)
        d.set(false, forKey: DefaultsKeys.macItemFields)
        d.set(RotationMode.localVision.rawValue, forKey: DefaultsKeys.rotationModeRaw)
        d.set(false, forKey: DefaultsKeys.outputImageFile)
        d.set(2, forKey: DefaultsKeys.textColumns)
        d.set("Read the dates as day first.", forKey: DefaultsKeys.customOCRPrompt)
        let config = ResolvedRunConfig.fromDefaults(d)
        check("7 the reader set on Processing reaches the run", config.provider == .anthropic && config.gateway == nil
              && config.localAgent == nil, "\(config.provider)")
        check("7 the tagging, document-break and merge choices reach the run",
              config.taggingMode == .human && config.datingEnabled && config.segmentationApproach == .gemini && config.mergeDocuments,
              "\(config.taggingMode) \(config.segmentationApproach) \(config.mergeDocuments)")
        check("7 the vocabulary reaches the run one trimmed term a line", config.tagVocabulary == ["Letters", "Budget"],
              "\(config.tagVocabulary)")
        check("7 the Output choices reach the run", config.rotationMode == .localVision && !config.outputImageFile
              && config.textColumns == 2 && !config.macItemFields,
              "\(config.rotationMode) \(config.outputImageFile) \(config.textColumns) \(config.macItemFields)")
        check("7 the Advanced prompt reaches the run", config.customOCRPrompt == "Read the dates as day first.")
        check("7 a second read gives the same config", ResolvedRunConfig.fromDefaults(d) == config)
        let back = (try? JSONEncoder().encode(config)).flatMap { try? JSONDecoder().decode(ResolvedRunConfig.self, from: $0) }
        check("7 the config comes back from JSON unchanged", back == config)
        check("7 and so does its record copy", back?.forRecord == config.forRecord
              && config.forRecord.forRecord == config.forRecord)

        check("7 fresh settings review uncertain rotations", config.rotationReviewMode == .uncertainOnly)
        d.set(false, forKey: DefaultsKeys.reviewRotation)
        check("7 a saved Off preference stays off", ResolvedRunConfig.fromDefaults(d).rotationReviewMode == .off)
        d.set(true, forKey: DefaultsKeys.reviewRotation)
        check("7 a saved enabled preference selects uncertain rotations",
              ResolvedRunConfig.fromDefaults(d).rotationReviewMode == .uncertainOnly)
        d.set(RotationReviewMode.allPages.rawValue, forKey: DefaultsKeys.reviewRotation)
        let allPages = ResolvedRunConfig.fromDefaults(d)
        let savedAllPages = (try? JSONEncoder().encode(allPages)).flatMap {
            try? JSONDecoder().decode(ResolvedRunConfig.self, from: $0)
        }
        check("7 explicit All pages survives saving", savedAllPages?.rotationReviewMode == .allPages)

        var legacy = config
        legacy.savedRotationReviewMode = nil
        legacy.reviewRotation = true
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let legacyJSON = try? encoder.encode(legacy)
        let restored = legacyJSON.flatMap { try? JSONDecoder().decode(ResolvedRunConfig.self, from: $0) }
        let reencoded = restored.flatMap { try? encoder.encode($0) }
        check("7 an old enabled snapshot opens with the new default and keeps its fingerprint bytes",
              restored?.rotationReviewMode == .uncertainOnly && legacyJSON != nil && reencoded == legacyJSON)
    }

    private static func datingPreferences() {
        let suite = ThrowawayDefaults.name("settings-dating-test")
        guard let defaults = UserDefaults(suiteName: suite) else { return check("8 a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        let implicit = SetupFeatures(savedIn: defaults)
        check("8 an upgraded setup with neither key agrees with the legacy automatic default",
              implicit.tagging == .automatic && implicit.dating)
        // First-launch reader setup stores No tagging before the wizard opens.
        defaults.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
        let firstRun = SetupFeatures()
        check("8 the wizard offers all features even after first-launch reader setup",
              firstRun.tagging == .automatic && firstRun.dating && firstRun.naming)
        check("8 opening the wizard leaves the saved No tagging preference alone",
              SetupFeatures(savedIn: defaults).tagging == .none && !SetupFeatures(savedIn: defaults).dating)

        for (old, subjects, dates) in [
            (TaggingMode.automatic, TaggingMode.automatic, true),
            (.autoDate, .human, true), (.human, .human, false), (.none, .none, false), (.copySource, .none, false),
        ] {
            defaults.removeObject(forKey: DefaultsKeys.datingEnabled)
            defaults.set(old.rawValue, forKey: DefaultsKeys.taggingModeRaw)
            let config = ResolvedRunConfig.fromDefaults(defaults)
            let features = SetupFeatures(savedIn: defaults)
            check("8 legacy \(old.rawValue) restores both choices", config.taggingMode == subjects
                  && config.datingEnabled == dates && features.tagging == subjects && features.dating == dates)
            TaggingMode.setPreference(subjects == .none ? .automatic : .none, in: defaults)
            check("8 a subject change keeps the date choice from \(old.rawValue)",
                  ResolvedRunConfig.fromDefaults(defaults).datingEnabled == dates)
        }
        for subjects in TaggingMode.settingsChoices {
            for dates in [false, true] {
                var features = SetupFeatures()
                features.tagging = subjects
                features.dating = dates
                features.save(defaults)
                let config = ResolvedRunConfig.fromDefaults(defaults)
                let restored = (try? JSONEncoder().encode(config)).flatMap {
                    try? JSONDecoder().decode(ResolvedRunConfig.self, from: $0)
                }
                check("8 \(subjects.rawValue), Dating \(dates) reaches a saved run independently",
                      config.taggingMode == subjects && config.datingEnabled == dates && restored == config)
                let plan = SegmentationPlan.resolve(tagging: subjects, approach: .manual, datingEnabled: dates)
                if subjects == .human {
                    check("8 manual review respects Dating \(dates)", plan == .manualWindow(autoDate: dates))
                } else if subjects == .none {
                    check("8 date-only grouping respects Dating \(dates)", plan == (dates ? .perPageReview : .noTagging))
                }
            }
        }
        var old = ResolvedRunConfig.fromDefaults(defaults)
        old.taggingMode = .autoDate
        old.savedDatingEnabled = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(old), let back = try? JSONDecoder().decode(ResolvedRunConfig.self, from: data) {
            check("8 legacy runtime bytes stay stable and retain automatic dates",
                  back.datingEnabled && back.taggingMode == .autoDate && (try? encoder.encode(back)) == data)
        } else {
            check("8 a legacy runtime round trip", false)
        }
    }

    // 9. S-311 & S-323: no billing claim for uninstalled CLIs, no unconfigured API rows, fresh install selects an installed reader.
    private static func surfaceBudgetChecks() {
        let usage = ClaudeCLIUsage.shared
        for tool in LocalAgentTool.allCases {
            let headline = usage.costHeadline(binary: nil, tool: tool)
            check("9 \(tool.rawValue) uninstalled headline makes no billing claim",
                  headline.localizedCaseInsensitiveContains("not installed")
                  && !headline.localizedCaseInsensitiveContains("subscription")
                  && !headline.localizedCaseInsensitiveContains("billing"),
                  headline)
        }
        check("9 APIs tab shows zero rows when no keys are saved or failed",
              SettingsAPIsTab.configuredAccounts(saved: [], saveFailed: []).isEmpty
              && SettingsAPIsTab.unconfiguredAccounts(saved: [], saveFailed: []).count == 6)
        check("9 APIs tab shows only saved or save-failed accounts",
              SettingsAPIsTab.configuredAccounts(saved: ["Gemini"], saveFailed: ["OpenAI"]) == ["Gemini", "OpenAI"]
              && !SettingsAPIsTab.unconfiguredAccounts(saved: ["Gemini"], saveFailed: ["OpenAI"]).contains("Gemini")
              && !SettingsAPIsTab.unconfiguredAccounts(saved: ["Gemini"], saveFailed: ["OpenAI"]).contains("OpenAI"))

        for (label, offered, installed, expected) in [
            ("none installed", [ManagedOCRModel.qwen35_9B, .lightOnOCR3_4B], Set<ManagedOCRModel>(), ReaderChoice.appleVision),
            ("no offered models", [], Set<ManagedOCRModel>(), ReaderChoice.appleVision),
            ("one installed", [.qwen35_9B, .lightOnOCR3_4B], [.lightOnOCR3_4B], ReaderChoice.managed(.lightOnOCR3_4B)),
        ] {
            let suite = ThrowawayDefaults.name("settings-firstrun-\(label.replacingOccurrences(of: " ", with: "-"))")
            guard let d = UserDefaults(suiteName: suite) else { return check("9 a scratch defaults domain", false) }
            defer { ThrowawayDefaults.discard(suite) }
            ReaderChoice.prepareFirstRun(d, offered: offered, isInstalled: { installed.contains($0) })
            let actual = ReaderChoice.current(d)
            check("9 fresh install (\(label)) selects \(expected.tag)", actual == expected, actual.tag)
        }
    }

    // 10. S-319: switching the Subscriptions tool picker clears the previous tool's CLI path and model override.
    private static func subscriptionToolSwitchChecks() {
        let suite = ThrowawayDefaults.name("settings-s319-tool-switch")
        guard let d = UserDefaults(suiteName: suite) else { return check("10 a scratch defaults domain", false) }
        defer { ThrowawayDefaults.discard(suite) }
        d.set(LocalAgentTool.claude.rawValue, forKey: DefaultsKeys.localAgentTool)
        d.set("/opt/homebrew/bin/claude", forKey: DefaultsKeys.localAgentBinaryPath)
        d.set("sonnet", forKey: DefaultsKeys.localAgentModel)
        SettingsSubscriptionsTab.selectTool(.claude, in: d)
        let same = LocalAgentConfig.configured(d)
        check("10 S-319 re-selecting the same tool preserves CLI path and model override",
              same.tool == .claude && same.binaryPath == "/opt/homebrew/bin/claude" && same.modelOverride == "sonnet",
              "tool=\(same.tool.rawValue) path=\(same.binaryPath) model=\(same.modelOverride ?? "nil")")
        SettingsSubscriptionsTab.selectTool(.codex, in: d)
        let codex = LocalAgentConfig.configured(d)
        check("10 S-319 switching Claude to Codex clears previous CLI path and model override",
              codex.tool == .codex && codex.binaryPath.isEmpty && codex.modelOverride == nil
              && d.object(forKey: DefaultsKeys.localAgentBinaryPath) == nil
              && d.object(forKey: DefaultsKeys.localAgentModel) == nil,
              "tool=\(codex.tool.rawValue) path=\(codex.binaryPath) model=\(codex.modelOverride ?? "nil")")
        d.set("/opt/homebrew/bin/codex", forKey: DefaultsKeys.localAgentBinaryPath)
        d.set("gpt-6.2-astra", forKey: DefaultsKeys.localAgentModel)
        SettingsSubscriptionsTab.selectTool(.gemini, in: d)
        let agy = LocalAgentConfig.configured(d)
        check("10 S-319 switching Codex to Antigravity clears previous CLI path and model override",
              agy.tool == .gemini && agy.binaryPath.isEmpty && agy.modelOverride == nil,
              "tool=\(agy.tool.rawValue) path=\(agy.binaryPath) model=\(agy.modelOverride ?? "nil")")
    }

    private static func finish() {
        lines.append(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["SETTINGS_TABS_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
    }
}
#endif
