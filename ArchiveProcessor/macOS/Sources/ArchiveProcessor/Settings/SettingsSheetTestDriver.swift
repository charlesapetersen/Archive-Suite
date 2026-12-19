#if DEBUG // a test driver, compiled out of Release
import AppKit
import SwiftUI
import ProcessorCore

/// Headless, $0 self-test of the settings sheet (W46.settings-sheet), gated by `SETTINGS_SHEET_TEST=1` (does nothing in
/// normal use). No model call, no network, no Keychain read (the layers are built here), no window: the sheet's pages
/// are drawn offscreen with `ImageRenderer`. With `SETTINGS_SHEET_RENDER_DIR` set, each page is saved there as a PNG,
/// and `SETTINGS_SHEET_DUMP` writes every word the sheet shows, for a reader to check. Run by
/// `scripts/test-settings-sheet.sh`.
@MainActor
enum SettingsSheetTestDriver {
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["SETTINGS_SHEET_TEST"] == "1" else { return }
        didRun = true
        Task { @MainActor in run() }
    }

    private static var lines: [String] = []
    private static var dump: [String] = []
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { lines.append("PASS \(name)") } else {
            failures += 1
            lines.append("FAIL \(name) \(detail())")
        }
    }

    private static let date = Date(timeIntervalSince1970: 1_794_355_200)   // 2026-11-11, fixed for the sources' words

    private static func layer(_ kind: SettingsLayerKind, _ values: [(SettingsKey, SettingsValue)]) -> SettingsLayer {
        var l = SettingsLayer(kind: kind, name: kind == .general ? "General" : "Letters")
        for (k, v) in values { _ = l.set(k, v, source: .setByUser(date)) }
        return l
    }

    private static let running = SettingsSheetModel.Running(readingRouteID: "apple-vision",
                                                            readingName: "Apple Vision on this Mac",
                                                            segmentation: .manual)

    static func run() {
        defer { finish() }
        guard let table = SettingsRouteTable.bundled, table.problems().isEmpty else {
            check("0 bundled settings-routes.json fit to ship", false)
            return
        }
        let pairs = OCRPairMatrix.bundled
        func sheet(_ name: String, general: SettingsLayer, collection: SettingsLayer? = nil, gb: Double = 16,
                   pages: Int = 1000, month: SettingsMonthSpend = .init(),
                   running: SettingsSheetModel.Running = running,
                   claudeBilling: ClaudeCLIBilling = .subscription) -> SettingsSheetModel {
            let m = SettingsSheetModel(table: table, pairs: pairs,
                                       resolver: SettingsResolver(general: general, project: nil, collection: collection),
                                       macMemoryGB: gb, pages: pages, month: month, running: running, claudeBilling: claudeBilling)
            record(name, m)
            return m
        }
        func card(_ m: SettingsSheetModel, _ id: String) -> SettingsSheetModel.Card? { m.cards.first { $0.id == id } }

        // 1. The no-choice stages' rules in the table, and their switches as the Settings tabs resolve them.
        let ruleStageIDs = ["reading-copy", "ocr-input", "layout", "placement", "marks", "capture"]
        check("1 the table carries rules for every rule stage",
              ruleStageIDs.allSatisfy { !(table.stage($0)?.rules.isEmpty ?? true) },
              ruleStageIDs.filter { table.stage($0)?.rules.isEmpty ?? true }.joined(separator: ","))
        let free = sheet("free", general: SettingsLayer(kind: .general, name: "General"))
        // B1 (13-profile-tests.md): layout regions on newspapers only, never on handwriting or registers.
        let layoutRules = table.stage("layout")?.rules ?? []
        check("B1 layout: regions on newspapers only, never on handwriting or registers",
              layoutRules.contains { $0.id == "layout-never-hands-registers" })
        let scanRule = layoutRules.first { $0.id == "layout-scans-doclayout-yolo" }?.text ?? ""
        let scanEvidence = ["raw crops", "4.6", "+1.1 to +8.0", "GLM-OCR", "PaddleOCR-VL 1.5", "LightOnOCR-3 4B",
                            "Qwen3.6 27B", "masked regions", "whole page"]
        check("layout detector evidence describes the benchmark and current app in both places",
              [scanRule, SettingsSheetModel.scanLayoutNote].allSatisfy { note in scanEvidence.allSatisfy { note.contains($0) } })
        let readingRoutes = table.stage("reading")?.routes ?? []
        // Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 3): the vendor measurements stay on the bench (settings-routes.json
        // and ArchiveOCRBench), not in the app's table, so they are never Processor choices.
        check("vendor measurements remain in the benchmark without Processor choices",
              !readingRoutes.contains { ["azure-di-layout", "textract-layout"].contains($0.id) || $0.id.contains("transkribus") })
        // E: placement's hand line setting, read as the Settings tabs' toggles read it (nil is off).
        let defaults = SettingsResolver(general: SettingsLayer(kind: .general, name: "General"), project: nil, collection: nil)
        check("E placement: the handwriting placement switch is in the table, off by default (owner, 2026-11-24)",
              table.stage("placement")?.rules.compactMap { $0.switchSetting.flatMap { SettingsSheetModel.switchKey($0.id) } }.first
                  == .placeHandOnImage
              && defaults.resolve(.placeHandOnImage).value.bool != true)
        check("1 straighten switch on by default", defaults.resolve(.straightenReadingCopy).value.bool == true)
        let off = SettingsResolver(general: SettingsLayer(kind: .general, name: "General"), project: nil,
                                   collection: layer(.collection, [(.straightenReadingCopy, .bool(false))]))
            .resolve(.straightenReadingCopy)
        check("1 a collection's switch is read back with its source",
              off.value.bool == false && SettingsSheetModel.sourceWords(off).hasPrefix("set for this collection"),
              SettingsSheetModel.sourceWords(off))
        check("1 the placement switch may be held by a collection", SettingsKey.placeHandOnImage.allowed(in: .collection))
        // W42.int-s5-compress: the searchable form's control, as Settings › Advanced builds it.
        let defaultForms = SettingsSheetModel.FormsRow(entries: defaults.resolve(.searchableFor).value.strings ?? [], source: "")
        check("E placement: the searchable form's control, off by default",
              !defaultForms.all && PageKindName.allCases.allSatisfy { !defaultForms.isOn($0) })
        let forms = SettingsSheetModel.FormsRow(entries: ["jpeg/printed", "*/handwritten"], source: "")
        check("E forms: a kind switched on is added for any format, a format's own entry kept",
              forms.setting(.typewritten, true) == ["jpeg/printed", "*/typewritten"]
              && forms.isOn(.handwritten) && !forms.isOn(.printed) && forms.isOn(.printed, format: "jpeg")
              && forms.others.isEmpty)
        check("E forms: every page, and one kind off under it keeps the rest",
              forms.settingAll(true) == ["jpeg/printed", "*/*"]
              && SettingsSheetModel.FormsRow(entries: ["*/*"], source: "").setting(.forms, false)
                  == SettingsSheetModel.FormsRow.kinds.filter { $0 != .forms }.map { "*/" + $0.rawValue }
              && SettingsSheetModel.FormsRow(entries: ["*/*"], source: "").settingAll(false).isEmpty)
        let formats = SettingsSheetModel.FormsRow(entries: ["*/printed", "jpeg/*", "pdf/forms", "other/printed"], source: "")
        check("E forms: a format inherits global selections, edits its own choices and preserves other entries",
              formats.inherited(.printed, format: "jpeg") && !formats.inherited(.forms, format: "jpeg")
              && formats.settingAll(false, format: "jpeg") == ["*/printed", "pdf/forms", "other/printed"]
              && formats.setting(.typewritten, true, format: "pdf") == ["*/printed", "jpeg/*", "other/printed", "pdf/typewritten", "pdf/forms"]
              && formats.others == ["other/printed"])
        let chosen = SettingsResolver(general: SettingsLayer(kind: .general, name: "General"), project: nil,
                                      collection: layer(.collection, [(.searchableFor, .strings(["*/printed"]))]))
            .resolve(.searchableFor)
        let chosenForms = SettingsSheetModel.FormsRow(entries: chosen.value.strings ?? [], source: SettingsSheetModel.sourceWords(chosen))
        check("E forms: a collection's choice is read back with its source",
              chosenForms.isOn(.printed) && !chosenForms.isOn(.handwritten) && chosenForms.source.hasPrefix("set for this collection"),
              chosenForms.source)
        check("1 every table switch of a rule stage is stored somewhere",
              ruleStageIDs.compactMap { table.stage($0) }.flatMap(\.rules)
                .compactMap(\.switchSetting).allSatisfy { SettingsSheetModel.switchKey($0.id) != nil })

        // 2. Free, on this Mac (the skipped interview, B1).
        check("2 four cards", free.cards.map(\.id) == ["reading", "segmentation", "dating", "entities"])
        for c in free.cards {
            check("2 \(c.id) card complete", !c.why.isEmpty && !c.cost.isEmpty && !c.time.isEmpty && !c.memory.isEmpty
                  && !c.sources.isEmpty && !c.about.isEmpty, "\(c.why) | \(c.cost) | \(c.sources)")
        }
        check("2 totals: nothing spent", free.totals.first { $0.id == "money" }?.value == "$0")
        check("2 limits: nothing to spend", free.limits.first { $0.id == "ceiling" }?.value.hasPrefix("Nothing") == true)
        if let r = card(free, "reading") {
            check("2 reading on this Mac, free", r.family.contains("this Mac") && r.cost == "free", "\(r.family) \(r.cost)")
        } else { check("2 reading card", false) }
        if let s = card(free, "segmentation") {
            check("2 the user's own checking time shown, at the measured 3.2 s a place",
                  SettingsSolver.checkSeconds == 3.2 && s.parts.contains { $0.id == "checking" && $0.figure.contains("place") },
                  s.parts.map(\.id).joined(separator: ","))
            check("2 a segmentation pick Process Files can run is offered to it",
                  s.routeID == "seg-qwen3.5-2b-8bit" ? s.apply == .segmentation(.local) : true, "\(s.apply as Any)")
            // W46.seg-review-rule: the 2B's card flags the different training archive, manuscripts and partner check.
            if s.routeID == "seg-qwen3.5-2b-8bit" {
                check("2 the 2B's card asks users to review breaks on their own pages",
                      s.labels.contains { $0.contains("different archive") && $0.contains("your own pages") }, s.labels.joined(separator: " | "))
                check("2 the 2B's card: the manuscript warning against the online models' range",
                      s.labels.contains { $0.contains("35.6%") && $0.contains("against 90% for the online model measured there") },
                      s.labels.joined(separator: " | "))
                check("2 the 2B's card: checking against an online model, only where the two disagree",
                      s.labels.contains { $0.contains("Check it against") && $0.contains("disagree") })
            } else {
                lines.append("SKIP 2 the 2B's labels: the pick is \(s.routeID ?? "nil")")
            }
        } else { check("2 segmentation card", false) }
        check("2 reading already runs: nothing to apply", card(free, "reading")?.apply == nil)

        // T. W46.training-optout: a Gemini key and an OpenRouter key, the collection's pages must not train a model.
        // Each card says what the switch costs: the best route it hides, its figure and price against the pick's,
        // and whose terms hide it.
        let keyed = layer(.general, [(.keys, .strings(["gemini", "openrouter"])), (.moneyHabit, .string(MoneyHabit.perBatch.rawValue)),
                                     (.batchCeilingUSD, .double(50)), (.staysOnMac, .bool(false)),
                                     (.priorities, .strings(SettingsPriority.allCases.map(\.rawValue)))])
        let optOut = sheet("no-training", general: keyed, collection: layer(.collection, [(.noTraining, .bool(true))]))
        let optIn = sheet("training-allowed", general: keyed)
        check("T the limits list the switch", optOut.limits.contains { $0.id == "noTraining" && $0.value.hasPrefix("Yes") },
              optOut.limits.map { "\($0.id)=\($0.value)" }.joined(separator: "; "))
        check("T switched off, no card has a training line", optIn.cards.allSatisfy { $0.trainingCost == nil })
        check("T switched on, every card has one", optOut.cards.allSatisfy { $0.trainingCost != nil },
              optOut.cards.filter { $0.trainingCost == nil }.map(\.id).joined(separator: ", "))
        if let r = card(optOut, "reading"), let t = r.trainingCost {
            check("T reading: the pick is not a Gemini key route", !(r.routeID ?? "").hasPrefix("gemini"), r.routeID ?? "nil")
            check("T reading: the line names the hidden route, its price per 1,000, and Google's terms",
                  t.contains("per 1,000 pages") && t.contains("Gemini") && t.contains("free tier"), t)
        } else { check("T reading card's training line", false) }
        let trCustom = sheet("no-training-custom", general: keyed,
                           collection: layer(.collection, [(.noTraining, .bool(true)),
                                                           (SettingsSheetModel.overrideKey("reading"), .string("apple-vision"))]))
        check("T a Custom reading card still names what the switch hides",
              // W41.app-openrouter-claude: the pick may be Claude through OpenRouter, which ties the route the switch hides.
              card(trCustom, "reading")?.trainingCost.map {
                  ($0.contains("costs this step") || $0.contains("costs no accuracy here")) && $0.contains("Gemini") } == true,
              card(trCustom, "reading")?.trainingCost ?? "nil")
        let gemRunning = SettingsSheetModel.Running(readingRouteID: "gemini3.8-flash", readingName: "Gemini 3.8 Flash",
                                                    segmentation: .manual)
        let runsGem = sheet("no-training-running-gemini", general: keyed,
                            collection: layer(.collection, [(.noTraining, .bool(true))]), running: gemRunning)
        check("T a reader in use that may train is called out",
              card(runsGem, "reading")?.runsNow.map { $0.contains("may train on your pages") } == true,
              card(runsGem, "reading")?.runsNow ?? "nil")
        if let sg = card(optOut, "segmentation") {
            check("T segmentation: a hidden Gemini route reads as the user's switch",
                  sg.options.contains { $0.id == "gemini3.8-flash" && ($0.blocked ?? "").contains("must not train") },
                  sg.options.first { $0.id == "gemini3.8-flash" }?.blocked ?? "no option")
        }

        // 3. A Gemini key and a ceiling (D1-like).
        let gem = layer(.general, [(.keys, .strings(["gemini"])), (.moneyHabit, .string(MoneyHabit.perBatch.rawValue)),
                                   (.batchCeilingUSD, .double(10)), (.staysOnMac, .bool(false)),
                                   (.priorities, .strings(SettingsPriority.allCases.map(\.rawValue)))])
        check("3 a Gemini key on a 16 GB Mac: Gemini text beats the Mac 2B beyond 5.0",
              card(sheet("gemini-16gb", general: gem), "segmentation")?.routeID == "gemini3.8-flash-text")
        let paid = sheet("gemini", general: gem)
        let available: Set<LocalAIPlan.Model> = [.qwen9, .qwenVL, .lightOn]
        func suggest(_ model: SettingsSheetModel, _ preference: SettingsPreference, local: Bool) -> SetupReader.Suggestion? {
            var answers = model.answers
            answers.hours = 24
            answers.preference = preference
            answers.mix = ["typewritten": 50, "printed": 28, "handwritten": 16]
            return SetupReader.suggestion(table: table, resources: model.resources, answers: answers,
                                          profile: CollectionInterviewAnswers().writingProfile,
                                          available: available, localOnly: local)
        }
        let bestLocal = suggest(paid, .bestMeasured, local: true)
        let fastLocal = suggest(paid, .lessTime, local: true)
        let best = suggest(paid, .bestMeasured, local: false)
        let cheap = suggest(paid, .lowerCost, local: false)
        check("Best accuracy uses the strongest reader on the all-models Mac", bestLocal?.local == .qwen35_9B, "\(String(describing: bestLocal?.local))")
        check("Less time uses a mixed plan with Vision on typewritten pages",
              fastLocal?.plan?.byKind[.typewritten]?.id == "apple-vision"
                && fastLocal?.plan?.byKind[.handwritten]?.id != "apple-vision"
                && fastLocal?.mode == .higherAccuracyMac
                && (fastLocal?.candidate.hours ?? .infinity) < 0.8 * (bestLocal?.candidate.hours ?? 0),
              "\(fastLocal?.planID ?? "nil") · \(fastLocal?.figures ?? "nil")")
        check("The accuracy plan uses different measured readers for print and handwriting",
              bestLocal?.plan?.byKind[.printed]?.id == ManagedOCRModel.qwen35_9B.benchmarkRouteID
                && bestLocal?.plan?.byKind[.handwritten]?.id == ManagedOCRModel.lightOnOCR3_4B.benchmarkRouteID,
              bestLocal?.planID ?? "nil")
        check("Lower cost reduces spend when the best reader uses a paid API",
              (cheap?.candidate.usd ?? .infinity) < (best?.candidate.usd ?? 0), "\(best?.candidate.usd ?? -1) -> \(cheap?.candidate.usd ?? -1)")
        check("The free recommendation never requires a paid API", suggest(free, .bestMeasured, local: false)?.mode != .cloudAPI)
        var shortBatch = paid.answers
        shortBatch.hours = 0.1
        shortBatch.preference = .bestMeasured
        let profile = CollectionInterviewAnswers().writingProfile
        let chosenLocal = SetupReader.suggestion(table: table, resources: paid.resources, answers: shortBatch,
                                                  profile: profile, available: available, localOnly: true, mode: .higherAccuracyMac)
        check("A chosen local setup still shows the strongest installed or planned reader when every one overruns",
              chosenLocal?.local == .qwen35_9B && chosenLocal?.withinLimits == false)
        let fallback = SetupReader.suggestion(table: table, resources: paid.resources, answers: shortBatch,
                                              profile: profile, available: [], localOnly: true)
        check("With no other reader in the plan the wizard offers a working connection",
              fallback?.mode == .fastFree && fallback?.weeklyPercent == 0)
        var visionBatch = shortBatch
        visionBatch.pages = 2000
        visionBatch.hours = 1
        func vision(workers: Int, chip: String = "Apple M3 Pro") -> SetupReader.Suggestion? {
            SetupReader.suggestion(table: table, resources: paid.resources, answers: visionBatch,
                                   profile: profile, available: [], localOnly: true, mode: .fastFree,
                                   timing: SetupProcessEstimate(visionWorkers: workers, chip: chip))
        }
        let reference = vision(workers: 6)
        let faster = vision(workers: 12, chip: "Apple M4 Max")
        let visionHours = reference?.candidate.hours ?? 0
        check("Vision displays full processing time and applies that time to the batch limit",
              visionHours > 1.8 && visionHours < 2 && reference?.withinLimits == false
                  && reference?.figures.contains("s/page") == true, reference?.figures ?? "")
        check("More OCR workers affect time without changing the reading score",
              (faster?.candidate.hours ?? 0) > 1.25 && (faster?.candidate.hours ?? .infinity) < visionHours
                  && faster?.candidate.value == reference?.candidate.value)
        check("Unknown hardware uses the reference timing",
              vision(workers: 12, chip: "this Mac")?.candidate.hours == reference?.candidate.hours)
        let estimator = SetupProcessEstimate(visionWorkers: 6)
        let withoutSpecialists = estimator.hours(readerHours: 15, mode: .higherAccuracyMac, answers: visionBatch,
                                                 table: table, models: [])
        let expanded = estimator.hours(readerHours: 15, mode: .higherAccuracyMac, answers: visionBatch,
                                       table: table, models: [.segmenter, .gemma])
        check("Additional automatic stages add time even with the same reader", expanded > withoutSpecialists)
        var subscription = paid.resources
        subscription.plans.insert("claude")
        subscription.claudeWeeklyPointsPerUSD = 1
        var subscriptionBatch = paid.answers
        subscriptionBatch.weeklyPlanLimit = 100
        let planEstimate = SetupReader.suggestion(table: table, resources: subscription, answers: subscriptionBatch,
                                                  profile: profile, available: [], localOnly: false, mode: .subscription,
                                                  tool: .claude)
        check("A calibrated subscription shows both zero charges and its weekly percentage",
              planEstimate?.candidate.usd == 0 && (planEstimate?.weeklyPercent ?? 0) > 0
                && planEstimate?.roughWeeklyUse == false && planEstimate?.figures.contains("% weekly") == true)
        subscriptionBatch.weeklyPlanLimit = 0
        let capped = SetupReader.suggestion(table: table, resources: subscription, answers: subscriptionBatch,
                                            profile: profile, available: [], localOnly: false, mode: .subscription,
                                            tool: .claude)
        check("A manual subscription selection shows the estimate and the weekly limit overrun",
              capped?.weeklyPercent == planEstimate?.weeklyPercent && capped?.withinLimits == false)

        let noAccounts = SettingsResources(macMemoryGB: 16)
        subscriptionBatch.pages = 500
        subscriptionBatch.hours = 8
        subscriptionBatch.weeklyPlanLimit = 50
        subscriptionBatch.subscriptionTier = .low
        func plan(_ mode: QuickStartChoice? = nil, tool: LocalAgentTool? = nil, localOnly: Bool = false) -> SetupReader.Suggestion? {
            SetupReader.suggestion(table: table, resources: noAccounts, answers: subscriptionBatch,
                                   profile: profile, available: [], localOnly: localOnly, mode: mode, tool: tool)
        }
        check("The low tier needs more than 50% for 500 pages", plan()?.mode == .fastFree
              && plan(.subscription)?.withinLimits == false)
        subscriptionBatch.subscriptionTier = .medium
        let generic = plan()
        let estimates = LocalAgentSpec.onboardable.compactMap { plan(.subscription, tool: $0.tool) }
        check("Without signed-in plans the medium tier recommends a generic subscription for the same batch",
              generic?.mode == .subscription && generic?.modelID == nil && generic?.roughWeeklyUse == true
                && abs((generic?.weeklyPercent ?? 0) - 100 * 500 / 3_000.0) < 0.001)
        let meanScore = estimates.reduce(0) { $0 + $1.candidate.value } / 3
        check("The generic accuracy averages Claude Code, Codex CLI and Antigravity CLI",
              estimates.count == 3 && abs((generic?.candidate.value ?? 0) - meanScore) < 0.001)
        check("Codex and Gemini remain feasible with a 50% limit and supply distinct model estimates",
              estimates.allSatisfy { $0.withinLimits && $0.roughWeeklyUse }
                && Set(estimates.compactMap(\.modelID)) == ["claude-sonnet-5-5", "gpt-6.2-astra", "gemini-helium-low"]
                && plan(.subscription, tool: .codex)?.weeklyPercent != plan(.subscription, tool: .gemini)?.weeklyPercent)
        // W52.proc-gemini-helium-language-routing: default modern Latin/English routes agy to measured gemini-helium-app,
        // while Hebrew, multi-column tabular handwriting, and hard low-resource non-Latin route to gemini4-hydrogen-app;
        // Gemini is never a fixed Setup Wizard default (`SetupReader().tool == .claude`), and refusal fallback stays on both.
        let gemini = plan(.subscription, tool: .gemini)
        check("The Antigravity default estimate reads the measured gemini-helium-app row on modern Latin/English",
              gemini?.candidate.route.id == "gemini-helium-app"
                && gemini?.modelID == "gemini-helium-low"
                && table.stage("reading")?.route("gemini-helium-app")?.needs.plan == ["gemini-cli"]
                && table.stage("reading")?.route("gemini4-hydrogen-app")?.needs.plan == ["gemini-cli"]
                && table.stage("reading")?.route("gemini3.5-flash")?.needs.plan.isEmpty == true)
        var hebrewInterview = CollectionInterviewAnswers()
        hebrewInterview.toggleLanguage("he")
        let geminiHebrew = SetupReader.suggestion(table: table, resources: noAccounts, answers: subscriptionBatch,
                                                  profile: hebrewInterview.writingProfile, available: [], localOnly: false,
                                                  mode: .subscription, tool: .gemini)
        var tabularBatch = subscriptionBatch
        tabularBatch.mix = ["registers": 50, "handwritten": 50]
        let geminiTabular = SetupReader.suggestion(table: table, resources: noAccounts, answers: tabularBatch,
                                                   profile: profile, available: [], localOnly: false,
                                                   mode: .subscription, tool: .gemini)
        var ethiopicInterview = CollectionInterviewAnswers()
        ethiopicInterview.toggleLanguage("am")
        let geminiEthiopic = SetupReader.suggestion(table: table, resources: noAccounts, answers: subscriptionBatch,
                                                    profile: ethiopicInterview.writingProfile, available: [], localOnly: false,
                                                    mode: .subscription, tool: .gemini)
        var japaneseInterview = CollectionInterviewAnswers()
        japaneseInterview.toggleLanguage("ja")
        let geminiJapanese = SetupReader.suggestion(table: table, resources: noAccounts, answers: subscriptionBatch,
                                                    profile: japaneseInterview.writingProfile, available: [], localOnly: false,
                                                    mode: .subscription, tool: .gemini)
        check("Gemini subscription routing switches to Hydrogen on Hebrew, tabular handwriting, and low-resource non-Latin",
              geminiHebrew?.candidate.route.id == "gemini4-hydrogen-app" && geminiHebrew?.modelID == "gemini-4-hydrogen-low"
                && geminiTabular?.candidate.route.id == "gemini4-hydrogen-app" && geminiTabular?.modelID == "gemini-4-hydrogen-low"
                && geminiEthiopic?.candidate.route.id == "gemini4-hydrogen-app" && geminiEthiopic?.modelID == "gemini-4-hydrogen-low"
                && geminiJapanese?.candidate.route.id == "gemini-helium-app" && geminiJapanese?.modelID == "gemini-helium-low")
        let refusedResult = OCRResult(text: nil, classification: nil, errorMessage: "copyright refusal",
                                      errorCode: LocalAgentVerification.recitationCode)
        check("OCRRefusalFallback stays active for both Helium Low and Hydrogen Low on agy, and Gemini is not a fixed default",
              OCRRefusalFallback.isAgentRefusal(refusedResult, agent: LocalAgentConfig(tool: .gemini, modelOverride: "gemini-helium-low"))
                && OCRRefusalFallback.isAgentRefusal(refusedResult, agent: LocalAgentConfig(tool: .gemini, modelOverride: "gemini-4-hydrogen-low"))
                && SetupReader().tool == .claude
                && LocalAgentSpec.geminiModelGuidance.contains("gemini-helium-low")
                && LocalAgentSpec.geminiModelGuidance.contains("gemini-4-hydrogen-low")
                && LocalAgentSpec.geminiModelGuidance.contains("Medium")
                && LocalAgentSpec.geminiModelGuidance.contains("Avoid High"))
        check("Uncalibrated weekly shares are labelled as resting on an assumed allowance",
              estimates.allSatisfy { $0.figures.contains("% weekly (assumed allowance)") && $0.figures.contains("roughly ") }
                && generic?.figures.contains("(assumed allowance)") == true
                && planEstimate?.figures.contains("assumed") == false)
        var chatGPT = noAccounts
        chatGPT.plans.insert("chatgpt")
        let advanced = SettingsSolver(table: table, pairs: nil, resources: chatGPT, answers: subscriptionBatch)
        if let codex = table.stage("reading")?.route("gpt-6.2-astra-chatgpt") {
            check("A signed-in ChatGPT account does not enable a wizard-only Codex reader in Advanced",
                  advanced.access(codex).viaPlan && !advanced.blockers(codex, stage: "reading").isEmpty)
        } else {
            check("The Codex reading estimate is bundled", false)
        }
        subscriptionBatch.subscriptionTier = .high
        check("The high tier estimates half the weekly use of medium",
              abs((plan()?.weeklyPercent ?? 0) * 2 - (generic?.weeklyPercent ?? 0)) < 0.001)
        check("On-Mac privacy excludes both generic and configured subscription routes",
              plan(localOnly: true)?.mode == .fastFree && plan(.subscription, tool: .codex, localOnly: true) == nil)
        subscriptionBatch.noTraining = true
        check("A plan with no training assurances stays out when the collection forbids training",
              plan(.subscription) == nil && plan(.subscription, tool: .gemini) == nil)
        // W46.seg-text-tier-default: the text-only window ties the image window for half the price and is the pick; the
        // card says why and what the image window buys, and offers it beside the pick.
        if let s = card(paid, "segmentation") {
            check("3 a Gemini key: the text-only window is the segmentation pick", s.routeID == "gemini3.8-flash-text",
                  s.routeID ?? "nil")
            // W46.seg-truth-owner-fixes: on the corrected truth the text alone (87.7) leads the image window (87.4), so
            // the card calls it the best choice rather than a cheaper tie; the image window stays an alternative below.
            check("3 the pick says it is the best choice, its figures Gemini 3.7's",
                  s.why.contains("The best choice") && s.why.contains("Gemini 3.7"), s.why)
            let image = s.alternatives.first { $0.id == "gemini3.8-flash" }
            check("3 the image window is an alternative, a tie with the pick, its checks beside its price",
                  image.map { $0.figure.contains("a tie with the pick") && $0.cost.contains("$")
                      && $0.cost.contains("about 25 boundaries to check in 100 pages") } == true,
                  image.map { "\($0.figure), \($0.cost)" } ?? s.alternatives.map(\.id).joined(separator: ", "))
            check("3 the image window can be chosen", s.options.contains { $0.id == "gemini3.8-flash" && $0.blocked == nil })
        } else { check("3 segmentation card", false) }
        if let s = card(paid, "segmentation") {
            if LocalSegmenter.defaultWeightsPublished {
                // W46.seg-truth-audit: the tie is each pair's paired interval (seg-pair-ties.md).
                check("3 the 2B alternative differs from the text pick on the paired comparison",
                      s.alternatives.first { $0.id == "seg-qwen3.5-2b-8bit" }.map {
                          !$0.figure.contains("a tie with the pick")
                      } == true)
            } else {
                // W50.rc-local-seg-gate: until default weights are published, the 2B is blocked rather than offered.
                check("3 the unpublished 2B is blocked with the gate reason",
                      s.options.first { $0.id == "seg-qwen3.5-2b-8bit" }?.blocked?.contains("weights not published yet") == true,
                      s.options.first { $0.id == "seg-qwen3.5-2b-8bit" }?.blocked ?? "nil")
            }
        }
        // Reading 1,000 pages can exhaust the default time budget. Separate that limit from the $0 ceiling.
        let noSpend: [(SettingsKey, SettingsValue)] = [(.keys, .strings(["gemini"])),
            (.moneyHabit, .string(MoneyHabit.perBatch.rawValue)), (.batchCeilingUSD, .double(0)),
            (.staysOnMac, .bool(false))]
        let limited = sheet("gemini-no-spend-limited", general: layer(.general, noSpend))
        check("3 a zero ceiling with little time left after reading keeps manual grouping",
              card(limited, "segmentation")?.routeID == "manual")
        let localChosen = sheet("gemini-no-spend", general: layer(.general, noSpend + [(.hours, .double(40))]))
        if let s = card(localChosen, "segmentation") {
            if LocalSegmenter.defaultWeightsPublished {
                check("3 a zero ceiling keeps the 2B", s.routeID == "seg-qwen3.5-2b-8bit", s.routeID ?? "nil")
            } else {
                check("3 a zero ceiling steers to manual while 2B weights are unpublished (W50.rc-local-seg-gate)",
                      s.routeID == "manual", s.routeID ?? "nil")
            }
            check("3 better text differs from the local pick on the paired comparison",
                  s.better.first { $0.id == "gemini3.8-flash-text" }.map {
                      !$0.reason.contains("no real gain")
                  } == true)
            // Under g2's old 10.4-point floor the image window was "no real gain"; paired, it is 8.0 points ahead
            // of the 2B [+2.4, +14.6], so it is a real gain too.
            check("3 better image differs from the local pick on the paired comparison",
                  s.better.first { $0.id == "gemini3.8-flash" }.map {
                      !$0.reason.contains("no real gain")
                  } == true)
        } else { check("3 custom local segmentation card", false) }
        let paidImage = sheet("gemini-image", general: gem,
                              collection: layer(.collection, [(SettingsSheetModel.overrideKey("segmentation"), .string("gemini3.8-flash"))]),
                              gb: 8)
        if let s = card(paidImage, "segmentation") {
            if s.routeID == "gemini3.8-flash" {
                check("3 Gemini 3.8's segmentation card labels its figures as 3.7's", s.labels.contains { $0.contains("Gemini 3.7") })
                check("3 Gemini 3.8's segmentation card gives the range over three offsets (W46.seg-g2-offsets)",
                      s.labels.contains { $0.contains("84.6% to 89.8%") }, s.labels.joined(separator: " | "))
                check("3 the range is labelled as Gemini 3.7's runs, the 3.8 run a single one (owner's call 8)",
                      s.labels.contains { $0.contains("84.6% to 89.8%") && $0.contains("three test runs of Gemini 3.7")
                          && $0.contains("single run") }, s.labels.joined(separator: " | "))
                check("3 Gemini's card carries no 2B label", !s.labels.contains { $0.contains("different archive") })
                check("3 a chosen image window keeps no tie sentence of the app's pick", !s.why.contains("fewer boundaries"), s.why)
                let text = s.alternatives.first { $0.id == "gemini3.8-flash-text" }
                check("3 the text-only tier is an alternative with its checks beside its price",
                      text.map { $0.cost.contains("$") && $0.cost.contains("about 29 boundaries to check in 100 pages") } == true,
                      text.map { "\($0.figure), \($0.cost)" } ?? s.alternatives.map(\.id).joined(separator: ", "))
            } else {
                lines.append("SKIP 3 Gemini segmentation labels: the pick is \(s.routeID ?? "nil")")
            }
        } else { check("3 chosen image-window segmentation card", false) }
        if let r = card(paid, "reading") {
            check("3 a paid pick names its cost", r.cost.contains("$") || r.cost.hasPrefix("free"), r.cost)
            check("3 a reading pick the app runs can be applied", r.routeID == "gemini3.8-flash" ? r.apply == .reading(appRoute: "gemini|gemini-3.8-flash") : true)
        }
        // 3a. W41.app-claude-plan-reading: the Claude plan reads with Claude Sonnet 5.5 at no money, and "Read with this"
        // switches on the plan (the Local Agent's `claude`), never a key: with an Anthropic key as well, the row is still
        // priced at nothing, so it must still run on the plan.
        for (name, keys) in [("plan-only", [String]()), ("plan-and-key", ["anthropic"])] {
            let planSheet = sheet("claude-\(name)", general: layer(.general, [(.plans, .strings(["claude"])), (.keys, .strings(keys)),
                                                                          (.staysOnMac, .bool(false))]))
            if let r = card(planSheet, "reading"), r.routeID == "claude-sonnet5.5" {
                check("3a \(name): Read with this switches on the plan", r.apply == .readingByPlan(model: "claude-sonnet-5-5"),
                      String(describing: r.apply))
                check("3a \(name): the card says the plan's windows, not money",
                      r.cost.contains("usage windows") && !r.cost.contains("$"), r.cost)
                check("3a \(name): what runs now says the plan's windows", r.runsNow?.contains("five-hour and weekly") == true,
                      r.runsNow ?? "nil")
            } else {
                check("3a \(name): the plan's reading pick is Claude Sonnet 5.5", false, card(planSheet, "reading")?.routeID ?? "no card")
            }
            check("3a \(name): weekly plan use is shown", planSheet.totals.contains { $0.id == "plan" && $0.value != "0% weekly" },
                  planSheet.totals.map { "\($0.id)=\($0.value)" }.joined(separator: ", "))
        }
        let onStoredKey = SettingsAdvisor.running(
            segmentation: .manual, useAppleVision: false, useGateway: false, useLocalAgent: true,
            provider: .gemini, model: LLMProvider.gemini.models[0], table: table,
            localAgentModel: "claude-sonnet-5-5", claudeBilling: .apiKey)
        let storedKeySheet = sheet("claude-cli-key-running",
                                   general: layer(.general, [(.plans, .strings(["claude"])), (.staysOnMac, .bool(false))]),
                                   running: onStoredKey, claudeBilling: .apiKey)
        check("3a a CLI-owned key cannot activate a recorded subscription",
              !storedKeySheet.resources.plans.contains("claude") && !onStoredKey.onPlan
              && onStoredKey.readingName.contains("API key"))
        // Reading through the plan already: the sheet finds the row and offers no switch.
        let onPlan = SettingsAdvisor.running(segmentation: .manual, useAppleVision: false, useGateway: false, useLocalAgent: true,
                                               provider: .gemini, model: LLMProvider.gemini.models[0], table: table,
                                               localAgentTool: .claude, localAgentModel: "claude-sonnet-5-5",
                                               claudeBilling: .subscription)
        check("3a the plan's run is the Claude reading row", onPlan.readingRouteID == "claude-sonnet5.5", onPlan.readingRouteID ?? "nil")
        let onCLIDefault = SettingsAdvisor.running(segmentation: .manual, useAppleVision: false, useGateway: false,
                                                     useLocalAgent: true, provider: .gemini, model: LLMProvider.gemini.models[0],
                                                     table: table, localAgentTool: .claude, localAgentModel: "")
        check("3a the CLI's own default model is no measured row", onCLIDefault.readingRouteID == nil)
        let planNow = sheet("claude-plan-running", general: layer(.general, [(.plans, .strings(["claude"])), (.staysOnMac, .bool(false))]),
                            running: onPlan)
        if let r = card(planNow, "reading") {
            check("3a reading on the plan already: nothing to switch", r.routeID != "claude-sonnet5.5" || r.apply == nil,
                  String(describing: r.apply))
        }
        check("3a the plan's run is on the plan", onPlan.onPlan)
        // Review H1: the same model read on a key, with the plan there too, is not the pick the sheet prices at nothing:
        // it offers the plan and says the run now pays.
        let sonnet = LLMProvider.anthropic.models.first { $0.id == "claude-sonnet-5-5" }!
        for (name, provider, model) in [("Anthropic", LLMProvider.anthropic, sonnet),
                                        ("OpenRouter", .openrouter, LLMProvider.openrouter.models.first {
                                            OpenRouterRoute.forModel($0.id)?.makerAppRoute == "anthropic|claude-sonnet-5-5" } ?? sonnet)] {
            let onKey = SettingsAdvisor.running(segmentation: .manual, useAppleVision: false, useGateway: false,
                                                  useLocalAgent: false, provider: provider, model: model, table: table)
            check("3a \(name) key run: the Claude row, not on the plan",
                  onKey.readingRouteID == "claude-sonnet5.5" && !onKey.onPlan, onKey.readingRouteID ?? "nil")
            let keyNow = sheet("claude-plan-\(name)-key-running",
                               general: layer(.general, [(.plans, .strings(["claude"])), (.keys, .strings([name.lowercased()])),
                                                         (.staysOnMac, .bool(false))]), running: onKey)
            if let r = card(keyNow, "reading"), r.routeID == "claude-sonnet5.5" {
                check("3a \(name) key run with the plan: Read with this switches on the plan",
                      r.apply == .readingByPlan(model: "claude-sonnet-5-5"), String(describing: r.apply))
                check("3a \(name) key run with the plan: says the run now pays", r.runsNow?.contains("on a key, which is money") == true,
                      r.runsNow ?? "nil")
            } else {
                check("3a \(name) key run with the plan: the pick is Claude", false, card(keyNow, "reading")?.routeID ?? "no card")
            }
        }
        // A key alone: the key's route, at the key's price.
        let keySheet = sheet("claude-key-only", general: layer(.general, [(.keys, .strings(["anthropic"])), (.staysOnMac, .bool(false)),
                                                                          (.moneyHabit, .string(MoneyHabit.perBatch.rawValue)),
                                                                          (.batchCeilingUSD, .double(100))]))
        if let r = card(keySheet, "reading"), r.routeID == "claude-sonnet5.5" {
            check("3a key only: Read with this uses the Anthropic key", r.apply == .reading(appRoute: "anthropic|claude-sonnet-5-5"),
                  String(describing: r.apply))
            check("3a key only: the card names a price", r.cost.contains("$"), r.cost)
        } else {
            lines.append("SKIP 3a key only: the reading pick is \(card(keySheet, "reading")?.routeID ?? "nil")")
        }
        // 3c. W47.wh-readers-lost-clients: a lower-scoring reader chosen on the reading card switches on.
        let chooseFM = layer(.general, [(.staysOnMac, .bool(true)), (SettingsSheetModel.overrideKey("reading"), .string("apple-fm-27"))])
        let wasUnavailable = SettingsSheetModel.onDeviceUnavailable
        SettingsSheetModel.onDeviceUnavailable = { nil }
        if let r = card(sheet("on-device-chosen", general: chooseFM), "reading") {
            check("3c the on-device model chosen is the card's reader", r.routeID == "apple-fm-27", r.routeID ?? "nil")
            check("3c Read with this switches the Mac's reader to it", r.apply == .appleVision(modelID: OnDeviceModelClient.modelID),
                  String(describing: r.apply))
        } else { check("3c the on-device reading card", false) }
        SettingsSheetModel.onDeviceUnavailable = { "The macOS on-device model needs macOS 27." }
        if let r = card(sheet("on-device-unavailable", general: chooseFM), "reading") {
            check("3c a Mac that cannot run it offers no switch and says why",
                  r.apply == nil && r.runsNow?.contains("needs macOS 27") == true, r.runsNow ?? "nil")
        }
        SettingsSheetModel.onDeviceUnavailable = wasUnavailable
        let fmRunning = SettingsAdvisor.running(segmentation: .manual, useAppleVision: true, useGateway: false, useLocalAgent: false,
                                                  provider: .gemini, model: LLMProvider.gemini.models[0], table: table,
                                                  appleVisionModelID: OnDeviceModelClient.modelID)
        check("3c reading with the on-device model is its row", fmRunning.readingRouteID == "apple-fm-27",
              fmRunning.readingRouteID ?? "nil")
        check("3c reading with Vision is Vision's row", SettingsAdvisor.running(
            segmentation: .manual, useAppleVision: true, useGateway: false, useLocalAgent: false, provider: .gemini,
            model: LLMProvider.gemini.models[0], table: table).readingRouteID == "apple-vision")
        if let r = card(sheet("on-device-running", general: chooseFM, running: fmRunning), "reading") {
            check("3c already reading with it: nothing to switch", r.apply == nil, String(describing: r.apply))
        }
        if let r = card(sheet("vision-chosen-on-device-running", general: layer(.general, [
            (.staysOnMac, .bool(true)), (SettingsSheetModel.overrideKey("reading"), .string("apple-vision"))]), running: fmRunning), "reading") {
            check("3c Vision chosen while the on-device model reads: switches back to Vision",
                  r.apply == .appleVision(modelID: "macos-vision"), String(describing: r.apply))
        }
        let chooseQwen = layer(.general, [(.keys, .strings(["openrouter"])), (.staysOnMac, .bool(false)),
                                          (SettingsSheetModel.overrideKey("reading"), .string("qwen3-vl-8b"))])
        if let r = card(sheet("qwen3-vl-8b-chosen", general: chooseQwen), "reading") {
            check("3c a lower-scoring OpenRouter reader chosen switches on its pinned route",
                  r.routeID == "qwen3-vl-8b" && r.apply == .reading(appRoute: "openrouter|qwen/qwen3-vl-8b-instruct"),
                  "\(r.routeID ?? "nil") \(String(describing: r.apply))")
        } else { check("3c the Qwen3-VL 8B reading card", false) }
        check("3 limits: the ceiling", paid.limits.first { $0.id == "ceiling" }?.value == "$10.00")
        check("3 a batch limit shows no month line", paid.limits.first { $0.id == "month" } == nil)

        // 3b. A limit for each month (W46.settings-ledger): the batch gets what the ledger leaves, shown beside it.
        let spentLines = [SettingsLedgerEntry(date: Date(), usd: 7.5, collectionID: nil, runID: nil),
                          SettingsLedgerEntry(date: Date(), usd: 4.5, collectionID: nil, runID: nil)]
        let monthly = layer(.general, [(.keys, .strings(["gemini"])), (.moneyHabit, .string(MoneyHabit.perMonth.rawValue)),
                                       (.monthCeilingUSD, .double(20)), (.staysOnMac, .bool(false))])
        let pm = sheet("per-month", general: monthly, month: SettingsMonthSpend(usd: 12, entries: spentLines))
        let pmCeiling = pm.limits.first { $0.id == "ceiling" }
        check("3b the batch's limit is what is left of the month",
              pmCeiling?.value == "$8.00" && pmCeiling?.source.hasPrefix("what is left of the month's limit") == true,
              "\(pmCeiling?.value ?? "") [\(pmCeiling?.source ?? "")]")
        let pmMonth = pm.limits.first { $0.id == "month" }
        check("3b the month's spending is shown against its limit",
              pmMonth?.value == "about $12.00 of $20.00, from 2 batches", pmMonth?.value ?? "none")
        let spentOut = sheet("per-month-spent", general: monthly,
                             month: SettingsMonthSpend(usd: 25, entries: spentLines))
        check("3b a spent month leaves free choices only",
              spentOut.limits.first { $0.id == "ceiling" }?.value.hasPrefix("Nothing") == true
              && spentOut.solution.usd == 0, "\(spentOut.solution.usd)")

        // 4. Override and the way back.
        let custom = sheet("custom", general: gem,
                           collection: layer(.collection, [(SettingsSheetModel.overrideKey("reading"), .string("apple-vision"))]))
        if let r = card(custom, "reading") {
            check("4 an override marks the card Custom and keeps the app's pick for the way back",
                  r.isCustom && r.routeID == "apple-vision" && r.appPick != nil && r.why.hasPrefix("You chose"),
                  "\(r.isCustom) \(r.routeID ?? "") \(r.appPick ?? "nil")")
        } else { check("4 custom reading card", false) }
        check("4 only the overridden card is Custom", custom.cards.filter(\.isCustom).map(\.id) == ["reading"])
        let gone = sheet("custom-unknown", general: gem,
                         collection: layer(.collection, [(SettingsSheetModel.overrideKey("reading"), .string("no-such-route"))]))
        check("4 an override naming no route is ignored, and can still be cleared",
              card(gone, "reading").map { !$0.isCustom && $0.hasOverride } == true)
        let blocked = sheet("custom-blocked", general: SettingsLayer(kind: .general, name: "General"),
                            collection: layer(.collection, [(SettingsSheetModel.overrideKey("segmentation"), .string("gemini3.8-flash"))]))
        if let s = card(blocked, "segmentation") {
            check("4 an override that cannot run says why and names the app's real pick",
                  s.isCustom && s.why.contains("cannot run here") && s.appPick != nil && s.appPick != "nothing",
                  "\(s.why) | \(s.appPick ?? "nil")")
        } else { check("4 blocked custom segmentation card", false) }
        let noNames = sheet("custom-none", general: gem,
                            collection: layer(.collection, [(SettingsSheetModel.overrideKey("entities"), .string("none"))]))
        check("4 choosing No names runs as asked",
              card(noNames, "entities").map { $0.isCustom && !$0.why.contains("cannot run") } == true,
              card(noNames, "entities")?.why ?? "nil")
        check("4 names unranked: the Mac name readers are not offered",
              card(free, "entities")?.options.filter { $0.id == "qwen3-vl-8b-mac" }.allSatisfy { $0.blocked != nil } == true)
        // W46.ent-feature-owner-calls: with a key too, names unranked are not looked for (walkthrough 2026-11-13).
        let gemUnranked = layer(.general, [(.keys, .strings(["gemini"])),
                                           (.priorities, .strings(["reading", "findingDocuments", "dates"]))])
        let gemCard = card(sheet("gem-names-unranked", general: gemUnranked), "entities")
        check("4 names unranked with a key: the online names call is not offered, and nothing runs",
              gemCard?.options.filter { $0.id == "gemini-entity-feature" }.allSatisfy { $0.blocked != nil } == true
              && gemCard?.routeID == "none" && gemCard?.labels.contains { $0.contains("not looked for") } == true,
              "\(gemCard?.routeID ?? "nil") \(gemCard?.labels ?? [])")
        if let s = card(paid, "segmentation"), let b = s.better.first, let raw = s.routeID.flatMap({ table.stage("segmentation")?.route($0) })?.figure("test-boxes"),
           let other = table.stage("segmentation")?.route(b.id)?.figure("test-boxes") {
            check("4 segmentation gains are against the no-checking figure",
                  b.gain.hasPrefix(String(format: "%.0f", other - raw)), "\(b.gain) vs \(other - raw)")
        }
        check("4 options list the routes a user cannot use with why",
              card(free, "reading")?.options.contains { $0.blocked != nil } == true)

        // 4b. The writes, on a scratch store and a scratch output folder: an override into the collection, the way back
        // from every layer, a switch, and the general settings when there is no folder.
        writes(table: table, pairs: pairs)
        advisor(table: table, pairs: pairs)

        // 5. An unmeasured kind in the mix.
        let mixed = sheet("clippings", general: SettingsLayer(kind: .general, name: "General"),
                          collection: layer(.collection, [(.mix, .numbers(["typewritten": 60, "clippings": 40]))]))
        check("5 an unmeasured kind is labelled unmeasured",
              card(mixed, "reading")?.parts.contains { $0.id == "clippings" && $0.figure == "unmeasured" } == true)

        // 6. Plain words: what the sheet shows outside its notes (evidence, bench notes, sources, rule detail) holds
        // none of the bench's ids.
        let jargon = try! NSRegularExpression(pattern: #"owner96|public895|\bNES\b|hands16|_|\bL[1-9]\b|\bN[1-6]\b|test-boxes|\bp\d{3}\b|\bg[12]\b|\bc1\b|blla|CTC|ed2|F1\b|\.md\b|owner call"#)
        for (name, m) in [("free", free), ("gemini", paid), ("custom", custom), ("clippings", mixed)] {
            let shown = visibleText(m)
            let hits = shown.filter { jargon.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
            check("6 \(name): no bench ids in the sheet's own words", hits.isEmpty, hits.prefix(3).joined(separator: " || "))
        }

        let small = sheet("small", general: SettingsLayer(kind: .general, name: "General"), gb: 8)

        // 8. The range tab (W46.settings-range-view): one chart per card, the picks marked, the undominated line, the
        // red line, hollow and faded marks with their reasons, the full table, the after-training points.
        let onMac = sheet("stays-on-mac-with-key", general: layer(.general, [(.keys, .strings(["gemini"])),
                                                                              (.staysOnMac, .bool(true))]))
        let agent = sheet("kit-agent", general: layer(.general, [(.fineTuning, .string(FineTuningAnswer.codingAgent.rawValue))]))
        let clusterKit = sheet("kit-cluster", general: layer(.general, [(.fineTuning, .string(FineTuningAnswer.cluster.rawValue)),
                                                                          (.cluster, .bool(true)), (.staysOnMac, .bool(false))]))
        // A Custom pick that spends more than the ceiling: the other steps then break it, and a free route that adds
        // nothing is not faded for it.
        let over = sheet("over-ceiling", general: layer(.general, [(.keys, .strings(["gemini"])),
                                                                     (.moneyHabit, .string(MoneyHabit.perBatch.rawValue)),
                                                                     (.batchCeilingUSD, .double(1)), (.staysOnMac, .bool(false))]),
                         collection: layer(.collection, [(SettingsSheetModel.overrideKey("segmentation"), .string("gemini3.8-flash"))]))
        if let r = over.ranges.first(where: { $0.id == "reading" }) {
            check("8 over the ceiling elsewhere: a free mark is not faded for money",
                  r.points.filter { $0.x == 0 }.allSatisfy { !($0.state == .outsideLimits && $0.tooltip.contains("cost")) },
                  r.points.first { $0.x == 0 && $0.state == .outsideLimits }?.tooltip ?? "")
        } else { check("8 over-ceiling reading chart", false) }
        // Overnight: reading pays the batch price, and the chart places a route there.
        let night = sheet("overnight", general: layer(.general, [(.keys, .strings(["gemini"])),
                                                                   (.moneyHabit, .string(MoneyHabit.perBatch.rawValue)),
                                                                   (.batchCeilingUSD, .double(10)), (.hours, .double(24)),
                                                                   (.staysOnMac, .bool(false))]))
        if let r = night.ranges.first(where: { $0.id == "reading" }),
           let g = table.stage("reading")?.route("gemini3.8-flash"), let batch = g.batchUSDPer1000 {
            check("8 overnight: a paid reader sits at its batch price, and the axis says so",
                  r.points.first { $0.id == "gemini3.8-flash" }.map { abs($0.x - batch) < 1e-9 } == true && r.xLabel.contains("batch"),
                  "\(r.points.first { $0.id == "gemini3.8-flash" }?.x ?? -1) vs \(batch)")
        } else { lines.append("SKIP 8 overnight: no batch price for Gemini 3.8 Flash") }
        check("8 a $10 ceiling: some reading mark is faded with its reason",
              paid.ranges.first { $0.id == "reading" }?.points.contains { $0.state == .outsideLimits } == true)
        // Apple Vision never reads handwriting: its height counts the handwritten pages as 0, and the free pick's
        // routes together sit at the card's figure.
        if let r = free.ranges.first(where: { $0.id == "reading" }), let v = table.stage("reading")?.route("apple-vision"),
           let tw = v.figure("typewritten"), let pr = v.figure("printed") {
            let mix = free.answers.mix
            let total = (mix["typewritten"] ?? 0) + (mix["printed"] ?? 0) + (mix["handwritten"] ?? 0)
            let want = ((mix["typewritten"] ?? 0) * tw + (mix["printed"] ?? 0) * pr) / total
            check("8 Apple Vision's mark counts its unread handwriting as 0",
                  r.points.first { $0.id == "apple-vision" }.map { abs($0.y - want) < 1e-6 } == true,
                  "\(r.points.first { $0.id == "apple-vision" }?.y ?? -1) vs \(want)")
            let base = SettingsSheetModel.comparable("reading", free.solution, words: .init(table: table, answers: free.answers,
                                                                                           resources: free.resources)).base
            check("8 the free pick's readers together sit at the card's figure",
                  r.together.map { abs($0.y - (base ?? -1)) < 1e-6 && $0.x == 0 } == true || r.points.filter(\.picked).count < 2,
                  "\(r.together?.y ?? -1) vs \(base ?? -1)")
        } else { check("8 free reading chart and Vision's figures", false) }
        // F with kraken reading the handwriting: the handwriting fine-tune does not ship (owner, 2026-11-17;
        // W46.kit-hands-retire), so the reading chart has no after-training point even there.
        var kitAnswers = agent.answers
        kitAnswers.onlyRoutes["reading"] = ["apple-vision", "ppocrv6-kraken-blla"]
        let kitSolution = SettingsSolver(table: table, pairs: pairs, resources: agent.resources, answers: kitAnswers).solve()
        let kitWords = SettingsSheetWords(table: table, answers: kitAnswers, resources: agent.resources)
        // kraken is a bench row the app does not run (W49.proc-pipeline-prune-ok 3), so the restricted table reads the
        // handwriting with nothing; the chart has no after-training point all the same.
        let kitCharts = SettingsSheetModel.ranges(table: table, solution: kitSolution, app: kitSolution, answers: kitAnswers,
                                                  cards: agent.cards, words: kitWords)
        let readingKit = kitCharts.first { $0.id == "reading" }?.kit ?? []
        check("8 F coding agent, reading restricted to kraken: no handwriting fine-tune on the reading chart",
              readingKit.isEmpty && kitSolution.pick("reading", "handwritten")?.routeID != "ppocrv6-kraken-blla",
              readingKit.map(\.id).joined(separator: ","))
        check("8 F: the table has no handwriting fine-tune row", table.stage("training-kit")?.route("kit-hands-ppocrv6-ft") == nil)
        for (name, m) in [("free", free), ("gemini", paid), ("custom", custom), ("small", small), ("stays-on-mac", onMac),
                          ("kit-cluster", clusterKit), ("over-ceiling", over), ("overnight", night)] {
            range(name, m, table: table)
        }
        if let r = custom.ranges.first(where: { $0.id == "reading" }) {
            let app = r.points.first { $0.id == r.appPickID }
            check("8 custom: the app's own pick is on the chart and can be clicked as the way back",
                  r.appPickID != nil && r.appPickID != "apple-vision" && app?.choosable == true
                    && app?.tooltip.contains("goes back") == true, r.appPickID ?? "nil")
            check("8 custom: the chosen route is marked, and clicking it again does nothing",
                  r.points.first { $0.id == "apple-vision" }.map { $0.picked && !$0.choosable } == true)
        } else { check("8 custom reading chart", false) }
        if let r = onMac.ranges.first(where: { $0.id == "reading" }) {
            let net = r.points.filter { $0.family == .cloud }
            check("8 G2 stays on the Mac with a key: every online mark is hollow and says why",
                  !net.isEmpty && net.allSatisfy { $0.state == .unusable && $0.tooltip.contains("keep them on this Mac") },
                  net.first { $0.state != .unusable }?.id ?? "")
        } else { check("8 stays-on-mac reading chart", false) }
        // The UI suite's way-back setup (-APUITestRangeOverride): dating overridden with a route that cannot run with
        // no key; the range offers the app's own pick, marked as the way back (testRangeChoosingSetsTheCardsOverride…).
        for gb in [8.0, 16.0] {
            let ui = sheet("ui-suite-\(Int(gb))", general: SettingsLayer(kind: .general, name: "General"),
                           collection: layer(.collection, [(SettingsSheetModel.overrideKey("dating"), .string("gemini3.8-flash-oneshot"))]),
                           gb: gb)
            let d = ui.ranges.first { $0.id == "dating" }
            let row = d?.rows.first { $0.id == d?.appPickID }
            check("8 the UI suite's way back on \(Int(gb)) GB: the dates table offers the app's pick to go back to",
                  card(ui, "dating")?.isCustom == true && d?.appPickID != nil && d?.appPickID != "gemini3.8-flash-oneshot"
                    && row?.choosable == true && row?.appPick == true
                    && d?.rows.filter(\.appPick).count == 1,
                  "\(d?.appPickID ?? "nil") \(row.map { "\($0.choosable) \($0.appPick)" } ?? "no row")")
        }
        check("8 F no: no after-training point anywhere", (free.ranges + paid.ranges).allSatisfy { $0.kit.isEmpty })
        let agentSeg = agent.ranges.first { $0.id == "segmentation" }?.kit ?? []
        check("8 F coding agent: the Mac LoRA listed as not offered, no cluster rows",
              agentSeg.map(\.id) == ["kit-seg-lora-mac"] && agentSeg.first?.condition.hasPrefix("Not offered") == true,
              agentSeg.map(\.id).joined(separator: ","))
        let handKit = agent.ranges.first { $0.id == "reading" }?.kit ?? []
        check("8 F coding agent: no after-training point on the reading chart", handKit.isEmpty,
              handKit.map(\.id).joined(separator: ","))
        let clusterSeg = clusterKit.ranges.first { $0.id == "segmentation" }?.kit ?? []
        check("8 F cluster: the student and the continuation listed with their conditions",
              Set(clusterSeg.map(\.id)) == ["kit-seg-lora-mac", "kit-seg-student-tags", "seg-2b-lora-k200"]
                && clusterSeg.first { $0.id == "seg-2b-lora-k200" }?.condition.contains("200 places") == true
                // W46.kit-continuation: the gate's further box is stated before the user starts correcting
                && clusterSeg.first { $0.id == "seg-2b-lora-k200" }?.condition.contains("267 places, in 10 documents") == true
                && clusterSeg.first { $0.id == "kit-seg-student-tags" }?.condition.contains("tags") == true,
              clusterSeg.map { "\($0.id): \($0.condition)" }.joined(separator: " | "))
        let kitAll = (agent.ranges + clusterKit.ranges).flatMap(\.kit)
        check("8 F: every after-training point states its licence (W46.kit-licence-statement)",
              !kitAll.isEmpty && kitAll.allSatisfy { $0.licence?.isEmpty == false },
              kitAll.map { "\($0.id): \($0.licence ?? "none")" }.joined(separator: " | "))
        check("8 F: an after-training row is never a mark to choose",
              clusterKit.ranges.allSatisfy { c in c.points.allSatisfy { p in !(table.stage(c.id)?.route(p.id)?.afterTraining ?? false) } })

        for advanced in [false, true] {
            let pane = SettingsModelsTab(advanced: .constant(advanced)).frame(width: 660, height: 570)
            let name = advanced ? "local-ai-individual" : "local-ai-budget"
            let ink = renderedInk(pane, saveAs: name, native: true)
            check("7 \(name) renders (\(ink) dark px)", ink > 500)
        }
        // 7. Render: each page draws, both tabs. An 8 GB Mac: segmentation by hand, handwriting unread.
        check("7 an 8 GB Mac: segmentation by hand says nothing is proposed",
              card(small, "segmentation")?.parts.first?.figure.hasPrefix("nothing is proposed") == true)
        check("7 an 8 GB Mac: the overall figure says what counts as 0",
              small.totals.first { $0.id == "accuracy" }?.detail?.contains("count as 0") == true)
        for (name, m) in [("free", free), ("gemini", paid), ("custom", custom), ("small", small)] {
            for tab in [SettingsAdvisorSheet.Tab.advisor, .range] {
                let ink = renderedInk(SettingsAdvisorPage(model: m, tab: tab), saveAs: "\(name)-\(tab.rawValue.lowercased())")
                check("7 \(name) \(tab.rawValue) renders (\(ink) dark px)", ink > 20_000)
            }
        }
        let kitInk = renderedInk(SettingsAdvisorPage(model: clusterKit, tab: .range), saveAs: "kit-cluster-range")
        check("7 the after-training points render (\(kitInk) dark px)", kitInk > 20_000)
        let dark = renderedInk(SettingsAdvisorPage(model: free, tab: .advisor), saveAs: "free-advisor-dark", dark: true)
        check("7 dark appearance renders (\(dark) light px)", dark > 20_000)
        checkSetup()
        let material = AdvisorMaterialChoices(draft: .constant(.init(answers: CollectionInterviewAnswers(), pages: 1000)))
        check("7 the wizard's material choices render", renderedInk(material, saveAs: "wizard-material") > 2_000)
        let choices = SetupReaderChoices(reader: .constant(SetupReader()), recommended: bestLocal?.mode,
                                         estimates: bestLocal.map { [.higherAccuracyMac: $0] } ?? [:],
                                         selectedEstimate: bestLocal, configure: false, localOnly: true,
                                         weeklyPlanLimit: 15, modelBudget: .constant(10), modelOmissions: .constant(""),
                                         keys: [], refreshKeys: {}, select: { _ in })
        check("7 the four reader choices and privacy note render", renderedInk(choices, saveAs: "wizard-readers") > 2_000)
        var planAnswers = paid.answers
        planAnswers.hours = 24
        planAnswers.mix = ["typewritten": 50, "printed": 28, "handwritten": 16]
        let plans = SetupReader.readingOptions(table: table, resources: paid.resources, answers: planAnswers,
                                               profile: profile, available: available, localOnly: true,
                                               timing: .init(), defaultShare: 0)
        check("R6 the wizard can compare a few distinct plans within the limits",
              (3...5).contains(plans.count) && Set(plans.map(\.planID)).count == plans.count
                && plans.allSatisfy(\.withinLimits))
        check("R6 selecting a displayed plan keeps its exact assignments in the connection step",
              plans.allSatisfy { point in
                  SetupReader.suggestion(table: table, resources: paid.resources, answers: planAnswers,
                                         profile: profile, available: available, localOnly: true,
                                         mode: point.mode, selectedPlanID: point.planID)?.planID == point.planID
              })
        let smallLocal = SetupReader.suggestion(table: table, resources: paid.resources, answers: planAnswers,
                                                profile: profile, available: [.qwenVL], localOnly: true,
                                                mode: .higherAccuracyMac)
        var cardChoice = SetupReader()
        cardChoice.select(.higherAccuracyMac, suggestion: smallLocal)
        var pinnedPlan = SetupReader()
        pinnedPlan.select(.higherAccuracyMac, suggestion: smallLocal, pinPlan: true)
        let upgradedCard = SetupReader.suggestion(table: table, resources: paid.resources, answers: planAnswers,
                                                  profile: profile, available: [.qwenVL, .qwen9], localOnly: true,
                                                  mode: .higherAccuracyMac, selectedPlanID: cardChoice.selectedPlanID)
        let keptPinned = SetupReader.suggestion(table: table, resources: paid.resources, answers: planAnswers,
                                                profile: profile, available: [.qwenVL, .qwen9], localOnly: true,
                                                mode: .higherAccuracyMac, selectedPlanID: pinnedPlan.selectedPlanID)
        check("R6 a reader card choice upgrades when more local model space becomes available",
              smallLocal?.local == .qwen3VL8B && cardChoice.selectedPlanID == nil
                && upgradedCard?.local == .qwen35_9B)
        check("R6 an explicit Reading plans choice keeps its pinned plan when more space becomes available",
              pinnedPlan.selectedPlanID == smallLocal?.planID && keptPinned?.local == .qwen3VL8B)
        check("R6 a mixed plan names each page kind and the reader for uncertain photos and PDFs",
              fastLocal?.kindSummary.map { summary in
                  ["Typewritten", "Printed", "Handwritten", "Uncertain, unclassified or PDF pages"]
                      .allSatisfy { summary.contains($0) }
              } == true)
        let comparison = AdvisorReadingPlans(options: plans, recommended: plans.first?.planID,
                                             selected: fastLocal?.planID, select: { _ in })
        let comparisonLight = renderedInk(comparison, saveAs: "wizard-reading-plans")
        let comparisonDark = renderedInk(comparison, saveAs: "wizard-reading-plans-dark", dark: true)
        check("R6 the reading plan comparison renders in both appearances", min(comparisonLight, comparisonDark) > 2_000)
        for (name, suggestion) in [("local", bestLocal), ("fast", fastLocal), ("cheap", cheap), ("small", nil)] {
            let review = AdvisorRecommendation(suggestion: suggestion, name: suggestion?.name ?? "Local AI on this Mac",
                                               mode: suggestion?.mode ?? .higherAccuracyMac, limit: 15, storage: nil)
            let light = renderedInk(review, saveAs: "wizard-\(name)")
            let dark = renderedInk(review, saveAs: "wizard-\(name)-dark", dark: true)
            check("7 \(name) wizard recommendation renders in both appearances", min(light, dark) > 500)
        }
    }

    private static func writes(table: SettingsRouteTable, pairs: OCRPairMatrix?) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("settings-sheet-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Letters", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = SettingsLayerStore(directory: root.appendingPathComponent("store", isDirectory: true))
        let key = SettingsSheetModel.overrideKey("reading")
        func model(_ doc: CollectionSettingsDocument?) -> SettingsSheetModel {
            SettingsSheetModel(table: table, pairs: pairs, resolver: store.resolver(for: doc), macMemoryGB: 16,
                               pages: 100, running: running, claudeBilling: .unknown)
        }
        let w = SettingsSheetWriter(store: store, folder: folder)
        var out = w.set(key, .string("qwen3.5-9b-mlx4"), doc: nil)
        check("4b an override is written into the collection", out.ok && out.doc?.collection.entry(key) != nil)
        check("4b the collection's file holds it", {
            if case .document(let d) = CollectionSettingsFile.read(in: folder) { return d.collection.entry(key) != nil }
            return false
        }())
        check("4b the card is Custom after the write", model(out.doc).cards.first { $0.id == "reading" }?.isCustom == true)
        _ = store.setGeneral(key, .string("lightonocr-3-4b-mlx8"), source: .setByUser(date))
        out = w.clear(key, doc: out.doc)
        check("4b the way back clears the collection and the general settings",
              out.ok && out.doc?.collection.entry(key) == nil && store.general.entry(key) == nil)
        check("4b the card is the app's pick again", model(out.doc).cards.first { $0.id == "reading" }.map { !$0.isCustom && !$0.hasOverride } == true)
        out = w.set(.placeHandOnImage, .bool(false), doc: out.doc)
        let written = store.resolver(for: out.doc).resolve(.placeHandOnImage)
        check("4b a switch is written into the collection",
              out.ok && written.layer == .collection && written.value.bool == false)
        let g = SettingsSheetWriter(store: store, folder: nil)
        let none = g.set(SettingsSheetModel.overrideKey("dating"), .string("vision-rules-t3"), doc: nil)
        check("4b with no folder the general settings take it", none.ok && store.general.entry(SettingsSheetModel.overrideKey("dating")) != nil)
        _ = g.clear(SettingsSheetModel.overrideKey("dating"), doc: nil)
        check("4b and give it back", store.general.entry(SettingsSheetModel.overrideKey("dating")) == nil)
    }

    /// 9. The Advisor sheet (W49.proc-settings-advisor-advanced): the figures follow the draft before anything is
    /// written; Save answers writes the answers alone; Apply writes the stage choices too, into the edited layer only,
    /// and the app's pick again clears a choice everywhere; the run settings Apply switches are the ones a card offers.
    private static func advisor(table: SettingsRouteTable, pairs: OCRPairMatrix?) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("settings-advisor-\(UUID().uuidString)", isDirectory: true)
        let letters = root.appendingPathComponent("Letters", isDirectory: true)
        let other = root.appendingPathComponent("Other", isDirectory: true)
        for f in [letters, other] { try? fm.createDirectory(at: f, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        let store = SettingsLayerStore(directory: root.appendingPathComponent("store", isDirectory: true))
        let target = SettingsAdvisor.Target.collection(letters)
        func doc(_ folder: URL) -> CollectionSettingsDocument? {
            if case .document(let d) = CollectionSettingsFile.read(in: folder) { return d }
            return nil
        }
        func model(_ r: SettingsResolver, pages: Int = 100) -> SettingsSheetModel {
            SettingsSheetModel(table: table, pairs: pairs, resolver: r, macMemoryGB: 16, pages: pages, running: running,
                               claudeBilling: .unknown)
        }
        let readingKey = SettingsSheetModel.overrideKey("reading")
        let base = SettingsAdvisor.baseResolver(target, store: store, doc: nil)
        var draft = SettingsAdvisor.draft(target, base: base, pages: 250)
        check("9a a fresh collection's draft answers nothing", draft.answers.answered.isEmpty && draft.choices.isEmpty
              && draft.pages == 250, draft.answers.answered.sorted().joined(separator: ","))
        draft.answers.hours = 2
        draft.answers.touch(.hours)
        draft.choices["reading"] = .route("qwen3.5-9b-mlx4")
        let preview = SettingsAdvisor.resolver(base, target: target, draft: draft)
        let previewModel = model(preview, pages: draft.pages)
        check("9a the figures follow the draft's hours", previewModel.answers.hours == 2, "\(previewModel.answers.hours)")
        check("9a the reading row follows the draft's choice",
              previewModel.cards.first { $0.id == "reading" }.map { $0.isCustom && $0.routeID == "qwen3.5-9b-mlx4" } == true)
        check("9a the batch size is the draft's", previewModel.answers.pages == 250)
        check("9a nothing is written before Save answers or Apply",
              CollectionSettingsFile.read(in: letters) == .missing && store.general.entry(.hours) == nil)

        var out = SettingsAdvisor.save(draft, to: target, store: store, doc: nil, choices: false)
        check("9b Save answers writes the answers into the collection", out.ok
              && doc(letters)?.collection.entry(.hours)?.value == .double(2))
        check("9b Save answers leaves the stage choice unwritten", doc(letters)?.collection.entry(readingKey) == nil)
        out = SettingsAdvisor.save(draft, to: target, store: store, doc: out.doc, choices: true)
        check("9b Apply writes the stage choice into the collection", out.ok
              && doc(letters)?.collection.entry(readingKey)?.value == .string("qwen3.5-9b-mlx4"))
        check("9b another collection and the general layer are untouched",
              CollectionSettingsFile.read(in: other) == .missing && store.general.entry(.hours) == nil
                && store.general.entry(readingKey) == nil)

        // The app's pick again clears the stage's choice wherever it was set.
        _ = store.setGeneral(readingKey, .string("lightonocr-3-4b-mlx8"), source: .setByUser(date))
        var back = SettingsAdvisor.draft(target, base: SettingsAdvisor.baseResolver(target, store: store, doc: out.doc), pages: 100)
        check("9c reopening reads the saved answers", back.answers.isAnswered(.hours) && back.answers.hours == 2)
        back.choices["reading"] = .appPick
        let backPreview = SettingsAdvisor.resolver(SettingsAdvisor.baseResolver(target, store: store, doc: out.doc),
                                                   target: target, draft: back)
        check("9c the preview drops the choice in every layer", backPreview.resolve(readingKey).layer == nil
              && model(backPreview).cards.first { $0.id == "reading" }.map { !$0.isCustom && !$0.hasOverride } == true)
        check("9c and the store still holds both until Apply", store.general.entry(readingKey) != nil
              && doc(letters)?.collection.entry(readingKey) != nil)
        out = SettingsAdvisor.save(back, to: target, store: store, doc: out.doc, choices: true)
        check("9c Apply clears it in the collection and the general layer", out.ok
              && doc(letters)?.collection.entry(readingKey) == nil && store.general.entry(readingKey) == nil)
        check("9c and keeps the answers", doc(letters)?.collection.entry(.hours)?.value == .double(2))

        // General and project targets write their own layer.
        var g = SettingsAdvisor.draft(.general, base: SettingsAdvisor.baseResolver(.general, store: store, doc: nil), pages: 10)
        g.answers.preference = .lowerCost
        g.answers.touch(.preference)
        out = SettingsAdvisor.save(g, to: .general, store: store, doc: nil, choices: true)
        check("9d the general target writes the general layer", out.ok
              && store.general.entry(.preference)?.value == .string(SettingsPreference.lowerCost.rawValue))
        check("9d and no collection", doc(other) == nil)
        if let project = store.addProject(named: "Letters project") {
            var pd = SettingsAdvisor.draft(.project(project.id),
                                           base: SettingsAdvisor.baseResolver(.project(project.id), store: store, doc: nil), pages: 10)
            pd.answers.hours = 30
            pd.answers.touch(.hours)
            out = SettingsAdvisor.save(pd, to: .project(project.id), store: store, doc: nil, choices: false)
            check("9d the project target writes the project", out.ok && store.project(project.id)?.entry(.hours)?.value == .double(30))
        } else {
            check("9d a scratch project", false)
        }
        check("9d titles name the target",
              SettingsAdvisor.title(target, projectName: nil).contains("“Letters”")
                && SettingsAdvisor.applyTitle(.general) == "Apply to General defaults")

        // 9h. The general layer as the general interview leaves it: an answer the user did not change keeps its source
        // ("follows your answer", which the money habit still moves), and the general batch ceiling is never written.
        let g2root = root.appendingPathComponent("general2", isDirectory: true)
        let g2 = SettingsLayerStore(directory: g2root)
        _ = g2.setGeneral(.moneyHabit, .string(MoneyHabit.perBatch.rawValue), source: .setByUser(date))
        _ = g2.setGeneral(.batchCeilingUSD, .double(5), source: .setByUser(date))
        _ = g2.setGeneral(.staysOnMac, .bool(true), source: .follows("Spend nothing", date))
        _ = g2.setGeneral(SettingsSheetModel.overrideKey("dating"), .string("vision-rules-t3"), source: .setByUser(date))
        var gd = SettingsAdvisor.draft(.general, base: SettingsAdvisor.baseResolver(.general, store: g2, doc: nil), pages: 10)
        gd.answers.hours = 3
        gd.answers.touch(.hours)
        gd.answers.noBatchCeiling = true
        gd.answers.touch(.batchCeilingUSD)
        gd.choices["dating"] = .appPick
        out = SettingsAdvisor.save(gd, to: .general, store: g2, doc: nil, choices: false)
        check("9h an untouched general answer keeps its source", out.ok
              && g2.general.entry(.staysOnMac)?.source == .follows("Spend nothing", date),
              String(describing: g2.general.entry(.staysOnMac)?.source))
        check("9h the general batch ceiling is left to Processing's spending limit",
              g2.general.entry(.batchCeilingUSD)?.value == .double(5) && SettingsResolver(general: g2.general).batchSpendingCapUSD == 5)
        check("9h the touched answer is written", g2.general.entry(.hours)?.value == .double(3))
        check("9h Save answers leaves a stage choice the draft would clear",
              g2.general.entry(SettingsSheetModel.overrideKey("dating")) != nil)
        out = SettingsAdvisor.save(gd, to: .general, store: g2, doc: nil, choices: true)
        check("9h Apply clears it", out.ok && g2.general.entry(SettingsSheetModel.overrideKey("dating")) == nil)

        // 9e. The run settings Apply switches, on a scratch defaults domain. The paths that pick a provider's model go
        // through `ModelSelectionStore.shared`, which writes this app's own defaults, so only the ones that do not are
        // run here; those share `ReaderChoice.apply` with the Reader menu (test-settings-tabs.sh section 6).
        let suite = ThrowawayDefaults.name("settings-advisor")
        if let d = UserDefaults(suiteName: suite) {
            defer { ThrowawayDefaults.discard(suite) }
            SettingsAdvisor.applyRun(.segmentation(.gemini), defaults: d)
            check("9e a segmentation pick sets Process Files' approach", d.string(forKey: DefaultsKeys.segmentationApproach) == "gemini")
            d.set(true, forKey: DefaultsKeys.useGateway)
            d.set(LocalAgentTool.codex.rawValue, forKey: DefaultsKeys.localAgentTool)
            d.set("/opt/codex", forKey: DefaultsKeys.localAgentBinaryPath)
            SettingsAdvisor.applyRun(.readingByPlan(model: "claude-sonnet-5-5"), defaults: d)
            check("9e the Claude plan is the Local Agent's claude at the row's model, alone",
                  ReaderChoice.current(d) == .localAgent && !d.bool(forKey: DefaultsKeys.useGateway)
                    && d.string(forKey: DefaultsKeys.localAgentModel) == "claude-sonnet-5-5"
                    && d.string(forKey: DefaultsKeys.localAgentTool) == LocalAgentTool.claude.rawValue
                    && d.string(forKey: DefaultsKeys.localAgentBinaryPath) == "")
            SettingsAdvisor.applyRun(.reading(appRoute: "gemini|no-such-model"), defaults: d)
            check("9e a reading row the app has no model for changes nothing", ReaderChoice.current(d) == .localAgent)
        } else {
            check("9e a scratch defaults domain", false)
        }
        let quiet = model(SettingsResolver(general: store.general))
        check("9f Apply names what it switches, and only that",
              SettingsAdvisor.runChanges(quiet).count == quiet.cards.filter { $0.apply != nil }.count
                && (SettingsAdvisor.runChangeWords(quiet) == nil) == SettingsAdvisor.runChanges(quiet).isEmpty)
        var mixed = CollectionInterviewAnswers()
        check("9g an unanswered mix says the test-page mix is used", SettingsAdvisor.mixSummary(mixed).hasPrefix("Not given"))
        mixed.measuredShares = ["typewritten": 60, "handwritten": 40]
        check("9g the mix in one line", SettingsAdvisor.mixSummary(mixed).contains("60%")
              && SettingsAdvisor.mixSummary(mixed).contains("40%"), SettingsAdvisor.mixSummary(mixed))

        let general = layer(.general, [])
        let intakeBase = SettingsResolver(general: general)
        let fresh = SettingsAdvisor.draft(.general, base: intakeBase, pages: 500, setupWizard: true)
        let freshResolved = SettingsAdvisor.resolver(intakeBase, target: .general, draft: fresh)
        check("The wizard opens with Keep pages on this Mac off when unset",
              !freshResolved.answers(pages: 500).staysOnMac)
        let privateBase = SettingsResolver(general: layer(.general, [(.staysOnMac, .bool(true))]))
        check("The wizard respects an existing privacy choice",
              SettingsAdvisor.draft(target, base: privateBase, pages: 500, setupWizard: true).answers.staysOnMac)
        check("The wizard privacy banner renders", renderedInk(AdvisorPrivacyBanner(isOn: .constant(false)),
              saveAs: "wizard-privacy") > 500)
        var wizard = SettingsAdvisor.draft(target, base: intakeBase, pages: 500)
        wizard.toggleKind("handwritten")
        check("9 wizard estimates a single type", wizard.answers.documentKindShares == ["handwritten": 100])
        let handsOnly = SettingsSheetModel(table: table, pairs: pairs,
            resolver: SettingsAdvisor.resolver(intakeBase, target: target, draft: wizard), macMemoryGB: 8,
            pages: wizard.pages, running: running, claudeBilling: .unknown)
        check("9 no reader is presented as suitable when every page would be skipped",
              SettingsAdvisor.noReadingMatch(handsOnly) && SettingsAdvisor.missingHandwritingReader(handsOnly))
        check("9 the no-match recommendation renders", renderedInk(AdvisorRecommendation(suggestion: nil,
              name: "Local AI on this Mac", mode: .higherAccuracyMac, limit: nil, storage: nil),
              saveAs: "wizard-hands-only") > 500)
        wizard.toggleKind("registers")
        check("9 wizard combines detected and self-reported kinds on one scale",
              wizard.answers.documentKindShares == ["handwritten": 50, "registers": 50])
        wizard.setBudget(3)
        wizard.answers.weeklyPlanLimit = 12.5
        wizard.answers.touch(.weeklyPlanLimit)
        wizard.answers.subscriptionTier = .medium
        wizard.answers.touch(.subscriptionTier)
        let weekly = SettingsAdvisor.resolver(intakeBase, target: target, draft: wizard)
        check("Weekly plan budget survives an Advisor draft round trip",
              SettingsAdvisor.draft(target, base: weekly, pages: 500).answers.weeklyPlanLimit == 12.5
              && weekly.answers(pages: 500).weeklyPlanLimit == 12.5
              && SettingsAdvisor.draft(target, base: weekly, pages: 500).answers.subscriptionTier == .medium
              && weekly.answers(pages: 500).subscriptionTier == .medium)
        let freePreview = SettingsAdvisor.resolver(intakeBase, target: target, draft: wizard)
        check("9 explicit budget replaces a zero default", freePreview.ceilingUSD() == 3)
        let monthly = SettingsResolver(general: layer(.general, [
            (.moneyHabit, .string(MoneyHabit.perMonth.rawValue)), (.monthCeilingUSD, .double(10))]))
        let limited = SettingsAdvisor.resolver(monthly, target: target, draft: wizard)
        check("9 the basic budget respects the remaining monthly allowance",
              limited.ceilingUSD() == 3 && limited.ceilingUSD(spentThisMonthUSD: 9) == 1)
        wizard.toggleKind("handwritten")
        check("9 registers alone become forms in the solver",
              SettingsAdvisor.resolver(monthly, target: target, draft: wizard).answers(pages: 500).mix == ["forms": 100])
        wizard.toggleKind("registers")
        check("9 clearing the last kind restores the standard test mix",
              SettingsAdvisor.resolver(intakeBase, target: target, draft: wizard).answers(pages: 500).mix == SettingsAnswers().mix)
        wizard.setBudget(0)
        check("9 zero is an explicit limit", SettingsAdvisor.resolver(monthly, target: target, draft: wizard).ceilingUSD() == 0)
        wizard.answers.hours = 40
        wizard.answers.preference = .bestMeasured
        wizard.answers.touch(.hours)
        wizard.answers.touch(.preference)
        wizard.toggleKind("typewritten")
        wizard.toggleKind("printed")
        let bestFree = model(SettingsAdvisor.resolver(intakeBase, target: target, draft: wizard), pages: wizard.pages)
        check("9 the Advisor recommends Qwen3.5 9B at $0 with Best accuracy and 40 hours",
              bestFree.answers.ceilingUSD == 0 && bestFree.answers.hours == 40 && bestFree.answers.preference == .bestMeasured
              && bestFree.cards.first { $0.id == "reading" }?.routeID == "qwen3.5-9b-mlx4")
        var intake = SettingsAdvisor.draft(target, base: intakeBase, pages: 100)
        intake.answers.scriptShares = [.japanese: 25, .korean: 25, .persianOttomanUrdu: 25, .otherHistorical: 25]
        intake.answers.measuredShares = ["printed": 100]
        intake.answers.unmeasuredShares = ["registers": 20]
        intake.answers.verticalText = true
        intake.answers.diplomaticSpelling = true
        for key in [SettingsKey.mix, .scripts, .verticalText, .diplomaticSpelling] { intake.answers.touch(key) }
        let intakePreview = SettingsAdvisor.resolver(intakeBase, target: target, draft: intake)
        let vertical = model(intakePreview)
        let includesVision = vertical.solution.picks.contains {
            $0.stage == "reading" && ($0.routeID == "apple-vision" || $0.fallbackRouteID == "apple-vision")
        }
        let visionBlockers = vertical.solution.blockers("reading", "apple-vision")
        check("9h vertical intake leaves Vision out of the preview and its fallbacks",
              !includesVision && visionBlockers.contains { $0.contains("does not read vertical columns") })
        let stored = SettingsAdvisor.save(intake, to: target, store: store, doc: doc(letters), choices: false)
        let reopened = SettingsAdvisor.draft(target, base: SettingsResolver(general: general,
                                             collection: doc(letters)?.collection), pages: 100)
        check("9h script shares and independent flags survive reopening the saved collection",
              stored.ok && reopened.answers.scriptShares == intake.answers.scriptShares &&
              reopened.answers.verticalText && reopened.answers.diplomaticSpelling)
        let caveats = SettingsAdvisor.intakeCaveats(reopened.answers, runningRouteID: "apple-vision")
        check("9h a 20% register mix survives the script answers and cautions at intake",
              caveats.contains { $0.contains("wrong rows or columns") })
        let intakeInk = renderedInk(SettingsAdvisorIntakeNotes(caveats: caveats), saveAs: "historical-intake-advice")
        check("9h historical intake advice renders (\(intakeInk) dark px)", intakeInk > 1_000)
    }

    /// The range tab's checks for one profile.
    private static func range(_ name: String, _ m: SettingsSheetModel, table: SettingsRouteTable) {
        check("8 \(name): one chart per card", m.ranges.map(\.id) == m.cards.map(\.id), m.ranges.map(\.id).joined(separator: ","))
        for c in m.ranges {
            guard let card = m.cards.first(where: { $0.id == c.id }) else { continue }
            let tag = "8 \(name) \(c.id)"
            if let pick = card.routeID, c.points.contains(where: { $0.id == pick }) {
                check("\(tag): the card's pick is marked", c.points.first { $0.id == pick }?.picked == true)
            }
            let used = c.points.filter { $0.state == .usable }
            func beats(_ q: SettingsRangeChart.Point, _ p: SettingsRangeChart.Point) -> Bool {
                q.id != p.id && q.x <= p.x && q.y >= p.y && (q.x < p.x || q.y > p.y)
            }
            check("\(tag): nothing within the limits beats a mark on the dashed line",
                  c.frontier.allSatisfy { p in !used.contains { beats($0, p) } })
            check("\(tag): every mark within the limits off the line is beaten",
                  used.filter { !$0.onFrontier }.allSatisfy { p in used.contains { beats($0, p) } })
            check("\(tag): hollow and faded marks say why",
                  c.points.allSatisfy { p in
                      p.state == .usable || p.tooltip.lowercased().contains(p.state == .unusable ? "cannot be used here: " : "outside your limits: ")
                  })
            check("\(tag): a hollow mark cannot be chosen", c.points.allSatisfy { $0.state != .unusable || !$0.choosable })
            let rows = table.stage(c.id)?.routes.filter { r in !r.afterTraining && c.rows.contains { $0.id == r.id } }.count ?? -1
            check("\(tag): the table has a row for every charted route",
                  c.points.allSatisfy { p in c.rows.contains { $0.id == p.id } } && rows == c.rows.count)
            // The red line: the ceiling less what the other stages' picks spend, per 1,000 units.
            if let ceiling = m.answers.ceilingUSD {
                let others = m.solution.picks.filter { $0.stage != c.id }.reduce(0) { $0 + $1.usd }
                let units = c.unit == "documents" ? Double(m.answers.documentCount) : Double(m.answers.pages)
                let want = max(0, ceiling - others) / units * 1000
                check("\(tag): the red line is what is left of the ceiling", abs((c.ceilingPer1000 ?? -1) - want) < 1e-6,
                      "\(c.ceilingPer1000 ?? -1) vs \(want)")
            } else {
                check("\(tag): no ceiling, no red line", c.ceilingPer1000 == nil && c.ceilingText == nil)
            }
            for p in c.points where p.state == .outsideLimits {
                check("\(tag) \(p.id): a faded mark is usable", m.appSolution.blockers(c.id, p.id).isEmpty)
            }
        }
        let jargon = try! NSRegularExpression(pattern: #"owner96|public895|\bNES\b|hands16|_|\bL[1-9]\b|\bN[1-6]\b|test-boxes|\bp\d{3}\b|\bg[12]\b|\bc1\b|blla|CTC|ed2|F1\b|\.md\b|owner call"#)
        var shown: [String] = []
        for c in m.ranges {
            shown += [c.caption, c.yLabel, c.ceilingText ?? ""]
            shown += c.offChart
            for p in c.points { shown += [p.name, p.tooltip] }
            for r in c.rows {
                shown += [r.name, r.familyWord, r.figures, r.publicFigure ?? ""]
                shown += [r.listPrice, r.batchCost, r.time, r.canUse]
            }
            for k in c.kit { shown += [k.name, k.measured ?? "", k.condition, k.licence ?? ""] }
        }
        shown = shown.filter { !$0.isEmpty }
        let hits = shown.filter { jargon.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        check("8 \(name): no bench ids in the range tab's words", hits.isEmpty, hits.prefix(3).joined(separator: " || "))
        dump.append("=== range \(name)")
        for c in m.ranges {
            dump.append("CHART \(c.title) | now \(c.pickName) | red \(c.ceilingText ?? "-")")
            for p in c.points.sorted(by: { $0.y > $1.y }) {
                dump.append("  mark \(p.id) x \(p.x) y \(p.y) \(p.state)\(p.onFrontier ? " frontier" : "")\(p.picked ? " PICK" : "")\(p.choosable ? "" : " fixed") :: \(p.tooltip)")
            }
            for r in c.rows { dump.append("  row \(r.name) (\(r.familyWord)): \(r.figures) | \(r.publicFigure ?? "-") | \(r.listPrice); \(r.batchCost); \(r.time); \(r.canUse)") }
            for k in c.kit { dump.append("  kit \(k.name): \(k.measured ?? "-") | \(k.condition) | y \(k.y.map { "\($0)" } ?? "-") | licence \(k.licence ?? "-")") }
            if !c.offChart.isEmpty { dump.append("  off chart: \(c.offChart.joined(separator: "; "))") }
        }
    }

    /// Every string the sheet shows in its own words (not the notes, which quote the bench).
    private static func visibleText(_ m: SettingsSheetModel) -> [String] {
        var out = m.limits.flatMap { [$0.label, $0.value] } + m.totals.flatMap { [$0.label, $0.value, $0.detail ?? ""] } + m.toRelax
            + [m.notInUse ?? ""]
        for c in m.cards {
            out += [c.title, c.about, c.weight, c.family, c.why, c.cost, c.time, c.memory, c.runsNow ?? ""] + c.labels
            out += c.parts.flatMap { [$0.label, $0.figure] }
            out += c.better.flatMap { [$0.gain, $0.reason] }
            out += c.alternatives.flatMap { [$0.family, $0.figure, $0.cost] }
            out += c.options.compactMap(\.blocked)
        }
        return out.filter { !$0.isEmpty }
    }

    private static func record(_ name: String, _ m: SettingsSheetModel) {
        dump.append("=== \(name)")
        for l in m.limits { dump.append("LIMIT \(l.label): \(l.value) [\(l.source)]") }
        for t in m.totals { dump.append("TOTAL \(t.label): \(t.value) \(t.detail ?? "")") }
        for r in m.toRelax { dump.append("RELAX \(r)") }
        if let n = m.notInUse { dump.append("NOTINUSE \(n)") }
        for c in m.cards {
            dump.append("CARD \(c.title) | \(c.routeName) | \(c.family) | custom \(c.isCustom) | \(c.weight)")
            dump.append("  why: \(c.why)")
            if let t = c.trainingCost { dump.append("  training: \(t)") }
            for p in c.parts { dump.append("  part \(p.label): \(p.figure) \(p.routeName.map { "— \($0)" } ?? "")") }
            dump.append("  cost: \(c.cost) | time: \(c.time) | memory: \(c.memory)")
            for l in c.labels { dump.append("  label: \(l)") }
            if let n = c.runsNow { dump.append("  now: \(n) apply \(c.apply.map { "\($0)" } ?? "-")") }
            for b in c.better { dump.append("  better: \(b.name) would give \(b.gain): \(b.reason)") }
            for a in c.alternatives { dump.append("  alt: \(a.name) (\(a.family)): \(a.figure), \(a.cost)") }
            dump.append("  options: " + c.options.map { $0.name + ($0.blocked.map { " (\($0))" } ?? "") }.joined(separator: "; "))
            dump.append("  evidence: \(c.evidence)")
        }
    }

    private static func checkSetup() {
        var layer = SettingsLayer(kind: .general, name: "Scratch")
        layer.set(.hours, .double(5), source: .setByUser(Date()))
        let before = layer
        var draft = SettingsAdvisor.draft(.general, base: SettingsResolver(general: layer), pages: 1000)
        SettingsAdvisor.edit(&layer, draft: draft)
        check("Setup leaves untouched answers alone", layer == before)
        draft.answers.toggleScript(.japanese)
        draft.answers.verticalText = true
        draft.answers.touch(.verticalText)
        draft.answers.toggleLanguage("ja")
        check("Setup accepts unknown years and rejects invalid ones",
              SettingsAdvisor.Draft.validYear("") && SettingsAdvisor.Draft.validYear("1868")
              && !SettingsAdvisor.Draft.validYear("18x8") && !SettingsAdvisor.Draft.validYear("10000"))
        draft.answers.periodFrom = 1868
        draft.answers.periodTo = 1912
        draft.answers.touch(.period)
        SettingsAdvisor.edit(&layer, draft: draft)
        let resolver = SettingsResolver(general: layer)
        let next = SettingsAdvisor.draft(.general, base: resolver, pages: 1000).answers
        check("Setup saves writing without replacing limits",
              next.scriptShares[.japanese] == 100 && next.verticalText && next.periodMiddle == 1890
                && next.languages == ["ja"] && next.hours == 5)
        var limits = SettingsAdvisor.draft(.general, base: resolver, pages: 1000)
        limits.setBudget(12)
        limits.answers.hours = 0.5
        limits.answers.touch(.hours)
        SettingsAdvisor.edit(&layer, draft: limits)
        let reopened = SettingsResolver(general: layer)
        check("Setup saves a general amount and a fractional hour",
              reopened.batchSpendingCapUSD == 12 && reopened.answers(pages: 1000).hours == 0.5)
        let domain = ThrowawayDefaults.name("SetupTest")
        let scratch = UserDefaults(suiteName: domain)!
        defer { ThrowawayDefaults.discard(domain) }
        scratch.set(LocalAgentTool.claude.rawValue, forKey: DefaultsKeys.localAgentTool)
        scratch.set("obsolete", forKey: DefaultsKeys.localAgentModel)
        scratch.set("obsolete", forKey: DefaultsKeys.localAgentBinaryPath)
        scratch.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
        scratch.set(RotationReviewMode.off.rawValue, forKey: DefaultsKeys.reviewRotation)
        SetupReader(choice: .subscription, tool: .codex).apply(local: nil, features: SetupFeatures(), defaults: scratch)
        let applied = SetupFeatures(savedIn: scratch)
        check("Subscription features need no API key and discard the previous tool's settings",
              ReaderChoice.current(scratch) == .localAgent && applied.tagging == .automatic
              && applied.dating && applied.naming
              && scratch.string(forKey: DefaultsKeys.localAgentModel) == nil
              && scratch.string(forKey: DefaultsKeys.localAgentBinaryPath) == nil
              && ChatGPTRoute.stored(scratch) == .codexCLI
              && SegmentationApproach.stored(scratch) == .openai)
        SetupReader(choice: .higherAccuracyMac).apply(local: .qwen35_9B, defaults: scratch)
        let retained = SetupFeatures(savedIn: scratch)
        check("Switching from Codex to local AI with Skip keeps features and drops cloud grouping",
              [.local, .manual].contains(SegmentationApproach.stored(scratch))
              && retained.dating && retained.naming)
        check("Saving and skipping Features keep the Settings rotation review choice",
              DefaultsKeys.rotationReviewMode(scratch) == .off)
        check("Local AI keeps features available without a key",
              ReaderChoice.current(scratch) == .managed(.qwen35_9B) && retained.tagging == .automatic)
        // S-313: wizard writing-system language answer must reach every reader's language setting in Processing.
        SetupReader(choice: .fastFree).apply(
            local: nil, features: nil,
            languages: draft.answers.languages,
            languagesAnswered: draft.answers.isAnswered(.languages),
            defaults: scratch
        )
        let visionAfterJapanese = VisionOCRSettings.fromDefaults(scratch).languages
        check("S-313 wizard Japanese answer reaches Apple Vision language setting (got \(visionAfterJapanese))",
              visionAfterJapanese.contains(where: { $0.hasPrefix("ja") }))
        check("S-313 wizard Japanese answer persists canonical readerLanguages for all readers",
              scratch.stringArray(forKey: DefaultsKeys.readerLanguages) == ["ja"]
              && ReaderLanguageSettings.promptHint(for: ["ja"])?.contains("Japanese") == true)
        // Historical language unsupported by Apple Vision: Vision gets auto-detect (""), prompt readers get Ottoman Turkish.
        SetupReader(choice: .higherAccuracyMac).apply(
            local: .qwen35_9B, features: nil,
            languages: ["ota"],
            languagesAnswered: true,
            defaults: scratch
        )
        check("S-313 historical language unsupported by Apple Vision sets auto-detect on Vision and keeps canonical code",
              VisionOCRSettings.fromDefaults(scratch).languages.isEmpty
              && scratch.stringArray(forKey: DefaultsKeys.readerLanguages) == ["ota"]
              && ReaderLanguageSettings.promptHint(for: ["ota"])?.contains("Ottoman Turkish") == true)
        // Untouched languages leave existing Processing defaults alone.
        scratch.set("fr-FR", forKey: DefaultsKeys.visionLanguages)
        SetupReader(choice: .fastFree).apply(local: nil, features: nil, languages: [], languagesAnswered: false, defaults: scratch)
        check("S-313 untouched wizard languages preserve existing Processing language setting",
              VisionOCRSettings.fromDefaults(scratch).languages == ["fr-FR"])

        // W49.proc-s310-verify — regression checks for S-310, S-312, S-315, S-317, S-330.
        if let table = SettingsRouteTable.bundled {
            // S-310: reopening the wizard loads saved feature flags; first launch keeps all-on defaults (owner 2026-12-15).
            scratch.set(TaggingMode.none.rawValue, forKey: DefaultsKeys.taggingModeRaw)
            scratch.set(false, forKey: DefaultsKeys.datingEnabled)
            scratch.set(false, forKey: DefaultsKeys.enableCollectionSegmentation)
            let reopenedFeatures = SetupFeatures.initial(launch: .standalone, savedIn: scratch)
            let firstLaunchFeatures = SetupFeatures.initial(launch: .firstLaunch, savedIn: scratch)
            check("S-310 reopening the wizard loads saved-off features while first launch defaults all on",
                  reopenedFeatures == .off && !reopenedFeatures.needsModel
                  && firstLaunchFeatures.tagging == .automatic && firstLaunchFeatures.dating && firstLaunchFeatures.naming)
            var s310Answers = SettingsResolver(general: SettingsLayer(kind: .general, name: "S310")).answers(pages: 1000)
            s310Answers.hours = 24
            s310Answers.staysOnMac = true
            let allModels: Set<LocalAIPlan.Model> = [.qwen9, .qwenVL, .lightOn, .segmenter, .gemma]
            let localHoursAllOn = SetupProcessEstimate(features: firstLaunchFeatures, visionWorkers: 6, chip: "Apple M3 Pro")
                .hours(readerHours: 1000 * ManagedOCRModel.lightOnOCR3_4B.pick.secondsPerPage / 3600,
                       mode: .higherAccuracyMac, answers: s310Answers, table: table, models: allModels)
            let localHoursSavedOff = SetupProcessEstimate(features: reopenedFeatures, visionWorkers: 6, chip: "Apple M3 Pro")
                .hours(readerHours: 1000 * ManagedOCRModel.lightOnOCR3_4B.pick.secondsPerPage / 3600,
                       mode: .higherAccuracyMac, answers: s310Answers, table: table, models: allModels)
            check("S-310 saved-off features omit tag/dating/naming terms (diff \(String(format: "%.2f", localHoursAllOn - localHoursSavedOff))h)",
                  localHoursAllOn - localHoursSavedOff > 5.0)

            // S-312: wizard and Settings/Process Files time estimates share SetupProcessEstimate for local and Vision readers.
            let footerLocalOffHours = SettingsEstimateFooter.managedLocalSeconds(
                model: .lightOnOCR3_4B, pages: 1000, features: reopenedFeatures, models: allModels,
                table: table, visionWorkers: 6, chip: "Apple M3 Pro"
            ) / 3600
            let footerLocalOnHours = SettingsEstimateFooter.managedLocalSeconds(
                model: .lightOnOCR3_4B, pages: 1000, features: firstLaunchFeatures, models: allModels,
                table: table, visionWorkers: 6, chip: "Apple M3 Pro"
            ) / 3600
            let wizardVisionHours = SetupProcessEstimate(features: reopenedFeatures, visionWorkers: 6, chip: "Apple M3 Pro")
                .hours(readerHours: 0, mode: .fastFree, answers: s310Answers, table: table, models: [])
            let footerVisionHours = SettingsEstimateFooter.visionSeconds(pages: 1000, visionWorkers: 6, chip: "Apple M3 Pro") / 3600
            check("S-312 wizard and Settings footer agree for local and Apple Vision readers",
                  abs(localHoursSavedOff - footerLocalOffHours) < 1e-9
                  && abs(localHoursAllOn - footerLocalOnHours) < 1e-9
                  && abs(wizardVisionHours - footerVisionHours) < 1e-9
                  && footerVisionHours > 0.5)

            // S-354: the subscription CLI reads one page at a time (LocalAgentConfig's default cap), so the wizard's
            // subscription reading time is the route's full per-page time, not the comparison table's three-at-once hours.
            let tableReadHours = 1000 * 11.47 / 3 / 3600   // SettingsSolver.hours for a `.plan` route at 11.47 s/page
            let subscriptionHours = SetupProcessEstimate(features: .off, visionWorkers: 6, chip: "Apple M3 Pro")
                .hours(readerHours: tableReadHours, mode: .subscription, tool: .claude, answers: s310Answers,
                       table: table, models: [])
            let subscriptionReadHours = subscriptionHours - 1000 * SetupProcessEstimate.visionOutputSeconds / 3600
            let sequentialHours = 1000 * 11.47 / Double(LocalAgentConfig(tool: .claude).effectiveConcurrencyCap) / 3600
            check("S-354 subscription reading time follows the CLI's one-page-at-a-time cap (got \(String(format: "%.2f", subscriptionReadHours))h, want \(String(format: "%.2f", sequentialHours))h)",
                  abs(subscriptionReadHours - sequentialHours) < 1e-6)

            // S-315: Review cards derive from the selected/frontier plan so figures never disagree.
            var mixedAnswers = s310Answers
            mixedAnswers.mix = ["handwritten": 0.5, "typewritten": 0.5]
            let mixedProfile = CollectionInterviewAnswers().writingProfile
            let mixedResources = SettingsResources(macMemoryGB: 18, keys: [], plans: [], installedReaderIDs: [])
            let timingOff = SetupProcessEstimate(features: reopenedFeatures, visionWorkers: 6, chip: "Apple M3 Pro")
            let options = SetupReader.readingOptions(
                table: table, resources: mixedResources, answers: mixedAnswers, profile: mixedProfile,
                available: allModels, localOnly: true, timing: timingOff, defaultShare: 0
            )
            let frontier = options.filter(\.withinLimits)
            if let alternate = frontier.first(where: { $0.mode == .higherAccuracyMac && $0.planID != frontier.first?.planID }) {
                var pinnedReader = SetupReader()
                pinnedReader.select(alternate.mode, suggestion: alternate, pinPlan: true)
                let reviewState = SetupReader.ReviewState.resolve(options: options, reader: pinnedReader, step: .review) { mode, tool, provider, selectedPlanID in
                    SetupReader.suggestion(
                        table: table, resources: mixedResources, answers: mixedAnswers, profile: mixedProfile,
                        available: allModels, localOnly: true, mode: mode, tool: tool, provider: provider,
                        timing: timingOff, defaultShare: 0, selectedPlanID: selectedPlanID
                    )
                }
                let card = reviewState.cards[alternate.mode]
                check("S-315 card for selected plan mode matches selected plan figures",
                      reviewState.selected?.planID == alternate.planID
                      && card?.planID == alternate.planID
                      && card?.figures == alternate.figures)
            }

            // S-317: unknownFigures omits "$0" / "0% weekly"; over-limit plans are not automatic and require confirmation.
            for mode in QuickStartChoice.allCases {
                let u = SetupReader.unknownFigures(for: mode)
                check("S-317 unknownFigures(\(mode.rawValue)) omits bogus $0 / 0% weekly (got: \(u))",
                      !u.contains("$0") && !u.contains("0% weekly"))
            }
            var impossibleAnswers = s310Answers
            impossibleAnswers.hours = 0.01
            let impossibleOptions = SetupReader.readingOptions(
                table: table, resources: mixedResources, answers: impossibleAnswers, profile: mixedProfile,
                available: allModels, localOnly: true, timing: timingOff, defaultShare: 0
            )
            let emptyReview = SetupReader.ReviewState.resolve(options: impossibleOptions, reader: SetupReader(), step: .review) { mode, tool, provider, selectedPlanID in
                SetupReader.suggestion(
                    table: table, resources: mixedResources, answers: impossibleAnswers, profile: mixedProfile,
                    available: allModels, localOnly: true, mode: mode, tool: tool, provider: provider,
                    timing: timingOff, defaultShare: 0, selectedPlanID: selectedPlanID
                )
            }
            let overLimitPick = impossibleOptions.first
            check("S-317 over-limit plan is not pre-selected as automatic and triggers Finish confirmation",
                  overLimitPick?.withinLimits == false
                  && emptyReview.automatic == nil && emptyReview.selected == nil && emptyReview.frontier.isEmpty
                  && SetupReader.overLimitConfirmationMessage(for: overLimitPick) != nil
                  && SetupReader.overLimitConfirmationMessage(for: frontier.first) == nil)
            check("S-317 missing route table message renders on Review",
                  renderedInk(AdvisorReadingPlans(options: [], recommended: nil, selected: nil, missingRouteTable: true, select: { _ in }),
                              saveAs: "wizard-missing-routes") > 200)

            // S-330: saving local model budget persists "None" (0 GB) even when finishing with Apple Vision.
            scratch.set(10.0, forKey: DefaultsKeys.localAIWeightBudget)
            SetupReader(choice: .fastFree).apply(local: nil, features: .off, defaults: scratch)
            SetupReader.saveLocalModelBudget(0.0, omissions: nil, defaults: scratch)
            check("S-330 finishing with Apple Vision preserves None (0 GB) local model budget",
                  (scratch.object(forKey: DefaultsKeys.localAIWeightBudget) as? Double) == 0.0)
        }
        let summary = resolver.advisorSummary
        check("Sidebar uses the effective limits", summary.contains("5 hours") && summary.contains("$0"))
        let card = WorkflowCard(title: "Setup Wizard", summary: summary,
                                symbol: "slider.horizontal.3", identifier: "test") {}
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            check("Feature toggles render in \(suffix)",
                  renderedInk(FeatureChoicesView(features: .constant(SetupFeatures())).frame(width: 560),
                              saveAs: "setup-features-\(suffix)", dark: dark, native: true) > 500)
            check("Advisor selected script and share render in \(suffix)",
                  renderedInk(AdvisorScriptChoices(answers: .constant(next)).frame(width: 440),
                              saveAs: "advisor-scripts-\(suffix)", dark: dark, native: true) > 200)
            let search = WritingChoices(catalog: .script, selected: ["japanese"], prefix: "ap.advisor",
                                        toggle: { _ in }, query: "Japanese")
            check("Script search renders in \(suffix)",
                  renderedInk(search, saveAs: "writing-search-\(suffix)", dark: dark, native: true) > 200)
            let languages = WritingChoices(catalog: .language, selected: ["ota", "grc"], prefix: "ap.quickStart",
                                           toggle: { _ in }, query: "Turkish")
            check("Language search renders in \(suffix)",
                  renderedInk(languages, saveAs: "language-search-\(suffix)", dark: dark, native: true) > 200)
            check("Sidebar card renders in \(suffix)",
                  renderedInk(card.frame(width: 300), saveAs: "onboard-card-\(suffix)", dark: dark) > 250)
        }
    }

    /// Dark (or, in dark mode, light) pixels of a page drawn offscreen at the sheet's width. Blank → 0.
    private static func renderedInk(_ view: some View, saveAs name: String, dark: Bool = false,
                                    native: Bool = false) -> Int {
        let content = view
            .frame(width: 780, alignment: .topLeading)
            .background(dark ? Color.black : Color.white)
            .environment(\.colorScheme, dark ? .dark : .light)
        let cg: CGImage
        if native {
            // ImageRenderer substitutes placeholders for native text fields and omits lazy rows.
            let host = NSHostingView(rootView: content)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { return 0 }
            cg = image
        } else {
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1
            guard let image = renderer.cgImage else { return 0 }
            cg = image
        }
        if let dir = ProcessInfo.processInfo.environment["SETTINGS_SHEET_RENDER_DIR"],
           let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.setFillColor(dark ? .black : .white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var ink = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let lum = (Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])) / 3
            if dark ? lum > 128 : lum < 128 { ink += 1 }
        }
        return ink
    }

    private static func finish() {
        lines.append(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["SETTINGS_SHEET_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
        if let path = ProcessInfo.processInfo.environment["SETTINGS_SHEET_DUMP"] {
            try? (dump.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}

#endif
