#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import AppKit
import Foundation
import PDFKit

/// Key-free, no-network regression for W25.retry-backend. It drives the REAL Process Files retry seam
/// against three deliberately conflicting configurations: direct API, gateway and Local Agent. Each retry
/// receives a locked `activeRunConfig`, while the processor's old mutable backend fields are set to a
/// different route (or nil). The injected HTTP transport and committed fake CLI make a regression visible
/// without contacting a provider, touching a corpus, or reading/writing durable run state.
///
/// Run via `scripts/test-retry-backend.sh`.
@MainActor
enum RetryBackendTestDriver {
    private static var didRun = false
    /// Also one of the flags `NetworkSession.activeTestTransport` honours: without it the stub below is
    /// installed but never used, and the direct retry goes to the wire (W25.retry-backend-fu1).
    nonisolated static let envKey = "RETRY_BACKEND_TEST"

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    private actor RequestRecorder {
        private var requests: [URLRequest] = []
        func record(_ request: URLRequest) { requests.append(request) }
        func last() -> URLRequest? { requests.last }
        func all() -> [URLRequest] { requests }
        func clear() { requests = [] }
    }

    static func run() async {
        guard let state = ProcessInfo.processInfo.environment["RETRY_BACKEND_TEST_STATE"],
              OCRProcessor.pendingCatalogueURL.deletingLastPathComponent().path == state else {
            finish(["FAIL: retry requires an isolated test state directory"])
            return
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "APRetryBackend-\(UUID().uuidString)", isDirectory: true)
        let output = root.appendingPathComponent("out", isDirectory: true)
        try? fm.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        var results: [String] = []
        func check(_ name: String, _ condition: Bool) {
            results.append("\(condition ? "PASS" : "FAIL"): \(name)")
            NSLog("RETRY %@: %@", condition ? "PASS" : "FAIL", name)   // progress for test-report-wait.sh
        }

        guard let image = makeJPEG(at: root.appendingPathComponent("retry.jpg")) else {
            finish(results + ["FAIL: fixture JPEG could not be created"])
            return
        }

        let recorder = RequestRecorder()
        let dormantTransport = !NetworkSession.testTransportIsActive && NetworkSession.testTransport == nil
        NetworkSession.testTransport = { request in
            await recorder.record(request)
            let host = request.url?.host ?? ""
            let content: String
            if host == "retry-gateway.invalid" {
                content = "[document_start]\\nGATEWAY-RETRY-TOKEN"
            } else {
                content = "[document_start]\\nDIRECT-RETRY-TOKEN"
            }
            let body: String
            if host == "retry-gateway.invalid" {
                body = #"{"choices":[{"message":{"content":"\#(content)"}}]}"#
            } else {
                body = #"{"candidates":[{"content":{"parts":[{"text":"\#(content)"}]}}]}"#
            }
            let url = request.url ?? URL(string: "https://retry.invalid")!
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(body.utf8), response)
        }
        defer { NetworkSession.testTransport = nil }
        // Stop before any retry if the seam ignored the stub: the direct retry would otherwise go to the wire
        // and wait out its network timeouts, which is how this contract hung silently (W25.retry-backend-fu1).
        guard NetworkSession.testTransportIsActive else {
            finish(results + ["FAIL: the injected transport is not active under \(envKey)=1"])
            return
        }

        let model = LLMProvider.gemini.models[0]
        let staleGateway = GatewayConfig(baseURL: "https://retry-gateway.invalid/v1", modelID: "stale-model",
                                         displayName: "Stale gateway", inputCostPer1M: 1, outputCostPer1M: 1)

        // Direct retry: the mutable `currentGateway` is deliberately contradictory. The retry must use the
        // direct config snapshot, not whichever backend a later Settings edit left on the processor.
        let direct = OCRProcessor()
        direct.jobs = [OCRJob(sourceURL: image)]
        direct.currentGateway = staleGateway
        direct.activeRunConfig = config(provider: .gemini, model: model, apiKey: "snapshot-direct-key",
                                        output: output, gateway: nil, localAgent: nil)
        let prompt = "Expected document language(s): French.\nKeep marginal marks."
        direct.activeRunConfig?.customOCRPrompt = prompt
        direct.activeRunConfig?.imageScale = 0.01
        direct.activeRunConfig?.standardImageMB = 0.03
        _ = await direct.retryOne(index: 0, outputDirectory: output)
        let directRequest = await recorder.last()
        let directPDFText = generatedPDFText(from: direct, for: image)
        check("direct retry ignores a stale gateway and keeps the original provider route",
              direct.jobs.first?.result?.text?.contains("DIRECT-RETRY-TOKEN") == true
                  && directRequest?.url?.host == "generativelanguage.googleapis.com")
        check("direct retry PDF provenance ignores the stale gateway",
              directPDFText.contains("Gemini") && !directPDFText.contains("Stale gateway"))

        let originalSettings = requestSettings(directRequest)
        check("S-366 Original reader keeps the French hint and custom prompt",
              originalSettings.prompt?.contains(prompt) == true)
        check("S-366 Original reader uses the saved image fraction",
              originalSettings.imageWidth.map { $0 < 16 } == true)

        // Exercise the automatic busy-reader retry with the same frozen settings.
        await recorder.clear()
        let busy = OCRProcessor()
        busy.jobs = ["429", "503", "529"].map { code in
            var job = OCRJob(sourceURL: image)
            job.status = .failed
            job.result = OCRResult(text: nil, classification: nil, errorMessage: "Busy", errorCode: code)
            return job
        }
        await busy.retryHighUseFailures(fileURLs: [image, image, image], provider: .gemini, model: model,
                                        thinkingLevel: .low, apiKey: "snapshot-direct-key",
                                        outputDirectory: output, runConfig: direct.activeRunConfig)
        let busySettings = await recorder.all().map(requestSettings)
        check("S-366 automatic 429/503/529 retries keep the French hint and custom prompt",
              busySettings.count == 3 && busySettings.allSatisfy { $0.prompt?.contains(prompt) == true })
        check("S-366 automatic 429/503/529 retries use the saved image fraction",
              busySettings.count == 3 && busySettings.allSatisfy { $0.imageWidth.map { $0 < 16 } == true })

        // Gateway-only retry: no native-provider key or current gateway is present. The locked gateway must
        // still receive the request; a direct fallback would return the distinct DIRECT token.
        await recorder.clear()
        let gateway = OCRProcessor()
        gateway.jobs = [OCRJob(sourceURL: image)]
        gateway.currentGateway = nil
        gateway.currentLocalAgent = nil
        gateway.activeRunConfig = config(provider: .gemini, model: model, apiKey: "",
                                         output: output, gateway: GatewayConfig(
                                            baseURL: "https://retry-gateway.invalid/v1", modelID: "locked-gateway-model",
                                            displayName: "Locked gateway", inputCostPer1M: 1, outputCostPer1M: 1),
                                         localAgent: nil)
        _ = await gateway.retryOne(index: 0, outputDirectory: output)
        let gatewayRequest = await recorder.last()
        let gatewayPDFText = generatedPDFText(from: gateway, for: image)
        let gatewayBody = gatewayRequest.flatMap { $0.httpBody }.flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
        check("gateway-only retry stays on the locked gateway without a native-provider key",
              gateway.jobs.first?.result?.text?.contains("GATEWAY-RETRY-TOKEN") == true
                  && gatewayRequest?.url?.host == "retry-gateway.invalid"
                  && gatewayBody?["model"] as? String == "locked-gateway-model")
        check("gateway retry PDF provenance names the locked gateway",
              gatewayPDFText.contains("Locked gateway"))

        // The sheet's alternate reader must replace the route for this retry without altering the run snapshot.
        await recorder.clear()
        let chosen = OCRRetryBackend(id: "scratch-direct", name: "Direct Gemini", group: .api,
                                     provider: .gemini, model: model, apiKey: "explicit-direct-key")
        if let original = gateway.activeRunConfig {
            _ = await gateway.retryOne(index: 0, outputDirectory: output, runConfig: chosen.applying(to: original),
                                       usesExplicitBackend: true)
        }
        let changedRequest = await recorder.last()
        check("choosing a direct reader after a gateway failure changes the request route and output provenance",
              changedRequest?.url?.host == "generativelanguage.googleapis.com"
                  && gateway.jobs.first?.result?.text?.contains("DIRECT-RETRY-TOKEN") == true
                  && !generatedPDFText(from: gateway, for: image).contains("Locked gateway")
                  && gateway.activeRunConfig?.gateway?.displayName == "Locked gateway")

        // Local Agent retry: the fake CLI emits FAKE-CLI-OCR-TOKEN. If the old direct fallback returns, the
        // injected HTTP transport emits DIRECT-RETRY-TOKEN instead, making this a real route assertion.
        await recorder.clear()
        let fakeCLI = ProcessInfo.processInfo.environment["LOCALAGENT_FAKE_CLI"] ?? ""
        let local = OCRProcessor()
        local.jobs = [OCRJob(sourceURL: image)]
        local.currentGateway = staleGateway
        local.currentLocalAgent = LocalAgentConfig(tool: .codex, binaryPath: fakeCLI,
                                                    modelOverride: "stale CLI model")
        let lockedLocalAgent = LocalAgentConfig(tool: .claude, binaryPath: fakeCLI,
                                                modelOverride: "locked CLI model")
        local.activeRunConfig = config(provider: .gemini, model: model, apiKey: "",
                                       output: output, gateway: nil, localAgent: lockedLocalAgent)
        setenv("LOCALAGENT_FAKE_MODE", "ok", 1)
        _ = await local.retryOne(index: 0, outputDirectory: output)
        unsetenv("LOCALAGENT_FAKE_MODE")
        let localRequest = await recorder.last()
        let localPDFText = generatedPDFText(from: local, for: image)
        check("Local Agent retry stays on the locked subscription CLI rather than falling back to direct API",
              local.jobs.first?.result?.text?.contains("FAKE-CLI-OCR-TOKEN") == true && localRequest == nil)
        check("Local Agent retry PDF provenance names the locked CLI configuration",
              localPDFText.contains(lockedLocalAgent.provenanceDisplayName)
                  && localPDFText.contains(lockedLocalAgent.provenanceModelName)
                  && !localPDFText.contains("stale CLI model"))
        check("the injected transport was dormant before the contract", dormantTransport)

        // S-324: an explicit paid API reader chosen in the retry picker must be refused at the monthly-limit
        // pre-check before any request is prepared or sent (not only later at the transport ledger).
        await recorder.clear()
        let ledgerDir = root.appendingPathComponent("ledger", isDirectory: true)
        try? fm.createDirectory(at: ledgerDir, withIntermediateDirectories: true)
        let store = SettingsLayerStore(directory: ledgerDir)
        let priorSpend = PaidRequestRecord(id: UUID(), provider: .gemini, count: 1, estimate: 0.01, basis: .reported)
        try? store.beginPaidRequest(priorSpend, runID: UUID(), outputDirectory: output, limit: 0.01)
        let capped = OCRProcessor()
        capped.jobs = [OCRJob(sourceURL: image)]
        capped.activeRunConfig = config(provider: .appleVision, model: LLMProvider.appleVision.models[0],
                                        apiKey: "", output: output, gateway: nil, localAgent: nil)
        capped.monthlySpend = ProcessFilesMonthlySpend(limit: 0.01, pricedImages: 0)
        var ledgerCallbackHit = false
        let cappedPaid = PaidRequests(id: UUID(), runID: UUID(), outputDirectory: output,
                                      limit: 0.01, store: store) { _ in
            ledgerCallbackHit = true
        }
        capped.paidRequestScope = cappedPaid
        let cappedOK: Bool = await PaidRequests.$context.withValue(cappedPaid) {
            guard let original = capped.activeRunConfig else { return true }
            return await capped.retryOne(index: 0, outputDirectory: output,
                                         runConfig: chosen.applying(to: original),
                                         usesExplicitBackend: true)
        }
        let cappedRequest = await recorder.last()
        check("S-324: explicit API retry is refused at monthly pre-check (before transport ledger/wire)",
              !cappedOK && cappedRequest == nil && !ledgerCallbackHit
                  && capped.statusMessage.contains("monthly spending limit"))

        // Standalone post-run retry (monthlySpend == nil, only PaidRequests.context.limit active) also pre-checks.
        let standaloneCapped = OCRProcessor()
        standaloneCapped.jobs = [OCRJob(sourceURL: image)]
        standaloneCapped.activeRunConfig = config(provider: .appleVision, model: LLMProvider.appleVision.models[0],
                                                  apiKey: "", output: output, gateway: nil, localAgent: nil)
        ledgerCallbackHit = false
        await recorder.clear()
        let standalonePaid = PaidRequests(id: UUID(), runID: UUID(), outputDirectory: output,
                                          limit: 0.01, store: store) { _ in
            ledgerCallbackHit = true
        }
        standaloneCapped.paidRequestScope = standalonePaid
        let standaloneCappedOK: Bool = await PaidRequests.$context.withValue(standalonePaid) {
            guard let original = standaloneCapped.activeRunConfig else { return true }
            return await standaloneCapped.retryOne(index: 0, outputDirectory: output,
                                                   runConfig: chosen.applying(to: original),
                                                   usesExplicitBackend: true)
        }
        let standaloneCappedReq = await recorder.last()
        check("S-324: standalone explicit API retry (monthlySpend == nil) still pre-checks PaidRequests limit",
              !standaloneCappedOK && standaloneCappedReq == nil && !ledgerCallbackHit
                  && standaloneCapped.statusMessage.contains("monthly spending limit"))

        // Control: a free local reader chosen in the retry picker is not blocked by the monthly limit.
        let freeLocal = OCRRetryBackend(id: "scratch-local-gw", name: "Local Gateway", group: .local,
                                        provider: .anthropic, model: model, apiKey: "local",
                                        gateway: GatewayConfig(baseURL: "http://127.0.0.1:18080/v1",
                                                               modelID: "local-ocr", displayName: "Local",
                                                               localModel: true))
        capped.monthlySpend = ProcessFilesMonthlySpend(limit: 0.01, pricedImages: 0)
        capped.monthlyStopMessage = nil
        check("S-324 control: free local explicit retry backend passes monthly pre-check",
              capped.reserveExplicitRetryMonthlyImage(runConfig: freeLocal.applying(to: capped.activeRunConfig!)))

        for (folder, userPrompt) in [("French only", nil as String?), ("French with custom", "Keep marginal marks.")] {
            let destination = root.appendingPathComponent(folder, isDirectory: true)
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                var collection = CollectionSettingsDocument(name: folder, createdAt: Date())
                collection.collection.set(.languages, .strings(["fr"]), source: .setByUser(Date()))
                collection.collection.set(.staysOnMac, .bool(false), source: .setByUser(Date()))
                collection.collection.set(.noTraining, .bool(false), source: .setByUser(Date()))
                collection.collection.set(.excludedModelFamilies, .strings([]), source: .setByUser(Date()))
                collection.collection.set(.moneyHabit, .string(MoneyHabit.perBatch.rawValue), source: .setByUser(Date()))
                collection.collection.set(.batchCeilingUSD, .double(1), source: .setByUser(Date()))
                try CollectionSettingsFile.write(collection, in: destination)
            } catch {
                check("S-365 could create scratch collection \(folder)", false)
                continue
            }
            let fresh = OCRProcessor()
            fresh.rotationMode = .off
            fresh.rotationReviewMode = .off
            fresh.taggingMode = .none
            await recorder.clear()
            await fresh.startProcessing(
                files: [image], provider: .gemini, model: model, thinkingLevel: .low, apiKey: "snapshot-direct-key",
                outputDirectory: destination, batchMode: false, enableTagging: false, datingEnabled: false,
                reviewFreshDocumentSegmentation: false, segmentationContext: SegmentationContext(customPrompt: userPrompt),
                postCorrectionRequested: true)
            let corrected = await recorder.all().contains { $0.url?.host == "openrouter.ai" }
            let expectsCorrection = userPrompt == nil
            check("S-365 fresh run's correction policy for \(folder)",
                  fresh.jobs.first?.status == .succeeded
                    && fresh.activeRunConfig?.customOCRPrompt.contains("Expected document language(s): French.") == true
                    && (fresh.activePostCorrection != nil) == expectsCorrection
                    && corrected == expectsCorrection)
        }
        finish(results)
    }

    private static func config(provider: LLMProvider, model: LLMModel, apiKey: String, output: URL,
                               gateway: GatewayConfig?, localAgent: LocalAgentConfig?) -> SessionProcessingConfig {
        SessionProcessingConfig(
            provider: provider, model: model, thinkingLevel: .low, apiKey: apiKey,
            taggingMode: .none, rotationMode: .off, mergeDocuments: false, outputDirectory: output,
            customOCRPrompt: "", imageScale: 1,
            tagVocabulary: [], gateway: gateway, outputImageFile: false,
            pdfImageMB: 1, exportedImageMB: 1, textColumns: 1, localAgent: localAgent)
    }

    private static func requestSettings(_ request: URLRequest?) -> (prompt: String?, imageWidth: Int?) {
        let body = request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let contents = body?["contents"] as? [[String: Any]]
        let parts = contents?.first?["parts"] as? [[String: Any]]
        let inlineData = parts?.first?["inlineData"] as? [String: String]
        let image = inlineData?["data"].flatMap { Data(base64Encoded: $0) }
            .flatMap { NSBitmapImageRep(data: $0) }
        return (parts?.last?["text"] as? String, image?.pixelsWide)
    }

    private static func makeJPEG(at url: URL) -> URL? {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let data = bitmap?.representation(using: .jpeg, properties: [:]) else { return nil }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func generatedPDFText(from processor: OCRProcessor, for source: URL) -> String {
        guard let outputURL = processor.outputURLMap[source], let document = PDFDocument(url: outputURL) else {
            return ""
        }
        return document.string ?? ""
    }

    private static func finish(_ results: [String]) {
        let passed = !results.contains { $0.hasPrefix("FAIL") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let output = ProcessInfo.processInfo.environment["RETRY_BACKEND_TEST_OUT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("archiveprocessor-retry-backend.txt")
        try? Data(report.utf8).write(to: output, options: .atomic)
        NSLog("%@", report)
        exit(passed ? 0 : 1)
    }
}

#endif
