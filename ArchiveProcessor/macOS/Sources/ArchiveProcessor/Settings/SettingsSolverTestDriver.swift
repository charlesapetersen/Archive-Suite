#if DEBUG // a test driver, compiled out of Release
import Foundation

/// Headless, $0 self-test of the settings solver (W46.settings-solver), gated by `SETTINGS_SOLVER_TEST=1` (does nothing
/// in normal use). No model call, no network, no Keychain read (the resources are passed in), no window. Run by
/// `scripts/test-settings-solver.sh`.
///
/// Every case of `execution-plans/processing-review/13-stage-rules/13-profile-tests.md` is a check here, named by its
/// letter; a case that waits for a figure is a SKIP naming the item it waits for. Every pick must also explain itself
/// in one sentence naming its evidence row (its route id, and a reading tie its pair entry).
@MainActor
enum SettingsSolverTestDriver {
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment["SETTINGS_SOLVER_TEST"] == "1" else { return }
        didRun = true
        Task { @MainActor in run() }
    }

    private static var lines: [String] = []
    private static var failures = 0
    private static var solved: [(String, SettingsSolution)] = []

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { lines.append("PASS \(name)") } else {
            failures += 1
            lines.append("FAIL \(name) \(detail())")
        }
    }

    private static func eq<T: Equatable>(_ name: String, _ got: T, _ want: T) {
        check(name, got == want, "got \(got) want \(want)")
    }

    /// T3, T4. W46.training-optout-run: what Process Files' Start says, and the ways a run sends its pages.
    private static func trainingRunChecks() {
        // T3. The run's warning (Process Files' Start): one line per way the switch hides, none when all are safe.
        let none = SettingsResources(macMemoryGB: 16)
        let gem = SettingsTraining.runWarning([(.key("gemini"), "reading and tagging the pages")], resources: none)
        check("T3 a Gemini key warns", gem?.contains("a Gemini API key") == true, gem ?? "nil")
        var billed = none
        billed.trainingOff = [SettingsTraining.keyWay("gemini")]
        check("T3 a billed Gemini key does not warn",
              SettingsTraining.runWarning([(.key("gemini"), "reading")], resources: billed) == nil)
        check("T3 the gateway, an API key and this Mac do not warn",
              SettingsTraining.runWarning([(.safe, "reading"), (.key("anthropic"), "segmenting"), (.key("openai"), "x")],
                                          resources: none) == nil)
        let plan = SettingsTraining.runWarning([(.plan("claude"), "finding where documents begin")], resources: none)
        check("T3 a Claude plan warns", plan?.contains("a Claude plan") == true, plan ?? "nil")
        let chutes = SettingsTraining.runWarning([(.openRouter(modelID: "qwen/qwen3.6-27b"), "reading")], resources: none)
        check("T3 Chutes through OpenRouter warns that its calls will fail", chutes?.contains("will fail") == true, chutes ?? "nil")
        check("T3 DeepInfra through OpenRouter does not warn",
              SettingsTraining.runWarning([(.openRouter(modelID: "qwen/qwen3-vl-235b-a22b-instruct"), "reading")],
                                          resources: none) == nil)
        let two = SettingsTraining.runWarning([(.key("mistral"), "reading"), (.key("mistral"), "reading"),
                                               (.plan("chatgpt"), "segmenting")], resources: none) ?? ""
        check("T3 each way once", two.components(separatedBy: "• ").count == 3, two)

        // T4. The run's ways, as the client choice makes them: the Local Agent first, then the gateway, then the key.
        eq("T4 the Claude Local Agent is the Claude plan",
           SettingsTraining.readingWay(provider: .gemini, modelID: "m", gateway: true, localAgent: .claude), .plan("claude"))
        eq("T4 Codex is the ChatGPT plan",
           SettingsTraining.readingWay(provider: .openai, modelID: "m", gateway: false, localAgent: .codex), .plan("chatgpt"))
        eq("T4 the gateway is safe",
           SettingsTraining.readingWay(provider: .gemini, modelID: "m", gateway: true, localAgent: nil), .safe)
        eq("T4 a Gemini key", SettingsTraining.readingWay(provider: .gemini, modelID: "m", gateway: false, localAgent: nil),
           .key("gemini"))
        eq("T4 Apple Vision is safe",
           SettingsTraining.readingWay(provider: .appleVision, modelID: "m", gateway: false, localAgent: nil), .safe)
        eq("T4 OpenRouter names its model",
           SettingsTraining.readingWay(provider: .openrouter, modelID: "qwen/qwen3.6-27b", gateway: false, localAgent: nil),
           .openRouter(modelID: "qwen/qwen3.6-27b"))
        let options = try? SegmentationOptions.loadBundled()
        eq("T4 Gemini windows are the Gemini key",
           SettingsTraining.segmentationWays(.windows(.gemini), routes: SegmentationRoutes(), options: options), [.key("gemini")])
        eq("T4 Claude windows by plan are the Claude plan",
           SettingsTraining.segmentationWays(.windows(.claude), routes: SegmentationRoutes(hasClaudeCLI: true), options: options),
           [.plan("claude")])
        eq("T4 Claude windows on a key are the Anthropic key",
           SettingsTraining.segmentationWays(.windows(.claude), routes: SegmentationRoutes(hasAnthropicKey: true), options: options),
           [.key("anthropic")])
        eq("T4 the 2B alone sends nothing",
           SettingsTraining.segmentationWays(.windows(.local), routes: SegmentationRoutes(), options: options), [.safe])
        eq("T4 the 2B with its Gemini partner",
           SettingsTraining.segmentationWays(.windows(.local), routes: SegmentationRoutes(localPartner: .gemini), options: options),
           [.safe, .key("gemini")])
        let geminiCLI = SettingsTraining.readingWay(provider: .gemini, modelID: "m", gateway: false, localAgent: .gemini)
        var allAnswered = none
        allAnswered.trainingOff = Set(SettingsTraining.answerableWays.map(\.way))
        check("T4 the Antigravity CLI warns whatever the answers",
              SettingsTraining.runWarning([(geminiCLI, "reading")], resources: allAnswered) != nil)
        let custom = SettingsTraining.readingWay(provider: .gemini, modelID: "m", gateway: true, gatewayKnown: false, localAgent: nil)
        check("T4 a gateway other than Stanford's warns",
              SettingsTraining.runWarning([(custom, "reading")], resources: allAnswered)?.contains("other than Stanford") == true)
        eq("T4 a refused page's second readers that may train",
           SettingsTraining.refusalFallbackWays(claudeByPlan: true, openRouterKey: true, mistralKey: true),
           [.plan("claude"), .openRouter(modelID: OCRRefusalFallback.keyedModels[1].id), .key("mistral")])
        eq("T4 none without a plan or those keys",
           SettingsTraining.refusalFallbackWays(claudeByPlan: false, openRouterKey: false, mistralKey: false), [])
        check("T4 the fallback's OpenRouter reader is pinned to Chutes, so it warns",
              SettingsTraining.runWarning([(.openRouter(modelID: OCRRefusalFallback.keyedModels[1].id), "x")],
                                          resources: allAnswered) != nil)
        eq("T4 no segmenter without windows",
           SettingsTraining.segmentationWays(.perPageReview, routes: SegmentationRoutes(), options: options), [])
    }

    private static func readingFrontierChecks(_ table: SettingsRouteTable) {
        var answers = SettingsAnswers()
        answers.pages = 2000
        answers.mix = ["typewritten": 50, "printed": 28, "handwritten": 16]
        let solver = SettingsSolver(table: table, pairs: nil, resources: .init(macMemoryGB: 64), answers: answers)
        let ids = ["apple-vision", ManagedOCRModel.qwen35_9B.benchmarkRouteID, ManagedOCRModel.lightOnOCR3_4B.benchmarkRouteID]
        let candidates = ids.compactMap { id -> SettingsSolver.Cand? in
            guard let row = table.stage("reading")?.route(id), let score = row.strict("overall") else { return nil }
            return solver.cand(row, stage: "reading", value: score, units: Double(answers.pages))
        }
        guard candidates.count == 3 else { check("R6 the measured readers exist", false); return }
        func plans(defaultShare: Double) -> [SettingsSolver.ReadingPlan] {
            solver.readingPlans(readers: candidates, defaults: candidates, defaultShare: defaultShare) { _, hours, visionShare in
                hours + candidates[0].hours * visionShare
            }
        }
        let all = plans(defaultShare: 0)
        let frontier = SettingsSolver.readingFrontier(all)
        let point = frontier.first {
            $0.byKind[.typewritten]?.id == ids[0] && $0.byKind[.printed]?.id == ids[1]
                && $0.byKind[.handwritten]?.id == ids[2]
        }
        check("R6 the measured Vision, Qwen and LightOn mix is on the zero-cost frontier",
              point.map { $0.accuracy > 92 && $0.accuracy < 93 && $0.hours > 7 && $0.hours < 9 && $0.usd == 0 } == true,
              "\(String(describing: point.map { ($0.accuracy, $0.hours) }))")
        check("R6 the zero-cost frontier is ordered from highest accuracy to fastest",
              zip(frontier, frontier.dropFirst()).allSatisfy { a, b in a.accuracy >= b.accuracy && a.hours > b.hours })
        let timingPoint = SettingsSolver.preferredReadingPlan(frontier, preference: .lessTime)
        check("R6 Less time chooses an intermediate point",
              timingPoint?.id != frontier.first?.id && timingPoint?.id != frontier.last?.id)
        let uncertain = plans(defaultShare: 1)
        check("R6 fully uncertain batches use the default for the entire batch",
              uncertain.count == 3 && uncertain.allSatisfy { $0.byKind.isEmpty && $0.hours == $0.fallback.hours
                  && $0.accuracy == $0.fallback.value })
        if let point {
            check("R6 a point exceeding the batch time is excluded",
                  !point.fits(.init(ceiling: 0, hours: point.hours - 0.1)))
        }
        let paid = SettingsSolver.ReadingPlan(fallback: candidates[0], byKind: [:], accuracy: 98, hours: 1,
                                             usd: 5, weeklyPoints: 0)
        let slow = SettingsSolver.ReadingPlan(fallback: candidates[2], byKind: [:], accuracy: 97, hours: 2,
                                             usd: 0, weeklyPoints: 0)
        let dominated = SettingsSolver.ReadingPlan(fallback: candidates[1], byKind: [:], accuracy: 96, hours: 3,
                                                  usd: 1, weeklyPoints: 0)
        let paidFrontier = SettingsSolver.readingFrontier([dominated, slow, paid])
        check("R6 the frontier retains cheaper points and removes a plan beaten on all three estimates",
              paidFrontier.map(\.id) == [paid.id, slow.id] && !paid.fits(.init(ceiling: 1, hours: 6)))
    }

    /// S-256 (W50.rc2-proc-s256-verify): on a synthetic table and pair matrix, route A leads B on its own answered
    /// pages while B leads A past the floor on the pages both answered. The leader is the route no other usable route
    /// beats past the floor on the pair matrix; the unpaired figure still ranks where no pair was measured.
    private static func pairedLeaderChecks() {
        func route(_ id: String, _ answered: Double, _ strict: Double, seconds: Int = 2) -> String {
            #"{"id":"\#(id)","name":"Synthetic \#(id)","family":"cluster","status":"measured","needs":{"cluster":true},"#
                + #""time":{"per_unit_s":\#(seconds)},"#
                + #""figures":{"overall":{"value":\#(answered),"strict":\#(strict)}}}"#
        }
        let tableJSON = #"{"version":1,"built":"synthetic","stages":[{"id":"reading","name":"Reading","unit":"page","#
            + #""choice":true,"kinds":["typewritten"],"routes":["#
            + [route("syn-a", 95.24, 93.24, seconds: 1), route("syn-b", 94.9, 93.6), route("syn-c", 93.7, 93.0)]
                .joined(separator: ",") + "]}]}"
        func matrix(_ delta: Double, under: Bool) -> String {
            #"{"pairs":[{"set":"owner96","group":"all","a":"syn-a","b":"syn-b","floor":0.5,"#
                + #""answered":{"n":93,"delta":\#(delta),"lo":\#(delta - 0.7),"hi":\#(delta + 0.6),"under_floor":\#(under)},"#
                + #""strict":{"n":96,"delta":\#(delta),"lo":\#(delta - 0.7),"hi":\#(delta + 0.6),"under_floor":\#(under)}}]}"#
        }
        guard let table = try? SettingsRouteTable.decode(Data(tableJSON.utf8)),
              let trailing = try? JSONDecoder().decode(OCRPairMatrix.self, from: Data(matrix(-0.75, under: false).utf8)),
              let tied = try? JSONDecoder().decode(OCRPairMatrix.self, from: Data(matrix(-0.3, under: true).utf8)) else {
            check("S-256 the synthetic table and pair matrix decode", false)
            return
        }
        var a = SettingsAnswers()
        a.mix = ["typewritten": 100]
        a.stagesToSolve = ["reading"]
        a.readingFallback = true
        let r = SettingsResources(macMemoryGB: 16, cluster: true)
        func solve(_ pairs: OCRPairMatrix?) -> SettingsSolution {
            SettingsSolver(table: table, pairs: pairs, resources: r, answers: a).solve()
        }
        let s = solve(trailing)
        eq("S-256 a route trailing another past the floor on the paired pages is not the leader",
           pick(s, "reading"), "syn-b")
        let p = s.pick("reading", "all")
        check("S-256 the reason names the paired gap the leader wins on",
              p?.reason.contains("syn-a") == true && p?.reason.contains("+0.75") == true, p?.reason ?? "nil")
        check("S-256 the trailing route is not listed as a better route",
              p?.better.contains { $0.id == "syn-a" } == false, "\(p?.better.map(\.id) ?? [])")
        eq("S-256 a pair under the floor leaves the unpaired leader", pick(solve(tied), "reading"), "syn-a")
        eq("S-256 no pair measured: the unpaired figure ranks", pick(solve(nil), "reading"), "syn-a")
        a.preference = .lessTime
        let fastest = solve(trailing).pick("reading", "all")
        eq("S-256 the time preference can pick the faster reader", fastest?.route?.id, "syn-a")
        check("S-256 the speed preference is explained against the paired leader",
              fastest?.reason.contains("syn-b") == true
                && fastest?.reason.contains("Less time") == true, fastest?.reason ?? "nil")

        // S-282: drive the S-256 fast-reader example, a true tie, and a faster-but-more-expensive option through
        // SettingsSheetModel (what SettingsAdvisorSheet renders).
        func advisorCard(table t: SettingsRouteTable, pairs p: OCRPairMatrix?, preference: SettingsPreference,
                         cluster: Bool = true, keys: [String] = []) -> (SettingsSolution, SettingsSheetModel.Card)? {
            var g = SettingsLayer(kind: .general, name: "General")
            let src = SettingsSource.setByUser(Date())
            _ = g.set(.staysOnMac, .bool(false), source: src)
            _ = g.set(.cluster, .bool(cluster), source: src)
            _ = g.set(.keys, .strings(keys), source: src)
            _ = g.set(.moneyHabit, .string(MoneyHabit.perBatch.rawValue), source: src)
            _ = g.set(.batchCeilingUSD, .double(100), source: src)
            _ = g.set(.preference, .string(preference.rawValue), source: src)
            _ = g.set(.mix, .numbers(["typewritten": 100]), source: src)
            let m = SettingsSheetModel(
                table: t, pairs: p,
                resolver: SettingsResolver(general: g, project: nil, collection: nil),
                macMemoryGB: 16, pages: 1000,
                running: .init(readingRouteID: nil, readingName: "Apple Vision", segmentation: .manual),
                claudeBilling: .unknown)
            guard let card = m.cards.first(where: { $0.id == "reading" }) else { return nil }
            return (m.solution, card)
        }
        if let (_, fastCard) = advisorCard(table: table, pairs: trailing, preference: .lessTime) {
            eq("S-282 Advisor fast-reader example selects syn-a", fastCard.routeID, "syn-a")
            check("S-282 Advisor fast-reader reason names the speed trade-off, not margin of error",
                  !fastCard.why.lowercased().contains("margin of error")
                    && fastCard.why.lowercased().contains("faster")
                    && fastCard.why.lowercased().contains("accuracy trade-off"),
                  fastCard.why)
        } else {
            check("S-282 Advisor fast-reader card builds", false)
        }

        // True tie under the 0.5-point floor (syn-fast trails syn-best by 0.3, under_floor: true, same cost, faster).
        func cloudRoute(_ id: String, _ answered: Double, _ strict: Double, usd: Double, seconds: Int) -> String {
            #"{"id":"\#(id)","name":"Synthetic \#(id)","family":"cloud","status":"measured","needs":{"key":["openrouter"]},"#
                + #""cost":{"usd_1000_list":\#(usd)},"time":{"per_unit_s":\#(seconds)},"#
                + #""figures":{"overall":{"value":\#(answered),"strict":\#(strict)}}}"#
        }
        let tieTableJSON = #"{"version":1,"built":"synthetic","stages":[{"id":"reading","name":"Reading","unit":"page","#
            + #""choice":true,"kinds":["typewritten"],"routes":["#
            + [cloudRoute("syn-best", 95.2, 94.0, usd: 1.0, seconds: 2),
               cloudRoute("syn-fast", 94.9, 93.7, usd: 1.0, seconds: 1)].joined(separator: ",") + "]}]}"
        let costlyFastTableJSON = #"{"version":1,"built":"synthetic","stages":[{"id":"reading","name":"Reading","unit":"page","#
            + #""choice":true,"kinds":["typewritten"],"routes":["#
            + [cloudRoute("syn-best", 95.2, 94.0, usd: 1.0, seconds: 2),
               cloudRoute("syn-fast", 94.45, 93.25, usd: 4.0, seconds: 1)].joined(separator: ",") + "]}]}"
        func pairJSON(_ delta: Double, under: Bool) -> String {
            #"{"pairs":[{"set":"owner96","group":"all","a":"syn-fast","b":"syn-best","floor":0.5,"#
                + #""answered":{"n":96,"delta":\#(delta),"lo":\#(delta - 0.5),"hi":\#(delta + 0.5),"under_floor":\#(under)},"#
                + #""strict":{"n":96,"delta":\#(delta),"lo":\#(delta - 0.5),"hi":\#(delta + 0.5),"under_floor":\#(under)}}]}"#
        }
        if let tieTable = try? SettingsRouteTable.decode(Data(tieTableJSON.utf8)),
           let costlyTable = try? SettingsRouteTable.decode(Data(costlyFastTableJSON.utf8)),
           let trueTiePairs = try? JSONDecoder().decode(OCRPairMatrix.self, from: Data(pairJSON(-0.3, under: true).utf8)),
           let speedGapPairs = try? JSONDecoder().decode(OCRPairMatrix.self, from: Data(pairJSON(-0.75, under: false).utf8)) {
            if let (_, tieCard) = advisorCard(table: tieTable, pairs: trueTiePairs, preference: .bestMeasured,
                                              cluster: false, keys: ["openrouter"]) {
                eq("S-282 true tie selects faster syn-fast", tieCard.routeID, "syn-fast")
                check("S-282 true tie still describes margin of error and faster",
                      tieCard.why.contains("within the measurements' margin of error") && tieCard.why.contains("faster"),
                      tieCard.why)
            } else {
                check("S-282 true tie card builds", false)
            }
            if let (sol, costlyCard) = advisorCard(table: costlyTable, pairs: speedGapPairs, preference: .lessTime,
                                                   cluster: false, keys: ["openrouter"]) {
                let solverReason = sol.pick("reading", "all")?.reason ?? ""
                eq("S-282 faster-but-more-expensive selects syn-fast under fastestWithinPoint", costlyCard.routeID, "syn-fast")
                check("S-282 solver does not call faster-but-more-expensive option cheaper",
                      !solverReason.lowercased().contains("cheaper")
                        && solverReason.lowercased().contains("faster")
                        && solverReason.contains("Less time"),
                      solverReason)
                check("S-282 Advisor does not call faster-but-more-expensive option cheaper or margin of error",
                      !costlyCard.why.lowercased().contains("cheaper")
                        && !costlyCard.why.lowercased().contains("margin of error")
                        && costlyCard.why.lowercased().contains("faster")
                        && costlyCard.why.lowercased().contains("accuracy trade-off"),
                      costlyCard.why)
            } else {
                check("S-282 faster-but-more-expensive card builds", false)
            }
            if let (sol, costlyTieCard) = advisorCard(table: costlyTable, pairs: trueTiePairs, preference: .lessTime,
                                                      cluster: false, keys: ["openrouter"]) {
                let solverReason = sol.pick("reading", "all")?.reason ?? ""
                eq("S-282 true tie with faster-but-more-expensive selects syn-fast under fastestWithinPoint",
                   costlyTieCard.routeID, "syn-fast")
                check("S-282 solver does not call faster-but-more-expensive tie cheaper",
                      !solverReason.lowercased().contains("cheaper") && solverReason.lowercased().contains("faster"),
                      solverReason)
                check("S-282 Advisor describes faster-but-more-expensive true tie as margin of error and faster, not cheaper",
                      !costlyTieCard.why.lowercased().contains("cheaper")
                        && costlyTieCard.why.contains("within the measurements' margin of error")
                        && costlyTieCard.why.lowercased().contains("faster"),
                      costlyTieCard.why)
            } else {
                check("S-282 faster-but-more-expensive tie card builds", false)
            }
        } else {
            check("S-282 synthetic tie/costly tables decode", false)
        }
    }

    private static func skip(_ name: String, _ why: String) { lines.append("SKIP \(name): \(why)") }

    /// A part's route id, or its flag ("flag: needs a download or a key"); `none` for no names.
    private static func pick(_ s: SettingsSolution, _ stage: String, _ part: String = "all") -> String {
        guard let p = s.pick(stage, part) else { return "missing" }
        if p.flag == "none" { return "none" }
        if let id = p.routeID, p.flag == nil { return id }
        return "flag: \(p.flag ?? "?")"
    }

    /// Every part's route id, for comparing two profiles that must pick alike.
    private static func picks(_ s: SettingsSolution) -> [String: String] {
        Dictionary(uniqueKeysWithValues: s.picks.map { ("\($0.stage)/\($0.part)", pick(s, $0.stage, $0.part)) })
    }

    static func run() {
        defer { finish() }
        let table: SettingsRouteTable
        do { table = try SettingsRouteTable.loadBundled() } catch {
            check("0 bundled settings-routes.json decodes", false, "\(error)")
            return
        }
        check("0 settings-routes.json fit to ship", table.problems().isEmpty, table.problems().joined(separator: "; "))
        guard let pairs = OCRPairMatrix.bundled else {
            check("0 bundled ocr-pair-matrix.json decodes", false)
            return
        }
        check("0 pair matrix holds the reading pairs (\(pairs.pairs.count))", pairs.pairs.count > 1000)
        if let g = pairs.gap("owner96", "all", "qwen3.8-flash", "qwen3.6-27b", score: "answered") {
            check("0 a pair reads either way round", g.citation.hasPrefix("−0.07 [−1.61, +1.64], n 91"), g.citation)
        } else {
            check("0 the C pair is in the matrix", false)
        }

        func solve(_ name: String, _ r: SettingsResources, _ a: SettingsAnswers = SettingsAnswers()) -> SettingsSolution {
            let s = SettingsSolver(table: table, pairs: pairs, resources: r, answers: a).solve()
            solved.append((name, s))
            return s
        }
        func mac(_ gb: Double, downloads: Bool = true) -> SettingsResources {
            SettingsResources(macMemoryGB: gb, downloadsAllowed: downloads)
        }
        var noNames = SettingsAnswers()
        noNames.priorities = [.reading, .findingDocuments, .dates]

        // The Advisor's Best accuracy, $0, 40-hour choice on a Mac that can run the bundled table's local readers.
        var freeBest = SettingsAnswers()
        freeBest.mix = ["typewritten": 60, "printed": 40]
        freeBest.ceilingUSD = 0
        freeBest.hours = 40
        freeBest.preference = .bestMeasured
        var withKey = mac(16)
        withKey.keys = ["gemini"]
        let freeBestPick = solve("free-best-accuracy", withKey, freeBest)
        for kind in ["all", "typewritten", "printed"] {
            eq("Best accuracy at $0 and 40 hours: \(kind)", pick(freeBestPick, "reading", kind), "qwen3.5-9b-mlx4")
        }
        check("Best accuracy at $0 stays within both limits", freeBestPick.usd == 0 && freeBestPick.hours <= freeBest.hours)
        freeBest.hours = 1
        let freeRush = solve("free-rush", mac(16), freeBest)
        eq("Best accuracy at $0 and one hour picks the reader that fits", pick(freeRush, "reading"), "apple-vision")
        check("Best accuracy at $0 and one hour reports the slower model's time limit",
              freeRush.pick("reading", "all")?.better.contains {
                  $0.id == "qwen3.5-9b-mlx4" && $0.isLimit && $0.reason.contains("hours")
              } == true)

        // B1. 16 GB, no key, no plan, no cluster, downloads allowed. LightOnOCR fits the 8-hour limit.
        let b1 = solve("B1", mac(16))
        eq("B1 reading typewritten: LightOnOCR-3 4B", pick(b1, "reading", "typewritten"), "lightonocr-3-4b-mlx8")
        eq("B1 reading printed: LightOnOCR-3 4B", pick(b1, "reading", "printed"), "lightonocr-3-4b-mlx8")
        eq("B1 reading handwritten: LightOnOCR-3 4B offered as a download", pick(b1, "reading", "handwritten"),
           "lightonocr-3-4b-mlx8")
        eq("B1 downloads declined: handwriting flagged, never read at 60",
           pick(solve("B1-nodl", mac(16, downloads: false)), "reading", "handwritten"), "flag: needs a download or a key")
        // Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 3): the app's table holds only the rows the Processor runs, so the
        // free cascade, which waits for a Mac escalation stage OCRCascade does not have, is a bench row.
        check("B1 the free cascade is not in the app's table until a Mac escalation stage is built",
              table.stage("reading")?.route("casc-free-fail") == nil)
        skip("B1 cascade casc-free-fail", "pending a Mac escalation stage and the cascade rows' Mac memory per tier (note 10 §8)")
        skip("B1 layout regions on newspapers only", "a rule, not a pick: the sheet's rules tab (W46.settings-sheet)")
        eq("B1 segmentation: manual fits in the time left after reading", pick(b1, "segmentation"), "manual")
        // The Vision 2B chooser is a bench route the app does not run (W49.proc-pipeline-prune-ok 3): Vision's rules.
        check("B1 dating: the Vision 2B chooser is not in the app's table",
              table.stage("dating")?.route("vision-2b-chooser-t3") == nil)
        eq("B1 dating step 1: Vision rules, the route the app runs", pick(b1, "dating", "step 1"), "vision-rules-t3")
        eq("B1 dating step 4: Vision rules", pick(b1, "dating", "step 4"), "vision-rules-t3")
        eq("B1 dating step 2: no image pass (the 8B's quotes add no year, W46.date-route-pipeline-8b)",
           pick(b1, "dating", "step 2"), "flag: no image pass; the document goes on to step 4")
        eq("B1 names ranked: typed correspondence the 8B", pick(b1, "entities", "correspondence-typed"), "qwen3-vl-8b-mac")
        eq("B1 names ranked: none on handwriting from Vision text", pick(b1, "entities", "correspondence-handwritten"), "none")
        eq("B1 names: none on non-correspondence", pick(b1, "entities", "non-correspondence"), "none")
        eq("B1 names not ranked: nothing on the Mac", pick(solve("B1-nonames", mac(16), noNames), "entities",
                                                          "correspondence-typed"), "none")
        // Placement is a rule stage, so the hand route is not a pick; its memory fit is the solver's rule all the same
        // (W46.place-hands-cost: 8.51 GB measured, plus the headroom).
        if let hand = table.stage("placement")?.routes.first(where: { $0.id == "hand-blla-ctc" }) {
            let fit = { (gb: Double) in
                SettingsSolver(table: table, pairs: pairs, resources: mac(gb), answers: SettingsAnswers())
                    .blockers(hand, stage: "placement")
            }
            check("B1 hand placement fits 16 GB", fit(16).isEmpty, fit(16).joined(separator: "; "))
            check("B3 hand placement does not fit 8 GB", fit(8).contains { $0.hasPrefix("needs about 14 GB of memory") },
                  fit(8).joined(separator: "; "))
        } else {
            check("B1 the placement stage has hand-blla-ctc", false)
        }
        check("B1 kit: no row", b1.afterTraining.isEmpty)

        // B2. 32 and 64 GB pick as B1: no 27B-class Mac row exists to borrow cluster figures for.
        eq("B2 32 GB picks as B1", picks(solve("B2-32", mac(32))), picks(b1))
        eq("B2 64 GB picks as B1", picks(solve("B2-64", mac(64))), picks(b1))
        skip("B2 a 27B-class reader on a Mac", "pending W46.ocr-mac-27b, W46.date-mac-27b, W46.ent-local-shipped-prompt")

        // B3 (and router case G1). 8 GB: every stage has a free pick or manual.
        let b3 = solve("B3", mac(8))
        eq("B3 reading typewritten: Vision", pick(b3, "reading", "typewritten"), "apple-vision")
        eq("B3 reading handwritten: flagged, no download fits", pick(b3, "reading", "handwritten"),
           "flag: needs a download or a key")
        eq("B3 segmentation: manual", pick(b3, "segmentation"), "manual")
        eq("B3 dating: Vision rules", pick(b3, "dating", "step 1"), "vision-rules-t3")
        eq("B3 names: none", pick(b3, "entities", "correspondence-typed"), "none")
        check("G1 no card empty", b3.picks.allSatisfy { !$0.reason.isEmpty })

        // B4 (and G2). B1 with a Gemini key and "this batch stays on the Mac".
        var onMac = SettingsAnswers()
        onMac.staysOnMac = true
        var gemMac = mac(16)
        gemMac.keys = ["gemini"]
        let b4 = solve("B4", gemMac, onMac)
        eq("B4 picks as B1", picks(b4), picks(b1))
        check("G2 the Gemini reader is hollow: stays on the Mac",
              b4.blockers("reading", "gemini3.8-flash").contains("this batch stays on the Mac"),
              b4.blockers("reading", "gemini3.8-flash").joined(separator: "; "))
        check("G2 the Gemini segmenter is hollow: stays on the Mac",
              b4.blockers("segmentation", "gemini3.8-flash").contains("this batch stays on the Mac"))
        check("G2 the Claude plan row is hollow: stays on the Mac",
              b4.blockers("segmentation", "claude-sonnet5.5").contains("this batch stays on the Mac"))

        // A. A skipped interview is "Free, on this Mac", whatever keys are found.
        let a = solve("A", gemMac, SettingsAnswers.skippedInterview)
        eq("A reading as B1", pick(a, "reading", "handwritten"), pick(b1, "reading", "handwritten"))
        eq("A segmentation as B1", pick(a, "segmentation"), pick(b1, "segmentation"))
        eq("A dating as B1", pick(a, "dating", "step 1"), pick(b1, "dating", "step 1"))
        eq("A no names on the Mac until ranked", pick(a, "entities", "correspondence-typed"), "none")
        check("A detected key listed hollow, nothing spent", a.usd == 0
              && a.blockers("reading", "gemini3.8-flash").contains("this batch stays on the Mac"))

        // T. W46.training-optout: "my pages must not train a provider's models" hides every route whose way in may
        // train (a Gemini or Mistral key's free tier, a personal plan, an OpenRouter upstream that trains or is not
        // pinned) and keeps the ones whose terms rule it out (the gateway, the paid APIs, DeepInfra, Alibaba, Z.ai).
        var noTrain = SettingsAnswers()
        noTrain.noTraining = true
        var many = mac(16)
        many.keys = ["gemini", "openrouter", "gateway"]
        many.plans = ["claude"]
        let t = solve("T", many, noTrain)
        let tFree = solve("T-off", many)
        func trains(_ s: SettingsSolution, _ stage: String, _ id: String) -> Bool {
            s.blockers(stage, id).contains { $0.hasPrefix(SettingsTraining.blockerPrefix) }
        }
        check("T a Gemini key's route is hidden (its free tier trains)", trains(t, "reading", "gemini3.8-flash"),
              t.blockers("reading", "gemini3.8-flash").joined(separator: "; "))
        check("T Qwen3.6 27B on Chutes is hidden", trains(t, "reading", "qwen3.6-27b"))
        // An OpenRouter model the app does not pin has no app route, so it is not in the app's table at all
        // (W49.proc-pipeline-prune-ok 3); every OpenRouter row left is one the app pins.
        check("T an OpenRouter model the app does not pin is not in the app's table",
              ["qwen3.5-397b", "mistral-large4", "gemma4-31b"].allSatisfy { table.stage("reading")?.route($0) == nil })
        check("T a cascade through Qwen3.6 27B on Chutes is hidden", trains(t, "reading", "casc-2-fail"))
        check("T the Claude plan's Sonnet row is hidden", trains(t, "segmentation", "claude-sonnet5.5"))
        check("T Qwen3-VL 235B on DeepInfra stays", !trains(t, "reading", "qwen3-vl-235b"))
        check("T Qwen3.8 Flash on Alibaba stays", !trains(t, "reading", "qwen3.8-flash"))
        check("T GLM-5.3 Flash on Z.ai stays", !trains(t, "segmentation", "glm5.3-flash"))
        check("T the gateway stays", !trains(t, "reading", "gemini3.7-flash-gw") && !trains(t, "dating", "gemini3.7-flash-image"))
        check("T Vision on this Mac stays", !trains(t, "reading", "apple-vision"))
        check("T no pick is a route that may train",
              t.picks.allSatisfy { p in p.route.map { !trains(t, p.stage, $0.id) } ?? true },
              t.picks.compactMap { p in p.route.flatMap { trains(t, p.stage, $0.id) ? "\(p.stage)/\($0.id)" : nil } }.joined(separator: ", "))
        check("T switched off, nothing is hidden for training",
              tFree.blocked.values.allSatisfy { $0.values.allSatisfy { !$0.contains { $0.hasPrefix(SettingsTraining.blockerPrefix) } } })
        var trOR = mac(16)
        trOR.keys = ["openrouter"]
        let tOR = solve("T-openrouter", trOR, noTrain)
        check("T Gemini through OpenRouter stays (Google's paid API)", !trains(tOR, "reading", "gemini3.8-flash"),
              tOR.blockers("reading", "gemini3.8-flash").joined(separator: "; "))
        check("T a cascade of Qwen3.8 Flash and Gemini, both through OpenRouter, stays", !trains(tOR, "reading", "casc-1-fail"),
              tOR.blockers("reading", "casc-1-fail").joined(separator: "; "))
        check("T no OpenRouter pick is a route that may train",
              tOR.picks.allSatisfy { p in p.route.map { !trains(tOR, p.stage, $0.id) } ?? true })
        check("T a names row is not pinned by the reading row of the same id", trains(tOR, "entities", "qwen3.6-27b"))
        var apiKey = mac(16)
        apiKey.keys = ["anthropic"]
        check("T Sonnet on an Anthropic API key stays", !trains(solve("T-anthropic", apiKey, noTrain), "segmentation", "claude-sonnet5.5"))

        // T2. W46.training-optout-run: a key the user says is billed and a plan whose training setting is off are
        // safe; a provider that may train whatever the account, and an unpinned row, stay hidden.
        var answered = many
        answered.trainingOff = [SettingsTraining.keyWay("gemini"), SettingsTraining.planWay("claude"),
                                SettingsTraining.keyWay("openrouter"), "openrouter:qwen/qwen3.6-27b"]
        let t2 = solve("T2", answered, noTrain)
        check("T2 a billed Gemini key's route stays", !trains(t2, "reading", "gemini3.8-flash"),
              t2.blockers("reading", "gemini3.8-flash").joined(separator: "; "))
        check("T2 the Claude plan with training off stays", !trains(t2, "segmentation", "claude-sonnet5.5"),
              t2.blockers("segmentation", "claude-sonnet5.5").joined(separator: "; "))
        check("T2 Chutes stays hidden whatever the answers", trains(t2, "reading", "qwen3.6-27b"))
        check("T2 no pick is a route that may train", t2.picks.allSatisfy { p in p.route.map { !trains(t2, p.stage, $0.id) } ?? true })
        var otherPlan = many
        otherPlan.trainingOff = [SettingsTraining.planWay("chatgpt")]
        check("T2 another plan's answer does not lift the Claude plan",
              trains(solve("T2-other", otherPlan, noTrain), "segmentation", "claude-sonnet5.5"))

        trainingRunChecks()
        pairedLeaderChecks()
        readingFrontierChecks(table)

        // C. An OpenRouter key, Gemini models not used. W41.app-openrouter-claude: Claude Sonnet 5.5 is reached through
        // OpenRouter now, and leads reading (96.48); left out below too, so C stays the open models' profile.
        var orClaude = mac(16)
        orClaude.keys = ["openrouter"]
        orClaude.excludedModelFamilies = ["gemini"]
        let cc = solve("C-claude", orClaude)
        eq("C with Claude: reading is Claude Sonnet 5.5 through OpenRouter", pick(cc, "reading"), "claude-sonnet5.5")
        eq("C with Claude: and runs on the OpenRouter key", cc.pick("reading", "all")?.route?.appRoute(keys: orClaude.keys),
           "openrouter|anthropic/claude-sonnet-5.5")
        var orKey = orClaude
        orKey.excludedModelFamilies = ["gemini", "claude"]
        let c = solve("C", orKey)
        // Since the 2026-12-06 truth rescore GPT-5.4 Mini leads Qwen3.8 Flash by +0.65 [−1.25, +2.70] (n 91) and Qwen3.6
        // 27B by +0.53 [−0.61, +1.92] (n 93), both past the 0.5 floor, so it is the pick outright (W46.settings-table-regen-drift).
        eq("C reading: GPT-5.4 Mini leads Qwen3.8 Flash and Qwen3.6 27B past the floor", pick(c, "reading"), "gpt5.4-mini")
        check("C reading leads outright, no tie to cite", c.pick("reading", "all")?.gap == nil,
              c.pick("reading", "all")?.gap?.citation ?? "no pair")
        eq("C its refusals go on to Qwen3.6 27B", c.pick("reading", "all")?.fallbackRouteID, "qwen3.6-27b")
        var strict = SettingsAnswers()
        strict.readingFallback = false
        // Since the 2026-12-06 truth rescore GPT-5.4 Mini leads on strict; Qwen3.6 27B ties it under the floor (−0.43
        // [−3.47, +2.71], n 95) and is cheaper; Qwen3-VL 235B, cheaper still, trails GPT-5.4 Mini past the floor (−0.84
        // [−3.28, +2.00], n 95), so the rule picks the 27B (W46.settings-table-regen-drift).
        let cs = solve("C-strict", orKey, strict)
        eq("C no fallback (strict): Qwen3.6 27B ties GPT-5.4 Mini and is cheaper", pick(cs, "reading"), "qwen3.6-27b")
        check("C strict cites its pair", cs.pick("reading", "all")?.gap?.citation == "−0.43 [−3.47, +2.71], n 95, owner96/all/strict",
              cs.pick("reading", "all")?.gap?.citation ?? "no pair")
        eq("C handwritten: Qwen3.6 27B (Mistral Large 4 ties, dearer)", pick(c, "reading", "handwritten"), "qwen3.6-27b")
        // Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 4): the 2.0-point floor decides. GLM's figure is the mean of its
        // four matched c3 runs (owner, 2026-12-10, W46.p22-glm-settings-figure-owner-ok): 85.2 against the 2B's 82.8,
        // +2.46 [−4.23, +9.21] paired, over the floor, so no tie, though the interval holds 0.
        eq("C segmentation on 16 GB: GLM-5.3 Flash, over the 2B by more than the 2-point floor", pick(c, "segmentation"),
           "glm5.3-flash")
        var or8 = orKey
        or8.macMemoryGB = 8
        let c8 = solve("C-8", or8)
        eq("C segmentation, the 2B out: GLM-5.3 Flash", pick(c8, "segmentation"), "glm5.3-flash")
        eq("C names, the Mac's 8B out: Qwen3.6 27B", pick(c8, "entities", "correspondence-typed"), "qwen3.6-27b")
        eq("C names on handwriting: Qwen3.6 27B", pick(c8, "entities", "correspondence-handwritten"), "qwen3.6-27b")
        skip("C dating", "pending W46.date-route-pipeline (no trace row an OpenRouter-only key reaches)")
        // A key whose routes cost more than the ceiling: Vision for typed and printed, and handwriting flagged, never
        // read by Vision (owner call 4).
        var zero = SettingsAnswers()
        zero.ceilingUSD = 0
        var gemNoDL = mac(16, downloads: false)
        gemNoDL.keys = ["gemini"]
        let z = solve("key-zero-ceiling", gemNoDL, zero)
        eq("A key at a $0 ceiling: typed pages Vision", pick(z, "reading", "typewritten"), "apple-vision")
        eq("A key at a $0 ceiling: handwriting flagged, not Vision", pick(z, "reading", "handwritten"),
           "flag: needs a download or a key")
        // Cascades the shipped cascade cannot run (a kind or disagreement trigger) are never picked.
        var orAll = mac(16)
        orAll.keys = ["openrouter"]
        let cn = solve("C-strict-gemini", orAll, strict)
        check("An unbuilt cascade is not picked", !["casc-2-vision-hands", "casc-disagree-0.5"].contains(pick(cn, "reading")),
              pick(cn, "reading"))
        check("An unbuilt cascade is not in the app's table (W49.proc-pipeline-prune-ok 3)",
              ["casc-2-vision-hands", "casc-disagree-0.5"].allSatisfy { table.stage("reading")?.route($0) == nil })

        // G6. A kind with no figure for the chosen route: forms on an OpenRouter-only key.
        var forms = SettingsAnswers()
        forms.mix["forms"] = 10
        let g6 = solve("G6", orKey, forms)
        eq("G6 forms: no figure, read by the batch's reader", pick(g6, "reading", "L4"), "flag: no figure")
        eq("G6 forms keep the overall reader", g6.pick("reading", "L4")?.routeID, g6.pick("reading", "all")?.routeID)
        check("G6 the figure is never borrowed", g6.pick("reading", "L4")?.figure == nil)

        // D1. A Gemini key.
        var gem = mac(16)
        gem.keys = ["gemini"]
        let d1 = solve("D1", gem)
        // Since the 2026-12-06 truth rescore Gemini 3.8 Flash leads Gemini 3.1 Pro (+0.25 [−0.58, +1.04], n 93): no tie to cite.
        eq("D1 reading: Gemini 3.8 Flash leads Gemini 3.1 Pro", pick(d1, "reading"), "gemini3.8-flash")
        check("D1 reading leads outright, no tie to cite", d1.pick("reading", "all")?.gap == nil,
              d1.pick("reading", "all")?.gap?.citation ?? "no pair")
        eq("D1 handwritten: Gemini 3.8 Flash", pick(d1, "reading", "handwritten"), "gemini3.8-flash")
        check("D1 no cascade beats Gemini 3.8 Flash", !pick(d1, "reading").hasPrefix("casc-"))
        // Text alone is 4.9 points ahead of the Mac 2B on c3, +4.9 [-0.6, +10.9] paired (seg-pair-ties.md): over the
        // 2-point floor, no tie.
        eq("D1 segmentation: Gemini text beats the Mac 2B on the paired comparison", pick(d1, "segmentation"),
           "gemini3.8-flash-text")
        // GLM's four-run c3 mean, 277 of 325 exact, against text alone's 285: −2.46 [−7.96, +2.72] paired, over the
        // 2-point floor, so text alone wins (owner, 2026-12-10, W46.p22-glm-settings-figure-owner-ok: the mean; on the
        // first run alone GLM tied at 286 and won on cost).
        var gemOR = mac(16)
        gemOR.keys = ["gemini", "openrouter"]
        eq("D1 Gemini and OpenRouter keys: Gemini text leads GLM's mean beyond the floor",
           pick(solve("D1-openrouter", gemOR), "segmentation"), "gemini3.8-flash-text")
        var gem8 = mac(8)
        gem8.keys = ["gemini"]
        let d1s = solve("D1-8GB", gem8)
        // W46.seg-text-tier-default (owner, 2026-11-13): the text-only window ties the image window under the floor for
        // half the price, so the tie rule picks it; the image window is there for a user who chooses it.
        eq("D1 segmentation on an 8 GB Mac: Gemini 3.8 Flash on the text alone", pick(d1s, "segmentation"),
           "gemini3.8-flash-text")
        // On the corrected truth the text alone (87.7) is ahead of the image window (87.4), so it leads outright.
        check("D1 segmentation: the text alone is the best route the batch can use",
              d1s.pick("segmentation", "all")?.reason.contains("is the best route this batch can use") == true,
              d1s.pick("segmentation", "all")?.reason ?? "no pick")
        var imageChosen = SettingsAnswers()
        imageChosen.onlyRoutes["segmentation"] = ["gemini3.8-flash"]
        eq("D1 the image window runs when the user chooses it", pick(solve("D1-image", gem, imageChosen), "segmentation"),
           "gemini3.8-flash")
        eq("D1 names: the entity feature's own prompt", pick(d1, "entities", "correspondence-typed"),
           "gemini-entity-feature")
        check("D1 names: the tagging call's rows are history, not in the app's table",
              table.stage("entities")?.route("gemini-tagging-place") == nil)
        // W46.ent-feature-owner-calls: the cloud call too runs only when names are ranked (walkthrough 2026-11-13).
        let d1NoNames = solve("D1-nonames", gem, noNames)
        eq("D1 names not ranked: none on a cloud route too", pick(d1NoNames, "entities", "correspondence-typed"), "none")
        check("D1 names not ranked: the names call costs nothing",
              d1NoNames.picks.filter { $0.stage == "entities" }.allSatisfy { $0.usd == 0 })
        skip("D1 dating steps 2 and 4", "pending W46.date-route-pipeline (the 3.7 rows are the gateway's)")

        // D2 (and G3). A Gemini key, ceiling $1 for 1,000 pages, 24 hours (batch prices).
        var tight = SettingsAnswers()
        tight.ceilingUSD = 1
        tight.hours = 24
        let d2 = solve("D2", gem, tight)
        eq("D2 reading: Gemini 3.5 Flash-Lite, the best that fits", pick(d2, "reading"), "gemini3.5-flash-lite")
        let short = d2.pick("reading", "all")?.better.first { $0.id == "gemini3.8-flash" }
        check("G3 the card names Gemini 3.8 Flash and the $0.61 shortfall", short?.reason.contains("$0.61") == true,
              short?.reason ?? "not listed")
        check("D2 segmentation spends nothing", ["seg-qwen3.5-2b-8bit", "manual"].contains(pick(d2, "segmentation")),
              pick(d2, "segmentation"))
        // W50.rc-local-seg-gate: when localSegmenterPublished is false (live 1.0 default), the solver never picks
        // the unpublished 2B download and explains why.
        var unpublished = mac(18)
        unpublished.localSegmenterPublished = false
        let b1Gated = solve("B1-gated", unpublished)
        eq("W50.rc-local-seg-gate: gated local 2B steers key-less Mac to manual", pick(b1Gated, "segmentation"), "manual")
        check("W50.rc-local-seg-gate: blocker names unpublished weights",
              b1Gated.blockers("segmentation", "seg-qwen3.5-2b-8bit").contains("weights not published yet"),
              b1Gated.blockers("segmentation", "seg-qwen3.5-2b-8bit").joined(separator: "; "))
        check("G3 within the ceiling", d2.usd <= 1 + 1e-9, "\(d2.usd)")
        let segShort = d2.pick("segmentation", "all")?.better.first { $0.id == "gemini3.8-flash" }
        check("G3 segmentation at its list price: Gemini 3.8 Flash $3.61 against what is left",
              segShort.map { $0.reason.hasPrefix("raise the ceiling by $") } == true, segShort?.reason ?? "not listed")

        // D3. The Claude plan only.
        var claude = mac(16)
        claude.plans = ["claude"]
        let d3 = solve("D3", claude)
        // W41.app-claude-plan-reading: Claude Sonnet 5.5's reading row is read by the plan (the Local Agent backend), as
        // the bench read it, at no money.
        eq("D3 reading: Claude Sonnet 5.5 on the plan", pick(d3, "reading"), "claude-sonnet5.5")
        check("D3 the plan reaches the Claude reading row", d3.blockers("reading", "claude-sonnet5.5").isEmpty,
              d3.blockers("reading", "claude-sonnet5.5").joined(separator: "; "))
        let claudeRow = table.stage("reading")!.route("claude-sonnet5.5")!
        let d3Solver = SettingsSolver(table: table, pairs: nil, resources: claude, answers: SettingsAnswers())
        check("D3 the plan's reading is no money", d3Solver.usdPer1000(claudeRow, stage: "reading") == 0)
        // By key the same row is money: the cloud pilot's price, never the plan's nothing.
        var keyOnly = mac(16)
        keyOnly.keys = ["anthropic"]
        let keySolver = SettingsSolver(table: table, pairs: nil, resources: keyOnly, answers: SettingsAnswers())
        check("D3 by an Anthropic key the row is money", keySolver.usdPer1000(claudeRow, stage: "reading") > 0,
              "\(keySolver.usdPer1000(claudeRow, stage: "reading"))")
        eq("D3 segmentation: Claude Sonnet 5.5", pick(d3, "segmentation"), "claude-sonnet5.5")
        eq("D3 dating: no plan row, the Mac route", pick(d3, "dating", "step 1"), "vision-rules-t3")
        eq("D3 names: no plan row, the Mac route", pick(d3, "entities", "correspondence-typed"), "qwen3-vl-8b-mac")
        check("D3 no money", d3.usd == 0, "\(d3.usd)")

        // D4. The ChatGPT plan only, and both plans.
        var chatgpt = mac(16)
        chatgpt.plans = ["chatgpt"]
        let d4 = solve("D4", chatgpt)
        eq("D4 reading: no ChatGPT row, falls to B1", pick(d4, "reading", "typewritten"), pick(b1, "reading", "typewritten"))
        eq("D4 segmentation: ChatGPT", pick(d4, "segmentation"), "chatgpt-gpt6.2-sol")
        var both = mac(16)
        both.plans = ["claude", "chatgpt"]
        // The c3 mix's 92.3% leads Claude's 88.9% beyond the 2-point floor.
        eq("D4 both plans: segmentation mix leads Claude alone", pick(solve("D4-both", both), "segmentation"),
           "mix-claude-chatgpt")
        // GLM's four-run mean, 85.2%, trails GPT-6.2 Sol's 88.6% by 3.38 and Claude's 88.9% by 3.69, beyond the floor
        // (owner, 2026-12-10, W46.p22-glm-settings-figure-owner-ok); GPT-6.2 Sol ties Claude and costs less.
        var noGemini = mac(16)
        noGemini.keys = ["anthropic", "openai", "openrouter"]
        eq("D4 keys, no Gemini: segmentation GPT-6.2 Sol, GLM's mean behind beyond the floor",
           pick(solve("D4-keys", noGemini), "segmentation"), "chatgpt-gpt6.2-sol")

        // D5. A Claude plan and a Gemini key, lower cost.
        var d5r = claude
        d5r.keys = ["gemini"]
        var cheap = SettingsAnswers()
        cheap.preference = .lowerCost
        // Claude 88.9 versus text 87.7: +1.2 [-4.8, +7.9] paired, a tie.
        let d5 = solve("D5", d5r, cheap)
        eq("D5 segmentation: Claude ties Gemini text and costs no money", pick(d5, "segmentation"),
           "claude-sonnet5.5")
        // W41.app-claude-plan-reading: the plan's reading costs no money, so it is the lower cost.
        eq("D5 reading: Claude Sonnet 5.5 on the plan", pick(d5, "reading"), "claude-sonnet5.5")
        var capped = cheap
        capped.stagesToSolve = ["reading"]
        capped.onlyRoutes = ["reading": ["claude-sonnet5.5"]]
        capped.weeklyPlanLimit = 25
        d5r.claudeWeeklyPointsPerUSD = 1
        eq("Calibrated Claude estimate fits a 25% weekly budget", pick(solve("D5-weekly-25", d5r, capped), "reading"),
           "claude-sonnet5.5")
        capped.weeklyPlanLimit = 10
        eq("The same pages exceed a 10% weekly budget", pick(solve("D5-weekly-10", d5r, capped), "reading"),
           "flag: no reader")
        capped.weeklyPlanLimit = 0
        eq("A zero weekly budget excludes subscription usage", pick(solve("D5-weekly-zero", d5r, capped), "reading"),
           "flag: no reader")
        capped.weeklyPlanLimit = 25
        d5r.claudeWeeklyPointsPerUSD = nil
        eq("Uncalibrated 1,000 pages on the default low tier exceed a 25% weekly budget",
           pick(solve("D5-weekly-default-over", d5r, capped), "reading"), "flag: no reader")
        // S-316: weekly budget typed in Settings with no tier and no calibration must match the wizard's .low default.
        var s316Answers = capped
        s316Answers.pages = 100
        s316Answers.weeklyPlanLimit = 25
        s316Answers.subscriptionTier = nil
        let s316Solver = SettingsSolver(table: table, pairs: pairs, resources: d5r, answers: s316Answers)
        let s316Route = table.stage("reading")!.route("claude-sonnet5.5")!
        let s316Blockers = s316Solver.blockers(s316Route, stage: "reading")
        let s316SolverWeekly = s316Solver.weeklyPercent(s316Route, units: 100)
        let s316WizardWeekly = SetupReader.suggestion(
            table: table, resources: d5r, answers: s316Answers,
            profile: CollectionInterviewAnswers().writingProfile, available: [], localOnly: false, mode: .subscription, tool: .claude
        )?.weeklyPercent
        check("S-316 Settings weekly budget without tier does not block uncalibrated Claude plan",
              s316Blockers.isEmpty && s316Solver.access(s316Route).viaPlan
              && pick(solve("S-316-weekly-default-tier", d5r, s316Answers), "reading") == "claude-sonnet5.5",
              "blockers=\(s316Blockers) viaPlan=\(s316Solver.access(s316Route).viaPlan) solverWeekly=\(String(describing: s316SolverWeekly)) wizardWeekly=\(String(describing: s316WizardWeekly))")
        check("S-316 solver weekly estimate matches wizard default tier for uncalibrated Claude",
              s316SolverWeekly != nil && s316WizardWeekly != nil
              && abs((s316SolverWeekly ?? -1) - (s316WizardWeekly ?? -2)) < 0.001,
              "solver=\(String(describing: s316SolverWeekly)) wizard=\(String(describing: s316WizardWeekly))")
        let seg = table.stage("segmentation")!
        let g2 = seg.route("gemini3.8-flash")!, g1 = seg.route("claude-sonnet5.5")!   // the gateway row is bench-only now
        let text = seg.route("gemini3.8-flash-text")!, local = seg.route("seg-qwen3.5-2b-8bit")!
        let gpt = seg.route("chatgpt-gpt6.2-sol")!, glm = seg.route("glm5.3-flash")!, manual = seg.route("manual")!
        // Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 4): the tie is a paired gap under the 2.0-point practical
        // floor in test-box pages exact (seg-pair-ties.md). The paired interval is shown for context.
        let ranked = seg.routes.filter { $0.figure("test-boxes") != nil }
        check("segmentation every ranked pair is measured", ranked.allSatisfy { a in
            ranked.allSatisfy { b in a.id == b.id || seg.pair(a.id, b.id) != nil } }, "\(ranked.count) rows")
        for (name, a, b, tie) in [("text against the 2B", text, local, false), ("g2 against the 2B", g2, local, false),
                                  ("Claude against g2", g1, g2, true), ("ChatGPT against GLM", gpt, glm, false)] {
            let p = SettingsSolver.segmentationPair(seg, a, b), q = SettingsSolver.segmentationPair(seg, b, a)
            check("segmentation pair: \(name) \(tie ? "ties" : "differs")", p?.tie == tie, p?.citation ?? "not measured")
            check("segmentation pair read either way: \(name)", p != nil && q != nil && p!.tie == q!.tie
                  && abs(p!.delta + q!.delta) < 1e-9 && abs(p!.lo + q!.hi) < 1e-9 && abs(p!.hi + q!.lo) < 1e-9)
            check("segmentation pair ties exactly when its gap is under the 2-point floor: \(name)",
                  p.map { (abs($0.delta) < SettingsSolver.segmentationFloor) == $0.tie } == true)
            check("segmentation pair figures match the rows: \(name)", p.map {
                abs($0.delta - (a.figure("test-boxes")! - b.figure("test-boxes")!)) < 0.06 } == true, p?.citation ?? "")
        }
        check("segmentation a route with no test-boxes figure has no pair", SettingsSolver.segmentationPair(seg, manual, text) == nil)
        // The sheet reads the same rule: a gap under the 2-point floor ties, a measured tie at any gap.
        check("segmentation sheet: text against the 2B is no tie",
              !SettingsSheetModel.isTie(seg, text, local, gap: 8.3, answers: SettingsAnswers()))
        check("segmentation sheet: Claude against g2 ties", SettingsSheetModel.isTie(seg, g1, g2, gap: 1.54, answers: SettingsAnswers()))
        check("segmentation sheet: an unmeasured pair ties only under the 2-point floor",
              SettingsSheetModel.isTie(seg, manual, text, gap: 1.9, answers: SettingsAnswers())
              && !SettingsSheetModel.isTie(seg, manual, text, gap: 2.1, answers: cheap))
        var imagePair = SettingsAnswers()
        imagePair.onlyRoutes["segmentation"] = [g2.id, local.id]
        let imageTie = solve("D1-image-local", gem, imagePair)
        // Under the old 10.4-point floor the 2B tied g2 here; paired, g2 is 8.0 points ahead [2.4, 14.6].
        eq("D1 g2 against the 2B: g2 is ahead on the paired comparison", pick(imageTie, "segmentation"), g2.id)

        // E. A cluster (Sherlock), two GPUs a job, no key; nothing downloaded to the Mac.
        var cl = mac(16, downloads: false)
        cl.cluster = true
        cl.gpusPerJob = 2
        var ea = SettingsAnswers()
        ea.mix = ["typewritten": 50, "printed": 28, "handwritten": 16, "forms": 5, "newspapers": 5]
        ea.strata = Dictionary(uniqueKeysWithValues: ["N6", "L5", "L6", "L7", "L8", "N1", "N3", "N4"].map { ($0, 1.0) })
        let e = solve("E", cl, ea)
        eq("E reading: Qwen3.6 27B ties Qwen3.5 27B and is faster", pick(e, "reading"), "qwen3.6-27b-farmshare")
        check("E reading cites its pair", e.pick("reading", "all")?.gap?.citation == "−0.03 [−0.68, +0.51], n 95, owner96/all/answered",
              e.pick("reading", "all")?.gap?.citation ?? "no pair")
        eq("E handwritten: Infinity-Parser2-Pro, the L1-L3 leader", pick(e, "reading", "handwritten"),
           "infinity-parser2-pro-sherlock")
        eq("E newspapers: Qwen3.5 27B, the L9 leader", pick(e, "reading", "L9"), "qwen3.5-27b-farmshare")
        eq("E forms: Qwen3.5 27B, the L4 leader", pick(e, "reading", "L4"), "qwen3.5-27b-farmshare")
        // CHURRO-3B read N6 and led Xiaomi-OCR-0 by 13.3 points (W46.ocr-family-coverage, 2026-11-26).
        for s in ["L5", "L6", "L7", "L8", "N1", "N3", "N4", "N6"] {
            eq("E \(s): CHURRO 3B", pick(e, "reading", s), "churro-3b-farmshare")
        }
        // Owner, 2026-11-24 (W49.proc-pipeline-prune-ok 3): the app brings a cluster's reading in (the institutional
        // computing import) but runs no segmentation or dating there, so those rows are the bench's, and with nothing
        // downloaded to the Mac this profile segments by hand and dates by Vision's rules.
        check("E the cluster segmentation and dating rows are not in the app's table",
              ["seg-qwen3.5-2b-bf16-cluster", "seg-qwen3.5-4b-cluster", "qwen3.5-27b-teacher"]
                .allSatisfy { table.stage("segmentation")?.route($0) == nil }
                && ["qwen3.6-27b-trace-neigh-vision", "qwen3.6-27b-image", "qwen3.6-27b-route"]
                .allSatisfy { table.stage("dating")?.route($0) == nil })
        eq("E segmentation: by hand, nothing downloaded to the Mac", pick(e, "segmentation"), "manual")
        eq("E dating step 1: Vision rules", pick(e, "dating", "step 1"), "vision-rules-t3")
        eq("E dating step 4: Vision rules", pick(e, "dating", "step 4"), "vision-rules-t3")
        eq("E dating step 2: no image pass", pick(e, "dating", "step 2"), "flag: no image pass; the document goes on to step 4")
        eq("E names: Qwen3.6 27B", pick(e, "entities", "correspondence-typed"), "qwen3.6-27b")
        var clKey = cl
        clKey.keys = ["openrouter"]
        // W46.ent-local-shipped-prompt: the 27B is 0.66 on sender. W47.wh-ent-8k-apply: the feature at 8,000 characters
        // is 0.81 (ent-8k-paired.md), 0.15 ahead, outside the unpaired 0.05 tie rule, so a key buys the feature
        // ($4.39/1,000) over the free cluster. At 3,000 characters (0.69) the two tied and the cluster won on cost.
        for key in ["openrouter", "gemini"] {
            var keyed = clKey
            keyed.keys = [key]
            let ek = solve("E-\(key)", keyed, ea)
            if key == "gemini" {
                // The cluster 4B is a bench row (W49.proc-pipeline-prune-ok 3): text alone on the key.
                eq("E with a gemini key: segmentation Gemini 3.8 Flash on the text alone",
                   pick(ek, "segmentation"), "gemini3.8-flash-text")
            }
            check("E with a \(key) key: the entity feature is usable",
                  ek.blockers("entities", "gemini-entity-feature").isEmpty)
            for kind in ["correspondence-typed", "correspondence-handwritten"] {
                eq("E with a \(key) key: the feature leads the cluster on sender, so it is picked (\(kind))",
                   pick(ek, "entities", kind), "gemini-entity-feature")
            }
            let names = ek.pick("entities", "correspondence-typed")
            check("E with a \(key) key: the reason names the feature and its sender figure, not a tie",
                  names?.reason.contains("gemini-entity-feature") == true && names?.reason.contains("0.81") == true
                    && names?.reason.contains("ties") == false,
                  names?.reason ?? "missing")
            check("E with a \(key) key: names cost money", (names?.usd ?? 0) > 0, "\(names?.usd ?? -1)")
        }
        clKey.excludedModelFamilies = ["gemini"]
        let ek = solve("E-key-nogemini", clKey, ea)
        eq("E with an OpenRouter key, no Gemini: names on the cluster", pick(ek, "entities", "correspondence-typed"),
           "qwen3.6-27b")
        check("E with an OpenRouter key: the cluster costs no money", ek.pick("entities", "correspondence-typed")?.usd == 0,
              "\(ek.pick("entities", "correspondence-typed")?.usd ?? -1)")
        skip("E placement's hand line detector setting", "a rule stage: the sheet's rules tab (W46.settings-sheet)")
        var cl1 = cl
        cl1.gpusPerJob = 1
        check("E one GPU a job: Infinity-Parser2-Pro is hollow, needs 2 GPUs",
              solve("E-1gpu", cl1, ea).blockers("reading", "infinity-parser2-pro-sherlock").contains("needs 2 GPUs a job"))

        // F. The fine-tuning answer.
        var krakenOnly = SettingsAnswers()
        krakenOnly.onlyRoutes["reading"] = ["apple-vision", "ppocrv6-kraken-blla"]
        krakenOnly.fineTuning = .codingAgent
        let fk = solve("F-kraken", mac(16), krakenOnly)
        // The kraken reader is a bench row (W49.proc-pipeline-prune-ok 3), so a table restricted to it reads hands with nothing.
        eq("F hands restricted to kraken, which the app does not run: flagged", pick(fk, "reading", "handwritten"),
           "flag: needs a download or a key")
        // The handwriting fine-tune does not ship (owner, 2026-11-17; W46.kit-hands-retire): no reading row at all.
        eq("F coding agent on kraken: only the Mac LoRA, as not offered", fk.afterTraining.map(\.id), ["kit-seg-lora-mac"])
        var agent = SettingsAnswers()
        agent.fineTuning = .codingAgent
        let fa = solve("F-agent", mac(16), agent)
        let lora = fa.afterTraining.first { $0.id == "kit-seg-lora-mac" }
        check("F coding agent: the Mac LoRA shown as not offered", lora?.shown == true && lora?.selectable == false
              && lora?.reason.contains("not measured to fit") == true)
        check("F coding agent: no cluster rows", !fa.afterTraining.contains { $0.id == "seg-2b-lora-k200" })
        var onCluster = ea
        onCluster.fineTuning = .cluster
        let fc0 = solve("F-cluster", cl, onCluster)
        check("F on a cluster: the student hidden without tags",
              fc0.afterTraining.first { $0.id == "kit-seg-student-tags" }?.shown == false)
        check("F on a cluster: the continuation hidden under 200 gaps",
              fc0.afterTraining.first { $0.id == "seg-2b-lora-k200" }?.shown == false)
        onCluster.collectionHasTagsOrFolders = true
        onCluster.correctedGapsOneMaterial = 200
        let fc = solve("F-cluster-ready", cl, onCluster)
        for id in ["kit-seg-student-tags", "seg-2b-lora-k200"] {
            let p = fc.afterTraining.first { $0.id == id }
            check("F on a cluster: \(id) shown, not selectable before the Mac build", p?.shown == true
                  && p?.selectable == false && p?.reason == "needs the Mac build step", p?.reason ?? "missing")
        }
        onCluster.kitMacBuild = true
        check("F on a cluster: selectable past the gate", solve("F-cluster-built", cl, onCluster)
              .afterTraining.filter { ["kit-seg-student-tags", "seg-2b-lora-k200"].contains($0.id) }
              .allSatisfy(\.selectable))

        // G4. Hours nothing meets: 10,000 pages on a 16 GB Mac in one hour.
        var rush = SettingsAnswers()
        rush.pages = 10_000
        rush.hours = 1
        let g4 = solve("G4", mac(16), rush)
        check("G4 every stage has a pick", ["reading/all", "segmentation/all", "dating/step 1", "entities/correspondence-typed"]
              .allSatisfy { k in g4.picks.contains { "\($0.stage)/\($0.part)" == k } })
        eq("G4 segmentation falls to manual", pick(g4, "segmentation"), "manual")
        check("G4 says to relax the hours, and by how much", g4.relax.contains { $0.contains("more hours") },
              g4.relax.joined(separator: " | "))
        check("G4 the 2B's card names the hours",
              g4.pick("segmentation", "all")?.better.first { $0.id == "seg-qwen3.5-2b-8bit" }?.isLimit == true)

        // G5. A tie chain: judged against the best usable route only, never chained. Gemini 3.1 Flash-Lite minus Qwen3-VL
        // 235B is +0.19 and Qwen3-VL 235B minus Qwen3.5 9B +0.47, both under the 0.5 floor, but Gemini 3.1 Flash-Lite minus
        // Qwen3.5 9B is +0.90 (owner96/all/answered). Qwen3.5 397B, the former chain's head, is not in the app's table.
        var chain = SettingsAnswers()
        chain.onlyRoutes["reading"] = ["gemini3.1-flash-lite", "qwen3-vl-235b", "qwen3.5-9b"]
        var chainKeys = SettingsResources(macMemoryGB: 16)
        chainKeys.keys = ["gemini", "openrouter"]
        var orOnly = SettingsResources(macMemoryGB: 16)
        orOnly.keys = ["openrouter"]
        eq("G5 the tie chain picks Gemini 3.1 Flash-Lite, the best and the cheaper of its tie, never Qwen3.5 9B",
           pick(solve("G5", chainKeys, chain), "reading"), "gemini3.1-flash-lite")

        // G6. W47.wh-readers-lost (owner call 15): a lower-scoring reader is never the pick, with every key, plan and
        // a cluster, at any batch size; chosen on its card, it is what the stage reads with.
        let lowerIDs = Set(table.stage("reading")?.routes.filter(\.lowerScoring).map(\.id) ?? [])
        // W47.wh-readers-lost-vendors-read measured Azure and Textract on all 96; they are not offered, so they stay on the
        // bench and out of the app's table (W49.proc-pipeline-prune-ok 3), leaving sixteen of the eighteen.
        check("G6 the sixteen lower-scoring readers the app offers are rows",
              lowerIDs.count == 16 && lowerIDs.contains("apple-fm-27") && lowerIDs.contains("qwen3-vl-8b")
                && lowerIDs.contains("ppocrv6-medium-farmshare") && !lowerIDs.contains("azure-di-layout")
                && !lowerIDs.contains("textract-layout"), lowerIDs.sorted().joined(separator: ", "))
        var everything = SettingsResources(macMemoryGB: 128)
        everything.keys = ["gemini", "openrouter", "openai", "mistral", "anthropic", "gateway"]
        everything.plans = ["claude", "chatgpt"]
        everything.cluster = true
        everything.gpusPerJob = 4
        for pages in [10, 1000, 100_000] {
            var a = SettingsAnswers()
            a.pages = pages
            for (res, label) in [(everything, "everything"), (mac(16), "Mac 16 GB"), (mac(8), "Mac 8 GB")] {
                _ = solve("G6 \(label) \(pages)", res, a)
            }
        }
        let lowerPicks = solved.flatMap { name, s in
            s.picks.filter { $0.route?.lowerScoring == true }.map { "\(name) \($0.stage)/\($0.part) \($0.route!.id)" }
        }
        check("G6 no pick is a lower-scoring reader", lowerPicks.isEmpty, lowerPicks.prefix(5).joined(separator: " | "))
        var chosen = SettingsAnswers()
        chosen.onlyRoutes["reading"] = ["qwen3-vl-8b"]
        eq("G6 chosen on its card, Qwen3-VL 8B reads", pick(solve("G6 chosen", orOnly, chosen), "reading"), "qwen3-vl-8b")
        var chosenCluster = SettingsAnswers()
        chosenCluster.onlyRoutes["reading"] = ["glm-ocr-farmshare"]
        var cluster = SettingsResources(macMemoryGB: 16)
        cluster.cluster = true
        eq("G6 chosen on its card, a lower-scoring cluster reader reads", pick(solve("G6 chosen cluster", cluster, chosenCluster), "reading"),
           "glm-ocr-farmshare")

        var localNames = SettingsAnswers()
        localNames.lowConfidenceNames = true
        let b3Local = solve("B3-local-names", mac(8), localNames)
        eq("B3 Advanced opt-in: names run on this Mac", pick(b3Local, "entities", "correspondence-typed"), "nltagger")
        check("B3 Advanced opt-in: names cost zero and carry no projected accuracy",
              b3Local.pick("entities", "correspondence-typed").map { $0.usd == 0 && $0.figure == nil } == true)
        localNames.onlyRoutes["entities"] = ["none"]
        eq("B3 Advanced opt-in: No names still wins",
           pick(solve("B3-local-none", mac(8), localNames), "entities", "correspondence-typed"), "none")

        // Every pick explains itself in one sentence naming its evidence row.
        var unexplained: [String] = []
        for (name, s) in solved {
            for p in s.picks {
                let named = p.route.map { p.reason.contains("(\($0.id))") } ?? !p.reason.isEmpty
                let cites = p.gap.map { p.reason.contains($0.citation) } ?? true
                if !named || !cites || p.reason.isEmpty { unexplained.append("\(name) \(p.stage)/\(p.part): \(p.reason)") }
            }
        }
        check("H every pick names its evidence row", unexplained.isEmpty, unexplained.prefix(5).joined(separator: " | "))
        lines.append("--- the reasons, B1, C, D2 and E")
        for (name, s) in solved where ["B1", "C", "D2", "E"].contains(name) {
            for p in s.picks { lines.append("  \(name) \(p.stage)/\(p.part): \(p.reason)") }
        }
    }

    private static func finish() {
        lines.append(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["SETTINGS_SOLVER_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
    }
}

#endif
