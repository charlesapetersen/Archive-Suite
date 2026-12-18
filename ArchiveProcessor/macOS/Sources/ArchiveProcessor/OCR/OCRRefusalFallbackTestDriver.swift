#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import AppKit
import Foundation
import PDFKit
import ProcessorCore

/// Key-free, no-network contract for W41.app-ocr-default. Drives the REAL `OCRProcessor.performOCRCall` with
/// the default Gemini model through the injected HTTP transport: Gemini answers each page with a canned
/// refusal (or a success, or a key error), and the second routes come from `OCRRefusalFallback.routesOverride`
/// instead of the Keychain. Checks that a refused page reaches the second reader and is marked, that a page no
/// route can read fails loudly, and that ordinary failures and successes never spend a second call.
///
/// Run via `scripts/test-ocr-refusal.sh`.
@MainActor
enum OCRRefusalFallbackTestDriver {
    nonisolated static let envKey = "OCRREFUSAL_TEST"
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    /// What the fake Gemini endpoint answers, and what each second route answers.
    private actor Script {
        var gemini: (Int, String) = (200, "")
        var anthropic: (Int, String) = (200, "")
        var openai: (Int, String) = (200, "")
        var openrouter: (Int, String) = (200, "")
        var hosts: [String] = []
        var openRouterBody: [String: Any]?
        func set(gemini: (Int, String), anthropic: (Int, String) = (200, ""), openai: (Int, String) = (200, ""),
                 openrouter: (Int, String) = (200, "")) {
            self.gemini = gemini; self.anthropic = anthropic; self.openai = openai; self.openrouter = openrouter
            hosts = []; openRouterBody = nil
        }
        func answer(_ request: URLRequest) -> (Int, String) {
            let host = request.url?.host ?? ""
            hosts.append(host)
            if host.contains("generativelanguage") { return gemini }
            if host.contains("anthropic") { return anthropic }
            if host.contains("openrouter") {
                openRouterBody = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                return openrouter
            }
            if host.contains("openai") { return openai }
            return (404, "{}")
        }
        func calls() -> [String] { hosts }
        /// The last OpenRouter request's `model`, `provider.order` and `reasoning.enabled`.
        func openRouterPin() -> (String?, [String]?, Bool?) {
            (openRouterBody?["model"] as? String, (openRouterBody?["provider"] as? [String: Any])?["order"] as? [String],
             (openRouterBody?["reasoning"] as? [String: Any])?["enabled"] as? Bool)
        }
    }

    static func run() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("APOCRRefusal-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        var results: [String] = []
        func check(_ name: String, _ condition: Bool) {
            results.append("\(condition ? "PASS" : "FAIL"): \(name)")
        }

        // The default and the two new entries.
        let gemini = LLMProvider.gemini.models
        check("the default Gemini OCR model is gemini-4-hydrogen", gemini.first?.id == LLMModel.hydrogenID)
        let flashEntry = gemini.first { $0.id == "gemini-3.8-flash" }
        check("3.8 Flash carries its introductory price, $0.75 / $3.75 per 1M",
              flashEntry?.inputCostPer1M == 0.75 && flashEntry?.outputCostPer1M == 3.75)
        let lite = gemini.first { $0.id == "gemini-3.5-flash-lite" }
        check("gemini-3.5-flash-lite is offered at $0.30 / $2.50 per 1M",
              lite?.inputCostPer1M == 0.30 && lite?.outputCostPer1M == 2.50)
        check("the old default gemini-3.1-flash-lite is still offered", gemini.contains { $0.id == "gemini-3.1-flash-lite" })

        guard let image = makeJPEG(at: root.appendingPathComponent("page.jpg")) else {
            finish(results + ["FAIL: fixture JPEG could not be created"])
            return
        }

        let script = Script()
        check("the HTTP seam is dormant before the contract installs it", !NetworkSession.testTransportIsActive)
        NetworkSession.testTransport = { request in
            let (status, body) = await script.answer(request)
            let response = HTTPURLResponse(url: request.url ?? URL(string: "https://x.invalid")!, statusCode: status,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        defer { NetworkSession.testTransport = nil; OCRRefusalFallback.routesOverride = nil }

        let claude = OCRRefusalFallback.Route(provider: .anthropic, model: LLMModel.anthropicModels[0],
                                              apiKey: "test-anthropic", localAgent: nil)
        let gpt = OCRRefusalFallback.Route(provider: .openai, model: LLMModel.openaiModels[0],
                                           apiKey: "test-openai", localAgent: nil)
        let qwenModel = OCRRefusalFallback.keyedModels[1]
        let qwen = OCRRefusalFallback.Route(provider: .openrouter, model: qwenModel, apiKey: "test-openrouter",
                                            localAgent: nil)
        func useRoutes(_ routes: [OCRRefusalFallback.Route]) {
            OCRRefusalFallback.routesOverride = { routes }
        }
        func ocr() async -> OCRResult {
            await OCRProcessor.performOCRCall(
                imageURL: image, provider: .gemini, model: gemini[0], thinkingLevel: .low, apiKey: "test-gemini",
                previousText: nil, previousImageURL: nil, rotationMode: .off, standardImageMB: 4, cascade: .off)
        }

        let recitation = #"{"candidates":[{"finishReason":"RECITATION"}]}"#
        let other = #"{"candidates":[{"finishReason":"OTHER","content":{"parts":[]}}]}"#
        let geminiText = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"[document_start]\nGEMINI-TEXT"}]}}]}"#
        let claudeText = #"{"content":[{"type":"text","text":"[document_start]\nCLAUDE-TEXT"}]}"#
        let gptText = #"{"choices":[{"message":{"content":"[document_start]\nGPT-TEXT"}}]}"#

        // 1. The refusal path reaches the second route, and the result says so.
        useRoutes([claude])
        await script.set(gemini: (200, recitation), anthropic: (200, claudeText))
        var r = await ocr()
        var calls = await script.calls()
        check("a RECITATION refusal is read by the second route (Claude)", r.text?.contains("CLAUDE-TEXT") == true)
        check("the refused page went to Gemini first, then to Anthropic",
              calls.first?.contains("generativelanguage") == true && calls.contains { $0.contains("anthropic") })
        check("the result names its second reader and Gemini's reason",
              r.secondReader?.provider == "Anthropic" && r.secondReader?.model == LLMModel.anthropicModels[0].displayName
              && r.secondReader?.firstCode == "Recitation")
        // W41.app-ocr-default-fu1 — the page carries what the keyed reader spent, for the run summary.
        let claudePage = CostEstimator.secondReaderPageCost(model: LLMModel.anthropicModels[0], imageScale: 1)
        check("a keyed second read carries its estimated cost", claudePage > 0
              && r.secondReader?.estimatedCost.map { abs($0 - claudePage) < 1e-12 } == true)
        check("a second-read page is a success: no error left on it", r.errorMessage == nil && r.errorCode == nil)

        // The mark survives what the run does to a result: persistence and reclassification.
        if let data = try? JSONEncoder().encode(r), let back = try? JSONDecoder().decode(OCRResult.self, from: data) {
            check("secondReader round-trips through the run record's Codable", back.secondReader == r.secondReader)
        } else {
            check("secondReader round-trips through the run record's Codable", false)
        }
        check("secondReader survives a reclassification (`with`)",
              r.with(classification: .documentContinuation, rotationDegrees: 90).secondReader == r.secondReader)
        // The PDF's page-2 header names the model that wrote the text, in the header's usual provenance line.
        let pdfURL = root.appendingPathComponent("page.pdf")
        _ = try? PDFGenerator().generate(imageURL: image, result: r, model: gemini[0], outputURL: pdfURL)
        let header = PDFDocument(url: pdfURL)?.page(at: 1)?.string ?? ""
        check("the PDF header credits the second reader, not Gemini",
              header.contains("Anthropic \u{00B7} \(LLMModel.anthropicModels[0].displayName)")
              && !header.contains(gemini[0].displayName))
        let legacy = #"{"text":"x","rotationDegrees":0}"#
        check("a result recorded before the field existed still decodes, unmarked",
              (try? JSONDecoder().decode(OCRResult.self, from: Data(legacy.utf8)))?.secondReader == nil)

        // 2. An empty OTHER finish, and AI Studio's bare server error, are refusals too.
        await script.set(gemini: (200, other), anthropic: (200, claudeText))
        r = await ocr()
        check("an OTHER finish with no text is read by the second route", r.text?.contains("CLAUDE-TEXT") == true)
        await script.set(gemini: (500, #"{"error":{"message":"Internal error"}}"#), anthropic: (200, claudeText))
        r = await ocr()
        check("an HTTP 500 with no text is read by the second route", r.text?.contains("CLAUDE-TEXT") == true)

        // 3. The first second route fails: the next one reads it.
        useRoutes([claude, gpt])
        await script.set(gemini: (200, recitation), anthropic: (401, #"{"error":{"message":"bad key"}}"#),
                         openai: (200, gptText))
        r = await ocr()
        check("when Claude fails, the next route (OpenAI) reads the page",
              r.text?.contains("GPT-TEXT") == true && r.secondReader?.provider == "OpenAI"
              && r.secondReader?.model == LLMModel.openaiModels[0].displayName)

        // 3b. W41.app-openrouter-fu1 — Qwen3.6 27B on OpenRouter is the route after Claude, before OpenAI and Mistral.
        let keyed = OCRRefusalFallback.keyedModels
        check("the keyed second readers run Claude, Qwen3.6 27B, GPT-5.4 mini, Mistral OCR",
              keyed.map(\.provider) == [.anthropic, .openrouter, .openai, .mistral]
              && keyed[1].id == "qwen/qwen3.6-27b" && keyed[2].id == "gpt-5.4-mini")
        let qwenText = #"{"choices":[{"finish_reason":"stop","message":{"content":"[document_start]\nQWEN-TEXT"}}]}"#
        useRoutes([claude, qwen, gpt])
        await script.set(gemini: (200, recitation), anthropic: (401, #"{"error":{"message":"bad key"}}"#),
                         openai: (200, gptText), openrouter: (200, qwenText))
        ReadQualityDisagreement.visionOverride = { _, _ in .nothing }
        r = await ocr()
        ReadQualityDisagreement.visionOverride = nil
        check("Qwen3.6 27B can read a refusal without supplying a read-poorly flag", r.readPoorly == nil)
        calls = await script.calls()
        let pin = await script.openRouterPin()
        check("when Claude fails, Qwen3.6 27B on OpenRouter reads the page and OpenAI is never called",
              r.text?.contains("QWEN-TEXT") == true && r.secondReader?.provider == "OpenRouter"
              && r.secondReader?.model == qwenModel.displayName && !calls.contains { $0.contains("openai") })
        check("the OpenRouter second read is pinned as the panel ran it: chutes fp8, reasoning off",
              pin.0 == "qwen/qwen3.6-27b" && pin.1 == ["chutes/fp8"] && pin.2 == false)
        let qwenPage = CostEstimator.secondReaderPageCost(model: qwenModel, imageScale: 1)
        check("the OpenRouter second read carries its estimated cost, inside the pre-run range",
              qwenPage > 0 && r.secondReader?.estimatedCost.map { abs($0 - qwenPage) < 1e-12 } == true
              && OCRRefusalFallback.pageCostRange(imageScale: 1).contains(qwenPage))
        _ = try? PDFGenerator().generate(imageURL: image, result: r, model: gemini[0], outputURL: pdfURL)
        let qwenHeader = PDFDocument(url: pdfURL)?.page(at: 1)?.string ?? ""
        check("the PDF header credits OpenRouter's Qwen3.6 27B, not Gemini",
              qwenHeader.contains("OpenRouter \u{00B7} \(qwenModel.displayName)") && !qwenHeader.contains(gemini[0].displayName))
        // OpenRouter's provider failure (a 200 with an in-body error) is not text: the next route reads the page.
        await script.set(gemini: (200, recitation), anthropic: (401, #"{"error":{"message":"bad key"}}"#),
                         openai: (200, gptText), openrouter: (200, #"{"error":{"code":502,"message":"upstream down"}}"#))
        r = await ocr()
        check("when OpenRouter's provider fails, OpenAI reads the page",
              r.text?.contains("GPT-TEXT") == true && r.secondReader?.provider == "OpenAI")
        let notCatalogued = OCRRefusalFallback.Route(
            provider: .openrouter, model: LLMModel(id: "x/unpinned", displayName: "Unpinned", provider: .openrouter,
                                                   supportsThinking: false, returnsMd: false, inputCostPer1M: 0,
                                                   outputCostPer1M: 0, batchDiscount: 1),
            apiKey: "test-openrouter", localAgent: nil)
        useRoutes([notCatalogued, gpt])
        await script.set(gemini: (200, recitation), openai: (200, gptText), openrouter: (200, qwenText))
        r = await ocr()
        calls = await script.calls()
        check("an OpenRouter model with no pinned route is never called unpinned; the next route reads",
              r.text?.contains("GPT-TEXT") == true && !calls.contains { $0.contains("openrouter") })
        useRoutes([claude, gpt])

        // 4. Never a silent failure: every route fails, or there is none.
        await script.set(gemini: (200, recitation), anthropic: (401, #"{"error":{"message":"bad key"}}"#),
                         openai: (401, #"{"error":{"message":"bad key"}}"#))
        r = await ocr()
        check("every second reader failing fails the page, naming Gemini's reason",
              r.text == nil && r.errorCode == OCRRefusalFallback.exhaustedCode
              && r.errorMessage?.contains("Recitation") == true && r.errorMessage?.contains("Second readers failed") == true)
        let quotedTimeout = OCRResult(text: nil, classification: nil,
                                      errorMessage: "Gemini returned no text. Second readers failed too — claude: timed out",
                                      errorCode: OCRRefusalFallback.exhaustedCode)
        check("an exhausted refusal is never auto-retried, even when a reader's reason says \"timed out\"",
              !OCRProcessor.isTimeoutError(quotedTimeout))
        useRoutes([])
        await script.set(gemini: (200, recitation))
        r = await ocr()
        check("with no second route the page fails and says how to add one",
              r.text == nil && r.errorCode == OCRRefusalFallback.exhaustedCode
              && r.errorMessage?.contains("No second reader") == true)

        // 5. What is not a refusal never spends a second call.
        useRoutes([claude])
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        r = await ocr()
        calls = await script.calls()
        check("a Gemini success is kept and no second route is called",
              r.text?.contains("GEMINI-TEXT") == true && r.secondReader == nil && !calls.contains { $0.contains("anthropic") })
        await script.set(gemini: (403, #"{"error":{"message":"API key not valid"}}"#), anthropic: (200, claudeText))
        r = await ocr()
        calls = await script.calls()
        check("a key error (403) is the user's to fix: no second route is called",
              r.text == nil && r.errorCode == "403" && !calls.contains { $0.contains("anthropic") })
        // W40.fix-processor-failed-ocr-wrapped — a refused page that no reader read carries every reading's code,
        // so Live Capture fails a page that was never read (a 500, then a 402) and still files a real refusal.
        let gemini500 = #"{"error":{"code":500,"message":"Internal error encountered."}}"#
        let anthropic402 = #"{"type":"error","error":{"type":"billing_error","message":"credit balance too low"}}"#
        useRoutes([])
        await script.set(gemini: (500, gemini500))
        r = await ocr()
        check("a Gemini 500 records the failed request and that no second reader was available",
              r.errorCode == OCRRefusalFallback.exhaustedCode && r.readingCodes == ["500"]
              && r.noSecondReaderAvailable == true && LiveCaptureProcessor.ocrFailed(r))
        useRoutes([claude])
        await script.set(gemini: (500, gemini500), anthropic: (402, anthropic402))
        r = await ocr()
        let wrapped500 = r
        check("a Gemini 500 whose second reader answers 402 carries both codes, and Live Capture fails it",
              r.errorCode == OCRRefusalFallback.exhaustedCode && r.readingCodes?.first == "500"
              && r.readingCodes?.count == 2 && LiveCaptureProcessor.ocrFailed(r))
        let lowCredit = #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#
        await script.set(gemini: (500, gemini500), anthropic: (400, lowCredit))
        r = await ocr()
        check("Anthropic's low-credit 400 is recorded as a 402, so a Gemini 500 then no credit fails the page",
              r.readingCodes == ["500", "402"] && LiveCaptureProcessor.ocrFailed(r))
        await script.set(gemini: (200, recitation), anthropic: (402, anthropic402))
        r = await ocr()
        check("a real refusal (RECITATION) whose second reader answers 402 still files image-only",
              r.errorCode == OCRRefusalFallback.exhaustedCode && r.readingCodes?.first == "Recitation"
              && !LiveCaptureProcessor.ocrFailed(r))
        if let data = try? JSONEncoder().encode(wrapped500),
           let back = try? JSONDecoder().decode(OCRResult.self, from: data) {
            check("readingCodes round-trips through Codable and survives `with`",
                  back.readingCodes == wrapped500.readingCodes
                  && wrapped500.with(classification: .documentStart, rotationDegrees: 90).readingCodes
                      == wrapped500.readingCodes)
        } else {
            check("readingCodes round-trips through Codable and survives `with`", false)
        }

        check("isRefusal: a transport failure (no code) and a timeout are not refusals",
              !OCRRefusalFallback.isRefusal(OCRResult(text: nil, classification: nil, errorMessage: "offline", errorCode: nil))
              && !OCRRefusalFallback.isRefusal(OCRResult(text: nil, classification: nil, errorMessage: "x", errorCode: "504")))

        // 6. A diagnostic (Tools: Compare Models, Test Resolution) measures Gemini itself.
        await script.set(gemini: (200, recitation), anthropic: (200, claudeText))
        r = await OCRProcessor.performResolutionTestCall(
            imageURL: image, provider: .gemini, model: gemini[0], thinkingLevel: nil, apiKey: "test-gemini",
            imageScale: 1, rotationMode: .off, standardImageMB: 4)
        calls = await script.calls()
        check("the Tools resolution test reports Gemini's refusal and calls no second route",
              r.text == nil && r.errorCode == "Recitation" && !calls.contains { $0.contains("anthropic") })

        // 7. The batch parser keeps the refusal's finish reason instead of an uncoded blank.
        let batchOther = GeminiBatchClient.parseSingleResponse(
            ["candidates": [["finishReason": "OTHER", "content": ["parts": [[String: Any]]()]]]])
        let batchNoParts = GeminiBatchClient.parseSingleResponse(["candidates": [["finishReason": "OTHER"]]])
        check("a batch page refused with OTHER fails with that code",
              batchOther.text == nil && batchOther.errorCode == "OTHER" && batchNoParts.errorCode == "OTHER")

        // 8. W41.app-ocr-default-fu1 — a refused batch page, as collected, is read by the second reader once.
        useRoutes([claude])
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        func collect(_ page: OCRResult, enabled: Bool = true) async -> OCRResult {
            // The batch collection's call (`processBatchResults`), with the cascade off.
            await OCRCascade.resolve(page, cascade: .off, provider: .gemini, model: gemini[0], refusalFallback: enabled,
                                     imageURL: image, previousText: nil, previousImageURL: nil, customPrompt: nil,
                                     imageScale: 1, visionSettings: .default)
        }
        r = await collect(batchOther)
        calls = await script.calls()
        check("a batch page refused with OTHER is read by the second reader, marked, with one call",
              r.text?.contains("CLAUDE-TEXT") == true && r.secondReader?.firstCode == "OTHER"
              && calls.filter { $0.contains("anthropic") }.count == 1 && !calls.contains { $0.contains("generativelanguage") })
        let batchRecitation = GeminiBatchClient.parseSingleResponse(["candidates": [["finishReason": "RECITATION"]]])
        r = await collect(batchRecitation)
        check("a batch RECITATION page is read by the second reader", r.secondReader?.firstCode == "Recitation")
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        let batchOK = OCRResult(text: "BATCH-TEXT", classification: nil, errorMessage: nil, errorCode: nil)
        r = await collect(batchOK)
        let offRoute = await collect(batchOther, enabled: false)
        calls = await script.calls()
        check("a batch success, and a refusal off the direct-Gemini route, spend no second call",
              r.text == "BATCH-TEXT" && r.secondReader == nil && offRoute.errorCode == "OTHER"
              && offRoute.secondReader == nil && calls.isEmpty)
        useRoutes([])
        let batchNoReader = await collect(batchOther)
        check("a refused batch page with no second reader fails as exhausted (never auto-retried)",
              batchNoReader.text == nil && batchNoReader.errorCode == OCRRefusalFallback.exhaustedCode)
        // Stop mid-collection: no route is called, and the exhausted verdict is what `processBatchResults` refuses
        // to persist while cancelled (the journal brings the page back on resume).
        useRoutes([claude])
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        let stopped = Task { await collect(batchOther) }
        stopped.cancel()
        r = await stopped.value
        calls = await script.calls()
        check("a Stop during a batch second read spends nothing and leaves no text",
              r.text == nil && r.errorCode == OCRRefusalFallback.exhaustedCode && calls.isEmpty)

        // 9. Spend: thinking tokens in the estimate, second readers in the run's history and summary.
        let flash = gemini.first { $0.id == "gemini-3.8-flash" }!
        let est = CostEstimator.estimate(fileCount: 1000, model: flash, enableTagging: false,
                                         sendPreviousImage: false, contextCharCount: 0)
        let expectedOCR = 1000 * (CostEstimator.estimatedPromptTokens + CostEstimator.estimatedImageTokens(for: .gemini))
            / 1_000_000 * flash.inputCostPer1M
            + 1000 * (CostEstimator.estimatedOutputTokens + 117) / 1_000_000 * flash.outputCostPer1M
        check("3.8 Flash's ~117 thinking tokens a page are in the estimate, at the output rate",
              abs(est.ocrCost - expectedOCR) < 1e-9
              && lite.map { CostEstimator.estimatedThinkingTokens(for: $0) } == 0)
        let range = OCRRefusalFallback.pageCostRange(imageScale: 1)
        check("the pre-run second-reader price range is positive and ordered",
              range.lowerBound > 0 && range.lowerBound <= range.upperBound)
        let snapshot = RunHistorySnapshot(
            startedAt: Date(), provider: .gemini, gatewayConfig: nil, localAgent: nil, imageTokenProvider: nil,
            model: flash, visionTextProvider: nil, visionTextModel: nil, batchMode: true, enableTagging: false,
            enableCollectionSegmentation: false, preOCRedInput: false, reOCRMultiPagePDF: false, mixedReOCR: false,
            sendPreviousImage: false, contextCharCount: 0, imageScale: 1, rotationMode: .off, fileCount: 3)
        let readers = [SecondReader(provider: "Anthropic", model: "m", firstCode: "OTHER", estimatedCost: 0.01),
                       SecondReader(provider: "claude", model: "m", firstCode: "OTHER", estimatedCost: 0)]
        let recorded = snapshot.makeRun(succeeded: 3, secondReaders: readers)
        check("the run's history counts the second-read pages and adds their cost",
              recorded.secondReaderPages == 2 && abs(recorded.cost - (snapshot.estimatedCost + 0.01)) < 1e-12)
        check("a run with no second reader records none", snapshot.makeRun(succeeded: 3).secondReaderPages == nil)
        let oldRun = #"{"id":"\#(UUID().uuidString)","date":0,"providerLabel":"Gemini","modelName":"m","fileCount":1,"succeeded":1,"failed":0,"batchMode":false,"modeLabel":"Standard","cost":0.1}"#
        check("a history run recorded before the field still decodes",
              (try? JSONDecoder().decode(ProcessingRun.self, from: Data(oldRun.utf8)))?.secondReaderPages == nil
              && (try? JSONDecoder().decode(ProcessingRun.self, from: Data(oldRun.utf8))) != nil)
        let processor = OCRProcessor()
        processor.jobs = [OCRJob(sourceURL: image), OCRJob(sourceURL: image)]
        processor.jobs[0].result = OCRResult(text: "t", classification: nil, errorMessage: nil, errorCode: nil,
                                             secondReader: readers[0])
        check("the run summary says how many pages a second reader read",
              processor.runDoneMessage(succeeded: 2, failed: 0) == "Done. 2 succeeded, 0 failed. 1 page read by a second reader.")
        processor.jobs[0].result = nil
        check("the run summary is unchanged with no second reader",
              processor.runDoneMessage(succeeded: 2, failed: 0) == "Done. 2 succeeded, 0 failed.")

        // 10. W52.proc-agy-refusal-fallback — Gemini behind the Antigravity CLI refuses the same pages. A fake `agy`
        // answers as the real one does (stream-json events), and a refused page goes to the second readers.
        let agyBin = root.appendingPathComponent("agy bin", isDirectory: true)
        try? fm.createDirectory(at: agyBin, withIntermediateDirectories: true)
        let agyPath = agyBin.appendingPathComponent(LocalAgentTool.gemini.binaryName).path
        let fakeAgy = #"""
            #!/bin/sh
            /bin/cat >/dev/null
            mode=$(/bin/cat "$(/usr/bin/dirname "$0")/mode")
            printf '%s\n' '{"event":"init","tools":["read_file","write_file"]}'
            case "$mode" in
              recitation) printf '%s\n' '{"event":"result","result":{"status":"ERROR","error":"Model response stopped: RECITATION"}}' ;;
              copyright-exit) printf '%s\n' '{"event":"result","result":{"status":"ERROR","error":"Response blocked: it may contain copyrighted material"}}'; exit 1 ;;
              apology) printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"I am sorry, but I cannot transcribe this page because it reproduces copyrighted material."}}' ;;
              notice) printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"[document_start]\nCopyright 1923 by Scribner. It cannot be reprinted without permission. AGY-TEXT"}}' ;;
              ratelimit) printf '%s\n' '{"event":"result","result":{"status":"ERROR","error":"rate limit exceeded"}}' ;;
              measured)
                printf '%s\n' '{"event":"init","conversation_id":"c1","init":{"model":"gemini-4-hydrogen-low","cwd":"/tmp","permission_mode":"default","tools":["read_file","write_file"]}}'
                printf '%s\n' '{"event":"step_update","step_update":{"conversation_id":"c1","step_index":1,"state":"DONE","step_type":"agent_response","usage":{"input_tokens":14624,"output_tokens":74}}}'
                printf '%s\n' '{"event":"result","result":{"conversation_id":"c1","status":"SUCCESS","response":"[document_start]\nAGY-TEXT","duration_seconds":9.1,"num_turns":2,"usage":{"input_tokens":14624,"output_tokens":712}}}' ;;
            esac
            """#
        try? fakeAgy.write(toFile: agyPath, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agyPath)
        let agy = LocalAgentConfig(tool: .gemini, binaryPath: agyPath)
        func agyOCR(_ mode: String, routes: [OCRRefusalFallback.Route]) async -> OCRResult {
            try? mode.write(to: agyBin.appendingPathComponent("mode"), atomically: true, encoding: .utf8)
            OCRRefusalFallback.agentRoutesOverride = { routes }
            defer { OCRRefusalFallback.agentRoutesOverride = nil }
            return await OCRProcessor.performOCRCall(
                imageURL: image, provider: .gemini, model: gemini[0], thinkingLevel: nil, apiKey: "",
                previousText: nil, previousImageURL: nil, localAgent: agy, rotationMode: .off, standardImageMB: 4,
                cascade: .off)
        }
        useRoutes([])   // the direct route's list is not the one an `agy` refusal reads
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        r = await agyOCR("recitation", routes: [claude])
        calls = await script.calls()
        check("an agy RECITATION result is read by the second route, marked with agy's refusal",
              r.text?.contains("CLAUDE-TEXT") == true && r.secondReader?.provider == "Anthropic"
              && r.secondReader?.firstCode == LocalAgentVerification.recitationCode && r.errorCode == nil
              && calls.filter { $0.contains("anthropic") }.count == 1 && !calls.contains { $0.contains("generativelanguage") })
        _ = try? PDFGenerator().generate(imageURL: image, result: r, model: gemini[0], outputURL: pdfURL)
        let agyHeader = PDFDocument(url: pdfURL)?.page(at: 1)?.string ?? ""
        check("the PDF header credits the second reader, not the Antigravity CLI",
              agyHeader.contains("Anthropic \u{00B7} \(LLMModel.anthropicModels[0].displayName)")
              && !agyHeader.contains(agy.provenanceDisplayName))
        r = await agyOCR("copyright-exit", routes: [claude])
        check("an agy copyright block that exits non-zero is read by the second route",
              r.text?.contains("CLAUDE-TEXT") == true && r.secondReader?.firstCode == LocalAgentVerification.recitationCode)
        r = await agyOCR("apology", routes: [claude])
        check("an agy SUCCESS that only declines on copyright grounds is a refusal, read by the second route",
              r.text?.contains("CLAUDE-TEXT") == true && r.secondReader != nil)
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        r = await agyOCR("notice", routes: [claude])
        calls = await script.calls()
        check("a transcribed page that prints a copyright notice is agy's text; no second route is called",
              r.text?.contains("AGY-TEXT") == true && r.secondReader == nil && calls.isEmpty)
        // W52.proc-agy-refusal-wording (measured 2026-12-17, agy 1.5.22): Gemini behind `agy` did NOT refuse the W41
        // panel's two refused printed pages (p018, p074) — gemini-4-hydrogen-low and gemini-4-neon-low both returned
        // SUCCESS with the full page text. The `measured` mode replays that stream's shape (nested init, step_update,
        // result with conversation_id/usage; placeholder text, never the owner's page), which must stay agy's answer.
        r = await agyOCR("measured", routes: [claude])
        calls = await script.calls()
        check("agy's measured SUCCESS stream on a page AI Studio refuses is agy's text; no second route is called",
              r.text?.contains("AGY-TEXT") == true && r.secondReader == nil && r.errorCode == nil && calls.isEmpty)
        r = await agyOCR("ratelimit", routes: [claude])
        calls = await script.calls()
        check("an agy usage limit is not a refusal: it fails as itself and no second route is called",
              r.text == nil && r.errorCode == "cli_rate_limited" && calls.isEmpty)
        await script.set(gemini: (200, geminiText), anthropic: (401, #"{"error":{"message":"bad key"}}"#))
        r = await agyOCR("recitation", routes: [claude])
        check("an agy refusal every second reader fails is exhausted, naming the Recitation, never auto-retried",
              r.text == nil && r.errorCode == OCRRefusalFallback.exhaustedCode
              && r.errorMessage?.contains("Recitation") == true && r.errorMessage?.contains("Second readers failed") == true
              && !OCRProcessor.isTimeoutError(r))
        r = await agyOCR("recitation", routes: [])
        check("an agy refusal with no second reader says so, and Live Capture files it image-only as a verdict",
              r.errorCode == OCRRefusalFallback.exhaustedCode && r.errorMessage?.contains("No second reader") == true
              && r.readingCodes == [LocalAgentVerification.recitationCode] && !LiveCaptureProcessor.ocrFailed(r))
        await script.set(gemini: (200, geminiText), anthropic: (200, claudeText))
        OCRRefusalFallback.agentRoutesOverride = { [claude] }
        try? "recitation".write(to: agyBin.appendingPathComponent("mode"), atomically: true, encoding: .utf8)
        r = await OCRProcessor.performOCRCall(
            imageURL: image, provider: .gemini, model: gemini[0], thinkingLevel: nil, apiKey: "", previousText: nil,
            previousImageURL: nil, localAgent: agy, rotationMode: .off, standardImageMB: 4, cascade: .off,
            refusalFallback: false)
        OCRRefusalFallback.agentRoutesOverride = nil
        calls = await script.calls()
        check("with the fallback off (a diagnostic), an agy refusal is reported as itself",
              r.errorCode == LocalAgentVerification.recitationCode && calls.isEmpty)
        let codexAgent = LocalAgentConfig(tool: .codex, binaryPath: "/x/codex")
        let claudeCLI = OCRRefusalFallback.Route(provider: .anthropic, model: LLMModel.anthropicModels[0], apiKey: "",
                                                 localAgent: LocalAgentConfig(tool: .claude))
        var askedLocal = false
        let ordered = OCRRefusalFallback.agentRoutes(keyedOrPlan: [claudeCLI, qwen, gpt], codex: codexAgent,
                                                     localReader: { askedLocal = true; return nil })
        check("agy refusal routes: subscription CLIs first (claude, then codex), then the keys in order",
              ordered.map { $0.localAgent?.tool } == [.claude, .codex, nil, nil]
              && ordered.dropFirst(2).map(\.provider) == [.openrouter, .openai] && !askedLocal)
        let ovis = ManagedOCRModel.ovisOCR3
        let localGateway = GatewayConfig(baseURL: ManagedOCRModel.baseURL, modelID: ovis.rawValue,
                                         displayName: ovis.pick.displayName, localModel: true, localEscalates: nil,
                                         managedModel: ovis.rawValue)
        let localOnly = OCRRefusalFallback.agentRoutes(keyedOrPlan: [], codex: nil, localReader: { localGateway })
        check("with no cloud route, an installed reader on this Mac reads an agy refusal, unpriced, credited by name",
              localOnly.count == 1 && localOnly[0].gateway == localGateway && localOnly[0].isUnpriced
              && localOnly[0].provenanceProvider == ovis.pick.displayName && localOnly[0].provenanceModel == ovis.rawValue)
        check("a cloud route keeps the reader on this Mac out of the list",
              OCRRefusalFallback.agentRoutes(keyedOrPlan: [gpt], codex: nil, localReader: { localGateway })
                .allSatisfy { $0.gateway == nil })

        finish(results)
    }

    private static func makeJPEG(at url: URL) -> URL? {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let data = bitmap?.representation(using: .jpeg, properties: [:]) else { return nil }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func finish(_ results: [String]) {
        let passed = !results.contains { $0.hasPrefix("FAIL") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let output = ProcessInfo.processInfo.environment["OCRREFUSAL_TEST_OUT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("archiveprocessor-ocr-refusal.txt")
        try? Data(report.utf8).write(to: output, options: .atomic)
        NSLog("%@", report)
        exit(passed ? 0 : 1)
    }
}

#endif
