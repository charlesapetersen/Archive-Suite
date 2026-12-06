import Foundation
import ArchiveCore
import ProcessorCore

/// W46.date-route — the route's two calls and the sidecar's `dating` object.
extension DateRoute {
    static let policyKeys: [SettingsKey] = [.numericDatesDayFirst, .dateYearRange, .dateOldStyleDualYears]

    static func policySetting(_ values: [String: ResolvedSetting]?, overriding collection: SettingsLayer? = nil)
        -> ArchiveDatePolicy {
        func value(_ key: SettingsKey) -> SettingsValue? {
            collection?.entry(key)?.value ?? values?[key.rawValue]?.value
        }
        return ArchiveDatePolicy(
            yearRange: value(.dateYearRange)?.string.flatMap(ArchiveDatePolicy.parseYearRange),
            oldStyleDualYears: value(.dateOldStyleDualYears)?.bool ?? false,
            dayFirst: value(.numericDatesDayFirst)?.bool ?? false)
    }

    /// The collection's switch as `resolver` resolves it.
    static func dayFirstSetting(_ resolver: SettingsResolver) -> Bool {
        resolver.resolve(.numericDatesDayFirst).value.bool ?? false
    }

    /// The switch as a run's frozen settings hold it.
    static func dayFirstSetting(_ values: [String: ResolvedSetting]?) -> Bool {
        values?[SettingsKey.numericDatesDayFirst.rawValue]?.value.bool ?? false
    }

    /// Up to three documents either side of segment `i`, box and folder labels skipped (`date_route_pipeline.neighbours`).
    static func neighbours(of i: Int, in segments: [DocumentSegment], file: (DocumentSegment) -> String?) -> [Neighbour] {
        func isDoc(_ s: DocumentSegment) -> Bool { !s.isBox && !s.isFolder }
        let before = Array(stride(from: i - 1, through: 0, by: -1).lazy.filter { isDoc(segments[$0]) }.prefix(nearCount))
        let after = Array((i + 1..<max(i + 1, segments.count)).lazy.filter { isDoc(segments[$0]) }.prefix(nearCount))
        func text(_ s: DocumentSegment) -> String { s.texts.prefix(nearPages).joined(separator: "\n\n") }
        return before.enumerated().map { Neighbour(label: "P\($0.offset + 1)", dist: $0.offset + 1,
                                                   text: text(segments[$0.element]), file: file(segments[$0.element])) }
            + after.enumerated().map { Neighbour(label: "N\($0.offset + 1)", dist: -($0.offset + 1),
                                                 text: text(segments[$0.element]), file: file(segments[$0.element])) }
    }

    /// The document's own text as the route reads it: its first `docPages` pages.
    static func ownText(_ segment: DocumentSegment) -> String {
        segment.texts.prefix(docPages).joined(separator: "\n\n")
    }

    /// The backend a run tags with, as `performTaggingPhase` holds it.
    struct Backend: Sendable {
        let provider: LLMProvider
        let model: LLMModel
        let apiKey: String
        let gateway: GatewayConfig?
        let localAgent: LocalAgentConfig?

        /// A remote gateway: the measured route (Gemini 3.7 Flash) for both calls, and the only image pass.
        var measured: Bool { DateRoute.measuredRoute(gateway: gateway, usesLocalAgent: localAgent != nil) }

        /// What the sidecar names as the route.
        var label: String { measured ? "Gateway · " + DateRoute.gatewayModel : ownLabel }

        /// The run's own text route.
        var ownLabel: String {
            if localAgent != nil { return "Local Agent" }
            if let g = gateway, !g.isLocalModel { return "Gateway · " + g.displayName }
            if let g = gateway { return "this Mac · " + g.displayName }
            return provider.rawValue + " · " + model.displayName
        }
    }

    /// Whether a run on this backend takes the measured route: a remote gateway, not a Local Agent plan. The image
    /// pass and the item-field call run only there; the Cost Estimate prices them by it (W49.proc-fix-s041).
    static func measuredRoute(gateway: GatewayConfig?, usesLocalAgent: Bool) -> Bool {
        !usesLocalAgent && gateway != nil && gateway?.isLocalModel != true
    }

    /// The Dates card's "image on every document" switch as `resolver` resolves it.
    static func imageEveryDocument(_ resolver: SettingsResolver) -> Bool {
        resolver.resolve(.dateImageEveryDocument).value.bool ?? false
    }

    /// What one document needs for its route, gathered on the main actor.
    struct Input: Sendable {
        let text: String
        let near: [Neighbour]
        /// The first `imagePages` pages: the source file and the run's rotation correction.
        let pages: [(url: URL, rotation: Int)]
    }

    /// One document through the route: the trace call, then the image pass where step 2 runs (or on every document
    /// when the user turned that on, for its second-role dates). Never throws: a failed call reads as no reply.
    static func run(_ input: Input, backend: Backend, imageEveryDocument: Bool, dayFirst: Bool,
                    policy: ArchiveDatePolicy = ArchiveDatePolicy()) async -> Decision {
        await DateRoute.$datePolicy.withValue(policy) {
            await DateRoute.$dayFirst.withValue(dayFirst) {
                await run(input, backend: backend, imageEveryDocument: imageEveryDocument)
            }
        }
    }

    static func run(_ input: Input, backend: Backend, imageEveryDocument: Bool) async -> Decision {
        let (raw, measured) = await trace(tracePrompt(text: input.text, near: input.near), backend: backend)
        return await route(input, trace: parseTrace(raw), measured: measured, context: nil, backend: backend,
                           imageEveryDocument: imageEveryDocument)
    }

    /// W49.proc-metadata-unified-apply: the route on the one metadata call's date, read as a trace reply with the
    /// text that call sent as its evidence context, then the image pass where step 2 runs, as after a trace call.
    static func run(_ input: Input, trace: Trace, measured: Bool, context: [String: String], backend: Backend,
                    imageEveryDocument: Bool, dayFirst: Bool,
                    policy: ArchiveDatePolicy = ArchiveDatePolicy(), metadataImageFailure: String? = nil) async -> Decision {
        await DateRoute.$datePolicy.withValue(policy) {
            await DateRoute.$dayFirst.withValue(dayFirst) {
                await route(input, trace: trace, measured: measured, context: context, backend: backend,
                            imageEveryDocument: imageEveryDocument, metadataImageFailure: metadataImageFailure)
            }
        }
    }

    private static func route(_ input: Input, trace: Trace, measured: Bool, context: [String: String]?,
                              backend: Backend, imageEveryDocument: Bool, metadataImageFailure: String? = nil) async -> Decision {
        let hasCandidate = !candidates(input.text).isEmpty
        var image: ImageReading? = nil
        var note = imageNotNeeded
        if let metadataImageFailure {
            note = metadataImageFailure
        } else if !hasCandidate || imageEveryDocument {
            if !measured {
                note = imageNoRoute
            } else {
                (image, note) = await readPageImages(input.pages, gateway: backend.gateway!)
            }
        }
        var d = decide(text: input.text, near: input.near, trace: trace, image: image, imageNote: note,
                       context: context)
        d.route = measured ? backend.label : backend.ownLabel
        d.measured = measured
        return d
    }

    private static func readPageImages(_ pages: [(url: URL, rotation: Int)], gateway: GatewayConfig,
                                       requireCompleteResponse: Bool = false) async -> (ImageReading?, String) {
        let jpegs = pages.prefix(imagePages).compactMap {
            ImageEncoding.uprightJPEG(url: $0.url, rotationDegrees: $0.rotation, longEdge: imageLongSide)
        }
        guard !jpegs.isEmpty else { return (nil, imageNoPages) }
        guard let reply = await imagePass(jpegs, gateway: gateway) else { return (nil, imageFailed) }
        let image = readImage(reply, requireCompleteResponse: requireCompleteResponse)
        return (image, image.ok ? imageSent : imageFailed)
    }

    static func canRefreshLiveImage(_ decision: Decision) -> Bool {
        decision.measured && [imageSent, imageFailed, imageNoPages].contains(decision.imageNote)
    }

    /// A Live rotation correction changes the image evidence alone. Keep the trace and keep the
    /// previous decision if the refreshed image request fails.
    static func refreshLiveImage(_ previous: Decision, input: Input, gateway: GatewayConfig) async -> Decision? {
        guard canRefreshLiveImage(previous) else { return nil }
        let (image, note) = await readPageImages(input.pages, gateway: gateway, requireCompleteResponse: true)
        guard note == imageSent else { return nil }
        var decision = decide(text: input.text, near: input.near, trace: previous.trace, image: image, imageNote: note,
                              context: previous.context)
        decision.route = previous.route
        decision.measured = previous.measured
        return decision
    }

    /// The 4-bit MLX build used in date-8b-local.md, independent of the OCR backend.
    static let localImageMinimumMemory: Double = 16
    static let localImageRoute = "This Mac · Qwen3-VL 8B (no measured gain)"
    static let localRulesRoute = "This Mac · OCR text and nearby documents"
    private static let localImageLimiter = RequestLimiter(limit: 1)

    static func localImageEnabled(_ value: SettingsValue?, memoryGB: Double = LocalModelRoute.thisMacMemoryGB) -> Bool {
        value?.bool == true && memoryGB >= localImageMinimumMemory
    }

    /// Apple Vision Auto Date without LLM judgment. The text rule goes first. The image supplies a quoted year
    /// before the nearest earlier document's rule pick (up to three back in order), and sends no OCR text.
    static func runLocal(_ input: Input, dayFirst: Bool, policy: ArchiveDatePolicy = ArchiveDatePolicy()) async -> Decision {
        await DateRoute.$datePolicy.withValue(policy) {
            await DateRoute.$dayFirst.withValue(dayFirst) { await runLocal(input) }
        }
    }

    static func runLocal(_ input: Input) async -> Decision {
        var note = imageNotNeeded
        var image: ImageReading?
        if candidates(input.text).isEmpty {
            var pages: [Data] = []
            for page in input.pages.prefix(imagePages) {
                // Keep the page numbers in the model's reply aligned with the original pages.
                guard let jpeg = ImageEncoding.uprightJPEG(url: page.url, rotationDegrees: page.rotation,
                                                            longEdge: 1400) else { break }
                pages.append(jpeg)
            }
            note = pages.isEmpty ? imageNoPages : imageFailed
            if !pages.isEmpty, let reply = try? await localImageReply(pages) {
                var reading = readImage(reply)
                if reading.ok {
                    // Option (c): the document date when quoted, otherwise the sole year the model quoted.
                    // A received stamp is kept as stamp evidence by the shared decision rule.
                    if reading.ownYear == nil {
                        let years = Set(reading.dates.filter(\.written).compactMap(\.year))
                        reading.docYear = years.count == 1 ? years.first : nil
                        reading.docMonth = nil
                        reading.docQuote = ""
                    }
                    image = reading
                    note = imageSent
                }
            }
        }
        var decision = decide(text: input.text, near: input.near, traceRaw: nil, image: image,
                              imageNote: note, allowStampFallback: false)
        decision.route = note == imageSent || note == imageFailed ? localImageRoute : localRulesRoute
        if decision.year == nil, let source = input.near.filter({ (1...nearCount).contains($0.dist) && $0.pick != nil })
            .min(by: { $0.dist < $1.dist }), let pick = source.pick {
            decision.year = pick.year
            decision.evidenceClass = .estimate
            decision.step = 4
            decision.quote = pick.line
            decision.line = pick.lineNo + 1
            decision.cited = source.label
            decision.sourceFile = source.file
            decision.check = Check(verdict: "valid", reason: "nearest earlier document with a year in its OCR text")
        }
        return decision
    }

    private static func localImageReply(_ jpegs: [Data]) async throws -> String? {
        let server = LocalModelRoute.Server.mlxVLM
        guard let url = URL(string: server.baseURL + "/chat/completions") else { return nil }
        var content: [[String: Any]] = jpegs.map {
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
        }
        content.append(["type": "text", "text": imagePromptForOrder])
        let body: [String: Any] = [
            "model": LocalModelRoute.qwen3VL8B4.modelID(for: server), "temperature": 0, "max_tokens": 700,
            "messages": [["role": "user", "content": content]],
        ]
        var request = URLRequest(url: url, timeoutInterval: LocalModelRoute.requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + LocalModelRoute.placeholderKey, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try await localImageLimiter.acquire()
        let result: (Data, URLResponse)
        do {
            try Task.checkCancellation()
            // The app's own Qwen3-VL 8B when installed (W49.proc-managed-mac-image-calls), else the server.
            result = try await ManagedOCRModel.sendImageCall(request)
        } catch {
            await localImageLimiter.release()
            throw error
        }
        await localImageLimiter.release()
        let (data, response) = result
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any],
              let finish = choice["finish_reason"] as? String, finish == "stop",
              let answer = LocalModelRoute.textAnswer(message["content"] as? String, finish: finish),
              !LocalModelRoute.isRepetitionLoop(answer) else { return nil }
        return answer
    }

    /// W46.date-route-other-paths — what the route put in a manual card's date field (the tagging sheet's auto-date
    /// and the manual segment card): the decision, and the fields and flag it filled. Its evidence is written only while
    /// the card still holds exactly that date; a date the user typed or changed is theirs, and carries none.
    struct CardFill: Equatable {
        let decision: Decision
        let fields: TypedDateTags.Components
        let dateUncertain: Bool

        /// The decision, when the card still holds what the route filled.
        func standing(fields: TypedDateTags.Components, dateUncertain: Bool) -> Decision? {
            fields == self.fields && dateUncertain == self.dateUncertain ? decision : nil
        }
    }

    /// The route's own result before any cover or folder supplies the date.
    struct Inheritance {
        let base: Decision
        let folder: ContainerFolderDate?

        func resolve(cover: (tags: GeneratedTags, file: String?)?, coverDatedByFolder: Bool = false) -> Decision {
            var decision = base
            // A cover dated only by its folder cannot displace a stamp on the enclosure.
            if let cover, base.evidenceClass != .stamp || !coverDatedByFolder {
                decision.inherit(fromCover: cover.tags, coverFile: cover.file)
            }
            if let folder, base.evidenceClass != .stamp { decision.inherit(fromFolder: folder) }
            return decision
        }
    }

    /// The trace call and whether the measured route answered it. On a remote gateway, the measured request
    /// (`date_route_pipeline.trace_body`); a gateway that does not serve that model (or fails) is asked again on its
    /// own model, as every other backend is: the run's own text route, which no bench measured for this prompt.
    static func trace(_ prompt: String, backend: Backend) async -> (String?, Bool) {
        if backend.measured, let g = backend.gateway, let reply = await chat(content: prompt, gateway: g) {
            return (reply, true)
        }
        let reply = try? await LLMTextClient.complete(prompt: prompt, provider: backend.provider, model: backend.model,
                                                      thinkingLevel: nil, apiKey: backend.apiKey,
                                                      gatewayConfig: backend.gateway, localAgent: backend.localAgent,
                                                      maxTokens: maxTokens, timeout: timeout)
        return (reply, false)
    }

    /// The image pass (`date_undated.image_body`): the pages first, then the prompt.
    static func imagePass(_ jpegs: [Data], gateway: GatewayConfig) async -> String? {
        var content: [[String: Any]] = jpegs.map {
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
        }
        content.append(["type": "text", "text": imagePromptForOrder])
        return await chat(content: content, gateway: gateway)
    }

    /// POST one user message to the gateway's chat completions at temperature 0, reasoning low; the first choice's
    /// text, nil on any failure or a non-200.
    private static func chat(content: Any, gateway: GatewayConfig) async -> String? {
        await gatewayChat(content: content, gateway: gateway, model: gatewayModel, maxTokens: maxTokens,
                          timeout: timeout)
    }

    /// The same request for another stage's measured call (W47.item-fields-build), with that stage's caps.
    static func gatewayChat(content: Any, gateway: GatewayConfig, model: String, maxTokens: Int,
                            timeout: TimeInterval) async -> String? {
        await gatewayChatMetered(content: content, gateway: gateway, model: model, maxTokens: maxTokens,
                                 timeout: timeout).text
    }

    /// One gateway call's reply with what it says about its own charge (W47.ct-label-cost): the HTTP status (nil when
    /// no response came back), the gateway's own figure from LiteLLM's `x-litellm-response-cost` header, and the
    /// reply's token usage, reasoning included.
    struct GatewayReply: Sendable, Equatable {
        var text: String?
        var status: Int?
        private(set) var errorCode: String?
        var reportedCost: Double?
        var promptTokens: Int?
        var completionTokens: Int?

        init(text: String? = nil, status: Int? = nil, reportedCost: Double? = nil, promptTokens: Int? = nil,
             completionTokens: Int? = nil) {
            self.text = text; self.status = status; self.reportedCost = reportedCost
            self.promptTokens = promptTokens; self.completionTokens = completionTokens
        }

        /// Parses a response as `gatewayChat` reads it; the text only on a 200.
        init(data: Data?, response: URLResponse?) {
            let http = response as? HTTPURLResponse
            status = http?.statusCode
            if let v = http?.value(forHTTPHeaderField: "x-litellm-response-cost"), let d = Double(v), d.isFinite, d >= 0 {
                reportedCost = d
            }
            let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            if let status, (400..<500).contains(status),
               let error = json?["error"] as? [String: Any] {
                errorCode = error["code"] as? String
            }
            if let usage = json?["usage"] as? [String: Any], let p = usage["prompt_tokens"] as? Int,
               let c = usage["completion_tokens"] as? Int {
                // A proxy may report thinking outside completion_tokens; total_tokens then says so.
                promptTokens = p
                completionTokens = max(c, (usage["total_tokens"] as? Int ?? 0) - p)
            }
            guard status == 200, let choices = json?["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return }
            text = message["content"] as? String
        }
    }

    /// `gatewayChat`, keeping the reply's charge.
    static func gatewayChatMetered(content: Any, gateway: GatewayConfig, model: String, maxTokens: Int,
                                   timeout: TimeInterval) async -> GatewayReply {
        let body: [String: Any] = [
            "model": model, "temperature": 0, "max_tokens": maxTokens, "reasoning_effort": "low",
            "messages": [["role": "user", "content": content]],
        ]
        guard let url = URL(string: "\(GatewayConfig.normalizedBaseURL(gateway.baseURL))/chat/completions"),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return GatewayReply(status: 0) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(gateway.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = data
        let fallback = model == ContainerLabelCapture.gatewayModel ? ContainerLabelCapture.gatewayDollarsPerLabel : nil
        let billing = await PaidRequests.gateway(gateway, modelID: model, fallback: fallback)
        do {
            let (respData, response) = try await NetworkSession.data(for: request, policy: .nonIdempotent,
                                                                     maxRetries: 3, billing: billing)
            return GatewayReply(data: respData, response: response)
        } catch is ProcessFilesMonthlySpend.ReadingDeclined {
            return GatewayReply(status: 0)
        } catch {
            return GatewayReply()
        }
    }
}

extension DateRoute.Decision {
    /// The tags' date fields from the decision. The month and day are written only for a year the document itself gives
    /// (W46.date-full-date): those of the dated form the year rests on, the tagging call's day kept when it read the same
    /// year and month; with no dated form, the tagging call's month and day when it read the same year. A stamp's year
    /// (W46.p16-stamp-own-date, owner 2026-11-18) takes the month and day it is quoted with, and nothing from the
    /// tagging call.
    func apply(to tags: inout GeneratedTags) {
        let taggerYear = tags.year
        tags.dateUncertain = dateUncertain
        tags.historicalDate = archiveDate.flatMap { $0.requiresWholeDateTag ? $0 : nil }
        if tags.historicalDate != nil {
            tags.year = nil
            tags.month = nil
            tags.day = nil
            return
        }
        // W47.ct-folder-date: the folder's year or decade, and its month (owner call 3), never a day.
        if evidenceClass == .folder {
            tags.year = decade.map { "\($0)s" } ?? year.map(String.init)
            tags.month = month.flatMap { GeneratedTags.monthTag($0) }
            tags.day = nil
            return
        }
        if let year, evidenceClass == .stamp {
            tags.year = String(year)
            tags.month = month.flatMap { GeneratedTags.monthTag($0) }
            tags.day = tags.month == nil ? nil : day.map { "Day \($0)" }
            return
        }
        guard let year, evidenceClass == .text || evidenceClass == .image else {
            tags.year = year.map(String.init)
            tags.month = nil
            tags.day = nil
            return
        }
        tags.year = String(year)
        let sameYear = taggerYear == String(year)
        guard let month, let tag = GeneratedTags.monthTag(month) else {
            if !(sameYear && tags.month != nil) { tags.month = nil; tags.day = nil }   // the tagging call's own stand
            return
        }
        // The tagging call's day for the same year and month, when that month has it (no 30 February).
        var taggerDay: String? = nil
        if sameYear, tags.month.flatMap({ GeneratedTags.monthNumber(from: $0) }) == month,
           let n = tags.day.flatMap({ GeneratedTags.dayNumber(from: $0) }),
           DateRoute.monthDay(DateRoute.Candidate(year: year, month: month, day: n, kind: "full", lineNo: 0, line: "",
                                                  pos: 0)).day == n {
            taggerDay = "Day \(n)"
        }
        tags.month = tag
        tags.day = day.map { "Day \($0)" } ?? taggerDay
    }

    /// The date fields alone, for a manual card's auto-date (no tagging call's month and day to keep).
    var dateTags: GeneratedTags {
        var t = GeneratedTags()
        apply(to: &t)
        return t
    }

    /// Step 3a: an established enclosure with no explicit date of its own takes its cover's year, always with
    /// `Date Uncertain`; its own explicit date always wins (08-dating.md §3).
    mutating func inherit(fromCover cover: GeneratedTags, coverFile: String?) {
        guard evidenceClass != .text, evidenceClass != .image else { return }
        let coverYear = cover.historicalDate.map { $0.precision == .interval ? nil : $0.year }
            ?? cover.year.flatMap(Int.init)
        guard let y = coverYear, ArchiveDate(year: y) != nil else { return }
        year = y; month = nil; day = nil; dateUncertain = true; evidenceClass = .inherited; step = 3
        historicalDate = nil
        quote = nil; line = nil; page = nil; place = nil; sourceFile = coverFile
    }

    /// Step 3b (W47.ct-folder-date): a document with no explicit date of its own, cover year or stamped date
    /// takes the confirmed date of its folder run, ahead of the neighbour estimate. By `ContainerFolderDate.inherited`,
    /// that is a single year with its month and no `Date Uncertain`, a range's mid-point year or decade with it,
    /// and nothing for 20 years or more. A cover's year wins, except where
    /// it is the folder's own single year (the cover took it from the same folder): then the folder's form stands, with
    /// its month and no `Date Uncertain`, as for any other document in the folder.
    mutating func inherit(fromFolder folder: ContainerFolderDate) {
        guard evidenceClass != .text, evidenceClass != .image, evidenceClass != .stamp,
              let got = folder.inherited else { return }
        if evidenceClass == .inherited {
            guard case .year(let y, _, false) = got, y == year else { return }
        }
        switch got {
        case .year(let y, let m, let uncertain): year = y; decade = nil; month = m; dateUncertain = uncertain
        case .decade(let d): year = nil; decade = d; month = nil; dateUncertain = true
        }
        day = nil; historicalDate = nil; evidenceClass = .folder; step = 3; modelFlagAdded = false
        quote = folder.text; line = nil; page = nil; place = nil
        sourceFile = folder.start.isEmpty ? nil : folder.start
    }

    /// W46.date-route-header — the PDF header's `Date evidence:` value (owner call 9): for a non-explicit date only (read
    /// off the page image, taken from a stamp on it, estimated, or inherited from the cover), its class, source, place and quote, and the 90%
    /// interval where the route measured it, and last the date `tags` were given with it (`gave 1958-03-02`, `gave 1960s,
    /// Date Uncertain`). Nil for an explicit text year and for no year. One line, never holding the provenance
    /// separator, the quote cut to `headerQuoteChars`.
    func headerEvidence(giving tags: GeneratedTags) -> String? {
        guard year != nil || decade != nil else { return nil }
        var parts: [String]
        switch evidenceClass {
        case .text, .none:
            return nil
        case .inherited:
            parts = ["inherited", "from " + Self.headerSafe(sourceFile ?? "the covering letter", limit: 80)]
        case .folder:
            parts = ["folder", "from " + Self.headerSafe(sourceFile ?? "the folder", limit: 80)]
        case .image, .stamp:
            parts = [evidenceClass.rawValue]
            if let page { parts.append("page \(page)") }
            if let place, !Self.headerSafe(place, limit: 40).isEmpty { parts.append(Self.headerSafe(place, limit: 40)) }
        case .estimate:
            let source = sourceFile ?? (cited == nil || cited == "self" ? "this document" : cited!)
            parts = ["estimate", "from " + Self.headerSafe(source, limit: 80)]
            if let line { parts.append("line \(line)") }
        }
        if evidenceClass != .inherited, let quote, !Self.headerSafe(quote, limit: Self.headerQuoteChars).isEmpty {
            parts.append("\"" + Self.headerSafe(quote, limit: Self.headerQuoteChars) + "\"")
        }
        if evidenceClass == .estimate, measured, let lo = trace.lo, let hi = trace.hi {
            parts.append("90% interval \(lo)-\(hi)")
        }
        // W49.reader-finder-year-stands, W49.reader-finder-month-stands: last, the date the file is tagged with (its Year
        // or Decade, Month, Day and Date Uncertain, whichever call gave the month and day), so a reader can tell when the
        // date was changed since (in Finder) and the line no longer speaks for it.
        let gave = ContainerFolderDate.evidenceGave(DocumentTags.parse(raw: tags.allTags, labelNumber: nil))
        if !gave.isEmpty { parts.append(gave) }
        return parts.joined(separator: "; ")
    }

    static let headerQuoteChars = 60

    /// One header-safe line: control characters and runs of white space become one space, the middle dot a comma (the
    /// provenance separator must never appear), cut to `limit` characters with an ellipsis.
    static func headerSafe(_ s: String, limit: Int) -> String {
        let flat = s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
            ? " " : String($0) }.joined()
            .replacingOccurrences(of: "\u{00B7}", with: ",")
        let one = flat.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return one.count > limit ? String(one.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}" : one
    }

}
