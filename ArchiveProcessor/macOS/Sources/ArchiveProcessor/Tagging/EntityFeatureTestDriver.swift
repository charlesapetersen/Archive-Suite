#if DEBUG // a test driver, compiled out of Release
import Foundation
import NaturalLanguage
import ArchiveCore
import ProcessorCore

/// Headless, key-free ($0) self-test of the entity feature (W46.ent-feature), gated by `ENTITY_FEATURE_TEST=1`
/// (`scripts/test-entity-feature.sh`). No real network: every request goes to `NetworkSession.testTransport`, and the
/// driver stops before any call if that seam is not active. No Keychain read, no window, never the corpus: the end to
/// end part writes scratch PDFs and catalogue records under a temporary folder and removes it.
///
///   1. The evidence check on the cases shared with the bench (`segbench/fixtures/ent-evidence-cases.json`, path in
///      `ENTITY_FEATURE_CASES`; `test_ent_feature.py` runs the same cases through `ent_feature.evidence`).
///   2. Parsing a reply: a quoted, an inferred and a neighbour-lifted name, several recipients, "Unknown" dropped.
///   3. The run policy (owner call 11, the walkthrough of 2026-11-13 and the stage's rules).
///   4. Catalogue evidence and the tagging call's sender left out on
///      Apple Vision text (W46.ent-feature-owner-calls).
///   5. End to end through `performTaggingPhase`, a cloud route and a route on this Mac, on scratch outputs.
///   6. Live Capture (W46.ent-feature-live): through the real ingest → finalize path with the $0 OCR stand-in, the
///      sidecar's `entities` object, the names kept in the staging manifest, a rotation-review regeneration that
///      carries them with no second call, and no entity call with
///      "No names". Needs the scratch backup root (`ARCHIVEPROC_TEST_BACKUP_ROOT`) and refuses to run without it.
@MainActor
enum EntityFeatureTestDriver {
    nonisolated static let envKey = "ENTITY_FEATURE_TEST"
    private static var didRun = false
    private static var lines: [String] = []
    private static var failures = 0

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "PASS" : "FAIL"): \(name)\(ok || detail.isEmpty ? "" : " — \(detail)")")
        if !ok { failures += 1 }
    }

    /// Called from up to six concurrent requests, so every access holds the lock.
    private final class Wire: @unchecked Sendable {
        let lock = NSLock()
        var tagging = 0
        /// W49.proc-metadata-unified-apply: the one metadata call ("You are cataloguing one document"), which Process
        /// Files makes in place of the tagging and dating trace calls off this Mac's models; and the page images each
        /// one carried (none off the measured route).
        var unified = 0
        var unifiedImages: [Int] = []
        var entity: [String] = []
        /// Reply by a marker word in the document's text.
        var taggingReply: [String: String] = [:]
        var entityReply: [String: String] = [:]

        func reset() { lock.withLock { tagging = 0; unified = 0; unifiedImages = []; entity = [] } }

        /// Every document asked once by the one metadata call, text only (no page images off the measured route), and
        /// no separate tagging call.
        func oneTextCallEach(_ count: Int) -> Bool {
            lock.withLock { unified == count && unifiedImages.allSatisfy { $0 == 0 } && tagging == 0 }
        }
        var calls: String { lock.withLock { "unified \(unified) images \(unifiedImages) tagging \(tagging) entity \(entity)" } }
    }

    static func run() async {
        evidenceCases()
        parsing()
        policy()
        namesEstimate()
        catalogueEvidence()
        localRoles()
        await endToEnd()
        await liveCapture()
        lines.append(failures == 0 ? "ALL PASS" : "FAILURES \(failures)")
        let text = lines.joined(separator: "\n") + "\n"
        if let out = ProcessInfo.processInfo.environment["ENTITY_FEATURE_TEST_OUT"] {
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: 1. The evidence check

    private static func evidenceCases() {
        guard let path = ProcessInfo.processInfo.environment["ENTITY_FEATURE_CASES"],
              let data = FileManager.default.contents(atPath: path),
              let cases = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !cases.isEmpty else {
            check("1 the shared evidence cases load", false, "ENTITY_FEATURE_CASES")
            return
        }
        for c in cases {
            let id = c["id"] as? String ?? "?"
            let text = String(repeating: "x", count: c["pad"] as? Int ?? 0) + (c["text"] as? String ?? "")
            let cap = c["cap"] as? Int ?? EntityExtractor.textCap
            let got = EntityExtractor.evidence(quote: c["quote"] as? String, in: text, cap: cap)
            let want: EntityExtractor.Evidence = c["evidence"] as? String == "quoted"
                ? .quoted(distance: c["distance"] as? Int ?? -1) : .inferred(why: c["why"] as? String ?? "")
            check("1 \(id)", got == want, "got \(got) want \(want)")
        }
    }

    // MARK: 2. Parsing

    private static func parsing() {
        let text = "Dear Dr. Brown and Mrs. Black,\nThank you for your letter.\nYours, Alice Green\nBoston, Mass."
        let reply = """
        ```json
        {"sender": [{"name": "Robert White", "quote": "Robert White"}, {"name": "Alice Green", "quote": "Alice Green"}],
         "recipient": [{"name": "Charles Brown", "quote": "Dr. Brown"}, {"name": "Edith Black", "quote": null},
                       {"name": "Unknown", "quote": null}, {"name": "charles  brown", "quote": "Brown"}],
         "sending_place": "Boston, Massachusetts"}
        ```
        """
        guard let f = EntityExtractor.parse(reply, documentText: text) else {
            check("2 a fenced reply parses", false); return
        }
        check("2 a neighbour-lifted sender is written marked inferred",
              f.senders.first == .init(name: "Robert White", quote: "Robert White",
                                       evidence: .inferred(why: EntityExtractor.quoteNotInText)))
        check("2 a sender quoted from the text is read", f.senders.last?.evidence == .quoted(distance: 0)
              && f.senders.last?.confidence == "high")
        check("2 several recipients are kept apart, a repeat and \"Unknown\" dropped",
              f.recipients.map(\.name) == ["Charles Brown", "Edith Black"], "\(f.recipients.map(\.name))")
        check("2 a recipient with no quote is inferred, low",
              f.recipients.last?.evidence == .inferred(why: EntityExtractor.noQuote) && f.recipients.last?.confidence == "low")
        check("2 a bare string is a name with no quote",
              f.sendingPlaces == [.init(name: "Boston, Massachusetts", quote: nil,
                                        evidence: .inferred(why: EntityExtractor.noQuote))])
        check("2 a reply that is not a JSON object gives nil",
              EntityExtractor.parse("I could not find any names.", documentText: text) == nil
              && EntityExtractor.parse("[1, 2]", documentText: text) == nil)
        check("2 null and empty fields are empty",
              EntityExtractor.parse(#"{"sender": null, "recipient": [], "sending_place": [""]}"#, documentText: text)
              == EntityExtractor.Fields())
        let prompt = EntityExtractor.prompt(text: String(repeating: "a", count: 8100) + "TAIL")
        check("2 the prompt carries the first 8,000 characters only",
              prompt.contains(String(repeating: "a", count: 8000)) && !prompt.contains(String(repeating: "a", count: 8001))
              && !prompt.contains("TAIL") && !prompt.contains("Nearby documents"))
        let macPrompt = EntityExtractor.prompt(text: String(repeating: "a", count: 3100) + "TAIL",
                                               cap: EntityExtractor.macTextCap)
        check("2 a model on this Mac is sent the first 3,000 characters only",
              macPrompt.contains(String(repeating: "a", count: 3000))
              && !macPrompt.contains(String(repeating: "a", count: 3001)) && !macPrompt.contains("TAIL"))
        let local = GatewayConfig(baseURL: "http://127.0.0.1:8080/v1", modelID: "m", displayName: "m", localModel: true)
        let hosted = GatewayConfig(baseURL: "https://aiapi-prod.stanford.edu/v1", modelID: "m", displayName: "m")
        check("2 the window is 3,000 on an external local model and 8,000 on a hosted route",
              EntityExtractor.cap(gatewayConfig: local, textSource: .reader) == 3000
                && EntityExtractor.cap(gatewayConfig: hosted, textSource: .vision) == 8000
                && EntityExtractor.cap(gatewayConfig: nil, textSource: .reader) == 8000)
        var managed = local
        managed.baseURL = ManagedOCRModel.baseURL
        managed.modelID = ManagedOCRModel.qwen3VL8B.rawValue
        managed.managedModel = managed.modelID
        let wider = EntityExtractor.cap(gatewayConfig: managed, textSource: .reader)
        let vision = EntityExtractor.cap(gatewayConfig: managed, textSource: .vision)
        let lateSignature = String(repeating: "x", count: 4000) + "\nAlice Green"
        check("2 a late signature can be quoted on the managed 8B's model-text route",
              wider == 8000 && EntityExtractor.prompt(text: lateSignature, cap: wider).contains("Alice Green")
                && EntityExtractor.evidence(quote: "Alice Green", in: lateSignature, cap: wider) == .quoted(distance: 0))
        check("2 managed 8B on Vision text and other local models keep the shorter window",
              vision == 3000 && !EntityExtractor.prompt(text: lateSignature, cap: vision).contains("Alice Green")
                && EntityExtractor.cap(gatewayConfig: local, textSource: .reader) == 3000)
    }

    // MARK: 3. The run policy

    private static func policy() {
        typealias P = EntityRunPolicy
        func inputs(_ family: P.Family = .cloud, ranked: Bool = true, none: Bool = false, format: String? = "letter",
                    source: P.TextSource = .reader, kinds: [P.PageKind] = [.typedOrPrinted]) -> P.Inputs {
            P.Inputs(family: family, namesRanked: ranked, routeNone: none, format: format, textSource: source,
                     pageKinds: kinds, route: "r")
        }
        func runs(_ i: P.Inputs) -> P.Run? { if case .run(let r) = P.decide(i) { return r }; return nil }
        check("3 cloud: not run when names are not ranked (walkthrough 2026-11-13)", runs(inputs(ranked: false)) == nil)
        check("3 cloud: run when ranked, the sender kept from a model's reading",
              runs(inputs()).map { $0.senderWithheld == nil } == true)
        check("3 Mac: not run when names are not ranked", runs(inputs(.mac, ranked: false)) == nil)
        check("3 Mac: run when ranked, on typed pages", runs(inputs(.mac)) != nil)
        check("3 Mac: never on handwriting, even read by a model",
              runs(inputs(.mac, ranked: true, kinds: [.typedOrPrinted, .handwritten])) == nil)
        check("3 Mac: not on a page of unknown kind", runs(inputs(.mac, ranked: true, kinds: [.unknown])) == nil)
        check("3 Mac: not when the reader of a page is unknown",
              runs(inputs(.mac, ranked: true, source: .unknown)) == nil)
        check("3 cloud: a model's reading of handwriting is allowed",
              runs(inputs(source: .reader, kinds: [.handwritten])) != nil)
        check("3 Vision text on a handwritten page: never", runs(inputs(source: .vision, kinds: [.handwritten])) == nil)
        check("3 Vision text on an unclassified page: never", runs(inputs(source: .vision, kinds: [.unknown])) == nil)
        check("3 Vision text on typed pages: run, the sender withheld",
              runs(inputs(source: .vision))?.senderWithheld != nil
              && runs(inputs(.mac, ranked: true, source: .vision))?.senderWithheld != nil)
        check("3 unknown reader on a cloud route: as Vision text",
              runs(inputs(source: .unknown))?.senderWithheld != nil && runs(inputs(source: .unknown, kinds: [])) == nil)
        check("3 correspondence only: a report, a missing format",
              runs(inputs(format: "report")) == nil && runs(inputs(format: nil)) == nil
              && runs(inputs(format: " Memo ")) != nil && runs(inputs(format: "Telegram")) != nil)
        var local = inputs()
        local.lowConfidenceNames = true
        check("3 the local finder reads roles in model-read correspondence", runs(local)?.usesLocalFinder == true)
        local.textSource = .vision
        check("3 the local finder skips role-less Vision mentions", runs(local) == nil)
        local.textSource = .reader
        local.format = "report"
        check("3 the local finder skips role-less non-correspondence mentions", runs(local) == nil)
        check("3 a Local Agent plan: not run", runs(inputs(.plan, ranked: true)) == nil)
        check("3 the user's \"No names\": not run", runs(inputs(none: true)) == nil)
        check("3 the tagging call's sender: withheld on Vision text and an unknown reader, kept from a model's reading",
              P.withholdsTaggingSender(inputs(ranked: false, source: .vision))
              && P.withholdsTaggingSender(inputs(.plan, source: .unknown))
              && !P.withholdsTaggingSender(inputs(ranked: false, source: .reader)))
    }

    private static func namesEstimate() {
        var gateway = GatewayConfig(baseURL: "http://127.0.0.1/v1", modelID: "priced", displayName: "Priced",
                                    inputCostPer1M: 2, outputCostPer1M: 10)
        var settings: [SettingsKey: SettingsValue] = [.priorities: .strings([SettingsPriority.names.rawValue])]
        func share(mode: TaggingMode = .automatic, plan: Bool = false, vision: Bool = false) -> Double {
            EntityRunPolicy.estimatedCallShare(taggingMode: mode, gateway: gateway, usesLocalAgent: plan,
                                               usesVision: vision, setting: { settings[$0] })
        }
        func estimate(share: Double, readsCatalogueFacts: Bool = true, model: LLMModel? = nil) -> CostEstimate {
            CostEstimator.estimate(fileCount: 300, model: model ?? gateway.asLLMModel(), enableTagging: true,
                                   sendPreviousImage: false, contextCharCount: 0,
                                   readsCatalogueFacts: readsCatalogueFacts, namesCallShare: share)
        }
        let base = estimate(share: 0)
        let expected = 100 * (157.0 / 299) * 0.003268   // (1,134 in × $2 + 100 out × $10) per million
        let ranked = estimate(share: share())
        check("3 names estimate: one priced text call per expected correspondence document",
              abs(ranked.namesCost - expected) < 1e-9)
        check("3 names estimate: the same addition to standard and batch totals and retained after OCR adjustments",
              abs(ranked.totalStandard - base.totalStandard - expected) < 1e-9
              && abs(ranked.totalBatch - base.totalBatch - expected) < 1e-9
              && ranked.addingOCR(1).namesCost == ranked.namesCost)
        check("3 names estimate: zero when the run reads no names or fields (pre-read text)", estimate(share: share(), readsCatalogueFacts: false).namesCost == 0)
        check("3 names estimate: Auto date and subscription are zero", share(mode: .autoDate) == 0 && share(plan: true) == 0)
        check("3 names estimate: Vision supplies no page kind for the names policy", share(vision: true) == 0)
        let mistral = LLMModel.mistralModels[0]
        let mistralText = 100 * (157.0 / 299) * (1134 * 0.15 + 100 * 0.60) / 1_000_000
        check("3 names estimate: Mistral Small text prices are separate from Mistral OCR",
              abs(estimate(share: share(), model: mistral).namesCost - mistralText) < 1e-9)
        let vision = LLMProvider.appleVision.models.first!
        check("3 names estimate: transcription-only Vision is free", estimate(share: share(), model: vision).namesCost == 0)
        gateway.localModel = true
        check("3 names estimate: this Mac is free even with stored token prices", share() == 0)
        gateway.localModel = false
        gateway.inputCostPer1M = 0
        gateway.outputCostPer1M = 0
        check("3 names estimate: zero-price text routes are free", estimate(share: share()).namesCost == 0)
        settings[.override(stage: "entities", part: "correspondence-handwritten")] = .string("none")
        check("3 names estimate: a per-part override excludes that part", share() == 141.0 / 299)
        settings[SettingsSheetModel.overrideKey("entities")] = .string("none")
        check("3 names estimate: No names excludes all correspondence", share() == 0)
        settings = [.priorities: .strings([SettingsPriority.dates.rawValue])]
        check("3 names estimate: unranked is zero", share() == 0)
    }

    // MARK: 4. Catalogue evidence

    private static func catalogueEvidence() {
        let run = EntityRunPolicy.Run(route: "Gemini · Gemini 3.8 Flash", textSource: .reader, senderWithheld: nil)
        let fields = EntityExtractor.Fields(
            senders: [.init(name: "Alice Green", quote: "Alice Green", evidence: .quoted(distance: 0))],
            recipients: [.init(name: "Charles Brown", quote: "Dr. Browm", evidence: .quoted(distance: 1)),
                         .init(name: "Edith Black", quote: "E. Black?", evidence: .inferred(why: EntityExtractor.quoteNotInText))],
            sendingPlaces: [])
        let tags = GeneratedTags(year: "1958", subjectTags: ["Harbours"], format: "letter", authorName: "A. Green",
                                 recipientName: "C. Brown", authorLocation: "Boston", recipientLocation: "Salem")
        let read = ProcessorCatalogueRecord.documentFields(tags: GeneratedTags(), type: nil, dateIsUserSet: false,
                                                           subjectsAreUserSet: false, dating: nil, itemFields: nil,
                                                           entities: .init(decision: run, outcome: .extracted(fields)))
        check("4 the catalogue names carry their evidence and route",
              read.senders?.value == ["Alice Green"] && read.senders?.evidence?.first?.source == "entity-quote"
              && read.senders?.evidence?.first?.quote == "Alice Green"
              && read.senders?.evidence?.first?.route == run.route
              && read.recipients?.value == ["Charles Brown", "Edith Black"]
              && read.recipients?.evidence?.last?.source == "entity-inference"
              && read.sendingPlaces == nil)
        let catalogueTags = EntityRunPolicy.catalogueTags(tags, withholdingSender: true)
        let stored = ProcessorCatalogueRecord.documentFields(tags: catalogueTags, type: nil, dateIsUserSet: false,
                                                             subjectsAreUserSet: false, dating: nil, itemFields: nil, entities: nil)
        check("4 Vision text: the catalogue keeps recipient and place and leaves the sender empty",
              stored.senders == nil && stored.recipients?.value == ["C. Brown"]
              && stored.sendingPlaces?.value == ["Boston"] && catalogueTags.allTags == tags.allTags)
    }

    private static func localRoles() {
        let text = "Boston, Massachusetts\r\nDear Jane Smith,\r\nHere is the news.\r\nSincerely,\r\nJohn K. Brown"
        let spans: [(NLTag, String)] = [(.placeName, "Boston"), (.placeName, "Massachusetts"),
                                        (.personalName, "Jane Smith"), (.personalName, "John"), (.personalName, "Brown")]
        let found = spans.compactMap { tag, quote in text.range(of: quote).map { LocalNameFinder.Span(tag: tag, range: $0) } }
        let fields = LocalNameFinder.fields(in: text, spans: found)
        let run = EntityRunPolicy.Run(route: "local", textSource: .reader, senderWithheld: nil, usesLocalFinder: true)
        let stored = ProcessorCatalogueRecord.documentFields(tags: GeneratedTags(), type: nil, dateIsUserSet: false,
                                                             subjectsAreUserSet: false, dating: nil, itemFields: nil,
                                                             entities: .init(decision: run, outcome: .extracted(fields)))
        let roles = [(stored.senders, "John K. Brown"), (stored.recipients, "Jane Smith"),
                     (stored.sendingPlaces, "Boston, Massachusetts")]
        check("4 local: each position rule keeps the exact OCR quote in the corresponding role", roles.allSatisfy {
            $0.0?.value == [$0.1] && $0.0?.evidence?.first?.quote == $0.1
                && $0.0?.evidence?.first?.source == "entity-quote"
        })
    }

    /// Every request answered by `wire`: the one metadata call, the tagging and the names prompt told apart by their
    /// first words, the document by the marker word nearest the start of the prompt (its own text comes first in all
    /// three).
    private static func install(_ wire: Wire) {
        NetworkSession.testTransport = { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let message = (body?["messages"] as? [[String: Any]])?.first?["content"]
            // A string, or (the one call on the measured route) the page images then the prompt text.
            let prompt = UnifiedMetadataStub.text(of: message) ?? ""
            // The document's own text comes first in every prompt; the neighbour context follows.
            let marker = ["DOCL", "DOCR", "DOCV", "DOCH", "DOCF"]
                .compactMap { m in prompt.range(of: m).map { (m, $0.lowerBound) } }
                .min { $0.1 < $1.1 }?.0 ?? ""
            let content: String = wire.lock.withLock {
                if UnifiedMetadataStub.isUnified(message) {
                    wire.unified += 1
                    let images = UnifiedMetadataStub.imageCount(message)
                    wire.unifiedImages.append(images)
                    // The names come from this reply only where the call read the page images (the measured route);
                    // elsewhere the dedicated names call below still answers them.
                    return UnifiedMetadataStub.compose(tagging: wire.taggingReply[marker] ?? "{}",
                                                       names: images > 0 ? wire.entityReply[marker] : nil)
                }
                if prompt.contains("You are a metadata tagging assistant") {
                    wire.tagging += 1
                    return wire.taggingReply[marker] ?? "{}"
                }
                if prompt.contains("You are extracting correspondence metadata") {
                    wire.entity.append(marker)
                    return wire.entityReply[marker] ?? "no"
                }
                return "unexpected"
            }
            let reply = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
            return (reply, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    // MARK: 5. End to end

    private static func endToEnd() async {
        let fm = FileManager.default
        check("5 seam dormant before install", !NetworkSession.testTransportIsActive)
        let wire = Wire()
        install(wire)
        defer { NetworkSession.testTransport = nil }
        guard NetworkSession.testTransportIsActive else {
            check("5 the injected transport is active", false, "stopping before any request")
            return
        }
        let tmp = fm.temporaryDirectory.appendingPathComponent("APEntityFeature-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        let letter = #"{"year": "1958", "format": "letter", "author_name": "Tagging Sender", "recipient_name": "Tagging Recipient", "author_location": "Tagging Place"}"#
        wire.taggingReply = ["DOCL": letter, "DOCV": letter, "DOCH": letter, "DOCF": letter,
                             "DOCR": #"{"year": "1960", "format": "report", "author_name": "Report Author"}"#]
        let names = #"{"sender": [{"name": "Alice Green", "quote": "Alice Green"}], "recipient": [{"name": "Charles Brown", "quote": "Dr. Brown"}, {"name": "Edith Black", "quote": null}], "sending_place": []}"#
        wire.entityReply = ["DOCL": names, "DOCV": names, "DOCH": names, "DOCF": "I cannot help with that."]

        // L: typed, read by Gemini · R: a report · V: typed, Apple Vision text · H: handwritten, Apple Vision text ·
        // F: typed, read by Gemini, an unusable entity reply.
        let docs: [(String, String, String)] = [("L", "typewritten", "Gemini"), ("R", "printed", "Gemini"),
                                                ("V", "typewritten", "Apple Vision"), ("H", "handwritten", "Apple Vision"),
                                                ("F", "typewritten", "Gemini")]
        func processor(gateway: GatewayConfig?, ranked: Bool, out: String,
                       noNames: Bool = false, lowConfidence: Bool = false) -> (OCRProcessor, [String: URL]) {
            let outDir = tmp.appendingPathComponent(out, isDirectory: true)
            try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
            let p = OCRProcessor()
            p.taggingMode = .automatic
            p.currentGateway = gateway
            let files = docs.map { tmp.appendingPathComponent("\(out)-\($0.0).jpg") }
            p.jobs = docs.enumerated().map { i, d in
                var job = OCRJob(sourceURL: files[i])
                job.result = OCRResult(text: "DOC\(d.0) Dear Dr. Brown,\nAlice Green met John Smith in New York City.\nYours, Alice Green.",
                                       classification: .documentStart, errorMessage: nil, errorCode: nil,
                                       pageReader: PageReaderRecord(kind: d.1, confidence: 0.9, reason: .kind,
                                                                    provider: d.2, model: "m"))
                job.classification = .documentStart
                job.status = .succeeded
                return job
            }
            var outputs: [String: URL] = [:]
            var map: [URL: URL] = [:]
            for (i, d) in docs.enumerated() {
                let pdf = outDir.appendingPathComponent("\(d.0).pdf")
                fm.createFile(atPath: pdf.path, contents: Data("%PDF-1.4\n%%EOF\n".utf8))
                outputs[d.0] = files[i]
                map[files[i]] = pdf
            }
            p.catalogueRun = try? ProcessorCatalogueRun.create(outputRoot: outDir, sources: files,
                journal: outDir.appendingPathComponent("catalogue-test.json"), preservationIntake: nil)
            p.outputURLMap = map
            p.rebuildSegments(files: files)
            p.activeResolvedSettings = ResolvedSettingsSnapshot(
                runID: UUID(), resolvedAt: Date(), collectionID: nil, projectID: nil, projectName: nil, macMemoryGB: 16,
                values: [SettingsKey.priorities.rawValue: ResolvedSetting(
                            value: .strings(ranked ? ["reading", "names"] : ["reading", "dates"])),
                         SettingsKey.lowConfidenceNames.rawValue: ResolvedSetting(value: .bool(lowConfidence)),
                         SettingsSheetModel.overrideKey("entities").rawValue: ResolvedSetting(
                            value: .string(noNames ? "none" : ""))])
            return (p, outputs)
        }
        func fields(_ p: OCRProcessor, _ source: URL?) -> ProcessorCatalogueRecord.DocumentFields? {
            source.flatMap { p.catalogueDocumentFields[$0] }
        }
        guard let route = OpenRouterRoute.catalog.first else { check("5 an OpenRouter route", false); return }

        // A cloud route on a direct key (no gateway, so not the measured route), names ranked: the one metadata call
        // (W49.proc-metadata-unified-apply) tags each document from its text alone, and the dedicated names call still
        // runs on the letters the policy allows, its `format` the one call's `kind`.
        let (cloud, cloudOut) = processor(gateway: nil, ranked: true, out: "cloud")
        check("5 five segments", cloud.segments.count == 5, "\(cloud.segments.count)")
        await cloud.performTaggingPhase(provider: .openrouter, model: route.model, apiKey: "test-key",
                                        outputDirectory: tmp)
        check("5 cloud: every document asked once by the one metadata call, text only, no separate tagging call",
              wire.oneTextCallEach(5), wire.calls)
        check("5 cloud: the dedicated entity call on the letters the policy allows (L, V, F), not the report or the hand",
              wire.entity.sorted() == ["DOCF", "DOCL", "DOCV"], "\(wire.entity)")
        let l = fields(cloud, cloudOut["L"])
        check("5 L: the catalogue holds the quoted sender, recipients and the names call's route",
              l?.senders?.value == ["Alice Green"] && l?.recipients?.value == ["Charles Brown", "Edith Black"]
              && l?.senders?.evidence?.first?.quote == "Alice Green"
              && l?.senders?.evidence?.first?.route == "OpenRouter · \(route.model.displayName)")
        check("5 R: the report author comes from the one call's sender",
              fields(cloud, cloudOut["R"])?.senders?.value == ["Report Author"])
        check("5 V: Vision text supplies recipients and no sender",
              fields(cloud, cloudOut["V"])?.senders == nil
              && fields(cloud, cloudOut["V"])?.recipients?.value == ["Charles Brown", "Edith Black"])
        check("5 H: Vision handwriting keeps the one call's recipient only",
              fields(cloud, cloudOut["H"])?.senders == nil
              && fields(cloud, cloudOut["H"])?.recipients?.value == ["Tagging Recipient"])
        // A direct key keeps the dedicated names call, so F's unusable reply to it is still the case under test.
        check("5 F: an unusable entity reply leaves the one call's sender",
              fields(cloud, cloudOut["F"])?.senders?.value == ["Tagging Sender"])

        // A cloud route, names not ranked: no entity call (walkthrough 2026-11-13); the one call's sender only where
        // a model read the text.
        wire.reset()
        let (unranked, unrankedOut) = processor(gateway: nil, ranked: false, out: "cloudunranked")
        await unranked.performTaggingPhase(provider: .openrouter, model: route.model, apiKey: "test-key",
                                           outputDirectory: tmp)
        check("5 cloud, names not ranked: one metadata call each, no entity call",
              wire.oneTextCallEach(5) && wire.entity.isEmpty, wire.calls)
        let ul = fields(unranked, unrankedOut["L"]), uv = fields(unranked, unrankedOut["V"])
        check("5 cloud, names not ranked: the model's sender is kept and Vision's is withheld",
              ul?.senders?.value == ["Tagging Sender"] && uv?.senders == nil
              && uv?.recipients?.value == ["Tagging Recipient"] && uv?.sendingPlaces?.value == ["Tagging Place"]
              && fields(unranked, unrankedOut["H"])?.senders == nil)

        // This Mac's model, names not ranked: no entity call at all; ranked: typed pages only. A model on this Mac keeps
        // the separate tagging call (W49.proc-metadata-unified-apply), so no one metadata call here.
        let local = GatewayConfig(baseURL: "http://127.0.0.1:1234/v1", modelID: "qwen3-vl-8b", displayName: "Qwen3-VL 8B",
                                  localModel: true)
        wire.reset()
        let (mac, macOut) = processor(gateway: local, ranked: false, out: "mac")
        await mac.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "",
                                      outputDirectory: tmp)
        check("5 Mac, names not ranked: tagged by the separate call, no one metadata call, no entity call",
              wire.tagging == 5 && wire.unified == 0 && wire.entity.isEmpty, wire.calls)
        check("5 Mac, names not ranked: the model's sender is kept and Vision's is withheld",
              fields(mac, macOut["L"])?.senders?.value == ["Tagging Sender"]
              && fields(mac, macOut["V"])?.senders == nil)
        wire.reset()
        let (macRanked, macRankedOut) = processor(gateway: local, ranked: true, out: "macranked")
        await macRanked.performTaggingPhase(provider: .gemini, model: route.model, apiKey: "",
                                            outputDirectory: tmp)
        check("5 Mac, names ranked: L, V and F, never the hand", wire.entity.sorted() == ["DOCF", "DOCL", "DOCV"],
              "\(wire.entity)")
        check("5 Mac, names ranked: the catalogue identifies the local model",
              fields(macRanked, macRankedOut["L"])?.senders?.evidence?.first?.route == "this Mac · Qwen3-VL 8B")

        // "No names" on the Names card (the sheet stores it for the whole stage): no entity call on any route.
        wire.reset()
        let (noNames, noNamesOut) = processor(gateway: nil, ranked: true, out: "nonames", noNames: true)
        await noNames.performTaggingPhase(provider: .openrouter, model: route.model, apiKey: "test-key",
                                          outputDirectory: tmp)
        check("5 No names: the one call's sender is kept without an entity call",
              wire.oneTextCallEach(5) && wire.entity.isEmpty
              && fields(noNames, noNamesOut["L"])?.senders?.value == ["Tagging Sender"])

        wire.reset()
        let (low, lowOut) = processor(gateway: nil, ranked: true, out: "low", lowConfidence: true)
        await low.performTaggingPhase(provider: .openrouter, model: route.model, apiKey: "test-key",
                                      outputDirectory: tmp)
        check("5 local opt-in sends no paid names call and keeps Vision’s one-call recipient",
              wire.oneTextCallEach(5) && wire.entity.isEmpty && fields(low, lowOut["H"])?.senders == nil
              && fields(low, lowOut["H"])?.recipients?.value == ["Tagging Recipient"])
        check("5 only PDFs and catalogue working state are written",
              low.outputURLMap.values.allSatisfy { !fm.fileExists(atPath:
                  $0.deletingPathExtension().appendingPathExtension("json").path) })
    }

    // MARK: 6. Live Capture

    private static func liveCapture() async {
        let fm = FileManager.default
        guard !(ProcessInfo.processInfo.environment["ARCHIVEPROC_TEST_BACKUP_ROOT"] ?? "").isEmpty else {
            check("6 Live Capture runs against a scratch backup root (never the operator's)", false)
            return
        }
        guard let route = OpenRouterRoute.catalog.first else { check("6 an OpenRouter route", false); return }
        let wire = Wire()
        install(wire)
        defer { NetworkSession.testTransport = nil; LiveCaptureProcessor._recoveryTestOCRStub = nil }
        guard NetworkSession.testTransportIsActive else {
            check("6 the injected transport is active", false, "stopping before any request")
            return
        }
        let tmp = fm.temporaryDirectory.appendingPathComponent("APEntityLive-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        let letter = #"{"year": "1958", "format": "letter", "author_name": "Tagging Sender", "recipient_name": "Tagging Recipient", "author_location": "Tagging Place"}"#
        wire.taggingReply = ["DOCL": letter, "DOCV": letter, "DOCH": letter, "DOCF": letter,
                             "DOCR": #"{"year": "1960", "format": "report", "author_name": "Report Author"}"#]
        let names = #"{"sender": [{"name": "Alice Green", "quote": "Alice Green"}], "recipient": [{"name": "Charles Brown", "quote": "Dr. Brown"}, {"name": "Edith Black", "quote": null}], "sending_place": []}"#
        wire.entityReply = ["DOCL": names, "DOCV": names, "DOCH": names, "DOCF": "I cannot help with that."]
        let docs: [(String, String, String)] = [("L", "typewritten", "Gemini"), ("R", "printed", "Gemini"),
                                                ("V", "typewritten", "Apple Vision"), ("H", "handwritten", "Apple Vision"),
                                                ("F", "typewritten", "Gemini")]

        func settle(_ cond: () -> Bool) async -> Bool {
            for _ in 0..<400 { if cond() { return true }; try? await Task.sleep(nanoseconds: 25_000_000) }
            return cond()
        }
        func config(_ out: String, mode: TaggingMode = .automatic) -> SessionProcessingConfig {
            SessionProcessingConfig(
                provider: .openrouter, model: route.model, thinkingLevel: .low, apiKey: "test-key",
                taggingMode: mode, rotationMode: .off, mergeDocuments: false,
                outputDirectory: tmp.appendingPathComponent(out, isDirectory: true),
                customOCRPrompt: "", imageScale: 1.0, tagVocabulary: [], gateway: nil,
                outputImageFile: false, pdfImageMB: 2.0, exportedImageMB: 3.0, textColumns: 1)
        }
        /// One live session: each document's one page ingested with its stand-in OCR result, resolved, and staged.
        func session(_ name: String,
                     settings: [String: ResolvedSetting] = [:], mode: TaggingMode = .automatic)
            async -> (CaptureSession, URL, SessionProcessingConfig) {
            let staging = tmp.appendingPathComponent("APStaging-\(name)", isDirectory: true)
            try? fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let cfg = config(name, mode: mode)
            let s = CaptureSession()
            s._recoveryTestBeginLive(config: cfg, stagingDir: staging)
            s.liveProcessor._entityTestSetSettings(settings)
            for (i, d) in docs.enumerated() {
                LiveCaptureProcessor._recoveryTestOCRStub = OCRResult(
                    text: "DOC\(d.0) Dear Dr. Brown,\nAlice Green met John Smith in New York City.\nYours, Alice Green.", classification: nil,
                    errorMessage: nil, errorCode: nil,
                    pageReader: PageReaderRecord(kind: d.1, confidence: 0.9, reason: .kind, provider: d.2, model: "m"))
                _ = s.ingest(jpeg: Data("synthetic page bytes".utf8), groupId: d.0, seq: i + 1, type: .document,
                             quality: nil, year: nil, month: nil, deviceName: "TestPhone")
            }
            LiveCaptureProcessor._recoveryTestOCRStub = nil
            for d in docs { s.liveProcessor.segmentResolved(groupId: d.0) }
            let all = await settle { s.liveProcessor.staged.count == docs.count }
            check("6 \(name): every document stages", all, "\(s.liveProcessor.staged.count)")
            return (s, staging, cfg)
        }
        func fields(_ s: CaptureSession, _ gid: String) -> [String: Any] {
            guard let data = s.liveProcessor.staged.first(where: { $0.groupId == gid })?.catalogueRecords?.first,
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let documents = record["documents"] as? [[String: Any]] else { return [:] }
            return documents.first?["fields"] as? [String: Any] ?? [:]
        }
        func namesInCatalogue(_ fields: [String: Any], _ role: String) -> [String]? {
            (fields[role] as? [String: Any])?["value"] as? [String]
        }

        let ranked = [SettingsKey.priorities.rawValue: ResolvedSetting(value: .strings(["reading", "names"]))]
        // A cloud route, names ranked: extracted on the letters the policy allows.
        let (cloud, cloudStaging, cloudConfig) = await session("live", settings: ranked)
        check("6 Live: every document asked once by the one metadata call, text only (a key route)",
              wire.oneTextCallEach(5), wire.calls)
        check("6 Live: the entity call on L, V and F, not the report or the hand",
              wire.entity.sorted() == ["DOCF", "DOCL", "DOCV"], "\(wire.entity)")
        let l = fields(cloud, "L")
        check("6 Live L: the catalogue has the reader's sender and recipients",
              namesInCatalogue(l, "senders") == ["Alice Green"] && namesInCatalogue(l, "recipients") == ["Charles Brown", "Edith Black"])
        check("6 Live R: the catalogue has the tagging reply's report author",
              namesInCatalogue(fields(cloud, "R"), "senders") == ["Report Author"])
        check("6 Live V and H: the catalogue withholds the sender from Vision text",
              namesInCatalogue(fields(cloud, "V"), "senders") == nil && namesInCatalogue(fields(cloud, "H"), "senders") == nil
              && namesInCatalogue(fields(cloud, "V"), "recipients") == ["Charles Brown", "Edith Black"]
              && namesInCatalogue(fields(cloud, "H"), "recipients") == ["Tagging Recipient"])
        check("6 Live F: the manifest records a failed entity reply",
              cloud.liveProcessor._entityTestRetainedEntities("F").map {
                  if case .failed = $0.outcome { return true }; return false
              } == true)

        // The staging manifest keeps the names, so a relaunch's rotation review regenerates them.
        let kept = cloud.liveProcessor._entityTestRetainedEntities("L")
        check("6 Live: the names are retained with the segment", kept.map {
            if case .extracted(let f) = $0.outcome { return f.senders.first?.name == "Alice Green" }; return false
        } == true)
        let reloaded = CaptureSession()
        reloaded.liveProcessor._recoveryTestLoadManifest(stagingDir: cloudStaging, config: cloudConfig)
        check("6 Live: the staging manifest round-trips them", kept != nil
              && reloaded.liveProcessor._entityTestRetainedEntities("L") == kept
              && reloaded.liveProcessor._entityTestRetainedEntities("R") == nil)

        // A rotation-review regeneration reuses the catalogue names and makes no second call.
        let calls = wire.lock.withLock { wire.entity.count }
        if let src = cloud.photos.first(where: { $0.groupId == "L" })?.url {
            cloud.liveProcessor.rotationReviewPages = [
                LiveCaptureProcessor.RotationReviewPage(groupId: "L", pageIndex: 0, order: 1, sourceURL: src,
                                                        rotationDegrees: 90)
            ]
            cloud.liveProcessor.applyRotationReviewAndFinalize()
            check("6 Live: the rotation change triggers a regeneration", cloud.liveProcessor.isFinalizing)
            let done = await settle { !cloud.liveProcessor.isFinalizing }
            check("6 Live: the regenerated catalogue carries the same names without another call",
                  done && namesInCatalogue(fields(cloud, "L"), "senders") == namesInCatalogue(l, "senders")
                  && namesInCatalogue(fields(cloud, "L"), "recipients") == namesInCatalogue(l, "recipients")
                  && wire.lock.withLock { wire.entity.count } == calls)
        } else {
            check("6 Live: L's source page is on disk", false)
        }

        // Names not ranked: no call (walkthrough 2026-11-13); the tagging call's sender only where a model read the
        // text, also after a manifest reload (it is kept in the retained catalogue tags).
        wire.reset()
        let (unranked, unrankedStaging, unrankedConfig) = await session("unranked")
        check("6 Live, names not ranked: one metadata call each, no entity call",
              wire.oneTextCallEach(5) && wire.entity.isEmpty, wire.calls)
        let ul = fields(unranked, "L"), uv = fields(unranked, "V")
        check("6 Live, names not ranked: only the model's sender is kept",
              namesInCatalogue(ul, "senders") == ["Tagging Sender"] && namesInCatalogue(uv, "senders") == nil
              && namesInCatalogue(uv, "recipients") == ["Tagging Recipient"] && namesInCatalogue(uv, "sendingPlaces") == ["Tagging Place"])
        let reloadedUnranked = CaptureSession()
        reloadedUnranked.liveProcessor._recoveryTestLoadManifest(stagingDir: unrankedStaging, config: unrankedConfig)
        check("6 Live, names not ranked: the retained catalogue tags carry no Vision-read sender",
              reloadedUnranked.liveProcessor._entityTestRetainedCatalogueTags("V")?.authorName == nil
              && reloadedUnranked.liveProcessor._entityTestRetainedCatalogueTags("V") != nil
              && reloadedUnranked.liveProcessor._entityTestRetainedCatalogueTags("L")?.authorName == "Tagging Sender")

        wire.reset()
        let (none, _, _) = await session("nonames", settings: ranked.merging([
            SettingsSheetModel.overrideKey("entities").rawValue: ResolvedSetting(value: .string("none"))]) { a, _ in a })
        check("6 Live, No names: the one call's sender is kept without an entity call",
              wire.oneTextCallEach(5) && wire.entity.isEmpty && namesInCatalogue(fields(none, "L"), "senders") == ["Tagging Sender"])

        let low = ranked.merging([SettingsKey.lowConfidenceNames.rawValue: ResolvedSetting(value: .bool(true))]) { a, _ in a }
        wire.reset()
        let (offline, staging, cfg) = await session("offline", settings: low, mode: .none)
        check("6 Live: OCR-only mode keeps no separate name list",
              offline.liveProcessor._entityTestRetainedEntities("H") == nil
              && namesInCatalogue(fields(offline, "H"), "senders") == nil
              && wire.tagging == 0 && wire.entity.isEmpty && wire.lock.withLock { wire.unified } == 0)
        let reloadedOffline = CaptureSession()
        reloadedOffline.liveProcessor._recoveryTestLoadManifest(stagingDir: staging, config: cfg)
        check("6 Live: an OCR-only manifest keeps no local names on reload",
              reloadedOffline.liveProcessor._entityTestRetainedEntities("H") == nil)
    }
}

#endif
